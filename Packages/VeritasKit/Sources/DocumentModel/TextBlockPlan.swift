import Foundation

/// Indices belong to one immutable snapshot. Only sibling roots are selectable.
public struct TextBlockSelection: Equatable, Sendable {
    public let first: Int
    public let last: Int
    public let range: Range<Int>
    public let count: Int

    public init(_ index: TextBlockIndex, from a: Int, to b: Int) throws {
        let blocks = index.blocks
        let lo = min(a, b), hi = max(a, b)
        guard blocks.indices.contains(lo), blocks.indices.contains(hi),
              blocks[lo].depth == blocks[hi].depth, index.parent(of: lo) == index.parent(of: hi)
        else { throw TextBlockError.invalidSelection }
        first = lo
        last = hi
        range = lo..<index.end(of: hi)
        count = blocks[lo...hi].reduce(0) { $0 + ($1.depth == blocks[lo].depth ? 1 : 0) }
    }
}

public enum TextBlockDestination: Equatable, Sendable {
    case before(UUID), after(UUID), inside(UUID), documentEnd
}

/// The editor supplies rich runs. This plan computes a single permutation for
/// the runs, paragraph identities, embedded objects and shared placements.
public struct TextBlockPlan: Sendable {
    public enum Action: Sendable {
        case presentation(TextPageCard?)
        case up, down, duplicate, wrap(TextBlock.Kind, String), childPage(String), convert(TextBlock.Kind)
        case ungroup, indent, lift, move(TextBlockDestination), delete, emptySibling, emptyBefore
    }

    public struct Part: Sendable {
        public let source: Int?
        public let inserted: String?
        public let copy: Bool
        public internal(set) var block: TextBlock

        fileprivate init(_ block: TextBlock, source: Int? = nil, inserted: String? = nil, copy: Bool = false) {
            self.block = block
            self.source = source
            self.inserted = inserted
            self.copy = copy
        }
    }

    public let original: TextBlockIndex
    public let parts: [Part]
    public let destinationID: UUID

    public init(_ index: TextBlockIndex, first: UUID, through last: UUID? = nil, action: Action, asCellPage: Bool = false) throws {
        let blocks = index.blocks
        guard let i = blocks.firstIndex(where: { $0.id == first }),
              let j = blocks.firstIndex(where: { $0.id == (last ?? first) }), j >= i
        else { throw TextBlockError.invalidSelection }
        let selection = try TextBlockSelection(index, from: i, to: j)
        let depth = blocks[i].depth
        let end = selection.range.upperBound
        var order = blocks.enumerated().map { Part($0.element, source: $0.offset) }
        var target = first
        let previous = (0..<i).last { blocks[$0].depth <= depth }
        let range = i..<end
        func heading(_ title: String, kind: TextBlock.Kind, depth: Int) throws -> Part {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .newlines) == nil else {
                throw TextBlockError.emptyTitle
            }
            return Part(TextBlock(kind: kind, depth: depth), inserted: trimmed)
        }
        switch action {
        case .move(let destination):
            let insertion: Int, newDepth: Int
            switch destination {
            case .documentEnd:
                insertion = blocks.count
                newDepth = 0
            case .before(let id), .after(let id), .inside(let id):
                guard let row = blocks.firstIndex(where: { $0.id == id }) else { throw TextBlockError.stale }
                guard !range.contains(row) else { throw TextBlockError.invalidDestination }
                let inside = destination == .inside(id)
                if inside && blocks[row].kind == .paragraph { throw TextBlockError.invalidDestination }
                insertion = destination == .before(id) ? row : index.end(of: row)
                newDepth = blocks[row].depth + (inside ? 1 : 0)
            }
            // Resolve against the pre-removal tree, including drops after a parent.
            let slot = insertion >= end ? insertion - range.count : insertion
            guard slot != i || depth != newDepth else { throw TextBlockError.invalidDestination }
            var moved = Array(order[range])
            for k in moved.indices { moved[k].block.depth += newDepth - depth }
            order.removeSubrange(range)
            order.insert(contentsOf: moved, at: slot)
        case .delete:
            order.removeSubrange(range)
            if order.isEmpty { order = [Part(TextBlock(), inserted: "")] }
            target = order[min(i, order.count - 1)].block.id
        case .up:
            guard let previous, blocks[previous].depth == depth else { throw TextBlockError.boundary }
            let earlier = Array(order[previous..<i])
            order.removeSubrange(previous..<i)
            order.insert(contentsOf: earlier, at: end - earlier.count)
        case .down:
            guard end < blocks.count, blocks[end].depth == depth else { throw TextBlockError.boundary }
            let nextEnd = index.end(of: end)
            let next = Array(order[end..<nextEnd])
            order.removeSubrange(end..<nextEnd)
            order.insert(contentsOf: next, at: i)
        case .duplicate:
            if asCellPage && (i != j || blocks[i].kind != .page) { throw TextBlockError.invalidSelection }
            let copies = order[range].map { part in
                var copy = TextBlock(kind: part.block.kind, depth: part.block.depth, content: part.block.content)
                copy.codeLanguageID = part.block.codeLanguageID
                copy.codeThemeID = part.block.codeThemeID
                copy.focusRule = part.block.focusRule
                copy.card = part.block.card
                copy.isCellPage = part.block.isCellPage
                if blocks[i].isCellPage == true || asCellPage { copy.task = part.block.task }
                if asCellPage {
                    copy.depth -= depth
                    if part.block.id == first { copy.isCellPage = true }
                }
                return Part(copy, source: part.source, copy: true)
            }
            target = copies[0].block.id
            order.insert(contentsOf: copies, at: asCellPage ? order.count : end)
        case .wrap(let kind, let title):
            guard kind != .paragraph else { throw TextBlockError.invalidSelection }
            let header = try heading(title, kind: kind, depth: depth)
            target = header.block.id
            for k in range { order[k].block.depth += 1 }
            order.insert(header, at: i)
        case .presentation(let style):
            guard i == j, blocks[i].kind == .page else { throw TextBlockError.invalidSelection }
            order[i].block.card = style
        case .convert(let kind):
            guard i == j, kind != .paragraph, blocks[i].content == nil, blocks[i].kind != kind
            else { throw TextBlockError.invalidSelection }
            order[i].block.kind = kind
            if kind != .page { order[i].block.card = nil }
            if end == i + 1 {
                let child = Part(TextBlock(depth: depth + 1), inserted: "")
                order.insert(child, at: end)
                target = child.block.id
            }
        case .emptyBefore:
            // The right neighbor owns the depth, even at the first child
            // of a page or just outside the last descendant of a section.
            guard i == j else { throw TextBlockError.invalidSelection }
            let blank = Part(TextBlock(depth: depth), inserted: "")
            order.insert(blank, at: i)
            target = blank.block.id
        case .emptySibling:
            let blank = Part(TextBlock(depth: depth), inserted: "")
            order.insert(blank, at: end)
            target = blank.block.id
        case .childPage(let title):
            guard i == j else { throw TextBlockError.invalidSelection }
            let childDepth = depth + (blocks[i].kind == .paragraph ? 0 : 1)
            let header = try heading(title, kind: .page, depth: childDepth)
            let blank = Part(TextBlock(depth: childDepth + 1), inserted: "")
            order.insert(contentsOf: [header, blank], at: end)
            target = header.block.id
        case .ungroup:
            guard i == j, blocks[i].kind != .paragraph else { throw TextBlockError.invalidSelection }
            order[i].block.kind = .paragraph
            order[i].block.card = nil
            for k in (i + 1)..<end { order[k].block.depth -= 1 }
        case .indent:
            guard let previous, blocks[previous].depth == depth, blocks[previous].kind != .paragraph else {
                throw TextBlockError.boundary
            }
            for k in range { order[k].block.depth += 1 }
        case .lift:
            guard let parent = index.parent(of: i) else { throw TextBlockError.boundary }
            var lifted = Array(order[range])
            for k in lifted.indices { lifted[k].block.depth -= 1 }
            order.removeSubrange(range)
            order.insert(contentsOf: lifted, at: index.end(of: parent) - range.count)
        }
        guard TextBlockIndex.valid(order.map(\.block)) else { throw TextBlockError.invalidSelection }
        original = index
        parts = order
        destinationID = target
    }

    /// Objects sharing a populated line may be picked up without its text.
    /// Only a detached object needs a new empty paragraph at its destination.
    private var directRows = IndexSet()
    private var directOwners = [UUID: Int]()
    private var detached = [UUID: UUID]()
    private var removedObjects = Set<UUID>()
    private var copiedObjects = Set<UUID>()

    public init(_ index: TextBlockIndex, selected: Set<UUID>,
                objects: [(id: UUID, owner: Int)] = [], action: Action) throws {
        let blocks = index.blocks
        let rows = blocks.indices.filter { selected.contains(blocks[$0].id) }
        guard rows.count == selected.count, objects.allSatisfy({ blocks.indices.contains($0.owner) }),
              Set(objects.map { $0.id }).count == objects.count else { throw TextBlockError.stale }
        var roots = [Range<Int>]()
        for row in rows where row >= (roots.last?.upperBound ?? 0) {
            roots.append(row..<index.end(of: row))
        }
        var taken = IndexSet()
        for range in roots { taken.insert(integersIn: range) }
        directRows = taken
        directOwners = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0.owner) })
        let free = objects.filter { !taken.contains($0.owner) }
        guard let first = (roots.map(\.lowerBound) + free.map { $0.owner }).min() else {
            throw TextBlockError.invalidSelection
        }
        let all = blocks.enumerated().map { Part($0.element, source: $0.offset) }
        var result = all.indices.filter { !taken.contains($0) }.map { all[$0] }
        var target: UUID
        switch action {
        case .delete:
            removedObjects = Set(free.map { $0.id })
            if result.isEmpty { result = [Part(TextBlock(), inserted: "")] }
            target = result[min(first, result.count - 1)].block.id
        case .move, .duplicate, .wrap:
            let boundary: Int, depth: Int
            var headingParts = [Part]()
            var copying = false
            switch action {
            case .move(let destination):
                switch destination {
                case .documentEnd:
                    boundary = blocks.count
                    depth = 0
                case .before(let id), .after(let id), .inside(let id):
                    guard let row = blocks.firstIndex(where: { $0.id == id }) else { throw TextBlockError.stale }
                    let inside = destination == .inside(id)
                    guard !taken.contains(row), !inside || blocks[row].kind != .paragraph else {
                        throw TextBlockError.invalidDestination
                    }
                    boundary = destination == .before(id) ? row : index.end(of: row)
                    depth = blocks[row].depth + (inside ? 1 : 0)
                }
            case .duplicate:
                copying = true
                result = all
                let last = max(roots.last?.lowerBound ?? first, free.map { $0.owner }.max() ?? first)
                boundary = index.end(of: last)
                depth = blocks[last].depth
            case .wrap(let kind, let title):
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard kind != .paragraph, !name.isEmpty, name.rangeOfCharacter(from: .newlines) == nil else {
                    throw TextBlockError.invalidSelection
                }
                boundary = taken.contains(first) ? first : index.end(of: first)
                depth = blocks[first].depth + 1
                headingParts = [Part(TextBlock(kind: kind, depth: depth - 1), inserted: name)]
            default: throw TextBlockError.invalidSelection
            }
            let grouped = Dictionary(grouping: free, by: { $0.owner })
            var batch = headingParts
            let starts = Set(roots.map(\.lowerBound))
            var base = 0
            for row in blocks.indices {
                if taken.contains(row) {
                    let source = blocks[row]
                    var part = all[row]
                    if copying {
                        var copy = TextBlock(kind: source.kind, depth: source.depth, content: source.content)
                        copy.codeLanguageID = source.codeLanguageID
                        copy.codeThemeID = source.codeThemeID
                        copy.focusRule = source.focusRule
                        copy.card = source.card
                        copy.isCellPage = source.isCellPage
                        part = Part(copy, source: row, copy: true)
                    }
                    if starts.contains(row) { base = source.depth }
                    part.block.depth += depth - base
                    batch.append(part)
                }
                for object in grouped[row] ?? [] {
                    let slot = TextBlock(depth: depth)
                    detached[object.id] = slot.id
                    if copying { copiedObjects.insert(object.id) }
                    batch.append(Part(slot, inserted: ""))
                }
            }
            target = batch[0].block.id
            let slot = copying ? boundary : boundary - taken.count(in: 0..<boundary)
            result.insert(contentsOf: batch, at: slot)
            guard result.map(\.block) != blocks else { throw TextBlockError.invalidDestination }
        default: throw TextBlockError.invalidSelection
        }
        guard TextBlockIndex.valid(result.map(\.block)) else { throw TextBlockError.invalidSelection }
        original = index
        parts = result
        destinationID = target
    }

    /// Newline attributes travel with their paragraph. A final unterminated
    /// paragraph moved into the middle needs a new, unlinked separator.
    public func render(_ text: NSAttributedString, noteID: UUID? = nil,
                       linkKey: NSAttributedString.Key? = nil, inserted: (String, TextBlock.Kind) -> NSAttributedString) throws -> NSAttributedString {
        let source = text.string as NSString
        guard text.length == original.length, TextBlockIndex.offsets(text.string) == original.starts else {
            throw TextBlockError.stale
        }
        let result = NSMutableAttributedString(string: "")
        var copies = [UUID: UUID]()
        for part in parts where part.copy {
            if let source = part.source { copies[original.blocks[source].id] = part.block.id }
        }
        for (offset, part) in parts.enumerated() {
            var terminated = false
            if let i = part.source {
                var range = original.range(i)
                terminated = i + 1 < original.blocks.count
                if terminated && offset == parts.count - 1 {
                    range.length -= 1
                    if range.length > 0, source.character(at: NSMaxRange(range)) == 10,
                       source.character(at: NSMaxRange(range) - 1) == 13 { range.length -= 1 }
                }
                let start = result.length
                result.append(text.attributedSubstring(from: range))
                if part.copy, let noteID, let linkKey {
                    text.enumerateAttribute(linkKey, in: range) { value, run, _ in
                        guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)),
                              let address = TextBlockAddress(url: url), address.noteID == noteID,
                              let replacement = copies[address.blockID] else { return }
                        let local = NSRange(location: start + run.location - range.location, length: run.length)
                        result.addAttribute(linkKey, value: TextBlockAddress(noteID: noteID, blockID: replacement).url,
                                            range: local)
                    }
                }
            } else {
                result.append(inserted(part.inserted ?? "", part.block.kind))
            }
            if !terminated && offset < parts.count - 1 { result.append(inserted("\n", .paragraph)) }
        }
        return result
    }

    public func applying(to note: VeritasDocument, rendered: String) throws -> VeritasDocument {
        guard note.layoutMode == .textDocument, note.textBlocks == nil || note.textBlocks == original.blocks else {
            throw TextBlockError.stale
        }
        if !directRows.isEmpty || !directOwners.isEmpty {
            var missing = directOwners
            func verify(_ id: UUID, anchor: Int?, locked: Bool) throws {
                guard let anchor else { return }
                let row = original.index(at: anchor)
                if let owner = missing.removeValue(forKey: id), owner != row { throw TextBlockError.stale }
                if locked && (directRows.contains(row) || directOwners[id] != nil) {
                    throw TextBlockError.lockedAttachment
                }
            }
            for item in note.images where item.isAnchored {
                try verify(item.id, anchor: item.anchorCharIndex, locked: item.isLocked)
            }
            for item in note.tables where item.isAnchored {
                try verify(item.id, anchor: item.anchorCharIndex, locked: item.isLocked)
            }
            for item in note.collectionReferences {
                try verify(item.id, anchor: item.position(in: note).textIndex, locked: false)
            }
            guard missing.isEmpty else { throw TextBlockError.stale }
        }
        let updated = TextBlockIndex(rendered, saved: parts.map(\.block))
        guard updated.blocks.map(\.id) == parts.map(\.block.id) else { throw TextBlockError.cannotSave }
        var moved = [Int: Int](), copied = [Int: Int]()
        for (new, part) in parts.enumerated() {
            guard let old = part.source else { continue }
            if part.copy { copied[old] = new } else { moved[old] = new }
        }
        func remap(_ location: Int, id: UUID, copy: Bool = false) -> Int? {
            if removedObjects.contains(id) { return nil }
            if let slot = detached[id], copy == copiedObjects.contains(id) { return updated.location(of: slot) }
            let old = original.index(at: location)
            guard let new = (copy ? copied : moved)[old] else { return nil }
            let relative = max(0, location - original.starts[old])
            let destination = updated.range(new)
            let maxOffset = max(0, destination.length - (new + 1 < parts.count ? 1 : 0))
            return destination.location + min(relative, maxOffset)
        }

        var result = note
        result.textBlocks = updated.blocks
        var groups = [UUID: UUID]()
        func group(_ id: UUID?) -> UUID? {
            guard let id else { return nil }
            if let existing = groups[id] { return existing }
            let new = UUID()
            groups[id] = new
            return new
        }
        for (i, image) in note.images.enumerated() where image.isAnchored {
            guard let anchor = image.anchorCharIndex else { continue }
            result.images[i].anchorCharIndex = remap(anchor, id: image.id)
            if let location = remap(anchor, id: image.id, copy: true) {
                var copy = image
                copy.id = UUID()
                copy.groupID = group(image.groupID)
                copy.anchorCharIndex = location
                result.images.append(copy)
            }
        }
        for (i, table) in note.tables.enumerated() where table.isAnchored {
            guard let anchor = table.anchorCharIndex else { continue }
            result.tables[i].anchorCharIndex = remap(anchor, id: table.id)
            if let location = remap(anchor, id: table.id, copy: true) {
                var copy = table
                copy.id = UUID()
                copy.groupID = group(table.groupID)
                for k in copy.cells.indices {
                    copy.cells[k].id = UUID()
                    if let page = copy.cells[k].docsPageID,
                       let row = original.blocks.firstIndex(where: { $0.id == page }), let new = copied[row] {
                        copy.cells[k].docsPageID = updated.blocks[new].id
                    }
                }
                copy.anchorCharIndex = location
                result.tables.append(copy)
            }
        }
        // Only deletion can orphan an anchor. Filter after remapping so that the
        // original array indices remain valid throughout the loops above.
        if moved.count < original.blocks.count || !removedObjects.isEmpty {
            for i in note.images.indices.reversed() {
                let image = note.images[i]
                if image.isAnchored, let anchor = image.anchorCharIndex, remap(anchor, id: image.id) == nil {
                    guard !image.isLocked else { throw TextBlockError.lockedAttachment }
                    result.images.remove(at: i)
                }
            }
            for i in note.tables.indices.reversed() {
                let table = note.tables[i]
                if table.isAnchored, let anchor = table.anchorCharIndex, remap(anchor, id: table.id) == nil {
                    guard !table.isLocked else { throw TextBlockError.lockedAttachment }
                    result.tables.remove(at: i)
                }
            }
        }
        var links = note.collectionReferences
        for (i, link) in note.collectionReferences.enumerated() {
            let position = link.position(in: note)
            let anchor = position.textIndex
            if let location = remap(anchor, id: link.id) { links[i].placement = .init(.text(location), size: position.size) }
            if let location = remap(anchor, id: link.id, copy: true) {
                links.append(.init(collectionID: link.collectionID, viewID: link.viewID,
                                   placement: .init(.text(location), size: position.size)))
            }
        }
        if moved.count < original.blocks.count || !removedObjects.isEmpty {
            for i in note.collectionReferences.indices.reversed()
                where remap(note.collectionReferences[i].position(in: note).textIndex, id: note.collectionReferences[i].id) == nil {
                links.remove(at: i)
            }
        }
        try result.setCollectionReferences(links)
        return result
    }
}
