import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DeepSeekExportParentTitleTests: XCTestCase {
    func testHiddenScopeUsesNeutralParentAndVisibleScopeUsesRealTitle() throws {
        let text = "Root\nChild\nBody"
        var doc = VeritasDocument(title: "Handout", layoutMode: .textDocument, richBodyPlainText: text)
        doc.textBlocks = [TextBlock(), TextBlock(kind: .page, depth: 0), TextBlock(depth: 1)]
        let snapshot = try DocsCapture.snapshot(doc)
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snapshot, route: DocsPageRoute()))
        var options = DocsExportOptions(scope: .wholeDocument, format: .markdown, showTitle: false)
        let headers = source.fragments(options, includeSubpages: true).compactMap { fragment -> (String, String?)? in
            guard case .pageSectionHeader(_, let title, _, let parentTitle, _, _) = fragment else { return nil }
            return (title, parentTitle)
        }
        XCTAssertEqual(headers.map { $0.0 }, ["Child"])
        XCTAssertEqual(headers.first?.1, "Parent")
        options.showTitle = true
        let shown = source.fragments(options, includeSubpages: true).compactMap { fragment -> (String, String?)? in
            guard case .pageSectionHeader(_, let title, _, let parentTitle, _, _) = fragment else { return nil }
            return (title, parentTitle)
        }
        XCTAssertEqual(shown.first?.1, "Handout")
    }
}
