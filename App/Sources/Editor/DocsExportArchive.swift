import Foundation
import CryptoKit
import DocumentModel

/// Strict preflight and read-back for modern Docs only. No library writes,
/// restore side effects or changes to the existing portable v2 representation.
enum DocsExportArchive {
    enum Failure: LocalizedError {
        case missing(String), invalidAsset(String), document, board, version, readBack

        var errorDescription: String? {
            switch self {
            case .missing(let item): return "Backup incomplete. Could not read \(item). Restore the source and retry."
            case .invalidAsset(let item): return "Backup incomplete. \(item) is damaged or changed. Check the original and retry."
            case .document: return "The note has inconsistent content or duplicate placements. Reopen it before retrying."
            case .board: return "A private board or its nested media could not be verified. Check the board in this note."
            case .version: return "The prepared archive version is unsupported. Nothing was shared."
            case .readBack: return "The prepared copy did not match the note. Your previous copy is unchanged."
            }
        }
    }

    /// Independent source inventory, including repeated placements. External
    /// links retain their IDs in the document and never authorize a data fetch.
    static func inventory(_ doc: VeritasDocument) throws -> [String: String] {
        try DocsPrivateBoardRules.validateManifest(in: doc)
        if let blocks = doc.textBlocks, !blocks.isEmpty {
            guard TextBlockIndex.valid(blocks),
                  TextBlockIndex(doc.richBodyPlainText, saved: blocks).blocks == blocks else { throw Failure.document }
        }
        var ids = Set<UUID>()
        var items = [String: String]()
        func placement(_ id: UUID) throws {
            guard ids.insert(id).inserted else { throw Failure.document }
        }
        func add(_ name: String?, _ role: String) throws {
            guard let name else { return }
            guard !name.isEmpty else { throw Failure.missing(role) }
            items[name] = role
        }
        for page in doc.pages { try add(page.pdfAssetFilename, "a page PDF") }
        for image in doc.images {
            try placement(image.id)
            try add(image.assetFilename, "a photo")
            try add(image.markupFilename, "photo markup")
        }
        for sticker in doc.stickers { try add(sticker.customAssetFilename, "a custom sticker") }
        for media in doc.mediaEmbeds {
            try add(media.assetFilename, "embedded media")
            try add(media.thumbnailFilename, "a media thumbnail")
        }
        for (i, track) in doc.audioTracks.enumerated() { try add(track.filename, "audio recording \(i + 1)") }
        for (i, file) in (doc.docsFiles ?? []).enumerated() {
            try placement(file.id)
            try add(file.assetFilename, "attachment \(i + 1)")
        }
        for sketch in doc.docsSketches ?? [] {
            try placement(sketch.id)
            try add(sketch.drawingFilename, "a sketch")
        }
        for card in doc.docsLinkCards ?? [] { try add(card.thumbnailFilename, "a link thumbnail") }
        for board in doc.docsPrivateBoards ?? [] {
            try add(board.payloadFilename, "a private board")
            try add(board.previewFilename, "a private board preview")
            for asset in board.assetRefs { try add(asset.assetFilename, "nested board media") }
        }
        try add(doc.textPageStyle?.coverFilename, "the page cover")
        try add(doc.textPageStyle?.backdropFilename, "the page backdrop")
        try add(doc.coverSpec?.customImageFilename, "the note cover")
        for block in doc.textBlocks ?? [] { try add(block.card?.imageName, "a card image") }
        guard Set(items.keys) == PDFAndExportManager.referencedAssetNames(in: doc) else { throw Failure.document }
        return items
    }

    static func checkBoard(_ entry: DocsPrivateBoard, bytes: Data, verifiedAssets: [String: Data] = [:]) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard entry.schemaVersion == DocsPrivateBoard.currentSchemaVersion,
              let board = try? decoder.decode(VeritasDocument.self, from: bytes),
              board.layoutMode == .whiteboard, board.isPrivateDocBoard == true,
              board.docsPrivateBoards?.isEmpty != false else { throw Failure.board }
        // A duplicated parent may legitimately have a new manifest ID for the
        // same immutable draft. Nested names must survive the shared installer.
        let nested = PDFAndExportManager.referencedAssetNames(in: board)
        guard nested == Set(entry.assetRefs.map(\.assetFilename)) else { throw Failure.board }
        if !nested.allSatisfy({ VeritasLibraryStore.isContentAddressedAssetName($0) && $0 == $0.lowercased() }) {
            do { try PDFAndExportManager.validateBoardRemap(board, bytes: bytes, verified: verifiedAssets) }
            catch { throw Failure.board }
        }
    }

    static func checkVersion(_ bytes: Data) throws {
        struct Header: Decodable { let formatVersion: Int }
        let raw = (try? (bytes as NSData).decompressed(using: .zlib) as Data) ?? bytes
        guard let header = try? JSONDecoder().decode(Header.self, from: raw),
              header.formatVersion == 2 else { throw Failure.version }
    }

    static func prepare(_ doc: VeritasDocument, directory: URL) async throws -> URL {
        guard doc.layoutMode == .textDocument, doc.isPrivateDocBoard != true else { throw Failure.document }
        try Task.checkCancellation()
        let items = try inventory(doc)
        var expected = [String: DocsExportFiles.Fingerprint]()
        for (name, role) in items {
            try Task.checkCancellation()
            guard let url = DocsExportFiles.localAsset(name, directory: directory) else { throw Failure.missing(role) }
            do {
                let result = try DocsExportFiles.fingerprint(url)
                // The shared writer and editor prefer opposite roots. Never
                // allow a shadow file to change the bytes being backed up.
                let legacy = directory.appendingPathComponent(name)
                if url.standardizedFileURL != legacy.standardizedFileURL,
                   FileManager.default.fileExists(atPath: legacy.path) {
                    let metadata = try legacy.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                    guard metadata.isSymbolicLink != true, metadata.isRegularFile == true,
                          try DocsExportFiles.fingerprint(legacy) == result else { throw Failure.invalidAsset(role) }
                }
                expected[name] = result
            } catch {
                try Task.checkCancellation()
                throw Failure.invalidAsset(role)
            }
        }
        for track in doc.audioTracks {
            guard let audio = expected[track.filename], audio.count > 0 else { throw Failure.invalidAsset("audio") }
        }
        for (i, file) in (doc.docsFiles ?? []).enumerated() {
            guard expected[file.assetFilename]?.count == file.byteCount else {
                throw Failure.invalidAsset("attachment \(i + 1)")
            }
        }
        try Task.checkCancellation()
        let name = DocsExportBuilder.sanitizedFilename(title: doc.title, format: .markdown)
        let url = try DocsExportFiles.stage(
            PDFAndExportManager.exportVeritasArchive(document: doc, assetDirectory: directory),
            filename: String(name.dropLast(3)) + ".veritas")
        var checked = false
        defer { if !checked { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        try checkVersion(bytes)
        try Task.checkCancellation()
        let restored = try PDFAndExportManager.importVeritasArchive(from: bytes)
        // Normalize only the existing archive's ISO-8601 date precision.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let canonical = try decoder.decode(VeritasDocument.self, from: encoder.encode(doc))
        guard restored.document == canonical, Set(restored.assets.keys) == Set(expected.keys) else {
            throw Failure.readBack
        }
        for (key, data) in restored.assets {
            try Task.checkCancellation()
            guard let original = expected[key], original.count == Int64(data.count),
                  original.digest == Data(SHA256.hash(data: data)) else { throw Failure.readBack }
        }
        for board in doc.docsPrivateBoards ?? [] {
            guard let draft = restored.assets[board.payloadFilename] else { throw Failure.board }
            try checkBoard(board, bytes: draft, verifiedAssets: restored.assets)
        }
        try Task.checkCancellation()
        checked = true
        return url
    }
}
