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
        let links: [CollectionReference]
        let revisions: [UUID]
    }

    /// Held only during a checked block jump. Recompute absolute coordinates
    /// from the receiving TextKit storage, including any restored dividers.
    struct Occurrence {
        let address: TextBlockAddress
        let relative: NSRange
        let paragraph: String

        init(hit: Hit, note: VeritasDocument) throws {
            let text = note.richBodyPlainText as NSString
            let index = TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks)
            guard hit.id == note.id, let block = hit.block, let range = hit.relative,
                  let row = index.blocks.firstIndex(where: { $0.id == block }) else {
                throw DocsNavigationError.missingBlock
            }
            let line = TextBlockSnapshot.headingContent(index.range(row), in: text)
            let value = text.substring(with: line)
            guard range.length > 0, DocsTextBoundaries.complete(range, in: value as NSString) else {
                throw DocsNavigationError.changed
            }
            address = TextBlockAddress(noteID: note.id, blockID: block)
            relative = range
            paragraph = value
        }

        func resolve(_ owner: UUID, index: TextBlockIndex, text: NSString) -> NSRange? {
            guard owner == address.noteID, index.length == text.length,
                  let row = index.blocks.firstIndex(where: { $0.id == address.blockID }) else { return nil }
            let line = TextBlockSnapshot.headingContent(index.range(row), in: text)
            let live = text.substring(with: line)
            // Live planning snapshots contain the actual attachment. Disk projections
            // store three hyphens for each divider. Match the exact UTF-16 form first.
            guard relative.location >= 0, relative.length > 0,
                  relative.location <= paragraph.utf16.count,
                  relative.length <= paragraph.utf16.count - relative.location else { return nil }
            if live.utf16.elementsEqual(paragraph.utf16) {
                return NSRange(location: line.location + relative.location, length: relative.length)
            }
            guard live.utf16.contains(0xFFFC) else { return nil }
            let normalized = live.replacingOccurrences(of: "\u{FFFC}", with: "---")
            guard normalized.utf16.elementsEqual(paragraph.utf16) else { return nil }
            let start = relative.location
            let end = relative.location + relative.length
            var plain = 0
            var mappedStart: Int?
            var mappedEnd: Int?
            for (offset, unit) in live.utf16.enumerated() {
                let width = unit == 0xFFFC ? 3 : 1
                let next = plain + width
                if plain < end && next > start {
                    if mappedStart == nil { mappedStart = offset }
                    mappedEnd = offset + 1
                }
                plain = next
            }
            guard let mappedStart, let mappedEnd, mappedEnd > mappedStart else { return nil }
            let result = NSRange(location: line.location + mappedStart, length: mappedEnd - mappedStart)
            guard NSMaxRange(result) <= text.length else { return nil }
            return result
        }
    }

    /// Only placements in this Doc, and only fields and rows visible through
    /// the referenced saved view. Never dereference relations or record pages.
    struct ViewFields: Sendable {
        let placement: CollectionReference
        let revision: UUID
        let values: [String]

        init(_ link: CollectionReference, item: VeritasCollection) throws {
            try Task.checkCancellation()
            guard item.id == link.collectionID, item.deletedAt == nil,
                  var view = item.views.first(where: { $0.id == link.viewID }) else {
                throw DocsNavigationError.unavailable
            }
            try item.validate()
            view.configuration.summaries = []
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            var text = [String]()
            var remaining = 1_048_576
            func append(_ value: String) throws {
                guard !value.isEmpty else { return }
                let units = value.utf16.count
                guard units <= remaining else { throw DocsSearchPattern.Failure.tooMuchWork }
                remaining -= units
                text.append(value)
            }
            try append(item.name)
            try append(view.name)
            for field in result.fields { try append(field.name) }
            var seen = Set<UUID>()
            for group in result.visibleGroups(in: view) {
                for row in group.rows where seen.insert(row.id).inserted {
                    try Task.checkCancellation()
                    let record = item.records[row.index]
                    for field in result.fields {
                        if let value = field.display(record.values[field.id]) { try append(value) }
                    }
                }
            }
            placement = link
            revision = item.revision
            values = text
        }
    }

    static func project(_ links: [CollectionReference], store: CollectionStore?) async throws -> [ViewFields] {
        guard !links.isEmpty else { return [] }
        guard let store else { throw DocsNavigationError.unavailable }
        var fields = [UUID: ViewFields]()
        var remaining = 2_097_152
        for group in Dictionary(grouping: links, by: { $0.collectionID }).values {
            try Task.checkCancellation()
            guard let id = group.first?.collectionID else { continue }
            let item = try await store.load(id: id)
            for link in group {
                try Task.checkCancellation()
                guard fields[link.id] == nil else { throw DocsNavigationError.changed }
                let view = try ViewFields(link, item: item)
                remaining -= view.values.reduce(0) { $0 + $1.utf16.count }
                guard remaining >= 0 else { throw DocsSearchPattern.Failure.tooMuchWork }
                fields[link.id] = view
            }
        }
        return try links.map { link in
            guard let result = fields[link.id] else { throw DocsNavigationError.unavailable }
            return result
        }
    }

    struct Results: Sendable {
        var hits = [Hit]()
        var skipped = 0
    }

    static func read(_ cards: [NoteCardSummary], live: [UUID: VeritasDocument],
                     mounted: Set<UUID>, query: DocsSearchQuery, store: VeritasLibraryStore) async throws -> Results {
        guard !store.isRecordDraft else { throw DocsNavigationError.unavailable }
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try await scan(cards, live: live, mounted: mounted, query: query, collections: store.collections) {
                try store.loadDocument(id: $0)
            }
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value },
                                                      onCancel: { worker.cancel() })
    }

    static func scan(_ cards: [NoteCardSummary], live: [UUID: VeritasDocument],
                     mounted: Set<UUID>, query: DocsSearchQuery,
                     collections: CollectionStore? = nil, load: (UUID) throws -> VeritasDocument) async throws -> Results {
        guard query.problem == nil, !query.terms.isEmpty else { throw DocsSearchPattern.Failure.invalid }
        let eligible = NoteCardSummary.latestByID(cards)
        var result = Results()
        for card in eligible.values where card.isTextDocument && !card.isWhiteboard && card.deletedAt == nil {
            try Task.checkCancellation()
            do {
                let source = try autoreleasepool { () throws -> VeritasDocument in
                    let owner: VeritasDocument
                    if let active = live[card.id] {
                        owner = active
                    } else {
                        // The editor can be mounting, composing, or between panes.
                        // Do not substitute an older saved body during that window.
                        guard !mounted.contains(card.id) else { throw DocsNavigationError.pending }
                        owner = try load(card.id)
                    }
                    guard owner.id == card.id, owner.deletedAt == nil, owner.layoutMode == .textDocument,
                          owner.isPrivateDocBoard != true else { throw DocsNavigationError.unavailable }
                    return owner
                }
                let views = try await project(source.collectionReferences, store: collections)
                let hit = try autoreleasepool { try match(source, query: query, views: views) }
                if let hit { result.hits.append(hit) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.skipped += 1
            }
        }
        try Task.checkCancellation()
        result.hits.sort { lhs, rhs in
            if lhs.titleMatch != rhs.titleMatch { return lhs.titleMatch }
            if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
            let order = lhs.title.localizedStandardCompare(rhs.title)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
        return result
    }

    static func validate(_ hit: Hit, query: DocsSearchQuery, current: VeritasDocument,
                         views: [ViewFields] = []) throws {
        guard hit.id == current.id, hit.modified == current.modifiedAt,
              try match(current, query: query, views: views) == hit else { throw DocsNavigationError.changed }
    }

    static func match(_ note: VeritasDocument, query: DocsSearchQuery, views: [ViewFields] = []) throws -> Hit? {
        guard note.layoutMode == .textDocument, note.deletedAt == nil, note.isPrivateDocBoard != true,
              query.problem == nil, !query.terms.isEmpty else { return nil }
        try Task.checkCancellation()
        guard views.map(\.placement) == note.collectionReferences else { throw DocsNavigationError.changed }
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
            let value = ns.substring(with: TextBlockSnapshot.headingContent(index.range(row), in: ns))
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
        for card in note.docsLinkCards ?? [] where card.validURL != nil {
            for value in [card.title, card.snippet, card.urlString] {
                guard try visit(value, key: "link-\(card.id)", block: valid(card.blockID)) else { return nil }
            }
        }
        for sketch in note.docsSketches ?? [] {
            guard try visit(sketch.title, key: "sketch-\(sketch.id)", block: valid(sketch.blockID)) else { return nil }
        }
        for view in views {
            var block: UUID?
            if stable, !text.contains("---"), case .text(let offset) = view.placement.position(in: note).anchor,
               (0...ns.length).contains(offset) {
                block = index.blocks[index.index(at: offset)].id
            }
            let key = "collection-\(view.placement.id)"
            for value in view.values {
                guard try visit(value, key: key, block: block) else { return nil }
            }
        }
        guard found == positive else { return nil }
        return Hit(id: note.id, title: note.title, modified: note.modifiedAt, block: first?.block,
                   relative: first?.range, preview: first?.preview ?? note.title,
                   count: fields.count, titleMatch: fields.contains("title"),
                   links: note.collectionReferences, revisions: views.map(\.revision))
    }
}
