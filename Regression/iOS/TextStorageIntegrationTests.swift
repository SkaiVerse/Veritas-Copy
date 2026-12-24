import XCTest
import UIKit
import PDFKit
import DocumentModel
@testable import Veritas

final class TextStorageIntegrationTests: XCTestCase {
    @MainActor
    private func fixture(_ board: UUID) throws -> VeritasDocument {
        let body = "○ Review 😀\nSource\n\nFormula\nBoard"
        var note = VeritasDocument(title: "Journal", layoutMode: .textDocument, richBodyPlainText: body)
        note.dailyDate = TextNoteDay(Date())
        var task = TextBlock()
        task.task = .init(priority: .high, reminder: Date(timeIntervalSince1970: 2_000_000_000))
        note.textBlocks = [task, TextBlock(content: .code(.swift, "let orchid = 123")),
                           TextBlock(content: .pageBreak), TextBlock(content: .equation("x^2")),
                           TextBlock(content: .whiteboard(board))]
        return try TextBlockRTF.saving(NSAttributedString(string: body, attributes: [.font: UIFont.systemFont(ofSize: 15)]),
                                       into: note)
    }

    @MainActor
    func testDailyTaskAndSourceAcrossThreeBackups() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("source"))
        let board = VeritasDocument(title: "Private sketch", layoutMode: .whiteboard)
        var note = try fixture(board.id)
        var style = TextPageStyle()
        style.face = .serif
        style.wide = true
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8)).pngData { ctx in
            UIColor.green.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        }
        style.coverFilename = try store.importDeduplicatedAssetDataOrThrow(photo, fileExtension: "png")
        note.textPageStyle = style
        try store.saveDocument(board)
        try store.saveDocument(note)
        var stale = NoteCardSummary(from: note)
        stale.dailyDate = nil
        stale.isTextDocument = false
        try store.saveManifest(.init(summaries: [stale, NoteCardSummary(from: board)]))
        let manager = FilesFolderBackupManager()
        let staged = await manager.prepareBackupStagingFolder(store: store)
        let folder = try XCTUnwrap(staged)
        defer { manager.cleanupBackupStagingFolder() }
        let zipped = await manager.preparePortableZipBackup(store: store)
        let zip = try XCTUnwrap(zipped)
        defer { try? FileManager.default.removeItem(at: zip.url) }
        let archived = await manager.prepareSingleFileCloudBackup(store: store)
        let archive = try XCTUnwrap(archived)
        defer { try? FileManager.default.removeItem(at: archive.url) }
        for url in [folder.url, zip.url, archive.url] {
            let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent(UUID().uuidString))
            try target.saveManifest(.init())
            if url == folder.url {
                _ = await manager.restoreFromCloudFolder(from: url, into: target)
            } else {
                _ = await manager.restoreSingleFileCloudBackup(from: url, into: target)
            }
            let restored = try target.loadDocument(id: note.id)
            XCTAssertEqual(restored.textBlocks, note.textBlocks)
            XCTAssertEqual(restored.richBodyRTFData, note.richBodyRTFData)
            XCTAssertEqual(restored.dailyDate, note.dailyDate)
            XCTAssertEqual(restored.textPageStyle, style)
            let name = try XCTUnwrap(restored.textPageStyle?.coverFilename)
            XCTAssertEqual(try Data(contentsOf: target.globalAssetURL(for: name)), photo)
            XCTAssertEqual(try target.loadDocument(id: board.id).title, board.title)
            XCTAssertTrue(DailyNoteIndex(target.loadManifestOrBootstrap().summaries).accepts(restored, creating: false))
            XCTAssertEqual(TextTaskRow.rows(in: restored).compactMap(TextBlockReminder.init),
                           TextTaskRow.rows(in: note).compactMap(TextBlockReminder.init))
        }
    }

    @MainActor
    func testScopedPreviewsKeepSourceAnchorsAndPageBoundaries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let field = CollectionField(name: "Name", kind: .text)
        let record = CollectionRecord(values: [field.id: .text("Hydrangea")], pageText: "Private body")
        let item = try await library.collections.create(VeritasCollection(name: "Book", fields: [field], records: [record]))
        var note = try fixture(UUID())
        let position = (note.richBodyPlainText as NSString).range(of: "Source").location
        let link = CollectionReference(collectionID: item.id, viewID: item.views[0].id, placement: .init(.text(position)))
        try note.setCollectionReferences([link])
        let original = note
        for format in [CollectionExportRenderer.Format.markdown, .rtf, .pdf] {
            let data = try await CollectionExportRenderer.noteData(note, links: [link], store: library,
                                                                  matchTheme: true, format: format)
            let text: String
            switch format {
            case .pdf:
                let pdf = try XCTUnwrap(PDFDocument(data: data))
                XCTAssertEqual(pdf.pageCount, 2)
                XCTAssertTrue(try XCTUnwrap(pdf.page(at: 1)?.string).contains("Formula"))
                text = try XCTUnwrap(pdf.string)
            case .rtf:
                text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil).string
            default: text = String(decoding: data, as: UTF8.self)
            }
            XCTAssertTrue(text.contains("Hydrangea"))
            XCTAssertTrue(text.contains("orchid"))
            XCTAssertFalse(text.contains("Private body"))
            if format != .pdf { XCTAssertTrue(text.contains("x^2")) }
        }
        XCTAssertEqual(note, original)
        let ordinary = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: note))
        XCTAssertFalse(String(decoding: ordinary, as: UTF8.self).contains("Hydrangea"))
        note.tables = [VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 80), rows: 2, columns: 2,
                                          placement: .anchored, anchorCharIndex: position)]
        let copy = try CollectionExportRenderer.insertingPreviews([(position, "A\n")], into: note)
        XCTAssertEqual(copy.tables.first?.anchorCharIndex, position + 2)
        XCTAssertEqual(copy.textBlocks?.compactMap(\.content), note.textBlocks?.compactMap(\.content))
    }
}
