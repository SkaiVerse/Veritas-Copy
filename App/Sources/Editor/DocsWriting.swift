import UIKit
import UniformTypeIdentifiers
import DocumentModel

/// Keep one chronological suffix. An evicted snapshot must never leave a
/// timeline marker that would consume a newer edit of the same kind.
struct DocsHistoryWindow {
    var timeline: [TextDocUndoSource] = []
    var documents = 0
    var text = 0

    init(_ sources: [TextDocUndoSource], documents sizes: [Int], text runs: [Int],
         limit: Int = veritasUndoHistoryLimit, budget: Int = veritasUndoMemoryBudgetBytes) {
        var remaining = budget
        for source in sources.reversed() {
            guard timeline.count < limit else { break }
            let bytes: Int
            switch source {
            case .document:
                guard documents < sizes.count else { continue }
                bytes = sizes[sizes.count - 1 - documents]
            case .text:
                guard text < runs.count else { continue }
                bytes = runs[runs.count - 1 - text]
            }
            guard timeline.isEmpty || bytes <= remaining else { break }
            remaining -= bytes
            timeline.append(source)
            if source == .document { documents += 1 } else { text += 1 }
        }
        timeline.reverse()
    }
}

enum DocsList: String, CaseIterable {
    case task = "Todo List", bullet = "Bullet List", number = "Numbered List", plain = "No List"
}

struct DocsMarker {
    let kind: DocsList
    let text: String
    let number: Int

    init(_ line: String) {
        number = Int(line.prefix(while: { $0.isASCII && $0.isNumber }).prefix(8)) ?? 0
        if line.hasPrefix("○ ") || line.hasPrefix("☑ ") {
            kind = .task
            text = String(line.prefix(2))
        } else if line.hasPrefix("• ") || line.hasPrefix("- ") {
            kind = .bullet
            text = String(line.prefix(2))
        } else if number > 0 && line.hasPrefix("\(number). ") {
            kind = .number
            text = "\(number). "
        } else {
            kind = .plain
            text = ""
        }
    }

    var next: String {
        switch kind {
        case .plain: return ""
        case .task: return "○ "
        case .bullet: return text
        case .number: return "\(number + 1). "
        }
    }
}

enum DocsTypedDivider {
    case rule(DocsRule), threeDots

    init?(_ token: String) {
        switch token {
        case "---": self = .rule(.regular)
        case "=--": self = .rule(.strong)
        case ".--": self = .rule(.dotted)
        case "..-": self = .threeDots
        default: return nil
        }
    }

    @MainActor
    func rendered(dark: Bool, width: CGFloat, pageRule: TextPageStyle.SeparatorStyle?,
                  body: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let result: NSMutableAttributedString
        switch self {
        case .rule(let style):
            let divider = VeritasDividerAttachment(isDark: dark, width: width, rule: style, separatorOverride: pageRule)
            result = NSMutableAttributedString(attachment: divider)
            result.addAttribute(.font, value: UIFont.systemFont(ofSize: 15.5), range: NSRange(location: 0, length: 1))
        case .threeDots:
            // Standard rich text preserves the ornament on earlier clients
            // without changing the five legacy divider tokens.
            let centered = NSMutableParagraphStyle()
            centered.alignment = .center
            var attrs = body
            attrs[.paragraphStyle] = centered
            result = NSMutableAttributedString(string: "·   ·   ·", attributes: attrs)
        }
        result.append(NSAttributedString(string: "\n", attributes: body))
        return result
    }
}

/// Space commits a paragraph prefix. Decimal prefixes are already
/// native DocsMarker text, including explicit starts above one.
enum DocsLineShortcut {
    case heading(TextDocBlockStyle), marker(String), quote

    init?(_ prefix: String) {
        switch prefix {
        case "#": self = .heading(.heading1)
        case "##": self = .heading(.heading2)
        case "###": self = .heading(.heading3)
        case "####": self = .heading(.heading4)
        case "-", "*": self = .marker("• ")
        case "[]", "x": self = .marker("○ ")
        case "[x]": self = .marker("☑ ")
        case ">", "|": self = .quote
        default: return nil
        }
    }
}

enum DocsInlineCode {
    @MainActor static func font(from original: UIFont, restoring body: UIFont? = nil) -> UIFont {
        let size = original.pointSize
        let base = body?.withSize(size) ?? UIFont(name: "Menlo-Regular", size: size)
            ?? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let emphasis = original.fontDescriptor.symbolicTraits.intersection([.traitBold, .traitItalic])
        let traits = base.fontDescriptor.symbolicTraits.union(emphasis)
        let descriptor = base.fontDescriptor.withSymbolicTraits(traits) ?? base.fontDescriptor
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// Match only the run completed by this keystroke. Never search another
/// line or consume the first closing star of a bold or bold-italic span.
struct DocsInlineShortcut {
    enum Style: Equatable { case italic, bold, both, strike, highlight, code, link(URL) }
    let style: Style
    let source: NSRange
    let body: NSRange

    init?(text: NSString, from start: Int, caret: Int, typed: String) {
        guard let mark = typed.first, typed.count == 1, "*_~:=`)".contains(mark),
              start >= 0, caret > start, caret <= text.length else { return nil }
        let prefix = text.substring(with: NSRange(location: start, length: caret - start))
        if mark == ")" {
            guard let split = prefix.range(of: "](", options: .backwards),
                  let opening = prefix[..<split.lowerBound].lastIndex(of: "[") else { return nil }
            let prior = prefix[..<opening]
            let label = prefix[prefix.index(after: opening)..<split.lowerBound]
            let destination = String(prefix[split.upperBound...])
            guard prior.last != "!", prior.last != "[",
                  prior.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2),
                  !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !label.contains(where: { $0.isNewline || $0 == "]" || $0 == "\u{FFFC}" }),
                  !destination.contains(where: { $0.isWhitespace || $0 == "\\" || $0 == "\u{FFFC}" }),
                  let url = URL(string: destination), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "mailto"].contains(scheme),
                  scheme == "mailto" ? !url.path.isEmpty : url.host?.isEmpty == false else { return nil }
            var depth = 0
            for character in destination {
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                guard depth >= 0 else { return nil }
            }
            guard depth == 0 else { return nil }
            let location = start + prior.utf16.count
            source = NSRange(location: location, length: caret - location)
            body = NSRange(location: location + 1, length: label.utf16.count)
            style = .link(url)
            return
        }
        let count = 1 + prefix.reversed().prefix(while: { $0 == mark }).count
        switch (mark, count) {
        case ("*", 1), ("_", 1): style = .italic
        case ("*", 2), ("_", 2): style = .bold
        case ("*", 3), ("_", 3): style = .both
        case ("~", 2): style = .strike
        case ("=", 2), (":", 2): style = .highlight
        case ("`", 1): style = .code
        default: return nil
        }
        let beforeClose = prefix.dropLast(count - 1)
        guard let last = beforeClose.lastIndex(of: mark) else { return nil }
        let inner = beforeClose[beforeClose.index(after: last)...]
        let head = beforeClose[...last]
        guard !inner.isEmpty, inner.first?.isWhitespace == false, inner.last?.isWhitespace == false,
              !inner.contains(where: { $0.isNewline || $0 == "\u{FFFC}" }),
              head.reversed().prefix(while: { $0 == mark }).count == count else { return nil }
        let preceding = head.dropLast(count)
        guard preceding.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2),
              preceding.last?.isLetter != true, preceding.last?.isNumber != true,
              inner.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2) else { return nil }
        let opening = start + preceding.utf16.count
        source = NSRange(location: opening, length: caret - opening)
        body = NSRange(location: opening + count, length: inner.utf16.count)
    }

    @MainActor
    func formatted(_ storage: NSAttributedString, dark: Bool, fallback: UIFont) -> NSAttributedString? {
        guard NSMaxRange(source) <= storage.length else { return nil }
        var protected = false
        storage.enumerateAttributes(in: source) { attrs, _, stop in
            if attrs[.link] != nil || attrs[.attachment] != nil { protected = true; stop.pointee = true }
        }
        guard !protected else { return nil }
        let result = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: body))
        storage.enumerateAttributes(in: body) { attrs, run, _ in
            let range = NSRange(location: run.location - body.location, length: run.length)
            let font = attrs[.font] as? UIFont ?? fallback
            switch style {
            case .link(let url):
                result.addAttribute(.link, value: url, range: range)
            case .strike:
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .highlight:
                result.addAttribute(.backgroundColor, value: DocsHighlight.yellow.color(dark: dark), range: range)
            case .code:
                let mono = DocsInlineCode.font(from: font)
                result.addAttribute(.font, value: mono, range: range)
            case .italic, .bold, .both:
                var traits = font.fontDescriptor.symbolicTraits
                if style != .italic { traits.insert(.traitBold) }
                if style != .bold { traits.insert(.traitItalic) }
                guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else {
                    protected = true
                    return
                }
                result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: font.pointSize), range: range)
            }
        }
        return protected ? nil : result
    }
}

/// Apply prefixes separately so TextKit reports each offset change to the
/// existing block and object trackers. Number only the adjoining list run.
enum DocsLists {
    static let step: CGFloat = 24

    static func contentRange(_ selected: TextBlockSelection, in snapshot: TextBlockSnapshot) -> NSRange {
        let first = snapshot.index.starts[selected.first]
        var end = NSMaxRange(snapshot.index.range(selected.range.upperBound - 1))
        let text = snapshot.rich.string as NSString
        let lastStart = snapshot.index.starts[selected.range.upperBound - 1]
        while end > lastStart && [10, 13, 0x2029].contains(Int(text.character(at: end - 1))) {
            end -= 1
        }
        return NSRange(location: first, length: end - first)
    }

    static func rows(_ index: TextBlockIndex, _ range: NSRange) -> ClosedRange<Int> {
        index.index(at: range.location)...index.index(at: range.location + max(0, range.length - 1))
    }

    static func depth(_ paragraph: NSParagraphStyle?) -> Int {
        let indent = paragraph?.firstLineHeadIndent ?? 0
        return Int(max(0, min(8, (indent / step).rounded())))
    }

    static func set(_ depth: Int, on style: NSMutableParagraphStyle) {
        style.firstLineHeadIndent = CGFloat(min(8, max(0, depth))) * step
        style.headIndent = style.firstLineHeadIndent
    }

    static func apply(_ storage: NSMutableAttributedString, index: TextBlockIndex, selection: NSRange,
                      kind: DocsList? = nil, indent: Int = 0, toggle: Bool = true,
                      typing: inout [NSAttributedString.Key: Any]) -> NSRange {
        let selected = rows(index, selection)
        let ns = storage.string as NSString
        func marker(_ i: Int) -> DocsMarker {
            let range = index.range(i)
            return DocsMarker(ns.substring(with: NSRange(location: range.location, length: min(12, range.length))))
        }
        let remove = toggle && kind != nil && selected.allSatisfy { marker($0).kind == kind }
        var first = selected.lowerBound, last = selected.upperBound
        while first > 0 && marker(first - 1).kind != .plain { first -= 1 }
        while last + 1 < index.blocks.count && marker(last + 1).kind != .plain { last += 1 }
        var counts = [Int: Int]()
        var delta = 0
        var start = selection.location, end = NSMaxRange(selection)
        for i in first...last {
            let original = index.range(i)
            let loc = original.location + delta
            let attrs = loc < storage.length ? storage.attributes(at: loc, effectiveRange: nil) : typing
            let old = DocsMarker((storage.string as NSString).substring(with: NSRange(location: loc, length: min(12, original.length))))
            let active = selected.contains(i) && attrs[.attachment] == nil && index.blocks[i].content == nil
            let next: DocsList = active ? (remove ? .plain : kind ?? old.kind) : old.kind
            let para = (attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            if active && indent != 0 {
                set(depth(para) + indent, on: para)
                if original.length > 0 { storage.addAttribute(.paragraphStyle, value: para, range: NSRange(location: loc, length: original.length)) }
                if i == selected.lowerBound { typing[.paragraphStyle] = para }
            }
            let level = depth(para)
            counts = counts.filter { $0.key <= level }
            let markerText: String
            switch next {
            case .number:
                let keepStart = i == first && old.kind == .number && !(active && indent != 0)
                let value = keepStart ? old.number : (counts[level] ?? 0) + 1
                counts[level] = value
                markerText = "\(value). "
            case .task: markerText = old.kind == .task ? old.text : "○ "
            case .bullet: markerText = old.kind == .bullet ? old.text : "• "
            case .plain: markerText = ""
            }
            if next != .number { counts[level] = nil }
            guard i >= selected.lowerBound, markerText != old.text, active || old.kind == .number else { continue }
            let oldLength = old.text.utf16.count, newLength = markerText.utf16.count
            if old.text == "☑ " {
                storage.removeAttribute(.strikethroughStyle, range: NSRange(location: loc, length: original.length))
            }
            var clean = attrs
            for key in [NSAttributedString.Key.link, .underlineStyle, .strikethroughStyle, .attachment] { clean[key] = nil }
            clean[.paragraphStyle] = para
            storage.replaceCharacters(in: NSRange(location: loc, length: oldLength),
                                      with: NSAttributedString(string: markerText, attributes: clean))
            func move(_ p: Int) -> Int {
                if p < loc { return p }
                return max(loc + newLength, p + newLength - oldLength)
            }
            if i <= selected.upperBound {
                start = move(start)
                end = move(end)
            }
            delta += newLength - oldLength
        }
        return NSRange(location: start, length: end - start)
    }
}

/// Only portable visual properties. Never copy link targets, tasks, text,
/// paragraph identity, attachments or a source note's list number.
struct DocsFormat {
    static let keys: [NSAttributedString.Key] = [.font, .foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle]
    let attributes: [NSAttributedString.Key: Any]
    let list: DocsList
    let alignment: NSTextAlignment
    let focus: Bool

    init(_ source: [NSAttributedString.Key: Any], line: String, focus: Bool) {
        var style = source.filter { Self.keys.contains($0.key) }
        if source[.link] != nil {
            style[.underlineStyle] = nil
            style[.foregroundColor] = nil
        }
        let marker = DocsMarker(line)
        if marker.text == "☑ " { style[.strikethroughStyle] = nil }
        attributes = style
        list = marker.kind
        alignment = (source[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural
        self.focus = focus
    }

    func paste(into rich: NSMutableAttributedString, range: NSRange) {
        rich.enumerateAttributes(in: range, options: .reverse) { run, part, _ in
            guard run[.attachment] == nil else { return }
            for key in Self.keys {
                if run[.link] != nil && (key == .foregroundColor || key == .underlineStyle) { continue }
                if let value = attributes[key] { rich.addAttribute(key, value: value, range: part) }
                else { rich.removeAttribute(key, range: part) }
            }
        }
    }
}

enum DocsCopy: String, CaseIterable {
    case plain = "Plain Text", markdown = "Markdown", html = "HTML", rtf = "RTF"

    @MainActor func payload(_ source: NSAttributedString) throws -> [String: Any] {
        let rich = NSMutableAttributedString(attributedString: source)
        rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length), options: .reverse) { item, span, _ in
            if item is VeritasDividerAttachment { rich.replaceCharacters(in: span, with: "---") }
        }
        let span = NSRange(location: 0, length: rich.length)
        switch self {
        case .plain: return [UTType.utf8PlainText.identifier: rich.string]
        case .rtf, .html:
            let type: NSAttributedString.DocumentType = self == .html ? .html : .rtf
            let data = try rich.data(from: span, documentAttributes: [.documentType: type])
            return [(self == .html ? UTType.html : UTType.rtf).identifier: data]
        case .markdown:
            var output = ""
            rich.enumerateAttributes(in: span) { attrs, part, _ in
                let text = (rich.string as NSString).substring(with: part)
                let traits = (attrs[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
                output += text.components(separatedBy: "\n").map { value -> String in
                    guard !value.isEmpty else { return "" }
                    var run = value
                    if traits.contains(.traitMonoSpace) { run = "\u{60}" + run + "\u{60}" }
                    if traits.contains(.traitBold) { run = "**" + run + "**" }
                    if traits.contains(.traitItalic) { run = "*" + run + "*" }
                    if (attrs[.strikethroughStyle] as? Int ?? 0) != 0 { run = "~~" + run + "~~" }
                    if let url = attrs[.link] { run = "[\(run)](\(url))" }
                    return run
                }.joined(separator: "\n")
            }
            return [UTType.utf8PlainText.identifier: output, "net.daringfireball.markdown": Data(output.utf8)]
        }
    }
}

public enum DocsRule: String, CaseIterable {
    case dotted = "Dotted", regular = "Regular", strong = "Strong", dashed = "Dashed", pattern = "Pattern"
    var token: String {
        self == .regular ? "[[VERITAS_DIVIDER]]" : "[[VERITAS_DIVIDER_\(rawValue.uppercased())]]"
    }
    var preview: String {
        switch self {
        case .dotted: return "· · · · ·"
        case .regular: return "────"
        case .strong: return "━━━━"
        case .dashed: return "– – – –"
        case .pattern: return "◆ ◆ ◆"
        }
    }
    static func plain(_ text: String) -> String {
        allCases.reduce(text) { $0.replacingOccurrences(of: $1.token, with: "---") }
    }
}

enum DocsPaste {
    // Mirror DocsWritingBoundary.edit without stripping links or rich runs.
    static func normalizedLines(_ source: NSAttributedString) -> NSAttributedString {
        guard source.string.utf16.contains(13) else { return source }
        let result = NSMutableAttributedString(attributedString: source)
        for token in ["\r\n", "\r"] {
            result.mutableString.replaceOccurrences(of: token, with: "\n", options: .literal,
                                                    range: NSRange(location: 0, length: result.length))
        }
        return result
    }

    static func automatic(_ ink: UIColor) -> Bool {
        if ink.isEqual(UIColor.label) { return true }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ink.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.95 else { return false }
        let high = max(r, g, b), low = min(r, g, b)
        // Preserve authored grays. RTF has no intent flag for literal black or white.
        return a == 1 && (high == 0 || low == 1)
    }

    static func prepare(_ source: NSAttributedString, paper: UIColor,
                        defaults: [NSAttributedString.Key: Any], match: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: source)
        let preferred = defaults[.foregroundColor] as? UIColor ?? .label
        let ink: UIColor = DocsFormat.contrast(preferred, paper) >= 4.5 ? preferred :
            (DocsFormat.contrast(.black, paper) > DocsFormat.contrast(.white, paper) ? .black : .white)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attrs, run, _ in
            guard attrs[.attachment] == nil else { return }
            if match || attrs[.font] == nil, let font = defaults[.font] {
                result.addAttribute(.font, value: font, range: run)
            }
            if match, let style = defaults[.paragraphStyle] {
                result.addAttribute(.paragraphStyle, value: style, range: run)
            }
            guard attrs[.link] == nil, attrs[.backgroundColor] == nil else { return }
            if let color = attrs[.foregroundColor] as? UIColor, !match, !automatic(color) { return }
            result.addAttribute(.foregroundColor, value: ink, range: run)
        }
        return result
    }
}

extension DocsFormat {
    static func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        func luminance(_ color: UIColor) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &alpha)
            func linear(_ value: Double) -> Double {
                let clamped = max(0, min(1, value))
                return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(Double(r)) + 0.7152 * linear(Double(g)) + 0.0722 * linear(Double(b))
        }
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
