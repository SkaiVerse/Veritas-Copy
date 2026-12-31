import Foundation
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

    mutating func append(_ record: CollectionRecord, markdown: CollectionExport.MarkdownRecord) throws {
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
        if !links.isEmpty {
            page.append(contentsOf: ("\n## Attachments\n\n" + links.joined(separator: "\n") + "\n").utf8)
        }
        try add(prefix + "Record.md", bytes: page)
    }
}
