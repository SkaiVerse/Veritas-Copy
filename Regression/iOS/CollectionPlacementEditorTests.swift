import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class CollectionPlacementEditorTests: XCTestCase {
    // CL-63, CL-68. Exercise the editor's actual stacking logic with
    // equal caret offsets, another object on that line and an earlier line.
    @MainActor
    func testStackedExclusionsAndTextHistory() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "📚\nTitle")
        let links = [CollectionPlacement.Size.compact, .standard].map {
            CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.text(3), size: $0))
        }
        let emptyBytes = veritasEstimatedUndoBytes(note)
        try note.setCollectionReferences(links)
        XCTAssertEqual(veritasEstimatedUndoBytes(note) - emptyBytes, 2 * MemoryLayout<CollectionReference>.stride)
        var specs = links.map { link in
            TextDocAnchoredObject(id: link.id, charIndex: link.position(in: note).textIndex,
                                  height: CGFloat(link.position(in: note).size.height), gap: 10)
        }
        specs.append(.init(id: UUID(), charIndex: 1, height: 40, gap: 8))
        var exclusions = [CGRect]()
        let y = TextDocAnchoredObject.resolve(specs, width: 320, lineBottom: { _ in 24 }) {
            exclusions.append($0)
        }
        XCTAssertEqual(exclusions.count, 3)
        XCTAssertTrue(exclusions.allSatisfy { $0.width == 320 })
        XCTAssertEqual(y[links[0].id], 90)
        XCTAssertEqual(y[links[1].id], 242)
        XCTAssertEqual(exclusions.last?.maxY, 444)

        let snapshot = TextDocUndoSnapshot(attributedText: NSAttributedString(string: note.richBodyPlainText),
                                           selectedRange: NSRange(location: 3, length: 0), typingAttributes: [:],
                                           collectionOffsets: [links[0].id: 3, links[1].id: 3])
        let bus = SplitPaneCommandBus()
        bus.saveTextDocUndo(for: note.id, history: .init(docUndoStack: [note], docUndoTimeline: [.document, .text],
                                                        textUndoStack: [snapshot]))
        note.removeAllCollectionReferences()
        let saved = try XCTUnwrap(bus.restoreTextDocUndo(for: note.id))
        XCTAssertEqual(saved.docUndoStack.first?.collectionReferences, links)
        XCTAssertEqual(saved.textUndoStack.first?.collectionOffsets, snapshot.collectionOffsets)
        XCTAssertEqual(saved.docUndoTimeline.count, 2)
        XCTAssertNil(bus.restoreTextDocUndo(for: UUID()))
    }

    // CL-64 through CL-66, CL-71
    @MainActor
    func testFocusedPaneCommandsAndViewportCulling() throws {
        let bus = SplitPaneCommandBus()
        var calls = [SplitPaneRole]()
        for role in SplitPaneRole.allCases {
            var handlers = PaneCommandHandlers()
            handlers.presentCollection = { _ in calls.append(role) }
            bus.setHandlers(for: role, handlers)
        }
        bus.handlers(for: .secondary)?.presentCollection?(.insert)
        bus.handlers(for: .primary)?.presentCollection?(.manage(nil))
        XCTAssertEqual(calls, [.secondary, .primary])

        var note = VeritasDocument(layoutMode: .whiteboard)
        let viewport = CanvasViewportTransform(offset: CGPoint(x: 900, y: 600), zoom: 2)
        let point = viewport.viewToCanvas(CGPoint(x: 200, y: 180))
        let link = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .at(point, in: note))
        let distant = CollectionReference(collectionID: link.collectionID, viewID: link.viewID,
                                          placement: .at(Vec2(2000, 2000), in: note))
        try note.setCollectionReferences([link, distant])
        let bounds = viewport.visibleCanvasRect(viewSize: CGSize(width: 400, height: 360))
        XCTAssertEqual(CanvasCollectionLayer.visible(in: note, bounds: bounds), [link])
        XCTAssertEqual(point, Vec2(-350, -210))
        XCTAssertEqual(viewport.canvasToView(point), CGPoint(x: 200, y: 180))
        let other = VeritasDocument(layoutMode: .whiteboard)
        let removal = CollectionPlacementChange(noteID: note.id, original: link, replacement: nil)
        XCTAssertThrowsError(try removal.updatedReferences(in: other))
        XCTAssertEqual(try removal.updatedReferences(in: note), [distant])
    }

    // CL-70. A preview can display a private value while the portable bundle,
    // RTF and Markdown remain free of it.
    @MainActor
    func testPreviewDataNeverEntersTextExportsOrPortableAssets() throws {
        let field = CollectionField(name: "Title", kind: .text)
        let secret = "Private sample content"
        let item = VeritasCollection(name: "Shared", fields: [field],
                                     records: [.init(values: [field.id: .text(secret)])])
        let view = try XCTUnwrap(item.views.first)
        XCTAssertEqual(try CollectionPreview.sample(item, view: view).rows, [[secret]])
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Public body")
        try note.setCollectionReferences([.init(collectionID: item.id, viewID: view.id, placement: .init(.text(2)))])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundle = try PDFAndExportManager.exportVeritasArchive(document: note, assetDirectory: folder)
        let recovered = try PDFAndExportManager.importVeritasArchive(from: bundle)
        XCTAssertEqual(recovered.document.collectionReferences, note.collectionReferences)
        XCTAssertTrue(recovered.assets.isEmpty)
        let json = try JSONEncoder().encode(recovered.document)
        let markdown = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: note))
        let rtf = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: note))
        let attributed = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                documentAttributes: nil)
        for text in [String(decoding: json, as: UTF8.self), String(decoding: markdown, as: UTF8.self), attributed.string] {
            XCTAssertFalse(text.contains(secret))
            XCTAssertTrue(text.contains("Public body"))
        }
    }
}
