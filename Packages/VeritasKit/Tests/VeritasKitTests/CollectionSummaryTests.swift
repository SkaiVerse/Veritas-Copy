import XCTest
@testable import DocumentModel

final class CollectionSummaryTests: XCTestCase {
    typealias Op = CollectionSummary.Operation
    typealias Result = CollectionSummary.Result
    private let number = CollectionField(name: "Amount", kind: .number)
    private let text = CollectionField(name: "Title", kind: .text)
    private let check = CollectionField(name: "Done", kind: .checkbox)
    private let date = CollectionField(name: "Day", kind: .date)

    private func check(_ field: CollectionField, _ values: [CollectionValue?], _ expected: [Op: Result],
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let rows = values.map { value in CollectionRecord(values: value.map { [field.id: $0] } ?? [:]) }
        let item = VeritasCollection(name: "Test", fields: [field], records: rows)
        try item.validate()
        for (op, result) in expected {
            var config = CollectionViewConfiguration()
            config.summaries = [.init(field.id, op)]
            let output = try CollectionViewEvaluator.evaluate(item, configuration: config)
            XCTAssertEqual(output.summaries[field.id], result, "\(op)", file: file, line: line)
        }
    }

    // CL-55, CL-56
    func testPresenceAndCheckboxDenominators() throws {
        try check(text, [nil, .text(""), .text("A"), .text("A")], [
            .total: .count(4), .populated: .count(3), .empty: .count(1), .unique: .count(2),
            .emptyPercent: .fraction(0.25), .populatedPercent: .fraction(0.75)])
        try check(check, [.checkbox(false), .checkbox(true), .checkbox(true), nil], [
            .checked: .count(2), .unchecked: .count(1), .checkedPercent: .fraction(0.5),
            .uncheckedPercent: .fraction(0.25), .unique: .count(2)])
        try check(check, [], [.populatedPercent: .unavailable, .emptyPercent: .unavailable,
                               .checkedPercent: .unavailable, .uncheckedPercent: .unavailable, .checked: .count(0)])
        let a = CollectionRelation(collectionID: UUID(), recordID: UUID())
        let b = CollectionRelation(collectionID: UUID(), recordID: UUID())
        try check(.init(name: "Links", kind: .relation), [.relation([a,b]), .relation([b,a])], [.unique: .count(1)])
        let x = CollectionChoice(name: "A"), y = CollectionChoice(name: "B")
        try check(.init(name: "Tags", kind: .multipleChoice, choices: [x,y]),
                  [.multipleChoice([x.id,y.id]), .multipleChoice([y.id,x.id])], [.unique: .count(1)])
        try check(.init(name: "Web", kind: .url), [.url("https://example.org"), nil], [.populated: .count(1)])
        try check(.init(name: "One", kind: .singleChoice, choices: [x]), [.singleChoice(x.id)], [.unique: .count(1)])
    }

    // CL-57
    func testNumericAndEmptyScopes() throws {
        try check(number, [.number(-4), .number(0), nil, .number(10), .number(2)], [
            .minimum: .number(-4), .maximum: .number(10), .sum: .number(8), .mean: .number(2),
            .median: .number(1), .spread: .number(14), .populated: .count(4)])
        try check(number, [.number(5), .number(3), .number(-4)], [.median: .number(3)])
        try check(number, [nil], [.sum: .number(0), .mean: .unavailable, .median: .unavailable,
                                  .minimum: .unavailable, .maximum: .unavailable, .spread: .unavailable])
        let large = Double.greatestFiniteMagnitude
        try check(number, [.number(large), .number(large)], [
            .sum: .unavailable, .mean: .number(large), .median: .number(large)])
        try check(number, [.number(-large), .number(large)], [.spread: .unavailable, .median: .number(0)])
        try check(number, [.number(1e20), .number(1), .number(-1e20)], [.sum: .number(1)])
    }

    // CL-58
    func testCivilDateSpans() throws {
        let first = CollectionValue.date(year: 2024, month: 2, day: 28)
        let last = CollectionValue.date(year: 2024, month: 3, day: 27)
        try check(date, [last, nil, first], [.earliest: .day(first), .latest: .day(last), .days: .count(28), .months: .count(0)])
        try check(date, [first, .date(year: 2025, month: 2, day: 28)], [.days: .count(366), .months: .count(12)])
        try check(date, [], [.earliest: .unavailable, .months: .unavailable])
    }

    // CL-59, CL-61
    func testUniqueScopeBeforeGroupingAndHiddenFields() throws {
        let x = CollectionChoice(name: "A"), y = CollectionChoice(name: "B")
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [x,y])
        let rows = (0..<5000).map { i in
            CollectionRecord(values: [number.id: .number(Double(i % 2)), tags.id: .multipleChoice([x.id,y.id])])
        }
        let item = VeritasCollection(name: "Dense", fields: [number,tags], records: rows)
        var config = CollectionViewConfiguration()
        config.filters = [.init(number.id,.equals,.number(0))]
        config.grouping = .init(tags.id)
        config.summaries = [.init(number.id,.sum), .init(tags.id,.total,scope: .all)]
        for layout in [CollectionSavedView.Layout.table,.gallery,.kanban] {
            let result = try CollectionViewEvaluator.evaluate(item, view: .init(layout: layout, configuration: config))
            XCTAssertEqual(result.count, 2500)
            XCTAssertEqual(result.summaries, [number.id: .number(0), tags.id: .count(5000)])
        }
        config.summaries = [.init(number.id,.total), .init(tags.id,.unique)]
        config.presentation.hidden = [tags.id]
        XCTAssertEqual(try CollectionViewEvaluator.evaluate(item, configuration: config).summaries, [number.id: .count(2500)])
        config.filters = [.init(number.id,.equals,.number(4))]
        XCTAssertEqual(try CollectionViewEvaluator.evaluate(item, configuration: config).summaries, [number.id: .count(0)])
    }

    // CL-60
    func testSummarySchemaAndValidation() throws {
        var item = VeritasCollection(name: "View", fields: [number])
        item.views[0].configuration.summaries = [.init(number.id,.sum)]
        XCTAssertEqual(item.schemaVersion, 4)
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: data), item)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for version in [1,2,3,5] {
            raw["schemaVersion"] = version
            XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: JSONSerialization.data(withJSONObject: raw)))
        }
        for rules: [CollectionSummary] in [[.init(number.id,.latest)], [.init(UUID(),.total)],
                                            [.init(number.id,.sum), .init(number.id,.mean)]] {
            item.views[0].configuration.summaries = rules
            XCTAssertThrowsError(try item.validate())
        }
        item.views[0].configuration.summaries = []
        XCTAssertEqual(item.schemaVersion, 1)
    }
}
