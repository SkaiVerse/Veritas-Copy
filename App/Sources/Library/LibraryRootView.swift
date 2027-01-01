import SwiftUI
import UIKit
import PDFKit
import UniformTypeIdentifiers
import DocumentModel
import InkEngineMath
import PencilKit
import SearchCore

public enum LibrarySidebarDestination: Hashable {
    case home
    case allNotes
    case templates
    case subject(UUID)
    case tagFeed(String)
}

public enum NotesFilterTab: String, CaseIterable {
    case all = "All Notes"
    case recents = "Recents"
    case favorites = "Favorites"
    case unfiled = "Unfiled"
}

public enum NotesSortOption: String, CaseIterable {
    case modifiedNewest = "Modified Date"
    case createdNewest = "Created Date"
    case titleAscending = "Title (A–Z)"
    case titleDescending = "Title (Z–A)"
}

public enum GlobalSearchCategory: String, CaseIterable, Hashable, Identifiable {
    case handwriting = "Handwriting"
    case textDoc = "Text & Docs"
    case pdf = "PDFs"
    case images = "Images"
    case titles = "Titles"
    case collections = "Collections"

    public var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .handwriting: return "scribble.variable"
        case .textDoc: return "doc.text"
        case .pdf: return "doc.richtext"
        case .images: return "photo"
        case .titles: return "textformat"
        case .collections: return "tablecells"
        }
    }

    var ocrSourceType: String? {
        switch self {
        case .handwriting: return "handwriting"
        case .textDoc: return "typed"
        case .pdf: return "pdf"
        case .images: return "image"
        case .titles, .collections: return nil
        }
    }
}

/// Complete offline Library View with collapsible Dividers,
/// color-coded Subjects, drag-and-drop organization, global Vision/FTS5 handwriting search, and live thumbnails.
public struct LibraryRootView: View {
    @Binding public var manifest: VeritasLibraryStore.LibraryManifest
    @Binding public var calibrationPreset: InkCalibrationPreset
    public let store: VeritasLibraryStore
    public let ocrIndexer: VisionOCRIndexer
    @ObservedObject public var audioManager: AudioSyncManager
    @ObservedObject public var backupManager: FilesFolderBackupManager
    @Binding public var activeDocument: VeritasDocument?
    @Binding public var pendingSearchJump: (pageIndex: Int, normRect: RectD)?
    @Binding public var globalSearchQuery: String
    @Binding public var globalSearchHits: [HandwritingSearchHit]
    @Binding public var selectedSearchCategories: Set<GlobalSearchCategory>
    @Binding public var sidebarDestination: LibrarySidebarDestination
    @Binding public var filterTab: NotesFilterTab
    @Binding public var sortOption: NotesSortOption

    @State private var lastSelectedSubjectID: UUID?
    @State private var isGridView = true

    @State private var isSelectingNotes = false
    @State private var selectedNoteIDs: Set<UUID> = []
    @State private var filteredNotesMemo = FilteredNotesMemo()

    private final class FilteredNotesMemo {
        var hasValue = false
        var summaries: [NoteCardSummary] = []
        var subjects: [LibrarySubject] = []
        var destination: LibrarySidebarDestination = .home
        var filterTab: NotesFilterTab = .all
        var sortOption: NotesSortOption = .modifiedNewest
        var searchQuery: String = ""
        var searchCategories: Set<GlobalSearchCategory> = []
        var recentMinuteBucket: Int = -1
        var result: [NoteCardSummary] = []
    }

    @State private var showSettingsSheet = false
    @State private var showNewSubjectAlert = false
    @State private var newSubjectName = ""
    @State private var newSubjectColorHex = VeritasThemePalette.subjectColorsHex[0]
    @State private var newSubjectDividerID: UUID?
    @State private var newSubjectParentID: UUID?

    @State private var showNewDividerAlert = false
    @State private var newDividerName = ""

    @State private var renameSubjectID: UUID?
    @State private var renameSubjectDraft = ""
    @State private var colorPickerSubjectID: UUID?
    @State private var collapsedSubjectIDs: Set<UUID> = []
    @State private var showTagManager = false
    @Binding private var pendingTaskJump: TextBlockJump?
    private enum PlanningDestination: String { case tasks, daily, calendar }
    @SceneStorage("veritas.library.planning") private var planningRoute = ""
    @Environment(\.horizontalSizeClass) private var librarySizeClass
    private var planning: PlanningDestination? { PlanningDestination(rawValue: planningRoute) }
    private var showTasks: Bool { planning == .tasks }
    private var showCalendar: Bool { planning == .calendar }

    private func showPlanning(_ destination: PlanningDestination) {
        globalSearchQuery = ""
        globalSearchHits = []
        planningRoute = destination.rawValue
    }

    // A provisional ID is view state only. No file is created by browsing Tasks.
    @State private var provisionalInboxID = UUID()
    private var taskInboxID: UUID { manifest.taskInbox?.owner.id ?? provisionalInboxID }
    @State private var showCollections = false

    @State private var renameTargetID: UUID?
    @State private var renameTitleDraft = ""

    @State private var showUniversalImportPicker = false
    @State private var importErrorAlertMessage: String?
    @State private var importProgressState: (done: Int, total: Int, filename: String)?
    @State private var activeImportTask: Task<Void, Never>?
    @State private var activeImportCancelFlag: VeritasCancellationFlag?
    @State private var selectedTemplatePaperColor: PaperThemeColor = .white
    @State private var coverPickerCard: NoteCardSummary?
    @State private var libraryShareURLs: [URL]?
    @State private var libraryShareTempRoot: URL?
    @State private var isBatchExporting = false
    @State private var batchExportProgress: BatchExportProgress?
    @State private var allTaggedPages: [VeritasLibraryStore.VeritasTaggedPageRef] = []
    @State private var feedDrawTool: VirtualFeedDrawTool = .browse
    @State private var feedHighlighterStrokeIDs: Set<UUID> = []
    @State private var feedUndoStack: [VirtualFeedHighlighterAction] = []
    @State private var feedRedoStack: [VirtualFeedHighlighterAction] = []
    @State private var tagFeedRefreshNonce: Int = 0
    @State private var isGlobalOCRIndexing = false
    @State private var recoveryNoticeMessage: String? = nil
    @AppStorage("com.veritas.pageTagsSectionCollapsed") private var isPageTagsCollapsed = false

    @Environment(\.colorScheme) private var systemColorScheme

    public init(
        manifest: Binding<VeritasLibraryStore.LibraryManifest>,
        calibrationPreset: Binding<InkCalibrationPreset>,
        store: VeritasLibraryStore,
        ocrIndexer: VisionOCRIndexer,
        audioManager: AudioSyncManager,
        backupManager: FilesFolderBackupManager,
        activeDocument: Binding<VeritasDocument?>,
        pendingTaskJump: Binding<TextBlockJump?> = .constant(nil),
        pendingSearchJump: Binding<(pageIndex: Int, normRect: RectD)?>,
        globalSearchQuery: Binding<String>,
        globalSearchHits: Binding<[HandwritingSearchHit]>,
        selectedSearchCategories: Binding<Set<GlobalSearchCategory>>,
        sidebarDestination: Binding<LibrarySidebarDestination>,
        filterTab: Binding<NotesFilterTab>,
        sortOption: Binding<NotesSortOption>
    ) {
        self._manifest = manifest
        self._calibrationPreset = calibrationPreset
        self.store = store
        self.ocrIndexer = ocrIndexer
        self.audioManager = audioManager
        self.backupManager = backupManager
        self._activeDocument = activeDocument
        self._pendingTaskJump = pendingTaskJump
        self._pendingSearchJump = pendingSearchJump
        self._globalSearchQuery = globalSearchQuery
        self._globalSearchHits = globalSearchHits
        self._selectedSearchCategories = selectedSearchCategories
        self._sidebarDestination = sidebarDestination
        self._filterTab = filterTab
        self._sortOption = sortOption
    }

    private var palette: VeritasThemePalette {
        let id = manifest.settings.matchSystemAppearance
            ? (systemColorScheme == .dark ? VeritasThemeID.coreDark : VeritasThemeID.coreLight)
            : manifest.settings.theme
        return VeritasThemePalette.palette(for: id)
    }

    private var activeNotes: [NoteCardSummary] {
        manifest.summaries.filter { $0.deletedAt == nil }
    }

    /// True only when every selected note is a Text Document. Mixed or handwriting-only
    /// selections hide the RTF/Markdown batch formats.
    private var allSelectedNotesAreTextDocuments: Bool {
        guard !selectedNoteIDs.isEmpty else { return false }
        return selectedNoteIDs.allSatisfy { id in
            manifest.summaries.first(where: { $0.id == id })?.isTextDocument ?? false
        }
    }

    private var filteredNotes: [NoteCardSummary] {
        let minuteBucket = (sidebarDestination == .allNotes && filterTab == .recents)
            ? Int(Date().timeIntervalSinceReferenceDate / 60.0)
            : 0
        let memo = filteredNotesMemo
        if memo.hasValue,
           memo.destination == sidebarDestination,
           memo.filterTab == filterTab,
           memo.sortOption == sortOption,
           memo.searchQuery == globalSearchQuery,
           memo.searchCategories == selectedSearchCategories,
           memo.recentMinuteBucket == minuteBucket,
           memo.summaries == manifest.summaries,
           memo.subjects == manifest.subjects {
            return memo.result
        }

        var list = activeNotes

        // 1. Sidebar filter
        switch sidebarDestination {
        case .home:
            break
        case .allNotes:
            switch filterTab {
            case .all: break
            case .recents:
                let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
                list = list.filter { $0.modifiedAt >= weekAgo }
            case .favorites:
                list = list.filter { $0.isFavorite }
            case .unfiled:
                list = list.filter { $0.subjectId == nil }
            }
        case .templates, .tagFeed:
            break
        case .subject(let subjID):
            let visibleSubjectIDs = subjectDescendants(of: subjID).union([subjID])
            list = list.filter { card in
                guard let sid = card.subjectId else { return false }
                return visibleSubjectIDs.contains(sid)
            }
        }

        // 2. Search filter on titles
        let q = globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            if !selectedSearchCategories.contains(.titles) {
                list = []
            } else {
                list = list.filter { $0.title.localizedCaseInsensitiveContains(q) }
            }
        }

        // 3. Sort
        if !list.isEmpty {
            switch sortOption {
            case .modifiedNewest:
                list.sort { $0.modifiedAt > $1.modifiedAt }
            case .createdNewest:
                list.sort { $0.createdAt > $1.createdAt }
            case .titleAscending:
                list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            case .titleDescending:
                list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
            }
        }

        memo.hasValue = true
        memo.summaries = manifest.summaries
        memo.subjects = manifest.subjects
        memo.destination = sidebarDestination
        memo.filterTab = filterTab
        memo.sortOption = sortOption
        memo.searchQuery = globalSearchQuery
        memo.searchCategories = selectedSearchCategories
        memo.recentMinuteBucket = minuteBucket
        memo.result = list
        return list
    }

    private var currentHeaderTitle: String {
        if !globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Search Results"
        }
        switch sidebarDestination {
        case .home: return "Home"
        case .allNotes: return "Notes"
        case .templates: return "Templates"
        case .subject(let id):
            return manifest.subjects.first(where: { $0.id == id })?.name ?? "Subject"
        case .tagFeed(let tag):
            return "Study Feed · \(tag)"
        }
    }

    private var libraryColumns: some View {
        HStack(spacing: 0) {
            if planning == nil || librarySizeClass != .compact {
                sidebarColumn
                    .frame(width: 276)
                    .background(palette.sidebarBackground.ignoresSafeArea())
                Divider().overlay(palette.cardBorder)
            }
            Group {
                if let planning {
                    planningDetail(planning)
                } else {
                    mainContentColumn
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.libraryBackground.ignoresSafeArea())
        }
        .onChange(of: globalSearchQuery) { _, query in
            if !query.isEmpty { planningRoute = "" }
        }
        .onChange(of: sidebarDestination) { _, _ in planningRoute = "" }
    }

    private var librarySheets: some View {
        libraryColumns
        .sheet(isPresented: $showSettingsSheet) {
            SettingsSheetView(
                manifest: $manifest,
                store: store,
                backupManager: backupManager,
                palette: palette,
                ocrIndexer: ocrIndexer,
                onSaveManifest: persistManifest,
                onRestoreCompleted: { count in
                    reloadNotesAfterRestore(reindexAll: count > 0)
                },
                onRecoverDeleted: { ids in
                    let idSet = Set(ids)
                    for i in manifest.summaries.indices where idSet.contains(manifest.summaries[i].id) {
                        manifest.summaries[i].deletedAt = nil
                    }
                    for id in idSet {
                        if var doc = try? store.loadDocument(id: id) {
                            doc.deletedAt = nil
                            try? store.saveDocument(doc)
                            ocrIndexer.indexEntireDocument(doc)
                        }
                        ThumbnailMemoryCache.shared.invalidate(noteID: id)
                    }
                    persistManifest()
                },
                onPermanentDelete: { ids in
                    let idSet = Set(ids)
                    for id in idSet {
                        ocrIndexer.removeNoteIndex(noteID: id)
                    }
                    manifest.summaries.removeAll { idSet.contains($0.id) }
                    persistManifest()
                }
            )
            .frame(minWidth: 700, minHeight: 520)
        }
        .onReceive(TextTaskAlerts.shared.$tapped) { id in
            if id != nil { showPlanning(.tasks) }
        }
        .sheet(isPresented: $showCollections) {
            CollectionLibraryView(store: store.collections, palette: palette) {
                backupManager.scheduleAutoSync(store: store)
            }
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showTagManager) {
            LibraryTagManagerView(
                store: store,
                palette: palette,
                onChanged: {
                    refreshTaggedPages()
                }
            )
            .frame(minWidth: 460, minHeight: 540)
        }
        .sheet(isPresented: Binding(
            get: { colorPickerSubjectID != nil },
            set: { if !$0 { colorPickerSubjectID = nil } }
        )) {
            if let sid = colorPickerSubjectID,
               let sIdx = manifest.subjects.firstIndex(where: { $0.id == sid }) {
                let currentHex = manifest.subjects[sIdx].colorHex
                let subjectName = manifest.subjects[sIdx].name
                NavigationStack {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .font(.title2)
                                .foregroundStyle(Color(hex: currentHex))
                            Text(subjectName)
                                .font(.headline)
                                .foregroundStyle(palette.primaryText)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 5), spacing: 18) {
                            ForEach(VeritasThemePalette.subjectColorsHex, id: \.self) { hex in
                                let isSelected = currentHex.caseInsensitiveCompare(hex) == .orderedSame
                                Button {
                                    if let i = manifest.subjects.firstIndex(where: { $0.id == sid }) {
                                        manifest.subjects[i].colorHex = hex
                                        persistManifest()
                                    }
                                    colorPickerSubjectID = nil
                                } label: {
                                    Circle()
                                        .fill(Color(hex: hex))
                                        .frame(width: 44, height: 44)
                                        .overlay(
                                            Circle()
                                                .stroke(isSelected ? palette.primaryText : Color.black.opacity(0.12), lineWidth: isSelected ? 3 : 1)
                                        )
                                        .overlay(
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 16, weight: .bold))
                                                .foregroundStyle(.white)
                                                .opacity(isSelected ? 1 : 0)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer()
                    }
                    .padding(24)
                    .background(palette.cardBackground)
                    .navigationTitle("Subject Color")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { colorPickerSubjectID = nil }
                        }
                    }
                }
                .presentationDetents([.height(280)])
            }
        }
        .sheet(isPresented: $showUniversalImportPicker) {
            UniversalFileImportPicker { urls in
                importExternalURLs(urls)
            }
        }
        .sheet(item: $coverPickerCard) { card in
            NoteCoverPickerSheet(
                noteTitle: card.title,
                notebookID: card.id,
                currentCover: card.coverSpec,
                assetDirectory: store.assetDirectory(for: card.id),
                palette: palette
            ) { newSpec, customImageData in
                applyNoteCover(noteID: card.id, spec: newSpec, customImageData: customImageData)
            }
        }
        .sheet(isPresented: Binding(
            get: { libraryShareURLs != nil },
            set: { presented in
                if !presented {
                    deleteLibraryShareTempFiles()
                    libraryShareURLs = nil
                }
            }
        )) {
            if let urls = libraryShareURLs {
                LibraryActivityShareSheet(activityItems: urls)
            }
        }
    }

    private var libraryAlerts: some View {
        librarySheets
        .alert("New Subject", isPresented: $showNewSubjectAlert) {
            TextField("Subject Name", text: $newSubjectName)
            Button("Cancel", role: .cancel) {
                newSubjectName = ""
                newSubjectDividerID = nil
                newSubjectParentID = nil
            }
            Button("Create") {
                createSubject()
            }
        } message: {
            Text(newSubjectParentID == nil
                 ? "Create a color-coded subject folder to organize notes offline."
                 : "Create a nested subfolder inside the selected subject.")
        }
        .alert("New Divider", isPresented: $showNewDividerAlert) {
            TextField("Divider Name", text: $newDividerName)
            Button("Cancel", role: .cancel) { newDividerName = "" }
            Button("Create") {
                createDivider()
            }
        } message: {
            Text("Group subjects inside a collapsible sidebar divider.")
        }
        .alert("Rename Folder", isPresented: Binding(
            get: { renameSubjectID != nil },
            set: { if !$0 { renameSubjectID = nil } }
        )) {
            TextField("Folder Name", text: $renameSubjectDraft)
            Button("Cancel", role: .cancel) { renameSubjectID = nil }
            Button("Save") {
                applySubjectRename()
            }
        } message: {
            Text("Rename this folder. Nested subfolders and notes stay in place.")
        }
        .alert("Rename Note", isPresented: Binding(
            get: { renameTargetID != nil },
            set: { if !$0 { renameTargetID = nil } }
        )) {
            TextField("Title", text: $renameTitleDraft)
            Button("Cancel", role: .cancel) { renameTargetID = nil }
            Button("Save") {
                applyRename()
            }
        }
        .alert("Import Notice", isPresented: Binding(
            get: { importErrorAlertMessage != nil },
            set: { if !$0 { importErrorAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { importErrorAlertMessage = nil }
        } message: {
            Text(importErrorAlertMessage ?? "")
        }
        .alert("Library & Backup Notice", isPresented: Binding(
            get: { recoveryNoticeMessage != nil },
            set: { if !$0 { dismissRecoveryNotice() } }
        )) {
            Button("OK", role: .cancel) { dismissRecoveryNotice() }
        } message: {
            Text(recoveryNoticeMessage ?? "")
        }
    }

    private var libraryOverlays: some View {
        libraryAlerts
        .overlay {
            if let prog = importProgressState {
                ZStack {
                    Color.black.opacity(0.32).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Text("Uploading Files...")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                        ProgressView(value: Double(prog.done), total: Double(max(prog.total, 1)))
                            .progressViewStyle(.linear)
                            .tint(palette.accentBlue)
                            .frame(width: 240)
                        Text(prog.filename)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 240)
                        Text("\(min(prog.done + 1, max(prog.total, 1))) of \(max(prog.total, 1))")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                        Button("Cancel", role: .cancel) {
                            activeImportCancelFlag?.cancel()
                            activeImportTask?.cancel()
                            importProgressState = nil
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(palette.cardBorder, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if isBatchExporting, let progress = batchExportProgress {
                HStack(spacing: 10) {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        .frame(width: 120)
                    Text(progress.total > 0 ? "Exporting \(progress.done) of \(progress.total)…" : "Exporting…")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(palette.cardBackground, in: Capsule())
                .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                .padding(.bottom, 24)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
    }

    public var body: some View {
        libraryOverlays
        .onAppear {
            VeritasTelemetry.shared.markLaunchInteractive()
            triggerGlobalSearchNow()
            backfillMissingTextDocFlagsIfNeeded()
            refreshTaggedPages()
            refreshRecoveryNotices()
        }
        .onChange(of: backupManager.conflictNoticeMessage) { _, _ in
            refreshRecoveryNotices()
        }
        .task {
            // Background backfill of missing disk thumbnails. This task is cancelled
            // automatically when the library disappears (i.e. a note editor opens), so
            // it never competes with active canvas rendering.
            await backfillLibraryThumbnails()
        }
        .onChange(of: manifest.summaries.count) { _, _ in
            refreshTaggedPages()
        }
        .onReceive(NotificationCenter.default.publisher(for: .veritasPageTagsDidChange)) { _ in
            refreshTaggedPages()
        }
        .task(id: globalSearchTaskID) {
            let trimmed = globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                globalSearchHits = []
                return
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await runGlobalSearchAsync(trimmedQuery: trimmed)
        }
    }

    private var globalSearchTaskID: String {
        let categories = selectedSearchCategories.map(\.rawValue).sorted().joined(separator: ",")
        return "\(globalSearchQuery)|\(categories)"
    }

    private func backfillLibraryThumbnails() async {
        let summaries: [NoteCardSummary] = manifest.summaries.filter { $0.deletedAt == nil }
        await VeritasLibraryThumbnailRenderer.backfill(
            summaries: summaries,
            store: store,
            contentMatchesTheme: manifest.settings.contentMatchesTheme
        )
    }

    private func planningDetail(_ destination: PlanningDestination) -> some View {
        NavigationStack {
            Group {
                switch destination {
                case .calendar:
                    calendarSheetContent
                case .daily:
                    DocsDailyNotesDestination(
                        store: store, summaries: manifest.summaries, subject: nil,
                        paper: palette.isDark ? .dark : .white, narrow: manifest.settings.narrowMargins,
                        current: nil, canCreate: true, embedded: true
                    ) { note, creating in
                        guard planning == .daily, activeDocument == nil else { throw TextBlockError.stale }
                        try openDailyNote(note, creating: creating)
                    }
                case .tasks:
                    TextTaskList(store: store, summaries: manifest.summaries, inboxID: taskInboxID,
                                 embedded: true, edit: editTaskSources) { note, jump in
                        guard showTasks, activeDocument == nil else { return }
                        pendingSearchJump = nil
                        pendingTaskJump = jump
                        activeDocument = note
                    }
                }
            }
            .toolbar {
                if librarySizeClass == .compact {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Library", systemImage: "chevron.left") { planningRoute = "" }
                    }
                }
            }
        }
        .id(destination)
        .tint(palette.accentBlue)
    }

    private var calendarSheetContent: some View {
        DocsCalendarView(
            store: store,
            summaries: manifest.summaries,
            subject: nil,
            paper: palette.isDark ? .dark : .white,
            narrow: manifest.settings.narrowMargins,
            openDaily: { note, creating in
                guard showCalendar, activeDocument == nil else { throw TextBlockError.stale }
                try openDailyNote(note, creating: creating)
            },
            openTaskSource: { note, jump in
                guard showCalendar, activeDocument == nil else { return }
                pendingSearchJump = nil
                pendingTaskJump = TextBlockJump(address: jump)
                activeDocument = note
            },
            editOwners: editCalendarSources, inboxID: taskInboxID, embedded: true
        )
        .tint(palette.accentBlue)
    }

    private var sidebarQuickActionsMenu: some View {
        Menu {
            Button("Today's Daily Note", systemImage: "sun.max") {
                let today = TextNoteDay(Date())
                if let existing = DailyNoteIndex(manifest.summaries).entries[today]?.first,
                   let doc = try? store.loadDocument(id: existing.id) {
                    try? openDailyNote(doc, creating: false)
                } else {
                    showPlanning(.daily)
                }
            }
            Button("New Doc", systemImage: "doc.badge.plus") {
                createAndOpenNote(title: "Untitled Note", layout: .textDocument, size: .letter, pattern: .blank)
            }
            Button("New Task", systemImage: "plus.circle") {
                showPlanning(.calendar)
            }
            Button("Search Notes", systemImage: "magnifyingglass") {
                planningRoute = ""
                sidebarDestination = .allNotes
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bolt.circle")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 22)
                Text("Quick Actions")
                    .font(.system(size: 14, weight: .medium))
                Spacer()
            }
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Left Sidebar Hierarchy

    private var sidebarColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top bar: Title + Settings Gear
            HStack {
                Text("Veritas")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Button {
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 34, height: 34)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)

            // Persistent Top Search Pill
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.secondaryText)
                TextField("Search notes, handwriting & Collections", text: $globalSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.primaryText)
                if !globalSearchQuery.isEmpty {
                    Button {
                        globalSearchQuery = ""
                        globalSearchHits = []
                        selectedSearchCategories = Set(GlobalSearchCategory.allCases)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                Menu {
                    Button {
                        selectedSearchCategories = Set(GlobalSearchCategory.allCases)
                    } label: {
                        Label(
                            "All Sources",
                            systemImage: selectedSearchCategories.count == GlobalSearchCategory.allCases.count ? "checkmark" : "line.3.horizontal.decrease"
                        )
                    }
                    Divider()
                    ForEach(GlobalSearchCategory.allCases) { cat in
                        let isOn = selectedSearchCategories.contains(cat)
                        Button {
                            toggleSearchCategory(cat)
                        } label: {
                            Label(cat.rawValue, systemImage: isOn ? "checkmark.circle.fill" : cat.systemImage)
                        }
                    }
                } label: {
                    let isFiltered = selectedSearchCategories.count < GlobalSearchCategory.allCases.count
                    Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isFiltered ? palette.accentBlue : palette.secondaryText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.cardBackground.opacity(palette.isDark ? 0.85 : 1.0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
            .padding(.horizontal, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    sidebarNavRow(title: "Home", icon: "house", count: nil, dest: .home)
                    sidebarNavRow(title: "Notes", icon: "doc.text", count: activeNotes.count, dest: .allNotes)
                    sidebarButton(title: DocsStrings.label("Calendar"), icon: "calendar.day.timeline.left", selected: planning == .calendar) { showPlanning(.calendar) }
                    sidebarButton(title: DocsStrings.label("Daily Notes"), icon: "calendar", selected: planning == .daily) { showPlanning(.daily) }
                    sidebarButton(title: DocsStrings.label("Tasks"), icon: "checklist", selected: planning == .tasks) { showPlanning(.tasks) }
                    // A01-A04 compact quick actions (no permanent 4-button clutter strip).
                    sidebarQuickActionsMenu
                    sidebarButton(title: DocsStrings.label("Collections"), icon: "tablecells") { showCollections = true }
                    sidebarNavRow(title: DocsStrings.label("Templates"), icon: "square.grid.2x2", count: nil, dest: .templates)

                    // Page Tags & Virtual Study Feeds
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isPageTagsCollapsed.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isPageTagsCollapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.secondaryText)
                                Text("Page Tags")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(palette.secondaryText)
                                    .textCase(.uppercase)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Text("\(tagCountsSummary.count)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                        Button {
                            showTagManager = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help("Manage Tags: Rename, Merge or Bulk-Delete")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 2)

                    if !isPageTagsCollapsed {
                        if tagCountsSummary.isEmpty {
                            Text("No tags yet")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 4)
                        } else {
                            ForEach(tagCountsSummary, id: \.tag) { item in
                                sidebarNavRow(
                                    title: item.tag,
                                    icon: "number",
                                    count: item.count,
                                    dest: .tagFeed(item.tag)
                                )
                            }
                        }
                    }

                    Button {
                        showTagManager = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "tag.circle")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(palette.accentBlue)
                                .frame(width: 22)
                            Text("Manage Tags")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                        .padding(.horizontal, 10)
                    }
                    .buttonStyle(.plain)

                    // Folders header + Create Subject / Divider menu
                    HStack {
                        Text("Folders")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                            .textCase(.uppercase)
                        Spacer()
                        Menu {
                            Button {
                                newSubjectDividerID = nil
                                newSubjectParentID = nil
                                newSubjectColorHex = VeritasThemePalette.subjectColorsHex.randomElement() ?? "#D33157"
                                showNewSubjectAlert = true
                            } label: {
                                Label("New Subject", systemImage: "folder.badge.plus")
                            }
                            Button {
                                showNewDividerAlert = true
                            } label: {
                                Label("New Divider", systemImage: "rectangle.stack.badge.plus")
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 26, height: 26)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { droppedIDs, _ in
                        guard let raw = droppedIDs.first, raw.hasPrefix("subject:"),
                              let sid = UUID(uuidString: String(raw.dropFirst("subject:".count))) else { return false }
                        moveSubject(id: sid, toDivider: nil)
                        return true
                    }

                    // Unassigned Top-level Subjects (recursive, collapsible nested folders)
                    subjectTreeRows(parentID: nil, dividerID: nil, depth: 0)

                    // Collapsible Dividers with nested Subjects
                    ForEach($manifest.dividers) { $divider in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        divider.isCollapsed.toggle()
                                        persistManifest()
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: divider.isCollapsed ? "chevron.right" : "chevron.down")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(palette.secondaryText)
                                        Text(divider.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(palette.primaryText)
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button {
                                    newSubjectDividerID = divider.id
                                    newSubjectParentID = nil
                                    newSubjectColorHex = VeritasThemePalette.subjectColorsHex.randomElement() ?? "#006FFF"
                                    showNewSubjectAlert = true
                                } label: {
                                    Image(systemName: "plus.circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(palette.secondaryText)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .dropDestination(for: String.self) { droppedIDs, _ in
                                guard let raw = droppedIDs.first, raw.hasPrefix("subject:"),
                                      let sid = UUID(uuidString: String(raw.dropFirst("subject:".count))) else { return false }
                                moveSubject(id: sid, toDivider: divider.id)
                                return true
                            }
                            .contextMenu {
                                Button("Delete Divider", role: .destructive) {
                                    deleteDivider(id: divider.id)
                                }
                            }

                            if !divider.isCollapsed {
                                subjectTreeRows(parentID: nil, dividerID: divider.id, depth: 1)
                            }
                        }
                    }
                }
                .padding(.bottom, 20)
            }
        }
    }

    private func sidebarNavRow(title: String, icon: String, count: Int?, dest: LibrarySidebarDestination) -> some View {
        let selected = planning == nil && (sidebarDestination == dest) && globalSearchQuery.isEmpty
        return sidebarButton(title: title, icon: icon, count: count, selected: selected) {
            globalSearchQuery = ""
            globalSearchHits = []
            planningRoute = ""
            sidebarDestination = dest
        }
    }

    private func sidebarButton(title: String, icon: String, count: Int? = nil,
                               selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? palette.accentBlue : palette.secondaryText)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15, weight: selected ? .semibold : .medium))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                if let count {
                    Text("\(count)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? palette.sidebarSelectedRow : Color.clear)
            )
            .contentShape(Rectangle())
            .padding(.horizontal, 10)
        }
        .buttonStyle(.plain)
    }

    /// Recursively renders a subject folder and its nested subfolders. Returns `AnyView` so the
    /// transparent recursion terminates the opaque return type.
    private func subjectTreeRows(parentID: UUID?, dividerID: UUID?, depth: Int) -> AnyView {
        let validIDs = Set(manifest.subjects.map(\.id))
        let children = manifest.subjects
            .filter { subject in
                if parentID == nil {
                    guard subject.dividerId == dividerID else { return false }
                    // Roots are folders with no parent, or folders pointing at a missing parent
                    // (imported/legacy data) so nothing can silently disappear from the sidebar.
                    return subject.parentSubjectId == nil || !validIDs.contains(subject.parentSubjectId!)
                }
                return subject.parentSubjectId == parentID
            }
            .sorted { $0.sortOrder < $1.sortOrder }
        return AnyView(
            ForEach(children) { subject in
                VStack(alignment: .leading, spacing: 2) {
                    subjectSidebarRow(
                        subject,
                        depth: depth,
                        hasChildren: manifest.subjects.contains { $0.parentSubjectId == subject.id },
                        dividerID: dividerID
                    )
                    if !collapsedSubjectIDs.contains(subject.id) {
                        subjectTreeRows(parentID: subject.id, dividerID: dividerID, depth: depth + 1)
                    }
                }
            }
        )
    }

    private func subjectSidebarRow(
        _ subject: LibrarySubject,
        depth: Int = 0,
        hasChildren: Bool = false,
        dividerID: UUID? = nil
    ) -> some View {
        let selected = planning == nil && (sidebarDestination == .subject(subject.id)) && globalSearchQuery.isEmpty
        let visibleSubjectIDs = subjectDescendants(of: subject.id).union([subject.id])
        let noteCount = activeNotes.filter { card in
            guard let sid = card.subjectId else { return false }
            return visibleSubjectIDs.contains(sid)
        }.count
        let subjectColor = Color(hex: subject.colorHex)
        let rowFill: Color = {
            guard selected else { return .clear }
            return manifest.settings.colorfulFolders ? subjectColor.opacity(palette.isDark ? 0.34 : 0.16) : palette.sidebarSelectedRow
        }()
        let isCollapsed = collapsedSubjectIDs.contains(subject.id)

        return HStack(spacing: 0) {
            // Expand/collapse disclosure control for nested subfolders.
            if hasChildren {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isCollapsed {
                            collapsedSubjectIDs.remove(subject.id)
                        } else {
                            collapsedSubjectIDs.insert(subject.id)
                        }
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 18, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 18, height: 30)
            }

            Button {
                globalSearchQuery = ""
                globalSearchHits = []
                lastSelectedSubjectID = subject.id
                planningRoute = ""
                sidebarDestination = .subject(subject.id)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: hasChildren ? "folder.fill" : "folder")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(subjectColor)
                    Text(subject.name)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                    Text("\(noteCount)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(rowFill)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(depth) * 14)
        .padding(.horizontal, 10)
        .draggable("subject:\(subject.id.uuidString)")
        .dropDestination(for: String.self) { droppedIDs, _ in
            guard let idString = droppedIDs.first else { return false }
            if idString.hasPrefix("subject:") {
                let rawUUID = String(idString.dropFirst("subject:".count))
                guard let droppedSubjectID = UUID(uuidString: rawUUID) else { return false }
                moveSubject(id: droppedSubjectID, toParent: subject.id)
                return true
            }
            guard let noteUUID = UUID(uuidString: idString) else { return false }
            assignNote(noteID: noteUUID, toSubject: subject.id)
            return true
        }
        .contextMenu {
            Button {
                renameSubjectID = subject.id
                renameSubjectDraft = subject.name
            } label: {
                Label("Rename Folder", systemImage: "pencil")
            }
            Button {
                newSubjectDividerID = dividerID
                newSubjectParentID = subject.id
                newSubjectColorHex = VeritasThemePalette.subjectColorsHex.randomElement() ?? "#006FFF"
                showNewSubjectAlert = true
            } label: {
                Label("New Subfolder", systemImage: "folder.badge.plus")
            }
            Button {
                colorPickerSubjectID = subject.id
            } label: {
                Label("Subject Color", systemImage: "paintpalette")
            }
            Menu("Move Under") {
                Button("Top Level") { moveSubject(id: subject.id, toParent: nil) }
                ForEach(movableParentCandidates(for: subject.id)) { candidate in
                    Button(candidate.name) { moveSubject(id: subject.id, toParent: candidate.id) }
                }
            }
            Button("Delete Subject", role: .destructive) {
                deleteSubject(id: subject.id)
            }
        }
    }

    /// Every subject nested (directly or transitively) beneath `rootID`.
    private func subjectDescendants(of rootID: UUID) -> Set<UUID> {
        var result: Set<UUID> = []
        var frontier: [UUID] = [rootID]
        while let current = frontier.popLast() {
            for child in manifest.subjects where child.parentSubjectId == current {
                if result.insert(child.id).inserted {
                    frontier.append(child.id)
                }
            }
        }
        return result
    }

    /// Candidate parent folders a subject may be moved under without creating a cycle.
    private func movableParentCandidates(for subjectID: UUID) -> [LibrarySubject] {
        let blocked = subjectDescendants(of: subjectID).union([subjectID])
        return manifest.subjects
            .filter { !blocked.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }


    // MARK: - Main Workspace Area

    private var mainContentColumn: some View {
        VStack(spacing: 0) {
            mainHeaderToolbar
            Divider().overlay(palette.cardBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        globalSearchResultsSection
                    } else {
                        switch sidebarDestination {
                        case .home:
                            homeDashboardSection
                        case .templates:
                            templatesGallerySection
                        case .allNotes, .subject:
                            notesCollectionSection
                        case .tagFeed(let activeTag):
                            tagStudyFeedSection(for: activeTag)
                        }
                    }
                }
                .padding(24)
            }
        }
    }

    private var mainHeaderToolbar: some View {
        HStack(spacing: 12) {
            if isSelectingNotes {
                let visibleList = sidebarDestination == .home
                    ? Array(Set(activeNotes.filter { $0.isFavorite }.map(\.id)).union(filteredNotes.prefix(12).map(\.id)))
                    : filteredNotes.map(\.id)
                let visibleIDs = Set(visibleList)
                let allSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: selectedNoteIDs)

                HStack(spacing: 10) {
                    Text(selectedNoteIDs.isEmpty ? "Select Notes" : "\(selectedNoteIDs.count) Selected")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)

                    Button {
                        if allSelected {
                            selectedNoteIDs.subtract(visibleIDs)
                        } else {
                            selectedNoteIDs.formUnion(visibleIDs)
                        }
                    } label: {
                        Text(allSelected ? "Deselect All" : "Select All")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.accentBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.accentBlue.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }

                Spacer(minLength: 8)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if !selectedNoteIDs.isEmpty {
                            let allSelectedFavorited = !selectedNoteIDs.isEmpty && selectedNoteIDs.allSatisfy { sid in
                                manifest.summaries.first(where: { $0.id == sid })?.isFavorite == true
                            }
                            Button {
                                batchSetFavorite(!allSelectedFavorited)
                            } label: {
                                Label(allSelectedFavorited ? "Unfavorite" : "Favorite", systemImage: allSelectedFavorited ? "star.slash" : "star.fill")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            Menu {
                                Button("Unfiled") { batchAssignSubject(nil) }
                                ForEach(manifest.subjects) { subj in
                                    Button(subj.name) { batchAssignSubject(subj.id) }
                                }
                            } label: {
                                Label("Move", systemImage: "folder")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            Button {
                                for id in selectedNoteIDs { duplicateNote(id: id) }
                                selectedNoteIDs.removeAll()
                                isSelectingNotes = false
                            } label: {
                                Label("Duplicate", systemImage: "doc.on.doc")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            Menu {
                                Button {
                                    batchExportSelectedNotes(format: .pdf)
                                } label: {
                                    Label("PDF (.pdf)", systemImage: "doc.richtext")
                                }
                                Button {
                                    batchExportSelectedNotes(format: .veritas)
                                } label: {
                                    Label("Veritas Archive (.veritas)", systemImage: "doc.zipper")
                                }
                                Button {
                                    batchExportSelectedNotes(format: .png)
                                } label: {
                                    Label("Images (.png)", systemImage: "photo.on.rectangle")
                                }
                                // Text formats only when every selected note is a text document.
                                if allSelectedNotesAreTextDocuments {
                                    Divider()
                                    Button {
                                        batchExportSelectedNotes(format: .rtf)
                                    } label: {
                                        Label("Document (.rtf)", systemImage: "doc.text")
                                    }
                                    Button {
                                        batchExportSelectedNotes(format: .markdown)
                                    } label: {
                                        Label("Markdown (.md)", systemImage: "doc.plaintext")
                                    }
                                }
                            } label: {
                                Label("Export", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(isBatchExporting)

                            Button(role: .destructive) {
                                batchMoveToTrash()
                            } label: {
                                Label("Trash (\(selectedNoteIDs.count))", systemImage: "trash")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.red, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            isSelectingNotes = false
                            selectedNoteIDs.removeAll()
                        } label: {
                            Text("Done")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(palette.accentBlue, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .fixedSize()
                }
            } else {
                Text(currentHeaderTitle)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                if sidebarDestination == .allNotes && globalSearchQuery.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(NotesFilterTab.allCases, id: \.self) { tab in
                            Button {
                                filterTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 13, weight: filterTab == tab ? .semibold : .medium))
                                    .foregroundStyle(filterTab == tab ? palette.primaryText : palette.secondaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule()
                                            .fill(filterTab == tab ? palette.cardBackground : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(palette.sidebarBackground.opacity(0.65), in: Capsule())
                }

                Spacer(minLength: 8)

                if case .tagFeed = sidebarDestination, globalSearchQuery.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(VirtualFeedDrawTool.allCases, id: \.self) { tool in
                            let selected = (feedDrawTool == tool)
                            Button {
                                feedDrawTool = tool
                            } label: {
                                Label(tool.label, systemImage: tool.icon)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .white : palette.primaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selected ? palette.accentBlue : Color.clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Divider().frame(height: 18)
                        Button {
                            performFeedUndo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(feedUndoStack.isEmpty ? palette.secondaryText.opacity(0.45) : palette.primaryText)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .disabled(feedUndoStack.isEmpty)
                        .accessibilityLabel("Undo highlight")
                        Button {
                            performFeedRedo()
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(feedRedoStack.isEmpty ? palette.secondaryText.opacity(0.45) : palette.primaryText)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .disabled(feedRedoStack.isEmpty)
                        .accessibilityLabel("Redo highlight")
                    }
                    .padding(3)
                    .background(palette.sidebarBackground.opacity(0.75), in: Capsule())
                    .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                } else {
                Button {
                    isGridView.toggle()
                } label: {
                    Image(systemName: isGridView ? "list.bullet" : "square.grid.2x2")
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 32, height: 32)
                }

                Menu {
                    ForEach(NotesSortOption.allCases, id: \.self) { opt in
                        Button {
                            sortOption = opt
                        } label: {
                            if sortOption == opt {
                                Label(opt.rawValue, systemImage: "checkmark")
                            } else {
                                Text(opt.rawValue)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Sort By")
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize()
                }

                Button {
                    selectedNoteIDs.removeAll()
                    isSelectingNotes = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Select Notes")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(palette.accentBlue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(palette.accentBlue.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.accentBlue.opacity(0.45), lineWidth: 1)
                    )
                    .fixedSize()
                }
                .buttonStyle(.plain)
                }

                // Blue "+ New" menu matching IMG_0239 / IMG_0242
                Menu {
                    Button {
                        let s = manifest.settings
                        let pattern = (s.rememberLastPaperForTheme ? s.lastUsedPaperPattern : nil) ?? s.defaultPaperPattern
                        let color = (s.rememberLastPaperForTheme ? s.lastUsedPaperColor : nil) ?? s.defaultPaperColor
                        createAndOpenNote(
                            title: "Note",
                            layout: s.defaultLayoutMode,
                            pattern: pattern,
                            paperColorOverride: color
                        )
                    } label: {
                        Label("New Note", systemImage: "square.and.pencil")
                    }
                    Button {
                        createAndOpenNote(title: "Untitled Note", layout: .textDocument, size: .letter, pattern: .blank)
                    } label: {
                        Label("Text Document", systemImage: "doc.text")
                    }
                    Button {
                        createAndOpenNote(title: "Whiteboard", layout: .whiteboard, size: .whiteboard, pattern: .dotsMedium)
                    } label: {
                        Label("Whiteboard", systemImage: "scribble.variable")
                    }
                    Button {
                        createAndOpenNote(title: "Lecture Note", layout: .seamless, pattern: .linesCollege, startAudioRecording: true)
                    } label: {
                        Label("Record a Lecture", systemImage: "mic.fill")
                    }
                    Divider()
                    Button {
                        showUniversalImportPicker = true
                    } label: {
                        Label("Import Files (PDF, Office, eBooks, Text)", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        sidebarDestination = .templates
                    } label: {
                        Label("Templates", systemImage: "doc.richtext")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                        Text("New")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(palette.accentBlue, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    // MARK: - Home Dashboard (IMG_0239 Quick-Action Cards, Favorites & Recent Notes)

    private var homeDashboardSection: some View {
        let favoriteNotes = activeNotes
            .filter { $0.isFavorite }
            .sorted { $0.modifiedAt > $1.modifiedAt }
        let recentNotes = Array(filteredNotes.prefix(12))

        return VStack(alignment: .leading, spacing: 24) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185, maximum: 240), spacing: 14)], spacing: 14) {
                quickActionCard(
                    title: "Create a whiteboard",
                    subtitle: "Infinite dot canvas",
                    icon: "scribble.variable",
                    tint: .blue
                ) {
                    createAndOpenNote(title: "Whiteboard", layout: .whiteboard, size: .whiteboard, pattern: .dotsMedium)
                }

                quickActionCard(
                    title: "Record a lecture",
                    subtitle: "Audio synced to ink",
                    icon: "mic.fill",
                    tint: .red
                ) {
                    createAndOpenNote(title: "Lecture Note", layout: .seamless, pattern: .linesCollege, startAudioRecording: true)
                }

                quickActionCard(
                    title: "Import a file",
                    subtitle: ".veritas or .pdf",
                    icon: "square.and.arrow.down.fill",
                    tint: .green
                ) {
                    showUniversalImportPicker = true
                }

                quickActionCard(
                    title: "Find a template",
                    subtitle: "Dots, Grids, Cornell",
                    icon: "doc.richtext.fill",
                    tint: .orange
                ) {
                    sidebarDestination = .templates
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.yellow)
                    Text("Favorites")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    if !favoriteNotes.isEmpty {
                        Text("\(favoriteNotes.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.sidebarBackground.opacity(0.8), in: Capsule())
                    }
                    Spacer()
                }

                if favoriteNotes.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "star")
                            .foregroundStyle(palette.secondaryText)
                        Text("Long-press any note or use Select Notes to star your favorites.")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(palette.cardBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
                } else if isGridView {
                    notesGrid(notes: Array(favoriteNotes.prefix(8)))
                } else {
                    notesList(notes: Array(favoriteNotes.prefix(8)))
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Recent notes")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)

                if isGridView {
                    notesGrid(notes: recentNotes)
                } else {
                    notesList(notes: recentNotes)
                }
            }
        }
    }

    private func quickActionCard(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Templates Gallery (Procedural Live Paper Pattern Previews)

    private var templatesGallerySection: some View {
        let presets: [(String, PaperTemplatePattern, PaperSizePreset, CanvasLayoutMode)] = [
            ("Infinite Whiteboard (Dots)", .dotsMedium, .whiteboard, .whiteboard),
            ("Medium Dots (Letter)", .dotsMedium, .letter, .seamless),
            ("Small Dots (Letter)", .dotsSmall, .letter, .seamless),
            ("College Ruled", .linesCollege, .letter, .seamless),
            ("Narrow Ruled", .linesNarrow, .letter, .seamless),
            ("Wide Ruled", .linesWide, .letter, .seamless),
            ("Engineering Grid", .gridEngineering, .letter, .seamless),
            ("Small Grid (A4)", .gridSmall, .a4, .seamless),
            ("Cornell Study Notes", .cornell, .letter, .seamless),
            ("Isometric", .isometric, .letter, .seamless),
            ("Music Staff", .music, .letter, .seamless),
            ("Checklist", .checklist, .letter, .seamless),
            ("Penmanship", .penmanship, .letter, .seamless),
            ("Day Planner", .dayPlanner, .letter, .seamless),
            ("Week Planner", .weekPlanner, .letter, .seamless),
            ("Storyboard (16:9)", .storyboard, .widescreen, .seamless),
            ("Blank Clean Paper", .blank, .letter, .seamless)
        ]

        let paperIsDark = selectedTemplatePaperColor.isDarkPaper
        let paperBg = Color(rgba: selectedTemplatePaperColor.lightColor)

        return VStack(alignment: .leading, spacing: 16) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Text("Paper Tone")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    ForEach(PaperThemeColor.allCases, id: \.self) { tone in
                        let isSelected = (selectedTemplatePaperColor == tone)
                        Button {
                            selectedTemplatePaperColor = tone
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(rgba: tone.lightColor))
                                    .frame(width: 18, height: 18)
                                    .overlay(Circle().stroke(palette.cardBorder, lineWidth: 1))
                                Text(tone.displayName)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.primaryText)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(isSelected ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                            .overlay(Capsule().stroke(isSelected ? palette.accentBlue : palette.cardBorder, lineWidth: isSelected ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16)], spacing: 16) {
                ForEach(presets, id: \.0) { preset in
                    Button {
                        createAndOpenNote(
                            title: preset.0,
                            layout: preset.3,
                            size: preset.2,
                            pattern: preset.1,
                            paperColorOverride: selectedTemplatePaperColor
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            ZStack(alignment: .topTrailing) {
                                Canvas { ctx, size in
                                    let r = CGRect(origin: .zero, size: size)
                                    ctx.fill(Path(r), with: .color(paperBg))
                                    PaperCanvasUnderlayView.drawThumbnailPattern(
                                        in: &ctx,
                                        rect: r,
                                        pattern: preset.1,
                                        isDark: paperIsDark
                                    )
                                }
                                .frame(height: 118)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))

                                if preset.3 == .whiteboard {
                                    Text("Infinite")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(palette.accentBlue.opacity(0.9), in: Capsule())
                                        .padding(6)
                                }
                            }

                            Text(preset.0)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Notes Collection (Grid or List)

    @ViewBuilder
    private var notesCollectionSection: some View {
        if filteredNotes.isEmpty {
            ContentUnavailableView(
                "No Notes Yet",
                systemImage: "doc.text",
                description: Text("Tap + New above to create a note, whiteboard, or import a .veritas / .pdf file.")
            )
            .padding(.top, 48)
        } else if isGridView {
            notesGrid(notes: filteredNotes)
        } else {
            notesList(notes: filteredNotes)
        }
    }

    private func notesGrid(notes: [NoteCardSummary]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 230), spacing: 18)], spacing: 18) {
            ForEach(notes) { card in
                noteCardView(card)
            }
        }
    }

    private func notesList(notes: [NoteCardSummary]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(notes) { card in
                let isSelected = selectedNoteIDs.contains(card.id)
                HStack(spacing: 14) {
                    if isSelectingNotes {
                        selectionIndicator(for: card.id)
                    }
                    Color(rgba: card.paperColor.lightColor)
                        .frame(width: 44, height: 56)
                        .overlay(
                            CachedNoteThumbnailView(
                                card: card,
                                store: store,
                                contentMatchesTheme: manifest.settings.contentMatchesTheme
                            )
                            .frame(width: 44, height: 56)
                            .clipped()
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        HStack(spacing: 6) {
                            if let subj = subjectInfo(for: card.subjectId) {
                                HStack(spacing: 4) {
                                    Circle().fill(Color(hex: subj.colorHex)).frame(width: 6, height: 6)
                                    Text(subj.name).font(.caption2.weight(.medium))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(hex: subj.colorHex).opacity(0.14), in: Capsule())
                            }
                            Text("\(card.pageCount)p • \(card.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    Spacer()
                    if card.isFavorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                            .font(.caption)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? palette.accentBlue.opacity(0.08) : palette.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? palette.accentBlue : palette.cardBorder, lineWidth: isSelected ? 2 : 1)
                )
                .contentShape(Rectangle())
                .onTapGesture { handleCardTap(card) }
                .contextMenu { noteContextMenu(card) }
            }
        }
    }

    private func noteCardView(_ card: NoteCardSummary) -> some View {
        let isSelected = selectedNoteIDs.contains(card.id)
        let cardContent = VStack(alignment: .leading, spacing: 8) {
            Color(rgba: card.paperColor.lightColor)
                .frame(height: 145)
                .frame(maxWidth: .infinity)
                .overlay(
                    GeometryReader { geo in
                        CachedNoteThumbnailView(
                            card: card,
                            store: store,
                            contentMatchesTheme: manifest.settings.contentMatchesTheme
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    }
                )
                .overlay {
                    if isSelected {
                        palette.accentBlue.opacity(0.14)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.cardBorder, lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if isSelectingNotes {
                        selectionIndicator(for: card.id)
                            .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if card.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .padding(8)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 5) {
                    if let subj = subjectInfo(for: card.subjectId) {
                        HStack(spacing: 3) {
                            Circle().fill(Color(hex: subj.colorHex)).frame(width: 6, height: 6)
                            Text(subj.name).lineLimit(1).truncationMode(.tail)
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.primaryText.opacity(0.82))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color(hex: subj.colorHex).opacity(0.14), in: Capsule())
                    }
                    if card.isWhiteboard {
                        Image(systemName: "scribble.variable")
                            .font(.caption2)
                            .foregroundStyle(palette.accentBlue)
                    }
                    Text(card.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? palette.accentBlue.opacity(0.08) : palette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? palette.accentBlue : palette.cardBorder, lineWidth: isSelected ? 2.2 : 1)
        )
        .contentShape(Rectangle())
        .animation(nil, value: isSelected)
        .onTapGesture { handleCardTap(card) }
        .contextMenu { noteContextMenu(card) }

        return cardContent
    }

    private func selectionIndicator(for id: UUID) -> some View {
        let selected = selectedNoteIDs.contains(id)
        return ZStack {
            Circle()
                .fill(selected ? palette.accentBlue : Color.white.opacity(0.85))
                .frame(width: 24, height: 24)
                .overlay(
                    Circle().stroke(selected ? palette.accentBlue : Color.gray.opacity(0.5), lineWidth: 1.5)
                )
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
    }

    @ViewBuilder
    private func noteContextMenu(_ card: NoteCardSummary) -> some View {
        Button {
            renameTargetID = card.id
            renameTitleDraft = card.title
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            duplicateNote(id: card.id)
        } label: {
            Label("Duplicate", systemImage: "doc.on.doc")
        }

        Button {
            toggleFavorite(id: card.id)
        } label: {
            Label(card.isFavorite ? "Unfavorite" : "Favorite", systemImage: card.isFavorite ? "star.slash" : "star")
        }

        Button {
            coverPickerCard = card
        } label: {
            Label(card.coverSpec == nil ? "Add Note Cover" : "Edit Note Cover", systemImage: "book.closed")
        }

        Divider()

        Button {
            exportNoteFromLibrary(card: card, format: .pdf)
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }

        Menu {
            if card.isTextDocument {
                Button {
                    exportNoteFromLibrary(card: card, format: .rtf)
                } label: {
                    Label("Document (.rtf)", systemImage: "doc.text")
                }
                Button {
                    exportNoteFromLibrary(card: card, format: .markdown)
                } label: {
                    Label("Markdown (.md)", systemImage: "doc.plaintext")
                }
                Divider()
            }
            Button {
                exportNoteFromLibrary(card: card, format: .pdf)
            } label: {
                Label("PDF (.pdf)", systemImage: "doc.richtext")
            }
            Button {
                exportNoteFromLibrary(card: card, format: .veritas)
            } label: {
                Label("Veritas Note (.veritas)", systemImage: "doc.zipper")
            }
            Button {
                exportNoteFromLibrary(card: card, format: .png)
            } label: {
                Label("Images (.png)", systemImage: "photo.on.rectangle")
            }
        } label: {
            Label("Export as...", systemImage: "arrow.up.doc")
        }

        Menu {
            Button("Unfiled") { assignNote(noteID: card.id, toSubject: nil) }
            ForEach(manifest.subjects) { subj in
                Button(subj.name) { assignNote(noteID: card.id, toSubject: subj.id) }
            }
        } label: {
            Label("Move to Subject", systemImage: "folder")
        }

        Divider()

        Button(role: .destructive) {
            moveNoteToTrash(id: card.id)
        } label: {
            Label("Move to Trash", systemImage: "trash")
        }
    }

    // MARK: - Global Vision OCR + FTS5 Handwriting Search Section

    private var selectedOCRSourceTypes: Set<String> {
        var result = Set<String>()
        for cat in selectedSearchCategories {
            if let src = cat.ocrSourceType {
                result.insert(src)
                if src == "typed" {
                    result.insert("media")
                }
            }
        }
        return result
    }

    private func toggleSearchCategory(_ cat: GlobalSearchCategory) {
        if selectedSearchCategories.contains(cat) {
            if selectedSearchCategories.count > 1 {
                selectedSearchCategories.remove(cat)
            }
        } else {
            selectedSearchCategories.insert(cat)
        }
    }

    private func triggerGlobalSearchNow() {
        let trimmed = globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            globalSearchHits = []
            return
        }
        Task {
            await runGlobalSearchAsync(trimmedQuery: trimmed)
        }
    }

    @MainActor
    private func refreshRecoveryNotices() {
        if let manifestMsg = store.lastManifestRecoveryNotice {
            recoveryNoticeMessage = manifestMsg
        } else if let conflictMsg = backupManager.conflictNoticeMessage {
            recoveryNoticeMessage = conflictMsg
        }
    }

    private func dismissRecoveryNotice() {
        store.clearManifestRecoveryNotice()
        backupManager.clearConflictNotice()
        recoveryNoticeMessage = nil
    }

    private func runGlobalSearchAsync(trimmedQuery: String) async {
        let types = selectedOCRSourceTypes
        func activeIDs() -> Set<UUID> {
            Set(NoteCardSummary.latestByID(manifest.summaries).values.filter { $0.deletedAt == nil }.map { $0.id })
        }
        func isCurrent() -> Bool {
            !Task.isCancelled && types == selectedOCRSourceTypes &&
                trimmedQuery == globalSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let searchableIDs = activeIDs()
        guard !types.isEmpty else {
            globalSearchHits = []
            isGlobalOCRIndexing = false
            return
        }
        let indexer = ocrIndexer
        isGlobalOCRIndexing = indexer.hasPendingIndexing(for: nil)
        let hits = await Task.detached(priority: .userInitiated) {
            indexer.search(query: trimmedQuery, sourceTypes: types, activeNoteIDs: searchableIDs)
        }.value
        guard isCurrent() else { return }
        let currentIDs = activeIDs()
        globalSearchHits = hits.filter { currentIDs.contains($0.noteID) }
        isGlobalOCRIndexing = indexer.hasPendingIndexing(for: nil)
        if isGlobalOCRIndexing {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard isCurrent() else { return }
            let refreshed = await Task.detached(priority: .userInitiated) {
                indexer.search(query: trimmedQuery, sourceTypes: types, activeNoteIDs: searchableIDs)
            }.value
            guard isCurrent() else { return }
            let remainingIDs = activeIDs()
            globalSearchHits = refreshed.filter { remainingIDs.contains($0.noteID) }
            isGlobalOCRIndexing = indexer.hasPendingIndexing(for: nil)
        }
    }

    private func searchHitBadge(for sourceType: String) -> (icon: String, label: String) {
        switch sourceType {
        case "handwriting": return ("scribble.variable", "Handwriting")
        case "pdf": return ("doc.richtext", "PDF")
        case "image": return ("photo", "Image")
        case "media": return ("play.circle.fill", "Media")
        default: return ("text.alignleft", "Text")
        }
    }

    private var globalSearchResultsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let allSelected = selectedSearchCategories.count == GlobalSearchCategory.allCases.count
                    Button {
                        selectedSearchCategories = Set(GlobalSearchCategory.allCases)
                    } label: {
                        Text("All Sources")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                allSelected ? palette.accentBlue : palette.cardBackground,
                                in: Capsule()
                            )
                            .foregroundStyle(allSelected ? .white : palette.primaryText)
                            .overlay(Capsule().stroke(allSelected ? palette.accentBlue : palette.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    ForEach(GlobalSearchCategory.allCases) { cat in
                        let isOn = selectedSearchCategories.contains(cat)
                        Button {
                            toggleSearchCategory(cat)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isOn ? "checkmark.circle.fill" : cat.systemImage)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(cat.rawValue)
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                isOn ? palette.accentBlue.opacity(0.16) : palette.cardBackground,
                                in: Capsule()
                            )
                            .foregroundStyle(isOn ? palette.accentBlue : palette.secondaryText)
                            .overlay(
                                Capsule().stroke(isOn ? palette.accentBlue : palette.cardBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if selectedSearchCategories.contains(.titles) && !filteredNotes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Matching Titles (\(filteredNotes.count))")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    notesGrid(notes: filteredNotes)
                }
            }

            if selectedSearchCategories.contains(.collections) {
                CollectionSearchSection(query: globalSearchQuery, store: store.collections, palette: palette) {
                    backupManager.scheduleAutoSync(store: store)
                }
            }

            if !selectedOCRSourceTypes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Content Matches (\(globalSearchHits.count))")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                        if isGlobalOCRIndexing {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Indexing…")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.secondaryText)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(palette.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                        }
                    }

                    if globalSearchHits.isEmpty {
                        Text("No indexed matches found for \"\(globalSearchQuery)\" in selected sources.")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryText)
                    } else {
                        ForEach(globalSearchHits) { hit in
                            let badge = searchHitBadge(for: hit.sourceType)
                            Button {
                                openSearchHit(hit)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: badge.icon)
                                        .foregroundStyle(palette.accentBlue)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text("\(hit.noteTitle) • Page \(hit.pageIndex + 1)")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.accentBlue)
                                            Text(badge.label)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(palette.accentBlue.opacity(0.12), in: Capsule())
                                                .foregroundStyle(palette.accentBlue)
                                        }
                                        Text(hit.matchedText)
                                            .font(.subheadline)
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(palette.secondaryText)
                                }
                                .padding(12)
                                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.cardBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func handleCardTap(_ card: NoteCardSummary) {
        if isSelectingNotes {
            if selectedNoteIDs.contains(card.id) {
                selectedNoteIDs.remove(card.id)
            } else {
                selectedNoteIDs.insert(card.id)
            }
            return
        }
        if var loaded = try? store.loadDocument(id: card.id) {
            if card.deletedAt == nil && loaded.deletedAt != nil {
                loaded.deletedAt = nil
                try? store.saveDocument(loaded)
            }
            pendingSearchJump = nil
            activeDocument = loaded
        }
    }

    private func openSearchHit(_ hit: HandwritingSearchHit) {
        guard let card = NoteCardSummary.latestByID(manifest.summaries)[hit.noteID], card.deletedAt == nil,
              let loaded = try? store.loadDocument(id: hit.noteID), loaded.id == hit.noteID, loaded.deletedAt == nil else {
            globalSearchHits.removeAll { $0.noteID == hit.noteID }
            recoveryNoticeMessage = "This search result is no longer available."
            return
        }
        pendingTaskJump = nil
        if loaded.layoutMode == .textDocument {
            pendingSearchJump = nil
            if let id = hit.privateBoardID {
                guard let revision = hit.privateBoardRevision,
                      let address = TextBlockSearch.destination(in: loaded, boardID: id, revision: revision) else {
                    globalSearchHits.removeAll { $0.id == hit.id }
                    ocrIndexer.syncTypedContentImmediately(document: loaded)
                    recoveryNoticeMessage = "This board changed. Search again to find its current location."
                    return
                }
                pendingTaskJump = TextBlockJump(address: address)
            } else if hit.sourceType == "typed",
                      let address = TextBlockSearch.destination(in: loaded, matched: hit.matchedText, query: globalSearchQuery,
                                                              allowLegacyBoardFallback: false) {
                pendingTaskJump = TextBlockJump(address: address)
            }
        } else {
            pendingSearchJump = (hit.pageIndex, hit.normalizedRect)
        }
        activeDocument = loaded
    }

    private func subjectInfo(for id: UUID?) -> LibrarySubject? {
        guard let id else { return nil }
        return manifest.subjects.first(where: { $0.id == id })
    }

    private func resolvedTargetSubjectID() -> UUID? {
        if case .subject(let id) = sidebarDestination, manifest.subjects.contains(where: { $0.id == id }) {
            return id
        }
        if let last = lastSelectedSubjectID, manifest.subjects.contains(where: { $0.id == last }) {
            return last
        }
        if let welcome = manifest.subjects.first(where: { $0.name == "Welcome" }) {
            return welcome.id
        }
        if let first = manifest.subjects.first {
            return first.id
        }
        let welcome = LibrarySubject(name: "Welcome", colorHex: "#D33157", sortOrder: 0)
        manifest.subjects.append(welcome)
        persistManifest()
        return welcome.id
    }

    @MainActor
    private func editTaskSources(_ owners: [UUID], creating: DocsTaskGroup?,
                                 apply: (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument] {
        guard showTasks, activeDocument == nil else { throw TextBlockError.stale }
        return try publishTaskSources(owners, creating: creating, apply: apply)
    }

    @MainActor
    private func editCalendarSources(_ owners: [UUID],
                                     apply: (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument] {
        guard showCalendar, activeDocument == nil else { throw TextBlockError.stale }
        return try publishTaskSources(owners, creating: nil, apply: apply)
    }

    @MainActor
    private func publishTaskSources(_ owners: [UUID], creating: DocsTaskGroup?,
                                    apply: (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument] {
        let newDoc = creating.map {
            VeritasDocument(id: $0.id, title: $0.title, subjectId: resolvedTargetSubjectID(), layoutMode: .textDocument,
                            paperColor: palette.isDark ? .dark : .white, narrowMargins: manifest.settings.narrowMargins)
        }
        let hidden = owners.contains(taskInboxID) ? taskInboxID : nil
        var published: ManagedTaskInbox?
        let notes = try DocsTaskWorkspace.edit(owners: owners, cards: manifest.summaries, store: store,
                                               creating: newDoc, inboxID: hidden, didPublishInbox: { published = $0 }, apply: apply)
        var cards = manifest.summaries
        for note in notes {
            if let index = cards.firstIndex(where: { $0.id == note.id }) {
                cards[index].modifiedAt = note.modifiedAt
            } else if note.id == newDoc?.id {
                cards.insert(NoteCardSummary(from: note), at: 0)
            }
        }
        manifest.summaries = cards
        if let published {
            manifest.taskInbox = published
            TextTaskAlerts.shared.changedInbox(published)
        }
        if newDoc != nil {
            ocrIndexer.updateActiveSummaries(cards)
            TextTaskAlerts.shared.refresh(store: store, summaries: cards, membershipOnly: true)
        }
        for note in notes where note.id != hidden {
            ocrIndexer.indexEntireDocument(note)
            TextTaskAlerts.shared.changed(note)
        }
        backupManager.scheduleAutoSync(store: store)
        return notes
    }

    private func openDailyNote(_ selected: VeritasDocument, creating: Bool) throws {
        guard DailyNoteIndex(manifest.summaries).accepts(selected, creating: creating) else {
            throw TextBlockError.stale
        }
        var note = selected
        if creating {
            note.subjectId = resolvedTargetSubjectID()
            try store.saveDocument(note)
            manifest.summaries.insert(NoteCardSummary(from: note), at: 0)
            persistManifest()
            ocrIndexer.indexEntireDocument(note)
        }
        pendingSearchJump = nil
        pendingTaskJump = nil
        activeDocument = note
    }

    private func createAndOpenNote(
        title: String,
        layout: CanvasLayoutMode = .seamless,
        size: PaperSizePreset = .letter,
        pattern: PaperTemplatePattern = .dotsMedium,
        paperColorOverride: PaperThemeColor? = nil,
        startAudioRecording: Bool = false
    ) {
        let targetSubject = resolvedTargetSubjectID()
        let doc = VeritasDocument(
            title: title,
            subjectId: targetSubject,
            layoutMode: layout,
            paperSize: size,
            paperPattern: pattern,
            paperColor: paperColorOverride ?? (palette.isDark ? .dark : .white),
            narrowMargins: manifest.settings.narrowMargins
        )
        try? store.saveDocument(doc)
        manifest.summaries.insert(NoteCardSummary(from: doc), at: 0)
        persistManifest()
        if startAudioRecording {
            audioManager.startRecording(in: store.assetDirectory(for: doc.id))
        }
        pendingSearchJump = nil
        activeDocument = doc
    }

    private func importExternalURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let targetSubject = resolvedTargetSubjectID()
        let libraryStore = store
        let indexer = ocrIndexer
        let totalCount = urls.count
        let cancelFlag = VeritasCancellationFlag()
        activeImportCancelFlag = cancelFlag
        importProgressState = (0, totalCount, urls.first?.lastPathComponent ?? "File")

        enum ImportStepEvent: Sendable {
            case started(done: Int, filename: String)
            case finished(done: Int, filename: String, doc: VeritasDocument?, errorMessage: String?)
        }

        activeImportTask?.cancel()
        activeImportTask = Task {
            let (stream, continuation) = AsyncStream<ImportStepEvent>.makeStream()
            Task.detached(priority: .userInitiated) {
                for (index, url) in urls.enumerated() {
                    if cancelFlag.isCancelled { break }
                    let name = url.lastPathComponent
                    continuation.yield(.started(done: index, filename: name))
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    let ext = url.pathExtension.lowercased()

                    do {
                        let doc: VeritasDocument
                        if TextAndEbookImportManager.handles(extension: ext) {
                            doc = try TextAndEbookImportManager.makeDocument(
                                fileURL: url,
                                fallbackTitle: url.deletingPathExtension().lastPathComponent,
                                subjectId: targetSubject,
                                store: libraryStore,
                                shouldCancel: { cancelFlag.isCancelled }
                            )
                            if cancelFlag.isCancelled { break }
                        } else if ext == "pdf" {
                            var pdfDoc = VeritasDocument(
                                title: url.deletingPathExtension().lastPathComponent,
                                subjectId: targetSubject,
                                layoutMode: .seamless,
                                paperSize: .letter,
                                paperPattern: .blank,
                                paperColor: .white,
                                pages: []
                            )
                            try PDFAndExportManager.appendPDFPages(
                                pdfURL: url,
                                to: &pdfDoc,
                                assetDirectory: libraryStore.assetDirectory(for: pdfDoc.id),
                                deduplicationStore: libraryStore,
                                shouldCancel: { cancelFlag.isCancelled }
                            )
                            if cancelFlag.isCancelled { break }
                            if pdfDoc.pages.isEmpty {
                                pdfDoc.pages = [VeritasPage(index: 0)]
                            }
                            doc = pdfDoc
                        } else if ext == "veritas" || ext == "json" {
                            let data = try Data(contentsOf: url)
                            let imported = try PDFAndExportManager.importVeritasArchive(from: data, store: libraryStore)
                            var restored = imported.document
                            restored.renewIdentityForCopy()
                            restored.subjectId = targetSubject
                            restored.modifiedAt = Date()
                            if cancelFlag.isCancelled { break }
                            let assetDir = libraryStore.assetDirectory(for: restored.id)
                            try PDFAndExportManager.installRestoredAssets(
                                imported.assets,
                                into: &restored,
                                assetDirectory: assetDir,
                                store: libraryStore
                            )
                            if cancelFlag.isCancelled { break }
                            doc = restored
                        } else {
                            let label = ext.isEmpty ? "file" : ".\(ext)"
                            throw NSError(
                                domain: "VeritasImport",
                                code: -1,
                                userInfo: [NSLocalizedDescriptionKey: "The \(label) format isn't supported yet."]
                            )
                        }
                        continuation.yield(.finished(done: index + 1, filename: name, doc: doc, errorMessage: nil))
                    } catch {
                        if cancelFlag.isCancelled { break }
                        AppLogManager.shared.log(.error, category: "IMPORT", "Import failed for \(name): \(error.localizedDescription)")
                        continuation.yield(.finished(done: index + 1, filename: name, doc: nil, errorMessage: "Failed to import \(name): \(error.localizedDescription)"))
                    }
                }
                continuation.finish()
            }

            var didInsertAny = false
            for await event in stream {
                switch event {
                case let .started(done, filename):
                    if !cancelFlag.isCancelled {
                        importProgressState = (done, totalCount, filename)
                    }
                case let .finished(done, filename, doc, errorMessage):
                    if !cancelFlag.isCancelled {
                        importProgressState = (done, totalCount, filename)
                    }
                    if let doc, !cancelFlag.isCancelled, !Task.isCancelled {
                        do {
                            manifest = try libraryStore.publishImportedCopy(doc, catalog: manifest)
                            indexer.indexEntireDocument(doc)
                            didInsertAny = true
                            PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: urls[done - 1])
                            AppLogManager.shared.log(.info, category: "IMPORT", "Imported \(filename)")
                        } catch {
                            importErrorAlertMessage = "Failed to import \(filename): \(error.localizedDescription)"
                        }
                    } else if let errorMessage, !cancelFlag.isCancelled {
                        importErrorAlertMessage = errorMessage
                    }
                }
            }
            if didInsertAny { backupManager.scheduleAutoSync(store: store, delay: 2.0) }
            guard activeImportCancelFlag === cancelFlag else { return }
            activeImportCancelFlag = nil
            activeImportTask = nil
            importProgressState = nil
        }
    }

    private func backfillMissingTextDocFlagsIfNeeded() {
        let candidates = manifest.summaries.filter { !$0.isWhiteboard && $0.strokeCount == 0 && !$0.isTextDocument }
        guard !candidates.isEmpty else { return }
        let libraryStore = store
        Task.detached(priority: .utility) {
            var discoveredTextIDs: [UUID] = []
            for card in candidates {
                if let doc = try? libraryStore.loadDocument(id: card.id), doc.layoutMode == .textDocument {
                    discoveredTextIDs.append(card.id)
                }
            }
            guard !discoveredTextIDs.isEmpty else { return }
            let idSet = Set(discoveredTextIDs)
            await MainActor.run {
                var changed = false
                for idx in manifest.summaries.indices where idSet.contains(manifest.summaries[idx].id) {
                    if !manifest.summaries[idx].isTextDocument {
                        manifest.summaries[idx].isTextDocument = true
                        changed = true
                    }
                }
                if changed {
                    persistManifest()
                }
            }
        }
    }

    private func reloadNotesAfterRestore(reindexAll: Bool = true) {
        manifest = store.loadManifestOrBootstrap()
        TextTaskAlerts.shared.refresh(store: store, summaries: manifest.summaries)
        let files = (try? FileManager.default.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)) ?? []
        let existingIDs = Set(manifest.summaries.map(\.id))
        var appendedAny = false
        for file in files where file.lastPathComponent.hasSuffix(".veritas.json") {
            let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
            if let uuid = UUID(uuidString: rawID),
               let loaded = try? store.loadDocument(id: uuid) {
                if !existingIDs.contains(uuid) {
                    manifest.summaries.append(NoteCardSummary(from: loaded))
                    appendedAny = true
                }
                if reindexAll && loaded.deletedAt == nil {
                    ocrIndexer.indexEntireDocument(loaded)
                }
                if reindexAll {
                    ThumbnailMemoryCache.shared.invalidate(noteID: uuid)
                }
            }
        }
        ocrIndexer.updateActiveSummaries(manifest.summaries)
        if reindexAll || appendedAny {
            ocrIndexer.reconcileWithLibrary(store: store)
            persistManifest()
        }
    }

    private func createSubject() {
        let clean = newSubjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let parentID = newSubjectParentID
        // New folders sort after their siblings so the sidebar order stays stable.
        let siblingTop = manifest.subjects
            .filter { $0.parentSubjectId == parentID && $0.dividerId == newSubjectDividerID }
            .map(\.sortOrder)
        let s = LibrarySubject(
            name: clean,
            colorHex: newSubjectColorHex,
            dividerId: newSubjectDividerID,
            parentSubjectId: parentID,
            sortOrder: (siblingTop.max() ?? -1) + 1
        )
        manifest.subjects.append(s)
        if let parentID { collapsedSubjectIDs.remove(parentID) }
        lastSelectedSubjectID = s.id
        sidebarDestination = .subject(s.id)
        newSubjectName = ""
        newSubjectDividerID = nil
        newSubjectParentID = nil
        persistManifest()
    }

    private func applySubjectRename() {
        guard let id = renameSubjectID else { return }
        let clean = renameSubjectDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renameSubjectID = nil
        guard !clean.isEmpty, let idx = manifest.subjects.firstIndex(where: { $0.id == id }) else { return }
        manifest.subjects[idx].name = clean
        persistManifest()
    }

    /// Reparents a folder. Refuses moves that would create a cycle (into itself or a descendant).
    private func moveSubject(id: UUID, toParent newParentID: UUID?) {
        guard let idx = manifest.subjects.firstIndex(where: { $0.id == id }) else { return }
        if newParentID == id { return }
        if let newParentID, subjectDescendants(of: id).contains(newParentID) { return }
        // Adopt the new parent's divider so nested folders stay grouped consistently.
        if let newParentID, let parent = manifest.subjects.first(where: { $0.id == newParentID }) {
            manifest.subjects[idx].dividerId = parent.dividerId
        }
        manifest.subjects[idx].parentSubjectId = newParentID
        if let newParentID { collapsedSubjectIDs.remove(newParentID) }
        persistManifest()
    }

    private func moveSubject(id: UUID, toDivider newDividerID: UUID?) {
        guard let idx = manifest.subjects.firstIndex(where: { $0.id == id }) else { return }
        manifest.subjects[idx].parentSubjectId = nil
        manifest.subjects[idx].dividerId = newDividerID
        if let newDividerID, let dIdx = manifest.dividers.firstIndex(where: { $0.id == newDividerID }) {
            manifest.dividers[dIdx].isCollapsed = false
        }
        persistManifest()
    }

    private func createDivider() {
        let clean = newDividerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        manifest.dividers.append(LibraryDivider(name: clean, sortOrder: manifest.dividers.count))
        newDividerName = ""
        persistManifest()
    }

    private func deleteSubject(id: UUID) {
        guard let subject = manifest.subjects.first(where: { $0.id == id }) else { return }
        let newParent = subject.parentSubjectId
        // Re-home direct child folders to the deleted folder's parent so no subfolder is orphaned.
        for idx in manifest.subjects.indices where manifest.subjects[idx].parentSubjectId == id {
            manifest.subjects[idx].parentSubjectId = newParent
        }
        // Collect notes in this folder before re-homing them (to the parent, or Unfiled at the root).
        let affectedNoteIDs = manifest.summaries
            .filter { $0.subjectId == id }
            .map(\.id)
        for idx in manifest.summaries.indices where manifest.summaries[idx].subjectId == id {
            manifest.summaries[idx].subjectId = newParent
        }
        manifest.subjects.removeAll { $0.id == id }
        collapsedSubjectIDs.remove(id)
        if case .subject(let cur) = sidebarDestination, cur == id {
            sidebarDestination = newParent.map { LibrarySidebarDestination.subject($0) } ?? .allNotes
        }
        // Keep each moved note document's stored subject in sync with the manifest.
        for noteID in affectedNoteIDs {
            if var doc = try? store.loadDocument(id: noteID) {
                doc.subjectId = newParent
                try? store.saveDocument(doc)
            }
        }
        persistManifest()
    }

    private func deleteDivider(id: UUID) {
        manifest.dividers.removeAll { $0.id == id }
        for idx in manifest.subjects.indices where manifest.subjects[idx].dividerId == id {
            manifest.subjects[idx].dividerId = nil
        }
        persistManifest()
    }

    private func assignNote(noteID: UUID, toSubject subjectID: UUID?) {
        if let idx = manifest.summaries.firstIndex(where: { $0.id == noteID }) {
            manifest.summaries[idx].subjectId = subjectID
        }
        if var doc = try? store.loadDocument(id: noteID) {
            doc.subjectId = subjectID
            doc.modifiedAt = Date()
            try? store.saveDocument(doc)
        }
        persistManifest()
    }

    private func batchAssignSubject(_ subjectID: UUID?) {
        for id in selectedNoteIDs { assignNote(noteID: id, toSubject: subjectID) }
        selectedNoteIDs.removeAll()
        isSelectingNotes = false
    }

    private func batchMoveToTrash() {
        for id in selectedNoteIDs { moveNoteToTrash(id: id) }
        selectedNoteIDs.removeAll()
        isSelectingNotes = false
    }

    private func batchSetFavorite(_ isFavorite: Bool) {
        for id in selectedNoteIDs {
            if let idx = manifest.summaries.firstIndex(where: { $0.id == id }) {
                manifest.summaries[idx].isFavorite = isFavorite
            }
            if var doc = try? store.loadDocument(id: id) {
                doc.isFavorite = isFavorite
                try? store.saveDocument(doc)
            }
        }
        persistManifest()
    }

    private func toggleFavorite(id: UUID) {
        if let idx = manifest.summaries.firstIndex(where: { $0.id == id }) {
            manifest.summaries[idx].isFavorite.toggle()
            if var doc = try? store.loadDocument(id: id) {
                doc.isFavorite = manifest.summaries[idx].isFavorite
                try? store.saveDocument(doc)
            }
            persistManifest()
        }
    }

    private func applyNoteCover(noteID: UUID, spec: VeritasCoverSpec?, customImageData: Data? = nil) {
        guard var doc = try? store.loadDocument(id: noteID) else { return }
        let oldFilename = doc.coverSpec?.customImageFilename
        var updatedSpec = spec

        if var s = updatedSpec, s.style == .customImage {
            if let data = customImageData {
                s.customImageFilename = store.importDeduplicatedAssetData(data, fileExtension: "jpg")
            }
            updatedSpec = s
        } else if oldFilename != nil {
            if var s = updatedSpec {
                s.customImageFilename = nil
                updatedSpec = s
            }
        }

        doc.coverSpec = updatedSpec
        doc.modifiedAt = Date()
        try? store.saveDocument(doc)
        if oldFilename != updatedSpec?.customImageFilename {
            _ = store.cleanUpUnusedAssets()
        }
        if let idx = manifest.summaries.firstIndex(where: { $0.id == noteID }) {
            manifest.summaries[idx] = NoteCardSummary(from: doc)
        }
        LibraryThumbnailWarmScheduler.shared.warmNow(
            document: doc,
            store: store,
            contentMatchesTheme: manifest.settings.contentMatchesTheme
        )
        persistManifest()
    }

    private enum LibraryExportFormat {
        case pdf, veritas, png, rtf, markdown
    }

    private struct BatchExportProgress {
        var done: Int
        var total: Int
    }

    /// Single-note context-menu export. Writes into a unique temp root so the shared
    /// cleanup can remove the whole directory when the share sheet dismisses.
    private func exportNoteFromLibrary(card: NoteCardSummary, format: LibraryExportFormat) {
        guard let doc = try? store.loadDocument(id: card.id) else {
            importErrorAlertMessage = "Could not load note for export."
            return
        }
        // Remove temp files from a prior share before writing new ones.
        deleteLibraryShareTempFiles()

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VeritasExport-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            importErrorAlertMessage = "Export failed: \(error.localizedDescription)"
            return
        }

        var usedNames = Set<String>()
        let baseName = Self.uniqueExportBaseName(doc.title, usedNames: &usedNames)
        let urls = Self.writeExportedFiles(
            document: doc,
            format: format,
            baseName: baseName,
            assetDirectory: store.assetDirectory(for: doc.id),
            stickersDirectory: store.stickersDirectory,
            contentMatchesTheme: manifest.settings.contentMatchesTheme,
            into: root
        )

        guard !urls.isEmpty else {
            switch format {
            case .rtf:
                importErrorAlertMessage = "Could not export text document as RTF."
            case .markdown:
                importErrorAlertMessage = "Could not export text document as Markdown."
            case .png:
                importErrorAlertMessage = "This note has no non-empty pages to export as images."
            default:
                importErrorAlertMessage = "Export produced no files."
            }
            try? FileManager.default.removeItem(at: root)
            return
        }

        libraryShareTempRoot = root
        libraryShareURLs = urls
    }

    /// Batch export of every currently selected (non-trashed) note. Each note renders in
    /// its own `autoreleasepool` inside a detached task, so large `.png` batches don't
    /// spike RAM on the main thread.
    private func batchExportSelectedNotes(format: LibraryExportFormat) {
        guard !isBatchExporting else { return }
        let ids = selectedNoteIDs.filter { id in
            manifest.summaries.first(where: { $0.id == id })?.deletedAt == nil
        }
        guard !ids.isEmpty else {
            importErrorAlertMessage = "Select at least one note to export."
            return
        }
        // Clear any previous share payload before writing new files.
        deleteLibraryShareTempFiles()

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("VeritasExport-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            importErrorAlertMessage = "Export failed: \(error.localizedDescription)"
            return
        }

        isBatchExporting = true
        batchExportProgress = BatchExportProgress(done: 0, total: ids.count)

        let storeRef = store
        let stickersDirectory = store.stickersDirectory
        let contentMatchesTheme = manifest.settings.contentMatchesTheme

        Task { @MainActor in
            var producedURLs: [URL] = []
            var usedNames = Set<String>()
            var failureMessage: String?

            for (index, id) in ids.enumerated() {
                if Task.isCancelled {
                    failureMessage = "Export cancelled."
                    break
                }
                let title = manifest.summaries.first(where: { $0.id == id })?.title ?? ""
                let baseName = LibraryRootView.uniqueExportBaseName(title, usedNames: &usedNames)
                let urls = await Task.detached(priority: .userInitiated) {
                    autoreleasepool { () -> [URL] in
                        guard let doc = try? storeRef.loadDocument(id: id) else { return [] }
                        return LibraryRootView.writeExportedFiles(
                            document: doc,
                            format: format,
                            baseName: baseName,
                            assetDirectory: storeRef.assetDirectory(for: id),
                            stickersDirectory: stickersDirectory,
                            contentMatchesTheme: contentMatchesTheme,
                            into: root
                        )
                    }
                }.value
                producedURLs.append(contentsOf: urls)
                batchExportProgress = BatchExportProgress(done: index + 1, total: ids.count)
            }

            isBatchExporting = false
            batchExportProgress = nil

            if Task.isCancelled {
                failureMessage = failureMessage ?? "Export cancelled."
            }
            if failureMessage == nil && producedURLs.isEmpty {
                failureMessage = format == .png
                    ? "No notes had non-empty pages to export as images."
                    : "Export produced no files."
            }

            if let failureMessage {
                try? FileManager.default.removeItem(at: root)
                importErrorAlertMessage = failureMessage
            } else {
                libraryShareTempRoot = root
                libraryShareURLs = producedURLs
            }
        }
    }

    /// Builds an export payload for one note into `directory`. Non-throwing: returns an
    /// empty array on failure so callers can report a format-specific message.
    ///
    /// `nonisolated` so batch export can run it off the main actor (it touches no view
    /// state — only `PDFAndExportManager` statics and the filesystem).
    nonisolated private static func writeExportedFiles(
        document doc: VeritasDocument,
        format: LibraryExportFormat,
        baseName: String,
        assetDirectory: URL,
        stickersDirectory: URL,
        contentMatchesTheme: Bool,
        into directory: URL
    ) -> [URL] {
        do {
            switch format {
            case .rtf:
                guard let rtf = PDFAndExportManager.exportTextDocumentRTF(document: doc) else { return [] }
                let outURL = directory.appendingPathComponent("\(baseName).rtf")
                try rtf.write(to: outURL, options: .atomic)
                return [outURL]
            case .markdown:
                guard let mdData = PDFAndExportManager.exportTextDocumentMarkdown(document: doc) else { return [] }
                let outURL = directory.appendingPathComponent("\(baseName).md")
                try mdData.write(to: outURL, options: .atomic)
                return [outURL]
            case .pdf:
                let data = PDFAndExportManager.exportVectorPDF(
                    document: doc,
                    assetDirectory: assetDirectory,
                    stickersDirectory: stickersDirectory,
                    contentMatchesTheme: contentMatchesTheme
                )
                let outURL = directory.appendingPathComponent("\(baseName).pdf")
                try data.write(to: outURL, options: .atomic)
                return [outURL]
            case .veritas:
                let data = try PDFAndExportManager.exportVeritasArchive(document: doc, assetDirectory: assetDirectory)
                let outURL = directory.appendingPathComponent("\(baseName).veritas")
                try data.write(to: outURL, options: .atomic)
                return [outURL]
            case .png:
                let imgs = PDFAndExportManager.exportPageImages(
                    document: doc,
                    assetDirectory: assetDirectory,
                    stickersDirectory: stickersDirectory,
                    contentMatchesTheme: contentMatchesTheme
                )
                var urls: [URL] = []
                for (idx, data) in imgs.enumerated() {
                    let suffix = imgs.count > 1 ? "_Page\(idx + 1)" : ""
                    let u = directory.appendingPathComponent("\(baseName)\(suffix).png")
                    try data.write(to: u, options: .atomic)
                    urls.append(u)
                }
                return urls
            }
        } catch {
            return []
        }
    }

    /// Sanitises a note title into a unique, filesystem-safe export base name.
    private static func uniqueExportBaseName(_ rawTitle: String, usedNames: inout Set<String>) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (trimmed.isEmpty ? "Untitled Note" : trimmed).replacingOccurrences(of: "/", with: "-")
        var candidate = base
        var n = 2
        while usedNames.contains(candidate) {
            candidate = "\(base) \(n)"
            n += 1
        }
        usedNames.insert(candidate)
        return candidate
    }

    /// Removes the transient export files/directory backing the share sheet. Called on
    /// share-sheet dismissal, on a new export, and on error/cancellation.
    private func deleteLibraryShareTempFiles() {
        if let urls = libraryShareURLs {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if let root = libraryShareTempRoot,
           root.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
            try? FileManager.default.removeItem(at: root)
        }
        libraryShareTempRoot = nil
    }

    private func applyRename() {
        guard let targetID = renameTargetID else { return }
        let clean = renameTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { renameTargetID = nil; return }
        let now = Date()
        if let idx = manifest.summaries.firstIndex(where: { $0.id == targetID }) {
            manifest.summaries[idx].title = clean
            manifest.summaries[idx].modifiedAt = now
        }
        if var doc = try? store.loadDocument(id: targetID) {
            doc.title = clean
            doc.modifiedAt = now
            try? store.saveDocument(doc)
            LibraryThumbnailWarmScheduler.shared.warmNow(
                document: doc,
                store: store,
                contentMatchesTheme: manifest.settings.contentMatchesTheme
            )
            ocrIndexer.indexEntireDocument(doc)
        }
        renameTargetID = nil
        persistManifest()
    }

    private func duplicateNote(id: UUID) {
        guard var doc = try? store.loadDocument(id: id) else { return }
        let sourceAssetDir = store.assetDirectory(for: id)
        doc.renewIdentityForCopy()
        doc.title = "\(doc.title) Copy"
        doc.createdAt = Date()
        doc.modifiedAt = Date()

        // Carry audio tracks into the copy if present, and promote all PDFs,
        // images, videos, stickers and cover art into shared `Assets/<sha256>.<ext>`
        // so duplicating a note never duplicates media files on disk.
        let fm = FileManager.default
        let sourceEntries = (try? fm.contentsOfDirectory(at: sourceAssetDir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        if sourceEntries.contains(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == false }) {
            let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf"]
            var remap: [String: String] = [:]
            for entry in sourceEntries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard !isDir else { continue }
                let name = entry.lastPathComponent
                let ext = entry.pathExtension.lowercased()
                if audioExtensions.contains(ext) && !VeritasLibraryStore.isContentAddressedAssetName(name) {
                    let newAssetDir = store.assetDirectory(for: doc.id)
                    try? fm.createDirectory(at: newAssetDir, withIntermediateDirectories: true)
                    let dst = newAssetDir.appendingPathComponent(name)
                    if !fm.fileExists(atPath: dst.path) {
                        try? fm.copyItem(at: entry, to: dst)
                    }
                } else if !VeritasLibraryStore.isContentAddressedAssetName(name),
                          let shared = try? store.importDeduplicatedAsset(from: entry) {
                    remap[name] = shared
                }
            }
            if !remap.isEmpty {
                for idx in doc.pages.indices {
                    if let old = doc.pages[idx].pdfAssetFilename, let new = remap[old] {
                        doc.pages[idx].pdfAssetFilename = new
                    }
                }
                for idx in doc.images.indices {
                    let old = doc.images[idx].assetFilename
                    if let new = remap[old] {
                        doc.images[idx].assetFilename = new
                    }
                }
                for idx in doc.stickers.indices {
                    if let old = doc.stickers[idx].customAssetFilename, let new = remap[old] {
                        doc.stickers[idx].customAssetFilename = new
                    }
                }
                for idx in doc.mediaEmbeds.indices {
                    if let old = doc.mediaEmbeds[idx].assetFilename, let new = remap[old] {
                        doc.mediaEmbeds[idx].assetFilename = new
                    }
                    if let oldT = doc.mediaEmbeds[idx].thumbnailFilename, let newT = remap[oldT] {
                        doc.mediaEmbeds[idx].thumbnailFilename = newT
                    }
                }
                for idx in doc.audioTracks.indices {
                    let old = doc.audioTracks[idx].filename
                    if let new = remap[old] {
                        doc.audioTracks[idx].filename = new
                    }
                }
                doc.remapTextCover(remap)
                if var cover = doc.coverSpec, let oldCover = cover.customImageFilename, let newCover = remap[oldCover] {
                    cover.customImageFilename = newCover
                    doc.coverSpec = cover
                }
            }
        }

        try? store.saveDocument(doc)
        manifest.summaries.insert(NoteCardSummary(from: doc), at: 0)
        ocrIndexer.indexEntireDocument(doc)
        persistManifest()
    }

    private func moveNoteToTrash(id: UUID) {
        if let idx = manifest.summaries.firstIndex(where: { $0.id == id }) {
            manifest.summaries[idx].deletedAt = Date()
        }
        if var doc = try? store.loadDocument(id: id) {
            doc.deletedAt = Date()
            try? store.saveDocument(doc)
        }
        // Handwriting/typed/PDF search must stop matching trashed notes.
        ocrIndexer.removeNoteIndex(noteID: id)
        persistManifest()
    }

    private func persistManifest() {
        try? store.saveManifest(manifest)
        backupManager.scheduleAutoSync(store: store, delay: 2.0)
    }

    // MARK: - Page Tags & Virtual Study Feeds

    private var tagCountsSummary: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for ref in allTaggedPages {
            for tag in ref.tags {
                counts[tag, default: 0] += 1
            }
        }
        return counts
            .map { (tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag < rhs.tag
            }
    }

    private func refreshTaggedPages() {
        let storeRef = store
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = storeRef.loadAllTaggedPages()
            DispatchQueue.main.async {
                self.allTaggedPages = loaded
                self.tagFeedRefreshNonce += 1
            }
        }
    }

    private func openTaggedPage(_ ref: VeritasLibraryStore.VeritasTaggedPageRef) {
        if var loaded = try? store.loadDocument(id: ref.noteID) {
            if loaded.deletedAt != nil {
                loaded.deletedAt = nil
                try? store.saveDocument(loaded)
            }
            var targetNorm = RectD(x: 0.04, y: 0.04, width: 0.92, height: 0.14)
            if let mr = ref.mediaRect {
                let pRect = PDFAndExportManager.pageCanvasRect(in: loaded, pageIndex: ref.pageIndex)
                if pRect.width > 1 && pRect.height > 1 {
                    targetNorm = RectD(
                        x: max(0, min(1, (mr.x - pRect.x) / pRect.width)),
                        y: max(0, min(1, (mr.y - pRect.y) / pRect.height)),
                        width: max(0.05, min(1, mr.width / pRect.width)),
                        height: max(0.04, min(1, mr.height / pRect.height))
                    )
                }
            }
            pendingSearchJump = (ref.pageIndex, targetNorm)
            activeDocument = loaded
        }
    }

    private func removeTagFromSourcePage(_ tag: String, ref: VeritasLibraryStore.VeritasTaggedPageRef) {
        guard var doc = try? store.loadDocument(id: ref.noteID) else { return }
        var changed = false
        if let mediaID = ref.mediaID {
            switch ref.mediaKind {
            case "image":
                if let idx = doc.images.firstIndex(where: { $0.id == mediaID }) {
                    doc.images[idx].tags.removeAll { $0 == tag }
                    changed = true
                }
            case "sticker":
                if let idx = doc.stickers.firstIndex(where: { $0.id == mediaID }) {
                    doc.stickers[idx].tags.removeAll { $0 == tag }
                    changed = true
                }
            case "media":
                if let idx = doc.mediaEmbeds.firstIndex(where: { $0.id == mediaID }) {
                    doc.mediaEmbeds[idx].tags.removeAll { $0 == tag }
                    changed = true
                }
            default:
                break
            }
        } else if let pIdx = doc.pages.firstIndex(where: { $0.id == ref.pageID }) {
            doc.pages[pIdx].tags.removeAll { $0 == tag }
            changed = true
        }
        guard changed else { return }
        doc.modifiedAt = Date()
        try? store.saveDocument(doc)
        if let sIdx = manifest.summaries.firstIndex(where: { $0.id == doc.id }) {
            manifest.summaries[sIdx].modifiedAt = doc.modifiedAt
            persistManifest()
        }
        refreshTaggedPages()
    }

    @ViewBuilder
    private func tagStudyFeedSection(for activeTag: String) -> some View {
        let matching = allTaggedPages.filter { $0.tags.contains(activeTag) }
        let notebookCount = Set(matching.map(\.noteID)).count

        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "number")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.accentBlue)
                    Text(activeTag)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(palette.primaryText)
                }
                Text("\(matching.count) page\(matching.count == 1 ? "" : "s") across \(notebookCount) notebook\(notebookCount == 1 ? "" : "s")")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Text(feedDrawTool == .browse
                     ? "Switch toolbar above to Highlight to mark up pages in-place"
                     : "Highlighter only · Eraser only removes highlights added in this view")
                    .font(.caption)
                    .foregroundStyle(feedDrawTool == .browse ? palette.secondaryText : palette.accentBlue)
            }
            .padding(14)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))

            if matching.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "number.circle")
                        .font(.system(size: 36))
                        .foregroundStyle(palette.secondaryText)
                    Text("No pages currently tagged \(activeTag)")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text("Open any notebook's Page Drawer to tag individual pages with \(activeTag).")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                LazyVStack(spacing: 22) {
                    ForEach(matching) { ref in
                        VirtualTagPageCardView(
                            ref: ref,
                            activeTag: activeTag,
                            subject: subjectInfo(for: ref.subjectID),
                            store: store,
                            palette: palette,
                            contentMatchesTheme: manifest.settings.contentMatchesTheme,
                            drawTool: feedDrawTool,
                            refreshNonce: tagFeedRefreshNonce,
                            sessionHighlighterIDs: $feedHighlighterStrokeIDs,
                            onHighlighterAction: { action in
                                feedUndoStack.append(action)
                                feedRedoStack.removeAll()
                            },
                            onOpenNotebook: {
                                openTaggedPage(ref)
                            },
                            onRemoveTag: { tag in
                                removeTagFromSourcePage(tag, ref: ref)
                            },
                            onDocumentSynced: { updatedDoc in
                                if let idx = manifest.summaries.firstIndex(where: { $0.id == updatedDoc.id }) {
                                    manifest.summaries[idx] = NoteCardSummary(from: updatedDoc)
                                    persistManifest()
                                }
                                LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
                                    document: updatedDoc,
                                    store: store,
                                    contentMatchesTheme: manifest.settings.contentMatchesTheme
                                )
                            }
                        )
                    }
                }
            }
        }
    }
    private func performFeedUndo() {
        guard let action = feedUndoStack.popLast() else { return }
        applyFeedHighlighterAction(action, isUndo: true)
        feedRedoStack.append(action)
    }

    private func performFeedRedo() {
        guard let action = feedRedoStack.popLast() else { return }
        applyFeedHighlighterAction(action, isUndo: false)
        feedUndoStack.append(action)
    }

    private func applyFeedHighlighterAction(_ action: VirtualFeedHighlighterAction, isUndo: Bool) {
        switch action {
        case .added(let noteID, let stroke):
            guard var doc = try? store.loadDocument(id: noteID) else { return }
            if isUndo {
                doc.strokes.removeAll { $0.id == stroke.id }
                feedHighlighterStrokeIDs.remove(stroke.id)
            } else {
                if !doc.strokes.contains(where: { $0.id == stroke.id }) {
                    doc.strokes.append(stroke)
                }
                feedHighlighterStrokeIDs.insert(stroke.id)
            }
            doc.modifiedAt = Date()
            try? store.saveDocument(doc)
            if let idx = manifest.summaries.firstIndex(where: { $0.id == doc.id }) {
                manifest.summaries[idx] = NoteCardSummary(from: doc)
                persistManifest()
            }
            tagFeedRefreshNonce += 1
        case .erased(let noteID, let strokes):
            guard var doc = try? store.loadDocument(id: noteID) else { return }
            if isUndo {
                for stroke in strokes where !doc.strokes.contains(where: { $0.id == stroke.id }) {
                    doc.strokes.append(stroke)
                    feedHighlighterStrokeIDs.insert(stroke.id)
                }
            } else {
                let ids = Set(strokes.map(\.id))
                doc.strokes.removeAll { ids.contains($0.id) }
                feedHighlighterStrokeIDs.subtract(ids)
            }
            doc.modifiedAt = Date()
            try? store.saveDocument(doc)
            if let idx = manifest.summaries.firstIndex(where: { $0.id == doc.id }) {
                manifest.summaries[idx] = NoteCardSummary(from: doc)
                persistManifest()
            }
            tagFeedRefreshNonce += 1
        }
    }
}

private enum VirtualFeedHighlighterAction {
    case added(noteID: UUID, stroke: InkStroke)
    case erased(noteID: UUID, strokes: [InkStroke])
}

private enum VirtualFeedDrawTool: String, CaseIterable {
    case browse
    case highlighter
    case eraser

    var label: String {
        switch self {
        case .browse: return "Scroll"
        case .highlighter: return "Highlight"
        case .eraser: return "Eraser"
        }
    }

    var icon: String {
        switch self {
        case .browse: return "hand.draw"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        }
    }
}

private struct VirtualTagPageCardView: View {
    let ref: VeritasLibraryStore.VeritasTaggedPageRef
    let activeTag: String
    let subject: LibrarySubject?
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    let contentMatchesTheme: Bool
    let drawTool: VirtualFeedDrawTool
    let refreshNonce: Int
    @Binding var sessionHighlighterIDs: Set<UUID>
    let onHighlighterAction: (VirtualFeedHighlighterAction) -> Void
    let onOpenNotebook: () -> Void
    let onRemoveTag: (String) -> Void
    let onDocumentSynced: (VeritasDocument) -> Void

    @State private var loadedDocument: VeritasDocument?
    @State private var activeDraftPoints: [Vec2] = []
    @State private var pendingErasedStrokes: [InkStroke] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let subject {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color(hex: subject.colorHex))
                            .frame(width: 8, height: 8)
                        Text(subject.name)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(hex: subject.colorHex).opacity(0.14), in: Capsule())
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(ref.noteTitle)
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    let mediaPrefix = ref.mediaTitle.map { "\($0) • " } ?? ""
                    Text("\(mediaPrefix)Page \(ref.pageIndex + 1) • Updated \(ref.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }

                Spacer()

                HStack(spacing: 5) {
                    ForEach(ref.tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                            Button {
                                onRemoveTag(tag)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(tag == activeTag ? palette.accentBadgeForeground : palette.accentBlue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tag == activeTag ? palette.accentBadgeBackground : palette.accentBlue.opacity(0.12), in: Capsule())
                    }
                }

                Button {
                    onOpenNotebook()
                } label: {
                    HStack(spacing: 4) {
                        Text(ref.mediaID != nil ? "Open Media" : "Open Notebook")
                        Image(systemName: "arrow.up.right.square")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if let doc = loadedDocument,
               doc.pages.indices.contains(ref.pageIndex) {
                let page = doc.pages[ref.pageIndex]
                let aspect = max(0.35, min(2.2, page.height / max(1.0, page.width)))
                GeometryReader { cardGeo in
                    let viewW = max(240.0, cardGeo.size.width)
                    let viewH = viewW * aspect
                    let scale = viewW / max(1.0, page.width)
                    let pageRect = PDFAndExportManager.pageCanvasRect(in: doc, pageIndex: ref.pageIndex)

                    ZStack(alignment: .topLeading) {
                        VirtualFeedSinglePageCanvas(
                            document: doc,
                            pageIndex: ref.pageIndex,
                            pageRect: pageRect,
                            scale: scale,
                            assetDirectory: store.assetDirectory(for: doc.id),
                            isDarkUI: palette.isDark,
                            contentMatchesTheme: contentMatchesTheme,
                            draftPoints: activeDraftPoints,
                            draftTool: drawTool
                        )
                        .frame(width: viewW, height: viewH)

                        if drawTool != .browse {
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { val in
                                            let pt = Vec2(
                                                pageRect.x + Double(val.location.x / scale),
                                                pageRect.y + Double(val.location.y / scale)
                                            )
                                            if drawTool == .eraser {
                                                eraseStrokesNear(pt, in: pageRect)
                                            } else {
                                                activeDraftPoints.append(pt)
                                            }
                                        }
                                        .onEnded { _ in
                                            if drawTool == .eraser {
                                                flushPendingEraseSave()
                                            } else {
                                                commitDraftStroke(in: pageRect)
                                            }
                                            activeDraftPoints.removeAll()
                                        }
                                )
                        }
                    }
                    .frame(width: viewW, height: viewH)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.cardBorder, lineWidth: 1)
                    )
                }
                .aspectRatio(1.0 / aspect, contentMode: .fit)
                .frame(maxWidth: 760)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 220)
            }
        }
        .padding(16)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
        .onAppear { reloadSourceDocument() }
        .onChange(of: refreshNonce) { _, _ in reloadSourceDocument() }
    }

    private func reloadSourceDocument() {
        let noteID = ref.noteID
        let storeRef = store
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = try? storeRef.loadDocument(id: noteID)
            DispatchQueue.main.async {
                if let loaded {
                    self.loadedDocument = loaded
                }
            }
        }
    }

    private func commitDraftStroke(in pageRect: RectD) {
        guard drawTool == .highlighter, activeDraftPoints.count >= 2, var doc = loadedDocument else { return }
        var segments: [CubicInkSegment] = []
        let w = 18.0
        for i in 1..<activeDraftPoints.count {
            let p0 = activeDraftPoints[i - 1]
            let p1 = activeDraftPoints[i]
            let c1 = Vec2(p0.x + (p1.x - p0.x) * 0.33, p0.y + (p1.y - p0.y) * 0.33)
            let c2 = Vec2(p0.x + (p1.x - p0.x) * 0.66, p0.y + (p1.y - p0.y) * 0.66)
            segments.append(CubicInkSegment(p0: p0, cp1: c1, cp2: c2, p1: p1, width0: w, width1: w))
        }
        let stroke = InkStroke(
            tool: .highlighter,
            color: ColorRGBA(r: 1.0, g: 0.90, b: 0.25, a: 0.42),
            baseWidth: w,
            pageIndex: ref.pageIndex,
            segments: segments
        )
        doc.strokes.append(stroke)
        doc.modifiedAt = Date()
        loadedDocument = doc
        sessionHighlighterIDs.insert(stroke.id)
        onHighlighterAction(.added(noteID: doc.id, stroke: stroke))
        try? store.saveDocument(doc)
        onDocumentSynced(doc)
    }

    private func eraseStrokesNear(_ pt: Vec2, in pageRect: RectD) {
        guard var doc = loadedDocument else { return }
        let radius = 18.0
        var removed: [InkStroke] = []
        doc.strokes.removeAll { stroke in
            // Only erase highlighter strokes added during this Study Feed session.
            // Never delete underlying notebook ink or pre-existing page highlights.
            guard stroke.tool == .highlighter && sessionHighlighterIDs.contains(stroke.id) else { return false }
            guard stroke.pageIndex == ref.pageIndex || stroke.bounds.intersects(pageRect) else { return false }
            guard stroke.bounds.insetBy(dx: -radius, dy: -radius).contains(pt) else { return false }
            let hit = stroke.segments.contains { seg in
                hypot(seg.p0.x - pt.x, seg.p0.y - pt.y) <= radius || hypot(seg.p1.x - pt.x, seg.p1.y - pt.y) <= radius
            }
            if hit { removed.append(stroke) }
            return hit
        }
        guard !removed.isEmpty else { return }
        pendingErasedStrokes.append(contentsOf: removed)
        doc.modifiedAt = Date()
        loadedDocument = doc
    }

    private func flushPendingEraseSave() {
        guard let doc = loadedDocument else { return }
        if !pendingErasedStrokes.isEmpty {
            let erased = pendingErasedStrokes
            pendingErasedStrokes.removeAll()
            let ids = Set(erased.map(\.id))
            sessionHighlighterIDs.subtract(ids)
            onHighlighterAction(.erased(noteID: doc.id, strokes: erased))
            try? store.saveDocument(doc)
            onDocumentSynced(doc)
        }
    }
}

private struct VirtualFeedSinglePageCanvas: View {
    let document: VeritasDocument
    let pageIndex: Int
    let pageRect: RectD
    let scale: CGFloat
    let assetDirectory: URL
    let isDarkUI: Bool
    let contentMatchesTheme: Bool
    let draftPoints: [Vec2]
    let draftTool: VirtualFeedDrawTool

    @State private var pdfBackgroundImage: UIImage?

    var body: some View {
        let isDarkPaper = document.paperColor.isDarkPaper || (contentMatchesTheme && isDarkUI)
        let bgRGBA = (contentMatchesTheme && isDarkUI && !document.paperColor.isDarkPaper)
            ? ColorRGBA(hex: "#14161A")
            : document.paperColor.lightColor

        ZStack(alignment: .topLeading) {
            Color(rgba: bgRGBA)

            if let pdfBackgroundImage {
                Image(uiImage: pdfBackgroundImage)
                    .resizable()
                    .scaledToFill()
            }

            Canvas { ctx, size in
                let hasPDF = document.pages.indices.contains(pageIndex) && document.pages[pageIndex].pdfAssetFilename != nil

                // 1. Subtle paper pattern when no opaque PDF covers the page
                if !hasPDF && document.paperPattern != .blank {
                    let step = CGFloat(24.0) * scale
                    let dotCol = Color(rgba: document.paperColor.patternColor)
                    if step >= 6 {
                        var y = step
                        while y < size.height {
                            var x = step
                            while x < size.width {
                                ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(dotCol))
                                x += step
                            }
                            y += step
                        }
                    }
                }

                // 2. Embedded images on this page
                for imgObj in document.images where imgObj.pageIndex == pageIndex || imgObj.rect.intersects(pageRect) {
                    let url = PDFAndExportManager.resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                    if let uiImg = PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 900.0) {
                        let dst = CGRect(
                            x: CGFloat(imgObj.rect.x - pageRect.x) * scale,
                            y: CGFloat(imgObj.rect.y - pageRect.y) * scale,
                            width: CGFloat(imgObj.rect.width) * scale,
                            height: CGFloat(imgObj.rect.height) * scale
                        )
                        ctx.draw(Image(uiImage: uiImg), in: dst)
                    }
                }

                // 3. Committed strokes on this page (per-segment width preserves true handwritten weight)
                for stroke in document.strokes where stroke.pageIndex == pageIndex || stroke.bounds.intersects(pageRect) {
                    let col = stroke.displayColor(
                        isDarkPaper: isDarkPaper,
                        contentMatchesTheme: contentMatchesTheme,
                        isNativeDarkPaper: isDarkPaper,
                        isPDFPage: hasPDF
                    )
                    let strokeColor = Color(rgba: col)
                    if stroke.tool == .highlighter {
                        var path = Path()
                        for seg in stroke.segments {
                            path.move(to: CGPoint(x: CGFloat(seg.p0.x - pageRect.x) * scale, y: CGFloat(seg.p0.y - pageRect.y) * scale))
                            path.addCurve(
                                to: CGPoint(x: CGFloat(seg.p1.x - pageRect.x) * scale, y: CGFloat(seg.p1.y - pageRect.y) * scale),
                                control1: CGPoint(x: CGFloat(seg.cp1.x - pageRect.x) * scale, y: CGFloat(seg.cp1.y - pageRect.y) * scale),
                                control2: CGPoint(x: CGFloat(seg.cp2.x - pageRect.x) * scale, y: CGFloat(seg.cp2.y - pageRect.y) * scale)
                            )
                        }
                        ctx.stroke(
                            path,
                            with: .color(strokeColor),
                            style: StrokeStyle(lineWidth: max(1.0, CGFloat(stroke.baseWidth) * scale), lineCap: .round, lineJoin: .round)
                        )
                    } else {
                        for seg in stroke.segments {
                            var segPath = Path()
                            segPath.move(to: CGPoint(x: CGFloat(seg.p0.x - pageRect.x) * scale, y: CGFloat(seg.p0.y - pageRect.y) * scale))
                            segPath.addCurve(
                                to: CGPoint(x: CGFloat(seg.p1.x - pageRect.x) * scale, y: CGFloat(seg.p1.y - pageRect.y) * scale),
                                control1: CGPoint(x: CGFloat(seg.cp1.x - pageRect.x) * scale, y: CGFloat(seg.cp1.y - pageRect.y) * scale),
                                control2: CGPoint(x: CGFloat(seg.cp2.x - pageRect.x) * scale, y: CGFloat(seg.cp2.y - pageRect.y) * scale)
                            )
                            let rawSegWidth = (seg.width0 + seg.width1) * 0.5
                            let effectiveWidth = (rawSegWidth.isFinite && rawSegWidth > 0) ? min(rawSegWidth, stroke.baseWidth) : stroke.baseWidth
                            ctx.stroke(
                                segPath,
                                with: .color(strokeColor),
                                style: StrokeStyle(lineWidth: max(0.5, CGFloat(effectiveWidth) * scale), lineCap: .round, lineJoin: .round)
                            )
                        }
                    }
                }

                // 4. Text boxes on this page
                for box in document.textBoxes where box.pageIndex == pageIndex || box.rect.intersects(pageRect) {
                    let bx = CGFloat(box.rect.x - pageRect.x) * scale
                    let by = CGFloat(box.rect.y - pageRect.y) * scale
                    let bw = max(40, CGFloat(box.rect.width) * scale)
                    let col = box.displayColor(isDarkPaper: isDarkPaper, contentMatchesTheme: contentMatchesTheme)
                    let resolved = ctx.resolve(
                        Text(box.text)
                            .font(.system(size: max(8, CGFloat(box.fontSize) * scale)))
                            .foregroundColor(Color(rgba: col))
                    )
                    ctx.draw(
                        resolved,
                        in: CGRect(x: bx, y: by, width: bw, height: max(24, CGFloat(box.rect.height) * scale))
                    )
                }

                // 5. Live in-flight draft stroke
                if draftPoints.count >= 2 && draftTool == .highlighter {
                    var draftPath = Path()
                    draftPath.move(to: CGPoint(x: CGFloat(draftPoints[0].x - pageRect.x) * scale, y: CGFloat(draftPoints[0].y - pageRect.y) * scale))
                    for pt in draftPoints.dropFirst() {
                        draftPath.addLine(to: CGPoint(x: CGFloat(pt.x - pageRect.x) * scale, y: CGFloat(pt.y - pageRect.y) * scale))
                    }
                    ctx.stroke(
                        draftPath,
                        with: .color(Color(red: 1.0, green: 0.90, blue: 0.25).opacity(0.45)),
                        style: StrokeStyle(lineWidth: 18.0 * scale, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .onAppear { loadPDFPageBitmapIfNeeded() }
    }

    private func loadPDFPageBitmapIfNeeded() {
        guard document.pages.indices.contains(pageIndex),
              let filename = document.pages[pageIndex].pdfAssetFilename,
              let pdfIdx = document.pages[pageIndex].pdfPageIndex else { return }
        let pdfURL = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
        let targetW = max(600.0, pageRect.width * 1.5)
        let targetAspect = max(0.1, pageRect.height / max(1.0, pageRect.width))
        DispatchQueue.global(qos: .userInitiated).async {
            let renderW = CGFloat(targetW)
            let renderH = renderW * CGFloat(targetAspect)
            let targetRect = CGRect(x: 0, y: 0, width: renderW, height: renderH)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            var didDraw = false
            let rendered = UIGraphicsImageRenderer(size: targetRect.size, format: format).image { ctx in
                // Serialized pipeline gate keeps background rendering off the main-thread
                // `PDFView`'s shared `PDFDocument` instance.
                didDraw = VeritasThumbnailPipeline.shared.drawPDFPage(
                    at: pdfURL,
                    pageIndex: pdfIdx,
                    in: ctx.cgContext,
                    targetRect: targetRect,
                    fillWhiteBackground: true
                )
            }
            guard didDraw else { return }
            DispatchQueue.main.async {
                self.pdfBackgroundImage = rendered
            }
        }
    }
}

// MARK: - Asynchronous Cached Note Thumbnail Loader (Zero Main-Thread Lag)

final class ThumbnailMemoryCache: @unchecked Sendable {
    static let shared = ThumbnailMemoryCache()
    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    /// Keys per note, most-recently-stored last, so a stale stand-in can be served
    /// (stale-while-revalidate) until a fresh render lands.
    private var keysByNote: [UUID: [String]] = [:]
    private var memoryObserver: (any NSObjectProtocol)?

    private init() {
        cache.countLimit = 300
        cache.totalCostLimit = 80 * 1_048_576
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    /// Any still-cached image for `noteID` (the most recent one), used as a
    /// stale stand-in while a newer render is revalidated.
    func latestImage(for noteID: UUID) -> UIImage? {
        lock.lock()
        let keys = keysByNote[noteID] ?? []
        lock.unlock()
        for key in keys.reversed() {
            if let img = cache.object(forKey: key as NSString) { return img }
        }
        return nil
    }

    func store(_ img: UIImage, for key: String, noteID: UUID) {
        let cost = Int(img.size.width * img.scale * img.size.height * img.scale * 4)
        cache.setObject(img, forKey: key as NSString, cost: cost)
        lock.lock()
        var keys = keysByNote[noteID] ?? []
        keys.removeAll { $0 == key }
        keys.append(key)
        if keys.count > 8 { keys.removeFirst(keys.count - 8) }
        keysByNote[noteID] = keys
        lock.unlock()
    }

    /// Drops every cached variant for `noteID` except the freshly-rendered `key`.
    func prune(noteID: UUID, keeping key: String) {
        lock.lock()
        let stale = (keysByNote[noteID] ?? []).filter { $0 != key }
        keysByNote[noteID] = [key]
        lock.unlock()
        for k in stale { cache.removeObject(forKey: k as NSString) }
    }

    func invalidate(noteID: UUID) {
        lock.lock()
        let keys = keysByNote.removeValue(forKey: noteID) ?? []
        lock.unlock()
        for k in keys {
            cache.removeObject(forKey: k as NSString)
        }
    }

    func removeAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByNote.removeAll()
        lock.unlock()
    }
}

/// Cheap, lock-guarded flag bridging Swift Concurrency cancellation into the bounded
/// `OperationQueue` (whose operations cannot observe `Task.isCancelled` directly).
final class ThumbnailCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

/// Library thumbnail cache keying, pre-warming (stale-while-revalidate), and background
/// backfill. The drawing itself stays on `CachedNoteThumbnailView`.
enum VeritasLibraryThumbnailRenderer {
    /// Bump when the thumbnail drawing code changes so cached PNGs invalidate.
    static let renderVersion = 3

    static func cacheKey(for card: NoteCardSummary, contentMatchesTheme: Bool) -> String {
        let modMs = Int64((card.modifiedAt.timeIntervalSince1970 * 1000.0).rounded())
        return "\(card.id.uuidString)_\(modMs)_\(themeVariantTag(for: card, contentMatchesTheme: contentMatchesTheme))_v\(renderVersion)"
    }

    static func themeVariantTag(for card: NoteCardSummary, contentMatchesTheme: Bool) -> String {
        let coverSignature: String
        if let c = card.coverSpec {
            coverSignature = "\(c.style.rawValue)_\(c.cloth.rawValue)_\(c.primaryInk.rawValue)_\(c.secondaryInk.rawValue)_\(c.seed)_\(c.customImageFilename ?? "")"
        } else {
            coverSignature = "none"
        }
        let docsVersion = card.isTextDocument ? "_docs2" : ""
        return "\(card.paperColor.rawValue)_\(coverSignature)_\(contentMatchesTheme ? "a" : "r")\(docsVersion)"
    }

    /// Short, filesystem-safe, deterministic disk variant for the full cache key.
    /// The key (and therefore the file name) folds in `modifiedAt`, so a present
    /// file is always the fresh one — no modification-date comparison needed.
    static func diskVariant(forKey key: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return "t\(String(hash, radix: 16))"
    }

    /// Deletes every disk thumbnail for `noteID` except `keeping`. A file modified
    /// **after** `keeping` (a newer render that finished first) is left alone so a
    /// cancelled older render can never clobber the freshest thumbnail.
    static func pruneStaleDiskThumbnails(noteID: UUID, keeping: URL, store: VeritasLibraryStore) {
        let prefix = noteID.uuidString
        let keep = keeping.lastPathComponent
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let keepDate = (try? keeping.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: store.thumbnailsDirectory,
            includingPropertiesForKeys: Array(keys)
        ) else { return }
        for file in files where file.lastPathComponent.hasPrefix(prefix) && file.lastPathComponent != keep {
            let fileDate = (try? file.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            if fileDate > keepDate { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Renders and caches a note's thumbnail off the main thread **without clearing the
    /// existing one first** (stale-while-revalidate). Memory is overwritten and the new
    /// disk file is written atomically, and only then are stale variants pruned.
    @discardableResult
    static func warm(
        document: VeritasDocument,
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool,
        priority: VeritasThumbnailPriority = .normal
    ) async -> UIImage? {
        let card = NoteCardSummary(from: document)
        let key = cacheKey(for: card, contentMatchesTheme: contentMatchesTheme)
        if let hit = ThumbnailMemoryCache.shared.image(for: key) { return hit }

        let noteID = card.id
        let thumbURL = store.thumbnailURL(for: noteID, variant: diskVariant(forKey: key))
        let storeRef = store
        let matchesTheme = contentMatchesTheme
        let docSnapshot = document
        let flag = ThumbnailCancellationFlag()

        return await withTaskCancellationHandler {
            await VeritasThumbnailPipeline.shared.enqueueRender(
                key: "lib|\(key)",
                priority: priority,
                isCancelled: { flag.isCancelled }
            ) {
                if let hit = ThumbnailMemoryCache.shared.image(for: key) { return hit }
                let rendered = CachedNoteThumbnailView.renderThumbnailImage(
                    doc: docSnapshot,
                    store: storeRef,
                    contentMatchesTheme: matchesTheme
                )
                // If this pre-warm was cancelled (coalesced away or the editor opened),
                // don't overwrite/prune a possibly-fresher cache entry.
                if flag.isCancelled { return rendered }
                // Overwrite memory + write the new disk file BEFORE pruning stale variants
                // so a card never flashes a spinner on save/close.
                ThumbnailMemoryCache.shared.store(rendered, for: key, noteID: noteID)
                if let png = rendered.pngData() {
                    try? png.write(to: thumbURL, options: .atomic)
                }
                pruneStaleDiskThumbnails(noteID: noteID, keeping: thumbURL, store: storeRef)
                ThumbnailMemoryCache.shared.prune(noteID: noteID, keeping: key)
                return rendered
            }
        } onCancel: {
            flag.cancel()
        }
    }

    /// Low-priority launch backfill: renders disk thumbnails for active notes that have no
    /// fresh one yet. Runs off the main actor and yields the moment its task is cancelled
    /// (e.g. when a note editor opens and the library view goes away).
    static func backfill(
        summaries: [NoteCardSummary],
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool
    ) async {
        // Let the visible grid claim render slots first.
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        for summary in summaries {
            guard !Task.isCancelled else { return }
            let key = cacheKey(for: summary, contentMatchesTheme: contentMatchesTheme)
            if ThumbnailMemoryCache.shared.image(for: key) != nil { continue }
            let url = store.thumbnailURL(for: summary.id, variant: diskVariant(forKey: key))
            if FileManager.default.fileExists(atPath: url.path) { continue }
            guard let doc = try? store.loadDocument(id: summary.id) else { continue }
            guard !Task.isCancelled else { return }
            _ = await warm(
                document: doc,
                store: store,
                contentMatchesTheme: contentMatchesTheme,
                priority: .background
            )
        }
    }
}

/// Coalesces thumbnail pre-warms triggered by saves so a burst of edits plus the final
/// close produces at most one idle render and one immediate close render.
final class LibraryThumbnailWarmScheduler: @unchecked Sendable {
    static let shared = LibraryThumbnailWarmScheduler()
    private let lock = NSLock()
    private var pending: Task<Void, Never>?

    private init() {}

    /// Coalesced idle warm for debounced saves.
    func scheduleIdleWarm(
        document: VeritasDocument,
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool,
        delay: TimeInterval = 1.2
    ) {
        let storeRef = store
        let docSnapshot = document
        let matchesTheme = contentMatchesTheme
        lock.lock()
        pending?.cancel()
        pending = Task(priority: .utility) {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            if Task.isCancelled { return }
            _ = await VeritasLibraryThumbnailRenderer.warm(
                document: docSnapshot,
                store: storeRef,
                contentMatchesTheme: matchesTheme,
                priority: .background
            )
        }
        lock.unlock()
    }

    /// Immediate warm for editor close / final save.
    func warmNow(
        document: VeritasDocument,
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool
    ) {
        let storeRef = store
        let docSnapshot = document
        let matchesTheme = contentMatchesTheme
        lock.lock()
        pending?.cancel()
        pending = Task(priority: .userInitiated) {
            _ = await VeritasLibraryThumbnailRenderer.warm(
                document: docSnapshot,
                store: storeRef,
                contentMatchesTheme: matchesTheme,
                priority: .userInitiated
            )
        }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        pending?.cancel()
        pending = nil
        lock.unlock()
    }
}

struct CachedNoteThumbnailView: View {
    let card: NoteCardSummary
    let store: VeritasLibraryStore
    let contentMatchesTheme: Bool

    @State private var renderedImage: UIImage?
    @State private var renderedCacheKey: String = ""
    @State private var loadFailed = false

    private var cacheKey: String {
        VeritasLibraryThumbnailRenderer.cacheKey(for: card, contentMatchesTheme: contentMatchesTheme)
    }

    init(card: NoteCardSummary, store: VeritasLibraryStore, contentMatchesTheme: Bool) {
        self.card = card
        self.store = store
        self.contentMatchesTheme = contentMatchesTheme
        // Memory-cache only: no main-thread disk I/O on first render.
        let key = VeritasLibraryThumbnailRenderer.cacheKey(for: card, contentMatchesTheme: contentMatchesTheme)
        if let mem = ThumbnailMemoryCache.shared.image(for: key) {
            _renderedImage = State(initialValue: mem)
            _renderedCacheKey = State(initialValue: key)
        } else {
            // Stale stand-in (if any) so a fresh key never blanks the card on first paint.
            _renderedImage = State(initialValue: ThumbnailMemoryCache.shared.latestImage(for: card.id))
            _renderedCacheKey = State(initialValue: "")
        }
        _loadFailed = State(initialValue: false)
    }

    /// Fresh image when we have it, otherwise the previous one stands in
    /// (stale-while-revalidate) so a save/close never flashes a spinner.
    private var currentCachedImage: UIImage? {
        if let renderedImage, renderedCacheKey == cacheKey {
            return renderedImage
        }
        if let mem = ThumbnailMemoryCache.shared.image(for: cacheKey) {
            return mem
        }
        return renderedImage
    }

    var body: some View {
        Group {
            if let img = currentCachedImage {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if loadFailed {
                VStack(spacing: 6) {
                    Image(systemName: card.isWhiteboard ? "scribble.variable" : "doc.text")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color(rgba: card.paperColor.patternColor).opacity(0.9))
                    Text(card.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Static placeholder (the paper backdrop already sits behind this view);
                // deliberately not a `ProgressView`, so nothing spins indefinitely.
                Color.clear
            }
        }
        .task(id: cacheKey) {
            await loadOrRenderThumbnail()
        }
    }

    private func loadOrRenderThumbnail() async {
        loadFailed = false
        let key = cacheKey
        if let mem = ThumbnailMemoryCache.shared.image(for: key) {
            renderedCacheKey = key
            renderedImage = mem
            return
        }

        let thumbURL = store.thumbnailURL(for: card.id, variant: VeritasLibraryThumbnailRenderer.diskVariant(forKey: key))
        let noteID = card.id
        let cardSnapshot = card
        let storeRef = store
        let matchesTheme = contentMatchesTheme
        let flag = ThumbnailCancellationFlag()

        let img: UIImage? = await withTaskCancellationHandler {
            await VeritasThumbnailPipeline.shared.enqueueRender(
                key: "lib|\(key)",
                priority: .userInitiated,
                isCancelled: { flag.isCancelled }
            ) {
                // Re-check memory inside bounded queue in case an earlier operation just populated it.
                if let hit = ThumbnailMemoryCache.shared.image(for: key) {
                    return hit
                }
                // Disk fast path: the file name encodes `modifiedAt`, so presence == freshness.
                if let diskImg = PDFAndExportManager.downsampledImage(at: thumbURL, maxPixelEdge: 600.0) {
                    ThumbnailMemoryCache.shared.store(diskImg, for: key, noteID: noteID)
                    return diskImg
                }
                var loadedDoc = try? storeRef.loadDocument(id: noteID)
                if loadedDoc == nil {
                    Thread.sleep(forTimeInterval: 0.12)
                    loadedDoc = try? storeRef.loadDocument(id: noteID)
                }
                let rendered: UIImage
                if let doc = loadedDoc {
                    rendered = CachedNoteThumbnailView.renderThumbnailImage(doc: doc, store: storeRef, contentMatchesTheme: matchesTheme)
                    if let png = rendered.pngData() {
                        try? png.write(to: thumbURL, options: .atomic)
                    }
                } else {
                    rendered = CachedNoteThumbnailView.renderSummaryFallbackThumbnail(card: cardSnapshot, store: storeRef)
                }
                ThumbnailMemoryCache.shared.store(rendered, for: key, noteID: noteID)
                return rendered
            }
        } onCancel: {
            flag.cancel()
        }

        if let img {
            renderedCacheKey = key
            renderedImage = img
        } else {
            loadFailed = true
        }
    }

    nonisolated static func renderSummaryFallbackThumbnail(
        card: NoteCardSummary,
        store: VeritasLibraryStore
    ) -> UIImage {
        let size = CGSize(width: 280, height: 200)
        if let cover = card.coverSpec {
            let customImg: UIImage? = cover.customImageFilename.flatMap {
                PDFAndExportManager.cachedDownsampledImage(at: store.resolveAssetURL(filename: $0, noteID: card.id), maxPixelEdge: 900.0)
            }
            return VeritasCoverRenderer.render(
                spec: cover,
                title: card.title,
                notebookID: card.id,
                customCoverImage: customImg,
                size: size,
                scale: 2.0
            )
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(rgba: card.paperColor.lightColor).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let isDark = card.paperColor.isDarkPaper
            let textCol = isDark ? UIColor(white: 0.9, alpha: 1) : UIColor(white: 0.15, alpha: 1)
            (card.title as NSString).draw(
                in: CGRect(x: 18, y: 18, width: size.width - 36, height: 48),
                withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: textCol]
            )
        }
    }

    // Keep the saved path, nib and partial-erase mask. Render one bounded
    // thumbnail-sized batch rather than one document-sized bitmap per stroke.
    nonisolated static func drawNativeThumbnail(_ strokes: [InkStroke], size: CGSize,
        origin: CGPoint, scale: Double, dark: Bool, themed: Bool, pdf: Bool) -> Set<UUID> {
        var ids = Set<UUID>()
        var paths = [PKStroke]()
        let placement = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x, ty: origin.y)
        for stroke in strokes {
            guard stroke.dashPattern == .solid, let payload = stroke.nativeInk,
                  let edit = NativeInkPlacement(payload, segments: stroke.segments),
                  let drawing = try? PKDrawing(data: payload.data), drawing.strokes.count == 1,
                  var path = drawing.strokes.first else { continue }
            let transform = CGAffineTransform(a: edit.a, b: edit.b, c: edit.c, d: edit.d, tx: edit.tx, ty: edit.ty)
            path.transform = path.transform.concatenating(transform).concatenating(placement)
            let color = stroke.displayColor(isDarkPaper: dark, contentMatchesTheme: themed,
                                            isNativeDarkPaper: dark, isPDFPage: pdf)
            path.ink = PKInk(path.ink.inkType, color: UIColor(rgba: color))
            paths.append(path)
            ids.insert(stroke.id)
        }
        if !paths.isEmpty {
            let rect = CGRect(origin: .zero, size: size)
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                PKDrawing(strokes: paths).image(from: rect, scale: 2).draw(in: rect)
            }
        }
        return ids
    }

    /// Full-canvas overview for Infinite Canvas notes.
    @discardableResult
    nonisolated static func drawWhiteboardOverview(
        doc: VeritasDocument,
        cg: CGContext,
        size: CGSize,
        store: VeritasLibraryStore,
        isPaperDark: Bool,
        contentMatchesTheme: Bool,
        privateOwner: UUID? = nil
    ) -> Bool {
        var complete = true
        // 1. Union bounds across every element on the canvas (including rotated shapes,
        //    connectors, tables, mind maps, tapes, pins, and PDF pages).
        guard let bounds = DocsPrivateBoardRules.contentBounds(in: doc, padding: 32.0) else { return false }

        let scale = min(
            Double(size.width) / max(bounds.width, 60.0),
            Double(size.height) / max(bounds.height, 60.0)
        )
        let offsetX = (Double(size.width) - bounds.width * scale) * 0.5
        let offsetY = (Double(size.height) - bounds.height * scale) * 0.5
        func pt(_ p: Vec2) -> CGPoint {
            CGPoint(x: offsetX + (p.x - bounds.x) * scale, y: offsetY + (p.y - bounds.y) * scale)
        }
        func rect(_ r: RectD) -> CGRect {
            CGRect(
                x: offsetX + (r.x - bounds.x) * scale,
                y: offsetY + (r.y - bounds.y) * scale,
                width: max(1, r.width * scale),
                height: max(1, r.height * scale)
            )
        }

        // 2. Imported PDF pages: white card with crisp scaled vector content.
        let assetDir = store.assetDirectory(for: privateOwner ?? doc.id)
        for pg in doc.pages where pg.pdfAssetFilename != nil {
            let pageRect = rect(RectD(x: pg.originX ?? 0.0, y: pg.originY ?? 0.0, width: pg.width, height: pg.height))
            cg.saveGState()
            UIColor.white.setFill()
            cg.fill(pageRect)
            if let name = pg.pdfAssetFilename, let idx = pg.pdfPageIndex {
                let rendered = VeritasThumbnailPipeline.shared.drawPDFPage(
                    at: store.resolveAssetURL(filename: name, noteID: privateOwner ?? doc.id),
                    pageIndex: idx,
                    in: cg,
                    targetRect: pageRect,
                    fillWhiteBackground: false
                )
                if !rendered { complete = false }
            } else { complete = false }
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.12).cgColor)
            cg.setLineWidth(1)
            cg.stroke(pageRect)
            cg.restoreGState()
        }

        // 3. Embedded photos & scans.
        for im in doc.images {
            if privateOwner != nil {
                // A cached thumbnail cannot prove the current referenced bytes still exist.
                guard let url = DocsExportFiles.localAsset(im.assetFilename, directory: assetDir),
                      let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
                      (try? PDFAndExportManager.validateAsset(im.assetFilename, bytes: bytes)) != nil,
                      let image = PDFAndExportManager.downsampledImage(data: bytes, maxPixelEdge: 900)
                else { complete = false; continue }
                image.draw(in: rect(im.rect))
            } else {
                let url = PDFAndExportManager.resolveAssetURL(filename: im.assetFilename, assetDirectory: assetDir)
                PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 900)?.draw(in: rect(im.rect))
            }
        }

        // 4. Shapes & connectors.
        for sh in doc.shapes {
            let strokeColor = UIColor(rgba: sh.strokeColor)
            if sh.isConnectorLike {
                let route: [Vec2]
                if sh.kind == .orthogonalArrow {
                    route = UniversalConnectorHelper.orthogonalRoute(for: sh)
                } else {
                    let s = sh.lineStart ?? Vec2(sh.rect.x, sh.rect.y)
                    let e = sh.lineEnd ?? Vec2(sh.rect.maxX, sh.rect.maxY)
                    route = [s, e]
                }
                guard route.count >= 2 else { continue }
                let cgPoints = route.map { pt($0) }
                cg.setStrokeColor(strokeColor.cgColor)
                cg.setLineWidth(max(0.8, CGFloat(sh.strokeWidth * scale)))
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.beginPath()
                cg.move(to: cgPoints[0])
                for p in cgPoints.dropFirst() { cg.addLine(to: p) }
                if (sh.kind == .arrow || sh.kind == .orthogonalArrow), cgPoints.count >= 2 {
                    let a = cgPoints[cgPoints.count - 2]
                    let b = cgPoints[cgPoints.count - 1]
                    let dx = b.x - a.x
                    let dy = b.y - a.y
                    let len = hypot(dx, dy)
                    if len > 1 {
                        let ang = atan2(dy, dx)
                        let head = min(max(3, CGFloat(sh.strokeWidth * scale) * 3.4), len * 0.45)
                        cg.move(to: CGPoint(x: b.x - head * cos(ang - 0.52), y: b.y - head * sin(ang - 0.52)))
                        cg.addLine(to: b)
                        cg.addLine(to: CGPoint(x: b.x - head * cos(ang + 0.52), y: b.y - head * sin(ang + 0.52)))
                    }
                }
                cg.strokePath()
                continue
            }
            let r = rect(sh.rect)
            cg.saveGState()
            if sh.rotation != 0, sh.rotation.isFinite {
                cg.translateBy(x: r.midX, y: r.midY)
                cg.rotate(by: CGFloat(sh.rotation))
                let local = CGRect(x: -r.width * 0.5, y: -r.height * 0.5, width: r.width, height: r.height)
                if let fill = sh.fillColor {
                    cg.setFillColor(UIColor(rgba: fill).cgColor)
                    if sh.kind == .circle { cg.fillEllipse(in: local) } else { cg.fill(local) }
                }
                cg.setStrokeColor(strokeColor.cgColor)
                cg.setLineWidth(max(0.8, CGFloat(sh.strokeWidth * scale)))
                if sh.kind == .circle { cg.strokeEllipse(in: local) } else { cg.stroke(local) }
            } else {
                if let fill = sh.fillColor {
                    cg.setFillColor(UIColor(rgba: fill).cgColor)
                    if sh.kind == .circle { cg.fillEllipse(in: r) } else { cg.fill(r) }
                }
                cg.setStrokeColor(strokeColor.cgColor)
                cg.setLineWidth(max(0.8, CGFloat(sh.strokeWidth * scale)))
                if sh.kind == .circle { cg.strokeEllipse(in: r) } else { cg.stroke(r) }
            }
            cg.restoreGState()
        }

        // 4b. Tables & mind maps as miniature cards/nodes.
        for table in doc.tables {
            let r = rect(table.rect)
            cg.saveGState()
            if table.rotation != 0, table.rotation.isFinite {
                cg.translateBy(x: r.midX, y: r.midY)
                cg.rotate(by: CGFloat(table.rotation))
                let local = CGRect(x: -r.width * 0.5, y: -r.height * 0.5, width: r.width, height: r.height)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.75).cgColor)
                cg.fill(local)
                cg.setStrokeColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                cg.setLineWidth(0.8)
                cg.stroke(local)
            } else {
                cg.setFillColor(UIColor.white.withAlphaComponent(0.75).cgColor)
                cg.fill(r)
                cg.setStrokeColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                cg.setLineWidth(0.8)
                cg.stroke(r)
            }
            cg.restoreGState()
        }
        for map in doc.mindMaps {
            for node in map.nodes {
                let c = pt(node.position)
                let w = max(8, CGFloat(128.0 * scale))
                let h = max(4, CGFloat(44.0 * scale))
                let nr = CGRect(x: c.x - w * 0.5, y: c.y - h * 0.5, width: w, height: h)
                cg.setFillColor(UIColor(rgba: node.color).withAlphaComponent(0.22).cgColor)
                cg.fill(nr)
                cg.setStrokeColor(UIColor(rgba: node.color).cgColor)
                cg.setLineWidth(0.8)
                cg.stroke(nr)
            }
        }

        // 5. Text boxes as light cards.
        for b in doc.textBoxes {
            let r = rect(b.rect)
            cg.setFillColor(UIColor.white.withAlphaComponent(0.7).cgColor)
            cg.fill(r)
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.14).cgColor)
            cg.setLineWidth(0.8)
            cg.stroke(r)
        }

        // 6. Stickers & media embeds as subtle accent cards.
        for st in doc.stickers {
            let r = rect(st.rect)
            cg.setFillColor(UIColor.black.withAlphaComponent(0.08).cgColor)
            cg.fill(r)
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.12).cgColor)
            cg.setLineWidth(0.8)
            cg.stroke(r)
        }
        for m in doc.mediaEmbeds {
            let r = rect(m.rect)
            cg.setFillColor(UIColor.black.withAlphaComponent(0.08).cgColor)
            cg.fill(r)
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.12).cgColor)
            cg.setLineWidth(0.8)
            cg.stroke(r)
        }

        // 7. Tapes as thick translucent strips.
        for t in doc.tapes {
            let pts = t.pathPoints.map { pt($0) }
            guard pts.count >= 2 else { continue }
            cg.setStrokeColor(UIColor(rgba: t.color).cgColor)
            cg.setLineWidth(max(2, CGFloat(t.thickness * scale)))
            cg.setLineCap(.round)
            cg.move(to: pts[0])
            for p in pts.dropFirst() { cg.addLine(to: p) }
            cg.strokePath()
        }

        // 8. Ink strokes (prefix cap keeps huge whiteboards responsive).
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        let visibleInk = Array(doc.strokes.prefix(900))
        let nativeIDs = drawNativeThumbnail(visibleInk, size: size, origin: pt(Vec2(0, 0)),
            scale: scale, dark: isPaperDark, themed: contentMatchesTheme, pdf: false)
        for s in visibleInk where !nativeIDs.contains(s.id) {
            let col = s.displayColor(
                isDarkPaper: isPaperDark,
                contentMatchesTheme: contentMatchesTheme,
                isNativeDarkPaper: isPaperDark,
                isPDFPage: false
            )
            cg.setStrokeColor(UIColor(rgba: col).cgColor)
            cg.setLineWidth(max(0.8, CGFloat(s.baseWidth * scale)))
            for seg in s.segments {
                cg.move(to: pt(seg.p0))
                cg.addCurve(
                    to: pt(seg.p1),
                    control1: pt(seg.cp1),
                    control2: pt(seg.cp2)
                )
            }
            cg.strokePath()
        }
        return complete
    }

    nonisolated static func renderThumbnailImage(
        doc: VeritasDocument,
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool
    ) -> UIImage {
        let size = CGSize(width: 280, height: 200)
        if let cover = doc.coverSpec {
            if cover.style == .cloth || cover.style == .print {
                return VeritasCoverRenderer.render(
                    spec: cover,
                    title: doc.title,
                    notebookID: doc.id,
                    size: size,
                    scale: 2.0
                )
            } else if cover.style == .firstPage {
                // Render the note's first page content, then wrap it with the cover's cloth spine.
                var pageDoc = doc
                pageDoc.coverSpec = nil
                let pageImage = renderThumbnailImage(doc: pageDoc, store: store, contentMatchesTheme: contentMatchesTheme)
                return VeritasCoverRenderer.render(
                    spec: cover,
                    title: doc.title,
                    notebookID: doc.id,
                    firstPageImage: pageImage.cgImage,
                    size: size,
                    scale: 2.0
                )
            } else if cover.style == .customImage {
                let customImg: UIImage? = cover.customImageFilename.flatMap {
                    let url = store.resolveAssetURL(filename: $0, noteID: doc.id)
                    return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 900.0)
                }
                return VeritasCoverRenderer.render(
                    spec: cover,
                    title: doc.title,
                    notebookID: doc.id,
                    customCoverImage: customImg,
                    size: size,
                    scale: 2.0
                )
            }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            let isPaperDark = doc.paperColor.isDarkPaper
            let bgColor = UIColor(rgba: doc.paperColor.lightColor)
            bgColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            if doc.layoutMode == .textDocument {
                DocsLibraryPreview.draw(doc, in: cg, size: size, store: store)
                return
            }

            // Infinite Canvas notes: full overview of the ENTIRE canvas zoomed
            // out — every element across all pages, fitted to the card.
            // (Pages/Text notes fall through and render only the first page.)
            if doc.layoutMode == .whiteboard {
                drawWhiteboardOverview(
                    doc: doc,
                    cg: cg,
                    size: size,
                    store: store,
                    isPaperDark: isPaperDark,
                    contentMatchesTheme: contentMatchesTheme
                )
                return
            }

            // 1. If note has an imported PDF page 0, draw it crisply via serialized PDFKit gate
            if let page0 = doc.pages.first,
               let pdfName = page0.pdfAssetFilename,
               let pdfIdx = page0.pdfPageIndex,
               VeritasThumbnailPipeline.shared.drawPDFPage(
                   at: store.resolveAssetURL(filename: pdfName, noteID: doc.id),
                   pageIndex: pdfIdx,
                   in: cg,
                   targetRect: CGRect(origin: .zero, size: size),
                   fillWhiteBackground: true
               ) {
            } else if doc.paperPattern != .blank {
                // Draw subtle template lines/dots matching the note's own paper theme
                let patCol = UIColor(rgba: doc.paperColor.patternColor)
                cg.saveGState()
                cg.setStrokeColor(patCol.cgColor)
                cg.setFillColor(patCol.cgColor)
                cg.setLineWidth(0.5)
                switch doc.paperPattern {
                case .dotsSmall, .dotsMedium:
                    let step: CGFloat = doc.paperPattern == .dotsSmall ? 14 : 20
                    for y in stride(from: step, to: size.height, by: step) {
                        for x in stride(from: step, to: size.width, by: step) {
                            cg.fillEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
                        }
                    }
                case .gridSmall, .gridEngineering, .isometric:
                    let step: CGFloat = 18
                    for x in stride(from: step, to: size.width, by: step) {
                        cg.move(to: CGPoint(x: x, y: 0))
                        cg.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: step, to: size.height, by: step) {
                        cg.move(to: CGPoint(x: 0, y: y))
                        cg.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    cg.strokePath()
                default:
                    let step: CGFloat = 18
                    for y in stride(from: step, to: size.height, by: step) {
                        cg.move(to: CGPoint(x: 0, y: y))
                        cg.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    cg.strokePath()
                }
                cg.restoreGState()
            }

            // 2. Render first ~250 strokes fitted into thumbnail box cleanly (supports whiteboards & large coordinates!)
            let pageStrokes = Array(doc.strokes.filter { $0.pageIndex == 0 }.prefix(250))

            let originX: Double
            let originY: Double
            let scale: Double
            if doc.layoutMode == .whiteboard, let first = pageStrokes.first {
                var box = first.bounds
                for s in pageStrokes.dropFirst() { box = box.union(s.bounds) }
                originX = box.x - 16
                originY = box.y - 16
                let sx = Double(size.width) / max(box.width + 32, 60.0)
                let sy = Double(size.height) / max(box.height + 32, 60.0)
                scale = min(sx, sy)
            } else {
                originX = 0
                originY = 0
                let pageW = max(1.0, doc.pages.first?.width ?? 612.0)
                let pageH = max(1.0, doc.pages.first?.height ?? 792.0)
                scale = min(Double(size.width) / pageW, Double(size.height) / pageH)
            }

            let hasPDF0 = doc.pages.first?.pdfAssetFilename != nil

            // 2a. Shapes & connectors on page 0 (shapes-only thumbnails must not be skipped).
            for sh in doc.shapes where sh.pageIndex == 0 {
                let strokeCol = hasPDF0 ? sh.strokeColor : sh.displayStrokeColor(isDarkPaper: isPaperDark, contentMatchesTheme: true)
                if sh.isConnectorLike {
                    let route = sh.kind == .orthogonalArrow
                        ? UniversalConnectorHelper.orthogonalRoute(for: sh)
                        : [sh.lineStart ?? Vec2(sh.rect.x, sh.rect.y), sh.lineEnd ?? Vec2(sh.rect.maxX, sh.rect.maxY)]
                    guard route.count >= 2 else { continue }
                    let pts = route.map { CGPoint(x: ($0.x - originX) * scale, y: ($0.y - originY) * scale) }
                    cg.setStrokeColor(UIColor(rgba: strokeCol).cgColor)
                    cg.setLineWidth(max(0.8, CGFloat(sh.strokeWidth * scale)))
                    cg.setLineCap(.round)
                    cg.setLineJoin(.round)
                    cg.beginPath()
                    cg.move(to: pts[0])
                    for p in pts.dropFirst() { cg.addLine(to: p) }
                    if (sh.kind == .arrow || sh.kind == .orthogonalArrow), pts.count >= 2 {
                        let a = pts[pts.count - 2]
                        let b = pts[pts.count - 1]
                        let dx = b.x - a.x
                        let dy = b.y - a.y
                        let len = hypot(dx, dy)
                        if len > 1 {
                            let ang = atan2(dy, dx)
                            let head = min(max(2.5, CGFloat(sh.strokeWidth * scale) * 3.4), len * 0.45)
                            cg.move(to: CGPoint(x: b.x - head * cos(ang - 0.52), y: b.y - head * sin(ang - 0.52)))
                            cg.addLine(to: b)
                            cg.addLine(to: CGPoint(x: b.x - head * cos(ang + 0.52), y: b.y - head * sin(ang + 0.52)))
                        }
                    }
                    cg.strokePath()
                    continue
                }
                let r = CGRect(
                    x: (sh.rect.x - originX) * scale,
                    y: (sh.rect.y - originY) * scale,
                    width: sh.rect.width * scale,
                    height: sh.rect.height * scale
                )
                if let fill = sh.fillColor {
                    let col = hasPDF0 ? fill : (sh.displayFillColor(isDarkPaper: isPaperDark, contentMatchesTheme: true) ?? fill)
                    cg.setFillColor(UIColor(rgba: col).cgColor)
                    if sh.kind == .circle { cg.fillEllipse(in: r) } else { cg.fill(r) }
                }
                cg.setStrokeColor(UIColor(rgba: strokeCol).cgColor)
                cg.setLineWidth(max(0.8, CGFloat(sh.strokeWidth * scale)))
                if sh.kind == .circle { cg.strokeEllipse(in: r) } else { cg.stroke(r) }
            }

            guard !pageStrokes.isEmpty else { return }
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            let nativeIDs = drawNativeThumbnail(pageStrokes, size: size,
                origin: CGPoint(x: -originX * scale, y: -originY * scale),
                scale: scale, dark: isPaperDark, themed: contentMatchesTheme, pdf: hasPDF0)
            for s in pageStrokes where !nativeIDs.contains(s.id) {
                let col = s.displayColor(
                    isDarkPaper: isPaperDark,
                    contentMatchesTheme: contentMatchesTheme,
                    isNativeDarkPaper: isPaperDark,
                    isPDFPage: hasPDF0
                )
                cg.setStrokeColor(UIColor(rgba: col).cgColor)
                cg.setLineWidth(max(0.8, CGFloat(s.baseWidth * scale)))
                for seg in s.segments {
                    cg.move(to: CGPoint(x: (seg.p0.x - originX) * scale, y: (seg.p0.y - originY) * scale))
                    cg.addCurve(
                        to: CGPoint(x: (seg.p1.x - originX) * scale, y: (seg.p1.y - originY) * scale),
                        control1: CGPoint(x: (seg.cp1.x - originX) * scale, y: (seg.cp1.y - originY) * scale),
                        control2: CGPoint(x: (seg.cp2.x - originX) * scale, y: (seg.cp2.y - originY) * scale)
                    )
                }
                cg.strokePath()
            }
        }
    }
}

private struct LibraryActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - External File Picker (.veritas / .pdf)

private struct UniversalFileImportPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let veritasType = UTType(filenameExtension: "veritas") ?? UTType("com.veritas.notes.veritasnote") ?? .data
        var types: [UTType] = [veritasType, .pdf, .json, .plainText, .rtf]
        types.append(UTType(filenameExtension: "csv") ?? .commaSeparatedText)
        for ext in ["docx", "xlsx", "pptx", "doc", "xls", "ppt"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        if let fb2 = UTType("com.veritas.fictionbook2") { types.append(fb2) }
        if let ebook = UTType("com.veritas.mobipocket") { types.append(ebook) }
        if let epub = UTType("com.veritas.epub") ?? UTType(filenameExtension: "epub") { types.append(epub) }

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }
    }
}
