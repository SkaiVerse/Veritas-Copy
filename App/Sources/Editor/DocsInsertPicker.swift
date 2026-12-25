import SwiftUI
import UIKit
import DocumentModel
#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
import VisionKit
#endif

/// Optional pane-local diagnostics. No observer, logging or snapshot work in normal use.
/// Consumers must not mutate the editor during a callback.
@MainActor
protocol DocsInsertionObserver: AnyObject {
    func captured(_ insertion: DocsInsertion, secondary: Bool, undoDepth: Int)
    func prepared(_ request: DocsInsertRequest)
    func presented(_ picker: DocsInsertPicker)
    func dismissed()
    func candidate(_ note: VeritasDocument, focus: UUID?)
    func published(_ note: VeritasDocument, revision: Int, undoDepth: Int)
    func body(_ stage: DocsBodyCheckpoint, view: UITextView, index: TextBlockIndex,
              owner: UUID, revision: Int, generation: Int)
}

enum DocsBodyCheckpoint: String {
    case menu, endEditing, saved, rejectedSave, serializationFailed, reload, skippedReload, jump, missingTarget
    case textUndoRecorded, firstEditRecovered
}

struct DocsInsertRequest: Identifiable {
    let insertion: DocsInsertion
    let option: TextDocSlashOption
    let target: TextBlockSnapshot
    var inlineTitle = false
    let titleFocus = DocsInsertPanel.TitleFocus()
    var id: UUID { insertion.id }
}

enum DocsInsertResult {
    case table(VeritasTableObject)
    case collection(UUID, UUID)
    case images([UIImage])
    case source(VeritasDocument)
    case task(TextTaskDraft, Bool)
    case content(TextBlockContent)
    case board(UUID?, String?)
    case date(Date)
    case designation, excerpt, audio, calculator
}

struct DocsInsertPicker: View {
    let request: DocsInsertRequest
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let designated: Bool
    let commit: (DocsInsertResult) throws -> Void
    let report: (String) -> Void
    let cancel: () -> Void
    @State private var title = ""
    @State private var error: String?
    @State private var choosing = false
    @State private var date = Date()

    static var canScan: Bool {
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        return VNDocumentCameraViewController.isSupported
        #else
        return false
        #endif
    }

    private func submit(_ result: DocsInsertResult) {
        do { try commit(result) }
        catch { report(error.localizedDescription) }
    }

    @ViewBuilder var body: some View {
        switch request.option.kind {
        case .table, .customTable:
            TableSizeSheet(docs: true) { submit(.table($0)) }
                .tint(.cyan)
        case .task:
            TextTaskSheet(draft: TextTaskDraft(request.target)) { try commit(.task($0, $1)) }
        case .template:
            TextTemplateSheet(store: store, summaries: summaries, currentID: request.target.noteID,
                              designated: designated, toggle: { try commit(.designation) },
                              insert: { try commit(.source($0)) })
        case .code, .equation:
            let content: TextBlockContent = request.option.kind == .code ? .code(.swift, "") : .equation("")
            AdvancedTextSheet(request: .init(snapshot: request.target, existing: nil, content: content),
                              readOnly: false) { value in
                if let value { try commit(.content(value)) }
            }
        case .whiteboard:
            TextBoardPicker(summaries: summaries, store: store, existing: nil) { try commit(.board($0, $1)) }
        case .collection, .gallery, .kanban:
            CollectionChooser(store: store.collections, title: "Insert " + request.option.title) { item in
                savedViews(item)
            }
        case .page, .toggle, .card, .group:
            if request.inlineTitle { titleRow } else { groupForm }
        case .date:
            NavigationStack {
                Form {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .navigationTitle("Insert Date")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Insert") {
                            do { try commit(.date(date)) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
        case .image:
            PhotoLibraryPickerView { submit(.images($0)) }
        case .file:
            ImageFileDocumentPicker { url in
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
                }
                guard let image = PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 2048) else {
                    report("Could not read the image")
                    return
                }
                submit(.images([image]))
            }
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        case .scan:
            DocumentCameraScannerView { submit(.images($0)) }
        #endif
        default:
            ContentUnavailableView {
                Label("Command unavailable", systemImage: "exclamationmark.circle")
            } description: {
                Text("Close Insert and choose another command.")
            } actions: {
                Button("Close", action: cancel)
            }
        }
    }

    private func confirmTitle() {
        guard !choosing else { return }
        choosing = true
        do { try insertGroup(named: title) }
        catch { choosing = false; self.error = error.localizedDescription }
    }

    private var titleRow: some View {
        let toggle = request.option.kind == .toggle
        return HStack(spacing: 10) {
            Image(systemName: toggle ? "chevron.down" : "doc.text.fill")
                .font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                DocsInsertPanel.InputField(query: $title, accept: confirmTitle, close: cancel,
                                           titleFocus: request.titleFocus,
                                           placeholder: toggle ? "Toggle Title" : "Page Title")
                    .fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                else if !toggle {
                    Text("Preview of the page will be displayed here. Tap to add content.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .onTapGesture { request.titleFocus.field?.becomeFirstResponder() }
                }
            }
            Button(action: cancel) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel("Cancel")
            Button(action: confirmTitle) { Image(systemName: "checkmark.circle.fill").font(.title).frame(width: 44, height: 44) }
                .accessibilityLabel("Insert").foregroundStyle(.cyan)
                .disabled(choosing || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 6)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.cyan.opacity(0.35)))
    }

    private var groupForm: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("New " + request.option.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert") {
                        do {
                            guard !choosing else { return }
                            choosing = true
                            try insertGroup(named: title)
                        } catch {
                            choosing = false
                            self.error = error.localizedDescription
                        }
                    }.disabled(choosing || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    func insertGroup(named title: String) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.rangeOfCharacter(from: .newlines) == nil else { throw TextBlockError.emptyTitle }
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: name + "\n")
        source.textBlocks = [TextBlock(kind: [.page, .card].contains(request.option.kind) ? .page : .section),
                             TextBlock(depth: 1)]
        if request.option.kind == .card { source.textBlocks?[0].card = TextPageCard() }
        if request.inlineTitle {
            let body = NSMutableAttributedString(string: name + "\n", attributes: [.font: UIFont.systemFont(ofSize: 16)])
            if request.option.kind != .toggle {
                body.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 25), range: NSRange(location: 0, length: name.utf16.count))
            }
            source = try TextBlockRTF.saving(body, into: source)
        }
        try commit(.source(source))
    }

    func compatibleViews(in item: VeritasCollection) -> [CollectionSavedView] {
        item.views.filter { request.option.layout == nil || $0.layout == request.option.layout }
    }

    func insertView(_ view: CollectionSavedView, from id: UUID) async throws {
        let current = try await store.collections.load(id: id)
        guard current.deletedAt == nil, compatibleViews(in: current).contains(view) else {
            throw CollectionPlacementError.stale
        }
        try commit(.collection(id, view.id))
    }

    private func savedViews(_ item: VeritasCollection) -> some View {
        let views = compatibleViews(in: item)
        return List {
            Section("Saved views") {
                if views.isEmpty { Text("No matching saved views. Choose another Collection.") }
                ForEach(views) { view in
                    Button {
                        guard !choosing else { return }
                        choosing = true
                        Task { @MainActor in
                            defer { choosing = false }
                            do {
                                try await insertView(view, from: item.id)
                            } catch { self.error = error.localizedDescription }
                        }
                    } label: { Label(view.name, systemImage: view.layout.symbol) }
                    .disabled(choosing)
                }
            }
            Text("This note shares the selected view. Record edits appear in every note that uses this Collection.")
            if let error { Text(error).foregroundStyle(.red) }
        }
    }
}
