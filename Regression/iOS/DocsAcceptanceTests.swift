import XCTest
import SwiftUI
import UIKit
import PDFKit
import DocumentModel
@testable import Veritas

private struct PreviewProgress: ProgressViewStyle {
    let completed: XCTestExpectation

    func makeBody(configuration: Configuration) -> some View {
        ProgressView(configuration)
            .progressViewStyle(.circular)
            .onDisappear { completed.fulfill() }
    }
}

final class DocsAcceptanceTests: XCTestCase {
    @MainActor
    private func mount<V: View>(_ content: V, size: CGSize,
                                verify: (UIView) throws -> Void) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let container = UIViewController()
        let appeared = expectation(description: "Synthetic Docs fixture mounted")
        let host = UIHostingController(rootView: content.onAppear { appeared.fulfill() })
        window.rootViewController = container
        container.addChild(host)
        host.view.frame = CGRect(origin: .zero, size: size)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        wait(for: [appeared], timeout: 60)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try verify(host.view)
    }

    @MainActor
    private func capture(_ view: UIView, _ name: String) {
        // Only the local synthetic view, never the screen, status bar or app window.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var rendered = false
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            rendered = view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(rendered)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Docs-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func surfaces(_ view: UIView) -> [WordUndoTextView] {
        if let body = view as? WordUndoTextView { return [body] }
        return view.subviews.flatMap { surfaces($0) }
    }

    @MainActor
    private func withMode(_ mode: TextDocViewMode, classic: Bool = false, run: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let modeKey = "veritas.textDocViewMode", toolbarKey = "veritas.docs.classicToolbars"
        let zoomKey = "veritas.textDocZoom"
        let savedZoom = defaults.object(forKey: zoomKey)
        defaults.set(1.0, forKey: zoomKey)
        let savedMode = defaults.object(forKey: modeKey), savedToolbar = defaults.object(forKey: toolbarKey)
        defer {
            defaults.set(savedZoom, forKey: zoomKey)
            defaults.set(savedMode, forKey: modeKey)
            defaults.set(savedToolbar, forKey: toolbarKey)
        }
        mode.persist()
        defaults.set(classic, forKey: toolbarKey)
        try run()
    }

    @MainActor
    private func editor(_ note: VeritasDocument, root: URL, secondary: Bool = false,
                        binding: Binding<VeritasDocument>? = nil, observer: InsertionRun? = nil) -> TextDocumentEditorView {
        var editor = TextDocumentEditorView(
            document: binding ?? .constant(note), settings: .constant(VeritasSettings()),
            store: observer?.store ?? VeritasLibraryStore(rootDirectory: root), ocrIndexer: VisionOCRIndexer(),
            audioManager: AudioSyncManager(),
            palette: VeritasThemePalette.palette(for: secondary ? .coreDark : .coreLight),
            assetDirectory: root, hasNoteSwitcherTarget: true, onBack: {}, onToggleSwitcher: {},
            onSaveDocument: { _ in }, onOpenSettings: {}, onOpenTemplates: {}, onOpenAudioSheet: {},
            onInsertPhotoLibrary: {}, onInsertImageFile: {}, onScanDocument: nil,
            onExportPDF: {}, onExportVeritas: {}, isSplitSecondary: secondary,
            onSwapSplit: {}, onCloseSplit: {}
        )
        editor.insertionObserver = observer
        return editor
    }

    private func budget(anchor: Int) -> VeritasTableObject {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 58, width: 292, height: 222),
                                       rows: 5, columns: 2, placement: .anchored, anchorCharIndex: anchor)
        table.setHeaders(row: true, column: false)
        for (row, values) in [["Item", "Amount"], ["Train", "140"], ["Stay", "360"],
                              ["Ferry", "140"], ["Total", "=SUM(B2:B4)"]].enumerated() {
            for (col, text) in values.enumerated() {
                var cell = table.cell(row: row, col: col)
                cell.text = text
                if row == 4 && col == 1 { cell.isFormula = true }
                table.updateCell(cell)
            }
        }
        table.setNumberFormat(TableNumberFormat(.number, places: 2)) { $0 > 0 && $1 == 1 }
        table.applyDocsTrait(\.isBold, value: true, range: .axis(table, row: 4))
        return table
    }

    @MainActor
    func testSimultaneousDocsAtLargeTypeAndReading() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var left = VeritasDocument(title: "Travel budget", layoutMode: .textDocument,
                                   richBodyPlainText: "Field trip\nCheck receipts")
        left.tables = [budget(anchor: 0)]
        var right = VeritasDocument(title: "Field journal", layoutMode: .textDocument,
                                    richBodyPlainText: "Harbor 🌊\nCompare routes")
        right.paperColor = .dark
        for mode in [TextDocViewMode.pages, .reading] {
            try withMode(mode) {
                // Pages lays out the table on the sheet without writing that
                // presentation coordinate back to the document.
                let flowed = expectation(description: "TextKit resolved the live table frame")
                var resolved: CGRect?
                var current = left
                let binding = Binding<VeritasDocument>(get: { current }, set: { current = $0 })
                let directory = root.appendingPathComponent("left")
                let observer = InsertionRun(left, store: VeritasLibraryStore(rootDirectory: directory), secondary: false)
                observer.onLayout = { owner, frames in
                    guard owner == left.id, let frame = frames[left.tables[0].id], !frame.isEmpty else { return }
                    if resolved == nil { flowed.fulfill() }
                    resolved = frame
                }
                let pair = HStack(spacing: 1) {
                    editor(left, root: directory, binding: binding, observer: observer)
                        .environment(\.colorScheme, .light)
                    editor(right, root: root.appendingPathComponent("right"), secondary: true)
                        .environment(\.colorScheme, .dark)
                }.environment(\.dynamicTypeSize, .accessibility1)
                try mount(pair, size: CGSize(width: 780, height: 740)) { view in
                    wait(for: [flowed], timeout: 10)
                    view.layoutIfNeeded()
                    let table = try XCTUnwrap(resolved)
                    if mode == .pages { XCTAssertEqual(current.tables[0].rect, left.tables[0].rect) }
                    let bodies = surfaces(view)
                    XCTAssertEqual(bodies.count, 2)
                    let a = try XCTUnwrap(bodies.first { $0.text == left.richBodyPlainText })
                    let b = try XCTUnwrap(bodies.first { $0.text == right.richBodyPlainText })
                    for body in [a, b] {
                        XCTAssertEqual(body.accessibilityLabel, "Text Note body")
                        XCTAssertEqual(body.isEditable, !mode.isReadOnly)
                        XCTAssertTrue(body.isSelectable)
                        XCTAssertEqual(body.isReadOnly, mode.isReadOnly)
                        let titles = (body.keyCommands ?? []).compactMap(\.discoverabilityTitle)
                        XCTAssertEqual(titles.contains(TextNoteShortcut.insert.title), !mode.isReadOnly)
                        XCTAssertTrue(titles.contains(TextNoteShortcut.blocks.title))
                    }
                    // Compare physical frames in the host, independent of text container insets.
                    if mode == .pages {
                        let pane = (view.bounds.width - 1) / 2
                        XCTAssertEqual(a.convert(a.bounds, to: view).midX, pane / 2, accuracy: 1)
                        XCTAssertEqual(b.convert(b.bounds, to: view).midX, view.bounds.width - pane / 2, accuracy: 1)
                    }
                    let nextLine = try XCTUnwrap(a.position(from: a.beginningOfDocument,
                                                           offset: "Field trip\n".utf16.count))
                    XCTAssertGreaterThanOrEqual(a.caretRect(for: nextLine).minY, table.maxY)
                    let prior = b.selectedRange
                    a.selectedRange = NSRange(location: 0, length: 5)
                    XCTAssertEqual(a.selectedRange.length, 5)
                    XCTAssertEqual(b.selectedRange, prior)
                    capture(view, mode.rawValue)
                }
            }
        }
    }

    @MainActor
    func testDenseDocMountAndResize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let count = 20_000
        let text = (0..<count).map { "Paragraph \($0)" }.joined(separator: "\n")
        var note = VeritasDocument(title: "Survey", layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = (0..<count).map { $0 % 100 == 0 ? TextBlock(kind: .section) : TextBlock(depth: 1) }
        try withMode(.pageless, classic: true) {
            let start = ProcessInfo.processInfo.systemUptime
            try mount(editor(note, root: root), size: CGSize(width: 920, height: 700)) { view in
                let mounted = ProcessInfo.processInfo.systemUptime
                let first = try XCTUnwrap(surfaces(view).first)
                XCTAssertEqual(first.textStorage.length, text.utf16.count)
                XCTAssertTrue(first.textStorage.string.hasPrefix("Paragraph 0\n"))
                XCTAssertTrue(first.textStorage.string.hasSuffix("\nParagraph 19999"))
                view.frame.size = CGSize(width: 650, height: 780)
                view.setNeedsLayout()
                view.layoutIfNeeded()
                let resized = surfaces(view)
                XCTAssertEqual(resized.count, 1)
                XCTAssertTrue(resized.first === first)
                XCTAssertEqual(first.textStorage.string, text)
                let end = ProcessInfo.processInfo.systemUptime
                print("Docs dense sample paragraphs=\(count) groups=200 utf16=\(text.utf16.count) mount=\(mounted-start) checkAndResize=\(end-mounted)")
            }
        }
    }

    @MainActor
    func testBudgetStyleAndFormulaRenderWithoutCommitting() throws {
        let table = budget(anchor: 0)
        let note = VeritasDocument(layoutMode: .textDocument, tables: [table])
        let cell = table.cell(row: 4, col: 1)
        let draft = TableFormulaDraft(documentID: note.id, table: table, cell: cell)
        let scope = VeritasTableCellRange.axis(table, row: 4)
        try mount(TableAppearanceSheet(table: table, range: scope, docsTab: .cell) { _ in XCTFail() },
                  size: CGSize(width: 370, height: 640)) { capture($0, "cell") }
        let popup = TableFormulaEditor(draft: draft, docs: true, document: .constant(note)) { _ in
            XCTFail("Mounting the formula editor committed the draft")
            return false
        }
        let calculated = expectation(description: "Formula preview replaced the progress indicator")
        let rendered = popup.environment(\.colorScheme, .dark)
            .progressViewStyle(PreviewProgress(completed: calculated))
        try mount(rendered, size: CGSize(width: 370, height: 590)) {
            wait(for: [calculated], timeout: 10)
            $0.layoutIfNeeded()
            capture($0, "formula")
        }
        XCTAssertTrue(draft.matches(note))
    }

    @MainActor
    func testInsertionMoveGridAndNativeRoundTrip() throws {
        let text = "Budget 🌊\n/5x2\nReceipts\nNotes"
        let blocks = [TextBlock(kind: .section), TextBlock(depth: 1), TextBlock(depth: 1), TextBlock()]
        let index = TextBlockIndex(text, saved: blocks)
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 17)])
        let receipt = (text as NSString).range(of: "Receipts")
        let destination = TextBlockAddress(noteID: UUID(), blockID: UUID())
        rich.addAttribute(.link, value: destination.url, range: receipt)
        var original = VeritasDocument(title: "Trip", layoutMode: .textDocument, richBodyPlainText: text)
        original.textBlocks = blocks
        var style = TextPageStyle()
        style.face = .serif
        style.wide = true
        original.textPageStyle = style
        let link = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.text(receipt.location)))
        try original.setCollectionReferences([link])
        let caret = NSMaxRange((text as NSString).range(of: "/5x2"))
        let selection = NSRange(location: caret, length: 0)
        let slash = try XCTUnwrap(TextDocSlashState.detect(text as NSString, selection: selection))
        let snapshot = TextBlockSnapshot(noteID: original.id, index: index, rich: rich, caret: caret)
        let insertion = DocsInsertion(source: snapshot, selection: selection, slash: slash, revision: 0,
                                      y: 58, anchors: [link.id: receipt.location])
        let (clean, target) = try insertion.prepared(original)
        var inserted = try TextBlockRTF.saving(target.rich, into: clean)
        let table = budget(anchor: target.offset)
        inserted.tables = [table]
        let plan = try TextBlockPlan(target.index, first: blocks[0].id, action: .move(.after(blocks[3].id)))
        let moved = try TextBlockRTF.applying(plan, rich: target.rich, to: inserted, foreground: .black)
        XCTAssertEqual(original.richBodyPlainText, text)
        XCTAssertEqual(moved.richBodyPlainText, "Notes\nBudget 🌊\n\nReceipts")
        let start = (moved.richBodyPlainText as NSString).range(of: "Receipts").location
        XCTAssertEqual(moved.collectionReferences.first?.placement?.textIndex, start)
        XCTAssertEqual(moved.tables[0].anchorCharIndex, start - 1)
        XCTAssertEqual(moved.tables[0].id, table.id)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        try store.saveDocument(moved)
        let restored = try store.loadDocument(id: moved.id)
        XCTAssertEqual(restored.textPageStyle, style)
        XCTAssertEqual(restored.textBlocks, moved.textBlocks)
        XCTAssertEqual(restored.collectionReferences, moved.collectionReferences)
        XCTAssertEqual(restored.tables, moved.tables)
        let rendered = try NSAttributedString(data: XCTUnwrap(restored.richBodyRTFData),
            options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let rawLink = rendered.attribute(.link, at: start, effectiveRange: nil)
        let url = (rawLink as? URL) ?? (rawLink as? String).flatMap(URL.init(string:))
        XCTAssertEqual(try TextBlockAddress(url: XCTUnwrap(url))?.blockID, destination.blockID)
        let expected = TableNumberFormat(.number, places: 2).display(.number(640))
        let md = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: restored))
        let data = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: restored))
        let rtf = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                         documentAttributes: nil)
        let pdf = PDFAndExportManager.exportVectorPDF(document: restored, assetDirectory: store.assetDirectory(for: restored.id))
        for output in [String(decoding: md, as: UTF8.self), rtf.string, try XCTUnwrap(PDFDocument(data: pdf)?.string)] {
            XCTAssertTrue(output.contains(expected))
            XCTAssertFalse(output.contains("=SUM("))
            XCTAssertFalse(output.contains("/5x2"))
            XCTAssertFalse(output.contains(link.collectionID.uuidString))
        }
    }

    @MainActor
    func testMarkedBodyDoesNotDispatchCachedHistoryKeys() throws {
        let view = WordUndoTextView()
        let restore = try mountDocsKeyboard(view)
        defer { restore() }
        var history: [String] = []
        view.onHardwareUndo = { history.append("undo") }
        view.onHardwareRedo = { history.append("redo") }
        let keys = try XCTUnwrap(view.keyCommands)
        let undo = try XCTUnwrap(keys.first { $0.input == "z" && $0.modifierFlags == .command })
        let redo = try XCTUnwrap(keys.first { $0.input == "y" && $0.modifierFlags == .command })
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        for key in [undo, redo] {
            let action = try XCTUnwrap(key.action)
            XCTAssertFalse((view.keyCommands ?? []).contains { $0.action == action })
            _ = UIApplication.shared.sendAction(action, to: view, from: key, for: nil)
        }
        XCTAssertTrue(history.isEmpty)
        view.unmarkText()
        for key in [undo, redo] {
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: view, from: key, for: nil))
        }
        XCTAssertEqual(history, ["undo", "redo"])
    }

    @MainActor
    func testMarkedCellKeepsReturnAndTabUntilCompositionEnds() throws {
        var events: [VeritasTableNavAction] = []
        let editor = TableCellTextEditorView(text: .constant(""), fontSize: 16, isBold: false,
            textColor: .label, textAlignment: .left, docsInput: true, onNavigate: { events.append($0) })
        let coordinator = editor.makeCoordinator()
        let cell = TableCellUITextView(frame: .zero, textContainer: nil)
        cell.docsInput = true
        cell.onNavCommand = { events.append($0) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        cell.frame = CGRect(x: 0, y: 0, width: 240, height: 80)
        host.view.addSubview(cell)
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            previous?.makeKey()
        }
        XCTAssertTrue(cell.becomeFirstResponder())
        let keys = try XCTUnwrap(cell.keyCommands)
        cell.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertNotNil(cell.markedTextRange)
        for key in keys {
            let action = try XCTUnwrap(key.action)
            XCTAssertFalse((cell.keyCommands ?? []).contains { $0.action == action })
            _ = UIApplication.shared.sendAction(action, to: cell, from: key, for: nil)
        }
        for text in ["\t", "\r", "\n"] {
            XCTAssertTrue(coordinator.textView(cell, shouldChangeTextIn: NSRange(location: 0, length: 1),
                                               replacementText: text))
        }
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(cell.text, "に")
        cell.unmarkText()
        XCTAssertNil(cell.markedTextRange)
        let tab = try XCTUnwrap(keys.first { $0.input == "\t" && $0.modifierFlags.isEmpty })
        XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(tab.action), to: cell, from: tab, for: nil))
        XCTAssertEqual(events, [.tab])
    }
}
