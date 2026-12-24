import SwiftUI
import DocumentModel

extension TextBlockContent {
    var previewHeight: CGFloat {
        switch self {
        case .code(_, let source): return min(270, 82 + CGFloat(source.prefix(2048).filter { $0 == "\n" }.count) * 19)
        case .equation: return 142
        case .whiteboard: return 205
        case .pageBreak: return 40
        }
    }
}

struct AdvancedTextRequest: Identifiable {
    let id = UUID()
    let snapshot: TextBlockSnapshot
    let existing: UUID?
    let content: TextBlockContent
}

struct AdvancedTextPreview: View {
    let content: TextBlockContent
    let dark: Bool
    let readOnly: Bool
    let edit: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(content.title, systemImage: symbol).font(.caption.bold()).lineLimit(1)
                Spacer()
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = content.source
                    copied = true
                }
                Button(readOnly ? "View" : "Edit", action: edit)
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
            .tint(dark ? .cyan : .blue)
            ContentSample(content: content, dark: dark)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .foregroundStyle(dark ? Color.white : Color.black)
        .background(dark ? Color(white: 0.16) : Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.2)).allowsHitTesting(false))
        .onChange(of: content) { _, _ in copied = false }
    }

    private var symbol: String {
        if case .equation = content { return "function" }
        return "chevron.left.forwardslash.chevron.right"
    }
}

private struct ContentSample: View {
    let content: TextBlockContent
    let dark: Bool

    var body: some View {
        switch content {
        case .code(let language, let value):
            CodeSample(source: value, language: language, dark: dark)
        case .whiteboard, .pageBreak:
            Text(content.source)
        case .equation(let source):
            if let image = try? TextContentRenderer.equation(source, dark: dark) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(source)
            } else {
                ScrollView { Text(source).font(.system(.body, design: .monospaced)).textSelection(.enabled) }
            }
        }
    }
}

private struct CodeSample: UIViewRepresentable {
    let source: String
    let language: TextBlockContent.Language
    let dark: Bool
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        let key = "\(language.rawValue)-\(dark)"
        guard view.text != source || view.accessibilityIdentifier != key else { return }
        view.accessibilityIdentifier = key
        view.attributedText = TextContentRenderer.code(source, language: language, dark: dark)
    }
}

private struct SourceEditor: UIViewRepresentable {
    @Binding var source: String
    final class Coordinator: NSObject, UITextViewDelegate {
        let binding: Binding<String>
        init(_ binding: Binding<String>) { self.binding = binding }
        func textViewDidChange(_ textView: UITextView) { binding.wrappedValue = textView.text }
    }
    func makeCoordinator() -> Coordinator { Coordinator($source) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: 16, weight: .regular)
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.autocapitalizationType = .none
        view.accessibilityLabel = "Source"
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != source, view.markedTextRange == nil { view.text = source }
    }
}

struct AdvancedTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let request: AdvancedTextRequest
    let readOnly: Bool
    let commit: (TextBlockContent?) throws -> Void
    @State private var source: String
    @State private var language: TextBlockContent.Language
    @State private var failure: String?
    @State private var confirmRemoval = false

    init(request: AdvancedTextRequest, readOnly: Bool, commit: @escaping (TextBlockContent?) throws -> Void) {
        self.request = request
        self.readOnly = readOnly
        self.commit = commit
        _source = State(initialValue: request.content.source)
        if case .code(let language, _) = request.content { _language = State(initialValue: language) }
        else { _language = State(initialValue: .plain) }
    }

    private var draft: TextBlockContent {
        if case .code = request.content { return .code(language, source) }
        return .equation(source)
    }

    private var issue: String? {
        guard case .equation = draft, !source.isEmpty else { return nil }
        do { _ = try TextContentRenderer.equation(source, dark: false); return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if case .code = draft {
                        Picker("Language", selection: $language) {
                            ForEach(TextBlockContent.Language.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.disabled(readOnly)
                    } else {
                        Text("TeX subset · Try x^{2}, a_{n}, \\frac{a}{b}, \\sqrt{x} or \\pi.")
                            .font(.footnote).textSelection(.enabled)
                    }
                    if readOnly {
                        Text(source).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    } else {
                        SourceEditor(source: $source).frame(height: 180)
                    }
                    Button("Copy Source") { UIPasteboard.general.string = source }
                }
                Section("Preview") {
                    if let issue { Text(issue).font(.footnote) }
                    ContentSample(content: draft, dark: scheme == .dark).frame(height: 180)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                if request.existing != nil && !readOnly {
                    Button("Remove Content", role: .destructive) { confirmRemoval = true }
                }
            }
            .navigationTitle(request.content.title)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Remove content and keep the paragraph?", isPresented: $confirmRemoval) {
                Button("Remove Content", role: .destructive) { save(nil) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(readOnly ? "Done" : "Cancel") { dismiss() } }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(draft) }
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
