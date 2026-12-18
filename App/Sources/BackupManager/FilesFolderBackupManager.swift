import Foundation
import UIKit
import UniformTypeIdentifiers
import SwiftUI
import Compression
import DocumentModel

/// Conflict strategy used when restoring notes from a cloud folder or portable backup archive.
public enum BackupRestoreConflictPolicy: String, Sendable {
    case keepNewer
    case overwriteLocal
    case keepLocal
}

/// Sideloadly-safe, cloud-agnostic backup manager using UIDocumentPickerViewController,
/// security-scoped bookmarks, NSFileCoordinator, and content-addressed asset deduplication.
/// Works identically across Google Drive, OneDrive, Dropbox, iCloud Drive, Nextcloud, NAS/SMB, and Files.
@MainActor
public final class FilesFolderBackupManager: ObservableObject {
    private let bookmarkKey = "com.veritas.backup.folderBookmark"
    private let fallbackPathKey = "com.veritas.backup.folderPathFallback"

    @Published public private(set) var destinationName: String?
    @Published public private(set) var lastBackupDate: Date?
    @Published public private(set) var statusMessage: String = "No custom folder selected (use Built-in Files or Connect Folder)"
    @Published public private(set) var lastCleanupReport: String?
    @Published public private(set) var needsFolderReconnect: Bool = false
    @Published public private(set) var reconnectMessage: String?
    @Published public private(set) var storageBreakdown: VeritasLibraryStore.LibraryStorageBreakdown = .init()

    private var activePickerCoordinator: NativeFolderPickerCoordinator?
    private var isPresentingPicker = false
    private var pendingAutoSyncWorkItem: DispatchWorkItem?
    private var activeFallbackURL: URL?
    private var activeSecurityScopedURL: URL?
    @Published public private(set) var isBackupInFlight = false
    private var pendingResyncStore: VeritasLibraryStore?
    @Published public private(set) var isRestoringFolder = false

    public init() {
        restoreSavedFolderDisplayName()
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
    }

    private struct IncrementalBackupSummary: Sendable {
        let totalNotes: Int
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
        statusMessage = "Connected to On My iPad -> Veritas -> Backups"
        AppLogManager.shared.log(.info, category: "BACKUP", "Connected built-in On My iPad Backups folder")
        backupLibrary(store: store)
    }

    public func connectPickedFolder(_ url: URL, store: VeritasLibraryStore) {
        savePickedFolderBookmark(url: url)
        lastBackupDate = nil
        backupLibrary(store: store)
    }

    // MARK: - Portable Backup Export & Restore (.zip + Legacy .veritasbackup / .veritas)

    /// Packages `Notes/`, deduplicated referenced `Assets/`, and `manifest.json` into a single portable `.zip` archive
    /// using `NSFileCoordinator(.forUploading)` so users can upload to Google Drive, OneDrive, Dropbox, USB, or PC.
    public func preparePortableZipBackup(store: VeritasLibraryStore) -> (url: URL, count: Int)? {
        let fm = FileManager.default
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("VeritasZipStaging-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? fm.removeItem(at: stagingRoot) }

        do {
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

            lastBackupDate = Date()
            statusMessage = "Prepared portable .zip (\(summary.totalNotes) notes, \(summary.uploadedAssets) shared assets)"
            AppLogManager.shared.log(.info, category: "BACKUP", "Prepared portable .zip archive \(zipName) (\(summary.totalNotes) notes)")
            return (finalZipURL, summary.totalNotes)
        } catch {
            statusMessage = "Could not create portable .zip backup: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "preparePortableZipBackup failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Legacy `.veritasbackup` single-file exporter preserved for backwards compatibility.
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

            let payload = VeritasFullLibraryBackup(
                formatVersion: 2,
                exportedAt: Date(),
                manifest: manifest,
                documents: docs,
                assetsByNoteID: assetsMap,
                globalAssets: globalAssets.isEmpty ? nil : globalAssets,
                customStickers: customStickers.isEmpty ? nil : customStickers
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
            statusMessage = "Prepared backup (\(docs.count) notes) for cloud upload"
            AppLogManager.shared.log(.info, category: "BACKUP", "Prepared portable backup \(filename) (\(docs.count) notes)")
            return (outURL, docs.count)
        } catch {
            statusMessage = "Could not build backup file: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "prepareSingleFileCloudBackup failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Restores a portable `.zip`, `.veritasbackup` (full library), or `.veritas` (single note) file picked from any cloud provider.
    @discardableResult
    public func restoreSingleFileCloudBackup(
        from url: URL,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy = .keepNewer
    ) -> Int {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let rawData = try Self.coordinatedReadData(at: url)

            // 1. Standard .zip backup archive (detect by extension or PK\x03\x04 magic bytes)
            let isZipMagic = rawData.count >= 4
                && rawData[rawData.startIndex] == 0x50
                && rawData[rawData.startIndex + 1] == 0x4B
                && rawData[rawData.startIndex + 2] == 0x03
                && rawData[rawData.startIndex + 3] == 0x04
            if url.pathExtension.lowercased() == "zip" || isZipMagic {
                let restored = try restoreFromPortableZipData(rawData, sourceName: url.lastPathComponent, into: store, conflictPolicy: conflictPolicy)
                refreshStorageBreakdown(store: store)
                return restored
            }

            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            let payloadData = (try? (rawData as NSData).decompressed(using: .zlib) as Data) ?? rawData

            // 2. Legacy/v2 .veritasbackup archive
            if let backup = try? dec.decode(VeritasFullLibraryBackup.self, from: payloadData) {
                var currentManifest = store.loadManifestOrBootstrap()
                Self.mergeCatalogMetadata(from: backup.manifest, into: &currentManifest)

                var existingSummariesByID = Dictionary(uniqueKeysWithValues: currentManifest.summaries.map { ($0.id, $0) })
                var restoredCount = 0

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

                for restoredDoc in backup.documents {
                    var doc = restoredDoc
                    let existing = try? store.loadDocument(id: doc.id)
                    guard Self.shouldApplyIncomingNote(existing: existing, incoming: doc, policy: conflictPolicy) else {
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
                        Self.remapAssetFilenames(in: &doc, using: globalRemap)
                    }
                    try store.saveDocument(doc)
                    let summary = backup.manifest.summaries.first(where: { $0.id == doc.id }) ?? NoteCardSummary(from: doc)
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
                statusMessage = "Restored \(restoredCount) notes & folders from \(url.lastPathComponent)"
                AppLogManager.shared.log(.info, category: "BACKUP", "Restored \(restoredCount) notes from \(url.lastPathComponent)")
                refreshStorageBreakdown(store: store)
                return restoredCount
            }

            // 3. Single .veritas note file
            let imported = try PDFAndExportManager.importVeritasArchive(from: rawData)
            var doc = imported.document
            var manifest = store.loadManifestOrBootstrap()
            if manifest.summaries.contains(where: { $0.id == doc.id }) {
                doc.id = UUID()
            }
            if !imported.assets.isEmpty {
                PDFAndExportManager.installRestoredAssets(
                    imported.assets,
                    into: &doc,
                    assetDirectory: store.assetDirectory(for: doc.id),
                    store: store
                )
            }
            try store.saveDocument(doc)
            manifest.summaries.insert(NoteCardSummary(from: doc), at: 0)
            try store.saveManifest(manifest)
            statusMessage = "Restored '\(doc.title)' from \(url.lastPathComponent)"
            AppLogManager.shared.log(.info, category: "BACKUP", "Restored single note '\(doc.title)' from \(url.lastPathComponent)")
            refreshStorageBreakdown(store: store)
            return 1
        } catch {
            statusMessage = "Restore failed: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", "Restore from \(url.lastPathComponent) failed: \(error.localizedDescription)")
            return 0
        }
    }

    private func restoreFromPortableZipData(
        _ zipData: Data,
        sourceName: String,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy
    ) throws -> Int {
        let fm = FileManager.default
        let tempUnpack = fm.temporaryDirectory.appendingPathComponent("VeritasUnpack-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? fm.removeItem(at: tempUnpack) }

        try fm.createDirectory(at: tempUnpack, withIntermediateDirectories: true)
        let extractedFiles = try ZipArchiveExtractor.extract(zipData: zipData, to: tempUnpack)
        guard extractedFiles > 0 else {
            throw NSError(domain: "VeritasBackup", code: 2, userInfo: [NSLocalizedDescriptionKey: "The selected .zip archive was empty."])
        }

        // Handle zips packed with either `Notes/` at root or `VeritasBackup/Notes/`
        let rootCandidate: URL = {
            if fm.fileExists(atPath: tempUnpack.appendingPathComponent("Notes").path) {
                return tempUnpack
            }
            let nested = tempUnpack.appendingPathComponent("VeritasBackup", isDirectory: true)
            if fm.fileExists(atPath: nested.appendingPathComponent("Notes").path) {
                return nested
            }
            if let children = try? fm.contentsOfDirectory(at: tempUnpack, includingPropertiesForKeys: [.isDirectoryKey]) {
                for child in children {
                    if fm.fileExists(atPath: child.appendingPathComponent("Notes").path) {
                        return child
                    }
                }
            }
            return tempUnpack
        }()

        let result = try Self.restoreDirectoryContents(fromBackupRoot: rootCandidate, into: store, conflictPolicy: conflictPolicy)
        statusMessage = "Restored \(result.restoredNotes) notes (\(result.copiedAssets) new assets, \(result.skippedNotes) unchanged) from \(sourceName)" + result.warning
        AppLogManager.shared.log(.info, category: "BACKUP", "Restored \(result.restoredNotes) notes from .zip \(sourceName)")
        return result.restoredNotes
    }

    /// Creates a complete backup folder on disk ready for iPadOS SwiftUI export sheets.
    public func prepareBackupStagingFolder(store: VeritasLibraryStore) -> (url: URL, count: Int)? {
        let stagingRoot = FileManager.default.temporaryDirectory.appendingPathComponent("VeritasBackup", isDirectory: true)
        do {
            if FileManager.default.fileExists(atPath: stagingRoot.path) {
                try FileManager.default.removeItem(at: stagingRoot)
            }
            let summary = try Self.writeCompleteBackup(toBackupRoot: stagingRoot, store: store)
            return (stagingRoot, summary.totalNotes)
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

    /// Automatically syncs notes & deduplicated assets to the user's connected Drive/Files folder after edits (no-op if disconnected).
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
            let summary = try Self.writeCompleteBackup(toBackupRoot: stagingRoot, store: store)
            isPresentingPicker = true
            let picker = UIDocumentPickerViewController(forExporting: [stagingRoot], asCopy: true)
            picker.modalPresentationStyle = .formSheet
            let coordinator = NativeFolderPickerCoordinator(
                onPick: { [weak self] url in
                    self?.lastBackupDate = Date()
                    self?.statusMessage = "Exported \(summary.totalNotes) notes & assets to \(url?.lastPathComponent ?? "Files")"
                    AppLogManager.shared.log(.info, category: "BACKUP", "Exported VeritasBackup (\(summary.totalNotes) notes) to Files")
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
            let summary = try Self.writeCompleteBackup(toBackupRoot: target, store: store)
            lastBackupDate = Date()
            statusMessage = "Saved \(summary.totalNotes) notes + assets to On My iPad -> Veritas -> Backups"
            AppLogManager.shared.log(.info, category: "BACKUP", "Saved built-in Files backup (\(summary.totalNotes) notes)")
            refreshStorageBreakdown(store: store)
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
        needsFolderReconnect = false
        reconnectMessage = nil
        statusMessage = "Disconnected"
    }

    // MARK: - Incremental Sync Engine (Cloud-Agnostic, Zero Duplicates)

    public func backupLibrary(store: VeritasLibraryStore) {
        guard !isRestoringFolder else { return }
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
        statusMessage = "Syncing to \(destinationName ?? url.lastPathComponent)/VeritasBackup…"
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

        Task.detached(priority: .utility) { [weak self] in
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let summary = try Self.writeCompleteBackup(toBackupRoot: backupDir, store: store)
                await MainActor.run {
                    guard let self else { return }
                    self.isBackupInFlight = false
                    self.needsFolderReconnect = false
                    self.reconnectMessage = nil
                    self.lastBackupDate = Date()
                    self.statusMessage = "Synced \(summary.totalNotes) notes (\(summary.uploadedNotes) updated, \(summary.uploadedAssets) new assets, \(summary.skippedAssets) already synced) to \(folderLabel)"
                    AppLogManager.shared.log(.info, category: "BACKUP", self.statusMessage)
                    self.refreshStorageBreakdown(store: store)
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
        var coordError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
            readResult = Result { try Data(contentsOf: coordinatedURL) }
        }
        if let coordError { throw coordError }
        return try (readResult?.get()) ?? Data(contentsOf: url)
    }

    /// Writes bytes safely to cloud File Providers (Google Drive, OneDrive, Dropbox) using NSFileCoordinator
    /// and remove-then-write rather than `replaceItemAt` (which fails on many third-party File Providers).
    nonisolated private static func coordinatedWriteData(_ data: Data, to destination: URL) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        var coordError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: destination, options: .forReplacing, error: &coordError) { targetURL in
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
        let prevNoteHashesByFilename = Dictionary(
            (previousManifest?.notes ?? []).map { ($0.filename, $0.contentSHA256) },
            uniquingKeysWith: { first, _ in first }
        )

        // 1. Incrementally sync Notes/*.veritas.json (only overwrite when content hash changed)
        let localNotes = (try? fm.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)) ?? []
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
                            try? fm.removeItem(at: sf)
                        }
                        if let rem = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil), rem.isEmpty {
                            try? fm.removeItem(at: entry)
                        }
                    }
                } else if !unionReferenced.contains(entry.lastPathComponent) {
                    try? fm.removeItem(at: entry)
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
            let localHash = prevStickerHashesByFilename[name] ?? ((try? VeritasLibraryStore.sha256Hex(ofFile: stickerURL)) ?? "")
            let remoteExists = fm.fileExists(atPath: dst.path)
            let remoteSize = remoteExists ? (fileByteSize(dst) ?? -2) : -2

            if remoteExists && localSize >= 0 && remoteSize == localSize {
                skippedAssets += 1
            } else {
                try coordinatedCopyFile(from: stickerURL, to: dst)
                uploadedAssets += 1
            }
            let finalHash = localHash.isEmpty ? ((try? VeritasLibraryStore.sha256Hex(ofFile: stickerURL)) ?? "") : localHash
            stickerRecords.append(BackupManifestAssetRecord(filename: name, sha256: finalHash, byteSize: max(0, localSize)))
        }

        // 4. Write lightweight manifest.json (contains backup metadata + active asset inventory + library manifest)
        let libraryManifest = store.loadManifestOrBootstrap()
        let cloudManifest = CloudBackupManifest(
            schemaVersion: 2,
            lastBackupTimestamp: Date(),
            notes: noteRecords,
            assets: assetRecords,
            stickers: stickerRecords.isEmpty ? nil : stickerRecords,
            libraryManifest: libraryManifest
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try enc.encode(cloudManifest)
        try coordinatedWriteData(manifestData, to: manifestDst)

        // 5. Optional Subjects/ readable annotated PDF mirror (OFF by default)
        let shouldExportSubjects = autoExportSubjectsOverride ?? libraryManifest.settings.autoExportReadablePDFsOnBackup
        guard shouldExportSubjects else {
            return IncrementalBackupSummary(
                totalNotes: totalNotes,
                uploadedNotes: uploadedNotes,
                uploadedAssets: uploadedAssets,
                skippedAssets: skippedAssets
            )
        }

        let subjectsBackup = backupDir.appendingPathComponent("Subjects", isDirectory: true)
        try fm.createDirectory(at: subjectsBackup, withIntermediateDirectories: true)
        let subjectNames = Dictionary(uniqueKeysWithValues: libraryManifest.subjects.map { ($0.id, $0.name) })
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
            uploadedNotes: uploadedNotes,
            uploadedAssets: uploadedAssets,
            skippedAssets: skippedAssets
        )
    }

    // MARK: - Storage Breakdown, Deduplication & Cleanup

    /// Refreshes storage usage counters for the Settings -> Backup & Storage dashboard.
    public func refreshStorageBreakdown(store: VeritasLibraryStore) {
        if let url = resolveBookmarkedURL() {
            let alreadyActive = (activeSecurityScopedURL == url)
            let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let backupRoot = url.appendingPathComponent("VeritasBackup", isDirectory: true)
            storageBreakdown = store.computeStorageBreakdown(backupRootDirectory: backupRoot)
        } else {
            storageBreakdown = store.computeStorageBreakdown(backupRootDirectory: nil)
        }
    }

    /// One-time migration: moves duplicate per-note PDFs & imported media into shared `Assets/<sha256>.<ext>` and reports exact MB freed.
    @discardableResult
    public func deduplicateExistingLibrary(store: VeritasLibraryStore) -> (notesUpdated: Int, filesConsolidated: Int, bytesFreed: Int64) {
        let result = store.consolidateLegacyAssets()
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
        refreshStorageBreakdown(store: store)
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
    ) -> (fileCount: Int, bytesFreed: Int64) {
        let consolidated = store.consolidateLegacyAssets()
        var additionalRemoteRefs = Set<String>()
        if let url = resolveBookmarkedURL() {
            let alreadyActive = (activeSecurityScopedURL == url)
            let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let remoteNotes = url.appendingPathComponent("VeritasBackup/Notes", isDirectory: true)
            additionalRemoteRefs = VeritasLibraryStore.referencedAssetFilenames(inNotesDirectory: remoteNotes)
        }

        let local = store.cleanUpUnusedAssets(additionalReferencedNames: additionalRemoteRefs)
        var files = local.fileCount + consolidated.filesConsolidated
        var bytes = local.bytesFreed + consolidated.bytesFreed

        if deleteSubjectsMirrors, let url = resolveBookmarkedURL() {
            let alreadyActive = (activeSecurityScopedURL == url)
            let accessed = alreadyActive ? false : url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let subjects = url.appendingPathComponent("VeritasBackup", isDirectory: true)
                .appendingPathComponent("Subjects", isDirectory: true)
            if FileManager.default.fileExists(atPath: subjects.path) {
                let mirrorBytes = Self.directoryByteCount(subjects)
                if (try? FileManager.default.removeItem(at: subjects)) != nil {
                    bytes += mirrorBytes
                    files += 1
                }
            }
        }

        let mb = Double(bytes) / 1_048_576.0
        var report = String(format: "Cleaned %d items • %.1f MB freed", files, mb)
        if consolidated.notesUpdated > 0 {
            report += " • Deduplicated \(consolidated.notesUpdated) notes"
        }
        lastCleanupReport = report
        statusMessage = report
        AppLogManager.shared.log(.info, category: "BACKUP", report)
        refreshStorageBreakdown(store: store)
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

    // MARK: - Cloud Folder Restore & Two-Way Merge

    private typealias FolderRestoreResult = (restoredNotes: Int, skippedNotes: Int, copiedAssets: Int, warning: String)

    private func beginFolderRestore(_ name: String) -> Bool {
        guard !isRestoringFolder, !isBackupInFlight else {
            statusMessage = "Wait for the current backup or restore to finish and try again."
            return false
        }
        isRestoringFolder = true
        statusMessage = "Restoring from \(name)…"
        return true
    }

    private func finishFolderRestore(_ outcome: Result<FolderRestoreResult, Error>, source: String, store: VeritasLibraryStore) -> Int {
        defer { isRestoringFolder = false }
        switch outcome {
        case .success(let result):
            refreshStorageBreakdown(store: store)
            statusMessage = "Restored \(result.restoredNotes) notes (\(result.copiedAssets) new assets, \(result.skippedNotes) kept) from \(source)" + result.warning
            AppLogManager.shared.log(.info, category: "BACKUP", statusMessage)
            return result.restoredNotes
        case .failure(let error):
            statusMessage = "Restore failed: \(error.localizedDescription)"
            AppLogManager.shared.log(.error, category: "BACKUP", statusMessage)
            return 0
        }
    }

    /// Request the representation during the drop. The temporary URL is valid only
    /// inside the provider callback, so finish reading it before returning to Files.
    func restoreDroppedFolder(_ provider: NSItemProvider, into store: VeritasLibraryStore,
                              completion: @escaping @MainActor (Int) -> Void) -> Bool {
        guard beginFolderRestore("Files") else { return false }
        provider.loadFileRepresentation(forTypeIdentifier: UTType.folder.identifier) { url, error in
            let outcome = Result<FolderRestoreResult, Error> {
                if let error { throw error }
                guard let url else { throw CocoaError(.fileReadUnknown) }
                let root = try Self.resolveBackupRoot(url)
                return try Self.restoreDirectoryContents(fromBackupRoot: root, into: store, conflictPolicy: .keepNewer)
            }
            Task { @MainActor in
                completion(self.finishFolderRestore(outcome, source: "Files", store: store))
            }
        }
        return true
    }

    /// Restores missing or newer notes & missing shared assets from either the currently connected folder
    /// or any user-selected cloud folder (Google Drive, OneDrive, Dropbox, iCloud Drive, Nextcloud, SMB/NAS).
    @discardableResult
    public func restoreFromCloudFolder(
        from folderURL: URL? = nil,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy = .keepNewer
    ) async -> Int {
        guard let url = folderURL ?? resolveBookmarkedURL() else {
            statusMessage = "Choose a backup folder in Files first."
            return 0
        }
        guard beginFolderRestore(url.lastPathComponent) else { return 0 }
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let outcome = await Task.detached(priority: .utility) {
            // Connected sync always writes to this exact child. An unrelated
            // Notes folder beside it must never become the restore source.
            let root = folderURL == nil
                ? url.appendingPathComponent("VeritasBackup", isDirectory: true)
                : (try Self.resolveBackupRoot(url))
            return try Self.restoreDirectoryContents(fromBackupRoot: root, into: store, conflictPolicy: conflictPolicy)
        }.result
        return finishFolderRestore(outcome, source: url.lastPathComponent, store: store)
    }

    /// Restore from the currently connected backup folder.
    @discardableResult
    public func restoreFromBackup(into store: VeritasLibraryStore, conflictPolicy: BackupRestoreConflictPolicy = .keepNewer) async -> Int {
        await restoreFromCloudFolder(from: nil, into: store, conflictPolicy: conflictPolicy)
    }

    // List through Files before probing children. Providers can expose only placeholders
    // until a coordinated read, and a permission error must not look like an empty folder.
    nonisolated private static func backupEntries(in directory: URL) throws -> [URL] {
        var error: NSError?
        var listing: Result<[URL], Error>?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: .withoutChanges, error: &error) { url in
            listing = Result {
                try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])
            }
        }
        if let error { throw error }
        guard let listing else { throw CocoaError(.fileReadUnknown) }
        var seen = Set<String>()
        var entries: [URL] = []
        for entry in try listing.get() {
            var name = entry.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 {
                name = String(name.dropFirst().dropLast(".icloud".count))
            }
            guard !name.hasPrefix("."), seen.insert(name).inserted else { continue }
            entries.append(directory.appendingPathComponent(name))
        }
        return entries
    }

    nonisolated private static func resolveBackupRoot(_ folder: URL) throws -> URL {
        let entries = try backupEntries(in: folder)
        let names = Set(entries.map(\.lastPathComponent))
        if names.contains("Notes") { return folder }
        if names.contains("VeritasBackup") {
            return folder.appendingPathComponent("VeritasBackup", isDirectory: true)
        }
        if names.contains("manifest.json") { return folder }
        if names.contains("Backups") {
            return folder.appendingPathComponent("Backups/VeritasBackup", isDirectory: true)
        }
        throw NSError(domain: "VeritasBackup", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Select the VeritasBackup folder containing Notes and Assets in Files. For a ZIP file, use Restore from Portable Backup."
        ])
    }

    nonisolated private static func restoreDirectoryContents(
        fromBackupRoot backupRoot: URL,
        into store: VeritasLibraryStore,
        conflictPolicy: BackupRestoreConflictPolicy
    ) throws -> FolderRestoreResult {
        let fm = FileManager.default
        let notesBackup = backupRoot.appendingPathComponent("Notes", isDirectory: true)
        let assetsBackup = backupRoot.appendingPathComponent("Assets", isDirectory: true)

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var remoteLibManifest: VeritasLibraryStore.LibraryManifest?
        var expectedIDs: [UUID] = []
        if let data = try? coordinatedReadData(at: backupRoot.appendingPathComponent("manifest.json")) {
            if let v2 = try? dec.decode(CloudBackupManifest.self, from: data) {
                remoteLibManifest = v2.libraryManifest
                expectedIDs = v2.notes.map(\.id)
            } else if let v1 = try? dec.decode(VeritasLibraryStore.LibraryManifest.self, from: data) {
                remoteLibManifest = v1
                expectedIDs = v1.summaries.map(\.id)
            }
        }

        // A provider can return a partial listing. Keep files absent from the manifest and
        // construct missing paths from typed IDs only, never arbitrary manifest paths.
        var noteFiles: [URL]
        do {
            noteFiles = try backupEntries(in: notesBackup).filter { $0.lastPathComponent.hasSuffix(".veritas.json") }
        } catch {
            guard !expectedIDs.isEmpty else { throw error }
            noteFiles = []
        }
        var names = Set(noteFiles.map { $0.lastPathComponent.lowercased() })
        for id in expectedIDs {
            let name = "\(id.uuidString).veritas.json"
            if names.insert(name.lowercased()).inserted {
                noteFiles.append(notesBackup.appendingPathComponent(name))
            }
        }
        guard !noteFiles.isEmpty else {
            throw NSError(domain: "VeritasBackup", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "No .veritas.json files found in Notes. Check that the backup is downloaded in Files."
            ])
        }

        var currentManifest = store.loadManifestOrBootstrap()
        if let remoteLibManifest {
            mergeCatalogMetadata(from: remoteLibManifest, into: &currentManifest)
        }
        let validSubjects = Set(currentManifest.subjects.map(\.id))
        let fallback = currentManifest.subjects.first(where: { $0.name == "Welcome" })?.id ?? currentManifest.subjects.first?.id
        let remoteSummaries = Dictionary((remoteLibManifest?.summaries ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var existingSummariesByID = Dictionary(currentManifest.summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 1. Copy missing assets FIRST and deduplicate any non-content-addressed files by SHA-256 against local Assets/
        var copiedAssets = 0
        var assetRemap: [String: String] = [:]
        var failedAssets = 0
        func readAsset(_ file: URL) -> Data? {
            do { return try coordinatedReadData(at: file) }
            catch {
                failedAssets += 1
                AppLogManager.shared.log(.warning, category: "BACKUP", "Could not read \(file.lastPathComponent): \(error.localizedDescription)")
                return nil
            }
        }
        func assetFiles(in directory: URL) -> [URL] {
            do { return try backupEntries(in: directory) }
            catch {
                let code = (error as? CocoaError)?.code
                if code != .fileReadNoSuchFile && code != .fileNoSuchFile {
                    failedAssets += 1
                }
                return []
            }
        }
        let assetEntries = assetFiles(in: assetsBackup)
        if !assetEntries.isEmpty {
            try fm.createDirectory(at: store.assetsDirectory, withIntermediateDirectories: true)
            let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf"]
            for entry in assetEntries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    guard UUID(uuidString: entry.lastPathComponent) != nil else { continue }
                    let localNoteAssetDir = store.assetsDirectory.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
                    let subFiles = assetFiles(in: entry)
                    for sf in subFiles {
                        let name = sf.lastPathComponent
                        let ext = sf.pathExtension.lowercased()
                        if audioExtensions.contains(ext) && !VeritasLibraryStore.isContentAddressedAssetName(name) {
                            let localDst = localNoteAssetDir.appendingPathComponent(name)
                            if fm.fileExists(atPath: localDst.path) { continue }
                            try fm.createDirectory(at: localNoteAssetDir, withIntermediateDirectories: true)
                            guard let bytes = readAsset(sf) else { continue }
                            try bytes.write(to: localDst, options: .atomic)
                            copiedAssets += 1
                        } else {
                            guard let bytes = readAsset(sf) else { continue }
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
                        guard let bytes = readAsset(entry) else { continue }
                        try bytes.write(to: dst, options: .atomic)
                        copiedAssets += 1
                    } else {
                        let ext = entry.pathExtension.lowercased()
                        guard let bytes = readAsset(entry) else { continue }
                        let digestName = "\(VeritasLibraryStore.sha256Hex(of: bytes)).\(ext.isEmpty ? "bin" : ext)"
                        let existedBefore = fm.fileExists(atPath: store.globalAssetURL(for: digestName).path)
                        let mapped = store.importDeduplicatedAssetData(bytes, fileExtension: ext.isEmpty ? "bin" : ext)
                        if mapped != name { assetRemap[name] = mapped }
                        if !existedBefore { copiedAssets += 1 }
                    }
                }
            }
        }

        // 1b. Restore custom cutout stickers into `store.stickersDirectory`
        let stickersBackup = backupRoot.appendingPathComponent("Stickers", isDirectory: true)
        let stickerEntries = assetFiles(in: stickersBackup)
        if !stickerEntries.isEmpty {
            try fm.createDirectory(at: store.stickersDirectory, withIntermediateDirectories: true)
            for entry in stickerEntries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let name = entry.lastPathComponent
                if isDir || name.hasPrefix(".") { continue }
                let dst = store.stickersDirectory.appendingPathComponent(name)
                if fm.fileExists(atPath: dst.path) { continue }
                guard let bytes = readAsset(entry) else { continue }
                try bytes.write(to: dst, options: .atomic)
                copiedAssets += 1
            }
        }

        // 2. Restore notes according to conflictPolicy, rewriting any deduplicated asset references
        var restoredNotes = 0
        var skippedNotes = 0
        var failedNotes = 0
        var unreadableLocal = 0
        for file in noteFiles {
            var incoming: VeritasDocument
            do {
                incoming = try dec.decode(VeritasDocument.self, from: coordinatedReadData(at: file))
            } catch {
                failedNotes += 1
                AppLogManager.shared.log(.warning, category: "BACKUP", "Could not restore \(file.lastPathComponent): \(error)")
                continue
            }
            incoming.sanitizeCanvasElements()
            let existing = try? store.loadDocument(id: incoming.id)
            if existing == nil, conflictPolicy != .overwriteLocal,
               fm.fileExists(atPath: store.noteURL(for: incoming.id).path) {
                unreadableLocal += 1
                skippedNotes += 1
                continue
            }
            guard shouldApplyIncomingNote(existing: existing, incoming: incoming, policy: conflictPolicy) else {
                skippedNotes += 1
                continue
            }
            if !assetRemap.isEmpty {
                remapAssetFilenames(in: &incoming, using: assetRemap)
            }
            if incoming.deletedAt == nil {
                if let subject = remoteSummaries[incoming.id]?.subjectId, validSubjects.contains(subject) {
                    incoming.subjectId = subject
                } else if incoming.subjectId.map({ validSubjects.contains($0) }) != true {
                    incoming.subjectId = fallback
                }
            }
            try store.saveDocument(incoming)
            if existing != nil { store.removeThumbnails(for: incoming.id) }
            existingSummariesByID[incoming.id] = NoteCardSummary(from: incoming)
            restoredNotes += 1
        }

        guard restoredNotes + skippedNotes > 0 else {
            throw NSError(domain: "VeritasBackup", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "Could not read any of the \(failedNotes) notes. Download the folder in Files and check that the backup is compatible with this version."
            ])
        }
        currentManifest.summaries = Array(existingSummariesByID.values)
        try store.saveManifest(currentManifest)

        var warning = failedNotes + failedAssets > 0
            ? ". Could not read \(failedNotes) notes and \(failedAssets) asset files or folders. Download the folder in Files and retry."
            : ""
        if unreadableLocal > 0 {
            warning += " Kept \(unreadableLocal) unreadable local notes to avoid overwriting them."
        }
        return (restoredNotes, skippedNotes, copiedAssets, warning)
    }

    nonisolated private static func shouldApplyIncomingNote(
        existing: VeritasDocument?,
        incoming: VeritasDocument,
        policy: BackupRestoreConflictPolicy
    ) -> Bool {
        guard let existing else { return true }
        switch policy {
        case .keepNewer:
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
        if var cover = document.coverSpec, let oldCover = cover.customImageFilename, let newCover = remap[oldCover] {
            cover.customImageFilename = newCover
            document.coverSpec = cover
        }
    }

    // MARK: - Bookmark Resolution & Stale Auto-Refresh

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
                statusMessage = "Connected to On My iPad -> Veritas -> Backups"
                return
            }
            let rawName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (!rawName.isEmpty && rawName != "/")
                ? rawName
                : FileManager.default.displayName(atPath: url.path)
            destinationName = displayName.isEmpty ? "Connected Folder" : displayName
            statusMessage = "Connected to \(destinationName ?? url.lastPathComponent)"
        } else if UserDefaults.standard.data(forKey: bookmarkKey) != nil {
            destinationName = "Reconnect Needed"
        }
    }
}

// MARK: - Pure Swift PKZIP Extractor (Uses iOS Built-In Compression Framework)

private enum ZipArchiveExtractor {
    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    static func extract(zipData rawZip: Data, to destinationDirectory: URL) throws -> Int {
        let data = Data(rawZip)
        guard data.count >= 22 else {
            throw NSError(domain: "VeritasZip", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid zip archive."])
        }

        // Locate End of Central Directory (0x06054b50) scanning backward up to max comment length
        let minOffset = max(0, data.count - 65557)
        var eocdOffset: Int?
        var idx = data.count - 22
        while idx >= minOffset {
            if readUInt32LE(data, at: idx) == 0x06054B50 {
                let commentLen = Int(readUInt16LE(data, at: idx + 20))
                if idx + 22 + commentLen <= data.count {
                    eocdOffset = idx
                    break
                }
            }
            idx -= 1
        }
        guard let eocd = eocdOffset else {
            throw NSError(domain: "VeritasZip", code: 2, userInfo: [NSLocalizedDescriptionKey: "Zip central directory missing."])
        }

        let totalEntries = Int(readUInt16LE(data, at: eocd + 10))
        let centralDirOffset = Int(readUInt32LE(data, at: eocd + 16))
        guard centralDirOffset >= 0, centralDirOffset <= eocd else {
            throw NSError(domain: "VeritasZip", code: 3, userInfo: [NSLocalizedDescriptionKey: "Corrupt zip directory offset."])
        }

        let fm = FileManager.default
        let stdDest = destinationDirectory.standardizedFileURL
        var cursor = centralDirOffset
        var extractedCount = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= data.count, readUInt32LE(data, at: cursor) == 0x02014B50 else {
                break
            }
            let method = readUInt16LE(data, at: cursor + 10)
            let compressedSize = Int(readUInt32LE(data, at: cursor + 20))
            let uncompressedSize = Int(readUInt32LE(data, at: cursor + 24))
            let nameLen = Int(readUInt16LE(data, at: cursor + 28))
            let extraLen = Int(readUInt16LE(data, at: cursor + 30))
            let commentLen = Int(readUInt16LE(data, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(data, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= data.count else { break }
            let entryPath = String(data: data[nameStart..<nameEnd], encoding: .utf8) ?? ""
            cursor = nameEnd + extraLen + commentLen

            if entryPath.isEmpty || entryPath.hasSuffix("/") || entryPath.hasPrefix("__MACOSX/") || entryPath.contains("..") {
                continue
            }

            let targetURL = stdDest.appendingPathComponent(entryPath).standardizedFileURL
            guard targetURL.path.hasPrefix(stdDest.path) else { continue }

            guard localHeaderOffset + 30 <= data.count, readUInt32LE(data, at: localHeaderOffset) == 0x04034B50 else {
                continue
            }
            let localNameLen = Int(readUInt16LE(data, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(data, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= data.count else { continue }

            let fileData: Data
            if method == 0 {
                fileData = Data(data[payloadStart..<payloadEnd])
            } else if method == 8 {
                if uncompressedSize == 0 {
                    fileData = Data()
                } else {
                    guard compressedSize > 0 else {
                        throw NSError(domain: "VeritasZip", code: 4, userInfo: [NSLocalizedDescriptionKey: "Corrupt compressed entry \(entryPath)."])
                    }
                    let compressedSlice = Data(data[payloadStart..<payloadEnd])
                    var out = Data(count: uncompressedSize)
                    let decodedCount = compressedSlice.withUnsafeBytes { srcRaw -> Int in
                        guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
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
                    fileData = out
                }
            } else {
                throw NSError(domain: "VeritasZip", code: 5, userInfo: [NSLocalizedDescriptionKey: "Unsupported zip compression method \(method)."])
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileData.write(to: targetURL, options: .atomic)
            extractedCount += 1
        }
        return extractedCount
    }
}

// MARK: - Pickers & Delegates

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
