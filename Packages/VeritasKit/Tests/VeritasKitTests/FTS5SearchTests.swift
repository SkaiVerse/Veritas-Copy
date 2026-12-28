import XCTest
import DocumentModel
@testable import SearchCore

final class FTS5SearchTests: XCTestCase {
    func testPrivateBoardSourcesFilterReplaceAndRouteEqualTextByRevision() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try SQLiteFTS5Index(databaseURL: dir.appendingPathComponent("boards.sqlite3"))
        let boards = ["a", "b"].map { DocsPrivateBoard(title: "Echo", payloadFilename: $0 + ".json") }
        let blocks = boards.map { TextBlock(content: .whiteboard($0.id)) }
        var note = VeritasDocument(title: "Parent", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        note.docsPrivateBoards = boards
        note.textBlocks = blocks
        XCTAssertFalse(TextBlockSearch.terms(in: note, includePrivateBoards: false).contains("Echo"))
        for type in ["typed", "handwriting"] {
            let snippets = boards.map { board in
                RecognizedPageSnippet(text: "Echo", normalizedRect: RectD(x: 0, y: 0, width: 1, height: 1),
                                      sourceType: RecognizedPageSnippet.boardSource(type, board))
            }
            try index.replaceNoteSourceType(noteID: note.id, noteTitle: note.title, sourceType: type,
                                            pageSnippets: [(pageIndex: 0, snippets: snippets)])
        }
        for type in ["typed", "handwriting"] {
            XCTAssertTrue(try index.search(query: "Parent", sourceTypes: [type]).isEmpty)
            XCTAssertTrue(try index.search(query: "Parent Echo", sourceTypes: [type]).isEmpty)
            XCTAssertTrue(try index.search(query: "Parnet", sourceTypes: [type]).isEmpty)
            XCTAssertNil(TextBlockSearch.destination(in: note, matched: "Table Echo", query: "Echo",
                                                     allowLegacyBoardFallback: false))
            let hits = try index.search(query: "Echo", sourceTypes: [type])
            XCTAssertEqual(hits.count, 2)
            XCTAssertEqual(Set(hits.compactMap(\.privateBoardID)), Set(boards.map(\.id)))
            for hit in hits {
                XCTAssertEqual(hit.sourceType, type)
                XCTAssertEqual(hit.noteID, note.id)
                let id = try XCTUnwrap(hit.privateBoardID)
                let revision = try XCTUnwrap(hit.privateBoardRevision)
                let position = try XCTUnwrap(boards.firstIndex { $0.id == id })
                XCTAssertEqual(TextBlockSearch.destination(in: note, boardID: id, revision: revision)?.blockID,
                               blocks[position].id)
                XCTAssertNil(TextBlockSearch.destination(in: note, boardID: id, revision: revision + 1))
            }
            try index.replaceNoteSourceType(noteID: note.id, noteTitle: note.title, sourceType: type, pageSnippets: [])
            XCTAssertTrue(try index.search(query: "Echo", sourceTypes: [type]).isEmpty)
        }
        note.textBlocks = []
        XCTAssertNil(TextBlockSearch.destination(in: note, boardID: boards[0].id, revision: 1))
    }

    func testHandwritingFTS5BoundingBoxSearchAndFuzzyMatch() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dbURL = tmpDir.appendingPathComponent("test_fts5.sqlite3")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let index = try SQLiteFTS5Index(databaseURL: dbURL)
        let noteID = UUID()
        try index.replacePageIndex(
            noteID: noteID,
            noteTitle: "Physics Lecture",
            pageIndex: 2,
            snippets: [
                RecognizedPageSnippet(
                    text: "Thermodynamics Entropy Equations",
                    normalizedRect: RectD(x: 0.12, y: 0.34, width: 0.45, height: 0.08),
                    sourceType: "handwriting"
                )
            ]
        )

        // Prefix search
        let prefixHits = try index.search(query: "Thermo")
        XCTAssertEqual(prefixHits.count, 1)
        XCTAssertEqual(prefixHits[0].noteID, noteID)
        XCTAssertEqual(prefixHits[0].pageIndex, 2)
        XCTAssertEqual(prefixHits[0].normalizedRect.x, 0.12, accuracy: 1e-6)
        XCTAssertEqual(prefixHits[0].normalizedRect.y, 0.34, accuracy: 1e-6)

        // Partial / fuzzy character drop match
        let fuzzyHits = try index.search(query: "Entpy")
        XCTAssertEqual(fuzzyHits.count, 1)
        XCTAssertEqual(fuzzyHits[0].pageIndex, 2)

        // Missing unrelated words must return zero hits (no spurious `%c%h%...` LIKE matches)
        let missHits = try index.search(query: "teq")
        XCTAssertTrue(missHits.isEmpty)
        let missLong = try index.search(query: "Thermostatics")
        XCTAssertTrue(missLong.isEmpty)
    }
}
