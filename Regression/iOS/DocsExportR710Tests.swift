import XCTest
import DocumentModel
@testable import Veritas

@MainActor
final class DocsExportR710Tests: XCTestCase {
    func testR710PreviewLimitsMatch20Records8FieldsAnd160Characters() throws {
        let fields = (0..<9).map { CollectionField(name: "F\($0)", kind: .text) }
        let longText = String(repeating: "a", count: 161)
        let records = (0..<21).map { i in
            CollectionRecord(values: [fields[0].id: .text(i == 0 ? longText : "row-\(i)")])
        }
        let view = CollectionSavedView(name: "All")
        let collection = VeritasCollection(name: "Grid", fields: fields, records: records, views: [view])

        let rows = try DocsExportRows(item: collection, viewID: view.id)
        XCTAssertEqual(rows.count, 21)
        XCTAssertEqual(rows.records.count, 20)
        XCTAssertEqual(rows.fieldCount, 9)
        XCTAssertEqual(rows.headings.count, 8)
        XCTAssertTrue(rows.shortened)
        XCTAssertEqual(rows.records[0][0].count, 160)
        XCTAssertTrue(rows.records[0][0].hasSuffix("…"))
    }

    func testR710DuplicateTitlesAndMissingOwnerNeverBroadenScope() throws {
        let body = "Root\nSame\nChild-A\nGrand\nSame\nFORBIDDEN-B"
        let blocks = [
            TextBlock(),
            TextBlock(kind: .page),
            TextBlock(kind: .page, depth: 1),
            TextBlock(depth: 2),
            TextBlock(kind: .page),
            TextBlock(depth: 1),
        ]
        var doc = VeritasDocument(title: "Dup", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: NSMutableAttributedString(string: body), caret: 0)

        let sourceA = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap,
                                                     route: DocsPageRoute(path: [blocks[1].id])))
        let payload = DocsExportPayload(source: sourceA, options: DocsExportOptions(scope: .activePage),
                                        includeSubpages: true, previews: [:])
        let plain = payload.text(.plain)
        XCTAssertTrue(plain.contains("Grand"))
        XCTAssertFalse(plain.contains("FORBIDDEN-B"))

        XCTAssertNil(DocsExportSource(document: doc, snapshot: snap, route: DocsPageRoute(path: [UUID()])))
    }

    func testR710PrivateBoardLabelAndLetterA4PageSizes() throws {
        let board = DocsPrivateBoard(title: "Secret Plan", payloadFilename: "secret-board.json")
        let body = "Intro\nSecret Plan"
        var doc = VeritasDocument(title: "BoardDoc", layoutMode: .textDocument, richBodyPlainText: body)
        doc.docsPrivateBoards = [board]
        let blocks = [TextBlock(), TextBlock(content: .whiteboard(board.id))]
        doc.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: NSMutableAttributedString(string: body), caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap, route: DocsPageRoute(), range: nil))

        let md = DocsExportPayload(source: source, options: DocsExportOptions(scope: .wholeDocument, format: .markdown),
                                   includeSubpages: true, previews: [:]).text(.markdown)
        XCTAssertTrue(md.contains("Whiteboard:"))
        XCTAssertFalse(md.contains("secret-board.json"))

        var letter = DocsExportOptions(paperSize: .letter, orientation: .portrait)
        XCTAssertEqual(letter.pageSizePoints.width, 612)
        XCTAssertEqual(letter.pageSizePoints.height, 792)
        letter.orientation = .landscape
        XCTAssertEqual(letter.pageSizePoints.width, 792)
        XCTAssertEqual(letter.pageSizePoints.height, 612)

        var a4 = DocsExportOptions(paperSize: .a4, orientation: .portrait)
        XCTAssertEqual(a4.pageSizePoints.width, 595.2)
        XCTAssertEqual(a4.pageSizePoints.height, 841.8)
        a4.orientation = .landscape
        XCTAssertEqual(a4.pageSizePoints.width, 841.8)
        XCTAssertEqual(a4.pageSizePoints.height, 595.2)
    }
}
