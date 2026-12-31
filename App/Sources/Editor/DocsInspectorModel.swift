import SwiftUI
import Foundation
import UIKit
import DocumentModel

/// Tabs of Craft's 4-icon Document Inspector Sidebar (V08, V09, V11, V14, V35).
enum DocsInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case contents
    case tasks
    case attachments
    case find

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contents: return "Table of Contents"
        case .tasks: return "Tasks"
        case .attachments: return "Attachments"
        case .find: return "Find"
        }
    }

    var sectionHeading: String {
        switch self {
        case .contents: return "TABLE OF CONTENTS"
        case .tasks: return "TASKS"
        case .attachments: return "ATTACHMENTS"
        case .find: return "FIND"
        }
    }

    var systemImage: String {
        switch self {
        case .contents: return "list.bullet"
        case .tasks: return "checkmark.circle"
        case .attachments: return "paperclip"
        case .find: return "doc.text.magnifyingglass"
        }
    }
}

struct DocsInspectorOutlineItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let depth: Int
    let level: Int?
    let isPage: Bool
    let isCellPage: Bool
    let isToggle: Bool
    let charLocation: Int
    let ancestorPath: [String]
}

struct DocsInspectorTaskItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let isCompleted: Bool
    let ancestorLabel: String
    let charLocation: Int
    let priority: TextBlockTask.Priority
    let scheduledLabel: String?
    let dueLabel: String?
    let reminderLabel: String?
    let isOverdue: Bool

    var hasReminder: Bool { reminderLabel != nil }
}

struct DocsInspectorAttachmentItem: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case image = "Images"
        case sketch = "Sketches"
        case file = "Files"
        case table = "Tables"
        case collection = "Collections"
        case link = "Links"
        case audio = "Audio"

        var systemImage: String {
            switch self {
            case .image: return "photo"
            case .sketch: return "scribble"
            case .file: return "doc"
            case .table: return "tablecells"
            case .collection: return "square.grid.2x2"
            case .link: return "link"
            case .audio: return "waveform"
            }
        }
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let assetFilename: String?
    let url: URL?
    let blockID: UUID?
    let objectID: UUID?
}

struct DocsInspectorFindHit: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case text(charLocation: Int, matchLength: Int)
        case attachment(DocsInspectorAttachmentItem.Kind, objectID: UUID?)
    }

    let id: String
    let title: String
    let snippet: String
    let ancestorLabel: String
    let source: Source
    var blockID: UUID? = nil
    var occurrenceLabel: String? = nil
}

struct DocsDocumentStats: Equatable, Sendable {
    let words: Int
    let characters: Int
    let readingMinutes: Int
    let blocks: Int
    let pages: Int
    let tasksTotal: Int
    let tasksCompleted: Int
    let images: Int
    let tables: Int
    let collections: Int
    let links: Int
    let audioTracks: Int
    let createdAt: Date
    let modifiedAt: Date
}

/// Pure, side-effect-free projection over the active Docs note and optional live `TextBlockSnapshot`.
enum DocsInspectorProjection {
    /// A cached position cannot identify a heading after deletion or reordering.
    static func outlineTarget(_ id: UUID, in snapshot: TextBlockSnapshot) -> TextBlock? {
        guard let row = snapshot.index.blocks.firstIndex(where: { $0.id == id }) else { return nil }
        let block = snapshot.index.blocks[row]
        guard block.kind == .page || block.kind == .section || snapshot.levels[row] != nil else { return nil }
        return block
    }

    static func outline(
        snapshot: TextBlockSnapshot?,
        headings: [TextDocHeadingItem],
        cellPages: [DocsCellPages.Entry]
    ) -> [DocsInspectorOutlineItem] {
        var result: [DocsInspectorOutlineItem] = []
        if let snapshot {
            let blocks = snapshot.index.blocks
            for i in blocks.indices {
                let block = blocks[i]
                let level = snapshot.levels[i]
                guard block.kind == .page || block.kind == .section || level != nil else { continue }
                let rawTitle = snapshot.titles[i].trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = block.kind == .page ? "Untitled Page" : (block.kind == .section ? "Empty Toggle" : "Heading")
                let ancestors = DocsPageRoute.ancestors(of: i, in: snapshot.index).compactMap { idx -> String? in
                    let t = snapshot.titles[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : t
                }
                result.append(DocsInspectorOutlineItem(
                    id: block.id,
                    title: rawTitle.isEmpty ? fallback : rawTitle,
                    depth: min(block.depth, 6),
                    level: level,
                    isPage: block.kind == .page,
                    isCellPage: block.isCellPage == true,
                    isToggle: block.kind == .section,
                    charLocation: snapshot.index.location(of: block.id) ?? 0,
                    ancestorPath: ancestors
                ))
            }
        } else {
            for h in headings {
                let uid = UUID(uuidString: h.id) ?? deterministicUUID(from: h.id)
                result.append(DocsInspectorOutlineItem(
                    id: uid,
                    title: h.title,
                    depth: max(0, h.level - 1),
                    level: h.level,
                    isPage: false,
                    isCellPage: false,
                    isToggle: false,
                    charLocation: h.charLocation,
                    ancestorPath: []
                ))
            }
        }

        // DocsCellPages also lists ordinary pages. Live block identity wins.
        if snapshot != nil { return result }
        var seen = Set(result.map(\.id))
        for page in cellPages where seen.insert(page.id).inserted {
            result.append(DocsInspectorOutlineItem(
                id: page.id,
                title: page.title.isEmpty ? "Cell Page" : page.title,
                depth: 0,
                level: nil,
                isPage: true,
                isCellPage: page.inTable,
                isToggle: false,
                charLocation: 0,
                ancestorPath: page.inTable ? ["Table"] : []
            ))
        }
        return result
    }

    /// Extracts real non-empty checklist/task items (V11: never indexes an unfinished empty line as a task).
    /// Recognizes native Veritas `"○ "` / `"☑ "` markers alongside legacy/markdown prefixes.
    static func tasks(document: VeritasDocument, snapshot: TextBlockSnapshot?, now: Date = Date()) -> [DocsInspectorTaskItem] {
        guard let snapshot else { return [] }
        let blocks = snapshot.index.blocks
        let rich = snapshot.rich
        let string = rich.string as NSString
        var items: [DocsInspectorTaskItem] = []

        for i in blocks.indices {
            let block = blocks[i]
            let range = snapshot.index.range(i)
            guard range.location != NSNotFound, NSMaxRange(range) <= string.length else { continue }
            let rawLine = string.substring(with: range).trimmingCharacters(in: .newlines)
            guard let marker = TextBlockTask.checklist(rawLine) else { continue }
            let cleaned = String(rawLine.dropFirst(marker.prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let completed = marker.completed

            let ancestors = DocsPageRoute.ancestors(of: i, in: snapshot.index).compactMap { idx -> String? in
                let t = snapshot.titles[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            let details = block.task ?? .init()
            let scheduledLabel = details.scheduled.map { $0.formatted(date: .abbreviated, time: .omitted) }
            let dueLabel = details.due.map { $0.formatted(date: .abbreviated, time: .omitted) }
            let reminderLabel = details.reminder.map { $0.formatted(date: .abbreviated, time: .shortened) }
            let isOverdue = !completed && (details.due.map { $0 < now } ?? false)
            items.append(DocsInspectorTaskItem(
                id: block.id,
                title: cleaned,
                isCompleted: completed,
                ancestorLabel: ancestors.isEmpty ? (document.title.isEmpty ? "Document" : document.title) : ancestors.joined(separator: " › "),
                charLocation: range.location,
                priority: details.priority,
                scheduledLabel: scheduledLabel,
                dueLabel: dueLabel,
                reminderLabel: reminderLabel,
                isOverdue: isOverdue
            ))
        }
        return items
    }

    static func attachments(
        document: VeritasDocument,
        snapshot: TextBlockSnapshot?
    ) -> [DocsInspectorAttachmentItem] {
        var items: [DocsInspectorAttachmentItem] = []

        for (idx, image) in document.images.enumerated() {
            let blockID: UUID? = {
                guard let snapshot, let charIdx = image.anchorCharIndex,
                      !snapshot.index.blocks.isEmpty else { return nil }
                let row = snapshot.index.index(at: min(max(0, charIdx), snapshot.rich.length))
                return snapshot.index.blocks[row].id
            }()
            items.append(DocsInspectorAttachmentItem(
                id: "img-\(image.id.uuidString)",
                kind: .image,
                title: "Image \(idx + 1)",
                subtitle: image.assetFilename,
                assetFilename: image.assetFilename,
                url: nil,
                blockID: blockID,
                objectID: image.id
            ))
        }

        for (idx, table) in document.tables.enumerated() {
            let dims = "\(table.rows)×\(table.columns)"
            let blockID: UUID? = {
                guard let snapshot, let charIdx = table.anchorCharIndex,
                      !snapshot.index.blocks.isEmpty else { return nil }
                let row = snapshot.index.index(at: min(max(0, charIdx), snapshot.rich.length))
                return snapshot.index.blocks[row].id
            }()
            items.append(DocsInspectorAttachmentItem(
                id: "tbl-\(table.id.uuidString)",
                kind: .table,
                title: "Table \(idx + 1)",
                subtitle: dims,
                assetFilename: nil,
                url: nil,
                blockID: blockID,
                objectID: table.id
            ))
        }

        for (idx, ref) in document.collectionReferences.enumerated() {
            let blockID = snapshot.map { body in
                let offset = min(max(0, ref.position(in: document).textIndex), body.rich.length)
                return body.index.blocks[body.index.index(at: offset)].id
            }
            items.append(DocsInspectorAttachmentItem(
                id: "col-\(ref.id.uuidString)",
                kind: .collection,
                title: "Collection \(idx + 1)",
                subtitle: ref.placement == nil ? "Embedded" : "Inline",
                assetFilename: nil,
                url: nil,
                blockID: blockID,
                objectID: ref.id
            ))
        }

        if let snapshot {
            let rich = snapshot.rich
            let ns = rich.string as NSString
            rich.enumerateAttribute(.link, in: NSRange(location: 0, length: rich.length)) { value, range, _ in
                guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)) else { return }
                let label = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                let row = snapshot.index.index(at: range.location)
                guard snapshot.index.blocks.indices.contains(row) else { return }
                let blockID = snapshot.index.blocks[row].id
                let offset = range.location - snapshot.index.starts[row]
                items.append(DocsInspectorAttachmentItem(
                    id: "lnk-\(blockID.uuidString)-\(offset)-\(range.length)",
                    kind: .link,
                    title: label.isEmpty ? (url.host ?? url.absoluteString) : label,
                    subtitle: url.scheme == "veritas" ? "Internal block link" : url.absoluteString,
                    assetFilename: nil,
                    url: url,
                    blockID: blockID,
                    objectID: nil
                ))
            }
        }

        for (idx, track) in document.audioTracks.enumerated() {
            let duration: String
            if let seconds = track.displayWholeSeconds {
                duration = "\(seconds / 60):" + String(format: "%02d", seconds % 60)
            } else {
                duration = "Duration unavailable"
            }
            items.append(DocsInspectorAttachmentItem(
                id: "aud-\(track.id.uuidString)",
                kind: .audio,
                title: "Recording \(idx + 1)",
                subtitle: duration,
                assetFilename: track.filename,
                url: nil,
                blockID: nil,
                objectID: track.id
            ))
        }

        for file in document.docsFiles ?? [] {
            items.append(DocsInspectorAttachmentItem(
                id: "fil-\(file.id.uuidString)",
                kind: .file,
                title: file.displayName,
                subtitle: "\(file.typeLabel) • \(file.humanReadableSize)",
                assetFilename: file.assetFilename,
                url: nil,
                blockID: file.blockID,
                objectID: file.id
            ))
        }

        for sketch in document.docsSketches ?? [] {
            items.append(DocsInspectorAttachmentItem(
                id: "skt-\(sketch.id.uuidString)",
                kind: .sketch,
                title: sketch.title.isEmpty ? "Sketch" : sketch.title,
                subtitle: "Single-page sketch",
                assetFilename: sketch.drawingFilename,
                url: nil,
                blockID: sketch.blockID,
                objectID: sketch.id
            ))
        }

        // D02.3: Surface live Doc-owned private whiteboards strictly under the parent Doc.
        if let boards = document.docsPrivateBoards, !boards.isEmpty {
            let blocks = snapshot?.index.blocks ?? document.textBlocks ?? []
            let blockByBoard = Dictionary(blocks.compactMap { block -> (UUID, UUID)? in
                if case .whiteboard(let id) = block.content { return (id, block.id) }
                return nil
            }, uniquingKeysWith: { first, _ in first })
            for board in boards where board.isSupportedSchema {
                guard let blockID = blockByBoard[board.id] else { continue }
                items.append(DocsInspectorAttachmentItem(
                    id: "pwb-\(board.id.uuidString)",
                    kind: .sketch,
                    title: board.title.isEmpty ? "Whiteboard" : board.title,
                    subtitle: "Private whiteboard",
                    assetFilename: board.payloadFilename,
                    url: nil,
                    blockID: blockID,
                    objectID: board.id
                ))
            }
        }

        for card in document.docsLinkCards ?? [] {
            items.append(DocsInspectorAttachmentItem(
                id: "lcd-\(card.id.uuidString)",
                kind: .link,
                title: card.displayTitle,
                subtitle: card.validURL?.absoluteString ?? card.hostLabel,
                assetFilename: card.thumbnailFilename,
                url: card.validURL,
                blockID: card.blockID,
                objectID: card.id
            ))
        }

        return items
    }

    /// Resolve a moved object at its current anchor, never by a former row number.
    static func currentAttachment(_ item: DocsInspectorAttachmentItem, document: VeritasDocument,
                                  snapshot: TextBlockSnapshot) -> DocsInspectorAttachmentItem? {
        guard snapshot.noteID == document.id else { return nil }
        let matches = attachments(document: document, snapshot: snapshot).filter { $0.id == item.id }
        guard matches.count == 1, let fresh = matches.first, fresh.kind == item.kind,
              fresh.objectID == item.objectID, fresh.assetFilename == item.assetFilename,
              fresh.url == item.url else { return nil }
        if item.objectID == nil && item.title != fresh.title { return nil }
        return fresh
    }

    /// Build a temporary label from the same composed-character matches as Find.
    /// This never adds attributes to the document or its search index.
    static func highlighted(_ text: String, query: String, options: DocsFindOptions, tint: Color) -> AttributedString {
        var label = AttributedString()
        var start = text.startIndex
        for match in options.ranges(in: text, query: query, limit: 64) {
            guard let range = Range(match, in: text), start <= range.lowerBound else { continue }
            label.append(AttributedString(String(text[start..<range.lowerBound])))
            var token = AttributedString(String(text[range]))
            token.backgroundColor = tint.opacity(0.24)
            label.append(token)
            start = range.upperBound
        }
        label.append(AttributedString(String(text[start...])))
        return label
    }

    struct FindResult: Sendable {
        let hits: [DocsInspectorFindHit]
        let isTruncated: Bool
        let limit: Int
        var patternProblem: String? = nil
        var incompleteSources = false
    }

    static let defaultBodyFindLimit = 250

    static func find(
        query: String,
        document: VeritasDocument,
        snapshot: TextBlockSnapshot?,
        attachments: [DocsInspectorAttachmentItem]
    ) -> [DocsInspectorFindHit] {
        findWithLimit(query: query, document: document, snapshot: snapshot, attachments: attachments,
                      limit: defaultBodyFindLimit).hits
    }

    static func findWithLimit(
        query: String,
        document: VeritasDocument,
        snapshot: TextBlockSnapshot?,
        attachments: [DocsInspectorAttachmentItem],
        limit: Int, options: DocsFindOptions = .init(), page: UUID? = nil
    ) -> FindResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return FindResult(hits: [], isTruncated: false, limit: limit) }
        let safeLimit = max(1, limit)
        let raw = snapshot?.rich.string ?? document.richBodyPlainText
        let text = raw as NSString
        let index = snapshot?.index ?? TextBlockIndex(raw, saved: document.textBlocks ?? [])
        let allowed = options.rows(in: index, page: page)
        let docTitle = document.title.isEmpty ? "Document" : document.title
        func line(_ row: Int) -> String {
            text.substring(with: index.range(row)).trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
        }
        func path(_ row: Int?) -> String {
            guard let row else { return docTitle }
            let names = DocsPageRoute.ancestors(of: row, in: index).map { i in
                let name = String(line(i).prefix(60))
                return "\(name.isEmpty ? "Untitled" : name) (#\(i + 1))"
            }
            return ([docTitle] + names).joined(separator: " \u{203A} ")
        }
        var hits = [DocsInspectorFindHit]()
        let ranges: [NSRange]
        do {
            ranges = try options.checkedRanges(in: raw, query: trimmed,
                                               limit: safeLimit == Int.max ? safeLimit : safeLimit + 1,
                                               index: index, page: page)
        } catch {
            return FindResult(hits: [], isTruncated: false, limit: safeLimit, patternProblem: error.localizedDescription)
        }
        var previousRow: Int?
        var label = "", breadcrumb = ""
        let limitedRanges = Array(ranges.prefix(safeLimit))
        var countsByRow = [Int: Int]()
        for found in limitedRanges {
            countsByRow[index.index(at: found.location), default: 0] += 1
        }
        var seenByRow = [Int: Int]()
        for found in limitedRanges {
            let row = index.index(at: found.location)
            seenByRow[row, default: 0] += 1
            let ordinal = seenByRow[row] ?? 1
            let totalInRow = countsByRow[row] ?? 1
            if previousRow != row {
                let prefix = index.blocks[row].kind == .page ? "Page #\(row + 1) \u{00B7} " : ""
                label = prefix + String(line(row).prefix(120))
                breadcrumb = path(row)
                previousRow = row
            }
            let contextSnippet = Self.occurrenceSnippet(in: text, range: found, rowRange: index.range(row))
            let occLabel = totalInRow > 1 ? "Match \(ordinal) of \(totalInRow)" : nil
            hits.append(.init(id: "txt-\(found.location)-\(found.length)", title: label,
                              snippet: contextSnippet, ancestorLabel: breadcrumb,
                              source: .text(charLocation: found.location, matchLength: found.length),
                              blockID: index.blocks[row].id, occurrenceLabel: occLabel))
        }
        var incomplete = false
        let started = ProcessInfo.processInfo.systemUptime
        func includes(_ value: String) -> Bool {
            guard options.regularExpression else { return options.contains(trimmed, in: value) }
            do {
                guard ProcessInfo.processInfo.systemUptime - started <= 0.1 else {
                    throw DocsSearchPattern.Failure.tooMuchWork
                }
                return try !options.checkedRanges(in: value, query: trimmed, limit: 1).isEmpty
            } catch {
                incomplete = true
                return false
            }
        }
        if (!options.pageOnly || page == nil), includes(document.title) {
            hits.append(.init(id: "doc-title", title: document.title, snippet: "Document title",
                              ancestorLabel: docTitle, source: .text(charLocation: 0, matchLength: 0)))
        }
        for (row, block) in index.blocks.enumerated() where allowed?.contains(row) != false {
            if let source = block.content?.source, includes(source),
               !includes(line(row)) {
                hits.append(.init(id: "source-\(block.id)", title: String(source.prefix(120)), snippet: "Source",
                                  ancestorLabel: path(row), source: .text(charLocation: index.starts[row], matchLength: 0),
                                  blockID: block.id))
            } else if case .whiteboard(let boardID) = block.content,
                      let board = DocsPrivateBoardRules.entry(for: boardID, in: document),
                      let searchable = board.searchableText,
                      includes(searchable) {
                hits.append(.init(id: "pwb-src-\(block.id)", title: board.title,
                                  snippet: "Private whiteboard match",
                                  ancestorLabel: path(row), source: .text(charLocation: index.starts[row], matchLength: 0),
                                  blockID: block.id))
            }
        }
        let positions = Dictionary(index.blocks.enumerated().map { ($0.element.id, $0.offset) },
                                   uniquingKeysWith: { first, _ in first })
        for att in attachments where att.kind != .link || att.url?.scheme != "veritas" {
            let row = att.blockID.flatMap { positions[$0] }
            if let allowed, !(row.map(allowed.contains) ?? (page == nil)) { continue }
            if [att.title, att.subtitle, att.assetFilename ?? ""].contains(where: { includes($0) }) {
                let detail: String
                if !includes(att.title), !includes(att.subtitle),
                   let name = att.assetFilename {
                    detail = name
                } else {
                    detail = att.subtitle
                }
                hits.append(.init(id: "att-\(att.id)", title: att.title, snippet: detail,
                                  ancestorLabel: path(row), source: .attachment(att.kind, objectID: att.objectID),
                                  blockID: att.blockID))
            }
        }
        return FindResult(hits: hits, isTruncated: ranges.count > safeLimit, limit: safeLimit, incompleteSources: incomplete)
    }

    static func stats(
        document: VeritasDocument,
        snapshot: TextBlockSnapshot?,
        tasks: [DocsInspectorTaskItem],
        attachments: [DocsInspectorAttachmentItem]
    ) -> DocsDocumentStats {
        let plain = snapshot?.rich.string ?? document.richBodyPlainText
        let cleaned = plain.replacingOccurrences(of: "\u{FFFC}", with: " ")
        let words = cleaned.split { $0.isWhitespace || $0.isNewline }.count
        let chars = cleaned.replacingOccurrences(of: "\n", with: "").count
        let readingMinutes = max(words > 0 ? 1 : 0, Int(ceil(Double(words) / 225.0)))
        let blocks = snapshot?.index.blocks.count ?? document.textBlocks?.count ?? 0
        let pages = snapshot?.index.blocks.filter { $0.kind == .page }.count ?? 0
        let links = attachments.filter { $0.kind == .link }.count
        return DocsDocumentStats(
            words: words,
            characters: chars,
            readingMinutes: readingMinutes,
            blocks: blocks,
            pages: pages,
            tasksTotal: tasks.count,
            tasksCompleted: tasks.filter(\.isCompleted).count,
            images: document.images.count,
            tables: document.tables.count,
            collections: document.collectionReferences.count,
            links: links,
            audioTracks: document.audioTracks.count,
            createdAt: document.createdAt,
            modifiedAt: document.modifiedAt
        )
    }

    static func occurrenceSnippet(in text: NSString, range: NSRange, rowRange: NSRange, radius: Int = 20) -> String {
        guard rowRange.location != NSNotFound, NSMaxRange(rowRange) <= text.length,
              range.location >= rowRange.location, NSMaxRange(range) <= NSMaxRange(rowRange) else { return "" }
        let start = max(rowRange.location, range.location - radius)
        let end = min(NSMaxRange(rowRange), NSMaxRange(range) + radius)
        let safeStart = text.rangeOfComposedCharacterSequence(at: start).location
        let safeEnd = end < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: max(safeStart, end - 1))) : end
        let clampedEnd = min(NSMaxRange(rowRange), max(safeStart, safeEnd))
        let slice = text.substring(with: NSRange(location: safeStart, length: clampedEnd - safeStart))
            .trimmingCharacters(in: .newlines)
            .replacingOccurrences(of: "\u{FFFC}", with: "")
        let leading = safeStart > rowRange.location ? "…" : ""
        let trailing = clampedEnd < NSMaxRange(rowRange) ? "…" : ""
        return leading + slice + trailing
    }

    static func stripTaskPrefix(_ line: String) -> String {
        let count = TextBlockTask.checklist(line)?.prefix.count ?? 0
        return String(line.dropFirst(count)).trimmingCharacters(in: .whitespaces)
    }

    private static func deterministicUUID(from value: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        let utf8 = Array(value.utf8)
        for (idx, b) in utf8.enumerated() {
            bytes[idx % 16] = bytes[idx % 16] ^ b &+ UInt8(idx & 0xFF)
        }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

extension VeritasAudioTrack {
    /// Imported metadata can exceed Int even when it is a valid JSON number.
    var displayWholeSeconds: Int? {
        guard durationSeconds >= 0 else { return nil }
        return Int(exactly: durationSeconds.rounded(.towardZero))
    }
}
