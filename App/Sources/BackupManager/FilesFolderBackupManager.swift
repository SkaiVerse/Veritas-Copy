import Foundation
import UIKit
import UniformTypeIdentifiers
import SwiftUI
import Compression
import DocumentModel

/// Sideloadly-safe, cloud-agnostic backup manager using UIDocumentPickerViewController,
/// security-scoped bookmarks, NSFileCoordinator, and content-addressed asset deduplication.
/// Works identically across Google Drive, OneDrive, Dropbox, iCloud Drive, Nextcloud, NAS/SMB, and Files.
@MainActor
public final class FilesFolderBackupManager: ObservableObject {
    private let bookmarkKey = "com.veritas.backup.folderBookmark"
    private let fallbackPathKey = "com.veritas.backup.folderPathFallback"
    private let displayNameCacheKey = "com.veritas.backup.folderDisplayName"

    @Published public private(set) var destinationName: String?
    @Published public private(set) var lastBackupDate: Date?
    @Published public private(set) var statusMessage: String = "No custom folder selected (use Built-in Files or Connect Folder)"
    @Published public private(set) var lastCleanupReport: String?
    @Published public private(set) var needsFolderReconnect: Bool = false
    @Published public private(set) var reconnectMessage: String?
    @Published public private(set) var conflictNoticeMessage: String?
    @Published public private(set) var storageBreakdown: VeritasLibraryStore.LibraryStorageBreakdown = .init()

    public func clearConflictNotice() {
        conflictNoticeMessage = nil
    }
    /// True while a heavy backup/export/restore/cleanup operation is running off the main actor.
    /// Settings can bind spinners and disable buttons to prevent double-triggered work.
    @Published public private(set) var isBusy: Bool = false

    private var activePickerCoordinator: NativeFolderPickerCoordinator?
    private var isPresentingPicker = false
    private var pendingAutoSyncWorkItem: DispatchWorkItem?
    private var activeFallbackURL: URL?
    private var activeSecurityScopedURL: URL?
    private var isBackupInFlight = false
    private var pendingResyncStore: VeritasLibraryStore?

    public init() {
        if let cachedName = UserDefaults.standard.string(forKey: displayNameCacheKey), !cachedName.isEmpty {
            destinationName = cachedName
            statusMessage = "Connected to \(cachedName)"
        }
        Task { [weak self] in
            await self?.restoreSavedFolderDisplayNameAsync()
        }
    }

    // MARK: - Busy Gate Helpers

    /// Nesting depth for in-flight operations so overlapping work (an auto-sync that lands
    /// mid-cleanup, a nested breakdown refresh) can never clear `isBusy` for another task.
    private var busyDepth = 0

    /// Claims the busy flag so a second tap cannot start overlapping disk/cloud work.
    /// Pass `exclusive: false` for background/queued work that must run even when another
    /// operation owns the flag (for example `scheduleAutoSync` firing during a cleanup).
    @discardableResult
    private func beginBusy(_ message: String, exclusive: Bool = true) -> Bool {
        if exclusive && busyDepth > 0 {
            statusMessage = "Another backup task is still running…"
            return false
        }
        busyDepth += 1
        isBusy = true
        statusMessage = message
        return true
    }

    private func endBusy() {
        busyDepth = max(0, busyDepth - 1)
        isBusy = busyDepth > 0
        if !isBusy, !isBackupInFlight, let queuedStore = pendingResyncStore {
            pendingResyncStore = nil
            DispatchQueue.main.async { [weak self] in
                self?.backupLibrary(store: queuedStore)
            }
        }
    }

    // MARK: - Manifest & Portable Snapshot Schemas

    private struct VeritasFullLibraryBackup: Codable {
        let formatVersion: Int
        let exportedAt: Date
        let manifest: VeritasLibraryStore.LibraryManifest
        let documents: [VeritasDocument]
        let assetsByNoteID: [String: [String: Data]]
        /// Content-addressed shared files (`Assets/<sha256>.<ext>`). Absent in older backups.
        let globalAssets: [String: Data]?
        /// Custom cutout stickers (`Stickers/<filename>`). Absent in older backups.
        let customStickers: [String: Data]?
        let collectionFiles: [String: Data]?
    }

    private struct BackupManifestNoteRecord: Codable, Sendable {
        let id: UUID
        let filename: String
        let title: String
        let modifiedAt: Date
        let contentSHA256: String
    }

    private struct BackupManifestAssetRecord: Codable, Sendable {
        let filename: String
        let sha256: String
        let byteSize: Int64
    }

    private struct CloudBackupManifest: Codable, Sendable {
        let schemaVersion: Int
        let lastBackupTimestamp: Date
        let notes: [BackupManifestNoteRecord]
        let assets: [BackupManifestAssetRecord]
        let stickers: [BackupManifestAssetRecord]?
        let libraryManifest: VeritasLibraryStore.LibraryManifest?
        let collections: LibraryCollectionBackup?

        var supportsCollectionRestore: Bool {
            schemaVersion < 3 || (schemaVersion == 3 && collections?.hashes.isEmpty == false)
        }
    }

    private struct IncrementalBackupSummary: Sendable {
        let totalNotes: Int
        let totalCollections: Int
        var count: Int { totalNotes + totalCollections }
        let uploadedNotes: Int
        let uploadedAssets: Int
        let skippedAssets: Int
    }

    // MARK: - Connection & Folder Pickers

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
        lastBackupDate = nil
        activeFallbackURL = target
        UserDefaults.standard.set(target.path, forKey: fallbackPathKey)
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        needsFolderReconnect = false
        reconnectMessage = nil
        destinationName = "On My iPad • Veritas/Backups"
        UserDefaults.standard.set("On My iPad • Veritas/Backups", forKey: displayNameCacheKey)
        statusMessage = "Connected to On My iPad -> Veritas -> Backups"
        AppLogManager.shared.log(.info, category: "BACKUP", "Connected built-in On My iPad Backups folder")
        backupLibrary(store: store)
    }

    /// A provider may hand back a temporary import copy. Never sync to that copy.
    func connectPickedFolder(_ url: URL, store: VeritasLibraryStore) {
        guard !isBusy else {
            statusMessage = "Wait for the current backup task to finish and try again."
            return
        }
        let fm = FileManager.default
        var temporaryRoots = [fm.temporaryDirectory]
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            temporaryRoots.append(docs.appendingPathComponent("Inbox", isDirectory: true))
        }
        let path = url.standardizedFileURL.path
        guard !temporaryRoots.contains(where: {
            let root = $0.standardizedFileURL.path
            return path == root || path.hasPrefix(root + "/")
        }) else {
            statusMessage = "Unable to sync to a temporary copy. Turn off Fix File Picker (legacy) in LiveContainer and choose the folder again."
            return
        }
        savePickedFolderBookmark(url: url)
        lastBackupDate = nil
        backupLibrary(store: store)
    }

    // MARK: - Portable Backup Export & Restore (.zip + Legacy .veritasbackup / .veritas)

    /// Packages notes, Collections, referenced assets, stickers and the manifest into a portable ZIP
    /// using `NSFileCoordinator(.forUploading)` so users can upload to Google Drive, OneDrive, Dropbox, USB, or PC.
    /// Hashing/compression runs on a background utility task so the Settings sheet never stalls.
    public func preparePortableZipBackup(store: VeritasLibraryStore) async -> (url: URL, count: Int)? {
        guard beginBusy("Preparing portable .zip backup…") else { return nil }
        defer { endBusy() }
        do {
            let prepared = try await Task.detached(priority: .utility) { () throws -> (url: URL, count: Int) in
                Self.cleanupTemporaryBackupArchives()
                let fm = FileManager.default
                let stagingRoot = fm.temporaryDirectory.appendingPathComponent("VeritasZipStaging-\(UUID().uuidString.prefix(8))", isDirectory: true)
                defer { try? fm.removeItem(at: stagingRoot) }

                try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                let summary = try Self.writeCompleteBackup(
                    toBackupRoot: stagingRoot,
                    store: store,
                    autoExportSubjectsOverride: false
                )

                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd-HHmm"
                let zipName = "Veritas-Backup-\(df.string(from: Date())).zip"
                let finalZipURL = fm.temporaryDirectory.appendingPathComponent(zipName)
                if fm.fileExists(atPath: finalZipURL.path) {
                    try? fm.removeItem(at: finalZipURL)
                }

                var coordError: NSError?
                var copyError: Error?
                let coordinator = NSFileCoordinator()
                coordinator.coordinate(readingItemAt: stagingRoot, options: .forUploading, error: &coordError) { zippedTempURL in
                    do {
                        try fm.copyItem(at: zippedTempURL, to: finalZipURL)
                    } catch {
                        copyError = error
                    }
                }
                if let coordError { throw coordError }
                if let copyError { throw copyError }
                return (finalZipURL, summary.count)
            }.value

            lastBackupDate = Date()
            statusMessage = "Prepared portable .zip (\(prepared.count) library items)"
            AppLogManager.shared.log(.info, category: "BACKUP", "Prepared portable .zip archive \(prepared.url.lastPathComponent) (\(prepared.count) library items)")
            return prepared
        } catch {
            statusMessage = "Could not create portable .zip backup: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "preparePortableZipBackup failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Legacy `.veritasbackup` single-file exporter preserved for backwards compatibility.
    public func prepareSingleFileCloudBackup(store: VeritasLibraryStore) async -> (url: URL, count: Int)? {
        guard beginBusy("Preparing backup file…") else { return nil }
        defer { endBusy() }
        do {
            let prepared = try await Task.detached(priority: .utility) { () throws -> (url: URL, count: Int) in
                Self.cleanupTemporaryBackupArchives()
                store.flushPendingSaves()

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

                var customStickers: [String: Data] = [:]
                if let stickerFiles = try? FileManager.default.contentsOfDirectory(at: store.stickersDirectory, includingPropertiesForKeys: [.isDirectoryKey]) {
                    for sf in stickerFiles {
                        let isDir = (try? sf.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                        let name = sf.lastPathComponent
                        if isDir || name.hasPrefix(".") { continue }
                        if let bytes = try? Data(contentsOf: sf) {
                            customStickers[name] = bytes
                        }
                    }
                }

                let collections = try store.collections.legacyBackupFiles()
                let payload = VeritasFullLibraryBackup(
                    formatVersion: collections.isEmpty ? 2 : 3,
                    exportedAt: Date(),
                    manifest: manifest,
                    documents: docs,
                    assetsByNoteID: assetsMap,
                    globalAssets: globalAssets.isEmpty ? nil : globalAssets,
                    customStickers: customStickers.isEmpty ? nil : customStickers,
                    collectionFiles: collections.isEmpty ? nil : collections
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
                return (outURL, docs.count + collections.count)
            }.value

            lastBackupDate = Date()
            statusMessage = "Prepared backup (\(prepared.count) library items) for cloud upload"
            AppLogManager.shared.log(.info, category: "BACKUP", "Prepared portable backup \(prepared.url.lastPathComponent) (\(prepared.count) library items)")
            return prepared
        } catch {
            statusMessage = "Could not build backup file: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "prepareSingleFileCloudBackup failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Restores a portable `.zip`, `.veritasbackup` (full library), or `.veritas` (single note) file picked from any cloud provider.
    /// Unzip, decode, hashing, and merge work all run on a background utility task.
    @discardableResult
    public func restoreSingleFileCloudBackup(
        from url: URL,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy = .keepNewer
    ) async -> Int {
        guard beginBusy("Restoring from \(url.lastPathComponent)…") else { return 0 }
        defer { endBusy() }
        do {
            let result = try await Task.detached(priority: .utility) { () throws -> (count: Int, message: String, conflictNotice: String?) in
                try Self.performSingleFileRestore(from: url, into: store, conflictPolicy: conflictPolicy)
            }.value
            statusMessage = result.message
            if let notice = result.conflictNotice {
                conflictNoticeMessage = notice
            }
            AppLogManager.shared.log(.info, category: "BACKUP", result.message)
            await refreshStorageBreakdown(store: store)
            return result.count
        } catch {
            statusMessage = "Restore failed: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Restore from \(url.lastPathComponent) failed: \(error.localizedDescription)")
            return 0
        }
    }

    /// Nonisolated restore engine: safe to run on a background task (no UI or actor state touched).
    nonisolated private static func performSingleFileRestore(
        from url: URL,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy
    ) throws -> (count: Int, message: String, conflictNotice: String?) {
        // Recent edits must be on disk before the merge compares/overwrites notes.
        store.flushPendingSaves()
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let rawData = try coordinatedReadData(at: url)
        let sourceName = url.lastPathComponent

        // 1. Standard .zip backup archive (detect by extension or PK\x03\x04 magic bytes)
        let isZipMagic = rawData.count >= 4
            && rawData[rawData.startIndex] == 0x50
            && rawData[rawData.startIndex + 1] == 0x4B
            && rawData[rawData.startIndex + 2] == 0x03
            && rawData[rawData.startIndex + 3] == 0x04
        if url.pathExtension.lowercased() == "zip" || isZipMagic {
            let restored = try restoreFromPortableZipData(
                rawData,
                sourceName: sourceName,
                into: store,
                conflictPolicy: conflictPolicy
            )
            return (
                restored.restoredNotes,
                "Restored \(restored.restoredNotes) notes (\(restored.copiedAssets) new assets, \(restored.skippedNotes) unchanged) from \(sourceName)." + restored.collections.summary,
                restored.conflictNotice
            )
        }

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let payloadData = (try? (rawData as NSData).decompressed(using: .zlib) as Data) ?? rawData

        // 2. Legacy/v2 .veritasbackup archive
        if let backup = try? dec.decode(VeritasFullLibraryBackup.self, from: payloadData) {
            guard backup.formatVersion <= 3, backup.formatVersion < 3 || backup.collectionFiles != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let collections = store.collections.restoreLegacyBackupFiles(backup.collectionFiles, policy: conflictPolicy)
            var currentManifest = store.loadManifestOrBootstrap()
            mergeCatalogMetadata(from: backup.manifest, into: &currentManifest)

            var existingSummariesByID = NoteCardSummary.latestByID(currentManifest.summaries)
            var restoredCount = 0
            var unreadableSkippedCount = 0

            var globalRemap: [String: String] = [:]
            if let globalAssets = backup.globalAssets {
                for (name, bytes) in globalAssets {
                    let ext = (name as NSString).pathExtension.lowercased()
                    if VeritasLibraryStore.isContentAddressedAssetName(name) {
                        let dst = store.globalAssetURL(for: name)
                        if !FileManager.default.fileExists(atPath: dst.path) {
                            try? FileManager.default.createDirectory(at: store.assetsDirectory, withIntermediateDirectories: true)
                            try? bytes.write(to: dst, options: .atomic)
                        }
                    } else {
                        let mapped = store.importDeduplicatedAssetData(bytes, fileExtension: ext.isEmpty ? "pdf" : ext)
                        if mapped != name { globalRemap[name] = mapped }
                    }
                }
            }

            let archivedCards = NoteCardSummary.latestByID(backup.manifest.summaries)
            for restoredDoc in backup.documents {
                var doc = restoredDoc
                let localNoteURL = store.notesDirectory.appendingPathComponent("\(doc.id.uuidString).veritas.json")
                let existingFileExists = FileManager.default.fileExists(atPath: localNoteURL.path)
                let existing = try? store.loadDocument(id: doc.id)
                guard shouldApplyIncomingNote(existing: existing, existingFileExists: existingFileExists, incoming: doc, policy: conflictPolicy) else {
                    if existing == nil && existingFileExists {
                        unreadableSkippedCount += 1
                        AppLogManager.shared.log(.warning, category: "BACKUP", "Skipped overwriting unreadable local note \(doc.id) under \(conflictPolicy.rawValue)")
                    }
                    continue
                }
                if let noteAssets = backup.assetsByNoteID[doc.id.uuidString], !noteAssets.isEmpty {
                    PDFAndExportManager.installRestoredAssets(
                        noteAssets,
                        into: &doc,
                        assetDirectory: store.assetDirectory(for: doc.id),
                        store: store
                    )
                }
                if !globalRemap.isEmpty {
                    remapAssetFilenames(in: &doc, using: globalRemap)
                }
                try store.saveDocument(doc)
                invalidateRestoredNoteCaches(doc.id, store: store)
                // A legacy manifest may predate the document's layout and calendar keys.
                var summary = archivedCards[doc.id] ?? NoteCardSummary(from: doc)
                summary.isTextDocument = doc.layoutMode == .textDocument
                summary.isWhiteboard = doc.layoutMode == .whiteboard
                summary.dailyDate = summary.isTextDocument ? doc.dailyDate : nil
                summary.deletedAt = doc.deletedAt
                existingSummariesByID[doc.id] = summary
                restoredCount += 1
            }
            currentManifest.summaries = Array(existingSummariesByID.values)
            try store.saveManifest(currentManifest)
            if let stickers = backup.customStickers, !stickers.isEmpty {
                try? FileManager.default.createDirectory(at: store.stickersDirectory, withIntermediateDirectories: true)
                for (name, bytes) in stickers {
                    let dst = store.stickersDirectory.appendingPathComponent(name)
                    if !FileManager.default.fileExists(atPath: dst.path) {
                        try? bytes.write(to: dst, options: .atomic)
                    }
                }
            }
            let conflictNotice: String? = unreadableSkippedCount > 0
                ? "Skipped \(unreadableSkippedCount) unreadable local note(s) while restoring from \(sourceName) under '\(conflictPolicy.rawValue)'. Switch conflict policy to Overwrite Local to replace them."
                : nil
            let notices = [conflictNotice, collections.notice].compactMap { $0 }
            return (restoredCount, "Restored \(restoredCount) notes & folders from \(sourceName)." + collections.summary,
                    notices.isEmpty ? nil : notices.joined(separator: " "))
        }

        // 3. Single .veritas note file
        let imported = try PDFAndExportManager.importVeritasArchive(from: rawData)
        var doc = imported.document
        var manifest = store.loadManifestOrBootstrap()
        if manifest.summaries.contains(where: { $0.id == doc.id }) {
            doc.renewIdentityForCopy()
        }
        if !imported.assets.isEmpty {
            PDFAndExportManager.installRestoredAssets(
                imported.assets,
                into: &doc,
                assetDirectory: store.assetDirectory(for: doc.id),
                store: store
            )
        }
        // Re-home to a real folder so an imported note can never be invisible in the library grid.
        let validSubjectIDs = Set(manifest.subjects.map(\.id))
        if doc.subjectId == nil || !validSubjectIDs.contains(doc.subjectId!) {
            doc.subjectId = manifest.subjects.first(where: { $0.name == "Welcome" })?.id ?? manifest.subjects.first?.id
        }
        try store.saveDocument(doc)
        invalidateRestoredNoteCaches(doc.id, store: store)
        manifest.summaries.insert(NoteCardSummary(from: doc), at: 0)
        try store.saveManifest(manifest)
        return (1, "Restored '\(doc.title)' from \(sourceName)", nil)
    }

    /// Restored JSON overwrites the previous note body, so drop regenerable thumbnails to
    /// force Library previews to re-render immediately instead of showing a stale page image.
    nonisolated private static func invalidateRestoredNoteCaches(_ noteID: UUID, store: VeritasLibraryStore) {
        store.removeThumbnails(for: noteID)
        ThumbnailMemoryCache.shared.invalidate(noteID: noteID)
    }

    nonisolated private static func restoreFromPortableZipData(
        _ zipData: Data,
        sourceName: String,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy
    ) throws -> RestoreResult {
        let fm = FileManager.default
        let tempUnpack = fm.temporaryDirectory.appendingPathComponent("VeritasUnpack-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? fm.removeItem(at: tempUnpack) }

        try fm.createDirectory(at: tempUnpack, withIntermediateDirectories: true)
        let extractedFiles = try ZipArchiveExtractor.extract(zipData: zipData, to: tempUnpack)
        guard extractedFiles > 0 else {
            throw NSError(domain: "VeritasBackup", code: 2, userInfo: [NSLocalizedDescriptionKey: "The selected .zip archive was empty."])
        }

        // ZIP extraction may omit empty Notes/ directories in a Collections-only library.
        let rootCandidate = resolveBackupLocation(from: tempUnpack)?.backupRoot ?? tempUnpack
        let result = try restoreDirectoryContents(fromBackupRoot: rootCandidate, into: store, conflictPolicy: conflictPolicy)
        AppLogManager.shared.log(.info, category: "BACKUP", "Restored \(result.restoredNotes) notes from .zip \(sourceName)")
        return result
    }

    /// Creates a complete backup folder on disk ready for iPadOS SwiftUI export sheets.
    /// The package is staged on a background utility task so large libraries never freeze Settings.
    public func prepareBackupStagingFolder(store: VeritasLibraryStore) async -> (url: URL, count: Int)? {
        guard beginBusy("Preparing backup folder…") else { return nil }
        defer { endBusy() }
        do {
            let prepared = try await Task.detached(priority: .utility) { () throws -> (url: URL, count: Int) in
                let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
                if FileManager.default.fileExists(atPath: stagingRoot.path) {
                    try FileManager.default.removeItem(at: stagingRoot)
                }
                let summary = try Self.writeCompleteBackup(toBackupRoot: stagingRoot, store: store)
                return (stagingRoot, summary.count)
            }.value
            return prepared
        } catch {
            statusMessage = "Backup package error: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Prepare backup staging failed: \(error.localizedDescription)")
            return nil
        }
    }

    public func markExportCompleted(count: Int, destinationLabel: String?) {
        lastBackupDate = Date()
        statusMessage = "Saved \(count) library items & assets to \(destinationLabel ?? "Files")"
        cleanupBackupStagingFolder()
        Self.cleanupTemporaryBackupArchives()
        AppLogManager.shared.log(.info, category: "BACKUP", "Exported VeritasBackup (\(count) library items) to Files")
    }

    public func cleanupBackupStagingFolder() {
        let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
        if FileManager.default.fileExists(atPath: stagingRoot.path) {
            try? FileManager.default.removeItem(at: stagingRoot)
        }
    }

    /// Sweeps stale `Veritas-Backup-*.zip` / `*.veritasbackup` exports out of the temp directory so
    /// repeated exports cannot grow on-device storage without bound. The newest archive is kept
    /// because a share sheet may still be presenting it.
    nonisolated public static func cleanupTemporaryBackupArchives(olderThan maxAge: TimeInterval = 3600) {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory
        guard let entries = try? fm.contentsOfDirectory(
            at: temp,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]
        ) else { return }

        let candidates = entries.filter { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("Veritas-Backup-") else { return false }
            let ext = url.pathExtension.lowercased()
            guard ext == "zip" || ext == "veritasbackup" else { return false }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            return !isDir
        }
        guard !candidates.isEmpty else { return }

        let sorted = candidates.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return l > r
        }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for (index, url) in sorted.enumerated() where index > 0 {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            guard modified < cutoff else { continue }
            coordinatedRemoveItem(at: url)
        }
    }

    /// Deletes cloud-folder items through `NSFileCoordinator(.forDeleting)` so Google Drive,
    /// OneDrive, and Dropbox File Providers finalize the removal instead of creating conflicts.
    nonisolated private static func coordinatedRemoveItem(at url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { targetURL in
            try? fm.removeItem(at: targetURL)
        }
        if let coordError {
            AppLogManager.shared.log(.warning, category: "BACKUP", "Coordinated delete failed for \(url.lastPathComponent): \(coordError.localizedDescription)")
        }
    }

    /// Automatically syncs the library to the connected Drive/Files folder after edits (no-op if disconnected).
    public func scheduleAutoSync(store: VeritasLibraryStore, delay: TimeInterval = 2.0) {
        guard destinationName != nil, !needsFolderReconnect else { return }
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

    /// Presents UIDocumentPicker(forExporting:) so saving inside empty cloud or Files folders works reliably.
    /// The staging package is written on a background task before the sheet is presented.
    @MainActor
    public func exportBackupToFilesApp(store: VeritasLibraryStore) async {
        guard !isPresentingPicker else { return }
        guard let presenter = Self.topMostViewController() else {
            statusMessage = "Unable to open export sheet"
            return
        }
        guard beginBusy("Preparing backup folder…") else { return }

        let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
        do {
            let summary = try await Task.detached(priority: .utility) { () throws -> IncrementalBackupSummary in
                let fm = FileManager.default
                if fm.fileExists(atPath: stagingRoot.path) {
                    try fm.removeItem(at: stagingRoot)
                }
                return try Self.writeCompleteBackup(toBackupRoot: stagingRoot, store: store)
            }.value
            endBusy()
            isPresentingPicker = true
            let picker = UIDocumentPickerViewController(forExporting: [stagingRoot], asCopy: true)
            picker.modalPresentationStyle = .formSheet
            let coordinator = NativeFolderPickerCoordinator(
                onPick: { [weak self] url in
                    self?.lastBackupDate = Date()
                    self?.statusMessage = "Exported \(summary.totalNotes) notes and \(summary.totalCollections) Collections & assets to \(url?.lastPathComponent ?? "Files")"
                    AppLogManager.shared.log(.info, category: "BACKUP", "Exported VeritasBackup (\(summary.totalNotes) notes and \(summary.totalCollections) Collections) to Files")
                },
                onFinish: { [weak self] in
                    self?.activePickerCoordinator = nil
                    FilesFolderBackupManager.cleanupTemporaryBackupArchives()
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
            endBusy()
            isPresentingPicker = false
            statusMessage = "Backup package error: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Export backup package failed: \(error.localizedDescription)")
        }
    }

    /// Zero-fail one-tap backup directly into On My iPad -> Veritas -> Backups (exposed via UIFileSharingEnabled).
    public func backupToAppDocumentsFolder(store: VeritasLibraryStore) async {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            statusMessage = "Documents folder unavailable"
            return
        }
        guard beginBusy("Saving built-in Files backup…") else { return }
        defer { endBusy() }
        let target = docs.appendingPathComponent("Backups/VeritasBackup", isDirectory: true)
        do {
            let summary = try await Task.detached(priority: .utility) { () throws -> IncrementalBackupSummary in
                try Self.writeCompleteBackup(toBackupRoot: target, store: store)
            }.value
            lastBackupDate = Date()
            statusMessage = "Saved \(summary.totalNotes) notes and \(summary.totalCollections) Collections + assets to On My iPad -> Veritas -> Backups"
            AppLogManager.shared.log(.info, category: "BACKUP", "Saved built-in Files backup (\(summary.totalNotes) notes and \(summary.totalCollections) Collections)")
            await refreshStorageBreakdown(store: store)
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

    // MARK: - Security-Scoped Bookmarks

    public func savePickedFolderBookmark(url: URL) {
        if let prev = activeSecurityScopedURL, prev != url {
            prev.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
        }
        let accessed = activeSecurityScopedURL == url || url.startAccessingSecurityScopedResource()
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
        needsFolderReconnect = false
        reconnectMessage = nil

        do {
            let bookmark: Data
            do {
                bookmark = try url.bookmarkData(
                    options: .minimalBookmark,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            } catch {
                AppLogManager.shared.log(.warning, category: "BACKUP", "Minimal bookmark failed (\(error.localizedDescription)); retrying default options")
                bookmark = try url.bookmarkData(
                    options: [],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            }
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            UserDefaults.standard.set(finalName, forKey: displayNameCacheKey)
            destinationName = finalName
            statusMessage = "Connected to \(finalName)"
            AppLogManager.shared.log(.info, category: "BACKUP", "Connected backup folder: \(finalName)")
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            UserDefaults.standard.set(finalName, forKey: displayNameCacheKey)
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
        UserDefaults.standard.removeObject(forKey: displayNameCacheKey)
        activeFallbackURL = nil
        destinationName = nil
        needsFolderReconnect = false
        reconnectMessage = nil
        statusMessage = "Disconnected"
    }

    // MARK: - Incremental Sync Engine (Cloud-Agnostic, Zero Duplicates)

    public func backupLibrary(store: VeritasLibraryStore) {
        guard let url = resolveBookmarkedURL() else {
            if !needsFolderReconnect {
                statusMessage = "Choose a folder in Files first."
            }
            return
        }
        if isBackupInFlight {
            pendingResyncStore = store
            return
        }
        isBackupInFlight = true
        let alreadyActive = (activeSecurityScopedURL == url)
        let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()

        let isBuiltInLocal = activeFallbackURL?.standardizedFileURL.path == url.standardizedFileURL.path
            && destinationName == "On My iPad • Veritas/Backups"
        if !alreadyActive && !accessed && !isBuiltInLocal && !FileManager.default.isWritableFile(atPath: url.path) {
            isBackupInFlight = false
            needsFolderReconnect = true
            reconnectMessage = "Cloud folder access expired or provider signed out. Re-select your backup folder to resume without deleting any notes."
            statusMessage = "Backup folder access lost — tap Reconnect Folder"
            return
        }

        let folderLabel = destinationName ?? url.lastPathComponent
        let backupDir = url.appendingPathComponent("VeritasBackup", isDirectory: true)
        guard beginBusy("Syncing to \(folderLabel)…", exclusive: true) else {
            isBackupInFlight = false
            if accessed { url.stopAccessingSecurityScopedResource() }
            pendingResyncStore = store
            return
        }

        Task.detached(priority: .utility) { [weak self] in
            let sp = VeritasTelemetry.shared.signposter.beginInterval("BackupSync")
            defer {
                VeritasTelemetry.shared.signposter.endInterval("BackupSync", sp)
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            // Unwrap once here (in this concurrently-executing closure) so the nested
            // `MainActor.run` closures never reference the captured weak variable.
            guard let self else { return }
            do {
                let summary = try Self.writeCompleteBackup(toBackupRoot: backupDir, store: store)
                await MainActor.run {
                    self.isBackupInFlight = false
                    // Release the busy slot before the queued re-sync below can claim a new one.
                    self.endBusy()
                    self.needsFolderReconnect = false
                    self.reconnectMessage = nil
                    self.lastBackupDate = Date()
                    self.statusMessage = "Synced \(summary.totalNotes) notes and \(summary.totalCollections) Collections (\(summary.uploadedNotes) updated, \(summary.uploadedAssets) new assets, \(summary.skippedAssets) already synced) to \(folderLabel)"
                    AppLogManager.shared.log(.info, category: "BACKUP", self.statusMessage)
                }
                await self.refreshStorageBreakdown(store: store)
                await MainActor.run {
                    if let queuedStore = self.pendingResyncStore {
                        self.pendingResyncStore = nil
                        self.backupLibrary(store: queuedStore)
                    }
                }
            } catch {
                await MainActor.run {
                    self.isBackupInFlight = false
                    self.endBusy()
                    self.pendingResyncStore = nil
                    let nsErr = error as NSError
                    if nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError) {
                        self.needsFolderReconnect = true
                        self.reconnectMessage = "Lost permission to '\(folderLabel)'. Re-select your backup folder to resume safely."
                    }
                    self.statusMessage = "Backup error: \(error.localizedDescription)"
                    AppLogManager.shared.log(.error, category: "BACKUP", "Backup error: \(error.localizedDescription)")
                }
            }
        }
    }

    nonisolated private static func coordinatedReadData(at url: URL) throws -> Data {
        if let vals = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           vals.isUbiquitousItem == true,
           vals.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }
        var coordError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
            readResult = Result { try Data(contentsOf: coordinatedURL) }
        }
        if let coordError { throw coordError }
        return try (readResult?.get()) ?? Data(contentsOf: url)
    }

    /// Enumerates a directory through `NSFileCoordinator` so cloud File Providers
    /// (iCloud Drive, Google Drive, OneDrive, Dropbox) materialize directory entries.
    nonisolated private static func coordinatedDirectoryContents(
        at directory: URL,
        includingPropertiesForKeys keys: [URLResourceKey] = []
    ) -> [URL] {
        let fm = FileManager.default
        var coordError: NSError?
        var entries: [URL]?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: directory, options: .withoutChanges, error: &coordError) { coordinatedDir in
            entries = try? fm.contentsOfDirectory(at: coordinatedDir, includingPropertiesForKeys: keys)
        }
        return entries ?? ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? [])
    }

    /// Converts iCloud evicted placeholder names (`".<filename>.icloud"`) to their logical file URL
    /// and triggers download so `NSFileCoordinator` can read their bytes transparently.
    nonisolated private static func resolveLogicalUbiquitousEntry(_ entry: URL) -> URL {
        let name = entry.lastPathComponent
        if name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 {
            let trimmed = String(name.dropFirst(1).dropLast(".icloud".count))
            if !trimmed.isEmpty {
                let logicalURL = entry.deletingLastPathComponent().appendingPathComponent(trimmed)
                try? FileManager.default.startDownloadingUbiquitousItem(at: logicalURL)
                return logicalURL
            }
        }
        return entry
    }

    nonisolated private static func deduplicatedLogicalEntries(in directory: URL, keys: [URLResourceKey] = []) -> [URL] {
        let raw = coordinatedDirectoryContents(at: directory, includingPropertiesForKeys: keys)
        var seenNames = Set<String>()
        var result: [URL] = []
        for entry in raw {
            let resolved = resolveLogicalUbiquitousEntry(entry)
            let name = resolved.lastPathComponent
            if seenNames.insert(name).inserted {
                result.append(resolved)
            }
        }
        return result
    }

    nonisolated private static func directoryExistsCoordinated(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return true
        }
        var exists = false
        var coordError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
            var dirFlag: ObjCBool = false
            exists = fm.fileExists(atPath: coordinatedURL.path, isDirectory: &dirFlag) && dirFlag.boolValue
        }
        return exists
    }

    nonisolated private static func makeFlexibleBackupDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                let fmtFrac = ISO8601DateFormatter()
                fmtFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let d = fmtFrac.date(from: str) { return d }
                let fmtStd = ISO8601DateFormatter()
                fmtStd.formatOptions = [.withInternetDateTime]
                if let d = fmtStd.date(from: str) { return d }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
            }
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected ISO8601 date")
        }
        return dec
    }

    /// Writes bytes safely to cloud File Providers (Google Drive, OneDrive, Dropbox) using NSFileCoordinator
    /// and remove-then-write rather than `replaceItemAt` (which fails on many third-party File Providers).
    nonisolated private static func coordinatedWriteData(_ data: Data, to destination: URL,
                                                         atomicReplacement: Bool = false) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        var coordError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: destination, options: .forReplacing, error: &coordError) { targetURL in
            if atomicReplacement {
                // Never remove the last published Collection manifest before a replacement succeeds.
                do { try data.write(to: targetURL, options: .atomic) } catch { writeError = error }
                return
            }
            for attempt in 0..<2 {
                do {
                    if fm.fileExists(atPath: targetURL.path) {
                        try? fm.removeItem(at: targetURL)
                    }
                    try data.write(to: targetURL, options: [])
                    writeError = nil
                    return
                } catch {
                    writeError = error
                    if attempt == 0 {
                        Thread.sleep(forTimeInterval: 0.15)
                    }
                }
            }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }

    /// Copies a file safely to cloud File Providers using NSFileCoordinator without symlinks or `.tmp` leftovers.
    nonisolated private static func coordinatedCopyFile(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        var coordError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: destination, options: .forReplacing, error: &coordError) { targetURL in
            for attempt in 0..<2 {
                do {
                    if fm.fileExists(atPath: targetURL.path) {
                        try? fm.removeItem(at: targetURL)
                    }
                    try fm.copyItem(at: source, to: targetURL)
                    copyError = nil
                    return
                } catch {
                    copyError = error
                    if attempt == 0 {
                        Thread.sleep(forTimeInterval: 0.15)
                    }
                }
            }
        }
        if let coordError { throw coordError }
        if let copyError { throw copyError }
    }

    nonisolated private static func fileByteSize(_ url: URL) -> Int64? {
        if let vals = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = vals.fileSize {
            return Int64(size)
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let num = attrs[.size] as? NSNumber {
            return num.int64Value
        }
        return nil
    }

    nonisolated private static func writeCompleteBackup(
        toBackupRoot backupDir: URL,
        store: VeritasLibraryStore,
        autoExportSubjectsOverride: Bool? = nil
    ) throws -> IncrementalBackupSummary {
        // Debounced editor saves must hit disk before we hash/copy notes, or the
        // backup silently ships the previous revision of a note.
        store.flushPendingSaves()

        let fm = FileManager.default
        let notesBackup = backupDir.appendingPathComponent("Notes", isDirectory: true)
        let assetsBackup = backupDir.appendingPathComponent("Assets", isDirectory: true)
        try fm.createDirectory(at: notesBackup, withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsBackup, withIntermediateDirectories: true)

        let manifestDst = backupDir.appendingPathComponent("manifest.json")
        let previousManifest: CloudBackupManifest? = {
            guard fm.fileExists(atPath: manifestDst.path),
                  let data = try? coordinatedReadData(at: manifestDst) else { return nil }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            return try? dec.decode(CloudBackupManifest.self, from: data)
        }()
        let collectionDir = backupDir.appendingPathComponent("Collections", isDirectory: true)
        if previousManifest?.supportsCollectionRestore == false ||
            (previousManifest == nil && directoryExistsCoordinated(collectionDir) &&
             deduplicatedLogicalEntries(in: backupDir).contains { $0.lastPathComponent == "manifest.json" }) {
            throw NSError(domain: "VeritasBackup", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "Cannot safely update the existing Collection index. Check that the backup is downloaded and readable."
            ])
        }
        let prevNoteHashesByFilename = Dictionary(
            (previousManifest?.notes ?? []).map { ($0.filename, $0.contentSHA256) },
            uniquingKeysWith: { first, _ in first }
        )
        let prevNoteRecordsByFilename = Dictionary(
            (previousManifest?.notes ?? []).map { ($0.filename, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // 1. Incrementally sync Notes/*.veritas.json (only overwrite when content hash changed)
        let noteDirectoryListing = try? fm.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)
        let localNotes = noteDirectoryListing ?? []
        var totalNotes = 0
        var uploadedNotes = 0
        var noteRecords: [BackupManifestNoteRecord] = []

        for file in localNotes where file.lastPathComponent.hasSuffix(".veritas.json") {
            totalNotes += 1
            let filename = file.lastPathComponent
            let dst = notesBackup.appendingPathComponent(filename)
            let localHash = (try? VeritasLibraryStore.sha256Hex(ofFile: file)) ?? ""

            var needsWrite = true
            if fm.fileExists(atPath: dst.path) && !localHash.isEmpty {
                if prevNoteHashesByFilename[filename] == localHash {
                    needsWrite = false
                } else if let remoteData = try? coordinatedReadData(at: dst),
                          VeritasLibraryStore.sha256Hex(of: remoteData) == localHash {
                    needsWrite = false
                }
            }
            if needsWrite {
                try coordinatedCopyFile(from: file, to: dst)
                uploadedNotes += 1
            }

            // Unchanged notes: reuse the previous manifest record instead of re-decoding
            // every note's JSON on every incremental auto-sync.
            if !needsWrite, let previous = prevNoteRecordsByFilename[filename], !localHash.isEmpty {
                if previous.contentSHA256 == localHash {
                    noteRecords.append(previous)
                } else {
                    noteRecords.append(BackupManifestNoteRecord(
                        id: previous.id,
                        filename: previous.filename,
                        title: previous.title,
                        modifiedAt: previous.modifiedAt,
                        contentSHA256: localHash
                    ))
                }
                continue
            }

            let rawID = filename.replacingOccurrences(of: ".veritas.json", with: "")
            if let noteID = UUID(uuidString: rawID), let doc = try? store.loadDocument(id: noteID) {
                noteRecords.append(BackupManifestNoteRecord(
                    id: doc.id,
                    filename: filename,
                    title: doc.title,
                    modifiedAt: doc.modifiedAt,
                    contentSHA256: localHash
                ))
            }
        }

        // 1b. Propagate permanent local deletions. Only filenames this device previously
        // synced are touched, so notes that exist only in a multi-device cloud folder are
        // never destroyed by a device that simply has not seen them.
        if noteDirectoryListing != nil {
            let localNoteFilenames = Set(localNotes.map(\.lastPathComponent))
            for previous in (previousManifest?.notes ?? [])
            where previous.filename.hasSuffix(".veritas.json")
                && !previous.filename.contains("/")
                && !localNoteFilenames.contains(previous.filename) {
                let stale = notesBackup.appendingPathComponent(previous.filename)
                coordinatedRemoveItem(at: stale)
            }
        }

        // 2. Gather union of all asset names referenced locally OR by any .veritas.json already in the backup folder
        var unionReferenced = store.referencedAssetFilenames()
        unionReferenced.formUnion(VeritasLibraryStore.referencedAssetFilenames(inNotesDirectory: notesBackup))

        // 3. Incrementally sync Assets/<sha256>.<ext> (skip existing matching-size files to avoid cloud conflict duplicates)
        var uploadedAssets = 0
        var skippedAssets = 0
        var assetRecords: [BackupManifestAssetRecord] = []

        let localAssetEntries = (try? fm.contentsOfDirectory(at: store.assetsDirectory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
        for entry in localAssetEntries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let name = entry.lastPathComponent
            if name.hasPrefix(".") { continue }

            if isDir {
                guard UUID(uuidString: name) != nil else { continue }
                let legacyFiles = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.fileSizeKey])) ?? []
                let dstDir = assetsBackup.appendingPathComponent(name, isDirectory: true)
                var createdDir = false
                for legacyFile in legacyFiles {
                    let fName = legacyFile.lastPathComponent
                    guard unionReferenced.contains(fName) else { continue }
                    if !createdDir {
                        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
                        createdDir = true
                    }
                    let dstFile = dstDir.appendingPathComponent(fName)
                    let localSize = fileByteSize(legacyFile) ?? -1
                    if fm.fileExists(atPath: dstFile.path),
                       let remoteSize = fileByteSize(dstFile),
                       remoteSize == localSize,
                       localSize >= 0 {
                        skippedAssets += 1
                    } else {
                        try coordinatedCopyFile(from: legacyFile, to: dstFile)
                        uploadedAssets += 1
                    }
                }
            } else {
                guard unionReferenced.contains(name) else { continue }
                let dst = assetsBackup.appendingPathComponent(name)
                let localSize = fileByteSize(entry) ?? -1
                if fm.fileExists(atPath: dst.path),
                   let remoteSize = fileByteSize(dst),
                   remoteSize == localSize,
                   localSize >= 0 {
                    skippedAssets += 1
                } else {
                    try coordinatedCopyFile(from: entry, to: dst)
                    uploadedAssets += 1
                }
                let stem = (name as NSString).deletingPathExtension
                let sha = VeritasLibraryStore.isContentAddressedAssetName(name) ? stem : ((try? VeritasLibraryStore.sha256Hex(ofFile: entry)) ?? "")
                assetRecords.append(BackupManifestAssetRecord(filename: name, sha256: sha, byteSize: max(0, localSize)))
            }
        }

        // Only prune orphaned backup assets that ZERO notes locally OR remotely still reference.
        if let backupAssetEntries = try? fm.contentsOfDirectory(at: assetsBackup, includingPropertiesForKeys: [.isDirectoryKey]) {
            for entry in backupAssetEntries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    if let subFiles = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil) {
                        for sf in subFiles where !unionReferenced.contains(sf.lastPathComponent) {
                            coordinatedRemoveItem(at: sf)
                        }
                        if let rem = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil), rem.isEmpty {
                            coordinatedRemoveItem(at: entry)
                        }
                    }
                } else if !unionReferenced.contains(entry.lastPathComponent) {
                    coordinatedRemoveItem(at: entry)
                }
            }
        }

        // 3b. Incrementally sync custom stickers (`Stickers/`)
        let stickersBackup = backupDir.appendingPathComponent("Stickers", isDirectory: true)
        var stickerRecords: [BackupManifestAssetRecord] = []
        let prevStickerHashesByFilename = Dictionary(
            (previousManifest?.stickers ?? []).map { ($0.filename, $0.sha256) },
            uniquingKeysWith: { first, _ in first }
        )
        let localStickerFiles = (try? fm.contentsOfDirectory(at: store.stickersDirectory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
        if !localStickerFiles.isEmpty {
            try fm.createDirectory(at: stickersBackup, withIntermediateDirectories: true)
        }
        for stickerURL in localStickerFiles {
            let isDir = (try? stickerURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let name = stickerURL.lastPathComponent
            if isDir || name.hasPrefix(".") { continue }
            let dst = stickersBackup.appendingPathComponent(name)
            let localSize = fileByteSize(stickerURL) ?? -1
            // Always hash the real local bytes: reusing the previous manifest hash made
            // edited cutout stickers look unchanged and never upload again.
            let localHash = (try? VeritasLibraryStore.sha256Hex(ofFile: stickerURL)) ?? ""
            let prevHash = prevStickerHashesByFilename[name]
            let remoteExists = fm.fileExists(atPath: dst.path)
            let remoteSize = remoteExists ? (fileByteSize(dst) ?? -2) : -2
            let sizeDiffers = !remoteExists || localSize < 0 || remoteSize != localSize
            let hashDiffers = localHash != prevHash

            if !sizeDiffers && !hashDiffers {
                skippedAssets += 1
            } else {
                try coordinatedCopyFile(from: stickerURL, to: dst)
                uploadedAssets += 1
            }
            stickerRecords.append(BackupManifestAssetRecord(filename: name, sha256: localHash, byteSize: max(0, localSize)))
        }

        // 4. Write lightweight manifest.json (contains backup metadata + active asset inventory + library manifest)
        // Keep the prior manifest usable until every referenced Collection blob is durable.
        let staged = try LibraryCollectionBackup.stage(from: store.collections,
                                                       replacing: previousManifest?.collections) { filename, data in
            let dst = collectionDir.appendingPathComponent(filename)
            if fm.fileExists(atPath: dst.path), try coordinatedReadData(at: dst) == data { return }
            try coordinatedWriteData(data, to: dst, atomicReplacement: true)
        }
        let collections = staged.preservingMissing(from: previousManifest?.collections)
        let libraryManifest = store.loadManifestOrBootstrap()
        let cloudManifest = CloudBackupManifest(
            schemaVersion: collections.hashes.isEmpty ? 2 : 3,
            lastBackupTimestamp: Date(),
            notes: noteRecords,
            assets: assetRecords,
            stickers: stickerRecords.isEmpty ? nil : stickerRecords,
            libraryManifest: libraryManifest,
            collections: collections.hashes.isEmpty ? nil : collections
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try enc.encode(cloudManifest)
        try coordinatedWriteData(manifestData, to: manifestDst, atomicReplacement: !collections.hashes.isEmpty)
        for old in collections.supersededFiles(from: previousManifest?.collections) {
            coordinatedRemoveItem(at: collectionDir.appendingPathComponent(old))
        }

        // 5. Optional Subjects/ readable annotated PDF mirror (OFF by default)
        let shouldExportSubjects = autoExportSubjectsOverride ?? libraryManifest.settings.autoExportReadablePDFsOnBackup
        guard shouldExportSubjects else {
            return IncrementalBackupSummary(
                totalNotes: totalNotes,
                totalCollections: staged.hashes.count,
                uploadedNotes: uploadedNotes,
                uploadedAssets: uploadedAssets,
                skippedAssets: skippedAssets
            )
        }

        let subjectsBackup = backupDir.appendingPathComponent("Subjects", isDirectory: true)
        try fm.createDirectory(at: subjectsBackup, withIntermediateDirectories: true)
        let subjectNames = Dictionary(libraryManifest.subjects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for summary in libraryManifest.summaries where summary.deletedAt == nil {
            guard let doc = try? store.loadDocument(id: summary.id) else { continue }
            let rawSubject = summary.subjectId.flatMap { subjectNames[$0] } ?? "Unfiled"
            let safeSubject = rawSubject.replacingOccurrences(of: "/", with: "-")
            let subjDir = subjectsBackup.appendingPathComponent(safeSubject, isDirectory: true)
            try fm.createDirectory(at: subjDir, withIntermediateDirectories: true)
            let safeTitle = (doc.title.isEmpty ? "Note" : doc.title).replacingOccurrences(of: "/", with: "-")
            let pdfOut = subjDir.appendingPathComponent("\(safeTitle)-\(doc.id.uuidString.prefix(6)).pdf")
            let pdfData = PDFAndExportManager.exportVectorPDF(
                document: doc,
                assetDirectory: store.assetDirectory(for: doc.id),
                stickersDirectory: store.stickersDirectory,
                contentMatchesTheme: libraryManifest.settings.contentMatchesTheme
            )
            try coordinatedWriteData(pdfData, to: pdfOut)
        }

        return IncrementalBackupSummary(
            totalNotes: totalNotes,
            totalCollections: staged.hashes.count,
            uploadedNotes: uploadedNotes,
            uploadedAssets: uploadedAssets,
            skippedAssets: skippedAssets
        )
    }

    // MARK: - Storage Breakdown, Deduplication & Cleanup

    /// Refreshes storage usage counters for the Settings -> Backup & Storage dashboard.
    /// File counting runs on a background utility task; only the published snapshot is
    /// written back on the main actor.
    public func refreshStorageBreakdown(store: VeritasLibraryStore) async {
        let resolved = await resolveBookmarkedURLAsync()
        let backupRoot = resolved?.appendingPathComponent("VeritasBackup", isDirectory: true)
        var accessedURL: URL?
        if let resolved, activeSecurityScopedURL != resolved, resolved.startAccessingSecurityScopedResource() {
            accessedURL = resolved
        }
        let breakdown = await Task.detached(priority: .utility) { () -> VeritasLibraryStore.LibraryStorageBreakdown in
            return store.computeStorageBreakdown(backupRootDirectory: backupRoot)
        }.value
        if let accessedURL { accessedURL.stopAccessingSecurityScopedResource() }
        storageBreakdown = breakdown
    }

    /// One-time migration: moves duplicate per-note PDFs & imported media into shared `Assets/<sha256>.<ext>` and reports exact MB freed.
    @discardableResult
    public func deduplicateExistingLibrary(store: VeritasLibraryStore) async -> (notesUpdated: Int, filesConsolidated: Int, bytesFreed: Int64) {
        guard beginBusy("Deduplicating library…") else { return (0, 0, 0) }
        defer { endBusy() }

        // Hashing/consolidating every per-note PDF is heavy: flush first, then run off-main.
        store.flushPendingSaves()
        let result = await Task.detached(priority: .utility) { () -> (notesUpdated: Int, filesConsolidated: Int, bytesFreed: Int64) in
            return store.consolidateLegacyAssets()
        }.value

        let mb = Double(result.bytesFreed) / 1_048_576.0
        let report: String
        if result.filesConsolidated > 0 || result.notesUpdated > 0 {
            report = String(
                format: "Deduplicated %d notes • Removed %d duplicate files • %.1f MB freed",
                result.notesUpdated,
                result.filesConsolidated,
                mb
            )
        } else {
            report = "Library already deduplicated (0 legacy duplicates found)"
        }
        lastCleanupReport = report
        statusMessage = report
        AppLogManager.shared.log(.info, category: "BACKUP", report)
        await refreshStorageBreakdown(store: store)
        if result.notesUpdated > 0 {
            scheduleAutoSync(store: store, delay: 1.5)
        }
        return result
    }

    /// Settings -> Backup maintenance: removes unreferenced local assets (respecting remote references too)
    /// and optionally removes regenerable Subjects/ mirrors, reporting exact storage freed.
    @discardableResult
    public func cleanUpUnusedAssetsAndMirrors(
        store: VeritasLibraryStore,
        deleteSubjectsMirrors: Bool = true
    ) async -> (fileCount: Int, bytesFreed: Int64) {
        guard beginBusy("Cleaning up unused assets…") else { return (0, 0) }
        defer { endBusy() }

        store.flushPendingSaves()
        let resolved = await resolveBookmarkedURLAsync()
        var accessedURL: URL?
        if let resolved, activeSecurityScopedURL != resolved, resolved.startAccessingSecurityScopedResource() {
            accessedURL = resolved
        }
        let backupRoot = resolved?.appendingPathComponent("VeritasBackup", isDirectory: true)

        let outcome = await Task.detached(priority: .utility) {
            () -> (fileCount: Int, bytesFreed: Int64, notesUpdated: Int) in
            let consolidated = store.consolidateLegacyAssets()
            var additionalRemoteRefs = Set<String>()
            if let backupRoot {
                let remoteNotes = backupRoot.appendingPathComponent("Notes", isDirectory: true)
                additionalRemoteRefs = VeritasLibraryStore.referencedAssetFilenames(inNotesDirectory: remoteNotes)
            }

            let local = store.cleanUpUnusedAssets(additionalReferencedNames: additionalRemoteRefs)
            var files = local.fileCount + consolidated.filesConsolidated
            var bytes = local.bytesFreed + consolidated.bytesFreed

            if deleteSubjectsMirrors, let backupRoot {
                let subjects = backupRoot.appendingPathComponent("Subjects", isDirectory: true)
                if FileManager.default.fileExists(atPath: subjects.path) {
                    let mirrorBytes = FilesFolderBackupManager.directoryByteCount(subjects)
                    if (try? FileManager.default.removeItem(at: subjects)) != nil {
                        bytes += mirrorBytes
                        files += 1
                    }
                }
            }
            return (files, bytes, consolidated.notesUpdated)
        }.value
        if let accessedURL { accessedURL.stopAccessingSecurityScopedResource() }

        let mb = Double(outcome.bytesFreed) / 1_048_576.0
        var report = String(format: "Cleaned %d items • %.1f MB freed", outcome.fileCount, mb)
        if outcome.notesUpdated > 0 {
            report += " • Deduplicated \(outcome.notesUpdated) notes"
        }
        lastCleanupReport = report
        statusMessage = report
        AppLogManager.shared.log(.info, category: "BACKUP", report)
        await refreshStorageBreakdown(store: store)
        return (outcome.fileCount, outcome.bytesFreed)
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

    // MARK: - Cloud Folder Restore & Two-Way Merge

    nonisolated private static func hasBackupContents(notes: URL) -> Bool {
        if directoryExistsCoordinated(notes) { return true }
        let root = notes.deletingLastPathComponent()
        return directoryExistsCoordinated(root.appendingPathComponent("Collections", isDirectory: true))
            && deduplicatedLogicalEntries(in: root).contains { $0.lastPathComponent == "manifest.json" }
    }

    nonisolated private static func resolveBackupLocation(from pickedURL: URL) -> (backupRoot: URL, notesDirectory: URL)? {
        let veritasSubfolder = pickedURL.appendingPathComponent("VeritasBackup", isDirectory: true)
        let veritasNotes = veritasSubfolder.appendingPathComponent("Notes", isDirectory: true)
        if hasBackupContents(notes: veritasNotes) {
            return (veritasSubfolder, veritasNotes)
        }

        let directNotes = pickedURL.appendingPathComponent("Notes", isDirectory: true)
        if hasBackupContents(notes: directNotes) {
            return (pickedURL, directNotes)
        }

        let builtInNested = pickedURL
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("VeritasBackup", isDirectory: true)
        let builtInNotes = builtInNested.appendingPathComponent("Notes", isDirectory: true)
        if hasBackupContents(notes: builtInNotes) {
            return (builtInNested, builtInNotes)
        }

        let directEntries = deduplicatedLogicalEntries(in: pickedURL)
        if directEntries.contains(where: { $0.lastPathComponent.hasSuffix(".veritas.json") }) {
            let parentRoot = pickedURL.lastPathComponent == "Notes"
                ? pickedURL.deletingLastPathComponent()
                : pickedURL
            return (parentRoot, pickedURL)
        }

        let children = coordinatedDirectoryContents(at: pickedURL, includingPropertiesForKeys: [.isDirectoryKey])
        for child in children where !child.lastPathComponent.hasPrefix(".") {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDir else { continue }
            let nestedVeritas = child.appendingPathComponent("VeritasBackup", isDirectory: true)
            let nestedVeritasNotes = nestedVeritas.appendingPathComponent("Notes", isDirectory: true)
            if hasBackupContents(notes: nestedVeritasNotes) {
                return (nestedVeritas, nestedVeritasNotes)
            }
            let childNotes = child.appendingPathComponent("Notes", isDirectory: true)
            if hasBackupContents(notes: childNotes) {
                return (child, childNotes)
            }
        }
        return nil
    }

    private typealias RestoreResult = (restoredNotes: Int, skippedNotes: Int, copiedAssets: Int,
                                       conflictNotice: String?, collections: CollectionRestoreReport)

    nonisolated private static func readBackupFolder(_ url: URL, into store: VeritasLibraryStore,
                                                     policy: BackupRestoreConflictPolicy) throws -> RestoreResult {
        guard let location = resolveBackupLocation(from: url) else {
            throw NSError(domain: "VeritasBackup", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Select the VeritasBackup folder containing notes or Collections, or compress it in Files and restore the ZIP."
            ])
        }
        return try restoreDirectoryContents(fromBackupRoot: location.backupRoot,
                                            notesDirectoryOverride: location.notesDirectory,
                                            into: store, conflictPolicy: policy)
    }

    /// Ask for the file during the drop. The provider owns this temporary folder
    /// and may remove it as soon as the completion handler returns.
    func restoreDroppedFolder(_ provider: NSItemProvider, into store: VeritasLibraryStore,
                              completion: @escaping @MainActor (Int) -> Void) -> Bool {
        guard beginBusy("Restoring folder from Files…") else { return false }
        store.flushPendingSaves()
        provider.loadFileRepresentation(forTypeIdentifier: UTType.folder.identifier) { @Sendable url, error in
            let outcome = Result<RestoreResult, Error> {
                if let error { throw error }
                guard let url else { throw CocoaError(.fileReadUnknown) }
                return try Self.readBackupFolder(url, into: store, policy: .keepNewer)
            }
            Task { @MainActor in
                let count = await self.finishFolderRestore(outcome, source: "Files", store: store)
                self.endBusy()
                completion(count)
            }
        }
        return true
    }

    /// Restores notes, Collections and missing shared assets from either the currently connected folder
    /// or any user-selected cloud folder (Google Drive, OneDrive, Dropbox, iCloud Drive, Nextcloud, SMB/NAS).
    @discardableResult
    public func restoreFromCloudFolder(
        from folderURL: URL? = nil,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy = .keepNewer
    ) async -> Int {
        guard let url = folderURL ?? resolveBookmarkedURL() else {
            statusMessage = "Choose a cloud backup folder first."
            return 0
        }
        guard beginBusy("Restoring from \(url.lastPathComponent)…") else { return 0 }
        defer { endBusy() }

        let alreadyActive = (activeSecurityScopedURL == url)
        let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        // Unsaved editor work must be included before conflict comparison & merge.
        store.flushPendingSaves()
        let outcome = await Task.detached(priority: .utility) {
            if folderURL == nil {
                // Only read the exact directory written by backupLibrary.
                return try Self.restoreDirectoryContents(
                    fromBackupRoot: url.appendingPathComponent("VeritasBackup", isDirectory: true),
                    into: store, conflictPolicy: conflictPolicy
                )
            }
            return try Self.readBackupFolder(url, into: store, policy: conflictPolicy)
        }.result
        return await finishFolderRestore(outcome, source: url.lastPathComponent, store: store)
    }

    private func finishFolderRestore(_ outcome: Result<RestoreResult, Error>, source: String,
                                     store: VeritasLibraryStore) async -> Int {
        do {
            let result = try outcome.get()
            await refreshStorageBreakdown(store: store)
            if !result.collections.summary.isEmpty {
                statusMessage = "Restored \(result.restoredNotes) notes (\(result.copiedAssets) new assets, \(result.skippedNotes) kept) from \(source)." + result.collections.summary
            } else if result.restoredNotes == 0 && result.skippedNotes == 0 {
                statusMessage = "Restore failed: " + (result.conflictNotice ?? "No readable notes in \(source).")
            } else if result.restoredNotes == 0 && result.copiedAssets == 0 && result.conflictNotice == nil {
                statusMessage = "Kept all \(result.skippedNotes) local notes. No newer notes found in \(source)."
            } else {
                statusMessage = "Restored \(result.restoredNotes) notes (\(result.copiedAssets) new assets, \(result.skippedNotes) kept) from \(source)"
            }
            if let notice = result.conflictNotice {
                conflictNoticeMessage = notice
            }
            AppLogManager.shared.log(.info, category: "BACKUP", statusMessage)
            return result.restoredNotes
        } catch {
            statusMessage = "Restore failed: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Cloud folder restore failed: \(error.localizedDescription)")
            return 0
        }
    }

    /// Backwards-compatible convenience restoring from the currently connected backup folder.
    @discardableResult
    public func restoreFromBackup(into store: VeritasLibraryStore, conflictPolicy: BackupRestoreConflictPolicy = .keepNewer) async -> Int {
        await restoreFromCloudFolder(from: nil, into: store, conflictPolicy: conflictPolicy)
    }

    nonisolated private static func restoreDirectoryContents(
        fromBackupRoot backupRoot: URL,
        notesDirectoryOverride: URL? = nil,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy
    ) throws -> RestoreResult {
        let fm = FileManager.default
        let notesBackup = notesDirectoryOverride ?? backupRoot.appendingPathComponent("Notes", isDirectory: true)
        let assetsBackup = backupRoot.appendingPathComponent("Assets", isDirectory: true)

        let noteFiles = directoryExistsCoordinated(notesBackup)
            ? deduplicatedLogicalEntries(in: notesBackup).filter { $0.lastPathComponent.hasSuffix(".veritas.json") }
            : []

        // Load backup manifest if available (supports both v2 CloudBackupManifest & v1 LibraryManifest)
        let dec = makeFlexibleBackupDecoder()
        let backupManifestURL = backupRoot.appendingPathComponent("manifest.json")
        var remoteLibManifest: VeritasLibraryStore.LibraryManifest?
        var collectionIndex: LibraryCollectionBackup?
        var invalidIndex = false
        let manifestFileEntries = deduplicatedLogicalEntries(in: backupRoot)
        let resolvedManifestURL = manifestFileEntries.first(where: { $0.lastPathComponent == "manifest.json" }) ?? backupManifestURL
        if let mData = try? coordinatedReadData(at: resolvedManifestURL) {
            if let cloud = try? dec.decode(CloudBackupManifest.self, from: mData) {
                remoteLibManifest = cloud.libraryManifest
                invalidIndex = !cloud.supportsCollectionRestore
                if !invalidIndex { collectionIndex = cloud.collections }
            } else if let v1 = try? dec.decode(VeritasLibraryStore.LibraryManifest.self, from: mData) {
                remoteLibManifest = v1
            }
        }

        let collectionDir = backupRoot.appendingPathComponent("Collections", isDirectory: true)
        let missingIndex = invalidIndex || (collectionIndex == nil && directoryExistsCoordinated(collectionDir))
        guard !noteFiles.isEmpty || collectionIndex?.hashes.isEmpty == false else {
            throw NSError(domain: "VeritasBackup", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "No readable notes or Collection index. Check the folder and download it in Files before retrying."
            ])
        }
        let collections = collectionIndex?.restore(into: store.collections, policy: conflictPolicy) { filename in
            try coordinatedReadData(at: collectionDir.appendingPathComponent(filename))
        } ?? CollectionRestoreReport()

        var currentManifest = store.loadManifestOrBootstrap()
        if let remoteLibManifest {
            mergeCatalogMetadata(from: remoteLibManifest, into: &currentManifest)
        }
        let validSubjectIDs = Set(currentManifest.subjects.map(\.id))
        let fallbackSubjectID = currentManifest.subjects.first(where: { $0.name == "Welcome" })?.id ?? currentManifest.subjects.first?.id
        var existingSummariesByID = NoteCardSummary.latestByID(currentManifest.summaries)

        // 1. Copy missing assets FIRST and deduplicate any non-content-addressed files by SHA-256 against local Assets/
        var copiedAssets = 0
        var assetRemap: [String: String] = [:]
        if directoryExistsCoordinated(assetsBackup) {
            let assetEntries = deduplicatedLogicalEntries(in: assetsBackup, keys: [.isDirectoryKey])
            try fm.createDirectory(at: store.assetsDirectory, withIntermediateDirectories: true)
            let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf"]
            for entry in assetEntries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    guard UUID(uuidString: entry.lastPathComponent) != nil else { continue }
                    let localNoteAssetDir = store.assetsDirectory.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
                    let subFiles = deduplicatedLogicalEntries(in: entry)
                    for sf in subFiles {
                        let name = sf.lastPathComponent
                        if name.hasPrefix(".") { continue }
                        let ext = sf.pathExtension.lowercased()
                        guard let bytes = try? coordinatedReadData(at: sf) else { continue }
                        if audioExtensions.contains(ext) && !VeritasLibraryStore.isContentAddressedAssetName(name) {
                            let localDst = localNoteAssetDir.appendingPathComponent(name)
                            if fm.fileExists(atPath: localDst.path) { continue }
                            try fm.createDirectory(at: localNoteAssetDir, withIntermediateDirectories: true)
                            try bytes.write(to: localDst, options: .atomic)
                            copiedAssets += 1
                        } else {
                            let mapped = store.importDeduplicatedAssetData(bytes, fileExtension: ext.isEmpty ? "pdf" : ext)
                            if mapped != name { assetRemap[name] = mapped }
                            copiedAssets += 1
                        }
                    }
                } else if !entry.lastPathComponent.hasPrefix(".") {
                    let name = entry.lastPathComponent
                    if VeritasLibraryStore.isContentAddressedAssetName(name) {
                        let dst = store.globalAssetURL(for: name)
                        if fm.fileExists(atPath: dst.path) {
                            continue
                        }
                        if let bytes = try? coordinatedReadData(at: entry) {
                            try bytes.write(to: dst, options: .atomic)
                            copiedAssets += 1
                        }
                    } else {
                        let ext = entry.pathExtension.lowercased()
                        if let bytes = try? coordinatedReadData(at: entry) {
                            let digestName = "\(VeritasLibraryStore.sha256Hex(of: bytes)).\(ext.isEmpty ? "bin" : ext)"
                            let existedBefore = fm.fileExists(atPath: store.globalAssetURL(for: digestName).path)
                            let mapped = store.importDeduplicatedAssetData(bytes, fileExtension: ext.isEmpty ? "bin" : ext)
                            if mapped != name { assetRemap[name] = mapped }
                            if !existedBefore { copiedAssets += 1 }
                        }
                    }
                }
            }
        }

        // 1b. Restore custom cutout stickers into `store.stickersDirectory`
        let stickersBackup = backupRoot.appendingPathComponent("Stickers", isDirectory: true)
        if directoryExistsCoordinated(stickersBackup) {
            let stickerEntries = deduplicatedLogicalEntries(in: stickersBackup, keys: [.isDirectoryKey])
            try fm.createDirectory(at: store.stickersDirectory, withIntermediateDirectories: true)
            for entry in stickerEntries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let name = entry.lastPathComponent
                if isDir || name.hasPrefix(".") { continue }
                let dst = store.stickersDirectory.appendingPathComponent(name)
                if fm.fileExists(atPath: dst.path) { continue }
                if let bytes = try? coordinatedReadData(at: entry) {
                    try bytes.write(to: dst, options: .atomic)
                    copiedAssets += 1
                }
            }
        }

        // 2. Restore notes according to conflictPolicy, rewriting any deduplicated asset references
        var restoredNotes = 0
        var skippedNotes = 0
        var unreadableSkippedCount = 0
        var failedBackupNotes = 0
        for file in noteFiles {
            let data: Data
            do {
                data = try coordinatedReadData(at: file)
            } catch {
                failedBackupNotes += 1
                AppLogManager.shared.log(.warning, category: "BACKUP", "Failed reading backup note \(file.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            var incoming: VeritasDocument
            do {
                incoming = try dec.decode(VeritasDocument.self, from: data)
            } catch {
                failedBackupNotes += 1
                AppLogManager.shared.log(.warning, category: "BACKUP", "Failed decoding backup note \(file.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            incoming.sanitizeCanvasElements()
            let localNoteURL = store.notesDirectory.appendingPathComponent("\(incoming.id.uuidString).veritas.json")
            let existingFileExists = FileManager.default.fileExists(atPath: localNoteURL.path)
            let existing = try? store.loadDocument(id: incoming.id)
            guard shouldApplyIncomingNote(existing: existing, existingFileExists: existingFileExists, incoming: incoming, policy: conflictPolicy) else {
                if existing == nil && existingFileExists {
                    unreadableSkippedCount += 1
                    AppLogManager.shared.log(.warning, category: "BACKUP", "Skipped overwriting unreadable local note \(incoming.id) under \(conflictPolicy.rawValue)")
                }
                skippedNotes += 1
                continue
            }
            if !assetRemap.isEmpty {
                remapAssetFilenames(in: &incoming, using: assetRemap)
            }
            if incoming.deletedAt == nil {
                if let sid = incoming.subjectId, validSubjectIDs.contains(sid) {
                    // Keep valid subject folder
                } else {
                    incoming.subjectId = fallbackSubjectID
                }
            }
            try store.saveDocument(incoming)
            invalidateRestoredNoteCaches(incoming.id, store: store)
            var summary = NoteCardSummary(from: incoming)
            if let remoteSummary = remoteLibManifest?.summaries.first(where: { $0.id == incoming.id }),
               incoming.deletedAt == nil,
               let remoteSub = remoteSummary.subjectId,
               validSubjectIDs.contains(remoteSub) {
                summary.subjectId = remoteSub
            }
            existingSummariesByID[incoming.id] = summary
            restoredNotes += 1
        }

        currentManifest.summaries = Array(existingSummariesByID.values)
        try store.saveManifest(currentManifest)

        var noticeParts: [String] = []
        if let notice = collections.notice { noticeParts.append(notice) }
        if missingIndex { noticeParts.append("Collections could not be restored because the backup index is unavailable.") }
        if unreadableSkippedCount > 0 {
            noticeParts.append("Skipped \(unreadableSkippedCount) unreadable local note(s) during folder restore under '\(conflictPolicy.rawValue)'. Switch conflict policy to Overwrite Local to replace them.")
        }
        if failedBackupNotes > 0 {
            noticeParts.append("Could not read/decode \(failedBackupNotes) note file(s) from the backup folder (may still be syncing from cloud).")
        }
        let conflictNotice: String? = noticeParts.isEmpty ? nil : noticeParts.joined(separator: " ")

        return (restoredNotes, skippedNotes, copiedAssets, conflictNotice, collections)
    }

    nonisolated private static func shouldApplyIncomingNote(
        existing: VeritasDocument?,
        existingFileExists: Bool,
        incoming: VeritasDocument,
        policy: BackupRestoreConflictPolicy
    ) -> Bool {
        guard let existing else {
            if existingFileExists && policy != .overwriteLocal {
                return false
            }
            return true
        }
        switch policy {
        case .keepNewer:
            // Restoring an active note from backup should recover a locally trashed copy
            // even when moving to Trash did not bump `modifiedAt`.
            if existing.deletedAt != nil && incoming.deletedAt == nil {
                return true
            }
            return incoming.modifiedAt > existing.modifiedAt
        case .overwriteLocal:
            return true
        case .keepLocal:
            return false
        }
    }

    nonisolated private static func mergeCatalogMetadata(
        from remote: VeritasLibraryStore.LibraryManifest,
        into current: inout VeritasLibraryStore.LibraryManifest
    ) {
        var existingSubjectIDs = Set(current.subjects.map(\.id))
        for s in remote.subjects where !existingSubjectIDs.contains(s.id) {
            current.subjects.append(s)
            existingSubjectIDs.insert(s.id)
        }
        var existingDividerIDs = Set(current.dividers.map(\.id))
        for d in remote.dividers where !existingDividerIDs.contains(d.id) {
            current.dividers.append(d)
            existingDividerIDs.insert(d.id)
        }
    }

    nonisolated private static func remapAssetFilenames(in document: inout VeritasDocument, using remap: [String: String]) {
        for idx in document.pages.indices {
            if let old = document.pages[idx].pdfAssetFilename, let new = remap[old] {
                document.pages[idx].pdfAssetFilename = new
            }
        }
        for idx in document.images.indices {
            let old = document.images[idx].assetFilename
            if let new = remap[old] {
                document.images[idx].assetFilename = new
            }
        }
        for idx in document.stickers.indices {
            if let old = document.stickers[idx].customAssetFilename, let new = remap[old] {
                document.stickers[idx].customAssetFilename = new
            }
        }
        for idx in document.mediaEmbeds.indices {
            if let old = document.mediaEmbeds[idx].assetFilename, let new = remap[old] {
                document.mediaEmbeds[idx].assetFilename = new
            }
            if let oldT = document.mediaEmbeds[idx].thumbnailFilename, let newT = remap[oldT] {
                document.mediaEmbeds[idx].thumbnailFilename = newT
            }
        }
        for idx in document.audioTracks.indices {
            let old = document.audioTracks[idx].filename
            if let new = remap[old] {
                document.audioTracks[idx].filename = new
            }
        }
        document.remapTextCover(remap)
        if var cover = document.coverSpec, let oldCover = cover.customImageFilename, let newCover = remap[oldCover] {
            cover.customImageFilename = newCover
            document.coverSpec = cover
        }
    }

    // MARK: - Bookmark Resolution & Stale Auto-Refresh

    private func resolveBookmarkedURLAsync() async -> URL? {
        if let activeSecurityScopedURL {
            return activeSecurityScopedURL
        }
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            enum AsyncBookmarkOutcome: Sendable {
                case resolved(URL, stale: Bool)
                case failed(String)
            }
            let outcome = await Task.detached(priority: .utility) { () -> AsyncBookmarkOutcome in
                var stale = false
                do {
                    let url = try URL(
                        resolvingBookmarkData: data,
                        options: [],
                        relativeTo: nil,
                        bookmarkDataIsStale: &stale
                    )
                    return .resolved(url, stale: stale)
                } catch {
                    return .failed(error.localizedDescription)
                }
            }.value
            switch outcome {
            case let .resolved(url, stale):
                if stale {
                    AppLogManager.shared.log(.info, category: "BACKUP", "Refreshing stale bookmark for \(url.lastPathComponent)")
                    savePickedFolderBookmark(url: url)
                }
                return url
            case let .failed(message):
                AppLogManager.shared.log(.warning, category: "BACKUP", "Saved folder bookmark could not resolve: \(message)")
                if !needsFolderReconnect {
                    needsFolderReconnect = true
                    reconnectMessage = "Cloud folder access expired or provider was signed out. Tap Reconnect Backup Folder to resume safely without losing any notes."
                    statusMessage = "Folder access lost — reconnect to continue syncing"
                }
                return nil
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

    private func restoreSavedFolderDisplayNameAsync() async {
        if let url = await resolveBookmarkedURLAsync() {
            let isBuiltInBackups: Bool = {
                guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
                let builtIn = docs.appendingPathComponent("Backups", isDirectory: true).standardizedFileURL.path
                return url.standardizedFileURL.path == builtIn
            }()
            if isBuiltInBackups {
                destinationName = "On My iPad • Veritas/Backups"
                UserDefaults.standard.set("On My iPad • Veritas/Backups", forKey: displayNameCacheKey)
                statusMessage = "Connected to On My iPad -> Veritas -> Backups"
                return
            }
            let rawName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (!rawName.isEmpty && rawName != "/")
                ? rawName
                : FileManager.default.displayName(atPath: url.path)
            let finalName = displayName.isEmpty ? "Connected Folder" : displayName
            destinationName = finalName
            UserDefaults.standard.set(finalName, forKey: displayNameCacheKey)
            statusMessage = "Connected to \(destinationName ?? url.lastPathComponent)"
        } else if UserDefaults.standard.data(forKey: bookmarkKey) != nil {
            destinationName = "Reconnect Needed"
        }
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
                    AppLogManager.shared.log(.info, category: "BACKUP", "Refreshing stale bookmark for \(url.lastPathComponent)")
                    savePickedFolderBookmark(url: url)
                }
                return url
            } catch {
                AppLogManager.shared.log(.warning, category: "BACKUP", "Saved folder bookmark could not resolve: \(error.localizedDescription)")
                if !needsFolderReconnect {
                    needsFolderReconnect = true
                    reconnectMessage = "Cloud folder access expired or provider was signed out. Tap Reconnect Backup Folder to resume safely without losing any notes."
                    statusMessage = "Folder access lost — reconnect to continue syncing"
                }
                return nil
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
                UserDefaults.standard.set("On My iPad • Veritas/Backups", forKey: displayNameCacheKey)
                statusMessage = "Connected to On My iPad -> Veritas -> Backups"
                return
            }
            let rawName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (!rawName.isEmpty && rawName != "/")
                ? rawName
                : FileManager.default.displayName(atPath: url.path)
            let finalName = displayName.isEmpty ? "Connected Folder" : displayName
            destinationName = finalName
            UserDefaults.standard.set(finalName, forKey: displayNameCacheKey)
            statusMessage = "Connected to \(destinationName ?? url.lastPathComponent)"
        } else if UserDefaults.standard.data(forKey: bookmarkKey) != nil {
            destinationName = "Reconnect Needed"
        }
    }
}

// MARK: - Pure Swift PKZIP Extractor (Uses iOS Built-In Compression Framework)

private enum ZipArchiveExtractor {
    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let centralDirectorySignature: UInt32 = 0x0201_4B50
    private static let localHeaderSignature: UInt32 = 0x0403_4B50
    private static let zip64EntryCountSentinel: UInt16 = 0xFFFF
    private static let zip64SizeSentinel: UInt32 = 0xFFFF_FFFF

    private static func readUInt16LE(_ data: Data, base: Int, at offset: Int) -> UInt16 {
        let i = base + offset
        return UInt16(data[i]) | (UInt16(data[i + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, base: Int, at offset: Int) -> UInt32 {
        let i = base + offset
        return UInt32(data[i])
            | (UInt32(data[i + 1]) << 8)
            | (UInt32(data[i + 2]) << 16)
            | (UInt32(data[i + 3]) << 24)
    }

    private static func zip64Error() -> NSError {
        NSError(
            domain: "VeritasZip",
            code: 6,
            userInfo: [NSLocalizedDescriptionKey: "This backup archive uses ZIP64 64-bit records, which Veritas cannot read. Re-export it as a standard .zip backup."]
        )
    }

    /// Extracts a PKZIP archive using the built-in Compression framework.
    /// Reads straight out of the caller's `Data` (no whole-archive copy) so restoring a
    /// multi-hundred-megabyte backup only holds one entry's payload in memory at a time.
    static func extract(zipData rawZip: Data, to destinationDirectory: URL) throws -> Int {
        let data = rawZip
        let base = data.startIndex
        let byteCount = data.count

        guard byteCount >= 22 else {
            throw NSError(domain: "VeritasZip", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid zip archive."])
        }

        // Locate End of Central Directory (0x06054b50) scanning backward up to max comment length
        let minOffset = max(0, byteCount - 65557)
        var eocdOffset: Int?
        var idx = byteCount - 22
        while idx >= minOffset {
            if readUInt32LE(data, base: base, at: idx) == eocdSignature {
                let commentLen = Int(readUInt16LE(data, base: base, at: idx + 20))
                if idx + 22 + commentLen <= byteCount {
                    eocdOffset = idx
                    break
                }
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else {
            throw NSError(domain: "VeritasZip", code: 2, userInfo: [NSLocalizedDescriptionKey: "Zip central directory missing."])
        }

        let rawEntryCount = readUInt16LE(data, base: base, at: eocd + 10)
        let rawCentralDirOffset = readUInt32LE(data, base: base, at: eocd + 16)
        // ZIP64 archives park 0xFFFF / 0xFFFFFFFF sentinels here; refusing them is far
        // safer than silently extracting a truncated library.
        if rawEntryCount == zip64EntryCountSentinel || rawCentralDirOffset == zip64SizeSentinel {
            throw zip64Error()
        }
        let totalEntries = Int(rawEntryCount)
        let centralDirOffset = Int(rawCentralDirOffset)
        guard centralDirOffset >= 0, centralDirOffset <= eocd else {
            throw NSError(domain: "VeritasZip", code: 3, userInfo: [NSLocalizedDescriptionKey: "Corrupt zip directory offset."])
        }

        let fm = FileManager.default
        let stdDest = destinationDirectory.standardizedFileURL
        // Compare against a trailing-slash prefix so `/Dest` never matches `/DestOther/...`.
        let destPrefix = stdDest.path.hasSuffix("/") ? stdDest.path : stdDest.path + "/"
        var cursor = centralDirOffset
        var extractedCount = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= byteCount,
                  readUInt32LE(data, base: base, at: cursor) == centralDirectorySignature else {
                break
            }
            let method = readUInt16LE(data, base: base, at: cursor + 10)
            let compressedSizeRaw = readUInt32LE(data, base: base, at: cursor + 20)
            let uncompressedSizeRaw = readUInt32LE(data, base: base, at: cursor + 24)
            let nameLen = Int(readUInt16LE(data, base: base, at: cursor + 28))
            let extraLen = Int(readUInt16LE(data, base: base, at: cursor + 30))
            let commentLen = Int(readUInt16LE(data, base: base, at: cursor + 32))
            let localOffsetRaw = readUInt32LE(data, base: base, at: cursor + 42)

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= byteCount else { break }
            let entryPath = String(data: data[(base + nameStart)..<(base + nameEnd)], encoding: .utf8) ?? ""
            cursor = nameEnd + extraLen + commentLen

            if entryPath.isEmpty || entryPath.hasSuffix("/") || entryPath.hasPrefix("__MACOSX/") || entryPath.contains("..") {
                continue
            }

            let targetURL = stdDest.appendingPathComponent(entryPath).standardizedFileURL
            guard targetURL.path.hasPrefix(destPrefix) else { continue }

            if compressedSizeRaw == zip64SizeSentinel
                || uncompressedSizeRaw == zip64SizeSentinel
                || localOffsetRaw == zip64SizeSentinel {
                throw zip64Error()
            }
            let compressedSize = Int(compressedSizeRaw)
            let uncompressedSize = Int(uncompressedSizeRaw)
            let localHeaderOffset = Int(localOffsetRaw)

            guard localHeaderOffset + 30 <= byteCount,
                  readUInt32LE(data, base: base, at: localHeaderOffset) == localHeaderSignature else {
                continue
            }
            let localNameLen = Int(readUInt16LE(data, base: base, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(data, base: base, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= byteCount else { continue }
            let payloadRange = (base + payloadStart)..<(base + payloadEnd)

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            if method == 0 {
                // Stored entry: write the slice straight through without an intermediate copy.
                try data[payloadRange].write(to: targetURL, options: .atomic)
            } else if method == 8 {
                if uncompressedSize == 0 {
                    try Data().write(to: targetURL, options: .atomic)
                    extractedCount += 1
                    continue
                }
                guard compressedSize > 0 else {
                    throw NSError(domain: "VeritasZip", code: 4, userInfo: [NSLocalizedDescriptionKey: "Corrupt compressed entry \(entryPath)."])
                }
                // Only the compressed payload (never the entire archive) is copied here.
                let compressedSlice = Array(data[payloadRange])
                var out = Data(count: uncompressedSize)
                let decodedCount = compressedSlice.withUnsafeBufferPointer { srcRaw -> Int in
                    guard let srcBase = srcRaw.baseAddress else { return 0 }
                    return out.withUnsafeMutableBytes { dstRaw -> Int in
                        guard let dstBase = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                        return compression_decode_buffer(dstBase, uncompressedSize, srcBase, compressedSize, nil, COMPRESSION_ZLIB)
                    }
                }
                guard decodedCount > 0 else {
                    throw NSError(domain: "VeritasZip", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed decompressing \(entryPath)."])
                }
                if decodedCount < out.count {
                    out.count = decodedCount
                }
                try out.write(to: targetURL, options: .atomic)
            } else {
                throw NSError(domain: "VeritasZip", code: 5, userInfo: [NSLocalizedDescriptionKey: "Unsupported zip compression method \(method)."])
            }
            extractedCount += 1
        }
        return extractedCount
    }
}

// MARK: - Pickers & Delegates

private final class NativeFolderPickerCoordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private let onPick: @MainActor @Sendable (URL?) -> Void
    private let onCancel: (@MainActor @Sendable () -> Void)?
    private let onFinish: @MainActor @Sendable () -> Void
    private var didFinish = false

    init(
        onPick: @escaping @MainActor @Sendable (URL?) -> Void,
        onCancel: (@MainActor @Sendable () -> Void)? = nil,
        onFinish: @escaping @MainActor @Sendable () -> Void
    ) {
        self.onPick = onPick
        self.onCancel = onCancel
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
            onCancel?()
            onFinish()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        AppLogManager.shared.log(.info, category: "BACKUP", "Native folder picker swiped away")
        MainActor.assumeIsolated {
            guard !didFinish else { return }
            didFinish = true
            onCancel?()
            onFinish()
        }
    }
}

/// SwiftUI wrapper around UIDocumentPickerViewController for exporting a Veritas backup snapshot or portable `.zip`.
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

/// SwiftUI single-file (`asCopy: true`) picker for restoring `.zip`, `.veritasbackup`, or `.veritas` backups from any cloud provider.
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
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip, .archive, backupType, veritasType, .data, .json], asCopy: true)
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
