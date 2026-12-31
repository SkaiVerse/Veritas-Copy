import Foundation
#if os(Linux)
import Crypto
#else
import CryptoKit
#endif

/// Thread-safe cancellation flag shared between SwiftUI Cancel controls and background workers.
public final class VeritasCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// Local-first offline document and library store backed by Application Support files.
public final class VeritasLibraryStore: @unchecked Sendable {
    public struct LibraryManifest: Codable, Sendable {
        public var dividers: [LibraryDivider]
        public var subjects: [LibrarySubject]
        public var summaries: [NoteCardSummary]
        public var settings: VeritasSettings
        public var taskInbox: ManagedTaskInbox? = nil

        public init(
            dividers: [LibraryDivider] = [],
            subjects: [LibrarySubject] = [],
            summaries: [NoteCardSummary] = [],
            settings: VeritasSettings = VeritasSettings()
        ) {
            self.dividers = dividers
            self.subjects = subjects
            self.summaries = summaries
            self.settings = settings
        }
    }

    public let rootDirectory: URL
    /// Record workspaces stage nested Collections and assets until the outermost Save.
    /// They must never become the source of a connected library sync.
    public let isRecordDraft: Bool
    public let notesDirectory: URL
    /// Copies share a write marker. The directory is still created only on first write.
    public let collections: CollectionStore
    public let assetsDirectory: URL
    public let thumbnailsDirectory: URL
    private let manifestURL: URL
    private var inboxURL: URL { rootDirectory.appendingPathComponent(".task-inbox.json") }
    private var reservedTaskOwner: UUID?
    private func setReservedOwner(_ id: UUID?) {
        noticeLock.lock()
        reservedTaskOwner = id
        noticeLock.unlock()
    }

    private var hasReservedOwner: Bool {
        noticeLock.lock()
        defer { noticeLock.unlock() }
        return reservedTaskOwner != nil
    }

    private func isReservedOwner(_ id: UUID) -> Bool {
        noticeLock.lock()
        defer { noticeLock.unlock() }
        return reservedTaskOwner == id
    }

    private let linksAndTagsIndexURL: URL
    private let ioQueue = DispatchQueue(label: "com.veritas.library.io", qos: .utility)
    private let ioQueueSpecificKey = DispatchSpecificKey<UInt8>()
    private struct PendingDocSave {
        let document: VeritasDocument
        let workItem: DispatchWorkItem
        let token: UUID
    }
    private var pendingDocSaves: [UUID: PendingDocSave] = [:]
    private var pendingManifest: LibraryManifest?
    private var pendingManifestSave: DispatchWorkItem?
    private var pendingManifestToken: UUID?
    private var pendingLinksTagsSave: DispatchWorkItem?
    private var deferredLinksAndTagsRebuildScheduled = false
    private var cachedExcerptLinksByDocID: [UUID: [VeritasDeepLinkSource]] = [:]
    private let linksTagsLock = NSLock()
    private var cachedLinksAndTagsIndex: LinksAndTagsDiskIndex?
    private let noticeLock = NSLock()
    private var manifestRecoveryNoticeStorage: String?

    private var recoveryBlocked = false
    public static let restoreRecoveryRequired = Notification.Name("VeritasRestoreRecoveryRequired")

    public var requiresRestoreRecovery: Bool {
        noticeLock.lock()
        defer { noticeLock.unlock() }
        return recoveryBlocked
    }

    private func blockForRecovery(_ message: String? = nil) {
        noticeLock.lock()
        recoveryBlocked = true
        manifestRecoveryNoticeStorage = message ?? "Interrupted restore needs recovery. Keep the library and original backup intact. Restore storage access and restart Veritas."
        noticeLock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.restoreRecoveryRequired, object: self)
        }
    }

    private func requireReady() throws {
        guard !requiresRestoreRecovery else { throw CocoaError(.fileReadCorruptFile) }
    }

    public var lastManifestRecoveryNotice: String? {
        noticeLock.lock()
        defer { noticeLock.unlock() }
        return manifestRecoveryNoticeStorage
    }

    public func clearManifestRecoveryNotice() {
        noticeLock.lock()
        manifestRecoveryNoticeStorage = nil
        noticeLock.unlock()
    }

    private static let linksAndTagsIndexSchemaVersion = 2

    // Only a disposable cache carries this stamp. Never change note or backup formats.
    private struct NoteFileStamp: Codable, Equatable, Sendable {
        let inode: UInt64
        let size: UInt64
        let modified: Double

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let number = attributes[.systemFileNumber] as? NSNumber,
                  let bytes = attributes[.size] as? NSNumber,
                  let date = attributes[.modificationDate] as? Date else { return nil }
            inode = number.uint64Value
            size = bytes.uint64Value
            modified = date.timeIntervalSinceReferenceDate
        }
    }

    private struct IndexedOutgoingLink: Codable, Sendable {
        let id: UUID
        let citingPageIndex: Int
        let citingRect: RectD
        let sourceNoteID: UUID
        let sourcePageIndex: Int
        let sourceNormalizedRect: RectD
        let previewText: String
    }

    private struct IndexedTaggedItem: Codable, Sendable {
        let pageID: UUID
        let pageIndex: Int
        let pageWidth: Double
        let pageHeight: Double
        let tags: [String]
        let hasPDF: Bool
        let mediaID: UUID?
        let mediaKind: String?
        let mediaTitle: String?
        let mediaRect: RectD?
    }

    private struct IndexedNoteLinksAndTagsEntry: Codable, Sendable {
        let noteID: UUID
        let noteTitle: String
        let subjectID: UUID?
        let modifiedAt: Date
        var isDeleted: Bool
        let outgoingLinks: [IndexedOutgoingLink]
        let taggedItems: [IndexedTaggedItem]
        var sourceStamp: NoteFileStamp? = nil
    }

    private struct LinksAndTagsDiskIndex: Codable, Sendable {
        var schemaVersion: Int
        var entries: [String: IndexedNoteLinksAndTagsEntry]

        init(schemaVersion: Int = VeritasLibraryStore.linksAndTagsIndexSchemaVersion, entries: [String: IndexedNoteLinksAndTagsEntry] = [:]) {
            self.schemaVersion = schemaVersion
            self.entries = entries
        }

        enum CodingKeys: String, CodingKey {
            case schemaVersion, entries
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
            entries = try c.decodeIfPresent([String: IndexedNoteLinksAndTagsEntry].self, forKey: .entries) ?? [:]
        }
    }

    public convenience init(rootDirectory: URL? = nil) {
        self.init(rootDirectory: rootDirectory, isRecordDraft: false)
    }

    public convenience init(recordDraftDirectory: URL) {
        self.init(rootDirectory: recordDraftDirectory, isRecordDraft: true)
    }

    private init(rootDirectory: URL?, isRecordDraft: Bool) {
        self.isRecordDraft = isRecordDraft
        let base: URL
        if let rootDirectory {
            base = rootDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            base = appSupport.appendingPathComponent("VeritasLibrary", isDirectory: true)
        }
        self.rootDirectory = base
        self.collections = CollectionStore(libraryRoot: base, isRecordDraft: isRecordDraft)
        self.notesDirectory = base.appendingPathComponent("Notes", isDirectory: true)
        self.assetsDirectory = base.appendingPathComponent("Assets", isDirectory: true)
        // Thumbnails are disposable derived data: keep them in Caches/Thumbnails
        // so app launches paint instantly without re-parsing or re-rendering notes.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.thumbnailsDirectory = caches.appendingPathComponent("Thumbnails", isDirectory: true)
        self.manifestURL = base.appendingPathComponent("manifest.json")
        self.linksAndTagsIndexURL = base.appendingPathComponent("links_and_tags_index.json")

        // Queue-specific marker lets nested flushes detect they already run on `ioQueue`
        // and execute inline instead of deadlocking on a recursive `ioQueue.sync`.
        ioQueue.setSpecific(key: ioQueueSpecificKey, value: 1)

        try? FileManager.default.createDirectory(at: notesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        do {
            try recoverNotePublication()
            if FileManager.default.fileExists(atPath: inboxURL.path) {
                let copy = try readInboxCopy()
                setReservedOwner(copy?.owner.id)
            }
        }
        catch { blockForRecovery() }
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Thread-Safe Coders

    // Foundation JSON coders are not thread-safe; `ioQueue`, the main thread, and
    // background tasks all encode/decode here, so every call gets a fresh instance.
    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// True while the calling thread is already executing work on `ioQueue`,
    /// so nested flushes can run inline instead of calling `ioQueue.sync` (deadlock).
    private var isExecutingOnIOQueue: Bool {
        DispatchQueue.getSpecific(key: ioQueueSpecificKey) != nil
    }

    // Independent before-image outside Notes. Ordinary debounced saves cannot
    // allocate, replace or erase an Inbox, even when the UI has an older catalog.
    private func readInboxCopy() throws -> ManagedTaskInbox? {
        guard FileManager.default.fileExists(atPath: inboxURL.path) else { return nil }
        let copy = try makeDecoder().decode(ManagedTaskInbox.self, from: Data(contentsOf: inboxURL))
        try copy.validate(ordinaryIDs: [])
        guard !isRecordDraft, !FileManager.default.fileExists(atPath: noteURL(for: copy.owner.id).path)
            else { throw TaskInbox.Failure.visibleOwner }
        return copy
    }

    private func verifiedCatalog(_ bytes: Data) throws -> LibraryManifest {
        let catalog = try makeDecoder().decode(LibraryManifest.self, from: bytes)
        guard try catalog.taskInbox == readInboxCopy() else { throw TaskInbox.Failure.conflictingOwner }
        if let inbox = catalog.taskInbox, catalog.summaries.contains(where: { $0.id == inbox.owner.id }) {
            throw TaskInbox.Failure.visibleOwner
        }
        return catalog
    }

    public func readTaskInbox() throws -> ManagedTaskInbox? {
        try ioQueue.sync {
            try requireReady()
            guard !isRecordDraft else { return nil }
            return try verifiedCatalog(Data(contentsOf: manifestURL)).taskInbox
        }
    }

    private func preservingInbox(_ proposed: LibraryManifest) throws -> LibraryManifest {
        var result = proposed
        let copy = try readInboxCopy()
        if let copy {
            guard !proposed.summaries.contains(where: { $0.id == copy.owner.id }) else {
                throw TaskInbox.Failure.visibleOwner
            }
            if let stale = proposed.taskInbox, stale.revision != copy.revision, !copy.descends(from: stale) {
                throw TaskInbox.Failure.conflictingOwner
            }
        } else if proposed.taskInbox != nil || hasReservedOwner {
            throw TaskInbox.Failure.missingOwner
        }
        result.taskInbox = copy
        return result
    }

    public func loadManifestOrBootstrap() -> LibraryManifest {
        guard !requiresRestoreRecovery else { return LibraryManifest() }
        let fm = FileManager.default
        if fm.fileExists(atPath: manifestURL.path) {
            do {
                let data = try Data(contentsOf: manifestURL)
                var loaded = try makeDecoder().decode(LibraryManifest.self, from: data)
                if loaded.taskInbox != nil || fm.fileExists(atPath: inboxURL.path) {
                    do { _ = try verifiedCatalog(data) }
                    catch { blockForRecovery(); return loaded }
                }
                var didMutate = false
                // Guarantee a default "Welcome" folder exists and all active notes belong inside a folder
                if loaded.subjects.isEmpty {
                    loaded.subjects.append(LibrarySubject(name: "Welcome", colorHex: "#D33157", sortOrder: 0))
                    didMutate = true
                }
                let validSubjectIDs = Set(loaded.subjects.map(\.id))
                // Repair stale/orphaned nested-folder parents so every folder still renders in the sidebar.
                for i in loaded.subjects.indices {
                    if let parent = loaded.subjects[i].parentSubjectId,
                       parent == loaded.subjects[i].id || !validSubjectIDs.contains(parent) {
                        loaded.subjects[i].parentSubjectId = nil
                        didMutate = true
                    }
                }
                if let fallbackSubjectID = loaded.subjects.first(where: { $0.name == "Welcome" })?.id ?? loaded.subjects.first?.id {
                    for i in loaded.summaries.indices where loaded.summaries[i].deletedAt == nil {
                        let subjectID = loaded.summaries[i].subjectId
                        // Imported/legacy notes can point at a deleted divider folder; re-home them
                        // so they never become invisible in the library grid.
                        if subjectID == nil || !validSubjectIDs.contains(subjectID!) {
                            loaded.summaries[i].subjectId = fallbackSubjectID
                            didMutate = true
                        }
                    }
                }
                // Purge items deleted over 30 days ago through the full deletion pipeline
                // (pending saves, links/tags index, notifications), not a raw file unlink.
                let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
                let expiredIds = Set(NoteCardSummary.latestByID(loaded.summaries).values.compactMap { s in
                    (s.deletedAt != nil && s.deletedAt! < cutoff) ? s.id : nil
                })
                if !expiredIds.isEmpty {
                    var removed = Set<UUID>()
                    for id in expiredIds {
                        do {
                            try deleteDocumentPermanently(id: id)
                            removed.insert(id)
                        } catch {
                            // Keep a failed or conflicted deletion discoverable for recovery.
                            continue
                        }
                    }
                    loaded.summaries.removeAll { removed.contains($0.id) }
                    if !removed.isEmpty { didMutate = true }
                }
                if didMutate {
                    try? saveManifest(loaded)
                }
                scheduleLinksAndTagsWarmup()
                syncLinksAndTagsDeletionFlags(from: loaded.summaries)
                return loaded
            } catch {
                // Never overwrite an existing `manifest.json` with a blank starter workspace
                // on transient read error or decode failure. Preserve corrupt bytes and rebuild
                // an in-memory manifest from `Notes/*.veritas.json` instead.
                var backedUp = false
                if let rawData = try? Data(contentsOf: manifestURL) {
                    let backupURL = rootDirectory.appendingPathComponent("manifest.corrupt-\(UUID().uuidString).json")
                    do {
                        try rawData.write(to: backupURL, options: .atomic)
                        backedUp = try Data(contentsOf: backupURL) == rawData
                    } catch { backedUp = false }
                }
                let recovered = recoverManifestFromNotesLocked()
                guard backedUp, !requiresRestoreRecovery else {
                    if !backedUp { blockForRecovery("Keep the damaged library intact. The index could not be backed up.") }
                    return recovered
                }
                do {
                    let catalog = try preservingInbox(recovered)
                    noticeLock.lock()
                    manifestRecoveryNoticeStorage = "Library index (manifest.json) could not be read and was rebuilt from \(catalog.summaries.count) note file(s). A backup of the damaged file was saved."
                    noticeLock.unlock()
                    scheduleLinksAndTagsWarmup()
                    return catalog
                } catch { blockForRecovery(); return recovered }
            }
        }

        // A missing manifest alone does not establish first launch.
        let recovered = recoverManifestFromNotesLocked()
        guard !requiresRestoreRecovery else { return recovered }
        if !recovered.summaries.isEmpty || fm.fileExists(atPath: inboxURL.path) {
            do {
                let catalog = try preservingInbox(recovered)
                try saveManifest(catalog)
                scheduleLinksAndTagsWarmup()
                return catalog
            } catch { blockForRecovery(); return recovered }
        }

        // Bootstrap starter workspace for genuine first launch (manifest file does not exist yet)
        let welcomeSubject = LibrarySubject(name: "Welcome", colorHex: "#D33157", sortOrder: 0)
        var welcomeBoard = VeritasDocument(
            title: "Welcome Whiteboard",
            subjectId: welcomeSubject.id,
            layoutMode: .whiteboard,
            paperSize: .whiteboard,
            paperPattern: .dotsMedium,
            paperColor: .white
        )
        welcomeBoard.strokes = Self.sampleStarterStrokes()
        try? saveDocument(welcomeBoard)

        let manifest = LibraryManifest(
            dividers: [],
            subjects: [welcomeSubject],
            summaries: [NoteCardSummary(from: welcomeBoard)],
            settings: VeritasSettings()
        )
        try? saveManifest(manifest)
        scheduleLinksAndTagsWarmup()
        return manifest
    }

    /// Compare the logical name after provider materialization, before trusting the decoded owner.
    public static func noteID(fromNoteFilename filename: String) -> UUID? {
        let suffix = ".veritas.json"
        guard filename.utf8.count == 36 + suffix.utf8.count,
              filename.lowercased().hasSuffix(suffix) else { return nil }
        return UUID(uuidString: String(filename.dropLast(suffix.count)))
    }

    /// Filename ownership for readers outside the storage module.
    /// The caller must still compare the decoded ID and exclude private boards.
    public func visibleNoteOwner(forFilename name: String) -> UUID? {
        guard let id = Self.noteID(fromNoteFilename: name), !isReservedOwner(id) else { return nil }
        return id
    }

    private func recoverManifestFromNotesLocked() -> LibraryManifest {
        let welcomeSubject = LibrarySubject(name: "Welcome", colorHex: "#D33157", sortOrder: 0)
        guard let noteFiles = try? FileManager.default.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil) else {
            blockForRecovery("Notes could not be listed. Restore access before rebuilding the library.")
            return LibraryManifest()
        }
        let decoder = makeDecoder()
        var summaries: [NoteCardSummary] = []
        var owners = Set<UUID>()
        var incomplete = false
        for file in noteFiles where file.lastPathComponent.lowercased().hasSuffix(".veritas.json") {
            guard let id = Self.noteID(fromNoteFilename: file.lastPathComponent),
                  let data = try? Data(contentsOf: file),
                  var doc = try? decoder.decode(VeritasDocument.self, from: data),
                  doc.id == id, doc.isPrivateDocBoard != true, !isReservedOwner(id),
                  owners.insert(id).inserted else {
                incomplete = true
                continue
            }
            if doc.subjectId == nil {
                doc.subjectId = welcomeSubject.id
            }
            summaries.append(NoteCardSummary(from: doc))
        }
        if incomplete {
            blockForRecovery("Some note files could not be verified. Keep the originals and recover from a verified backup.")
        }
        summaries.sort { $0.modifiedAt > $1.modifiedAt }
        return LibraryManifest(
            dividers: [],
            subjects: [welcomeSubject],
            summaries: summaries,
            settings: VeritasSettings()
        )
    }

    public func saveManifest(_ manifest: LibraryManifest) throws {
        try ioQueue.sync {
            try requireReady()
            try makeEncoder().encode(preservingInbox(manifest)).write(to: manifestURL, options: .atomic)
            clearPendingManifest()
        }
        syncLinksAndTagsDeletionFlags(from: manifest.summaries)
    }

    private func clearPendingManifest() {
        pendingManifestSave?.cancel()
        pendingManifestSave = nil
        pendingManifest = nil
        pendingManifestToken = nil
    }

    public func scheduleSaveManifest(_ manifest: LibraryManifest, debounce: TimeInterval = 0.45) {
        guard !requiresRestoreRecovery else { return }
        syncLinksAndTagsDeletionFlags(from: manifest.summaries)
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingManifestSave?.cancel()
            self.pendingManifest = manifest
            let token = UUID()
            self.pendingManifestToken = token
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                guard self.pendingManifestToken == token else { return }
                // Keep a failed snapshot for the next explicit drain.
                try? self.writePendingManifest()
            }
            self.pendingManifestSave = item
            self.ioQueue.asyncAfter(deadline: .now() + debounce, execute: item)
        }
    }

    public func noteURL(for id: UUID) -> URL {
        notesDirectory.appendingPathComponent("\(id.uuidString).veritas.json")
    }

    public func thumbnailURL(for id: UUID, variant: String = "") -> URL {
        let suffix = variant.isEmpty ? "" : "_\(variant)"
        return thumbnailsDirectory.appendingPathComponent("\(id.uuidString)\(suffix).png")
    }

    public func removeThumbnails(for id: UUID) {
        let prefix = id.uuidString
        let files = (try? FileManager.default.contentsOfDirectory(at: thumbnailsDirectory, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: f)
        }
    }

    public var stickersDirectory: URL {
        rootDirectory.appendingPathComponent("Stickers", isDirectory: true)
    }

    public func assetDirectory(for noteId: UUID) -> URL {
        assetsDirectory.appendingPathComponent(noteId.uuidString, isDirectory: true)
    }

    // MARK: - Deduplicated Global Assets

    /// Snapshot of storage used across local notes, shared assets, legacy per-note folders, and backup Subjects/ mirrors.
    public struct LibraryStorageBreakdown: Sendable {
        public let noteCount: Int
        public let notesBytes: Int64
        public let collectionCount: Int
        public let collectionBytes: Int64
        public let sharedAssetCount: Int
        public let sharedAssetsBytes: Int64
        public let legacyFolderCount: Int
        public let legacyFileCount: Int
        public let legacyPerNoteBytes: Int64
        public let subjectsMirrorFileCount: Int
        public let subjectsMirrorsBytes: Int64

        public var totalLocalBytes: Int64 {
            notesBytes + collectionBytes + sharedAssetsBytes + legacyPerNoteBytes
        }

        public init(
            noteCount: Int = 0,
            notesBytes: Int64 = 0,
            collectionCount: Int = 0,
            collectionBytes: Int64 = 0,
            sharedAssetCount: Int = 0,
            sharedAssetsBytes: Int64 = 0,
            legacyFolderCount: Int = 0,
            legacyFileCount: Int = 0,
            legacyPerNoteBytes: Int64 = 0,
            subjectsMirrorFileCount: Int = 0,
            subjectsMirrorsBytes: Int64 = 0
        ) {
            self.noteCount = noteCount
            self.notesBytes = notesBytes
            self.collectionCount = collectionCount
            self.collectionBytes = collectionBytes
            self.sharedAssetCount = sharedAssetCount
            self.sharedAssetsBytes = sharedAssetsBytes
            self.legacyFolderCount = legacyFolderCount
            self.legacyFileCount = legacyFileCount
            self.legacyPerNoteBytes = legacyPerNoteBytes
            self.subjectsMirrorFileCount = subjectsMirrorFileCount
            self.subjectsMirrorsBytes = subjectsMirrorsBytes
        }
    }

    /// Chunked SHA-256 (1 MB buffer) so multi-hundred-megabyte PDFs and videos never spike memory.
    public static func sha256Hex(ofFile url: URL, chunkSize: Int = 1024 * 1024) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let readChunkSize = max(64 * 1024, chunkSize)
        while true {
            let chunk = try handle.read(upToCount: readChunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Global content-addressed location for PDFs and shared media attachments (`Assets/<sha256>.<ext>`).
    public func globalAssetURL(for filename: String) -> URL {
        assetsDirectory.appendingPathComponent(filename)
    }

    /// Resolves an asset filename to the global Assets root first, then the legacy
    /// per-note folder so older libraries keep opening without migration.
    public func resolveAssetURL(filename: String, noteID: UUID) -> URL {
        let global = globalAssetURL(for: filename)
        if FileManager.default.fileExists(atPath: global.path) { return global }
        return assetDirectory(for: noteID).appendingPathComponent(filename)
    }

    /// Copies any imported file into the shared `Assets/<sha256>.<ext>` store using
    /// streaming SHA-256 hashing. Repeated imports reuse the existing file with zero duplicates.
    @discardableResult
    public func importDeduplicatedAsset(from sourceURL: URL, fileExtension: String? = nil) throws -> String {
        let rawExt = (fileExtension ?? sourceURL.pathExtension)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        let ext = rawExt.isEmpty ? "bin" : rawExt
        let digest = try Self.sha256Hex(ofFile: sourceURL)
        let filename = "\(digest).\(ext)"
        let destination = globalAssetURL(for: filename)
        if FileManager.default.fileExists(atPath: destination.path) {
            return filename
        }
        try FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        let temp = assetsDirectory.appendingPathComponent(".\(digest).\(UUID().uuidString.prefix(6)).tmp")
        try FileManager.default.copyItem(at: sourceURL, to: temp)
        do {
            try FileManager.default.moveItem(at: temp, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            if !FileManager.default.fileExists(atPath: destination.path) { throw error }
        }
        return filename
    }

    /// Copies a PDF into the shared `Assets/<sha256>.pdf` store. Repeated imports
    /// of identical bytes reuse the existing file with no second copy.
    @discardableResult
    public func importDeduplicatedPDF(from sourceURL: URL) throws -> String {
        try importDeduplicatedAsset(from: sourceURL, fileExtension: "pdf")
    }

    /// Hex SHA-256 for in-memory asset bytes (restored archives / imported images / backups).
    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// True when `name` already uses the shared `<64 hex chars>.<ext>` content-addressed format.
    public static func isContentAddressedAssetName(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        return stem.count == 64 && stem.allSatisfy { $0.isHexDigit }
    }

    /// True when `name` already uses the shared `<64 hex chars>.pdf` format.
    public static func isContentAddressedPDFName(_ name: String) -> Bool {
        name.lowercased().hasSuffix(".pdf") && isContentAddressedAssetName(name)
    }

    /// Writes in-memory asset bytes into shared `Assets/<sha256>.<ext>` if not already present,
    /// returning the content-addressed filename so callers store only the hash reference.
    @discardableResult
    public func importDeduplicatedAssetData(_ data: Data, fileExtension: String) -> String {
        do {
            return try importDeduplicatedAssetDataOrThrow(data, fileExtension: fileExtension)
        } catch {
            NSLog("[VeritasLibraryStore] Failed to persist asset (%@): %@", fileExtension, error.localizedDescription)
            return Self.deduplicatedAssetFilename(for: data, fileExtension: fileExtension)
        }
    }

    public static func deduplicatedAssetFilename(for data: Data, fileExtension: String) -> String {
        let rawExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let ext = rawExt.isEmpty ? "bin" : rawExt
        return "\(Self.sha256Hex(of: data)).\(ext)"
    }

    /// Throwing variant that guarantees bytes exist at `Assets/<sha256>.<ext>` before returning.
    public func importDeduplicatedAssetDataOrThrow(_ data: Data, fileExtension: String) throws -> String {
        let filename = Self.deduplicatedAssetFilename(for: data, fileExtension: fileExtension)
        let destination = globalAssetURL(for: filename)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        }
        return filename
    }

    /// Writes restored PDF bytes into the shared `Assets/<sha256>.pdf` store and
    /// returns the content-addressed filename so callers can rewrite references.
    @discardableResult
    public func importDeduplicatedPDFData(_ data: Data) -> String {
        importDeduplicatedAssetData(data, fileExtension: "pdf")
    }

    /// One-time, reference-safe consolidation of legacy per-note PDFs and imported media assets
    /// into shared `Assets/<sha256>.<ext>`. Updates matching `.veritas.json` references before
    /// pruning redundant legacy copies and returns exact notes updated + files/bytes freed.
    @discardableResult
    public func consolidateLegacyAssets() -> (notesUpdated: Int, filesConsolidated: Int, bytesFreed: Int64) {
        do { try flushPendingSavesOrThrow() } catch { return (0, 0, 0) }
        let fm = FileManager.default
        let noteFiles = (try? fm.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)) ?? []
        var changedNotes = 0

        for file in noteFiles where file.lastPathComponent.hasSuffix(".veritas.json") {
            let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
            guard let noteID = UUID(uuidString: rawID),
                  var doc = try? loadDocument(id: noteID) else { continue }

            let legacyDir = assetDirectory(for: noteID)
            guard fm.fileExists(atPath: legacyDir.path) else { continue }

            var remap: [String: String] = [:]
            var didChange = false

            func resolvedSharedName(for name: String) -> String {
                if let cached = remap[name] { return cached }
                if Self.isContentAddressedAssetName(name) {
                    remap[name] = name
                    return name
                }
                let legacyURL = legacyDir.appendingPathComponent(name)
                guard fm.fileExists(atPath: legacyURL.path) else {
                    remap[name] = name
                    return name
                }
                if let deduped = try? importDeduplicatedAsset(from: legacyURL) {
                    remap[name] = deduped
                    return deduped
                }
                remap[name] = name
                return name
            }

            for idx in doc.pages.indices {
                guard let name = doc.pages[idx].pdfAssetFilename, !name.isEmpty else { continue }
                let mapped = resolvedSharedName(for: name)
                if mapped != name {
                    doc.pages[idx].pdfAssetFilename = mapped
                    didChange = true
                }
            }
            for idx in doc.images.indices {
                let name = doc.images[idx].assetFilename
                guard !name.isEmpty else { continue }
                let mapped = resolvedSharedName(for: name)
                if mapped != name {
                    doc.images[idx].assetFilename = mapped
                    didChange = true
                }
            }
            for idx in doc.stickers.indices {
                guard let name = doc.stickers[idx].customAssetFilename, !name.isEmpty else { continue }
                let mapped = resolvedSharedName(for: name)
                if mapped != name {
                    doc.stickers[idx].customAssetFilename = mapped
                    didChange = true
                }
            }
            for idx in doc.mediaEmbeds.indices {
                if let name = doc.mediaEmbeds[idx].assetFilename, !name.isEmpty {
                    let mapped = resolvedSharedName(for: name)
                    if mapped != name {
                        doc.mediaEmbeds[idx].assetFilename = mapped
                        didChange = true
                    }
                }
                if let thumb = doc.mediaEmbeds[idx].thumbnailFilename, !thumb.isEmpty {
                    let mapped = resolvedSharedName(for: thumb)
                    if mapped != thumb {
                        doc.mediaEmbeds[idx].thumbnailFilename = mapped
                        didChange = true
                    }
                }
            }
            if let name = doc.textPageStyle?.coverFilename {
                let mapped = resolvedSharedName(for: name)
                if mapped != name {
                    doc.textPageStyle?.coverFilename = mapped
                    didChange = true
                }
            }
            if let name = doc.textPageStyle?.backdropFilename {
                let mapped = resolvedSharedName(for: name)
                if mapped != name {
                    doc.textPageStyle?.backdropFilename = mapped
                    didChange = true
                }
            }
            if var cover = doc.coverSpec, let coverName = cover.customImageFilename, !coverName.isEmpty {
                let mapped = resolvedSharedName(for: coverName)
                if mapped != coverName {
                    cover.customImageFilename = mapped
                    doc.coverSpec = cover
                    didChange = true
                }
            }

            if didChange {
                do { try saveDocument(doc) } catch { return (changedNotes, 0, 0) }
                changedNotes += 1
            }
        }

        let pruned = pruneUnreferencedLegacyAssets()
        return (changedNotes, pruned.fileCount, pruned.bytesFreed)
    }

    /// Backwards-compatible wrapper that consolidates legacy per-note assets and returns the updated note count.
    @discardableResult
    public func consolidateLegacyPDFAssets() -> Int {
        consolidateLegacyAssets().notesUpdated
    }

    /// Deletes legacy per-note files that no remaining `.veritas.json` note references.
    private func pruneUnreferencedLegacyAssets() -> (fileCount: Int, bytesFreed: Int64) {
        let fm = FileManager.default
        let scan = Self.scanReferencedAssetFilenames(inNotesDirectory: notesDirectory)
        guard scan.unreadableCount == 0 else { return (0, 0) }
        let referenced = scan.names
        var removedCount = 0
        var bytesFreed: Int64 = 0
        let entries = (try? fm.contentsOfDirectory(at: assetsDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDir, UUID(uuidString: entry.lastPathComponent) != nil else { continue }
            let files = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            for f in files where !referenced.contains(f.lastPathComponent) {
                let sz = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                if (try? fm.removeItem(at: f)) != nil {
                    removedCount += 1
                    bytesFreed += sz
                }
            }
            if let remaining = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil),
               remaining.isEmpty {
                try? fm.removeItem(at: entry)
            }
        }
        return (removedCount, bytesFreed)
    }

    /// Every asset filename referenced by any note currently in `Notes/`.
    public func referencedAssetFilenames() -> Set<String> {
        Self.referencedAssetFilenames(inNotesDirectory: notesDirectory)
    }

    /// Extracts every referenced asset filename across all `.veritas.json` files inside a given `Notes/` directory.
    public static func referencedAssetFilenames(inNotesDirectory directory: URL) -> Set<String> {
        scanReferencedAssetFilenames(inNotesDirectory: directory).names
    }

    private static func scanReferencedAssetFilenames(inNotesDirectory directory: URL) -> (names: Set<String>, unreadableCount: Int) {
        var names = Set<String>()
        var unreadableCount = 0
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return (names, 1)
        }
        for file in files where file.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                unreadableCount += 1
                continue
            }
            collectAssetNames(from: json, into: &names)
        }
        return (names, unreadableCount)
    }

    private static func collectAssetNames(from value: Any, into names: inout Set<String>) {
        if let dict = value as? [String: Any] {
            for (key, child) in dict {
                let lower = key.lowercased()
                if lower.hasSuffix("filename") || lower == "filename" {
                    if let str = child as? String, !str.isEmpty {
                        names.insert(str)
                        let last = (str as NSString).lastPathComponent
                        if !last.isEmpty { names.insert(last) }
                    }
                } else {
                    collectAssetNames(from: child, into: &names)
                }
            }
        } else if let array = value as? [Any] {
            for child in array { collectAssetNames(from: child, into: &names) }
        }
    }

    /// Computes live disk usage across `Notes/`, shared `Assets/`, legacy per-note folders, and optional `Subjects/` mirrors.
    public func computeStorageBreakdown(backupRootDirectory: URL? = nil) -> LibraryStorageBreakdown {
        let fm = FileManager.default
        func fileSize(_ url: URL) -> Int64 {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
            if let size = vals?.fileSize { return Int64(size) }
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }

        let noteEntries = (try? fm.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var noteCount = 0
        var notesBytes: Int64 = 0
        for file in noteEntries where file.lastPathComponent.hasSuffix(".veritas.json") {
            noteCount += 1
            notesBytes += fileSize(file)
        }

        let collectionFiles = (try? fm.contentsOfDirectory(
            at: rootDirectory.appendingPathComponent("Collections"), includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        ))?.filter { $0.lastPathComponent.hasSuffix(".collection.json") } ?? []

        let assetEntries = (try? fm.contentsOfDirectory(at: assetsDirectory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
        var sharedCount = 0
        var sharedBytes: Int64 = 0
        var legacyFolderCount = 0
        var legacyFileCount = 0
        var legacyBytes: Int64 = 0

        for entry in assetEntries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                if UUID(uuidString: entry.lastPathComponent) != nil {
                    legacyFolderCount += 1
                    let files = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.fileSizeKey])) ?? []
                    for f in files {
                        let subIsDir = (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                        guard !subIsDir else { continue }
                        legacyFileCount += 1
                        legacyBytes += fileSize(f)
                    }
                }
            } else if !entry.lastPathComponent.hasPrefix(".") {
                sharedCount += 1
                sharedBytes += fileSize(entry)
            }
        }

        var mirrorFiles = 0
        var mirrorBytes: Int64 = 0
        if let backupRootDirectory {
            let subjectsDir = backupRootDirectory.appendingPathComponent("Subjects", isDirectory: true)
            if fm.fileExists(atPath: subjectsDir.path),
               let enumerator = fm.enumerator(at: subjectsDir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) {
                for case let item as URL in enumerator {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    guard !isDir else { continue }
                    mirrorFiles += 1
                    mirrorBytes += fileSize(item)
                }
            }
        }

        return LibraryStorageBreakdown(
            noteCount: noteCount,
            notesBytes: notesBytes,
            collectionCount: collectionFiles.count,
            collectionBytes: collectionFiles.reduce(0) { $0 + fileSize($1) },
            sharedAssetCount: sharedCount,
            sharedAssetsBytes: sharedBytes,
            legacyFolderCount: legacyFolderCount,
            legacyFileCount: legacyFileCount,
            legacyPerNoteBytes: legacyBytes,
            subjectsMirrorFileCount: mirrorFiles,
            subjectsMirrorsBytes: mirrorBytes
        )
    }

    /// Removes unreferenced shared assets and legacy per-note asset folders/files.
    /// Returns the number of files removed and bytes reclaimed for the Settings report.
    @discardableResult
    public func cleanUpUnusedAssets(additionalReferencedNames: Set<String> = []) -> (fileCount: Int, bytesFreed: Int64) {
        // Persist debounced note edits first so freshly imported PDFs/images are
        // referenced on disk before we decide which assets are orphans.
        do { try flushPendingSavesOrThrow() } catch { return (0, 0) }
        let fm = FileManager.default
        let localScan = Self.scanReferencedAssetFilenames(inNotesDirectory: notesDirectory)
        guard localScan.unreadableCount == 0 else {
            // Abort asset garbage collection if any local note could not be read/parsed,
            // so referenced media from temporarily locked or corrupt notes is never deleted.
            return (0, 0)
        }
        var referenced = localScan.names
        referenced.formUnion(additionalReferencedNames)
        if let stickerFiles = try? fm.contentsOfDirectory(at: stickersDirectory, includingPropertiesForKeys: nil) {
            for sf in stickerFiles where !sf.lastPathComponent.hasPrefix(".") {
                referenced.insert(sf.lastPathComponent)
            }
        }
        var removedFiles = 0
        var bytes: Int64 = 0

        func size(of url: URL) -> Int64 {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }

        let rootEntries = (try? fm.contentsOfDirectory(at: assetsDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in rootEntries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                let name = entry.lastPathComponent
                if UUID(uuidString: name) != nil {
                    let legacyFiles = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
                    for file in legacyFiles where !referenced.contains(file.lastPathComponent) {
                        bytes += size(of: file)
                        if (try? fm.removeItem(at: file)) != nil { removedFiles += 1 }
                    }
                    // Drop the folder only when no cross-note reference kept a file alive.
                    if let remaining = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil),
                       remaining.isEmpty {
                        try? fm.removeItem(at: entry)
                    }
                }
            } else if !referenced.contains(entry.lastPathComponent) {
                bytes += size(of: entry)
                if (try? fm.removeItem(at: entry)) != nil { removedFiles += 1 }
            }
        }
        return (removedFiles, bytes)
    }

    private func detectBacklinkChangeLocked(for document: VeritasDocument) -> Set<UUID>? {
        let newLinks = document.effectiveOutgoingDeepLinkSources()
        let oldLinks: [VeritasDeepLinkSource]
        if let cached = cachedExcerptLinksByDocID[document.id] {
            oldLinks = cached
        } else if let data = try? Data(contentsOf: noteURL(for: document.id)),
                  let prevDoc = try? makeDecoder().decode(VeritasDocument.self, from: data) {
            oldLinks = prevDoc.effectiveOutgoingDeepLinkSources()
        } else {
            oldLinks = []
        }
        cachedExcerptLinksByDocID[document.id] = newLinks
        guard oldLinks != newLinks else { return nil }
        return Set(oldLinks.map(\.sourceNoteID)).union(newLinks.map(\.sourceNoteID))
    }

    // The marker is written only after all before-images have reached disk. Removing
    // it commits the batch. A killed process can repeat rollback on the next open.
    private struct PublicationEntry: Codable {
        let id: UUID?
        let previous: String?
        let replacement: String
        var sticker: String? = nil
        var inbox: Bool? = nil
    }

    private func publicationTarget(_ item: PublicationEntry) throws -> URL {
        if item.inbox == true {
            guard item.id == nil, item.sticker == nil else { throw CocoaError(.fileReadCorruptFile) }
            return inboxURL
        }
        guard let name = item.sticker else { return item.id.map { noteURL(for: $0) } ?? manifestURL }
        guard item.id == nil, item.previous == nil, !name.isEmpty, !name.hasPrefix("."),
              !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              try stickersDirectory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw CocoaError(.fileReadCorruptFile) }
        return stickersDirectory.appendingPathComponent(name)
    }

    public struct RestoreSnapshot: Sendable {
        public let manifest: LibraryManifest
        fileprivate let catalogHash: String
        fileprivate var notes: [UUID: String]

        public func matchesExportRevision(_ other: RestoreSnapshot) -> Bool {
            catalogHash == other.catalogHash && notes == other.notes
        }
    }

    private func noteRevision(_ id: UUID) throws -> String {
        let url = noteURL(for: id)
        return FileManager.default.fileExists(atPath: url.path) ? try Self.sha256Hex(ofFile: url) : "absent"
    }

    /// Capture before conflict selection. A completed save leaves no pending item to detect.
    public func restoreSnapshot(for ids: [UUID]) throws -> RestoreSnapshot {
        try flushPendingSavesOrThrow()
        if !FileManager.default.fileExists(atPath: manifestURL.path) { _ = loadManifestOrBootstrap() }
        return try ioQueue.sync {
            try requireReady()
            let bytes = try Data(contentsOf: manifestURL)
            var notes = [UUID: String]()
            for id in ids { notes[id] = try noteRevision(id) }
            return RestoreSnapshot(manifest: try verifiedCatalog(bytes),
                                   catalogHash: Self.sha256Hex(of: bytes), notes: notes)
        }
    }

    /// Library Tasks can target existing Docs and one explicitly requested new Doc.
    /// Never bootstrap a missing catalog,
    /// flush other editors or claim a pending save as the baseline for this operation.
    public func taskEditSnapshot(for ids: [UUID], creating: UUID? = nil, inboxID: UUID? = nil) throws -> RestoreSnapshot {
        try ioQueue.sync {
            try requireReady()
            guard !isRecordDraft, !ids.isEmpty, Set(ids).count == ids.count,
                  pendingManifest == nil, ids.allSatisfy({ pendingDocSaves[$0] == nil }) else {
                throw TextBlockError.stale
            }
            let bytes = try Data(contentsOf: manifestURL)
            let manifest = try verifiedCatalog(bytes)
            if let inboxID {
                guard ids.contains(inboxID), creating != inboxID,
                      manifest.taskInbox == nil || manifest.taskInbox?.owner.id == inboxID,
                      !manifest.summaries.contains(where: { $0.id == inboxID }),
                      try noteRevision(inboxID) == "absent" else { throw TextBlockError.stale }
            }
            if let creating {
                guard ids.count == 2, ids.last == creating else { throw TextBlockError.stale }
            }
            let owners = Dictionary(grouping: manifest.summaries, by: \.id)
            var revisions = [UUID: String]()
            for id in ids where id != inboxID {
                if id == creating {
                    guard owners[id] == nil, try noteRevision(id) == "absent" else { throw TextBlockError.stale }
                    revisions[id] = "absent"
                    continue
                }
                guard let cards = owners[id], cards.count == 1, let card = cards.first,
                      card.isTextDocument, card.deletedAt == nil else { throw TextBlockError.stale }
                revisions[id] = try Self.sha256Hex(ofFile: noteURL(for: id))
            }
            return RestoreSnapshot(manifest: manifest, catalogHash: Self.sha256Hex(of: bytes), notes: revisions)
        }
    }

    /// Closed Doc export only. Never flush, repair, update indexes or expose a
    /// different revision under an earlier title. Recheck the batch at handoff.
    public func readExportDocument(_ id: UUID, from snapshot: RestoreSnapshot) throws -> VeritasDocument {
        let bytes: Data = try ioQueue.sync {
            try requireReady()
            guard !isRecordDraft, pendingManifest == nil, pendingDocSaves[id] == nil,
                  let revision = snapshot.notes[id] else { throw TextBlockError.stale }
            let url = noteURL(for: id)
            let flags = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard flags.isSymbolicLink != true, flags.isRegularFile == true else { throw TextBlockError.stale }
            let data = try Data(contentsOf: url)
            guard Self.sha256Hex(of: data) == revision else { throw TextBlockError.stale }
            return data
        }
        let document = try makeDecoder().decode(VeritasDocument.self, from: bytes)
        guard document.id == id, document.layoutMode == .textDocument, document.deletedAt == nil,
              document.isPrivateDocBoard != true, document.isContentTemplate != true else { throw TextBlockError.stale }
        return document
    }

    public func observeRestoreTarget(_ id: UUID, in snapshot: inout RestoreSnapshot) throws {
        try ioQueue.sync {
            try requireReady()
            snapshot.notes[id] = try noteRevision(id)
        }
    }

    public func publishImportedCopy(_ document: VeritasDocument, catalog: LibraryManifest) throws -> LibraryManifest {
        let baseline = try restoreSnapshot(for: [document.id])
        guard baseline.notes[document.id] == "absent", !catalog.summaries.contains(where: { $0.id == document.id }),
              Set(baseline.manifest.summaries.map(\.id)).isSubset(of: Set(catalog.summaries.map(\.id))) else {
            throw CocoaError(.fileWriteFileExists)
        }
        var next = catalog
        next.summaries.insert(NoteCardSummary(from: document), at: 0)
        try publishRestoredNotes([document.id], manifest: next, expected: baseline) { _ in document }
        return next
    }

    private var publicationRoot: URL {
        rootDirectory.appendingPathComponent(".restore-before", isDirectory: true)
    }

    private func recoverNotePublication() throws {
        let fm = FileManager.default
        let marker = publicationRoot.appendingPathComponent("pending.json")
        guard fm.fileExists(atPath: marker.path) else { return }
        let entries = try JSONDecoder().decode([PublicationEntry].self, from: Data(contentsOf: marker))
        guard !entries.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        // Verify all before-images before touching a single destination.
        for item in entries {
            let url = try publicationTarget(item)
            let current = fm.fileExists(atPath: url.path) ? try Self.sha256Hex(ofFile: url) : nil
            if current == item.previous { continue }
            guard current == item.replacement else { throw CocoaError(.fileReadCorruptFile) }
            if let hash = item.previous {
                guard try Self.sha256Hex(ofFile: publicationRoot.appendingPathComponent(url.lastPathComponent)) == hash
                else { throw CocoaError(.fileReadCorruptFile) }
            }
        }
        for item in entries.reversed() {
            let target = try publicationTarget(item)
            let current = fm.fileExists(atPath: target.path) ? try Self.sha256Hex(ofFile: target) : nil
            if current == item.previous { continue }
            // Never overwrite later independent edits on a recovery retry.
            guard current == item.replacement else { throw CocoaError(.fileReadCorruptFile) }
            if let hash = item.previous {
                let bytes = try Data(contentsOf: publicationRoot.appendingPathComponent(target.lastPathComponent))
                guard Self.sha256Hex(of: bytes) == hash else { throw CocoaError(.fileReadCorruptFile) }
                try bytes.write(to: target, options: .atomic)
            } else {
                try fm.removeItem(at: target)
            }
        }
        try fm.removeItem(at: marker)
        try? fm.removeItem(at: publicationRoot)
    }

    /// Serializes note replacement with manifest publication. The loader reads only
    /// the caller's immutable staging files and must not call back into the store.
    public func publishRestoredNotes(_ ids: [UUID], manifest: LibraryManifest,
                                     expected: RestoreSnapshot? = nil, stickers: [String: Data] = [:],
                                     load: (UUID) throws -> VeritasDocument) throws {
        guard Set(ids).count == ids.count else { throw CocoaError(.fileReadCorruptFile) }
        let fm = FileManager.default
        try ioQueue.sync {
            try requireReady()
            do { try recoverNotePublication() } catch {
                blockForRecovery()
                throw error
            }
            if let expected {
                guard try Self.sha256Hex(ofFile: manifestURL) == expected.catalogHash else {
                    throw CocoaError(.fileWriteFileExists)
                }
                for id in ids {
                    guard try noteRevision(id) == expected.notes[id] else { throw CocoaError(.fileWriteFileExists) }
                }
            }
            guard pendingManifest == nil, ids.allSatisfy({ pendingDocSaves[$0] == nil }) else {
                throw CocoaError(.fileWriteFileExists)
            }
            let previousInbox = try readInboxCopy()
            let nextInbox = manifest.taskInbox
            if previousInbox != nil || nextInbox != nil {
                guard !isRecordDraft, let expected, expected.manifest.taskInbox == previousInbox,
                      let nextInbox, pendingDocSaves[nextInbox.owner.id] == nil,
                      try noteRevision(nextInbox.owner.id) == "absent" else { throw TaskInbox.Failure.conflictingOwner }
                try nextInbox.validate(ordinaryIDs: Set(manifest.summaries.map(\.id)).union(ids))
                if let previousInbox, !nextInbox.descends(from: previousInbox) {
                    guard try nextInbox.persisted() == previousInbox else { throw TaskInbox.Failure.conflictingOwner }
                }
            }
            let root = publicationRoot
            let marker = root.appendingPathComponent("pending.json")
            if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
            try fm.createDirectory(at: root, withIntermediateDirectories: false)
            defer { if !fm.fileExists(atPath: marker.path) { try? fm.removeItem(at: root) } }
            var entries = [PublicationEntry]()
            func stage(_ data: Data, id: UUID?, inbox: Bool = false) throws {
                let target = inbox ? inboxURL : (id.map { noteURL(for: $0) } ?? manifestURL)
                var hash: String?
                if fm.fileExists(atPath: target.path) {
                    let original = try Data(contentsOf: target)
                    hash = Self.sha256Hex(of: original)
                    let copy = root.appendingPathComponent(target.lastPathComponent)
                    try original.write(to: copy, options: .atomic)
                    guard try Self.sha256Hex(ofFile: copy) == hash else { throw CocoaError(.fileWriteUnknown) }
                }
                try data.write(to: root.appendingPathComponent("new-" + target.lastPathComponent), options: .atomic)
                entries.append(PublicationEntry(id: id, previous: hash, replacement: Self.sha256Hex(of: data), inbox: inbox ? true : nil))
            }
            for id in ids {
                let note = try load(id)
                guard note.id == id, note.isPrivateDocBoard != true else { throw CocoaError(.fileReadCorruptFile) }
                try DocsPrivateBoardRules.validateManifest(in: note)
                try stage(makeEncoder().encode(note), id: id)
            }
            if !stickers.isEmpty {
                try fm.createDirectory(at: stickersDirectory, withIntermediateDirectories: true)
                for (name, bytes) in stickers {
                    let item = PublicationEntry(id: nil, previous: nil, replacement: Self.sha256Hex(of: bytes), sticker: name)
                    let target = try publicationTarget(item)
                    if fm.fileExists(atPath: target.path) {
                        guard try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                              try Data(contentsOf: target) == bytes else { throw CocoaError(.fileWriteFileExists) }
                        continue
                    }
                    try bytes.write(to: root.appendingPathComponent("sticker-" + item.replacement), options: .atomic)
                    entries.append(item)
                }
            }
            if let nextInbox, nextInbox.revision != previousInbox?.revision {
                try stage(makeEncoder().encode(nextInbox), id: nil, inbox: true)
            }
            try stage(makeEncoder().encode(manifest), id: nil)
            try JSONEncoder().encode(entries).write(to: marker, options: .atomic)
            do {
                for item in entries {
                    let target = try publicationTarget(item)
                    let staged = item.sticker == nil ? "new-" + target.lastPathComponent : "sticker-" + item.replacement
                    let bytes = try Data(contentsOf: root.appendingPathComponent(staged))
                    guard Self.sha256Hex(of: bytes) == item.replacement else { throw CocoaError(.fileReadCorruptFile) }
                    try bytes.write(to: target, options: item.sticker == nil ? .atomic : .withoutOverwriting)
                    guard try Self.sha256Hex(ofFile: target) == item.replacement else { throw CocoaError(.fileWriteUnknown) }
                }
                // Discard derived state before clearing the durable recovery marker.
                if fm.fileExists(atPath: linksAndTagsIndexURL.path) { try fm.removeItem(at: linksAndTagsIndexURL) }
                try fm.removeItem(at: marker)
                setReservedOwner(nextInbox?.owner.id)
            } catch {
                do { try recoverNotePublication() } catch {
                    blockForRecovery()
                    throw error
                }
                throw error
            }
            pendingLinksTagsSave?.cancel()
            pendingLinksTagsSave = nil
            linksTagsLock.lock()
            cachedLinksAndTagsIndex = nil
            linksTagsLock.unlock()
            for id in ids { cachedExcerptLinksByDocID[id] = nil }
        }
        scheduleDeferredLinksAndTagsRebuild()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: Set(manifest.summaries.map(\.id)))
        }
    }

    public func saveDocument(_ document: VeritasDocument) throws {
        // R4: Private Doc-owned whiteboards may never be written as standalone Library notes.
        guard document.isPrivateDocBoard != true else {
            throw DocsPrivateBoardError.libraryWriteBlocked
        }
        var affectedBacklinks: Set<UUID>?
        try ioQueue.sync {
            try requireReady()
            guard !isReservedOwner(document.id) else { throw TaskInbox.Failure.visibleOwner }
            try makeEncoder().encode(document).write(to: noteURL(for: document.id), options: .atomic)
            pendingDocSaves.removeValue(forKey: document.id)?.workItem.cancel()
            affectedBacklinks = detectBacklinkChangeLocked(for: document)
        }
        upsertLinksAndTagsEntry(for: document, immediateDiskSave: true)
        if let affectedBacklinks, !affectedBacklinks.isEmpty {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: affectedBacklinks)
            }
        }
    }

    /// Encodes and persists large notes off the main thread so 3,500+ stroke editing never freezes the UI.
    public func scheduleSaveDocument(_ document: VeritasDocument, debounce: TimeInterval = 0.30) {
        // R4: Private Doc-owned whiteboards save strictly through their parent Doc manifest.
        guard document.isPrivateDocBoard != true, !requiresRestoreRecovery, !isReservedOwner(document.id) else { return }
        let docID = document.id
        let adaptiveDebounce = document.strokes.count > 1200 ? max(debounce, 1.25) : debounce
        upsertLinksAndTagsEntry(for: document, immediateDiskSave: false)
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingDocSaves[docID]?.workItem.cancel()
            self.pendingDocSaves.removeValue(forKey: docID)
            let affected = self.detectBacklinkChangeLocked(for: document)
            let token = UUID()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.pendingDocSaves[docID]?.token == token else { return }
                try? self.writePendingDocument(docID)
            }
            self.pendingDocSaves[docID] = PendingDocSave(document: document, workItem: item, token: token)
            if let affected, !affected.isEmpty {
                do { try self.writePendingDocument(docID) } catch { return }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: affected)
                }
            } else {
                self.ioQueue.asyncAfter(deadline: .now() + adaptiveDebounce, execute: item)
            }
        }
    }

    // Compatibility for lifecycle callers. Backup, restore and reads must propagate failures.
    public func flushPendingSaves(for noteID: UUID? = nil) {
        try? flushPendingSavesOrThrow(for: noteID)
    }

    public func flushPendingSavesOrThrow(for noteID: UUID? = nil) throws {
        if isExecutingOnIOQueue {
            try flushPendingSavesLocked(for: noteID)
        } else {
            try ioQueue.sync { try flushPendingSavesLocked(for: noteID) }
        }
    }

    private func writePendingDocument(_ id: UUID) throws {
        try requireReady()
        guard let pending = pendingDocSaves[id] else { return }
        guard !isReservedOwner(id) else { throw TaskInbox.Failure.visibleOwner }
        try makeEncoder().encode(pending.document).write(to: noteURL(for: id), options: .atomic)
        pendingDocSaves.removeValue(forKey: id)?.workItem.cancel()
    }

    private func writePendingManifest() throws {
        try requireReady()
        guard let manifest = pendingManifest else { return }
        try makeEncoder().encode(preservingInbox(manifest)).write(to: manifestURL, options: .atomic)
        clearPendingManifest()
    }

    private func flushPendingSavesLocked(for noteID: UUID?) throws {
        try requireReady()
        if let noteID { return try writePendingDocument(noteID) }
        var failure: Error?
        for id in Array(pendingDocSaves.keys) {
            do { try writePendingDocument(id) } catch { failure = error }
        }
        if let failure { throw failure }
        try writePendingManifest()

        pendingLinksTagsSave?.cancel()
        pendingLinksTagsSave = nil
        linksTagsLock.lock()
        let indexSnapshot = cachedLinksAndTagsIndex
        linksTagsLock.unlock()
        if let indexSnapshot, let data = try? makeEncoder().encode(indexSnapshot) {
            try? data.write(to: linksAndTagsIndexURL, options: .atomic)
        }
    }

    public func loadDocument(id: UUID) throws -> VeritasDocument {
        // Flush first: reopening a note or opening it in Split View right after an
        // edit must never read stale pre-edit JSON from disk.
        try flushPendingSavesOrThrow(for: id)
        let data = try Data(contentsOf: noteURL(for: id))
        var document = try makeDecoder().decode(VeritasDocument.self, from: data)
        guard document.id == id else {
            linksTagsLock.lock()
            cachedLinksAndTagsIndex?.entries.removeValue(forKey: id.uuidString)
            linksTagsLock.unlock()
            throw CocoaError(.fileReadCorruptFile)
        }
        // Self-heal ghost ink/shapes that older builds saved.
        document.sanitizeCanvasElements()
        let links = document.effectiveOutgoingDeepLinkSources()
        ioQueue.async { [weak self] in
            guard let self else { return }
            if self.cachedExcerptLinksByDocID[document.id] == nil {
                self.cachedExcerptLinksByDocID[document.id] = links
            }
        }
        return document
    }

    // MARK: - Cross-Note Backlinks & Page-Level Tags

    public struct VeritasBacklinkReference: Identifiable, Hashable, Sendable {
        public let id: UUID
        public let citingNoteID: UUID
        public let citingNoteTitle: String
        public let citingPageIndex: Int
        public let citingRect: RectD
        public let sourcePageIndex: Int
        public let sourceNormalizedRect: RectD
        public let previewText: String

        public init(
            id: UUID = UUID(),
            citingNoteID: UUID,
            citingNoteTitle: String,
            citingPageIndex: Int,
            citingRect: RectD,
            sourcePageIndex: Int,
            sourceNormalizedRect: RectD,
            previewText: String
        ) {
            self.id = id
            self.citingNoteID = citingNoteID
            self.citingNoteTitle = citingNoteTitle
            self.citingPageIndex = citingPageIndex
            self.citingRect = citingRect
            self.sourcePageIndex = sourcePageIndex
            self.sourceNormalizedRect = sourceNormalizedRect
            self.previewText = previewText
        }
    }

    public struct VeritasTaggedPageRef: Identifiable, Hashable, Sendable {
        public var id: String { "\(noteID.uuidString)|\(pageID.uuidString)|\(mediaID?.uuidString ?? "page")" }
        public let noteID: UUID
        public let noteTitle: String
        public let subjectID: UUID?
        public let pageID: UUID
        public let pageIndex: Int
        public let pageWidth: Double
        public let pageHeight: Double
        public let tags: [String]
        public let modifiedAt: Date
        public let hasPDF: Bool
        public let mediaID: UUID?
        public let mediaKind: String?
        public let mediaTitle: String?
        public let mediaRect: RectD?

        public init(
            noteID: UUID,
            noteTitle: String,
            subjectID: UUID?,
            pageID: UUID,
            pageIndex: Int,
            pageWidth: Double,
            pageHeight: Double,
            tags: [String],
            modifiedAt: Date,
            hasPDF: Bool,
            mediaID: UUID? = nil,
            mediaKind: String? = nil,
            mediaTitle: String? = nil,
            mediaRect: RectD? = nil
        ) {
            self.noteID = noteID
            self.noteTitle = noteTitle
            self.subjectID = subjectID
            self.pageID = pageID
            self.pageIndex = pageIndex
            self.pageWidth = pageWidth
            self.pageHeight = pageHeight
            self.tags = tags
            self.modifiedAt = modifiedAt
            self.hasPDF = hasPDF
            self.mediaID = mediaID
            self.mediaKind = mediaKind
            self.mediaTitle = mediaTitle
            self.mediaRect = mediaRect
        }
    }

    /// Normalizes a page tag into canonical `#lowercase` format (nil if empty).
    public static func normalizePageTag(_ raw: String) -> String? {
        let stripped = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .lowercased()
        guard !stripped.isEmpty else { return nil }
        return "#\(stripped)"
    }

    // MARK: - Incremental Persistent Index for Backlinks & Page-Level Tags

    private static func buildLinksAndTagsEntry(from doc: VeritasDocument) -> IndexedNoteLinksAndTagsEntry {
        var outgoing: [IndexedOutgoingLink] = []
        for img in doc.images {
            guard let link = img.deepLinkSource else { continue }
            let preview = (link.excerptPreviewText?.isEmpty == false)
                ? link.excerptPreviewText!
                : "Visual Excerpt"
            outgoing.append(IndexedOutgoingLink(
                id: img.id,
                citingPageIndex: img.pageIndex,
                citingRect: img.rect,
                sourceNoteID: link.sourceNoteID,
                sourcePageIndex: max(0, link.sourcePageIndex),
                sourceNormalizedRect: link.normalizedRect,
                previewText: preview
            ))
        }
        for box in doc.textBoxes {
            guard let link = box.deepLinkSource else { continue }
            let trimmed = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = trimmed.isEmpty
                ? (link.excerptPreviewText ?? "Text Excerpt")
                : String(trimmed.prefix(80))
            outgoing.append(IndexedOutgoingLink(
                id: box.id,
                citingPageIndex: box.pageIndex,
                citingRect: box.rect,
                sourceNoteID: link.sourceNoteID,
                sourcePageIndex: max(0, link.sourcePageIndex),
                sourceNormalizedRect: link.normalizedRect,
                previewText: preview
            ))
        }

        func pageInfo(for idx: Int) -> VeritasPage? {
            if doc.pages.indices.contains(idx) { return doc.pages[idx] }
            return doc.pages.first
        }

        var tagged: [IndexedTaggedItem] = []
        for page in doc.pages where !page.tags.isEmpty {
            let normalized = page.tags.compactMap { Self.normalizePageTag($0) }
            guard !normalized.isEmpty else { continue }
            tagged.append(IndexedTaggedItem(
                pageID: page.id,
                pageIndex: page.index,
                pageWidth: page.width,
                pageHeight: page.height,
                tags: Array(Set(normalized)).sorted(),
                hasPDF: page.pdfAssetFilename != nil,
                mediaID: nil,
                mediaKind: nil,
                mediaTitle: nil,
                mediaRect: nil
            ))
        }
        for img in doc.images where !img.tags.isEmpty {
            let normalized = img.tags.compactMap { Self.normalizePageTag($0) }
            guard !normalized.isEmpty, let pg = pageInfo(for: img.pageIndex) else { continue }
            tagged.append(IndexedTaggedItem(
                pageID: pg.id,
                pageIndex: max(0, min(img.pageIndex, max(0, doc.pages.count - 1))),
                pageWidth: pg.width,
                pageHeight: pg.height,
                tags: Array(Set(normalized)).sorted(),
                hasPDF: pg.pdfAssetFilename != nil,
                mediaID: img.id,
                mediaKind: "image",
                mediaTitle: "Image",
                mediaRect: img.rect
            ))
        }
        for st in doc.stickers where !st.tags.isEmpty {
            let normalized = st.tags.compactMap { Self.normalizePageTag($0) }
            guard !normalized.isEmpty, let pg = pageInfo(for: st.pageIndex) else { continue }
            tagged.append(IndexedTaggedItem(
                pageID: pg.id,
                pageIndex: max(0, min(st.pageIndex, max(0, doc.pages.count - 1))),
                pageWidth: pg.width,
                pageHeight: pg.height,
                tags: Array(Set(normalized)).sorted(),
                hasPDF: pg.pdfAssetFilename != nil,
                mediaID: st.id,
                mediaKind: "sticker",
                mediaTitle: st.stickerKind.replacingOccurrences(of: "_", with: " ").capitalized,
                mediaRect: st.rect
            ))
        }
        for emb in doc.mediaEmbeds where !emb.tags.isEmpty {
            let normalized = emb.tags.compactMap { Self.normalizePageTag($0) }
            guard !normalized.isEmpty, let pg = pageInfo(for: emb.pageIndex) else { continue }
            tagged.append(IndexedTaggedItem(
                pageID: pg.id,
                pageIndex: max(0, min(emb.pageIndex, max(0, doc.pages.count - 1))),
                pageWidth: pg.width,
                pageHeight: pg.height,
                tags: Array(Set(normalized)).sorted(),
                hasPDF: pg.pdfAssetFilename != nil,
                mediaID: emb.id,
                mediaKind: "media",
                mediaTitle: emb.title,
                mediaRect: emb.rect
            ))
        }

        return IndexedNoteLinksAndTagsEntry(
            noteID: doc.id,
            noteTitle: doc.title,
            subjectID: doc.subjectId,
            modifiedAt: doc.modifiedAt,
            isDeleted: doc.deletedAt != nil,
            outgoingLinks: outgoing,
            taggedItems: tagged
        )
    }

    // Run on ioQueue. Entry count alone cannot identify the owner of a file.
    // Reuse only entries whose key, decoded owner and source generation all match.
    private func refreshedLinksAndTagsIndex() -> LinksAndTagsDiskIndex? {
        guard !requiresRestoreRecovery,
              let files = try? FileManager.default.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)
        else { return nil }
        let previous: LinksAndTagsDiskIndex? = {
            guard let data = try? Data(contentsOf: linksAndTagsIndexURL),
                  let decoded = try? makeDecoder().decode(LinksAndTagsDiskIndex.self, from: data),
                  decoded.schemaVersion == Self.linksAndTagsIndexSchemaVersion else { return nil }
            return decoded
        }()
        var result = LinksAndTagsDiskIndex()
        for file in files {
            guard let id = Self.noteID(fromNoteFilename: file.lastPathComponent), !isReservedOwner(id) else { continue }
            let key = id.uuidString
            let url = noteURL(for: id)
            if pendingDocSaves[id] == nil, let cached = previous?.entries[key], cached.noteID == id,
               let stamp = cached.sourceStamp, stamp == NoteFileStamp(url) {
                result.entries[key] = cached
                continue
            }
            guard let doc = try? loadDocument(id: id) else { continue }
            var entry = Self.buildLinksAndTagsEntry(from: doc)
            entry.sourceStamp = NoteFileStamp(url)
            result.entries[key] = entry
        }
        return result
    }

    private func writeLinksAndTagsIndexToDisk(_ index: LinksAndTagsDiskIndex) {
        if let data = try? makeEncoder().encode(index) {
            try? data.write(to: linksAndTagsIndexURL, options: .atomic)
        }
    }

    private func scheduleLinksAndTagsIndexDiskPersist(immediate: Bool) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingLinksTagsSave?.cancel()
            if immediate {
                self.pendingLinksTagsSave = nil
                self.linksTagsLock.lock()
                let snapshot = self.cachedLinksAndTagsIndex
                self.linksTagsLock.unlock()
                if let snapshot {
                    self.writeLinksAndTagsIndexToDisk(snapshot)
                }
                return
            }
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.linksTagsLock.lock()
                let snapshot = self.cachedLinksAndTagsIndex
                self.linksTagsLock.unlock()
                if let snapshot {
                    self.writeLinksAndTagsIndexToDisk(snapshot)
                }
                self.pendingLinksTagsSave = nil
            }
            self.pendingLinksTagsSave = item
            self.ioQueue.asyncAfter(deadline: .now() + 0.5, execute: item)
        }
    }

    private func ensureLinksAndTagsIndexLoaded() -> LinksAndTagsDiskIndex {
        linksTagsLock.lock()
        let current = cachedLinksAndTagsIndex
        linksTagsLock.unlock()
        if let current { return current }
        if Thread.isMainThread && !isExecutingOnIOQueue {
            scheduleDeferredLinksAndTagsRebuild()
            return LinksAndTagsDiskIndex()
        }
        if !isExecutingOnIOQueue {
            return ioQueue.sync { ensureLinksAndTagsIndexLoaded() }
        }
        guard let rebuilt = refreshedLinksAndTagsIndex() else { return LinksAndTagsDiskIndex() }
        linksTagsLock.lock()
        cachedLinksAndTagsIndex = rebuilt
        linksTagsLock.unlock()
        writeLinksAndTagsIndexToDisk(rebuilt)
        return rebuilt
    }

    private func scheduleDeferredLinksAndTagsRebuild() {
        linksTagsLock.lock()
        if deferredLinksAndTagsRebuildScheduled {
            linksTagsLock.unlock()
            return
        }
        deferredLinksAndTagsRebuildScheduled = true
        linksTagsLock.unlock()
        ioQueue.async { [weak self] in
            guard let self else { return }
            _ = self.ensureLinksAndTagsIndexLoaded()
            self.linksTagsLock.lock()
            self.deferredLinksAndTagsRebuildScheduled = false
            let ready = self.cachedLinksAndTagsIndex != nil
            self.linksTagsLock.unlock()
            guard ready else { return }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: nil)
                NotificationCenter.default.post(name: Notification.Name("VeritasPageTagsDidChange"), object: nil)
            }
        }
    }

    private func scheduleLinksAndTagsWarmup() {
        // Revalidate cold and warm results through the same path. Never publish
        // the old snapshot just because the library has the same number of notes.
        linksTagsLock.lock()
        cachedLinksAndTagsIndex = nil
        linksTagsLock.unlock()
        scheduleDeferredLinksAndTagsRebuild()
    }

    private func upsertLinksAndTagsEntry(for document: VeritasDocument, immediateDiskSave: Bool) {
        let entry = Self.buildLinksAndTagsEntry(from: document)
        linksTagsLock.lock()
        let hadIndex = (cachedLinksAndTagsIndex != nil)
        if hadIndex {
            cachedLinksAndTagsIndex?.entries[document.id.uuidString] = entry
        }
        linksTagsLock.unlock()

        if hadIndex {
            scheduleLinksAndTagsIndexDiskPersist(immediate: immediateDiskSave)
        } else {
            ioQueue.async { [weak self] in
                guard let self else { return }
                _ = self.ensureLinksAndTagsIndexLoaded()
                self.linksTagsLock.lock()
                self.cachedLinksAndTagsIndex?.entries[document.id.uuidString] = entry
                let snapshot = self.cachedLinksAndTagsIndex
                self.linksTagsLock.unlock()
                if let snapshot {
                    self.writeLinksAndTagsIndexToDisk(snapshot)
                }
            }
        }
    }

    private func removeLinksAndTagsEntry(for noteID: UUID) {
        linksTagsLock.lock()
        let hadIndex = (cachedLinksAndTagsIndex != nil)
        if hadIndex {
            cachedLinksAndTagsIndex?.entries.removeValue(forKey: noteID.uuidString)
        }
        linksTagsLock.unlock()

        if hadIndex {
            scheduleLinksAndTagsIndexDiskPersist(immediate: true)
        } else {
            ioQueue.async { [weak self] in
                guard let self else { return }
                _ = self.ensureLinksAndTagsIndexLoaded()
                self.linksTagsLock.lock()
                self.cachedLinksAndTagsIndex?.entries.removeValue(forKey: noteID.uuidString)
                let snapshot = self.cachedLinksAndTagsIndex
                self.linksTagsLock.unlock()
                if let snapshot {
                    self.writeLinksAndTagsIndexToDisk(snapshot)
                }
            }
        }
    }

    private func syncLinksAndTagsDeletionFlags(from summaries: [NoteCardSummary]) {
        let latest = NoteCardSummary.latestByID(summaries)

        linksTagsLock.lock()
        if var index = cachedLinksAndTagsIndex {
            var didMutate = false
            var affectedNoteIDs = Set<UUID>()
            for (id, summary) in latest {
                let key = id.uuidString
                let isDeleted = summary.deletedAt != nil
                if var entry = index.entries[key], entry.isDeleted != isDeleted {
                    entry.isDeleted = isDeleted
                    index.entries[key] = entry
                    affectedNoteIDs.formUnion(entry.outgoingLinks.map(\.sourceNoteID))
                    didMutate = true
                }
            }
            if didMutate {
                cachedLinksAndTagsIndex = index
            }
            linksTagsLock.unlock()

            if didMutate {
                scheduleLinksAndTagsIndexDiskPersist(immediate: false)
                if !affectedNoteIDs.isEmpty {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: affectedNoteIDs)
                    }
                }
            }
            return
        }
        linksTagsLock.unlock()

        // Cold cache (e.g. first launch): load/flip/persist off the main thread, then notify.
        ioQueue.async { [weak self] in
            guard let self else { return }
            let loaded = self.ensureLinksAndTagsIndexLoaded()
            self.linksTagsLock.lock()
            var index = self.cachedLinksAndTagsIndex ?? loaded
            var didMutate = false
            var affectedNoteIDs = Set<UUID>()
            for (id, summary) in latest {
                let key = id.uuidString
                let isDeleted = summary.deletedAt != nil
                if var entry = index.entries[key], entry.isDeleted != isDeleted {
                    entry.isDeleted = isDeleted
                    index.entries[key] = entry
                    affectedNoteIDs.formUnion(entry.outgoingLinks.map(\.sourceNoteID))
                    didMutate = true
                }
            }
            if didMutate {
                self.cachedLinksAndTagsIndex = index
            }
            self.linksTagsLock.unlock()
            guard didMutate else { return }
            self.writeLinksAndTagsIndexToDisk(index)
            let affectedObject: Set<UUID>? = affectedNoteIDs.isEmpty ? nil : affectedNoteIDs
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: affectedObject)
            }
        }
    }

    /// Reads active backlinks referencing `targetNoteID` from the O(1)/in-memory links & tags index.
    public func loadBacklinks(forNoteID targetNoteID: UUID) -> [Int: [VeritasBacklinkReference]] {
        let index = ensureLinksAndTagsIndexLoaded()
        var result: [Int: [VeritasBacklinkReference]] = [:]
        for entry in index.entries.values where !entry.isDeleted {
            for link in entry.outgoingLinks where link.sourceNoteID == targetNoteID {
                let ref = VeritasBacklinkReference(
                    id: link.id,
                    citingNoteID: entry.noteID,
                    citingNoteTitle: entry.noteTitle,
                    citingPageIndex: link.citingPageIndex,
                    citingRect: link.citingRect,
                    sourcePageIndex: link.sourcePageIndex,
                    sourceNormalizedRect: link.sourceNormalizedRect,
                    previewText: link.previewText
                )
                result[link.sourcePageIndex, default: []].append(ref)
            }
        }
        return result
    }

    /// Aggregates every tagged page & media item across all non-deleted notebooks from the cached index.
    public func loadAllTaggedPages() -> [VeritasTaggedPageRef] {
        let index = ensureLinksAndTagsIndexLoaded()
        var refs: [VeritasTaggedPageRef] = []
        for entry in index.entries.values where !entry.isDeleted {
            for item in entry.taggedItems {
                refs.append(VeritasTaggedPageRef(
                    noteID: entry.noteID,
                    noteTitle: entry.noteTitle,
                    subjectID: entry.subjectID,
                    pageID: item.pageID,
                    pageIndex: item.pageIndex,
                    pageWidth: item.pageWidth,
                    pageHeight: item.pageHeight,
                    tags: item.tags,
                    modifiedAt: entry.modifiedAt,
                    hasPDF: item.hasPDF,
                    mediaID: item.mediaID,
                    mediaKind: item.mediaKind,
                    mediaTitle: item.mediaTitle,
                    mediaRect: item.mediaRect
                ))
            }
        }
        return refs.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    // MARK: - Global Tag Management

    /// Normalizes and de-duplicates a raw tag list (order preserving).
    private static func normalizedUniqueTags(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for tag in raw {
            guard let norm = normalizePageTag(tag) else { continue }
            if seen.insert(norm).inserted { out.append(norm) }
        }
        return out
    }

    /// Loads every note on disk and applies `transform` to its in-memory tags, persisting only the
    /// documents that actually changed. Returns the number of affected notes.
    @discardableResult
    private func mutateTagsAcrossLibrary(_ transform: (inout VeritasDocument) -> Bool) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)) ?? []
        var affected = 0
        for file in files where file.lastPathComponent.hasSuffix(".veritas.json") {
            let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
            guard let id = UUID(uuidString: rawID), var doc = try? loadDocument(id: id) else { continue }
            if transform(&doc) {
                doc.modifiedAt = Date()
                do { try saveDocument(doc) } catch { continue }
                affected += 1
            }
        }
        if affected > 0 {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Notification.Name("VeritasPageTagsDidChange"), object: nil)
            }
        }
        return affected
    }

    /// Renames a tag everywhere (used for both Rename and Merge). When `newTag` already exists on an
    /// item this combines the two tags into one canonical `#tag`. Returns the number of notes changed.
    @discardableResult
    public func renameLibraryTag(from oldTag: String, to newTag: String) -> Int {
        guard let oldNorm = Self.normalizePageTag(oldTag),
              let newNorm = Self.normalizePageTag(newTag),
              oldNorm != newNorm else { return 0 }
        return mutateTagsAcrossLibrary { doc in
            var changed = false
            func rewrite(_ tags: inout [String]) {
                guard tags.contains(where: { Self.normalizePageTag($0) == oldNorm }) else { return }
                let replaced = tags.map { tag -> String in
                    Self.normalizePageTag(tag) == oldNorm ? newNorm : tag
                }
                let deduped = Self.normalizedUniqueTags(replaced)
                if deduped != tags {
                    tags = deduped
                    changed = true
                }
            }
            for i in doc.pages.indices { rewrite(&doc.pages[i].tags) }
            for i in doc.images.indices { rewrite(&doc.images[i].tags) }
            for i in doc.stickers.indices { rewrite(&doc.stickers[i].tags) }
            for i in doc.mediaEmbeds.indices { rewrite(&doc.mediaEmbeds[i].tags) }
            return changed
        }
    }

    /// Removes every occurrence of the supplied tags across the whole library.
    @discardableResult
    public func deleteLibraryTags(_ tags: [String]) -> Int {
        let targets = Set(tags.compactMap { Self.normalizePageTag($0) })
        guard !targets.isEmpty else { return 0 }
        return mutateTagsAcrossLibrary { doc in
            var changed = false
            func strip(_ list: inout [String]) {
                let filtered = list.filter { tag in
                    guard let norm = Self.normalizePageTag(tag) else { return false }
                    return !targets.contains(norm)
                }
                if filtered.count != list.count {
                    list = filtered
                    changed = true
                }
            }
            for i in doc.pages.indices { strip(&doc.pages[i].tags) }
            for i in doc.images.indices { strip(&doc.images[i].tags) }
            for i in doc.stickers.indices { strip(&doc.stickers[i].tags) }
            for i in doc.mediaEmbeds.indices { strip(&doc.mediaEmbeds[i].tags) }
            return changed
        }
    }

    public func deleteDocumentPermanently(id: UUID) throws {
        try requireReady()
        try deleteDocumentFilesAndLinks(id: id)
        // Assets may be shared across notes (cross-note paste, deduplicated PDFs),
        // so prune by reference instead of deleting this note's folder wholesale.
        _ = cleanUpUnusedAssets()
    }

    /// Permanently deletes a batch of notes, running the full-library orphan-asset sweep
    /// only once at the end instead of once per deleted note. Safe to call off the main thread.
    @discardableResult
    public func deleteDocumentsPermanently(
        ids: [UUID],
        shouldCancel: (@Sendable () -> Bool)? = nil,
        onProgress: (@Sendable (_ completed: Int, _ total: Int, _ isCleaningAssets: Bool) -> Void)? = nil
    ) -> [UUID] {
        guard !requiresRestoreRecovery, !ids.isEmpty else { return [] }
        let total = ids.count + 1
        var deletedIDs: [UUID] = []
        for (idx, id) in ids.enumerated() {
            if shouldCancel?() == true { break }
            do {
                try deleteDocumentFilesAndLinks(id: id)
                deletedIDs.append(id)
            } catch {
                // Report only successful removals to the caller.
            }
            onProgress?(idx + 1, total, false)
        }
        if shouldCancel?() != true {
            onProgress?(ids.count, total, true)
            _ = cleanUpUnusedAssets()
            onProgress?(total, total, false)
        }
        return deletedIDs
    }

    private func deletionReceipt(_ id: UUID) -> URL {
        rootDirectory.appendingPathComponent("DeletedNoteRevisions").appendingPathComponent(id.uuidString)
    }

    public func explicitlyDeleted(_ id: UUID, revision: String) -> Bool {
        guard !requiresRestoreRecovery, !FileManager.default.fileExists(atPath: noteURL(for: id).path),
              let bytes = try? Data(contentsOf: deletionReceipt(id)) else { return false }
        return bytes == Data(revision.utf8)
    }

    private func deleteDocumentFilesAndLinks(id: UUID) throws {
        let affected: Set<UUID>? = try ioQueue.sync {
            try requireReady()
            guard !isReservedOwner(id) else { throw TaskInbox.Failure.visibleOwner }
            let url = noteURL(for: id)
            let data: Data?
            do { data = try Data(contentsOf: url) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                data = nil
            }
            var links = cachedExcerptLinksByDocID[id] ?? []
            if let data {
                let note = try makeDecoder().decode(VeritasDocument.self, from: data)
                guard note.id == id else { throw CocoaError(.fileReadCorruptFile) }
                if links.isEmpty { links = note.effectiveOutgoingDeepLinkSources() }
                try FileManager.default.removeItem(at: url)
                let receipt = deletionReceipt(id)
                do {
                    try FileManager.default.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(Self.sha256Hex(of: data).utf8).write(to: receipt, options: .atomic)
                } catch {
                    // Without proof, a future backup conservatively retains the remote file.
                    try? FileManager.default.removeItem(at: receipt)
                }
            }
            pendingDocSaves.removeValue(forKey: id)?.workItem.cancel()
            cachedExcerptLinksByDocID.removeValue(forKey: id)
            return links.isEmpty ? nil : Set(links.map(\.sourceNoteID))
        }
        removeThumbnails(for: id)
        removeLinksAndTagsEntry(for: id)
        if let affected, !affected.isEmpty {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: affected)
            }
        }
    }

    private static func sampleStarterStrokes() -> [InkStroke] {
        // Minimal crisp vector underline wave so first-launch preview looks alive
        let segs = [
            CubicInkSegment(
                p0: Vec2(160, 260),
                cp1: Vec2(210, 225),
                cp2: Vec2(260, 295),
                p1: Vec2(310, 260),
                width0: 3.1875,
                width1: 3.1875
            ),
            CubicInkSegment(
                p0: Vec2(310, 260),
                cp1: Vec2(360, 225),
                cp2: Vec2(410, 295),
                p1: Vec2(460, 260),
                width0: 3.1875,
                width1: 2.2
            )
        ]
        return [
            InkStroke(
                tool: .fountain,
                color: .veritasBlue,
                baseWidth: 3.1875,
                segments: segs
            )
        ]
    }
}

public extension Notification.Name {
    static let veritasBacklinksDidChange = Notification.Name("veritasBacklinksDidChange")
}
