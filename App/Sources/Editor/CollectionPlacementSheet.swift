import SwiftUI
import DocumentModel

struct CollectionPlacementRequest: Identifiable {
    enum Action {
        case insert, manage(CollectionReference?), open(CollectionReference)
    }
    let id = UUID()
    let noteID: UUID
    let anchor: CollectionPlacement.Anchor
    let action: Action
}

/// Shared by text and canvas panes. The request captures the owning note and
/// insertion point before showing a picker. A late response cannot switch panes.
struct CollectionPlacementSheet: View {
    let request: CollectionPlacementRequest
    @Binding var note: VeritasDocument
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    let matchTheme: Bool
    let commit: (CollectionPlacementChange) throws -> Void
    @EnvironmentObject private var backupManager: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss
    @State private var replacing: CollectionReference?
    @State private var addingExisting = false
    @State private var pendingTickets: [DocsCollectionPlacement] = []
    @State private var pendingDamaged = 0
    @State private var pendingNames: [UUID: String] = [:]
    @State private var retryingPendingID: UUID?
    @State private var exporting = false
    @State private var removing: CollectionReference?
    @State private var editing: CollectionReference?
    @State private var failure: String?

    var body: some View {
        Group {
            if note.id != request.noteID || !hasOriginal {
                ContentUnavailableView("This note changed", systemImage: "arrow.triangle.2.circlepath")
            } else if let replacing {
                chooser(replacing)
            } else if addingExisting {
                chooser(nil)
            } else {
                switch request.action {
                case .insert: chooser(nil)
                case .manage(let link): manager(link)
                case .open(let link):
                    NavigationStack {
                        CollectionEditor(id: link.collectionID, store: store.collections, palette: palette,
                                         didSave: { backupManager.scheduleAutoSync(store: store) },
                                         initialViewID: link.viewID)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                                }
                            }
                    }
                }
            }
        }
        .collectionError($failure)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .tint(palette.accentBlue)
    }

    private var hasOriginal: Bool {
        switch request.action {
        case .open(let link), .manage(.some(let link)): return note.collectionReferences.contains(link)
        default: return true
        }
    }

    private func submit(_ original: CollectionReference?, _ replacement: CollectionReference?) {
        do {
            try commit(.init(noteID: request.noteID, original: original, replacement: replacement))
            dismiss()
        } catch {
            replacing = nil
            addingExisting = false
            failure = error.localizedDescription
        }
    }

    private func chooser(_ original: CollectionReference?) -> some View {
        CollectionChooser(store: store.collections, title: original == nil ? "Insert Collection" : "Choose Collection") { item in
            List {
                Section("Saved views") {
                    ForEach(item.views) { view in
                        Button {
                            let link = CollectionReference(id: original?.id ?? UUID(), collectionID: item.id, viewID: view.id,
                                                           placement: original?.position(in: note) ?? CollectionPlacement(request.anchor))
                            submit(original, link)
                        } label: {
                            Label(view.name, systemImage: view.layout.symbol)
                        }
                    }
                }
                Section {
                    Text("This note will share the selected view. Changes to records appear in every note that uses the Collection.")
                }
            }
        }
    }

    private func anchorOffset() -> Int {
        if case .text(let offset) = request.anchor { return offset }
        return 0
    }

    private func reloadPending() async {
        guard note.layoutMode == .textDocument else {
            pendingTickets = []
            pendingDamaged = 0
            pendingNames = [:]
            return
        }
        let placed = Set(note.collectionReferences.map(\.id))
        let inspection = DocsCollectionPlacement.inspectPending(in: store, note: request.noteID, placed: placed)
        var names = [UUID: String]()
        for ticket in inspection.pending {
            if let item = try? await store.collections.load(id: ticket.collectionID),
               (try? ticket.validate(item)) != nil {
                names[ticket.id] = item.name
            }
        }
        guard !Task.isCancelled else { return }
        pendingTickets = inspection.pending
        pendingDamaged = inspection.damagedCount + (inspection.loadFailed ? 1 : 0)
        pendingNames = names
    }

    private func manager(_ selected: CollectionReference?) -> some View {
        let links = selected.map { [$0] } ?? note.collectionReferences
        return NavigationStack {
            CollectionPreviewProvider(store: store.collections, references: links) { previews, retry in
                List {
                    Section {
                        if selected == nil {
                            Button("Link Existing Collection…", systemImage: "link.badge.plus") {
                                addingExisting = true
                            }
                        }
                        Button("Export Note with Previews…", systemImage: "square.and.arrow.up") { exporting = true }
                            .disabled(links.isEmpty)
                    }
                    if note.layoutMode == .textDocument && (!pendingTickets.isEmpty || pendingDamaged > 0) {
                        Section("Pending Recovery") {
                            if pendingDamaged > 0 {
                                Label("\(pendingDamaged) unreadable pending link(s). Check Library → Collections.",
                                      systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            ForEach(pendingTickets) { ticket in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(pendingNames[ticket.id] ?? "Unavailable Collection").font(.subheadline.bold())
                                    Text(ticket.layout.rawValue.capitalized + " · " + String(ticket.collectionID.uuidString.prefix(6)))
                                        .font(.caption).foregroundStyle(.secondary)
                                    HStack {
                                        if pendingNames[ticket.id] != nil {
                                            Button("Retry placement") {
                                                guard retryingPendingID == nil else { return }
                                                retryingPendingID = ticket.id
                                                Task { @MainActor in
                                                    defer { retryingPendingID = nil }
                                                    do {
                                                        let current = try await store.collections.load(id: ticket.collectionID)
                                                        try await ticket.publish(in: store, revision: current.revision, note: request.noteID) { receipt in
                                                            try commit(.init(noteID: request.noteID, original: nil, replacement: receipt.reference(at: anchorOffset())))
                                                        }
                                                        dismiss()
                                                    } catch {
                                                        failure = collectionErrorMessage(error)
                                                        await reloadPending()
                                                    }
                                                }
                                            }
                                            .buttonStyle(.borderedProminent)
                                            .disabled(retryingPendingID != nil)
                                        }
                                        Button("Dismiss") {
                                            try? ticket.forget(in: store)
                                            Task { await reloadPending() }
                                        }
                                        .disabled(retryingPendingID != nil)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(links) { link in
                        controls(link, preview: previews[.init(link)]) { retry(link.collectionID) }
                    }
                }
            }
            .navigationTitle("Collections in this note")
            .task(id: request.id) { await reloadPending() }
            .sheet(isPresented: $exporting) {
                CollectionExportSheet(source: .note(note, links, store, matchTheme), noteIsCurrent: { captured in
                    exporting && request.noteID == note.id && hasOriginal && note == captured
                })
            }
            .navigationDestination(item: $editing) { link in
                if note.collectionReferences.contains(link) {
                    CollectionEditor(id: link.collectionID, store: store.collections, palette: palette,
                                     didSave: { backupManager.scheduleAutoSync(store: store) }, initialViewID: link.viewID)
                } else {
                    ContentUnavailableView("Placement changed", systemImage: "link")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Remove this placement?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { link in
                Button("Remove from Note", role: .destructive) { submit(link, nil) }
            } message: { _ in
                Text("The Collection, its records and other placements will stay available.")
            }
        }
    }

    private func controls(_ link: CollectionReference, preview: CollectionPreview?, retry: @escaping () -> Void) -> some View {
        let position = link.position(in: note)
        return Section {
            if note.layoutMode != .textDocument && position.rect(in: note) == nil {
                Label("Original page unavailable. Move this placement to the current page.", systemImage: "exclamationmark.triangle")
            }
            if case .available = preview {
                Button("Open Collection") { editing = link }
            } else if preview != nil {
                Text("Restore the original in Library → Collections or choose another saved view.")
                Button("Retry", action: retry)
            }
            Button("Change Collection or View") { replacing = link }
            Picker("Preview size", selection: Binding(get: { position.size }, set: { size in
                var next = link
                next.placement = CollectionPlacement(position.anchor, size: size, docsStyle: position.docsStyle)
                submit(link, next)
            })) {
                ForEach(CollectionPlacement.Size.allCases, id: \.self) { size in
                    Text(size.rawValue.capitalized).tag(size)
                }
            }.pickerStyle(.segmented)
            Button(note.layoutMode == .textDocument ? "Move to Caret" : "Move to Viewport Center") {
                var next = link
                next.placement = CollectionPlacement(request.anchor, size: position.size, docsStyle: position.docsStyle)
                submit(link, next)
            }
            Button("Remove from Note", role: .destructive) { removing = link }
        } header: {
            Text("\(preview?.title ?? "Loading…") · \(link.id.uuidString.prefix(6))")
        } footer: {
            Text("Placement changes use note undo. Shared edits use Collection undo.")
        }
    }
}
