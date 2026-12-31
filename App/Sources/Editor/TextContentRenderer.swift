import UIKit
import DocumentModel

enum TextContentRenderer {
    private static let literalSource = NSAttributedString.Key("VeritasLiteralSource")

    static func replaceDividers(in body: NSMutableAttributedString, with rule: NSAttributedString) {
        var remaining = NSRange(location: 0, length: body.length)
        while remaining.length > 0 {
            let text = body.string as NSString
            guard let range = DocsRule.allCases.map({ text.range(of: $0.token, options: .backwards, range: remaining) })
                .filter({ $0.location != NSNotFound }).max(by: { $0.location < $1.location }) else { break }
            guard range.location != NSNotFound else { break }
            remaining.length = range.location
            if body.attribute(literalSource, at: range.location, effectiveRange: nil) == nil {
                let token = text.substring(with: range)
                if let style = DocsRule.allCases.first(where: { $0.token == token }), style != .regular {
                    let attributes = rule.length > 0 ? rule.attributes(at: 0, effectiveRange: nil) : [:]
                    let count = style == .pattern ? 1 : 4
                    let value = "\n" + String(repeating: style.preview, count: count) + "\n"
                    body.replaceCharacters(in: range, with: NSAttributedString(string: value, attributes: attributes))
                } else {
                    body.replaceCharacters(in: range, with: rule)
                }
            }
        }
    }

    static func uiColor(_ color: DocsCodeColor) -> UIColor {
        UIColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    static func code(_ source: String, language: TextBlockContent.Language, dark: Bool) -> NSAttributedString {
        code(source, languageID: nil, fallback: language, themeID: nil, dark: dark)
    }

    static func code(_ source: String, languageID: String?, fallback: TextBlockContent.Language,
                     themeID: String?, dark: Bool) -> NSAttributedString {
        let resolvedLang = DocsCodeLanguage.resolved(id: languageID, fallback: fallback)
        let palette = DocsCodeTheme.resolved(id: themeID).palette(dark: dark)
        let text = NSMutableAttributedString(string: source, attributes: [
            literalSource: true,
            .font: UIFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: uiColor(palette.foreground)
        ])
        for (range, kind) in resolvedLang.tokens(source) {
            let color: DocsCodeColor
            switch kind {
            case .keyword: color = palette.keyword
            case .number: color = palette.number
            case .string: color = palette.string
            case .comment: color = palette.comment
            }
            text.addAttribute(.foregroundColor, value: uiColor(color), range: range)
        }
        return text
    }

    private struct Box {
        let width: CGFloat
        let above: CGFloat
        let below: CGFloat
        let draw: (CGPoint) -> Void
        var height: CGFloat { above + below }
    }

    private static func typeset(_ node: TextEquation.Node, size: CGFloat, color: UIColor) -> Box {
        let smaller = max(10, size * 0.76)
        switch node {
        case .text(let string):
            let font = UIFont(name: "TimesNewRomanPSMT", size: size) ?? UIFont.systemFont(ofSize: size)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let width = (string as NSString).size(withAttributes: attrs).width
            return Box(width: width + 1, above: font.ascender, below: -font.descender) { point in
                (string as NSString).draw(at: CGPoint(x: point.x, y: point.y - font.ascender), withAttributes: attrs)
            }
        case .row(let nodes):
            var boxes = [Box]()
            var index = 0
            while index < nodes.count {
                let node = nodes[index]
                if index + 1 < nodes.count, case .script(let a, let upper) = node,
                   case .script(let b, let secondUpper) = nodes[index + 1], upper != secondUpper {
                    // The scripts share one column, regardless of input order.
                    // Grow the gap for tall fractions instead of drawing over a sibling.
                    let top = typeset(upper ? a : b, size: smaller, color: color)
                    let bottom = typeset(upper ? b : a, size: smaller, color: color)
                    let extra = max(0, top.below + bottom.above + size * 0.1 - size * 0.76) / 2
                    let rise = size * 0.48 + extra
                    let drop = size * 0.28 + extra
                    boxes.append(Box(width: max(top.width, bottom.width),
                                     above: rise + top.above, below: drop + bottom.below) { point in
                        top.draw(CGPoint(x: point.x, y: point.y - rise))
                        bottom.draw(CGPoint(x: point.x, y: point.y + drop))
                    })
                    index += 2
                } else {
                    boxes.append(typeset(node, size: size, color: color))
                    index += 1
                }
            }
            let row = boxes
            return Box(width: boxes.reduce(0) { $0 + $1.width },
                       above: boxes.map(\.above).max() ?? 0, below: boxes.map(\.below).max() ?? 0) { point in
                var p = point
                for box in row { box.draw(p); p.x += box.width }
            }
        case .script(let body, let upper):
            let box = typeset(body, size: smaller, color: color)
            let offset = size * (upper ? -0.48 : 0.28)
            return Box(width: box.width, above: max(0, box.above - offset), below: max(0, box.below + offset)) {
                box.draw(CGPoint(x: $0.x, y: $0.y + offset))
            }
        case .fraction(let numerator, let denominator):
            let a = typeset(numerator, size: smaller, color: color)
            let b = typeset(denominator, size: smaller, color: color)
            let width = max(a.width, b.width) + 8
            let axis = size * 0.22
            return Box(width: width, above: a.height + 3 + axis, below: b.height + 3 - axis) { p in
                let y = p.y - axis
                a.draw(CGPoint(x: p.x + (width - a.width) / 2, y: y - 3 - a.below))
                b.draw(CGPoint(x: p.x + (width - b.width) / 2, y: y + 3 + b.above))
                color.setFill()
                UIRectFill(CGRect(x: p.x + 2, y: y, width: width - 4, height: 1))
            }
        case .grid(let kind, let rows):
            return grid(kind, rows: rows, size: size, color: color)
        case .indexedRoot(let degree, let body):
            let index = typeset(degree, size: max(9, size * 0.52), color: color)
            let radical = typeset(.root(body), size: size, color: color)
            let offset = max(0, index.width - size * 0.23)
            let rise = size * 0.5 + index.below
            return Box(width: offset + radical.width, above: max(radical.above, rise + index.above),
                       below: radical.below) { point in
                index.draw(CGPoint(x: point.x, y: point.y - rise))
                radical.draw(CGPoint(x: point.x + offset, y: point.y))
            }
        case .root(let body):
            let box = typeset(body, size: size, color: color)
            let lead = size * 0.7
            return Box(width: lead + box.width + 3, above: box.above + 4, below: box.below) { p in
                let top = p.y - box.above - 2
                let line = UIBezierPath()
                line.move(to: CGPoint(x: p.x, y: p.y - size * 0.3))
                line.addLine(to: CGPoint(x: p.x + lead * 0.25, y: p.y - size * 0.35))
                line.addLine(to: CGPoint(x: p.x + lead * 0.55, y: p.y + box.below - 1))
                line.addLine(to: CGPoint(x: p.x + lead, y: top))
                line.addLine(to: CGPoint(x: p.x + lead + box.width, y: top))
                color.setStroke()
                line.lineWidth = 1.3
                line.stroke()
                box.draw(CGPoint(x: p.x + lead, y: p.y))
            }
        }
    }

    /// Parsed grids are rectangular and bounded. Measure every column and
    /// baseline before drawing so fractions cannot collide with adjacent rows.
    private static func grid(_ kind: TextEquation.Grid, rows: [[TextEquation.Node]],
                             size: CGFloat, color: UIColor) -> Box {
        let boxes = rows.map { row in row.map { typeset($0, size: size, color: color) } }
        let columns = boxes.first?.count ?? 0
        let widths = (0..<columns).map { column in boxes.map { $0[column].width }.max() ?? 0 }
        let ascents = boxes.map { $0.map(\.above).max() ?? 0 }
        let descents = boxes.map { $0.map(\.below).max() ?? 0 }
        let gap = size * (kind.alignsPairs ? 0.15 : 0.55)
        let rowGap = size * 0.25
        let border: CGFloat = (kind == .matrix || kind.alignsPairs) ? 0 : size * 0.5
        let borders = kind == .cases ? border : 2 * border
        let width = widths.reduce(0, +) + CGFloat(max(0, columns - 1)) * gap + borders
        let height = ascents.reduce(0, +) + descents.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * rowGap
        let above = height / 2 + size * 0.22
        return Box(width: width, above: above, below: height - above) { origin in
            let top = origin.y - above
            var y = top
            for i in boxes.indices {
                var x = origin.x + border
                for j in boxes[i].indices {
                    let box = boxes[i][j]
                    let remaining = widths[j] - box.width
                    let offset = kind.alignsPairs ? (j == 0 ? remaining : 0) : (kind == .cases ? 0 : remaining / 2)
                    box.draw(CGPoint(x: x + offset, y: y + ascents[i]))
                    x += widths[j] + gap
                }
                y += ascents[i] + descents[i] + rowGap
            }
            guard kind != .matrix, !kind.alignsPairs else { return }
            let path = UIBezierPath()
            for direction: CGFloat in [1, -1] {
                let edge = direction > 0 ? origin.x : origin.x + width
                func point(_ fraction: CGFloat, _ offset: CGFloat) -> CGPoint {
                    CGPoint(x: edge + direction * border * fraction, y: top + offset)
                }
                switch kind {
                case .pmatrix:
                    path.move(to: point(0.8, 0))
                    path.addCurve(to: point(0.8, height), controlPoint1: point(0, height * 0.18),
                                  controlPoint2: point(0, height * 0.82))
                case .bmatrix:
                    path.move(to: point(0.8, 0))
                    path.addLine(to: point(0.25, 0))
                    path.addLine(to: point(0.25, height))
                    path.addLine(to: point(0.8, height))
                case .vmatrix, .doubleBars:
                    path.move(to: point(0.3, 0))
                    path.addLine(to: point(0.3, height))
                    if kind == .doubleBars {
                        path.move(to: point(0.65, 0))
                        path.addLine(to: point(0.65, height))
                    }
                case .cases:
                    guard direction > 0 else { continue }
                    let middle = height / 2
                    path.move(to: point(0.9, 0))
                    path.addQuadCurve(to: point(0.5, height * 0.14), controlPoint: point(0.5, 0))
                    path.addLine(to: point(0.5, height * 0.4))
                    path.addQuadCurve(to: point(0.08, middle), controlPoint: point(0.5, middle))
                    path.addQuadCurve(to: point(0.5, height * 0.6), controlPoint: point(0.5, middle))
                    path.addLine(to: point(0.5, height * 0.86))
                    path.addQuadCurve(to: point(0.9, height), controlPoint: point(0.5, height))
                case .matrix, .aligned, .unnumbered: break
                }
            }
            color.setStroke()
            path.lineWidth = max(1, size * 0.05)
            path.stroke()
        }
    }

    /// Use the measured space of the original run. Never change the editor's
    /// layout, source offsets, selection or serialized attributes to fit math.
    static func inline(_ source: String, font: UIFont, color: UIColor, bounds: CGRect,
                       baseline: CGFloat) -> (() -> Void)? {
        guard bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite,
              baseline.isFinite, source.utf16.count <= 256, let node = try? TextEquation.parse(source) else {
            return nil
        }
        let box = typeset(node, size: font.pointSize, color: color)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = min(1, bounds.width / box.width, bounds.height / box.height)
        guard scale >= 0.65 else { return nil }
        let y = min(max(baseline, bounds.minY + box.above * scale), bounds.maxY - box.below * scale)
        return {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: bounds)
            context.translateBy(x: bounds.midX - box.width * scale / 2, y: y)
            context.scaleBy(x: scale, y: scale)
            box.draw(.zero)
        }
    }

    static func equation(_ source: String, dark: Bool) throws -> UIImage {
        let box = typeset(try TextEquation.parse(source), size: 26, color: dark ? .white : .black)
        guard box.width < 2000, box.height < 400 else { throw TextEquation.Issue.limit }
        let size = CGSize(width: ceil(box.width + 10), height: ceil(box.height + 10))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            box.draw(CGPoint(x: 5, y: 5 + box.above))
        }
    }

    static func pdf(_ content: TextBlockContent, dark: Bool, width: CGFloat) -> NSAttributedString {
        switch content {
        case .code(let language, let value): return code(value, language: language, dark: dark)
        case .whiteboard, .pageBreak: return code(content.source, language: .plain, dark: dark)
        case .equation(let source):
            guard let image = try? equation(source, dark: dark) else { return code(source, language: .plain, dark: dark) }
            let attachment = NSTextAttachment()
            attachment.image = image
            let scale = min(1, (width - 4) / image.size.width)
            attachment.bounds = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
            return NSAttributedString(attachment: attachment)
        }
    }

    struct Section {
        let body: NSMutableAttributedString
        let start: Int
    }

    /// Split using metadata only, before replacing divider tokens or adding
    /// code. Never interpret a literal page marker in user text as a command.
    static func pdfSections(_ body: NSMutableAttributedString, document: VeritasDocument,
                            dark: Bool, width: CGFloat) -> [Section] {
        guard let blocks = document.textBlocks, blocks.contains(where: { $0.content == .pageBreak }) else {
            expand(body, document: document) { pdf($0, dark: dark, width: width) }
            return [Section(body: body, start: 0)]
        }
        let index = TextBlockIndex(body.string, saved: blocks)
        guard index.blocks == blocks else { return [Section(body: body, start: 0)] }
        let string = body.string as NSString
        var part = NSMutableAttributedString(string: "")
        var parts = [Section]()
        var start = 0
        var live = 0
        for i in blocks.indices {
            let range = index.range(i)
            let line = string.substring(with: range)
            live += DocsRule.allCases.reduce(line) { $0.replacingOccurrences(of: $1.token, with: "\u{FFFC}") }
                .replacingOccurrences(of: "────────────────────────", with: "\u{FFFC}").utf16.count
            let title = line.trimmingCharacters(in: .newlines)
            if blocks[i].content == .pageBreak {
                if !title.isEmpty { part.append(body.attributedSubstring(from: range)) }
                // R6: Coalesce leading or consecutive empty breaks so print/PDF export never emits phantom blank sheets.
                if part.length > 0 {
                    parts.append(Section(body: part, start: start))
                }
                start = live
                part = NSMutableAttributedString(string: "")
            } else if let content = blocks[i].content {
                part.append(body.attributedSubstring(from: range))
                if i == blocks.count - 1 { part.append(NSAttributedString(string: "\n")) }
                part.append(pdf(content, dark: dark, width: width))
                if i + 1 < blocks.count { part.append(NSAttributedString(string: "\n")) }
            } else {
                part.append(body.attributedSubstring(from: range))
            }
        }
        if part.length > 0 || parts.isEmpty {
            parts.append(Section(body: part, start: start))
        }
        return parts
    }

    /// Resolve paragraphs before expanding dividers, whose export form introduces new lines.
    static func expand(_ body: NSMutableAttributedString, document: VeritasDocument,
                       render: (TextBlockContent) -> NSAttributedString) {
        guard let blocks = document.textBlocks, blocks.contains(where: { $0.content != nil }) else { return }
        let index = TextBlockIndex(body.string, saved: blocks)
        guard index.blocks == blocks else { return }
        let string = body.string as NSString
        // Append contiguous rich spans once. Inserting into the original
        // buffer for each card repeatedly moves an ever-growing suffix.
        let expanded = NSMutableAttributedString(string: "")
        var start = 0
        for i in blocks.indices {
            guard let content = blocks[i].content else { continue }
            let range = index.range(i)
            var end = NSMaxRange(range)
            if i + 1 < blocks.count {
                end -= 1
                if end > range.location, string.character(at: end) == 10,
                   string.character(at: end - 1) == 13 { end -= 1 }
            }
            expanded.append(body.attributedSubstring(from: NSRange(location: start, length: end - start)))
            expanded.append(NSAttributedString(string: "\n"))
            expanded.append(render(content))
            start = end
        }
        expanded.append(body.attributedSubstring(from: NSRange(location: start, length: body.length - start)))
        body.setAttributedString(expanded)
    }
}
