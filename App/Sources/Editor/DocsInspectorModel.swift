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
                let fallback = block.kind == .page ? "Untitled Page" : (block.kind == .section ? "Toggle" : "Heading")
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
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let isNativeOpen = trimmed.hasPrefix("○ ")
            let isNativeDone = trimmed.hasPrefix("☑ ")
            let isLegacyOpen = trimmed.hasPrefix("☐ ") || trimmed.hasPrefix("- [ ] ")
            let isLegacyDone = trimmed.hasPrefix("✓ ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ")
            guard block.task != nil || isNativeOpen || isNativeDone || isLegacyOpen || isLegacyDone else { continue }

            let cleaned = stripTaskPrefix(trimmed)
            guard !cleaned.isEmpty else { continue }

            let completed = isNativeDone || isLegacyDone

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
            var seen = Set<String>()
            let ns = rich.string as NSString
            rich.enumerateAttribute(.link, in: NSRange(location: 0, length: rich.length)) { value, range, _ in
                guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)) else { return }
                let label = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                let key = "\(url.absoluteString)|\(label)"
                guard seen.insert(key).inserted else { return }
                let row = snapshot.index.index(at: range.location)
                let blockID = row < snapshot.index.blocks.count ? snapshot.index.blocks[row].id : nil
                items.append(DocsInspectorAttachmentItem(
                    id: "lnk-\(key.hashValue)",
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
            let mins = Int(track.durationSeconds) / 60
            let secs = Int(track.durationSeconds) % 60
            items.append(DocsInspectorAttachmentItem(
                id: "aud-\(track.id.uuidString)",
                kind: .audio,
                title: "Recording \(idx + 1)",
                subtitle: String(format: "%d:%02d", mins, secs),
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

        for card in document.docsLinkCards ?? [] {
            items.append(DocsInspectorAttachmentItem(
                id: "lcd-\(card.id.uuidString)",
                kind: .link,
                title: card.displayTitle,
                subtitle: card.urlString,
                assetFilename: card.thumbnailFilename,
                url: card.validURL,
                blockID: card.blockID,
                objectID: card.id
            ))
        }

        return items
    }

    struct FindResult: Sendable {
        let hits: [DocsInspectorFindHit]
        let isTruncated: Bool
        let limit: Int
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
        limit: Int
    ) -> FindResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return FindResult(hits: [], isTruncated: false, limit: limit) }
        let safeLimit = max(1, limit)
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var hits: [DocsInspectorFindHit] = []
        var isTruncated = false
        let docTitle = document.title.isEmpty ? "Document" : document.title

        if let snapshot {
            let text = snapshot.rich.string as NSString
            var searchStart = 0
            while searchStart < text.length {
                let remaining = NSRange(location: searchStart, length: text.length - searchStart)
                let found = text.range(of: trimmed, options: options, range: remaining)
                guard found.location != NSNotFound else { break }
                if hits.count >= safeLimit {
                    isTruncated = true
                    break
                }
                let row = snapshot.index.index(at: found.location)
                let rowRange = snapshot.index.range(row)
                let rawLine = text.substring(with: rowRange)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\u{FFFC}", with: "")
                let ancestors = DocsPageRoute.ancestors(of: row, in: snapshot.index).compactMap { idx -> String? in
                    let t = snapshot.titles[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : t
                }
                hits.append(DocsInspectorFindHit(
                    id: "txt-\(found.location)-\(found.length)",
                    title: String(rawLine.prefix(120)),
                    snippet: trimmed,
                    ancestorLabel: ancestors.isEmpty ? docTitle : ancestors.joined(separator: " › "),
                    source: .text(charLocation: found.location, matchLength: found.length)
                ))
                searchStart = max(searchStart + 1, NSMaxRange(found))
            }
        } else {
            let plain = document.richBodyPlainText as NSString
            var searchStart = 0
            while searchStart < plain.length {
                let remaining = NSRange(location: searchStart, length: plain.length - searchStart)
                let found = plain.range(of: trimmed, options: options, range: remaining)
                guard found.location != NSNotFound else { break }
                if hits.count >= safeLimit {
                    isTruncated = true
                    break
                }
                let lineRange = plain.lineRange(for: found)
                let line = plain.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                hits.append(DocsInspectorFindHit(
                    id: "pln-\(found.location)-\(found.length)",
                    title: String(line.prefix(120)),
                    snippet: trimmed,
                    ancestorLabel: docTitle,
                    source: .text(charLocation: found.location, matchLength: found.length)
                ))
                searchStart = max(searchStart + 1, NSMaxRange(found))
            }
        }

        for att in attachments where att.kind != .link || att.url?.scheme != "veritas" {
            if att.title.localizedCaseInsensitiveContains(trimmed) ||
                att.subtitle.localizedCaseInsensitiveContains(trimmed) {
                hits.append(DocsInspectorFindHit(
                    id: "att-\(att.id)",
                    title: att.title,
                    snippet: att.subtitle,
                    ancestorLabel: att.kind.rawValue,
                    source: .attachment(att.kind, objectID: att.objectID)
                ))
            }
        }
        return FindResult(hits: hits, isTruncated: isTruncated, limit: safeLimit)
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

    static func stripTaskPrefix(_ line: String) -> String {
        for prefix in ["○ ", "☑ ", "☐ ", "✓ ", "- [ ] ", "- [x] ", "- [X] "] {
            if line.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return line.trimmingCharacters(in: .whitespaces)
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
