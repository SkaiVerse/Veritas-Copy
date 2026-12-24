import SwiftUI
import DocumentModel

struct CollectionPlacementRequest: Identifiable {
    enum Action {
        case insert, manage, open(CollectionReference)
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
    let note: VeritasDocument
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    let commit: (CollectionPlacementChange) throws -> Void
    @EnvironmentObject private var backupManager: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss
    @State private var replacing: CollectionReference?
    @State private var removing: CollectionReference?
    @State private var failure: String?

    var body: some View {
        Group {
            if note.id != request.noteID {
                ContentUnavailableView("This note changed", systemImage: "arrow.triangle.2.circlepath")
            } else {
                switch request.action {
                case .insert: chooser(nil)
                case .manage: manager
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

    private func submit(_ original: CollectionReference?, _ replacement: CollectionReference?) {
        do {
            try commit(.init(noteID: request.noteID, original: original, replacement: replacement))
            replacing = nil
            dismiss()
        } catch {
            replacing = nil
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
                                                           placement: original?.placement ?? CollectionPlacement(request.anchor))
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

    private var manager: some View {
        NavigationStack {
            CollectionPreviewProvider(store: store.collections, references: note.collectionReferences) { previews in
                List {
                    ForEach(note.collectionReferences) { link in
                        controls(link, preview: previews[.init(link)])
                    }
                }
            }
            .navigationTitle("Collections in this note")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $replacing) { link in chooser(link) }
            .confirmationDialog("Remove this placement?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { link in
                Button("Remove from Note", role: .destructive) { submit(link, nil) }
            } message: { _ in
                Text("The Collection, its records and other placements will stay available.")
            }
        }
    }

    private func controls(_ link: CollectionReference, preview: CollectionPreview?) -> some View {
        let position = link.position(in: note)
        return Section {
            if note.layoutMode != .textDocument && position.rect(in: note) == nil {
                Label("Original page unavailable. Move this placement to the current page.", systemImage: "exclamationmark.triangle")
            }
            if case .available = preview {
                NavigationLink("Open Collection") {
                    CollectionEditor(id: link.collectionID, store: store.collections, palette: palette,
                                     didSave: { backupManager.scheduleAutoSync(store: store) }, initialViewID: link.viewID)
                }
            } else if preview != nil {
                Text("Restore the original in Library → Collections or choose another saved view.")
            }
            Button("Change Collection or View") { replacing = link }
            Picker("Preview size", selection: Binding(get: { position.size }, set: { size in
                var next = link
                next.placement = CollectionPlacement(position.anchor, size: size)
                submit(link, next)
            })) {
                ForEach(CollectionPlacement.Size.allCases, id: \.self) { size in
                    Text(size.rawValue.capitalized).tag(size)
                }
            }.pickerStyle(.segmented)
            Button(note.layoutMode == .textDocument ? "Move to Caret" : "Move to Viewport Center") {
                var next = link
                next.placement = CollectionPlacement(request.anchor, size: position.size)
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
