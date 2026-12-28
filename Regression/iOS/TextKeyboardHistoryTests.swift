import XCTest
import UIKit
import DocumentModel
@testable import Veritas

/// Use a real responder chain even for explicit, cached selector delivery.
@MainActor
func mountDocsKeyboard(_ active: WordUndoTextView, peer: WordUndoTextView? = nil) throws -> @MainActor () -> Void {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = try XCTUnwrap(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
    let previous = scene.windows.first { $0.isKeyWindow }
    let window = UIWindow(windowScene: scene)
    let host = UIViewController()
    window.rootViewController = host
    active.frame = CGRect(x: 0, y: 0, width: 240, height: 180)
    host.view.addSubview(active)
    if let peer {
        peer.frame = CGRect(x: 250, y: 0, width: 240, height: 180)
        host.view.addSubview(peer)
    }
    window.makeKeyAndVisible()
    XCTAssertTrue(active.becomeFirstResponder())
    XCTAssertTrue(active.isFirstResponder)
    return {
        window.endEditing(true)
        window.isHidden = true
        window.rootViewController = nil
        previous?.makeKey()
    }
}

final class TextKeyboardHistoryTests: XCTestCase {
    @MainActor
    func testKeyboardCommandsUseOnlyTheReceivingView() throws {
        let left = WordUndoTextView()
        let right = WordUndoTextView()
        let restore = try mountDocsKeyboard(right, peer: left)
        defer { restore() }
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
        let restore = try mountDocsKeyboard(view)
        defer { restore() }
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

    @MainActor
    func testPhase11CachedKeysFollowResponderAcrossPaneSwitch() throws {
        let body = WordUndoTextView()
        let other = WordUndoTextView()
        let restore = try mountDocsKeyboard(body, peer: other)
        defer { restore() }
        var events = [String]()
        body.onShortcut = { events.append($0.rawValue) }
        body.onHardwareUndo = { events.append("undo") }
        body.onHardwareRedo = { events.append("redo") }
        body.closeFloatingRail = { events.append("rail") }
        other.onHardwareUndo = { XCTFail("Misrouted undo") }
        let keys = try XCTUnwrap(body.keyCommands)
        let task = try XCTUnwrap(keys.first { $0.discoverabilityTitle == TextNoteShortcut.task.title })
        let undo = try XCTUnwrap(keys.first { $0.input == "z" && $0.modifierFlags == .command })
        let redo = try XCTUnwrap(keys.first { $0.input == "y" && $0.modifierFlags == .command })
        let rail = try XCTUnwrap(keys.first { $0.input == UIKeyCommand.inputEscape })
        for owner in [other, body] {
            XCTAssertTrue(owner.becomeFirstResponder())
            XCTAssertEqual(body.isFirstResponder, owner === body)
            for key in [task, undo, redo, rail] {
                XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: body, from: key, for: nil))
            }
            XCTAssertEqual(events, owner === body ? [TextNoteShortcut.task.rawValue, "undo", "redo", "rail"] : [])
        }
        body.insertText("K")
        XCTAssertEqual(body.text, "K")
        XCTAssertEqual(other.text, "")
    }

    @MainActor
    func testPhase11SlashAndFocusEscapeRespectCompositionAndInterruption() throws {
        let body = WordUndoTextView()
        let peer = WordUndoTextView()
        let restore = try mountDocsKeyboard(body, peer: peer)
        defer { restore() }
        var events = [String]()
        body.writingFocus = true
        body.onShortcut = { if $0 == .focus { events.append("focus") } }
        body.onSlashMoveSelection = { events.append(String($0)) }
        body.onSlashConfirm = { events.append("enter") }
        body.onSlashDismiss = { events.append("dismiss") }
        let escape = try XCTUnwrap(body.keyCommands?.first { $0.input == UIKeyCommand.inputEscape })
        body.isSlashMenuOpen = true
        let slash = try [UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow, "\r", UIKeyCommand.inputEscape].map { input in
            try XCTUnwrap(body.keyCommands?.first { $0.input == input && $0.modifierFlags.isEmpty })
        }
        @MainActor func dispatch(_ keys: [UIKeyCommand]) throws {
            for key in keys {
                XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: body, from: key, for: nil))
            }
        }
        XCTAssertTrue(peer.becomeFirstResponder())
        try dispatch(slash)
        body.isSlashMenuOpen = false
        try dispatch([escape])
        XCTAssertTrue(events.isEmpty)
        XCTAssertTrue(body.becomeFirstResponder())
        body.isSlashMenuOpen = true
        body.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertNotNil(body.markedTextRange)
        try dispatch(slash + [escape])
        XCTAssertTrue(events.isEmpty)
        body.unmarkText()
        try dispatch([escape] + slash)
        XCTAssertEqual(events, ["1", "-1", "enter", "dismiss"])
        body.isSlashMenuOpen = false
        try dispatch(slash + [escape])
        XCTAssertEqual(events, ["1", "-1", "enter", "dismiss", "focus"])
    }
}
