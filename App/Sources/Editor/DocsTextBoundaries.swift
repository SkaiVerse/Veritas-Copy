import UIKit
import UIKit.UIGestureRecognizerSubclass
import DocumentModel

/// TextKit always addresses the full UTF-16 body. A projected list (a page
/// or folded outline) must never turn two distant rows into neighbors.
struct DocsTextBoundaries {
    static let spacing: CGFloat = 12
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

        func matches(_ index: TextBlockIndex) -> Bool {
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
            // Some typesetters include the spacing in the upper fragment.
            // Bound the usable band by both the caret and the reserved space.
            // The newline caret can inherit the next paragraph's font and
            // baseline. Measure the last drawn run on the upper line instead.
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
    var rect: RectD

    init(note: UUID, image: VeritasImageObject, resize: Bool, startY: Double) {
        self.note = note
        original = image
        self.resize = resize
        self.startY = startY
        rect = image.rect
    }

    mutating func update(_ translation: CGSize, width: Double) {
        let base = original.rect
        guard translation != .zero else { rect = base; return }
        if resize {
            let aspect = max(0.25, base.height / max(base.width, 1))
            rect.width = max(90, min(width - base.x, base.width + Double(translation.width)))
            rect.height = max(65, rect.width * aspect)
        } else {
            rect.x = max(0, min(width - base.width, base.x + Double(translation.width)))
            rect.y = max(4, startY + Double(translation.height))
        }
    }

    func destination(in document: VeritasDocument) -> Int? {
        guard document.id == note, document.layoutMode == .textDocument, !original.isLocked,
              rect != original.rect else { return nil }
        return document.images.firstIndex(of: original)
    }
}
