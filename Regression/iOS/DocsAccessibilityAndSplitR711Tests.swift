import XCTest
import DocumentModel
@testable import Veritas

final class DocsAccessibilityAndSplitR711Tests: XCTestCase {
    func testR711QuickTapRejectsStaggeredFiveFingerAndMovedChords() {
        var valid = DocsTapSequence()
        valid.begin(2, time: 1.00, valid: true)
        valid.begin(2, time: 1.05, valid: true)
        XCTAssertFalse(valid.end(2, time: 1.12))
        XCTAssertTrue(valid.end(2, time: 1.18))

        // Staggered arrival > 0.18s must reject.
        var staggered = DocsTapSequence()
        staggered.begin(2, time: 1.00, valid: true)
        staggered.begin(2, time: 1.25, valid: true)
        XCTAssertFalse(staggered.end(4, time: 1.30))

        // Five fingers must reject.
        var five = DocsTapSequence()
        five.begin(4, time: 1.00, valid: true)
        five.begin(1, time: 1.05, valid: true)
        XCTAssertFalse(five.end(5, time: 1.12))

        // Releasing before the 4th finger arrives must reject.
        var lifted = DocsTapSequence()
        lifted.begin(3, time: 1.00, valid: true)
        XCTAssertFalse(lifted.end(1, time: 1.05))
        lifted.begin(1, time: 1.06, valid: true)
        XCTAssertFalse(lifted.end(3, time: 1.12))

        // Exceeding 0.35s hold duration must reject.
        var slow = DocsTapSequence()
        slow.begin(4, time: 1.00, valid: true)
        XCTAssertFalse(slow.end(4, time: 1.40))

        // Interrupted sequence must reject.
        var interrupted = DocsTapSequence()
        interrupted.begin(4, time: 1.00, valid: true)
        interrupted.interrupt()
        XCTAssertFalse(interrupted.end(4, time: 1.10))
    }

    @MainActor
    func testR711NavigationTransactionRejectsStaleOwnerAndNeverMutatesPeer() throws {
        let primary = VeritasDocument(title: "DocA", layoutMode: .textDocument, richBodyPlainText: "A")
        let secondary = VeritasDocument(title: "CanvasB", layoutMode: .whiteboard)
        let target = VeritasDocument(title: "DocC", layoutMode: .textDocument, richBodyPlainText: "C")
        var published = false
        var savedIDs = [UUID]()

        // Stale validity check fails before flush/save/publish.
        XCTAssertThrowsError(try DocsNavigationTransaction.run(
            .replace(.primary, target.id),
            primary: primary.id,
            secondary: secondary.id,
            current: { $0 == .primary ? primary : secondary },
            load: { _ in target },
            valid: { false },
            flush: { _, _ in XCTFail("Should not flush on stale owner"); return true },
            save: { savedIDs.append($0.id) },
            publish: { _ in published = true }
        ))
        XCTAssertFalse(published)
        XCTAssertTrue(savedIDs.isEmpty)

        // Failed flush blocks save and publish so the peer pane stays untouched.
        XCTAssertThrowsError(try DocsNavigationTransaction.run(
            .replace(.primary, target.id),
            primary: primary.id,
            secondary: secondary.id,
            current: { $0 == .primary ? primary : secondary },
            load: { _ in target },
            valid: { true },
            flush: { role, _ in
                XCTAssertEqual(role, .primary)
                return false
            },
            save: { savedIDs.append($0.id) },
            publish: { _ in published = true }
        ))
        XCTAssertFalse(published)
        XCTAssertTrue(savedIDs.isEmpty)
    }

    func testR711RailLayoutDockedThresholdAndBounds() {
        let narrow = DocsRailLayout(paneWidth: 779)
        XCTAssertFalse(narrow.docked)
        XCTAssertEqual(narrow.inset, 0)
        XCTAssertEqual(narrow.width, 276)
        XCTAssertFalse(narrow.visible(open: true, focus: false, inserting: true))
        XCTAssertTrue(narrow.visible(open: true, focus: false, inserting: false))

        let exact = DocsRailLayout(paneWidth: 780)
        XCTAssertTrue(exact.docked)
        XCTAssertEqual(exact.inset, 276)
        XCTAssertTrue(exact.visible(open: true, focus: false, inserting: true))
        XCTAssertFalse(exact.visible(open: true, focus: true, inserting: false))

        let wide = DocsRailLayout(paneWidth: 781)
        XCTAssertTrue(wide.docked)
        XCTAssertEqual(wide.inset, 276)

        let tiny = DocsRailLayout(paneWidth: 20)
        XCTAssertEqual(tiny.width, 0)
    }
}
