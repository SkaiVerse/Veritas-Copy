import SwiftUI
import DocumentModel

/// Opened from the library on demand. No records are loaded by the normal note grid.
struct CollectionLibraryView: View {
    let store: CollectionStore
    let palette: VeritasThemePalette
    let didSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entries = [CollectionListing]()
    @State private var path = [UUID]()
    @State private var busy = false
    @State private var creating = false
    @State private var name = ""
    @State private var trash: Target?
    @State private var failure: String?

    private struct Target {
        let id: UUID
        let name: String
        let revision: UUID
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button {
                        name = ""
                        creating = true
                    } label: {
                        Label("New Collection", systemImage: "plus.circle.fill")
                    }
                } footer: {
                    Text("Collections belong to this library. Full backups include active and trashed Collections.")
                }
                Section("Collections") { rows(trashed: false) }
                if entries.contains(where: { entry in
                    if case .collection(_, _, _, _, .some, _) = entry { return true }
                    return false
                }) {
                    Section("Trash") { rows(trashed: true) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.libraryBackground)
            .navigationTitle(DocsStrings.label("Collections"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .overlay { if busy { ProgressView() } }
            .disabled(busy)
            .navigationDestination(for: UUID.self) { id in
                CollectionEditor(id: id, store: store, palette: palette, didSave: didSave)
            }
            .task { await refresh() }
            .alert("New Collection", isPresented: $creating) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    run {
                        let item = try await store.create(VeritasCollection(
                            name: title, fields: [CollectionField(name: "Title", kind: .text)]
                        ))
                        return item.id
                    }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("Move to Trash?", isPresented: Binding(get: { trash != nil }, set: { if !$0 { trash = nil } }),
                   presenting: trash) { target in
                Button("Move to Trash", role: .destructive) {
                    run {
                        _ = try await store.trash(id: target.id, revision: target.revision)
                        return nil
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("“\(target.name)” will be unavailable until you restore it. Its records will be kept.")
            }
            .collectionError($failure)
        }
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder
    private func rows(trashed: Bool) -> some View {
        ForEach(entries.indices, id: \.self) { index in
            switch entries[index] {
            case .unavailable(let filename, _):
                if !trashed {
                    Label("Unavailable • \(filename)", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(palette.secondaryText)
                }
            case .collection(let id, let title, let revision, _, let deleted, let count):
                if (deleted != nil) == trashed {
                    HStack {
                        if trashed {
                            Text(title)
                            Spacer()
                            Button("Restore") {
                                run {
                                    _ = try await store.restore(id: id, revision: revision)
                                    return nil
                                }
                            }.buttonStyle(.borderless)
                        } else {
                            Button { path.append(id) } label: {
                                HStack {
                                    Image(systemName: "tablecells").foregroundStyle(palette.accentBlue)
                                    Text(title).foregroundStyle(palette.primaryText)
                                    Spacer()
                                    Text("\(count) records").font(.caption).foregroundStyle(palette.secondaryText)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Menu {
                                Button("Duplicate", systemImage: "plus.square.on.square") {
                                    run {
                                        let copy = try await store.duplicate(id: id, revision: revision, named: title + " Copy")
                                        return copy.id
                                    }
                                }
                                Button(role: .destructive) {
                                    trash = Target(id: id, name: title, revision: revision)
                                } label: {
                                    Label("Move to Trash", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                            }.accessibilityLabel("Actions for \(title)")
                        }
                    }.listRowBackground(palette.cardBackground)
                }
            }
        }
    }

    @MainActor private func refresh() async {
        do { entries = try await store.list() }
        catch { failure = collectionErrorMessage(error) }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> UUID?) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let destination = try await operation()
                didSave()
                await refresh()
                if let destination { path.append(destination) }
            } catch {
                failure = collectionErrorMessage(error)
                await refresh()
            }
        }
    }
}

struct CollectionEditor: View {
    let id: UUID
    let store: CollectionStore
    let palette: VeritasThemePalette
    let didSave: () -> Void

    var initialViewID: UUID?
    var initialRecordID: UUID?
    var docsContext: DocsRecordContext?
    @State private var session: CollectionEditingSession?
    @State private var loading = false
    @State private var saving = false
    @State private var failure: String?
    @State private var editor: CollectionDraft?
    @State private var page: CollectionRecordPage?
    @State private var viewDraft: CollectionViewDraft?
    @State private var selection = CollectionTableSelection()
    @State private var savedRecord: UUID?
    @State private var exporting = false
    @State private var changedRevision: UUID?

    private var preferenceKey: String { "collection.lastView." + id.uuidString }

    private func select(_ requested: UUID?, in item: VeritasCollection) {
        selection.select(requested, in: item)
        if initialViewID == nil {
            UserDefaults.standard.set(selection.selectedID?.uuidString, forKey: preferenceKey)
        }
        savedRecord = nil
    }

    var body: some View {
        Group {
            if let current = session,
               let view = current.item.views.first(where: { $0.id == selection.selectedID }) ?? current.item.views.first {
                CollectionTableView(
                    item: current.item, view: view, palette: palette,
                    missingView: selection.missing, savedRecord: savedRecord,
                    select: { select($0, in: current.item) },
                    configure: { viewDraft = CollectionViewDraft($0, current: view, item: current.item) },
                    deleteView: { history(.deleteView(view.id), revision: current.item.revision) },
                    editField: { editor = .field($0, isNew: false) },
                    editRecord: { record, snapshot in
                        page = CollectionRecordPage(item: current.item, record: record, snapshot: snapshot)
                    },
                    newCard: { page = CollectionRecordPage(item: current.item, new: $0) },
                    moveCard: { source, destination, confirmed in
                        guard source.viewID == selection.selectedID else { return }
                        history(.moveCard(source, to: destination, confirmClear: confirmed), revision: source.revision)
                    }, docsGallery: docsContext != nil
                )
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if let changedRevision, changedRevision != current.item.revision, !saving {
                            HStack {
                                Text("This Collection changed elsewhere. Reload to see the latest version.")
                                    .font(.footnote)
                                Button("Reload") { Task { await load() } }
                                    .frame(minHeight: 44).keyboardShortcut("r")
                            }
                            .padding(.horizontal).background(palette.cardBackground)
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        ViewThatFits(in: .horizontal) {
                            actions(current)
                            actions(current).labelStyle(.iconOnly)
                        }
                        .background(palette.cardBackground)
                    }
                    .navigationTitle(current.item.name)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Menu {
                                Button("Rename", systemImage: "pencil") { editor = .rename }
                                Button("Add Field", systemImage: "plus") { addField() }
                                Menu("Edit Field") {
                                    ForEach(current.item.fields) { field in
                                        Button(field.name) { editor = .field(field, isNew: false) }
                                    }
                                }.disabled(current.item.fields.isEmpty)
                                Button("Export Collection…", systemImage: "square.and.arrow.up") { exporting = true }
                                    .keyboardShortcut("e", modifiers: [.command, .shift])
                                Button("Reload", systemImage: "arrow.clockwise") { Task { await load() } }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }.accessibilityLabel("Collection actions")
                        }
                    }
                    .fullScreenCover(item: $page) { route in
                        Group {
                            if let docsContext {
                                DocsRecordPage(route, context: docsContext) { edit in
                                    guard session?.item.revision == route.item.revision else {
                                        throw CollectionStoreError.staleRevision(id)
                                    }
                                    try await commit(edit)
                                }
                            } else {
                                CollectionDraftView(draft: .record(route.initial, isNew: route.isNew),
                                                    item: route.item, store: store, page: route) { edit in
                                    guard session?.item.revision == route.item.revision else {
                                        throw CollectionStoreError.staleRevision(id)
                                    }
                                    try await commit(edit)
                                }
                            }
                        }
                        .tint(palette.accentBlue)
                        .preferredColorScheme(palette.isDark ? .dark : .light)
                    }
                    .sheet(isPresented: $exporting) {
                        CollectionExportSheet(source: .collection(current.item, view, store))
                    }
                    .sheet(item: $viewDraft) { draft in
                        CollectionViewOptionsSheet(draft: draft, fields: current.item.fields) { edit in
                            guard session?.item.revision == draft.revision else {
                                throw CollectionStoreError.staleRevision(id)
                            }
                            try await commit(edit)
                        }
                    }
                    .sheet(item: $editor) { draft in
                        if docsContext != nil, case let .field(field, isNew) = draft {
                            DocsFieldEditor(item: current.item, field: isNew ? nil : field) { edit in
                                guard session?.item.revision == current.item.revision else {
                                    throw CollectionStoreError.staleRevision(id)
                                }
                                try await commit(edit)
                            }
                        } else {
                            CollectionDraftView(draft: draft, item: current.item, store: store) { edit in
                                guard session?.item.revision == current.item.revision else {
                                    throw CollectionStoreError.staleRevision(id)
                                }
                                try await commit(edit)
                            }
                        }
                    }
            } else if loading {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("Collection unavailable", systemImage: "tablecells")
                } description: {
                    Text("Restore it in Library or change the placement to another saved view.")
                } actions: {
                    Button("Retry") { Task { await load() } }.keyboardShortcut("r")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .background(palette.libraryBackground)
        .disabled(loading || saving)
        .interactiveDismissDisabled(saving)
        .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
            if event.object as? UUID == id {
                changedRevision = event.userInfo?[CollectionStore.revisionKey] as? UUID
            }
        }
        .task(id: id) { await load() }
        .collectionError($failure)
    }

    private func addField() {
        editor = .field(CollectionField(name: "", kind: .text), isNew: true)
    }

    private func actions(_ current: CollectionEditingSession) -> some View {
        HStack(spacing: 12) {
            Button { history(.undo) } label: { Label("Undo", systemImage: "arrow.uturn.backward").frame(minWidth: 44, minHeight: 44) }
                .labelStyle(.iconOnly).keyboardShortcut("z").disabled(!current.canUndo)
            Button { history(.redo) } label: { Label("Redo", systemImage: "arrow.uturn.forward").frame(minWidth: 44, minHeight: 44) }
                .labelStyle(.iconOnly).keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!current.canRedo)
            Spacer()
            Button { addField() } label: { Label("Field", systemImage: "plus.rectangle") }
                .accessibilityLabel("Add field")
            Button { page = CollectionRecordPage(item: current.item, new: CollectionRecord()) } label: {
                Label("Record", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Add record")
            .keyboardShortcut("n")
        }
        .padding(.horizontal).padding(.vertical, 10)
    }

    @MainActor private func load() async {
        guard !loading, !saving, editor == nil, page == nil, viewDraft == nil, !exporting else { return }
        loading = true
        defer { loading = false }
        do {
            let item = try await store.load(id: id)
            guard item.deletedAt == nil else { throw CollectionStoreError.invalidTrashTransition(id) }
            if let initialViewID, !item.views.contains(where: { $0.id == initialViewID }) {
                session = nil
                failure = "This saved view was deleted. Choose another view from the placement menu."
                return
            }
            changedRevision = nil
            if session?.item.revision == item.revision { return }
            let stored = UserDefaults.standard.string(forKey: preferenceKey).flatMap(UUID.init(uuidString:))
            select(selection.selectedID ?? initialViewID ?? stored, in: item)
            if session == nil, let initialRecordID {
                page = CollectionRecordPage(item: item, searchID: initialRecordID)
                if page == nil {
                    failure = "This search result is no longer available. Search again to find current records."
                }
            }
            session = CollectionEditingSession(item, limit: veritasUndoHistoryLimit, budget: veritasUndoMemoryBudgetBytes)
        } catch {
            session = nil
            failure = collectionErrorMessage(error)
        }
    }

    private func history(_ edit: CollectionEdit, revision: UUID? = nil) {
        Task { @MainActor in
            do {
                if let revision, revision != session?.item.revision { throw CollectionStoreError.staleRevision(id) }
                try await commit(edit)
            }
            catch { failure = collectionErrorMessage(error) }
        }
    }

    @MainActor private func commit(_ edit: CollectionEdit) async throws {
        guard let current = session, !saving, !loading else { throw CollectionEditError.missing }
        saving = true
        defer { saving = false }
        let updated = try await current.committing(edit, to: store, verifyNewRelations: true)
        session = updated
        guard updated.item.revision != current.item.revision else { return }
        savedRecord = nil
        switch edit {
        case .addView(let view): select(view.id, in: updated.item)
        case .moveCard(let source, _, _): savedRecord = source.recordID
        case .addRecord(let record), .changeRecord(let record), .docsPage(let record, _, _): savedRecord = record.id
        default:
            if !updated.item.views.contains(where: { $0.id == selection.selectedID }) {
                select(nil, in: updated.item)
            }
        }
        didSave()
    }
}

func collectionErrorMessage(_ error: Error) -> String {
    switch error {
    case CollectionStoreError.staleRevision:
        return "This Collection changed elsewhere. Your edit was not saved. Copy any draft text, then cancel and reload the Collection."
    case CollectionStoreError.invalidTrashTransition, CollectionStoreError.missing:
        return "This Collection is missing or in Trash. Reopen Collections to check its status."
    case CollectionValidationError.invalidValue:
        return "Check the field values, including dates, web addresses and choices."
    case is CollectionValidationError, is DecodingError:
        return "The Collection data is invalid or needs a newer version of Veritas."
    default: return error.localizedDescription
    }
}

extension View {
    func collectionError(_ message: Binding<String?>) -> some View {
        alert("Collections", isPresented: Binding(get: { message.wrappedValue != nil },
                                                 set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}
