import XCTest
import SwiftUI
import UIKit
import DocumentModel
@testable import Veritas

final class DocsOpeningTests: XCTestCase {
    @MainActor
    func testTwoPageDocMountsOneWritingSurfaceAcrossLayoutChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Opening test")
        note.pages = (0...1).map { VeritasPage(index: $0, width: 612, height: 792) }
        let editor = TextDocumentEditorView(
            document: .constant(note), settings: .constant(VeritasSettings()), store: store,
            ocrIndexer: VisionOCRIndexer(), audioManager: AudioSyncManager(),
            palette: VeritasThemePalette.palette(for: .coreDark), assetDirectory: root,
            hasNoteSwitcherTarget: false, onBack: {}, onToggleSwitcher: {}, onSaveDocument: { _ in },
            onOpenSettings: {}, onOpenTemplates: {}, onOpenAudioSheet: {}, onInsertPhotoLibrary: {},
            onInsertImageFile: {}, onScanDocument: nil, onExportPDF: {}, onExportVeritas: {}
        )
        let host = UIHostingController(rootView: editor)
        func surfaces(_ view: UIView) -> [WordUndoTextView] {
            if let body = view as? WordUndoTextView { return [body] }
            return view.subviews.flatMap { surfaces($0) }
        }
        var first: WordUndoTextView?
        for width in [CGFloat(1024), 360, 830] {
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 820)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            let views = surfaces(host.view)
            XCTAssertEqual(views.count, 1)
            let body = try XCTUnwrap(views.first)
            if let first { XCTAssertTrue(first === body) }
            first = body
        }
    }
}
