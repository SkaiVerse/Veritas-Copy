import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsWritingRetrievalTests: XCTestCase {
    func testLiteralOptionsAndComposedBoundaries() {
        var options = DocsFindOptions()
        let source = "Café cafe CAFETERIA cafe_1 🎨 .*"
        XCTAssertEqual(options.ranges(in: source, query: "cafe").count, 4)
        XCTAssertEqual(options.ranges(in: source, query: ".*").count, 1)
        options.wholeWords = true
        XCTAssertEqual(options.ranges(in: source, query: "cafe").count, 2)
        options.matchAccents = true
        XCTAssertEqual(options.ranges(in: source, query: "cafe").count, 1)
        options.matchCase = true
        XCTAssertFalse(options.contains("Cafe", in: source))
        XCTAssertTrue(options.contains("Café", in: "Cafe\u{301}"))
        XCTAssertFalse(options.contains("👩", in: "👩‍🚀"))
    }

    func testPageScopeOwnsTitleAndSectionButExcludesNestedAndSiblingPages() {
        let blocks = [TextBlock(), TextBlock(kind: .page), TextBlock(kind: .section, depth: 1),
                      TextBlock(depth: 2), TextBlock(kind: .page, depth: 1), TextBlock(depth: 2),
                      TextBlock(kind: .page), TextBlock(depth: 1)]
        let text = Array(repeating: "Tag", count: blocks.count).joined(separator: "\n")
        let index = TextBlockIndex(text, saved: blocks)
        let scoped = DocsFindOptions(pageOnly: true)
        XCTAssertEqual(scoped.rows(in: index, page: nil), Set([0]))
        XCTAssertEqual(scoped.rows(in: index, page: blocks[1].id), Set([1, 2, 3]))
        XCTAssertEqual(scoped.rows(in: index, page: blocks[4].id), Set([4, 5]))
        XCTAssertEqual(scoped.rows(in: index, page: UUID()), Set<Int>())
        XCTAssertEqual(scoped.ranges(in: text, query: "tag", index: index, page: blocks[6].id).count, 2)
        XCTAssertTrue(scoped.ranges(in: text, query: "tag\ntag", index: index, page: nil).isEmpty)
        XCTAssertEqual(DocsFindOptions().ranges(in: text, query: "tag", index: index).count, 8)
    }

    @MainActor
    func testDuplicatePathsMoveAndNavigationOnlySources() {
        var doc = VeritasDocument(title: "Target", layoutMode: .textDocument)
        let left = TextBlock(kind: .page), right = TextBlock(kind: .page)
        let a = TextBlock(depth: 1), b = TextBlock(depth: 1, content: .code(.swift, "let target = 1"))
        func find(_ blocks: [TextBlock], page: UUID?) -> [DocsInspectorFindHit] {
            doc.textBlocks = blocks
            doc.richBodyPlainText = "Same\nTarget\nSame\nCode"
            return DocsInspectorProjection.findWithLimit(query: "target", document: doc, snapshot: nil,
                attachments: [], limit: 250, options: .init(pageOnly: page != nil), page: page).hits
        }
        let hits = find([left, a, right, b], page: nil)
        XCTAssertEqual(hits.count, 3)
        XCTAssertEqual(Set(hits.compactMap(\.blockID)), Set([a.id, b.id]))
        XCTAssertEqual(Set(hits.map(\.ancestorLabel)).count, 3)
        XCTAssertEqual(find([left, a, right, b], page: right.id).map(\.blockID), [b.id])
        XCTAssertEqual(find([right, a, left, b], page: right.id).map(\.blockID), [a.id])
    }

    @MainActor
    func testRecordTextURLAndPageUseSameOptions() {
        let record = CollectionRecord(values: [UUID(): .text("Résumé"), UUID(): .url("https://example.org")],
                                      pageText: "Notes")
        for query in ["resume", "example.org", "notes"] {
            XCTAssertTrue(DocsFindRecords.matches(record, fields: [], query: query, options: .init()))
        }
        XCTAssertFalse(DocsFindRecords.matches(record, fields: [], query: "resume", options: .init(matchAccents: true)))
    }

    func testSavedStyleRoundTripPreservesTargetPhotosAndExplicitTemplate() throws {
        var styles = DocsSavedStyles()
        var draft = DocsPageDraft(VeritasDocument(layoutMode: .textDocument))
        draft.style.face = .mono
        draft.style.separatorStyle = .wavy
        draft.style.coverFilename = "private.jpg"
        draft.style.coverDescription = "private"
        draft.style.backdropKind = .image
        draft.style.backdropFilename = "private.png"
        XCTAssertFalse(styles.name(" ", draft: draft, rename: nil))
        XCTAssertTrue(styles.name(" Work ", draft: draft, rename: nil))
        XCTAssertFalse(styles.name("work", draft: draft, rename: nil))
        let id = try XCTUnwrap(styles.items.first?.id)
        XCTAssertTrue(styles.name("Studio", draft: draft, rename: id))
        styles.defaultID = id
        let data = try JSONEncoder().encode(styles)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private"))
        XCTAssertNil(DocsSavedStyles.read(Data([1, 2])))
        let decoded = try XCTUnwrap(DocsSavedStyles.read(data))
        let item = try XCTUnwrap(decoded.items.first)
        XCTAssertEqual(item.name, "Studio")
        var blank = VeritasDocument(layoutMode: .textDocument)
        decoded.applyDefault(to: &blank)
        XCTAssertEqual(blank.textPageStyle?.separatorStyle, .wavy)
        XCTAssertNil(blank.textPageStyle?.coverFilename)
        blank.textPageStyle?.face = .serif
        decoded.applyDefault(to: &blank)
        XCTAssertEqual(blank.textPageStyle?.face, .serif)
        draft.style.coverFilename = "target.jpg"
        draft.style.coverPosition = 0.85
        draft.style.backdropFilename = "target.png"
        item.apply(to: &draft)
        XCTAssertEqual(draft.style.coverFilename, "target.jpg")
        XCTAssertEqual(draft.style.coverPosition, 0.85)
        XCTAssertEqual(draft.style.backdropFilename, "target.png")
        draft.resetToOriginal()
        XCTAssertNil(draft.style.coverFilename)
        XCTAssertEqual(draft.style.face, .system)
    }

    func testLayoutInheritanceAndDeleteStayLocal() throws {
        var styles = DocsSavedStyles()
        var draft = DocsPageDraft(VeritasDocument(layoutMode: .textDocument))
        draft.style.wide = true
        draft.style.textColorHex = "#FF0000"
        XCTAssertTrue(styles.name("Wide", draft: draft, rename: nil))
        let id = try XCTUnwrap(styles.items.first?.id)
        let owner = UUID(), parent = UUID(), child = UUID()
        styles.defaultID = id
        styles.set(id, document: owner, page: parent)
        XCTAssertNil(styles.selected(document: UUID(), path: [parent]))
        let inherited = try XCTUnwrap(styles.selected(document: owner, path: [parent, child]))
        XCTAssertTrue(inherited.layout(over: nil).wide)
        XCTAssertNil(inherited.layout(over: nil).textColorHex)
        draft.style.wide = false
        XCTAssertTrue(styles.name("Narrow", draft: draft, rename: nil))
        styles.set(styles.items.last?.id, document: owner, page: child)
        XCTAssertEqual(styles.selected(document: owner, path: [parent, child])?.name, "Narrow")
        styles.set(nil, document: owner, page: child)
        XCTAssertEqual(styles.selected(document: owner, path: [parent, child])?.name, "Wide")
        styles.delete(id)
        XCTAssertNil(styles.defaultID)
        XCTAssertNil(styles.selected(document: owner, path: [parent, child]))
    }

    func testExactTitleTiersIncludeComposedCharacters() {
        for count in [49, 50, 51, 99, 100, 101] {
            let title = String(repeating: "e\u{301}", count: count)
            XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: title, compact: false),
                           count <= 50 ? 40 : count <= 100 ? 30 : 24)
            XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: title, compact: true),
                           count <= 50 ? 32 : count <= 100 ? 26 : 21)
            XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: title),
                           count <= 50 ? .bold : count <= 100 ? .semibold : .medium)
        }
    }

    func testTechnicalWritingKeepsUnsupportedSource() throws {
        let source = "graph TD\nA --> B\n\u{60}\u{60}\u{60}"
        for language in TextBlockContent.Language.allCases {
            let sample = TextBlockContent.code(language, source)
            let value = try JSONDecoder().decode(TextBlockContent.self, from: JSONEncoder().encode(sample))
            XCTAssertEqual(value.source, source)
            XCTAssertTrue(value.markdown.contains("\n" + source + "\n"))
            XCTAssertTrue(value.markdown.hasPrefix(String(repeating: "\u{60}", count: 4)))
        }
        let literal = "\\notSupported{x}"
        XCTAssertThrowsError(try TextEquation.parse(literal))
        XCTAssertEqual(TextBlockContent.equation(literal).markdown, "$$\n" + literal + "\n$$")
        XCTAssertNoThrow(try TextEquation.parse("x^2"))
    }
}
