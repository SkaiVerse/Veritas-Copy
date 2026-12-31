import UIKit
import DocumentModel

/// Ranges are UTF-16 and transient. Resolve saved hits by root, block and ordinal.
struct DocsTagToken: Equatable, Sendable {
    let block: UUID
    let row: Int
    let ordinal: Int
    let range: NSRange
    let name: String
    var key: String { Self.normalize(name) }
    static func normalize(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}

struct DocsTagEdit: Equatable {
    let owner: UUID
    let revision: Int
    let edit: Int
    let token: DocsTagToken
    let tapped: Bool
}

enum DocsInlineTags {
    private static let namePattern = #"[\p{L}\p{N}_][\p{L}\p{N}\p{M}_]*(?:[-/+][\p{L}\p{N}_][\p{L}\p{N}\p{M}_]*)*"#
    private static let token = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}\p{M}_/#\\@&=%?])"# + "#(" + namePattern + ")?")
    private static let excluded = try! NSRegularExpression(
        pattern: #"(?i)(?:\b[a-z][a-z0-9+.-]*://|\bwww\.)\S+|\$\$[^$\r\n]*\$\$|\$[^$\r\n]*\$|\]\([^\r\n)]*\)"#)
    private static let markers = try! NSRegularExpression(pattern: #"#|~~~|\$\$|\x60{3}"#)
    private static let validName = try! NSRegularExpression(pattern: "^" + namePattern + "\\z")

    static func valid(_ name: String) -> Bool {
        validName.firstMatch(in: name, range: NSRange(location: 0, length: name.utf16.count)) != nil
    }

    /// Match equal-length backtick runs so double/triple code spans hide their
    /// whole contents, including literal shorter backtick runs inside them.
    private static func inlineCodeRanges(in line: String) -> [NSRange] {
        let units = Array(line.utf16)
        var ranges = [NSRange]()
        var i = 0
        while i < units.count {
            guard units[i] == 96 else { i += 1; continue }
            var run = 0
            while i + run < units.count && units[i + run] == 96 { run += 1 }
            var j = i + run
            var close: Int?
            while j < units.count {
                if units[j] == 10 || units[j] == 13 { break }
                if units[j] == 96 {
                    var next = 0
                    while j + next < units.count && units[j + next] == 96 { next += 1 }
                    if next == run { close = j + next; break }
                    j += next
                } else { j += 1 }
            }
            let end = close ?? j
            if end > i { ranges.append(NSRange(location: i, length: end - i)) }
            i = max(i + 1, end)
        }
        return ranges
    }

    static func scan(_ text: String, index: TextBlockIndex, rich: NSAttributedString? = nil,
                     caret: Int? = nil) -> [DocsTagToken] {
        guard index.length == text.utf16.count, text.contains("#") else { return [] }
        let ns = text as NSString
        var fence: String?
        var result = [DocsTagToken]()
        // Only materialize lines with a tag or a fence. A fence with no tags
        // still controls how later paragraphs are interpreted.
        var candidates = IndexSet()
        markers.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            if let match { candidates.insert(index.index(at: match.range.location)) }
        }
        for row in candidates {
            let block = index.blocks[row]
            guard block.content == nil else { continue }
            let range = index.range(row)
            let line = ns.substring(with: range)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let active = fence {
                if trimmed.hasPrefix(active) { fence = nil }
                continue
            }
            if let marker = ["\u{60}\u{60}\u{60}", "~~~", "$$"].first(where: { trimmed.hasPrefix($0) }) {
                let closed = String(trimmed.dropFirst(marker.count)).contains(marker)
                if !closed { fence = marker }
                // A closed inline formula at the beginning of a sentence
                // must not hide tags that follow its closing delimiter.
                if !closed || marker != "$$" { continue }
            }
            guard line.contains("#"), !trimmed.hasPrefix("=") else { continue }
            let local = NSRange(location: 0, length: line.utf16.count)
            let skips = excluded.matches(in: line, range: local).map(\.range) + inlineCodeRanges(in: line)
            var counts = [String: Int]()
            for hit in token.matches(in: line, range: local) {
                let start = range.location + hit.range.location
                let full = NSRange(location: start, length: hit.range.length)
                guard !skips.contains(where: { NSIntersectionRange($0, hit.range).length > 0 }) else { continue }
                if let rich, rich.length == ns.length {
                    var linked = false
                    rich.enumerateAttribute(.link, in: full) { value, _, stop in
                        if value != nil { linked = true; stop.pointee = true }
                    }
                    if linked { continue }
                }
                let name = String(ns.substring(with: full).dropFirst())
                guard !name.isEmpty || caret == start + 1 else { continue }
                let key = DocsTagToken.normalize(name)
                let ordinal = counts[key, default: 0]
                counts[key] = ordinal + 1
                result.append(.init(block: block.id, row: row, ordinal: ordinal, range: full, name: name))
            }
        }
        return result
    }
}

/// Paint behind glyphs. No attachment, link or custom attribute enters RTF.
@MainActor
final class DocsTagDecoration {
    private let layer = CAShapeLayer()
    private var tokens = [DocsTagToken]()
    private var rectangles = [(CGRect, DocsTagToken)]()

    func clear() {
        layer.removeFromSuperlayer()
        tokens.removeAll()
        rectangles.removeAll()
    }

    func refresh(_ view: UITextView, index: TextBlockIndex, flow: DocsPageFlow) {
        let body = view.textStorage
        guard body.string.contains("#"), body.length == index.length else { clear(); return }
        tokens = DocsInlineTags.scan(body.string, index: index, rich: body)
        let path = UIBezierPath()
        let manager = view.layoutManager
        rectangles.removeAll(keepingCapacity: true)
        for tag in tokens where flow.allows(tag.range, in: index) {
            let glyphs = manager.glyphRange(forCharacterRange: tag.range, actualCharacterRange: nil)
            manager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                            in: view.textContainer) { rect, _ in
                let box = rect.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
                self.rectangles.append((box, tag))
                path.append(UIBezierPath(roundedRect: box.insetBy(dx: -1, dy: 0), cornerRadius: 5))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.superlayer !== view.layer { view.layer.insertSublayer(layer, at: 0) }
        layer.frame = view.bounds
        layer.fillColor = view.tintColor.withAlphaComponent(0.16).cgColor
        layer.path = path.cgPath
        CATransaction.commit()
    }

    func hit(_ point: CGPoint) -> DocsTagToken? {
        rectangles.first { $0.0.contains(point) }?.1
    }

    func completion(in view: UITextView, index: TextBlockIndex) -> DocsTagToken? {
        let caret = view.selectedRange
        guard caret.length == 0, caret.location > 0, caret.location <= view.textStorage.length,
              view.markedTextRange == nil else { return nil }
        if let tag = tokens.first(where: { NSMaxRange($0.range) == caret.location }) { return tag }
        guard (view.textStorage.string as NSString).character(at: caret.location - 1) == 35 else { return nil }
        return DocsInlineTags.scan(view.textStorage.string, index: index, rich: view.textStorage, caret: caret.location)
            .first { NSMaxRange($0.range) == caret.location }
    }
}
