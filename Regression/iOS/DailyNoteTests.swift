import XCTest
import DocumentModel
@testable import Veritas

final class DailyNoteTests: XCTestCase {
    func testFocusDoesNotEnableReadingEdits() {
        XCTAssertTrue(TextDocViewMode.pageless.showsFocus(true))
        XCTAssertTrue(TextDocViewMode.pages.showsFocus(true))
        XCTAssertFalse(TextDocViewMode.reading.showsFocus(true))
        XCTAssertFalse(TextDocViewMode.pages.showsFocus(false))
    }

    @MainActor
    func testCreateAndReopenDatedTemplate() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let day = TextNoteDay(Date())
        let source = TextTemplatePreset.expenses.document
        let note = try DailyNoteWorkflow.make(day: day, subject: UUID(), paper: .dark, narrow: true, template: source)
        XCTAssertNotEqual(note.tables.first?.id, source.tables.first?.id)
        XCTAssertEqual(note.tables.first?.cells[9].text, "=SUM(B2:B4)")
        XCTAssertNotEqual(note.textBlocks?.first?.id, source.textBlocks?.first?.id)
        XCTAssertNil(note.isContentTemplate)
        XCTAssertEqual(note.dailyDate, day)
        try store.saveDocument(note)
        let loaded = try await DailyNoteWorkflow.load(note.id, day: day, store: store)
        XCTAssertEqual(loaded.tables, note.tables)
        XCTAssertEqual(loaded.dailyDate, day)
        let other = TextNoteDay(Date(timeIntervalSinceNow: 172800))
        do {
            _ = try await DailyNoteWorkflow.load(note.id, day: other, store: store)
            XCTFail("Opened the wrong day")
        } catch TextBlockError.stale { }
    }

    @MainActor
    func testBlankAndCustomSourcesStayIndependent() throws {
        let day = TextNoteDay(Date())
        let blank = try DailyNoteWorkflow.make(day: day, subject: nil, paper: .white, narrow: false, template: nil)
        XCTAssertTrue(blank.richBodyPlainText.isEmpty)
        var custom = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Example")
        custom.isContentTemplate = true
        custom.textBlocks = [TextBlock(content: .code(.swift, "let x = 3"))]
        let note = try DailyNoteWorkflow.make(day: day, subject: nil, paper: .white, narrow: false, template: custom)
        XCTAssertNil(note.isContentTemplate)
        XCTAssertEqual(note.textBlocks?.first?.content, custom.textBlocks?.first?.content)
        XCTAssertNil(custom.dailyDate)
        XCTAssertNotEqual(blank.id, note.id)
    }
}
