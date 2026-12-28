import Foundation
import UIKit
import PDFKit
import Vision
import ImageIO
import DocumentModel

/// Shared bounded background renderer (`OperationQueue`) and serialized PDFKit gate
/// for library and page-drawer thumbnails. Keeping PDFKit work off Swift Concurrency's
/// cooperative pool prevents NSLock thread-pool starvation when many cards render at once.
public final class VeritasThumbnailPipeline: @unchecked Sendable {
    public static let shared = VeritasThumbnailPipeline()

    private let renderQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.veritas.thumbnailRender"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()

    private let locksGuard = NSLock()
    private var pdfLocksByPath: [String: NSLock] = [:]
    private let pdfCache = NSCache<NSString, PDFDocument>()
    private let callbacksLock = NSLock()

    /// One queued/executing render for a `String` key plus everyone awaiting it.
    /// Reference type so a later (`userInitiated`) waiter can bump the shared
    /// operation's `queuePriority` and so late joins are never lost.
    private final class RenderEntry: @unchecked Sendable {
        var waiters: [RenderWaiter]
        weak var operation: Operation?
        init(waiters: [RenderWaiter]) { self.waiters = waiters }
    }

    private struct RenderWaiter {
        let continuation: CheckedContinuation<UIImage?, Never>
        let isCancelled: @Sendable () -> Bool
    }

    private var activeRenders: [String: RenderEntry] = [:]

    private init() {
        pdfCache.countLimit = 24
    }

    private func lock(for path: String) -> NSLock {
        locksGuard.lock()
        defer { locksGuard.unlock() }
        if let existing = pdfLocksByPath[path] {
            return existing
        }
        let created = NSLock()
        pdfLocksByPath[path] = created
        return created
    }

    /// Returns an **unshared** `PDFDocument` for `url`. This never hands out the process-wide
    /// cached instance, so background `renderQueue` threads can never render/mutate the same
    /// `PDFDocument` concurrently with the main thread. Prefer `withPDFDocument(at:)` for any
    /// PDFKit reads, draws, or selection work so per-file access stays serialized.
    public func pdfDocument(at url: URL) -> PDFDocument? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return PDFDocument(url: url)
    }

    /// Runs `body` with the per-file lock held across the cache lookup/load **and** the
    /// execution of `body(pdfDoc)`. All `PDFPage` reads, draws, and text selections must
    /// happen inside this closure so a shared `PDFDocument` is never touched concurrently.
    /// The closure is non-escaping and may safely return a value.
    public func withPDFDocument<T>(at url: URL, _ body: (PDFDocument?) -> T) -> T {
        let fileLock = lock(for: url.path)
        fileLock.lock()
        defer { fileLock.unlock() }
        let k = url.path as NSString
        let pdfDoc: PDFDocument?
        if let cached = pdfCache.object(forKey: k) {
            pdfDoc = cached
        } else if FileManager.default.fileExists(atPath: url.path),
                  let loaded = PDFDocument(url: url) {
            pdfCache.setObject(loaded, forKey: k)
            pdfDoc = loaded
        } else {
            pdfDoc = nil
        }
        return body(pdfDoc)
    }

    public func pdfThumbnailImage(at url: URL, pageIndex: Int, size: CGSize) -> UIImage? {
        let fileLock = lock(for: url.path)
        fileLock.lock()
        defer { fileLock.unlock() }
        let k = url.path as NSString
        let pdfDoc: PDFDocument?
        if let cached = pdfCache.object(forKey: k) {
            pdfDoc = cached
        } else if FileManager.default.fileExists(atPath: url.path),
                  let loaded = PDFDocument(url: url) {
            pdfCache.setObject(loaded, forKey: k)
            pdfDoc = loaded
        } else {
            pdfDoc = nil
        }
        guard let pdfPage = pdfDoc?.page(at: pageIndex) else { return nil }
        return pdfPage.thumbnail(of: size, for: .cropBox)
    }

    public func drawPDFPage(
        at url: URL,
        pageIndex: Int,
        in cg: CGContext,
        targetRect: CGRect,
        fillWhiteBackground: Bool = true
    ) -> Bool {
        let fileLock = lock(for: url.path)
        fileLock.lock()
        defer { fileLock.unlock() }
        let k = url.path as NSString
        let pdfDoc: PDFDocument?
        if let cached = pdfCache.object(forKey: k) {
            pdfDoc = cached
        } else if FileManager.default.fileExists(atPath: url.path),
                  let loaded = PDFDocument(url: url) {
            pdfCache.setObject(loaded, forKey: k)
            pdfDoc = loaded
        } else {
            pdfDoc = nil
        }
        guard let pdfPage = pdfDoc?.page(at: pageIndex) else { return false }
        if max(targetRect.width, targetRect.height) <= 220 {
            let thumb = pdfPage.thumbnail(of: targetRect.size, for: .cropBox)
            cg.saveGState()
            if fillWhiteBackground {
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(targetRect)
            }
            UIGraphicsPushContext(cg)
            thumb.draw(in: targetRect)
            UIGraphicsPopContext()
            cg.restoreGState()
            return true
        }
        let crop = pdfPage.bounds(for: .cropBox)
        let isRotated = (pdfPage.rotation % 180 != 0)
        let uW = max(1.0, isRotated ? crop.height : crop.width)
        let uH = max(1.0, isRotated ? crop.width : crop.height)
        let sx = targetRect.width / uW
        let sy = targetRect.height / uH
        let fitScale = min(sx, sy)
        let dx = targetRect.minX + (targetRect.width - uW * fitScale) * 0.5
        let dy = targetRect.minY + (targetRect.height - uH * fitScale) * 0.5
        cg.saveGState()
        cg.interpolationQuality = .low
        if fillWhiteBackground {
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(targetRect)
        }
        cg.translateBy(x: dx, y: targetRect.minY + targetRect.height - (dy - targetRect.minY))
        cg.scaleBy(x: fitScale, y: -fitScale)
        pdfPage.draw(with: .cropBox, to: cg)
        cg.restoreGState()
        return true
    }

    /// Deduplicates concurrent thumbnail requests for `key` on a bounded `OperationQueue`.
    /// Every awaited caller is guaranteed to receive the result when the render finishes,
    /// without blocking any Swift Concurrency cooperative thread.
    public func enqueueRender(key: String, work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
        await enqueueRender(key: key, priority: .normal, isCancelled: { false }, work: work)
    }

    /// Priority- and cancellation-aware variant. A higher-priority waiter joining an
    /// already-queued render bumps the shared operation's `queuePriority`; the render is
    /// skipped only when **every** waiter has cancelled. Late joins are captured before
    /// the continuations are drained, so no waiter is ever dropped.
    public func enqueueRender(
        key: String,
        priority: VeritasThumbnailPriority,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        work: @escaping @Sendable () -> UIImage?
    ) async -> UIImage? {
        await withCheckedContinuation { continuation in
            callbacksLock.lock()
            if let existing = activeRenders[key] {
                existing.waiters.append(RenderWaiter(continuation: continuation, isCancelled: isCancelled))
                if let operation = existing.operation,
                   priority.queuePriority.rawValue > operation.queuePriority.rawValue {
                    operation.queuePriority = priority.queuePriority
                }
                callbacksLock.unlock()
                return
            }
            let entry = RenderEntry(waiters: [RenderWaiter(continuation: continuation, isCancelled: isCancelled)])
            let operation = BlockOperation()
            operation.queuePriority = priority.queuePriority
            entry.operation = operation
            activeRenders[key] = entry
            callbacksLock.unlock()

            operation.addExecutionBlock { [weak self] in
                guard let self else { return }
                self.callbacksLock.lock()
                let anyAlive = entry.waiters.contains { !$0.isCancelled() }
                self.callbacksLock.unlock()

                let image: UIImage? = anyAlive ? work() : nil

                // Drain under the same lock that guards appends so a late joiner
                // is either included here or starts a fresh entry of its own.
                self.callbacksLock.lock()
                if self.activeRenders[key] === entry {
                    self.activeRenders.removeValue(forKey: key)
                }
                let waiters = entry.waiters
                self.callbacksLock.unlock()

                for waiter in waiters {
                    waiter.continuation.resume(returning: image)
                }
            }
            renderQueue.addOperation(operation)
        }
    }
}

/// Relative scheduling priority for queued thumbnail renders. Visible library cards
/// use `.userInitiated` so they preempt background pre-warms for the same key.
public enum VeritasThumbnailPriority: Sendable {
    case background
    case normal
    case userInitiated

    var queuePriority: Operation.QueuePriority {
        switch self {
        case .background: return .veryLow
        case .normal: return .normal
        case .userInitiated: return .high
        }
    }
}

/// Handles importing PDFs onto document pages and exporting crisp vector PDFs & JSON notes.
public enum PDFAndExportManager {
    public static func isPageEmpty(_ pageIndex: Int, in document: VeritasDocument) -> Bool {
        guard document.pages.indices.contains(pageIndex) else { return true }
        if document.pages[pageIndex].pdfAssetFilename != nil { return false }
        let band = pageBand(pageIndex, in: document)
        func onPage(_ minY: Double, _ maxY: Double) -> Bool { maxY > band.top && minY < band.bottom }
        if document.strokes.contains(where: { onPage($0.bounds.minY, $0.bounds.maxY) }) { return false }
        if document.shapes.contains(where: { onPage($0.rect.minY, $0.rect.maxY) }) { return false }
        if document.tapes.contains(where: { tape in
            let pts = tape.pathPoints
            guard let first = pts.first else { return false }
            var lo = first.y, hi = first.y
            for p in pts { lo = min(lo, p.y); hi = max(hi, p.y) }
            return onPage(lo - tape.thickness, hi + tape.thickness)
        }) { return false }
        if document.textBoxes.contains(where: { onPage($0.rect.minY, $0.rect.maxY) }) { return false }
        if document.images.contains(where: { onPage($0.rect.minY, $0.rect.maxY) }) { return false }
        if document.stickers.contains(where: { onPage($0.rect.minY, $0.rect.maxY) }) { return false }
        if document.mediaEmbeds.contains(where: { onPage($0.rect.minY, $0.rect.maxY) }) { return false }
        if document.tables.contains(where: { onPage($0.rect.minY, $0.rect.maxY) }) { return false }
        if document.mindMaps.contains(where: { map in
            guard let first = map.nodes.first else { return false }
            var lo = first.position.y, hi = first.position.y
            for n in map.nodes { lo = min(lo, n.position.y); hi = max(hi, n.position.y) }
            return onPage(lo - 40, hi + 40)
        }) { return false }
        if document.pins.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if pageIndex == 0 && document.layoutMode == .textDocument {
            if !document.richBodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
        }
        return true
    }

    /// Resolves a shared `Assets/<sha256>.<ext>` file first, falling back to the
    /// legacy per-note `Assets/<noteID>/` folder for older libraries.
    public static func resolveAssetURL(filename: String, assetDirectory: URL) -> URL {
        let fm = FileManager.default
        let global = assetDirectory.deletingLastPathComponent().appendingPathComponent(filename)
        if fm.fileExists(atPath: global.path) { return global }
        let legacy = assetDirectory.appendingPathComponent(filename)
        if fm.fileExists(atPath: legacy.path) { return legacy }
        return global
    }

    @discardableResult
    public static func appendPDFPages(
        pdfURL: URL,
        to document: inout VeritasDocument,
        assetDirectory: URL,
        preferredInsertionPage: Int? = nil,
        whiteboardVisibleCenter: Vec2? = nil,
        deduplicationStore: VeritasLibraryStore? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> Int {
        if shouldCancel?() == true { throw CancellationError() }
        let filename: String
        let resolvedSourceURL: URL
        if let deduplicationStore {
            try FileManager.default.createDirectory(at: deduplicationStore.assetsDirectory, withIntermediateDirectories: true)
            filename = try deduplicationStore.importDeduplicatedPDF(from: pdfURL)
            resolvedSourceURL = deduplicationStore.globalAssetURL(for: filename)
        } else {
            try FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
            let baseName = pdfURL.lastPathComponent
            var candidate = baseName
            var dest = assetDirectory.appendingPathComponent(candidate)
            if FileManager.default.fileExists(atPath: dest.path) {
                let stem = pdfURL.deletingPathExtension().lastPathComponent
                let ext = pdfURL.pathExtension.isEmpty ? "pdf" : pdfURL.pathExtension
                candidate = "\(stem)_\(UUID().uuidString.prefix(6)).\(ext)"
                dest = assetDirectory.appendingPathComponent(candidate)
            }
            try FileManager.default.copyItem(at: pdfURL, to: dest)
            filename = candidate
            resolvedSourceURL = dest
        }

        if shouldCancel?() == true { throw CancellationError() }
        guard let pdf = PDFDocument(url: resolvedSourceURL), pdf.pageCount > 0 else {
            throw NSError(domain: "VeritasDocumentIO", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid PDF document"])
        }

        let rawDisplayName = pdfURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let pdfDisplayName = rawDisplayName.isEmpty ? "Imported PDF" : rawDisplayName

        var importedPages: [VeritasPage] = []
        importedPages.reserveCapacity(pdf.pageCount)
        let targetWidth = (document.layoutMode == .whiteboard) ? 520.0 : (document.pages.first?.width ?? 612.0)
        for pageIdx in 0..<pdf.pageCount {
            if pageIdx & 31 == 0, shouldCancel?() == true {
                throw CancellationError()
            }
            autoreleasepool {
                guard let pdfPage = pdf.page(at: pageIdx) else { return }
                let crop = pdfPage.bounds(for: .cropBox)
                let isRotated = (pdfPage.rotation % 180 != 0)
                let uprightW = isRotated ? crop.height : crop.width
                let uprightH = isRotated ? crop.width : crop.height
                let aspect = uprightH / max(uprightW, 1)
                let scaledHeight = targetWidth * aspect
                importedPages.append(VeritasPage(
                    index: pageIdx,
                    width: targetWidth,
                    height: scaledHeight,
                    pdfAssetFilename: filename,
                    pdfDisplayName: pdfDisplayName,
                    pdfPageIndex: pageIdx
                ))
            }
        }
        return insertImportedPages(
            importedPages,
            into: &document,
            targetWidth: targetWidth,
            preferredInsertionPage: preferredInsertionPage,
            whiteboardVisibleCenter: whiteboardVisibleCenter
        )
    }

    /// Fast path for freshly generated uniform-size PDFs (e.g. EPUB/FB2/MOBI): writes the
    /// deduplicated asset once from memory and skips re-parsing thousands of `PDFPage` boxes.
    @discardableResult
    public static func appendFixedSizePDFPages(
        pdfData: Data,
        displayName: String,
        pageCount: Int,
        pageSize: CGSize,
        to document: inout VeritasDocument,
        preferredInsertionPage: Int? = nil,
        whiteboardVisibleCenter: Vec2? = nil,
        store: VeritasLibraryStore
    ) throws -> Int {
        guard pageCount > 0 else { return 0 }
        let filename = try store.importDeduplicatedAssetDataOrThrow(pdfData, fileExtension: "pdf")
        let rawDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let pdfDisplayName = rawDisplayName.isEmpty ? "Book" : rawDisplayName
        let targetWidth = (document.layoutMode == .whiteboard) ? 520.0 : (document.pages.first?.width ?? 612.0)
        let aspect = Double(pageSize.height) / max(Double(pageSize.width), 1.0)
        let scaledHeight = targetWidth * aspect
        let importedPages: [VeritasPage] = (0..<pageCount).map { idx in
            VeritasPage(
                index: idx,
                width: targetWidth,
                height: scaledHeight,
                pdfAssetFilename: filename,
                pdfDisplayName: pdfDisplayName,
                pdfPageIndex: idx
            )
        }
        return insertImportedPages(
            importedPages,
            into: &document,
            targetWidth: targetWidth,
            preferredInsertionPage: preferredInsertionPage,
            whiteboardVisibleCenter: whiteboardVisibleCenter
        )
    }

    private static func insertImportedPages(
        _ pagesToInsert: [VeritasPage],
        into document: inout VeritasDocument,
        targetWidth: Double,
        preferredInsertionPage: Int?,
        whiteboardVisibleCenter: Vec2?
    ) -> Int {
        var importedPages = pagesToInsert
        guard !importedPages.isEmpty else { return 0 }

        if document.layoutMode == .whiteboard {
            let center = whiteboardVisibleCenter ?? Vec2(400, 400)
            let firstH = importedPages[0].height
            var runY = center.y - firstH * 0.5
            let startX = center.x - targetWidth * 0.5
            let startIdx = document.pages.count
            for i in importedPages.indices {
                importedPages[i].index = startIdx + i
                importedPages[i].originX = startX
                importedPages[i].originY = runY
                runY += importedPages[i].height + VeritasPageLayout.gap
            }
            document.pages.append(contentsOf: importedPages)
            return startIdx
        }

        // Paged notes: insert PDF at the next empty page (even Page 1) and push empty pages below it
        let startSearch = max(0, min(preferredInsertionPage ?? 0, max(0, document.pages.count - 1)))
        let insertIdx: Int
        if let emptyFromCurrent = (startSearch..<document.pages.count).first(where: { isPageEmpty($0, in: document) }) {
            insertIdx = emptyFromCurrent
        } else if let anyEmpty = document.pages.indices.first(where: { isPageEmpty($0, in: document) }) {
            insertIdx = anyEmpty
        } else {
            insertIdx = document.pages.count
        }

        let deltaPages = importedPages.count
        let deltaY = importedPages.reduce(0.0) { $0 + $1.height + VeritasPageLayout.gap }

        if insertIdx < document.pages.count {
            for idx in document.strokes.indices where document.strokes[idx].pageIndex >= insertIdx {
                document.strokes[idx].pageIndex += deltaPages
                for sIdx in document.strokes[idx].segments.indices {
                    document.strokes[idx].segments[sIdx].p0.y += deltaY
                    document.strokes[idx].segments[sIdx].cp1.y += deltaY
                    document.strokes[idx].segments[sIdx].cp2.y += deltaY
                    document.strokes[idx].segments[sIdx].p1.y += deltaY
                }
                document.strokes[idx].recomputeBounds()
            }
            for idx in document.shapes.indices where document.shapes[idx].pageIndex >= insertIdx {
                document.shapes[idx].pageIndex += deltaPages
                document.shapes[idx].rect.y += deltaY
                if let ls = document.shapes[idx].lineStart { document.shapes[idx].lineStart = Vec2(ls.x, ls.y + deltaY) }
                if let le = document.shapes[idx].lineEnd { document.shapes[idx].lineEnd = Vec2(le.x, le.y + deltaY) }
                if let cp = document.shapes[idx].controlPoint { document.shapes[idx].controlPoint = Vec2(cp.x, cp.y + deltaY) }
                if let way = document.shapes[idx].orthogonalWaypoints { document.shapes[idx].orthogonalWaypoints = way.map { Vec2($0.x, $0.y + deltaY) } }
                for epIdx in document.shapes[idx].erasedPaths.indices {
                    document.shapes[idx].erasedPaths[epIdx].points = document.shapes[idx].erasedPaths[epIdx].points.map { Vec2($0.x, $0.y + deltaY) }
                }
            }
            for idx in document.tapes.indices where document.tapes[idx].pageIndex >= insertIdx {
                document.tapes[idx].pageIndex += deltaPages
                document.tapes[idx].start.y += deltaY
                document.tapes[idx].end.y += deltaY
                document.tapes[idx].points = document.tapes[idx].points.map { Vec2($0.x, $0.y + deltaY) }
            }
            for idx in document.textBoxes.indices where document.textBoxes[idx].pageIndex >= insertIdx {
                document.textBoxes[idx].pageIndex += deltaPages
                document.textBoxes[idx].rect.y += deltaY
            }
            for idx in document.images.indices where document.images[idx].pageIndex >= insertIdx {
                document.images[idx].pageIndex += deltaPages
                document.images[idx].rect.y += deltaY
            }
            for idx in document.stickers.indices where document.stickers[idx].pageIndex >= insertIdx {
                document.stickers[idx].pageIndex += deltaPages
                document.stickers[idx].rect.y += deltaY
            }
            for idx in document.mediaEmbeds.indices where document.mediaEmbeds[idx].pageIndex >= insertIdx {
                document.mediaEmbeds[idx].pageIndex += deltaPages
                document.mediaEmbeds[idx].rect.y += deltaY
            }
            for idx in document.tables.indices where document.tables[idx].pageIndex >= insertIdx {
                document.tables[idx].pageIndex += deltaPages
                document.tables[idx].rect.y += deltaY
            }
            for idx in document.mindMaps.indices where document.mindMaps[idx].pageIndex >= insertIdx {
                document.mindMaps[idx].pageIndex += deltaPages
                for nIdx in document.mindMaps[idx].nodes.indices {
                    document.mindMaps[idx].nodes[nIdx].position.y += deltaY
                }
            }
            for idx in document.pins.indices where document.pins[idx].pageIndex >= insertIdx {
                document.pins[idx].pageIndex += deltaPages
                document.pins[idx].position.y += deltaY
            }
        }

        document.pages.insert(contentsOf: importedPages, at: insertIdx)
        for i in document.pages.indices {
            document.pages[i].index = i
        }
        return insertIdx
    }

    private struct VeritasPortableBundle: Codable {
        var formatVersion: Int
        var document: VeritasDocument
        var assets: [String: Data]
    }

    /// All asset filenames the document can reference. Used to bundle shared
    /// global PDFs without sweeping unrelated files in the library.
    static func referencedAssetNames(in document: VeritasDocument) -> Set<String> {
        var names = Set<String>()
        func add(_ value: String?) {
            if let value, !value.isEmpty { names.insert(value) }
        }
        for page in document.pages { add(page.pdfAssetFilename) }
        for image in document.images {
            add(image.assetFilename)
            add(image.markupFilename)
        }
        for sticker in document.stickers { add(sticker.customAssetFilename) }
        for embed in document.mediaEmbeds {
            add(embed.assetFilename)
            add(embed.thumbnailFilename)
        }
        for track in document.audioTracks { add(track.filename) }
        for file in document.docsFiles ?? [] { add(file.assetFilename) }
        for sketch in document.docsSketches ?? [] { add(sketch.drawingFilename) }
        for card in document.docsLinkCards ?? [] { add(card.thumbnailFilename) }
        for board in document.docsPrivateBoards ?? [] {
            for name in board.allAssetFilenames { add(name) }
        }
        add(document.textPageStyle?.coverFilename)
        add(document.textPageStyle?.backdropFilename)
        if document.layoutMode == .textDocument {
            for block in document.textBlocks ?? [] { add(block.card?.imageName) }
        }
        add(document.coverSpec?.customImageFilename)
        return names
    }

    /// Exports a portable `.veritas` archive containing the document + referenced assets (PDFs, images, audio, videos).
    public static func exportVeritasArchive(document: VeritasDocument, assetDirectory: URL? = nil) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601

        if let assetDirectory {
            var bundledAssets: [String: Data] = [:]
            for name in referencedAssetNames(in: document) {
                guard let file = DocsExportFiles.localAsset(name, directory: assetDirectory) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                let bytes = try Data(contentsOf: file)
                try validateAsset(name, bytes: bytes)
                let local = assetDirectory.appendingPathComponent(name)
                if file.standardizedFileURL != local.standardizedFileURL,
                   FileManager.default.fileExists(atPath: local.path) {
                    try verifyFile(local, bytes: bytes)
                }
                bundledAssets[name] = bytes
            }
            guard document.isPrivateDocBoard != true else { throw DocsPrivateBoardError.libraryWriteBlocked }
            try DocsPrivateBoardRules.validateManifest(in: document)
            for board in document.docsPrivateBoards ?? [] {
                guard let payload = bundledAssets[board.payloadFilename] else { throw CocoaError(.fileReadNoSuchFile) }
                try DocsExportArchive.checkBoard(board, bytes: payload, verifiedAssets: bundledAssets)
            }
            let bundle = VeritasPortableBundle(formatVersion: 2, document: document, assets: bundledAssets)
            let raw = try enc.encode(bundle)
            if let compressed = try? (raw as NSData).compressed(using: .zlib) {
                return compressed as Data
            }
            return raw
        }
        return try enc.encode(document)
    }

    /// Imports `.veritas` files created by any Veritas version (compressed v2 portable bundle OR legacy plain JSON).
    public static func importVeritasArchive(from rawData: Data, store: VeritasLibraryStore? = nil) throws -> (document: VeritasDocument, assets: [String: Data]) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601

        let payloadData: Data
        if let decompressed = try? (rawData as NSData).decompressed(using: .zlib) {
            payloadData = decompressed as Data
        } else {
            payloadData = rawData
        }

        struct Envelope: Decodable {
            enum Keys: String, CodingKey { case formatVersion, document, assets }
            let wrapped: Bool
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Keys.self)
                wrapped = fields.contains(.formatVersion) || fields.contains(.document) || fields.contains(.assets)
            }
        }
        if try dec.decode(Envelope.self, from: payloadData).wrapped {
            let bundle = try dec.decode(VeritasPortableBundle.self, from: payloadData)
            guard bundle.formatVersion == 2,
                  referencedAssetNames(in: bundle.document).isSubset(of: Set(bundle.assets.keys))
            else { throw CocoaError(.fileReadCorruptFile) }
            guard bundle.document.isPrivateDocBoard != true else { throw DocsPrivateBoardError.libraryWriteBlocked }
            try DocsPrivateBoardRules.validateManifest(in: bundle.document)
            var imported = bundle.document
            imported.sanitizeCanvasElements()
            return (imported, bundle.assets)
        }
        var doc = try dec.decode(VeritasDocument.self, from: payloadData)
        guard doc.isPrivateDocBoard != true else { throw DocsPrivateBoardError.libraryWriteBlocked }
        try DocsPrivateBoardRules.validateManifest(in: doc)
        doc.sanitizeCanvasElements()
        // A legacy raw note has no payload dictionary. Only a digest-named
        // local asset can establish byte identity without a portable envelope.
        var local: [String: Data] = [:]
        if let store {
            for name in referencedAssetNames(in: doc) {
                guard VeritasLibraryStore.isContentAddressedAssetName(name),
                      let url = DocsExportFiles.localAsset(name, directory: store.assetDirectory(for: doc.id)) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                let bytes = try Data(contentsOf: url)
                try validateAsset(name, bytes: bytes)
                local[name] = bytes
            }
        }
        return (doc, local)
    }

    /// Installs restored archive/backup assets into shared `Assets/<sha256>.<ext>`
    /// (so identical PDFs, images, videos, stickers, and covers across restored notes
    /// are stored once) and rewrites references in `document`.
    public static func installRestoredAssets(
        _ assets: [String: Data],
        into document: inout VeritasDocument,
        assetDirectory: URL,
        store: VeritasLibraryStore
    ) throws {
        guard document.isPrivateDocBoard != true else { throw DocsPrivateBoardError.libraryWriteBlocked }
        try DocsPrivateBoardRules.validateManifest(in: document)
        var names = [String: String]()
        for name in referencedAssetNames(in: document) {
            guard let bytes = assets[name] else { throw CocoaError(.fileReadNoSuchFile) }
            names[name] = try installAsset(name, bytes: bytes, directory: assetDirectory, store: store)
        }
        try finishRestore(&document, names: names, directory: assetDirectory, store: store)
    }

    static func validateAsset(_ name: String, bytes: Data) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              !name.contains("\\"), !name.contains("\0"), !bytes.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if VeritasLibraryStore.isContentAddressedAssetName(name),
           (name as NSString).deletingPathExtension.lowercased() != VeritasLibraryStore.sha256Hex(of: bytes) {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private static func verifyFile(_ url: URL, bytes: Data) throws {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              try Data(contentsOf: url, options: .mappedIfSafe) == bytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func installOriginal(_ name: String, bytes: Data, directory: URL) throws {
        try validateAsset(name, bytes: bytes)
        let url = directory.appendingPathComponent(name)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw CocoaError(.fileWriteNoPermission) }
        if !fm.fileExists(atPath: url.path) {
            try bytes.write(to: url, options: .withoutOverwriting)
        }
        try verifyFile(url, bytes: bytes)
    }

    static func installAsset(_ name: String, bytes: Data, directory: URL, store: VeritasLibraryStore) throws -> String {
        try validateAsset(name, bytes: bytes)
        let ext = (name as NSString).pathExtension.lowercased()
        if ["m4a", "mp3", "wav", "aac", "caf"].contains(ext),
           !VeritasLibraryStore.isContentAddressedAssetName(name) {
            try installOriginal(name, bytes: bytes, directory: directory)
            try verifyFile(resolveAssetURL(filename: name, assetDirectory: directory), bytes: bytes)
            return name
        }
        let mapped = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: ext.isEmpty ? "pdf" : ext)
        try verifyFile(store.globalAssetURL(for: mapped), bytes: bytes)
        return mapped
    }

    /// Keep unknown JSON fields and literal user text intact when a legacy board references
    /// a renamed asset. Only persisted filename fields may change. Compare the decoded graph.
    private static func remappedBoard(_ bytes: Data, names: [String: String], expected: VeritasDocument) throws -> Data {
        let filenameKeys: Set<String> = ["assetFilename", "pdfAssetFilename", "markupFilename",
            "customAssetFilename", "thumbnailFilename", "filename", "drawingFilename", "coverFilename",
            "backdropFilename", "customImageFilename", "backgroundFilename"]
        func rewrite(_ value: Any) -> Any {
            if let array = value as? [Any] { return array.map(rewrite) }
            guard var object = value as? [String: Any] else { return value }
            for (key, child) in object {
                if filenameKeys.contains(key), let previous = child as? String, let mapped = names[previous] {
                    object[key] = mapped
                } else if child is [String: Any] || child is [Any] {
                    object[key] = rewrite(child)
                }
            }
            return object
        }
        let raw = try JSONSerialization.jsonObject(with: bytes)
        let updated = try JSONSerialization.data(withJSONObject: rewrite(raw), options: [.sortedKeys])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard try decoder.decode(VeritasDocument.self, from: updated) == expected else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return updated
    }

    /// Exercise the same reference rewrite on verified legacy bytes without installing files.
    static func validateBoardRemap(_ board: VeritasDocument, bytes: Data, verified: [String: Data]) throws {
        var names = [String: String]()
        for name in referencedAssetNames(in: board) {
            guard let data = verified[name] else { throw CocoaError(.fileReadNoSuchFile) }
            try validateAsset(name, bytes: data)
            let ext = (name as NSString).pathExtension.lowercased()
            if ["m4a", "mp3", "wav", "aac", "caf"].contains(ext),
               !VeritasLibraryStore.isContentAddressedAssetName(name) {
                names[name] = name
            } else {
                names[name] = VeritasLibraryStore.deduplicatedAssetFilename(for: data, fileExtension: ext.isEmpty ? "pdf" : ext)
            }
        }
        var expected = board
        applyAssetNames(names, to: &expected)
        _ = try remappedBoard(bytes, names: names, expected: expected)
    }

    static func finishRestore(_ document: inout VeritasDocument, names: [String: String],
                              directory: URL, store: VeritasLibraryStore) throws {
        guard document.isPrivateDocBoard != true else { throw DocsPrivateBoardError.libraryWriteBlocked }
        try DocsPrivateBoardRules.validateManifest(in: document)
        var candidate = document
        var remap = names
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for entry in document.docsPrivateBoards ?? [] {
            guard entry.schemaVersion == DocsPrivateBoard.currentSchemaVersion,
                  let payload = names[entry.payloadFilename],
                  let url = DocsExportFiles.localAsset(payload, directory: directory)
            else { throw CocoaError(.fileReadCorruptFile) }
            let raw = try Data(contentsOf: url)
            var board = try decoder.decode(VeritasDocument.self, from: raw)
            let nested = referencedAssetNames(in: board)
            guard board.isPrivateDocBoard == true, board.layoutMode == .whiteboard,
                  board.docsPrivateBoards?.isEmpty != false,
                  nested == Set(entry.assetRefs.map(\.assetFilename)),
                  nested.allSatisfy({ names[$0] != nil }) else { throw CocoaError(.fileReadCorruptFile) }
            if nested.contains(where: { names[$0] != $0 }) {
                applyAssetNames(names, to: &board)
                let newBytes = try remappedBoard(raw, names: names, expected: board)
                remap[entry.payloadFilename] = try installAsset("board.json", bytes: newBytes,
                                                                directory: directory, store: store)
            }
        }
        applyAssetNames(remap, to: &candidate)
        let expected = Set(referencedAssetNames(in: document).compactMap { remap[$0] })
        guard referencedAssetNames(in: document).allSatisfy({ remap[$0] != nil }),
              referencedAssetNames(in: candidate) == expected else { throw CocoaError(.fileReadCorruptFile) }
        document = candidate
    }

    private static func applyAssetNames(_ remap: [String: String], to document: inout VeritasDocument) {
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
            if let oldMarkup = document.images[idx].markupFilename, let newMarkup = remap[oldMarkup] {
                document.images[idx].markupFilename = newMarkup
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
            if let oldThumb = document.mediaEmbeds[idx].thumbnailFilename, let newThumb = remap[oldThumb] {
                document.mediaEmbeds[idx].thumbnailFilename = newThumb
            }
        }
        for idx in document.audioTracks.indices {
            let old = document.audioTracks[idx].filename
            if let new = remap[old] {
                document.audioTracks[idx].filename = new
            }
        }
        if var files = document.docsFiles {
            for idx in files.indices {
                if let new = remap[files[idx].assetFilename] { files[idx].assetFilename = new }
            }
            document.docsFiles = files
        }
        if var sketches = document.docsSketches {
            for idx in sketches.indices {
                if let new = remap[sketches[idx].drawingFilename] { sketches[idx].drawingFilename = new }
            }
            document.docsSketches = sketches
        }
        if var cards = document.docsLinkCards {
            for idx in cards.indices {
                if let oldThumb = cards[idx].thumbnailFilename, let newThumb = remap[oldThumb] {
                    cards[idx].thumbnailFilename = newThumb
                }
            }
            document.docsLinkCards = cards
        }
        if var boards = document.docsPrivateBoards {
            for idx in boards.indices {
                if let newPayload = remap[boards[idx].payloadFilename] {
                    boards[idx].payloadFilename = newPayload
                }
                if let oldPreview = boards[idx].previewFilename, let newPreview = remap[oldPreview] {
                    boards[idx].previewFilename = newPreview
                }
                for refIdx in boards[idx].assetRefs.indices {
                    if let newRef = remap[boards[idx].assetRefs[refIdx].assetFilename] {
                        boards[idx].assetRefs[refIdx].assetFilename = newRef
                    }
                }
            }
            document.docsPrivateBoards = boards
        }
        document.remapTextCover(remap)
        if var cover = document.coverSpec, let oldCover = cover.customImageFilename, let newCover = remap[oldCover] {
            cover.customImageFilename = newCover
            document.coverSpec = cover
        }
    }

    /// Deletes redundant copies left inside the app's `Documents/Inbox` or `-Inbox` temp folders by "Open in..." / picker so Files app shows no duplicate PDF.
    public static func cleanupInboxDuplicateIfNeeded(url: URL) {
        let fm = FileManager.default
        guard url.isFileURL, let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
              let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink != true else { return }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        // Only remove a successful import's app-owned copy, never similarly named provider folders.
        if [inbox, fm.temporaryDirectory].contains(where: {
            path.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/")
        }) {
            try? fm.removeItem(at: url)
        }
    }

    /// Exports an entire note (PDF backgrounds, templates, shapes, highlights, foreground ink, tapes, text, stickers, media embeds, tables, mind maps) into a vector PDF.
    public static func exportVectorPDF(
        document sourceDocument: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        contentMatchesTheme: Bool = true,
        skipBlankPages: Bool = true,
        shouldCancel: (() -> Bool)? = nil
    ) -> Data {
        let sp = VeritasTelemetry.shared.signposter.beginInterval("ExportVectorPDF")
        defer { VeritasTelemetry.shared.signposter.endInterval("ExportVectorPDF", sp) }
        // Never let a persisted ghost stroke/shape bleed into an exported PDF.
        var document = sourceDocument
        document.sanitizeCanvasElements()
        if document.layoutMode == .textDocument {
            return exportTextDocumentPDF(
                document: document,
                assetDirectory: assetDirectory,
                contentMatchesTheme: contentMatchesTheme,
                shouldCancel: shouldCancel
            )
        }
        let resolvedStickersDir = stickersDirectory
            ?? assetDirectory.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Stickers", isDirectory: true)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let pageBuckets = (document.layoutMode == .whiteboard) ? nil : ExportPageBuckets(document: document)
        let hasAnyNonEmpty = skipBlankPages && (pageBuckets?.hasAnyNonEmpty ?? false)
        var sourcePDFCache: [String: PDFDocument] = [:]
        var wasCancelled = false
        let out = renderer.pdfData { ctx in
            // INFINITE WHITEBOARD: one vector page sized to the padded content bounding box,
            // translated so negative-coordinate content is never clipped.
            if document.layoutMode == .whiteboard {
                let bounds = whiteboardContentBounds(in: document)
                let pageRect = CGRect(
                    x: 0, y: 0,
                    width: max(612.0, bounds.width),
                    height: max(792.0, bounds.height)
                )
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                let cg = ctx.cgContext
                cg.setFillColor(UIColor(rgba: document.paperColor.lightColor).cgColor)
                cg.fill(pageRect)
                cg.saveGState()
                cg.translateBy(x: -CGFloat(bounds.minX), y: -CGFloat(bounds.minY))

                // Placed whiteboard PDFs (pages.dropFirst()) at their originX/originY.
                for page in document.pages.dropFirst() {
                    guard let pdfName = page.pdfAssetFilename, let pdfIdx = page.pdfPageIndex else { continue }
                    let placedRect = CGRect(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
                    let pdf: PDFDocument? = {
                        if let cached = sourcePDFCache[pdfName] { return cached }
                        if let opened = PDFDocument(url: resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)) {
                            sourcePDFCache[pdfName] = opened
                            return opened
                        }
                        return nil
                    }()
                    if let pdfPage = pdf?.page(at: pdfIdx) {
                        cg.saveGState()
                        if abs(page.rotation) > 1e-4 {
                            cg.translateBy(x: placedRect.midX, y: placedRect.midY)
                            cg.rotate(by: CGFloat(page.rotation))
                            cg.translateBy(x: -placedRect.midX, y: -placedRect.midY)
                        }
                        cg.clip(to: placedRect)
                        let crop = pdfPage.bounds(for: .cropBox)
                        let isRotated = (pdfPage.rotation % 180 != 0)
                        let uprightW = max(1, isRotated ? crop.height : crop.width)
                        let uprightH = max(1, isRotated ? crop.width : crop.height)
                        let scaleX = placedRect.width / uprightW
                        let scaleY = placedRect.height / uprightH
                        cg.translateBy(x: placedRect.minX, y: placedRect.maxY)
                        cg.scaleBy(x: scaleX, y: -scaleY)
                        pdfPage.draw(with: .cropBox, to: cg)
                        cg.restoreGState()
                    }
                }

                // Whiteboard annotations all live on page 0; render every annotation
                // (regardless of pageIndex) on top of the placed PDFs.
                drawPageForegroundElements(
                    pageIndex: 0,
                    pageRect: CGRect(x: 0, y: 0, width: document.pages.first?.width ?? bounds.width, height: document.pages.first?.height ?? bounds.height),
                    cumulativeY: 0,
                    document: document,
                    assetDirectory: assetDirectory,
                    stickersDirectory: resolvedStickersDir,
                    contentMatchesTheme: contentMatchesTheme,
                    includeAllPages: true,
                    cg: cg,
                    pdfContext: nil
                )
                cg.restoreGState()
                return
            }

            var cumulativeY = 0.0
            for (idx, page) in document.pages.enumerated() {
                if shouldCancel?() == true {
                    wasCancelled = true
                    break
                }
                autoreleasepool {
                let pageH = page.height
                if skipBlankPages && hasAnyNonEmpty && (pageBuckets?.isPageEmpty(idx) ?? true) {
                    cumulativeY += pageH + VeritasPageLayout.gap
                    return
                }
                let pageRect = CGRect(x: 0, y: 0, width: page.width, height: page.height)
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                let cg = ctx.cgContext

                // Whole-page display rotation from `VeritasPage.rotationDegrees` (fast-pathed
                // to zero for the default so the standard path has no extra transforms).
                let extra = extraPageRotation(page)

                // 1. Background color + template pattern OR imported PDF page
                cg.setFillColor(UIColor(rgba: document.paperColor.lightColor).cgColor)
                cg.fill(pageRect)

                if let pdfName = page.pdfAssetFilename,
                   let pdfIdx = page.pdfPageIndex {
                    let pdf: PDFDocument? = {
                        if let cached = sourcePDFCache[pdfName] { return cached }
                        if let opened = PDFDocument(url: resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)) {
                            sourcePDFCache[pdfName] = opened
                            return opened
                        }
                        return nil
                    }()
                    if let pdfPage = pdf?.page(at: pdfIdx) {
                        cg.saveGState()
                        let crop = pdfPage.bounds(for: .cropBox)
                        let isRotated = (pdfPage.rotation % 180 != 0)
                        let uprightW = max(1, isRotated ? crop.height : crop.width)
                        let uprightH = max(1, isRotated ? crop.width : crop.height)
                        if extra == 90 || extra == 270 {
                            // Rotate the context about the page center, then fit the page's
                            // own upright dimensions into the swapped (h × w) box, centered,
                            // so the rotated PDF can never clip.
                            cg.translateBy(x: pageRect.midX, y: pageRect.midY)
                            cg.rotate(by: CGFloat(extra) * .pi / 180.0)
                            let scaleX = pageRect.height / uprightW
                            let scaleY = pageRect.width / uprightH
                            let drawW = uprightW * scaleX
                            let drawH = uprightH * scaleY
                            cg.translateBy(x: -drawW * 0.5, y: drawH * 0.5)
                            cg.scaleBy(x: scaleX, y: -scaleY)
                        } else {
                            let scaleX = pageRect.width / uprightW
                            let scaleY = pageRect.height / uprightH
                            cg.translateBy(x: 0, y: pageRect.height)
                            cg.scaleBy(x: scaleX, y: -scaleY)
                        }
                        pdfPage.draw(with: .cropBox, to: cg)
                        cg.restoreGState()
                    }
                } else {
                    if extra != 0 {
                        cg.saveGState()
                        cg.translateBy(x: pageRect.midX, y: pageRect.midY)
                        cg.rotate(by: CGFloat(extra) * .pi / 180.0)
                        cg.translateBy(x: -pageRect.midX, y: -pageRect.midY)
                    }
                    drawTemplatePattern(
                        in: cg,
                        rect: pageRect,
                        pattern: document.paperPattern,
                        isDark: document.paperColor.isDarkPaper,
                        narrowMargins: document.narrowMargins
                    )
                    if extra != 0 { cg.restoreGState() }
                }

                if extra != 0 {
                    cg.saveGState()
                    cg.translateBy(x: pageRect.midX, y: pageRect.midY)
                    cg.rotate(by: CGFloat(extra) * .pi / 180.0)
                    cg.translateBy(x: -pageRect.midX, y: -pageRect.midY)
                }
                // Content may cross a seam onto this page; clip it to the sheet so
                // the exported page stays a clean A4-sized page.
                cg.saveGState()
                cg.clip(to: pageRect)
                if let buckets = pageBuckets {
                    drawPageForegroundElementsPrepared(
                        pageIndex: idx,
                        pageRect: pageRect,
                        cumulativeY: cumulativeY,
                        document: document,
                        assetDirectory: assetDirectory,
                        stickersDirectory: resolvedStickersDir,
                        contentMatchesTheme: contentMatchesTheme,
                        pageStrokes: buckets.strokesByPage[idx] ?? [],
                        pageShapes: buckets.shapesByPage[idx] ?? [],
                        pageBoxes: buckets.boxesByPage[idx] ?? [],
                        pageImages: buckets.imagesByPage[idx] ?? [],
                        pageStickers: buckets.stickersByPage[idx] ?? [],
                        pageEmbeds: buckets.embedsByPage[idx] ?? [],
                        pageTapes: buckets.tapesByPage[idx] ?? [],
                        pageTables: buckets.tablesByPage[idx] ?? [],
                        pageMindMaps: buckets.mindMapsByPage[idx] ?? [],
                        cg: cg,
                        pdfContext: ctx
                    )
                } else {
                    drawPageForegroundElements(
                        pageIndex: idx,
                        pageRect: pageRect,
                        cumulativeY: cumulativeY,
                        document: document,
                        assetDirectory: assetDirectory,
                        stickersDirectory: resolvedStickersDir,
                        contentMatchesTheme: contentMatchesTheme,
                        cg: cg,
                        pdfContext: ctx
                    )
                }
                cg.restoreGState()
                if extra != 0 { cg.restoreGState() }

                cumulativeY += page.height + VeritasPageLayout.gap
                }
            }
        }
        return wasCancelled ? Data() : out
    }

    public static func pageCumulativeY(_ pageIndex: Int, in document: VeritasDocument) -> Double {
        var y = 0.0
        for i in 0..<pageIndex {
            guard i < document.pages.count else { break }
            y += document.pages[i].height + VeritasPageLayout.gap
        }
        return y
    }

    /// Canvas-space vertical band of a page: `top` is the page's top edge and
    /// `bottom` its bottom edge. Pages sit edge-to-edge, so content may cross a
    /// seam; callers test element bands against this to render it on every page
    /// it touches (each page clips it to its own sheet).
    static func pageBand(_ pageIndex: Int, in document: VeritasDocument) -> (top: Double, bottom: Double) {
        guard document.pages.indices.contains(pageIndex) else { return (0, 0) }
        let top = pageCumulativeY(pageIndex, in: document)
        return (top, top + document.pages[pageIndex].height)
    }

    public static func pageHasForegroundAnnotations(_ pageIndex: Int, in document: VeritasDocument) -> Bool {
        guard document.pages.indices.contains(pageIndex) else { return false }
        let band = pageBand(pageIndex, in: document)
        func onPage(_ minY: Double, _ maxY: Double) -> Bool { maxY > band.top && minY < band.bottom }
        return document.strokes.contains(where: { onPage($0.bounds.minY, $0.bounds.maxY) })
            || document.shapes.contains(where: { onPage($0.rect.minY, $0.rect.maxY) })
            || document.textBoxes.contains(where: { onPage($0.rect.minY, $0.rect.maxY) })
            || document.images.contains(where: { onPage($0.rect.minY, $0.rect.maxY) })
            || document.stickers.contains(where: { onPage($0.rect.minY, $0.rect.maxY) })
            || document.mediaEmbeds.contains(where: { onPage($0.rect.minY, $0.rect.maxY) })
            || document.tapes.contains(where: { tape in
                let pts = tape.pathPoints
                guard let first = pts.first else { return false }
                var lo = first.y, hi = first.y
                for p in pts { lo = min(lo, p.y); hi = max(hi, p.y) }
                return onPage(lo - tape.thickness, hi + tape.thickness)
            })
            || document.tables.contains(where: { onPage($0.rect.minY, $0.rect.maxY) })
            || document.mindMaps.contains(where: { map in
                guard let first = map.nodes.first else { return false }
                var lo = first.position.y, hi = first.position.y
                for n in map.nodes { lo = min(lo, n.position.y); hi = max(hi, n.position.y) }
                return onPage(lo - 40, hi + 40)
            })
    }

    /// Renders a single non-PDF (native paper template) page into a standalone 1-page PDF `Data`
    /// for instant on-demand display in Reading/Presentation modes without exporting the entire document.
    public static func renderSingleNativePagePDFData(
        pageIndex idx: Int,
        in sourceDocument: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        contentMatchesTheme: Bool = true,
        readerInk: ((CGContext, [InkStroke], Double, Bool) -> Bool)? = nil
    ) -> Data {
        guard idx >= 0, idx < sourceDocument.pages.count else { return Data() }
        var document = sourceDocument
        document.sanitizeCanvasElements()
        let page = document.pages[idx]
        let pageRect = CGRect(x: 0, y: 0, width: max(1, page.width), height: max(1, page.height))
        let cumulativeY = pageCumulativeY(idx, in: document)
        let resolvedStickersDir = stickersDirectory
            ?? assetDirectory.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Stickers", isDirectory: true)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        return renderer.pdfData { ctx in
            ctx.beginPage(withBounds: pageRect, pageInfo: [:])
            let cg = ctx.cgContext
            cg.setFillColor(UIColor(rgba: document.paperColor.lightColor).cgColor)
            cg.fill(pageRect)
            drawTemplatePattern(
                in: cg,
                rect: pageRect,
                pattern: document.paperPattern,
                isDark: document.paperColor.isDarkPaper,
                narrowMargins: document.narrowMargins
            )
            cg.saveGState()
            cg.clip(to: pageRect)
            drawPageForegroundElements(
                pageIndex: idx,
                pageRect: pageRect,
                cumulativeY: cumulativeY,
                document: document,
                assetDirectory: assetDirectory,
                stickersDirectory: resolvedStickersDir,
                contentMatchesTheme: contentMatchesTheme,
                readerInk: readerInk.map { paint in
                    { strokes, dy, adaptive in paint(cg, strokes, dy, adaptive) }
                },
                cg: cg,
                pdfContext: ctx
            )
            cg.restoreGState()
        }
    }

    /// Pre-buckets page elements in a single pass so multi-thousand-page exports run in
    /// O(pages + elements) instead of scanning all arrays for every page.
    private struct ExportPageBuckets {
        let pageTops: [Double]
        let pageBottoms: [Double]
        let pdfPages: [Bool]
        var strokesByPage: [[InkStroke]]
        var shapesByPage: [[ShapeObject]]
        var boxesByPage: [[NoteTextBox]]
        var imagesByPage: [[VeritasImageObject]]
        var stickersByPage: [[StickerObject]]
        var embedsByPage: [[MediaEmbedObject]]
        var tapesByPage: [[TapeStrip]]
        var tablesByPage: [[VeritasTableObject]]
        var mindMapsByPage: [[VeritasMindMapObject]]
        var nonEmptyPages: [Bool]

        var hasAnyNonEmpty: Bool {
            nonEmptyPages.contains(true)
        }

        func isPageEmpty(_ idx: Int) -> Bool {
            guard nonEmptyPages.indices.contains(idx) else { return true }
            return !nonEmptyPages[idx]
        }

        init(document: VeritasDocument) {
            let count = document.pages.count
            var tops: [Double] = []
            var bottoms: [Double] = []
            var hasPDF: [Bool] = []
            tops.reserveCapacity(count)
            bottoms.reserveCapacity(count)
            hasPDF.reserveCapacity(count)
            var y = 0.0
            for page in document.pages {
                tops.append(y)
                bottoms.append(y + page.height)
                hasPDF.append(page.pdfAssetFilename != nil)
                y += page.height + VeritasPageLayout.gap
            }
            self.pageTops = tops
            self.pageBottoms = bottoms
            self.pdfPages = hasPDF
            self.strokesByPage = Array(repeating: [], count: count)
            self.shapesByPage = Array(repeating: [], count: count)
            self.boxesByPage = Array(repeating: [], count: count)
            self.imagesByPage = Array(repeating: [], count: count)
            self.stickersByPage = Array(repeating: [], count: count)
            self.embedsByPage = Array(repeating: [], count: count)
            self.tapesByPage = Array(repeating: [], count: count)
            self.tablesByPage = Array(repeating: [], count: count)
            self.mindMapsByPage = Array(repeating: [], count: count)
            self.nonEmptyPages = hasPDF

            func appendToOverlappingPages(_ minY: Double, _ maxY: Double, body: (Int) -> Void) {
                guard count > 0, maxY > tops[0], minY < bottoms[count - 1] else { return }
                var lo = 0
                var hi = count - 1
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if bottoms[mid] <= minY {
                        lo = mid + 1
                    } else {
                        hi = mid
                    }
                }
                var idx = lo
                while idx < count && tops[idx] < maxY {
                    if maxY > tops[idx] && minY < bottoms[idx] {
                        nonEmptyPages[idx] = true
                        body(idx)
                    }
                    idx += 1
                }
            }

            for stroke in document.strokes {
                appendToOverlappingPages(stroke.bounds.minY, stroke.bounds.maxY) { strokesByPage[$0].append(stroke) }
            }
            for shape in document.shapes {
                appendToOverlappingPages(shape.rect.minY, shape.rect.maxY) { shapesByPage[$0].append(shape) }
            }
            for box in document.textBoxes {
                appendToOverlappingPages(box.rect.minY, box.rect.maxY) { boxesByPage[$0].append(box) }
            }
            for image in document.images {
                appendToOverlappingPages(image.rect.minY, image.rect.maxY) { imagesByPage[$0].append(image) }
            }
            for sticker in document.stickers {
                appendToOverlappingPages(sticker.rect.minY, sticker.rect.maxY) { stickersByPage[$0].append(sticker) }
            }
            for embed in document.mediaEmbeds {
                appendToOverlappingPages(embed.rect.minY, embed.rect.maxY) { embedsByPage[$0].append(embed) }
            }
            for tape in document.tapes {
                let pts = tape.pathPoints
                guard let first = pts.first else { continue }
                var lo = first.y, hi = first.y
                for p in pts { lo = min(lo, p.y); hi = max(hi, p.y) }
                appendToOverlappingPages(lo - tape.thickness, hi + tape.thickness) { tapesByPage[$0].append(tape) }
            }
            for table in document.tables {
                appendToOverlappingPages(table.rect.minY, table.rect.maxY) { tablesByPage[$0].append(table) }
            }
            for map in document.mindMaps {
                guard let first = map.nodes.first else { continue }
                var lo = first.position.y, hi = first.position.y
                for n in map.nodes { lo = min(lo, n.position.y); hi = max(hi, n.position.y) }
                appendToOverlappingPages(lo - 40, hi + 40) { mindMapsByPage[$0].append(map) }
            }
        }
    }

    public static func drawPageForegroundElements(
        pageIndex idx: Int,
        pageRect: CGRect,
        cumulativeY: Double,
        document: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        contentMatchesTheme: Bool = true,
        includeAllPages: Bool = false,
        readerInk: (([InkStroke], Double, Bool) -> Bool)? = nil,
        cg: CGContext,
        pdfContext ctx: UIGraphicsPDFRendererContext? = nil
    ) {
        let band = pageBand(idx, in: document)
        func onPage(_ minY: Double, _ maxY: Double) -> Bool {
            includeAllPages || (maxY > band.top && minY < band.bottom)
        }
        let pageStrokes = document.strokes.filter { onPage($0.bounds.minY, $0.bounds.maxY) }
        let pageShapes = document.shapes.filter { onPage($0.rect.minY, $0.rect.maxY) }
        let pageBoxes = document.textBoxes.filter { onPage($0.rect.minY, $0.rect.maxY) }
        let pageImages = document.images.filter { onPage($0.rect.minY, $0.rect.maxY) }
        let pageStickers = document.stickers.filter { onPage($0.rect.minY, $0.rect.maxY) }
        let pageEmbeds = document.mediaEmbeds.filter { onPage($0.rect.minY, $0.rect.maxY) }
        let pageTapes = document.tapes.filter { tape in
            let pts = tape.pathPoints
            guard let first = pts.first else { return includeAllPages }
            var lo = first.y, hi = first.y
            for p in pts { lo = min(lo, p.y); hi = max(hi, p.y) }
            return onPage(lo - tape.thickness, hi + tape.thickness)
        }
        let pageTables = document.tables.filter { onPage($0.rect.minY, $0.rect.maxY) }
        let pageMindMaps = document.mindMaps.filter { map in
            guard let first = map.nodes.first else { return includeAllPages }
            var lo = first.position.y, hi = first.position.y
            for n in map.nodes { lo = min(lo, n.position.y); hi = max(hi, n.position.y) }
            return onPage(lo - 40, hi + 40)
        }
        drawPageForegroundElementsPrepared(
            pageIndex: idx,
            pageRect: pageRect,
            cumulativeY: cumulativeY,
            document: document,
            assetDirectory: assetDirectory,
            stickersDirectory: stickersDirectory,
            contentMatchesTheme: contentMatchesTheme,
            readerInk: readerInk,
            pageStrokes: pageStrokes,
            pageShapes: pageShapes,
            pageBoxes: pageBoxes,
            pageImages: pageImages,
            pageStickers: pageStickers,
            pageEmbeds: pageEmbeds,
            pageTapes: pageTapes,
            pageTables: pageTables,
            pageMindMaps: pageMindMaps,
            cg: cg,
            pdfContext: ctx
        )
    }

    private static func drawPageForegroundElementsPrepared(
        pageIndex idx: Int,
        pageRect: CGRect,
        cumulativeY: Double,
        document: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        contentMatchesTheme: Bool = true,
        readerInk: (([InkStroke], Double, Bool) -> Bool)? = nil,
        pageStrokes: [InkStroke],
        pageShapes: [ShapeObject],
        pageBoxes: [NoteTextBox],
        pageImages: [VeritasImageObject],
        pageStickers: [StickerObject],
        pageEmbeds: [MediaEmbedObject],
        pageTapes: [TapeStrip],
        pageTables: [VeritasTableObject],
        pageMindMaps: [VeritasMindMapObject],
        cg: CGContext,
        pdfContext ctx: UIGraphicsPDFRendererContext? = nil
    ) {
        // Non-`UIGraphicsPDFRenderer` callers (e.g. a raw `CGContext`) would otherwise
        // silently drop every `NSString.draw`/`UIImage.draw` text, table, mind-map & icon.
        // Balanced push/pop keeps the UIKit context stack intact for all callers.
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }

        let resolvedStickersDir = stickersDirectory
            ?? assetDirectory.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Stickers", isDirectory: true)
        let paperAdaptsInk = document.paperColor.isDarkPaper && contentMatchesTheme
        let page = (idx >= 0 && idx < document.pages.count) ? document.pages[idx] : nil

        let yShift = -cumulativeY
        // Imported PDF pages already carry their own paper colors, so only
        // native paper pages adapt stored ink colors for dark themes.
        let pageAdaptsInk = paperAdaptsInk && (page?.pdfAssetFilename == nil)
        // Black/White content resolves against its authored paper polarity on every native page,
        // so it flips correctly in exports even when the note is viewed on the other polarity.
        let pageResolvesTheme = contentMatchesTheme && (page?.pdfAssetFilename == nil)

        let inkZ = document.inkZOrder

        enum PageRenderEntry {
            case sticker(StickerObject)
            case image(VeritasImageObject)
            case shape(ShapeObject)
            case inkLayer
            case mediaEmbed(MediaEmbedObject)
            case table(VeritasTableObject)
            case mindMap(VeritasMindMapObject)
            case textBox(NoteTextBox)

            var priority: Int {
                switch self {
                case .sticker: return 0
                case .image: return 1
                case .shape: return 2
                case .inkLayer: return 3
                case .mediaEmbed: return 4
                case .table: return 5
                case .mindMap: return 6
                case .textBox: return 7
                }
            }
        }

        var orderedItems: [(zOrder: Double, entry: PageRenderEntry)] = []
        orderedItems.reserveCapacity(
            pageStickers.count + pageImages.count + pageShapes.count + pageEmbeds.count
                + pageBoxes.count + pageTables.count + pageMindMaps.count + 1
        )

        for sticker in pageStickers {
            var effectiveZ = sticker.zOrder
            // Ensure paper mini-canvas stickers always draw behind their attached ink, shapes, and text boxes.
            var minAttachedChildZ = Double.infinity
            if pageStrokes.contains(where: { $0.parentStickerID == sticker.id }) {
                minAttachedChildZ = min(minAttachedChildZ, inkZ)
            }
            for sh in pageShapes where sh.parentStickerID == sticker.id {
                minAttachedChildZ = min(minAttachedChildZ, sh.zOrder)
            }
            for box in pageBoxes where box.parentStickerID == sticker.id {
                minAttachedChildZ = min(minAttachedChildZ, box.zOrder)
            }
            if minAttachedChildZ.isFinite {
                effectiveZ = min(effectiveZ, minAttachedChildZ - 0.001)
            }
            orderedItems.append((effectiveZ, .sticker(sticker)))
        }

        for imgObj in pageImages {
            orderedItems.append((imgObj.zOrder, .image(imgObj)))
        }
        for shape in pageShapes {
            orderedItems.append((shape.zOrder, .shape(shape)))
        }
        orderedItems.append((inkZ, .inkLayer))
        for embed in pageEmbeds {
            orderedItems.append((embed.zOrder, .mediaEmbed(embed)))
        }
        for box in pageBoxes {
            orderedItems.append((box.zOrder, .textBox(box)))
        }
        for table in pageTables {
            orderedItems.append((table.zOrder, .table(table)))
        }
        for map in pageMindMaps {
            orderedItems.append((map.zOrder, .mindMap(map)))
        }

        orderedItems.sort { lhs, rhs in
            if abs(lhs.zOrder - rhs.zOrder) > 1e-6 {
                return lhs.zOrder < rhs.zOrder
            }
            return lhs.entry.priority < rhs.entry.priority
        }

        for item in orderedItems {
            switch item.entry {
            case .sticker(let sticker):
                drawSticker(
                    sticker,
                    yShift: yShift,
                    assetDirectory: assetDirectory,
                    stickersDirectory: resolvedStickersDir,
                    in: cg
                )

            case .image(let imgObj):
                let imgURL = resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                if let uiImg = cachedDownsampledImage(at: imgURL, maxPixelEdge: 2048.0), let cgImg = uiImg.cgImage {
                    let target = CGRect(x: imgObj.rect.x, y: imgObj.rect.y + yShift, width: imgObj.rect.width, height: imgObj.rect.height)
                    cg.saveGState()
                    if abs(imgObj.rotation) > 1e-4 {
                        cg.translateBy(x: target.midX, y: target.midY)
                        cg.rotate(by: CGFloat(imgObj.rotation))
                        cg.translateBy(x: -target.midX, y: -target.midY)
                    }
                    cg.translateBy(x: 0, y: target.maxY + target.minY)
                    cg.scaleBy(x: 1, y: -1)
                    cg.draw(cgImg, in: target)
                    cg.restoreGState()
                }

            case .shape(let shape):
                drawShape(
                    shape,
                    yShift: yShift,
                    reading: readerInk != nil,
                    invertColor: pageResolvesTheme,
                    preserveLightOnNativeDark: document.paperColor.isDarkPaper,
                    in: cg
                )

            case .inkLayer:
                let highlighters = pageStrokes.filter { $0.tool == .highlighter }
                let foregroundInk = pageStrokes.filter { $0.tool != .highlighter }
                // Highlighters respect `isHighlighterBehindText`: when false they sit above ink.
                if document.isHighlighterBehindText {
                    renderHighlightersGroupedByOpacity(
                        highlighters,
                        yShift: yShift,
                        in: cg
                    )
                }
                // The reader owns a visible-page PencilKit renderer. Exports keep vector ink.
                var pending: [InkStroke] = []
                func drawVector(_ stroke: InkStroke) {
                    drawStroke(
                        stroke,
                        yShift: yShift,
                        invertColor: pageResolvesTheme && stroke.colorMode != .literal,
                        preserveLightOnNativeDark: document.paperColor.isDarkPaper,
                        in: cg
                    )
                }
                func flushReaderInk() {
                    guard !pending.isEmpty else { return }
                    if let readerInk, !readerInk(pending, yShift, pageResolvesTheme) {
                        // A single unsupported payload must not downgrade every
                        // other native Pencil stroke in the same z-order run.
                        for stroke in pending {
                            if !readerInk([stroke], yShift, pageResolvesTheme) { drawVector(stroke) }
                        }
                    } else if readerInk == nil {
                        pending.forEach(drawVector)
                    }
                    pending.removeAll(keepingCapacity: true)
                }
                for stroke in foregroundInk {
                    if readerInk != nil, stroke.nativeInk != nil, stroke.dashPattern == .solid {
                        pending.append(stroke)
                    } else {
                        flushReaderInk()
                        drawVector(stroke)
                    }
                }
                flushReaderInk()
                if !document.isHighlighterBehindText {
                    renderHighlightersGroupedByOpacity(
                        highlighters,
                        yShift: yShift,
                        in: cg
                    )
                }
                // Seamless Tileable Active-Recall Tape strips
                for tape in pageTapes {
                    let pts = tape.pathPoints
                    guard pts.count >= 2 else { continue }
                    cg.saveGState()
                    cg.setLineCap(.round)
                    cg.setLineJoin(.round)
                    cg.setLineWidth(CGFloat(tape.thickness))
                    if tape.isRevealed || tape.pattern == .solid {
                        let alpha = tape.isRevealed ? 0.20 : max(0.88, tape.color.a)
                        let tapeColor = pageAdaptsInk
                            ? tape.color.adaptedForDarkPaper(preserveLightColors: document.paperColor.isDarkPaper).withAlpha(alpha)
                            : tape.color.withAlpha(alpha)
                        cg.setStrokeColor(UIColor(rgba: tapeColor).cgColor)
                    } else {
                        let tile = PaperCanvasUnderlayView.makeTapeTileImage(pattern: tape.pattern, baseColor: tape.color)
                        cg.setStrokeColor(UIColor(patternImage: tile).cgColor)
                    }
                    cg.move(to: CGPoint(x: pts[0].x, y: pts[0].y + yShift))
                    for pt in pts.dropFirst() {
                        cg.addLine(to: CGPoint(x: pt.x, y: pt.y + yShift))
                    }
                    cg.strokePath()
                    cg.restoreGState()
                }

            case .mediaEmbed(let embed):
                drawMediaEmbed(
                    embed,
                    yShift: yShift,
                    pageHeight: pageRect.height,
                    darkPaper: document.paperColor.isDarkPaper,
                    assetDirectory: assetDirectory,
                    cg: cg,
                    ctx: ctx
                )

            case .table(let table):
                drawTables([table], yShift: yShift, invertColor: pageAdaptsInk, in: cg)

            case .mindMap(let map):
                drawMindMaps([map], yShift: yShift, invertColor: pageAdaptsInk, in: cg)

            case .textBox(let box):
                let baseFont = UIFont(name: box.fontFamily, size: CGFloat(box.fontSize))
                    ?? UIFont.systemFont(ofSize: CGFloat(box.fontSize))
                var traits: UIFontDescriptor.SymbolicTraits = []
                if box.isBold { traits.insert(.traitBold) }
                if box.isItalic { traits.insert(.traitItalic) }
                let finalFont: UIFont
                if let desc = baseFont.fontDescriptor.withSymbolicTraits(traits) {
                    finalFont = UIFont(descriptor: desc, size: CGFloat(box.fontSize))
                } else {
                    finalFont = baseFont
                }

                let para = NSMutableParagraphStyle()
                switch box.textAlignmentRaw {
                case 1: para.alignment = .center
                case 2: para.alignment = .right
                default: para.alignment = box.isRTL ? .right : .left
                }

                var attrs: [NSAttributedString.Key: Any] = [
                    .font: finalFont,
                    .foregroundColor: UIColor(rgba: pageResolvesTheme ? box.displayColor(isDarkPaper: document.paperColor.isDarkPaper, contentMatchesTheme: true) : box.color),
                    .paragraphStyle: para
                ]
                if box.isUnderline {
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                let drawRect = CGRect(x: box.rect.x, y: box.rect.y + yShift, width: box.rect.width, height: box.rect.height)
                (box.text as NSString).draw(in: drawRect, withAttributes: attrs)
            }
        }
    }

    private static func drawSticker(
        _ sticker: StickerObject,
        yShift: Double,
        assetDirectory: URL,
        stickersDirectory: URL,
        in cg: CGContext
    ) {
        let target = CGRect(
            x: sticker.rect.x,
            y: sticker.rect.y + yShift,
            width: sticker.rect.width,
            height: sticker.rect.height
        )
        guard target.width > 0.5, target.height > 0.5 else { return }
        cg.saveGState()
        if abs(sticker.rotation) > 1e-4 {
            cg.translateBy(x: target.midX, y: target.midY)
            cg.rotate(by: CGFloat(sticker.rotation))
            cg.translateBy(x: -target.midX, y: -target.midY)
        }
        if let customName = sticker.customAssetFilename, !customName.isEmpty {
            let assetCand = resolveAssetURL(filename: customName, assetDirectory: assetDirectory)
            let stickerCand = stickersDirectory.appendingPathComponent(customName)
            let loadedImg = cachedDownsampledImage(at: assetCand, maxPixelEdge: 1800.0)
                ?? cachedDownsampledImage(at: stickerCand, maxPixelEdge: 1800.0)
            if let uiImg = loadedImg, let cgImg = uiImg.cgImage {
                cg.translateBy(x: 0, y: target.maxY + target.minY)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(cgImg, in: target)
            }
        } else if let builtIn = VeritasBuiltInSticker(rawValue: sticker.stickerKind) {
            let img = builtIn.image(width: max(120.0, target.width), scale: 2.0)
            if let cgImg = img.cgImage {
                cg.translateBy(x: 0, y: target.maxY + target.minY)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(cgImg, in: target)
            } else {
                builtIn.draw(in: cg, rect: target)
            }
        }
        cg.restoreGState()
    }

    private static func drawMediaEmbed(
        _ embed: MediaEmbedObject,
        yShift: Double,
        pageHeight: CGFloat,
        darkPaper: Bool,
        assetDirectory: URL,
        cg: CGContext,
        ctx: UIGraphicsPDFRendererContext?
    ) {
        let cardRect = CGRect(
            x: embed.rect.x,
            y: embed.rect.y + yShift,
            width: max(120.0, embed.rect.width),
            height: max(76.0, embed.rect.height)
        )
        let cornerRadius: CGFloat = 10.0
        let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: cornerRadius)

        let bgCol = darkPaper
            ? UIColor(red: 0.12, green: 0.15, blue: 0.21, alpha: 1.0)
            : UIColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 1.0)
        let headerBg = darkPaper
            ? UIColor(red: 0.16, green: 0.19, blue: 0.26, alpha: 1.0)
            : UIColor.white
        let borderCol = darkPaper
            ? UIColor.white.withAlphaComponent(0.20)
            : UIColor(white: 0.82, alpha: 1.0)
        let primaryTextCol = darkPaper ? UIColor(white: 0.94, alpha: 1.0) : UIColor(white: 0.12, alpha: 1.0)
        let secondaryTextCol = darkPaper ? UIColor(white: 0.68, alpha: 1.0) : UIColor(white: 0.44, alpha: 1.0)

        cg.saveGState()
        if abs(embed.rotation) > 1e-4 {
            cg.translateBy(x: cardRect.midX, y: cardRect.midY)
            cg.rotate(by: CGFloat(embed.rotation))
            cg.translateBy(x: -cardRect.midX, y: -cardRect.midY)
        }
        cg.addPath(cardPath.cgPath)
        cg.setFillColor(bgCol.cgColor)
        cg.fillPath()

        cg.saveGState()
        cg.addPath(cardPath.cgPath)
        cg.clip()

        let headerH: CGFloat = min(30.0, cardRect.height * 0.40)
        let headerRect = CGRect(x: cardRect.minX, y: cardRect.minY, width: cardRect.width, height: headerH)
        cg.setFillColor(headerBg.cgColor)
        cg.fill(headerRect)

        // Header SF Symbol (aspect-fit inside iconBox)
        let iconName = embed.kind == .webArticle ? "globe" : "play.rectangle.fill"
        let iconBox = CGRect(x: headerRect.minX + 10.0, y: headerRect.midY - 7.0, width: 15.0, height: 14.0)
        if let symbol = UIImage(systemName: iconName)?.withTintColor(.systemBlue, renderingMode: .alwaysOriginal) {
            let sSize = symbol.size
            let fitScale = min(iconBox.width / max(sSize.width, 1), iconBox.height / max(sSize.height, 1))
            let drawSize = CGSize(width: sSize.width * fitScale, height: sSize.height * fitScale)
            let drawRect = CGRect(
                x: iconBox.midX - drawSize.width * 0.5,
                y: iconBox.midY - drawSize.height * 0.5,
                width: drawSize.width,
                height: drawSize.height
            )
            symbol.draw(in: drawRect)
        }

        // Header title
        let titleStr = embed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (embed.kind == .webArticle ? "Web Article" : "Video")
            : embed.title
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineBreakMode = .byTruncatingTail
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: primaryTextCol,
            .paragraphStyle: titleStyle
        ]
        let titleX = iconBox.maxX + 6.0
        (titleStr as NSString).draw(
            in: CGRect(x: titleX, y: headerRect.midY - 7.5, width: max(20.0, headerRect.maxX - titleX - 10.0), height: 16.0),
            withAttributes: titleAttrs
        )

        // Header divider
        cg.setStrokeColor(borderCol.cgColor)
        cg.setLineWidth(0.75)
        cg.move(to: CGPoint(x: cardRect.minX, y: headerRect.maxY))
        cg.addLine(to: CGPoint(x: cardRect.maxX, y: headerRect.maxY))
        cg.strokePath()

        let trimmedURL = embed.urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasURLCaption = (embed.kind == .webArticle || embed.kind == .videoURL) && !trimmedURL.isEmpty
        let captionH: CGFloat = hasURLCaption ? min(22.0, max(16.0, (cardRect.height - headerH) * 0.35)) : 0.0
        let bodyRect = CGRect(
            x: cardRect.minX,
            y: headerRect.maxY,
            width: cardRect.width,
            height: max(0.0, cardRect.height - headerH - captionH)
        )

        if bodyRect.height > 12.0 {
            if let thumbName = embed.thumbnailFilename, !thumbName.isEmpty,
               let uiThumb = cachedDownsampledImage(at: resolveAssetURL(filename: thumbName, assetDirectory: assetDirectory), maxPixelEdge: 1200.0),
               let cgThumb = uiThumb.cgImage {
                let imgW = CGFloat(cgThumb.width)
                let imgH = CGFloat(cgThumb.height)
                let fillScale = max(bodyRect.width / max(imgW, 1), bodyRect.height / max(imgH, 1))
                let drawW = imgW * fillScale
                let drawH = imgH * fillScale
                let drawRect = CGRect(
                    x: bodyRect.midX - drawW * 0.5,
                    y: bodyRect.midY - drawH * 0.5,
                    width: drawW,
                    height: drawH
                )
                cg.saveGState()
                cg.clip(to: bodyRect)
                cg.translateBy(x: 0, y: drawRect.maxY + drawRect.minY)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(cgThumb, in: drawRect)
                cg.restoreGState()
            } else {
                let phBg = darkPaper
                    ? UIColor.white.withAlphaComponent(0.05)
                    : UIColor.systemBlue.withAlphaComponent(0.06)
                cg.setFillColor(phBg.cgColor)
                cg.fill(bodyRect)
                let phIconName = embed.kind == .webArticle ? "doc.richtext" : "play.circle.fill"
                let phSide = min(28.0, min(bodyRect.width, bodyRect.height) * 0.48)
                if phSide >= 10.0,
                   let phImg = UIImage(systemName: phIconName)?.withTintColor(UIColor.systemBlue.withAlphaComponent(0.55), renderingMode: .alwaysOriginal) {
                    let sSize = phImg.size
                    let fitScale = min(phSide / max(sSize.width, 1), phSide / max(sSize.height, 1))
                    let drawSize = CGSize(width: sSize.width * fitScale, height: sSize.height * fitScale)
                    phImg.draw(in: CGRect(
                        x: bodyRect.midX - drawSize.width * 0.5,
                        y: bodyRect.midY - drawSize.height * 0.5,
                        width: drawSize.width,
                        height: drawSize.height
                    ))
                }
            }
        }

        if hasURLCaption {
            let captionRect = CGRect(x: cardRect.minX, y: cardRect.maxY - captionH, width: cardRect.width, height: captionH)
            cg.setFillColor(headerBg.cgColor)
            cg.fill(captionRect)
            cg.setStrokeColor(borderCol.cgColor)
            cg.setLineWidth(0.5)
            cg.move(to: CGPoint(x: captionRect.minX, y: captionRect.minY))
            cg.addLine(to: CGPoint(x: captionRect.maxX, y: captionRect.minY))
            cg.strokePath()

            let parsedURL = URL(string: trimmedURL) ?? URL(string: "https://\(trimmedURL)")
            let captionText = parsedURL?.host ?? trimmedURL
            let capStyle = NSMutableParagraphStyle()
            capStyle.lineBreakMode = .byTruncatingMiddle
            let capAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9.5, weight: .medium),
                .foregroundColor: secondaryTextCol,
                .paragraphStyle: capStyle
            ]
            (captionText as NSString).draw(
                in: CGRect(x: captionRect.minX + 10.0, y: captionRect.midY - 6.0, width: max(20.0, captionRect.width - 20.0), height: 13.0),
                withAttributes: capAttrs
            )
        }

        cg.restoreGState()

        cg.addPath(cardPath.cgPath)
        cg.setStrokeColor(borderCol.cgColor)
        cg.setLineWidth(1.0)
        cg.strokePath()
        cg.restoreGState()

        if !trimmedURL.isEmpty {
            let validURL: URL? = {
                if let u = URL(string: trimmedURL), u.scheme != nil { return u }
                return URL(string: "https://\(trimmedURL)")
            }()
            if let validURL, let ctx {
                let flippedRect = CGRect(
                    x: cardRect.minX,
                    y: pageHeight - cardRect.maxY,
                    width: cardRect.width,
                    height: cardRect.height
                )
                ctx.setURL(validURL, for: flippedRect)
            }
        }
    }

    private static func exportTextDocumentPDF(
        document: VeritasDocument,
        assetDirectory: URL,
        contentMatchesTheme: Bool,
        shouldCancel: (() -> Bool)? = nil
    ) -> Data {
        let cellPages = DocsCellPages(document)
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let margin: CGFloat = 48.0
        let contentWidth: CGFloat = pageBounds.width - margin * 2.0
        let pageTopY: CGFloat = margin
        let pageBottomY: CGFloat = pageBounds.height - margin
        let maxBodyHeight: CGFloat = pageBottomY - pageTopY

        let customPaperBG = document.textPageStyle?.documentColorHex.flatMap { DocsPageLayout.uiColor(hex: $0) }
        let paperBG = customPaperBG ?? UIColor(rgba: document.paperColor.lightColor)
        let darkPaper = customPaperBG.map { DocsPageLayout.isDarkColor($0) } ?? document.paperColor.isDarkPaper
        let customTextFG = document.textPageStyle?.textColorHex.flatMap { DocsPageLayout.uiColor(hex: $0) }
        let fgColor = customTextFG ?? (darkPaper ? UIColor(white: 0.94, alpha: 1.0) : UIColor(white: 0.10, alpha: 1.0))
        let secondaryColor = darkPaper ? UIColor(white: 0.65, alpha: 1.0) : UIColor(white: 0.45, alpha: 1.0)

        let titleString = document.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Note"
            : document.title
        let style = document.textPageStyle
        let effectiveFg = fgColor
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: DocsPageLayout.font(style?.face ?? .system, size: 24, bold: true),
            .foregroundColor: effectiveFg
        ]
        let measuredTitle = (titleString as NSString).boundingRect(
            with: CGSize(width: contentWidth, height: 140),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: titleAttrs,
            context: nil
        )
        let titleHeight = max(30.0, ceil(measuredTitle.height))
        let cover = DocsPageLayout.cover(style?.coverFilename, directory: assetDirectory)
        let coverBounds = CGRect(x: margin, y: margin, width: contentWidth, height: contentWidth / 4.6)
        let titleY = cover == nil ? margin : coverBounds.maxY + 16
        let page1BodyTopY = titleY + (style?.showTitle == false ? 0 : titleHeight + 16)

        // Prepare attributed rich body with divider replacement & dark/light text normalization
        let mutableBody: NSMutableAttributedString
        if let rtf = document.richBodyRTFData,
           let attr = try? NSMutableAttributedString(
               data: rtf,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ) {
            mutableBody = attr
        } else {
            mutableBody = NSMutableAttributedString(
                string: document.richBodyPlainText,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13.5),
                    .foregroundColor: fgColor
                ]
            )
        }

        mutableBody.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: mutableBody.length)) { val, range, _ in
            if mutableBody.attribute(.link, at: range.location, effectiveRange: nil) != nil { return }
            guard let col = val as? UIColor else {
                if contentMatchesTheme { mutableBody.addAttribute(.foregroundColor, value: fgColor, range: range) }
                return
            }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard col.getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            // Normalize to the paper foreground when content matches the theme, or when the
            // stored color would be invisible on the chosen paper (e.g. black on dark paper).
            let invisibleOnPaper = (darkPaper && lum < 0.25) || (!darkPaper && lum > 0.80)
            if contentMatchesTheme || invisibleOnPaper {
                mutableBody.addAttribute(.foregroundColor, value: fgColor, range: range)
            }
        }

        DocsPageLayout.adaptHighlights(in: mutableBody, darkPaper: darkPaper)
        let sections = TextContentRenderer.pdfSections(mutableBody, document: document, dark: darkPaper, width: contentWidth)
        let rule = NSAttributedString(string: "\n────────────────────────\n", attributes: [
            .font: UIFont.systemFont(ofSize: 12), .foregroundColor: secondaryColor
        ])
        for section in sections {
            TextContentRenderer.replaceDividers(in: section.body, with: rule)
        }

        // Prepare images & tables mapped into the 516pt content column
        enum TextDocItemPayload {
            case image(VeritasImageObject)
            case table(VeritasTableObject)
        }
        struct TextDocLayoutItem {
            let docY: CGFloat
            let localX: CGFloat
            let width: CGFloat
            let height: CGFloat
            let wrapMode: TextFlowWrapMode
            let payload: TextDocItemPayload
            /// True once this item has been deferred to a later page, so consecutive
            /// deferred items stack below each other instead of overlapping at `localY = 0`.
            var isDeferred: Bool = false
        }

        var allItems: [TextDocLayoutItem] = []
        for img in document.images {
            let rawW = max(24.0, CGFloat(img.rect.width))
            let rawH = max(24.0, CGFloat(img.rect.height))
            let scale = rawW > contentWidth ? (contentWidth / rawW) : 1.0
            let w = rawW * scale
            let h = min(maxBodyHeight - 8.0, rawH * scale)
            let x = max(0.0, min(contentWidth - w, CGFloat(img.rect.x)))
            let y = max(0.0, CGFloat(img.rect.y))
            allItems.append(TextDocLayoutItem(docY: y, localX: x, width: w, height: h, wrapMode: img.textWrapMode, payload: .image(img)))
        }
        for tbl in document.tables {
            let rawW = max(80.0, CGFloat(tbl.rect.width))
            let rawH = max(36.0, CGFloat(tbl.rect.height))
            let scale = rawW > contentWidth ? (contentWidth / rawW) : 1.0
            let w = rawW * scale
            let h = min(maxBodyHeight - 8.0, rawH * scale)
            let x = max(0.0, min(contentWidth - w, CGFloat(tbl.rect.x)))
            let y = max(0.0, CGFloat(tbl.rect.y))
            allItems.append(TextDocLayoutItem(docY: y, localX: x, width: w, height: h, wrapMode: tbl.textWrapMode, payload: .table(tbl)))
        }
        allItems.sort { lhs, rhs in
            if abs(lhs.docY - rhs.docY) > 0.5 { return lhs.docY < rhs.docY }
            return lhs.localX < rhs.localX
        }

        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        var wasCancelled = false
        let out = renderer.pdfData { ctx in
            var pageIndex = 0
            var lastPageBodyOriginY: CGFloat = page1BodyTopY
            var lastPageUsedBottomY: CGFloat = page1BodyTopY

            func drawSingleTextDocItem(_ entry: TextDocLayoutItem, at origin: CGPoint, in cg: CGContext) {
                switch entry.payload {
                case .image(let imgObj):
                    let imgURL = resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                    if let uiImg = cachedDownsampledImage(at: imgURL, maxPixelEdge: 2048.0), let cgImg = uiImg.cgImage {
                        let target = CGRect(x: origin.x, y: origin.y, width: entry.width, height: entry.height)
                        cg.saveGState()
                        if abs(imgObj.rotation) > 1e-4 {
                            cg.translateBy(x: target.midX, y: target.midY)
                            cg.rotate(by: CGFloat(imgObj.rotation))
                            cg.translateBy(x: -target.midX, y: -target.midY)
                        }
                        cg.translateBy(x: 0, y: target.maxY + target.minY)
                        cg.scaleBy(x: 1, y: -1)
                        cg.draw(cgImg, in: target)
                        cg.restoreGState()
                    }
                case .table(let tbl):
                    var positioned = tbl
                    positioned.rect = RectD(x: Double(origin.x), y: Double(origin.y), width: Double(entry.width), height: Double(entry.height))
                    drawTables([positioned], yShift: 0, invertColor: darkPaper && contentMatchesTheme, docs: true, pages: cellPages, in: cg)
                }
            }

            // A fresh TextKit flow starts on each explicit boundary. A
            // section can still occupy any number of ordinary overflow pages.
            let grouped = Dictionary(grouping: allItems) { item -> Int in
                let anchor: Int?
                switch item.payload {
                case .image(let image): anchor = image.isAnchored ? image.anchorCharIndex : nil
                case .table(let table): anchor = table.isAnchored ? table.anchorCharIndex : nil
                }
                guard let anchor else { return 0 }
                return sections.lastIndex(where: { $0.start <= anchor }) ?? 0
            }
            for (sectionIndex, section) in sections.enumerated() {
                if wasCancelled || pageIndex >= 5_000 { break }
                let textStorage = NSTextStorage(attributedString: section.body)
                let layoutManager = NSLayoutManager()
                textStorage.addLayoutManager(layoutManager)
                defer { textStorage.removeLayoutManager(layoutManager) }
                let totalGlyphs = layoutManager.numberOfGlyphs
                var nextGlyphIndex = 0
                var unplacedItems = grouped[sectionIndex] ?? []
                let firstPage = pageIndex
                // Later sections have already consumed the vertical gap from
                // the editor. Rebase their first anchored object to this sheet.
                var pageStartDocY: CGFloat = sectionIndex == 0 ? 0 : (unplacedItems.first?.docY ?? 0)
                while pageIndex == firstPage || nextGlyphIndex < totalGlyphs || !unplacedItems.isEmpty {
                    if shouldCancel?() == true {
                        wasCancelled = true
                        break
                    }
                    if pageIndex >= 5_000 { break }
                    let bodyTopY = (pageIndex == 0) ? page1BodyTopY : pageTopY
                    let availH = pageBottomY - bodyTopY

                    if nextGlyphIndex >= totalGlyphs, let firstItem = unplacedItems.first, firstItem.docY >= pageStartDocY + availH {
                        pageStartDocY = firstItem.docY
                    }

                    var placedOnPage: [(localY: CGFloat, item: TextDocLayoutItem)] = []
                    var remainingAfterPage: [TextDocLayoutItem] = []
                    var exclusionPaths: [UIBezierPath] = []
                    // Floor for items deferred onto this page so they stack cleanly.
                    var nextDeferredY: CGFloat = 0

                    for item in unplacedItems {
                        if item.docY < pageStartDocY + availH {
                            var localY = max(0.0, item.docY - pageStartDocY)
                            if item.isDeferred {
                                localY = max(localY, nextDeferredY)
                            }
                            if localY + item.height <= availH || localY == 0.0 {
                                var placedItem = item
                                placedItem.isDeferred = false
                                placedOnPage.append((localY, placedItem))
                                if item.isDeferred {
                                    nextDeferredY = localY + item.height + 8.0
                                }
                                switch item.wrapMode {
                                case .wrapSquare:
                                    let padRect = CGRect(
                                        x: max(0.0, item.localX - 8.0),
                                        y: max(0.0, localY - 6.0),
                                        width: min(contentWidth - max(0.0, item.localX - 8.0), item.width + 16.0),
                                        height: item.height + 12.0
                                    )
                                    exclusionPaths.append(UIBezierPath(rect: padRect))
                                case .breakText:
                                    let bandRect = CGRect(
                                        x: 0.0,
                                        y: max(0.0, localY - 8.0),
                                        width: contentWidth,
                                        height: item.height + 16.0
                                    )
                                    exclusionPaths.append(UIBezierPath(rect: bandRect))
                                case .inFront:
                                    break
                                }
                            } else {
                                var deferred = item
                                deferred.isDeferred = true
                                remainingAfterPage.append(deferred)
                            }
                        } else {
                            remainingAfterPage.append(item)
                        }
                    }
                    unplacedItems = remainingAfterPage

                    let container = NSTextContainer(size: CGSize(width: contentWidth, height: availH))
                    container.lineFragmentPadding = 0
                    container.exclusionPaths = exclusionPaths
                    layoutManager.addTextContainer(container)
                    let glyphRange = layoutManager.glyphRange(for: container)

                    // Avoid emitting a trailing completely empty page if exclusions blocked layout with 0 items
                    if pageIndex > 0 && glyphRange.length == 0 && placedOnPage.isEmpty && !unplacedItems.isEmpty {
                        layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
                        pageStartDocY += availH
                        continue
                    }
                    if pageIndex > firstPage && glyphRange.length == 0 && placedOnPage.isEmpty {
                        layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
                        break
                    }

                    autoreleasepool {
                        ctx.beginPage(withBounds: pageBounds, pageInfo: [:])
                        let cg = ctx.cgContext
                        cg.setFillColor(paperBG.cgColor)
                        cg.fill(pageBounds)

                        if pageIndex == 0, let cover {
                            cg.saveGState()
                            cg.clip(to: coverBounds)
                            cover.draw(in: DocsPageLayout.crop(cover.size, in: coverBounds,
                                                               position: style?.coverPosition ?? 0.5))
                            cg.restoreGState()
                        }
                        if pageIndex == 0 && style?.showTitle != false {
                            (titleString as NSString).draw(
                                in: CGRect(x: margin, y: titleY, width: contentWidth, height: titleHeight + 4.0),
                                withAttributes: titleAttrs
                            )
                            cg.saveGState()
                            cg.setStrokeColor(secondaryColor.withAlphaComponent(0.28).cgColor)
                            cg.setLineWidth(0.75)
                            let divY = titleY + titleHeight + 6.0
                            cg.move(to: CGPoint(x: margin, y: divY))
                            cg.addLine(to: CGPoint(x: margin + contentWidth, y: divY))
                            cg.strokePath()
                            cg.restoreGState()
                        }

                        for placed in placedOnPage where placed.item.wrapMode != .inFront {
                            drawSingleTextDocItem(
                                placed.item,
                                at: CGPoint(x: margin + placed.item.localX, y: bodyTopY + placed.localY),
                                in: cg
                            )
                        }

                        if glyphRange.length > 0 {
                            let textOrigin = CGPoint(x: margin, y: bodyTopY)
                            layoutManager.drawBackground(forGlyphRange: glyphRange, at: textOrigin)
                            layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: textOrigin)
                        }

                        for placed in placedOnPage where placed.item.wrapMode == .inFront {
                            drawSingleTextDocItem(
                                placed.item,
                                at: CGPoint(x: margin + placed.item.localX, y: bodyTopY + placed.localY),
                                in: cg
                            )
                        }
                    }

                    let usedTextBottom = glyphRange.length > 0 ? layoutManager.usedRect(for: container).maxY : 0.0
                    let usedItemsBottom = placedOnPage.map { $0.localY + $0.item.height }.max() ?? 0.0
                    lastPageBodyOriginY = bodyTopY
                    lastPageUsedBottomY = bodyTopY + max(usedTextBottom, usedItemsBottom)

                    let advancedGlyphs = NSMaxRange(glyphRange)
                    if advancedGlyphs <= nextGlyphIndex && placedOnPage.isEmpty && !unplacedItems.isEmpty {
                        pageStartDocY += availH
                    } else {
                        nextGlyphIndex = max(nextGlyphIndex, advancedGlyphs)
                        pageStartDocY += availH
                    }
                    pageIndex += 1

                    if nextGlyphIndex >= totalGlyphs && unplacedItems.isEmpty {
                        break
                    }
                }
            }

            // Linked Excerpts section at end (paginating onto additional pages cleanly if needed)
            let linkedExcerpts = document.textBoxes.filter { $0.deepLinkSource != nil }
            if !linkedExcerpts.isEmpty {
                var cursorY: CGFloat = (lastPageUsedBottomY > lastPageBodyOriginY + 2.0)
                    ? (lastPageUsedBottomY + 24.0)
                    : lastPageBodyOriginY

                func beginExcerptPage() {
                    ctx.beginPage(withBounds: pageBounds, pageInfo: [:])
                    let cg = ctx.cgContext
                    cg.setFillColor(paperBG.cgColor)
                    cg.fill(pageBounds)
                    cursorY = pageTopY
                }

                if cursorY + 60.0 > pageBottomY {
                    beginExcerptPage()
                }

                let sectionAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12.0, weight: .semibold),
                    .foregroundColor: secondaryColor
                ]
                ("Linked Excerpts" as NSString).draw(
                    in: CGRect(x: margin, y: cursorY, width: contentWidth, height: 18.0),
                    withAttributes: sectionAttrs
                )
                cursorY += 22.0

                let cardSurface = darkPaper
                    ? UIColor(red: 0.10, green: 0.13, blue: 0.20, alpha: 1.0)
                    : UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
                let cardBorder = darkPaper
                    ? UIColor.white.withAlphaComponent(0.20)
                    : UIColor.systemBlue.withAlphaComponent(0.28)
                let excerptTextAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12.5),
                    .foregroundColor: fgColor
                ]
                let sourceBadgeAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold),
                    .foregroundColor: UIColor.systemBlue
                ]

                for box in linkedExcerpts {
                    guard let link = box.deepLinkSource else { continue }
                    let bodyW = contentWidth - 28.0
                    let excerptText = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let measuredText = (excerptText as NSString).boundingRect(
                        with: CGSize(width: bodyW, height: maxBodyHeight - 48.0),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: excerptTextAttrs,
                        context: nil
                    )
                    let textH = max(16.0, ceil(measuredText.height))
                    let captionH: CGFloat = 16.0
                    let cardH = min(maxBodyHeight, textH + captionH + 26.0)

                    if cursorY + cardH > pageBottomY {
                        beginExcerptPage()
                    }

                    let cg = ctx.cgContext
                    let cardRect = CGRect(x: margin, y: cursorY, width: contentWidth, height: cardH)
                    let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 10.0)

                    cg.saveGState()
                    cg.addPath(cardPath.cgPath)
                    cg.setFillColor(cardSurface.cgColor)
                    cg.fillPath()
                    cg.addPath(cardPath.cgPath)
                    cg.setStrokeColor(cardBorder.cgColor)
                    cg.setLineWidth(1.0)
                    cg.strokePath()

                    let barRect = CGRect(x: cardRect.minX + 10.0, y: cardRect.minY + 10.0, width: 3.0, height: cardH - 20.0)
                    let barPath = UIBezierPath(roundedRect: barRect, cornerRadius: 1.5)
                    cg.addPath(barPath.cgPath)
                    cg.setFillColor(UIColor.systemBlue.cgColor)
                    cg.fillPath()

                    (excerptText as NSString).draw(
                        in: CGRect(x: cardRect.minX + 20.0, y: cardRect.minY + 10.0, width: bodyW, height: textH + 2.0),
                        withAttributes: excerptTextAttrs
                    )
                    let caption = "From \(link.sourceNoteTitle) • p.\(link.sourcePageIndex + 1)"
                    (caption as NSString).draw(
                        in: CGRect(x: cardRect.minX + 20.0, y: cardRect.maxY - captionH - 8.0, width: bodyW, height: captionH),
                        withAttributes: sourceBadgeAttrs
                    )
                    cg.restoreGState()

                    cursorY += cardH + 10.0
                }
            }
        }
        return wasCancelled ? Data() : out
    }

    private static func drawTables(_ tables: [VeritasTableObject], yShift: Double, invertColor: Bool, docs: Bool = false, pages: DocsCellPages? = nil, in cg: CGContext) {
        for table in tables {
            let calculation = TableCalculation(table)
            let rows = max(1, table.rows)
            let cols = max(1, table.columns)
            let layout = table.columnLayout(width: CGFloat(table.rect.width))
            let cellH = table.rect.height / Double(rows)
            let border = invertColor ? table.borderColor.adaptedForDarkPaper(preserveLightColors: true) : table.borderColor
            let defaultText: ColorRGBA = invertColor ? .white : .black
            cg.saveGState()
            if abs(table.rotation) > 1e-4 {
                let midX = table.rect.x + table.rect.width * 0.5
                let midY = table.rect.y + yShift + table.rect.height * 0.5
                cg.translateBy(x: midX, y: midY)
                cg.rotate(by: CGFloat(table.rotation))
                cg.translateBy(x: -midX, y: -midY)
            }
            cg.setStrokeColor(UIColor(rgba: border).cgColor)
            cg.setLineWidth(max(0.8, CGFloat(table.borderWidth)))
            for r in 0..<rows {
                for c in 0..<cols {
                    let cellRect = CGRect(
                        x: CGFloat(table.rect.x) + layout.edge(c),
                        y: table.rect.y + yShift + Double(r) * cellH,
                        width: layout.width(c),
                        height: cellH
                    )
                    let cell = table.cell(row: r, col: c)
                    let header = table.isHeader(row: r, col: c)
                    if let fill = table.fillColor(for: cell) {
                        cg.setFillColor(UIColor(rgba: invertColor ? fill.adaptedForDarkPaper(preserveLightColors: true) : fill).cgColor)
                        cg.fill(cellRect)
                    } else if header {
                        cg.setFillColor(UIColor(rgba: border).withAlphaComponent(0.14).cgColor)
                        cg.fill(cellRect)
                    }
                    cg.stroke(cellRect)
                    let displayed = pages?.display(cell, calculation: calculation) ?? calculation.display(cell)
                    if !displayed.isEmpty, !cellRect.isEmpty {
                        let baseFont = UIFont.systemFont(ofSize: CGFloat(cell.fontSize), weight: cell.isBold || header ? .bold : .regular)
                        var traits: UIFontDescriptor.SymbolicTraits = []
                        if cell.isBold || header { traits.insert(.traitBold) }
                        if cell.isItalic { traits.insert(.traitItalic) }
                        let font = baseFont.fontDescriptor.withSymbolicTraits(traits)
                            .map { UIFont(descriptor: $0, size: CGFloat(cell.fontSize)) } ?? baseFont
                        let para = NSMutableParagraphStyle()
                        switch cell.alignmentRaw {
                        case 3 where docs: para.alignment = .justified
                        case 1: para.alignment = .center
                        case 2: para.alignment = .right
                        default: para.alignment = .left
                        }
                        let textCol = cell.textColor.map {
                            invertColor ? $0.adaptedForDarkPaper(preserveLightColors: true) : $0
                        } ?? defaultText
                        var attrs: [NSAttributedString.Key: Any] = [
                            .font: docs ? cell.docsTypeface(header: header) : font,
                            .foregroundColor: UIColor(rgba: textCol),
                            .paragraphStyle: para
                        ]
                        if cell.isUnderline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                        if cell.isStrikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                        let textRect = cellRect.insetBy(dx: min(5, cellRect.width / 4), dy: min(4, cellRect.height / 4))
                        cg.saveGState()
                        cg.clip(to: cellRect)
                        (displayed as NSString).draw(in: textRect, withAttributes: attrs)
                        cg.restoreGState()
                    }
                }
            }
            cg.restoreGState()
        }
    }

    private static func drawMindMaps(_ maps: [VeritasMindMapObject], yShift: Double, invertColor: Bool, in cg: CGContext) {
        for map in maps {
            let byID = Dictionary(map.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            // Hide every descendant of a collapsed node (matches the interactive canvas).
            func isHidden(_ node: VeritasMindMapNode) -> Bool {
                var cur = node.parentId
                var depth = 0
                while let pid = cur, let p = byID[pid], depth < 32 {
                    if p.isCollapsed { return true }
                    cur = p.parentId
                    depth += 1
                }
                return false
            }
            let visible = map.nodes.filter { !isHidden($0) }
            let visibleIDs = Set(visible.map { $0.id })

            cg.saveGState()

            // Connectors between visible nodes only.
            for node in visible {
                guard let pid = node.parentId, visibleIDs.contains(pid), let parent = byID[pid] else { continue }
                let nodeColor = invertColor ? node.color.adaptedForDarkPaper(preserveLightColors: true) : node.color
                cg.setStrokeColor(UIColor(rgba: nodeColor).cgColor)
                cg.setLineWidth(2.0)
                let p0 = CGPoint(x: parent.position.x, y: parent.position.y + yShift)
                let p1 = CGPoint(x: node.position.x, y: node.position.y + yShift)
                let midX = (p0.x + p1.x) * 0.5
                cg.move(to: p0)
                cg.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
                cg.strokePath()
            }

            for node in visible {
                let isRoot = (node.parentId == nil)
                let fontSize: CGFloat = isRoot ? 15.0 : 13.0
                let font = UIFont.systemFont(ofSize: fontSize, weight: isRoot ? .bold : .semibold)
                let text = node.text
                let textSize = (text as NSString).size(withAttributes: [.font: font])
                let padX: CGFloat = 14.0
                let padY: CGFloat = 9.0
                let pillW = max(48.0, min(240.0, ceil(textSize.width) + padX * 2))
                let pillH = max(30.0, ceil(textSize.height) + padY * 2)
                let rect = CGRect(
                    x: node.position.x - Double(pillW) * 0.5,
                    y: node.position.y + yShift - Double(pillH) * 0.5,
                    width: Double(pillW),
                    height: Double(pillH)
                )
                let fill = invertColor ? node.color.adaptedForDarkPaper(preserveLightColors: true) : node.color

                if node.shapeStyle == 3 {
                    // Clean underline: no pill, just a rule beneath the text.
                    cg.setStrokeColor(UIColor(rgba: fill).cgColor)
                    cg.setLineWidth(2.5)
                    cg.move(to: CGPoint(x: rect.minX + 2, y: rect.maxY - 2))
                    cg.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.maxY - 2))
                    cg.strokePath()
                } else {
                    let path: CGPath
                    switch node.shapeStyle {
                    case 2:
                        path = CGPath(ellipseIn: rect, transform: nil)
                    case 1:
                        let cr = min(12.0, min(rect.width, rect.height) * 0.4)
                        path = CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
                    default:
                        let cr = min(rect.width, rect.height) * 0.5
                        path = CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
                    }
                    cg.addPath(path)
                    cg.setFillColor(UIColor(rgba: fill).cgColor)
                    cg.fillPath()
                }

                let para = NSMutableParagraphStyle()
                para.alignment = .center
                let labelCol: ColorRGBA = node.shapeStyle == 3
                    ? (invertColor ? .white : .black)
                    : (fill.relativeLuminance > 0.52 ? .black : .white)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: UIColor(rgba: labelCol),
                    .paragraphStyle: para
                ]
                let textRect = node.shapeStyle == 3
                    ? rect.insetBy(dx: 4, dy: 2)
                    : rect.insetBy(dx: padX * 0.5, dy: padY * 0.5)
                (text as NSString).draw(in: textRect, withAttributes: attrs)
            }

            cg.restoreGState()
        }
    }

    /// Downsamples oversized raster images so the longest pixel edge is capped at `maxPixelEdge` (2048 px),
    /// preserving aspect ratio and PNG alpha transparency while encoding opaque photos as JPEG (`0.88`).
    public static func preparedImageAssetData(
        from image: UIImage,
        maxPixelEdge: CGFloat = 2048.0,
        jpegQuality: CGFloat = 0.88
    ) -> (data: Data, fileExtension: String)? {
        let rawPixelW = image.size.width * image.scale
        let rawPixelH = image.size.height * image.scale
        guard rawPixelW > 0, rawPixelH > 0 else { return nil }

        let hasAlpha: Bool = {
            guard let cg = image.cgImage else { return false }
            switch cg.alphaInfo {
            case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
                return true
            case .none, .noneSkipFirst, .noneSkipLast:
                return false
            @unknown default:
                return false
            }
        }()

        let longestEdge = max(rawPixelW, rawPixelH)
        let targetImage: UIImage
        if longestEdge > maxPixelEdge || image.imageOrientation != .up || image.cgImage == nil {
            let scale = longestEdge > maxPixelEdge ? (maxPixelEdge / longestEdge) : 1.0
            let targetSize = CGSize(
                width: max(1.0, (rawPixelW * scale).rounded()),
                height: max(1.0, (rawPixelH * scale).rounded())
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = !hasAlpha
            targetImage = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            targetImage = image
        }

        if hasAlpha, let png = targetImage.pngData() {
            return (png, "png")
        }
        if let jpg = targetImage.jpegData(compressionQuality: jpegQuality) {
            return (jpg, "jpg")
        }
        if let png = targetImage.pngData() {
            return (png, "png")
        }
        return nil
    }

    /// Shared bounded cache for downsampled canvas, sticker, thumbnail, and export images
    /// (`64 MB` / `48` decoded bitmaps max so big assets never accumulate across features).
    public static let sharedImageCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    public static func decodedImageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let w = Int((image.size.width * image.scale).rounded())
        let h = Int((image.size.height * image.scale).rounded())
        return max(1, w * h * 4)
    }

    /// Cached wrapper around `downsampledImage(at:maxPixelEdge:)` using `sharedImageCache`.
    public static func cachedDownsampledImage(at url: URL, maxPixelEdge: CGFloat = 2048.0) -> UIImage? {
        let edgeBucket = max(64, Int(maxPixelEdge.rounded()))
        let key = "\(url.path)|\(edgeBucket)" as NSString
        if let cached = sharedImageCache.object(forKey: key) {
            return cached
        }
        guard FileManager.default.fileExists(atPath: url.path),
              let loaded = downsampledImage(at: url, maxPixelEdge: maxPixelEdge) else {
            return nil
        }
        sharedImageCache.setObject(loaded, forKey: key, cost: decodedImageByteCost(loaded))
        return loaded
    }

    /// Loads and downsamples an image file URL via ImageIO without decoding oversized source bitmaps into RAM.
    public static func downsampledImage(at url: URL, maxPixelEdge: CGFloat = 2048.0) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }
        return downsampledImage(from: source, maxPixelEdge: maxPixelEdge) ?? UIImage(contentsOfFile: url.path)
    }

    /// Loads and downsamples encoded image bytes via ImageIO without decoding oversized source bitmaps into RAM.
    public static func downsampledImage(data: Data, maxPixelEdge: CGFloat = 2048.0) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return UIImage(data: data)
        }
        return downsampledImage(from: source, maxPixelEdge: maxPixelEdge) ?? UIImage(data: data)
    }

    private static func downsampledImage(from source: CGImageSource, maxPixelEdge: CGFloat) -> UIImage? {
        var targetMax = maxPixelEdge
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let pxW = props[kCGImagePropertyPixelWidth] as? CGFloat,
           let pxH = props[kCGImagePropertyPixelHeight] as? CGFloat,
           max(pxW, pxH) > 0 {
            targetMax = min(maxPixelEdge, max(pxW, pxH))
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImg)
    }

    /// Exports non-empty pages as high-resolution PNG images (skipping blank pages unless all pages are blank).
    public static func exportPageImages(
        document: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        contentMatchesTheme: Bool = true
    ) -> [Data] {
        let pdfData = exportVectorPDF(
            document: document,
            assetDirectory: assetDirectory,
            stickersDirectory: stickersDirectory,
            contentMatchesTheme: contentMatchesTheme
        )
        guard let pdf = PDFDocument(data: pdfData) else { return [] }
        var imagesData: [Data] = []
        for idx in 0..<pdf.pageCount {
            autoreleasepool {
                guard let page = pdf.page(at: idx) else { return }
                let box = page.bounds(for: .cropBox)
                let targetW = max(1024.0, min(2048.0, box.width * 2.0))
                let scale = targetW / max(box.width, 1)
                let size = CGSize(width: targetW, height: box.height * scale)
                let renderer = UIGraphicsImageRenderer(size: size)
                let img = renderer.image { ctx in
                    let cg = ctx.cgContext
                    UIColor.white.setFill()
                    cg.fill(CGRect(origin: .zero, size: size))
                    cg.translateBy(x: 0, y: size.height)
                    cg.scaleBy(x: scale, y: -scale)
                    page.draw(with: .cropBox, to: cg)
                }
                if let png = img.pngData() {
                    imagesData.append(png)
                }
            }
        }
        return imagesData
    }

    /// Exports a pure rich-text document (`CanvasLayoutMode.textDocument`) as Rich Text Format (`.rtf`).
    public static func exportTextDocumentRTF(document: VeritasDocument) -> Data? {
        let out = NSMutableAttributedString()
        let titleAttr = NSAttributedString(
            string: (document.title.isEmpty ? "Untitled Note" : document.title) + "\n\n",
            attributes: [
                .font: DocsPageLayout.font(document.textPageStyle?.face ?? .system, size: 24, bold: true),
                .foregroundColor: UIColor.black
            ]
        )
        if document.textPageStyle?.showTitle != false { out.append(titleAttr) }

        let body = document.richBodyRTFData.flatMap { data in
            try? NSMutableAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        } ?? NSMutableAttributedString(string: document.richBodyPlainText, attributes: [
            .font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black
        ])
        TextContentRenderer.expand(body, document: document) { content in
            TextContentRenderer.code(content.source, language: .plain, dark: false)
        }
        TextContentRenderer.replaceDividers(in: body, with: NSAttributedString(string: "\n────────────────────────\n"))
        out.append(body)

        let cellPages = DocsCellPages(document)
        for tbl in document.tables {
            let calculation = TableCalculation(tbl)
            out.append(NSAttributedString(string: "\n\n"))
            for r in 0..<tbl.rows {
                for c in 0..<tbl.columns {
                    let weight: UIFont.Weight = tbl.isHeader(row: r, col: c) ? .bold : .regular
                    let value = cellPages.display(tbl.cell(row: r, col: c), calculation: calculation)
                    out.append(NSAttributedString(
                        string: value + (c + 1 == tbl.columns ? "\n" : "\t|\t"),
                        attributes: [.font: UIFont.monospacedSystemFont(ofSize: 12, weight: weight)]
                    ))
                }
            }
        }

        return try? out.data(
            from: NSRange(location: 0, length: out.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    /// Exports a pure rich-text document (`CanvasLayoutMode.textDocument`) as GitHub-flavored Markdown (`.md`).
    public static func exportTextDocumentMarkdown(document: VeritasDocument) -> Data? {
        var md = "# \(document.title.isEmpty ? "Untitled Note" : document.title)\n\n"
        if document.textPageStyle?.showTitle == false { md = "" }
        md += richBodyMarkdown(document)
        let cellPages = DocsCellPages(document)
        if !document.tables.isEmpty {
            md += "\n\n"
            for tbl in document.tables {
                let calculation = TableCalculation(tbl)
                for r in 0..<tbl.rows {
                    let rowCells = (0..<tbl.columns).map { c -> String in
                        let cell = tbl.cell(row: r, col: c)
                        var value = cellPages.display(cell, calculation: calculation).replacingOccurrences(of: "\n", with: " ")
                        if cell.docsPageID != nil { value = value.replacingOccurrences(of: "|", with: "\\|") }
                        // Markdown's first row is already a header.
                        return r > 0 && tbl.hasHeaderColumn && c == 0 && !value.isEmpty ? "**" + value + "**" : value
                    }
                    md += "| " + rowCells.joined(separator: " | ") + " |\n"
                    if r == 0 {
                        md += "| " + Array(repeating: "---", count: tbl.columns).joined(separator: " | ") + " |\n"
                    }
                }
                md += "\n"
            }
        }
        // Linked excerpts (pulled from other notes) become Markdown blockquotes.
        for box in document.textBoxes where box.deepLinkSource != nil {
            guard let link = box.deepLinkSource else { continue }
            let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            md += "> " + text.replacingOccurrences(of: "\n", with: "\n> ") + "\n"
            md += ">\n> — From \(link.sourceNoteTitle) • p.\(link.sourcePageIndex + 1)\n\n"
        }
        return md.data(using: .utf8)
    }

    /// Applies the shared plain-text Markdown normalizations (divider, checkboxes, bullets).
    private static func plainBodyMarkdown(_ text: String) -> String {
        DocsRule.plain(text)
            .replacingOccurrences(of: "○ ", with: "- [ ] ")
            .replacingOccurrences(of: "☑ ", with: "- [x] ")
            .replacingOccurrences(of: "• ", with: "- ")
    }

    /// Renders the rich body (`.richBodyRTFData`) to Markdown, preserving headings (bold +
    /// larger font), `**bold**`, `*italic*`, `` `monospaced` ``, and `[text](url)` links.
    /// Falls back to the plain-text normalization when no RTF body exists.
    private static func richBodyMarkdown(_ document: VeritasDocument) -> String {
        let rich = document.richBodyRTFData.flatMap { data in
            try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                    documentAttributes: nil)
        }
        let attr = rich ?? NSAttributedString(string: document.richBodyPlainText)

        if let blocks = document.textBlocks, blocks.contains(where: { $0.content != nil }) {
            let index = TextBlockIndex(attr.string, saved: blocks)
            if index.blocks == blocks {
                var output = ""
                var start = 0
                for i in blocks.indices {
                    guard let content = blocks[i].content else { continue }
                    let end = NSMaxRange(index.range(i))
                    output += formattedMarkdown(attr.attributedSubstring(from: NSRange(location: start, length: end - start)))
                    let blockMarkdown: String
                    if case .code(let lang, let source) = content {
                        let resolved = DocsCodeLanguage.resolved(id: blocks[i].codeLanguageID, fallback: lang)
                        blockMarkdown = TextBlockContent.codeMarkdown(fence: resolved.fence, source: source)
                    } else {
                        blockMarkdown = content.markdown
                    }
                    output += "\n" + blockMarkdown + "\n\n"
                    start = end
                }
                return output + formattedMarkdown(attr.attributedSubstring(from: NSRange(location: start, length: attr.length - start)))
            }
        }
        return rich == nil ? plainBodyMarkdown(document.richBodyPlainText) : formattedMarkdown(attr)
    }

    private static func formattedMarkdown(_ attr: NSAttributedString) -> String {
        // Body font size = smallest run size; anything bold and ≥ +3pt is treated as a heading.
        var sizes: [CGFloat] = []
        attr.enumerateAttribute(.font, in: NSRange(location: 0, length: attr.length)) { val, _, _ in
            if let f = val as? UIFont { sizes.append(f.pointSize) }
        }
        let baseSize = sizes.min() ?? 13.5

        let full = attr.string as NSString
        var out = ""
        var atLineStart = true
        attr.enumerateAttributes(in: NSRange(location: 0, length: attr.length)) { attrs, range, _ in
            let font = attrs[.font] as? UIFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let isBold = traits.contains(.traitBold)
            let isItalic = traits.contains(.traitItalic)
            let isMono = traits.contains(.traitMonoSpace)
            let isHeading = isBold && (font?.pointSize ?? baseSize) >= baseSize + 3.0
            let linkURL: URL? = {
                if let u = attrs[.link] as? URL { return u }
                if let s = attrs[.link] as? String { return URL(string: s) }
                return nil
            }()

            let runText = full.substring(with: range)
            let pieces = runText.components(separatedBy: "\n")
            for (index, piece) in pieces.enumerated() {
                if index > 0 {
                    out += "\n"
                    atLineStart = true
                }
                guard !piece.isEmpty else { continue }
                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    out += piece
                    continue
                }
                var wrapped = trimmed
                if isMono { wrapped = "`\(trimmed)`" }
                if isItalic { wrapped = "*\(wrapped)*" }
                if isBold && !isHeading { wrapped = "**\(wrapped)**" }
                if let linkURL { wrapped = "[\(trimmed)](\(linkURL.absoluteString))" }
                out += (atLineStart && isHeading ? "## " : "") + wrapped
                atLineStart = false
            }
        }
        return plainBodyMarkdown(out)
    }

    private static func drawTemplatePattern(
        in cg: CGContext,
        rect: CGRect,
        pattern: PaperTemplatePattern,
        isDark: Bool,
        narrowMargins: Bool
    ) {
        guard pattern != .blank else { return }
        let lineColor = isDark
            ? UIColor(white: 1.0, alpha: 0.24)
            : UIColor(red: 0.72, green: 0.75, blue: 0.80, alpha: 0.65)
        cg.saveGState()

        switch pattern {
        case .blank:
            break
        case .dotsSmall, .dotsMedium:
            let step: CGFloat = pattern == .dotsSmall ? 18.0 : 26.0
            let r: CGFloat = 1.1
            cg.setFillColor(lineColor.cgColor)
            var x = rect.minX + step * 0.5
            while x < rect.maxX {
                var y = rect.minY + step * 0.5
                while y < rect.maxY {
                    cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    y += step
                }
                x += step
            }
        case .linesNarrow, .linesCollege, .linesWide, .cornell:
            let step: CGFloat = pattern == .linesNarrow ? 20.0 : (pattern == .linesWide ? 32.0 : 25.0)
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.8)
            var y = rect.minY + (pattern == .cornell ? 96.0 : 64.0)
            while y < rect.maxY - 12 {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()

            let marginX = rect.minX + (pattern == .cornell ? 150.0 : (narrowMargins ? 28.0 : 54.0))
            if marginX < rect.maxX {
                cg.setStrokeColor(UIColor.systemRed.withAlphaComponent(isDark ? 0.42 : 0.35).cgColor)
                cg.setLineWidth(1.0)
                cg.move(to: CGPoint(x: marginX, y: rect.minY))
                cg.addLine(to: CGPoint(x: marginX, y: rect.maxY))
                cg.strokePath()
            }
        case .gridSmall:
            let step: CGFloat = 18.0
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.75)
            var gx = rect.minX
            while gx <= rect.maxX {
                cg.move(to: CGPoint(x: gx, y: rect.minY))
                cg.addLine(to: CGPoint(x: gx, y: rect.maxY))
                gx += step
            }
            var gy = rect.minY
            while gy <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: gy))
                cg.addLine(to: CGPoint(x: rect.maxX, y: gy))
                gy += step
            }
            cg.strokePath()
        case .gridEngineering:
            // Engineering pad: fine subdivision with a darker/thicker accent every 5th line.
            let minor: CGFloat = 20.0
            let majorEvery = 5
            let minorPath = CGMutablePath()
            let majorPath = CGMutablePath()
            var col = 0
            var x = rect.minX
            while x <= rect.maxX {
                if col % majorEvery == 0 {
                    majorPath.move(to: CGPoint(x: x, y: rect.minY))
                    majorPath.addLine(to: CGPoint(x: x, y: rect.maxY))
                } else {
                    minorPath.move(to: CGPoint(x: x, y: rect.minY))
                    minorPath.addLine(to: CGPoint(x: x, y: rect.maxY))
                }
                col += 1
                x += minor
            }
            var row = 0
            var y = rect.minY
            while y <= rect.maxY {
                if row % majorEvery == 0 {
                    majorPath.move(to: CGPoint(x: rect.minX, y: y))
                    majorPath.addLine(to: CGPoint(x: rect.maxX, y: y))
                } else {
                    minorPath.move(to: CGPoint(x: rect.minX, y: y))
                    minorPath.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                row += 1
                y += minor
            }
            cg.setStrokeColor(lineColor.withAlphaComponent(lineColor.cgColor.alpha * 0.62).cgColor)
            cg.setLineWidth(0.6)
            cg.addPath(minorPath)
            cg.strokePath()
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(1.1)
            cg.addPath(majorPath)
            cg.strokePath()
        case .isometric:
            // True equilateral-triangle lattice (30deg / 150deg / 90deg), clipped to the page.
            let step: CGFloat = 26.0
            let corners = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY)
            ]
            let familyRadians: [CGFloat] = [.pi / 6.0, .pi * 5.0 / 6.0, .pi / 2.0]
            let span = hypot(rect.width, rect.height) * 1.5 + step
            cg.saveGState()
            cg.clip(to: rect)
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.7)
            for radians in familyRadians {
                let dir = CGPoint(x: cos(radians), y: sin(radians))
                let normal = CGPoint(x: -dir.y, y: dir.x)
                let projections = corners.map { $0.x * normal.x + $0.y * normal.y }
                let minP = projections.min() ?? 0
                let maxP = projections.max() ?? 0
                var k = (minP / step).rounded(.down) * step
                while k <= maxP {
                    let base = CGPoint(x: normal.x * k, y: normal.y * k)
                    cg.move(to: CGPoint(x: base.x - dir.x * span, y: base.y - dir.y * span))
                    cg.addLine(to: CGPoint(x: base.x + dir.x * span, y: base.y + dir.y * span))
                    k += step
                }
            }
            cg.strokePath()
            cg.restoreGState()
        case .music:
            let m = rect.width * 0.085
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.75)
            var topY = rect.minY + 56.0
            while topY + 24.8 < rect.maxY - 24.0 {
                for line in 0..<5 {
                    let y = topY + CGFloat(line) * 6.2
                    cg.move(to: CGPoint(x: rect.minX + m, y: y))
                    cg.addLine(to: CGPoint(x: rect.maxX - m, y: y))
                }
                topY += 56.8
            }
            cg.strokePath()
        case .checklist:
            let m = rect.width * (narrowMargins ? 0.05 : 0.085)
            let step: CGFloat = 28.0
            let boxSize: CGFloat = step * 0.48
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.75)
            var y = rect.minY + 64.0
            while y < rect.maxY - 20.0 {
                cg.move(to: CGPoint(x: rect.minX + m + boxSize + 10.0, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX - m, y: y))
                cg.addRect(CGRect(x: rect.minX + m, y: y - boxSize * 0.85, width: boxSize, height: boxSize))
                y += step
            }
            cg.strokePath()
        case .penmanship:
            let m = rect.width * 0.075
            let row: CGFloat = 48.0
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.85)
            var y = rect.minY + 56.0
            while y + row < rect.maxY - 18.0 {
                cg.move(to: CGPoint(x: rect.minX + m, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX - m, y: y))
                cg.move(to: CGPoint(x: rect.minX + m, y: y + row * 0.84))
                cg.addLine(to: CGPoint(x: rect.maxX - m, y: y + row * 0.84))
                y += row + 20.0
            }
            cg.strokePath()
            cg.setLineDash(phase: 0, lengths: [4, 4])
            y = rect.minY + 56.0
            while y + row < rect.maxY - 18.0 {
                cg.move(to: CGPoint(x: rect.minX + m, y: y + row * 0.42))
                cg.addLine(to: CGPoint(x: rect.maxX - m, y: y + row * 0.42))
                y += row + 20.0
            }
            cg.strokePath()
        case .dayPlanner:
            let m = rect.width * 0.075
            let top = rect.minY + 56.0
            let bottom = rect.maxY - 44.0
            let gutter = rect.minX + m + (rect.width - m * 2) * 0.56
            let row = max(14.0, (bottom - top) / 14.0)
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.75)
            var y = top
            while y <= bottom + 1 {
                cg.move(to: CGPoint(x: rect.minX + m, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX - m, y: y))
                y += row
            }
            cg.strokePath()
            cg.setStrokeColor(UIColor.systemRed.withAlphaComponent(isDark ? 0.42 : 0.35).cgColor)
            cg.setLineWidth(1.0)
            cg.move(to: CGPoint(x: gutter, y: top))
            cg.addLine(to: CGPoint(x: gutter, y: bottom))
            cg.strokePath()
        case .weekPlanner:
            let m = rect.width * 0.07
            let area = CGRect(x: rect.minX + m, y: rect.minY + 56.0, width: max(40, rect.width - m * 2), height: max(40, rect.height - 96.0))
            let cw = area.width / 2.0
            let ch = area.height / 4.0
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.85)
            for c in 0..<2 {
                for r in 0..<4 {
                    let cell = CGRect(x: area.minX + CGFloat(c) * cw + 4, y: area.minY + CGFloat(r) * ch + 4, width: cw - 8, height: ch - 8)
                    cg.addRect(cell)
                    let hdr = cell.minY + min(cell.height * 0.28, 18.0)
                    cg.move(to: CGPoint(x: cell.minX, y: hdr))
                    cg.addLine(to: CGPoint(x: cell.maxX, y: hdr))
                }
            }
            cg.strokePath()
        case .storyboard:
            let m = rect.width * 0.08
            let area = CGRect(x: rect.minX + m, y: rect.minY + 56.0, width: max(40, rect.width - m * 2), height: max(40, rect.height - 96.0))
            let cw = area.width / 2.0
            let ch = area.height / 3.0
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.9)
            for c in 0..<2 {
                for r in 0..<3 {
                    let frameW = max(12, cw - 12)
                    let frameH = max(10, (ch - 20) * 0.72)
                    let fx = area.minX + CGFloat(c) * cw + 6
                    let fy = area.minY + CGFloat(r) * ch + 6
                    cg.addRect(CGRect(x: fx, y: fy, width: frameW, height: frameH))
                    let lineY = fy + frameH + 8
                    if lineY < area.minY + CGFloat(r + 1) * ch {
                        cg.move(to: CGPoint(x: fx, y: lineY))
                        cg.addLine(to: CGPoint(x: fx + frameW, y: lineY))
                    }
                }
            }
            cg.strokePath()
        }

        cg.restoreGState()
    }

    private static func drawShape(_ shape: ShapeObject, yShift: Double, reading: Bool = false, invertColor: Bool, preserveLightOnNativeDark: Bool = false, in cg: CGContext) {
        let r = CGRect(x: shape.rect.x, y: shape.rect.y + yShift, width: shape.rect.width, height: shape.rect.height)
        cg.saveGState()

        // Geometry is built in unrotated canvas coordinates; rotation is applied to the
        // fill/stroke/label only, so eraser masks stay aligned with the unrotated shape.
        let path = CGMutablePath()
        let isOpen = (shape.isOpenOutline == true)
        if let verts = shape.customVertices, verts.count >= (isOpen ? 2 : 3) {
            path.move(to: CGPoint(x: r.minX + verts[0].x * r.width, y: r.minY + verts[0].y * r.height))
            for v in verts.dropFirst() {
                path.addLine(to: CGPoint(x: r.minX + v.x * r.width, y: r.minY + v.y * r.height))
            }
            if !isOpen {
                path.closeSubpath()
                if let holes = shape.customHoles, !holes.isEmpty {
                    for hole in holes where hole.count >= 3 {
                        path.move(to: CGPoint(x: r.minX + hole[0].x * r.width, y: r.minY + hole[0].y * r.height))
                        for hv in hole.dropFirst() {
                            path.addLine(to: CGPoint(x: r.minX + hv.x * r.width, y: r.minY + hv.y * r.height))
                        }
                        path.closeSubpath()
                    }
                }
            }
        } else {
            switch shape.kind {
            case .rectangle:
                if shape.cornerRadius > 0.5 {
                    let cr = min(min(r.width, r.height) * 0.45, CGFloat(shape.cornerRadius))
                    path.addPath(CGPath(roundedRect: r, cornerWidth: cr, cornerHeight: cr, transform: nil))
                } else {
                    path.addRect(r)
                }
            case .circle:
                path.addEllipse(in: r)
            case .orthogonalArrow:
                let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
                if route.count >= 2 {
                    let worldToPDF: (Vec2) -> CGPoint = { CGPoint(x: $0.x, y: $0.y + yShift) }
                    let radius = CGFloat(max(0, shape.cornerRadius))
                    path.addPath(OrthogonalConnectorRouter.roundedCGPath(route, radius: radius, transform: worldToPDF))
                    let last = worldToPDF(route[route.count - 1])
                    let prev = worldToPDF(route[route.count - 2])
                    let dx = last.x - prev.x
                    let dy = last.y - prev.y
                    let segLen = hypot(dx, dy)
                    if segLen > 4.0 {
                        let ang = atan2(dy, dx)
                        let headLen = min(CGFloat(shape.strokeWidth) * 3.8, segLen * 0.45)
                        if headLen > 1.0 {
                            path.move(to: CGPoint(x: last.x - headLen * cos(ang - 0.52), y: last.y - headLen * sin(ang - 0.52)))
                            path.addLine(to: last)
                            path.addLine(to: CGPoint(x: last.x - headLen * cos(ang + 0.52), y: last.y - headLen * sin(ang + 0.52)))
                        }
                    }
                }
            case .connector, .arrow:
                let sPt = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
                let ePt = shape.lineEnd ?? Vec2(shape.rect.x + shape.rect.width, shape.rect.y + shape.rect.height)
                let p1 = CGPoint(x: sPt.x, y: sPt.y + yShift)
                let p2 = CGPoint(x: ePt.x, y: ePt.y + yShift)
                let pCtrl = shape.controlPoint.map { CGPoint(x: $0.x, y: $0.y + yShift) }
                path.move(to: p1)
                if let cp = pCtrl {
                    path.addQuadCurve(to: p2, control: cp)
                } else {
                    path.addLine(to: p2)
                }
                if shape.kind == .arrow {
                    let ref = pCtrl ?? p1
                    var dx = p2.x - ref.x
                    var dy = p2.y - ref.y
                    if hypot(dx, dy) < 2.0 {
                        dx = p2.x - p1.x
                        dy = p2.y - p1.y
                    }
                    let chordLen = hypot(p2.x - p1.x, p2.y - p1.y)
                    let tanLen = hypot(dx, dy)
                    if tanLen > 2.0 && chordLen > 4.0 {
                        let ang = atan2(dy, dx)
                        let headLen = min(max(12.0, CGFloat(shape.arrowOutlineWidth) * 3.8), chordLen * 0.45)
                        path.move(to: CGPoint(x: p2.x - headLen * cos(ang - 0.52), y: p2.y - headLen * sin(ang - 0.52)))
                        path.addLine(to: p2)
                        path.addLine(to: CGPoint(x: p2.x - headLen * cos(ang + 0.52), y: p2.y - headLen * sin(ang + 0.52)))
                    }
                }
            case .triangle:
                path.move(to: CGPoint(x: r.midX, y: r.minY))
                path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
                path.closeSubpath()
            case .diamond:
                path.move(to: CGPoint(x: r.midX, y: r.minY))
                path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                path.addLine(to: CGPoint(x: r.midX, y: r.maxY))
                path.addLine(to: CGPoint(x: r.minX, y: r.midY))
                path.closeSubpath()
            case .cloud, .speechBubble:
                path.addPath(CanvasInkGeometry.symbolPath(shape.kind, in: r))
            case .hexagon:
                if let sides = shape.polygonSides, (5...8).contains(sides) {
                    // Regular N-gon inscribed in the shape box (matches the canvas renderer).
                    let center = CGPoint(x: r.midX, y: r.midY)
                    let rx = r.width * 0.5
                    let ry = r.height * 0.5
                    for i in 0..<sides {
                        let angle = (Double(i) * 2.0 * .pi / Double(sides)) - (.pi * 0.5)
                        let pt = CGPoint(x: center.x + CGFloat(cos(angle)) * rx, y: center.y + CGFloat(sin(angle)) * ry)
                        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    path.closeSubpath()
                } else {
                    let dx = r.width * 0.25
                    path.move(to: CGPoint(x: r.minX + dx, y: r.minY))
                    path.addLine(to: CGPoint(x: r.maxX - dx, y: r.minY))
                    path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                    path.addLine(to: CGPoint(x: r.maxX - dx, y: r.maxY))
                    path.addLine(to: CGPoint(x: r.minX + dx, y: r.maxY))
                    path.addLine(to: CGPoint(x: r.minX, y: r.midY))
                    path.closeSubpath()
                }
            case .star:
                let center = CGPoint(x: r.midX, y: r.midY)
                let outerR = min(r.width, r.height) * 0.5
                let innerR = outerR * 0.42
                for i in 0..<10 {
                    let rad = (i % 2 == 0) ? outerR : innerR
                    let angle = -CGFloat.pi / 2 + CGFloat(i) * (.pi / 5)
                    let pt = CGPoint(x: center.x + cos(angle) * rad, y: center.y + sin(angle) * rad)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
            }
        }

        let needsTransparency = !shape.erasedPaths.isEmpty || shape.toolKind == .highlighter || shape.strokeColor.a < 0.99
        if needsTransparency {
            if shape.toolKind == .highlighter || shape.strokeColor.a < 0.99 {
                cg.setAlpha(CGFloat(shape.strokeColor.a))
            }
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        // Fill / stroke / label rotate together with the shape inside the transparency layer.
        cg.saveGState()
        if !shape.isConnectorLike && abs(shape.rotation) > 1e-4 {
            cg.translateBy(x: r.midX, y: r.midY)
            cg.rotate(by: CGFloat(shape.rotation))
            cg.translateBy(x: -r.midX, y: -r.midY)
        }

        if let fill = shape.fillColor, !shape.isConnectorLike, shape.isOpenOutline != true {
            cg.addPath(path)
            let resolvedFill = invertColor
                ? fill.resolvedForPaper(
                    isDarkPaper: preserveLightOnNativeDark,
                    contentMatchesTheme: true,
                    authoredPaperDark: shape.authoredPaperDark
                )
                : fill
            cg.setFillColor(UIColor(rgba: resolvedFill).cgColor)
            cg.fillPath(using: .evenOdd)
        }
        if shape.strokeWidth > 0 {
            var drawCol = (shape.toolKind == .highlighter || shape.strokeColor.a < 0.99)
                ? ColorRGBA(r: shape.strokeColor.r, g: shape.strokeColor.g, b: shape.strokeColor.b, a: 1.0)
                : shape.strokeColor
            if invertColor && shape.toolKind != .highlighter {
                drawCol = drawCol.resolvedForPaper(
                    isDarkPaper: preserveLightOnNativeDark,
                    contentMatchesTheme: true,
                    authoredPaperDark: shape.authoredPaperDark
                )
            }
            if !reading || !SnappedInkRenderer.paintReaderPencil(path, shape: shape, color: drawCol, in: cg) {
                cg.addPath(path)
                if shape.toolKind == .pencil {
                    let tile = PaperCanvasUnderlayView.makePencilTileImage(baseColor: drawCol)
                    cg.setStrokeColor(UIColor(patternImage: tile).cgColor)
                } else {
                    cg.setStrokeColor(UIColor(rgba: drawCol).cgColor)
                }
                let sw = CGFloat(shape.arrowOutlineWidth)
                cg.setLineWidth(sw)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                if shape.dashPattern == .dashed {
                    cg.setLineDash(phase: 0, lengths: [max(sw * 2.6, 5.2), max(sw * 2.2, 5.0)])
                } else if shape.dashPattern == .dotted {
                    cg.setLineDash(phase: 0, lengths: [0.001, max(sw * 2.6, 5.5)])
                }
                cg.strokePath()
            }
        }

        if let label = shape.labelText, !label.isEmpty {
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            // Contrast the label against the (possibly dark-adapted) fill luminance,
            // matching PaperTemplateRenderer, instead of always using the stroke color.
            let labelCol: ColorRGBA = {
                if let rawFill = shape.fillColor {
                    let fill = invertColor
                        ? rawFill.resolvedForPaper(
                            isDarkPaper: preserveLightOnNativeDark,
                            contentMatchesTheme: true,
                            authoredPaperDark: shape.authoredPaperDark
                        )
                        : rawFill
                    return fill.relativeLuminance > 0.52 ? .black : .white
                }
                return invertColor ? .white : .black
            }()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 14.0, weight: .medium),
                .foregroundColor: UIColor(rgba: labelCol),
                .paragraphStyle: para
            ]
            let textRect = r.insetBy(dx: 8, dy: max(4, (r.height - 22) * 0.5))
            (label as NSString).draw(in: textRect, withAttributes: attrs)
        }
        cg.restoreGState()

        // Eraser masks stroke in UNROTATED canvas coordinates so cutouts stay aligned.
        if !shape.erasedPaths.isEmpty {
            cg.setBlendMode(.clear)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for ep in shape.erasedPaths where !ep.points.isEmpty {
                if ep.points.count == 1 || (ep.points.count == 2 && ep.points[0] == ep.points[1]) {
                    let p = ep.points[0]
                    cg.fillEllipse(in: CGRect(x: p.x - ep.radius, y: p.y + yShift - ep.radius,
                                              width: 2 * ep.radius, height: 2 * ep.radius))
                    continue
                }
                cg.setLineWidth(CGFloat(ep.radius * 2.0))
                cg.beginPath()
                cg.move(to: CGPoint(x: ep.points[0].x, y: ep.points[0].y + yShift))
                for pt in ep.points.dropFirst() {
                    cg.addLine(to: CGPoint(x: pt.x, y: pt.y + yShift))
                }
                cg.strokePath()
            }
        }
        if needsTransparency {
            cg.endTransparencyLayer()
        }

        cg.restoreGState()
    }

    private static func renderHighlightersGroupedByOpacity(
        _ highlighters: [InkStroke],
        yShift: Double,
        in cg: CGContext
    ) {
        guard !highlighters.isEmpty else { return }
        var groups: [Int: [InkStroke]] = [:]
        for stroke in highlighters {
            let bucket = max(2, min(50, Int((max(0.05, min(1.0, stroke.color.a)) * 50.0).rounded())))
            groups[bucket, default: []].append(stroke)
        }
        for bucket in groups.keys.sorted() {
            guard let strokes = groups[bucket], !strokes.isEmpty else { continue }
            let alpha = CGFloat(Double(bucket) / 50.0)
            cg.saveGState()
            cg.setAlpha(alpha)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            for stroke in strokes {
                drawStroke(stroke, yShift: yShift, invertColor: false, preserveLightOnNativeDark: false, overrideAlpha: 1.0, in: cg)
            }
            cg.endTransparencyLayer()
            cg.restoreGState()
        }
    }

    private static func drawStroke(
        _ stroke: InkStroke,
        yShift: Double,
        invertColor: Bool,
        preserveLightOnNativeDark: Bool = false,
        overrideAlpha: Double? = nil,
        in cg: CGContext
    ) {
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        var color = invertColor
            ? stroke.displayColor(isDarkPaper: preserveLightOnNativeDark, contentMatchesTheme: true)
            : stroke.color
        if let overrideAlpha { color = color.withAlpha(overrideAlpha) }
        let baseWidth = CGFloat(max(0.5, stroke.baseWidth))

        // Stroke styling: dashed / dotted patterns and the pencil texture tile.
        switch stroke.dashPattern {
        case .solid:
            break
        case .dashed:
            cg.setLineDash(phase: 0, lengths: [max(baseWidth * 2.6, 5.2), max(baseWidth * 2.2, 5.0)])
        case .dotted:
            cg.setLineDash(phase: 0, lengths: [0.001, max(baseWidth * 2.6, 5.5)])
        }
        if stroke.tool == .pencil {
            let tile = PaperCanvasUnderlayView.makePencilTileImage(baseColor: color)
            cg.setStrokeColor(UIColor(patternImage: tile).cgColor)
        } else {
            cg.setStrokeColor(UIColor(rgba: color).cgColor)
        }

        // Keep translucent marker joins continuous. Use the actual sampled
        // widths for variable-width pen strokes.
        let widths = stroke.segments.flatMap { [$0.width0, $0.width1] }
        let uniformWidths: Bool = {
            guard let lo = widths.min(), let hi = widths.max() else { return true }
            return (hi - lo) <= 0.15
        }()
        let useSinglePath = stroke.tool == .highlighter || uniformWidths

        func appendSegments(to path: CGMutablePath) -> Bool {
            var started = false
            for seg in stroke.segments {
                if !started || (stroke.fillColor != nil && path.currentPoint != CGPoint(x: seg.p0.x, y: seg.p0.y + yShift)) {
                    path.move(to: CGPoint(x: seg.p0.x, y: seg.p0.y + yShift))
                    started = true
                }
                path.addCurve(
                    to: CGPoint(x: seg.p1.x, y: seg.p1.y + yShift),
                    control1: CGPoint(x: seg.cp1.x, y: seg.cp1.y + yShift),
                    control2: CGPoint(x: seg.cp2.x, y: seg.cp2.y + yShift)
                )
            }
            return started
        }

        if useSinglePath {
            let path = CGMutablePath()
            if appendSegments(to: path) {
                let uniformWidth = widths.isEmpty ? baseWidth : CGFloat(widths.reduce(0, +) / Double(widths.count))
                cg.setLineWidth(max(0.5, uniformWidth))
                cg.addPath(path)
                cg.strokePath()
            }
        } else {
            for seg in stroke.segments {
                cg.beginPath()
                cg.move(to: CGPoint(x: seg.p0.x, y: seg.p0.y + yShift))
                cg.addCurve(
                    to: CGPoint(x: seg.p1.x, y: seg.p1.y + yShift),
                    control1: CGPoint(x: seg.cp1.x, y: seg.cp1.y + yShift),
                    control2: CGPoint(x: seg.cp2.x, y: seg.cp2.y + yShift)
                )
                cg.setLineWidth(CGFloat((seg.width0 + seg.width1) * 0.5))
                cg.strokePath()
            }
        }

        // Optional fill (e.g. closed highlighter strokes) honoring `stroke.fillColor`.
        if let fill = stroke.fillColor, fill.a > 0.01 {
            let resolvedFill = (invertColor && stroke.tool != .highlighter)
                ? fill.resolvedForPaper(
                    isDarkPaper: preserveLightOnNativeDark,
                    contentMatchesTheme: true,
                    authoredPaperDark: stroke.authoredPaperDark
                )
                : fill
            let fillPath = CGMutablePath()
            if appendSegments(to: fillPath) {
                fillPath.closeSubpath()
                cg.addPath(fillPath)
                cg.setFillColor(UIColor(rgba: resolvedFill).cgColor)
                cg.fillPath(using: .evenOdd)
            }
        }
    }

    // MARK: - LiquidText-Style Region Excerpt Extraction (PDF + Ink Snapshot & OCR)

    public struct RegionExcerptResult: Sendable {
        public let imageData: Data?
        public let extractedText: String
        public let normalizedRect: RectD
        public let sourceCanvasRect: RectD
        public let pageIndex: Int
        public let pageID: UUID?
    }

    /// Normalizes PDF / OCR text by joining broken mid-sentence wraps, removing
    /// EOL hyphens, preserving paragraphs and list items, and collapsing spaces.
    public static func cleanExtractedExcerptText(_ raw: String) -> String {
        let unified = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = unified.components(separatedBy: "\n")

        func isListOrBulletLine(_ s: String) -> Bool {
            let t = s.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return false }
            if t.hasPrefix("•") || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("— ") || t.hasPrefix("☐ ") || t.hasPrefix("☑ ") || t.hasPrefix("○ ") {
                return true
            }
            if let dot = t.firstIndex(of: "."), dot > t.startIndex {
                let prefix = String(t[..<dot])
                if prefix.count <= 3, prefix.allSatisfy(\.isNumber),
                   t.index(after: dot) < t.endIndex, t[t.index(after: dot)] == " " {
                    return true
                }
            }
            return false
        }

        func endsWithSentencePunctuation(_ s: String) -> Bool {
            guard let last = s.trimmingCharacters(in: .whitespaces).last else { return false }
            return ".!?:;\"')".contains(last)
        }

        func collapseSpaces(_ s: String) -> String {
            var out = ""
            var lastWasSpace = false
            for ch in s {
                if ch == " " || ch == "\t" {
                    if !lastWasSpace {
                        out.append(" ")
                        lastWasSpace = true
                    }
                } else {
                    out.append(ch)
                    lastWasSpace = false
                }
            }
            return out.trimmingCharacters(in: .whitespaces)
        }

        var paragraphs: [String] = []
        var currentLines: [String] = []

        func flushParagraph() {
            guard !currentLines.isEmpty else { return }
            var merged = ""
            for line in currentLines {
                let cleaned = collapseSpaces(line)
                guard !cleaned.isEmpty else { continue }
                if merged.isEmpty {
                    merged = cleaned
                } else if isListOrBulletLine(cleaned) || endsWithSentencePunctuation(merged) {
                    merged += "\n" + cleaned
                } else if merged.hasSuffix("-"),
                          let beforeHyphen = merged.dropLast().last,
                          beforeHyphen.isLetter,
                          let firstNext = cleaned.first,
                          firstNext.isLetter || firstNext.isNumber {
                    merged.removeLast()
                    merged += cleaned
                } else {
                    merged += " " + cleaned
                }
            }
            if !merged.isEmpty {
                paragraphs.append(merged)
            }
            currentLines.removeAll()
        }

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
            } else {
                currentLines.append(trimmed)
            }
        }
        flushParagraph()

        return paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func pageCanvasRect(in document: VeritasDocument, pageIndex: Int) -> RectD {
        guard document.pages.indices.contains(pageIndex) else {
            return RectD(x: 0, y: 0, width: 612, height: 792)
        }
        let page = document.pages[pageIndex]
        if document.layoutMode == .whiteboard {
            return RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
        }
        var cumY = 0.0
        for i in 0..<pageIndex {
            cumY += document.pages[i].height + VeritasPageLayout.gap
        }
        return RectD(x: 0, y: cumY, width: page.width, height: page.height)
    }

    /// Whole-page display rotation (`VeritasPage.rotationDegrees`) normalized to `0..<360`.
    /// Fast-pathed to `0` so the default path performs no extra transforms.
    private static func extraPageRotation(_ page: VeritasPage?) -> Int {
        guard let page else { return 0 }
        return ((page.rotationDegrees % 360) + 360) % 360
    }

    /// Rotates a normalized (`0...1`, y-down) point about the unit center by `degrees`.
    private static func rotateNormalized(_ p: CGPoint, degrees: Int) -> CGPoint {
        let d = ((degrees % 360) + 360) % 360
        guard d != 0 else { return p }
        let rad = Double(d) * .pi / 180.0
        let c = CGFloat(cos(rad))
        let s = CGFloat(sin(rad))
        let dx = p.x - 0.5
        let dy = p.y - 0.5
        return CGPoint(x: 0.5 + dx * c - dy * s, y: 0.5 + dx * s + dy * c)
    }

    /// Maps a normalized rect through a whole-page rotation, returning its axis-aligned
    /// bounding box in normalized canvas space.
    private static func normalizedRect(_ r: RectD, rotatedByNormalizedDegrees d: Int) -> RectD {
        guard ((d % 360) + 360) % 360 != 0 else { return r }
        let corners = [
            CGPoint(x: r.x, y: r.y),
            CGPoint(x: r.x + r.width, y: r.y),
            CGPoint(x: r.x, y: r.y + r.height),
            CGPoint(x: r.x + r.width, y: r.y + r.height)
        ].map { rotateNormalized($0, degrees: d) }
        let minX = corners.map { Double($0.x) }.min() ?? r.x
        let minY = corners.map { Double($0.y) }.min() ?? r.y
        let maxX = corners.map { Double($0.x) }.max() ?? (r.x + r.width)
        let maxY = corners.map { Double($0.y) }.max() ?? (r.y + r.height)
        return RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Bounding box covering every piece of Infinite Whiteboard content (strokes, shapes,
    /// tapes, text boxes, images, stickers, media embeds, tables, mind maps, and placed
    /// whiteboard PDFs) padded by `48 pt`, falling back to `pages.first` size when empty.
    private static func whiteboardContentBounds(in document: VeritasDocument) -> RectD {
        var box: RectD?
        func include(_ r: RectD) {
            guard r.width.isFinite, r.height.isFinite else { return }
            guard r.width > 0 || r.height > 0 else { return }
            box = box.map { $0.union(r) } ?? r
        }
        for s in document.strokes { include(s.bounds) }
        for sh in document.shapes { include(sh.rect) }
        for t in document.tapes {
            let pts = t.pathPoints
            guard let first = pts.first else { continue }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in pts.dropFirst() {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = max(8.0, t.thickness * 0.5)
            include(RectD(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2))
        }
        for b in document.textBoxes { include(b.rect) }
        for im in document.images { include(im.rect) }
        for st in document.stickers { include(st.rect) }
        for m in document.mediaEmbeds { include(m.rect) }
        for tb in document.tables { include(tb.rect) }
        for mm in document.mindMaps {
            for node in mm.nodes {
                include(RectD(x: node.position.x - 70, y: node.position.y - 26, width: 140, height: 52))
            }
        }
        for pg in document.pages.dropFirst() where pg.pdfAssetFilename != nil {
            include(RectD(x: pg.originX ?? 0.0, y: pg.originY ?? 0.0, width: pg.width, height: pg.height))
        }
        guard var bounds = box else {
            let first = document.pages.first
            return RectD(x: 0, y: 0, width: first?.width ?? 612.0, height: first?.height ?? 792.0)
        }
        let pad = 48.0
        bounds.x -= pad
        bounds.y -= pad
        bounds.width += pad * 2
        bounds.height += pad * 2
        return bounds
    }

    // Use the same crop and orientation for excerpt detection and capture.
    private static func drawExcerptPDF(_ pdf: PDFPage, pageRect r: RectD, extra: Int, in cg: CGContext) {
        let crop = pdf.bounds(for: .cropBox)
        let swap = pdf.rotation % 180 != 0
        let w = max(1, swap ? crop.height : crop.width)
        let h = max(1, swap ? crop.width : crop.height)
        cg.saveGState()
        cg.clip(to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
        cg.translateBy(x: r.midX, y: r.midY)
        cg.scaleBy(x: r.width, y: r.height)
        cg.rotate(by: CGFloat(extra) * .pi / 180)
        cg.translateBy(x: -0.5, y: 0.5)
        cg.scaleBy(x: 1/w, y: -1/h)
        pdf.draw(with: .cropBox, to: cg)
        cg.restoreGState()
    }

    /// Probe only the source page, never note ink, selection chrome or templates.
    /// Compare pixels inside the crop so uniform margins don't create selections.
    static func hasPDFContent(document: VeritasDocument, pageIndex: Int, assetDirectory: URL, clip: CGPath) -> Bool {
        guard document.pages.indices.contains(pageIndex) else { return false }
        let page = document.pages[pageIndex]
        guard let name = page.pdfAssetFilename, let index = page.pdfPageIndex else { return false }
        let box = clip.boundingBoxOfPath
        guard !box.isEmpty else { return false }
        let scale = min(3, 512 / max(box.width, box.height))
        let w = max(1, Int(ceil(box.width * scale))), h = max(1, Int(ceil(box.height * scale)))
        let url = resolveAssetURL(filename: name, assetDirectory: assetDirectory)
        return VeritasThumbnailPipeline.shared.withPDFDocument(at: url) { source -> Bool in
            guard let pdf = source?.page(at: index),
                  let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4*w,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                  let pixels = cg.data?.assumingMemoryBound(to: UInt8.self) else { return false }
            cg.translateBy(x: 0, y: CGFloat(h))
            cg.scaleBy(x: scale, y: -scale)
            cg.translateBy(x: -box.minX, y: -box.minY)
            cg.setShouldAntialias(false)
            cg.addPath(clip)
            cg.clip(using: .evenOdd)
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(box)
            cg.setShouldAntialias(true)
            drawExcerptPDF(pdf, pageRect: pageCanvasRect(in: document, pageIndex: pageIndex),
                           extra: extraPageRotation(page), in: cg)
            var first: Int?
            for k in stride(from: 0, to: w*h*4, by: 4) where pixels[k+3] == 255 {
                guard let base = first else { first = k; continue }
                for c in 0..<3 where abs(Int(pixels[k+c]) - Int(pixels[base+c])) > 2 { return true }
            }
            return false
        }
    }

    public static func extractRegionExcerpt(
        document: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        pageIndex: Int,
        canvasRect rawRect: RectD,
        contentMatchesTheme: Bool = true,
        clipPolygon: [Vec2] = []
    ) -> RegionExcerptResult {
        let contour = clipPolygon.count >= 3 ? CanvasInkGeometry.line(clipPolygon, closed: true).normalized(using: .evenOdd) : nil
        let safeIdx = max(0, min(pageIndex, max(0, document.pages.count - 1)))
        let page = document.pages.indices.contains(safeIdx) ? document.pages[safeIdx] : nil
        let pRect = pageCanvasRect(in: document, pageIndex: safeIdx)

        let minX = max(pRect.minX, rawRect.minX)
        let minY = max(pRect.minY, rawRect.minY)
        let maxX = min(pRect.maxX, rawRect.maxX)
        let maxY = min(pRect.maxY, rawRect.maxY)
        let region: RectD = (maxX - minX >= 12 && maxY - minY >= 12)
            ? RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            : RectD(x: rawRect.x, y: rawRect.y, width: max(24, rawRect.width), height: max(24, rawRect.height))

        let normRect = RectD(
            x: max(0.0, min(1.0, (region.x - pRect.x) / max(1.0, pRect.width))),
            y: max(0.0, min(1.0, (region.y - pRect.y) / max(1.0, pRect.height))),
            width: max(0.02, min(1.0, region.width / max(1.0, pRect.width))),
            height: max(0.02, min(1.0, region.height / max(1.0, pRect.height)))
        )

        let regionRect = RectD(x: region.x, y: region.y, width: region.width, height: region.height)
        var textChunks: [String] = []

        // Also extract text from intersecting TextBoxes & Tables sorted top-to-bottom
        let intersectingBoxes = document.textBoxes
            .filter { contour == nil && $0.rect.intersects(regionRect) }
            .sorted { abs($0.rect.y - $1.rect.y) > 8 ? ($0.rect.y < $1.rect.y) : ($0.rect.x < $1.rect.x) }
        for box in intersectingBoxes {
            let cleanedBox = cleanExtractedExcerptText(box.text)
            if !cleanedBox.isEmpty { textChunks.append(cleanedBox) }
        }
        let intersectingTables = document.tables
            .filter { contour == nil && $0.rect.intersects(regionRect) }
            .sorted { $0.rect.y < $1.rect.y }
        for table in intersectingTables {
            let calculation = TableCalculation(table)
            var rowsText: [String] = []
            for r in 0..<max(1, table.rows) {
                let rowCells = (0..<max(1, table.columns))
                    .map { calculation.display(at: TableAddress(r, $0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !rowCells.isEmpty { rowsText.append(rowCells.joined(separator: " | ")) }
            }
            if !rowsText.isEmpty { textChunks.append(rowsText.joined(separator: "\n")) }
        }

        // Render complete 9-layer composite snapshot of the selected canvas/PDF region (2x scale, capped cleanly)
        let maxDim: Double = 960.0
        let scaleFactor = min(2.0, maxDim / max(max(region.width, region.height), 1.0))
        let outSize = CGSize(
            width: max(48, region.width * scaleFactor),
            height: max(36, region.height * scaleFactor)
        )
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = contour == nil
        let renderer = UIGraphicsImageRenderer(size: outSize, format: fmt)

        /// Builds the composite snapshot. The PDF layer is drawn under the per-file PDF
        /// lock so background threads never touch a shared `PDFPage`.
        func makeSnapshot(pdfPageRef: PDFPage?) -> UIImage {
            renderer.image { ctx in
            let cg = ctx.cgContext
            let isDarkPaper = document.paperColor.isDarkPaper
            if let contour {
                var transform = CGAffineTransform(a: scaleFactor, b: 0, c: 0, d: scaleFactor,
                    tx: -region.x * scaleFactor, ty: -region.y * scaleFactor)
                if let crop = contour.copy(using: &transform) {
                    cg.addPath(crop)
                    cg.clip(using: .evenOdd)
                }
            }
            if pdfPageRef != nil {
                UIColor.white.setFill()
            } else {
                UIColor(rgba: document.paperColor.lightColor).setFill()
            }
            cg.fill(CGRect(origin: .zero, size: outSize))

            cg.saveGState()
            cg.scaleBy(x: CGFloat(scaleFactor), y: CGFloat(scaleFactor))
            cg.translateBy(x: -CGFloat(region.x), y: -CGFloat(region.y))

            // 1. PDF page OR native template pattern
            if let pdfPageRef {
                drawExcerptPDF(pdfPageRef, pageRect: pRect, extra: extraPageRotation(page), in: cg)
            } else {
                drawTemplatePattern(
                    in: cg,
                    rect: CGRect(x: pRect.x, y: pRect.y, width: pRect.width, height: pRect.height),
                    pattern: document.paperPattern,
                    isDark: isDarkPaper,
                    narrowMargins: document.narrowMargins
                )
            }

            let invertInk = (pdfPageRef == nil) && isDarkPaper && contentMatchesTheme
            // Black/White resolves against its authored polarity on native pages regardless of the
            // current paper, so a note exported on the other polarity still reads correctly.
            let resolvesTheme = (pdfPageRef == nil) && contentMatchesTheme

            // 2. Images (with rotation)
            for imgObj in document.images where imgObj.rect.intersects(regionRect) {
                let imgURL = resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                if let uiImg = cachedDownsampledImage(at: imgURL, maxPixelEdge: 2048.0), let cgImg = uiImg.cgImage {
                    let target = CGRect(x: imgObj.rect.x, y: imgObj.rect.y, width: imgObj.rect.width, height: imgObj.rect.height)
                    cg.saveGState()
                    if abs(imgObj.rotation) > 1e-4 {
                        cg.translateBy(x: target.midX, y: target.midY)
                        cg.rotate(by: CGFloat(imgObj.rotation))
                        cg.translateBy(x: -target.midX, y: -target.midY)
                    }
                    cg.translateBy(x: 0, y: target.maxY + target.minY)
                    cg.scaleBy(x: 1, y: -1)
                    cg.draw(cgImg, in: target)
                    cg.restoreGState()
                }
            }

            // 3. Stickers (built-in & custom, with rotation)
            for st in document.stickers where st.rect.intersects(regionRect) {
                let target = CGRect(x: st.rect.x, y: st.rect.y, width: st.rect.width, height: st.rect.height)
                cg.saveGState()
                if abs(st.rotation) > 1e-4 {
                    cg.translateBy(x: target.midX, y: target.midY)
                    cg.rotate(by: CGFloat(st.rotation))
                    cg.translateBy(x: -target.midX, y: -target.midY)
                }
                if let customName = st.customAssetFilename {
                    let assetCand = resolveAssetURL(filename: customName, assetDirectory: assetDirectory)
                    let stickerCand = stickersDirectory?.appendingPathComponent(customName)
                    let loadedImg = cachedDownsampledImage(at: assetCand, maxPixelEdge: 1800.0)
                        ?? stickerCand.flatMap { cachedDownsampledImage(at: $0, maxPixelEdge: 1800.0) }
                    if let uiImg = loadedImg, let cgImg = uiImg.cgImage {
                        cg.translateBy(x: 0, y: target.maxY + target.minY)
                        cg.scaleBy(x: 1, y: -1)
                        cg.draw(cgImg, in: target)
                    }
                } else if let builtIn = VeritasBuiltInSticker(rawValue: st.stickerKind) {
                    builtIn.draw(in: cg, rect: target)
                }
                cg.restoreGState()
            }

            let regionStrokes = document.strokes.filter { $0.bounds.intersects(regionRect) }

            // 4. Highlighters grouped by actual opacity (no double-darkening overlap)
            renderHighlightersGroupedByOpacity(
                regionStrokes.filter { $0.tool == .highlighter },
                yShift: 0,
                in: cg
            )

            // 5. Shapes
            for shape in document.shapes where shape.rect.intersects(regionRect) {
                drawShape(shape, yShift: 0, invertColor: resolvesTheme, preserveLightOnNativeDark: isDarkPaper, in: cg)
            }

            // 6. Foreground ink strokes
            for stroke in regionStrokes where stroke.tool != .highlighter {
                drawStroke(stroke, yShift: 0, invertColor: resolvesTheme, preserveLightOnNativeDark: isDarkPaper, in: cg)
            }

            // 7. Tapes
            for tape in document.tapes {
                let pts = tape.pathPoints
                guard pts.count >= 2 else { continue }
                let xs = pts.map(\.x), ys = pts.map(\.y)
                let tRect = RectD(
                    x: (xs.min() ?? 0) - tape.thickness,
                    y: (ys.min() ?? 0) - tape.thickness,
                    width: ((xs.max() ?? 0) - (xs.min() ?? 0)) + tape.thickness * 2,
                    height: ((ys.max() ?? 0) - (ys.min() ?? 0)) + tape.thickness * 2
                )
                guard tRect.intersects(regionRect) else { continue }
                cg.saveGState()
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.setLineWidth(CGFloat(tape.thickness))
                if tape.isRevealed || tape.pattern == .solid {
                    let alpha = tape.isRevealed ? 0.20 : max(0.88, tape.color.a)
                    let tapeColor = invertInk ? tape.color.adaptedForDarkPaper(preserveLightColors: isDarkPaper).withAlpha(alpha) : tape.color.withAlpha(alpha)
                    cg.setStrokeColor(UIColor(rgba: tapeColor).cgColor)
                } else {
                    let tile = PaperCanvasUnderlayView.makeTapeTileImage(pattern: tape.pattern, baseColor: tape.color)
                    cg.setStrokeColor(UIColor(patternImage: tile).cgColor)
                }
                cg.move(to: CGPoint(x: pts[0].x, y: pts[0].y))
                for pt in pts.dropFirst() {
                    cg.addLine(to: CGPoint(x: pt.x, y: pt.y))
                }
                cg.strokePath()
                cg.restoreGState()
            }

            // 8. Styled Text Boxes
            for box in intersectingBoxes {
                let baseFont = UIFont(name: box.fontFamily, size: CGFloat(box.fontSize))
                    ?? UIFont.systemFont(ofSize: CGFloat(box.fontSize))
                var traits: UIFontDescriptor.SymbolicTraits = []
                if box.isBold { traits.insert(.traitBold) }
                if box.isItalic { traits.insert(.traitItalic) }
                let finalFont = baseFont.fontDescriptor.withSymbolicTraits(traits).map {
                    UIFont(descriptor: $0, size: CGFloat(box.fontSize))
                } ?? baseFont
                let para = NSMutableParagraphStyle()
                switch box.textAlignmentRaw {
                case 1: para.alignment = .center
                case 2: para.alignment = .right
                default: para.alignment = box.isRTL ? .right : .left
                }
                let txtCol = resolvesTheme
                    ? box.displayColor(isDarkPaper: isDarkPaper, contentMatchesTheme: true)
                    : box.color
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: finalFont,
                    .foregroundColor: UIColor(rgba: txtCol),
                    .paragraphStyle: para
                ]
                if box.isUnderline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                (box.text as NSString).draw(
                    in: CGRect(x: box.rect.x, y: box.rect.y, width: box.rect.width, height: box.rect.height),
                    withAttributes: attrs
                )
            }

            // 9. Tables & Mind Maps
            drawTables(intersectingTables, yShift: 0, invertColor: invertInk, in: cg)
            let regionMaps = document.mindMaps.filter { map in
                map.nodes.contains { node in
                    RectD(x: node.position.x - 62, y: node.position.y - 22, width: 124, height: 44).intersects(regionRect)
                }
            }
            drawMindMaps(regionMaps, yShift: 0, invertColor: invertInk, in: cg)

            cg.restoreGState()
            }
        }

        // PDF text extraction + snapshot composite both run under the per-file PDF lock.
        let snapshot: UIImage
        if let page,
           let pdfName = page.pdfAssetFilename,
           let pdfPageIdx = page.pdfPageIndex {
            let pdfURL = resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)
            snapshot = VeritasThumbnailPipeline.shared.withPDFDocument(at: pdfURL) { pdfDoc -> UIImage in
                let pdfPage = pdfDoc?.page(at: pdfPageIdx)
                if let pdfPage {
                    let crop = pdfPage.bounds(for: .cropBox)
                    let isRotated = (pdfPage.rotation % 180 != 0)
                    // uprightW/H stay aligned with `pdfPage.transform(for: .cropBox)`; the
                    // extra `rotationDegrees` is applied purely on normalized coordinates.
                    let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
                    let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
                    let extra = extraPageRotation(page)
                    let pdfNorm = extra != 0 ? normalizedRect(normRect, rotatedByNormalizedDegrees: -extra) : normRect
                    let uprightRect = CGRect(
                        x: pdfNorm.x * uprightW,
                        y: (1.0 - (pdfNorm.y + pdfNorm.height)) * uprightH,
                        width: pdfNorm.width * uprightW,
                        height: pdfNorm.height * uprightH
                    )
                    let pdfCropRect = uprightRect.applying(pdfPage.transform(for: .cropBox).inverted())
                    if let contour, let selection = pdfPage.selection(for: pdfCropRect) {
                        let pageText = (pdfPage.string ?? "") as NSString
                        let text = NSMutableString(capacity: 256)
                        for i in 0..<selection.numberOfTextRanges(on: pdfPage) {
                            let range = selection.range(at: i, on: pdfPage)
                            guard range.location != NSNotFound else { continue }
                            for j in range.location..<NSMaxRange(range) where j < pdfPage.numberOfCharacters && j < pageText.length {
                                let box = pdfPage.characterBounds(at: j).applying(pdfPage.transform(for: .cropBox))
                                let norm = rotateNormalized(CGPoint(x: box.midX/uprightW, y: 1-box.midY/uprightH), degrees: extra)
                                let pt = CGPoint(x: pRect.x + norm.x*pRect.width, y: pRect.y + norm.y*pRect.height)
                                if contour.contains(pt, using: .evenOdd, transform: .identity) {
                                    text.append(pageText.substring(with: NSRange(location: j, length: 1)))
                                } else if !text.hasSuffix(" ") { text.append(" ") }
                            }
                            text.append("\n")
                        }
                        let cleaned = cleanExtractedExcerptText(text as String)
                        if !cleaned.isEmpty { textChunks.append(cleaned) }
                    } else if let selectionText = pdfPage.selection(for: pdfCropRect)?.string {
                        let cleanedPDF = cleanExtractedExcerptText(selectionText)
                        if !cleanedPDF.isEmpty {
                            textChunks.append(cleanedPDF)
                        }
                    }
                }
                return makeSnapshot(pdfPageRef: pdfPage)
            }
        } else {
            snapshot = makeSnapshot(pdfPageRef: nil)
        }

        var combinedText = textChunks.joined(separator: "\n\n")

        if combinedText.isEmpty, let cgImg = snapshot.cgImage {
            var observations: [VNRecognizedTextObservation] = []
            let req = VNRecognizeTextRequest { request, _ in
                if let obs = request.results as? [VNRecognizedTextObservation] {
                    observations = obs
                }
            }
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
            try? handler.perform([req])
            let sortedObs = observations.sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
            let rawOCR = sortedObs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            combinedText = cleanExtractedExcerptText(rawOCR)
        }

        return RegionExcerptResult(
            imageData: contour == nil ? (snapshot.jpegData(compressionQuality: 0.92) ?? snapshot.pngData()) : snapshot.pngData(),
            extractedText: combinedText,
            normalizedRect: normRect,
            sourceCanvasRect: region,
            pageIndex: safeIdx,
            pageID: page?.id
        )
    }

    public struct PDFWordSelectionMatch: Equatable {
        public let pageIndex: Int
        public let pageID: UUID
        public let canvasRect: RectD
        public let normRect: RectD
        public let text: String
        public let lineText: String?
        public let lineCanvasRect: RectD?
        public let lineNormRect: RectD?
        public let lineRects: [RectD]
        public let startAnchorCanvas: Vec2
        public let endAnchorCanvas: Vec2
    }

    public static func selectPDFWord(
        in document: VeritasDocument,
        assetDirectory: URL,
        at canvasPt: Vec2
    ) -> PDFWordSelectionMatch? {
        for idx in document.pages.indices.reversed() {
            let page = document.pages[idx]
            guard let pdfName = page.pdfAssetFilename,
                  let pdfPageIdx = page.pdfPageIndex else { continue }
            let pRect = pageCanvasRect(in: document, pageIndex: idx)
            guard pRect.width > 1, pRect.height > 1, pRect.contains(canvasPt) else { continue }

            let pdfURL = resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)
            let match: PDFWordSelectionMatch? = VeritasThumbnailPipeline.shared.withPDFDocument(at: pdfURL) { pdfDoc in
                guard let pdfPage = pdfDoc?.page(at: pdfPageIdx) else { return nil }

                let crop = pdfPage.bounds(for: .cropBox)
                let isRotated = (pdfPage.rotation % 180 != 0)
                let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
                let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
                let cropTransform = pdfPage.transform(for: .cropBox)
                let extra = extraPageRotation(page)

                // Canvas-normalized point, inverse-rotated by the whole-page display rotation.
                var nx = max(0.0, min(1.0, (canvasPt.x - pRect.x) / pRect.width))
                var ny = max(0.0, min(1.0, (canvasPt.y - pRect.y) / pRect.height))
                if extra != 0 {
                    let rotated = rotateNormalized(CGPoint(x: nx, y: ny), degrees: -extra)
                    nx = rotated.x
                    ny = rotated.y
                }
                let uprightPt = CGPoint(x: nx * uprightW, y: (1.0 - ny) * uprightH)
                let pdfPt = uprightPt.applying(cropTransform.inverted())

                var chosenSel: PDFSelection? = nil
                var chosenText = ""
                let probeOffsets: [CGPoint] = [
                    .zero,
                    CGPoint(x: -5, y: 0), CGPoint(x: 5, y: 0),
                    CGPoint(x: 0, y: -5), CGPoint(x: 0, y: 5)
                ]
                for off in probeOffsets {
                    let probe = CGPoint(x: pdfPt.x + off.x, y: pdfPt.y + off.y)
                    if let sel = pdfPage.selectionForWord(at: probe),
                       let raw = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !raw.isEmpty {
                        chosenSel = sel
                        chosenText = raw
                        break
                    }
                }
                if chosenSel == nil,
                   let boxSel = pdfPage.selection(for: CGRect(x: pdfPt.x - 8, y: pdfPt.y - 6, width: 16, height: 12)),
                   let raw = boxSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !raw.isEmpty {
                    chosenSel = boxSel
                    chosenText = raw
                }
                guard let wordSel = chosenSel else { return nil }

                func rectsForSelection(_ sel: PDFSelection) -> (canvas: RectD, norm: RectD)? {
                    let b = sel.bounds(for: pdfPage)
                    guard !b.isNull, !b.isEmpty, b.width > 0.2, b.height > 0.2 else { return nil }
                    let up = b.applying(cropTransform)
                    let rx = max(0.0, min(1.0, Double(up.minX) / uprightW))
                    let ry = max(0.0, min(1.0, 1.0 - Double(up.maxY) / uprightH))
                    let rw = max(0.008, min(1.0 - rx, Double(up.width) / uprightW))
                    let rh = max(0.008, min(1.0 - ry, Double(up.height) / uprightH))
                    let pdfNorm = RectD(x: rx, y: ry, width: rw, height: rh)
                    // Rotate the PDF-normalized rect back into canvas-normalized space.
                    let nRect = extra != 0 ? normalizedRect(pdfNorm, rotatedByNormalizedDegrees: extra) : pdfNorm
                    let cRect = RectD(
                        x: pRect.x + nRect.x * pRect.width,
                        y: pRect.y + nRect.y * pRect.height,
                        width: nRect.width * pRect.width,
                        height: nRect.height * pRect.height
                    )
                    return (cRect, nRect)
                }

                guard let wordRects = rectsForSelection(wordSel) else { return nil }
                var lineText: String? = nil
                var lineCanvasRect: RectD? = nil
                var lineNormRect: RectD? = nil
                if let lineSel = pdfPage.selectionForLine(at: pdfPt),
                   let rawLine = lineSel.string {
                    let cleanedLine = cleanExtractedExcerptText(rawLine)
                    if !cleanedLine.isEmpty, let lr = rectsForSelection(lineSel) {
                        lineText = cleanedLine
                        lineCanvasRect = lr.canvas
                        lineNormRect = lr.norm
                    }
                }

                let perLineRects = wordSel.selectionsByLine().compactMap { rectsForSelection($0)?.canvas }
                let resolvedLines = perLineRects.isEmpty ? [wordRects.canvas] : perLineRects
                let firstR = resolvedLines.first ?? wordRects.canvas
                let lastR = resolvedLines.last ?? wordRects.canvas
                let startAnchor = Vec2(firstR.x + min(3.0, firstR.width * 0.2), firstR.midY)
                let endAnchor = Vec2(lastR.maxX - min(3.0, lastR.width * 0.2), lastR.midY)

                return PDFWordSelectionMatch(
                    pageIndex: idx,
                    pageID: page.id,
                    canvasRect: wordRects.canvas,
                    normRect: wordRects.norm,
                    text: cleanExtractedExcerptText(chosenText),
                    lineText: lineText,
                    lineCanvasRect: lineCanvasRect,
                    lineNormRect: lineNormRect,
                    lineRects: resolvedLines,
                    startAnchorCanvas: startAnchor,
                    endAnchorCanvas: endAnchor
                )
            }
            if let match { return match }
        }
        return nil
    }

    private static func pageIndex(in document: VeritasDocument, atY y: Double) -> Int {
        guard !document.pages.isEmpty else { return 0 }
        var cumY = 0.0
        for (i, p) in document.pages.enumerated() {
            let seamBottom = cumY + p.height + VeritasPageLayout.gap * 0.5
            if y < seamBottom || i == document.pages.count - 1 {
                return i
            }
            cumY += p.height + VeritasPageLayout.gap
        }
        return max(0, document.pages.count - 1)
    }

    public static func selectPDFRange(
        in document: VeritasDocument,
        assetDirectory: URL,
        pageIndex idx: Int,
        startCanvasPt: Vec2,
        endCanvasPt: Vec2
    ) -> PDFWordSelectionMatch? {
        guard document.pages.indices.contains(idx) else { return nil }

        // Infinite canvas stays single-page per placed PDF page.
        if document.layoutMode == .whiteboard {
            return selectSinglePagePDFRange(
                in: document,
                assetDirectory: assetDirectory,
                pageIndex: idx,
                startCanvasPt: startCanvasPt,
                endCanvasPt: endCanvasPt
            )
        }

        let startPageIdx = pageIndex(in: document, atY: startCanvasPt.y)
        let endPageIdx = pageIndex(in: document, atY: endCanvasPt.y)
        if startPageIdx == endPageIdx {
            return selectSinglePagePDFRange(
                in: document,
                assetDirectory: assetDirectory,
                pageIndex: startPageIdx,
                startCanvasPt: startCanvasPt,
                endCanvasPt: endCanvasPt
            )
        }

        let loIdx = min(startPageIdx, endPageIdx)
        let hiIdx = max(startPageIdx, endPageIdx)
        let upperPt = (startPageIdx <= endPageIdx) ? startCanvasPt : endCanvasPt
        let lowerPt = (startPageIdx <= endPageIdx) ? endCanvasPt : startCanvasPt

        var texts: [String] = []
        var allLines: [RectD] = []
        var unionCanvas: RectD? = nil
        var primaryPageIndex = startPageIdx
        var primaryPageID = document.pages[startPageIdx].id
        var primaryNormRect: RectD = .zero
        var assignedPrimary = false

        for pIdx in loIdx...hiIdx {
            let pRect = pageCanvasRect(in: document, pageIndex: pIdx)
            let segStart = (pIdx == loIdx) ? upperPt : Vec2(pRect.x + 1.0, pRect.y + 1.0)
            let segEnd = (pIdx == hiIdx) ? lowerPt : Vec2(pRect.maxX - 1.0, pRect.maxY - 1.0)
            guard let part = selectSinglePagePDFRange(
                in: document,
                assetDirectory: assetDirectory,
                pageIndex: pIdx,
                startCanvasPt: segStart,
                endCanvasPt: segEnd,
                allowWholePageFallback: pIdx > loIdx && pIdx < hiIdx
            ) else { continue }
            if !assignedPrimary {
                primaryPageIndex = part.pageIndex
                primaryPageID = part.pageID
                primaryNormRect = part.normRect
                assignedPrimary = true
            }
            texts.append(part.text)
            allLines.append(contentsOf: part.lineRects)
            unionCanvas = unionCanvas.map { $0.union(part.canvasRect) } ?? part.canvasRect
        }

        let combinedText = texts.joined(separator: "\n")
        guard !combinedText.isEmpty, let overallCanvas = unionCanvas, !allLines.isEmpty else {
            return nil
        }

        return PDFWordSelectionMatch(
            pageIndex: primaryPageIndex,
            pageID: primaryPageID,
            canvasRect: overallCanvas,
            normRect: primaryNormRect,
            text: combinedText,
            lineText: nil,
            lineCanvasRect: nil,
            lineNormRect: nil,
            lineRects: allLines,
            startAnchorCanvas: startCanvasPt,
            endAnchorCanvas: endCanvasPt
        )
    }

    private static func selectSinglePagePDFRange(
        in document: VeritasDocument,
        assetDirectory: URL,
        pageIndex idx: Int,
        startCanvasPt: Vec2,
        endCanvasPt: Vec2,
        allowWholePageFallback: Bool = false
    ) -> PDFWordSelectionMatch? {
        guard document.pages.indices.contains(idx) else { return nil }
        let page = document.pages[idx]
        guard let pdfName = page.pdfAssetFilename,
              let pdfPageIdx = page.pdfPageIndex else { return nil }
        let pRect = pageCanvasRect(in: document, pageIndex: idx)
        guard pRect.width > 1, pRect.height > 1 else { return nil }

        let pdfURL = resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)
        return VeritasThumbnailPipeline.shared.withPDFDocument(at: pdfURL) { pdfDoc in
            guard let pdfPage = pdfDoc?.page(at: pdfPageIdx) else { return nil }

            let crop = pdfPage.bounds(for: .cropBox)
            let isRotated = (pdfPage.rotation % 180 != 0)
            let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
            let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
            let cropTransform = pdfPage.transform(for: .cropBox)
            let extra = extraPageRotation(page)

            func canvasToPDF(_ pt: Vec2) -> CGPoint {
                var nx = max(0.0, min(1.0, (pt.x - pRect.x) / pRect.width))
                var ny = max(0.0, min(1.0, (pt.y - pRect.y) / pRect.height))
                if extra != 0 {
                    let rotated = rotateNormalized(CGPoint(x: nx, y: ny), degrees: -extra)
                    nx = rotated.x
                    ny = rotated.y
                }
                let uprightPt = CGPoint(x: nx * uprightW, y: (1.0 - ny) * uprightH)
                return uprightPt.applying(cropTransform.inverted())
            }

            func rectsForSelection(_ sel: PDFSelection) -> (canvas: RectD, norm: RectD)? {
                let b = sel.bounds(for: pdfPage)
                guard !b.isNull, !b.isEmpty, b.width > 0.2, b.height > 0.2 else { return nil }
                let up = b.applying(cropTransform)
                let rx = max(0.0, min(1.0, Double(up.minX) / uprightW))
                let ry = max(0.0, min(1.0, 1.0 - Double(up.maxY) / uprightH))
                let rw = max(0.008, min(1.0 - rx, Double(up.width) / uprightW))
                let rh = max(0.008, min(1.0 - ry, Double(up.height) / uprightH))
                let pdfNorm = RectD(x: rx, y: ry, width: rw, height: rh)
                let nRect = extra != 0 ? normalizedRect(pdfNorm, rotatedByNormalizedDegrees: extra) : pdfNorm
                let cRect = RectD(
                    x: pRect.x + nRect.x * pRect.width,
                    y: pRect.y + nRect.y * pRect.height,
                    width: nRect.width * pRect.width,
                    height: nRect.height * pRect.height
                )
                return (cRect, nRect)
            }

            let pdfA = canvasToPDF(startCanvasPt)
            let pdfB = canvasToPDF(endCanvasPt)
            var chosenSel = pdfPage.selection(from: pdfA, to: pdfB)
            if allowWholePageFallback && (chosenSel?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                chosenSel = pdfPage.selection(for: crop)
            }
            if chosenSel?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                if let sA = pdfPage.selectionForWord(at: pdfA),
                   let sB = pdfPage.selectionForWord(at: pdfB) {
                    sA.add(sB)
                    chosenSel = sA
                } else {
                    chosenSel = pdfPage.selectionForWord(at: pdfA) ?? pdfPage.selectionForWord(at: pdfB)
                }
            }
            guard let sel = chosenSel,
                  let raw = sel.string else { return nil }
            let cleaned = cleanExtractedExcerptText(raw)
            guard !cleaned.isEmpty,
                  let overall = rectsForSelection(sel) else { return nil }

            let byLine = sel.selectionsByLine().compactMap { rectsForSelection($0)?.canvas }
            let resolvedLines = byLine.isEmpty ? [overall.canvas] : byLine

            return PDFWordSelectionMatch(
                pageIndex: idx,
                pageID: page.id,
                canvasRect: overall.canvas,
                normRect: overall.norm,
                text: cleaned,
                lineText: nil,
                lineCanvasRect: nil,
                lineNormRect: nil,
                lineRects: resolvedLines,
                startAnchorCanvas: startCanvasPt,
                endAnchorCanvas: endCanvasPt
            )
        }
    }
}
