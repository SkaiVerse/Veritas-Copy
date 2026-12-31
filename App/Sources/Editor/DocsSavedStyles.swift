import SwiftUI
import DocumentModel

/// Device preferences only. A style applied to a document becomes a regular
/// TextPageStyle, independent of the preference and of other documents.
struct DocsSavedStyles: Codable {
    static let key = "docs.savedStyles.v1"

    struct Item: Codable, Identifiable {
        let id: UUID
        var name: String
        let style: TextPageStyle
        let paper: PaperThemeColor

        func keepingPhotos(from target: TextPageStyle, pendingBackdrop: Bool = false) -> TextPageStyle {
            var value = style
            value.coverFilename = target.coverFilename
            value.coverDescription = target.coverDescription
            value.coverPosition = target.coverPosition
            if pendingBackdrop || target.backdropKind == .image {
                value.backdropKind = .image
                value.backdropFilename = target.backdropFilename
                value.backdropBlur = target.backdropBlur
                value.backdropEffect = target.backdropEffect
            }
            return value
        }

        func layout(over original: TextPageStyle?) -> TextPageStyle {
            var result = original ?? TextPageStyle()
            if original == nil { result.spacing = .tight }
            result.wide = style.wide
            if result.backdropKind != .image {
                result.backdropKind = style.backdropKind
                result.backdropPrimaryHex = style.backdropPrimaryHex
                result.backdropSecondaryHex = style.backdropSecondaryHex
                result.backdropBlur = style.backdropBlur
                result.backdropEffect = style.backdropEffect
            }
            return result
        }

        func apply(to draft: inout DocsPageDraft) {
            draft.style = keepingPhotos(from: draft.style, pendingBackdrop: draft.backdropPhoto != nil)
            draft.paper = paper
        }
    }

    private(set) var items = [Item]()
    var defaultID: UUID?
    private var pages = [String: UUID]()

    init() {}

    static func read(_ data: Data) -> Self? {
        if data.isEmpty { return Self() }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func applyDefault(to document: inout VeritasDocument) {
        guard document.layoutMode == .textDocument, document.textPageStyle == nil,
              let item = items.first(where: { $0.id == defaultID }) else { return }
        document.textPageStyle = item.style
        document.paperColor = item.paper
    }

    mutating func name(_ raw: String, draft: DocsPageDraft, rename: UUID?) -> Bool {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !items.contains(where: {
            $0.id != rename && $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame
        }) else { return false }
        if let rename {
            guard let i = items.firstIndex(where: { $0.id == rename }) else { return false }
            items[i].name = clean
        } else {
            var style = draft.style
            style.coverFilename = nil
            style.coverDescription = ""
            style.coverPosition = 0.5
            style.presetID = nil
            style.backdropFilename = nil
            if style.backdropKind == .image { style.backdropKind = nil }
            items.append(Item(id: UUID(), name: clean, style: style, paper: draft.paper))
        }
        return true
    }

    mutating func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        if defaultID == id { defaultID = nil }
        pages = pages.filter { $0.value != id }
    }

    mutating func set(_ id: UUID?, document: UUID, page: UUID) {
        pages["\(document)/\(page)"] = id
    }

    func filteredItems(query: String) -> [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    func selected(document: UUID, path: [UUID]) -> Item? {
        for page in path.reversed() {
            if let id = pages["\(document)/\(page)"], let item = items.first(where: { $0.id == id }) {
                return item
            }
        }
        return nil
    }
}

struct DocsSavedStylesPanel: View {
    @Binding var draft: DocsPageDraft
    let query: String
    let close: () -> Void
    @AppStorage(DocsSavedStyles.key) private var data = Data()
    @State private var naming = false
    @State private var name = ""
    @State private var rename: UUID?
    @State private var deleting: DocsSavedStyles.Item?
    @State private var failure: String?

    private func update(_ change: (inout DocsSavedStyles) -> Bool) {
        guard var styles = DocsSavedStyles.read(data) else { failure = "Couldn’t read saved styles."; return }
        guard change(&styles) else { failure = "Use a unique, nonempty name."; return }
        do { data = try JSONEncoder().encode(styles) }
        catch { failure = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Save Style", systemImage: "plus") { rename = nil; name = ""; naming = true }
                    .frame(minHeight: 44).contentShape(Rectangle())
                Spacer()
                Button("Reset Design") { draft.resetToOriginal(); close() }
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            Text("Saved on this iPad. Photos stay with each Doc. Defaults apply to new blank Docs created from Folders.")
                .font(.caption).foregroundStyle(.secondary)
            if let styles = DocsSavedStyles.read(data) {
                let matches = styles.filteredItems(query: query)
                if styles.items.isEmpty {
                    Text("No saved styles yet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if matches.isEmpty {
                    Text("No saved styles match this search.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(matches) { item in
                    HStack {
                        Button {
                            item.apply(to: &draft)
                            close()
                        } label: {
                            Label(item.name, systemImage: styles.defaultID == item.id ? "star.fill" : "paintpalette")
                                .font(Font(DocsPageLayout.font(item.style.face, size: 16, bold: false)))
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityValue(styles.defaultID == item.id ? "Default for new Docs" : "")
                        Spacer()
                        Menu {
                            Button(styles.defaultID == item.id ? "Clear Default" : "Default for New Docs") {
                                update { $0.defaultID = $0.defaultID == item.id ? nil : item.id; return true }
                            }
                            Button("Rename") { rename = item.id; name = item.name; naming = true }
                            Button("Delete", role: .destructive) { deleting = item }
                        } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .accessibilityLabel("Options for \(item.name)")
                    }
                }
            } else { Text("Saved styles are unavailable. Existing data was preserved.") }
        }
        .padding()
        .alert(rename == nil ? "Save Style" : "Rename Style", isPresented: $naming) {
            TextField("Style name", text: $name)
            Button("Save") { update { $0.name(name, draft: draft, rename: rename) } }
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        }
        .confirmationDialog("Delete style and clear its local page overrides?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete \(item.name)", role: .destructive) { update { $0.delete(item.id); return true } }
        }
        .alert("Style unavailable", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }
}
