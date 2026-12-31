import SwiftUI
import UIKit
import DocumentModel
import InkEngineMath
import SearchCore

@main
public struct VeritasApp: App {
    private let store: VeritasLibraryStore
    private let ocrIndexer: VisionOCRIndexer

    @State private var manifest: VeritasLibraryStore.LibraryManifest
    @State private var calibrationPreset: InkCalibrationPreset
    @State private var editorDocument: VeritasDocument = VeritasDocument()
    @State private var isEditingNote: Bool = false
    @State private var importFailure: String?
    @State private var recoveryBlocked = false
    @State private var pendingTaskJump: TextBlockJump?
    @State private var pendingSearchJump: (pageIndex: Int, normRect: RectD)?
    @State private var globalSearchQuery: String = ""
    @State private var globalSearchHits: [HandwritingSearchHit] = []
    @State private var selectedSearchCategories: Set<GlobalSearchCategory> = Set(GlobalSearchCategory.allCases)
    @State private var librarySidebarDestination: LibrarySidebarDestination = .allNotes
    @State private var libraryFilterTab: NotesFilterTab = .all
    @State private var librarySortOption: NotesSortOption = .modifiedNewest
    @State private var showEditorSettingsSheet = false

    @StateObject private var audioManager = AudioSyncManager()
    @StateObject private var backupManager = FilesFolderBackupManager()
    @AppStorage(VeritasInputOverlayCenter.fingerKey) private var showFingerTouches = false
    @AppStorage(VeritasInputOverlayCenter.pencilKey) private var showPencilTouches = false
    @AppStorage(VeritasInputOverlayCenter.keysKey) private var showPressedKeys = false
    @Environment(\.scenePhase) private var scenePhase

    private static let presetDefaultsKey = "com.veritas.inkCalibrationPreset.v7_osC"

    public init() {
        TextTaskAlerts.shared.installIfEnabled()
        VeritasTelemetry.shared.start()
        AppLogManager.shared.installCrashHandlersAndLogLaunch()
        let store = VeritasLibraryStore()
        self.store = store
        let indexer = VisionOCRIndexer()
        self.ocrIndexer = indexer
        let initialManifest = store.loadManifestOrBootstrap()
        self._manifest = State(initialValue: initialManifest)
        self._recoveryBlocked = State(initialValue: store.requiresRestoreRecovery)
        if !store.requiresRestoreRecovery {
            indexer.updateActiveSummaries(initialManifest.summaries)
            indexer.reconcileWithLibrary(store: store)
        }

        if let data = UserDefaults.standard.data(forKey: Self.presetDefaultsKey),
           let decoded = try? JSONDecoder().decode(InkCalibrationPreset.self, from: data) {
            self._calibrationPreset = State(initialValue: decoded)
        } else {
            self._calibrationPreset = State(initialValue: .veritasDefault)
        }
    }

    public var body: some Scene {
        WindowGroup {
            ZStack {
                if recoveryBlocked {
                    ContentUnavailableView("Library recovery required", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text(store.lastManifestRecoveryNotice ?? "Restore storage access and restart Veritas."))
                } else if isEditingNote {
                    NoteEditorView(
                        document: $editorDocument,
                        settings: $manifest.settings,
                        calibrationPreset: $calibrationPreset,
                        store: store,
                        ocrIndexer: ocrIndexer,
                        audioManager: audioManager,
                        allSummaries: manifest.summaries,
                        onSaveDocument: { updated in
                            saveUpdatedDocument(updated, immediate: false)
                        },
                        onDismissWithDocument: { finalDoc in
                            saveUpdatedDocument(finalDoc, immediate: true)
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isEditingNote = false
                                pendingSearchJump = nil
                                pendingTaskJump = nil
                            }
                        },
                        onOpenSettings: {
                            showEditorSettingsSheet = true
                        },
                        initialTaskJump: pendingTaskJump,
                        initialSearchJump: pendingSearchJump
                    )
                    .environment(\.docsFolderSource, DocsFolderSource(dividers: manifest.dividers, subjects: manifest.subjects))
                    .environment(\.docsFolderPublisher, publishFolderChange)
                    .environmentObject(backupManager)
                    .transition(.opacity)
                } else {
                    LibraryRootView(
                        manifest: $manifest,
                        calibrationPreset: $calibrationPreset,
                        store: store,
                        ocrIndexer: ocrIndexer,
                        audioManager: audioManager,
                        backupManager: backupManager,
                        activeDocument: Binding(
                            get: { isEditingNote ? editorDocument : nil },
                            set: { newDoc in
                                if let newDoc {
                                    AppLogManager.shared.logSync(
                                        .info,
                                        category: "NAV",
                                        "Opening note '\(newDoc.title)' (mode=\(newDoc.layoutMode.rawValue), pages=\(newDoc.pages.count), strokes=\(newDoc.strokes.count))"
                                    )
                                    editorDocument = newDoc
                                    isEditingNote = true
                                } else {
                                    isEditingNote = false
                                }
                            }
                        ),
                        pendingTaskJump: $pendingTaskJump,
                        pendingSearchJump: $pendingSearchJump,
                        globalSearchQuery: $globalSearchQuery,
                        globalSearchHits: $globalSearchHits,
                        selectedSearchCategories: $selectedSearchCategories,
                        sidebarDestination: $librarySidebarDestination,
                        filterTab: $libraryFilterTab,
                        sortOption: $librarySortOption
                    )
                    .transition(.opacity)
                }
            }
            .environment(\.recordResources, DocsRecordResources(indexer: ocrIndexer, calibration: calibrationPreset,
                                                               settings: manifest.settings))
            .onReceive(NotificationCenter.default.publisher(for: VeritasLibraryStore.restoreRecoveryRequired)) { _ in
                if store.requiresRestoreRecovery { recoveryBlocked = true; showEditorSettingsSheet = false }
            }
            .onAppear {
                guard !store.requiresRestoreRecovery else { recoveryBlocked = true; return }
                TextTaskAlerts.shared.refresh(store: store, summaries: manifest.summaries)
                UIApplication.shared.isIdleTimerDisabled = manifest.settings.keepScreenAwake
                VeritasInputOverlayCenter.shared.configure(finger: showFingerTouches, pencil: showPencilTouches, keys: showPressedKeys)
            }
            .onChange(of: showFingerTouches) { _, _ in
                VeritasInputOverlayCenter.shared.configure(finger: showFingerTouches, pencil: showPencilTouches, keys: showPressedKeys)
            }
            .onChange(of: showPencilTouches) { _, _ in
                VeritasInputOverlayCenter.shared.configure(finger: showFingerTouches, pencil: showPencilTouches, keys: showPressedKeys)
            }
            .onChange(of: showPressedKeys) { _, _ in
                VeritasInputOverlayCenter.shared.configure(finger: showFingerTouches, pencil: showPencilTouches, keys: showPressedKeys)
            }
            .onChange(of: manifest.settings.keepScreenAwake) { _, awake in
                UIApplication.shared.isIdleTimerDisabled = awake
            }
            .alert("Import failed", isPresented: Binding(get: { importFailure != nil }, set: { if !$0 { importFailure = nil } })) {
                Button("OK") { importFailure = nil }
            } message: { Text(importFailure ?? "") }
            .onOpenURL { url in
                if !store.requiresRestoreRecovery { handleIncomingExternalFile(url: url) }
            }
            .onChange(of: calibrationPreset) { _, newPreset in
                if let encoded = try? JSONEncoder().encode(newPreset) {
                    UserDefaults.standard.set(encoded, forKey: Self.presetDefaultsKey)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard !store.requiresRestoreRecovery else { return }
                if phase == .active {
                    TextTaskAlerts.shared.refresh(store: store, summaries: manifest.summaries)
                } else {
                    if isEditingNote {
                        try? store.saveDocument(editorDocument)
                    }
                    store.flushPendingSaves()
                }
            }
            .onChange(of: manifest.settings) { _, _ in
                try? store.saveManifest(manifest)
            }
            .onChange(of: manifest.summaries) { _, newSummaries in
                ocrIndexer.updateActiveSummaries(newSummaries)
                TextTaskAlerts.shared.refresh(store: store, summaries: newSummaries, membershipOnly: true)
            }
            .sheet(isPresented: $showEditorSettingsSheet) {
                let currentPalette = VeritasThemePalette.palette(for: manifest.settings.theme)
                SettingsSheetView(
                    manifest: $manifest,
                    store: store,
                    backupManager: backupManager,
                    palette: currentPalette,
                    ocrIndexer: ocrIndexer,
                    onSaveManifest: { try? store.saveManifest(manifest) },
                    onRestoreCompleted: { _ in
                        manifest = store.loadManifestOrBootstrap()
                        TextTaskAlerts.shared.refresh(store: store, summaries: manifest.summaries)
                        if isEditingNote {
                            if let reloaded = try? store.loadDocument(id: editorDocument.id) {
                                editorDocument = reloaded
                            } else if !manifest.summaries.contains(where: { $0.id == editorDocument.id && $0.deletedAt == nil }) {
                                isEditingNote = false
                                pendingSearchJump = nil
                            }
                        }
                        ocrIndexer.updateActiveSummaries(manifest.summaries)
                        ocrIndexer.reconcileWithLibrary(store: store)
                    },
                    onRecoverDeleted: { ids in
                        let idSet = Set(ids)
                        for i in manifest.summaries.indices where idSet.contains(manifest.summaries[i].id) {
                            manifest.summaries[i].deletedAt = nil
                        }
                        if idSet.contains(editorDocument.id) {
                            editorDocument.deletedAt = nil
                        }
                        for id in idSet {
                            if var doc = try? store.loadDocument(id: id) {
                                doc.deletedAt = nil
                                try? store.saveDocument(doc)
                                ocrIndexer.indexEntireDocument(doc)
                            }
                            ThumbnailMemoryCache.shared.invalidate(noteID: id)
                        }
                        try? store.saveManifest(manifest)
                    },
                    onPermanentDelete: { ids in
                        let idSet = Set(ids)
                        for id in idSet {
                            ocrIndexer.removeNoteIndex(noteID: id)
                        }
                        manifest.summaries.removeAll { idSet.contains($0.id) }
                        try? store.saveManifest(manifest)
                    }
                )
                .frame(minWidth: 700, minHeight: 520)
            }
        }
    }

    // MARK: - Persistence & Document Sync

    private func saveUpdatedDocument(_ doc: VeritasDocument, immediate: Bool = false) {
        syncSummary(for: doc)
        let contentMatchesTheme = manifest.settings.contentMatchesTheme
        if immediate {
            do {
                try store.saveDocument(doc)
                try store.saveManifest(manifest)
            } catch {
                store.scheduleSaveDocument(doc)
                store.scheduleSaveManifest(manifest)
                return
            }
            // Stale-while-revalidate: the previous thumbnail stays visible until the fresh
            // render overwrites memory + disk, so closing never flashes a spinner.
            LibraryThumbnailWarmScheduler.shared.warmNow(
                document: doc,
                store: store,
                contentMatchesTheme: contentMatchesTheme
            )
            backupManager.scheduleAutoSync(store: store, delay: 1.5)
        } else {
            store.scheduleSaveDocument(doc, debounce: 0.25)
            store.scheduleSaveManifest(manifest, debounce: 0.65)
            LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
                document: doc,
                store: store,
                contentMatchesTheme: contentMatchesTheme
            )
            backupManager.scheduleAutoSync(store: store, delay: 25.0)
        }
    }

    @MainActor private func publishFolderChange(_ card: NoteCardSummary, _ change: DocsFolderChange,
                                               _ mounted: Set<UUID>) throws {
        guard isEditingNote, editorDocument.id != card.id,
              let index = manifest.summaries.firstIndex(of: card),
              manifest.summaries.filter({ $0.id == card.id }).count == 1 else {
            throw DocsNavigationError.changed
        }
        let updated = try change.publish(card, mounted: mounted, store: store)
        manifest.summaries[index] = updated
        if updated.deletedAt != nil { ocrIndexer.removeNoteIndex(noteID: card.id) }
        backupManager.scheduleAutoSync(store: store, delay: 2.0)
    }

    private func syncSummary(for doc: VeritasDocument) {
        let updatedSummary = NoteCardSummary(from: doc)
        if let idx = manifest.summaries.firstIndex(where: { $0.id == doc.id }) {
            manifest.summaries[idx] = updatedSummary
        } else {
            manifest.summaries.insert(updatedSummary, at: 0)
        }
    }

    // MARK: - Open in Veritas (.veritas / .pdf)

    private func publishIncoming(_ doc: VeritasDocument) throws {
        let next = try store.publishImportedCopy(doc, catalog: manifest)
        manifest = next
        LibraryThumbnailWarmScheduler.shared.warmNow(document: doc, store: store,
            contentMatchesTheme: next.settings.contentMatchesTheme)
        backupManager.scheduleAutoSync(store: store, delay: 1.5)
    }

    private func handleIncomingExternalFile(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()

        do {
            if ext == "pdf" {
                var doc = VeritasDocument(
                    title: url.deletingPathExtension().lastPathComponent,
                    layoutMode: .seamless,
                    paperSize: .letter,
                    paperPattern: .blank,
                    paperColor: .white,
                    pages: []
                )
                try PDFAndExportManager.appendPDFPages(
                    pdfURL: url,
                    to: &doc,
                    assetDirectory: store.assetDirectory(for: doc.id),
                    deduplicationStore: store
                )
                if doc.pages.isEmpty { doc.pages = [VeritasPage(index: 0)] }
                try publishIncoming(doc)
                ocrIndexer.indexEntireDocument(doc)
                pendingSearchJump = nil
                editorDocument = doc
                isEditingNote = true
                AppLogManager.shared.log(.info, category: "PDF", "Opened external PDF \(url.lastPathComponent): \(doc.pages.count) pages")
            } else if ext == "veritas" || ext == "json" {
                let data = try Data(contentsOf: url)
                let imported = try PDFAndExportManager.importVeritasArchive(from: data, store: store)
                var doc = imported.document
                doc.renewIdentityForCopy()
                doc.modifiedAt = Date()
                if doc.subjectId == nil {
                    doc.subjectId = manifest.subjects.first(where: { $0.name == "Welcome" })?.id ?? manifest.subjects.first?.id
                }
                let assetDir = store.assetDirectory(for: doc.id)
                try PDFAndExportManager.installRestoredAssets(
                    imported.assets,
                    into: &doc,
                    assetDirectory: assetDir,
                    store: store
                )
                try publishIncoming(doc)
                ocrIndexer.indexEntireDocument(doc)
                pendingSearchJump = nil
                editorDocument = doc
                isEditingNote = true
                AppLogManager.shared.log(.info, category: "IMPORT", "Opened external Veritas archive \(url.lastPathComponent): \(doc.strokes.count) strokes")
            } else { return }
            PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
        } catch {
            importFailure = error.localizedDescription
            AppLogManager.shared.log(.error, category: "IMPORT", "Failed opening external file \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
