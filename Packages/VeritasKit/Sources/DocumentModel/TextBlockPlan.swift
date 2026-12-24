import Foundation

/// The editor supplies rich runs. This plan computes a single permutation for
/// the runs, paragraph identities, embedded objects and shared placements.
public struct TextBlockPlan: Sendable {
    public enum Action: Sendable {
        case up, down, duplicate, wrap(TextBlock.Kind, String), childPage(String)
        case ungroup, indent, lift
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

    public init(_ index: TextBlockIndex, first: UUID, through last: UUID? = nil, action: Action) throws {
        let blocks = index.blocks
        guard let i = blocks.firstIndex(where: { $0.id == first }),
              let j = blocks.firstIndex(where: { $0.id == (last ?? first) }), j >= i,
              blocks[i].depth == blocks[j].depth, index.parent(of: i) == index.parent(of: j)
        else { throw TextBlockError.invalidSelection }
        let depth = blocks[i].depth
        let end = index.end(of: j)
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
            let copies = order[range].map { part in
                Part(TextBlock(kind: part.block.kind, depth: part.block.depth, content: part.block.content), source: part.source, copy: true)
            }
            target = copies[0].block.id
            order.insert(contentsOf: copies, at: end)
        case .wrap(let kind, let title):
            guard kind != .paragraph else { throw TextBlockError.invalidSelection }
            let header = try heading(title, kind: kind, depth: depth)
            target = header.block.id
            for k in range { order[k].block.depth += 1 }
            order.insert(header, at: i)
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

    /// Newline attributes travel with their paragraph. A final unterminated
    /// paragraph moved into the middle needs a new, unlinked separator.
    public func render(_ text: NSAttributedString, inserted: (String, TextBlock.Kind) -> NSAttributedString) throws -> NSAttributedString {
        let source = text.string as NSString
        guard text.length == original.length, TextBlockIndex.offsets(text.string) == original.starts else {
            throw TextBlockError.stale
        }
        let result = NSMutableAttributedString(string: "")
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
                result.append(text.attributedSubstring(from: range))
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
        let updated = TextBlockIndex(rendered, saved: parts.map(\.block))
        guard updated.blocks.map(\.id) == parts.map(\.block.id) else { throw TextBlockError.cannotSave }
        var moved = [Int: Int](), copied = [Int: Int]()
        for (new, part) in parts.enumerated() {
            guard let old = part.source else { continue }
            if part.copy { copied[old] = new } else { moved[old] = new }
        }
        func remap(_ location: Int, copy: Bool = false) -> Int? {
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
            result.images[i].anchorCharIndex = remap(anchor)
            if let location = remap(anchor, copy: true) {
                var copy = image
                copy.id = UUID()
                copy.groupID = group(image.groupID)
                copy.anchorCharIndex = location
                result.images.append(copy)
            }
        }
        for (i, table) in note.tables.enumerated() where table.isAnchored {
            guard let anchor = table.anchorCharIndex else { continue }
            result.tables[i].anchorCharIndex = remap(anchor)
            if let location = remap(anchor, copy: true) {
                var copy = table
                copy.id = UUID()
                copy.groupID = group(table.groupID)
                for k in copy.cells.indices { copy.cells[k].id = UUID() }
                copy.anchorCharIndex = location
                result.tables.append(copy)
            }
        }
        var links = note.collectionReferences
        for (i, link) in note.collectionReferences.enumerated() {
            let position = link.position(in: note)
            let anchor = position.textIndex
            if let location = remap(anchor) { links[i].placement = .init(.text(location), size: position.size) }
            if let location = remap(anchor, copy: true) {
                links.append(.init(collectionID: link.collectionID, viewID: link.viewID,
                                   placement: .init(.text(location), size: position.size)))
            }
        }
        try result.setCollectionReferences(links)
        return result
    }
}
