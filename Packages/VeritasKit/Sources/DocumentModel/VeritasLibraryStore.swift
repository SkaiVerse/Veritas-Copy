import Foundation
import CryptoKit

/// Local-first offline document and library store backed by Application Support files.
public final class VeritasLibraryStore: @unchecked Sendable {
    public struct LibraryManifest: Codable, Sendable {
        public var dividers: [LibraryDivider]
        public var subjects: [LibrarySubject]
        public var summaries: [NoteCardSummary]
        public var settings: VeritasSettings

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
    public let notesDirectory: URL
    public let assetsDirectory: URL
    public let thumbnailsDirectory: URL
    private let manifestURL: URL
    private let linksAndTagsIndexURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let ioQueue = DispatchQueue(label: "com.veritas.library.io", qos: .utility)
    private var pendingDocSaves: [UUID: DispatchWorkItem] = [:]
    private var pendingManifestSave: DispatchWorkItem?
    private var pendingLinksTagsSave: DispatchWorkItem?
    private var cachedExcerptLinksByDocID: [UUID: [VeritasDeepLinkSource]] = [:]
    private let linksTagsLock = NSLock()
    private var cachedLinksAndTagsIndex: LinksAndTagsDiskIndex?

    private static let linksAndTagsIndexSchemaVersion = 1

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

    public init(rootDirectory: URL? = nil) {
        let base: URL
        if let rootDirectory {
            base = rootDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            base = appSupport.appendingPathComponent("VeritasLibrary", isDirectory: true)
        }
        self.rootDirectory = base
        self.notesDirectory = base.appendingPathComponent("Notes", isDirectory: true)
        self.assetsDirectory = base.appendingPathComponent("Assets", isDirectory: true)
        // Thumbnails are disposable derived data: keep them in Caches/Thumbnails
        // so app launches paint instantly without re-parsing or re-rendering notes.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.thumbnailsDirectory = caches.appendingPathComponent("Thumbnails", isDirectory: true)
        self.manifestURL = base.appendingPathComponent("manifest.json")
        self.linksAndTagsIndexURL = base.appendingPathComponent("links_and_tags_index.json")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        try? FileManager.default.createDirectory(at: notesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    public func loadManifestOrBootstrap() -> LibraryManifest {
        if let data = try? Data(contentsOf: manifestURL),
           var loaded = try? decoder.decode(LibraryManifest.self, from: data) {
            var didMutate = false
            // Guarantee a default "Welcome" folder exists and all active notes belong inside a folder
            if loaded.subjects.isEmpty {
                loaded.subjects.append(LibrarySubject(name: "Welcome", colorHex: "#D33157", sortOrder: 0))
                didMutate = true
            }
            if let fallbackSubjectID = loaded.subjects.first(where: { $0.name == "Welcome" })?.id ?? loaded.subjects.first?.id {
                for i in loaded.summaries.indices where loaded.summaries[i].subjectId == nil && loaded.summaries[i].deletedAt == nil {
                    loaded.summaries[i].subjectId = fallbackSubjectID
                    didMutate = true
                }
            }
            // Purge items deleted over 30 days ago
            let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
            let expiredIds = Set(loaded.summaries.compactMap { s in
                (s.deletedAt != nil && s.deletedAt! < cutoff) ? s.id : nil
            })
            if !expiredIds.isEmpty {
                for id in expiredIds {
                    try? FileManager.default.removeItem(at: noteURL(for: id))
                    removeThumbnails(for: id)
                }
                loaded.summaries.removeAll { expiredIds.contains($0.id) }
                _ = cleanUpUnusedAssets()
                didMutate = true
            }
            if didMutate {
                try? saveManifest(loaded)
            }
            scheduleLinksAndTagsWarmup(expectedSummaryCount: loaded.summaries.count)
            return loaded
        }

        // Bootstrap starter workspace for first launch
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
        scheduleLinksAndTagsWarmup(expectedSummaryCount: manifest.summaries.count)
        return manifest
    }

    public func saveManifest(_ manifest: LibraryManifest) throws {
        syncLinksAndTagsDeletionFlags(from: manifest.summaries)
        try ioQueue.sync {
            pendingManifestSave?.cancel()
            pendingManifestSave = nil
            let data = try encoder.encode(manifest)
            try data.write(to: manifestURL, options: .atomic)
        }
    }

    public func scheduleSaveManifest(_ manifest: LibraryManifest, debounce: TimeInterval = 0.45) {
        syncLinksAndTagsDeletionFlags(from: manifest.summaries)
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingManifestSave?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if let data = try? self.encoder.encode(manifest) {
                    try? data.write(to: self.manifestURL, options: .atomic)
                }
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
        public let sharedAssetCount: Int
        public let sharedAssetsBytes: Int64
        public let legacyFolderCount: Int
        public let legacyFileCount: Int
        public let legacyPerNoteBytes: Int64
        public let subjectsMirrorFileCount: Int
        public let subjectsMirrorsBytes: Int64

        public var totalLocalBytes: Int64 {
            notesBytes + sharedAssetsBytes + legacyPerNoteBytes
        }

        public init(
            noteCount: Int = 0,
            notesBytes: Int64 = 0,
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
        let rawExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let ext = rawExt.isEmpty ? "bin" : rawExt
        let digest = Self.sha256Hex(of: data)
        let filename = "\(digest).\(ext)"
        let destination = globalAssetURL(for: filename)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
            try? data.write(to: destination, options: .atomic)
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
            if var cover = doc.coverSpec, let coverName = cover.customImageFilename, !coverName.isEmpty {
                let mapped = resolvedSharedName(for: coverName)
                if mapped != coverName {
                    cover.customImageFilename = mapped
                    doc.coverSpec = cover
                    didChange = true
                }
            }

            if didChange {
                try? saveDocument(doc)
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
        let referenced = referencedAssetFilenames()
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
        var names = Set<String>()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            collectAssetNames(from: json, into: &names)
        }
        return names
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
        let fm = FileManager.default
        var referenced = referencedAssetFilenames()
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
                  let prevDoc = try? decoder.decode(VeritasDocument.self, from: data) {
            oldLinks = prevDoc.effectiveOutgoingDeepLinkSources()
        } else {
            oldLinks = []
        }
        cachedExcerptLinksByDocID[document.id] = newLinks
        guard oldLinks != newLinks else { return nil }
        return Set(oldLinks.map(\.sourceNoteID)).union(newLinks.map(\.sourceNoteID))
    }

    public func saveDocument(_ document: VeritasDocument) throws {
        var affectedBacklinks: Set<UUID>?
        try ioQueue.sync {
            pendingDocSaves[document.id]?.cancel()
            pendingDocSaves.removeValue(forKey: document.id)
            affectedBacklinks = detectBacklinkChangeLocked(for: document)
            let data = try encoder.encode(document)
            try data.write(to: noteURL(for: document.id), options: .atomic)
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
        let docID = document.id
        let url = noteURL(for: docID)
        let adaptiveDebounce = document.strokes.count > 1200 ? max(debounce, 1.25) : debounce
        upsertLinksAndTagsEntry(for: document, immediateDiskSave: false)
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingDocSaves[docID]?.cancel()
            self.pendingDocSaves.removeValue(forKey: docID)
            if let affected = self.detectBacklinkChangeLocked(for: document), !affected.isEmpty {
                if let data = try? self.encoder.encode(document) {
                    try? data.write(to: url, options: .atomic)
                }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .veritasBacklinksDidChange, object: affected)
                }
                return
            }
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if let data = try? self.encoder.encode(document) {
                    try? data.write(to: url, options: .atomic)
                }
            }
            self.pendingDocSaves[docID] = item
            self.ioQueue.asyncAfter(deadline: .now() + adaptiveDebounce, execute: item)
        }
    }

    public func loadDocument(id: UUID) throws -> VeritasDocument {
        let data = try Data(contentsOf: noteURL(for: id))
        var document = try decoder.decode(VeritasDocument.self, from: data)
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

    private func noteFileCountOnDisk() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.reduce(into: 0) { count, url in
            if url.lastPathComponent.hasSuffix(".veritas.json") { count += 1 }
        }
    }

    private func rebuildLinksAndTagsIndexFromDisk() -> LinksAndTagsDiskIndex {
        let files = (try? FileManager.default.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)) ?? []
        var entries: [String: IndexedNoteLinksAndTagsEntry] = [:]
        for file in files where file.lastPathComponent.hasSuffix(".veritas.json") {
            let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
            guard let id = UUID(uuidString: rawID),
                  let doc = try? loadDocument(id: id) else { continue }
            entries[doc.id.uuidString] = Self.buildLinksAndTagsEntry(from: doc)
        }
        return LinksAndTagsDiskIndex(schemaVersion: Self.linksAndTagsIndexSchemaVersion, entries: entries)
    }

    private func writeLinksAndTagsIndexToDisk(_ index: LinksAndTagsDiskIndex) {
        if let data = try? encoder.encode(index) {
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
            }
            self.pendingLinksTagsSave = item
            self.ioQueue.asyncAfter(deadline: .now() + 0.5, execute: item)
        }
    }

    private func ensureLinksAndTagsIndexLoaded(expectedSummaryCount: Int? = nil) -> LinksAndTagsDiskIndex {
        linksTagsLock.lock()
        if let existing = cachedLinksAndTagsIndex {
            linksTagsLock.unlock()
            return existing
        }
        linksTagsLock.unlock()

        let diskCount = noteFileCountOnDisk()
        var resolved: LinksAndTagsDiskIndex?
        if let data = try? Data(contentsOf: linksAndTagsIndexURL),
           let decoded = try? decoder.decode(LinksAndTagsDiskIndex.self, from: data),
           decoded.schemaVersion == Self.linksAndTagsIndexSchemaVersion,
           decoded.entries.count == diskCount,
           (expectedSummaryCount == nil || decoded.entries.count == expectedSummaryCount) {
            resolved = decoded
        }

        if resolved == nil {
            let rebuilt = rebuildLinksAndTagsIndexFromDisk()
            writeLinksAndTagsIndexToDisk(rebuilt)
            resolved = rebuilt
        }

        let finalIndex = resolved!
        linksTagsLock.lock()
        if let concurrent = cachedLinksAndTagsIndex {
            linksTagsLock.unlock()
            return concurrent
        }
        cachedLinksAndTagsIndex = finalIndex
        linksTagsLock.unlock()
        return finalIndex
    }

    private func scheduleLinksAndTagsWarmup(expectedSummaryCount: Int) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            let diskCount = self.noteFileCountOnDisk()
            self.linksTagsLock.lock()
            let current = self.cachedLinksAndTagsIndex
            self.linksTagsLock.unlock()
            if let current,
               current.schemaVersion == Self.linksAndTagsIndexSchemaVersion,
               current.entries.count == diskCount,
               current.entries.count == expectedSummaryCount {
                return
            }
            if let data = try? Data(contentsOf: self.linksAndTagsIndexURL),
               let decoded = try? self.decoder.decode(LinksAndTagsDiskIndex.self, from: data),
               decoded.schemaVersion == Self.linksAndTagsIndexSchemaVersion,
               decoded.entries.count == diskCount,
               decoded.entries.count == expectedSummaryCount {
                self.linksTagsLock.lock()
                if self.cachedLinksAndTagsIndex == nil {
                    self.cachedLinksAndTagsIndex = decoded
                }
                self.linksTagsLock.unlock()
                return
            }
            let rebuilt = self.rebuildLinksAndTagsIndexFromDisk()
            self.linksTagsLock.lock()
            self.cachedLinksAndTagsIndex = rebuilt
            self.linksTagsLock.unlock()
            self.writeLinksAndTagsIndexToDisk(rebuilt)
        }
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
        let deletedByID = Dictionary(uniqueKeysWithValues: summaries.map { ($0.id.uuidString, $0.deletedAt != nil) })
        var didMutate = false
        linksTagsLock.lock()
        if var idx = cachedLinksAndTagsIndex {
            for (key, isDel) in deletedByID {
                if var entry = idx.entries[key], entry.isDeleted != isDel {
                    entry.isDeleted = isDel
                    idx.entries[key] = entry
                    didMutate = true
                }
            }
            if didMutate {
                cachedLinksAndTagsIndex = idx
            }
        }
        linksTagsLock.unlock()
        if didMutate {
            scheduleLinksAndTagsIndexDiskPersist(immediate: false)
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

    public func deleteDocumentPermanently(id: UUID) throws {
        // Cancel any debounced write so a deleted note can't reappear after cleanup.
        let affected: Set<UUID>? = ioQueue.sync {
            pendingDocSaves[id]?.cancel()
            pendingDocSaves.removeValue(forKey: id)
            if let prev = cachedExcerptLinksByDocID.removeValue(forKey: id) {
                return prev.isEmpty ? nil : Set(prev.map(\.sourceNoteID))
            }
            if let data = try? Data(contentsOf: noteURL(for: id)),
               let doc = try? decoder.decode(VeritasDocument.self, from: data) {
                let links = doc.effectiveOutgoingDeepLinkSources()
                return links.isEmpty ? nil : Set(links.map(\.sourceNoteID))
            }
            return nil
        }
        try? FileManager.default.removeItem(at: noteURL(for: id))
        removeThumbnails(for: id)
        removeLinksAndTagsEntry(for: id)
        // Assets may be shared across notes (cross-note paste, deduplicated PDFs),
        // so prune by reference instead of deleting this note's folder wholesale.
        _ = cleanUpUnusedAssets()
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
