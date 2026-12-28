import XCTest
import UIKit
import PDFKit
import PencilKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsScopedExportTests: XCTestCase {
    private func fixture(range: NSRange? = nil) throws -> (DocsExportSource, CollectionReference, DocsExportRows) {
        let title = CollectionField(name: "Title", kind: .text)
        let privateField = CollectionField(name: "SECRET-FIELD", kind: .text)
        let cost = CollectionField(name: "Price", kind: .number)
        var view = CollectionSavedView(name: "Approved")
        view.configuration.filters = [.init(cost.id, .greaterOrEqual, .number(12))]
        view.configuration.presentation.hidden = [privateField.id]
        let accepted = CollectionRecord(values: [title.id: .text("Public <Item>"), privateField.id: .text("SECRET-VALUE"),
                                                 cost.id: .number(15)], pageText: "SECRET-BODY")
        let rejected = CollectionRecord(values: [title.id: .text("FILTERED"), cost.id: .number(3)])
        let item = VeritasCollection(name: "Expenses", fields: [title, privateField, cost],
                                    records: [accepted, rejected], views: [view])
        let body = "Root\nA\nAlpha\nA1\nNested\nB\nFORBIDDEN-B"
        let blocks = [TextBlock(), TextBlock(kind: .page), TextBlock(depth: 1),
                      TextBlock(kind: .page, depth: 1), TextBlock(depth: 2), TextBlock(kind: .page), TextBlock(depth: 1)]
        var doc = VeritasDocument(title: "Handbook", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let active = CollectionReference(collectionID: item.id, viewID: view.id,
                                         placement: CollectionPlacement(.text(index.starts[2])))
        let sibling = CollectionReference(collectionID: UUID(), viewID: UUID(),
                                          placement: CollectionPlacement(.text(index.starts[6])))
        try doc.setCollectionReferences([sibling, active])
        doc.docsFiles = [
            DocsFileAttachment(assetFilename: "a.pdf", displayName: "A (1).pdf", fileExtension: "pdf",
                               byteCount: 3, blockID: blocks[2].id),
            DocsFileAttachment(assetFilename: "private.pdf", displayName: "FORBIDDEN-B", fileExtension: "pdf",
                               byteCount: 4, blockID: blocks[6].id)
        ]
        let rich = NSMutableAttributedString(string: body)
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 16), range: index.range(2))
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: rich, caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap,
                                                    route: DocsPageRoute(path: [blocks[1].id]), range: range))
        return (source, active, try DocsExportRows(item: item, viewID: view.id))
    }

    func testDisjointPayloadAndStaleRequests() throws {
        let body = "RED1\nOMIT2\nBLUE3"
        var doc = VeritasDocument(title: "OMIT2", layoutMode: .textDocument, richBodyPlainText: body)
        let blocks = [TextBlock(), TextBlock(), TextBlock()]
        doc.textBlocks = blocks
        let snap = TextBlockSnapshot(noteID: doc.id, index: TextBlockIndex(body, saved: blocks),
                                     rich: NSAttributedString(string: body), caret: 0)
        let route = DocsPageRoute()
        let origin = DocsInsertionOrigin(mount: UUID(), route: route, edit: 9, secondary: true)
        var pick = DocsDirectLayout.Pick()
        pick.covered = IndexSet([0, 2])
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap, route: route,
                                                    pick: pick, origin: origin, revision: 12))
        XCTAssertTrue(source.matches(doc, origin: origin, revision: 12))
        XCTAssertFalse(source.matches(doc, origin: origin, revision: 13))
        XCTAssertFalse(source.matches(doc, origin: .init(mount: origin.mount, route: route, edit: 9,
                                                          secondary: false), revision: 12))
        XCTAssertNil(DocsExportSource(document: doc, snapshot: snap, route: route,
                                     range: NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(DocsExportSource(document: doc, snapshot: snap, route: route, pick: .init()))
        var options = DocsExportOptions(scope: .selection)
        let generation = UUID()
        func current(_ id: UUID) -> DocsExportRequest {
            DocsExportRequest(sourceID: source.id, generation: id, options: options, includeSubpages: false)
        }
        let old = current(generation)
        XCTAssertNotEqual(old, current(UUID()))
        options.scope = .wholeDocument
        XCTAssertNotEqual(old, current(generation))
        options = old.options
        options.format = options.format == .pdf ? .html : .pdf
        XCTAssertNotEqual(old, current(generation))
        let output = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [:])
        let rich = output.richText()
        let bytes = try rich.data(from: NSRange(location: 0, length: rich.length),
                                  documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let decoded = try NSAttributedString(data: bytes, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil)
        let pdf = try XCTUnwrap(PDFDocument(data: output.pdf(directory: FileManager.default.temporaryDirectory)))
        for text in [output.text(.plain), output.text(.html), output.text(.markdown), decoded.string, try XCTUnwrap(pdf.string)] {
            XCTAssertTrue(text.contains("RED1"))
            XCTAssertTrue(text.contains("BLUE3"))
            XCTAssertFalse(text.contains("OMIT2"))
        }
    }

    func testSavedFilterAndUnrelatedProjectionAreIsolated() throws {
        let title = CollectionField(name: "Name", kind: .text)
        var view = CollectionSavedView(name: "Selected")
        view.configuration.filters = [.init(title.id, .equals, .text("Blue"))]
        let item = VeritasCollection(name: "Colours", fields: [title], records: [
            CollectionRecord(values: [title.id: .text("Blue")], pageText: "BODY6"),
            CollectionRecord(values: [title.id: .text("Mira")])
        ], views: [view])
        let projection = try DocsExportRows(item: item, viewID: view.id)
        XCTAssertEqual(projection.records, [["Blue"]])
        let (source, link, _) = try fixture()
        let options = DocsExportOptions(scope: .activePage, includeCollectionPreviews: true)
        let wrong = DocsExportPayload(source: source, options: options, includeSubpages: true,
                                      previews: [link.id: projection])
        XCTAssertTrue(wrong.previews.isEmpty)
        var doc = source.document
        let matching = CollectionReference(collectionID: item.id, viewID: view.id, placement: link.placement)
        try doc.setCollectionReferences([matching])
        let updated = try XCTUnwrap(DocsExportSource(document: doc, snapshot: source.snapshot,
                                                     route: DocsPageRoute(path: [try XCTUnwrap(source.pageID)])))
        let output = DocsExportPayload(source: updated, options: options, includeSubpages: false,
                                       previews: [matching.id: projection])
        for text in [output.text(.plain), output.text(.html), output.text(.markdown), output.richText().string] {
            XCTAssertTrue(text.contains("Blue"))
            XCTAssertFalse(text.contains("Mira"))
            XCTAssertFalse(text.contains("BODY6"))
        }
    }

    /// Audit the bytes returned by the existing shared writer without publishing a note.
    func testArchiveInventoryAndOfflineReopenInDisposableStore() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let (source, _, _) = try fixture()
        let directory = root.appendingPathComponent("Assets/legacy")
        let originals = ["a.pdf": Data("ONE".utf8), "private.pdf": Data("TWO!".utf8)]
        func inventory(_ url: URL?) throws -> [String: Data] {
            let bytes = try PDFAndExportManager.exportVeritasArchive(document: source.document, assetDirectory: url)
            return try PDFAndExportManager.importVeritasArchive(from: bytes).assets
        }
        for url in [nil, directory] {
            do {
                let actual = try inventory(url)
                XCTAssertNotEqual(actual, originals, "Missing sources cannot qualify for delivery")
            } catch {
                // A future strict writer can reject missing sources before producing bytes.
            }
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try originals["a.pdf"]?.write(to: directory.appendingPathComponent("a.pdf"))
        try originals["private.pdf"]?.write(to: directory.deletingLastPathComponent().appendingPathComponent("private.pdf"))
        try Data("OMIT2".utf8).write(to: directory.appendingPathComponent("unrelated.pdf"))
        let bytes = try PDFAndExportManager.exportVeritasArchive(document: source.document, assetDirectory: directory)
        var restored = try PDFAndExportManager.importVeritasArchive(from: bytes)
        XCTAssertEqual(restored.assets, originals)
        guard restored.assets == originals else { return }
        let fresh = root.appendingPathComponent("offline")
        let store = VeritasLibraryStore(rootDirectory: fresh)
        let id = restored.document.id
        let assets = restored.assets
        PDFAndExportManager.installRestoredAssets(assets, into: &restored.document,
                                                 assetDirectory: store.assetDirectory(for: id), store: store)
        var remapped = [String: Data]()
        for data in originals.values {
            let name = VeritasLibraryStore.deduplicatedAssetFilename(for: data, fileExtension: "pdf")
            remapped[name] = data
            let actual = try Data(contentsOf: store.resolveAssetURL(filename: name, noteID: id))
            XCTAssertEqual(actual, data)
            guard actual == data else { return }
        }
        XCTAssertEqual(PDFAndExportManager.referencedAssetNames(in: restored.document), Set(remapped.keys))
        restored.document.title = "Offline edit"
        try store.saveDocument(restored.document)
        let restarted = VeritasLibraryStore(rootDirectory: fresh)
        let reopened = try restarted.loadDocument(id: id)
        XCTAssertEqual(reopened.title, "Offline edit")
        XCTAssertEqual(reopened.collectionReferences, source.document.collectionReferences)
        let copy = try PDFAndExportManager.exportVeritasArchive(document: reopened,
                                                               assetDirectory: restarted.assetDirectory(for: id))
        XCTAssertEqual(try PDFAndExportManager.importVeritasArchive(from: copy).assets, remapped)
    }

    func testDeniedAssetWritesCannotPassReadBack() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let previous = Data("prior copy".utf8)
        let blocked = root.appendingPathComponent("Assets")
        try previous.write(to: blocked)
        let store = VeritasLibraryStore(rootDirectory: root)
        let bytes = Data("file".utf8)
        XCTAssertThrowsError(try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "pdf"))
        var doc = try fixture().0.document
        let directory = store.assetDirectory(for: doc.id)
        PDFAndExportManager.installRestoredAssets(["test.m4a": bytes, "private.pdf": bytes], into: &doc,
                                                 assetDirectory: directory, store: store)
        XCTAssertFalse(fm.fileExists(atPath: directory.appendingPathComponent("test.m4a").path))
        XCTAssertThrowsError(try Data(contentsOf: store.resolveAssetURL(filename: "private.pdf", noteID: doc.id)))
        XCTAssertEqual(try Data(contentsOf: blocked), previous)
        XCTAssertThrowsError(try store.loadDocument(id: doc.id))
    }

    func testPreviewConsentAndScopeAcrossTextOutputs() throws {
        let (source, link, rows) = try fixture()
        XCTAssertEqual(source.initialScope, .activePage)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.headings, ["Title", "Price"])
        var options = DocsExportOptions(scope: .activePage)
        let off = DocsExportPayload(source: source, options: options, includeSubpages: true, previews: [link.id: rows])
        XCTAssertFalse(off.text(.plain).contains("Expenses"))
        options.includeCollectionPreviews = true
        let output = DocsExportPayload(source: source, options: options, includeSubpages: true, previews: [link.id: rows])
        let rich = output.richText()
        for text in [output.text(.markdown), output.text(.html), output.text(.plain), rich.string] {
            XCTAssertTrue(text.contains("Expenses"))
            XCTAssertTrue(text.contains("Nested"))
            XCTAssertTrue(text.contains("Public"))
            for forbidden in ["FORBIDDEN-B", "SECRET-", "FILTERED", "unavailable", link.collectionID.uuidString] {
                XCTAssertFalse(text.contains(forbidden), forbidden)
            }
        }
        XCTAssertTrue(output.text(.html).contains("Public &lt;Item&gt;"))
        XCTAssertTrue(output.text(.html).contains("href=\"#card-1\""))
        let alpha = (rich.string as NSString).range(of: "Alpha")
        guard alpha.location != NSNotFound else { return XCTFail("Missing emphasized text") }
        let font = try XCTUnwrap(rich.attribute(.font, at: alpha.location, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        let missing = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [:])
        XCTAssertTrue(missing.text(.plain).contains(DocsExportRows.unavailable))
        XCTAssertFalse(missing.text(.plain).contains("Nested"))
        XCTAssertFalse(missing.text(.plain).contains("A1"))
    }

    func testRootOnlyAndSelectionDoNotLeakOffPageRangesOrReferences() throws {
        let (source, link, rows) = try fixture(range: NSRange(location: 0, length: ("Root\nA\nAlpha\nA1\nNested\nB\nFORBIDDEN-B" as NSString).length))
        XCTAssertEqual(source.initialScope, .selection)
        for scope in [DocsExportScope.selection, .wholeDocument] {
            let options = DocsExportOptions(scope: scope, includeCollectionPreviews: true)
            let output = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [link.id: rows])
            let text = output.text(.plain)
            XCTAssertEqual(text.contains("Alpha"), scope == .selection)
            XCTAssertEqual(text.contains("Root"), scope == .wholeDocument)
            XCTAssertFalse(text.contains("FORBIDDEN-B"))
            XCTAssertFalse(text.contains("Expenses"))
            XCTAssertFalse(text.contains("Nested"))
        }
    }

    func testBlockSelectionIncludesItsPlacementButNeverChildOrSiblingData() throws {
        let (source, link, rows) = try fixture()
        var pick = DocsDirectLayout.Pick()
        pick.covered = IndexSet(integersIn: 2..<5)
        let child = try XCTUnwrap(source.pageID)
        let selected = try XCTUnwrap(DocsExportSource(document: source.document, snapshot: source.snapshot,
                                                      route: DocsPageRoute(path: [child]), pick: pick))
        let output = DocsExportPayload(source: selected, options: .init(scope: .selection, includeCollectionPreviews: true),
                                       includeSubpages: true, previews: [link.id: rows])
        let text = output.text(.plain)
        XCTAssertTrue(text.contains("Expenses"))
        XCTAssertTrue(text.contains("A (1).pdf"))
        XCTAssertFalse(text.contains("Nested"))
        XCTAssertFalse(text.contains("FORBIDDEN"))
        XCTAssertNil(DocsExportSource(document: source.document, snapshot: source.snapshot,
                                      route: DocsPageRoute(path: [UUID()])))
    }

    func testScopedPDFAndPNGUseSameRows() throws {
        let (source, link, rows) = try fixture()
        let options = DocsExportOptions(scope: .activePage, includeCollectionPreviews: true)
        let output = DocsExportPayload(source: source, options: options, includeSubpages: true, previews: [link.id: rows])
        let folder = FileManager.default.temporaryDirectory
        let pdf = try XCTUnwrap(PDFDocument(data: output.pdf(directory: folder)))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("Expenses"))
        XCTAssertFalse(text.contains("SECRET"))
        XCTAssertFalse(text.contains("FORBIDDEN"))
        let image = try XCTUnwrap(output.png(directory: folder))
        XCTAssertNotNil(image.image.pngData())

        var fixed = options
        fixed.orientation = .landscape
        fixed.imageAspect = .portrait
        fixed.newPagePerSubpage = true
        let cropped = DocsExportPayload(source: source, options: fixed, includeSubpages: true, previews: [link.id: rows])
        let portrait = try XCTUnwrap(cropped.png(directory: folder))
        XCTAssertEqual(portrait.image.size, CGSize(width: 820, height: 1025))
        XCTAssertTrue(portrait.wasTruncated)
    }

    // Build 325, IT-10. Exercise all three isolated helpers in the same PDF pass.
    func testScopedPDFRendersPhotoCaptionAndSketchWithoutSiblingMedia() throws {
        let (fixtureSource, _, _) = try fixture()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let assets = directory.appendingPathComponent("Assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let size = CGSize(width: 80, height: 24)
        let png = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        try png.write(to: assets.appendingPathComponent("photo.png"))
        let points = (0...8).map { i in
            PKStrokePoint(location: CGPoint(x: 10 + CGFloat(i) * 8, y: 40),
                          timeOffset: Double(i) / 60, size: CGSize(width: 4, height: 4),
                          opacity: 1, force: 0.6, azimuth: 0.5, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black),
                              path: PKStrokePath(controlPoints: points, creationDate: Date()))
        try PKDrawing(strokes: [stroke]).dataRepresentation().write(to: assets.appendingPathComponent("plan.pkdrawing"))

        var doc = fixtureSource.document
        let snapshot = fixtureSource.snapshot
        let index = snapshot.index
        var photo = VeritasImageObject(assetFilename: "photo.png", rect: RectD(x: 0, y: 0, width: 80, height: 24),
                                       placement: .anchored, anchorCharIndex: index.starts[2])
        photo.caption = "Harbor"
        doc.images = [photo]
        doc.docsSketches = [
            DocsSketchObject(title: "Voyage", drawingFilename: "plan.pkdrawing", blockID: index.blocks[2].id),
            DocsSketchObject(title: "Secret", drawingFilename: "private.pkdrawing", blockID: index.blocks[6].id)
        ]
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snapshot,
                                                    route: DocsPageRoute(path: [index.blocks[1].id])))
        let output = DocsExportPayload(source: source, options: .init(scope: .activePage),
                                       includeSubpages: false, previews: [:])
        let pdf = try XCTUnwrap(PDFDocument(data: output.pdf(directory: assets)))
        let text = try XCTUnwrap(pdf.string)
        for expected in ["Alpha", "Harbor", "Voyage"] { XCTAssertTrue(text.contains(expected), expected) }
        for excluded in ["unavailable", "Secret", "FORBIDDEN", "Nested"] {
            XCTAssertFalse(text.contains(excluded), excluded)
        }
    }

    func testPartialSelectionRetainsOnlyItsOwnEmphasis() throws {
        let (source, _, _) = try fixture(range: NSRange(location: 8, length: 3))
        let output = DocsExportPayload(source: source, options: .init(scope: .selection, showTitle: false),
                                       includeSubpages: false, previews: [:])
        let rich = output.richText()
        XCTAssertEqual(rich.string, "lph\n")
        guard rich.length == 4 else { return }
        let font = try XCTUnwrap(rich.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    func testTextBundleOnlyCopiesSelectedAssetsAndFailsOnMissingFile() throws {
        let (source, _, _) = try fixture()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let assets = directory.appendingPathComponent("Assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = DocsExportPayload(source: source, options: DocsExportOptions(scope: .activePage, format: .markdown),
                                       includeSubpages: true, previews: [:])
        XCTAssertThrowsError(try output.writeBundle(directory: assets))
        XCTAssertNil(DocsExportPayload.localAsset("../private.pdf", directory: assets))
        let bytes = Data([1, 2, 3])
        try bytes.write(to: assets.appendingPathComponent("a.pdf"))
        let bundle = try output.writeBundle(directory: assets)
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        let text = try String(contentsOf: bundle.appendingPathComponent("text.md"), encoding: .utf8)
        let files = try FileManager.default.contentsOfDirectory(atPath: bundle.appendingPathComponent("assets").path)
        XCTAssertEqual(files.count, 1)
        let relative = "assets/" + (try XCTUnwrap(files.first))
        XCTAssertTrue(text.contains("(\(relative))"))
        XCTAssertFalse(text.contains("FORBIDDEN"))
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent(relative)), bytes)
    }

    func testPreviewBoundsAndMissingView() throws {
        let name = CollectionField(name: "Name", kind: .text)
        let long = String(repeating: "x", count: 200)
        let records = (0..<25).map { _ in CollectionRecord(values: [name.id: .text(long)]) }
        let view = CollectionSavedView(name: "Items")
        let item = VeritasCollection(name: "Work", fields: [name], records: records, views: [view])
        let rows = try DocsExportRows(item: item, viewID: view.id)
        XCTAssertEqual(rows.count, 25)
        XCTAssertEqual(rows.records.count, 20)
        XCTAssertTrue(rows.shortened)
        XCTAssertThrowsError(try DocsExportRows(item: item, viewID: UUID()))
    }
}
