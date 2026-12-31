import SwiftUI
import UIKit
import AVFoundation
import DocumentModel
import os
#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
import VisionKit
#endif

/// Optional pane-local diagnostics. No observer, logging or snapshot work in normal use.
/// Consumers must not mutate the editor during a callback.
@MainActor
protocol DocsInsertionObserver: AnyObject {
    func fileStage(_ trace: DocsFileTrace)
    func captured(_ insertion: DocsInsertion, secondary: Bool, undoDepth: Int)
    func validated(_ id: UUID, choice: String, results: [String])
    func prepared(_ request: DocsInsertRequest)
    func presented(_ picker: DocsInsertPicker)
    func dismissed()
    func candidate(_ note: VeritasDocument, focus: UUID?)
    func persisted(_ note: VeritasDocument, operation: UUID)
    func published(_ note: VeritasDocument, revision: Int, undoDepth: Int)
    func body(_ stage: DocsBodyCheckpoint, view: UITextView, index: TextBlockIndex,
              owner: UUID, revision: Int, generation: Int, context: DocsBodyContext)
    func layout(owner: UUID, revision: Int, route: [UUID], frames: [UUID: CGRect], view: UITextView)
    func interaction(_ outcome: DocsInputOutcome, point: CGPoint, view: UITextView,
                     touched: UUID?, caret: UUID?, inBand: Bool?)
    func boundary(point: CGPoint, nearest: Int, fragment: CGRect, previous: UUID?, next: UUID?,
                  pending: [UUID: Int]?, offsets: [UUID: Int], scroll: CGPoint)
}

/// Only constructed for an attached test observer. Never capture URLs, text or filenames.
struct DocsFileTrace {
    enum Stage { case present, pick, cancel, stale, metadata, read, store, persist, failed, committed, dismiss, resumed }
    let ticket: UUID
    let operation: UUID?
    let owner: UUID
    let secondary: Bool
    let revision: Int
    let stage: Stage
    let bodyFocused: Bool
    let uptime = ProcessInfo.processInfo.systemUptime
    let availableBytes = os_proc_available_memory()
}

enum DocsBodyCheckpoint: String {
    case menu, endEditing, saved, rejectedSave, serializationFailed, reload, skippedReload, jump, missingTarget
    case textUndoRecorded, firstEditRecovered, installed, changed, beganEditing
}

/// Observed only by the disposable hosted fixture. Never store document text or keyboard input here.
struct DocsBodyContext {
    enum Load: String { case prepared, decoded, plain }
    enum Rejection: String { case owner, revision, data, blocks, plain, anchors, storage }
    let route: [UUID]
    let query: NSRange?
    let offsets: [UUID: Int]
    let pendingOffsets: [UUID: Int]?
    let load: Load?
    let rejection: Rejection?
}

enum DocsInputOutcome: String {
    case tap, swipeUnavailable, noPosition, outsideLine, ineligible, linkOrAttachment, accepted
    case cancelled, stale, rowChanged, shortOrVertical, selected
    case pickupUnavailable, pickupMiss, pickupHit
}

struct DocsInsertRequest: Identifiable {
    let insertion: DocsInsertion
    let option: TextDocSlashOption
    let target: TextBlockSnapshot
    let inlineTitle: Bool
    let titleFocus = DocsInsertPanel.TitleFocus()
    let blockID: UUID?
    let routePath: [UUID]
    var id: UUID { insertion.id }

    init(insertion: DocsInsertion, option: TextDocSlashOption, target: TextBlockSnapshot,
         inlineTitle: Bool = false, blockID: UUID? = nil, routePath: [UUID] = []) {
        self.insertion = insertion
        self.option = option
        self.target = target
        self.inlineTitle = inlineTitle
        self.blockID = blockID
        self.routePath = routePath
    }
}

enum DocsInsertResult {
    case table(VeritasTableObject)
    case collection(DocsCollectionPlacement)
    case images([UIImage])
    case preparedPhotos([DocsPreparedPhoto])
    case source(VeritasDocument)
    case task(TextTaskDraft, Bool)
    case content(TextBlockContent)
    case styledCode(TextBlockContent, languageID: String?, themeID: String?)
    case board(UUID?, String?)
    case date(Date, includeTime: Bool = false)
    case designation, excerpt, audio, calculator, attachFile, sketch, widePage
}

struct DocsInsertPicker: View {
    let request: DocsInsertRequest
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let designated: Bool
    var timedDates = false
    var placed: Set<UUID> = []
    var checkCollection: () throws -> Void = {}
    let commit: (DocsInsertResult) throws -> Void
    let report: (String) -> Void
    let cancel: () -> Void
    @State private var title = ""
    @State private var error: String?
    @State private var choosing = false
    @State private var date = Date()
    @State private var includeTime = false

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
            // 8O.3 / G9: Route modern Docs /template through the same categorized gallery as +.
            DocsTemplateGallerySheet(store: store, summaries: summaries, currentID: request.target.noteID,
                                     designated: designated, toggle: { try commit(.designation) },
                                     insert: { try commit(.source($0)) })
        case .code:
            // 8O.3 / G9 / D04.1-D04.2: Route modern Docs /code through DocsCodeEditorSheet (37 languages, 19 themes).
            DocsCodeEditorSheet(
                request: .init(snapshot: request.target, existing: nil, content: .code(.swift, "")),
                readOnly: false,
                commit: { value in
                    if let value { try commit(.content(value)) }
                },
                onSaveWithMetadata: { value, langID, themeID in
                    if let value { try commit(.styledCode(value, languageID: langID, themeID: themeID)) }
                }
            )
        case .equation:
            // 8O.3 / G9: Route modern Docs /equation through DocsEquationEditorSheet.
            DocsEquationEditorSheet(request: .init(snapshot: request.target, existing: nil, content: .equation("")),
                                    readOnly: false) { value in
                if let value { try commit(.content(value)) }
            }
        case .whiteboard:
            TextBoardPicker(summaries: summaries, store: store, existing: nil) { try commit(.board($0, $1)) }
        case .collection, .gallery, .kanban:
            DocsCollectionStart(picker: self).id(request.id)
        case .page, .toggle, .card, .group:
            if request.inlineTitle { titleRow } else { groupForm }
        case .date:
            NavigationStack {
                Form {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if timedDates {
                        Toggle("Include Time", isOn: $includeTime)
                        if includeTime {
                            DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                        }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .navigationTitle(timedDates ? "Date & Time" : "Insert Date")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Insert") {
                            do { try commit(.date(date, includeTime: timedDates && includeTime)) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
        case .image:
            if request.option.id == TextDocSlashOption.cameraPhoto.id {
                DocsCameraStep(commit: { try commit(.images([$0])) }, cancel: cancel)
            } else {
                DocsOrderedPhotoPickerStep(
                    commitImages: { submit(.preparedPhotos($0)) },
                    cancel: cancel
                )
            }
        case .imageFile:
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
        let blank = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 10) {
            Image(systemName: toggle ? "chevron.down" : "doc.text.fill")
                .font(.title2).foregroundStyle(toggle && blank ? .tertiary : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                DocsInsertPanel.InputField(query: $title, accept: confirmTitle, close: cancel,
                                           titleFocus: request.titleFocus,
                                           placeholder: toggle ? "Empty Toggle" : "Page Title")
                    .fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                else if toggle && blank {
                    Text("Leave blank to type inside first, or name later.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .onTapGesture { request.titleFocus.field?.becomeFirstResponder() }
                } else if !toggle {
                    Text("Preview of the page will be displayed here. Tap to add content.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .onTapGesture { request.titleFocus.field?.becomeFirstResponder() }
                }
            }
            Button(action: cancel) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel("Cancel")
            Button(action: confirmTitle) { Image(systemName: "checkmark.circle.fill").font(.title).frame(width: 44, height: 44) }
                .accessibilityLabel("Insert").foregroundStyle(.cyan)
                .disabled(choosing || (!toggle && blank))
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
        let allowsEmptyToggle = request.inlineTitle && request.option.kind == .toggle
        guard (allowsEmptyToggle || !name.isEmpty), name.rangeOfCharacter(from: .newlines) == nil else {
            throw TextBlockError.emptyTitle
        }
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: name + "\n")
        source.textBlocks = [TextBlock(kind: [.page, .card].contains(request.option.kind) ? .page : .section),
                             TextBlock(depth: 1)]
        if request.option.kind == .card { source.textBlocks?[0].card = TextPageCard() }
        if request.inlineTitle {
            let body = NSMutableAttributedString(string: name + "\n", attributes: [.font: UIFont.systemFont(ofSize: 16)])
            if request.option.kind != .toggle && !name.isEmpty {
                body.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 25), range: NSRange(location: 0, length: name.utf16.count))
            }
            source = try TextBlockRTF.saving(body, into: source)
        }
        try commit(.source(source))
    }

    func compatibleViews(in item: VeritasCollection) -> [CollectionSavedView] {
        item.views.filter { request.option.layout == nil || $0.layout == request.option.layout }
    }

    @MainActor
    func insertView(_ view: CollectionSavedView, from id: UUID, revision: UUID? = nil) async throws {
        let current = try await store.collections.load(id: id)
        try Task.checkCancellation()
        guard current.deletedAt == nil, revision == nil || current.revision == revision,
              compatibleViews(in: current).contains(view) else { throw CollectionPlacementError.stale }
        try commit(.collection(DocsCollectionPlacement(note: request.target.noteID, item: current, view: view)))
    }
}

/// D01.1: Ordered unlimited photo picker step for Docs only, surfacing failed 1-based positions
/// with explicit partial acceptance or Retry instead of silently dropping unreadable items.
private struct DocsOrderedPhotoPickerStep: View {
    let commitImages: ([DocsPreparedPhoto]) -> Void
    let cancel: () -> Void

    @State private var pickerAttempt = 0
    @State private var pendingPartial: DocsPhotoBatchResult?

    var body: some View {
        if let partial = pendingPartial {
            NavigationStack {
                ContentUnavailableView {
                    Label(
                        partial.prepared.isEmpty ? "Could Not Load Photos" : "Some Photos Failed",
                        systemImage: "photo.badge.exclamationmark"
                    )
                } description: {
                    Text(partial.failureSummary + (partial.prepared.isEmpty
                        ? " No photos were inserted."
                        : " Valid photos remain in your selected order."))
                } actions: {
                    if !partial.prepared.isEmpty {
                        Button("Insert \(partial.prepared.count) Valid \(partial.prepared.count == 1 ? "Photo" : "Photos")") {
                            let images = partial.prepared
                            pendingPartial = nil
                            commitImages(images)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button("Pick Again") {
                        pendingPartial = nil
                        pickerAttempt += 1
                    }
                    .buttonStyle(.bordered)
                    Button("Cancel", role: .cancel) {
                        pendingPartial = nil
                        cancel()
                    }
                }
                .navigationTitle("Photo Selection")
                .navigationBarTitleDisplayMode(.inline)
            }
        } else {
            PhotoLibraryPickerView(
                onSelect: { _ in cancel() }, // ordered selection uses onBatchResult
                selectionLimit: 0,
                ordered: true,
                autoDismiss: false,
                onBatchResult: { batch in
                    if batch.isEmpty && !batch.hasFailures {
                        cancel()
                    } else if batch.hasFailures {
                        pendingPartial = batch
                    } else {
                        commitImages(batch.prepared)
                    }
                },
                onCancel: cancel
            )
            .id(pickerAttempt)
        }
    }
}

/// Only an explicit Camera choice may request access. Nothing is written to Photos.
private struct DocsCameraStep: View {
    let commit: (UIImage) throws -> Void
    let cancel: () -> Void
    @State private var allowed = false
    @State private var issue: String?
    @State private var captured: UIImage?

    var body: some View {
        Group {
            if let issue {
                ContentUnavailableView {
                    Label("Camera", systemImage: "camera")
                } description: {
                    Text(issue)
                } actions: {
                    if let captured { Button("Retry Insert") { insert(captured) } }
                    Button("Cancel", role: .cancel, action: cancel)
                }
            } else if allowed && UIImagePickerController.isSourceTypeAvailable(.camera) {
                DocsCameraCapture(picked: insert, cancel: cancel)
            } else {
                ProgressView("Checking camera access")
            }
        }
        .task {
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                issue = "Camera unavailable. You can still insert a photo from Gallery."
                return
            }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            if granted && UIImagePickerController.isSourceTypeAvailable(.camera) {
                allowed = true
            } else {
                issue = "Allow Camera access in Settings to take a photo, or use Gallery."
            }
        }
    }

    private func insert(_ image: UIImage) {
        do { try commit(image) }
        catch {
            captured = image
            issue = error.localizedDescription
        }
    }
}

private struct DocsCameraCapture: UIViewControllerRepresentable {
    let picked: (UIImage) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIImagePickerController, coordinator: Coordinator) {
        controller.delegate = nil
        coordinator.owner = nil
    }

    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var owner: DocsCameraCapture?
        init(_ owner: DocsCameraCapture) { self.owner = owner }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            let action = owner?.cancel
            owner = nil
            action?()
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let target = owner else { return }
            owner = nil
            guard let image = info[.originalImage] as? UIImage else { target.cancel(); return }
            target.picked(image)
        }
    }
}
