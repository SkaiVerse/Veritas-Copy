import XCTest
@testable import DocumentModel

final class DocsMediaAndLinksTests: XCTestCase {
    func testLegacyImageObjectDecodesWithNilDocsMetadata() throws {
        let id = UUID()
        let json = """
        {
          "id": "\(id.uuidString)",
          "assetFilename": "abc123.png",
          "rect": { "x": 10, "y": 20, "width": 200, "height": 150 }
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(VeritasImageObject.self, from: json)
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.assetFilename, "abc123.png")
        XCTAssertNil(decoded.displayFit)
        XCTAssertNil(decoded.displaySize)
        XCTAssertNil(decoded.markupFilename)
        XCTAssertNil(decoded.caption)
    }

    func testImageObjectRoundTripsDocsMetadataAndMarkupFilename() throws {
        var img = VeritasImageObject(
            assetFilename: "original.png",
            rect: RectD(x: 0, y: 0, width: 320, height: 240)
        )
        img.displayFit = .fit
        img.displaySize = .large
        img.markupFilename = "deadbeef.pkdrawing"
        img.caption = "Field diagram"

        let data = try JSONEncoder().encode(img)
        let decoded = try JSONDecoder().decode(VeritasImageObject.self, from: data)
        XCTAssertEqual(decoded.assetFilename, "original.png")
        XCTAssertEqual(decoded.displayFit, .fit)
        XCTAssertEqual(decoded.displaySize, .large)
        XCTAssertEqual(decoded.markupFilename, "deadbeef.pkdrawing")
        XCTAssertEqual(decoded.caption, "Field diagram")
    }

    func testDocsFileAttachmentFormattingAndSizeValidation() throws {
        let pdf = DocsFileAttachment(
            assetFilename: "111.pdf",
            displayName: "Notes.pdf",
            fileExtension: "PDF",
            byteCount: 953 * 1024
        )
        XCTAssertEqual(pdf.fileExtension, "pdf")
        XCTAssertEqual(pdf.typeLabel, "PDF Document")
        XCTAssertEqual(pdf.systemImage, "doc.richtext")
        XCTAssertEqual(pdf.humanReadableSize, "953.0 KB")

        XCTAssertNil(DocsMediaValidation.validateAttachmentSize(bytes: 1024))
        XCTAssertNotNil(DocsMediaValidation.validateAttachmentSize(bytes: 300 * 1024 * 1024))

        let encoded = try JSONEncoder().encode(pdf)
        let decoded = try JSONDecoder().decode(DocsFileAttachment.self, from: encoded)
        XCTAssertEqual(decoded.displayName, "Notes.pdf")
        XCTAssertEqual(decoded.assetFilename, "111.pdf")
    }

    func testRichLinkCardValidationOfflineDefaultsAndHTMLParsing() throws {
        XCTAssertNil(DocsMediaValidation.safeExternalURL(from: "javascript:alert(1)"))
        XCTAssertNil(DocsMediaValidation.safeExternalURL(from: "file:///etc/passwd"))
        XCTAssertNotNil(DocsMediaValidation.safeExternalURL(from: "https://www.example.com/article"))

        let card = DocsRichLinkCard(urlString: "https://www.example.com/article", displayStyle: .card)
        XCTAssertEqual(card.hostLabel, "example.com")
        XCTAssertEqual(card.displayTitle, "example.com")
        XCTAssertTrue(card.isOfflineOnly)

        let html = """
        <html><head>
        <meta property="og:title" content="Deep &amp; Clear" />
        <meta name="description" content="A concise note." />
        </head></html>
        """
        XCTAssertEqual(DocsMediaValidation.extractHTMLTitle(from: html), "Deep & Clear")
        XCTAssertEqual(DocsMediaValidation.extractHTMLDescription(from: html), "A concise note.")

        let data = try JSONEncoder().encode(card)
        let decoded = try JSONDecoder().decode(DocsRichLinkCard.self, from: data)
        XCTAssertEqual(decoded.displayStyle, .card)
        XCTAssertEqual(decoded.urlString, card.urlString)
    }

    func testVeritasDocumentRoundTripsOptionalDocsMediaArrays() throws {
        var doc = VeritasDocument(title: "Media", layoutMode: .textDocument, richBodyPlainText: "Body")
        doc.docsFiles = [DocsFileAttachment(assetFilename: "f.docx", displayName: "Page 1.docx", fileExtension: "docx", byteCount: 275 * 1024)]
        doc.docsLinkCards = [DocsRichLinkCard(urlString: "https://example.org", title: "Example", displayStyle: .small)]

        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: data)
        XCTAssertEqual(decoded.docsFiles?.count, 1)
        XCTAssertEqual(decoded.docsFiles?.first?.displayName, "Page 1.docx")
        XCTAssertEqual(decoded.docsLinkCards?.count, 1)
        XCTAssertEqual(decoded.docsLinkCards?.first?.displayStyle, .small)
    }
}
