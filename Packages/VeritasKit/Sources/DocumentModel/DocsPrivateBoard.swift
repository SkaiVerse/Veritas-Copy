import Foundation

/// R4: Explicit manifest entry for a Whiteboard created inside a Docs note.
/// The board payload lives as an immutable SHA-256-addressed `.json` asset referenced by
/// `payloadFilename` (and optional preview PNG by `previewFilename`), owned exclusively
/// by its parent `VeritasDocument`. Private boards are never saved to `Notes/` or
/// `manifest.json` and never appear in Home, Search, Subjects, Dividers, Recents, or Trash.
public struct DocsPrivateBoard: Identifiable, Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    /// Wrapper whose `assetFilename` key matches `VeritasLibraryStore.collectAssetNames`
    /// so `cleanUpUnusedAssets` and backup sync automatically retain nested board assets.
    public struct AssetRef: Codable, Hashable, Sendable {
        public var assetFilename: String
        public init(assetFilename: String) {
            self.assetFilename = assetFilename
        }
    }

    public let id: UUID
    public var title: String
    public var schemaVersion: Int
    public var revision: Int
    public var payloadFilename: String
    public var previewFilename: String?
    public var assetRefs: [AssetRef]
    /// D02.3: Derived plain text extracted from the board payload on commit so the
    /// owning Doc can index and jump to this `.whiteboard` block without exposing a
    /// standalone Library item or leaking content into ordinary exports.
    public var searchableText: String?
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        schemaVersion: Int = Self.currentSchemaVersion,
        revision: Int = 1,
        payloadFilename: String,
        previewFilename: String? = nil,
        assetRefs: [AssetRef] = [],
        searchableText: String? = nil,
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.schemaVersion = schemaVersion
        self.revision = max(1, revision)
        self.payloadFilename = payloadFilename
        self.previewFilename = previewFilename
        self.assetRefs = assetRefs
        self.searchableText = searchableText
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public var isSupportedSchema: Bool {
        schemaVersion <= Self.currentSchemaVersion
    }

    public var allAssetFilenames: [String] {
        var result = [payloadFilename]
        if let previewFilename, !previewFilename.isEmpty { result.append(previewFilename) }
        for ref in assetRefs where !ref.assetFilename.isEmpty {
            result.append(ref.assetFilename)
        }
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, schemaVersion, revision, payloadFilename, previewFilename, assetRefs, searchableText, createdAt, modifiedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Whiteboard"
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        revision = max(1, try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1)
        payloadFilename = try c.decode(String.self, forKey: .payloadFilename)
        previewFilename = try c.decodeIfPresent(String.self, forKey: .previewFilename)
        assetRefs = try c.decodeIfPresent([AssetRef].self, forKey: .assetRefs) ?? []
        searchableText = try c.decodeIfPresent(String.self, forKey: .searchableText)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? createdAt
    }
}

public enum DocsPrivateBoardError: LocalizedError, Equatable {
    case missingManifestEntry
    case unsupportedSchema(Int)
    case missingPayload
    case corruptPayload
    case wrongOwner
    case staleRevision
    case notWhiteboard
    case libraryWriteBlocked
    case duplicateBoardID

    public var errorDescription: String? {
        switch self {
        case .missingManifestEntry: return "Private whiteboard entry was not found in this Doc."
        case .unsupportedSchema(let version): return "This private whiteboard requires a newer version of Veritas (schema \(version))."
        case .missingPayload: return "Private whiteboard data is unavailable in local assets."
        case .corruptPayload: return "Private whiteboard data could not be read."
        case .wrongOwner: return "This whiteboard belongs to a different Doc."
        case .staleRevision: return "This private whiteboard changed before saving. Reopen and try again."
        case .notWhiteboard: return "Embedded private payload is not a whiteboard."
        case .libraryWriteBlocked: return "A private Doc whiteboard cannot be saved as a standalone Library note."
        case .duplicateBoardID: return "Duplicate private whiteboard identifier detected in this Doc."
        }
    }
}

/// Pure, Foundation-only ownership and validation helpers for R4 Doc-owned whiteboards.
public enum DocsPrivateBoardRules {
    /// Ownership is determined strictly by the explicit parent manifest entry, never by title/age/folder.
    public static func entry(for boardID: UUID, in document: VeritasDocument) -> DocsPrivateBoard? {
        document.docsPrivateBoards?.first(where: { $0.id == boardID })
    }

    public static func isPrivate(id boardID: UUID, in document: VeritasDocument) -> Bool {
        entry(for: boardID, in: document) != nil
    }

    public static func validateManifest(in document: VeritasDocument) throws {
        guard let boards = document.docsPrivateBoards, !boards.isEmpty else { return }
        var seen = Set<UUID>()
        for board in boards {
            guard seen.insert(board.id).inserted else { throw DocsPrivateBoardError.duplicateBoardID }
            guard board.isSupportedSchema else { throw DocsPrivateBoardError.unsupportedSchema(board.schemaVersion) }
            guard !board.payloadFilename.isEmpty else { throw DocsPrivateBoardError.missingPayload }
        }
    }

    /// Creates a fresh Doc-owned whiteboard payload document marked `isPrivateDocBoard = true`
    /// with `subjectId = nil` so it can never be confused with a standalone Library note.
    public static func makeInitialBoard(title: String, id: UUID = UUID()) -> VeritasDocument {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var board = VeritasDocument(
            id: id,
            title: trimmed.isEmpty ? "Whiteboard" : trimmed,
            subjectId: nil,
            layoutMode: .whiteboard,
            paperSize: .whiteboard
        )
        board.isPrivateDocBoard = true
        return board
    }

    /// Returns a duplicated Doc with fresh UUIDs for all Doc-owned private boards and remapped
    /// `.whiteboard(newID)` block references, reusing immutable SHA-256 asset bytes.
    /// Deliberate external links to standalone Library whiteboards keep their original IDs.
    public static func remappingCopies(in document: VeritasDocument) -> VeritasDocument {
        guard let boards = document.docsPrivateBoards, !boards.isEmpty else { return document }
        var copy = document
        var remap: [UUID: UUID] = [:]
        var remappedBoards: [DocsPrivateBoard] = []
        remappedBoards.reserveCapacity(boards.count)
        let now = Date()
        for board in boards {
            let newID = UUID()
            remap[board.id] = newID
            remappedBoards.append(
                DocsPrivateBoard(
                    id: newID,
                    title: board.title,
                    schemaVersion: board.schemaVersion,
                    revision: 1,
                    payloadFilename: board.payloadFilename,
                    previewFilename: board.previewFilename,
                    assetRefs: board.assetRefs,
                    searchableText: board.searchableText,
                    createdAt: now,
                    modifiedAt: now
                )
            )
        }
        copy.docsPrivateBoards = remappedBoards
        if var blocks = copy.textBlocks {
            for idx in blocks.indices {
                if case .whiteboard(let oldID) = blocks[idx].content, let newID = remap[oldID] {
                    blocks[idx].content = .whiteboard(newID)
                }
            }
            copy.textBlocks = blocks
        }
        return copy
    }

    /// D02.2: Exact axis-aligned bounding box of `rect` rotated by `rotation` radians about its center.
    public static func rotatedBoundingBox(rect: RectD, rotation: Double) -> RectD {
        guard rotation != 0, rotation.isFinite else { return rect }
        let cx = rect.x + rect.width * 0.5
        let cy = rect.y + rect.height * 0.5
        let hw = rect.width * 0.5
        let hh = rect.height * 0.5
        let c = cos(rotation)
        let s = sin(rotation)
        let dx = abs(hw * c) + abs(hh * s)
        let dy = abs(hw * s) + abs(hh * c)
        return RectD(x: cx - dx, y: cy - dy, width: dx * 2.0, height: dy * 2.0)
    }

    /// D02.2: Computes the complete union content bounds of a whiteboard including off-center ink,
    /// rotated shapes/images/stickers/tables, connectors, mind maps, pins, tapes, and PDF pages.
    public static func contentBounds(in document: VeritasDocument, padding: Double = 32.0) -> RectD? {
        var boundsBox: RectD?
        func include(_ r: RectD) {
            guard r.x.isFinite, r.y.isFinite, r.width.isFinite, r.height.isFinite else { return }
            boundsBox = boundsBox.map { $0.union(r) } ?? r
        }
        func includePoint(_ p: Vec2, pad: Double = 4.0) {
            include(RectD(x: p.x - pad, y: p.y - pad, width: pad * 2.0, height: pad * 2.0))
        }
        for s in document.strokes { include(s.bounds) }
        for sh in document.shapes {
            let halfStroke = max(1.0, sh.strokeWidth * 0.5)
            if sh.isConnectorLike {
                if let ls = sh.lineStart { includePoint(ls, pad: halfStroke + 6.0) }
                if let le = sh.lineEnd { includePoint(le, pad: halfStroke + 6.0) }
                if let cp = sh.controlPoint { includePoint(cp, pad: halfStroke + 4.0) }
                for wp in sh.orthogonalWaypoints ?? [] { includePoint(wp, pad: halfStroke + 4.0) }
                let rb = rotatedBoundingBox(rect: sh.rect, rotation: sh.rotation)
                include(RectD(x: rb.x - halfStroke, y: rb.y - halfStroke, width: rb.width + halfStroke * 2, height: rb.height + halfStroke * 2))
            } else {
                let rb = rotatedBoundingBox(rect: sh.rect, rotation: sh.rotation)
                include(RectD(x: rb.x - halfStroke, y: rb.y - halfStroke, width: rb.width + halfStroke * 2, height: rb.height + halfStroke * 2))
            }
        }
        for im in document.images { include(rotatedBoundingBox(rect: im.rect, rotation: im.rotation)) }
        for st in document.stickers { include(rotatedBoundingBox(rect: st.rect, rotation: st.rotation)) }
        for m in document.mediaEmbeds { include(rotatedBoundingBox(rect: m.rect, rotation: m.rotation)) }
        for b in document.textBoxes { include(rotatedBoundingBox(rect: b.rect, rotation: b.rotation)) }
        for t in document.tables { include(rotatedBoundingBox(rect: t.rect, rotation: t.rotation)) }
        for map in document.mindMaps {
            for node in map.nodes {
                include(RectD(x: node.position.x - 64.0, y: node.position.y - 22.0, width: 128.0, height: 44.0))
            }
        }
        for tp in document.tapes {
            for p in tp.pathPoints { includePoint(p, pad: max(2.0, tp.thickness * 0.5)) }
        }
        for pin in document.pins {
            includePoint(pin.position, pad: 14.0)
        }
        for pg in document.pages where pg.pdfAssetFilename != nil {
            include(RectD(x: pg.originX ?? 0.0, y: pg.originY ?? 0.0, width: pg.width, height: pg.height))
        }
        guard var bounds = boundsBox else { return nil }
        if padding > 0 {
            bounds.x -= padding
            bounds.y -= padding
            bounds.width += padding * 2.0
            bounds.height += padding * 2.0
        }
        return bounds
    }

    public static func hasVisibleContent(in document: VeritasDocument) -> Bool {
        contentBounds(in: document, padding: 0) != nil
    }

    /// D02.3: Extracts searchable plain text contained inside a private whiteboard payload
    /// (text boxes, table cells + formula displays, mind map nodes, pins, and media embed titles).
    public static func extractSearchableText(from document: VeritasDocument) -> String {
        var parts: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            parts.append(trimmed)
        }
        for box in document.textBoxes { add(box.text) }
        for table in document.tables {
            let calc = TableCalculation(table)
            for cell in table.cells {
                add(cell.text)
                let disp = calc.display(cell)
                if disp != cell.text { add(disp) }
            }
        }
        for map in document.mindMaps {
            for node in map.nodes { add(node.text) }
        }
        for pin in document.pins { add(pin.title) }
        for embed in document.mediaEmbeds { add(embed.title) }
        return parts.joined(separator: "\n")
    }
}
