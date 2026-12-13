import Foundation
import UIKit
import PDFKit
import Vision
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
    private var activeContinuations: [String: [CheckedContinuation<UIImage?, Never>]] = [:]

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

    public func pdfDocument(at url: URL) -> PDFDocument? {
        let fileLock = lock(for: url.path)
        fileLock.lock()
        defer { fileLock.unlock() }
        let k = url.path as NSString
        if let cached = pdfCache.object(forKey: k) {
            return cached
        }
        guard FileManager.default.fileExists(atPath: url.path),
              let doc = PDFDocument(url: url) else { return nil }
        pdfCache.setObject(doc, forKey: k)
        return doc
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
        await withCheckedContinuation { continuation in
            callbacksLock.lock()
            if activeContinuations[key] != nil {
                activeContinuations[key]?.append(continuation)
                callbacksLock.unlock()
                return
            }
            activeContinuations[key] = [continuation]
            callbacksLock.unlock()

            renderQueue.addOperation {
                let image = work()
                self.callbacksLock.lock()
                let waiters = self.activeContinuations.removeValue(forKey: key) ?? []
                self.callbacksLock.unlock()
                for waiter in waiters {
                    waiter.resume(returning: image)
                }
            }
        }
    }
}

/// Handles importing PDFs onto document pages and exporting crisp vector PDFs & JSON notes.
public enum PDFAndExportManager {
    public static func isPageEmpty(_ pageIndex: Int, in document: VeritasDocument) -> Bool {
        guard document.pages.indices.contains(pageIndex) else { return true }
        if document.pages[pageIndex].pdfAssetFilename != nil { return false }
        if document.strokes.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.shapes.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.tapes.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.textBoxes.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.images.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.stickers.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.mediaEmbeds.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.tables.contains(where: { $0.pageIndex == pageIndex }) { return false }
        if document.mindMaps.contains(where: { $0.pageIndex == pageIndex }) { return false }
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
        deduplicationStore: VeritasLibraryStore? = nil
    ) throws -> Int {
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

        guard let pdf = PDFDocument(url: resolvedSourceURL), pdf.pageCount > 0 else {
            throw NSError(domain: "VeritasDocumentIO", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid PDF document"])
        }

        let rawDisplayName = pdfURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let pdfDisplayName = rawDisplayName.isEmpty ? "Imported PDF" : rawDisplayName

        var importedPages: [VeritasPage] = []
        let targetWidth = (document.layoutMode == .whiteboard) ? 520.0 : (document.pages.first?.width ?? 612.0)
        for pageIdx in 0..<pdf.pageCount {
            guard let pdfPage = pdf.page(at: pageIdx) else { continue }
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
                runY += importedPages[i].height + 16.0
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
        let deltaY = importedPages.reduce(0.0) { $0 + $1.height + 16.0 }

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
        for image in document.images { add(image.assetFilename) }
        for sticker in document.stickers { add(sticker.customAssetFilename) }
        for embed in document.mediaEmbeds {
            add(embed.assetFilename)
            add(embed.thumbnailFilename)
        }
        for track in document.audioTracks { add(track.filename) }
        add(document.coverSpec?.customImageFilename)
        return names
    }

    /// Exports a portable `.veritas` archive containing the document + referenced assets (PDFs, images, audio, videos).
    public static func exportVeritasArchive(document: VeritasDocument, assetDirectory: URL? = nil) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601

        if let assetDirectory {
            var bundledAssets: [String: Data] = [:]
            // Newly imported PDFs live in the shared Assets root, so the legacy
            // per-note folder may not exist at all. Bundle whatever is present.
            if FileManager.default.fileExists(atPath: assetDirectory.path) {
                let files = (try? FileManager.default.contentsOfDirectory(at: assetDirectory, includingPropertiesForKeys: nil)) ?? []
                for file in files where file.isFileURL {
                    if let data = try? Data(contentsOf: file) {
                        bundledAssets[file.lastPathComponent] = data
                    }
                }
            }
            // Shared content-addressed PDFs live one level above the legacy note folder.
            let globalDirectory = assetDirectory.deletingLastPathComponent()
            for name in Self.referencedAssetNames(in: document) where bundledAssets[name] == nil {
                let globalURL = globalDirectory.appendingPathComponent(name)
                if let data = try? Data(contentsOf: globalURL) {
                    bundledAssets[name] = data
                }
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
    public static func importVeritasArchive(from rawData: Data) throws -> (document: VeritasDocument, assets: [String: Data]) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601

        let payloadData: Data
        if let decompressed = try? (rawData as NSData).decompressed(using: .zlib) {
            payloadData = decompressed as Data
        } else {
            payloadData = rawData
        }

        if let bundle = try? dec.decode(VeritasPortableBundle.self, from: payloadData) {
            var imported = bundle.document
            imported.sanitizeCanvasElements()
            return (imported, bundle.assets)
        }
        var doc = try dec.decode(VeritasDocument.self, from: payloadData)
        doc.sanitizeCanvasElements()
        return (doc, [:])
    }

    /// Installs restored archive/backup assets into shared `Assets/<sha256>.<ext>`
    /// (so identical PDFs, images, videos, stickers, and covers across restored notes
    /// are stored once) and rewrites references in `document`.
    public static func installRestoredAssets(
        _ assets: [String: Data],
        into document: inout VeritasDocument,
        assetDirectory: URL,
        store: VeritasLibraryStore
    ) {
        guard !assets.isEmpty else { return }

        var remap: [String: String] = [:]
        let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf"]
        for (name, bytes) in assets {
            let ext = (name as NSString).pathExtension.lowercased()
            if audioExtensions.contains(ext) && !VeritasLibraryStore.isContentAddressedAssetName(name) {
                try? FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
                try? bytes.write(to: assetDirectory.appendingPathComponent(name), options: .atomic)
            } else {
                remap[name] = store.importDeduplicatedAssetData(bytes, fileExtension: ext.isEmpty ? "pdf" : ext)
            }
        }
        guard !remap.isEmpty else { return }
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
            if let oldThumb = document.mediaEmbeds[idx].thumbnailFilename, let newThumb = remap[oldThumb] {
                document.mediaEmbeds[idx].thumbnailFilename = newThumb
            }
        }
        if var cover = document.coverSpec, let oldCover = cover.customImageFilename, let newCover = remap[oldCover] {
            cover.customImageFilename = newCover
            document.coverSpec = cover
        }
    }

    /// Deletes redundant copies left inside the app's `Documents/Inbox` or `-Inbox` temp folders by "Open in..." / picker so Files app shows no duplicate PDF.
    public static func cleanupInboxDuplicateIfNeeded(url: URL) {
        let stdPath = url.standardizedFileURL.path
        let tmpRoot = FileManager.default.temporaryDirectory.standardizedFileURL.path
        if stdPath.contains("/Documents/Inbox/") ||
           stdPath.contains("\\Documents\\Inbox\\") ||
           stdPath.contains("-Inbox/") ||
           stdPath.hasPrefix(tmpRoot) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Sweeps any leftover files inside `Documents/Inbox` on launch so LiveContainer / Files shows zero duplicate imports.
    public static func cleanupAllInboxDuplicates() {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        guard fm.fileExists(atPath: inbox.path) else { return }
        if let items = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) {
            for item in items {
                try? fm.removeItem(at: item)
            }
        }
    }

    /// Exports an entire note (PDF backgrounds, templates, shapes, highlights, foreground ink, tapes, text, tables, mind maps) into a vector PDF.
    public static func exportVectorPDF(
        document sourceDocument: VeritasDocument,
        assetDirectory: URL,
        contentMatchesTheme: Bool = true,
        skipBlankPages: Bool = true
    ) -> Data {
        // Never let a persisted ghost stroke/shape bleed into an exported PDF.
        var document = sourceDocument
        document.sanitizeCanvasElements()
        if document.layoutMode == .textDocument {
            return exportTextDocumentPDF(
                document: document,
                assetDirectory: assetDirectory,
                contentMatchesTheme: contentMatchesTheme
            )
        }
        // Live canvas keeps light-paper colors intact. Only dark paper with
        // "Content matches theme" adapts ink so PDFs never export black-on-black.
        let paperAdaptsInk = document.paperColor.isDarkPaper && contentMatchesTheme
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let hasAnyNonEmpty = skipBlankPages && document.pages.indices.contains { !isPageEmpty($0, in: document) }
        return renderer.pdfData { ctx in
            var cumulativeY = 0.0
            for (idx, page) in document.pages.enumerated() {
                let pageH = page.height
                if skipBlankPages && hasAnyNonEmpty && isPageEmpty(idx, in: document) {
                    cumulativeY += pageH + 16.0
                    continue
                }
                let pageRect = CGRect(x: 0, y: 0, width: page.width, height: page.height)
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                let cg = ctx.cgContext

                // 1. Background color + template pattern OR imported PDF page
                cg.setFillColor(UIColor(rgba: document.paperColor.lightColor).cgColor)
                cg.fill(pageRect)

                if let pdfName = page.pdfAssetFilename,
                   let pdfIdx = page.pdfPageIndex,
                   let pdf = PDFDocument(url: resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)),
                   let pdfPage = pdf.page(at: pdfIdx) {
                    cg.saveGState()
                    let crop = pdfPage.bounds(for: .cropBox)
                    let isRotated = (pdfPage.rotation % 180 != 0)
                    let uprightW = max(1, isRotated ? crop.height : crop.width)
                    let uprightH = max(1, isRotated ? crop.width : crop.height)
                    let scaleX = pageRect.width / uprightW
                    let scaleY = pageRect.height / uprightH
                    cg.translateBy(x: 0, y: pageRect.height)
                    cg.scaleBy(x: scaleX, y: -scaleY)
                    pdfPage.draw(with: .cropBox, to: cg)
                    cg.restoreGState()
                } else {
                    drawTemplatePattern(
                        in: cg,
                        rect: pageRect,
                        pattern: document.paperPattern,
                        isDark: document.paperColor.isDarkPaper,
                        narrowMargins: document.narrowMargins
                    )
                }

                let yShift = -cumulativeY
                // Imported PDF pages already carry their own paper colors, so only
                // native paper pages adapt stored ink colors for dark themes.
                let pageAdaptsInk = paperAdaptsInk && page.pdfAssetFilename == nil

                // 1b. Embedded Photos & Scanned Document Images
                for imgObj in document.images where imgObj.pageIndex == idx {
                    let imgURL = resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                    if let uiImg = UIImage(contentsOfFile: imgURL.path), let cgImg = uiImg.cgImage {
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
                }

                let pageStrokes = document.strokes.filter { $0.pageIndex == idx }

                // 2. Highlighters first (behind foreground ink), grouped by quantized alpha
                // so overlapping strokes of the same opacity never self-darken while
                // preserving custom highlighter opacity set by the user.
                renderHighlightersGroupedByOpacity(
                    pageStrokes.filter { $0.tool == .highlighter },
                    yShift: yShift,
                    in: cg
                )

                // 3. Shapes + centered labels
                for shape in document.shapes where shape.pageIndex == idx {
                    drawShape(shape, yShift: yShift, invertColor: pageAdaptsInk, preserveLightOnNativeDark: document.paperColor.isDarkPaper, in: cg)
                }

                // 4. Foreground vector ink
                for stroke in pageStrokes where stroke.tool != .highlighter {
                    drawStroke(stroke, yShift: yShift, invertColor: pageAdaptsInk, preserveLightOnNativeDark: document.paperColor.isDarkPaper, in: cg)
                }

                // 5. Seamless Tileable Active-Recall Tape strips
                for tape in document.tapes where tape.pageIndex == idx {
                    let pts = tape.pathPoints
                    guard pts.count >= 2 else { continue }
                    cg.saveGState()
                    cg.setLineCap(.round)
                    cg.setLineJoin(.round)
                    cg.setLineWidth(CGFloat(tape.thickness))
                    if tape.isRevealed || tape.pattern == .solid {
                        let alpha = tape.isRevealed ? 0.20 : max(0.88, tape.color.a)
                        let tapeColor = pageAdaptsInk ? tape.color.adaptedForDarkPaper(preserveLightColors: document.paperColor.isDarkPaper).withAlpha(alpha) : tape.color.withAlpha(alpha)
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

                // 6. Styled text boxes
                for box in document.textBoxes where box.pageIndex == idx {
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
                        .foregroundColor: UIColor(rgba: pageAdaptsInk ? box.color.adaptedForDarkPaper(preserveLightColors: document.paperColor.isDarkPaper) : box.color),
                        .paragraphStyle: para
                    ]
                    if box.isUnderline {
                        attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    }
                    let drawRect = CGRect(x: box.rect.x, y: box.rect.y + yShift, width: box.rect.width, height: box.rect.height)
                    (box.text as NSString).draw(in: drawRect, withAttributes: attrs)
                }

                // 7. Tables & Mind Maps
                drawTables(document.tables.filter { $0.pageIndex == idx }, yShift: yShift, invertColor: pageAdaptsInk, in: cg)
                drawMindMaps(document.mindMaps.filter { $0.pageIndex == idx }, yShift: yShift, invertColor: pageAdaptsInk, in: cg)

                cumulativeY += page.height + 16.0
            }
        }
    }

    private static func exportTextDocumentPDF(document: VeritasDocument, assetDirectory: URL, contentMatchesTheme: Bool) -> Data {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { ctx in
            ctx.beginPage(withBounds: pageBounds, pageInfo: [:])
            let cg = ctx.cgContext
            cg.setFillColor(UIColor(rgba: document.paperColor.lightColor).cgColor)
            cg.fill(pageBounds)

            let darkPaper = document.paperColor.isDarkPaper
            let fgColor = darkPaper ? UIColor(white: 0.94, alpha: 1) : UIColor(white: 0.10, alpha: 1)
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                .foregroundColor: fgColor
            ]
            (document.title as NSString).draw(in: CGRect(x: 48, y: 44, width: 516, height: 42), withAttributes: titleAttrs)

            let bodyRect = CGRect(x: 48, y: 96, width: 516, height: 640)
            if let rtf = document.richBodyRTFData,
               let attr = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                attr.draw(in: bodyRect)
            } else {
                let bodyAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 13.5),
                    .foregroundColor: fgColor
                ]
                (document.richBodyPlainText as NSString).draw(in: bodyRect, withAttributes: bodyAttrs)
            }
        }
    }

    private static func drawTables(_ tables: [VeritasTableObject], yShift: Double, invertColor: Bool, in cg: CGContext) {
        for table in tables {
            let rows = max(1, table.rows)
            let cols = max(1, table.columns)
            let cellW = table.rect.width / Double(cols)
            let cellH = table.rect.height / Double(rows)
            let border = invertColor ? table.borderColor.invertedForDarkPaper() : table.borderColor
            cg.saveGState()
            cg.setStrokeColor(UIColor(rgba: border).cgColor)
            cg.setLineWidth(max(0.8, CGFloat(table.borderWidth)))
            for r in 0..<rows {
                for c in 0..<cols {
                    let cellRect = CGRect(
                        x: table.rect.x + Double(c) * cellW,
                        y: table.rect.y + yShift + Double(r) * cellH,
                        width: cellW,
                        height: cellH
                    )
                    let cell = table.cell(row: r, col: c)
                    if let fill = cell.fillColor {
                        cg.setFillColor(UIColor(rgba: invertColor ? fill.invertedForDarkPaper() : fill).cgColor)
                        cg.fill(cellRect)
                    }
                    cg.stroke(cellRect)
                    if !cell.text.isEmpty {
                        let attrs: [NSAttributedString.Key: Any] = [
                            .font: UIFont.systemFont(ofSize: CGFloat(cell.fontSize), weight: cell.isBold ? .bold : .regular),
                            .foregroundColor: UIColor(rgba: border)
                        ]
                        (cell.text as NSString).draw(in: cellRect.insetBy(dx: 5, dy: 4), withAttributes: attrs)
                    }
                }
            }
            cg.restoreGState()
        }
    }

    private static func drawMindMaps(_ maps: [VeritasMindMapObject], yShift: Double, invertColor: Bool, in cg: CGContext) {
        for map in maps {
            let byID = Dictionary(uniqueKeysWithValues: map.nodes.map { ($0.id, $0) })
            cg.saveGState()
            for node in map.nodes {
                guard let pid = node.parentId, let parent = byID[pid] else { continue }
                let nodeColor = invertColor ? node.color.invertedForDarkPaper() : node.color
                cg.setStrokeColor(UIColor(rgba: nodeColor).cgColor)
                cg.setLineWidth(2.0)
                let p0 = CGPoint(x: parent.position.x, y: parent.position.y + yShift)
                let p1 = CGPoint(x: node.position.x, y: node.position.y + yShift)
                let midX = (p0.x + p1.x) * 0.5
                cg.move(to: p0)
                cg.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
                cg.strokePath()
            }
            for node in map.nodes {
                let rect = CGRect(x: node.position.x - 58, y: node.position.y + yShift - 18, width: 116, height: 36)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
                cg.setFillColor(UIColor(rgba: invertColor ? node.color.invertedForDarkPaper() : node.color).cgColor)
                cg.addPath(path.cgPath)
                cg.fillPath()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 11.5, weight: .semibold),
                    .foregroundColor: UIColor.white
                ]
                (node.text as NSString).draw(in: rect.insetBy(dx: 6, dy: 8), withAttributes: attrs)
            }
            cg.restoreGState()
        }
    }

    /// Exports non-empty pages as high-resolution PNG images (skipping blank pages unless all pages are blank).
    public static func exportPageImages(
        document: VeritasDocument,
        assetDirectory: URL,
        contentMatchesTheme: Bool = true
    ) -> [Data] {
        let pdfData = exportVectorPDF(
            document: document,
            assetDirectory: assetDirectory,
            contentMatchesTheme: contentMatchesTheme
        )
        guard let pdf = PDFDocument(data: pdfData) else { return [] }
        var imagesData: [Data] = []
        for idx in 0..<pdf.pageCount {
            guard let page = pdf.page(at: idx) else { continue }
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
        return imagesData
    }

    /// Exports a pure rich-text document (`CanvasLayoutMode.textDocument`) as Rich Text Format (`.rtf`).
    public static func exportTextDocumentRTF(document: VeritasDocument) -> Data? {
        let out = NSMutableAttributedString()
        let titleAttr = NSAttributedString(
            string: (document.title.isEmpty ? "Untitled Note" : document.title) + "\n\n",
            attributes: [
                .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                .foregroundColor: UIColor.black
            ]
        )
        out.append(titleAttr)

        if let data = document.richBodyRTFData,
           let body = try? NSMutableAttributedString(
               data: data,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ) {
            let marker = "[[VERITAS_DIVIDER]]"
            while true {
                let ns = body.string as NSString
                let rng = ns.range(of: marker)
                guard rng.location != NSNotFound else { break }
                body.replaceCharacters(in: rng, with: "\n────────────────────────\n")
            }
            out.append(body)
        } else {
            out.append(NSAttributedString(
                string: document.richBodyPlainText,
                attributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black]
            ))
        }

        for tbl in document.tables {
            out.append(NSAttributedString(string: "\n\n"))
            for r in 0..<tbl.rows {
                let rowStr = (0..<tbl.columns).map { tbl.cell(row: r, col: $0).text }.joined(separator: "\t|\t")
                out.append(NSAttributedString(
                    string: rowStr + "\n",
                    attributes: [.font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)]
                ))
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
        md += document.richBodyPlainText
            .replacingOccurrences(of: "[[VERITAS_DIVIDER]]", with: "---")
            .replacingOccurrences(of: "○ ", with: "- [ ] ")
            .replacingOccurrences(of: "☑ ", with: "- [x] ")
            .replacingOccurrences(of: "• ", with: "- ")
        if !document.tables.isEmpty {
            md += "\n\n"
            for tbl in document.tables {
                for r in 0..<tbl.rows {
                    let rowCells = (0..<tbl.columns).map { tbl.cell(row: r, col: $0).text.replacingOccurrences(of: "\n", with: " ") }
                    md += "| " + rowCells.joined(separator: " | ") + " |\n"
                    if r == 0 {
                        md += "| " + Array(repeating: "---", count: tbl.columns).joined(separator: " | ") + " |\n"
                    }
                }
                md += "\n"
            }
        }
        return md.data(using: .utf8)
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
        case .gridSmall, .gridEngineering, .isometric:
            let step: CGFloat = pattern == .gridSmall ? 18.0 : 25.0
            cg.setStrokeColor(lineColor.cgColor)
            cg.setLineWidth(0.75)
            var x = rect.minX
            while x <= rect.maxX {
                cg.move(to: CGPoint(x: x, y: rect.minY))
                cg.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = rect.minY
            while y <= rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            cg.strokePath()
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

    private static func drawShape(_ shape: ShapeObject, yShift: Double, invertColor: Bool, preserveLightOnNativeDark: Bool = false, in cg: CGContext) {
        let r = CGRect(x: shape.rect.x, y: shape.rect.y + yShift, width: shape.rect.width, height: shape.rect.height)
        cg.saveGState()
        if shape.kind != .connector && shape.kind != .arrow && abs(shape.rotation) > 1e-4 {
            cg.translateBy(x: r.midX, y: r.midY)
            cg.rotate(by: CGFloat(shape.rotation))
            cg.translateBy(x: -r.midX, y: -r.midY)
        }

        let path = CGMutablePath()
        if let verts = shape.customVertices, verts.count >= 3 {
            path.move(to: CGPoint(x: r.minX + verts[0].x * r.width, y: r.minY + verts[0].y * r.height))
            for v in verts.dropFirst() {
                path.addLine(to: CGPoint(x: r.minX + v.x * r.width, y: r.minY + v.y * r.height))
            }
            path.closeSubpath()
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
                        let headLen = min(max(12.0, CGFloat(shape.strokeWidth) * 3.8), chordLen * 0.45)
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
            case .hexagon:
                let dx = r.width * 0.25
                path.move(to: CGPoint(x: r.minX + dx, y: r.minY))
                path.addLine(to: CGPoint(x: r.maxX - dx, y: r.minY))
                path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                path.addLine(to: CGPoint(x: r.maxX - dx, y: r.maxY))
                path.addLine(to: CGPoint(x: r.minX + dx, y: r.maxY))
                path.addLine(to: CGPoint(x: r.minX, y: r.midY))
                path.closeSubpath()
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
        if let fill = shape.fillColor, shape.kind != .connector && shape.kind != .arrow {
            cg.addPath(path)
            let resolvedFill = invertColor ? fill.adaptedForDarkPaper(preserveLightColors: preserveLightOnNativeDark) : fill
            cg.setFillColor(UIColor(rgba: resolvedFill).cgColor)
            cg.fillPath()
        }
        if shape.strokeWidth > 0 {
            cg.addPath(path)
            var drawCol = (shape.toolKind == .highlighter || shape.strokeColor.a < 0.99)
                ? ColorRGBA(r: shape.strokeColor.r, g: shape.strokeColor.g, b: shape.strokeColor.b, a: 1.0)
                : shape.strokeColor
            if invertColor && shape.toolKind != .highlighter {
                drawCol = drawCol.adaptedForDarkPaper(preserveLightColors: preserveLightOnNativeDark)
            }
            if shape.toolKind == .pencil {
                let tile = PaperCanvasUnderlayView.makePencilTileImage(baseColor: drawCol)
                cg.setStrokeColor(UIColor(patternImage: tile).cgColor)
            } else {
                cg.setStrokeColor(UIColor(rgba: drawCol).cgColor)
            }
            let sw = CGFloat(shape.strokeWidth)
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
        if !shape.erasedPaths.isEmpty {
            cg.setBlendMode(.clear)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for ep in shape.erasedPaths where !ep.points.isEmpty {
                cg.setLineWidth(CGFloat(ep.radius * 2.0))
                cg.beginPath()
                cg.move(to: CGPoint(x: ep.points[0].x, y: ep.points[0].y + yShift))
                for pt in ep.points.dropFirst() {
                    cg.addLine(to: CGPoint(x: pt.x, y: pt.y + yShift))
                }
                if ep.points.count == 1 {
                    cg.addLine(to: CGPoint(x: ep.points[0].x + 0.5, y: ep.points[0].y + yShift + 0.5))
                }
                cg.strokePath()
            }
        }
        if needsTransparency {
            cg.endTransparencyLayer()
        }

        if let label = shape.labelText, !label.isEmpty {
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let labelCol = invertColor ? shape.strokeColor.adaptedForDarkPaper(preserveLightColors: preserveLightOnNativeDark) : shape.strokeColor
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 14.0, weight: .medium),
                .foregroundColor: UIColor(rgba: labelCol),
                .paragraphStyle: para
            ]
            let textRect = r.insetBy(dx: 8, dy: max(4, (r.height - 22) * 0.5))
            (label as NSString).draw(in: textRect, withAttributes: attrs)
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
        var color = (invertColor && stroke.tool != .highlighter)
            ? stroke.color.adaptedForDarkPaper(preserveLightColors: preserveLightOnNativeDark)
            : stroke.color
        if let overrideAlpha { color = color.withAlpha(overrideAlpha) }
        cg.setStrokeColor(UIColor(rgba: color).cgColor)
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
            cumY += document.pages[i].height + 16.0
        }
        return RectD(x: 0, y: cumY, width: page.width, height: page.height)
    }

    public static func extractRegionExcerpt(
        document: VeritasDocument,
        assetDirectory: URL,
        stickersDirectory: URL? = nil,
        pageIndex: Int,
        canvasRect rawRect: RectD,
        contentMatchesTheme: Bool = true
    ) -> RegionExcerptResult {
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
        var pdfPageRef: PDFPage? = nil
        if let page,
           let pdfName = page.pdfAssetFilename,
           let pdfPageIdx = page.pdfPageIndex,
           let pdfDoc = VeritasThumbnailPipeline.shared.pdfDocument(at: resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)),
           let pdfPage = pdfDoc.page(at: pdfPageIdx) {
            pdfPageRef = pdfPage
            let crop = pdfPage.bounds(for: .cropBox)
            let isRotated = (pdfPage.rotation % 180 != 0)
            let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
            let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
            let uprightRect = CGRect(
                x: normRect.x * uprightW,
                y: (1.0 - (normRect.y + normRect.height)) * uprightH,
                width: normRect.width * uprightW,
                height: normRect.height * uprightH
            )
            let pdfCropRect = uprightRect.applying(pdfPage.transform(for: .cropBox).inverted())
            if let selectionText = pdfPage.selection(for: pdfCropRect)?.string {
                let cleanedPDF = cleanExtractedExcerptText(selectionText)
                if !cleanedPDF.isEmpty {
                    textChunks.append(cleanedPDF)
                }
            }
        }

        // Also extract text from intersecting TextBoxes & Tables sorted top-to-bottom
        let intersectingBoxes = document.textBoxes
            .filter { $0.rect.intersects(regionRect) }
            .sorted { abs($0.rect.y - $1.rect.y) > 8 ? ($0.rect.y < $1.rect.y) : ($0.rect.x < $1.rect.x) }
        for box in intersectingBoxes {
            let cleanedBox = cleanExtractedExcerptText(box.text)
            if !cleanedBox.isEmpty { textChunks.append(cleanedBox) }
        }
        let intersectingTables = document.tables
            .filter { $0.rect.intersects(regionRect) }
            .sorted { $0.rect.y < $1.rect.y }
        for table in intersectingTables {
            var rowsText: [String] = []
            for r in 0..<max(1, table.rows) {
                let rowCells = (0..<max(1, table.columns))
                    .map { table.cell(row: r, col: $0).text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !rowCells.isEmpty { rowsText.append(rowCells.joined(separator: " | ")) }
            }
            if !rowsText.isEmpty { textChunks.append(rowsText.joined(separator: "\n")) }
        }

        var combinedText = textChunks.joined(separator: "\n\n")

        // Render complete 9-layer composite snapshot of the selected canvas/PDF region (2x scale, capped cleanly)
        let maxDim: Double = 960.0
        let scaleFactor = min(2.0, maxDim / max(max(region.width, region.height), 1.0))
        let outSize = CGSize(
            width: max(48, region.width * scaleFactor),
            height: max(36, region.height * scaleFactor)
        )
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let renderer = UIGraphicsImageRenderer(size: outSize, format: fmt)
        let snapshot = renderer.image { ctx in
            let cg = ctx.cgContext
            let isDarkPaper = document.paperColor.isDarkPaper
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
                let crop = pdfPageRef.bounds(for: .cropBox)
                let isRotated = (pdfPageRef.rotation % 180 != 0)
                let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
                let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
                cg.saveGState()
                cg.clip(to: CGRect(x: pRect.x, y: pRect.y, width: pRect.width, height: pRect.height))
                cg.translateBy(x: CGFloat(pRect.x), y: CGFloat(pRect.maxY))
                cg.scaleBy(x: CGFloat(pRect.width / uprightW), y: -CGFloat(pRect.height / uprightH))
                pdfPageRef.draw(with: .cropBox, to: cg)
                cg.restoreGState()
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

            // 2. Images (with rotation)
            for imgObj in document.images where imgObj.rect.intersects(regionRect) {
                let imgURL = resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                if let uiImg = UIImage(contentsOfFile: imgURL.path), let cgImg = uiImg.cgImage {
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
                    let loadedImg = UIImage(contentsOfFile: assetCand.path)
                        ?? stickerCand.flatMap { UIImage(contentsOfFile: $0.path) }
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
                drawShape(shape, yShift: 0, invertColor: invertInk, preserveLightOnNativeDark: isDarkPaper, in: cg)
            }

            // 6. Foreground ink strokes
            for stroke in regionStrokes where stroke.tool != .highlighter {
                drawStroke(stroke, yShift: 0, invertColor: invertInk, preserveLightOnNativeDark: isDarkPaper, in: cg)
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
                let txtCol = invertInk
                    ? box.color.adaptedForDarkPaper(preserveLightColors: isDarkPaper)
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
            imageData: snapshot.jpegData(compressionQuality: 0.92) ?? snapshot.pngData(),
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
            guard let pdfDoc = VeritasThumbnailPipeline.shared.pdfDocument(at: resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)),
                  let pdfPage = pdfDoc.page(at: pdfPageIdx) else { continue }

            let crop = pdfPage.bounds(for: .cropBox)
            let isRotated = (pdfPage.rotation % 180 != 0)
            let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
            let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
            let nx = max(0.0, min(1.0, (canvasPt.x - pRect.x) / pRect.width))
            let ny = max(0.0, min(1.0, (canvasPt.y - pRect.y) / pRect.height))
            let uprightPt = CGPoint(x: nx * uprightW, y: (1.0 - ny) * uprightH)
            let cropTransform = pdfPage.transform(for: .cropBox)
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
            guard let wordSel = chosenSel else { continue }

            func rectsForSelection(_ sel: PDFSelection) -> (canvas: RectD, norm: RectD)? {
                let b = sel.bounds(for: pdfPage)
                guard !b.isNull, !b.isEmpty, b.width > 0.2, b.height > 0.2 else { return nil }
                let up = b.applying(cropTransform)
                let rx = max(0.0, min(1.0, Double(up.minX) / uprightW))
                let ry = max(0.0, min(1.0, 1.0 - Double(up.maxY) / uprightH))
                let rw = max(0.008, min(1.0 - rx, Double(up.width) / uprightW))
                let rh = max(0.008, min(1.0 - ry, Double(up.height) / uprightH))
                let cRect = RectD(
                    x: pRect.x + rx * pRect.width,
                    y: pRect.y + ry * pRect.height,
                    width: rw * pRect.width,
                    height: rh * pRect.height
                )
                let nRect = RectD(x: rx, y: ry, width: rw, height: rh)
                return (cRect, nRect)
            }

            guard let wordRects = rectsForSelection(wordSel) else { continue }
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
        return nil
    }

    public static func selectPDFRange(
        in document: VeritasDocument,
        assetDirectory: URL,
        pageIndex idx: Int,
        startCanvasPt: Vec2,
        endCanvasPt: Vec2
    ) -> PDFWordSelectionMatch? {
        guard document.pages.indices.contains(idx) else { return nil }
        let page = document.pages[idx]
        guard let pdfName = page.pdfAssetFilename,
              let pdfPageIdx = page.pdfPageIndex else { return nil }
        let pRect = pageCanvasRect(in: document, pageIndex: idx)
        guard pRect.width > 1, pRect.height > 1 else { return nil }
        guard let pdfDoc = VeritasThumbnailPipeline.shared.pdfDocument(at: resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)),
              let pdfPage = pdfDoc.page(at: pdfPageIdx) else { return nil }

        let crop = pdfPage.bounds(for: .cropBox)
        let isRotated = (pdfPage.rotation % 180 != 0)
        let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
        let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))
        let cropTransform = pdfPage.transform(for: .cropBox)

        func canvasToPDF(_ pt: Vec2) -> CGPoint {
            let nx = max(0.0, min(1.0, (pt.x - pRect.x) / pRect.width))
            let ny = max(0.0, min(1.0, (pt.y - pRect.y) / pRect.height))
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
            let cRect = RectD(
                x: pRect.x + rx * pRect.width,
                y: pRect.y + ry * pRect.height,
                width: rw * pRect.width,
                height: rh * pRect.height
            )
            let nRect = RectD(x: rx, y: ry, width: rw, height: rh)
            return (cRect, nRect)
        }

        let pdfA = canvasToPDF(startCanvasPt)
        let pdfB = canvasToPDF(endCanvasPt)
        var chosenSel = pdfPage.selection(from: pdfA, to: pdfB)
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
