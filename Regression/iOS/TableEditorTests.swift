import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class TableEditorTests: XCTestCase {
    @MainActor
    func testEqualsStartsDraftWithoutWritingOrPushingUndo() {
        var starts = 0, edits = 0
        let editor = TableCellTextEditorView(text: .constant(""), fontSize: 15, isBold: false,
            textColor: .label, textAlignment: .left, onStartFormula: { starts += 1 },
            onBeginFirstEdit: { edits += 1 }, onNavigate: { _ in })
        let coordinator = editor.makeCoordinator()
        let field = TableCellUITextView(frame: .zero, textContainer: nil)
        let start = NSRange(location: 0, length: 0)
        XCTAssertFalse(coordinator.textView(field, shouldChangeTextIn: start, replacementText: "="))
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: start, replacementText: "=A1"))
        field.text = "old"
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: start, replacementText: "="))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(edits, 0)
        XCTAssertEqual(field.text, "old")
    }
}
