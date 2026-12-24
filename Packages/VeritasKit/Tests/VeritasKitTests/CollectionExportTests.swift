import XCTest
import DocumentModel

final class CollectionExportTests: XCTestCase {
    func testScopedExportNeverRevealsHiddenDataOrRepeatsMemberships() throws {
        let a = CollectionChoice(name: "A"), b = CollectionChoice(name: "B")
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [a, b])
        let name = CollectionField(name: "Name", kind: .text)
        var config = CollectionViewConfiguration()
        config.filters = [.init(tags.id, .isPresent)]
        config.grouping = .init(tags.id)
        config.presentation.hidden = [tags.id]
        let table = CollectionSavedView(configuration: config)
        let card = CollectionRecord(values: [tags.id: .multipleChoice([a.id, b.id]), name.id: .text("Visible")],
                                    pageText: "Hidden page")
        let item = VeritasCollection(name: "List", fields: [tags, name],
            records: [card, CollectionRecord(values: [name.id: .text("Excluded")])], views: [table])
        let visible = try CollectionExport(item, scope: .view(table.id))
        XCTAssertEqual(visible.headings, ["Name"])
        XCTAssertEqual(visible.rows, [["Visible"]])
        XCTAssertFalse(try visible.readableText().contains("Hidden"))
        let all = try CollectionExport(item, scope: .complete)
        XCTAssertEqual(all.rows.count, 2)
        XCTAssertEqual(all.rows.first, ["A, B", "Visible", "Hidden page"])
        XCTAssertThrowsError(try CollectionExport(item, scope: .view(UUID())))
        let copy = try JSONDecoder().decode(VeritasCollection.self, from: CollectionExport.editable(item))
        XCTAssertEqual(copy, item)
    }

    func testInterchangeEscapingAndTypedNegative() throws {
        let name = CollectionField(name: "A|B", kind: .text)
        let n = CollectionField(name: "Amount", kind: .number)
        let record = CollectionRecord(values: [name.id: .text(" =SUM(1,2)\"\nΔ"), n.id: .number(-5)])
        let item = VeritasCollection(name: "Book", fields: [name, n], records: [record])
        let output = try CollectionExport(item, scope: .complete)
        let csv = String(decoding: try output.csv(), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"' =SUM(1,2)\"\"\nΔ\",\"-5\""))
        let markdown = String(decoding: try output.markdown(), as: UTF8.self)
        XCTAssertTrue(markdown.contains("A\\|B"))
        XCTAssertTrue(markdown.contains("<br>Δ"))
    }
}
