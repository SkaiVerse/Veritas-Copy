import Foundation
import XCTest
import DocumentModel

final class TextPageStyleTests: XCTestCase {
    func testLegacyDocumentsAndPartialStyles() throws {
        let note = VeritasDocument(title: "Before", layoutMode: .textDocument, richBodyPlainText: "Before")
        let data = try JSONEncoder().encode(note)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("textPageStyle"))
        let decoder = JSONDecoder()
        XCTAssertNil(try decoder.decode(VeritasDocument.self, from: data).textPageStyle)
        let partial = Data(#"{"face":"future","coverPosition":2,"coverFilename":"../bad.jpg"}"#.utf8)
        let style = try decoder.decode(TextPageStyle.self, from: partial)
        XCTAssertEqual(style.face, .system)
        XCTAssertEqual(style.spacing, .regular)
        XCTAssertEqual(style.coverPosition, 1)
        XCTAssertTrue(style.showTitle)
        XCTAssertFalse(style.wide)
        XCTAssertNil(style.coverFilename)
    }

    func testPageRoundTripAndRemapPreserveIndependentLibraryCover() throws {
        var note = VeritasDocument(title: "Journal", layoutMode: .textDocument, richBodyPlainText: "Hello")
        note.coverSpec = VeritasCoverSpec(customImageFilename: "book.jpg")
        var style = TextPageStyle()
        style.face = .serif
        style.spacing = .relaxed
        style.showTitle = false
        style.wide = true
        style.coverPosition = 0.25
        style.coverDescription = "A cliff"
        style.coverFilename = "header.jpg"
        note.textPageStyle = style
        let data = try JSONEncoder().encode(note)
        var restored = try JSONDecoder().decode(VeritasDocument.self, from: data)
        XCTAssertEqual(restored.textPageStyle, style)
        restored.remapTextCover(["header.jpg": "local.jpg", "book.jpg": "different.jpg"])
        XCTAssertEqual(restored.textPageStyle?.coverFilename, "local.jpg")
        XCTAssertEqual(restored.coverSpec, note.coverSpec)
        XCTAssertEqual(restored.richBodyPlainText, "Hello")
    }
}
