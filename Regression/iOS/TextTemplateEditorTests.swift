import UIKit
import XCTest
import DocumentModel
@testable import Veritas

final class TextTemplateEditorTests: XCTestCase {
    @MainActor
    func testWeeklyReviewCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("weekly-review", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("weekly-review", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#E05263")
        XCTAssertTrue(example.richBodyPlainText.contains("anthology"))
        XCTAssertFalse(blank.richBodyPlainText.contains("anthology"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 3)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testReadingLogCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("reading-log", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("reading-log", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#3C8DAD")
        XCTAssertTrue(example.richBodyPlainText.contains("estuary walk"))
        XCTAssertFalse(blank.richBodyPlainText.contains("estuary walk"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 1)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testDailyPlanCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("daily-plan", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("daily-plan", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#337D92")
        XCTAssertTrue(example.richBodyPlainText.contains("field guide"))
        XCTAssertFalse(blank.richBodyPlainText.contains("field guide"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testProjectTrackerCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("project-tracker", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("project-tracker", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#4A68B1")
        XCTAssertTrue(example.richBodyPlainText.contains("tool library"))
        XCTAssertFalse(blank.richBodyPlainText.contains("tool library"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testTripPlannerCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("trip-planner", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("trip-planner", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#087875")
        XCTAssertTrue(example.richBodyPlainText.contains("coast by rail"))
        XCTAssertFalse(blank.richBodyPlainText.contains("coast by rail"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 3)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testPortfolioCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("portfolio", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("portfolio", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#995649")
        XCTAssertTrue(example.richBodyPlainText.contains("bus stop"))
        XCTAssertFalse(blank.richBodyPlainText.contains("bus stop"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 1)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testHouseholdListCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("household-list", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("household-list", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#946424")
        XCTAssertTrue(example.richBodyPlainText.contains("refill jars"))
        XCTAssertFalse(blank.richBodyPlainText.contains("refill jars"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 1)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testPersonalJournalCopiesKeepExamplesSeparate() throws {
        let blank = try XCTUnwrap(DocsTemplateBuilder.workflow("personal-journal", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("personal-journal", filled: true))
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#98526B")
        XCTAssertTrue(example.richBodyPlainText.contains("footbridge"))
        XCTAssertFalse(blank.richBodyPlainText.contains("footbridge"))
        XCTAssertTrue(Set(sample.rows(filled: false).map(\.id)).isDisjoint(with: sample.rows(filled: true).map(\.id)))
        for note in [blank, example] {
            let rows = TextTaskRow.rows(in: note)
            XCTAssertEqual(rows.count, 0)
            XCTAssertTrue(rows.allSatisfy { $0.details.reminder == nil })
            XCTAssertEqual(note.tables.count, 0)
            XCTAssertEqual(TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks).blocks, note.textBlocks)
        }
    }

    @MainActor
    func testMeetingDecisionsHaveOwnersAndIndependentActions() throws {
        let empty = try XCTUnwrap(DocsTemplateBuilder.workflow("meeting-notes", filled: false))
        let example = try XCTUnwrap(DocsTemplateBuilder.workflow("meeting-notes", filled: true))
        XCTAssertEqual(empty.tables.first?.cell(row: 1, col: 1).text, "")
        XCTAssertEqual(example.tables.first?.cell(row: 1, col: 1).text, "Isha")
        XCTAssertEqual(TextTaskRow.rows(in: example).count, 2)
        XCTAssertEqual(TextTaskRow.rows(in: empty).count, 2)
        XCTAssertFalse(empty.richBodyPlainText.contains("Isha"))
        XCTAssertNotEqual(empty.textBlocks?.first?.id, example.textBlocks?.first?.id)
        XCTAssertTrue(TextBlockIndex.valid(try XCTUnwrap(example.textBlocks)))
    }

    @MainActor
    func testModernBudgetRecalculatesAfterAnEditAndHasACleanBlankStart() throws {
        let sample = TextTemplatePreset.expenseReview(filled: true)
        let blank = TextTemplatePreset.expenseReview(filled: false)
        var table = try XCTUnwrap(sample.tables.first)
        let original = TableCalculation(table)
        XCTAssertEqual(original.value(at: TableAddress(4, 1)), .number(180))
        XCTAssertEqual(original.value(at: TableAddress(4, 2)), .number(170))
        XCTAssertEqual(original.value(at: TableAddress(4, 3)), .number(10))
        XCTAssertEqual(original.value(at: TableAddress(2, 3)), .number(-8))
        table.cells[6].text = "90"
        let edited = TableCalculation(table, previous: original)
        XCTAssertEqual(edited.value(at: TableAddress(4, 2)), .number(188))
        XCTAssertEqual(edited.value(at: TableAddress(4, 3)), .number(-8))
        let empty = try XCTUnwrap(blank.tables.first)
        XCTAssertEqual(TableCalculation(empty).value(at: TableAddress(4, 3)), .number(0))
        XCTAssertEqual(empty.cell(row: 1, col: 0).text, "")
        XCTAssertNotEqual(empty.id, table.id)
        XCTAssertEqual(TextTemplatePreset.expenses.document.tables.first?.cells.last?.text, "=SUM(B2:B4)")
    }

    @MainActor
    func testRevisionWeekUsesCivilDatesAndNeverSchedulesAnAlert() throws {
        let start = try JSONDecoder().decode(TextNoteDay.self, from: Data(#""2028-02-27""#.utf8))
        let example = TextTemplatePreset.revisionWeek(filled: true, start: start)
        let blank = TextTemplatePreset.revision.document
        let table = try XCTUnwrap(example.tables.first)
        XCTAssertEqual(table.rows, 8)
        XCTAssertEqual(table.cell(row: 3, col: 0).text, "2028-02-29")
        XCTAssertEqual(table.cell(row: 7, col: 0).text, "2028-03-04")
        XCTAssertEqual(blank.tables.first?.cell(row: 3, col: 0).text, "")
        for source in [example, blank] {
            let daily = try DailyNoteWorkflow.make(day: start, subject: nil, paper: .white,
                                                   narrow: false, template: source)
            let checks = TextTaskRow.rows(in: daily)
            XCTAssertEqual(checks.count, 3)
            XCTAssertTrue(checks.allSatisfy { $0.details == TextBlockTask() && !$0.completed })
            XCTAssertNotEqual(daily.tables.first?.id, source.tables.first?.id)
            XCTAssertNil(source.dailyDate)
            XCTAssertEqual(daily.dailyDate, start)
        }
    }

    @MainActor
    func testLabReportHasAnIndependentBlankGridAndIllustrativeResults() throws {
        let blank = TextTemplatePreset.lab.document
        let example = TextTemplatePreset.labReport(filled: true)
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#2E6BE6")
        for filled in [false, true] {
            let note = sample.source(filled: filled)
            let index = TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks)
            XCTAssertEqual(index.blocks, note.textBlocks)
            XCTAssertTrue(TextTaskRow.rows(in: note).isEmpty)
            let row = try XCTUnwrap(sample.rows(filled: filled).first { !$0.tables.isEmpty })
            XCTAssertEqual(row.depth, 2)
            let table = try XCTUnwrap(row.tables.first)
            XCTAssertTrue(table.hasHeaderRow)
            XCTAssertEqual(table.cell(row: 1, col: 1).text, filled ? "10.0" : "")
            XCTAssertEqual(table.cell(row: 2, col: 2).isFormula == true, filled)
            XCTAssertTrue(note.richBodyPlainText.contains("Evidence and limits"))
        }
        XCTAssertNotEqual(blank.tables.first?.id, example.tables.first?.id)
        XCTAssertFalse(blank.richBodyPlainText.contains("pendulum"))
    }

    @MainActor
    func testPersonalPreviewRejectsAnEditedOrRetiredSource() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        var doc = TextTemplatePreset.expenses.document
        doc.isContentTemplate = true
        try store.saveDocument(doc)
        let shown = try await TextNoteLibrary.preview(doc.id, store: store)
        let accepted = try await TextNoteLibrary.template(doc.id, store: store, expected: shown)
        XCTAssertEqual(accepted, shown)
        doc.tables[0].cells[2].text = "Later change"
        try store.saveDocument(doc)
        do {
            _ = try await TextNoteLibrary.template(doc.id, store: store, expected: shown)
            XCTFail("A changed table requires a new preview")
        } catch TextBlockError.stale { }
        doc.isContentTemplate = nil
        try store.saveDocument(doc)
        do {
            _ = try await TextNoteLibrary.preview(doc.id, store: store)
            XCTFail("A retired template must not open")
        } catch TextBlockError.stale { }
    }

    @MainActor
    func testTemplatePreviewPinsTheActualSourceAndAnchorsFormulaRows() throws {
        let blank = TextTemplatePreset.expenses.document
        var example = TextTemplatePreset.expenses.document
        example.tables[0].cells[2].text = "Travel"
        let sample = DocsTemplateSample(document: blank, example: example, accent: "#123456")
        XCTAssertEqual(sample.source(filled: false).id, blank.id)
        XCTAssertEqual(sample.source(filled: true).id, example.id)
        let rows = sample.rows(filled: true)
        XCTAssertEqual(rows.map(\.id), example.textBlocks?.map(\.id))
        let first = try XCTUnwrap(rows.flatMap(\.tables).first)
        XCTAssertEqual(first.id, example.tables[0].id)
        XCTAssertEqual(first.cells[2].text, "Travel")
        XCTAssertEqual(first.cells.last?.text, "=SUM(B2:B4)")
        XCTAssertNotEqual(sample.source(filled: false).tables[0].cells[2].text, "Travel")
    }

    @MainActor
    func testAllPresetsRoundTripAtCursor() throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "AB")
        let target = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex("AB"),
                                       rich: NSAttributedString(string: "AB"), caret: 1)
        for preset in TextTemplatePreset.allCases {
            let source = preset.document
            let inserted = try TextBlockRTF.insert(source, at: target, into: note, dark: true, width: 300)
            XCTAssertEqual(inserted.note.richBodyPlainText, "A\n" + source.richBodyPlainText + "\nB")
            XCTAssertEqual(inserted.note.textBlocks?[1].id, inserted.first)
            let rtf = try NSAttributedString(data: XCTUnwrap(inserted.note.richBodyRTFData),
                                             options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil)
            XCTAssertEqual(rtf.string, inserted.note.richBodyPlainText)
            if preset == .expenses {
                XCTAssertEqual(inserted.note.tables.first?.cells.last?.text, "=SUM(B2:B4)")
                XCTAssertNotEqual(inserted.note.tables.first?.id, source.tables.first?.id)
            }
        }
        XCTAssertThrowsError(try TextBlockRTF.insert(TextTemplatePreset.lab.document, at: target,
                                                      into: VeritasDocument(layoutMode: .textDocument), dark: false, width: 300))
    }
}
