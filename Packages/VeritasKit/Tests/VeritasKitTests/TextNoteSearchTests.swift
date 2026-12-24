import XCTest
import DocumentModel
import SearchCore

final class TextNoteSearchTests: XCTestCase {
    func testTypedRowsRefreshAndPrivacy() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let fts = try SQLiteFTS5Index(databaseURL: url.appendingPathComponent("notes.sqlite"))
        var note = VeritasDocument(title: "Renamed", layoutMode: .textDocument,
                                   richBodyPlainText: "Code\nFormula\nBoard\n\nCopy")
        let code = TextBlockContent.code(.swift, "let orchidCount = 3")
        note.dailyDate = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2032-02-29\"".utf8))
        note.textBlocks = [TextBlock(content: code), TextBlock(content: .equation("\\sqrt{violet}")),
                           TextBlock(content: .whiteboard(UUID())), TextBlock(content: .pageBreak),
                           TextBlock(content: code)]
        func update() throws {
            let rows = TextBlockSearch.terms(in: note).map {
                RecognizedPageSnippet(text: $0, normalizedRect: RectD(x: 0, y: 0, width: 1, height: 1), sourceType: "typed")
            }
            try fts.replaceNoteSourceType(noteID: note.id, noteTitle: note.title, sourceType: "typed",
                                          pageSnippets: [(pageIndex: 0, snippets: rows)])
        }
        XCTAssertEqual(TextBlockSearch.terms(in: note), ["2032-02-29", code.source, "\\sqrt{violet}"])
        try update()
        try update()
        XCTAssertTrue(try fts.search(query: "orchid", sourceTypes: ["handwriting"]).isEmpty)
        XCTAssertEqual(try fts.search(query: "2032", sourceTypes: ["typed"]).count, 1)
        XCTAssertEqual(try fts.search(query: "violet", sourceTypes: ["typed"]).count, 1)
        let hits = try fts.search(query: "orchid", sourceTypes: ["typed"])
        XCTAssertEqual(hits.count, 1)
        let match = try XCTUnwrap(hits.first?.matchedText)
        XCTAssertEqual(TextBlockSearch.destination(in: note, matched: match, query: "orchid")?.blockID,
                       note.textBlocks?.first?.id)
        note.textBlocks?[0].content = nil
        XCTAssertEqual(TextBlockSearch.destination(in: note, matched: match, query: "orchid")?.blockID,
                       note.textBlocks?.last?.id)
        note.textBlocks?[4].content = nil
        try update()
        XCTAssertTrue(try fts.search(query: "orchid", sourceTypes: ["typed"]).isEmpty)
        XCTAssertNil(TextBlockSearch.destination(in: note, matched: match, query: "orchid"))
        note.deletedAt = Date()
        XCTAssertEqual(TextBlockSearch.terms(in: note), [])
    }

    func testRichBodyTaskAndLegacyFallback() {
        let body = "🎨 Title\n○ Résumé tomorrow"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        XCTAssertNil(TextBlockSearch.destination(in: note, matched: body, query: "resume"))
        note.textBlocks = [TextBlock(), TextBlock()]
        let target = TextBlockSearch.destination(in: note, matched: body, query: "resume")
        XCTAssertEqual(target?.blockID, TextTaskRow.rows(in: note).first?.blockID)
        XCTAssertNotNil(target)
        note.textBlocks?.removeLast()
        XCTAssertNil(TextBlockSearch.destination(in: note, matched: body, query: "resume"))
    }
}
