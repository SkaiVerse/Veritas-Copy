import XCTest
import DocumentModel

final class CollectionExportTests: XCTestCase {
    func testMarkdownCompleteRecordWithOnlyAPageDoesNotUseBodyAsHeading() throws {
        let item = VeritasCollection(name: "Pages", records: [CollectionRecord(pageText: "Page only")])
        let files = try CollectionExport(item, scope: .complete).markdownRecords(includeProperties: true)
        let text = String(decoding: try XCTUnwrap(files.first).data, as: UTF8.self)
        XCTAssertTrue(text.contains("properties: []\nfieldTypes: []"))
        XCTAssertTrue(text.contains("# Record 1\n\nPage only"))
        XCTAssertEqual(text.components(separatedBy: "Page only").count, 2)
        XCTAssertThrowsError(try CollectionExport(item, scope: .view(item.views[0].id)))
    }

    func testFrontmatterIdentifiesCompleteRecordsAndOnlyVisibleFieldTypes() throws {
        let title = CollectionField(name: "Name", kind: .text)
        let date = CollectionField(name: "Due", kind: .date)
        let hidden = CollectionField(name: "Private", kind: .checkbox)
        var config = CollectionViewConfiguration()
        config.presentation.hidden = [hidden.id]
        let view = CollectionSavedView(configuration: config)
        var item = VeritasCollection(name: "List", fields: [title, date, hidden], records: (0..<2).map { _ in
            CollectionRecord(values: [title.id: .text("Same"), date.id: .date(year: 2024, month: 2, day: 29)])
        }, views: [view])
        let visible = try CollectionExport(item, scope: .view(view.id)).markdownRecords(includeProperties: true)
        for file in visible {
            let text = String(decoding: file.data, as: UTF8.self)
            XCTAssertTrue(text.contains("fieldTypes: [\"text\",\"date\"]\n"))
            XCTAssertFalse(text.contains("checkbox"))
            XCTAssertFalse(text.contains("recordID:"))
        }
        let first = item.records[0].id.uuidString
        item.records.reverse()
        let complete = try CollectionExport(item, scope: .complete)
        let files = try complete.markdownRecords(includeProperties: true)
        let output = String(decoding: files[1].data, as: UTF8.self)
        XCTAssertTrue(output.contains("recordID: \"" + first + "\""))
        XCTAssertTrue(output.contains("fieldTypes: [\"text\",\"date\",\"checkbox\"]"))
        let plain = try complete.markdownRecords(includeProperties: false)
        XCTAssertFalse(String(decoding: plain[1].data, as: UTF8.self).contains(first))
    }

    func testIndividualRecordFilesKeepFrontmatterScopedAndRoundTripLiteralValues() throws {
        let field = CollectionField(name: "Name: title", kind: .text)
        let hidden = CollectionField(name: "Private", kind: .text)
        var config = CollectionViewConfiguration()
        config.presentation.hidden = [hidden.id]
        let view = CollectionSavedView(configuration: config)
        let value = "Δ: \"text\"\r\n---\n中文\u{2028}end"
        let item = VeritasCollection(name: "List", fields: [field, hidden], records: (0..<2).map { _ in
            CollectionRecord(values: [field.id: .text(value), hidden.id: .text("private-value")], pageText: "private-body")
        }, views: [view])
        let output = try CollectionExport(item, scope: .view(view.id))
        let files = try output.markdownRecords(includeProperties: true)
        XCTAssertEqual(files.map(\.filename), ["Record-0001.md", "Record-0002.md"])
        let first = String(decoding: try XCTUnwrap(files.first).data, as: UTF8.self)
        XCTAssertFalse(first.contains("private-"))
        let line = first.components(separatedBy: "\n")[1]
        XCTAssertTrue(line.hasPrefix("properties: "))
        let properties = try JSONDecoder().decode([[String: String]].self, from: Data(line.dropFirst(12).utf8))
        XCTAssertEqual(properties, [["name": field.name, "value": value]])
        let noHeader = try output.markdownRecords(includeProperties: false)
        XCTAssertTrue(String(decoding: try XCTUnwrap(noHeader.first).data, as: UTF8.self).hasPrefix("# "))
        let all = try CollectionExport(item, scope: .complete).markdownRecords(includeProperties: true)
        let full = String(decoding: try XCTUnwrap(all.first).data, as: UTF8.self)
        XCTAssertTrue(full.contains("private-value"))
        XCTAssertTrue(full.contains("private-body"))
    }

    func testKanbanExportAppliesHiddenAndUnassignedLanesBeforeDeduplication() throws {
        let hidden = CollectionChoice(name: "A"), open = CollectionChoice(name: "B")
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [hidden, open])
        let name = CollectionField(name: "Name", kind: .text)
        var config = CollectionViewConfiguration()
        config.grouping = .init(tags.id)
        config.presentation.hidden = [tags.id]
        config.docsHiddenLanes = [hidden.id]
        config.docsHideUnassignedLane = true
        let view = CollectionSavedView(name: "Board", layout: .kanban, configuration: config)
        let records = [
            CollectionRecord(values: [name.id: .text("Mira"), tags.id: .multipleChoice([hidden.id])]),
            CollectionRecord(values: [name.id: .text("Blue"), tags.id: .multipleChoice([hidden.id, open.id])],
                             pageText: "BODY6"),
            CollectionRecord(values: [name.id: .text("Unassigned")])
        ]
        var item = VeritasCollection(name: "Board", fields: [name, tags], records: records, views: [view])
        let saved = try CollectionExport(item, scope: .view(view.id))
        XCTAssertEqual(saved.rows, [["Blue"]])
        let csv = String(decoding: try saved.csv(), as: UTF8.self)
        let markdown = String(decoding: try saved.markdown(), as: UTF8.self)
        for output in [csv, markdown, try saved.readableText()] {
            XCTAssertEqual(output.components(separatedBy: "Blue").count, 2)
            for secret in ["Mira", "BODY6", "Unassigned"] { XCTAssertFalse(output.contains(secret)) }
        }
        item.views[0].configuration.docsHiddenLanes = [hidden.id, open.id]
        XCTAssertTrue(try CollectionExport(item, scope: .view(view.id)).rows.isEmpty)
        XCTAssertEqual(try CollectionExport(item, scope: .complete).rows.count, 3)
        XCTAssertTrue(try CollectionExport(item, scope: .complete).readableText().contains("BODY6"))
    }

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
