import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsNavigationRailTests: XCTestCase {
    func testDockBelongsToTheRequestingPane() {
        for (width, inset) in [(779, 0), (780, 276), (781, 276)] {
            let layout = DocsRailLayout(paneWidth: CGFloat(width))
            XCTAssertEqual(layout.inset, CGFloat(inset))
            XCTAssertTrue(layout.visible(open: true, focus: false, inserting: false))
            XCTAssertEqual(layout.visible(open: true, focus: false, inserting: true), inset != 0)
            XCTAssertFalse(layout.visible(open: false, focus: false, inserting: false))
            XCTAssertFalse(layout.visible(open: true, focus: true, inserting: false))
        }
        XCTAssertEqual(DocsRailLayout(paneWidth: 280).width, 236)
    }

    func testFoldersTargetsTheInitiatingPaneAndNeverDuplicatesAnOpenDocument() {
        let left = UUID(), right = UUID(), other = UUID()
        XCTAssertEqual(DocsRailMode.allCases.map(\.title), ["Folders", "Documents", "Split"])
        XCTAssertEqual(DocsNavigationAction.browse(other, from: .secondary, primary: left, secondary: right),
                       .replace(.secondary, other))
        XCTAssertEqual(DocsNavigationAction.browse(left, from: .secondary, primary: left, secondary: right),
                       .focus(.primary))
        XCTAssertEqual(DocsNavigationAction.browse(right, from: .primary, primary: left, secondary: right),
                       .focus(.secondary))
    }

    @MainActor
    func testFailedReadFlushOrWriteCannotPublishOrDisplacePeer() async throws {
        enum Failure: Error { case read, flush, save }
        let left = VeritasDocument(layoutMode: .seamless)
        let right = VeritasDocument(layoutMode: .textDocument)
        let target = VeritasDocument(layoutMode: .textDocument)
        for failure in [Failure.read, .flush, .save] {
            var trace: [String] = []
            XCTAssertThrowsError(try DocsNavigationTransaction.run(
                .replace(.secondary, target.id), primary: left.id, secondary: right.id,
                current: { $0 == .primary ? left : right },
                load: { _ in
                    trace.append("load")
                    if failure == .read { throw failure }
                    return target
                }, flush: { side, doc in
                    XCTAssertEqual(side, .secondary)
                    XCTAssertEqual(doc.id, right.id)
                    trace.append("flush")
                    return failure != .flush
                }, save: { doc in
                    XCTAssertEqual(doc.id, right.id)
                    trace.append("save")
                    throw failure
                }, publish: { _ in XCTFail("A failed switch must stay on the outgoing document") }
            ))
            switch failure {
            case .read: XCTAssertEqual(trace, ["load"])
            case .flush: XCTAssertEqual(trace, ["load", "flush"])
            case .save: XCTAssertEqual(trace, ["load", "flush", "save"])
            }
        }
    }

    @MainActor
    func testRechecksOwnerAndSavesThePostFlushBinding() async throws {
        var source = VeritasDocument(layoutMode: .textDocument)
        let target = VeritasDocument(layoutMode: .textDocument)
        var events: [String] = []
        try DocsNavigationTransaction.run(
            .replace(.primary, target.id), primary: source.id, secondary: nil,
            current: { $0 == .primary ? source : nil },
            load: { _ in target },
            flush: { _, _ in source.title = "Last edit"; return true },
            save: { events.append($0.title) },
            publish: { events.append($0?.id.uuidString ?? "") }
        )
        XCTAssertEqual(events, ["Last edit", target.id.uuidString])
        XCTAssertThrowsError(try DocsNavigationTransaction.run(
            .replace(.primary, target.id), primary: source.id, secondary: nil,
            current: { $0 == .primary ? source : nil },
            load: { _ in target },
            flush: { _, _ in source = target; return true },
            save: { _ in XCTFail("Replaced pane") },
            publish: { _ in XCTFail("Invalid destination") }
        ))
    }

    @MainActor
    func testSplitSwapCloseAndFocusHaveDistinctWriteSets() async throws {
        let left = VeritasDocument(layoutMode: .textDocument)
        let right = VeritasDocument(layoutMode: .textDocument)
        let cases: [(DocsNavigationAction, [UUID])] = [
            (.focus(.secondary), []), (.swap, [left.id, right.id]), (.close, [right.id])
        ]
        for (action, expected) in cases {
            var saved: [UUID] = []
            var published = false
            try DocsNavigationTransaction.run(
                action, primary: left.id, secondary: right.id,
                current: { $0 == .primary ? left : right },
                load: { _ in XCTFail("Must use live notes"); return left },
                flush: { _, _ in true },
                save: { saved.append($0.id) },
                publish: { XCTAssertNil($0); published = true }
            )
            XCTAssertTrue(published)
            XCTAssertEqual(saved, expected)
        }
    }
}
