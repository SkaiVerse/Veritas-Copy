import SwiftUI
import UIKit
import UniformTypeIdentifiers
import DocumentModel

public enum SettingsSection: String, CaseIterable, Identifiable {
    case connectedServices = "Connected Services"
    case appearance = "Appearance"
    case noteEditor = "Note Editor"
    case about = "About"
    case appLogs = "App Logs & Crash Info"
    case recentlyDeleted = "Recently Deleted"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .connectedServices: return "externaldrive.badge.icloud"
        case .appearance: return "paintbrush"
        case .noteEditor: return "square.and.pencil"
        case .about: return "info.circle"
        case .appLogs: return "doc.text.magnifyingglass"
        case .recentlyDeleted: return "trash"
        }
    }
}

/// Split-modal Settings sheet
/// including Sideloadly-safe Files/iCloud Drive/Google Drive folder backup, themes, gestures & 30-day Trash recovery.
public struct SettingsSheetView: View {
    @Binding public var manifest: VeritasLibraryStore.LibraryManifest
    public let store: VeritasLibraryStore
    @ObservedObject public var backupManager: FilesFolderBackupManager
    public let palette: VeritasThemePalette
    public let ocrIndexer: VisionOCRIndexer?
    public let onSaveManifest: () -> Void
    public let onRestoreCompleted: (Int) -> Void
    public let onRecoverDeleted: ([UUID]) -> Void
    public let onPermanentDelete: ([UUID]) -> Void

    @State private var selectedSection: SettingsSection = .appearance
    @State private var showNativeCanvasTest = false
    @AppStorage("nativeNoteCanvas") private var nativeNoteCanvas = true
    @AppStorage("nativeNoteHold") private var nativeNoteHold = true
    @AppStorage(VeritasInputOverlayCenter.fingerKey) private var showFingerTouches = false
    @AppStorage(VeritasInputOverlayCenter.pencilKey) private var showPencilTouches = false
    @AppStorage(VeritasInputOverlayCenter.keysKey) private var showPressedKeys = false
    @State private var selectedTrashIDs: Set<UUID> = []
    @State private var logPreviewText: String = AppLogManager.shared.recentLogText()
    @State private var exportedLogURL: URL?
    @State private var copiedLogsBanner = false
    @State private var pendingBackupExport: (url: URL, count: Int)?
    @State private var pendingCloudBackupShareURL: URL?
    @State private var showRestoreBackupFileSheet = false
    @State private var practicingInk = false
    @State private var showRestoreFolderConflictDialog = false
    @State private var showFolderPicker = false
    @State private var folderRestorePolicy: BackupRestoreConflictPolicy?
    @State private var showLocalBackupChoices = false
    @State private var targetingBackupDrop = false
    @State private var pendingRestoreConflictPolicy: BackupRestoreConflictPolicy = .keepNewer
    @State private var showArchiveConflictDialog = false
    @State private var showSubjectsCleanupConfirm = false
    @State private var showLibraryUsage = false
    @State private var showPermanentDeleteConfirm = false
    @State private var deleteProgressState: (done: Int, total: Int, cleaningUp: Bool)?
    @State private var deleteCancelFlag: VeritasCancellationFlag?
    @State private var activeDeleteTask: Task<Void, Never>?
    @State private var isRebuildingSearchIndex = false
    @State private var searchRebuildProgress: (done: Int, total: Int)?
    @State private var searchIndexToast: String?
    @Environment(\.dismiss) private var dismiss

    public init(
        manifest: Binding<VeritasLibraryStore.LibraryManifest>,
        store: VeritasLibraryStore,
        backupManager: FilesFolderBackupManager,
        palette: VeritasThemePalette,
        ocrIndexer: VisionOCRIndexer? = nil,
        onSaveManifest: @escaping () -> Void,
        onRestoreCompleted: @escaping (Int) -> Void,
        onRecoverDeleted: @escaping ([UUID]) -> Void,
        onPermanentDelete: @escaping ([UUID]) -> Void
    ) {
        self._manifest = manifest
        self.store = store
        self.backupManager = backupManager
        self.palette = palette
        self.ocrIndexer = ocrIndexer
        self.onSaveManifest = onSaveManifest
        self.onRestoreCompleted = onRestoreCompleted
        self.onRecoverDeleted = onRecoverDeleted
        self.onPermanentDelete = onPermanentDelete
    }

    private var deletedSummaries: [NoteCardSummary] {
        manifest.summaries.filter { $0.deletedAt != nil }.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    public var body: some View {
        NavigationSplitView {
            List {
                ForEach(SettingsSection.allCases) { section in
                    Button {
                        selectedSection = section
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: section.iconName)
                                .foregroundStyle(section == .recentlyDeleted ? .red : palette.accentBlue)
                                .frame(width: 22)
                            Text(section.rawValue)
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            if section == .recentlyDeleted && !deletedSummaries.isEmpty {
                                Text("\(deletedSummaries.count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.secondaryText)
                            } else if section == .appLogs && AppLogManager.shared.hasPreviousCrashReport {
                                Text("Crash")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.red, in: Capsule())
                            }
                        }
                    }
                    .listRowBackground(selectedSection == section ? palette.sidebarSelectedRow : Color.clear)
                }
            }
            .navigationTitle("Settings")
            .scrollContentBackground(.hidden)
            .background(palette.sidebarBackground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        onSaveManifest()
                        dismiss()
                    }
                    .disabled(deleteProgressState != nil)
                }
            }
        } detail: {
            detailContent
                .navigationTitle(selectedSection.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .scrollContentBackground(.hidden)
                .background(palette.libraryBackground)
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .tint(palette.accentBlue)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                if let policy = folderRestorePolicy {
                    restoreFolder(url, policy: policy)
                } else {
                    backupManager.connectPickedFolder(url, store: store)
                    showBackupToastMessage(backupManager.statusMessage)
                }
            case .failure(let error):
                showBackupToastMessage("Unable to open folder in Files. \(error.localizedDescription)")
            }
        }
        .sheet(item: Binding(
            get: { exportedLogURL.map { ExportedLogItem(url: $0) } },
            set: { item in
                if item == nil { exportedLogURL = nil }
            }
        )) { item in
            SettingsLogShareSheet(activityItems: [item.url])
        }
        .onChange(of: manifest.settings) { _, _ in
            onSaveManifest()
        }
        .interactiveDismissDisabled(deleteProgressState != nil)
        .overlay {
            if let prog = deleteProgressState {
                ZStack {
                    Color.black.opacity(0.32).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Text(prog.cleaningUp ? "Cleaning Up Storage..." : "Deleting Files...")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                        ProgressView(value: Double(prog.done), total: Double(max(prog.total, 1)))
                            .progressViewStyle(.linear)
                            .tint(.red)
                            .frame(width: 220)
                        Text(prog.cleaningUp
                             ? "Removing unused media..."
                             : "\(min(prog.done, max(0, prog.total - 1))) of \(max(1, prog.total - 1))")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                        Button("Cancel", role: .cancel) {
                            deleteCancelFlag?.cancel()
                            activeDeleteTask?.cancel()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(prog.cleaningUp)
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
            if let toast = searchIndexToast {
                HStack(spacing: 8) {
                    if isRebuildingSearchIndex {
                        ProgressView().controlSize(.small)
                    } else {
                        let isWarning = toast.hasPrefix("Restore failed")
                            || toast.hasPrefix("No ")
                            || toast.hasPrefix("Unable")
                            || toast.hasPrefix("Restore cancelled")
                        Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(isWarning ? .orange : .green)
                    }
                    Text(toast)
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThickMaterial, in: Capsule())
                .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                .shadow(radius: 8)
                .padding(.bottom, 20)
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedSection {
        case .connectedServices:
            connectedServicesPane
        case .appearance:
            appearancePane
        case .noteEditor:
            noteEditorPane
        case .about:
            aboutPane
        case .appLogs:
            appLogsPane
        case .recentlyDeleted:
            recentlyDeletedPane
        }
    }

    // MARK: - Cloud & Backup (Cloud-Agnostic Sync, Portable Zip & Storage Dashboard)

    private func pickFolder(forRestore policy: BackupRestoreConflictPolicy? = nil) {
        folderRestorePolicy = policy
        showFolderPicker = true
    }

    @MainActor
    private func finishFolderRestore(_ count: Int) {
        let message = backupManager.statusMessage
        onRestoreCompleted(count)
        showBackupToastMessage(message)
    }

    private func restoreFolder(_ url: URL?, policy: BackupRestoreConflictPolicy) {
        Task { @MainActor in
            let count = await backupManager.restoreFromCloudFolder(from: url, into: store, conflictPolicy: policy)
            finishFolderRestore(count)
        }
    }

    private func restoreLocalFolder(_ relativePath: String) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            showBackupToastMessage("Unable to open Veritas Documents.")
            return
        }
        let root = docs.appendingPathComponent(relativePath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else {
            showBackupToastMessage("No backup folder found in Veritas Documents/\(relativePath).")
            return
        }
        restoreFolder(root, policy: .keepNewer)
    }

    private var folderRecoverySection: some View {
        Section {
            Button("Restore from Veritas Documents…") { showLocalBackupChoices = true }
                .confirmationDialog("Choose the backup in Veritas Documents", isPresented: $showLocalBackupChoices, titleVisibility: .visible) {
                    Button("VeritasBackup") { restoreLocalFolder("VeritasBackup") }
                    Button("Backups/VeritasBackup (One-Tap Backup)") { restoreLocalFolder("Backups/VeritasBackup") }
                    Button("Cancel", role: .cancel) {}
                }
        } header: {
            Text("Restore a local backup")
        } footer: {
            Text("Restore a copy stored in Veritas Documents. Keep newer notes and Collections and leave your sync destination unchanged. You can also compress the folder in Files and restore the ZIP as a portable backup.")
        }
        .disabled(backupManager.isBusy)
    }

    private var connectedServicesPane: some View {
        let breakdown = backupManager.storageBreakdown
        return Form {
            if backupManager.needsFolderReconnect {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Backup Folder Access Lost")
                                .font(.subheadline.weight(.semibold))
                            Text(backupManager.reconnectMessage ?? "Permission expired or cloud provider signed out. Re-select your folder to resume safely (no notes were deleted).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button {
                                pickFolder()
                            } label: {
                                Label("Reconnect Backup Folder...", systemImage: "folder.badge.plus")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .padding(.top, 2)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "externaldrive.badge.icloud")
                            .font(.title2)
                            .foregroundStyle(palette.accentBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cloud-Agnostic Folder Sync")
                                .font(.headline)
                            Text("Works with Google Drive, OneDrive, Dropbox, iCloud Drive, Nextcloud, NAS/SMB, or On My iPad — no iCloud entitlements required.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(backupManager.statusMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accentBlue)

                    if let lastDate = backupManager.lastBackupDate {
                        Text("Last backup: \(lastDate.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                HStack {
                    Image(systemName: "folder")
                        .foregroundStyle(palette.accentBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Backup Folder")
                            .font(.subheadline.weight(.semibold))
                        Text(backupManager.destinationName ?? "Not Connected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    pickFolder()
                } label: {
                    Label(
                        backupManager.destinationName == nil ? "Choose Backup Folder (Drive / Files)..." : "Change Backup Folder...",
                        systemImage: "folder.badge.plus"
                    )
                }

                Button {
                    backupManager.connectBuiltInDocumentsFolder(store: store)
                    showBackupToastMessage(backupManager.statusMessage)
                } label: {
                    Label("Use On My iPad -> Veritas Folder (1-Tap)", systemImage: "ipad.and.arrow.forward")
                }

                if backupManager.destinationName != nil {
                    Text("Check VeritasBackup inside the connected folder in Files. One-tap backups are in Veritas Documents under Backups/VeritasBackup.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        backupManager.backupLibrary(store: store)
                    } label: {
                        Label("Sync Now (Incremental)", systemImage: "arrow.clockwise")
                    }
                    .disabled(backupManager.isBusy)

                    Button {
                        restoreFolder(nil, policy: .keepNewer)
                    } label: {
                        Label("Restore Missing / Newer from Connected Folder", systemImage: "square.and.arrow.down")
                    }
                    .disabled(backupManager.isBusy)

                    Button("Turn Off Auto-Sync", role: .destructive) {
                        backupManager.clearBookmark()
                    }
                }

                Button {
                    showRestoreFolderConflictDialog = true
                } label: {
                    Label("Restore from Folder in Files…", systemImage: "folder.badge.questionmark")
                }
                .disabled(backupManager.isBusy)

                if backupManager.hasLegacyAppDocumentsBackup {
                    Button(role: .destructive) {
                        backupManager.removeLegacyAppDocumentsBackup()
                    } label: {
                        Label("Delete Old App-Folder Backup Copies", systemImage: "trash")
                    }
                }

                Toggle(isOn: $manifest.settings.autoExportReadablePDFsOnBackup) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-export readable PDFs to Subjects/ during backup")
                            .font(.subheadline)
                        Text("Off by default. Backups store Notes/ + Collections/ + deduplicated Assets/ + manifest.json.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Universal Cloud Folder Sync")
            } footer: {
                Text("Shared assets are named by SHA-256 hash and skipped automatically when unchanged, preventing conflict duplicates on Google Drive, OneDrive, and Dropbox.")
            }
            .disabled(backupManager.isBusy)

            folderRecoverySection

            Section {
                if backupManager.isBusy {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(backupManager.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    Task { @MainActor in
                        if let prepared = await backupManager.preparePortableZipBackup(store: store) {
                            pendingCloudBackupShareURL = prepared.url
                        }
                    }
                } label: {
                    Label("Export Portable Backup (.zip)...", systemImage: "archivebox.fill")
                }
                .disabled(backupManager.isBusy)

                Button {
                    showArchiveConflictDialog = true
                } label: {
                    Label("Restore from Portable Backup (.zip / .veritasbackup)...", systemImage: "arrow.down.doc")
                }
                .disabled(backupManager.isBusy)

                Button {
                    Task { @MainActor in
                        if let prepared = await backupManager.prepareBackupStagingFolder(store: store) {
                            pendingBackupExport = prepared
                        }
                    }
                } label: {
                    Label("Export Library Backup Folder to Files...", systemImage: "folder.badge.gearshape")
                }
                .disabled(backupManager.isBusy)
            } header: {
                Text("Portable Single-File Backup")
            } footer: {
                Text("Exports notes, Collections including trash, deduplicated assets and the manifest into a standard .zip archive you can upload to Google Drive, Mega, Proton Drive, USB, or PC.")
            }

            Section {
                if !store.isRecordDraft {
                    Button {
                        showLibraryUsage = true
                    } label: {
                        Label("Library Usage", systemImage: "chart.bar")
                    }
                    .sheet(isPresented: $showLibraryUsage) {
                        DocsLibraryUsageSheet(store: store, cards: manifest.summaries)
                    }
                }
                LabeledContent("Notes/ JSON") {
                    Text("\(breakdown.noteCount) notes • \(Self.formatBytes(breakdown.notesBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if breakdown.collectionCount > 0 {
                    LabeledContent("Collections/ JSON") {
                        Text("\(breakdown.collectionCount) files • \(Self.formatBytes(breakdown.collectionBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Shared Assets/") {
                    Text("\(breakdown.sharedAssetCount) unique files • \(Self.formatBytes(breakdown.sharedAssetsBytes))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if breakdown.legacyFileCount > 0 {
                    LabeledContent("Legacy Per-Note Copies") {
                        Text("\(breakdown.legacyFileCount) files (\(breakdown.legacyFolderCount) folders) • \(Self.formatBytes(breakdown.legacyPerNoteBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
                if breakdown.subjectsMirrorFileCount > 0 {
                    LabeledContent("Subjects/ Mirror PDFs") {
                        Text("\(breakdown.subjectsMirrorFileCount) files • \(Self.formatBytes(breakdown.subjectsMirrorsBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }

                Button {
                    Task { @MainActor in
                        _ = await backupManager.deduplicateExistingLibrary(store: store)
                    }
                } label: {
                    Label("Deduplicate Existing Library", systemImage: "square.stack.3d.down.right")
                }
                .disabled(backupManager.isBusy)

                Button {
                    if !manifest.settings.autoExportReadablePDFsOnBackup && breakdown.subjectsMirrorFileCount > 0 {
                        showSubjectsCleanupConfirm = true
                    } else {
                        Task { @MainActor in
                            _ = await backupManager.cleanUpUnusedAssetsAndMirrors(
                                store: store,
                                deleteSubjectsMirrors: !manifest.settings.autoExportReadablePDFsOnBackup
                            )
                        }
                    }
                } label: {
                    Label("Clean Up Unused Assets & Mirrors", systemImage: "trash.slash")
                }
                .disabled(backupManager.isBusy)

                if let ocrIndexer {
                    Button {
                        guard !isRebuildingSearchIndex else { return }
                        isRebuildingSearchIndex = true
                        searchRebuildProgress = (0, 0)
                        searchIndexToast = "Rebuilding search index..."
                        ocrIndexer.rebuildAllActiveNotes(
                            store: store,
                            onProgress: { done, total in
                                searchRebuildProgress = (done, total)
                                searchIndexToast = total > 0
                                    ? "Rebuilding search index (\(done)/\(total))..."
                                    : "Rebuilding search index..."
                            },
                            onFailure: {
                                isRebuildingSearchIndex = false
                                searchRebuildProgress = nil
                                searchIndexToast = "Could not verify the library or reset search. Check storage and try again."
                            },
                            onComplete: { total in
                                isRebuildingSearchIndex = false
                                searchRebuildProgress = nil
                                searchIndexToast = "Search index rebuilt (\(total) note\(total == 1 ? "" : "s"))"
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                                    if searchIndexToast?.hasPrefix("Search index rebuilt") == true {
                                        searchIndexToast = nil
                                    }
                                }
                            }
                        )
                    } label: {
                        HStack {
                            Label(
                                isRebuildingSearchIndex
                                    ? (searchRebuildProgress.map { $0.total > 0 ? "Rebuilding Search Index (\($0.done)/\($0.total))..." : "Rebuilding Search Index..." } ?? "Rebuilding Search Index...")
                                    : "Rebuild Search Index",
                                systemImage: "magnifyingglass.circle"
                            )
                            if isRebuildingSearchIndex {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isRebuildingSearchIndex)
                }

                if let report = backupManager.lastCleanupReport {
                    Text(report)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Storage & Cleanup")
            } footer: {
                Text("Deduplicate Existing Library moves older per-note PDF & media copies into shared Assets/<sha256>, updates notes, and deletes redundant duplicates.")
            }
        }
        .task {
            await backupManager.refreshStorageBreakdown(store: store)
        }
        .confirmationDialog("Restore from Files", isPresented: $showRestoreFolderConflictDialog, titleVisibility: .visible) {
            Button("Keep Newer (Recommended)") {
                pickFolder(forRestore: .keepNewer)
            }
            Button("Keep Local • Add Missing Only") { pickFolder(forRestore: .keepLocal) }
            Button("Overwrite Local Notes and Collections", role: .destructive) {
                pickFolder(forRestore: .overwriteLocal)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Select the VeritasBackup folder containing notes or Collections. If Open does nothing, cancel and drag the folder into Settings.")
        }
        .confirmationDialog("Restore from Portable Backup", isPresented: $showArchiveConflictDialog, titleVisibility: .visible) {
            Button("Keep Newer (Recommended)") {
                pendingRestoreConflictPolicy = .keepNewer
                showRestoreBackupFileSheet = true
            }
            Button("Keep Local • Add Missing Only") {
                pendingRestoreConflictPolicy = .keepLocal
                showRestoreBackupFileSheet = true
            }
            Button("Overwrite Local Notes and Collections", role: .destructive) {
                pendingRestoreConflictPolicy = .overwriteLocal
                showRestoreBackupFileSheet = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Apply this choice to notes and Collections in the .zip or .veritasbackup archive.")
        }
        .confirmationDialog("Delete Unused Assets & Subjects/ Mirrors?", isPresented: $showSubjectsCleanupConfirm, titleVisibility: .visible) {
            Button("Delete Unused Assets & Subjects/ Mirrors", role: .destructive) {
                Task { @MainActor in
                    _ = await backupManager.cleanUpUnusedAssetsAndMirrors(store: store, deleteSubjectsMirrors: true)
                }
            }
            Button("Delete Unused Assets Only") {
                Task { @MainActor in
                    _ = await backupManager.cleanUpUnusedAssetsAndMirrors(store: store, deleteSubjectsMirrors: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Auto-export to Subjects/ is turned off, and \(breakdown.subjectsMirrorFileCount) mirror PDFs (\(Self.formatBytes(breakdown.subjectsMirrorsBytes))) remain in your backup folder.")
        }
        .sheet(item: Binding(
            get: { pendingCloudBackupShareURL.map { ExportedLogItem(url: $0) } },
            set: { item in
                if item == nil {
                    pendingCloudBackupShareURL = nil
                    FilesFolderBackupManager.cleanupTemporaryBackupArchives()
                }
            }
        )) { item in
            SettingsLogShareSheet(activityItems: [item.url])
        }
        .sheet(isPresented: $showRestoreBackupFileSheet) {
            BackupArchiveImportPickerView { pickedURL in
                Task { @MainActor in
                    let count = await backupManager.restoreSingleFileCloudBackup(
                        from: pickedURL,
                        into: store,
                        conflictPolicy: pendingRestoreConflictPolicy
                    )
                    onRestoreCompleted(count)
                    showBackupToastMessage(backupManager.statusMessage)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { pendingBackupExport != nil },
            set: { isPresented in
                if !isPresented {
                    pendingBackupExport = nil
                    backupManager.cleanupBackupStagingFolder()
                    FilesFolderBackupManager.cleanupTemporaryBackupArchives()
                }
            }
        )) {
            if let exp = pendingBackupExport {
                BackupExportPickerView(exportURL: exp.url) { picked in
                    backupManager.markExportCompleted(count: exp.count, destinationLabel: picked?.lastPathComponent)
                }
            }
        }
    }

    private func showBackupToastMessage(_ message: String) {
        guard !message.isEmpty else { return }
        searchIndexToast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
            if searchIndexToast == message {
                searchIndexToast = nil
            }
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    // MARK: - Appearance (IMG_0244)

    private var appearancePane: some View {
        Form {
            Section("Theme Presets") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(VeritasThemeID.allCases, id: \.self) { themeID in
                            let previewPalette = VeritasThemePalette.palette(for: themeID)
                            let isSelected = manifest.settings.theme == themeID && !manifest.settings.matchSystemAppearance
                            Button {
                                manifest.settings.matchSystemAppearance = false
                                manifest.settings.theme = themeID
                            } label: {
                                VStack(spacing: 8) {
                                    ZStack(alignment: .bottomTrailing) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(previewPalette.libraryBackground)
                                            .frame(width: 108, height: 76)
                                            .overlay(
                                                HStack(spacing: 0) {
                                                    previewPalette.sidebarBackground
                                                        .frame(width: 28)
                                                    Spacer()
                                                }
                                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .stroke(isSelected ? palette.accentBlue : previewPalette.cardBorder, lineWidth: isSelected ? 2.5 : 1)
                                            )

                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(palette.accentBlue)
                                                .padding(6)
                                        }
                                    }
                                    Text(themeID.rawValue)
                                        .font(.caption.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(palette.primaryText)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }

            Section("Behavior") {
                Toggle("Match system appearance", isOn: $manifest.settings.matchSystemAppearance)
                Toggle("Content matches theme", isOn: $manifest.settings.contentMatchesTheme)
                Toggle("Colorful folders", isOn: $manifest.settings.colorfulFolders)
                Toggle("Keep iPad awake", isOn: $manifest.settings.keepScreenAwake)
            }
        }
    }

    // MARK: - Note Editor & Shortcuts (IMG_0245)

    private var noteEditorPane: some View {
        Form {
            Section {
                Button("Try PencilKit…") { practicingInk = true }
                    .sheet(isPresented: $practicingInk) { HandwritingPractice() }
            } header: {
                Text("Handwriting")
            } footer: {
                Text("Notes use PencilKit for freehand writing, highlighting and ink erasing. Drawing guides and patterned lines use Veritas. The practice pad is separate from your notes.")
            }

            Section("Canvas & Toolbar") {
                Picker("Default note view", selection: $manifest.settings.defaultLayoutMode) {
                    Text("Seamless").tag(CanvasLayoutMode.seamless)
                    Text("Single Page").tag(CanvasLayoutMode.singlePage)
                    Text("Whiteboard").tag(CanvasLayoutMode.whiteboard)
                    Text("Text Document").tag(CanvasLayoutMode.textDocument)
                }

                Picker("Default page template", selection: $manifest.settings.defaultPaperPattern) {
                    ForEach(PaperTemplatePattern.allCases, id: \.self) { pattern in
                        Text(pattern.displayName).tag(pattern)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Default page color")
                        .font(.subheadline)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                        ForEach(PaperThemeColor.allCases, id: \.self) { tone in
                            let selected = manifest.settings.defaultPaperColor == tone
                            Button {
                                manifest.settings.defaultPaperColor = tone
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(Color(rgba: tone.lightColor))
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle().stroke(
                                                selected ? palette.accentBlue : Color.gray.opacity(0.35),
                                                lineWidth: selected ? 2.5 : 1
                                            )
                                        )
                                    Text(tone.displayName)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 4)

                Toggle("Remember last used template & color", isOn: $manifest.settings.rememberLastPaperForTheme)

                Picker("Toolbar dock position", selection: $manifest.settings.toolbarDock) {
                    Text("Top Center").tag(ToolbarDockEdge.top)
                    Text("Bottom Center").tag(ToolbarDockEdge.bottom)
                    Text("Left Edge").tag(ToolbarDockEdge.left)
                    Text("Right Edge").tag(ToolbarDockEdge.right)
                }

                Toggle("Narrow margins", isOn: $manifest.settings.narrowMargins)
                Toggle("Sharp media object corners", isOn: $manifest.settings.sharpMediaCorners)
                Toggle("Show status bar in editor", isOn: $manifest.settings.showStatusBarInEditor)
            }

            Section("Apple Pencil & Multi-Finger Gestures") {
                Toggle("Finger pans & zooms only (Pencil draws)", isOn: $manifest.settings.fingerPansOnly)
                Toggle("Two-finger tap to Undo", isOn: $manifest.settings.twoFingerTapUndoEnabled)
                Toggle("Three-finger tap to Redo", isOn: $manifest.settings.threeFingerTapRedoEnabled)
                Toggle("Apple Pencil hover nib preview", isOn: $manifest.settings.applePencilHoverEnabled)
                Toggle("Pencil barrel double-tap switches to Eraser", isOn: $manifest.settings.pencilDoubleTapTogglesEraser)
            }

            Section {
                Toggle("Show Finger Touches", isOn: $showFingerTouches)
                Toggle("Show Pencil Touches", isOn: $showPencilTouches)
                Toggle("Show Pressed Keys", isOn: $showPressedKeys)
            } header: {
                Text("Input Overlay (Recordings & Testing)")
            } footer: {
                Text("Off by default. Read-only visual overlay for screen recordings — never saved or logged. Pressed Keys shows hardware keyboard input (iPadOS does not expose software keyboard taps to apps).")
            }
        }
    }

    // MARK: - About

    private var aboutPane: some View {
        Form {
            Section("Experiments") {
                Toggle("Native PencilKit canvas in notes", isOn: $nativeNoteCanvas)
                if nativeNoteCanvas {
                    Toggle("PencilKit Hold to Snap", isOn: $nativeNoteHold)
                }
                Text("Native snaps stay as ink until you use Chain or add text to an intact, closed single-stroke shape. Turn off the native canvas for the previous editable Hold to Snap workflow. Reopen the note after changing these settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    showNativeCanvasTest = true
                } label: {
                    Label("Native Canvas Test", systemImage: "pencil.and.scribble")
                }
                .fullScreenCover(isPresented: $showNativeCanvasTest) {
                    NativeCanvasTestView()
                        .ignoresSafeArea()
                }
                Text("Try Apple Pencil on a blank PencilKit canvas. Closing the test discards the drawing. Your notes stay unchanged.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Veritas Note-Taking Engine") {
                LabeledContent("Version", value: "V\(AppLogManager.formattedAppVersion) (Offline Local-First)")
                LabeledContent("Ink Pipeline", value: "PencilKit + Veritas Metal")
                LabeledContent("Handwriting Search", value: "On-Device Vision OCR + SQLite FTS5")
                LabeledContent("Archive Formats", value: ".veritas, .pdf")
                LabeledContent("Build Entitlements", value: "Zero Paid Entitlements (Sideloadly Ready)")
            }

            Section {
                Text("Veritas runs 100% locally on your iPad. No cloud servers, user accounts, tracking SDKs, or network calls leave your device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - App Logs & Crash Diagnostics

    private var appLogsPane: some View {
        VStack(spacing: 12) {
            if AppLogManager.shared.hasPreviousCrashReport {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Previous Session Crash Captured")
                            .font(.subheadline.weight(.semibold))
                        Text("Tap Share Log File below to save or send the crash report.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }

            HStack(spacing: 10) {
                Button {
                    if let url = AppLogManager.shared.exportCombinedReportFile() {
                        exportedLogURL = url
                    }
                } label: {
                    Label("Share Log File", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    if let url = AppLogManager.shared.exportCombinedReportFile(),
                       let text = try? String(contentsOf: url, encoding: .utf8) {
                        UIPasteboard.general.string = text
                    } else {
                        UIPasteboard.general.string = logPreviewText
                    }
                    copiedLogsBanner = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copiedLogsBanner = false
                    }
                } label: {
                    Label(copiedLogsBanner ? "Copied!" : "Copy All", systemImage: copiedLogsBanner ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    logPreviewText = AppLogManager.shared.recentLogText()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Clear", role: .destructive) {
                    AppLogManager.shared.clearLogs()
                    logPreviewText = AppLogManager.shared.recentLogText()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.top, AppLogManager.shared.hasPreviousCrashReport ? 0 : 12)

            Text("Also saved inside iPadOS Files app: On My iPad > Veritas > Logs > Veritas-AppLog.txt")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)

            ScrollView {
                Text(logPreviewText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .textSelection(.enabled)
            }
            .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding([.horizontal, .bottom], 16)
        }
        .onAppear {
            logPreviewText = AppLogManager.shared.recentLogText()
        }
    }

    // MARK: - Recently Deleted (30-Day Recovery Matching IMG_0246)

    private var recentlyDeletedPane: some View {
        VStack(spacing: 0) {
            if deletedSummaries.isEmpty {
                ContentUnavailableView(
                    "No Recently Deleted Notes",
                    systemImage: "trash",
                    description: Text("Deleted notes stay recoverable here for 30 days.")
                )
            } else {
                HStack(spacing: 12) {
                    Button(selectedTrashIDs.count == deletedSummaries.count ? "Deselect All" : "Select All") {
                        if selectedTrashIDs.count == deletedSummaries.count {
                            selectedTrashIDs.removeAll()
                        } else {
                            selectedTrashIDs = Set(deletedSummaries.map(\.id))
                        }
                    }
                    .font(.caption.weight(.semibold))

                    Spacer()

                    Button("Recover") {
                        guard !selectedTrashIDs.isEmpty else { return }
                        onRecoverDeleted(Array(selectedTrashIDs))
                        selectedTrashIDs.removeAll()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(selectedTrashIDs.isEmpty)

                    Button("Delete", role: .destructive) {
                        guard !selectedTrashIDs.isEmpty else { return }
                        showPermanentDeleteConfirm = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(selectedTrashIDs.isEmpty)
                    .alert(
                        "Permanently Delete \(selectedTrashIDs.count) Note\(selectedTrashIDs.count == 1 ? "" : "s")?",
                        isPresented: $showPermanentDeleteConfirm
                    ) {
                        Button("Cancel", role: .cancel) {}
                        Button("Delete Permanently", role: .destructive) {
                            let targets = Array(selectedTrashIDs)
                            guard !targets.isEmpty, deleteProgressState == nil else { return }
                            selectedTrashIDs.removeAll()
                            deleteProgressState = (0, targets.count + 1, false)
                            let libraryStore = store
                            let cancelFlag = VeritasCancellationFlag()
                            deleteCancelFlag = cancelFlag
                            activeDeleteTask = Task {
                                let (stream, continuation) = AsyncStream<(Int, Int, Bool)>.makeStream()
                                let worker = Task.detached(priority: .userInitiated) { () -> [UUID] in
                                    let deleted = libraryStore.deleteDocumentsPermanently(
                                        ids: targets,
                                        shouldCancel: { cancelFlag.isCancelled }
                                    ) { done, total, cleaning in
                                        continuation.yield((done, total, cleaning))
                                    }
                                    continuation.finish()
                                    return deleted
                                }
                                for await (done, total, cleaning) in stream {
                                    deleteProgressState = (done, total, cleaning)
                                }
                                let actuallyDeleted = await worker.value
                                if !actuallyDeleted.isEmpty {
                                    onPermanentDelete(actuallyDeleted)
                                }
                                deleteCancelFlag = nil
                                activeDeleteTask = nil
                                deleteProgressState = nil
                            }
                        }
                    } message: {
                        Text("This action cannot be undone. You will not be able to recover the selected notes.")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)

                List(deletedSummaries) { card in
                    HStack {
                        Button {
                            if selectedTrashIDs.contains(card.id) {
                                selectedTrashIDs.remove(card.id)
                            } else {
                                selectedTrashIDs.insert(card.id)
                            }
                        } label: {
                            Image(systemName: selectedTrashIDs.contains(card.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedTrashIDs.contains(card.id) ? palette.accentBlue : Color.secondary)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title)
                                .font(.subheadline.weight(.medium))
                            if let deleted = card.deletedAt {
                                let daysLeft = max(0, 30 - Int(Date().timeIntervalSince(deleted) / 86400))
                                Text("\(daysLeft) days remaining • \(card.pageCount) pages")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selectedTrashIDs.contains(card.id) {
                            selectedTrashIDs.remove(card.id)
                        } else {
                            selectedTrashIDs.insert(card.id)
                        }
                    }
                }
            }
        }
    }
}

private struct ExportedLogItem: Identifiable {
    let url: URL
    var id: String { url.standardizedFileURL.path }
}

private struct SettingsLogShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
