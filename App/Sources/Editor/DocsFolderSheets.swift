import SwiftUI
import DocumentModel

struct DocsFolderCustomize: View {
    @Binding var preferences: DocsFolderPreferences
    @Environment(\.dismiss) private var dismiss
    @State private var tag = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Sections") {
                    ForEach(preferences.order) { item in
                        if item == .folders {
                            Label(item.rawValue, systemImage: "folder")
                        } else {
                            Toggle(item.rawValue, isOn: visible(item, in: $preferences.hidden))
                        }
                    }
                    .onMove { preferences.order.move(fromOffsets: $0, toOffset: $1) }
                }
                Section("Library shortcuts") {
                    ForEach(DocsFolderShortcut.allCases) { item in
                        Toggle(item.rawValue, isOn: visible(item, in: $preferences.shortcutsHidden))
                    }
                }
                Section("Pinned Tags") {
                    ForEach(preferences.pins, id: \.self) { tag in
                        HStack {
                            Text("#" + tag)
                            Spacer()
                            Button("Unpin") { preferences.pins.removeAll { $0 == tag } }
                        }
                    }
                    HStack {
                        TextField("#tag", text: $tag).autocorrectionDisabled().textInputAutocapitalization(.never)
                            .onSubmit { pin() }
                        Button("Pin") { pin() }.disabled(tag.isEmpty)
                    }
                    Text("Find #tags in Docs. Other pins search saved text literally. Library tags stay unchanged.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Reset Sidebar") { preferences = DocsFolderPreferences(); tag = "" }
            }
            .navigationTitle("Customize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func visible<Item: Hashable>(_ item: Item, in hidden: Binding<Set<Item>>) -> Binding<Bool> {
        Binding(get: { !hidden.wrappedValue.contains(item) }, set: { show in
            if show { hidden.wrappedValue.remove(item) } else { hidden.wrappedValue.insert(item) }
        })
    }

    private func pin() {
        let count = preferences.pins.count
        preferences.pin(tag)
        if preferences.pins.count > count { tag = "" }
    }
}

struct DocsNewDocumentSheet: View {
    let destination: DocsFolders.Row?
    let folders: DocsFolders
    @State private var picked: DocsFolders.Row?
    private var selection: DocsFolders.Row? { picked ?? destination }
    let create: (DocsNewDocument) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var failure: String?
    @State private var submitted = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Document title") { TextField("Untitled Note", text: $title) }
                Section("Create in") {
                    if let selection { Label(selection.path, systemImage: "folder") }
                    if folders.destinations.isEmpty {
                        Text("No available subjects. Check your Library before creating a Doc.")
                    } else {
                        Menu(selection == nil ? "Choose a subject" : "Change subject") {
                            ForEach(folders.destinations) { row in
                                Button(row.path) { picked = row }
                            }
                        }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle("New Document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { confirm() }.disabled(submitted || selection?.canCreate != true)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func confirm() {
        guard !submitted, let destination = selection, destination.canCreate,
              case .subject(let subject) = destination.id else { return }
        submitted = true
        do {
            try create(.init(title: title, subject: subject, path: destination.path))
            dismiss()
        } catch {
            submitted = false
            failure = error.localizedDescription
        }
    }
}

struct DocsFolderPicker: View {
    let sheet: DocsFolderSheet
    let folders: DocsFolders
    let recent: [UUID]
    let store: VeritasLibraryStore
    let open: (UUID) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var failure: String?
    @State private var hits = Set<UUID>()
    @State private var loading = false
    @State private var skipped = 0
    @State private var attempt = 0

    private var results: [NoteCardSummary] {
        let candidates: [NoteCardSummary]
        switch sheet {
        case .recentlyClosed: candidates = recent.compactMap { folders.byID[$0] }
        case .starred: candidates = folders.favorites
        case .tag: candidates = folders.docs.filter { hits.contains($0.id) }
        default: candidates = folders.docs
        }
        guard !query.isEmpty else { return candidates }
        return candidates.filter {
            $0.title.localizedCaseInsensitiveContains(query) || folders.path($0).localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let failure { Text(failure).foregroundStyle(.red) }
                if loading { ProgressView("Checking saved Docs") }
                if skipped > 0 { Button("Couldn’t read \(skipped) Docs. Retry") { attempt += 1 } }
                let notes = results
                if !loading && notes.isEmpty { Text("No matching Docs").foregroundStyle(.secondary) }
                ForEach(notes) { note in
                    Button {
                        do { try open(note.id); dismiss() }
                        catch { failure = error.localizedDescription }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(note.title.isEmpty ? "Untitled" : note.title)
                            Text(folders.path(note)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(sheet.id)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Doc name or folder")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: attempt) {
                if case .tag(let tag) = sheet { await find(tag) }
            }
        }
    }

    private func find(_ tag: String) async {
        loading = true
        skipped = 0
        let ids = folders.docs.map(\.id)
        let worker = Task.detached(priority: .userInitiated) { [store] in
            var matches = Set<UUID>()
            var failed = 0
            for id in ids {
                if Task.isCancelled { break }
                guard let doc = try? store.loadDocument(id: id), doc.id == id,
                      doc.deletedAt == nil, doc.layoutMode == .textDocument else { failed += 1; continue }
                if DocsFolderPreferences.contains(tag, in: doc.richBodyPlainText) { matches.insert(id) }
            }
            return (matches, failed)
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        hits = result.0
        skipped = result.1
        loading = false
    }
}
