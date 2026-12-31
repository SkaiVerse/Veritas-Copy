import Foundation
import DocumentModel

/// One row per Doc. Positive terms can be in different blocks, but each
/// phrase stays inside a field. An exclusion applies to the entire owner.
enum DocsContentSearch {
    struct Hit: Identifiable, Equatable, Sendable {
        let id: UUID
        let title: String
        let modified: Date
        let block: UUID?
        let relative: NSRange?
        let preview: String
        let count: Int
        let titleMatch: Bool
    }

    static func match(_ note: VeritasDocument, query: DocsSearchQuery) throws -> Hit? {
        guard note.layoutMode == .textDocument, note.deletedAt == nil, note.isPrivateDocBoard != true,
              query.problem == nil, !query.terms.isEmpty else { return nil }
        try Task.checkCancellation()
        let positive = query.included
        var found = Set<Int>()
        var fields = Set<String>()
        var first: (block: UUID?, range: NSRange?, preview: String)?
        let start = ProcessInfo.processInfo.systemUptime
        func visit(_ value: String, key: String, block: UUID? = nil, body: Bool = false) throws -> Bool {
            try Task.checkCancellation()
            guard !value.isEmpty else { return true }
            guard ProcessInfo.processInfo.systemUptime - start <= 0.2 else {
                throw DocsSearchPattern.Failure.tooMuchWork
            }
            for i in query.terms.indices {
                guard let range = try query.firstMatch(i, in: value) else { continue }
                guard positive.contains(i) else { return false }
                found.insert(i)
                fields.insert(key)
                if first == nil {
                    let ns = value as NSString
                    let begin = max(0, range.location - 28)
                    let length = min(144, ns.length - begin)
                    let safe = ns.rangeOfComposedCharacterSequences(for: NSRange(location: begin, length: length))
                    let snippet = (safe.location > 0 ? "…" : "") + ns.substring(with: safe) +
                        (NSMaxRange(safe) < ns.length ? "…" : "")
                    first = (block, body && block != nil ? range : nil, snippet)
                }
            }
            return true
        }

        guard try visit(note.title, key: "title") else { return nil }
        let text = note.richBodyPlainText
        let ns = text as NSString
        let index = TextBlockIndex(text, saved: note.textBlocks)
        let stable = index.blocks == note.textBlocks && Set(index.blocks.map(\.id)).count == index.blocks.count
        for (row, item) in index.blocks.enumerated() {
            let block = stable ? item.id : nil
            let value = ns.substring(with: index.range(row)).trimmingCharacters(in: .newlines)
            let key = "row-\(row)"
            guard try visit(value, key: key, block: block, body: true) else { return nil }
            if let content = item.content {
                guard try visit(content.source, key: key, block: block) else { return nil }
                if case .whiteboard(let id) = content,
                   let board = DocsPrivateBoardRules.entry(for: id, in: note), board.isSupportedSchema {
                    guard try visit(board.title, key: key, block: block),
                          try visit(board.searchableText ?? "", key: key, block: block) else { return nil }
                }
            }
        }
        func valid(_ id: UUID?) -> UUID? {
            guard stable, let id, index.location(of: id) != nil else { return nil }
            return id
        }
        for table in note.tables {
            for cell in table.cells {
                guard try visit(cell.text, key: "table-\(table.id)", block: valid(cell.docsPageID)) else { return nil }
            }
        }
        for file in note.docsFiles ?? [] {
            guard try visit(file.displayName, key: "file-\(file.id)", block: valid(file.blockID)) else { return nil }
        }
        for image in note.images {
            let key = "image-\(image.id)"
            guard try visit(image.caption ?? "", key: key), try visit(image.assetFilename, key: key) else { return nil }
        }
        for card in note.docsLinkCards ?? [] {
            for value in [card.title, card.snippet, card.urlString] {
                guard try visit(value, key: "link-\(card.id)", block: valid(card.blockID)) else { return nil }
            }
        }
        for sketch in note.docsSketches ?? [] {
            guard try visit(sketch.title, key: "sketch-\(sketch.id)", block: valid(sketch.blockID)) else { return nil }
        }
        guard found == positive else { return nil }
        return Hit(id: note.id, title: note.title, modified: note.modifiedAt, block: first?.block,
                   relative: first?.range, preview: first?.preview ?? note.title,
                   count: fields.count, titleMatch: fields.contains("title"))
    }
}
