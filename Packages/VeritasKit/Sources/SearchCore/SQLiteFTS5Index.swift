import Foundation
import SQLite3
import DocumentModel

public struct HandwritingSearchHit: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let noteID: UUID
    public let noteTitle: String
    public let pageIndex: Int
    /// Normalized page coordinates (0.0...1.0) matching Vision/PDF text bounding box.
    public let normalizedRect: RectD
    public let matchedText: String
    public let privateBoardID: UUID?
    public let privateBoardRevision: Int?
    public let sourceType: String

    public init(
        id: UUID = UUID(),
        noteID: UUID,
        noteTitle: String,
        pageIndex: Int,
        normalizedRect: RectD,
        matchedText: String,
        sourceType: String
    ) {
        self.id = id
        self.noteID = noteID
        self.noteTitle = noteTitle
        self.pageIndex = pageIndex
        self.normalizedRect = normalizedRect
        self.matchedText = matchedText
        let fields = sourceType.split(separator: "|", omittingEmptySubsequences: false)
        if fields.count == 4, fields[1] == "board", fields[0] == "typed" || fields[0] == "handwriting",
           let id = UUID(uuidString: String(fields[2])), let revision = Int(fields[3]) {
            self.sourceType = String(fields[0])
            privateBoardID = id
            privateBoardRevision = revision
        } else {
            self.sourceType = sourceType
            privateBoardID = nil
            privateBoardRevision = nil
        }
    }
}

public struct RecognizedPageSnippet: Codable, Hashable, Sendable {
    public let text: String
    public let normalizedRect: RectD
    public let sourceType: String

    /// Only the existing unindexed source field carries the parent-local destination.
    public static func boardSource(_ type: String, _ board: DocsPrivateBoard) -> String {
        "\(type)|board|\(board.id.uuidString)|\(board.revision)"
    }

    public init(text: String, normalizedRect: RectD, sourceType: String = "handwriting") {
        self.text = text
        self.normalizedRect = normalizedRect
        self.sourceType = sourceType
    }
}

public struct IndexedPageSourceKey: Hashable, Sendable {
    public let noteIDString: String
    public let pageIndex: Int
    public let sourceType: String

    public init(noteIDString: String, pageIndex: Int, sourceType: String) {
        self.noteIDString = noteIDString
        self.pageIndex = pageIndex
        self.sourceType = sourceType
    }
}

/// On-device SQLite FTS5 full-text index storing recognized handwriting, typed text, and PDF text
/// alongside normalized spatial bounding boxes for instant search-and-highlight navigation.
public final class SQLiteFTS5Index {
    // Use the public source family for filters and purges. Preserve full tags on reads.
    private static let family = """
    (CASE WHEN source_type GLOB 'typed|board|*' THEN 'typed'
          WHEN source_type GLOB 'handwriting|board|*' THEN 'handwriting'
          ELSE source_type END)
    """
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.veritas.search.fts5")

    public init(databaseURL: URL) throws {
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(
            databaseURL.path,
            &handle,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard rc == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "VeritasFTS5", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "Failed to open SQLite DB"])
        }
        self.db = handle
        sqlite3_busy_timeout(handle, 1200)
        try setupSchema()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func setupSchema() throws {
        try? execute("PRAGMA journal_mode = WAL;")
        try? execute("PRAGMA synchronous = NORMAL;")
        let sql = """
        CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(
            note_id UNINDEXED,
            note_title,
            page_index UNINDEXED,
            norm_x UNINDEXED,
            norm_y UNINDEXED,
            norm_w UNINDEXED,
            norm_h UNINDEXED,
            source_type UNINDEXED,
            content,
            tokenize='unicode61 remove_diacritics 2'
        );
        """
        try execute(sql)
        let stateSQL = """
        CREATE TABLE IF NOT EXISTS indexed_page_state (
            note_id TEXT NOT NULL,
            page_index INTEGER NOT NULL,
            source_type TEXT NOT NULL,
            signature TEXT NOT NULL DEFAULT '',
            PRIMARY KEY (note_id, page_index, source_type)
        );
        CREATE INDEX IF NOT EXISTS idx_indexed_page_state_note_page
            ON indexed_page_state(note_id, page_index);
        """
        try execute(stateSQL)
    }

    public func hasIndexedSourceType(noteID: UUID, pageIndex: Int, sourceType: String) -> Bool {
        queue.sync {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let stateSQL = "SELECT 1 FROM indexed_page_state WHERE note_id = ? AND page_index = ? AND source_type = ? LIMIT 1;"
            var stateStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stateStmt) }
                sqlite3_bind_text(stateStmt, 1, noteID.uuidString, -1, transient)
                sqlite3_bind_int(stateStmt, 2, Int32(pageIndex))
                sqlite3_bind_text(stateStmt, 3, sourceType, -1, transient)
                if sqlite3_step(stateStmt) == SQLITE_ROW {
                    return true
                }
            }
            let sql = "SELECT 1 FROM search_fts WHERE note_id = ? AND page_index = ? AND \(Self.family) = ? LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, noteID.uuidString, -1, transient)
            sqlite3_bind_int(stmt, 2, Int32(pageIndex))
            sqlite3_bind_text(stmt, 3, sourceType, -1, transient)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    /// Returns the stored page signature from `indexed_page_state`, or `nil` if never recorded.
    public func indexedPageSignature(noteID: UUID, pageIndex: Int, sourceType: String) -> String? {
        queue.sync {
            let sql = "SELECT signature FROM indexed_page_state WHERE note_id = ? AND page_index = ? AND source_type = ? LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, noteID.uuidString, -1, transient)
            sqlite3_bind_int(stmt, 2, Int32(pageIndex))
            sqlite3_bind_text(stmt, 3, sourceType, -1, transient)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
        }
    }

    /// Marks `(noteID, pageIndex, sourceType)` as indexed (even when 0 text snippets were found)
    /// so blank PDF pages or unchanged handwriting are never re-OCR'd on every open/close.
    public func markPageSourceIndexed(noteID: UUID, pageIndex: Int, sourceType: String, signature: String = "") {
        queue.sync {
            let sql = "INSERT OR REPLACE INTO indexed_page_state (note_id, page_index, source_type, signature) VALUES (?, ?, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, noteID.uuidString, -1, transient)
            sqlite3_bind_int(stmt, 2, Int32(pageIndex))
            sqlite3_bind_text(stmt, 3, sourceType, -1, transient)
            sqlite3_bind_text(stmt, 4, signature, -1, transient)
            sqlite3_step(stmt)
        }
    }

    public func replacePageIndex(
        noteID: UUID,
        noteTitle: String,
        pageIndex: Int,
        snippets: [RecognizedPageSnippet],
        deletingOnlySourceTypes: Set<String>? = nil
    ) throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                if let types = deletingOnlySourceTypes, !types.isEmpty {
                    let placeholders = Array(repeating: "?", count: types.count).joined(separator: ", ")
                    let deleteSQL = "DELETE FROM search_fts WHERE note_id = ? AND page_index = ? AND \(Self.family) IN (\(placeholders));"
                    var delStmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, deleteSQL, -1, &delStmt, nil) == SQLITE_OK else {
                        throw lastError()
                    }
                    defer { sqlite3_finalize(delStmt) }
                    sqlite3_bind_text(delStmt, 1, noteID.uuidString, -1, transient)
                    sqlite3_bind_int(delStmt, 2, Int32(pageIndex))
                    for (offset, t) in types.sorted().enumerated() {
                        sqlite3_bind_text(delStmt, Int32(3 + offset), t, -1, transient)
                    }
                    if sqlite3_step(delStmt) != SQLITE_DONE { throw lastError() }
                } else {
                    let deleteSQL = "DELETE FROM search_fts WHERE note_id = ? AND page_index = ?;"
                    var delStmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, deleteSQL, -1, &delStmt, nil) == SQLITE_OK else {
                        throw lastError()
                    }
                    defer { sqlite3_finalize(delStmt) }
                    sqlite3_bind_text(delStmt, 1, noteID.uuidString, -1, transient)
                    sqlite3_bind_int(delStmt, 2, Int32(pageIndex))
                    if sqlite3_step(delStmt) != SQLITE_DONE { throw lastError() }
                }

                try insertSnippets(
                    snippets,
                    noteID: noteID,
                    noteTitle: noteTitle,
                    pageIndex: pageIndex,
                    transient: transient
                )
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    /// Replaces every row matching `(noteID, sourceType)` atomically so inserting or deleting
    /// images across any page updates Search immediately without re-rendering strokes or PDFs.
    public func replaceNoteSourceType(
        noteID: UUID,
        noteTitle: String,
        sourceType: String,
        pageSnippets: [(pageIndex: Int, snippets: [RecognizedPageSnippet])]
    ) throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                let deleteSQL = "DELETE FROM search_fts WHERE note_id = ? AND \(Self.family) = ?;"
                var delStmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, deleteSQL, -1, &delStmt, nil) == SQLITE_OK else {
                    throw lastError()
                }
                defer { sqlite3_finalize(delStmt) }
                sqlite3_bind_text(delStmt, 1, noteID.uuidString, -1, transient)
                sqlite3_bind_text(delStmt, 2, sourceType, -1, transient)
                if sqlite3_step(delStmt) != SQLITE_DONE { throw lastError() }

                for group in pageSnippets where !group.snippets.isEmpty {
                    try insertSnippets(
                        group.snippets,
                        noteID: noteID,
                        noteTitle: noteTitle,
                        pageIndex: group.pageIndex,
                        transient: transient
                    )
                }
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    private func insertSnippets(
        _ snippets: [RecognizedPageSnippet],
        noteID: UUID,
        noteTitle: String,
        pageIndex: Int,
        transient: sqlite3_destructor_type
    ) throws {
        let insertSQL = """
        INSERT INTO search_fts (note_id, note_title, page_index, norm_x, norm_y, norm_w, norm_h, source_type, content)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var insStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, insertSQL, -1, &insStmt, nil) == SQLITE_OK else {
            throw lastError()
        }
        defer { sqlite3_finalize(insStmt) }

        for snippet in snippets where !snippet.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sqlite3_reset(insStmt)
            sqlite3_clear_bindings(insStmt)
            sqlite3_bind_text(insStmt, 1, noteID.uuidString, -1, transient)
            sqlite3_bind_text(insStmt, 2, noteTitle, -1, transient)
            sqlite3_bind_int(insStmt, 3, Int32(pageIndex))
            sqlite3_bind_double(insStmt, 4, snippet.normalizedRect.x)
            sqlite3_bind_double(insStmt, 5, snippet.normalizedRect.y)
            sqlite3_bind_double(insStmt, 6, snippet.normalizedRect.width)
            sqlite3_bind_double(insStmt, 7, snippet.normalizedRect.height)
            sqlite3_bind_text(insStmt, 8, snippet.sourceType, -1, transient)
            sqlite3_bind_text(insStmt, 9, snippet.text, -1, transient)
            if sqlite3_step(insStmt) != SQLITE_DONE {
                throw lastError()
            }
        }
    }

    public func removeNote(noteID: UUID) throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                let sql = "DELETE FROM search_fts WHERE note_id = ?;"
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, noteID.uuidString, -1, transient)
                if sqlite3_step(stmt) != SQLITE_DONE { throw lastError() }

                let stateSQL = "DELETE FROM indexed_page_state WHERE note_id = ?;"
                var stateStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                    defer { sqlite3_finalize(stateStmt) }
                    sqlite3_bind_text(stateStmt, 1, noteID.uuidString, -1, transient)
                    if sqlite3_step(stateStmt) != SQLITE_DONE { throw lastError() }
                }
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    /// Drops every indexed row for `noteID` at page index `startPageIndex` and
    /// above, so pages removed from a note (deleted PDF pages, truncated stacks)
    /// stop surfacing in search results.
    public func removePages(from noteID: UUID, startingAt startPageIndex: Int) throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                let sql = "DELETE FROM search_fts WHERE note_id = ? AND page_index >= ?;"
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, noteID.uuidString, -1, transient)
                sqlite3_bind_int(stmt, 2, Int32(startPageIndex))
                if sqlite3_step(stmt) != SQLITE_DONE { throw lastError() }

                let stateSQL = "DELETE FROM indexed_page_state WHERE note_id = ? AND page_index >= ?;"
                var stateStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                    defer { sqlite3_finalize(stateStmt) }
                    sqlite3_bind_text(stateStmt, 1, noteID.uuidString, -1, transient)
                    sqlite3_bind_int(stateStmt, 2, Int32(startPageIndex))
                    if sqlite3_step(stateStmt) != SQLITE_DONE { throw lastError() }
                }
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    /// Returns distinct `(note_id, page_index, source_type)` combinations currently tracked.
    /// Prefers the B-tree indexed `indexed_page_state` table to avoid full FTS5 table scans.
    public func allIndexedPageSources() throws -> [IndexedPageSourceKey] {
        try queue.sync {
            let stateSQL = "SELECT note_id, page_index, source_type FROM indexed_page_state;"
            var stateStmt: OpaquePointer?
            var results: [IndexedPageSourceKey] = []
            if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stateStmt) }
                while sqlite3_step(stateStmt) == SQLITE_ROW {
                    guard let idPtr = sqlite3_column_text(stateStmt, 0) else { continue }
                    let noteIDStr = String(cString: idPtr)
                    let pageIdx = Int(sqlite3_column_int(stateStmt, 1))
                    let srcType = sqlite3_column_text(stateStmt, 2).map { String(cString: $0) } ?? ""
                    results.append(IndexedPageSourceKey(noteIDString: noteIDStr, pageIndex: pageIdx, sourceType: srcType))
                }
            }
            if !results.isEmpty {
                return results
            }
            let sql = "SELECT DISTINCT note_id, page_index, \(Self.family) FROM search_fts;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
                let noteIDStr = String(cString: idPtr)
                let pageIdx = Int(sqlite3_column_int(stmt, 1))
                let srcType = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                results.append(IndexedPageSourceKey(noteIDString: noteIDStr, pageIndex: pageIdx, sourceType: srcType))
            }
            return results
        }
    }

    /// Atomically purges stale note rows, out-of-range page rows, and missing-asset source rows.
    public func deleteStaleEntries(
        noteIDStrings: Set<String>,
        pageEntries: [(noteIDString: String, pageIndex: Int)],
        pageSourceEntries: [(noteIDString: String, pageIndex: Int, sourceType: String)]
    ) throws {
        guard !noteIDStrings.isEmpty || !pageEntries.isEmpty || !pageSourceEntries.isEmpty else { return }
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                if !noteIDStrings.isEmpty {
                    let sql = "DELETE FROM search_fts WHERE note_id = ?;"
                    var stmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
                    defer { sqlite3_finalize(stmt) }
                    for idStr in noteIDStrings {
                        sqlite3_reset(stmt)
                        sqlite3_clear_bindings(stmt)
                        sqlite3_bind_text(stmt, 1, idStr, -1, transient)
                        if sqlite3_step(stmt) != SQLITE_DONE { throw lastError() }
                    }
                    let stateSQL = "DELETE FROM indexed_page_state WHERE note_id = ?;"
                    var stateStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                        defer { sqlite3_finalize(stateStmt) }
                        for idStr in noteIDStrings {
                            sqlite3_reset(stateStmt)
                            sqlite3_clear_bindings(stateStmt)
                            sqlite3_bind_text(stateStmt, 1, idStr, -1, transient)
                            sqlite3_step(stateStmt)
                        }
                    }
                }
                if !pageEntries.isEmpty {
                    let sql = "DELETE FROM search_fts WHERE note_id = ? AND page_index = ?;"
                    var stmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
                    defer { sqlite3_finalize(stmt) }
                    for entry in pageEntries {
                        sqlite3_reset(stmt)
                        sqlite3_clear_bindings(stmt)
                        sqlite3_bind_text(stmt, 1, entry.noteIDString, -1, transient)
                        sqlite3_bind_int(stmt, 2, Int32(entry.pageIndex))
                        if sqlite3_step(stmt) != SQLITE_DONE { throw lastError() }
                    }
                    let stateSQL = "DELETE FROM indexed_page_state WHERE note_id = ? AND page_index = ?;"
                    var stateStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                        defer { sqlite3_finalize(stateStmt) }
                        for entry in pageEntries {
                            sqlite3_reset(stateStmt)
                            sqlite3_clear_bindings(stateStmt)
                            sqlite3_bind_text(stateStmt, 1, entry.noteIDString, -1, transient)
                            sqlite3_bind_int(stateStmt, 2, Int32(entry.pageIndex))
                            sqlite3_step(stateStmt)
                        }
                    }
                }
                if !pageSourceEntries.isEmpty {
                    let sql = "DELETE FROM search_fts WHERE note_id = ? AND page_index = ? AND \(Self.family) = ?;"
                    var stmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
                    defer { sqlite3_finalize(stmt) }
                    for entry in pageSourceEntries {
                        sqlite3_reset(stmt)
                        sqlite3_clear_bindings(stmt)
                        sqlite3_bind_text(stmt, 1, entry.noteIDString, -1, transient)
                        sqlite3_bind_int(stmt, 2, Int32(entry.pageIndex))
                        sqlite3_bind_text(stmt, 3, entry.sourceType, -1, transient)
                        if sqlite3_step(stmt) != SQLITE_DONE { throw lastError() }
                    }
                    let stateSQL = "DELETE FROM indexed_page_state WHERE note_id = ? AND page_index = ? AND source_type = ?;"
                    var stateStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, stateSQL, -1, &stateStmt, nil) == SQLITE_OK {
                        defer { sqlite3_finalize(stateStmt) }
                        for entry in pageSourceEntries {
                            sqlite3_reset(stateStmt)
                            sqlite3_clear_bindings(stateStmt)
                            sqlite3_bind_text(stateStmt, 1, entry.noteIDString, -1, transient)
                            sqlite3_bind_int(stateStmt, 2, Int32(entry.pageIndex))
                            sqlite3_bind_text(stateStmt, 3, entry.sourceType, -1, transient)
                            sqlite3_step(stateStmt)
                        }
                    }
                }
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    /// Wipes every indexed row from the persistent FTS5 table.
    public func clearAll() throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                try execute("DELETE FROM search_fts;")
                try execute("DELETE FROM indexed_page_state;")
                try execute("COMMIT TRANSACTION;")
            } catch {
                try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    /// Searches across titles, handwriting, typed notes, images, and PDFs with exact/prefix FTS5 and strict word-level typo fallback.
    public func search(
        query rawQuery: String,
        noteIDFilter: UUID? = nil,
        sourceTypes: Set<String>? = nil,
        limit: Int = 50
    ) throws -> [HandwritingSearchHit] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let sourceTypes, sourceTypes.isEmpty { return [] }

        return try queue.sync {
            // 1. Primary FTS5 prefix-tokenized match
            let ftsExpr = Self.buildFTS5PrefixQuery(trimmed)
            var hits = try runFTSQuery(matchExpr: ftsExpr, noteIDFilter: noteIDFilter, sourceTypes: sourceTypes, limit: limit)

            // 2. Bounded word-level typo tolerance (1-2 char OCR/spelling errors; never random letter-order wildcards!)
            if hits.isEmpty {
                hits = try runWordTypoFallbackQuery(query: trimmed, noteIDFilter: noteIDFilter, sourceTypes: sourceTypes, limit: limit)
            }
            return hits
        }
    }

    private func runFTSQuery(matchExpr: String, noteIDFilter: UUID?, sourceTypes: Set<String>?, limit: Int) throws -> [HandwritingSearchHit] {
        let sortedTypes = sourceTypes?.sorted() ?? []
        let filterClause = noteIDFilter != nil ? "AND note_id = ?" : ""
        let srcClause = sortedTypes.isEmpty ? "" : "AND \(Self.family) IN (\(Array(repeating: "?", count: sortedTypes.count).joined(separator: ", ")))"
        let sql = """
        SELECT note_id, note_title, page_index, norm_x, norm_y, norm_w, norm_h, source_type, content
        FROM search_fts
        WHERE search_fts MATCH ?1 \(filterClause) \(srcClause)
          AND ((source_type NOT GLOB 'typed|board|*' AND source_type NOT GLOB 'handwriting|board|*')
               OR rowid IN (SELECT rowid FROM search_fts WHERE content MATCH ?1))
        ORDER BY bm25(search_fts)
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, matchExpr, -1, transient)
        var nextIdx: Int32 = 2
        if let noteIDFilter {
            sqlite3_bind_text(stmt, nextIdx, noteIDFilter.uuidString, -1, transient)
            nextIdx += 1
        }
        for src in sortedTypes {
            sqlite3_bind_text(stmt, nextIdx, src, -1, transient)
            nextIdx += 1
        }
        sqlite3_bind_int(stmt, nextIdx, Int32(limit))

        return collectHits(from: stmt)
    }

    private func runWordTypoFallbackQuery(query: String, noteIDFilter: UUID?, sourceTypes: Set<String>?, limit: Int) throws -> [HandwritingSearchHit] {
        let queryTokens = Self.normalizedWordTokens(from: query)
        guard queryTokens.contains(where: { $0.count > 3 }) else { return [] }

        let sortedTypes = sourceTypes?.sorted() ?? []
        var whereParts: [String] = []
        if noteIDFilter != nil { whereParts.append("note_id = ?") }
        if !sortedTypes.isEmpty {
            whereParts.append("\(Self.family) IN (\(Array(repeating: "?", count: sortedTypes.count).joined(separator: ", ")))")
        }
        let filterClause = whereParts.isEmpty ? "" : "WHERE " + whereParts.joined(separator: " AND ")
        let sql = """
        SELECT note_id, note_title, page_index, norm_x, norm_y, norm_w, norm_h, source_type, content
        FROM search_fts
        \(filterClause)
        ORDER BY page_index ASC
        LIMIT 4000;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var nextIdx: Int32 = 1
        if let noteIDFilter {
            sqlite3_bind_text(stmt, nextIdx, noteIDFilter.uuidString, -1, transient)
            nextIdx += 1
        }
        for src in sortedTypes {
            sqlite3_bind_text(stmt, nextIdx, src, -1, transient)
            nextIdx += 1
        }

        let candidates = collectHits(from: stmt)
        var matched: [HandwritingSearchHit] = []
        matched.reserveCapacity(min(limit, 32))

        for hit in candidates {
            let candidate = hit.privateBoardID == nil ? "\(hit.noteTitle) \(hit.matchedText)" : hit.matchedText
            let docWords = Self.normalizedWordTokens(from: candidate)
            guard !docWords.isEmpty else { continue }
            let allMatched = queryTokens.allSatisfy { qWord in
                docWords.contains { dWord in
                    Self.wordMatchesWithBoundedTypo(queryWord: qWord, docWord: dWord)
                }
            }
            if allMatched {
                matched.append(hit)
                if matched.count >= limit { break }
            }
        }
        return matched
    }

    private static func normalizedWordTokens(from text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func wordMatchesWithBoundedTypo(queryWord q: String, docWord d: String) -> Bool {
        if d == q { return true }
        if q.count <= 3 {
            return d.hasPrefix(q) && d.count <= q.count + 2
        }
        if d.hasPrefix(q) || (q.count >= 5 && d.contains(q)) {
            return true
        }
        let maxLen = max(q.count, d.count)
        let maxDist = maxLen >= 6 ? 2 : 1
        if abs(q.count - d.count) > maxDist {
            return false
        }
        let dist = damerauLevenshtein(Array(q), Array(d))
        if dist > maxDist {
            return false
        }
        if dist == 2 {
            if q.first != d.first { return false }
            if q.count < 6 && q.last != d.last { return false }
        }
        return true
    }

    private static func damerauLevenshtein(_ a: [Character], _ b: [Character]) -> Int {
        let m = a.count, n = b.count
        if m == 0 { return n }
        if n == 0 { return m }
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { dp[i][0] = i }
        for j in 0...n { dp[0][j] = j }
        for i in 1...m {
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var best = min(dp[i - 1][j] + 1, min(dp[i][j - 1] + 1, dp[i - 1][j - 1] + cost))
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                    best = min(best, dp[i - 2][j - 2] + cost)
                }
                dp[i][j] = best
            }
        }
        return dp[m][n]
    }

    private func collectHits(from stmt: OpaquePointer?) -> [HandwritingSearchHit] {
        var hits: [HandwritingSearchHit] = []
        var countsBySignature: [String: Int] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idStr = sqlite3_column_text(stmt, 0).map({ String(cString: $0) }),
                  let noteID = UUID(uuidString: idStr) else { continue }
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "Untitled"
            let pageIdx = Int(sqlite3_column_int(stmt, 2))
            let nx = sqlite3_column_double(stmt, 3)
            let ny = sqlite3_column_double(stmt, 4)
            let nw = sqlite3_column_double(stmt, 5)
            let nh = sqlite3_column_double(stmt, 6)
            let src = sqlite3_column_text(stmt, 7).map { String(cString: $0) } ?? "handwriting"
            let text = sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? ""

            let normRect = RectD(x: nx, y: ny, width: nw, height: nh)
            let sig = "\(idStr)|\(pageIdx)|\(src)|\(nx.bitPattern)|\(ny.bitPattern)|\(nw.bitPattern)|\(nh.bitPattern)|\(text)"
            let occurrence = countsBySignature[sig, default: 0]
            countsBySignature[sig] = occurrence + 1
            let stableID = Self.deterministicHitID(signature: "\(sig)|\(occurrence)")

            hits.append(HandwritingSearchHit(
                id: stableID,
                noteID: noteID,
                noteTitle: title,
                pageIndex: pageIdx,
                normalizedRect: normRect,
                matchedText: text,
                sourceType: src
            ))
        }
        return hits
    }

    /// Produces a stable RFC-4122-shaped UUID from two independent 64-bit FNV-1a passes so live
    /// search result lists keep stable SwiftUI `Identifiable` IDs across unchanged rows.
    private static func deterministicHitID(signature: String) -> UUID {
        let bytes = Array(signature.utf8)
        var h1: UInt64 = 14_695_981_039_346_656_037
        var h2: UInt64 = 7_809_847_782_465_536_327
        for b in bytes {
            h1 ^= UInt64(b)
            h1 &*= 1_099_511_628_211
            h2 &*= 1_099_511_628_211
            h2 ^= UInt64(b) &+ 0x9E37_79B9_7F4A_7C15
        }
        var raw = (
            UInt8((h1 >> 56) & 0xFF), UInt8((h1 >> 48) & 0xFF),
            UInt8((h1 >> 40) & 0xFF), UInt8((h1 >> 32) & 0xFF),
            UInt8((h1 >> 24) & 0xFF), UInt8((h1 >> 16) & 0xFF),
            UInt8(((h1 >> 8) & 0x0F) | 0x40), UInt8(h1 & 0xFF),
            UInt8(((h2 >> 56) & 0x3F) | 0x80), UInt8((h2 >> 48) & 0xFF),
            UInt8((h2 >> 40) & 0xFF), UInt8((h2 >> 32) & 0xFF),
            UInt8((h2 >> 24) & 0xFF), UInt8((h2 >> 16) & 0xFF),
            UInt8((h2 >> 8) & 0xFF), UInt8(h2 & 0xFF)
        )
        return withUnsafePointer(to: &raw) { ptr in
            UUID(uuid: ptr.pointee)
        }
    }

    private static func buildFTS5PrefixQuery(_ raw: String) -> String {
        let tokens = raw
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        if tokens.isEmpty { return "\"\(raw.replacingOccurrences(of: "\"", with: ""))\"" }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    private func execute(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error \(rc)"
            if let errMsg { sqlite3_free(errMsg) }
            throw NSError(domain: "VeritasFTS5", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func lastError() -> NSError {
        let msg = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "Unknown SQLite error"
        return NSError(domain: "VeritasFTS5", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
