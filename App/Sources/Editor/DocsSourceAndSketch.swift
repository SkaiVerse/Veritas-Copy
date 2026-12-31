import SwiftUI
import UIKit
import PencilKit
import DocumentModel

// MARK: - M6a: Craft V46 Line-Numbered Code Editor & Equation Editor (Modern Docs, D04.1-D04.3)

enum DocsSourcePresentation {
    static func matches(_ lhs: TextBlockContent?, _ rhs: TextBlockContent?) -> Bool {
        guard lhs == rhs else { return false }
        guard let lhs, let rhs else { return true }
        return lhs.source.utf8.elementsEqual(rhs.source.utf8)
    }

    static func fullScreen(_ kind: TextDocSlashOption.Kind, classic: Bool) -> Bool {
        !classic && (kind == .code || kind == .equation)
    }

    static func fullScreen(content: TextBlockContent, classic: Bool) -> Bool {
        switch content {
        case .code: return fullScreen(.code, classic: classic)
        case .equation: return fullScreen(.equation, classic: classic)
        default: return false
        }
    }
}

private struct DocsSyntaxPicker: View {
    let themes: Bool
    let dark: Bool
    let original: String?
    @Binding var selection: String
    @State private var presented = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var options: [DocsSyntaxOption] {
        DocsSyntaxOption.list(themes: themes, dark: dark, original: original)
    }

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: themes ? "paintbrush" : "chevron.left.forwardslash.chevron.right")
        }
        .accessibilityLabel(themes ? "Choose syntax theme" : "Choose language")
        .accessibilityValue(Text(options.first(where: { $0.id == selection })?.name ?? selection))
        .popover(isPresented: $presented) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(options) { item in
                            Button {
                                selection = item.id
                                presented = false
                            } label: {
                                HStack(spacing: 9) {
                                    Group {
                                        if item.id == selection {
                                            Image(systemName: "checkmark").font(.callout.bold())
                                        } else {
                                            Color.clear
                                        }
                                    }
                                    .frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                                    if let palette = item.palette {
                                        Text("A")
                                            .font(.system(.caption, design: .monospaced).bold())
                                            .foregroundStyle(Color(uiColor: TextContentRenderer.uiColor(palette.keyword)))
                                            .frame(width: 27, height: 27)
                                            .background(Color(uiColor: TextContentRenderer.uiColor(palette.background)), in: Circle())
                                            .overlay(Circle().stroke(.secondary.opacity(0.3), lineWidth: 0.5))
                                            .accessibilityHidden(true)
                                    }
                                    Text(item.name).font(.body).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.id == selection ? .isSelected : [])
                            .id(item.id)
                        }
                    }
                }
                .scrollIndicators(.visible)
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
            }
            .frame(width: typeSize.isAccessibilitySize ? 300 : 252, height: 308)
            .presentationCompactAdaptation(.popover)
        }
    }
}

struct DocsSyntaxOption: Identifiable {
    let id: String
    let name: String
    let palette: DocsCodePalette?

    static func list(themes: Bool, dark: Bool, original: String?) -> [Self] {
        if themes {
            let theme = DocsCodeTheme.resolved(id: original)
            var choices = DocsCodeTheme.all.map { Self(id: $0.id, name: $0.displayName, palette: $0.palette(dark: dark)) }
            if theme.isUnknown {
                choices.insert(Self(id: theme.id, name: theme.displayName + " (Custom)", palette: theme.palette(dark: dark)), at: 0)
            }
            return choices
        }
        let language = DocsCodeLanguage.resolved(id: original, fallback: .plain)
        var choices = DocsCodeLanguage.all.map { Self(id: $0.id, name: $0.displayName, palette: nil) }
        if language.isUnknown {
            choices.insert(Self(id: language.id, name: language.displayName + " (Custom)", palette: nil), at: 0)
        }
        return choices
    }
}

struct DocsCodeSaveOptions {
    let legacy: TextBlockContent.Language
    let languageID: String?
    let themeID: String?

    init(legacy: TextBlockContent.Language, originalLanguage: String?, originalTheme: String?,
         language: DocsCodeLanguage.Resolved, theme: DocsCodeTheme.Resolved) {
        let sameLanguage = DocsCodeLanguage.resolved(id: originalLanguage, fallback: legacy).id == language.id
        let sameTheme = DocsCodeTheme.resolved(id: originalTheme).id == theme.id
        self.legacy = sameLanguage ? legacy : language.legacyLanguage
        languageID = sameLanguage ? originalLanguage : language.storedLanguageID
        themeID = sameTheme ? originalTheme : theme.storedThemeID
    }
}

struct DocsCodeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let request: AdvancedTextRequest
    let readOnly: Bool
    let commit: (TextBlockContent?) throws -> Void
    private let onSaveWithMetadata: ((TextBlockContent?, String?, String?) throws -> Void)?

    @State private var source: String
    @State private var languageID: String
    @State private var themeID: String
    @State private var wrapLines = true
    @State private var failure: String?
    @State private var copied = false
    @State private var confirmRemoval = false
    @State private var showPreview = false

    init(
        request: AdvancedTextRequest,
        readOnly: Bool,
        commit: @escaping (TextBlockContent?) throws -> Void,
        onSaveWithMetadata: ((TextBlockContent?, String?, String?) throws -> Void)? = nil
    ) {
        self.request = request
        self.readOnly = readOnly
        self.commit = commit
        self.onSaveWithMetadata = onSaveWithMetadata
        _source = State(initialValue: request.content.source)
        if case .code(let lang, _) = request.content {
            _languageID = State(initialValue: DocsCodeLanguage.resolved(id: request.codeLanguageID, fallback: lang).id)
        } else {
            _languageID = State(initialValue: "plain")
        }
        _themeID = State(initialValue: DocsCodeTheme.resolved(id: request.codeThemeID).id)
    }

    private var resolvedLanguage: DocsCodeLanguage.Resolved {
        DocsCodeLanguage.resolved(id: languageID, fallback: .plain)
    }

    private var resolvedTheme: DocsCodeTheme.Resolved {
        DocsCodeTheme.resolved(id: themeID)
    }

    private var saveOptions: DocsCodeSaveOptions {
        let legacy: TextBlockContent.Language
        if case .code(let original, _) = request.content { legacy = original }
        else { legacy = .plain }
        return DocsCodeSaveOptions(legacy: legacy, originalLanguage: request.codeLanguageID,
                                   originalTheme: request.codeThemeID, language: resolvedLanguage, theme: resolvedTheme)
    }

    private var codePalette: DocsCodePalette {
        resolvedTheme.palette(dark: scheme == .dark)
    }

    private var bgColor: Color { Color(uiColor: TextContentRenderer.uiColor(codePalette.background)) }
    private var barColor: Color { Color(uiColor: TextContentRenderer.uiColor(codePalette.gutterBackground)) }
    private var fgColor: Color { Color(uiColor: TextContentRenderer.uiColor(codePalette.foreground)) }

    private var codeOptions: some View {
        Menu {
            Section {
                Toggle("Wrap Lines", isOn: $wrapLines)
                if !readOnly {
                    Button(showPreview ? "Edit Source" : "Preview Highlighted Code",
                           systemImage: showPreview ? "pencil" : "eye") { showPreview.toggle() }
                }
            } header: {
                Text("\(resolvedLanguage.displayName) · \(resolvedTheme.displayName)")
            }
            if resolvedLanguage.isUnknown { Text("Custom ID preserved") }
            if resolvedTheme.isUnknown { Text("Custom theme uses Auto colors") }
            if !readOnly {
                Section {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    if request.existing != nil {
                        Button("Remove Code Block", role: .destructive) { confirmRemoval = true }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(showPreview ? "Preview" : "Code").font(.headline)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .foregroundStyle(fgColor)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Code options")
        .accessibilityValue(Text("\(resolvedLanguage.displayName), \(resolvedTheme.displayName)"))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if readOnly {
                    ScrollView(wrapLines ? .vertical : [.vertical, .horizontal], showsIndicators: true) {
                        DocsCodePreviewTextView(
                            source: source,
                            languageID: languageID,
                            themeID: themeID,
                            dark: scheme == .dark,
                            wrapLines: wrapLines
                        )
                        .frame(maxWidth: wrapLines ? .infinity : nil, alignment: .leading)
                        .padding(12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(bgColor)
                } else {
                    DocsSynchronizedCodeEditor(
                        source: $source,
                        languageID: languageID,
                        themeID: themeID,
                        dark: scheme == .dark,
                        wrapLines: wrapLines,
                        preview: showPreview
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(bgColor)
                }

                if let failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(barColor)
                }

            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(barColor, for: .navigationBar)
            .toolbarColorScheme(codePalette.isDark ? .dark : .light, for: .navigationBar)
            .confirmationDialog("Remove code block and keep the paragraph?", isPresented: $confirmRemoval) {
                Button("Remove Code Block", role: .destructive) { save(nil) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { codeOptions }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !readOnly {
                        DocsSyntaxPicker(themes: true, dark: scheme == .dark,
                                         original: request.codeThemeID, selection: $themeID)
                            .tint(fgColor)
                        DocsSyntaxPicker(themes: false, dark: scheme == .dark,
                                         original: request.codeLanguageID, selection: $languageID)
                            .tint(fgColor)
                    }

                    Button {
                        UIPasteboard.general.string = source
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .tint(fgColor)
                    .accessibilityLabel(copied ? "Source copied" : "Copy source")

                    if readOnly {
                        Button("Done") { dismiss() }
                    } else {
                        Button {
                            save(.code(saveOptions.legacy, source))
                        } label: {
                            Image(systemName: "checkmark")
                                .font(.body.bold())
                                .foregroundStyle(Color.black)
                                .frame(width: 32, height: 32)
                                .background(.cyan, in: Circle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Save code")
                    }
                }
            }
        }
        .environment(\.colorScheme, codePalette.isDark ? .dark : .light)
        .onChange(of: source) { _, _ in copied = false }
        .onChange(of: languageID) { _, _ in copied = false }
    }

    private func save(_ value: TextBlockContent?) {
        do {
            if let onSaveWithMetadata {
                let options = value == nil ? nil : saveOptions
                try onSaveWithMetadata(value, options?.languageID, options?.themeID)
            } else {
                try commit(value)
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}

struct DocsEquationPreview {
    private(set) var image: UIImage?
    private(set) var renderedSource: String?
    private(set) var issue: String?
    private var renderedDark = false

    @MainActor mutating func refresh(_ source: String, dark: Bool) {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            self = Self()
            return
        }
        do {
            image = try TextContentRenderer.equation(source, dark: dark)
            renderedSource = source
            renderedDark = dark
            issue = nil
        } catch {
            issue = error.localizedDescription
            if let previous = renderedSource, renderedDark != dark {
                image = try? TextContentRenderer.equation(previous, dark: dark)
                renderedDark = dark
            }
        }
    }
}

struct DocsEquationEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let request: AdvancedTextRequest
    let readOnly: Bool
    let commit: (TextBlockContent?) throws -> Void

    @State private var source: String
    @State private var current = DocsEquationPreview()
    @State private var failure: String?
    @State private var confirmRemoval = false

    @State private var snippetInput = DocsEquationInput()

    private let snippets = [
        ("\\frac{a}{b}", "a/b"),
        ("\\sqrt{x}", "√x"),
        ("\\sqrt[3]{x}", "∛x"),
        ("\\begin{aligned}x &= a+b \\\\ &= c\\end{aligned}", "Align"),
        ("\\begin{cases}x & x>0 \\\\ 0 & x\\leq 0\\end{cases}", "Cases"),
        ("\\begin{pmatrix}a & b \\\\ c & d\\end{pmatrix}", "Matrix"),
        ("x^{2}", "x²"),
        ("a_{n}", "aₙ"),
        ("\\sum", "∑"),
        ("\\int", "∫"),
        ("\\pi", "π"),
        ("\\alpha", "α"),
        ("\\leq", "≤"),
        ("\\geq", "≥")
    ]

    init(request: AdvancedTextRequest, readOnly: Bool, commit: @escaping (TextBlockContent?) throws -> Void) {
        self.request = request
        self.readOnly = readOnly
        self.commit = commit
        _source = State(initialValue: request.content.source)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Pinned preview directly above editable TeX source (Clip-10 06:10-06:54).
                VStack(spacing: 6) {
                    if let issue = current.issue {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text(issue)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                            Spacer()
                            if current.image != nil {
                                Text("Last valid preview")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                    }

                    Group {
                        if let img = current.image {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 132, alignment: .center)
                                .accessibilityLabel(current.renderedSource ?? source)
                        } else {
                            Text(current.issue == nil ? "Equation preview appears here" : source)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 132, alignment: .center)
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .secondarySystemGroupedBackground))

                Divider()

                if !readOnly {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(snippets, id: \.0) { token, label in
                                Button(label) {
                                    guard let next = snippetInput.insert(token, expected: source) else {
                                        failure = "Finish typing in the equation before inserting a symbol."
                                        return
                                    }
                                    failure = nil
                                    source = next
                                }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                    Divider()
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TEX SOURCE")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy Source", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = source
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)

                    if readOnly {
                        ScrollView {
                            Text(source)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                        }
                    } else {
                        DocsCodeInputRepresentable(source: $source, input: snippetInput, adaptiveTextColor: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 4)
                    }

                    if current.issue != nil && !readOnly {
                        Text("Saving stores this TeX source verbatim and displays it as monospace until fixed. Cancel restores the previous equation.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                    }
                }
                .background(Color(uiColor: .systemBackground))

                if let failure {
                    Text(failure)
                        .foregroundStyle(.red)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }

                if request.existing != nil && !readOnly {
                    Divider()
                    HStack {
                        Button("Remove Equation", role: .destructive) { confirmRemoval = true }
                            .font(.caption.weight(.semibold))
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                }
            }
            .navigationTitle("Equation")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: source, initial: true) { _, next in
                current.refresh(next, dark: scheme == .dark)
            }
            .onChange(of: scheme) { _, next in
                current.refresh(source, dark: next == .dark)
            }
            .confirmationDialog("Remove equation and keep the paragraph?", isPresented: $confirmRemoval) {
                Button("Remove Equation", role: .destructive) { save(nil) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(readOnly ? "Done" : "Cancel") { dismiss() }
                }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(.equation(source)) }
                            .disabled(source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func save(_ value: TextBlockContent?) {
        do { try commit(value) }
        catch { failure = error.localizedDescription }
    }
}

private struct DocsCodePreviewTextView: UIViewRepresentable {
    let source: String
    let languageID: String
    let themeID: String
    let dark: Bool
    var wrapLines: Bool = true

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        view.textContainer.widthTracksTextView = wrapLines
        view.textContainer.size = wrapLines
            ? CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)
            // Allow space for wide glyphs and tab stops even on a single long line.
            : CGSize(width: max(20_000, CGFloat(source.utf16.count + 1) * 48), height: .greatestFiniteMagnitude)
        view.attributedText = TextContentRenderer.code(
            source,
            languageID: languageID,
            fallback: .plain,
            themeID: themeID,
            dark: dark
        )
    }
}

/// Only immutable UTF-16 offsets leave the lexical worker. No UIKit objects cross actors.
struct DocsCodeScan: Sendable {
    let starts: [Int]
    let longestLine: Int
    let tokens: [(NSRange, TextBlockContent.Language.Token)]

    static func scan(_ source: String, language: String, tokenize: Bool = true) async throws -> Self {
        var starts = [0]
        var longest = 0
        var previousCR = false
        for (offset, unit) in source.utf16.enumerated() {
            if offset.isMultiple(of: 1024) { try Task.checkCancellation() }
            if unit == 10 && previousCR {
                starts[starts.count - 1] = offset + 1
            } else if unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029 {
                longest = max(longest, offset - starts[starts.count - 1])
                starts.append(offset + 1)
            }
            previousCR = unit == 13
        }
        longest = max(longest, source.utf16.count - starts[starts.count - 1])
        try Task.checkCancellation()
        let tokens = tokenize ? DocsCodeLanguage.resolved(id: language, fallback: .plain).tokens(source) : []
        try Task.checkCancellation()
        return Self(starts: starts, longestLine: longest, tokens: tokens)
    }

    func line(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func isActiveFragment(start: Int, caret: Int) -> Bool {
        line(at: start) == line(at: caret)
    }

    func visibleTokens(_ slice: NSRange) -> [(NSRange, TextBlockContent.Language.Token)] {
        var low = 0, high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(tokens[mid].0) <= slice.location { low = mid + 1 } else { high = mid }
        }
        return tokens[low...].prefix { $0.0.location < NSMaxRange(slice) }
            .map { (NSIntersectionRange($0.0, slice), $0.1) }
    }
}

/// UIKit container binding logical line numbers + subtle active-line band to `NSLayoutManager`
/// line fragments so soft-wrapped lines keep exact baseline alignment across scroll, zoom and rotation (`Clip-10`).
private final class DocsCodeGutterView: UIView {
    var scan: DocsCodeScan?
    weak var textView: UITextView?
    var palette: DocsCodePalette = DocsCodeTheme.autoDark {
        didSet {
            backgroundColor = TextContentRenderer.uiColor(palette.gutterBackground)
            setNeedsDisplay()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        contentMode = .redraw
        backgroundColor = TextContentRenderer.uiColor(palette.gutterBackground)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let textView else { return }
        let ctx = UIGraphicsGetCurrentContext()
        ctx?.setFillColor(TextContentRenderer.uiColor(palette.gutterBackground).cgColor)
        ctx?.fill(bounds)
        ctx?.setFillColor(TextContentRenderer.uiColor(palette.border).cgColor)
        ctx?.fill(CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height))

        let lm = textView.layoutManager
        let tc = textView.textContainer
        let text = textView.textStorage.string as NSString
        let insetTop = textView.textContainerInset.top
        let offsetY = textView.contentOffset.y
        let font = UIFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: TextContentRenderer.uiColor(palette.lineNumber)
        ]

        func drawNumber(_ lineNumber: Int, lineRect: CGRect) {
            let y = lineRect.minY + insetTop - offsetY
            guard y + lineRect.height >= -24, y <= bounds.height + 24 else { return }
            let label = "\(lineNumber)" as NSString
            let size = label.size(withAttributes: attrs)
            let drawPoint = CGPoint(x: bounds.width - 10 - size.width, y: y + (lineRect.height - size.height) * 0.5)
            label.draw(at: drawPoint, withAttributes: attrs)
        }

        if text.length == 0 {
            drawNumber(1, lineRect: CGRect(x: 0, y: 0, width: bounds.width, height: 20))
            return
        }

        guard let scan else { return }
        let viewport = textView.bounds.offsetBy(dx: -textView.textContainerInset.left, dy: -insetTop)
        let glyphRange = lm.glyphRange(forBoundingRect: viewport, in: tc)
        lm.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, glyphs, _ in
            let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let number = scan.line(at: chars.location)
            if number > 0, scan.starts[number - 1] == chars.location {
                drawNumber(number, lineRect: usedRect)
            }
        }

        if scan.starts.last == text.length, NSMaxRange(lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)) == text.length {
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 {
                drawNumber(scan.starts.count, lineRect: extra)
            }
        }
    }
}

struct DocsCodeIndent {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    static func edit(_ source: NSString, selection: NSRange, outdent: Bool) -> Self? {
        guard selection.location >= 0, selection.location <= source.length, selection.length >= 0,
              selection.length <= source.length - selection.location else { return nil }
        if !outdent && selection.length == 0 {
            return Self(range: selection, replacement: "\t",
                        selection: NSRange(location: selection.location + 1, length: 0))
        }
        // lineRange excludes the untouched line after a selected terminator.
        let span = source.lineRange(for: selection)
        var result = ""
        var cursor = span.location
        var start = selection.location
        var end = NSMaxRange(selection)
        while cursor < NSMaxRange(span) {
            let line = source.lineRange(for: NSRange(location: cursor, length: 1))
            let next = NSMaxRange(line)
            guard next > cursor, next <= NSMaxRange(span) else { return nil }
            var skip = 0
            if outdent {
                if source.character(at: cursor) == 9 {
                    skip = 1
                } else {
                    while skip < 4, cursor + skip < next, source.character(at: cursor + skip) == 32 {
                        skip += 1
                    }
                }
                start -= min(skip, max(0, selection.location - cursor))
                end -= min(skip, max(0, NSMaxRange(selection) - cursor))
            } else {
                result.append("\t")
                if cursor <= selection.location { start += 1 }
                end += 1
            }
            result += source.substring(with: NSRange(location: cursor + skip, length: next - cursor - skip))
            cursor = next
        }
        guard result.utf16.count != span.length else { return nil }
        return Self(range: span, replacement: result, selection: NSRange(location: start, length: end - start))
    }
}

private final class DocsActiveLineTextView: UITextView {
    override var keyCommands: [UIKeyCommand]? {
        let inherited = super.keyCommands ?? []
        guard isEditable, markedTextRange == nil else { return inherited }
        let indent = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(changeIndent(_:)))
        let outdent = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(changeIndent(_:)))
        indent.discoverabilityTitle = "Indent"
        outdent.discoverabilityTitle = "Outdent"
        indent.wantsPriorityOverSystemBehavior = true
        outdent.wantsPriorityOverSystemBehavior = true
        return [indent, outdent] + inherited
    }

    @objc private func changeIndent(_ command: UIKeyCommand) {
        guard isFirstResponder, isEditable, markedTextRange == nil,
              let edit = DocsCodeIndent.edit(textStorage.string as NSString, selection: selectedRange,
                                             outdent: command.modifierFlags.contains(.shift)),
              let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let range = textRange(from: start, to: end) else { return }
        replace(range, withText: edit.replacement)
        selectedRange = edit.selection
        scrollRangeToVisible(edit.selection)
    }

    var activeLineColor: UIColor = UIColor.white.withAlphaComponent(0.06) {
        didSet { setNeedsDisplay() }
    }

    var lines: DocsCodeScan?
    var didFinishComposition: (() -> Void)?

    override func unmarkText() {
        let wasMarked = markedTextRange != nil
        super.unmarkText()
        if wasMarked, markedTextRange == nil { didFinishComposition?() }
    }

    override func draw(_ rect: CGRect) {
        if isEditable, let ctx = UIGraphicsGetCurrentContext(), let lines, selectedRange.location != NSNotFound {
            let length = textStorage.length
            let caret = min(selectedRange.location, length)
            let dirty = bounds.intersection(rect)
            let top = textContainerInset.top
            let viewport = dirty.offsetBy(dx: -textContainerInset.left, dy: -top)
            let manager = layoutManager
            ctx.setFillColor(activeLineColor.cgColor)
            func paint(_ fragment: CGRect) {
                let band = CGRect(x: dirty.minX, y: fragment.minY + top, width: dirty.width, height: fragment.height)
                if dirty.intersects(band) { ctx.fill(dirty.intersection(band)) }
            }
            if !dirty.isEmpty {
                let visible = manager.glyphRange(forBoundingRect: viewport, in: textContainer)
                manager.enumerateLineFragments(forGlyphRange: visible) { fragment, _, _, glyphs, _ in
                    let start = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location
                    if lines.isActiveFragment(start: start, caret: caret) { paint(fragment) }
                }
                if caret == length, lines.starts.last == length,
                   length == 0 || NSMaxRange(manager.characterRange(forGlyphRange: visible, actualGlyphRange: nil)) == length {
                    let extra = manager.extraLineFragmentRect
                    paint(extra.height > 0 ? extra : CGRect(x: 0, y: 0, width: dirty.width, height: 20))
                }
            }
        }
        super.draw(rect)
    }
}

@MainActor
final class DocsCodePreviewSession {
    private var saved: (selection: NSRange, offset: CGPoint, focused: Bool)?

    func setPreview(_ preview: Bool, in editor: UITextView) {
        guard preview == (saved == nil) else { return }
        if preview {
            saved = (editor.selectedRange, editor.contentOffset, editor.isFirstResponder)
            editor.resignFirstResponder()
            editor.isEditable = false
        } else if let original = saved {
            saved = nil
            editor.isEditable = true
            let length = editor.textStorage.length
            if original.selection.location <= length, original.selection.length <= length - original.selection.location {
                editor.selectedRange = original.selection
            }
            if original.focused, editor.window != nil { editor.becomeFirstResponder() }
            editor.setContentOffset(original.offset, animated: false)
        }
    }
}

private final class DocsCodeContainerView: UIView {
    let previewSession = DocsCodePreviewSession()

    var viewportChanged: (() -> Void)?
    let gutter = DocsCodeGutterView()
    let textView = DocsActiveLineTextView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        gutter.textView = textView
        addSubview(gutter)
        addSubview(textView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let gutterWidth: CGFloat = gutter.isHidden ? 0 : 46
        gutter.frame = CGRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        textView.frame = CGRect(x: gutterWidth, y: 0, width: max(0, bounds.width - gutterWidth), height: bounds.height)
        gutter.setNeedsDisplay()
        viewportChanged?()
    }
}

private struct DocsSynchronizedCodeEditor: UIViewRepresentable {
    @Binding var source: String
    let languageID: String
    let themeID: String
    let dark: Bool
    let wrapLines: Bool
    let preview: Bool

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: DocsSynchronizedCodeEditor
        weak var gutter: DocsCodeGutterView?
        private var pendingHighlight: Task<Void, Never>?
        private var scheduled = false
        private var longestLine = 0
        private var painted: NSRange?
        private var generation = UUID()
        private var lastStyle = ""
        private var lastSource: String?
        private var composing = false
        private var styledScan: DocsCodeScan?

        func cancelHighlight() {
            generation = UUID()
            pendingHighlight?.cancel()
            pendingHighlight = nil
            painted = nil
            // Keep the last line map visible until the next generation is ready.
            styledScan = nil
            lastSource = nil
        }

        init(_ parent: DocsSynchronizedCodeEditor) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.source = textView.text
            applyHighlighting(to: textView, force: true)
            textView.setNeedsDisplay()
            gutter?.setNeedsDisplay()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            if composing != (textView.markedTextRange != nil) {
                applyHighlighting(to: textView, force: true)
            }
            textView.setNeedsDisplay()
            gutter?.setNeedsDisplay()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if let tv = scrollView as? UITextView { scheduleViewport(tv) }
            gutter?.setNeedsDisplay()
        }

        func applyHighlighting(to textView: UITextView, force: Bool = false) {
            let marked = textView.markedTextRange != nil
            let language = parent.languageID
            let style = "\(language)|\(parent.themeID)|\(parent.dark)"
            let source = textView.textStorage.string
            guard force || composing != marked || style != lastStyle || lastSource != source else { return }
            composing = marked
            cancelHighlight()
            let ticket = generation
            lastSource = source
            lastStyle = style
            pendingHighlight = Task { @MainActor [weak self, weak textView] in
                guard let scan = try? await DocsCodeScan.scan(source, language: language, tokenize: !marked),
                      !Task.isCancelled, let self, let textView, ticket == self.generation,
                      textView.textStorage.string == source else { return }
                if marked != (textView.markedTextRange != nil) {
                    self.applyHighlighting(to: textView, force: true)
                    return
                }
                self.pendingHighlight = nil
                self.gutter?.scan = scan
                (textView as? DocsActiveLineTextView)?.lines = scan
                textView.setNeedsDisplay()
                self.gutter?.setNeedsDisplay()
                guard !marked else { return }
                self.styledScan = scan
                self.longestLine = scan.longestLine
                self.sizeContainer(textView)
                self.scheduleViewport(textView)
            }
        }

        func sizeContainer(_ tv: UITextView) {
            let wrap = parent.wrapLines
            let width = wrap ? max(120, tv.bounds.width - 22)
                : max(20_000, CGFloat(longestLine + 1) * 48)
            if tv.textContainer.widthTracksTextView != wrap { tv.textContainer.widthTracksTextView = wrap }
            if tv.textContainer.size.width != width {
                tv.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            }
        }

        func scheduleViewport(_ tv: UITextView) {
            guard !scheduled, styledScan != nil else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self else { return }
                self.scheduled = false
                if let tv { self.installVisible(in: tv) }
            }
        }

        private func installVisible(in textView: UITextView) {
            guard let scan = styledScan, textView.markedTextRange == nil,
                  !textView.bounds.isEmpty, textView.textStorage.length > 0 else { return }
            let manager = textView.layoutManager
            let viewport = textView.bounds.offsetBy(dx: -textView.textContainerInset.left, dy: -textView.textContainerInset.top)
            let glyphs = manager.glyphRange(forBoundingRect: viewport, in: textView.textContainer)
            let visible = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            guard visible.length > 0, NSMaxRange(visible) <= textView.textStorage.length else { return }
            var start = visible.location
            if let painted, painted.location <= start, NSMaxRange(painted) > start {
                start = NSMaxRange(painted)
            }
            guard start < NSMaxRange(visible) else { return }
            let slice = NSRange(location: start, length: min(4096, NSMaxRange(visible) - start))
            painted = NSRange(location: visible.location, length: NSMaxRange(slice) - visible.location)
            if NSMaxRange(slice) < NSMaxRange(visible) { scheduleViewport(textView) }
            let palette = DocsCodeTheme.resolved(id: parent.themeID).palette(dark: parent.dark)
            let savedSelection = textView.selectedRange
            let baseFont = UIFont.monospacedSystemFont(ofSize: 14.5, weight: .regular)
            let storage = textView.textStorage
            storage.beginEditing()
            storage.addAttributes([
                .font: baseFont,
                .foregroundColor: TextContentRenderer.uiColor(palette.foreground)
            ], range: slice)
            for (range, kind) in scan.visibleTokens(slice) {
                guard NSMaxRange(range) <= storage.length else { continue }
                let tokenColor: DocsCodeColor
                switch kind {
                case .keyword: tokenColor = palette.keyword
                case .number: tokenColor = palette.number
                case .string: tokenColor = palette.string
                case .comment: tokenColor = palette.comment
                }
                storage.addAttribute(.foregroundColor, value: TextContentRenderer.uiColor(tokenColor), range: range)
            }
            storage.endEditing()
            if savedSelection != textView.selectedRange, savedSelection.location <= storage.length {
                textView.selectedRange = NSRange(
                    location: savedSelection.location,
                    length: min(savedSelection.length, storage.length - savedSelection.location)
                )
            }
            textView.typingAttributes = [
                .font: baseFont,
                .foregroundColor: TextContentRenderer.uiColor(palette.foreground)
            ]
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static func dismantleUIView(_ uiView: DocsCodeContainerView, coordinator: Coordinator) {
        coordinator.cancelHighlight()
        uiView.viewportChanged = nil
        uiView.textView.didFinishComposition = nil
        uiView.textView.delegate = nil
    }

    func makeUIView(context: Context) -> DocsCodeContainerView {
        let container = DocsCodeContainerView()
        let tv = container.textView
        tv.font = .monospacedSystemFont(ofSize: 14.5, weight: .regular)
        tv.backgroundColor = .clear
        tv.accessibilityLabel = "Source"
        tv.smartDashesType = .no
        tv.smartQuotesType = .no
        tv.smartInsertDeleteType = .no
        tv.autocorrectionType = .no
        tv.spellCheckingType = .no
        tv.autocapitalizationType = .none
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 20, right: 12)
        tv.text = source
        tv.delegate = context.coordinator
        tv.didFinishComposition = { [weak coordinator = context.coordinator, weak tv] in
            if let tv { coordinator?.applyHighlighting(to: tv) }
        }
        container.viewportChanged = { [weak coordinator = context.coordinator, weak tv] in
            if let tv { coordinator?.scheduleViewport(tv) }
        }
        context.coordinator.gutter = container.gutter
        return container
    }

    func updateUIView(_ container: DocsCodeContainerView, context: Context) {
        context.coordinator.parent = self
        let tv = container.textView
        let palette = DocsCodeTheme.resolved(id: themeID).palette(dark: dark)
        if container.gutter.isHidden != preview {
            container.previewSession.setPreview(preview, in: tv)
            container.gutter.isHidden = preview
            container.setNeedsLayout()
        }
        container.backgroundColor = TextContentRenderer.uiColor(palette.background)
        container.gutter.palette = palette
        tv.activeLineColor = TextContentRenderer.uiColor(palette.activeLineBackground)
        tv.tintColor = palette.isDark ? .cyan : .systemBlue
        if tv.markedTextRange == nil { context.coordinator.sizeContainer(tv) }
        if tv.text != source, tv.markedTextRange == nil {
            tv.text = source
        }
        context.coordinator.applyHighlighting(to: tv, force: false)
        container.gutter.setNeedsDisplay()
        tv.setNeedsDisplay()
    }
}

final class DocsEquationInput {
    weak var editor: UITextView?

    static func token(_ snippet: String, in source: NSString, selection: NSRange) -> String? {
        guard selection.location >= 0, selection.location <= source.length, selection.length >= 0,
              selection.length <= source.length - selection.location else { return nil }
        let end = NSMaxRange(selection)
        let before = selection.location > 0 ? source.character(at: selection.location - 1) : 0
        let after = end < source.length ? source.character(at: end) : 0
        func letter(_ unit: unichar) -> Bool { (65...90).contains(unit) || (97...122).contains(unit) }
        // Separate control words from adjacent letters without rewriting the surrounding TeX.
        let prefix = letter(before) && snippet.first?.isLetter == true ? " " : ""
        let suffix = letter(after) && snippet.last?.isLetter == true ? " " : ""
        return prefix + snippet + suffix
    }

    @MainActor func insert(_ snippet: String, expected: String) -> String? {
        guard let editor, editor.isEditable, editor.window != nil, editor.markedTextRange == nil,
              editor.textStorage.string.utf8.elementsEqual(expected.utf8),
              let token = Self.token(snippet, in: expected as NSString, selection: editor.selectedRange),
              editor.isFirstResponder || editor.becomeFirstResponder() else { return nil }
        editor.insertText(token)
        return editor.textStorage.string
    }
}

private struct DocsCodeInputRepresentable: UIViewRepresentable {
    @Binding var source: String
    let input: DocsEquationInput
    var adaptiveTextColor: Bool = false

    final class Coordinator: NSObject, UITextViewDelegate {
        let binding: Binding<String>
        init(_ binding: Binding<String>) { self.binding = binding }
        func textViewDidChange(_ textView: UITextView) { binding.wrappedValue = textView.text }
    }

    func makeCoordinator() -> Coordinator { Coordinator($source) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: 14.5, weight: .regular)
        view.backgroundColor = .clear
        view.textColor = adaptiveTextColor ? .label : .white
        view.accessibilityLabel = "Source"
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.autocapitalizationType = .none
        view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 20, right: 12)
        view.text = source
        view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
        input.editor = view
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != source, view.markedTextRange == nil {
            view.text = source
        }
    }
}

// MARK: - M6b: Craft V41 Bounded Single-Page Sketch (Distinct from Unbounded Whiteboard)

enum DocsSketchPage {
    static let standard = CGSize(width: 768, height: 512)

    @MainActor static func exportImage(_ sketch: DocsSketchObject, drawing: PKDrawing) -> UIImage? {
        guard (200...2048).contains(sketch.canvasWidth), (160...2048).contains(sketch.canvasHeight) else { return nil }
        let page = CGSize(width: sketch.canvasWidth, height: sketch.canvasHeight)
        let bounds = CGRect(origin: .zero, size: page)
        let paper = DocsSketchPaper(background: sketch.background)
            .frame(width: page.width, height: page.height)
        let renderer = ImageRenderer(content: paper)
        renderer.scale = 1
        guard let background = renderer.uiImage else { return nil }
        guard !drawing.strokes.isEmpty else { return background }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: page, format: format).image { _ in
            background.draw(in: bounds)
            drawing.image(from: bounds, scale: 1).draw(in: bounds)
        }
    }

    static func scale(for page: CGSize, in bounds: CGSize, inset: CGFloat = 14) -> CGFloat {
        guard bounds.width.isFinite, bounds.height.isFinite, page.width.isFinite, page.height.isFinite,
              page.width > 0, page.height > 0, bounds.width > inset * 2, bounds.height > inset * 2 else { return 0 }
        return min((bounds.width - inset * 2) / page.width, (bounds.height - inset * 2) / page.height)
    }
}

struct DocsSketchCardView: View {
    let sketch: DocsSketchObject
    let assetDirectory: URL
    let palette: VeritasThemePalette
    let readOnly: Bool
    let edit: () -> Void
    let remove: () -> Void

    private struct Request: Equatable {
        let sketch: DocsSketchObject
        let directory: URL
        let retry: Int
    }

    enum Preview {
        case unavailable, empty, artwork(UIImage)

        static func render(_ data: Data?, for sketch: DocsSketchObject) -> Self {
            guard let data, (try? PDFAndExportManager.validateAsset(sketch.drawingFilename, bytes: data)) != nil,
                  let drawing = try? PKDrawing(data: data) else { return .unavailable }
            guard !drawing.strokes.isEmpty else { return .empty }
            let bounds = CGRect(x: 0, y: 0, width: sketch.canvasWidth, height: sketch.canvasHeight)
            return .artwork(drawing.image(from: bounds, scale: min(1, 1024 / max(bounds.width, bounds.height))))
        }
    }

    @State private var result: (Request, Preview)?
    @State private var retry = 0
    @Environment(\.scenePhase) private var phase

    private var request: Request {
        Request(sketch: sketch, directory: assetDirectory, retry: retry)
    }

    private var preview: Preview? {
        guard let result, result.0 == request else { return nil }
        return result.1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(sketch.title, systemImage: "scribble.variable")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Text("Single page")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                Spacer()
                if !readOnly {
                    Menu {
                        Button("Edit Sketch", systemImage: "pencil", action: edit)
                        Button("Remove Sketch", systemImage: "trash", role: .destructive, action: remove)
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }

            ZStack {
                Color.primary.opacity(0.03)
                GeometryReader { geo in
                    let size = CGSize(width: sketch.canvasWidth, height: sketch.canvasHeight)
                    let factor = DocsSketchPage.scale(for: size, in: geo.size, inset: 8)
                    ZStack {
                        DocsSketchPaper(background: sketch.background)
                        if case .artwork(let img)? = preview {
                            Image(uiImage: img).resizable().scaledToFit()
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(factor)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                switch preview {
                case .none:
                    ProgressView("Loading sketch")
                case .unavailable?:
                    Label("Sketch unavailable", systemImage: "exclamationmark.triangle")
                        .font(.caption).padding(8).background(.regularMaterial, in: Capsule())
                case .artwork?:
                    EmptyView()
                case .empty?:
                    Text(readOnly ? "Empty sketch" : "Tap to sketch")
                        .font(.caption)
                        .foregroundStyle(sketch.background == .dark ? Color.white.opacity(0.7) : Color.black.opacity(0.65))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 220)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture { if !readOnly { edit() } }
            .task(id: phase == .active ? request : nil) {
                guard phase == .active else { return }
                let key = request
                let bytes = await Task.detached(priority: .utility) { () -> Data? in
                    guard let url = DocsExportFiles.localAsset(key.sketch.drawingFilename, directory: key.directory)
                    else { return nil }
                    return try? Data(contentsOf: url)
                }.value
                guard !Task.isCancelled, request == key else { return }
                result = (key, Preview.render(bytes, for: key.sketch))
            }
            if case .unavailable? = preview {
                Button("Retry sketch preview") { retry &+= 1 }
                    .font(.caption)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Finite single-page PencilKit Sketch editor inside Docs (V41: "Pages Note, only one page!").
struct DocsSketchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var saveFailed = false
    @State private var title: String
    @State private var background: DocsSketchBackground
    @State private var drawing: PKDrawing
    @State private var undoTrigger = 0
    @State private var redoTrigger = 0
    @State private var clearTrigger = 0

    let canvasSize: CGSize
    let onSave: (String, DocsSketchBackground, Data) -> Bool

    init(
        title: String = "Sketch",
        background: DocsSketchBackground = .blank,
        drawing: PKDrawing = PKDrawing(),
        canvasSize: CGSize = DocsSketchPage.standard,
        onSave: @escaping (String, DocsSketchBackground, Data) -> Bool
    ) {
        _title = State(initialValue: title)
        _background = State(initialValue: background)
        _drawing = State(initialValue: drawing)
        self.canvasSize = canvasSize
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let scale = DocsSketchPage.scale(for: canvasSize, in: geo.size)
                    ZStack {
                        Color(uiColor: .secondarySystemBackground).ignoresSafeArea()
                        ZStack {
                            DocsSketchPaper(background: background)
                            DocsSketchCanvasRepresentable(
                                drawing: $drawing,
                                undoTrigger: undoTrigger,
                                redoTrigger: redoTrigger,
                                clearTrigger: clearTrigger
                            )
                        }
                        // PencilKit always receives the saved page, even when the pane is narrow.
                        .frame(width: canvasSize.width, height: canvasSize.height)
                        .clipped()
                        .scaleEffect(scale)
                        .frame(width: canvasSize.width * scale, height: canvasSize.height * scale)
                        .allowsHitTesting(scale > 0)
                        .overlay(Rectangle().stroke(Color.primary.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
                        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                    }
                }
            }
            .navigationTitle("Single-Page Sketch")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Sketch could not be saved", isPresented: $saveFailed) {
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("Your drawing is still open. Check available storage and the destination before retrying.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        ForEach(DocsSketchBackground.allCases, id: \.rawValue) { bg in
                            Button {
                                background = bg
                            } label: {
                                Label(bg.label, systemImage: background == bg ? "checkmark" : "square")
                            }
                        }
                    } label: {
                        Image(systemName: "rectangle.grid.2x2")
                    }
                    .accessibilityLabel("Sketch paper style")

                    Button { undoTrigger += 1 } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .accessibilityLabel("Undo")

                    Button { redoTrigger += 1 } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .accessibilityLabel("Redo")

                    if !drawing.strokes.isEmpty {
                        Button(role: .destructive) { clearTrigger += 1 } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Clear sketch")
                    }

                    Button {
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if onSave(name.isEmpty ? "Sketch" : title, background, drawing.dataRepresentation()) {
                            dismiss()
                        } else {
                            saveFailed = true
                        }
                    } label: {
                        Image(systemName: "checkmark").fontWeight(.bold)
                    }
                    .accessibilityLabel("Save sketch")
                }
            }
        }
    }

}

private struct DocsSketchPaper: View {
    let background: DocsSketchBackground

    var body: some View {
        let base: Color = background == .dark ? Color(white: 0.09) : .white
        ZStack {
            base
            if background == .grid {
                Canvas { ctx, size in
                    var path = Path()
                    var x: CGFloat = 24
                    while x < size.width {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                        x += 24
                    }
                    var y: CGFloat = 24
                    while y < size.height {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        y += 24
                    }
                    ctx.stroke(path, with: .color(.black.opacity(0.08)), lineWidth: 0.75)
                }
            } else if background == .lined {
                Canvas { ctx, size in
                    var path = Path()
                    var y: CGFloat = 28
                    while y < size.height {
                        path.move(to: CGPoint(x: 16, y: y))
                        path.addLine(to: CGPoint(x: size.width - 16, y: y))
                        y += 28
                    }
                    ctx.stroke(path, with: .color(.black.opacity(0.10)), lineWidth: 0.75)
                }
            }
        }
    }
}

private struct DocsSketchCanvasRepresentable: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let undoTrigger: Int
    let redoTrigger: Int
    let clearTrigger: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.isScrollEnabled = false
        canvas.bounces = false
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        let picker = PKToolPicker()
        context.coordinator.toolPicker = picker
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        if context.coordinator.lastUndo != undoTrigger {
            context.coordinator.lastUndo = undoTrigger
            uiView.undoManager?.undo()
            drawing = uiView.drawing
        }
        if context.coordinator.lastRedo != redoTrigger {
            context.coordinator.lastRedo = redoTrigger
            uiView.undoManager?.redo()
            drawing = uiView.drawing
        }
        if context.coordinator.lastClear != clearTrigger {
            context.coordinator.lastClear = clearTrigger
            uiView.drawing = PKDrawing()
            drawing = PKDrawing()
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: DocsSketchCanvasRepresentable
        var toolPicker: PKToolPicker?
        var lastUndo = 0
        var lastRedo = 0
        var lastClear = 0
        init(_ parent: DocsSketchCanvasRepresentable) { self.parent = parent }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            parent.drawing = canvasView.drawing
        }
    }
}

// MARK: - M6c: Craft V52 Searchable Template Gallery (Modern Docs)

/// Pin the actual candidate used for preview. The gallery never asks a second
/// factory call to guess what the user approved, or stores a full note in a view.
final class DocsTemplateSample: Hashable {
    let document: VeritasDocument
    let example: VeritasDocument?
    let summary: String?
    let accent: String

    init(document: VeritasDocument, example: VeritasDocument? = nil, summary: String? = nil, accent: String) {
        self.document = document
        self.example = example
        self.summary = summary
        self.accent = accent
    }

    static func == (lhs: DocsTemplateSample, rhs: DocsTemplateSample) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    func source(filled: Bool) -> VeritasDocument {
        if filled, let example { return example }
        return document
    }

    struct Row: Identifiable {
        let id: UUID
        let heading: Bool
        let depth: Int
        let text: String
        var tables = [VeritasTableObject]()
    }

    func rows(filled: Bool) -> [Row] {
        let note = source(filled: filled)
        let index = TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks)
        let text = note.richBodyPlainText as NSString
        var result = index.blocks.indices.map { i in
            let block = index.blocks[i]
            return Row(id: block.id, heading: block.kind != .paragraph, depth: block.depth,
                       text: text.substring(with: index.range(i)).trimmingCharacters(in: .newlines))
        }
        for table in note.tables {
            let offset = table.isAnchored ? table.anchorCharIndex ?? index.length : index.length
            let row = index.index(at: min(index.length, max(0, offset)))
            result[row].tables.append(table)
        }
        return result
    }
}

private struct DocsTemplatePreview: View {
    let sample: DocsTemplateSample
    let store: VeritasLibraryStore
    let insert: (VeritasDocument) throws -> Void
    @State private var filled = false
    @State private var failure: String?
    @State private var inserting = false

    private var accent: Color { DocsPageLayout.color(hex: sample.accent) ?? .accentColor }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let summary = sample.summary { Text(summary).font(.callout).foregroundStyle(.secondary) }
                if sample.document.isContentTemplate == true {
                    Text("Text and table preview. Photos copy with the template. Linked Collections stay shared.")
                        .font(.callout).foregroundStyle(.secondary)
                    if !sample.document.images.isEmpty || !sample.document.collectionReferences.isEmpty {
                        Text("\(sample.document.images.count) photos · \(sample.document.collectionReferences.count) Collection links")
                            .font(.caption)
                    }
                }
                if sample.example != nil {
                    Picker("Template contents", selection: $filled) {
                        Text("Blank").tag(false)
                        Text("Example").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                ForEach(sample.rows(filled: filled)) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(row.text)
                            .font(row.heading ? (row.depth == 0 ? .title2.bold() : .headline) : .body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(row.tables) { table in previewGrid(table) }
                    }
                    .padding(.leading, CGFloat(min(4, row.depth)) * 10)
                    .padding(.top, row.heading ? 8 : 0)
                }
            }
            .disabled(inserting)
            .padding(20)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(14)
        }
        .background(accent.opacity(0.16))
        .navigationTitle(sample.document.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
                Button {
                    guard !inserting else { return }
                    failure = nil
                    if sample.document.isContentTemplate == true {
                        inserting = true
                    } else {
                        do {
                            try insert(sample.source(filled: filled))
                            inserting = true
                        } catch { failure = error.localizedDescription }
                    }
                } label: {
                    Text(inserting ? "Inserting…" : (filled ? "Insert Example" : "Use Template"))
                        .font(.headline).frame(maxWidth: 300, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .disabled(inserting)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial)
        }
        .task(id: inserting) {
            guard inserting, sample.document.isContentTemplate == true else { return }
            do {
                let template = try await TextNoteLibrary.template(sample.document.id, store: store,
                                                                  expected: sample.document)
                try Task.checkCancellation()
                try insert(template)
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
                inserting = false
            }
        }
    }

    private func previewGrid(_ table: VeritasTableObject) -> some View {
        // Built-ins are small and local. Personal previews show source without
        // evaluating a potentially large dependency tree while browsing.
        let calculation = sample.document.isContentTemplate == true ? nil : TableCalculation(table)
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 1, verticalSpacing: 1) {
                ForEach(0..<min(12, max(0, table.rows)), id: \.self) { row in
                    GridRow {
                        ForEach(0..<min(8, max(0, table.columns)), id: \.self) { col in
                            let cell = table.cell(row: row, col: col)
                            VStack(alignment: .leading, spacing: 2) {
                                if cell.isFormula == true, let calculation {
                                    Text(calculation.display(cell))
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                }
                                Text(cell.text)
                                    .font(cell.isFormula == true ? .caption.monospaced() : .subheadline)
                                    .fontWeight(row == 0 ? .semibold : .regular)
                            }
                            .padding(8)
                            .frame(minWidth: 108, minHeight: 36, alignment: .leading)
                            .background(row == 0 ? accent.opacity(0.16) : Color(uiColor: .systemBackground))
                        }
                    }
                }
            }
            .padding(1)
            .background(Color.primary.opacity(0.12))
            if table.rows > 12 || table.columns > 8 {
                Text("Preview shows up to 12 rows and 8 columns. All cells will be inserted.").font(.caption)
            }
        }
    }
}

private struct DocsTemplateThumbnail: View {
    let item: DocsTemplateCardDescriptor
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.system(size: 13, weight: .bold, design: .serif))
                .foregroundStyle(.primary)
                .lineLimit(2)
            ForEach(item.previewLines.prefix(3), id: \.self) { line in
                Text(line)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if item.includesTable {
                Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                    ForEach(0..<3, id: \.self) { row in
                        GridRow {
                            ForEach(0..<3, id: \.self) { _ in
                                Rectangle().fill(accent.opacity(row == 0 ? 0.28 : 0.10))
                                    .frame(height: 10)
                            }
                        }
                    }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(7)
        .background(accent.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct DocsTemplateGallerySheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let currentID: UUID
    let designated: Bool
    let toggle: () throws -> Void
    let insert: (VeritasDocument) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var sources: [NoteCardSummary]?
    @State private var failures = 0
    @State private var error: String?
    @State private var loading: UUID?

    @State private var sample: DocsTemplateSample?

    private var filteredBuiltIns: [DocsTemplateCardDescriptor] {
        DocsTemplateCardDescriptor.filter(DocsTemplateCardDescriptor.builtIns, query: query)
    }

    private var filteredSources: [NoteCardSummary] {
        guard let sources else { return [] }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sources }
        return sources.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 16)
                    }

                    ForEach(DocsTemplateCategory.allCases, id: \.rawValue) { category in
                        let items = filteredBuiltIns.filter { $0.category == category }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(category.rawValue.uppercased())
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 16)
                                ScrollView(.horizontal) {
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(items) { item in templateCard(item) }
                                    }
                                    .scrollTargetLayout()
                                }
                                .contentMargins(.horizontal, 16, for: .scrollContent)
                                .scrollIndicators(.hidden)
                                .scrollTargetBehavior(.viewAligned)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("MY TEMPLATES")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(designated ? "Stop Using This Note" : "Use This Note as Template") {
                                do { try toggle() }
                                catch { self.error = error.localizedDescription }
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 16)

                        if sources == nil {
                            ProgressView().padding(.horizontal, 16)
                        } else if filteredSources.isEmpty {
                            Text("Mark any Doc as a template to reuse it with fresh block IDs and preserved shared Collection references.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(filteredSources) { source in
                                    Button {
                                        loading = source.id
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "doc.richtext")
                                                .foregroundStyle(Color.accentColor)
                                            Text(source.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Text("Use")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                        .padding(12)
                                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        if failures > 0 {
                            Text("Some Text Notes could not be read.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                        }
                    }

                    Text("Built-in templates insert independent fresh copies at the cursor in one Undo step. User templates keep intentional shared Collection references.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
                .padding(.top, 10)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search templates")
            .disabled(loading != nil)
            .overlay { if loading != nil { ProgressView() } }
            .navigationDestination(item: $sample) { candidate in
                DocsTemplatePreview(sample: candidate, store: store, insert: insert)
            }
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                let (cards, skipped) = await TextNoteLibrary.scan(store, summaries: summaries) { doc -> [NoteCardSummary] in
                    doc.isContentTemplate == true ? [NoteCardSummary(from: doc)] : []
                }
                guard !Task.isCancelled else { return }
                sources = cards.filter { $0.id != currentID }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                failures = skipped
            }
            .task(id: loading) {
                guard let id = loading else { return }
                defer { loading = nil }
                do {
                    let template = try await TextNoteLibrary.preview(id, store: store)
                    guard !Task.isCancelled, loading == id else { return }
                    sample = DocsTemplateSample(document: template, accent: "#42768E")
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
        }
    }

    private func templateCard(_ item: DocsTemplateCardDescriptor) -> some View {
        let accent = DocsPageLayout.color(hex: item.accentHex) ?? .accentColor
        return Button {
            let example: VeritasDocument?
            switch item.id {
            case "lab-report": example = TextTemplatePreset.labReport(filled: true)
            case "revision-schedule": example = TextTemplatePreset.revisionWeek(filled: true)
            case "expense-tracker": example = TextTemplatePreset.expenseReview(filled: true)
            default: example = DocsTemplateBuilder.workflow(item.id, filled: true)
            }
            sample = DocsTemplateSample(document: document(for: item), example: example, summary: item.summary, accent: item.accentHex)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                DocsTemplateThumbnail(item: item, accent: accent)
                    .frame(width: cardWidth, height: cardWidth * 1.14)
                Text(item.title)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(largeLabels ? nil : 2)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: cardWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityHint(Text(item.summary))
    }

    private var largeLabels: Bool { typeSize.isAccessibilitySize }
    private var cardWidth: CGFloat { largeLabels ? 218 : 156 }

    private func document(for item: DocsTemplateCardDescriptor) -> VeritasDocument {
        if let plan = DocsTemplateBuilder.workflow(item.id, filled: false) { return plan }
        switch item.id {
        case "lab-report": return TextTemplatePreset.lab.document
        case "revision-schedule": return TextTemplatePreset.revision.document
        case "expense-tracker": return TextTemplatePreset.expenseReview(filled: false)
        default:
            return Self.structuredTemplate(
                title: item.title,
                sections: [(item.title, item.previewLines, false)]
            )
        }
    }

    /// 8O.7 / G13: Builds a real structured template document with fresh block UUIDs,
    /// collapsible section headers, nested child paragraphs, and actual `TextBlockTask` metadata.
    static func structuredTemplate(
        title: String,
        sections: [(heading: String, items: [String], areTasks: Bool)]
    ) -> VeritasDocument {
        var lines = [String]()
        var blocks = [TextBlock]()
        for section in sections {
            lines.append(section.heading)
            blocks.append(TextBlock(kind: .section, depth: 0))
            for item in section.items {
                lines.append(item)
                var child = TextBlock(kind: .paragraph, depth: 1)
                if section.areTasks || item.hasPrefix("○ ") || item.hasPrefix("☑ ") {
                    child.task = TextBlockTask()
                }
                blocks.append(child)
            }
        }
        var doc = VeritasDocument(title: title, layoutMode: .textDocument,
                                  richBodyPlainText: lines.joined(separator: "\n"))
        doc.textBlocks = blocks
        return doc
    }
}
