import SwiftUI
import UIKit
import DocumentModel

/// The three faces of the same palette stay pinned above the keyboard.
struct DocsStylePanel: View {
    let state: TextDocStyleSnapshot
    let dark: Bool
    let copied: Bool
    let command: (TextDocFormatCommand) -> Void
    let convert: (TextBlock.Kind) -> Void
    let copy: () -> Void
    let more: () -> Void
    let close: () -> Void

    private enum Face { case main, type, colors }
    @State private var face = Face.main
    @State private var fill = false
    @State private var custom = Color.blue
    @State private var warning: String?
    private let tint = Color(red: 0.12, green: 0.72, blue: 0.94)

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if face != .main {
                    Button("Back", systemImage: "chevron.left") { face = .main }
                        .font(.caption)
                }
                Spacer()
                Button(action: close) {
                    Capsule().fill(.secondary.opacity(0.4)).frame(width: 36, height: 4)
                        .frame(width: 70, height: 18).contentShape(Rectangle())
                }.accessibilityLabel("Close Style")
                Spacer()
                if state.mixed { Text("Mixed").font(.caption) }
            }
            switch face {
            case .main: primary
            case .type: typography
            case .colors: colors
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 2)
        .frame(maxWidth: 464)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.13), radius: 14, y: 3)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .accessibilityAction(.escape) { close() }
    }

    private func tile(_ name: String, _ icon: String = "", active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if icon.isEmpty { Text(name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.65) }
                else { Image(systemName: icon).font(.body) }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(active && !state.mixed ? tint.opacity(0.14) : Color.primary.opacity(0.065),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if active && !state.mixed { RoundedRectangle(cornerRadius: 10).stroke(tint, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(active && !state.mixed ? .isSelected : [])
        .help(name)
    }

    @ViewBuilder private var primary: some View {
        HStack(spacing: 5) {
            tile("Heading", active: state.blockStyle == .heading3) { command(.applyBlockStyle(.heading3)) }
            tile("Body", active: state.blockStyle == .body) { command(.applyBlockStyle(.body)) }
            Button { convert(.page) } label: { Label("Page", systemImage: "doc.text").font(.subheadline).frame(maxWidth: .infinity, minHeight: 46) }
            Menu {
                Button("Title") { command(.applyBlockStyle(.heading1)) }
                Button("Subtitle") { command(.applyBlockStyle(.heading2)) }
                Button("Heading") { command(.applyBlockStyle(.heading3)) }
                Button("Strong") { command(.applyBlockStyle(.heading4)) }
                Button("Caption") { command(.applyBlockStyle(.caption)) }
                Button("More formatting…", action: more)
            } label: { Text("More…").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44) }
        }
        HStack(spacing: 5) {
            tile("Todo List", "checkmark.square", active: state.list == .task) { command(.toggleChecklist) }
            tile("Toggle List", "play.fill") { convert(.section) }
            tile("Bullet List", "list.bullet", active: state.list == .bullet) { command(.toggleBulletList) }
            tile("Numbered List", "list.number", active: state.list == .number) { command(.toggleNumberedList) }
            tile("Outdent", "decrease.indent") { command(.indent(-1)) }.disabled(!state.mixed && state.depth == 0)
            tile("Indent", "increase.indent") { command(.indent(1)) }.disabled(!state.mixed && state.depth >= 8)
        }
        HStack(spacing: 7) {
            tile("│ Focus", active: state.rule) { command(.focusRule) }
            tile("Block", active: state.shaded) { command(state.shaded ? .customFill(nil) : .callout) }
            Button { face = .colors } label: {
                Circle().stroke(AngularGradient(colors: [.pink, .orange, .green, .cyan, .indigo, .pink], center: .center),
                                lineWidth: 3).frame(width: 31, height: 31).frame(width: 54, height: 46)
            }.accessibilityLabel("Color")
            tile("Font and alignment", "ellipsis") { face = .type }.frame(width: 54)
        }
    }

    @ViewBuilder private var typography: some View {
        HStack(spacing: 2) {
            tile("Bold", "bold", active: state.isBold) { command(.toggleBold) }
            tile("Italic", "italic", active: state.isItalic) { command(.toggleItalic) }
            tile("Strike", "strikethrough", active: state.isStrikethrough) { command(.toggleStrikethrough) }
            tile("Code", "chevron.left.forwardslash.chevron.right") { command(.setFontFamily("Mono")) }
            ForEach(0..<4, id: \.self) { index in
                tile(["Left", "Center", "Right", "Justify"][index],
                     ["text.alignleft", "text.aligncenter", "text.alignright", "text.justify"][index],
                     active: state.alignmentRaw == index) { command(.setAlignment(index)) }
            }
        }
        HStack(spacing: 5) {
            ForEach(["System", "Serif", "Mono", "Round"], id: \.self) { name in
                Button { command(.setFontFamily(name)) } label: {
                    VStack(spacing: 4) {
                        Text(name == "Mono" ? "00" : (name == "System" ? "Aa" : String(name.prefix(1)) + name.prefix(1).lowercased()))
                            .font(.system(size: 20, weight: .medium, design: design(name)))
                        Text(name).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 72)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        HStack {
            tile("Copy Format", action: copy)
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
        .onChange(of: fill) { _, _ in warning = nil }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
            let swatches: [Color] = [dark ? .white : .black, .gray, .indigo, .purple, .blue, .cyan, .teal, .green, .yellow, .orange, .red]
            ForEach(swatches.indices, id: \.self) { i in
                Button { apply(swatches[i]) } label: {
                    RoundedRectangle(cornerRadius: 11).fill(swatches[i]).frame(height: 46)
                }.accessibilityLabel(["Default", "Gray", "Indigo", "Purple", "Blue", "Cyan", "Teal", "Green", "Yellow", "Orange", "Red"][i])
            }
            ColorPicker("Custom color", selection: $custom, supportsOpacity: false).labelsHidden()
        }
        HStack {
            if fill { Button("Remove") { command(.customFill(nil)) } }
            if let warning { Text(warning).font(.caption) }
            Spacer()
            Button("Apply Custom") { apply(custom) }.font(.callout.bold())
        }.frame(minHeight: 38)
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

    func recentIDs(for noteID: UUID) -> [UUID] {
        recentByNote[noteID] ?? []
    }
}

struct DocsInlineSheet: View {
    let request: DocsInlineRequest
    let dark: Bool
    let apply: (TextDocFormatCommand) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var error: String?

    private func mentionRow(index i: Int, snapshot: TextBlockSnapshot) -> some View {
        let block = snapshot.index.blocks[i]
        let address = TextBlockAddress(noteID: snapshot.noteID, blockID: block.id)
        let title = snapshot.label(at: i)
        let ancestors = DocsPageRoute.ancestors(of: i, in: snapshot.index).compactMap { row -> String? in
            let t = snapshot.titles[row].trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        return Button {
            DocsRecentMentionCache.shared.record(noteID: snapshot.noteID, blockID: block.id)
            submit(.insertLink(text: request.text, url: address.url))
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
                        Section("Preview") {
                            if let preview = try? TextContentRenderer.equation(input, dark: dark), !input.isEmpty {
                                ScrollView(.horizontal) { Image(uiImage: preview) }
                            } else { Text("Check the expression").foregroundStyle(.secondary) }
                        }
                        Text("Insert editable TeX between dollar signs.").font(.footnote)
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if request.mode == .formula {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Insert") { submit(.insertText("$" + input + "$")) }
                            .disabled(input.isEmpty || input.rangeOfCharacter(from: .newlines) != nil || (try? TextEquation.parse(input)) == nil)
                    }
                }
            }
            .onAppear {
                if request.mode == .formula {
                    let text = request.text
                    input = text.count > 1 && text.first == "$" && text.last == "$" ? String(text.dropFirst().dropLast()) : text
                }
            }
            .alert("Can’t apply", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func submit(_ command: TextDocFormatCommand) {
        do { try apply(command); dismiss() }
        catch { self.error = error.localizedDescription }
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
    private let colors: [Color] = [.yellow, .green, .mint, .blue, .purple, .red, .orange]
    private let labels = ["Yellow", "Green", "Mint", "Blue", "Purple", "Red", "Orange"]

    var body: some View {
        Button { target = capture() } label: {
            Image(systemName: "highlighter").font(.body.weight(.medium)).frame(width: 44, height: 44)
                .background(state.shaded ? Color.cyan.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .accessibilityLabel("Highlight")
        .popover(item: $target, arrowEdge: .bottom) { selection in
            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    Button { choose(selection, .highlight(nil)) } label: {
                        Image(systemName: "circle.slash").foregroundStyle(.secondary).frame(width: 37, height: 42)
                    }.accessibilityLabel("Remove Highlight")
                    ForEach(1..<7, id: \.self) { i in
                        Button { choose(selection, foreground(colors[i])) } label: {
                            Circle().fill(colors[i].gradient).frame(width: 29, height: 29).frame(width: 37, height: 42)
                        }.accessibilityLabel(labels[i] + " text")
                    }
                    ColorPicker("Ink", selection: $ink, supportsOpacity: false).labelsHidden()
                        .onChange(of: ink) { _, _ in customInk = true }
                }
                Divider()
                HStack(spacing: 0) {
                    ForEach(colors.indices, id: \.self) { i in
                        Button {
                            switch i {
                            case 0: choose(selection, .highlight(.yellow))
                            case 2: choose(selection, .highlight(.mint))
                            case 3: choose(selection, .highlight(.blue))
                            default:
                                let ui = UIColor(colors[i])
                                var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
                                ui.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
                                choose(selection, .customFill(UIColor(hue: h, saturation: dark ? 0.7 : 0.32,
                                                                     brightness: dark ? 0.42 : 1, alpha: 1)))
                            }
                        } label: {
                            RoundedRectangle(cornerRadius: 7).fill(colors[i]).frame(width: 29, height: 29)
                                .frame(width: 37, height: 42)
                        }.accessibilityLabel(labels[i] + " highlight")
                    }
                    ColorPicker("Fill", selection: $fill, supportsOpacity: false).labelsHidden()
                        .onChange(of: fill) { _, _ in customInk = false }
                }
                if let customInk {
                    Button(customInk ? "Apply Text Color" : "Apply Background Color") {
                        choose(selection, customInk ? foreground(ink) : .customFill(UIColor(fill)))
                        self.customInk = nil
                    }
                    .frame(minHeight: 40)
                }
            }
            .padding(10)
            .frame(width: 318)
            .presentationCompactAdaptation(.popover)
        }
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
