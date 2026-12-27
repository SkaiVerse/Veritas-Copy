import SwiftUI
import UIKit
import PencilKit
import DocumentModel

// MARK: - M6a: Craft V46 Line-Numbered Code Editor & Equation Editor (Modern Docs)

struct DocsCodeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: AdvancedTextRequest
    let readOnly: Bool
    let commit: (TextBlockContent?) throws -> Void

    @State private var source: String
    @State private var language: TextBlockContent.Language
    @State private var failure: String?
    @State private var copied = false
    @State private var confirmRemoval = false
    @State private var showPreview = false

    init(request: AdvancedTextRequest, readOnly: Bool, commit: @escaping (TextBlockContent?) throws -> Void) {
        self.request = request
        self.readOnly = readOnly
        self.commit = commit
        _source = State(initialValue: request.content.source)
        if case .code(let lang, _) = request.content {
            _language = State(initialValue: lang)
        } else {
            _language = State(initialValue: .plain)
        }
    }

    private var lineCount: Int {
        max(1, source.components(separatedBy: "\n").count)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showPreview {
                    ScrollView {
                        DocsCodePreviewTextView(source: source, language: language, dark: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.11))
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        // Line-number gutter (Craft V46 0:07)
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .trailing, spacing: 0) {
                                ForEach(1...max(lineCount, 3), id: \.self) { num in
                                    Text("\(num)")
                                        .font(.system(size: 13.5, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.36))
                                        .frame(height: 20.5, alignment: .trailing)
                                }
                            }
                            .padding(.top, 12)
                            .padding(.horizontal, 10)
                        }
                        .frame(width: 44)
                        .background(Color(white: 0.08))

                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 1)

                        if readOnly {
                            ScrollView {
                                DocsCodePreviewTextView(source: source, language: language, dark: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                        } else {
                            DocsCodeInputRepresentable(source: $source)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .background(Color(white: 0.12))
                }

                if let failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color(white: 0.10))
                }

                if request.existing != nil && !readOnly {
                    Divider().opacity(0.25)
                    HStack {
                        Button("Remove Code Block", role: .destructive) { confirmRemoval = true }
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text(language.rawValue)
                            .font(.caption2)
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(white: 0.09))
                }
            }
            .navigationTitle("Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color(white: 0.10), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .confirmationDialog("Remove code block and keep the paragraph?", isPresented: $confirmRemoval) {
                Button("Remove Code Block", role: .destructive) { save(nil) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(readOnly ? "Done" : "Cancel") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showPreview.toggle()
                    } label: {
                        Image(systemName: showPreview ? "pencil" : "eye")
                    }
                    .accessibilityLabel(showPreview ? "Edit source" : "Preview highlighted code")

                    Menu {
                        ForEach(TextBlockContent.Language.allCases, id: \.self) { lang in
                            Button {
                                language = lang
                            } label: {
                                Label(lang.rawValue, systemImage: language == lang ? "checkmark" : "chevron.left.forwardslash.chevron.right")
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                    }
                    .disabled(readOnly)
                    .accessibilityLabel("Choose language")

                    Button {
                        UIPasteboard.general.string = source
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel("Copy source")

                    if !readOnly {
                        Button {
                            save(.code(language, source))
                        } label: {
                            Image(systemName: "checkmark")
                                .fontWeight(.bold)
                        }
                        .tint(.cyan)
                        .disabled(source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Save code")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: source) { _, _ in copied = false }
        .onChange(of: language) { _, _ in copied = false }
    }

    private func save(_ value: TextBlockContent?) {
        do { try commit(value) }
        catch { failure = error.localizedDescription }
    }
}

struct DocsEquationEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let request: AdvancedTextRequest
    let readOnly: Bool
    let commit: (TextBlockContent?) throws -> Void

    @State private var source: String
    @State private var failure: String?
    @State private var confirmRemoval = false

    private let snippets = [
        ("\\frac{a}{b}", "a/b"),
        ("\\sqrt{x}", "√x"),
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

    private var previewIssue: String? {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do { _ = try TextContentRenderer.equation(source, dark: scheme == .dark); return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Preview") {
                    if let previewIssue {
                        Label(previewIssue, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Group {
                        if let img = try? TextContentRenderer.equation(source, dark: scheme == .dark) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 140, alignment: .center)
                        } else {
                            Text(source.isEmpty ? "Equation preview appears here" : source)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 88, alignment: .center)
                        }
                    }
                    .padding(.vertical, 8)
                }

                if !readOnly {
                    Section("Quick Insert") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(snippets, id: \.0) { token, label in
                                    Button(label) {
                                        source += (source.isEmpty ? "" : " ") + token
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section("TeX Source") {
                    if readOnly {
                        Text(source).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    } else {
                        DocsCodeInputRepresentable(source: $source, adaptiveTextColor: true)
                            .frame(height: 150)
                    }
                    Button("Copy Source", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = source
                    }
                }

                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }

                if request.existing != nil && !readOnly {
                    Section {
                        Button("Remove Equation", role: .destructive) { confirmRemoval = true }
                    }
                }
            }
            .navigationTitle("Equation")
            .navigationBarTitleDisplayMode(.inline)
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
    let language: TextBlockContent.Language
    let dark: Bool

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
        view.attributedText = TextContentRenderer.code(source, language: language, dark: dark)
    }
}

private struct DocsCodeInputRepresentable: UIViewRepresentable {
    @Binding var source: String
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

struct DocsSketchCardView: View {
    let sketch: DocsSketchObject
    let assetDirectory: URL
    let palette: VeritasThemePalette
    let readOnly: Bool
    let edit: () -> Void
    let remove: () -> Void

    private var previewImage: UIImage? {
        let url = PDFAndExportManager.resolveAssetURL(filename: sketch.drawingFilename, assetDirectory: assetDirectory)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data),
              !drawing.strokes.isEmpty else { return nil }
        let canvasBounds = CGRect(x: 0, y: 0, width: sketch.canvasWidth, height: sketch.canvasHeight)
        return drawing.image(from: canvasBounds, scale: 1.0)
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
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(sketch.background == .dark ? Color(white: 0.10) : Color.white)
                if let img = previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(8)
                } else {
                    Text(readOnly ? "Empty sketch" : "Tap to sketch")
                        .font(.caption)
                        .foregroundStyle(sketch.background == .dark ? Color.white.opacity(0.55) : Color.secondary)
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

    let onSave: (String, DocsSketchBackground, Data) -> Bool

    init(
        title: String = "Sketch",
        background: DocsSketchBackground = .blank,
        existingData: Data? = nil,
        onSave: @escaping (String, DocsSketchBackground, Data) -> Bool
    ) {
        _title = State(initialValue: title)
        _background = State(initialValue: background)
        _drawing = State(initialValue: existingData.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing())
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let pageW = min(geo.size.width - 28, 768)
                    let pageH = min(geo.size.height - 28, pageW * (2.0 / 3.0))
                    ZStack {
                        Color(uiColor: .secondarySystemBackground).ignoresSafeArea()
                        ZStack {
                            sketchBackdrop
                            DocsSketchCanvasRepresentable(
                                drawing: $drawing,
                                undoTrigger: undoTrigger,
                                redoTrigger: redoTrigger,
                                clearTrigger: clearTrigger
                            )
                        }
                        .frame(width: max(220, pageW), height: max(180, pageH))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.primary.opacity(0.18), lineWidth: 1)
                        )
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

    @ViewBuilder
    private var sketchBackdrop: some View {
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
                    ctx.stroke(path, with: .color(.primary.opacity(0.08)), lineWidth: 0.75)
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
                    ctx.stroke(path, with: .color(.primary.opacity(0.10)), lineWidth: 0.75)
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

struct DocsTemplateGallerySheet: View {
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

                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 12)], spacing: 12) {
                                    ForEach(items) { item in
                                        templateCard(item)
                                    }
                                }
                                .padding(.horizontal, 16)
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
            .searchable(text: $query, prompt: "Search templates")
            .disabled(loading != nil)
            .overlay { if loading != nil { ProgressView() } }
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
                    let template = try await TextNoteLibrary.template(id, store: store)
                    try Task.checkCancellation()
                    try insert(template)
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func templateCard(_ item: DocsTemplateCardDescriptor) -> some View {
        let accent = DocsPageLayout.color(hex: item.accentHex) ?? .accentColor
        return Button {
            do { try insert(document(for: item)) }
            catch { self.error = error.localizedDescription }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(item.previewLines.prefix(4), id: \.self) { line in
                        Text(line)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if item.includesTable {
                        Label("Formula Table", systemImage: "tablecells")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.top, 2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 84, alignment: .topLeading)
                .background(accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.09), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func document(for item: DocsTemplateCardDescriptor) -> VeritasDocument {
        switch item.id {
        case "lab-report": return TextTemplatePreset.lab.document
        case "revision-schedule": return TextTemplatePreset.revision.document
        case "expense-tracker": return TextTemplatePreset.expenses.document
        case "meeting-notes":
            return Self.structuredTemplate(
                title: "Meeting Notes",
                sections: [
                    ("Agenda", ["Topic 1", "Topic 2"], false),
                    ("Discussion", ["Key point", "Context"], false),
                    ("Decisions", ["Decision 1"], false),
                    ("Action Items", ["○ Follow up on next steps", "○ Share summary with team"], true)
                ]
            )
        case "weekly-review":
            return Self.structuredTemplate(
                title: "Weekly Review",
                sections: [
                    ("Wins", ["Highlight from this week"], false),
                    ("Lessons Learned", ["What to keep or adjust"], false),
                    ("Open Loops", ["○ Review pending items"], true),
                    ("Next Week's Priorities", ["○ Top priority 1", "○ Top priority 2"], true)
                ]
            )
        case "reading-log":
            return Self.structuredTemplate(
                title: "Reading Log",
                sections: [
                    ("Summary", ["Main idea in 2–3 sentences"], false),
                    ("Key Quotes", ["\"Memorable quote\""], false),
                    ("Questions", ["○ Follow-up question to explore"], true)
                ]
            )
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
