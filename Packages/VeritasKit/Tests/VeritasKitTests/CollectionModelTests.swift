import XCTest
import DocumentModel

final class CollectionModelTests: XCTestCase {
    // CL-01, CL-02
    func testTypedValuesFollowIdentityAcrossRenamesAndReordering() throws {
        let status = CollectionChoice(name: "Open")
        let tags = [CollectionChoice(name: "A"), CollectionChoice(name: "B")]
        let fields = [
            CollectionField(name: "Title", kind: .text),
            CollectionField(name: "Pages", kind: .number),
            CollectionField(name: "Due", kind: .date),
            CollectionField(name: "Done", kind: .checkbox),
            CollectionField(name: "Web", kind: .url),
            CollectionField(name: "Status", kind: .singleChoice, choices: [status]),
            CollectionField(name: "Tags", kind: .multipleChoice, choices: tags),
            CollectionField(name: "Links", kind: .relation)
        ]
        let values: [CollectionValue] = [
            .text(""), .number(0), .date(year: 2000, month: 2, day: 29), .checkbox(false),
            .url("https://example.org/item?q=2"), .singleChoice(status.id), .multipleChoice(tags.map(\.id)),
            .relation([CollectionRelation(collectionID: UUID(), recordID: UUID())])
        ]
        let record = CollectionRecord(values: Dictionary(uniqueKeysWithValues: zip(fields.map(\.id), values)))
        let blank = CollectionRecord()
        var item = VeritasCollection(name: "Books", fields: fields, records: [record, blank])
        let originalView = try XCTUnwrap(item.views.first)
        XCTAssertEqual(originalView.layout, .table)
        item.views.insert(CollectionSavedView(name: "Other"), at: 0)
        item.views[1].name = "Renamed"
        item.fields[6].choices[0].name = "First"
        item.fields[6].choices.reverse()
        item.fields[0].name = "Book"
        item.fields.reverse()
        item.records.reverse()
        let data = try JSONEncoder().encode(item)
        let restored = try JSONDecoder().decode(VeritasCollection.self, from: data)
        XCTAssertEqual(item, restored)
        XCTAssertEqual(restored.records, [blank, record])
        XCTAssertEqual(restored.fields.last?.id, fields[0].id)
        XCTAssertEqual(restored.fields[1].choices.last?.id, tags[0].id)
        XCTAssertEqual(restored.views.last?.id, originalView.id)
    }

    // CL-03, CL-09. Handwritten minimal legacy input, independent of the current encoder.
    func testLegacyNotesAndIndependentPlacementsAcrossLayouts() throws {
        for layout in CanvasLayoutMode.allCases {
            let json = """
            {"id":"84643E58-2A25-4770-A78A-D7A55C15EA0F","title":"Before","createdAt":0,"modifiedAt":0,
             "layoutMode":"\(layout.rawValue)","paperSize":"letter","paperPattern":"blank","paperColor":"white","pages":[]}
            """
            var doc = try JSONDecoder().decode(VeritasDocument.self, from: Data(json.utf8))
            XCTAssertEqual(doc.layoutMode, layout)
            XCTAssertTrue(doc.collectionReferences.isEmpty)
            let legacyData = try JSONEncoder().encode(doc)
            XCTAssertFalse(String(decoding: legacyData, as: UTF8.self).contains("collectionReferences"))
            let reference = CollectionReference(collectionID: UUID(), viewID: UUID())
            try doc.setCollectionReferences([reference])
            XCTAssertThrowsError(try doc.setCollectionReferences([reference, reference]))
            var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 80))
            table.cells[0].text = "4"
            table.cells[1].text = "=A1*3"
            table.cells[1].isFormula = true
            table.cells[2].text = "=A1"
            doc.tables = [table]

            let data = try JSONEncoder().encode(doc)
            var copy = try JSONDecoder().decode(VeritasDocument.self, from: data)
            XCTAssertEqual(copy.collectionReferences, [reference])
            copy.renewIdentityForCopy()
            XCTAssertNotEqual(copy.id, doc.id)
            let placement = try XCTUnwrap(copy.collectionReferences.first)
            XCTAssertNotEqual(placement.id, reference.id)
            XCTAssertEqual(placement.collectionID, reference.collectionID)
            XCTAssertEqual(placement.viewID, reference.viewID)
            XCTAssertEqual(doc.collectionReferences, [reference])
            XCTAssertEqual(copy.tables, [table])
            let results = TableCalculation(copy.tables[0])
            XCTAssertEqual(results.display(table.cells[1]), "12")
            XCTAssertEqual(results.display(table.cells[2]), "=A1")
        }
    }

    // CL-05
    func testDuplicateRemapsCyclesAndChoicesWithoutRewritingExternalTargets() throws {
        let id = UUID(), first = UUID(), second = UUID(), absent = UUID()
        let single = CollectionField(name: "Status", kind: .singleChoice, choices: [.init(name: "A")])
        let multi = CollectionField(name: "Tags", kind: .multipleChoice, choices: [.init(name: "B")])
        let links = CollectionField(name: "Related", kind: .relation)
        let external = CollectionRelation(collectionID: UUID(), recordID: first)
        let original = VeritasCollection(id: id, name: "Source", fields: [single, multi, links], records: [
            CollectionRecord(id: first, values: [
                single.id: .singleChoice(single.choices[0].id), multi.id: .multipleChoice([multi.choices[0].id]),
                links.id: .relation([.init(collectionID: id, recordID: second), external,
                                     .init(collectionID: id, recordID: absent)])
            ]),
            CollectionRecord(id: second, values: [links.id: .relation([.init(collectionID: id, recordID: first)])])
        ])
        let copy = try original.duplicate(named: "Copy")
        try copy.validate()
        XCTAssertNotEqual(original.id, copy.id)
        XCTAssertNotEqual(original.revision, copy.revision)
        XCTAssertNotEqual(original.views[0].id, copy.views[0].id)
        XCTAssertTrue(Set(original.fields.map(\.id)).isDisjoint(with: copy.fields.map(\.id)))
        XCTAssertTrue(Set(original.records.map(\.id)).isDisjoint(with: copy.records.map(\.id)))
        for i in 0...1 { XCTAssertNotEqual(original.fields[i].choices[0].id, copy.fields[i].choices[0].id) }
        let values = copy.records[0].values
        XCTAssertEqual(values[copy.fields[0].id], .singleChoice(copy.fields[0].choices[0].id))
        XCTAssertEqual(values[copy.fields[1].id], .multipleChoice([copy.fields[1].choices[0].id]))
        XCTAssertEqual(values[copy.fields[2].id], .relation([
            .init(collectionID: copy.id, recordID: copy.records[1].id), external,
            .init(collectionID: copy.id, recordID: absent)
        ]))
        XCTAssertEqual(copy.records[1].values[copy.fields[2].id],
                       .relation([.init(collectionID: copy.id, recordID: copy.records[0].id)]))
    }

    // CL-08. Two values claiming the same field must never silently collapse on decode.
    func testRejectRepeatedFieldInStoredRecord() throws {
        let field = CollectionField(name: "Title", kind: .text)
        let record = CollectionRecord(values: [field.id: .text("First")])
        let encoded = try JSONEncoder().encode(record)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let entries = try XCTUnwrap(object["values"] as? [Any])
        object["values"] = entries + entries
        let damaged = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(CollectionRecord.self, from: damaged)) {
            XCTAssertEqual($0 as? CollectionValidationError, .duplicateID(field.id))
        }
    }

    // CL-08
    func testRejectInvalidValuesAndDuplicateIdentities() throws {
        let option = CollectionChoice(name: "A")
        let target = CollectionRelation(collectionID: UUID(), recordID: UUID())
        let cases: [(CollectionField.Kind, CollectionValue)] = [
            (.text, .number(10)), (.number, .number(.nan)), (.number, .number(.infinity)),
            (.date, .date(year: 1900, month: 2, day: 29)), (.date, .date(year: 2024, month: 13, day: 1)),
            (.date, .date(year: 2025, month: 4, day: 31)), (.url, .url("https://")),
            (.url, .url("https://example.org:99999")), (.url, .url("relative/path")), (.url, .url("https://bad host/path")),
            (.singleChoice, .singleChoice(UUID())), (.multipleChoice, .multipleChoice([UUID()])),
            (.multipleChoice, .multipleChoice([option.id, option.id])), (.relation, .relation([target, target]))
        ]
        for (kind, value) in cases {
            let choices = kind == .multipleChoice || kind == .singleChoice ? [option] : []
            let field = CollectionField(name: "Invalid", kind: kind, choices: choices)
            let record = CollectionRecord(values: [field.id: value])
            let item = VeritasCollection(name: "Test", fields: [field], records: [record])
            XCTAssertThrowsError(try item.validate()) {
                XCTAssertEqual($0 as? CollectionValidationError, .invalidValue(record: record.id, field: field.id))
            }
        }
        let field = CollectionField(name: "Type", kind: .singleChoice, choices: [option])
        let record = CollectionRecord(), view = CollectionSavedView()
        for item in [
            VeritasCollection(name: "Fields", fields: [field, field]),
            VeritasCollection(name: "Records", records: [record, record]),
            VeritasCollection(name: "Views", views: [view, view]),
            VeritasCollection(name: "No view", views: []),
            VeritasCollection(name: "Orphan", records: [.init(values: [UUID(): .checkbox(true)])]),
            VeritasCollection(name: "Options", fields: [.init(name: "X", kind: .text, choices: [option])]),
            VeritasCollection(name: "Options", fields: [.init(name: "X", kind: .singleChoice, choices: [option, option])])
        ] {
            XCTAssertThrowsError(try item.validate())
            XCTAssertThrowsError(try item.duplicate(named: "Copy"))
            let raw = try JSONEncoder().encode(item)
            XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: raw))
        }
    }
}
