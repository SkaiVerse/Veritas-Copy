import Foundation
import UIKit
import UniformTypeIdentifiers
import SwiftUI
import DocumentModel

/// Sideloadly-safe backup manager using UIDocumentPickerViewController + Security-Scoped Bookmarks
/// so users can target iCloud Drive, Google Drive, OneDrive, or local Files folders without paid Apple entitlements.
@MainActor
public final class FilesFolderBackupManager: ObservableObject {
    private let bookmarkKey = "com.veritas.backup.folderBookmark"
    private let fallbackPathKey = "com.veritas.backup.folderPathFallback"
    @Published public private(set) var destinationName: String?
    @Published public private(set) var lastBackupDate: Date?
    @Published public private(set) var statusMessage: String = "No custom folder selected (use Built-in Files or Connect Folder)"
    @Published public private(set) var lastCleanupReport: String?
    private var activePickerCoordinator: NativeFolderPickerCoordinator?
    private weak var activePickerController: UIDocumentPickerViewController?
    private var isPresentingPicker = false
    private var pendingAutoSyncWorkItem: DispatchWorkItem?
    private var activeFallbackURL: URL?
    private var activeSecurityScopedURL: URL?
    private var isBackupInFlight = false
    private var pendingResyncStore: VeritasLibraryStore?

    public init() {
        restoreSavedFolderDisplayName()
    }

    /// Connects directly to `On My iPad -> Veritas -> Backups` so Auto-Sync works in 1 tap without Files picker restrictions.
    @MainActor
    public func connectBuiltInDocumentsFolder(store: VeritasLibraryStore) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            statusMessage = "Documents folder unavailable"
            return
        }
        let target = docs.appendingPathComponent("Backups", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            statusMessage = "Could not prepare Veritas Backups folder: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Failed creating Backups folder: \(error.localizedDescription)")
            return
        }
        if let prev = activeSecurityScopedURL {
            prev.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
        }
        activeFallbackURL = target
        UserDefaults.standard.set(target.path, forKey: fallbackPathKey)
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        destinationName = "On My iPad • Veritas/Backups"
        statusMessage = "Connected to On My iPad -> Veritas -> Backups"
        AppLogManager.shared.log(.info, category: "BACKUP", "Connected built-in On My iPad Backups folder")
        backupLibrary(store: store)
    }

    @MainActor
    public func presentNativeFolderPicker(store: VeritasLibraryStore? = nil) {
        guard !isPresentingPicker else { return }
        guard let presenter = Self.topMostViewController() else {
            statusMessage = "Unable to open Files folder picker (no active window)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Native folder picker aborted: no topmost UIViewController")
            return
        }

        isPresentingPicker = true
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        picker.modalPresentationStyle = .formSheet

        let coordinator = NativeFolderPickerCoordinator(
            onPick: { [weak self] url in
                guard let self else { return }
                if let url {
                    AppLogManager.shared.log(.info, category: "BACKUP", "Picked backup folder URL: \(url.path)")
                    self.savePickedFolderBookmark(url: url)
                    if let store {
                        self.backupLibrary(store: store)
                    }
                } else {
                    AppLogManager.shared.log(.warning, category: "BACKUP", "Folder picker returned empty URL selection")
                    self.statusMessage = "No folder selected in Files"
                }
            },
            onFinish: { [weak self] in
                self?.activePickerCoordinator = nil
                self?.activePickerController = nil
                self?.isPresentingPicker = false
            }
        )
        activePickerCoordinator = coordinator
        activePickerController = picker
        picker.delegate = coordinator
        AppLogManager.shared.log(.info, category: "BACKUP", "Presenting native UIDocumentPickerViewController for folder selection")
        presenter.present(picker, animated: true)
    }

    // MARK: - Single-File Portable Cloud Backup (Works with Google Drive, iCloud Drive & LiveContainer)

    private struct VeritasFullLibraryBackup: Codable {
        let formatVersion: Int
        let exportedAt: Date
        let manifest: VeritasLibraryStore.LibraryManifest
        let documents: [VeritasDocument]
        let assetsByNoteID: [String: [String: Data]]
        /// Content-addressed shared files (`Assets/<sha256>.pdf`). Absent in older backups.
        let globalAssets: [String: Data]?
    }

    /// Packs the entire library (folders, notes, PDFs, images, audio, stickers, settings) into one `.veritasbackup` file
    /// ready to share straight to iCloud Drive, Google Drive, or AirDrop via Share Sheet.
    public func prepareSingleFileCloudBackup(store: VeritasLibraryStore) -> (url: URL, count: Int)? {
        do {
            let manifest = store.loadManifestOrBootstrap()
            let files = (try? FileManager.default.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)) ?? []
            var docs: [VeritasDocument] = []
            var assetsMap: [String: [String: Data]] = [:]

            for file in files where file.lastPathComponent.hasSuffix(".veritas.json") {
                let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
                guard let noteID = UUID(uuidString: rawID),
                      let doc = try? store.loadDocument(id: noteID) else { continue }
                docs.append(doc)
                let assetDir = store.assetDirectory(for: doc.id)
                if FileManager.default.fileExists(atPath: assetDir.path) {
                    var noteAssets: [String: Data] = [:]
                    let assetFiles = (try? FileManager.default.contentsOfDirectory(at: assetDir, includingPropertiesForKeys: nil)) ?? []
                    for af in assetFiles where af.isFileURL {
                        if let bytes = try? Data(contentsOf: af) {
                            noteAssets[af.lastPathComponent] = bytes
                        }
                    }
                    if !noteAssets.isEmpty {
                        assetsMap[doc.id.uuidString] = noteAssets
                    }
                }
            }

            // Shared SHA-256 PDFs live at the Assets root; pack every referenced one once.
            var referencedNames = Set<String>()
            for doc in docs {
                referencedNames.formUnion(PDFAndExportManager.referencedAssetNames(in: doc))
            }
            var globalAssets: [String: Data] = [:]
            for name in referencedNames {
                let url = store.globalAssetURL(for: name)
                guard FileManager.default.fileExists(atPath: url.path),
                      let bytes = try? Data(contentsOf: url) else { continue }
                globalAssets[name] = bytes
            }

            let payload = VeritasFullLibraryBackup(
                formatVersion: 2,
                exportedAt: Date(),
                manifest: manifest,
                documents: docs,
                assetsByNoteID: assetsMap,
                globalAssets: globalAssets.isEmpty ? nil : globalAssets
            )
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            let raw = try enc.encode(payload)
            let compressed = (try? (raw as NSData).compressed(using: .zlib) as Data) ?? raw

            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd-HHmm"
            let filename = "Veritas-Backup-\(df.string(from: Date())).veritasbackup"
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: outURL.path) {
                try? FileManager.default.removeItem(at: outURL)
            }
            try compressed.write(to: outURL, options: .atomic)
            lastBackupDate = Date()
            statusMessage = "Prepared backup (\(docs.count) notes) for iCloud / Google Drive"
            AppLogManager.shared.log(.info, category: "BACKUP", "Prepared portable backup \(filename) (\(docs.count) notes)")
            return (outURL, docs.count)
        } catch {
            statusMessage = "Could not build backup file: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "prepareSingleFileCloudBackup failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Restores a `.veritasbackup` (full library) or `.veritas` (single note) file picked from iCloud Drive / Google Drive / Files.
    @discardableResult
    public func restoreSingleFileCloudBackup(from url: URL, into store: VeritasLibraryStore) -> Int {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let rawData = try Data(contentsOf: url)
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            let payloadData = (try? (rawData as NSData).decompressed(using: .zlib) as Data) ?? rawData

            if let backup = try? dec.decode(VeritasFullLibraryBackup.self, from: payloadData) {
                var currentManifest = store.loadManifestOrBootstrap()
                var existingSubjectIDs = Set(currentManifest.subjects.map(\.id))
                for s in backup.manifest.subjects where !existingSubjectIDs.contains(s.id) {
                    currentManifest.subjects.append(s)
                    existingSubjectIDs.insert(s.id)
                }
                var existingDividerIDs = Set(currentManifest.dividers.map(\.id))
                for d in backup.manifest.dividers where !existingDividerIDs.contains(d.id) {
                    currentManifest.dividers.append(d)
                    existingDividerIDs.insert(d.id)
                }

                var existingSummariesByID = Dictionary(uniqueKeysWithValues: currentManifest.summaries.map { ($0.id, $0) })
                var restoredCount = 0

                // Restore shared assets first so notes can point at the
                // content-addressed filename instead of a duplicate copy.
                var globalRemap: [String: String] = [:]
                if let globalAssets = backup.globalAssets {
                    try? FileManager.default.createDirectory(at: store.assetsDirectory, withIntermediateDirectories: true)
                    for (name, bytes) in globalAssets {
                        if name.lowercased().hasSuffix(".pdf") {
                            globalRemap[name] = store.importDeduplicatedPDFData(bytes)
                        } else {
                            let dst = store.globalAssetURL(for: name)
                            if !FileManager.default.fileExists(atPath: dst.path) {
                                try? bytes.write(to: dst, options: .atomic)
                            }
                        }
                    }
                }

                for restoredDoc in backup.documents {
                    var doc = restoredDoc
                    if let noteAssets = backup.assetsByNoteID[doc.id.uuidString], !noteAssets.isEmpty {
                        PDFAndExportManager.installRestoredAssets(
                            noteAssets,
                            into: &doc,
                            assetDirectory: store.assetDirectory(for: doc.id),
                            store: store
                        )
                    }
                    if !globalRemap.isEmpty {
                        for idx in doc.pages.indices {
                            guard let old = doc.pages[idx].pdfAssetFilename, let new = globalRemap[old] else { continue }
                            doc.pages[idx].pdfAssetFilename = new
                        }
                    }
                    try store.saveDocument(doc)
                    let summary = backup.manifest.summaries.first(where: { $0.id == doc.id }) ?? NoteCardSummary(from: doc)
                    existingSummariesByID[doc.id] = summary
                    restoredCount += 1
                }
                currentManifest.summaries = Array(existingSummariesByID.values)
                try store.saveManifest(currentManifest)
                statusMessage = "Restored \(restoredCount) notes & folders from \(url.lastPathComponent)"
                AppLogManager.shared.log(.info, category: "BACKUP", "Restored \(restoredCount) notes from \(url.lastPathComponent)")
                return restoredCount
            }

            let imported = try PDFAndExportManager.importVeritasArchive(from: rawData)
            var doc = imported.document
            var manifest = store.loadManifestOrBootstrap()
            if manifest.summaries.contains(where: { $0.id == doc.id }) {
                doc.id = UUID()
            }
            if !imported.assets.isEmpty {
                let dir = store.assetDirectory(for: doc.id)
                PDFAndExportManager.installRestoredAssets(
                    imported.assets,
                    into: &doc,
                    assetDirectory: dir,
                    store: store
                )
            }
            try store.saveDocument(doc)
            manifest.summaries.insert(NoteCardSummary(from: doc), at: 0)
            try store.saveManifest(manifest)
            statusMessage = "Restored '\(doc.title)' from \(url.lastPathComponent)"
            AppLogManager.shared.log(.info, category: "BACKUP", "Restored single note '\(doc.title)' from \(url.lastPathComponent)")
            return 1
        } catch {
            statusMessage = "Restore failed: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Restore from \(url.lastPathComponent) failed: \(error.localizedDescription)")
            return 0
        }
    }

    /// Creates a complete backup folder on disk ready for iPadOS SwiftUI export sheets.
    public func prepareBackupStagingFolder(store: VeritasLibraryStore) -> (url: URL, count: Int)? {
        let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
        do {
            if FileManager.default.fileExists(atPath: stagingRoot.path) {
                try FileManager.default.removeItem(at: stagingRoot)
            }
            let count = try Self.writeCompleteBackup(toBackupRoot: stagingRoot, store: store)
            return (stagingRoot, count)
        } catch {
            statusMessage = "Backup package error: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Prepare backup staging failed: \(error.localizedDescription)")
            return nil
        }
    }

    public func markExportCompleted(count: Int, destinationLabel: String?) {
        lastBackupDate = Date()
        statusMessage = "Saved \(count) notes & assets to \(destinationLabel ?? "Files")"
        cleanupBackupStagingFolder()
        AppLogManager.shared.log(.info, category: "BACKUP", "Exported VeritasBackup (\(count) notes) to Files")
    }

    public func cleanupBackupStagingFolder() {
        let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
        if FileManager.default.fileExists(atPath: stagingRoot.path) {
            try? FileManager.default.removeItem(at: stagingRoot)
        }
    }

    /// Automatically syncs notes & PDFs to the user's connected Drive/Files folder after edits (no-op if disconnected).
    public func scheduleAutoSync(store: VeritasLibraryStore, delay: TimeInterval = 2.0) {
        guard destinationName != nil else { return }
        pendingAutoSyncWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.backupLibrary(store: store)
            }
        }
        pendingAutoSyncWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    public var hasLegacyAppDocumentsBackup: Bool {
        if destinationName == "On My iPad • Veritas/Backups" { return false }
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let target = docs.appendingPathComponent("Backups/VeritasBackup", isDirectory: true)
        return FileManager.default.fileExists(atPath: target.path)
    }

    public func removeLegacyAppDocumentsBackup() {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let backupsDir = docs.appendingPathComponent("Backups", isDirectory: true)
        if FileManager.default.fileExists(atPath: backupsDir.path) {
            try? FileManager.default.removeItem(at: backupsDir)
            statusMessage = "Removed extra copies from app folder"
        }
    }

    /// Presents UIDocumentPicker(forExporting:) so saving inside empty iCloud Drive / Google Drive folders works reliably.
    @MainActor
    public func exportBackupToFilesApp(store: VeritasLibraryStore) {
        guard !isPresentingPicker else { return }
        guard let presenter = Self.topMostViewController() else {
            statusMessage = "Unable to open export sheet"
            return
        }

        let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
        do {
            if FileManager.default.fileExists(atPath: stagingRoot.path) {
                try FileManager.default.removeItem(at: stagingRoot)
            }
            let count = try Self.writeCompleteBackup(toBackupRoot: stagingRoot, store: store)
            isPresentingPicker = true
            let picker = UIDocumentPickerViewController(forExporting: [stagingRoot], asCopy: true)
            picker.modalPresentationStyle = .formSheet
            let coordinator = NativeFolderPickerCoordinator(
                onPick: { [weak self] url in
                    self?.lastBackupDate = Date()
                    self?.statusMessage = "Exported \(count) notes & assets to \(url?.lastPathComponent ?? "Files")"
                    AppLogManager.shared.log(.info, category: "BACKUP", "Exported VeritasBackup (\(count) notes) to Files")
                },
                onFinish: { [weak self] in
                    self?.activePickerCoordinator = nil
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(350))
                        self?.isPresentingPicker = false
                    }
                }
            )
            activePickerCoordinator = coordinator
            picker.delegate = coordinator
            picker.presentationController?.delegate = coordinator
            presenter.present(picker, animated: true)
        } catch {
            isPresentingPicker = false
            statusMessage = "Backup package error: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Export backup package failed: \(error.localizedDescription)")
        }
    }

    /// Zero-fail one-tap backup directly into On My iPad -> Veritas -> Backups (exposed via UIFileSharingEnabled).
    public func backupToAppDocumentsFolder(store: VeritasLibraryStore) {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            statusMessage = "Documents folder unavailable"
            return
        }
        let target = docs.appendingPathComponent("Backups/VeritasBackup", isDirectory: true)
        do {
            let count = try Self.writeCompleteBackup(toBackupRoot: target, store: store)
            lastBackupDate = Date()
            statusMessage = "Saved \(count) notes + assets to On My iPad -> Veritas -> Backups"
            AppLogManager.shared.log(.info, category: "BACKUP", "Saved built-in Files backup (\(count) notes)")
        } catch {
            statusMessage = "Built-in Files backup error: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Built-in Files backup failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let keyWindow = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            if presented.isBeingDismissed { break }
            top = presented
        }
        return top
    }

    public func savePickedFolderBookmark(url: URL) {
        if let prev = activeSecurityScopedURL, prev != url {
            prev.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
        }
        let accessed = url.startAccessingSecurityScopedResource()
        if accessed {
            activeSecurityScopedURL = url
        } else {
            AppLogManager.shared.log(.warning, category: "BACKUP", "startAccessingSecurityScopedResource returned false for \(url.lastPathComponent)")
        }

        let rawName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (!rawName.isEmpty && rawName != "/")
            ? rawName
            : FileManager.default.displayName(atPath: url.path)
        let finalName = displayName.isEmpty ? "Connected Folder" : displayName

        activeFallbackURL = url
        UserDefaults.standard.set(url.path, forKey: fallbackPathKey)
        do {
            let bookmark: Data
            do {
                bookmark = try url.bookmarkData(
                    options: [],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            } catch {
                AppLogManager.shared.log(.warning, category: "BACKUP", "Standard bookmark failed (\(error.localizedDescription)); retrying minimalBookmark")
                bookmark = try url.bookmarkData(
                    options: .minimalBookmark,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            }
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            destinationName = finalName
            statusMessage = "Connected to \(finalName)"
            AppLogManager.shared.log(.info, category: "BACKUP", "Connected backup folder: \(finalName)")
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            destinationName = finalName
            statusMessage = "Connected to \(finalName) (session access)"
            AppLogManager.shared.log(.warning, category: "BACKUP", "Bookmark fallback for \(finalName): \(error.localizedDescription)")
        }
    }

    public func clearBookmark() {
        if let prev = activeSecurityScopedURL {
            prev.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
        }
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: fallbackPathKey)
        activeFallbackURL = nil
        destinationName = nil
        statusMessage = "Disconnected"
    }

    public func backupLibrary(store: VeritasLibraryStore) {
        guard let url = resolveBookmarkedURL() else {
            statusMessage = "Choose a folder in Files first."
            return
        }
        if isBackupInFlight {
            pendingResyncStore = store
            return
        }
        isBackupInFlight = true
        let alreadyActive = (activeSecurityScopedURL == url)
        let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()
        let folderLabel = destinationName ?? url.lastPathComponent
        let backupDir = url.appendingPathComponent("VeritasBackup", isDirectory: true)

        Task.detached(priority: .utility) { [weak self] in
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let copiedCount = try Self.writeCompleteBackup(toBackupRoot: backupDir, store: store)
                await MainActor.run {
                    guard let self else { return }
                    self.isBackupInFlight = false
                    self.lastBackupDate = Date()
                    self.statusMessage = "Backed up \(copiedCount) notes + assets to \(folderLabel)"
                    AppLogManager.shared.log(.info, category: "BACKUP", "Backed up \(copiedCount) notes & assets to \(folderLabel)")
                    if let queuedStore = self.pendingResyncStore {
                        self.pendingResyncStore = nil
                        self.backupLibrary(store: queuedStore)
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isBackupInFlight = false
                    self.pendingResyncStore = nil
                    self.statusMessage = "Backup error: \(error.localizedDescription)"
                    AppLogManager.shared.log(.error, category: "BACKUP", "Backup error: \(error.localizedDescription)")
                }
            }
        }
    }

    nonisolated private static func writeCompleteBackup(toBackupRoot backupDir: URL, store: VeritasLibraryStore) throws -> Int {
        let fm = FileManager.default
        let notesBackup = backupDir.appendingPathComponent("Notes", isDirectory: true)
        let assetsBackup = backupDir.appendingPathComponent("Assets", isDirectory: true)
        try fm.createDirectory(at: notesBackup, withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsBackup, withIntermediateDirectories: true)

        let manifestSrc = store.rootDirectory.appendingPathComponent("manifest.json")
        if fm.fileExists(atPath: manifestSrc.path) {
            let manifestDst = backupDir.appendingPathComponent("manifest.json")
            if fm.fileExists(atPath: manifestDst.path) { try? fm.removeItem(at: manifestDst) }
            try fm.copyItem(at: manifestSrc, to: manifestDst)
        }

        let files = (try? fm.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)) ?? []
        var copiedCount = 0
        for file in files {
            let dst = notesBackup.appendingPathComponent(file.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
            try fm.copyItem(at: file, to: dst)
            copiedCount += 1
        }

        // Full Asset Parity: shared SHA-256 PDFs at the Assets root plus legacy note folders.
        let assetEntries = (try? fm.contentsOfDirectory(at: store.assetsDirectory, includingPropertiesForKeys: nil)) ?? []
        for entry in assetEntries {
            let dst = assetsBackup.appendingPathComponent(entry.lastPathComponent, isDirectory: false)
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
            try? fm.copyItem(at: entry, to: dst)
        }

        // Never delete anything referenced, but prune stale unreferenced global
        // files and removed per-note (legacy) asset folders. A legacy folder can
        // still be the only home of a referenced PDF, so referenced files stay.
        let referenced = store.referencedAssetFilenames()
        let backupAssetEntries = (try? fm.contentsOfDirectory(at: assetsBackup, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in backupAssetEntries {
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if !isDirectory {
                if !referenced.contains(entry.lastPathComponent) {
                    try? fm.removeItem(at: entry)
                }
                continue
            }
            guard UUID(uuidString: entry.lastPathComponent) != nil else { continue }
            let children = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
            for child in children where !referenced.contains(child.lastPathComponent) {
                try? fm.removeItem(at: child)
            }
            if let remaining = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil),
               remaining.isEmpty {
                try? fm.removeItem(at: entry)
            }
        }

        let manifest = store.loadManifestOrBootstrap()
        let subjectsBackup = backupDir.appendingPathComponent("Subjects", isDirectory: true)
        guard manifest.settings.autoExportReadablePDFsOnBackup else {
            // Toggle off: remove the readable PDF mirror, never the note/asset backup.
            try? fm.removeItem(at: subjectsBackup)
            return copiedCount
        }
        try fm.createDirectory(at: subjectsBackup, withIntermediateDirectories: true)

        // Subject-organized human-readable Vector PDF mirror
        let subjectNames = Dictionary(uniqueKeysWithValues: manifest.subjects.map { ($0.id, $0.name) })
        for summary in manifest.summaries where summary.deletedAt == nil {
            guard let doc = try? store.loadDocument(id: summary.id) else { continue }
            let rawSubject = summary.subjectId.flatMap { subjectNames[$0] } ?? "Unfiled"
            let safeSubject = rawSubject.replacingOccurrences(of: "/", with: "-")
            let subjDir = subjectsBackup.appendingPathComponent(safeSubject, isDirectory: true)
            try? fm.createDirectory(at: subjDir, withIntermediateDirectories: true)
            let safeTitle = (doc.title.isEmpty ? "Note" : doc.title).replacingOccurrences(of: "/", with: "-")
            let pdfOut = subjDir.appendingPathComponent("\(safeTitle)-\(doc.id.uuidString.prefix(6)).pdf")
            let pdfData = PDFAndExportManager.exportVectorPDF(
                document: doc,
                assetDirectory: store.assetDirectory(for: doc.id),
                contentMatchesTheme: manifest.settings.contentMatchesTheme
            )
            try? pdfData.write(to: pdfOut, options: .atomic)
        }
        return copiedCount
    }

    /// Settings → Backup maintenance: removes unreferenced local assets and the
    /// regenerable Subjects mirror, reporting exactly how much storage was freed.
    @discardableResult
    public func cleanUpUnusedAssetsAndMirrors(store: VeritasLibraryStore) -> (fileCount: Int, bytesFreed: Int64) {
        // Collapse identical legacy per-note PDFs into the shared
        // `Assets/<sha256>.pdf` store before pruning, so duplicate imports from
        // older app versions are consolidated instead of merely left in place.
        let consolidated = store.consolidateLegacyPDFAssets()
        let local = store.cleanUpUnusedAssets()
        var files = local.fileCount
        var bytes = local.bytesFreed

        if let url = resolveBookmarkedURL() {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let subjects = url.appendingPathComponent("VeritasBackup", isDirectory: true)
                .appendingPathComponent("Subjects", isDirectory: true)
            if FileManager.default.fileExists(atPath: subjects.path) {
                bytes += Self.directoryByteCount(subjects)
                if (try? FileManager.default.removeItem(at: subjects)) != nil { files += 1 }
            }
        }

        let mb = Double(bytes) / 1_048_576.0
        var report = String(format: "Cleaned %d items • %.1f MB freed", files, mb)
        if consolidated > 0 {
            report += " • Deduplicated \(consolidated) notes"
        }
        lastCleanupReport = report
        statusMessage = report
        AppLogManager.shared.log(.info, category: "BACKUP", report)
        return (files, bytes)
    }

    nonisolated private static func directoryByteCount(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            if let attrs = try? fm.attributesOfItem(atPath: file.path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    public func restoreFromBackup(into store: VeritasLibraryStore) -> Int {
        guard let url = resolveBookmarkedURL() else {
            statusMessage = "Choose a backup folder first."
            return 0
        }
        let alreadyActive = (activeSecurityScopedURL == url)
        let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let backupRoot = url.appendingPathComponent("VeritasBackup", isDirectory: true)
        let notesBackup = backupRoot.appendingPathComponent("Notes", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: notesBackup, includingPropertiesForKeys: nil) else {
            statusMessage = "No VeritasBackup/Notes folder found."
            return 0
        }

        var restored = 0
        for file in files where file.pathExtension == "json" {
            let dst = store.notesDirectory.appendingPathComponent(file.lastPathComponent)
            if FileManager.default.fileExists(atPath: dst.path) {
                try? FileManager.default.removeItem(at: dst)
            }
            if (try? FileManager.default.copyItem(at: file, to: dst)) != nil {
                restored += 1
            }
        }

        let assetsBackup = backupRoot.appendingPathComponent("Assets", isDirectory: true)
        if let assetFolders = try? FileManager.default.contentsOfDirectory(at: assetsBackup, includingPropertiesForKeys: nil) {
            for folder in assetFolders {
                let dst = store.assetsDirectory.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
                if FileManager.default.fileExists(atPath: dst.path) {
                    try? FileManager.default.removeItem(at: dst)
                }
                try? FileManager.default.copyItem(at: folder, to: dst)
            }
        }

        statusMessage = "Restored \(restored) notes & assets"
        return restored
    }

    private func resolveBookmarkedURL() -> URL? {
        if let activeSecurityScopedURL {
            return activeSecurityScopedURL
        }
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            do {
                let url = try URL(
                    resolvingBookmarkData: data,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                )
                if stale {
                    savePickedFolderBookmark(url: url)
                }
                return url
            } catch {
                AppLogManager.shared.log(.warning, category: "BACKUP", "Saved folder bookmark could not resolve: \(error.localizedDescription)")
            }
        }
        if let activeFallbackURL {
            return activeFallbackURL
        }
        if let path = UserDefaults.standard.string(forKey: fallbackPathKey) {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return nil
    }

    private func restoreSavedFolderDisplayName() {
        if let url = resolveBookmarkedURL() {
            let isBuiltInBackups: Bool = {
                guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
                let builtIn = docs.appendingPathComponent("Backups", isDirectory: true).standardizedFileURL.path
                return url.standardizedFileURL.path == builtIn
            }()
            if isBuiltInBackups {
                destinationName = "On My iPad • Veritas/Backups"
                statusMessage = "Connected to On My iPad -> Veritas -> Backups"
                return
            }
            let rawName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (!rawName.isEmpty && rawName != "/")
                ? rawName
                : FileManager.default.displayName(atPath: url.path)
            destinationName = displayName.isEmpty ? "Connected Folder" : displayName
            statusMessage = "Connected to \(destinationName ?? url.lastPathComponent)"
        }
    }
}

private final class NativeFolderPickerCoordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private let onPick: @MainActor @Sendable (URL?) -> Void
    private let onFinish: @MainActor @Sendable () -> Void
    private var didFinish = false

    init(
        onPick: @escaping @MainActor @Sendable (URL?) -> Void,
        onFinish: @escaping @MainActor @Sendable () -> Void
    ) {
        self.onPick = onPick
        self.onFinish = onFinish
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let pickedURL = urls.first
        MainActor.assumeIsolated {
            guard !didFinish else { return }
            didFinish = true
            onPick(pickedURL)
            onFinish()
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        AppLogManager.shared.log(.info, category: "BACKUP", "Native folder picker cancelled by user")
        MainActor.assumeIsolated {
            guard !didFinish else { return }
            didFinish = true
            onFinish()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        AppLogManager.shared.log(.info, category: "BACKUP", "Native folder picker swiped away")
        MainActor.assumeIsolated {
            guard !didFinish else { return }
            didFinish = true
            onFinish()
        }
    }
}

/// SwiftUI wrapper around UIDocumentPickerViewController for exporting a Veritas backup snapshot.
public struct BackupExportPickerView: UIViewControllerRepresentable {
    public let exportURL: URL
    public let onComplete: (URL?) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(exportURL: URL, onComplete: @escaping (URL?) -> Void) {
        self.exportURL = exportURL
        self.onComplete = onComplete
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [exportURL], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: BackupExportPickerView
        init(parent: BackupExportPickerView) { self.parent = parent }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onComplete(urls.first)
            parent.dismiss()
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

/// SwiftUI wrapper around UIDocumentPickerViewController for picking Files/iCloud Drive/Google Drive folders.
public struct FolderPickerView: UIViewControllerRepresentable {
    public let onPick: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(onPick: @escaping (URL) -> Void) {
        self.onPick = onPick
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: FolderPickerView
        init(parent: FolderPickerView) { self.parent = parent }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                parent.onPick(first)
            }
            parent.dismiss()
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

/// SwiftUI single-file (`asCopy: true`) picker for restoring `.veritasbackup` or `.veritas` backups from iCloud Drive / Google Drive / Files.
public struct BackupArchiveImportPickerView: UIViewControllerRepresentable {
    public let onPick: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(onPick: @escaping (URL) -> Void) {
        self.onPick = onPick
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let backupType = UTType(filenameExtension: "veritasbackup") ?? .data
        let veritasType = UTType(filenameExtension: "veritas") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [backupType, veritasType, .data, .json], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: BackupArchiveImportPickerView
        init(parent: BackupArchiveImportPickerView) { self.parent = parent }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                parent.onPick(first)
            }
            parent.dismiss()
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}
