import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import DocumentModel

/// One draft per presented record. Schema edits stay local until the row is saved.
struct DocsRecordPage: View {
    let context: DocsRecordContext
    let origin: DocsRecordOrigin?
    let close: ((TextBlockAddress?) -> Void)?
    let save: @MainActor (CollectionEdit) async throws -> Void
    @State private var draft: DocsRecordDraft
    @State private var labels = [CollectionRelation: CollectionLinkLabel]()
    @State private var adding = false
    @State private var editingTitle = false
    @State private var choosingFile = false
    @State private var requestedCoverCommand: String?
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var working = false
    @State private var deleting = false
    @State private var failure: String?
    @State private var exiting: Exit?
    @FocusState private var focus: Focus?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var size

    private enum Focus { case title, body }
    private enum Exit { case cancel, move(Int) }

    init(_ page: CollectionRecordPage, context: DocsRecordContext,
         origin: DocsRecordOrigin? = nil,
         close: ((TextBlockAddress?) -> Void)? = nil,
         save: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        self.context = context
        self.origin = origin
        self.close = close
        self.save = save
        _draft = State(initialValue: DocsRecordDraft(page))
    }

    private var motion: Animation? { reduce ? nil : .easeOut(duration: 0.23) }
    private var item: VeritasCollection { draft.page.item }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if let image = draft.record.docsCoverJPEG {
                        DocsCoverView(data: image, pixels: 1440).aspectRatio(1.64, contentMode: .fit)
                            .accessibilityLabel("Record cover").padding(.bottom, 18)
                            .contextMenu { coverActions(token: nil) }
                    }
                    title
                    ForEach(draft.fields.filter { $0.id != draft.title?.id }) { field in
                        DocsRecordProperty(field: field, draft: $draft, context: context,
                                           labels: labels, follow: { finish(address: $0) })
                    }
                    Button("Add Field", systemImage: "plus") { adding = true }
                        .foregroundStyle(.secondary).frame(minHeight: 42)
                        .popover(isPresented: $adding) {
                            DocsFieldEditor(item: item, field: nil) { edit in
                                guard case .addField(let field) = edit else { throw CollectionEditError.missing }
                                draft.update(field)
                            }.presentationCompactAdaptation(.popover)
                        }
                    Divider().padding(.vertical, 8)
                    content
                }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 30)
                .frame(maxWidth: .infinity)
                .id(draft.record.id)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(uiColor: .systemBackground))
        .tint(.cyan)
        .animation(motion, value: draft.record.id)
        .animation(motion, value: draft.fields.map(\.id))
        .animation(motion, value: draft.record.docsCoverJPEG != nil)
        .disabled(working)
        .interactiveDismissDisabled()
        .overlay { if working { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
        .collectionError($failure)
        .task(id: draft.record.relationTargets) {
            let links = draft.record.relationTargets
            labels = [:]
            if !links.isEmpty, let result = try? await context.store.collections.labels(for: links), !Task.isCancelled {
                labels = result
            }
        }
        .onAppear { if draft.page.isNew { focus = draft.title == nil ? .body : .title } }
        .alert("Discard changes to this record?", isPresented: Binding(
            get: { exiting != nil }, set: { if !$0 { exiting = nil } }
        ), presenting: exiting) { action in
            Button("Discard Changes", role: .destructive) { leave(action) }
            Button("Keep Editing", role: .cancel) {}
        } message: { _ in Text("This also discards unsaved property and field changes.") }
        .confirmationDialog("Delete this item from every view?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Item", role: .destructive) { finish(delete: true) }
        } message: { Text("This removes the page, cover and values. Links to the record become unavailable.") }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image]) { result in
            do {
                let url = try result.get()
                importCover { try await DocsCoverImage.load(file: url, store: context.store) }
            } catch { failure = error.localizedDescription }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, value in
            if let value {
                photo = nil
                importCover { try await DocsCoverImage.load(photo: value, store: context.store) }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { finish() } label: {
                Image(systemName: "chevron.left").frame(width: 40, height: 40)
                    .background(.thinMaterial, in: Circle())
            }.accessibilityLabel("Save and go back")
            VStack(alignment: .leading, spacing: 1) {
                let name = draft.title.map { titleText($0).wrappedValue } ?? ""
                Text(name.isEmpty ? "Untitled" : name).font(.headline)
                Text(item.name).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
            if !draft.page.isNew && !size.isAccessibilitySize {
                paging
            }
            Menu {
                if size.isAccessibilitySize && !draft.page.isNew { paging }
                coverActions(token: nil)
                if draft.title != nil { Button("Edit Title Field") { editingTitle = true } }
                Divider()
                if !draft.page.isNew {
                    Button(role: .destructive) { deleting = true } label: { Label("Delete Item", systemImage: "trash") }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 42, height: 42)
            }.accessibilityLabel("Record actions")
            Button { request(.cancel) } label: {
                Image(systemName: "xmark").frame(width: 38, height: 42)
            }.accessibilityLabel("Cancel").keyboardShortcut(.cancelAction)
            Button { finish() } label: {
                Image(systemName: "checkmark").font(.headline).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(.cyan, in: Circle())
            }.accessibilityLabel("Save record").keyboardShortcut("s")
        }
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder private var paging: some View {
        Button { request(.move(draft.position - 1)) } label: {
            Image(systemName: "chevron.up").frame(width: 36, height: 42)
        }.accessibilityLabel("Previous record")
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(draft.position == 0)
        Text("\(draft.position + 1) / \(draft.page.order.count)").font(.caption).monospacedDigit()
        Button { request(.move(draft.position + 1)) } label: {
            Image(systemName: "chevron.down").frame(width: 36, height: 42)
        }.accessibilityLabel("Next record")
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(draft.position + 1 >= draft.page.order.count)
    }

    private func titleText(_ field: CollectionField) -> Binding<String> {
        Binding(get: {
            if case let .text(value) = draft.record.values[field.id] { return value }
            return ""
        }, set: { draft.record.values[field.id] = .text($0) })
    }

    @ViewBuilder private var title: some View {
        if let field = draft.title {
            TextField("Page Title", text: titleText(field), axis: .vertical)
                .font(.title.bold()).focused($focus, equals: .title).accessibilityLabel(field.name)
                .contextMenu {
                    Button("Edit Title Field") { editingTitle = true }
                    Button("Clear Value") { draft.clear(field.id) }
                }
                .popover(isPresented: $editingTitle) {
                    DocsFieldEditor(item: item, field: field) { edit in
                        switch edit {
                        case .changeField(let updated): draft.update(updated)
                        case .deleteField(let id): draft.remove(id)
                        default: throw CollectionEditError.missing
                        }
                    }.presentationCompactAdaptation(.popover)
                }
        } else {
            Text(draft.record.relationTitle(in: draft.fields)).font(.title.bold())
        }
    }

    private var command: String? {
        return Self.coverCommand(in: draft.record.pageText)
    }

    static func coverCommand(in body: String?) -> String? {
        guard let line = body?.components(separatedBy: .newlines).last,
              line.first == "/", "/cover".hasPrefix(line.lowercased()) else { return nil }
        return line
    }

    private var content: some View {
        VStack(alignment: .leading) {
            TextField("Start writing…", text: Binding(get: { draft.record.pageText ?? "" }, set: {
                draft.record.pageText = $0.isEmpty ? nil : $0
            }), axis: .vertical)
            .lineLimit(3...).focused($focus, equals: .body)
            .accessibilityLabel("Record page text")
            if let command {
                VStack(alignment: .leading, spacing: 16) { coverActions(token: command) }
                    .buttonStyle(.plain).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .transition(reduce ? .identity : .scale(scale: 0.94, anchor: .topLeading).combined(with: .opacity))
            }
            Text("Plain record text owned by this record. Rich block editing remains disabled until storage migration is approved.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }.animation(motion, value: command != nil)
    }

    @ViewBuilder private func coverActions(token: String?) -> some View {
        Button("Cover Image from File", systemImage: "folder") {
            requestedCoverCommand = token
            choosingFile = true
        }
        Button("Cover Image from Photos", systemImage: "photo") {
            requestedCoverCommand = token
            choosingPhoto = true
        }
        if draft.record.docsCoverJPEG != nil {
            Button(role: .destructive) {
                draft.record.docsCoverJPEG = nil
                consumeCoverCommand(token)
            } label: { Label("Remove Cover", systemImage: "trash") }
        }
    }

    private func importCover(_ load: @escaping @MainActor () async throws -> Data) {
        guard !working else { return }
        working = true
        let token = requestedCoverCommand
        requestedCoverCommand = nil
        Task { @MainActor in
            defer { working = false }
            do {
                draft.record.docsCoverJPEG = try await load()
                consumeCoverCommand(token)
            } catch { failure = error.localizedDescription }
        }
    }

    private func consumeCoverCommand(_ token: String?) {
        draft.record.pageText = Self.afterCover(draft.record.pageText, token: token)
    }

    static func afterCover(_ body: String?, token: String?) -> String? {
        guard let body, let token, coverCommand(in: body) == token else { return body }
        let text = String(body.dropLast(token.count))
        return text.isEmpty ? nil : text
    }

    private func request(_ action: Exit) {
        if draft.dirty { exiting = action } else { leave(action) }
    }

    private func leave(_ action: Exit) {
        exiting = nil
        switch action {
        case .cancel: exit(nil)
        case .move(let index): focus = nil; draft.move(to: index)
        }
    }

    private func exit(_ address: TextBlockAddress?) {
        if let close { close(address) } else { dismiss() }
    }

    private func finish(delete: Bool = false, address: TextBlockAddress? = nil) {
        guard !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                if delete { try await save(.deleteRecord(draft.record.id)) }
                else if draft.dirty || draft.page.isNew { try await save(draft.edit()) }
                exit(address)
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}
