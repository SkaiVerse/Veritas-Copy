import UIKit
import UIKit.UIGestureRecognizerSubclass
import DocumentModel

/// TextKit always addresses the full UTF-16 body. A projected list (a page
/// or folded outline) must never turn two distant rows into neighbors.
struct DocsTextBoundaries {
    static let spacing: CGFloat = 12

    @MainActor static func endsParagraph(_ glyphs: NSRange, in manager: NSLayoutManager) -> Bool {
        guard glyphs.length > 0, glyphs.location != NSNotFound, let storage = manager.textStorage else { return false }
        let last = manager.characterIndexForGlyph(at: NSMaxRange(glyphs) - 1)
        guard last < storage.length else { return false }
        let unit = (storage.string as NSString).character(at: last)
        return unit == 10 || unit == 13 || unit == 0x2029
    }

    /// A TextKit caret can span the whole line fragment, including the space
    /// reserved below its baseline. The cursor belongs above that gap.
    @MainActor static func caret(_ native: CGRect, at character: Int, in view: UITextView) -> CGRect {
        guard character >= 0, character < view.textStorage.length, native.height > 0,
              let manager = view.layoutManager as? DocsFlowManager,
              !manager.suppressed.contains(character) else { return native }
        let glyph = manager.glyphIndexForCharacter(at: character)
        var line = NSRange()
        let box = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line, withoutAdditionalLayout: true)
        guard box.height > spacing, endsParagraph(line, in: manager) else { return native }
        let bottom = view.textContainerInset.top + box.maxY - spacing
        guard bottom > native.minY, bottom < native.maxY else { return native }
        var result = native
        result.size.height = bottom - native.minY
        return result
    }
    let index: TextBlockIndex
    private let visible: Set<Int>?

    init(_ index: TextBlockIndex, rows: [Int]? = nil) {
        self.index = index
        visible = rows.map { Set($0) }
    }

    struct Gap: Equatable {
        let left: UUID
        let right: UUID
        let offset: Int
        var objectPair = false

        func matches(_ index: TextBlockIndex) -> Bool {
            guard !objectPair else { return false }
            let row = index.index(at: offset)
            return row > 0 && index.starts[row] == offset &&
                index.blocks[row - 1].id == left && index.blocks[row].id == right
        }
    }

    func gap(before row: Int) -> Gap? {
        guard row > 0, index.blocks.indices.contains(row),
              visible?.contains(row) != false, visible?.contains(row - 1) != false,
              index.blocks[row - 1].content != .pageBreak, index.blocks[row].content != .pageBreak
        else { return nil }
        return Gap(left: index.blocks[row - 1].id, right: index.blocks[row].id, offset: index.starts[row])
    }

    /// Only the final fragment above and first below can form a gap.
    /// Never use the large whitespace reserved by a wrapping or anchored object.
    @MainActor func gap(at point: CGPoint, in view: UITextView) -> Gap? {
        guard view.bounds.contains(point), index.length == view.textStorage.length,
              let position = view.closestPosition(to: point) else { return nil }
        let near = index.index(at: view.offset(from: view.beginningOfDocument, to: position))
        let local = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
        let layout = view.layoutManager
        let container = view.textContainer
        guard local.x >= 0, local.x < container.size.width,
              !container.exclusionPaths.contains(where: { $0.contains(local) }) else { return nil }
        func fragment(_ offset: Int) -> CGRect {
            if offset == index.length { return layout.extraLineFragmentRect }
            let glyph = layout.glyphIndexForCharacter(at: offset)
            guard glyph < layout.numberOfGlyphs else { return .null }
            return layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        for row in [near, near + 1] {
            guard let pair = gap(before: row) else { continue }
            let upper = fragment(pair.offset - 1)
            let lower = fragment(pair.offset)
            guard upper.height > 0, lower.height > 0, local.y < lower.minY else { continue }
            // The newline can inherit the next paragraph's font. Use the
            // first caret of the upper line and cap the band to its padding.
            var line = NSRange()
            let glyph = layout.glyphIndexForCharacter(at: pair.offset - 1)
            _ = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &line)
            let start = layout.characterIndexForGlyph(at: line.location)
            guard let position = view.position(from: view.beginningOfDocument, offset: start) else { continue }
            let bottom = view.caretRect(for: position).maxY - view.textContainerInset.top
            let edge = max(bottom, lower.minY - Self.spacing)
            guard local.y >= edge, !container.exclusionPaths.contains(where: {
                let rect = $0.bounds
                return local.x >= rect.minX && local.x <= rect.maxX && rect.maxY > edge && rect.minY < lower.minY
            }) else { continue }
            return pair
        }
        return nil
    }

    static func complete(_ range: NSRange, in text: NSString) -> Bool {
        guard range.location >= 0, range.location <= text.length, range.length >= 0,
              range.length <= text.length - range.location else { return false }
        return [range.location, NSMaxRange(range)].allSatisfy { i in
            i == text.length || text.rangeOfComposedCharacterSequence(at: i).location == i
        }
    }

    /// Called only for a prospective deletion/replacement. The outline may
    /// hide descendants, but selecting text inside one expanded child is safe.
    func impact(_ range: NSRange, in rich: NSAttributedString, anchors: [UUID: Int],
                folded: Set<UUID>) -> String? {
        guard range.length > 0, index.length == rich.length else { return nil }
        var parts = [String]()
        let first = index.index(at: range.location)
        let last = index.index(at: NSMaxRange(range))
        if first < last {
            let blocks = index.blocks[first...last]
            if blocks.contains(where: { $0.kind != .paragraph || folded.contains($0.id) }) ||
                (visible != nil && (first...last).contains(where: { visible?.contains($0) == false })) {
                parts.append("This crosses a page or group boundary. Titles, nesting and folded content may change.")
            }
            if blocks.contains(where: { $0.content != nil }) {
                parts.append("Cards or page breaks may be removed.")
            }
        }
        if anchors.values.contains(where: { NSLocationInRange($0, range) }) {
            parts.append("Anchored objects will stay in the Doc but may move.")
        }
        rich.enumerateAttribute(.attachment, in: range) { value, _, stop in
            if value != nil {
                parts.append("Selected inline attachments will be removed.")
                stop.pointee = true
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Keeps explicit `.pageBreak` identities stable while typing at their boundaries.
enum DocsPageBreakTyping {
    enum Decision: Equatable {
        case replace(NSRange, String, caret: Int)
        case stay(caret: Int)
    }

    // UIKit sends a nonempty deletion range for a collapsed caret.
    static func targetsBoundary(range: NSRange, selection: NSRange, replacement: String,
                                in index: TextBlockIndex, text: NSString) -> Bool {
        guard selection.length == 0, index.length == text.length, !index.blocks.isEmpty,
              range.location >= 0, range.location <= text.length,
              range.length >= 0, range.length <= 2, NSMaxRange(range) <= text.length else { return false }
        let row = index.index(at: range.location)
        if replacement.isEmpty {
            return range.length > 0 && NSMaxRange(range) == selection.location &&
                index.blocks[row].content == .pageBreak && isSeparator(text.substring(with: range))
        }
        return range == selection && isSeparator(replacement) && row + 1 < index.blocks.count &&
            index.blocks[row + 1].content == .pageBreak
    }

    static func edit(range: NSRange, replacement: String, in index: TextBlockIndex, text: NSString,
                     visible: Set<Int>? = nil, protected: Set<Int> = [], marked: Bool = false) -> Decision? {
        guard !marked, index.length == text.length,
              range.location >= 0, range.length >= 0, NSMaxRange(range) <= text.length else { return nil }
        if replacement.isEmpty {
            return backspace(range, in: index, text: text, visible: visible, protected: protected)
        }
        if isSeparator(replacement) {
            return returnKey(range, replacement: replacement, in: index, text: text,
                             visible: visible, protected: protected)
        }
        return nil
    }

    private static func returnKey(_ range: NSRange, replacement: String, in index: TextBlockIndex,
                                  text: NSString, visible: Set<Int>?, protected: Set<Int>) -> Decision? {
        guard range.length == 0, range.location <= text.length else { return nil }
        let row = index.index(at: range.location)
        guard row + 1 < index.blocks.count, index.blocks[row + 1].content == .pageBreak else { return nil }
        guard index.blocks[row].content == nil else { return nil }
        let rowRange = index.range(row)
        let slice = text.substring(with: rowRange)
        guard let terminator = terminatorLength(of: slice), terminator > 0 else { return nil }
        guard range.location == NSMaxRange(rowRange) - terminator else { return nil }
        guard index.blocks[row].kind == .paragraph,
              index.blocks[row].depth == index.blocks[row + 1].depth,
              isVisible(row, visible), isVisible(row + 1, visible),
              !protected.contains(row), !protected.contains(row + 1),
              !slice.contains("\u{FFFC}") else { return .stay(caret: range.location) }
        // A CR immediately before an existing LF becomes one CRLF on reopen.
        // Keep the new paragraph distinct from the break owner's separator.
        let inserted = replacement == "\r" && text.character(at: range.location) == 10 ? "\n" : replacement
        return .replace(NSRange(location: range.location, length: 0), inserted,
                        caret: range.location + inserted.utf16.count)
    }

    private static func backspace(_ range: NSRange, in index: TextBlockIndex, text: NSString,
                                  visible: Set<Int>?, protected: Set<Int>) -> Decision? {
        guard range.length > 0, isSeparator(text.substring(with: range)) else { return nil }
        let left = index.index(at: range.location)
        let right = index.index(at: NSMaxRange(range))
        guard left != right, index.blocks.indices.contains(left), index.blocks.indices.contains(right),
              index.blocks[left].content == .pageBreak,
              index.starts[right] == NSMaxRange(range) else { return nil }
        let rightRange = index.range(right)
        let rightSlice = text.substring(with: rightRange)
        let stay = Decision.stay(caret: index.starts[right])
        guard index.blocks[right].kind == .paragraph, index.blocks[right].content == nil,
              rightSlice.isEmpty || isSeparator(rightSlice) else { return stay }
        guard isVisible(left, visible), isVisible(right, visible),
              index.blocks[left].depth == index.blocks[right].depth,
              !protected.contains(left), !protected.contains(right),
              !rightSlice.contains("\u{FFFC}") else { return stay }
        let next = right + 1
        guard index.blocks.indices.contains(next), isVisible(next, visible),
              index.blocks[next].kind == .paragraph, index.blocks[next].content == nil,
              index.blocks[next].depth == index.blocks[right].depth,
              !protected.contains(next),
              !text.substring(with: index.range(next)).contains("\u{FFFC}") else { return stay }
        guard !rightSlice.isEmpty, let terminator = terminatorLength(of: rightSlice),
              terminator == rightRange.length else { return stay }
        return .replace(NSRange(location: rightRange.location, length: terminator), "",
                        caret: rightRange.location)
    }

    private static func isVisible(_ row: Int, _ visible: Set<Int>?) -> Bool {
        visible?.contains(row) != false
    }

    private static func isSeparator(_ value: String) -> Bool {
        value == "\n" || value == "\r" || value == "\r\n" || value == "\u{2029}"
    }

    private static func terminatorLength(of slice: String) -> Int? {
        if slice.hasSuffix("\r\n") { return 2 }
        if slice.hasSuffix("\n") || slice.hasSuffix("\r") || slice.hasSuffix("\u{2029}") { return 1 }
        return nil
    }
}

enum DocsBodyAction: String, CaseIterable {
    case select = "Select Block"
    case below = "Insert Below"
    case choose = "New Cell Block – Choose Type"
}

struct DocsEditWarning: Identifiable {
    let id = UUID()
    let message: String
    let apply: () -> Void
}

/// Let UIKit own tap timing, movement thresholds and cancellation. A tap on
/// a word followed by one in the gap (or vice versa) is never an insertion.
@MainActor
final class DocsGapTap: UITapGestureRecognizer {
    struct Target: Equatable {
        let gap: DocsTextBoundaries.Gap
        let owner: UUID
        let revision: Int
        let width: CGFloat
        let edit: Int
    }

    var resolve: ((CGPoint) -> Target?)?
    private(set) var first: Target?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, let point = touches.first?.location(in: view),
              let target = resolve?(point), first == nil || first == target else {
            state = .failed
            return
        }
        first = target
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let first, let point = touches.first?.location(in: view), resolve?(point) == first else {
            state = .failed
            return
        }
        super.touchesEnded(touches, with: event)
    }

    @objc func interrupt(_ notification: Notification) {
        isEnabled = false
        isEnabled = true
    }

    override func reset() {
        first = nil
        super.reset()
    }
}

struct DocsImageDraft {
    let note: UUID
    let original: VeritasImageObject
    let resize: Bool
    let startY: Double
    let marginBound: Bool
    var photoPoint: CGPoint?
    var liftedPhoto: UIImage?
    var landing: DocsPhotoRows.Landing?
    var rect: RectD

    init(note: UUID, image: VeritasImageObject, resize: Bool, startY: Double, marginBound: Bool = false) {
        self.note = note
        original = image
        self.resize = resize
        self.startY = startY
        self.marginBound = marginBound
        rect = image.rect
    }

    mutating func update(_ translation: CGSize, width: Double) {
        let base = original.rect
        guard translation != .zero else { rect = base; return }
        if resize {
            let aspect = max(0.25, base.height / max(base.width, 1))
            let maxWidth = marginBound ? width : (width - base.x)
            rect.width = max(90, min(maxWidth, base.width + Double(translation.width)))
            rect.height = max(65, rect.width * aspect)
            if marginBound { rect.x = 0 }
        } else {
            rect.x = marginBound ? 0 : max(0, min(width - base.width, base.x + Double(translation.width)))
            rect.y = max(4, startY + Double(translation.height))
        }
    }

    func destination(in document: VeritasDocument) -> Int? {
        guard document.id == note, document.layoutMode == .textDocument, !original.isLocked,
              rect != original.rect else { return nil }
        return document.images.firstIndex(of: original)
    }
}
