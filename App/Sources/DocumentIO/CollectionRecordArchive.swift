import Foundation
import UIKit
import PencilKit
import DocumentModel

/// Complete Collection only. No lookup in the Library asset directory and
/// no traversal of board manifests, linked records or nested Collections.
struct CollectionRecordArchive {
    typealias Part = DocsOutputArchive.Part
    private(set) var parts = [Part]()
    private var remaining = 64 * 1024 * 1024

    private mutating func add(_ path: String, bytes: Data) throws {
        try Task.checkCancellation()
        guard !bytes.isEmpty, bytes.count <= remaining, parts.count < 1000 else {
            throw CollectionExportError.rendering
        }
        remaining -= bytes.count
        parts.append(Part(path: path, data: bytes))
    }

    static func checked(_ filename: String, in body: CollectionRecordBody) throws -> Data {
        let ext = (filename as NSString).pathExtension
        guard let bytes = body.assets[filename], !bytes.isEmpty, bytes.count <= 64 * 1024 * 1024,
              !ext.isEmpty, filename == VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: ext)
        else { throw DocsExportAssetError.unavailable }
        return bytes
    }

    @MainActor private static func photo(_ image: VeritasImageObject, body: CollectionRecordBody) throws -> Data {
        let bytes = try checked(image.assetFilename, in: body)
        guard let base = PDFAndExportManager.downsampledImage(data: bytes, maxPixelEdge: 2048) else {
            throw DocsExportAssetError.unavailable
        }
        if let name = image.markupFilename {
            let drawing = try PKDrawing(data: checked(name, in: body))
            guard let png = DocsExportPayload.flattenedPhoto(image, base: base, drawing: drawing)?.pngData() else {
                throw DocsExportAssetError.unavailable
            }
            return png
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: base.size, format: format).pngData { _ in
            base.draw(in: CGRect(origin: .zero, size: base.size))
        }
    }

    @MainActor mutating func append(_ record: CollectionRecord, markdown: CollectionExport.MarkdownRecord) throws {
        let prefix = "Record-" + record.id.uuidString + "/"
        var page = markdown.data
        guard let body = record.docsBody else {
            try add(prefix + "Record.md", bytes: page)
            return
        }
        guard body.document.id == record.id else { throw CollectionExportError.unavailable }
        var links = [String]()
        for (index, file) in (body.document.docsFiles ?? []).enumerated() {
            let bytes = try Self.checked(file.assetFilename, in: body)
            guard Int64(bytes.count) == file.byteCount else { throw DocsExportAssetError.unavailable }
            let ext = (file.assetFilename as NSString).pathExtension
            let allowed = ["pdf", "txt", "md", "csv", "rtf", "docx", "xlsx", "pptx", "png", "jpg",
                           "jpeg", "heic", "gif", "m4a", "mp3", "wav", "mov", "mp4"]
            let path = "assets/file-\(index + 1)." + (allowed.contains(ext) ? ext : "bin")
            try add(prefix + path, bytes: bytes)
            links.append("- [" + CollectionExport.escapeMarkdown(file.displayName) + "](" + path + ")")
        }
        for (index, track) in body.document.audioTracks.enumerated() {
            let path = "assets/audio-\(index + 1).m4a"
            try add(prefix + path, bytes: Self.checked(track.filename, in: body))
            links.append("- [Recording \(index + 1)](" + path + ")")
        }
        for (index, image) in body.document.images.enumerated() {
            let path = "assets/photo-\(index + 1).png"
            let png = try autoreleasepool { try Self.photo(image, body: body) }
            try add(prefix + path, bytes: png)
            links.append("![" + CollectionExport.escapeMarkdown(image.caption ?? "Photo") + "](" + path + ")")
        }
        for (index, sketch) in (body.document.docsSketches ?? []).enumerated() {
            let path = "assets/sketch-\(index + 1).png"
            let png: Data = try autoreleasepool {
                let bytes = try Self.checked(sketch.drawingFilename, in: body)
                let drawing = try PKDrawing(data: bytes)
                guard let png = DocsSketchPage.exportImage(sketch, drawing: drawing)?.pngData() else {
                    throw DocsExportAssetError.unavailable
                }
                return png
            }
            try add(prefix + path, bytes: png)
            links.append("![" + CollectionExport.escapeMarkdown(sketch.title) + "](" + path + ")")
        }
        if !links.isEmpty {
            page.append(contentsOf: ("\n## Attachments\n\n" + links.joined(separator: "\n") + "\n").utf8)
        }
        try add(prefix + "Record.md", bytes: page)
    }
}

extension CollectionRecordArchive {
    private func stage() async throws -> DocsDailyExport.Delivery {
        let bytes = try DocsOutputArchive.encode(parts)
        var batch = DocsDailyExport.Delivery()
        try batch.appendArchive(bytes, filename: "Collection.zip")
        return batch
    }

    @MainActor
    static func prepare(item: VeritasCollection, view: CollectionSavedView, complete: Bool,
                        includeProperties: Bool, store: CollectionStore) async throws -> DocsDailyExport.Delivery {
        guard complete, !store.isRecordDraft else { throw CollectionExportError.unavailable }
        let records = try await CollectionExportRenderer.checkedRecords(
            item: item, view: view, complete: true, includeProperties: includeProperties, store: store)
        guard records.count == item.records.count else { throw CollectionExportError.rendering }
        var package = Self()
        for (owner, markdown) in zip(item.records, records) {
            try Task.checkCancellation()
            try package.append(owner, markdown: markdown)
            await Task.yield()
        }
        let batch = try await package.stage()
        do {
            guard try await store.load(id: item.id) == item else { throw CollectionStoreError.staleRevision(item.id) }
            try Task.checkCancellation()
            return batch
        } catch {
            batch.discard()
            throw error
        }
    }
}
