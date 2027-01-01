import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import DocumentModel
import InkEngineMath
import AVFAudio

/// Inherited by both Library and Docs presentations. No record needs to open
/// a second global index or write changes to the user's calibration.
struct DocsRecordResources {
    let indexer: VisionOCRIndexer
    let calibration: InkCalibrationPreset
    let settings: VeritasSettings
}

private struct DocsRecordResourcesKey: EnvironmentKey {
    static let defaultValue: DocsRecordResources? = nil
}

private struct DocsRecordDepthKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var recordDepth: Int {
        get { self[DocsRecordDepthKey.self] }
        set { self[DocsRecordDepthKey.self] = newValue }
    }
    var recordResources: DocsRecordResources? {
        get { self[DocsRecordResourcesKey.self] }
        set { self[DocsRecordResourcesKey.self] = newValue }
    }
}

final class DocsRecordBoardRoute {
    let source: TextBlockAddress
    let entry: DocsPrivateBoard
    let draft: VeritasDocument

    @MainActor
    init(session: DocsRecordSession, id: UUID, source: TextBlockAddress) throws {
        let parent = session.document
        guard DocsPrivateBoardStore.hasPlacement(id, at: source, in: parent),
              let entry = DocsPrivateBoardRules.entry(for: id, in: parent) else {
            throw DocsPrivateBoardError.missingManifestEntry
        }
        let board = try DocsPrivateBoardStore.loadPayload(entry, parentID: parent.id, store: session.store)
        guard board.id == id else { throw DocsPrivateBoardError.wrongOwner }
        self.entry = entry
        self.source = source
        draft = board
    }
}

/// Scratch space is private to a single open record. No root Library writes,
/// search indexing or asset cleanup can affect another record or a canvas.
@MainActor
final class DocsRecordSession: ObservableObject {
    @Published var document: VeritasDocument
    @Published var jump: TextBlockJump?
    let initial: VeritasDocument
    let store: VeritasLibraryStore
    let audio = AudioSyncManager()
    var flush: (() -> Bool)?
    var hasEditorDraft = false

    /// A successful text flush alone cannot commit a formula, picker or child editor.
    func prepareToLeave() -> Bool {
        guard !hasEditorDraft else { return false }
        return flush?() == true
    }
    var finishCover: (() throws -> Void)?
    private var captureDirectory: URL?
    @Published private(set) var pendingRecording: VeritasAudioTrack?
    private let directory: URL

    init(_ record: CollectionRecord, dark: Bool = false) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Record-" + UUID().uuidString)
        let local = VeritasLibraryStore(recordDraftDirectory: root)
        do {
            var note = record.docsBody?.document ?? VeritasDocument(
                id: record.id, title: "Record", layoutMode: .textDocument, paperColor: dark ? .dark : .white, richBodyPlainText: record.pageText ?? "")
            guard note.id == record.id, note.richBodyPlainText == (record.pageText ?? "") else {
                throw CollectionValidationError.invalidMetadata
            }
            try Self.checkRTF(note)
            if note.textBlocks == nil { note.textBlocks = TextBlockIndex(note.richBodyPlainText).blocks }
            for (name, data) in record.docsBody?.assets ?? [:] {
                let written = try local.importDeduplicatedAssetDataOrThrow(data, fileExtension: (name as NSString).pathExtension)
                guard written == name else { throw CollectionValidationError.invalidMetadata }
            }
            let children = record.docsBody?.collections ?? []
            try local.collections.installRecordCollections(children)
            directory = root
            store = local
            initial = note
            document = note
            audio.belongsToRecord = true
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    // Never decode an entire tree of attachments on the main thread just
    // to tell whether a child changed without moving its placement.
    var dirty: Bool { document != initial || store.collections.lastWrittenRevision != nil }

    var hasCapture: Bool { audio.isRecording || pendingRecording != nil }

    // An OS permission answer may arrive after Save, Discard or a nested presentation.
    private var captureRequest: UUID?

    func beginCaptureRequest() -> UUID {
        let token = UUID()
        captureRequest = token
        return token
    }

    func takeCaptureRequest(_ token: UUID) -> Bool {
        guard captureRequest == token else { return false }
        captureRequest = nil
        return flush != nil && !hasCapture
    }

    func cancelCaptureRequest() { captureRequest = nil }

    func startCapture() throws {
        cancelCaptureRequest()
        guard !hasCapture, AVAudioApplication.shared.recordPermission == .granted else {
            throw TextBlockError.cannotSave
        }
        // Keep unfinished recordings outside the content-addressed asset directory.
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        audio.startRecording(in: folder)
        guard audio.isRecording else { throw TextBlockError.cannotSave }
        captureDirectory = folder
    }

    func stopCapture() throws -> VeritasAudioTrack {
        if pendingRecording == nil { pendingRecording = audio.stopRecording() }
        guard var track = pendingRecording, let folder = captureDirectory else { throw TextBlockError.cannotSave }
        let file = folder.appendingPathComponent(track.filename)
        let player = try AVAudioPlayer(contentsOf: file)
        guard player.duration.isFinite, player.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        track.durationSeconds = player.duration
        let saved = try importRecording(track, bytes: Data(contentsOf: file))
        pendingRecording = nil
        captureDirectory = nil
        try? FileManager.default.removeItem(at: file)
        return saved
    }

    func importRecording(_ track: VeritasAudioTrack, bytes: Data) throws -> VeritasAudioTrack {
        guard !bytes.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var saved = track
        saved.filename = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "m4a")
        guard try Data(contentsOf: store.globalAssetURL(for: saved.filename)) == bytes else {
            throw TextBlockError.cannotSave
        }
        return saved
    }

    /// Native canvas controls write to the board's private asset folder. Promote
    /// each completed take before the immutable board manifest is generated.
    static func prepareBoardAudio(_ draft: inout VeritasDocument, store: VeritasLibraryStore,
                                  preserving initialIDs: Set<UUID> = []) throws {
        var tracks = draft.audioTracks
        for index in tracks.indices where !initialIDs.contains(tracks[index].id) {
            let name = tracks[index].filename
            if VeritasLibraryStore.isContentAddressedAssetName(name) { continue }
            guard name == (name as NSString).lastPathComponent, name.hasPrefix("Recording_"),
                  name.hasSuffix(".m4a"), !name.contains("\\") else { throw TextBlockError.cannotSave }
            let file = store.assetDirectory(for: draft.id).appendingPathComponent(name)
            let bytes = try Data(contentsOf: file)
            guard !bytes.isEmpty else { throw TextBlockError.cannotSave }
            let saved = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "m4a")
            guard try Data(contentsOf: store.globalAssetURL(for: saved), options: .mappedIfSafe) == bytes else {
                throw TextBlockError.cannotSave
            }
            tracks[index].filename = saved
        }
        draft.audioTracks = tracks
    }

    func finishAudio() throws {
        cancelCaptureRequest()
        if hasCapture {
            let track = try stopCapture()
            document.audioTracks.append(track)
            document.modifiedAt = Date()
        }
        if audio.activeTrackURL != nil { audio.stopPlayback() }
    }

    static func checkRTF(_ note: VeritasDocument) throws {
        if let data = note.richBodyRTFData {
            let rich = try NSMutableAttributedString(data: data, options: [
                .documentType: NSAttributedString.DocumentType.rtf
            ], documentAttributes: nil)
            TextBlockRTF.restoreDividers(in: rich, isDark: false, width: 540)
            guard TextBlockRTF.prepare(rich).1 == note.richBodyPlainText else { throw CollectionValidationError.invalidMetadata }
        }
    }

    nonisolated static func snapshot(_ note: VeritasDocument, store: VeritasLibraryStore) throws -> CollectionRecordBody {
        var assets = [String: Data]()
        for name in CollectionRecordBody.filenames(note) {
            guard VeritasLibraryStore.isContentAddressedAssetName(name),
                  name == (name as NSString).lastPathComponent, !name.contains("\\") else {
                throw CollectionValidationError.invalidMetadata
            }
            assets[name] = try Data(contentsOf: store.globalAssetURL(for: name))
        }
        return try CollectionRecordBody(document: note, assets: assets, collections: store.collections.recordCollections())
    }
}

struct DocsRecordWritingArea: View {
    @ObservedObject var session: DocsRecordSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.recordDepth) private var depth
    @Environment(\.recordResources) private var resources
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showRecordings = false
    @State private var board: DocsRecordBoardRoute?
    @State private var failure: String?
    @State private var settings = VeritasSettings()
    let properties: () -> AnyView
    let cover: () -> Void
    let finish: () -> Void
    let focusBody: () -> Void
    var pageHeader: ((AnyView) -> AnyView)? = nil

    var body: some View {
        LazyTypeErasedNode {
            TextDocumentEditorView(
                document: $session.document, settings: $settings, store: session.store,
                ocrIndexer: nil, audioManager: session.audio,
                palette: VeritasThemePalette.palette(for: scheme == .dark ? .coreDark : .coreLight),
                assetDirectory: session.store.assetDirectory(for: session.initial.id),
                hasNoteSwitcherTarget: false, onBack: finish, onToggleSwitcher: {},
                onSaveDocument: { _ in }, onOpenSettings: {}, onOpenTemplates: {}, onOpenAudioSheet: { showRecordings = true },
                onInsertPhotoLibrary: {}, onInsertImageFile: {}, onScanDocument: nil,
                onExportPDF: {}, onExportVeritas: {}, openBoard: openBoard,
                blockJump: $session.jump, onOrganizeBlocks: focusBody
            ).recordEditor(session, properties: properties, cover: cover, header: pageHeader)
        }
        .environment(\.recordDepth, depth + 1)
        .sheet(isPresented: $showRecordings) {
            AudioRecordingsSheet(document: $session.document,
                assetDirectory: session.store.assetDirectory(for: session.initial.id), audioManager: session.audio,
                palette: VeritasThemePalette.palette(for: scheme == .dark ? .coreDark : .coreLight),
                onSave: { session.document.modifiedAt = Date() })
                .interactiveDismissDisabled(session.audio.isTranscribing)
        }
        .disabled(board != nil)
        .accessibilityHidden(board != nil)
        .overlay {
            if let board, let resources {
                LazyTypeErasedNode {
                    NoteEditorView(
                        document: $session.document, settings: $settings, calibrationPreset: .constant(resources.calibration),
                        store: session.store, ocrIndexer: resources.indexer, audioManager: session.audio, allSummaries: [],
                        onSaveDocument: { _ in }, onDismissWithDocument: { _ in }, onOpenSettings: {}
                    ).hostingRecordBoard(board) { source in
                        guard self.board === board else { return }
                        self.board = nil
                        session.jump = TextBlockJump(address: source)
                    }
                }
                .id(board.entry.id)
                .background(Color(uiColor: .systemBackground))
                .transition(reduceMotion ? .identity : .move(edge: .trailing))
            }
        }
        .clipped()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.23), value: board?.entry.id)
        .collectionError($failure)
    }

    private func openBoard(_ id: UUID, _ source: TextBlockAddress) {
        guard board == nil, let resources, session.flush?() == true else {
            failure = "Finish editing before opening the whiteboard."
            return
        }
        do {
            try session.finishAudio()
            settings = resources.settings
            board = try DocsRecordBoardRoute(session: session, id: id, source: source)
        } catch { failure = error.localizedDescription }
    }
}

/// Presenting-page ownership of the record title while a field popover owns text
/// input. Only a title that actually held focus is released, and only the same
/// live record and title are restored after Cancel, Save/Add or outside dismissal.
struct DocsRecordFocusOwner {
    enum Presenter: Equatable {
        case addField
        case editTitle
    }

    private struct Suspension: Equatable {
        let presenter: Presenter
        let recordID: UUID
        let titleFieldID: UUID
    }

    private var suspension: Suspension?

    init() {}

    var isSuspended: Bool { suspension != nil }
    var suspendedPresenter: Presenter? { suspension?.presenter }
    var suspendedRecordID: UUID? { suspension?.recordID }

    mutating func begin(presenter: Presenter, recordID: UUID, titleFieldID: UUID?,
                        titleFocused: Bool) -> Bool {
        guard suspension == nil, titleFocused, let titleFieldID else { return false }
        suspension = Suspension(presenter: presenter, recordID: recordID, titleFieldID: titleFieldID)
        return true
    }

    mutating func end(presenter: Presenter, recordID: UUID, titleFieldID: UUID?,
                      canRestore: Bool) -> Bool {
        guard let current = suspension, current.presenter == presenter else { return false }
        // A nested record can dismiss the same presenter while this owner is suspended.
        // Only an explicit page transition may discard another record's suspension.
        guard current.recordID == recordID else { return false }
        suspension = nil
        return canRestore && current.titleFieldID == titleFieldID
    }

    mutating func reset() { suspension = nil }

    static func canRestore(working: Bool, exiting: Bool, deleting: Bool,
                           sessionID: UUID?, recordID: UUID, failedOpen: UUID?) -> Bool {
        !working && !exiting && !deleting && sessionID == recordID && failedOpen != recordID
    }
}

/// One draft per presented record. Schema edits stay local until the row is saved.
struct DocsRecordPage: View {
    let context: DocsRecordContext
    let origin: DocsRecordOrigin?
    let close: ((TextBlockAddress?) -> Void)?
    let save: @MainActor (CollectionEdit) async throws -> Void
    @State private var draft: DocsRecordDraft
    @State private var session: DocsRecordSession?
    @State private var failedOpen: UUID?
    @State private var showCover = false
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
    @State private var focusedNewRecord: UUID?
    @State private var fieldFocus = DocsRecordFocusOwner()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var widthClass
    private var compactPaging: Bool { size.isAccessibilitySize || widthClass == .compact }
    @Environment(\.colorScheme) private var scheme

    private enum Focus { case title }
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

    private var canRestoreTitleFocus: Bool {
        DocsRecordFocusOwner.canRestore(
            working: working, exiting: exiting != nil, deleting: deleting,
            sessionID: session?.initial.id, recordID: draft.record.id, failedOpen: failedOpen
        )
    }

    private func presentFieldPopover(_ presenter: DocsRecordFocusOwner.Presenter) {
        if fieldFocus.begin(presenter: presenter, recordID: draft.record.id,
                            titleFieldID: draft.title?.id, titleFocused: focus == .title) {
            focus = nil
        }
        switch presenter {
        case .addField: adding = true
        case .editTitle: editingTitle = true
        }
    }

    private func endFieldPopover(_ presenter: DocsRecordFocusOwner.Presenter) {
        let restore = fieldFocus.end(
            presenter: presenter, recordID: draft.record.id,
            titleFieldID: draft.title?.id, canRestore: canRestoreTitleFocus
        )
        if restore { focus = Focus.title }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let session, session.initial.id == draft.record.id {
                DocsRecordWritingArea(session: session, properties: { AnyView(properties) },
                                      cover: { showCover = true }, finish: { finish() }, focusBody: { focus = nil },
                                      pageHeader: { tools in AnyView(header(tools)) })
                    .id(draft.record.id)
            } else if failedOpen == draft.record.id {
                ContentUnavailableView {
                    Label("Couldn’t open this record", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text("The saved record is unchanged. Check available storage and try again.")
                } actions: {
                    Button("Retry", action: openBody).buttonStyle(.borderedProminent)
                    Button("Close") { request(.cancel) }.keyboardShortcut(.cancelAction)
                    if !draft.page.isNew { HStack { paging } }
                }
            } else {
                ProgressView("Opening record…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: draft.record.id) { openBody() }
        .confirmationDialog("Record cover", isPresented: $showCover) { coverActions(token: "/cover") }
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
                importCover { store in try await DocsCoverImage.load(file: url, store: store) }
            } catch { failure = error.localizedDescription }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, value in
            if let value {
                photo = nil
                importCover { store in try await DocsCoverImage.load(photo: value, store: store) }
            }
        }
    }

    private func openBody() {
        guard session == nil, !working, !Task.isCancelled else { return }
        do {
            session = try DocsRecordSession(draft.record, dark: scheme == .dark)
            failedOpen = nil
        } catch {
            failedOpen = draft.record.id
        }
    }

    private var properties: some View {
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
            Button("Add Field", systemImage: "plus") { presentFieldPopover(.addField) }
                .foregroundStyle(.secondary).frame(minHeight: 42)
                .popover(isPresented: $adding) {
                    DocsFieldEditor(item: item, field: nil) { edit in
                        guard case .addField(let field) = edit else { throw CollectionEditError.missing }
                        draft.update(field)
                    }.presentationCompactAdaptation(.popover)
                }
                .onChange(of: adding) { _, presented in
                    if !presented { endFieldPopover(.addField) }
                }
            Divider().padding(.vertical, 8)
        }
        .padding(.top, 8)
    }

    private func header(_ tools: AnyView) -> some View {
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
            if !draft.page.isNew && !compactPaging {
                paging
            }
            tools
            Menu {
                if compactPaging && !draft.page.isNew { paging }
                coverActions(token: nil)
                if draft.title != nil { Button("Edit Title Field") { presentFieldPopover(.editTitle) } }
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
                .onAppear {
                    // The session publishes before its editor hierarchy exists. Only the first
                    // mounted title in this draft may take focus, never a returning subpage.
                    guard draft.page.isNew, session?.initial.id == draft.record.id,
                          focusedNewRecord != draft.record.id else { return }
                    focusedNewRecord = draft.record.id
                    focus = .title
                }
                .contextMenu {
                    Button("Edit Title Field") { presentFieldPopover(.editTitle) }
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
                .onChange(of: editingTitle) { _, presented in
                    if !presented { endFieldPopover(.editTitle) }
                }
        } else {
            Text(draft.record.relationTitle(in: draft.fields)).font(.title.bold())
        }
    }

    static func coverCommand(in body: String?) -> String? {
        guard let line = body?.components(separatedBy: .newlines).last,
              line.first == "/", "/cover".hasPrefix(line.lowercased()) else { return nil }
        return line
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

    /// A draft cover is inline JSON on the record, so its preparation asset must
    /// stay in the record's temporary workspace until the parent save succeeds.
    @MainActor
    static func coverAssetStore(session: DocsRecordSession?, context: DocsRecordContext) -> VeritasLibraryStore {
        session?.store ?? context.store
    }

    private func importCover(_ load: @escaping @MainActor (VeritasLibraryStore) async throws -> Data) {
        guard !working else { return }
        working = true
        let token = requestedCoverCommand
        requestedCoverCommand = nil
        let store = Self.coverAssetStore(session: session, context: context)
        Task { @MainActor in
            defer { working = false }
            do {
                draft.record.docsCoverJPEG = try await load(store)
                consumeCoverCommand(token)
            } catch { failure = error.localizedDescription }
        }
    }

    private func consumeCoverCommand(_ token: String?) {
        guard token != nil else { return }
        do { try session?.finishCover?() }
        catch { failure = "Cover changed. The writing position changed, so the command was kept." }
        session?.finishCover = nil
    }

    static func afterCover(_ body: String?, token: String?) -> String? {
        guard let body, let token, coverCommand(in: body) == token else { return body }
        let text = String(body.dropLast(token.count))
        return text.isEmpty ? nil : text
    }

    private func request(_ action: Exit) {
        guard !working else { return }
        if let session, !session.prepareToLeave() {
            failure = "Finish or cancel the current edit before leaving this record."
            return
        }
        if draft.dirty || session?.hasCapture == true || session?.dirty == true { exiting = action } else { leave(action) }
    }

    private func leave(_ action: Exit) {
        session?.cancelCaptureRequest()
        exiting = nil
        fieldFocus.reset()
        adding = false
        editingTitle = false
        if session?.audio.isRecording == true { _ = session?.audio.stopRecording() }
        session?.audio.stopPlayback()
        switch action {
        case .cancel: exit(nil)
        case .move(let index):
            focus = nil
            failedOpen = nil
            session = nil
            draft.move(to: index)
        }
    }

    private func exit(_ address: TextBlockAddress?) {
        if let close { close(address) } else { dismiss() }
    }

    private func finish(delete: Bool = false, address: TextBlockAddress? = nil) {
        guard !working else { return }
        guard let session, session.initial.id == draft.record.id,
              !session.hasEditorDraft, delete || session.prepareToLeave() else {
            failure = "Finish or cancel the current edit before saving this record."
            return
        }
        session.cancelCaptureRequest()
        do {
            if !delete { try session.finishAudio() }
        } catch {
            failure = "Could not save the recording. Free space and retry, or discard the draft."
            return
        }
        fieldFocus.reset()
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                if delete {
                    try await save(.deleteRecord(draft.record.id))
                    if session.audio.isRecording { _ = session.audio.stopRecording() }
                    session.audio.stopPlayback()
                } else if draft.dirty || draft.page.isNew || session.dirty {
                    var candidate = draft
                    if session.dirty {
                        let note = session.document
                        try DocsRecordSession.checkRTF(note)
                        let store = session.store
                        let childRevision = store.collections.lastWrittenRevision
                        let body = try await Task.detached(priority: .userInitiated) {
                            try DocsRecordSession.snapshot(note, store: store)
                        }.value
                        guard self.session === session, note.id == candidate.record.id, note == session.document,
                              store.collections.lastWrittenRevision == childRevision,
                              !Task.isCancelled else { throw CollectionEditError.missing }
                        candidate.record.docsBody = body
                        candidate.record.pageText = note.richBodyPlainText
                    }
                    try await save(candidate.edit())
                }
                exit(address)
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}
