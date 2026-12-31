import UIKit
import DocumentModel

/// Display candidates refer to the original TextKit UTF-16 offsets. Only
/// complete modern delimiters qualify. Ordinary currency remains ordinary text.
struct DocsInlineMath {
    let range: NSRange
    let source: String

    private static let expression = try! NSRegularExpression(
        pattern: #"(?<![\\$])\$\$([^\s$](?:[^$\r\n\u2028\u2029]{0,254}[^\s$])?)\$\$(?!\$)"#)

    static func candidates(_ rich: NSAttributedString, index: TextBlockIndex, visible: NSRange,
                           selection: NSRange?) -> [Self] {
        guard rich.length == index.length, visible.location >= 0, visible.location < rich.length,
              visible.length > 0, visible.length <= rich.length - visible.location else { return [] }
        let text = rich.string as NSString
        guard text.range(of: "$$", options: .literal, range: visible).location != NSNotFound else { return [] }
        let first = index.index(at: visible.location)
        let last = index.index(at: NSMaxRange(visible) - 1)
        var candidates = [Self]()
        for row in first...last {
            let block = index.blocks[row]
            let span = index.range(row)
            guard block.kind == .paragraph, block.content == nil, span.length <= 4096,
                  text.range(of: "$$", options: .literal, range: span).location != NSNotFound else { continue }
            // Do not guess which part of a Markdown code span is prose.
            if text.range(of: "\u{60}", options: .literal, range: span).location != NSNotFound { continue }
            for match in expression.matches(in: rich.string, range: span) {
                let range = match.range
                guard NSIntersectionRange(visible, range) == range else { continue }
                if let selection {
                    if selection.length > 0, NSIntersectionRange(selection, range).length > 0 { continue }
                    if selection.length == 0, selection.location > range.location,
                       selection.location < NSMaxRange(range) { continue }
                }
                var protected = false
                rich.enumerateAttributes(in: range) { attrs, _, stop in
                    let font = attrs[.font] as? UIFont
                    if attrs[.link] != nil || attrs[.attachment] != nil ||
                        font?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true {
                        protected = true
                        stop.pointee = true
                    }
                }
                guard !protected else { continue }
                let source = text.substring(with: match.range(at: 1))
                guard source.utf16.count <= 256, !source.contains("\\begin") else { continue }
                candidates.append(Self(range: range, source: source))
                if candidates.count == 24 { return candidates }
            }
        }
        return candidates
    }
}
