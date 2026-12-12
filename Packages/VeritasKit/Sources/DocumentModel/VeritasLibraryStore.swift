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
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let ioQueue = DispatchQueue(label: "com.veritas.library.io", qos: .utility)
    private var pendingDocSaves: [UUID: DispatchWorkItem] = [:]
    private var pendingManifestSave: DispatchWorkItem?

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
                }
                loaded.summaries.removeAll { expiredIds.contains($0.id) }
                didMutate = true
            }
            if didMutate {
                try? saveManifest(loaded)
            }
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
        return manifest
    }

    public func saveManifest(_ manifest: LibraryManifest) throws {
        try ioQueue.sync {
            pendingManifestSave?.cancel()
            pendingManifestSave = nil
            let data = try encoder.encode(manifest)
            try data.write(to: manifestURL, options: .atomic)
        }
    }

    public func scheduleSaveManifest(_ manifest: LibraryManifest, debounce: TimeInterval = 0.45) {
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

    /// Chunked SHA-256 so multi-hundred-megabyte PDFs never load fully into memory.
    public static func sha256Hex(ofFile url: URL, chunkSize: Int = 128 * 1024) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: max(16 * 1024, chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Global content-addressed location for PDFs and other shared attachments.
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

    /// Copies a PDF into the shared `Assets/<sha256>.pdf` store. Repeated imports
    /// of identical bytes reuse the existing file with no second copy.
    @discardableResult
    public func importDeduplicatedPDF(from sourceURL: URL) throws -> String {
        let digest = try Self.sha256Hex(ofFile: sourceURL)
        let filename = "\(digest).pdf"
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

    /// Hex SHA-256 for in-memory PDF bytes (restored archives / backups).
    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// True when `name` already uses the shared `<64 hex chars>.pdf` format.
    public static func isContentAddressedPDFName(_ name: String) -> Bool {
        name.count == 68 && name.hasSuffix(".pdf") && name.dropLast(4).allSatisfy { $0.isHexDigit }
    }

    /// Writes restored PDF bytes into the shared `Assets/<sha256>.pdf` store and
    /// returns the content-addressed filename so callers can rewrite references.
    @discardableResult
    public func importDeduplicatedPDFData(_ data: Data) -> String {
        let digest = Self.sha256Hex(of: data)
        let filename = "\(digest).pdf"
        let destination = globalAssetURL(for: filename)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
            try? data.write(to: destination, options: .atomic)
        }
        return filename
    }

    /// One-time, reference-safe consolidation of legacy per-note PDFs. Identical
    /// files collapse into a single `Assets/<sha256>.pdf`; page references are
    /// rewritten before the old copies are pruned. Non-PDF assets are untouched.
    @discardableResult
    public func consolidateLegacyPDFAssets() -> Int {
        let fm = FileManager.default
        let noteFiles = (try? fm.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)) ?? []
        var changedNotes = 0

        for file in noteFiles where file.lastPathComponent.hasSuffix(".veritas.json") {
            let rawID = file.lastPathComponent.replacingOccurrences(of: ".veritas.json", with: "")
            guard let noteID = UUID(uuidString: rawID),
                  var doc = try? loadDocument(id: noteID) else { continue }

            let legacyDir = assetDirectory(for: noteID)
            var remap: [String: String] = [:]
            var didChange = false

            for idx in doc.pages.indices {
                guard let name = doc.pages[idx].pdfAssetFilename, !name.isEmpty else { continue }
                if let mapped = remap[name] {
                    if doc.pages[idx].pdfAssetFilename != mapped {
                        doc.pages[idx].pdfAssetFilename = mapped
                        didChange = true
                    }
                    continue
                }
                // Already content-addressed? Nothing to migrate.
                if Self.isContentAddressedPDFName(name) { continue }

                let legacyURL = legacyDir.appendingPathComponent(name)
                guard fm.fileExists(atPath: legacyURL.path),
                      let digest = try? Self.sha256Hex(ofFile: legacyURL) else { continue }
                let deduped = "\(digest).pdf"
                let destination = globalAssetURL(for: deduped)
                if !fm.fileExists(atPath: destination.path) {
                    try? fm.copyItem(at: legacyURL, to: destination)
                }
                remap[name] = deduped
                if name != deduped {
                    doc.pages[idx].pdfAssetFilename = deduped
                    didChange = true
                }
            }

            if didChange {
                try? saveDocument(doc)
                changedNotes += 1
            }
        }

        if changedNotes > 0 {
            pruneUnreferencedLegacyPDFs()
        }
        return changedNotes
    }

    /// Deletes legacy per-note PDFs that no note references any more. Files still
    /// referenced by another note are kept so older libraries never break.
    private func pruneUnreferencedLegacyPDFs() {
        let fm = FileManager.default
        let referenced = referencedAssetFilenames()
        let entries = (try? fm.contentsOfDirectory(at: assetsDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDir, UUID(uuidString: entry.lastPathComponent) != nil else { continue }
            let files = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension.lowercased() == "pdf" && !referenced.contains(f.lastPathComponent) {
                try? fm.removeItem(at: f)
            }
            if let remaining = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil),
               remaining.isEmpty {
                try? fm.removeItem(at: entry)
            }
        }
    }

    /// Every asset filename referenced by any note currently on disk.
    public func referencedAssetFilenames() -> Set<String> {
        var names = Set<String>()
        let files = (try? FileManager.default.contentsOfDirectory(at: notesDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            Self.collectAssetNames(from: json, into: &names)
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
                    }
                } else {
                    collectAssetNames(from: child, into: &names)
                }
            }
        } else if let array = value as? [Any] {
            for child in array { collectAssetNames(from: child, into: &names) }
        }
    }

    /// Removes unreferenced shared PDFs and legacy per-note asset folders/files.
    /// Returns the number of files removed and bytes reclaimed for the Settings report.
    @discardableResult
    public func cleanUpUnusedAssets() -> (fileCount: Int, bytesFreed: Int64) {
        let fm = FileManager.default
        let referenced = referencedAssetFilenames()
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

    public func saveDocument(_ document: VeritasDocument) throws {
        try ioQueue.sync {
            pendingDocSaves[document.id]?.cancel()
            pendingDocSaves.removeValue(forKey: document.id)
            let data = try encoder.encode(document)
            try data.write(to: noteURL(for: document.id), options: .atomic)
        }
    }

    /// Encodes and persists large notes off the main thread so 3,500+ stroke editing never freezes the UI.
    public func scheduleSaveDocument(_ document: VeritasDocument, debounce: TimeInterval = 0.30) {
        let docID = document.id
        let url = noteURL(for: docID)
        let adaptiveDebounce = document.strokes.count > 1200 ? max(debounce, 1.25) : debounce
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingDocSaves[docID]?.cancel()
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
        return document
    }

    public func deleteDocumentPermanently(id: UUID) throws {
        // Cancel any debounced write so a deleted note can't reappear after cleanup.
        ioQueue.sync {
            pendingDocSaves[id]?.cancel()
            pendingDocSaves.removeValue(forKey: id)
        }
        try? FileManager.default.removeItem(at: noteURL(for: id))
        removeThumbnails(for: id)
        // Assets may be shared across notes (cross-note paste, deduplicated PDFs),
        // so prune by reference instead of deleting this note's folder wholesale.
        _ = cleanUpUnusedAssets()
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
