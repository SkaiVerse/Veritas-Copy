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
        let partial = Data(#"{"face":"future","coverPosition":2,"coverFilename":"../bad.jpg","backdropFilename":"a/b.png","textColorHex":"zzz","documentColorHex":"112233","backdropKind":"future"}"#.utf8)
        let style = try decoder.decode(TextPageStyle.self, from: partial)
        XCTAssertEqual(style.face, .system)
        XCTAssertEqual(style.spacing, .regular)
        XCTAssertEqual(style.coverPosition, 1)
        XCTAssertTrue(style.showTitle)
        XCTAssertFalse(style.wide)
        XCTAssertNil(style.coverFilename)
        XCTAssertNil(style.backdropFilename)
        XCTAssertNil(style.textColorHex)
        XCTAssertEqual(style.documentColorHex, "#112233")
        XCTAssertNil(style.backdropKind)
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

    func test8M1BentoFieldsRoundTripRoundedFaceAndBackdropRemap() throws {
        var note = VeritasDocument(title: "Styled", layoutMode: .textDocument, richBodyPlainText: "Body")
        var style = TextPageStyle()
        style.face = .rounded
        style.textColorHex = "#1B3323"
        style.documentColorHex = "#F3FAF4"
        style.backdropKind = .image
        style.backdropPrimaryHex = "#CDE8D3"
        style.backdropSecondaryHex = "#9ED0AC"
        style.backdropFilename = "bg-old.jpg"
        style.backdropBlur = true
        style.backdropEffect = .faded
        style.separatorStyle = .loop
        style.presetID = "meadow"
        note.textPageStyle = style

        let encoded = try JSONEncoder().encode(note)
        var decoded = try JSONDecoder().decode(VeritasDocument.self, from: encoded)
        XCTAssertEqual(decoded.textPageStyle, style)
        XCTAssertEqual(decoded.textPageStyle?.face, .rounded)
        XCTAssertEqual(decoded.textPageStyle?.separatorStyle, .loop)
        XCTAssertEqual(decoded.textPageStyle?.backdropEffect, .faded)
        XCTAssertEqual(decoded.textPageStyle?.backdropBlur, true)

        decoded.remapTextCover(["bg-old.jpg": "bg-sha.jpg"])
        XCTAssertEqual(decoded.textPageStyle?.backdropFilename, "bg-sha.jpg")
        XCTAssertNil(decoded.textPageStyle?.coverFilename)
    }

    func testHexNormalizationRejectsMalformedStrings() {
        XCTAssertEqual(TextPageStyle.normalizedHex("a1b2c3"), "#A1B2C3")
        XCTAssertEqual(TextPageStyle.normalizedHex(" #00ff99 "), "#00FF99")
        XCTAssertNil(TextPageStyle.normalizedHex("#FFF"))
        XCTAssertNil(TextPageStyle.normalizedHex("#GGGGGG"))
        XCTAssertNil(TextPageStyle.normalizedHex(""))
        XCTAssertNil(TextPageStyle.normalizedHex(nil))
        XCTAssertNil(TextPageStyle.sanitizedFilename("../secret.png"))
        XCTAssertNil(TextPageStyle.sanitizedFilename("sub/file.png"))
        XCTAssertEqual(TextPageStyle.sanitizedFilename("abc123.png"), "abc123.png")
    }
}
