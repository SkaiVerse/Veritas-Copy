import SwiftUI
import UIKit
import DocumentModel

enum DocsStyleScope {
    /// The Aa palette styles an existing heading at a caret. Native keyboard
    /// commands and ordinary body typing still target the next keystroke.
    @MainActor static func headingRange(_ selection: NSRange, in rich: NSAttributedString,
                                        command: TextDocFormatCommand) -> NSRange? {
        guard selection.length == 0, selection.location >= 0, selection.location <= rich.length else { return nil }
        switch command {
        case .toggleBold, .toggleItalic, .toggleStrikethrough, .toggleUnderline, .toggleInlineCode,
             .setFontFamily, .setTextColor, .adjustFontSize, .highlight: break
        default: return nil
        }
        let text = rich.string as NSString
        var start = 0, end = 0
        text.getParagraphStart(&start, end: nil, contentsEnd: &end, for: selection)
        let range = NSRange(location: start, length: end - start)
        guard range.length > 0, TextDocBlockStyle.exitsHeading(rich, range: range, fallback: nil) else { return nil }
        return range
    }

    static func rowMetrics(_ role: TextDocBlockStyle) -> (height: CGFloat, gap: CGFloat) {
        switch role {
        case .heading1: return (42, 24)
        case .heading2: return (38, 22)
        case .heading3: return (34, 20)
        case .heading4: return (31, 18)
        case .caption: return (25, 14)
        case .body, .monospaced: return (29, 16)
        }
    }

    static func wholeRows(_ range: NSRange, _ text: NSString) -> Bool {
        guard range.location >= 0, range.location <= text.length, range.length >= 0,
              range.length <= text.length - range.location else { return false }
        if range.length == 0 { return true }
        var start = 0, end = 0, contentEnd = 0
        text.getParagraphStart(&start, end: &end, contentsEnd: &contentEnd, for: range)
        return range.location == start && NSMaxRange(range) >= contentEnd
    }

    /// At the narrow limit keep full touch targets and scroll the tools
    /// inside the panel. Never enlarge or move the writing column.
    static func toolsWidth(pane: CGFloat, symbols: Int, accessibility: Bool) -> CGFloat {
        let minimum = CGFloat(symbols) * 44 + CGFloat(max(0, symbols - 1)) * 5
        return max(minimum, min(420, pane - 40), accessibility ? 484 : 0)
    }

    static func clamp(_ offset: CGSize, panel: CGSize, pane: CGSize) -> CGSize {
        let limit = max(0, (pane.width - panel.width) / 2)
        return CGSize(width: min(limit, max(-limit, offset.width)),
                      height: min(0, max(min(0, panel.height - pane.height), offset.height)))
    }
}

/// Docs-only chrome shared by movable tools. Keep the surrounding
/// GeometryReader responsible for placement and keyboard clearance.
struct DocsToolSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let outline = contrast == .increased ? 0.40 : (scheme == .dark ? 0.13 : 0.09)
        return content
            .background {
                Group {
                    if opaque {
                        shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
                    } else {
                        shape.fill(.regularMaterial)
                    }
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.13), radius: 14, y: 5)
            }
            .overlay {
                shape.strokeBorder(Color.primary.opacity(outline), lineWidth: 1 / max(1, scale))
                    .allowsHitTesting(false)
            }
    }
}

struct DocsToolKey: ButtonStyle {
    var selected = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish

    func makeBody(configuration: Configuration) -> some View {
        let accent = scheme == .dark ? Color(red: 0.17, green: 0.77, blue: 1)
                                     : Color(red: 0, green: 0.36, blue: 0.61)
        let pressed = enabled && configuration.isPressed
        let fill = selected ? accent.opacity(pressed ? 0.24 : 0.14)
                            : Color.primary.opacity(pressed ? 0.14 : 0.055)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return configuration.label
            .foregroundStyle(enabled ? (selected ? accent : Color.primary) : Color.secondary)
            .background(fill, in: shape)
            .overlay {
                if selected && distinguish {
                    shape.strokeBorder(accent, lineWidth: 1.5).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
    }
}

/// Two rows, with the final cell reserved for the system color chooser.
/// Use explicit paper variants so selecting a swatch does not depend on
/// the system appearance in the other pane.
enum DocsWritingPalette {
    static let labels = ["Default", "Gray", "Slate", "Purple", "Blue", "Cyan",
                         "Teal", "Green", "Yellow", "Orange", "Red"]
    static func defaultInk(dark: Bool) -> UIColor {
        dark ? UIColor(white: 0.93, alpha: 1) : UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)
    }

    static func swatches(dark: Bool) -> [UIColor] {
        let values = dark
            ? [0x97979E, 0x45454D, 0xE849F5, 0x549CFF, 0x00D3F3,
               0x43E9CF, 0x5EF3A9, 0xFFF68C, 0xFFD139, 0xFF4A63]
            : [0x66666E, 0x373740, 0xAF28CA, 0x1566CA, 0x00768C,
               0x00796A, 0x147745, 0x937100, 0xB45B00, 0xC32843]
        return [defaultInk(dark: dark)] + values.map { value in
            let red = CGFloat((value >> 16) & 255) / 255
            let green = CGFloat((value >> 8) & 255) / 255
            let blue = CGFloat(value & 255) / 255
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        }
    }

    static func matches(_ current: UIColor?, _ swatch: UIColor, mixed: Bool) -> Bool {
        guard !mixed, let current else { return false }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        var x: CGFloat = 0, y: CGFloat = 0, z: CGFloat = 0, w: CGFloat = 0
        guard current.getRed(&r, green: &g, blue: &b, alpha: &a),
              swatch.getRed(&x, green: &y, blue: &z, alpha: &w) else { return false }
        // Allow one encoded color step after an RTF round trip.
        return max(abs(r - x), abs(g - y), abs(b - z), abs(a - w)) <= 1.01 / 255
    }
}

enum DocsListChoice: String, CaseIterable {
    case task = "Todo List", toggle = "Toggle List", bullet = "Bullet List"
    case number = "Numbered List", noneSelected = "No List"

    var symbol: String {
        switch self {
        case .task: return "checkmark.square"
        case .toggle: return "play.fill"
        case .bullet: return "list.bullet"
        case .number: return "list.number"
        case .noneSelected: return "text.alignleft"
        }
    }
}

struct DocsListMenu: View {
    let state: TextDocStyleSnapshot
    let command: (TextDocFormatCommand) -> Void
    let toggle: () -> Void

    var body: some View {
        Menu {
            ForEach(DocsListChoice.allCases, id: \.self) { choice in
                let current = state.activeList == choice
                Button(choice.rawValue, systemImage: current ? "checkmark" : choice.symbol) {
                    switch choice {
                    case .task: command(.toggleChecklist)
                    case .toggle: toggle()
                    case .bullet: command(.toggleBulletList)
                    case .number: command(.toggleNumberedList)
                    case .noneSelected: command(.noList)
                    }
                }
                .accessibilityAddTraits(current ? .isSelected : [])
            }
            Divider()
            Button("Outdent", systemImage: "decrease.indent") { command(.indent(-1)) }
                .disabled(!state.mixed && state.depth == 0)
            Button("Indent", systemImage: "increase.indent") { command(.indent(1)) }
                .disabled(!state.mixed && state.depth >= 8)
        } label: {
            let active = state.activeList != nil && state.activeList != .noneSelected
            Image(systemName: active ? (state.activeList?.symbol ?? "list.bullet.indent") : "list.bullet.indent")
                .font(.body.weight(.medium))
                .frame(width: 44, height: 44)
                .background(active ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Lists")
        .accessibilityValue(state.activeList?.rawValue ?? "Mixed")
    }
}

/// Keep one palette mounted while changing faces. Dragging only changes the overlay.
struct DocsStylePanel: View {
    let state: TextDocStyleSnapshot
    let wholeRows: Bool
    let dark: Bool
    let copied: Bool
    let command: (TextDocFormatCommand) -> Void
    let convert: (TextBlock.Kind) -> Void
    let card: () -> Void
    let pageSelected: Bool
    let cardSelected: Bool
    let copy: () -> Void
    let more: () -> Void
    let close: () -> Void

    private enum Face { case main, styles, type, colors }
    @State private var face = Face.main
    @State private var fill = false
    @State private var custom = Color.blue
    @State private var warning: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var panel = CGSize.zero
    @State private var offset = CGSize.zero
    @GestureState private var drag = CGSize.zero

    private func back() {
        if face == .main { close() } else { face = .main }
    }

    var body: some View {
        GeometryReader { pane in
            let translation = CGSize(width: offset.width + drag.width, height: offset.height + drag.height)
            palette(pane.size)
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size, initial: true) { _, size in panel = size }
                    }
                }
                .offset(DocsStyleScope.clamp(translation, panel: panel, pane: pane.size))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func palette(_ size: CGSize) -> some View {
        let width = DocsStyleScope.toolsWidth(pane: size.width, symbols: face == .type ? 8 : 6,
                                             accessibility: typeSize.isAccessibilitySize)
        let panelInnerWidth = max(0, min(464, size.width - 16) - 24)
        let showsScroll = typeSize.isAccessibilitySize || width > panelInnerWidth + 1
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                if face != .main {
                    Button(DocsStrings.label("Back"), systemImage: "chevron.left", action: back)
                        .font(.caption)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                Spacer()
                Capsule().fill(.secondary.opacity(0.45)).frame(width: 40, height: 5)
                    .frame(width: 84, height: 44).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            offset = DocsStyleScope.clamp(CGSize(width: offset.width + value.translation.width,
                                height: offset.height + value.translation.height), panel: panel, pane: size)
                        })
                    .accessibilityLabel("Move style panel")
                    .accessibilityAction(named: Text("Reset position")) { offset = .zero }
                Spacer()
                if state.mixed { Text("Mixed").font(.caption) }
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("Close Style")
            }
            ViewThatFits(in: .vertical) {
                tools(width: width, showsIndicators: showsScroll).fixedSize(horizontal: false, vertical: true)
                ScrollView { tools(width: width, showsIndicators: showsScroll) }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 2)
        .frame(maxWidth: 464)
        .modifier(DocsToolSurface())
        .padding(.horizontal, 8).padding(.vertical, 6)
        .accessibilityAction(.escape) { back() }
    }

    private func tools(width: CGFloat, showsIndicators: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: showsIndicators) {
            VStack(spacing: 6) {
                switch face {
                case .main: primary
                case .styles: styles
                case .type: typography
                case .colors: colors
                }
            }
            .frame(width: width)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func tile(_ name: String, _ icon: String = "", active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        let voLabel = name.hasPrefix("│ ") ? String(name.dropFirst(2)) : name
        return Button(action: action) {
            Group {
                if icon.isEmpty { Text(name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.65) }
                else { Image(systemName: icon).font(.body) }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(DocsToolKey(selected: active && !state.mixed))
        .accessibilityLabel(voLabel)
        .accessibilityAddTraits(active && !state.mixed ? .isSelected : [])
        .help(voLabel)
    }

    private var styles: some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                tile("Title", active: state.blockStyle == .heading1) { command(.applyBlockStyle(.heading1)) }
                tile("Subtitle", active: state.blockStyle == .heading2) { command(.applyBlockStyle(.heading2)) }
                tile("Heading", active: state.blockStyle == .heading3) { command(.applyBlockStyle(.heading3)) }
            }
            Divider()
            HStack(spacing: 5) {
                tile("Strong", active: state.blockStyle == .heading4) { command(.applyBlockStyle(.heading4)) }
                tile("Body", active: state.blockStyle == .body) { command(.applyBlockStyle(.body)) }
                tile("Caption", active: state.blockStyle == .caption) { command(.applyBlockStyle(.caption)) }
            }
            Divider()
            HStack(spacing: 5) {
                tile("Page", active: pageSelected) { convert(.page) }.disabled(!wholeRows)
                tile("Card", active: cardSelected, action: card).disabled(!wholeRows || cardSelected || pageSelected)
            }
        }
    }

    @ViewBuilder private var primary: some View {
        HStack(spacing: 5) {
            tile("Heading", active: state.blockStyle == .heading3) { command(.applyBlockStyle(.heading3)) }
            tile("Body", active: state.blockStyle == .body) { command(.applyBlockStyle(.body)) }
            tile("Page", active: pageSelected) { convert(.page) }.disabled(!wholeRows)
            tile("More…") { face = .styles }
        }
        HStack(spacing: 5) {
            tile("Todo List", "checkmark.square", active: state.activeList == .task) { command(.toggleChecklist) }
            tile("Toggle List", "play.fill", active: state.activeList == .toggle) { convert(.section) }.disabled(!wholeRows)
            tile("Bullet List", "list.bullet", active: state.activeList == .bullet) { command(.toggleBulletList) }
            tile("Numbered List", "list.number", active: state.activeList == .number) { command(.toggleNumberedList) }
            tile("Outdent", "decrease.indent") { command(.indent(-1)) }.disabled(!state.mixed && state.depth == 0)
            tile("Indent", "increase.indent") { command(.indent(1)) }.disabled(!state.mixed && state.depth >= 8)
        }
        HStack(spacing: 7) {
            tile("│ Focus", active: state.rule) { command(.focusRule) }
            tile("Block", active: state.shaded) { command(state.shaded ? .customFill(nil) : .callout) }
            Button {
                warning = nil
                custom = Color(uiColor: currentColor ?? .systemBlue)
                face = .colors
            } label: {
                Circle().fill(state.mixed ? Color.clear : Color(uiColor: currentColor ?? .clear))
                    .frame(width: 25, height: 25)
                    .overlay {
                        Circle().stroke(AngularGradient(colors: [.pink, .orange, .green, .cyan, .indigo, .pink], center: .center),
                                        lineWidth: 3).frame(width: 31, height: 31)
                    }
                    .frame(width: 54, height: 46)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Color")
            .accessibilityValue(state.mixed ? "Mixed" : (fill ? "Background" : "Text"))
            tile("Font and alignment", "ellipsis") { face = .type }.frame(width: 54)
        }
    }

    @ViewBuilder private var typography: some View {
        HStack(spacing: 2) {
            tile("Bold", "bold", active: state.isBold) { command(.toggleBold) }
            tile("Italic", "italic", active: state.isItalic) { command(.toggleItalic) }
            tile("Strike", "strikethrough", active: state.isStrikethrough) { command(.toggleStrikethrough) }
            tile("Code", "chevron.left.forwardslash.chevron.right", active: state.blockStyle == .monospaced) { command(.toggleInlineCode) }
            ForEach(0..<4, id: \.self) { index in
                tile(["Left", "Center", "Right", "Justify"][index],
                     ["text.alignleft", "text.aligncenter", "text.alignright", "text.justify"][index],
                     active: state.alignmentRaw == index) { command(.setAlignment(index)) }
            }
        }
        HStack(spacing: 5) {
            ForEach(["System", "Serif", "Mono", "Round"], id: \.self) { name in
                let active = !state.mixed && state.fontFamily == name
                Button { command(.setFontFamily(name)) } label: {
                    VStack(spacing: 4) {
                        Text(name == "Mono" ? "00" : (name == "System" ? "Aa" : String(name.prefix(1)) + name.prefix(1).lowercased()))
                            .font(.system(size: 20, weight: .medium, design: design(name)))
                        Text(name).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 72)
                    .background(active ? Color.accentColor.opacity(0.16) : .primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color.accentColor : .clear, lineWidth: 1.5))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(name)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        HStack {
            tile("Copy Format", action: copy)
            tile("All Formatting", action: more)
            tile("Paste Format") { command(.pasteFormat) }.disabled(!copied)
        }
    }

    private func design(_ name: String) -> Font.Design {
        switch name {
        case "Serif": return .serif
        case "Mono": return .monospaced
        case "Round": return .rounded
        default: return .default
        }
    }

    private var currentColor: UIColor? {
        fill ? state.fill : (state.ink ?? DocsWritingPalette.defaultInk(dark: dark))
    }

    private func apply(_ color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        let rgba = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: 1)
        command(fill ? .customFill(ui) : .setTextColor(rgba))
        let paper: UIColor = dark ? .black : .white
        let ink: UIColor = dark ? .white : .black
        let ratio = DocsFormat.contrast(ui, fill ? (state.ink ?? ink) : (state.fill ?? paper))
        warning = String(format: "%.1f∶1 · %@", ratio, ratio < 4.5 ? "Low contrast" : "Readable contrast")
    }

    @ViewBuilder private var colors: some View {
        Picker("Color", selection: $fill) {
            Text("Text").tag(false)
            Text("Background").tag(true)
        }.pickerStyle(.segmented)
        .onChange(of: fill) { _, _ in
            warning = nil
            custom = Color(uiColor: currentColor ?? .systemBlue)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 5), count: 6), spacing: 6) {
            let swatches = DocsWritingPalette.swatches(dark: dark)
            ForEach(swatches.indices, id: \.self) { i in
                let color = Color(uiColor: swatches[i])
                let selected = DocsWritingPalette.matches(currentColor, swatches[i], mixed: state.mixed)
                Button {
                    custom = color
                    apply(color)
                } label: {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color)
                        .padding(3)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 2)
                            }
                        }
                        .frame(height: 54)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(DocsWritingPalette.labels[i])
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            ColorPicker("Custom color", selection: $custom, supportsOpacity: false)
                .labelsHidden()
                .frame(minWidth: 44, minHeight: 54)
                .accessibilityLabel("Custom color")
        }
        HStack {
            if fill { Button("Remove") { command(.customFill(nil)); warning = nil } }
            Menu("More") {
                Button("Indigo") { apply(.indigo) }
                Button("Mint") { apply(.mint) }
                Button("Pink") { apply(.pink) }
            }
            if let warning { Text(warning).font(.caption) }
            Spacer()
            Button("Apply Custom") { apply(custom) }
                .font(.callout.bold())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }.frame(minHeight: 44)
    }
}

/// One menu belongs to one typed prefix. Cache the rows once at activation,
/// then filter the same candidates as the user continues to type.
struct DocsMentionQuery {
    struct Choice: Identifiable {
        let id: UUID
        let title: String
        let path: String
        let page: Bool
    }

    let owner: UUID
    let revision: Int
    let route: DocsPageRoute
    let block: UUID
    let start: Int
    let prefix: String
    let choices: [Choice]
    var query = ""
    var highlighted: UUID?
    var edit = 0
    var id = UUID()
    var range: NSRange { NSRange(location: start, length: prefix.utf16.count + query.utf16.count) }
    var matches: [Choice] {
        query.isEmpty ? choices : choices.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    static func trigger(text: NSString, caret: Int, typed: String) -> Int? {
        guard typed == "@" || typed == "[", caret >= 0, caret <= text.length else { return nil }
        let start = typed == "@" ? caret : caret - 1
        guard start >= 0, start == caret || text.character(at: start) == 91 else { return nil }
        if start > 0 {
            let preceding = text.substring(with: text.rangeOfComposedCharacterSequence(at: start - 1))
            guard preceding.first?.isWhitespace == true || ["(", "“", "‘"].contains(preceding) else { return nil }
        }
        return start
    }

    init?(owner: UUID, revision: Int, route: DocsPageRoute, index: TextBlockIndex,
          text: NSString, start: Int, caret: Int, recent: [UUID]) {
        guard index.length == text.length, start >= 0, caret > start, caret <= text.length,
              caret - start <= 2 else { return nil }
        let token = text.substring(with: NSRange(location: start, length: caret - start))
        guard token == "@" || token == "[[" else { return nil }
        let row = index.index(at: start)
        guard index.blocks[row].kind == .paragraph, index.blocks[row].content == nil else { return nil }
        self.owner = owner
        self.revision = revision
        self.route = route
        self.block = index.blocks[row].id
        self.start = start
        self.prefix = token
        func title(_ i: Int) -> String {
            let range = index.range(i)
            guard range.length > 0 else { return "" }
            let end = text.rangeOfComposedCharacterSequences(for:
                NSRange(location: range.location, length: min(160, range.length)))
            return text.substring(with: end).components(separatedBy: .newlines).first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        var recentChoices = [UUID: Choice]()
        var others = [Choice]()
        var parents = [(depth: Int, label: String)]()
        for i in index.blocks.indices {
            let item = index.blocks[i]
            while let last = parents.last, last.depth >= item.depth { parents.removeLast() }
            let label = title(i)
            defer {
                if i + 1 < index.blocks.count, index.blocks[i + 1].depth > item.depth {
                    parents.append((item.depth, label))
                }
            }
            guard i != row, item.content != .pageBreak, !label.isEmpty, !label.contains("\u{FFFC}") else { continue }
            let path = parents.map(\.label).filter { !$0.isEmpty }.joined(separator: " › ")
            let choice = Choice(id: item.id, title: label, path: path, page: item.kind == .page)
            if recent.contains(item.id) { recentChoices[item.id] = choice } else { others.append(choice) }
        }
        choices = recent.compactMap { recentChoices[$0] } + others
        if choices.isEmpty { return nil }
    }

    mutating func move(by step: Int) {
        let rows = matches
        guard !rows.isEmpty else { highlighted = nil; return }
        let previous = rows.firstIndex(where: { $0.id == highlighted }) ?? (step > 0 ? -1 : 0)
        highlighted = rows[TextDocSlashOption.moved(previous, by: step, count: rows.count)].id
    }

    mutating func update(text: NSString, index: TextBlockIndex, selection: NSRange, edit: Int) -> Bool {
        let offset = start + prefix.utf16.count
        guard selection.length == 0, selection.location >= offset, selection.location <= text.length,
              selection.location - offset <= 80, text.length == index.length,
              index.blocks[index.index(at: start)].id == block,
              text.substring(with: NSRange(location: start, length: prefix.utf16.count)) == prefix else { return false }
        let value = text.substring(with: NSRange(location: offset, length: selection.location - offset))
        guard !value.hasPrefix(" "), !value.contains(where: { $0.isNewline || "@[]\t\u{FFFC}".contains($0) }) else { return false }
        query = value
        highlighted = nil
        self.edit = edit
        id = UUID()
        return true
    }
}

struct DocsMentionStrip: View {
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 54
    let menu: DocsMentionQuery
    let choose: (UUID) -> Void
    let close: () -> Void

    var body: some View {
        let choices = menu.matches
        HStack(spacing: 6) {
            Image(systemName: "at").foregroundStyle(.secondary).accessibilityHidden(true)
            if choices.isEmpty {
                Text("No matching blocks").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 6) {
                            ForEach(choices) { item in
                                let active = menu.highlighted == item.id
                                Button { choose(item.id) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: item.page ? "doc.text" : "text.alignleft")
                                            .foregroundStyle(.secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                            if !item.path.isEmpty {
                                                Text(item.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .frame(minWidth: 44, maxWidth: 245, minHeight: 44)
                                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay {
                                        if active { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .id(item.id)
                            }
                        }
                    }
                    .onChange(of: menu.highlighted) { _, target in
                        if let target { proxy.scrollTo(target, anchor: .center) }
                    }
                }
                .frame(height: rowHeight)
                .id(menu.id)
            }
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
            }.accessibilityLabel("Close suggestions")
        }
        .padding(.leading, 12).padding(.vertical, 6)
        .frame(maxWidth: 760)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .accessibilityAction(.escape) { close() }
    }
}

struct DocsInlineRequest: Identifiable {
    enum Mode { case formula, mention }
    let target: DocsInsertion
    let mode: Mode
    var id: UUID { target.id }
    var text: String { target.source.rich.attributedSubstring(from: target.selection).string }
}

/// In-memory session cache of recently mentioned block targets per note (V33 0:04).
/// Never mutates document schema or disk files.
final class DocsRecentMentionCache {
    static let shared = DocsRecentMentionCache()
    private var recentByNote: [UUID: [UUID]] = [:]
    private init() {}

    func record(noteID: UUID, blockID: UUID) {
        var list = recentByNote[noteID] ?? []
        list.removeAll { $0 == blockID }
        list.insert(blockID, at: 0)
        if list.count > 6 { list = Array(list.prefix(6)) }
        recentByNote[noteID] = list
    }

    func commit(_ address: TextBlockAddress, apply: () throws -> Void) rethrows {
        try apply()
        record(noteID: address.noteID, blockID: address.blockID)
    }

    func recentIDs(for noteID: UUID) -> [UUID] {
        recentByNote[noteID] ?? []
    }
}

/// Delimiters stay ordinary text, with no attachment or parallel formula store.
/// Preserve legacy single-dollar selections when explicitly editing a formula.
struct DocsInlineFormula {
    let delimiter: String
    let source: String

    init(selection: String) {
        if selection.count >= 4, selection.hasPrefix("$$"), selection.hasSuffix("$$") {
            delimiter = "$$"
            source = String(selection.dropFirst(2).dropLast(2))
        } else if selection.count >= 2, selection.hasPrefix("$"), selection.hasSuffix("$") {
            delimiter = "$"
            source = String(selection.dropFirst().dropLast())
        } else {
            delimiter = "$$"
            source = selection
        }
    }

    func replacement(_ input: String) -> String? {
        guard !input.isEmpty, !input.contains("$"), input.rangeOfCharacter(from: .newlines) == nil,
              delimiter == "$" || (input.first?.isWhitespace == false && input.last?.isWhitespace == false),
              (try? TextEquation.parse(input)) != nil else { return nil }
        return delimiter + input + delimiter
    }
}

struct DocsInlineSheet: View {
    let request: DocsInlineRequest
    let dark: Bool
    let apply: (TextDocFormatCommand) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var error: String?

    private var formula: DocsInlineFormula { DocsInlineFormula(selection: request.text) }

    private func mentionRow(index i: Int, snapshot: TextBlockSnapshot) -> some View {
        let block = snapshot.index.blocks[i]
        let address = TextBlockAddress(noteID: snapshot.noteID, blockID: block.id)
        let title = snapshot.label(at: i)
        let ancestors = DocsPageRoute.ancestors(of: i, in: snapshot.index).compactMap { row -> String? in
            let t = snapshot.titles[row].trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        return Button {
            submit(.insertLink(text: request.text, url: address.url), mention: address)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: block.kind == .page ? "doc.text" : "text.alignleft")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !ancestors.isEmpty {
                        Text("→ " + ancestors.joined(separator: " › "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if request.mode == .formula {
                    Form {
                        Section("Formula") { TextField("TeX", text: $input).font(.body.monospaced()).autocorrectionDisabled() }
                        Section(DocsStrings.label("Preview")) {
                            if let preview = try? TextContentRenderer.equation(input, dark: dark), !input.isEmpty {
                                ScrollView(.horizontal) {
                                    Image(uiImage: preview)
                                        .accessibilityLabel("Equation preview")
                                }
                            } else { Text("Check the expression").foregroundStyle(.secondary) }
                        }
                        Text("Editable TeX · \(formula.delimiter)x^2\(formula.delimiter)").font(.footnote)
                        if !input.isEmpty && formula.replacement(input) == nil {
                            Text("Use one expression without delimiters or outer spaces.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    let snapshot = request.target.source
                    let recent = DocsRecentMentionCache.shared.recentIDs(for: snapshot.noteID)
                    let recentIndices = recent.compactMap { id in snapshot.index.blocks.firstIndex(where: { $0.id == id }) }
                    List {
                        if input.isEmpty && !recentIndices.isEmpty {
                            Section("Recently Used") {
                                ForEach(recentIndices, id: \.self) { i in
                                    mentionRow(index: i, snapshot: snapshot)
                                }
                            }
                        }
                        Section(input.isEmpty && !recentIndices.isEmpty ? "All Blocks" : "Blocks in This Doc") {
                            ForEach(snapshot.index.blocks.indices, id: \.self) { i in
                                let title = snapshot.label(at: i)
                                if input.isEmpty || title.localizedCaseInsensitiveContains(input) {
                                    mentionRow(index: i, snapshot: snapshot)
                                }
                            }
                        }
                    }.searchable(text: $input, prompt: "Find a block in this Doc")
                }
            }
            .navigationTitle(request.mode == .formula ? "Formula" : "Mention a block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() } }
                if request.mode == .formula {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Insert") {
                            if let replacement = formula.replacement(input) { submit(.insertText(replacement)) }
                        }
                        .disabled(formula.replacement(input) == nil)
                    }
                }
            }
            .onAppear {
                if request.mode == .formula {
                    input = formula.source
                }
            }
            .alert("Can’t apply", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func submit(_ command: TextDocFormatCommand, mention: TextBlockAddress? = nil) {
        do {
            if let mention {
                try DocsRecentMentionCache.shared.commit(mention) { try apply(command) }
            } else {
                try apply(command)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

enum DocsQuickHighlight: String, CaseIterable {
    case yellow = "Yellow", green = "Green", mint = "Mint", blue = "Blue"
    case purple = "Purple", red = "Red", orange = "Orange"

    var ink: Color {
        switch self {
        case .yellow: return .yellow
        case .green: return .green
        case .mint: return .mint
        case .blue: return .blue
        case .purple: return .purple
        case .red: return .red
        case .orange: return .orange
        }
    }

    private var preset: DocsHighlight? {
        switch self {
        case .yellow: return .yellow
        case .mint: return .mint
        case .blue: return .blue
        default: return nil
        }
    }

    func fill(dark: Bool) -> UIColor {
        if let preset { return preset.color(dark: dark) }
        var hue: CGFloat = 0
        UIColor(ink).getHue(&hue, saturation: nil, brightness: nil, alpha: nil)
        return UIColor(hue: hue, saturation: dark ? 0.7 : 0.32, brightness: dark ? 0.42 : 1, alpha: 1)
    }

    func command(dark: Bool) -> TextDocFormatCommand {
        if let preset { return .highlight(preset) }
        return .customFill(fill(dark: dark))
    }
}

struct DocsHighlightButton: View {
    let state: TextDocStyleSnapshot
    let dark: Bool
    let capture: () -> DocsInsertion?
    let apply: (DocsInsertion, TextDocFormatCommand) -> Void
    @State private var target: DocsInsertion?
    @State private var ink = Color.blue
    @State private var fill = Color.yellow
    @State private var customInk: Bool?
    var body: some View {
        Button {
            guard let selection = capture() else { return }
            customInk = nil
            ink = Color(uiColor: state.ink ?? DocsWritingPalette.defaultInk(dark: dark))
            fill = Color(uiColor: state.fill ?? DocsHighlight.yellow.color(dark: dark))
            target = selection
        } label: {
            Image(systemName: "highlighter").font(.body.weight(.medium)).frame(width: 44, height: 44)
                .foregroundStyle(target != nil ? Color.accentColor : Color.primary)
                .background(target != nil || (state.shaded && !state.mixed) ? Color.cyan.opacity(0.16) : .clear,
                            in: RoundedRectangle(cornerRadius: 9))
        }
        .accessibilityLabel("Highlight")
        .popover(item: $target, arrowEdge: .bottom) { selection in
            VStack(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    rows(selection)
                    ScrollView(.horizontal) { rows(selection) }
                }
                if let customInk {
                    Button(customInk ? "Apply Text Color" : "Apply Background Color") {
                        choose(selection, customInk ? foreground(ink) : .customFill(UIColor(fill)))
                    }
                    .frame(minHeight: 44)
                }
            }
            .padding(8)
            .frame(idealWidth: 368, maxWidth: 368)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func rows(_ selection: DocsInsertion) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button { choose(selection, .highlight(nil)) } label: {
                    Image(systemName: "circle.slash").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel("Remove Highlight")
                ForEach(DocsQuickHighlight.allCases.dropFirst(), id: \.self) { item in
                    let active = DocsWritingPalette.matches(state.ink, UIColor(item.ink), mixed: state.mixed)
                    Button { choose(selection, foreground(item.ink)) } label: {
                        Circle().fill(item.ink.gradient).frame(width: 32, height: 32)
                            .overlay { checkmark(active, color: UIColor(item.ink)) }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(item.rawValue + " text")
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
                picker(text: true)
            }
            Divider()
            HStack(spacing: 0) {
                ForEach(DocsQuickHighlight.allCases, id: \.self) { item in
                    let color = item.fill(dark: dark)
                    let active = DocsWritingPalette.matches(state.fill, color, mixed: state.mixed)
                    Button { choose(selection, item.command(dark: dark)) } label: {
                        RoundedRectangle(cornerRadius: 7).fill(Color(uiColor: color))
                            .frame(width: 32, height: 32)
                            .overlay { checkmark(active, color: color) }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(item.rawValue + " highlight")
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
                picker(text: false)
            }
        }
        .buttonStyle(.plain)
        .frame(width: 352)
    }

    @ViewBuilder private func checkmark(_ active: Bool, color: UIColor) -> some View {
        if active {
            Image(systemName: "checkmark").font(.body.bold())
                .foregroundStyle(DocsFormat.contrast(color, .white) > DocsFormat.contrast(color, .black)
                                 ? Color.white : Color.black)
                .accessibilityHidden(true)
        }
    }

    private func picker(text: Bool) -> some View {
        ColorPicker(text ? "Ink" : "Fill", selection: Binding(get: { text ? ink : fill }, set: { newColor in
            if text { ink = newColor } else { fill = newColor }
            customInk = text
        }), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 44, height: 44)
        .accessibilityLabel(text ? "Custom text color" : "Custom highlight")
    }

    private func choose(_ selection: DocsInsertion, _ command: TextDocFormatCommand) {
        target = nil
        apply(selection, command)
    }

    private func foreground(_ color: Color) -> TextDocFormatCommand {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return .setTextColor(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: 1))
    }
}
