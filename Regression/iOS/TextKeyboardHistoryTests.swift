import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class TextKeyboardHistoryTests: XCTestCase {
    @MainActor
    func testKeyboardCommandsUseOnlyTheReceivingView() throws {
        let left = WordUndoTextView()
        let right = WordUndoTextView()
        var actions = [TextNoteShortcut]()
        left.onShortcut = { _ in XCTFail("Other pane acted") }
        right.onShortcut = { actions.append($0) }
        let keys = try XCTUnwrap(right.keyCommands)
        for item in TextNoteShortcut.allCases {
            let key = try XCTUnwrap(keys.first { $0.input == item.rawValue && $0.modifierFlags == [.command, .control] })
            XCTAssertEqual(key.discoverabilityTitle, item.title)
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: right, from: key, for: nil))
        }
        XCTAssertEqual(actions, TextNoteShortcut.allCases)
        right.isReadOnly = true
        let reading = try XCTUnwrap(right.keyCommands)
        for item in TextNoteShortcut.allCases {
            XCTAssertEqual(reading.contains { $0.discoverabilityTitle == item.title }, item.allowed(readOnly: true))
        }
        let task = try XCTUnwrap(keys.first { $0.discoverabilityTitle == TextNoteShortcut.task.title })
        _ = UIApplication.shared.sendAction(try XCTUnwrap(task.action), to: right, from: task, for: nil)
        XCTAssertEqual(actions.count, TextNoteShortcut.allCases.count)
    }

    @MainActor
    func testEscapeRespectsSlashAndFocus() throws {
        let view = WordUndoTextView()
        var focus = 0, dismiss = 0
        view.writingFocus = true
        view.onShortcut = { if $0 == .focus { focus += 1 } }
        view.onSlashDismiss = { dismiss += 1 }
        for slash in [true, false] {
            view.isSlashMenuOpen = slash
            let key = try XCTUnwrap(view.keyCommands?.first { $0.input == UIKeyCommand.inputEscape })
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: view, from: key, for: nil))
            XCTAssertEqual(focus, slash ? 0 : 1)
            XCTAssertEqual(dismiss, 1)
        }
    }

    @MainActor
    func testBranchClearsBothRedoKindsWithoutChangingOtherPane() throws {
        let bus = SplitPaneCommandBus()
        let a = VeritasDocument(layoutMode: .textDocument)
        let b = VeritasDocument(layoutMode: .textDocument)
        let snapshot = TextDocUndoSnapshot(attributedText: NSAttributedString(string: "Code"),
                                           selectedRange: NSRange(location: 2, length: 0), typingAttributes: [:],
                                           textBlocks: [TextBlock(content: .code(.swift, "let value = 1"))])
        for note in [a, b] {
            bus.saveTextDocUndo(for: note.id, history: .init(docUndoStack: [note], docRedoStack: [note],
                                docUndoTimeline: [.document], docRedoTimeline: [.text, .document],
                                textRedoStack: [snapshot]))
        }
        var saved = try XCTUnwrap(bus.restoreTextDocUndo(for: a.id))
        var redo = saved.textRedoStack
        TextDocSessionUndoHistory.discardRedo(documents: &saved.docRedoStack, timeline: &saved.docRedoTimeline) {
            redo.removeAll()
        }
        saved.textRedoStack = redo
        bus.saveTextDocUndo(for: a.id, history: saved)
        let current = try XCTUnwrap(bus.restoreTextDocUndo(for: a.id))
        XCTAssertTrue(current.docRedoTimeline.isEmpty && current.docRedoStack.isEmpty && current.textRedoStack.isEmpty)
        XCTAssertEqual(current.docUndoStack.first?.id, a.id)
        let other = try XCTUnwrap(bus.restoreTextDocUndo(for: b.id))
        XCTAssertEqual(other.docRedoStack.first?.id, b.id)
        XCTAssertEqual(other.textRedoStack.first?.textBlocks, snapshot.textBlocks)
        XCTAssertEqual(other.docRedoTimeline, [.text, .document])
    }

    @MainActor
    func testBlockLabelsExplainEmptyCards() {
        let blocks = [TextBlock(content: .pageBreak), TextBlock(content: .equation("x")),
                      TextBlock(content: .code(.swift, "let a = 1")), TextBlock()]
        let text = "\nEnergy\nSwift code\n"
        let snapshot = TextBlockSnapshot(noteID: UUID(), index: TextBlockIndex(text, saved: blocks),
                                         rich: NSAttributedString(string: text), caret: 0)
        XCTAssertEqual(blocks.indices.map { snapshot.label(at: $0) },
                       ["Page break", "Energy · Equation", "Swift code", "Empty paragraph"])
    }
}
