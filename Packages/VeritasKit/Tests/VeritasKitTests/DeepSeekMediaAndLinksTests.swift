import XCTest
@testable import DocumentModel

final class DeepSeekMediaAndLinksTests: XCTestCase {
    func testHTMLMetadataDecodesBasicEntitiesInOnePass() {
        let escapedTitle = "<meta property='og:title' content='A &amp;lt; B'>"
        XCTAssertEqual(DocsMediaValidation.extractHTMLTitle(from: escapedTitle), "A &lt; B")
        let mixedTitle = "<meta property='og:title' content='Deep &amp; Clear &lt;ok&gt; &quot;Q&quot;'>"
        XCTAssertEqual(DocsMediaValidation.extractHTMLTitle(from: mixedTitle), "Deep & Clear <ok> \"Q\"")
        let description = "<meta name='description' content='It&#39;s &apos;fine&apos; &nbsp;&amp;'>"
        XCTAssertEqual(DocsMediaValidation.extractHTMLDescription(from: description), "It's 'fine'  &")
        let plainTitle = "<title>A &amp;lt; B</title>"
        XCTAssertEqual(DocsMediaValidation.extractHTMLTitle(from: plainTitle), "A &lt; B")
        let unknown = "<meta property='og:title' content='Unknown &bogus; kept'>"
        XCTAssertEqual(DocsMediaValidation.extractHTMLTitle(from: unknown), "Unknown &bogus; kept")
        let emoji = "<meta property='og:title' content='🌊 &amp; 🧪'>"
        XCTAssertEqual(DocsMediaValidation.extractHTMLTitle(from: emoji), "🌊 & 🧪")
    }

    func testSafeExternalURLMatchesWordLinkPolicyForCredentialsAndLength() {
        XCTAssertNotNil(DocsMediaValidation.safeExternalURL(from: "https://www.example.com/article"))
        XCTAssertNil(DocsMediaValidation.safeExternalURL(from: "https://user:pass@example.com/secret"))
        XCTAssertNil(DocsMediaValidation.safeExternalURL(from: "https://user@example.com/path"))
        XCTAssertNil(DocsMediaValidation.safeExternalURL(from: "https://example.com/" + String(repeating: "a", count: 8200)))
        let card = DocsRichLinkCard(urlString: "https://user:pass@example.com/secret")
        XCTAssertNil(card.validURL)
        XCTAssertEqual(card.hostLabel, "example.com")
        XCTAssertFalse(card.displayTitle.contains("user:pass"))
        XCTAssertEqual(DocsRichLinkCard(urlString: "broken").hostLabel, "Link")
    }

    func testInvalidLegacyLinkIsRetainedButExcludedFromBothExportPaths() throws {
        let invalid = DocsRichLinkCard(urlString: "https://user:pass@example.com/secret")
        let valid = DocsRichLinkCard(urlString: "https://example.com/allowed")
        var doc = VeritasDocument(title: "Test", layoutMode: .textDocument, richBodyPlainText: "Body")
        doc.docsLinkCards = [invalid, valid]
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown)
        let markdown = DocsExportBuilder.buildMarkdown(title: doc.title, body: "Body", document: doc, options: options)
        let html = DocsExportBuilder.buildHTML(title: doc.title, body: "Body", document: doc, options: options)
        for output in [markdown, html] {
            XCTAssertFalse(output.contains("user:pass"))
            XCTAssertTrue(output.contains(valid.urlString))
        }
        for structured in [false, true] {
            doc.textBlocks = structured ? [TextBlock()] : nil
            let plan = DocsExportPlan.build(document: doc, title: doc.title, body: "Body", scope: .wholeDocument)
            let links = plan.fragments.compactMap { fragment -> String? in
                guard case .linkCard(let card) = fragment else { return nil }
                return card.urlString
            }
            XCTAssertEqual(links, [valid.urlString])
        }
        let decoded = try JSONDecoder().decode(DocsRichLinkCard.self, from: JSONEncoder().encode(invalid))
        XCTAssertEqual(decoded.urlString, invalid.urlString)
    }
}
