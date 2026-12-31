import Foundation

/// Identity belongs to a paragraph, never to the text or its current character offset.
/// A pre-order array is sufficient because pages and sections own contiguous subtrees.
public struct TextBlock: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case paragraph, section, page }
    public let id: UUID
    /// A margin rule belongs to the paragraph, independent of its text and ink.
    public var focusRule: Bool? = nil
    public var card: TextPageCard? = nil
    /// Pages created inside tables remain reachable from Outline after unlinking.
    public var isCellPage: Bool? = nil
    public var task: TextBlockTask? = nil
    /// Separate from editable scheduling details so retiming never recreates a completion.
    public var taskCompletion: TextTaskCompletion? = nil
    public var content: TextBlockContent? = nil
    /// Backwards-compatible extended language/theme IDs (`Code-menu.csv`).
    /// Keeps `TextBlockContent.Language` at its original 6 cases so older builds decode cleanly.
    public var codeLanguageID: String? = nil
    public var codeThemeID: String? = nil
    public internal(set) var kind: Kind
    public internal(set) var depth: Int

    /// Keep the existing identity when a paragraph changes owners.
    public func movedToDocumentRoot() -> Self {
        var moved = self
        moved.depth = 0
        return moved
    }

    public init(kind: Kind = .paragraph, depth: Int = 0, content: TextBlockContent? = nil) {
        self.content = content
        id = UUID()
        self.kind = kind
        self.depth = depth
    }
}

public struct TextBlockAddress: Hashable, Sendable {
    public let noteID: UUID
    public let blockID: UUID

    public init(noteID: UUID, blockID: UUID) {
        self.noteID = noteID
        self.blockID = blockID
    }

    public var url: URL {
        // Both path components are canonical UUIDs.
        URL(string: "veritas://block/\(noteID.uuidString)/\(blockID.uuidString)")!
    }

    public init?(url: URL) {
        let path = url.pathComponents
        guard url.scheme == "veritas", url.host == "block", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil, path.count == 3,
              let note = UUID(uuidString: path[1]), let block = UUID(uuidString: path[2]) else { return nil }
        self.init(noteID: note, blockID: block)
    }
}

/// TextKit offsets refer to the live string (a divider is one attachment).
/// Only the ordered identities and hierarchy are saved. No second text body.
public struct TextBlockIndex: Sendable {
    public private(set) var blocks: [TextBlock]
    public private(set) var starts: [Int]
    public private(set) var length: Int

    public init(_ text: String, saved: [TextBlock]? = nil) {
        starts = Self.offsets(text)
        length = text.utf16.count
        if let saved, saved.count == starts.count, Self.valid(saved) {
            blocks = saved
        } else {
            blocks = starts.map { _ in TextBlock() }
        }
    }

    public static func valid(_ blocks: [TextBlock]) -> Bool {
        var ids = Set<UUID>()
        var limit = 0
        for block in blocks {
            guard block.depth >= 0, block.depth <= limit, ids.insert(block.id).inserted else { return false }
            limit = block.depth + (block.kind == .paragraph ? 0 : 1)
        }
        return !blocks.isEmpty
    }

    static func offsets(_ text: String) -> [Int] {
        var result = [0]
        var lastCR = false
        for (i, unit) in text.utf16.enumerated() {
            if unit == 10 && lastCR { result[result.count - 1] = i + 1 }
            else if unit == 10 || unit == 13 || unit == 0x2029 { result.append(i + 1) }
            lastCR = unit == 13
        }
        return result
    }

    public func index(at location: Int) -> Int {
        var lo = 0, hi = starts.count
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if starts[mid] <= location { lo = mid } else { hi = mid }
        }
        return lo
    }

    public func range(_ index: Int) -> NSRange {
        let end = index + 1 < starts.count ? starts[index + 1] : length
        return NSRange(location: starts[index], length: end - starts[index])
    }

    /// A split within a line keeps its ID on the left. Inserting complete
    /// paragraphs before the first character keeps the old ID with the suffix.
    /// Removing a whole leading line also preserves the next paragraph's ID.
    public mutating func replace(_ range: NSRange, with text: String) {
        guard range.location >= 0, range.location <= length,
              range.length >= 0, range.length <= length - range.location else { return }
        let begin = index(at: range.location)
        let end = index(at: NSMaxRange(range))
        let delta = text.utf16.count - range.length
        let inserted = Self.offsets(text).dropFirst().map { range.location + $0 }
        if begin != end || !inserted.isEmpty {
            let before = blocks[begin]
            let after = blocks[end]
            let keepRight = starts[begin] == range.location &&
                (range.length == 0 || (begin != end && NSMaxRange(range) == starts[end]))
            let depth = before.depth + (before.kind == .paragraph || keepRight ? 0 : 1)
            var changed = inserted.map { _ in TextBlock(depth: depth) }
            if keepRight {
                changed.append(after)
            } else {
                // Joining a title to the preceding line must not discard
                // its source when only the paragraph separator was removed.
                var joined = before
                if inserted.isEmpty, end == begin + 1, NSMaxRange(range) == starts[end],
                   joined.content == nil {
                    joined.content = after.content
                    joined.codeLanguageID = after.codeLanguageID
                    joined.codeThemeID = after.codeThemeID
                }
                changed.insert(joined, at: 0)
                if end != begin && !inserted.isEmpty { changed[changed.count - 1] = after }
            }
            // TextKit can replace a complete list item, including its terminator,
            // when toggling a checkbox. A one-for-one edit is not a delete + split.
            if inserted.count != end - begin {
                blocks.replaceSubrange(begin...end, with: changed)
            }
            starts.replaceSubrange((begin + 1)..<(end + 1), with: inserted)
            // Orphaned descendants become siblings when a title is deleted.
            var limit = begin == 0 ? 0 : blocks[begin - 1].depth + (blocks[begin - 1].kind == .paragraph ? 0 : 1)
            for i in begin..<blocks.count {
                if blocks[i].depth > limit { blocks[i].depth = limit }
                limit = blocks[i].depth + (blocks[i].kind == .paragraph ? 0 : 1)
            }
        }
        if delta != 0 {
            for i in (begin + inserted.count + 1)..<starts.count { starts[i] += delta }
            length += delta
        }
    }

    /// Called by the live text editor after recording its pre-edit undo snapshot.
    public mutating func setTaskChecked(_ checked: Bool, atLineStart offset: Int, now: Date = Date()) {
        let i = index(at: offset)
        guard starts[i] == offset else { return }
        blocks[i].taskCompletion = checked ? TextTaskCompletion(at: now) : nil
    }

    public mutating func removeDetachedTasks(in text: String) {
        let string = text as NSString
        guard string.length == length else { return }
        for i in blocks.indices where blocks[i].task != nil || blocks[i].taskCompletion != nil {
            let prefix = NSRange(location: starts[i], length: min(2, range(i).length))
            let checked = TextBlockTask.completion(string.substring(with: prefix))
                ?? TextBlockTask.checklist(string.substring(with: range(i)))?.completed
            if checked == nil { blocks[i].task = nil }
            if checked != true { blocks[i].taskCompletion = nil }
        }
    }

    public mutating func setFocusRule(_ visible: Bool, rows: ClosedRange<Int>) {
        guard blocks.indices.contains(rows.lowerBound), blocks.indices.contains(rows.upperBound) else { return }
        for i in rows { blocks[i].focusRule = visible ? true : nil }
    }

    public func parent(of i: Int) -> Int? {
        guard blocks.indices.contains(i), blocks[i].depth > 0 else { return nil }
        return (0..<i).last { blocks[$0].depth < blocks[i].depth }
    }

    public func end(of i: Int) -> Int {
        var end = i + 1
        while end < blocks.count && blocks[end].depth > blocks[i].depth { end += 1 }
        return end
    }

    /// A persisted link must never silently land on a neighbouring paragraph.
    public func location(of id: UUID) -> Int? {
        blocks.firstIndex(where: { $0.id == id }).map { starts[$0] }
    }
}

public enum TextBlockError: LocalizedError {
    case stale, boundary, invalidSelection, emptyTitle, cannotSave, invalidDestination, lockedAttachment
    public var errorDescription: String? {
        switch self {
        case .invalidDestination: return "Choose a different position outside the selected blocks."
        case .lockedAttachment: return "Unlock the attached image or table before deleting this block."
        case .stale: return "The text changed. Reopen Pages & Blocks to use the current note."
        case .boundary: return "There is no adjacent block in that direction."
        case .invalidSelection: return "Select consecutive blocks under the same parent."
        case .emptyTitle: return "Enter a page or section title."
        case .cannotSave: return "Could not preserve the rich text. The note was left unchanged."
        }
    }
}
