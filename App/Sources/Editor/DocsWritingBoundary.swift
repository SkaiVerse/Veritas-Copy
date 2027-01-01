import UIKit
import DocumentModel

/// A collapsed TextKit offset alone cannot identify the gap below an object.
/// This value lives only in the owning editor or its captured insertion ticket.
struct DocsWritingBoundary: Equatable {
    let owner: UUID
    let parent: UUID?
    let left: UUID
    let right: UUID?
    let selection: NSRange
    let reuse: UUID?
    let insertion: Int
    let row: Int
    let reserved: TextBlock
    let trailing: TextBlock?
    let displaced: Set<UUID>
    let offsets: [UUID: Int]
    var isPageEnd = false

    static func anchorText(_ content: TextBlockContent) -> String {
        if case .whiteboard = content { return "" }
        return content.title
    }

    /// No ordinary direct child can take the first keystroke. Keep a native
    /// endpoint on the visible heading, but insert after the whole subtree.
    static func pageEnd(_ id: UUID, in index: TextBlockIndex, text: NSString,
                        flow: DocsPageFlow, offsets: [UUID: Int]) -> Self? {
        guard text.length == index.length, let page = flow.current, index.blocks.indices.contains(page),
              index.blocks[page].kind == .page, index.blocks[page].id == id,
              flow.entryOffset(in: index, page: id) == nil else { return nil }
        let row = index.end(of: page)
        func endOfText(_ i: Int) -> Int {
            var end = NSMaxRange(index.range(i))
            while end > index.starts[i], [10, 13, 0x2029].contains(Int(text.character(at: end - 1))) { end -= 1 }
            return end
        }
        return Self(owner: id, parent: id, left: id, right: nil,
                    selection: NSRange(location: endOfText(page), length: 0), reuse: nil,
                    insertion: endOfText(row - 1), row: row,
                    reserved: TextBlock(depth: index.blocks[page].depth + 1),
                    trailing: nil, displaced: [], offsets: offsets, isPageEnd: true)
    }

    /// Group a photo strip as a single stop. Only text-indexed objects can
    /// move to the far side of a new paragraph without changing ownership.
    static func after(_ id: UUID, in index: TextBlockIndex, text: NSString, flow: DocsPageFlow,
                      visible: [TextDocAnchoredObject], offsets: [UUID: Int],
                      expectBlank: Bool = true) -> Self? {
        let ordered = visible.sorted { $0.charIndex < $1.charIndex }
        guard text.length == index.length, let position = ordered.firstIndex(where: { $0.id == id }),
              (0...index.length).contains(ordered[position].charIndex) else { return nil }
        let object = ordered[position]
        let offset = object.charIndex
        let owner = index.index(at: offset)
        guard !flow.hidden.contains(owner), !flow.previews.contains(owner) else { return nil }
        let block = index.blocks[owner]
        // Cards and inline media follow their owning block. They have no independent
        // offset in the image/table/Collection map. Never invent one on save.
        if let anchor = offsets[id] {
            guard anchor == offset else { return nil }
        } else {
            let range = index.range(owner)
            let ownsCard = block.content != nil && id == block.id
            guard ownsCard || object.mediaOwner == block.id,
                  offset == max(range.location, NSMaxRange(range) - 1) else { return nil }
        }
        let leader = ordered[position].rowLeader ?? id
        let remaining = ordered.dropFirst(position + 1).filter {
            $0.charIndex != offset || ($0.rowLeader ?? $0.id) != leader
        }
        let tail = remaining.prefix { index.index(at: $0.charIndex) == owner }
        guard tail.allSatisfy({ offsets[$0.id] != nil }) else { return nil }
        // An object on the open page's heading must stay inside that page.
        let atHeading = owner == flow.current
        let row = atHeading ? owner + 1 : index.end(of: owner)
        let parent = atHeading ? owner : index.parent(of: owner)
        let depth = block.depth + (atHeading ? 1 : 0)
        let blank: Bool
        if expectBlank, tail.isEmpty, index.blocks.indices.contains(row),
           !flow.hidden.contains(row), !flow.previews.contains(row), index.parent(of: row) == parent {
            let candidate = index.blocks[row]
            blank = candidate.depth == depth && candidate.kind == .paragraph &&
                candidate.content == nil && candidate.task == nil && candidate.focusRule != true &&
                !ordered.contains(where: { index.index(at: $0.charIndex) == row }) &&
                text.substring(with: index.range(row)).trimmingCharacters(in: .newlines).isEmpty
        } else { blank = false }

        func endOfText(_ i: Int) -> Int {
            var end = NSMaxRange(index.range(i))
            while end > index.starts[i], [10, 13, 0x2029].contains(Int(text.character(at: end - 1))) { end -= 1 }
            return end
        }
        // Keep the native selection on a visible row even for a folded subtree.
        let caret = blank ? index.starts[row] : endOfText(owner)
        return Self(owner: block.id, parent: parent.map { index.blocks[$0].id },
                    left: id, right: remaining.first?.id, selection: NSRange(location: caret, length: 0),
                    reuse: blank ? index.blocks[row].id : nil, insertion: endOfText(row - 1), row: row,
                    reserved: TextBlock(depth: depth),
                    trailing: tail.isEmpty ? nil : TextBlock(depth: depth),
                    displaced: Set(tail.map(\.id)), offsets: offsets)
    }

    struct Edit {
        let replacement: String
        let index: TextBlockIndex
        let offsets: [UUID: Int]
        let caret: Int
    }

    /// Insert a separator and the first input as one edit. Splitting a stack
    /// also gives the following objects a stable home after slash consumption.
    func edit(_ input: String, in index: TextBlockIndex, text: NSString, anchors: [UUID: Int]) throws -> Edit {
        let source = index.index(at: selection.location)
        let atHeading = parent == owner && index.blocks[source].kind == .page
        let ownerParent = index.parent(of: source).map { index.blocks[$0].id }
        guard reuse == nil, anchors == offsets, index.length == text.length, index.blocks[source].id == owner,
              (!isPageEnd || atHeading),
              (atHeading && !isPageEnd ? source + 1 : index.end(of: source)) == row,
              atHeading || ownerParent == parent,
              DocsTextBoundaries.complete(NSRange(location: insertion, length: 0), in: text)
        else { throw TextBlockError.stale }
        let value = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let replacement = "\n" + value + (trailing == nil ? "" : "\n")
        let result = text.replacingCharacters(in: NSRange(location: insertion, length: 0), with: replacement)
        var additions = [reserved]
        for unit in value.utf16 where unit == 10 || unit == 0x2029 {
            additions.append(TextBlock(depth: reserved.depth))
        }
        if let trailing { additions.append(trailing) }
        var blocks = index.blocks
        blocks.insert(contentsOf: additions, at: row)
        let next = TextBlockIndex(result, saved: blocks)
        guard next.blocks == blocks else { throw TextBlockError.stale }
        var shifted = anchors
        let length = replacement.utf16.count
        for (id, start) in anchors {
            if displaced.contains(id) { shifted[id] = insertion + length }
            else if start > insertion { shifted[id] = start + length }
        }
        return Edit(replacement: replacement, index: next, offsets: shifted, caret: insertion + 1 + value.utf16.count)
    }

    /// Explicit block commands always create one new sibling. A double-tap
    /// specifies the right sibling, even at a change of nesting depth.
    static func blank(in index: TextBlockIndex, after id: UUID,
                      gap: DocsTextBoundaries.Gap? = nil) throws -> TextBlockPlan {
        if let gap {
            guard gap.left == id, gap.matches(index) else { throw TextBlockError.stale }
            return try TextBlockPlan(index, first: gap.right, action: .emptyBefore)
        }
        return try TextBlockPlan(index, first: id, action: .emptySibling)
    }
}
