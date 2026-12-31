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
        let includesInbox: Bool
        var count: Int { totalNotes + totalCollections + (includesInbox ? 1 : 0) }
        var contents: String {
            "\(totalNotes) notes and \(totalCollections) Collections" + (includesInbox ? " plus Tasks Inbox" : "")
        }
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
                let manifest = try store.restoreSnapshot(for: []).manifest
                let fm = FileManager.default
                let files = fm.fileExists(atPath: store.notesDirectory.path)
                    ? try fm.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil) : []
                var docs: [VeritasDocument] = []
                var assetsMap: [String: [String: Data]] = [:]
                var globalAssets: [String: Data] = [:]
                for file in files where file.lastPathComponent.hasSuffix(".veritas.json") {
                    let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
                    guard let id = UUID(uuidString: rawID) else { throw CocoaError(.fileReadCorruptFile) }
                    let doc = try store.loadDocument(id: id)
                    let directory = store.assetDirectory(for: id)
                    guard doc.id == id, doc.isPrivateDocBoard != true else { throw CocoaError(.fileReadCorruptFile) }
                    try DocsPrivateBoardRules.validateManifest(in: doc)
                    try Self.checkBackupBoards(doc, directory: directory)
                    for name in PDFAndExportManager.referencedAssetNames(in: doc) {
                        guard let url = DocsExportFiles.localAsset(name, directory: directory) else {
                            throw CocoaError(.fileReadNoSuchFile)
                        }
                        let bytes = try Data(contentsOf: url)
                        try PDFAndExportManager.validateAsset(name, bytes: bytes)
                        if url.standardizedFileURL == store.globalAssetURL(for: name).standardizedFileURL {
                            let local = directory.appendingPathComponent(name)
                            if fm.fileExists(atPath: local.path), try Data(contentsOf: local) != bytes {
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            globalAssets[name] = bytes
                        } else {
                            assetsMap[id.uuidString, default: [:]][name] = bytes
                        }
                    }
                    docs.append(doc)
                }
                try Self.checkBackupInventory(docs.map(\.id), manifest: manifest)
                var customStickers: [String: Data] = [:]
                if fm.fileExists(atPath: store.stickersDirectory.path) {
                    for url in try fm.contentsOfDirectory(at: store.stickersDirectory, includingPropertiesForKeys: [.isRegularFileKey]) {
                        guard !url.lastPathComponent.hasPrefix("."),
                              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                        let data = try Data(contentsOf: url)
                        try PDFAndExportManager.validateAsset(url.lastPathComponent, bytes: data)
                        customStickers[url.lastPathComponent] = data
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
                return (outURL, docs.count + collections.count + (manifest.taskInbox == nil ? 0 : 1))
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
        try store.flushPendingSavesOrThrow()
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
                restored.restoredNotes + (restored.inboxRestored ? 1 : 0),
                "Restored \(restored.restoredNotes) notes (\(restored.copiedAssets) new assets, \(restored.skippedNotes) unchanged) from \(sourceName)." + restored.collections.summary
                    + inboxNotice(restored),
                restored.conflictNotice
            )
        }

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let payloadData = (try? (rawData as NSData).decompressed(using: .zlib) as Data) ?? rawData

        // 2. Legacy/v2 .veritasbackup archive
        if let backup = try? dec.decode(VeritasFullLibraryBackup.self, from: payloadData) {
            guard (1...3).contains(backup.formatVersion), backup.formatVersion < 3 || backup.collectionFiles != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let baseline = try store.restoreSnapshot(for: backup.documents.map(\.id))
            var currentManifest = baseline.manifest
            try currentManifest.mergeTaskInbox(from: backup.manifest)
            try validateInbox(currentManifest, store: store, otherIDs: Set(backup.documents.map(\.id)))
            let inboxRestored = backup.manifest.taskInbox != nil &&
                currentManifest.taskInbox?.revision != baseline.manifest.taskInbox?.revision
            mergeCatalogMetadata(from: backup.manifest, into: &currentManifest)

            var existingSummariesByID = NoteCardSummary.latestByID(currentManifest.summaries)
            var restoredCount = 0
            var unreadableSkippedCount = 0

            guard Set(backup.documents.map(\.id)).count == backup.documents.count,
                  !backup.documents.contains(where: { $0.isPrivateDocBoard == true }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var prepared: [VeritasDocument] = []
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
                let local = backup.assetsByNoteID[doc.id.uuidString] ?? [:]
                var inputs = [String: Data]()
                for name in PDFAndExportManager.referencedAssetNames(in: doc) {
                    if let first = local[name], let other = backup.globalAssets?[name], first != other {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    inputs[name] = local[name] ?? backup.globalAssets?[name]
                }
                try PDFAndExportManager.installRestoredAssets(inputs, into: &doc,
                    assetDirectory: store.assetDirectory(for: restoredDoc.id), store: store)
                prepared.append(doc)
            }
            for (name, bytes) in backup.customStickers ?? [:] {
                try PDFAndExportManager.validateAsset(name, bytes: bytes)
            }
            for doc in prepared {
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
            let byID = Dictionary(uniqueKeysWithValues: prepared.map { ($0.id, $0) })
            try store.publishRestoredNotes(prepared.map(\.id), manifest: currentManifest, expected: baseline,
                                           stickers: backup.customStickers ?? [:]) { id in
                guard let note = byID[id] else { throw CocoaError(.fileReadCorruptFile) }
                return note
            }
            for doc in prepared { invalidateRestoredNoteCaches(doc.id, store: store) }
            let collections = store.collections.restoreLegacyBackupFiles(backup.collectionFiles, policy: conflictPolicy)
            let conflictNotice: String? = unreadableSkippedCount > 0
                ? "Skipped \(unreadableSkippedCount) unreadable local note(s) while restoring from \(sourceName) under '\(conflictPolicy.rawValue)'. Switch conflict policy to Overwrite Local to replace them."
                : nil
            let notices = [conflictNotice, collections.notice].compactMap { $0 }
            let inbox = inboxRestored ? " Restored Tasks Inbox." :
                (backup.manifest.taskInbox == nil ? "" : " Kept local Tasks Inbox.")
            return (restoredCount + (inboxRestored ? 1 : 0),
                    "Restored \(restoredCount) notes & folders from \(sourceName)." + inbox + collections.summary,
                    notices.isEmpty ? nil : notices.joined(separator: " "))
        }

        // 3. Single .veritas note file
        let imported = try PDFAndExportManager.importVeritasArchive(from: rawData, store: store)
        var doc = imported.document
        var baseline = try store.restoreSnapshot(for: [doc.id])
        var manifest = baseline.manifest
        if manifest.taskInbox?.owner.id == doc.id ||
            manifest.summaries.contains(where: { $0.id == doc.id }) ||
            FileManager.default.fileExists(atPath: store.noteURL(for: doc.id).path) {
            doc.renewIdentityForCopy()
            try store.observeRestoreTarget(doc.id, in: &baseline)
        }
        let directory = store.assetDirectory(for: doc.id)
        try PDFAndExportManager.installRestoredAssets(imported.assets, into: &doc, assetDirectory: directory, store: store)
        // Re-home to a real folder so an imported note can never be invisible in the library grid.
        let validSubjectIDs = Set(manifest.subjects.map(\.id))
        if doc.subjectId == nil || !validSubjectIDs.contains(doc.subjectId!) {
            doc.subjectId = manifest.subjects.first(where: { $0.name == "Welcome" })?.id ?? manifest.subjects.first?.id
        }
        manifest.summaries.insert(NoteCardSummary(from: doc), at: 0)
        try store.publishRestoredNotes([doc.id], manifest: manifest, expected: baseline) { _ in doc }
        invalidateRestoredNoteCaches(doc.id, store: store)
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
        // A nested draft must not cancel or replace an already scheduled library sync.
        guard !store.isRecordDraft else { return }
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
                    self?.statusMessage = "Exported \(summary.contents) & assets to \(url?.lastPathComponent ?? "Files")"
                    AppLogManager.shared.log(.info, category: "BACKUP", "Exported VeritasBackup (\(summary.contents)) to Files")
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
            statusMessage = "Saved \(summary.contents) + assets to On My iPad -> Veritas -> Backups"
            AppLogManager.shared.log(.info, category: "BACKUP", "Saved built-in Files backup (\(summary.contents))")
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
        guard !store.isRecordDraft else { return }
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
                    self.statusMessage = "Synced \(summary.contents) (\(summary.uploadedNotes) updated, \(summary.uploadedAssets) new assets, \(summary.skippedAssets) already synced) to \(folderLabel)"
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

    /// A provider error must not be read as a legacy folder without a manifest.
    nonisolated private static func existingManifest(in root: URL) throws -> Data? {
        var coordinationError: NSError?
        var listing: Result<[URL], Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: root, options: .withoutChanges, error: &coordinationError) { directory in
            listing = Result { try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        }
        if let coordinationError { throw coordinationError }
        guard let listing else { throw CocoaError(.fileReadUnknown) }
        let files = try listing.get()
        if let file = files.first(where: { $0.lastPathComponent == "manifest.json" }) {
            return try coordinatedReadData(at: file)
        }
        if let placeholder = files.first(where: { $0.lastPathComponent == ".manifest.json.icloud" }) {
            return try coordinatedReadData(at: resolveLogicalUbiquitousEntry(placeholder))
        }
        let expected = root.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: expected.path) else { return nil }
        return try coordinatedReadData(at: expected)
    }

    nonisolated private static func missingAsset(_ name: String) -> NSError {
        NSError(domain: "VeritasBackup", code: 23, userInfo: [
            NSLocalizedDescriptionKey: "Missing required asset: \(name)"
        ])
    }

    nonisolated private static func checkedInventory(_ records: [BackupManifestAssetRecord]) throws -> [String: BackupManifestAssetRecord] {
        var result = [String: BackupManifestAssetRecord]()
        for record in records {
            guard record.byteSize > 0, result.updateValue(record, forKey: record.filename) == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return result
    }

    nonisolated private static func verifyRecord(_ record: BackupManifestAssetRecord, bytes: Data) throws {
        try PDFAndExportManager.validateAsset(record.filename, bytes: bytes)
        guard Int64(bytes.count) == record.byteSize, VeritasLibraryStore.sha256Hex(of: bytes) == record.sha256.lowercased()
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    nonisolated private static func checkBackupBoards(_ doc: VeritasDocument, directory: URL) throws {
        for entry in doc.docsPrivateBoards ?? [] {
            func verified(_ name: String) throws -> Data {
                guard let url = DocsExportFiles.localAsset(name, directory: directory) else { throw missingAsset(name) }
                let bytes = try Data(contentsOf: url)
                try PDFAndExportManager.validateAsset(name, bytes: bytes)
                return bytes
            }
            var legacy = [String: Data]()
            if entry.assetRefs.contains(where: {
                !VeritasLibraryStore.isContentAddressedAssetName($0.assetFilename) || $0.assetFilename != $0.assetFilename.lowercased()
            }) {
                for ref in entry.assetRefs { legacy[ref.assetFilename] = try verified(ref.assetFilename) }
            }
            try DocsExportArchive.checkBoard(entry, bytes: verified(entry.payloadFilename), verifiedAssets: legacy)
        }
    }

    /// The Inbox is embedded in the manifest. An ordinary note must never shadow its owner,
    /// even when a provider omitted the corresponding card or the note is about to be skipped.
    nonisolated private static func validateInbox(_ manifest: VeritasLibraryStore.LibraryManifest,
                                                   store: VeritasLibraryStore, otherIDs: Set<UUID>) throws {
        guard let inbox = manifest.taskInbox else { return }
        try inbox.validate(ordinaryIDs: otherIDs.union(manifest.summaries.map(\.id)))
        guard !FileManager.default.fileExists(atPath: store.noteURL(for: inbox.owner.id).path) else {
            throw CocoaError(.fileWriteFileExists)
        }
    }

    nonisolated private static func checkBackupInventory(_ ids: [UUID], manifest: VeritasLibraryStore.LibraryManifest) throws {
        let found = Set(ids)
        try manifest.taskInbox?.validate(ordinaryIDs: found)
        guard ids.count == found.count, manifest.summaries.allSatisfy({ found.contains($0.id) }) else {
            throw NSError(domain: "VeritasBackup", code: 24, userInfo: [
                NSLocalizedDescriptionKey: "Incomplete local library. Check missing or duplicate note files before backing up."
            ])
        }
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

    /// A writer publishes one checked plan before replacing any provider file. Only
    /// a subsequent writer may replay it. Opening a picked backup stays read-only.
    final class FolderPublication {
        private struct Change: Codable {
            let path: [String]
            let previous: String?
            let replacement: String?
        }

        private static let markerName = "Veritas-Pending.json"
        private let directory: URL
        private let scratch: URL
        private let receipts: URL
        private var changes = [Change]()
        private var preparedMarker: Data?
        private var targets = Set<String>()
        private static let fm = FileManager.default

        init(_ directory: URL, store: VeritasLibraryStore) throws {
            receipts = store.rootDirectory.appendingPathComponent("BackupReceipts")
            self.directory = directory.standardizedFileURL
            scratch = Self.fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Self.fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        }

        deinit { try? Self.fm.removeItem(at: scratch) }

        private static func target(_ path: [String], in root: URL) throws -> URL {
            guard path == ["manifest.json"] ||
                    (path.count == 2 && ["Notes", "Assets", "Stickers", "Collections"].contains(path[0])) ||
                    (path.count == 3 && path[0] == "Assets" && UUID(uuidString: path[1]) != nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            var url = root
            for name in path {
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
                      !name.contains("\\"), !name.contains("\0") else { throw CocoaError(.fileReadCorruptFile) }
                url.appendPathComponent(name)
                if fm.fileExists(atPath: url.path),
                   try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
            return url
        }

        private static func existing(_ url: URL) throws -> Data? {
            if !fm.fileExists(atPath: url.path) {
                let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
                guard fm.fileExists(atPath: placeholder.path) else { return nil }
            }
            return try FilesFolderBackupManager.coordinatedReadData(at: url)
        }

        private static func digest(_ bytes: Data?) -> String? {
            bytes.map { VeritasLibraryStore.sha256Hex(of: $0) }
        }

        private static func write(_ bytes: Data, to url: URL) throws {
            try FilesFolderBackupManager.coordinatedWriteData(bytes, to: url, atomicReplacement: true)
            guard try existing(url) == bytes else { throw CocoaError(.fileWriteUnknown) }
        }

        private static func remove(_ url: URL) throws {
            FilesFolderBackupManager.coordinatedRemoveItem(at: url)
            guard try existing(url) == nil else { throw CocoaError(.fileWriteUnknown) }
        }

        @discardableResult
        func stage(_ bytes: Data?, at url: URL, matching expected: String? = nil) throws -> Bool {
            let parts = url.standardizedFileURL.pathComponents
            let base = directory.pathComponents
            guard parts.starts(with: base) else { throw CocoaError(.fileWriteNoPermission) }
            let path = Array(parts.dropFirst(base.count))
            let destination = try Self.target(path, in: directory)
            let prior = try Self.existing(destination)
            let hash = Self.digest(prior)
            if let expected, expected != hash { throw CocoaError(.fileWriteFileExists) }
            guard bytes != prior else { return false }
            guard targets.insert(destination.path.lowercased()).inserted else { throw CocoaError(.fileWriteFileExists) }
            let index = changes.count
            if let prior { try prior.write(to: scratch.appendingPathComponent("old-\(index)"), options: .atomic) }
            if let bytes { try bytes.write(to: scratch.appendingPathComponent("new-\(index)"), options: .atomic) }
            changes.append(Change(path: path, previous: hash, replacement: Self.digest(bytes)))
            return true
        }

        static func isPending(in root: URL) throws -> Bool {
            try existing(root.appendingPathComponent(markerName)) != nil
        }

        private static func before(_ hash: String, in root: URL) throws -> URL {
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { throw CocoaError(.fileReadCorruptFile) }
            return root.appendingPathComponent("Veritas-Before-" + hash)
        }

        func prepare() throws {
            guard try !Self.isPending(in: directory) else { throw CocoaError(.fileWriteFileExists) }
            for (index, change) in changes.enumerated() {
                guard let hash = change.previous else { continue }
                let url = try Self.before(hash, in: directory)
                let bytes = try Data(contentsOf: scratch.appendingPathComponent("old-\(index)"))
                guard Self.digest(bytes) == hash else { throw CocoaError(.fileReadCorruptFile) }
                try Self.write(bytes, to: url)
            }
            let marker = directory.appendingPathComponent(Self.markerName)
            let data = try JSONEncoder().encode(changes)
            // Only this library may authorize replay of a provider-supplied change list.
            let receipt = receipts.appendingPathComponent(VeritasLibraryStore.sha256Hex(of: data))
            try Self.fm.createDirectory(at: receipts, withIntermediateDirectories: true)
            try data.write(to: receipt, options: .atomic)
            var coordination: NSError?
            var creation: Error?
            NSFileCoordinator().coordinate(writingItemAt: marker, options: [], error: &coordination) { url in
                do { try data.write(to: url, options: .withoutOverwriting) } catch { creation = error }
            }
            if let coordination { throw coordination }
            if let creation { throw creation }
            guard try Self.existing(marker) == data else { throw CocoaError(.fileWriteUnknown) }
            preparedMarker = data
        }

        private static func finish(_ changes: [Change], root: URL, marker: Data) throws {
            let url = root.appendingPathComponent(markerName)
            var coordination: NSError?
            var removal: Error?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordination) { current in
                do {
                    guard try Data(contentsOf: current) == marker else { throw CocoaError(.fileWriteFileExists) }
                    try fm.removeItem(at: current)
                } catch { removal = error }
            }
            if let coordination { throw coordination }
            if let removal { throw removal }
            guard try existing(url) == nil else { throw CocoaError(.fileWriteUnknown) }
            for hash in Set(changes.compactMap(\.previous)) {
                if let url = try? before(hash, in: root), let bytes = try? existing(url), digest(bytes) == hash {
                    FilesFolderBackupManager.coordinatedRemoveItem(at: url)
                }
            }
        }

        static func recover(in root: URL, receipts: URL) throws {
            guard let data = try existing(root.appendingPathComponent(markerName)) else { return }
            let receipt = receipts.appendingPathComponent(VeritasLibraryStore.sha256Hex(of: data))
            guard try Data(contentsOf: receipt) == data else { throw CocoaError(.fileReadCorruptFile) }
            let pending = try JSONDecoder().decode([Change].self, from: data)
            guard !pending.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            for item in pending.reversed() {
                let url = try target(item.path, in: root)
                let current = try digest(existing(url))
                if current == item.previous { continue }
                guard current == item.replacement else { throw CocoaError(.fileWriteFileExists) }
                if let hash = item.previous {
                    guard let bytes = try existing(before(hash, in: root)), digest(bytes) == hash else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    try write(bytes, to: url)
                } else { try remove(url) }
            }
            try finish(pending, root: root, marker: data)
            try? fm.removeItem(at: receipt)
        }

        func publish() throws {
            guard !changes.isEmpty else { return }
            try prepare()
            do {
                for (index, change) in changes.enumerated() {
                    let url = try Self.target(change.path, in: directory)
                    guard try Self.digest(Self.existing(url)) == change.previous else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    if let hash = change.replacement {
                        let bytes = try Data(contentsOf: scratch.appendingPathComponent("new-\(index)"))
                        guard Self.digest(bytes) == hash else { throw CocoaError(.fileReadCorruptFile) }
                        try Self.write(bytes, to: url)
                    } else { try Self.remove(url) }
                }
                guard let data = preparedMarker else { throw CocoaError(.fileReadCorruptFile) }
                try Self.finish(changes, root: directory, marker: data)
                try? Self.fm.removeItem(at: receipts.appendingPathComponent(VeritasLibraryStore.sha256Hex(of: data)))
            } catch {
                if let data = preparedMarker, try Self.existing(directory.appendingPathComponent(Self.markerName)) == data {
                    try Self.recover(in: directory, receipts: receipts)
                }
                throw error
            }
        }
    }

    nonisolated static func publishFolder(to directory: URL, store: VeritasLibraryStore) throws {
        _ = try writeCompleteBackup(toBackupRoot: directory, store: store)
    }

    nonisolated private static let publicationLock = NSLock()

    nonisolated private static func writeCompleteBackup(
        toBackupRoot backupDir: URL,
        store: VeritasLibraryStore,
        autoExportSubjectsOverride: Bool? = nil
    ) throws -> IncrementalBackupSummary {
        publicationLock.lock()
        defer { publicationLock.unlock() }
        // Debounced editor saves must hit disk before we hash/copy notes, or the
        // backup silently ships the previous revision of a note.
        try store.flushPendingSavesOrThrow()

        let fm = FileManager.default
        let notesBackup = backupDir.appendingPathComponent("Notes", isDirectory: true)
        let assetsBackup = backupDir.appendingPathComponent("Assets", isDirectory: true)
        try fm.createDirectory(at: notesBackup, withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsBackup, withIntermediateDirectories: true)

        let manifestDst = backupDir.appendingPathComponent("manifest.json")
        try FolderPublication.recover(in: backupDir, receipts: store.rootDirectory.appendingPathComponent("BackupReceipts"))
        let startingManifest = try existingManifest(in: backupDir)
        var previousLibrary: VeritasLibraryStore.LibraryManifest?
        let previousManifest: CloudBackupManifest? = try {
            guard let bytes = startingManifest else { return nil }
            let dec = makeFlexibleBackupDecoder()
            struct Version: Decodable { let schemaVersion: Int? }
            if try dec.decode(Version.self, from: bytes).schemaVersion != nil {
                let current = try dec.decode(CloudBackupManifest.self, from: bytes)
                previousLibrary = current.libraryManifest
                guard (1...3).contains(current.schemaVersion) else { throw CocoaError(.fileReadCorruptFile) }
                return current
            }
            previousLibrary = try dec.decode(VeritasLibraryStore.LibraryManifest.self, from: bytes)
            return nil
        }()
        let collectionDir = backupDir.appendingPathComponent("Collections", isDirectory: true)
        if previousManifest?.supportsCollectionRestore == false ||
            (previousManifest == nil && directoryExistsCoordinated(collectionDir) &&
             deduplicatedLogicalEntries(in: backupDir).contains { $0.lastPathComponent == "manifest.json" }) {
            throw NSError(domain: "VeritasBackup", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "Cannot safely update the existing Collection index. Check that the backup is downloaded and readable."
            ])
        }
        // Resolve the complete local closure before touching any published note.
        // Shared names are read once per owner and verified again at delivery.
        let libraryManifest = try store.restoreSnapshot(for: []).manifest
        let localNotes = try fm.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var noteRecords = [BackupManifestNoteRecord]()
        var assets = [URL: (source: URL, hash: String)]()
        for file in localNotes where file.lastPathComponent.hasSuffix(".veritas.json") {
            let bytes = try Data(contentsOf: file)
            let doc = try decoder.decode(VeritasDocument.self, from: bytes)
            guard file.lastPathComponent.lowercased() == (doc.id.uuidString + ".veritas.json").lowercased(),
                  doc.isPrivateDocBoard != true else { throw CocoaError(.fileReadCorruptFile) }
            try DocsPrivateBoardRules.validateManifest(in: doc)
            let directory = store.assetDirectory(for: doc.id)
            try checkBackupBoards(doc, directory: directory)
            for name in PDFAndExportManager.referencedAssetNames(in: doc) {
                guard let source = DocsExportFiles.localAsset(name, directory: directory) else {
                    throw NSError(domain: "VeritasBackup", code: 23, userInfo: [
                        NSLocalizedDescriptionKey: "Missing required asset: \(name)"
                    ])
                }
                let local = directory.appendingPathComponent(name)
                let shared = store.globalAssetURL(for: name)
                let sharedCopy = source.standardizedFileURL == shared.standardizedFileURL
                let target = (sharedCopy ? assetsBackup : assetsBackup.appendingPathComponent(doc.id.uuidString))
                    .appendingPathComponent(name)
                let remoteAlternate = (sharedCopy ? assetsBackup.appendingPathComponent(doc.id.uuidString) : assetsBackup)
                    .appendingPathComponent(name)
                if fm.fileExists(atPath: remoteAlternate.path),
                   try coordinatedReadData(at: remoteAlternate) != Data(contentsOf: source) {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let alternate = sharedCopy ? local : shared
                if assets[target] == nil || fm.fileExists(atPath: alternate.path) {
                    let data = try Data(contentsOf: source)
                    try PDFAndExportManager.validateAsset(name, bytes: data)
                    if fm.fileExists(atPath: alternate.path), try Data(contentsOf: alternate) != data {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    assets[target] = (source, VeritasLibraryStore.sha256Hex(of: data))
                }
            }
            noteRecords.append(BackupManifestNoteRecord(id: doc.id, filename: file.lastPathComponent,
                title: doc.title, modifiedAt: doc.modifiedAt, contentSHA256: VeritasLibraryStore.sha256Hex(of: bytes)))
        }
        try checkBackupInventory(noteRecords.map(\.id), manifest: libraryManifest)
        let totalNotes = noteRecords.count
        var uploadedNotes = 0
        var uploadedAssets = 0
        var skippedAssets = 0
        var assetRecords = [BackupManifestAssetRecord]()
        let publication = try FolderPublication(backupDir, store: store)
        func deliver(_ bytes: Data, to url: URL) throws -> Bool {
            try publication.stage(bytes, at: url)
        }
        for (target, item) in assets {
            let bytes = try Data(contentsOf: item.source)
            guard VeritasLibraryStore.sha256Hex(of: bytes) == item.hash else { throw CocoaError(.fileReadCorruptFile) }
            if try deliver(bytes, to: target) { uploadedAssets += 1 } else { skippedAssets += 1 }
            if target.deletingLastPathComponent().standardizedFileURL.path == assetsBackup.standardizedFileURL.path {
                assetRecords.append(BackupManifestAssetRecord(filename: target.lastPathComponent,
                    sha256: item.hash, byteSize: Int64(bytes.count)))
            }
        }
        for record in noteRecords {
            let bytes = try Data(contentsOf: store.notesDirectory.appendingPathComponent(record.filename))
            guard VeritasLibraryStore.sha256Hex(of: bytes) == record.contentSHA256 else { throw CocoaError(.fileReadCorruptFile) }
            if try deliver(bytes, to: notesBackup.appendingPathComponent(record.filename)) { uploadedNotes += 1 }
        }

        // 3b. Incrementally sync custom stickers (`Stickers/`)
        let stickersBackup = backupDir.appendingPathComponent("Stickers", isDirectory: true)
        var stickerRecords: [BackupManifestAssetRecord] = []
        if fm.fileExists(atPath: store.stickersDirectory.path) {
            let stickers = try fm.contentsOfDirectory(at: store.stickersDirectory, includingPropertiesForKeys: [.isRegularFileKey])
            for url in stickers where !url.lastPathComponent.hasPrefix(".") {
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                let data = try Data(contentsOf: url)
                try PDFAndExportManager.validateAsset(url.lastPathComponent, bytes: data)
                if try deliver(data, to: stickersBackup.appendingPathComponent(url.lastPathComponent)) {
                    uploadedAssets += 1
                } else { skippedAssets += 1 }
                stickerRecords.append(BackupManifestAssetRecord(filename: url.lastPathComponent,
                    sha256: VeritasLibraryStore.sha256Hex(of: data), byteSize: Int64(data.count)))
            }
        }

        // 4. Write lightweight manifest.json (contains backup metadata + active asset inventory + library manifest)
        // Keep the prior manifest usable until every referenced Collection blob is durable.
        let staged = try LibraryCollectionBackup.stage(from: store.collections,
                                                       replacing: previousManifest?.collections) { filename, data in
            let dst = collectionDir.appendingPathComponent(filename)
            _ = try deliver(data, to: dst)
        }
        let collections = staged.preservingMissing(from: previousManifest?.collections)
        // Absence on this device does not prove deletion. Merge peer-only rows.
        // Only an explicit local deletion of this exact revision can remove it.
        var catalog = libraryManifest
        // An Inbox-only library has no note IDs. Merge it independently of retainedIDs,
        // including legacy root manifests. Divergent histories abort before publication.
        if let remote = previousLibrary {
            try catalog.mergeTaskInbox(from: remote)
        }
        if let inbox = catalog.taskInbox {
            let priorIDs = Set(previousManifest?.notes.map(\.id) ?? [])
                .union(previousLibrary?.summaries.map(\.id) ?? [])
            try validateInbox(catalog, store: store, otherIDs: priorIDs.union(noteRecords.map(\.id)))
            let shadow = notesBackup.appendingPathComponent(inbox.owner.id.uuidString + ".veritas.json")
            guard !fm.fileExists(atPath: shadow.path) else { throw CocoaError(.fileWriteFileExists) }
        }
        if let previous = previousManifest {
            let localIDs = Set(noteRecords.map(\.id))
            var retainedIDs = Set<UUID>()
            guard Set(previous.notes.map(\.id)).count == previous.notes.count else { throw CocoaError(.fileReadCorruptFile) }
            for prior in previous.notes where !localIDs.contains(prior.id) {
                guard prior.filename.lowercased() == (prior.id.uuidString + ".veritas.json").lowercased() else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let url = notesBackup.appendingPathComponent(prior.filename)
                let bytes = try coordinatedReadData(at: url)
                guard VeritasLibraryStore.sha256Hex(of: bytes) == prior.contentSHA256.lowercased() else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                if store.explicitlyDeleted(prior.id, revision: prior.contentSHA256.lowercased()) {
                    try publication.stage(nil, at: url, matching: prior.contentSHA256.lowercased())
                } else {
                    noteRecords.append(prior)
                    retainedIDs.insert(prior.id)
                }
            }
            if let remote = previous.libraryManifest, !retainedIDs.isEmpty {
                mergeCatalogMetadata(from: remote, into: &catalog)
                catalog.summaries.append(contentsOf: remote.summaries.filter { retainedIDs.contains($0.id) })
            }
            func retaining(_ old: [BackupManifestAssetRecord], alongside current: [BackupManifestAssetRecord],
                           at folder: URL) throws -> [BackupManifestAssetRecord] {
                var result = current
                let local = try checkedInventory(current)
                for (name, prior) in try checkedInventory(old) {
                    guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    if let new = local[name] {
                        guard new.sha256 == prior.sha256 || retainedIDs.isEmpty else { throw CocoaError(.fileWriteFileExists) }
                    } else {
                        try verifyRecord(prior, bytes: coordinatedReadData(at: folder.appendingPathComponent(name)))
                        result.append(prior)
                    }
                }
                return result
            }
            assetRecords = try retaining(previous.assets, alongside: assetRecords, at: assetsBackup)
            stickerRecords = try retaining(previous.stickers ?? [], alongside: stickerRecords, at: stickersBackup)
        }
        let cloudManifest = CloudBackupManifest(
            schemaVersion: collections.hashes.isEmpty ? 2 : 3,
            lastBackupTimestamp: Date(),
            notes: noteRecords,
            assets: assetRecords,
            stickers: stickerRecords.isEmpty ? nil : stickerRecords,
            libraryManifest: catalog,
            collections: collections.hashes.isEmpty ? nil : collections
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try enc.encode(cloudManifest)
        _ = try deliver(manifestData, to: manifestDst)
        guard try existingManifest(in: backupDir) == startingManifest else { throw CocoaError(.fileWriteFileExists) }
        try publication.publish()
        // Never prune shared assets by scanning potentially evicted or peer-owned notes.
        for old in collections.supersededFiles(from: previousManifest?.collections) {
            coordinatedRemoveItem(at: collectionDir.appendingPathComponent(old))
        }

        let shouldExportSubjects = autoExportSubjectsOverride ?? libraryManifest.settings.autoExportReadablePDFsOnBackup
        guard shouldExportSubjects else {
            return IncrementalBackupSummary(
                totalNotes: totalNotes,
                totalCollections: staged.hashes.count,
                includesInbox: catalog.taskInbox != nil,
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
            includesInbox: catalog.taskInbox != nil,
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
        do { try store.flushPendingSavesOrThrow() } catch { statusMessage = error.localizedDescription; return (0, 0, 0) }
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

        do { try store.flushPendingSavesOrThrow() } catch { statusMessage = error.localizedDescription; return (0, 0) }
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
        guard deduplicatedLogicalEntries(in: root).contains(where: { $0.lastPathComponent == "manifest.json" }) else {
            return false
        }
        if directoryExistsCoordinated(root.appendingPathComponent("Collections", isDirectory: true)) { return true }
        // ZIP and Files providers may omit empty folders in an Inbox-only library.
        guard let data = try? existingManifest(in: root) else { return false }
        let decoder = makeFlexibleBackupDecoder()
        if let cloud = try? decoder.decode(CloudBackupManifest.self, from: data) {
            return cloud.libraryManifest?.taskInbox != nil
        }
        return (try? decoder.decode(VeritasLibraryStore.LibraryManifest.self, from: data))?.taskInbox != nil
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
                                       conflictNotice: String?, collections: CollectionRestoreReport,
                                       inboxRestored: Bool, inboxKept: Bool)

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

        // restoreSnapshot drains pending work on the worker before conflict selection.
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

    nonisolated private static func inboxNotice(_ result: RestoreResult) -> String {
        result.inboxRestored ? " Restored Tasks Inbox." : (result.inboxKept ? " Kept local Tasks Inbox." : "")
    }

    private func finishFolderRestore(_ outcome: Result<RestoreResult, Error>, source: String,
                                     store: VeritasLibraryStore) async -> Int {
        do {
            let result = try outcome.get()
            await refreshStorageBreakdown(store: store)
            if result.inboxRestored || result.inboxKept || !result.collections.summary.isEmpty {
                statusMessage = "Restored \(result.restoredNotes) notes (\(result.copiedAssets) new assets, \(result.skippedNotes) kept) from \(source)." + result.collections.summary + Self.inboxNotice(result)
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
            return result.restoredNotes + (result.inboxRestored ? 1 : 0)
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
        guard try !FolderPublication.isPending(in: backupRoot) else {
            throw NSError(domain: "VeritasBackup", code: 25, userInfo: [
                NSLocalizedDescriptionKey: "Interrupted backup. Reconnect the original folder and retry sync to recover before restoring."
            ])
        }
        let notesBackup = notesDirectoryOverride ?? backupRoot.appendingPathComponent("Notes", isDirectory: true)
        let assetsBackup = backupRoot.appendingPathComponent("Assets", isDirectory: true)

        let noteFiles = directoryExistsCoordinated(notesBackup)
            ? deduplicatedLogicalEntries(in: notesBackup).filter { $0.lastPathComponent.hasSuffix(".veritas.json") }
            : []

        // Load backup manifest if available (supports both v2 CloudBackupManifest & v1 LibraryManifest)
        let dec = makeFlexibleBackupDecoder()
        var remoteLibManifest: VeritasLibraryStore.LibraryManifest?
        var collectionIndex: LibraryCollectionBackup?
        var invalidIndex = false
        var inventory: [String: BackupManifestNoteRecord]?
        var recordedAssets = [String: BackupManifestAssetRecord]()
        var recordedStickers: [String: BackupManifestAssetRecord]?
        if let mData = try existingManifest(in: backupRoot) {
            struct Version: Decodable { let schemaVersion: Int? }
            let version = try dec.decode(Version.self, from: mData)
            if let schema = version.schemaVersion {
                guard (1...3).contains(schema) else { throw CocoaError(.fileReadCorruptFile) }
                let cloud = try dec.decode(CloudBackupManifest.self, from: mData)
                var records = [String: BackupManifestNoteRecord]()
                for record in cloud.notes {
                    guard record.filename.lowercased() == (record.id.uuidString + ".veritas.json").lowercased(),
                          records.updateValue(record, forKey: record.filename) == nil else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                }
                guard Set(records.keys).isSubset(of: Set(noteFiles.map(\.lastPathComponent))) else {
                    throw NSError(domain: "VeritasBackup", code: 21, userInfo: [
                        NSLocalizedDescriptionKey: "Incomplete backup. Download every listed note before restoring."
                    ])
                }
                guard Set(records.values.map(\.id)).count == records.count else { throw CocoaError(.fileReadCorruptFile) }
                recordedAssets = try checkedInventory(cloud.assets)
                recordedStickers = try cloud.stickers.map { try checkedInventory($0) }
                inventory = records
                remoteLibManifest = cloud.libraryManifest
                invalidIndex = !cloud.supportsCollectionRestore
                if !invalidIndex { collectionIndex = cloud.collections }
            } else if let v1 = try? dec.decode(VeritasLibraryStore.LibraryManifest.self, from: mData) {
                remoteLibManifest = v1
            } else { throw CocoaError(.fileReadCorruptFile) }
        }

        let collectionDir = backupRoot.appendingPathComponent("Collections", isDirectory: true)
        let missingIndex = invalidIndex || (collectionIndex == nil && directoryExistsCoordinated(collectionDir))
        guard !noteFiles.isEmpty || collectionIndex?.hashes.isEmpty == false || remoteLibManifest?.taskInbox != nil else {
            throw NSError(domain: "VeritasBackup", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "No readable notes, Tasks Inbox or Collection index. Check the folder and download it in Files before retrying."
            ])
        }
        var baseline = try store.restoreSnapshot(for: [])
        var currentManifest = baseline.manifest
        if let remoteLibManifest {
            try currentManifest.mergeTaskInbox(from: remoteLibManifest)
            mergeCatalogMetadata(from: remoteLibManifest, into: &currentManifest)
        }
        if currentManifest.taskInbox != nil {
            let noteIDs = Set(noteFiles.compactMap { file in
                UUID(uuidString: String(file.lastPathComponent.dropLast(".veritas.json".count)))
            })
            try validateInbox(currentManifest, store: store, otherIDs: noteIDs)
        }
        let inboxRestored = remoteLibManifest?.taskInbox != nil &&
            currentManifest.taskInbox?.revision != baseline.manifest.taskInbox?.revision
        let validSubjectIDs = Set(currentManifest.subjects.map(\.id))
        let fallbackSubjectID = currentManifest.subjects.first(where: { $0.name == "Welcome" })?.id ?? currentManifest.subjects.first?.id
        var existingSummariesByID = NoteCardSummary.latestByID(currentManifest.summaries)

        // 1. Copy missing assets FIRST and deduplicate any non-content-addressed files by SHA-256 against local Assets/
        var copiedAssets = 0
        var globalSources: [String: URL] = [:]
        var localSources: [UUID: [String: URL]] = [:]
        if directoryExistsCoordinated(assetsBackup) {
            for entry in deduplicatedLogicalEntries(in: assetsBackup, keys: [.isDirectoryKey]) {
                let name = entry.lastPathComponent
                if name.hasPrefix(".") { continue }
                if try entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    guard let owner = UUID(uuidString: name) else { continue }
                    for file in deduplicatedLogicalEntries(in: entry) where !file.lastPathComponent.hasPrefix(".") {
                        localSources[owner, default: [:]][file.lastPathComponent] = file
                    }
                } else {
                    globalSources[name] = entry
                }
            }
        }

        // 1b. Restore custom cutout stickers into `store.stickersDirectory`
        // Validate even unused listed files. Recheck again when reading a selected note.
        for (name, record) in recordedAssets {
            guard let url = globalSources[name] else { throw missingAsset(name) }
            try verifyRecord(record, bytes: coordinatedReadData(at: url))
        }
        let stickersBackup = backupRoot.appendingPathComponent("Stickers", isDirectory: true)
        var stickers = [String: Data]()
        if directoryExistsCoordinated(stickersBackup) {
            for file in deduplicatedLogicalEntries(in: stickersBackup, keys: [.isDirectoryKey]) {
                let name = file.lastPathComponent
                guard !name.hasPrefix("."), try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true else { continue }
                if let recordedStickers, recordedStickers[name] == nil { continue }
                let bytes = try coordinatedReadData(at: file)
                try PDFAndExportManager.validateAsset(name, bytes: bytes)
                if let record = recordedStickers?[name] { try verifyRecord(record, bytes: bytes) }
                stickers[name] = bytes
                if !fm.fileExists(atPath: store.stickersDirectory.appendingPathComponent(name).path) { copiedAssets += 1 }
            }
        }
        if let recordedStickers, stickers.count != recordedStickers.count { throw CocoaError(.fileReadNoSuchFile) }

        var restoredNotes = 0
        var skippedNotes = 0
        var unreadableSkippedCount = 0
        // Stage one transformed note at a time. A later missing or corrupt asset
        // must fail before publishing any note or restoring linked Collections.
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        var prepared = [(id: UUID, url: URL, digest: String)]()
        var incomingIDs = Set<UUID>()
        var failedBackupNotes = 0
        for file in noteFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            // Other devices can leave unlisted files in a shared provider folder.
            // Do not publish an unreviewed extra as part of this manifest.
            if let inventory, inventory[file.lastPathComponent] == nil {
                failedBackupNotes += 1
                continue
            }
            let data: Data
            do {
                data = try coordinatedReadData(at: file)
            } catch {
                if inventory != nil { throw error }
                failedBackupNotes += 1
                AppLogManager.shared.log(.warning, category: "BACKUP", "Failed reading backup note \(file.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            var incoming: VeritasDocument
            do {
                incoming = try dec.decode(VeritasDocument.self, from: data)
            } catch {
                if inventory != nil { throw error }
                failedBackupNotes += 1
                AppLogManager.shared.log(.warning, category: "BACKUP", "Failed decoding backup note \(file.lastPathComponent): \(error.localizedDescription)")
                continue
            }
            // Prefer the specific inventory diagnostic when another note occupies this path.
            // The filename check below remains mandatory even for legacy folders.
            if let record = inventory?[file.lastPathComponent] {
                guard record.id == incoming.id,
                      !record.contentSHA256.isEmpty,
                      VeritasLibraryStore.sha256Hex(of: data) == record.contentSHA256.lowercased() else {
                    throw NSError(domain: "VeritasBackup", code: 22, userInfo: [
                        NSLocalizedDescriptionKey: "Note identity or digest differs from the backup manifest."
                    ])
                }
            }
            guard VeritasLibraryStore.noteID(fromNoteFilename: file.lastPathComponent) == incoming.id else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try DocsPrivateBoardRules.validateManifest(in: incoming)
            guard incoming.id != currentManifest.taskInbox?.owner.id,
                  incoming.isPrivateDocBoard != true, incomingIDs.insert(incoming.id).inserted else {
                throw CocoaError(.fileReadCorruptFile)
            }
            incoming.sanitizeCanvasElements()
            let localNoteURL = store.notesDirectory.appendingPathComponent("\(incoming.id.uuidString).veritas.json")
            let existingFileExists = FileManager.default.fileExists(atPath: localNoteURL.path)
            try store.observeRestoreTarget(incoming.id, in: &baseline)
            let existing = try? store.loadDocument(id: incoming.id)
            guard shouldApplyIncomingNote(existing: existing, existingFileExists: existingFileExists, incoming: incoming, policy: conflictPolicy) else {
                if existing == nil && existingFileExists {
                    unreadableSkippedCount += 1
                    AppLogManager.shared.log(.warning, category: "BACKUP", "Skipped overwriting unreadable local note \(incoming.id) under \(conflictPolicy.rawValue)")
                }
                skippedNotes += 1
                continue
            }
            let directory = store.assetDirectory(for: incoming.id)
            var installed = [String: String]()
            for name in PDFAndExportManager.referencedAssetNames(in: incoming) {
                let local = localSources[incoming.id]?[name]
                guard let source = local ?? globalSources[name] else {
                    throw NSError(domain: "VeritasBackup", code: 23, userInfo: [
                        NSLocalizedDescriptionKey: "Missing required asset: \(name)"
                    ])
                }
                let bytes = try coordinatedReadData(at: source)
                if let record = recordedAssets[name] { try verifyRecord(record, bytes: bytes) }
                if local != nil, let shared = globalSources[name], try coordinatedReadData(at: shared) != bytes {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let ext = source.pathExtension.isEmpty ? "pdf" : source.pathExtension
                let digest = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: ext)
                let existed = fm.fileExists(atPath: store.globalAssetURL(for: digest).path)
                let localExisted = fm.fileExists(atPath: directory.appendingPathComponent(name).path)
                let mapped = try PDFAndExportManager.installAsset(name, bytes: bytes, directory: directory, store: store)
                installed[name] = mapped
                if !(mapped == digest ? existed : localExisted) { copiedAssets += 1 }
            }
            try PDFAndExportManager.finishRestore(&incoming, names: installed, directory: directory, store: store)
            if incoming.deletedAt == nil {
                if let sid = incoming.subjectId, validSubjectIDs.contains(sid) {
                    // Keep valid subject folder
                } else {
                    incoming.subjectId = fallbackSubjectID
                }
            }
            let staged = staging.appendingPathComponent(incoming.id.uuidString)
            let bytes = try JSONEncoder().encode(incoming)
            try bytes.write(to: staged, options: [.atomic, .completeFileProtection])
            guard try Data(contentsOf: staged) == bytes else { throw CocoaError(.fileWriteUnknown) }
            prepared.append((incoming.id, staged, VeritasLibraryStore.sha256Hex(of: bytes)))
        }

        let stagedByID = Dictionary(uniqueKeysWithValues: prepared.map { ($0.id, $0) })
        func readPrepared(_ id: UUID) throws -> VeritasDocument {
            guard let item = stagedByID[id] else { throw CocoaError(.fileReadCorruptFile) }
            let bytes = try Data(contentsOf: item.url)
            guard VeritasLibraryStore.sha256Hex(of: bytes) == item.digest else { throw CocoaError(.fileReadCorruptFile) }
            let incoming = try JSONDecoder().decode(VeritasDocument.self, from: bytes)
            guard incoming.id == id else { throw CocoaError(.fileReadCorruptFile) }
            return incoming
        }
        for item in prepared {
            let incoming = try readPrepared(item.id)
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
        try store.publishRestoredNotes(prepared.map(\.id), manifest: currentManifest, expected: baseline,
                                       stickers: stickers, load: readPrepared)
        for item in prepared { invalidateRestoredNoteCaches(item.id, store: store) }
        // Independent Collection merges retain their per-file reports. None can
        // displace an existing Collection while the note batch might roll back.
        let collections = collectionIndex?.restore(into: store.collections, policy: conflictPolicy) { filename in
            try coordinatedReadData(at: collectionDir.appendingPathComponent(filename))
        } ?? CollectionRestoreReport()

        var noticeParts: [String] = []
        if let notice = collections.notice { noticeParts.append(notice) }
        if missingIndex { noticeParts.append("Collections could not be restored because the backup index is unavailable.") }
        if unreadableSkippedCount > 0 {
            noticeParts.append("Skipped \(unreadableSkippedCount) unreadable local note(s) during folder restore under '\(conflictPolicy.rawValue)'. Switch conflict policy to Overwrite Local to replace them.")
        }
        if failedBackupNotes > 0 {
            noticeParts.append("Skipped \(failedBackupNotes) unreadable or unlisted note file(s) from the backup folder (may still be syncing from cloud).")
        }
        let conflictNotice: String? = noticeParts.isEmpty ? nil : noticeParts.joined(separator: " ")

        return (restoredNotes, skippedNotes, copiedAssets, conflictNotice, collections,
                inboxRestored, remoteLibManifest?.taskInbox != nil && !inboxRestored)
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
