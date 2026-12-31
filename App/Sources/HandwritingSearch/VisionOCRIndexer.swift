import Foundation
import UIKit
import Vision
import PDFKit
import DocumentModel
import SearchCore
import InkEngineMath

/// Runs incremental on-device Vision OCR and PDFKit text extraction on a low-priority background queue
/// whenever strokes pause, PDFs are imported, or a note closes, populating the SQLite FTS5 spatial index.
public final class VisionOCRIndexer: @unchecked Sendable {
    private struct ImageOCREntry: Codable {
        let text: String
        let localNormBox: RectD
    }

    private struct ReconcilePageMeta: Decodable {
        let pdfAssetFilename: String?
        let pdfPageIndex: Int?

        enum CodingKeys: String, CodingKey {
            case pdfAssetFilename, pdfPageIndex
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pdfAssetFilename = try c.decodeIfPresent(String.self, forKey: .pdfAssetFilename)
            pdfPageIndex = try c.decodeIfPresent(Int.self, forKey: .pdfPageIndex)
        }
    }

    private struct ReconcileImageMeta: Decodable {
        let assetFilename: String
        let pageIndex: Int

        enum CodingKeys: String, CodingKey {
            case assetFilename, pageIndex
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            assetFilename = try c.decodeIfPresent(String.self, forKey: .assetFilename) ?? ""
            pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        }
    }

    private static func reachable(_ boards: [DocsPrivateBoard]?, blocks: [TextBlock]) -> [DocsPrivateBoard] {
        guard let boards, !boards.isEmpty else { return [] }
        var count = [UUID: Int]()
        for block in blocks {
            if case .whiteboard(let id) = block.content { count[id, default: 0] += 1 }
        }
        let grouped = Dictionary(grouping: boards, by: \.id)
        return boards.filter { $0.isSupportedSchema && count[$0.id] == 1 && grouped[$0.id]?.count == 1 }
    }

    static func textIndexVersion(_ boards: [DocsPrivateBoard]?, blocks: [TextBlock]? = nil,
                                 complete: Bool = true) -> String {
        guard complete else { return "private-boards-retry" }
        // Rebuild typed Docs rows once. Older signatures could belong to a
        // different file with the same embedded owner, even without boards.
        let version = "text-blocks-5-verified-owner"
        let live = blocks.map { reachable(boards, blocks: $0) } ?? boards ?? []
        guard !live.isEmpty else { return version }
        let stamp = live.sorted { $0.id.uuidString < $1.id.uuidString }.map {
            [$0.id.uuidString, String($0.revision), $0.payloadFilename, $0.title, $0.searchableText ?? ""]
        }
        guard let bytes = try? JSONEncoder().encode(stamp) else { return "private-boards-retry" }
        return version + ":" + VeritasLibraryStore.sha256Hex(of: bytes)
    }

    private struct ReconcileNoteMeta: Decodable {
        let hasTextMetadata: Bool
        let textVersion: String
        let liveBoards: [DocsPrivateBoard]
        let id: UUID
        let privateBoard: Bool
        let deletedAt: Date?
        let pages: [ReconcilePageMeta]
        let images: [ReconcileImageMeta]

        enum CodingKeys: String, CodingKey {
            case id, deletedAt, pages, images, textBlocks, dailyDate, docsPrivateBoards, layoutMode, isPrivateDocBoard
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let textDoc = (try? c.decode(CanvasLayoutMode.self, forKey: .layoutMode)) == .textDocument
            hasTextMetadata = textDoc || c.contains(.textBlocks) || c.contains(.dailyDate) || c.contains(.docsPrivateBoards)
            let boards = try c.decodeIfPresent([DocsPrivateBoard].self, forKey: .docsPrivateBoards)
            let blocks: [TextBlock] = boards?.isEmpty == false ? try c.decodeIfPresent([TextBlock].self, forKey: .textBlocks) ?? [] : []
            let live = VisionOCRIndexer.reachable(boards, blocks: blocks)
            liveBoards = live
            textVersion = VisionOCRIndexer.textIndexVersion(live)
            id = try c.decode(UUID.self, forKey: .id)
            privateBoard = try c.decodeIfPresent(Bool.self, forKey: .isPrivateDocBoard) ?? false
            deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
            pages = try c.decodeIfPresent([ReconcilePageMeta].self, forKey: .pages) ?? []
            images = try c.decodeIfPresent([ReconcileImageMeta].self, forKey: .images) ?? []
        }
    }

    private let ftsIndex: SQLiteFTS5Index?
    private let assetsRootDirectory: URL
    private let imageOCRCacheDirectory: URL
    private let queue = DispatchQueue(label: "com.veritas.ocr.background", qos: .background)
    private let debounceQueue = DispatchQueue(label: "com.veritas.ocr.debounce", qos: .utility)
    private var pendingDebounceWorkByPage: [String: DispatchWorkItem] = [:]
    private let priorityIncrementalLock = NSLock()
    private var pendingIncrementalByKey: [String: (document: VeritasDocument, pageIndex: Int)] = [:]
    private var pendingIncrementalOrder: [String] = []
    private var pendingDebounceNoteByKey: [String: UUID] = [:]
    private var activePriorityNoteID: UUID?
    private var activeFullIndexNoteIDs: Set<UUID> = []
    private var fullIndexGenerationByNote: [UUID: UUID] = [:]
    private var rebuildGeneration: Int = 0
    private var memoryImageOCRCache: [String: [ImageOCREntry]] = [:]
    private let activeIDsLock = NSLock()
    private var knownActiveNoteIDs: Set<UUID>?

    // MARK: - Active-Writing Throttle (Priority 1)

    /// Reversible master switch. When `true`, background page indexing pauses while a
    /// stroke/gesture is in flight and resumes only after `idleResumeSeconds` of no
    /// writing, so Pencil input is never starved by a PDFKit + Vision pipeline.
    public static var throttlesDuringActiveWriting = true

    /// Seconds of writing inactivity required before indexing resumes.
    public static var idleResumeSeconds: TimeInterval = 2.5

    /// Minimum spacing between two page indexes. Caps the OCR queue rate so a backlog of
    /// PDF pages drains steadily instead of saturating a core.
    public static var minimumInterPageSeconds: TimeInterval = 0.12

    /// Reversible switch: when `true`, a full-document pass no longer wipes the note's rows
    /// first (which forced a Vision re-OCR of every PDF page on each pane appear/disappear).
    /// Already-indexed PDF pages are skipped; only pages past the new end are pruned.
    public static var skipsRedundantFullReindex = true

    /// A stroke that never reports its end still blocks indexing for at most this long.
    private static let maxActiveHoldSeconds: TimeInterval = 20.0

    private let writingLock = NSLock()
    private var writingActive = false
    private var lastWritingActivityAt: Date = .distantPast
    /// Only ever touched on `queue` (the serial indexing queue).
    private var lastPageIndexedAt: Date = .distantPast

    /// Called when a canvas stroke/shape/erase gesture begins (or any canvas touch lands).
    /// Keeps the background OCR/indexing queue parked while the Pencil is down.
    public func noteWritingActivity() {
        writingLock.lock()
        writingActive = true
        lastWritingActivityAt = Date()
        writingLock.unlock()
    }

    /// Called when the in-flight stroke/gesture commits or is cancelled. Indexing resumes
    /// `idleResumeSeconds` after this moment.
    public func endWritingActivity() {
        writingLock.lock()
        writingActive = false
        lastWritingActivityAt = Date()
        writingLock.unlock()
    }

    /// `true` while indexing must stay paused because the user is (or was just) writing.
    /// Self-healing: a stroke that never reports its end still releases after
    /// `maxActiveHoldSeconds`.
    private func shouldPauseForWriting() -> Bool {
        guard Self.throttlesDuringActiveWriting else { return false }
        writingLock.lock()
        defer { writingLock.unlock() }
        let sinceActivity = Date().timeIntervalSince(lastWritingActivityAt)
        if writingActive && sinceActivity < Self.maxActiveHoldSeconds {
            return true
        }
        return sinceActivity < Self.idleResumeSeconds
    }

    /// Returns a non-blocking reschedule delay if writing activity or the inter-page cooldown
    /// is active so `queue` is never blocked with `Thread.sleep`.
    private func deferredDelayForIndexableWindow() -> TimeInterval? {
        if shouldPauseForWriting() {
            return 0.25
        }
        let minGap = max(0, Self.minimumInterPageSeconds)
        if minGap > 0 {
            let elapsed = Date().timeIntervalSince(lastPageIndexedAt)
            if elapsed < minGap {
                return max(0.05, minGap - elapsed)
            }
        }
        return nil
    }

    public init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.assetsRootDirectory = appSupport.appendingPathComponent("VeritasLibrary/Assets", isDirectory: true)
        self.imageOCRCacheDirectory = caches.appendingPathComponent("VeritasImageOCRCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.imageOCRCacheDirectory, withIntermediateDirectories: true)
        let dbURL = appSupport.appendingPathComponent("VeritasLibrary/search_fts5.sqlite3")
        do {
            self.ftsIndex = try SQLiteFTS5Index(databaseURL: dbURL)
        } catch {
            self.ftsIndex = nil
            AppLogManager.shared.log(.error, category: "OCR", "Failed opening SQLite FTS5 index: \(error.localizedDescription)")
        }
    }

    // Use the same production queue with a separate database for disposable libraries.
    init(isolatedRoot: URL) throws {
        assetsRootDirectory = isolatedRoot.appendingPathComponent("Assets")
        imageOCRCacheDirectory = isolatedRoot.appendingPathComponent("ImageOCRCache")
        try FileManager.default.createDirectory(at: imageOCRCacheDirectory, withIntermediateDirectories: true)
        ftsIndex = try SQLiteFTS5Index(databaseURL: isolatedRoot.appendingPathComponent("search_fts5.sqlite3"))
    }

    public func hasPendingIndexing(for noteID: UUID? = nil) -> Bool {
        priorityIncrementalLock.lock()
        defer { priorityIncrementalLock.unlock() }
        if let noteID {
            let prefix = "\(noteID.uuidString)_"
            if activePriorityNoteID == noteID || activeFullIndexNoteIDs.contains(noteID) {
                return true
            }
            if pendingDebounceNoteByKey.values.contains(noteID) {
                return true
            }
            return pendingIncrementalByKey.keys.contains { $0.hasPrefix(prefix) }
        }
        return activePriorityNoteID != nil
            || !activeFullIndexNoteIDs.isEmpty
            || !pendingDebounceNoteByKey.isEmpty
            || !pendingIncrementalByKey.isEmpty
    }

    public func scheduleIncrementalIndex(document: VeritasDocument, pageIndex: Int, delay: TimeInterval = 1.6) {
        let adaptiveDelay = document.strokes.count > 1200 ? max(delay, 3.5) : delay
        let key = "\(document.id.uuidString)_\(pageIndex)"
        priorityIncrementalLock.lock()
        pendingDebounceNoteByKey[key] = document.id
        priorityIncrementalLock.unlock()
        // Schedule debounce on `debounceQueue` so a long background `indexEntireDocument` loop
        // over a large PDF can never delay registering or firing incremental handwriting OCR.
        debounceQueue.async { [weak self] in
            guard let self else { return }
            self.pendingDebounceWorkByPage[key]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingDebounceWorkByPage.removeValue(forKey: key)
                self.priorityIncrementalLock.lock()
                self.pendingDebounceNoteByKey.removeValue(forKey: key)
                self.priorityIncrementalLock.unlock()
                self.enqueuePriorityIncremental(document: document, pageIndex: pageIndex, key: key)
            }
            self.pendingDebounceWorkByPage[key] = work
            self.debounceQueue.asyncAfter(deadline: .now() + adaptiveDelay, execute: work)
        }
    }

    private var priorityRetryScheduled = false

    private func enqueuePriorityIncremental(document: VeritasDocument, pageIndex: Int, key: String) {
        priorityIncrementalLock.lock()
        if pendingIncrementalByKey[key] == nil {
            pendingIncrementalOrder.append(key)
        }
        pendingIncrementalByKey[key] = (document: document, pageIndex: pageIndex)
        priorityIncrementalLock.unlock()

        queue.async { [weak self] in
            self?.drainPriorityIncrementalWork()
        }
    }

    private func popNextPriorityIncremental() -> (document: VeritasDocument, pageIndex: Int)? {
        priorityIncrementalLock.lock()
        defer { priorityIncrementalLock.unlock() }
        while !pendingIncrementalOrder.isEmpty {
            let key = pendingIncrementalOrder.removeFirst()
            if let item = pendingIncrementalByKey.removeValue(forKey: key) {
                return item
            }
        }
        return nil
    }

    private func schedulePriorityRetry(after delay: TimeInterval) {
        priorityIncrementalLock.lock()
        let alreadyScheduled = priorityRetryScheduled
        if !alreadyScheduled { priorityRetryScheduled = true }
        priorityIncrementalLock.unlock()
        guard !alreadyScheduled else { return }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.priorityIncrementalLock.lock()
            self.priorityRetryScheduled = false
            self.priorityIncrementalLock.unlock()
            self.drainPriorityIncrementalWork()
        }
    }

    private func drainPriorityIncrementalWork() {
        while let next = popNextPriorityIncremental() {
            if let delay = deferredDelayForIndexableWindow() {
                priorityIncrementalLock.lock()
                let key = "\(next.document.id.uuidString)_\(next.pageIndex)"
                if pendingIncrementalByKey[key] == nil {
                    pendingIncrementalOrder.insert(key, at: 0)
                }
                pendingIncrementalByKey[key] = next
                priorityIncrementalLock.unlock()
                schedulePriorityRetry(after: delay)
                return
            }
            priorityIncrementalLock.lock()
            activePriorityNoteID = next.document.id
            priorityIncrementalLock.unlock()
            indexPageNow(
                document: next.document,
                pageIndex: next.pageIndex,
                forcePDFReindex: false,
                forceHandwritingReindex: true
            )
            priorityIncrementalLock.lock()
            activePriorityNoteID = nil
            priorityIncrementalLock.unlock()
        }
    }

    public func indexEntireDocument(_ document: VeritasDocument) {
        guard document.isPrivateDocBoard != true else { return }
        let token = UUID()
        priorityIncrementalLock.lock()
        activeFullIndexNoteIDs.insert(document.id)
        priorityIncrementalLock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            self.fullIndexGenerationByNote[document.id] = token
            // Priority 1: by default do NOT wipe the note's rows first. A wipe reset every
            // PDF page's `hasIndexedSourceType` flag, so each full pass re-ran Vision OCR on
            // all 300+ pages — repeatedly, on every pane appear/disappear. `indexPageNow`
            // already replaces each page's rows in place, and pages that no longer exist are
            // pruned below, so search stays correct while already-indexed PDF pages are
            // skipped. `SettingsSheetView`'s explicit "Rebuild" uses `forcePDFReindex`.
            if !Self.skipsRedundantFullReindex {
                try? self.ftsIndex?.removeNote(noteID: document.id)
            }
            self.stepFullDocumentIndex(document: document, pageIndex: 0, token: token)
        }
    }

    private func stepFullDocumentIndex(document: VeritasDocument, pageIndex: Int, token: UUID) {
        guard fullIndexGenerationByNote[document.id] == token else { return }
        let totalPages = document.pages.count
        var idx = pageIndex
        var batchCount = 0
        while idx < totalPages {
            guard fullIndexGenerationByNote[document.id] == token else { return }
            drainPriorityIncrementalWork()
            if pageNeedsExpensiveWindowWait(document: document, pageIndex: idx),
               let delay = deferredDelayForIndexableWindow() {
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.stepFullDocumentIndex(document: document, pageIndex: idx, token: token)
                }
                return
            }
            let didExpensive = indexPageNow(document: document, pageIndex: idx, forcePDFReindex: false)
            idx += 1
            batchCount += 1
            if totalPages > 12 && (didExpensive || batchCount >= 16) {
                let nextIdx = idx
                let stepDelay: TimeInterval = didExpensive ? max(0.012, Self.minimumInterPageSeconds) : 0.008
                queue.asyncAfter(deadline: .now() + stepDelay) { [weak self] in
                    self?.stepFullDocumentIndex(document: document, pageIndex: nextIdx, token: token)
                }
                return
            }
        }
        if Self.skipsRedundantFullReindex,
           fullIndexGenerationByNote[document.id] == token {
            // Drop rows for pages past the (possibly shrunken) end so deleted PDF pages
            // never linger in search.
            try? ftsIndex?.removePages(from: document.id, startingAt: totalPages)
        }
        if fullIndexGenerationByNote[document.id] == token {
            fullIndexGenerationByNote.removeValue(forKey: document.id)
            priorityIncrementalLock.lock()
            activeFullIndexNoteIDs.remove(document.id)
            priorityIncrementalLock.unlock()
        }
    }

    private func pageNeedsExpensiveWindowWait(document: VeritasDocument, pageIndex: Int) -> Bool {
        guard pageIndex < document.pages.count else { return false }
        let page = document.pages[pageIndex]
        if page.pdfAssetFilename != nil,
           !(ftsIndex?.hasIndexedSourceType(noteID: document.id, pageIndex: pageIndex, sourceType: "pdf") ?? false) {
            return true
        }
        return false
    }

    /// Updates the live set of non-deleted note IDs so `search(...)` never returns
    /// hits for trashed or deleted notes even before background cleanup finishes.
    public func updateActiveSummaries(_ summaries: [NoteCardSummary]) {
        let activeIDs = Set(summaries.filter { $0.deletedAt == nil }.map(\.id))
        activeIDsLock.lock()
        knownActiveNoteIDs = activeIDs
        activeIDsLock.unlock()
    }

    private func resolvedAllowedNoteIDs(override: Set<UUID>?) -> Set<UUID>? {
        if let override { return override }
        activeIDsLock.lock()
        let cached = knownActiveNoteIDs
        activeIDsLock.unlock()
        return cached
    }

    public func search(
        query: String,
        noteID: UUID? = nil,
        sourceTypes: Set<String>? = nil,
        activeNoteIDs overrideActiveIDs: Set<UUID>? = nil
    ) -> [HandwritingSearchHit] {
        let allowedIDs = resolvedAllowedNoteIDs(override: overrideActiveIDs)
        if let noteID, let allowedIDs, !allowedIDs.contains(noteID) {
            return []
        }
        let rawHits = (try? ftsIndex?.search(query: query, noteIDFilter: noteID, sourceTypes: sourceTypes, limit: 60)) ?? []
        guard let allowedIDs else { return rawHits }
        return rawHits.filter { allowedIDs.contains($0.noteID) }
    }

    /// Background startup reconciliation: compares every indexed `(note_id, page_index, source_type)`
    /// against active (`deletedAt == nil`) `.veritas.json` files on disk and purges any orphaned,
    /// trashed, out-of-range, or missing-asset rows left behind by prior versions or LiveContainer updates.
    public func reconcileWithLibrary(store: VeritasLibraryStore) {
        reconcileWithLibrary(store: store, completion: {})
    }

    private static func noteFiles(_ store: VeritasLibraryStore) -> [(UUID, URL)]? {
        guard !store.requiresRestoreRecovery,
              let files = try? FileManager.default.contentsOfDirectory(at: store.notesDirectory,
                                                                        includingPropertiesForKeys: nil) else { return nil }
        var seen = Set<UUID>()
        var result: [(UUID, URL)] = []
        for file in files where file.lastPathComponent.lowercased().hasSuffix(".veritas.json") {
            guard let id = store.visibleNoteOwner(forFilename: file.lastPathComponent),
                  seen.insert(id).inserted else { return nil }
            result.append((id, file))
        }
        return result
    }

    func reconcileWithLibrary(store: VeritasLibraryStore, completion: @escaping @Sendable () -> Void) {
        queue.async { [weak self] in
            defer { completion() }
            guard let self, let ftsIndex = self.ftsIndex, let files = Self.noteFiles(store) else { return }
            let fm = FileManager.default
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            var activeMetaByID: [UUID: ReconcileNoteMeta] = [:]
            var complete = true
            for (owner, file) in files {
                guard !store.requiresRestoreRecovery else { return }
                guard let data = try? Data(contentsOf: file),
                      let meta = try? decoder.decode(ReconcileNoteMeta.self, from: data),
                      meta.id == owner, !meta.privateBoard else {
                    complete = false
                    continue
                }
                guard meta.deletedAt == nil else { continue }
                activeMetaByID[meta.id] = meta
                // Upgrade old typed rows once, on the same serial queue as edits.
                if meta.hasTextMetadata,
                   (ftsIndex.indexedPageSignature(noteID: meta.id, pageIndex: 0, sourceType: "typed") != meta.textVersion ||
                    meta.liveBoards.contains { self.loadPrivateBoardPayload($0, parentID: meta.id) == nil }),
                   let note = try? decoder.decode(VeritasDocument.self, from: data),
                   note.id == owner, note.isPrivateDocBoard != true, note.layoutMode == .textDocument {
                    self.syncTypedContentLocked(document: note)
                }
            }

            // Keep validated upgrades, but never infer deletion from a partial inventory.
            guard complete, !store.requiresRestoreRecovery else { return }
            self.activeIDsLock.lock()
            if self.knownActiveNoteIDs == nil {
                self.knownActiveNoteIDs = Set(activeMetaByID.keys)
            }
            self.activeIDsLock.unlock()

            guard let indexed = try? ftsIndex.allIndexedPageSources(), !indexed.isEmpty else { return }

            func assetExists(filename: String, noteID: UUID) -> Bool {
                guard !filename.isEmpty else { return false }
                let globalURL = store.globalAssetURL(for: filename)
                if fm.fileExists(atPath: globalURL.path) { return true }
                let legacyURL = store.assetDirectory(for: noteID).appendingPathComponent(filename)
                return fm.fileExists(atPath: legacyURL.path)
            }

            var staleNoteIDs = Set<String>()
            var stalePages: [(noteIDString: String, pageIndex: Int)] = []
            var stalePageSources: [(noteIDString: String, pageIndex: Int, sourceType: String)] = []

            for key in indexed {
                if staleNoteIDs.contains(key.noteIDString) { continue }
                guard let uuid = UUID(uuidString: key.noteIDString),
                      let meta = activeMetaByID[uuid] else {
                    staleNoteIDs.insert(key.noteIDString)
                    continue
                }
                if key.pageIndex < 0 || key.pageIndex >= max(meta.hasTextMetadata ? 1 : 0, meta.pages.count) {
                    stalePages.append((key.noteIDString, key.pageIndex))
                    continue
                }
                if key.sourceType == "pdf" {
                    guard meta.pages.indices.contains(key.pageIndex) else {
                        stalePageSources.append((key.noteIDString, key.pageIndex, "pdf"))
                        continue
                    }
                    let page = meta.pages[key.pageIndex]
                    let hasValidPDF = (page.pdfAssetFilename?.isEmpty == false)
                        && page.pdfPageIndex != nil
                        && (page.pdfAssetFilename.map { assetExists(filename: $0, noteID: uuid) } ?? false)
                    if !hasValidPDF {
                        stalePageSources.append((key.noteIDString, key.pageIndex, "pdf"))
                    }
                } else if key.sourceType == "image" {
                    let hasValidImage = meta.images.contains {
                        max(0, $0.pageIndex) == key.pageIndex && assetExists(filename: $0.assetFilename, noteID: uuid)
                    }
                    if !hasValidImage {
                        stalePageSources.append((key.noteIDString, key.pageIndex, "image"))
                    }
                }
            }

            guard !store.requiresRestoreRecovery else { return }
            if !staleNoteIDs.isEmpty || !stalePages.isEmpty || !stalePageSources.isEmpty {
                try? ftsIndex.deleteStaleEntries(
                    noteIDStrings: staleNoteIDs,
                    pageEntries: stalePages,
                    pageSourceEntries: stalePageSources
                )
                AppLogManager.shared.log(
                    .info,
                    category: "OCR",
                    "Search index reconciliation purged \(staleNoteIDs.count) deleted/trashed notes, \(stalePages.count) stale pages, \(stalePageSources.count) missing-asset entries"
                )
            }
        }
    }

    /// Wipes the persistent SQLite FTS5 index cleanly and re-indexes only currently active notes in the background.
    public func rebuildAllActiveNotes(
        store: VeritasLibraryStore,
        onProgress: (@MainActor @Sendable (Int, Int) -> Void)? = nil,
        onFailure: (@MainActor @Sendable () -> Void)? = nil,
        onComplete: (@MainActor @Sendable (Int) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            let fail: @Sendable () -> Void = {
                Task { @MainActor in
                    if let onFailure { onFailure() } else { onComplete?(0) }
                }
            }
            guard let self, let ftsIndex = self.ftsIndex, let files = Self.noteFiles(store) else {
                fail()
                return
            }
            var activeDocs: [VeritasDocument] = []
            for (id, _) in files {
                guard !store.requiresRestoreRecovery,
                      let doc = try? store.loadDocument(id: id), doc.id == id,
                      doc.isPrivateDocBoard != true else {
                    fail()
                    return
                }
                if doc.deletedAt == nil { activeDocs.append(doc) }
            }
            guard !store.requiresRestoreRecovery else { fail(); return }
            do { try ftsIndex.clearAll() }
            catch { fail(); return }

            debounceQueue.sync {
                for (_, work) in self.pendingDebounceWorkByPage {
                    work.cancel()
                }
                self.pendingDebounceWorkByPage.removeAll()
            }
            priorityIncrementalLock.lock()
            self.pendingIncrementalByKey.removeAll()
            self.pendingIncrementalOrder.removeAll()
            priorityIncrementalLock.unlock()
            self.fullIndexGenerationByNote.removeAll()
            self.rebuildGeneration &+= 1
            let myGen = self.rebuildGeneration


            let activeIDs = Set(activeDocs.map(\.id))
            self.activeIDsLock.lock()
            self.knownActiveNoteIDs = activeIDs
            self.activeIDsLock.unlock()

            let total = activeDocs.count
            if let onProgress {
                Task { @MainActor in onProgress(0, total) }
            }

            for (idx, doc) in activeDocs.enumerated() {
                if self.rebuildGeneration != myGen { return }
                if doc.layoutMode == .textDocument && doc.pages.isEmpty {
                    self.syncTypedContentLocked(document: doc)
                }
                for pIdx in 0..<doc.pages.count {
                    if self.rebuildGeneration != myGen { return }
                    self.drainPriorityIncrementalWork()
                    let didExpensive = self.indexPageNow(document: doc, pageIndex: pIdx, forcePDFReindex: true)
                    if doc.pages.count > 12 && (didExpensive || pIdx % 32 == 31) {
                        Thread.sleep(forTimeInterval: 0.008)
                    }
                }
                if let onProgress {
                    let done = idx + 1
                    Task { @MainActor in onProgress(done, total) }
                }
            }

            AppLogManager.shared.log(.info, category: "OCR", "Rebuilt search index for \(total) active notes")
            if let onComplete {
                Task { @MainActor in onComplete(total) }
            }
        }
    }

    public func removeNoteIndex(noteID: UUID) {
        let prefix = "\(noteID.uuidString)_"
        debounceQueue.async { [weak self] in
            guard let self else { return }
            for (k, work) in self.pendingDebounceWorkByPage where k.hasPrefix(prefix) {
                work.cancel()
                self.pendingDebounceWorkByPage.removeValue(forKey: k)
            }
        }
        priorityIncrementalLock.lock()
        for k in pendingIncrementalOrder where k.hasPrefix(prefix) {
            pendingIncrementalByKey.removeValue(forKey: k)
        }
        pendingIncrementalOrder.removeAll { $0.hasPrefix(prefix) }
        for k in pendingDebounceNoteByKey.keys where k.hasPrefix(prefix) {
            pendingDebounceNoteByKey.removeValue(forKey: k)
        }
        activeFullIndexNoteIDs.remove(noteID)
        if activePriorityNoteID == noteID { activePriorityNoteID = nil }
        priorityIncrementalLock.unlock()

        queue.async { [weak self] in
            self?.fullIndexGenerationByNote.removeValue(forKey: noteID)
            try? self?.ftsIndex?.removeNote(noteID: noteID)
        }
    }

    /// Drops indexed rows for a note's pages at `startingAt` and above — used
    /// when pages are deleted so search stops matching removed PDF pages.
    public func removeNotePagesFrom(noteID: UUID, startingAt pageIndex: Int) {
        queue.async { [weak self] in
            try? self?.ftsIndex?.removePages(from: noteID, startingAt: pageIndex)
        }
    }

    /// Immediately updates all `"image"` and `"typed"` (text boxes, tables, mind maps,
    /// media titles, pin titles) search rows for `document` on the background queue.
    public func syncImagesImmediately(document: VeritasDocument) {
        guard document.isPrivateDocBoard != true else { return }
        queue.async { [weak self] in
            guard let self, let ftsIndex = self.ftsIndex else { return }
            let grouped = Dictionary(grouping: document.images, by: { max(0, $0.pageIndex) })
            var pageSnippets: [(pageIndex: Int, snippets: [RecognizedPageSnippet])] = []
            for pIdx in grouped.keys.sorted() {
                let imgs = grouped[pIdx] ?? []
                let pSize: CGSize
                if document.pages.indices.contains(pIdx) {
                    pSize = CGSize(width: document.pages[pIdx].width, height: document.pages[pIdx].height)
                } else {
                    pSize = CGSize(
                        width: document.pages.first?.width ?? (document.layoutMode == .whiteboard ? 4096.0 : 612.0),
                        height: document.pages.first?.height ?? (document.layoutMode == .whiteboard ? 4096.0 : 792.0)
                    )
                }
                let originY = self.pageOriginY(for: pIdx, in: document)
                let clampToPage = (document.layoutMode != .whiteboard)
                var snips: [RecognizedPageSnippet] = []
                for imgObj in imgs {
                    snips.append(contentsOf: self.recognizedSnippetsForImage(
                        imgObj,
                        noteID: document.id,
                        languageCode: document.handwritingLanguage,
                        pageOriginY: originY,
                        pageSize: pSize,
                        clampToPage: clampToPage
                    ))
                }
                pageSnippets.append((pageIndex: pIdx, snippets: snips))
            }
            try? ftsIndex.replaceNoteSourceType(
                noteID: document.id,
                noteTitle: document.title,
                sourceType: "image",
                pageSnippets: pageSnippets
            )
            self.syncTypedContentLocked(document: document)
        }
    }

    /// Immediately updates `"typed"` search rows (including self-added media embed titles and pins).
    public func syncTypedContentImmediately(document: VeritasDocument) {
        guard document.isPrivateDocBoard != true else { return }
        queue.async { [weak self] in
            self?.syncTypedContentLocked(document: document)
        }
    }

    private func syncTypedContentLocked(document: VeritasDocument) {
        guard let ftsIndex else { return }
        var pageSnippets: [(pageIndex: Int, snippets: [RecognizedPageSnippet])] = []
        let pageCount = max(1, document.pages.count)
        for pIdx in 0..<pageCount {
            let page = document.pages.indices.contains(pIdx)
                ? document.pages[pIdx]
                : VeritasPage(index: pIdx)
            let originY = pageOriginY(for: pIdx, in: document)
            var snips = Self.typedSnippets(for: document, pageIndex: pIdx, pageOriginY: originY, page: page)
            if pIdx == 0, document.layoutMode == .textDocument {
                snips.append(contentsOf: privateBoardTypedSnippets(for: document))
            }
            if !snips.isEmpty {
                pageSnippets.append((pageIndex: pIdx, snippets: snips))
            }
        }
        do {
            // The two families have separate SQLite transactions. A stopped refresh
            // must remain retryable even if the user later restores the old revision.
            if document.layoutMode == .textDocument {
                let previous = ftsIndex.indexedPageSignature(noteID: document.id, pageIndex: 0, sourceType: "typed")
                let empty = Self.textIndexVersion(nil)
                if document.docsPrivateBoards?.isEmpty == false || (previous != nil && previous != empty) {
                    ftsIndex.markPageSourceIndexed(noteID: document.id, pageIndex: 0, sourceType: "typed",
                                                   signature: "private-boards-retry")
                    guard ftsIndex.indexedPageSignature(noteID: document.id, pageIndex: 0, sourceType: "typed") == "private-boards-retry"
                    else { throw CocoaError(.fileWriteUnknown) }
                }
            }
            try ftsIndex.replaceNoteSourceType(noteID: document.id, noteTitle: document.title,
                                               sourceType: "typed", pageSnippets: pageSnippets)
            if document.layoutMode == .textDocument {
                // D02.3: Index recognized handwriting inside live Doc-owned private boards
                // strictly under the parent Doc's `noteID`, never as a standalone board entry.
                var complete = true
                let boardInkSnippets = privateBoardHandwritingSnippets(for: document, complete: &complete)
                let inkPages: [(pageIndex: Int, snippets: [RecognizedPageSnippet])] = boardInkSnippets.isEmpty
                    ? []
                    : [(pageIndex: 0, snippets: boardInkSnippets)]
                try ftsIndex.replaceNoteSourceType(noteID: document.id, noteTitle: document.title,
                                                   sourceType: "handwriting", pageSnippets: inkPages)
                ftsIndex.markPageSourceIndexed(noteID: document.id, pageIndex: 0, sourceType: "typed",
                                               signature: Self.textIndexVersion(livePrivateBoards(in: document), complete: complete))
            }
        } catch {
            AppLogManager.shared.log(.error, category: "OCR", "Could not refresh the typed search index")
        }
        var mediaSnippets: [(pageIndex: Int, snippets: [RecognizedPageSnippet])] = []
        for pIdx in 0..<pageCount {
            let page = document.pages.indices.contains(pIdx)
                ? document.pages[pIdx]
                : VeritasPage(index: pIdx)
            let originY = pageOriginY(for: pIdx, in: document)
            let snips = Self.mediaTitleSnippets(for: document, pageIndex: pIdx, pageOriginY: originY, page: page)
            if !snips.isEmpty {
                mediaSnippets.append((pageIndex: pIdx, snippets: snips))
            }
        }
        try? ftsIndex.replaceNoteSourceType(
            noteID: document.id,
            noteTitle: document.title,
            sourceType: "media",
            pageSnippets: mediaSnippets
        )
    }

    private static func mediaTitleSnippets(
        for document: VeritasDocument,
        pageIndex: Int,
        pageOriginY: Double,
        page: VeritasPage
    ) -> [RecognizedPageSnippet] {
        let isWhiteboard = (document.layoutMode == .whiteboard)
        let pageW = max(page.width, 1.0)
        let pageH = max(page.height, 1.0)
        var snippets: [RecognizedPageSnippet] = []
        for embed in document.mediaEmbeds where (isWhiteboard ? (pageIndex == 0) : (embed.pageIndex == pageIndex)) {
            let titleText = embed.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !titleText.isEmpty else { continue }
            let localY = embed.rect.y - pageOriginY
            let nx = max(0.0, min(0.98, embed.rect.x / pageW))
            let ny = max(0.0, min(0.98, localY / pageH))
            let nw = max(0.04, min(1.0 - nx, embed.rect.width / pageW))
            let nh = max(0.04, min(1.0 - ny, embed.rect.height / pageH))
            snippets.append(RecognizedPageSnippet(text: titleText, normalizedRect: RectD(x: nx, y: ny, width: nw, height: nh), sourceType: "media"))
        }
        return snippets
    }

    // MARK: - D02.3: Parent-Scoped Private Whiteboard Indexing

    private func livePrivateBoards(in document: VeritasDocument) -> [DocsPrivateBoard] {
        guard document.layoutMode == .textDocument, document.deletedAt == nil else { return [] }
        return Self.reachable(document.docsPrivateBoards, blocks: document.textBlocks ?? [])
    }

    private func loadPrivateBoardPayload(_ entry: DocsPrivateBoard, parentID: UUID) -> VeritasDocument? {
        let fm = FileManager.default
        guard !entry.payloadFilename.contains("/"), !entry.payloadFilename.contains("\\") else { return nil }
        let globalURL = assetsRootDirectory.appendingPathComponent(entry.payloadFilename)
        let legacyURL = assetsRootDirectory
            .appendingPathComponent(parentID.uuidString, isDirectory: true)
            .appendingPathComponent(entry.payloadFilename)
        let url = fm.fileExists(atPath: globalURL.path) ? globalURL : legacyURL
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              (try? PDFAndExportManager.validateAsset(entry.payloadFilename, bytes: data)) != nil else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let board = try? decoder.decode(VeritasDocument.self, from: data),
              board.layoutMode == .whiteboard else { return nil }
        return board
    }

    private func privateBoardTypedSnippets(for document: VeritasDocument) -> [RecognizedPageSnippet] {
        let boards = livePrivateBoards(in: document)
        guard !boards.isEmpty else { return [] }
        var out: [RecognizedPageSnippet] = []
        for board in boards {
            var seen = Set<String>()
            func add(_ text: String) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
                out.append(RecognizedPageSnippet(
                    text: trimmed,
                    normalizedRect: RectD(x: 0.08, y: 0.08, width: 0.84, height: 0.84),
                    sourceType: RecognizedPageSnippet.boardSource("typed", board)
                ))
            }
            add(board.title)
            if let searchable = board.searchableText, !searchable.isEmpty {
                add(searchable)
            } else if let payload = loadPrivateBoardPayload(board, parentID: document.id) {
                add(DocsPrivateBoardRules.extractSearchableText(from: payload))
            }
        }
        return out
    }

    private func privateBoardHandwritingSnippets(for document: VeritasDocument, complete: inout Bool) -> [RecognizedPageSnippet] {
        let boards = livePrivateBoards(in: document)
        guard !boards.isEmpty else { return [] }
        var out: [RecognizedPageSnippet] = []
        for board in boards {
            guard let payload = loadPrivateBoardPayload(board, parentID: document.id) else { complete = false; continue }
            guard !payload.strokes.isEmpty else { continue }
            let safeLang = payload.handwritingLanguage
                .replacingOccurrences(of: "_", with: "-")
                .replacingOccurrences(of: "/", with: "-")

            let safePayload = board.payloadFilename
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
            let cacheURL = imageOCRCacheDirectory.appendingPathComponent("privboard_v2_\(board.id.uuidString)_\(board.revision)_\(safePayload)_\(safeLang).json")
            if let cachedData = try? Data(contentsOf: cacheURL),
               let cached = try? JSONDecoder().decode([ImageOCREntry].self, from: cachedData) {
                for entry in cached where !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out.append(RecognizedPageSnippet(
                        text: entry.text,
                        normalizedRect: RectD(x: 0.08, y: 0.08, width: 0.84, height: 0.84),
                        sourceType: RecognizedPageSnippet.boardSource("handwriting", board)
                    ))
                }
                continue
            }
            let unionBounds = payload.strokes.dropFirst().reduce(payload.strokes[0].bounds) { $0.union($1.bounds) }
            let pageSize = CGSize(width: max(200.0, unionBounds.width + 72.0), height: max(200.0, unionBounds.height + 72.0))
            let originX = unionBounds.x - 36.0
            let originY = unionBounds.y - 36.0
            let shiftedStrokes = payload.strokes.map { stroke -> InkStroke in
                var copy = stroke
                copy.bounds = RectD(
                    x: stroke.bounds.x - originX,
                    y: stroke.bounds.y - originY,
                    width: stroke.bounds.width,
                    height: stroke.bounds.height
                )
                copy.segments = stroke.segments.map { seg in
                    var s = seg
                    s.p0 = Vec2(seg.p0.x - originX, seg.p0.y - originY)
                    s.p1 = Vec2(seg.p1.x - originX, seg.p1.y - originY)
                    s.cp1 = Vec2(seg.cp1.x - originX, seg.cp1.y - originY)
                    s.cp2 = Vec2(seg.cp2.x - originX, seg.cp2.y - originY)
                    return s
                }
                return copy
            }
            guard let rendered = renderStrokesForOCR(shiftedStrokes, pageSize: pageSize, pageOriginY: 0) else { complete = false; continue }
            var failed = false
            let entries = recognizeImageLocalEntries(on: rendered.image, languageCode: payload.handwritingLanguage) {
                failed = true
            }
            if failed { complete = false; continue }
            if let encoded = try? JSONEncoder().encode(entries) {
                try? encoded.write(to: cacheURL, options: .atomic)
            }
            for entry in entries where !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(RecognizedPageSnippet(
                    text: entry.text,
                    normalizedRect: RectD(x: 0.08, y: 0.08, width: 0.84, height: 0.84),
                    sourceType: RecognizedPageSnippet.boardSource("handwriting", board)
                ))
            }
        }
        return out
    }

    private static func typedSnippets(
        for document: VeritasDocument,
        pageIndex: Int,
        pageOriginY: Double,
        page: VeritasPage
    ) -> [RecognizedPageSnippet] {
        let isWhiteboard = (document.layoutMode == .whiteboard)
        let effectivePageIdx: (Int) -> Bool = { objPageIdx in
            isWhiteboard ? (pageIndex == 0) : (objPageIdx == pageIndex)
        }
        var snippets: [RecognizedPageSnippet] = []
        let pageW = max(page.width, 1.0)
        let pageH = max(page.height, 1.0)

        for box in document.textBoxes where effectivePageIdx(box.pageIndex) && !box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let localY = box.rect.y - pageOriginY
            let nx = max(0.0, min(0.98, box.rect.x / pageW))
            let ny = max(0.0, min(0.98, localY / pageH))
            let nw = max(0.02, min(1.0 - nx, box.rect.width / pageW))
            let nh = max(0.02, min(1.0 - ny, box.rect.height / pageH))
            snippets.append(RecognizedPageSnippet(text: box.text, normalizedRect: RectD(x: nx, y: ny, width: nw, height: nh), sourceType: "typed"))
        }

        if pageIndex == 0 && document.layoutMode == .textDocument {
            for term in TextBlockSearch.terms(in: document, includePrivateBoards: false) {
                snippets.append(RecognizedPageSnippet(text: term, normalizedRect: RectD(x: 0.08, y: 0.08, width: 0.84, height: 0.84), sourceType: "typed"))
            }
            let richBody = document.richBodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !richBody.isEmpty {
                snippets.append(RecognizedPageSnippet(text: richBody, normalizedRect: RectD(x: 0.08, y: 0.08, width: 0.84, height: 0.84), sourceType: "typed"))
            }
        }

        for table in document.tables where effectivePageIdx(table.pageIndex) {
            let calculation = TableCalculation(table)
            let joined = table.cells.map { cell in
                let rendered = calculation.display(cell)
                return rendered == cell.text ? cell.text : cell.text + " " + rendered
            }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " ")
            if !joined.isEmpty {
                let nx = max(0.0, min(0.98, table.rect.x / pageW))
                let ny = max(0.0, min(0.98, (table.rect.y - pageOriginY) / pageH))
                let nw = max(0.05, min(1.0 - nx, table.rect.width / pageW))
                let nh = max(0.05, min(1.0 - ny, table.rect.height / pageH))
                snippets.append(RecognizedPageSnippet(text: joined, normalizedRect: RectD(x: nx, y: ny, width: nw, height: nh), sourceType: "typed"))
            }
        }

        for map in document.mindMaps where effectivePageIdx(map.pageIndex) {
            let joined = map.nodes.map { $0.text }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: " ")
            if !joined.isEmpty {
                snippets.append(RecognizedPageSnippet(text: joined, normalizedRect: RectD(x: 0.1, y: 0.1, width: 0.8, height: 0.8), sourceType: "typed"))
            }
        }

        for pin in document.pins where effectivePageIdx(pin.pageIndex) {
            let titleText = pin.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !titleText.isEmpty else { continue }
            let localY = pin.position.y - pageOriginY
            let nx = max(0.0, min(0.96, (pin.position.x - 16.0) / pageW))
            let ny = max(0.0, min(0.96, (localY - 16.0) / pageH))
            snippets.append(RecognizedPageSnippet(text: titleText, normalizedRect: RectD(x: nx, y: ny, width: 0.08, height: 0.06), sourceType: "typed"))
        }

        return snippets
    }

    private func pageOriginY(for pageIndex: Int, in document: VeritasDocument) -> Double {
        guard document.layoutMode != .whiteboard, pageIndex > 0 else { return 0.0 }
        var y = 0.0
        for i in 0..<min(pageIndex, document.pages.count) {
            y += document.pages[i].height + VeritasPageLayout.gap
        }
        return y
    }

    private static func handwritingSignature(for strokes: [InkStroke]) -> String {
        guard !strokes.isEmpty else { return "0" }
        var hash: UInt64 = 14695981039346656037
        @inline(__always)
        func mix(_ value: UInt64) {
            hash ^= value
            hash &*= 1099511628211
        }
        mix(UInt64(strokes.count))
        for stroke in strokes {
            let uuid = stroke.id.uuid
            let hi = UInt64(uuid.0) | (UInt64(uuid.1) << 8) | (UInt64(uuid.2) << 16) | (UInt64(uuid.3) << 24)
                | (UInt64(uuid.4) << 32) | (UInt64(uuid.5) << 40) | (UInt64(uuid.6) << 48) | (UInt64(uuid.7) << 56)
            let lo = UInt64(uuid.8) | (UInt64(uuid.9) << 8) | (UInt64(uuid.10) << 16) | (UInt64(uuid.11) << 24)
                | (UInt64(uuid.12) << 32) | (UInt64(uuid.13) << 40) | (UInt64(uuid.14) << 48) | (UInt64(uuid.15) << 56)
            mix(hi)
            mix(lo)
            mix(UInt64(stroke.segments.count))
            mix(UInt64(bitPattern: Int64((stroke.bounds.x * 10.0).rounded())))
            mix(UInt64(bitPattern: Int64((stroke.bounds.y * 10.0).rounded())))
            mix(UInt64(bitPattern: Int64((stroke.bounds.width * 10.0).rounded())))
            mix(UInt64(bitPattern: Int64((stroke.bounds.height * 10.0).rounded())))
        }
        return "\(strokes.count)_\(String(hash, radix: 16))"
    }

    @discardableResult
    private func indexPageNow(
        document: VeritasDocument,
        pageIndex: Int,
        forcePDFReindex: Bool,
        forceHandwritingReindex: Bool = false
    ) -> Bool {
        guard let ftsIndex, pageIndex >= 0, pageIndex < document.pages.count else { return false }
        let page = document.pages[pageIndex]
        let pageOriginY: Double = {
            guard document.layoutMode != .whiteboard, pageIndex > 0 else { return 0.0 }
            var y = 0.0
            for i in 0..<pageIndex {
                y += document.pages[i].height + VeritasPageLayout.gap
            }
            return y
        }()
        // Index every stroke whose bounds overlap this page's vertical band, not
        // just those whose stored `pageIndex` matches. A stroke may now run across
        // a page seam onto the next page (and legacy notes can carry stale page
        // indices), so overlapping bounds keep both pages searchable.
        let pageStrokes: [InkStroke] = {
            if document.layoutMode == .whiteboard {
                return document.strokes.filter { $0.pageIndex == pageIndex }
            }
            let top = pageOriginY
            let bottom = pageOriginY + page.height
            return document.strokes.filter { stroke in
                stroke.bounds.maxY > top && stroke.bounds.minY < bottom
            }
        }()
        let pageTexts = document.textBoxes.filter { $0.pageIndex == pageIndex }
        let pageImages = document.images.filter { $0.pageIndex == pageIndex }
        let pageTables = document.tables.filter { $0.pageIndex == pageIndex }
        let pageMindMaps = document.mindMaps.filter { $0.pageIndex == pageIndex }
        let pageMediaEmbeds = document.mediaEmbeds.filter { $0.pageIndex == pageIndex }
        let pagePins = document.pins.filter { $0.pageIndex == pageIndex }
        let hasTextDocBody = (pageIndex == 0 && document.layoutMode == .textDocument)

        let shouldIndexPDF: Bool = {
            guard page.pdfAssetFilename != nil, page.pdfPageIndex != nil else { return false }
            if forcePDFReindex { return true }
            return !ftsIndex.hasIndexedSourceType(noteID: document.id, pageIndex: pageIndex, sourceType: "pdf")
        }()

        let boardVersion = hasTextDocBody ? Self.textIndexVersion(livePrivateBoards(in: document)) : nil
        let hwSignature = Self.handwritingSignature(for: pageStrokes) + (boardVersion.map { ":" + $0 } ?? "")
        let shouldIndexHandwriting: Bool = {
            if forcePDFReindex || forceHandwritingReindex { return true }
            if let boardVersion, ftsIndex.indexedPageSignature(noteID: document.id, pageIndex: 0, sourceType: "typed") != boardVersion {
                return true
            }
            let storedSig = ftsIndex.indexedPageSignature(noteID: document.id, pageIndex: pageIndex, sourceType: "handwriting")
            if let storedSig {
                return storedSig != hwSignature
            }
            // Legacy notes indexed before `indexed_page_state`: if strokes exist and no
            // signature was saved yet, index once to record it; empty pages skip.
            return !pageStrokes.isEmpty || ftsIndex.hasIndexedSourceType(noteID: document.id, pageIndex: pageIndex, sourceType: "handwriting")
        }()

        let hasTypedOrImageContent = !pageTexts.isEmpty || !pageImages.isEmpty || !pageTables.isEmpty || !pageMindMaps.isEmpty || !pageMediaEmbeds.isEmpty || !pagePins.isEmpty || hasTextDocBody
        if !shouldIndexPDF && !shouldIndexHandwriting && !hasTypedOrImageContent {
            // Clear stale typed/media/image FTS5 rows if those elements were all removed,
            // then return early without triggering Vision OCR work.
            let staleTypes: Set<String> = ["typed", "media", "image"]
            if ftsIndex.hasIndexedSourceType(noteID: document.id, pageIndex: pageIndex, sourceType: "typed")
                || ftsIndex.hasIndexedSourceType(noteID: document.id, pageIndex: pageIndex, sourceType: "media")
                || ftsIndex.hasIndexedSourceType(noteID: document.id, pageIndex: pageIndex, sourceType: "image") {
                try? ftsIndex.replacePageIndex(
                    noteID: document.id,
                    noteTitle: document.title,
                    pageIndex: pageIndex,
                    snippets: [],
                    deletingOnlySourceTypes: staleTypes
                )
            }
            return false
        }

        let sp = VeritasTelemetry.shared.signposter.beginInterval("OCRPage")
        defer { VeritasTelemetry.shared.signposter.endInterval("OCRPage", sp) }
        var performedExpensiveWork = false

        var snippets: [RecognizedPageSnippet] = []

        // 1. Index typed text boxes, rich body, tables, mind maps & pins, plus self-added media titles ("media")
        snippets.append(contentsOf: Self.typedSnippets(
            for: document,
            pageIndex: pageIndex,
            pageOriginY: pageOriginY,
            page: page
        ))
        snippets.append(contentsOf: Self.mediaTitleSnippets(
            for: document,
            pageIndex: pageIndex,
            pageOriginY: pageOriginY,
            page: page
        ))

        // 2. Index embedded PDF text layer OR run Vision OCR on scanned PDF pages (only when not yet indexed!)
        if shouldIndexPDF,
           let pdfName = page.pdfAssetFilename,
           let pdfIdx = page.pdfPageIndex {
            // Priority 1: PDFKit pages and Vision requests are never released on their own, so a
            // 300-page book can leak ~2.7 threads / 20 MB per rendered page. Scope each page's
            // document inside its own autoreleasepool and drop it the moment the page is indexed.
            autoreleasepool {
            let legacyURL = assetsRootDirectory
                .appendingPathComponent(document.id.uuidString, isDirectory: true)
                .appendingPathComponent(pdfName)
            let globalURL = assetsRootDirectory.appendingPathComponent(pdfName)
            let pdfURL = FileManager.default.fileExists(atPath: legacyURL.path) ? legacyURL : globalURL
            if let pdfDoc = PDFDocument(url: pdfURL),
               let pdfPage = pdfDoc.page(at: pdfIdx) {
                performedExpensiveWork = true
                let crop = pdfPage.bounds(for: .cropBox)
                let isRotated = (pdfPage.rotation % 180 != 0)
                let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
                let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
                let pageTx = pdfPage.transform(for: .cropBox)
                let rawPDFText = pdfPage.string ?? ""
                let trimmedPDF = rawPDFText.trimmingCharacters(in: .whitespacesAndNewlines)

                if !trimmedPDF.isEmpty {
                    let nsText = rawPDFText as NSString
                    var cursor = 0
                    var validLineRects = 0
                    var lineSnippets: [RecognizedPageSnippet] = []
                    while cursor < nsText.length {
                        let lineRange = nsText.lineRange(for: NSRange(location: cursor, length: 0))
                        let lineStr = nsText.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !lineStr.isEmpty {
                            if let selection = pdfPage.selection(for: lineRange) {
                                let subLines = selection.selectionsByLine()
                                let pieces = subLines.isEmpty ? [selection] : subLines
                                var didAddSubLine = false
                                for sub in pieces {
                                    let sb = sub.bounds(for: pdfPage)
                                    let subText = (sub.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !sb.isEmpty, sb.width > 0.5, sb.height > 0.5 {
                                        let tb = sb.applying(pageTx)
                                        let nx = max(0.0, min(0.98, Double(tb.minX) / uprightW))
                                        let nw = max(0.02, min(1.0 - nx, Double(tb.width) / uprightW))
                                        let nh = max(0.015, min(1.0, Double(tb.height) / uprightH))
                                        let nyBottom = Double(tb.minY) / uprightH
                                        let nyTop = max(0.0, min(0.98, 1.0 - nyBottom - nh))
                                        let rect = RectD(x: nx, y: nyTop, width: nw, height: nh)
                                        lineSnippets.append(RecognizedPageSnippet(
                                            text: subText.isEmpty ? lineStr : subText,
                                            normalizedRect: rect,
                                            sourceType: "pdf"
                                        ))
                                        validLineRects += 1
                                        didAddSubLine = true
                                    }
                                }
                                // Also index word-level bounding boxes so single-word searches highlight exact words
                                let subStr = (subTextStringFallback(selection: selection) as NSString)
                                let fullRange = NSRange(location: 0, length: nsText.length)
                                _ = (subStr, fullRange)
                                nsText.enumerateSubstrings(in: lineRange, options: .byWords) { word, wRange, _, _ in
                                    guard let word, !word.isEmpty,
                                          let wSel = pdfPage.selection(for: wRange) else { return }
                                    let wb = wSel.bounds(for: pdfPage)
                                    guard !wb.isEmpty, wb.width > 0.5, wb.height > 0.5 else { return }
                                    let twb = wb.applying(pageTx)
                                    let wnx = max(0.0, min(0.99, Double(twb.minX) / uprightW))
                                    let wnw = max(0.008, min(1.0 - wnx, Double(twb.width) / uprightW))
                                    let wnh = max(0.01, min(1.0, Double(twb.height) / uprightH))
                                    let wny = max(0.0, min(0.99, 1.0 - (Double(twb.minY) / uprightH) - wnh))
                                    lineSnippets.append(RecognizedPageSnippet(
                                        text: word,
                                        normalizedRect: RectD(x: wnx, y: wny, width: wnw, height: wnh),
                                        sourceType: "pdf"
                                    ))
                                }
                                if !didAddSubLine {
                                    lineSnippets.append(RecognizedPageSnippet(
                                        text: lineStr,
                                        normalizedRect: RectD(x: 0.05, y: 0.05, width: 0.90, height: 0.05),
                                        sourceType: "pdf"
                                    ))
                                }
                            } else {
                                lineSnippets.append(RecognizedPageSnippet(
                                    text: lineStr,
                                    normalizedRect: RectD(x: 0.05, y: 0.05, width: 0.90, height: 0.05),
                                    sourceType: "pdf"
                                ))
                            }
                        }
                        let nextCursor = NSMaxRange(lineRange)
                        if nextCursor <= cursor { break }
                        cursor = nextCursor
                    }
                    // For rotated PDFs where PDFKit selection bounds fail or invert, Vision OCR on rendered upright image recovers accurate boxes
                    if pdfPage.rotation % 360 != 0 || validLineRects == 0,
                       let scannedCG = renderPDFPageForOCR(pdfPage) {
                        let ocrRects = performVisionOCR(
                            on: scannedCG,
                            languageCode: document.handwritingLanguage,
                            sourceType: "pdf",
                            drawRect: nil,
                            pageSize: CGSize(width: page.width, height: page.height)
                        )
                        if !ocrRects.isEmpty {
                            snippets.append(contentsOf: ocrRects)
                        } else {
                            snippets.append(contentsOf: lineSnippets)
                        }
                    } else {
                        snippets.append(contentsOf: lineSnippets)
                    }
                } else if let scannedCG = renderPDFPageForOCR(pdfPage) {
                    let pdfOCR = performVisionOCR(
                        on: scannedCG,
                        languageCode: document.handwritingLanguage,
                        sourceType: "pdf",
                        drawRect: nil,
                        pageSize: CGSize(width: page.width, height: page.height)
                    )
                    snippets.append(contentsOf: pdfOCR)
                }
                AppLogManager.shared.log(.info, category: "OCR", "Indexed PDF page \(pageIndex + 1) of '\(document.title)': \(snippets.count) snippets")
            }
            }  // autoreleasepool: release this page's PDFDocument + Vision buffers now
        }

        // 2b. Index text inside embedded Images / Photos (with SHA-256 deduplicated OCR cache)
        let clampToPage = (document.layoutMode != .whiteboard)
        for imgObj in pageImages {
            snippets.append(contentsOf: recognizedSnippetsForImage(
                imgObj,
                noteID: document.id,
                languageCode: document.handwritingLanguage,
                pageOriginY: pageOriginY,
                pageSize: CGSize(width: page.width, height: page.height),
                clampToPage: clampToPage
            ))
        }

        // 3. Render handwritten ink relative to this page's origin (fixes Page 2+ blank OCR images!)
        if shouldIndexHandwriting,
           !pageStrokes.isEmpty,
           let rendered = renderStrokesForOCR(pageStrokes, pageSize: CGSize(width: page.width, height: page.height), pageOriginY: pageOriginY) {
            let inkOCR = performVisionOCR(
                on: rendered.image,
                languageCode: document.handwritingLanguage,
                sourceType: "handwriting",
                drawRect: rendered.drawRect,
                pageSize: CGSize(width: page.width, height: page.height)
            )
            snippets.append(contentsOf: inkOCR)
            performedExpensiveWork = true
            // Explicit handwriting breadcrumb: this pipeline previously logged nothing, so a
            // note that failed to appear in search had no trace to diagnose against.
            AppLogManager.shared.log(
                .info,
                category: "OCR",
                "Indexed handwriting page \(pageIndex + 1) of '\(document.title)': \(inkOCR.count) snippets from \(pageStrokes.count) strokes"
            )
        }

        // A page refresh replaces all rows in each refreshed family.
        var boardsComplete = true
        if pageIndex == 0, document.layoutMode == .textDocument {
            snippets.append(contentsOf: privateBoardTypedSnippets(for: document))
            if shouldIndexHandwriting {
                snippets.append(contentsOf: privateBoardHandwritingSnippets(for: document, complete: &boardsComplete))
            }
        }
        var deleteTypes: Set<String> = ["typed", "media", "image"]
        if shouldIndexPDF { deleteTypes.insert("pdf") }
        if shouldIndexHandwriting { deleteTypes.insert("handwriting") }
        do {
            try ftsIndex.replacePageIndex(noteID: document.id, noteTitle: document.title, pageIndex: pageIndex,
                                          snippets: snippets, deletingOnlySourceTypes: deleteTypes)
        } catch {
            AppLogManager.shared.log(.error, category: "OCR", "Could not publish page search rows")
            return performedExpensiveWork
        }
        if let boardVersion, shouldIndexHandwriting {
            ftsIndex.markPageSourceIndexed(noteID: document.id, pageIndex: 0, sourceType: "typed",
                                           signature: boardsComplete ? boardVersion : "private-boards-retry")
        }
        if shouldIndexPDF {
            ftsIndex.markPageSourceIndexed(noteID: document.id, pageIndex: pageIndex, sourceType: "pdf", signature: "1")
        }
        if shouldIndexHandwriting {
            ftsIndex.markPageSourceIndexed(noteID: document.id, pageIndex: pageIndex, sourceType: "handwriting", signature: boardsComplete ? hwSignature : "private-boards-retry")
        }
        // Only an expensive page advances the rate clock; cheap pages must never throttle.
        if performedExpensiveWork {
            lastPageIndexedAt = Date()
        }
        return performedExpensiveWork
    }

    private func recognizedSnippetsForImage(
        _ imgObj: VeritasImageObject,
        noteID: UUID,
        languageCode: String,
        pageOriginY: Double,
        pageSize: CGSize,
        clampToPage: Bool
    ) -> [RecognizedPageSnippet] {
        let globalURL = assetsRootDirectory.appendingPathComponent(imgObj.assetFilename)
        let legacyURL = assetsRootDirectory
            .appendingPathComponent(noteID.uuidString, isDirectory: true)
            .appendingPathComponent(imgObj.assetFilename)
        let imgURL = FileManager.default.fileExists(atPath: globalURL.path) ? globalURL : legacyURL
        let entries = cachedOrRecognizeImageOCR(
            assetFilename: imgObj.assetFilename,
            fileURL: imgURL,
            languageCode: languageCode
        )
        guard !entries.isEmpty else { return [] }
        let localImgRect = CGRect(
            x: imgObj.rect.x,
            y: imgObj.rect.y - pageOriginY,
            width: max(20.0, imgObj.rect.width),
            height: max(20.0, imgObj.rect.height)
        )
        return entries.map { entry in
            RecognizedPageSnippet(
                text: entry.text,
                normalizedRect: Self.projectTopLeftNormBox(
                    entry.localNormBox,
                    drawRect: localImgRect,
                    pageSize: pageSize,
                    clampToPage: clampToPage
                ),
                sourceType: "image"
            )
        }
    }

    private func cachedOrRecognizeImageOCR(
        assetFilename: String,
        fileURL: URL,
        languageCode: String
    ) -> [ImageOCREntry] {
        let safeAsset = assetFilename
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let safeLang = languageCode
            .replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        let key = "\(safeAsset)_\(safeLang)"

        if let mem = memoryImageOCRCache[key] {
            return mem
        }
        let diskURL = imageOCRCacheDirectory.appendingPathComponent("\(key).json")
        if let data = try? Data(contentsOf: diskURL),
           let decoded = try? JSONDecoder().decode([ImageOCREntry].self, from: data) {
            if memoryImageOCRCache.count >= 256 {
                memoryImageOCRCache.removeAll(keepingCapacity: true)
            }
            memoryImageOCRCache[key] = decoded
            return decoded
        }

        guard let uiImg = UIImage(contentsOfFile: fileURL.path), let cgImg = uiImg.cgImage else {
            return []
        }
        let entries = recognizeImageLocalEntries(on: cgImg, languageCode: languageCode)
        if memoryImageOCRCache.count >= 256 {
            memoryImageOCRCache.removeAll(keepingCapacity: true)
        }
        memoryImageOCRCache[key] = entries
        if let encoded = try? JSONEncoder().encode(entries) {
            try? encoded.write(to: diskURL, options: .atomic)
        }
        return entries
    }

    private func recognizeImageLocalEntries(on cgImage: CGImage, languageCode: String, onFailure: () -> Void = {}) -> [ImageOCREntry] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let primaryLang = languageCode.replacingOccurrences(of: "_", with: "-")
        request.recognitionLanguages = primaryLang == "en-US" ? ["en-US"] : [primaryLang, "en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observations = request.results else {
            onFailure()
            return []
        }

        var out: [ImageOCREntry] = []
        @inline(__always)
        func toTopLeftNorm(_ box: CGRect) -> RectD {
            RectD(
                x: Double(box.origin.x),
                y: Double(1.0 - box.origin.y - box.size.height),
                width: Double(box.size.width),
                height: Double(box.size.height)
            )
        }
        for obs in observations {
            guard let top = obs.topCandidates(1).first else { continue }
            let str = top.string
            out.append(ImageOCREntry(text: str, localNormBox: toTopLeftNorm(obs.boundingBox)))
            let ns = str as NSString
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { word, wRange, _, _ in
                guard let word, !word.isEmpty,
                      let swiftRange = Range(wRange, in: str),
                      let wordObs = try? top.boundingBox(for: swiftRange) else { return }
                out.append(ImageOCREntry(text: word, localNormBox: toTopLeftNorm(wordObs.boundingBox)))
            }
        }
        return out
    }

    private static func projectTopLeftNormBox(
        _ localBox: RectD,
        drawRect: CGRect?,
        pageSize: CGSize,
        clampToPage: Bool
    ) -> RectD {
        guard let dr = drawRect, pageSize.width > 1, pageSize.height > 1 else {
            return localBox
        }
        let absX = dr.origin.x + localBox.x * Double(dr.width)
        let absY = dr.origin.y + localBox.y * Double(dr.height)
        let absW = localBox.width * Double(dr.width)
        let absH = localBox.height * Double(dr.height)
        let rawX = absX / Double(pageSize.width)
        let rawY = absY / Double(pageSize.height)
        let rawW = max(0.004, absW / Double(pageSize.width))
        let rawH = max(0.004, absH / Double(pageSize.height))
        if clampToPage {
            let nx = max(0.0, min(0.99, rawX))
            let ny = max(0.0, min(0.99, rawY))
            let nw = max(0.008, min(1.0 - nx, rawW))
            let nh = max(0.008, min(1.0 - ny, rawH))
            return RectD(x: nx, y: ny, width: nw, height: nh)
        }
        return RectD(x: rawX, y: rawY, width: rawW, height: rawH)
    }

    private func performVisionOCR(
        on cgImage: CGImage,
        languageCode: String,
        sourceType: String,
        drawRect: CGRect?,
        pageSize: CGSize
    ) -> [RecognizedPageSnippet] {
        let entries = recognizeImageLocalEntries(on: cgImage, languageCode: languageCode)
        return entries.map { entry in
            RecognizedPageSnippet(
                text: entry.text,
                normalizedRect: Self.projectTopLeftNormBox(
                    entry.localNormBox,
                    drawRect: drawRect,
                    pageSize: pageSize,
                    clampToPage: true
                ),
                sourceType: sourceType
            )
        }
    }

    private func subTextStringFallback(selection: PDFSelection) -> String {
        selection.string ?? ""
    }

    private func renderPDFPageForOCR(_ pdfPage: PDFPage) -> CGImage? {
        let crop = pdfPage.bounds(for: .cropBox)
        let isRotated = (pdfPage.rotation % 180 != 0)
        let uprightW = isRotated ? crop.height : crop.width
        let uprightH = isRotated ? crop.width : crop.height
        guard uprightW > 1, uprightH > 1 else { return nil }
        let targetW = min(max(Int(uprightW * 2.5), 1100), 2600)
        let scale = CGFloat(targetW) / uprightW
        let targetH = max(64, min(3600, Int((uprightH * scale).rounded())))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetW, height: targetH), format: format)
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))
            cg.translateBy(x: 0, y: CGFloat(targetH))
            cg.scaleBy(x: scale, y: -scale)
            pdfPage.draw(with: .cropBox, to: cg)
        }
        return img.cgImage
    }

    private func renderStrokesForOCR(_ strokes: [InkStroke], pageSize: CGSize, pageOriginY: Double) -> (image: CGImage, drawRect: CGRect)? {
        let margin: CGFloat = 36.0
        let unionRect = strokes.dropFirst().reduce(strokes[0].bounds) { $0.union($1.bounds) }
        let rawBounds = pageSize.width > 1600
            ? CGRect(x: unionRect.x, y: unionRect.y, width: max(unionRect.width, 100), height: max(unionRect.height, 100))
            : CGRect(origin: .zero, size: pageSize)
        let drawBounds = rawBounds.insetBy(dx: -margin, dy: -margin)

        let targetW = min(max(Int(drawBounds.width * 3.0), 1024), 3200)
        let scale = CGFloat(targetW) / max(drawBounds.width, 1)
        let targetH = max(64, min(4200, Int((drawBounds.height * scale).rounded())))
        let mappedDrawRect = CGRect(
            x: drawBounds.origin.x,
            y: drawBounds.origin.y,
            width: CGFloat(targetW) / scale,
            height: CGFloat(targetH) / scale
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetW, height: targetH), format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))

            cg.scaleBy(x: scale, y: scale)
            cg.translateBy(x: -drawBounds.origin.x, y: -drawBounds.origin.y - CGFloat(pageOriginY))
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setFillColor(UIColor.black.cgColor)

            let denseStride = strokes.count > 1500 ? 2 : 1
            for strokeIdx in stride(from: 0, to: strokes.count, by: denseStride) {
                let stroke = strokes[strokeIdx]
                guard stroke.tool != .highlighter else { continue }
                for seg in stroke.segments {
                    let w = CGFloat(max(2.4, (seg.width0 + seg.width1) * 0.65))
                    if seg.p0.distance(to: seg.p1) < 1.2 {
                        let r = w * 0.5
                        cg.fillEllipse(in: CGRect(x: seg.p0.x - r, y: seg.p0.y - r, width: w, height: w))
                    } else {
                        cg.beginPath()
                        cg.move(to: CGPoint(x: seg.p0.x, y: seg.p0.y))
                        cg.addCurve(
                            to: CGPoint(x: seg.p1.x, y: seg.p1.y),
                            control1: CGPoint(x: seg.cp1.x, y: seg.cp1.y),
                            control2: CGPoint(x: seg.cp2.x, y: seg.cp2.y)
                        )
                        cg.setLineWidth(w)
                        cg.strokePath()
                    }
                }
            }
        }
        guard let cgImg = image.cgImage else { return nil }
        return (cgImg, mappedDrawRect)
    }
}
