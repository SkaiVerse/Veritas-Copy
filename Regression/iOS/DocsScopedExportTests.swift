import XCTest
import UIKit
import PDFKit
import PencilKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsScopedExportTests: XCTestCase {
    /// A history implementation must first survive a disposable restoration
    /// without changing a byte in the current Library or retaining a live URL.
    private func rehearseVersion(_ bytes: Data, owner: UUID, budget: Int) throws -> String {
        guard bytes.count <= budget else { throw CocoaError(.fileWriteOutOfSpace) }
        try DocsExportArchive.checkVersion(bytes)
        let restored = try PDFAndExportManager.importVeritasArchive(from: bytes)
        let note = restored.document
        guard note.id == owner, note.layoutMode == .textDocument, note.deletedAt == nil,
              note.isContentTemplate != true, note.isPrivateDocBoard != true,
              Set(try DocsExportArchive.inventory(note).keys) == Set(restored.assets.keys)
        else { throw DocsExportArchive.Failure.document }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = VeritasLibraryStore(recordDraftDirectory: root)
        var remaining = budget - bytes.count
        for (name, data) in restored.assets {
            guard data.count <= remaining else { throw CocoaError(.fileWriteOutOfSpace) }
            remaining -= data.count
            let installed = try scratch.importDeduplicatedAssetDataOrThrow(data, fileExtension: (name as NSString).pathExtension)
            guard installed == name else { throw DocsExportArchive.Failure.readBack }
        }
        for board in note.docsPrivateBoards ?? [] {
            let raw = try XCTUnwrap(restored.assets[board.payloadFilename])
            try DocsExportArchive.checkBoard(board, bytes: raw, verifiedAssets: restored.assets)
        }
        try scratch.saveDocument(note)
        let copy = try scratch.loadDocument(id: owner)
        XCTAssertEqual(copy, note)
        let checked = try DocsExportArchive.inventory(copy)
        for name in checked.keys {
            let asset = try XCTUnwrap(DocsExportFiles.localAsset(name, directory: scratch.assetsDirectory))
            XCTAssertEqual(try Data(contentsOf: asset), restored.assets[name])
        }
        return copy.richBodyPlainText
    }

    func testOlderDocVersionRestoresOnlyToADisposableLibraryAndPreservesCurrentAudio() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let oldAudio = Data([1, 4, 6])
        let name = try store.importDeduplicatedAssetDataOrThrow(oldAudio, fileExtension: "m4a")
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Saved earlier")
        note.audioTracks = [.init(filename: name)]
        try store.saveDocument(note)
        let directory = store.assetsDirectory.appendingPathComponent(note.id.uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let archive = try await DocsExportArchive.prepare(note, directory: directory)
        defer { try? fm.removeItem(at: archive.deletingLastPathComponent()) }
        let bytes = try Data(contentsOf: archive)
        let currentAudio = Data([8, 2, 5])
        let latest = try store.importDeduplicatedAssetDataOrThrow(currentAudio, fileExtension: "m4a")
        note.richBodyPlainText = "Current"
        note.audioTracks = [.init(filename: latest)]
        try store.saveDocument(note)
        let file = store.noteURL(for: note.id)
        let baseline = try Data(contentsOf: file)
        XCTAssertThrowsError(try rehearseVersion(bytes, owner: UUID(), budget: Int.max))
        XCTAssertThrowsError(try rehearseVersion(bytes, owner: note.id, budget: bytes.count)) { error in
            XCTAssertEqual((error as NSError).code, CocoaError.fileWriteOutOfSpace.rawValue)
        }
        XCTAssertEqual(try rehearseVersion(bytes, owner: note.id, budget: Int.max), "Saved earlier")
        XCTAssertEqual(try Data(contentsOf: file), baseline)
        XCTAssertEqual(try Data(contentsOf: store.assetsDirectory.appendingPathComponent(latest)), currentAudio)
        XCTAssertEqual(try Data(contentsOf: store.assetsDirectory.appendingPathComponent(name)), oldAudio)
        XCTAssertEqual(try store.loadDocument(id: note.id).richBodyPlainText, "Current")
    }

    func testMigrationPreviewKeepsPerItemFailuresAndChecksVerifiedRetries() async throws {
        typealias Review = DocsMigrationReview
        let dest = UUID()
        let a = Review.Source(id: "a", title: "Same", input: .markdown(Data("First".utf8)))
        let b = Review.Source(id: "b", title: "Same", input: .unsupported)
        let c = Review.Source(id: "c", title: "Same", input: .bundle([]))
        let first = try await Review.inspect([a, b, c], destination: dest, verified: [])
        XCTAssertEqual(first.results.count, 3)
        guard case .ready(let receipt, _, _, _) = first.results[0],
              case .failed = first.results[1], case .failed = first.results[2] else { return XCTFail() }
        let retry = try await Review.inspect([a, b, b], destination: dest, verified: [receipt])
        guard case .alreadyImported = retry.results[0], case .ambiguous = retry.results[1],
              case .ambiguous = retry.results[2] else { return XCTFail() }
        let newer = Review.Source(id: "a", title: "Same", input: .markdown(Data("New".utf8)))
        let changed = try await Review.inspect([newer], destination: dest, verified: [receipt])
        guard case .changed = changed.results[0] else { return XCTFail() }
        let other = try await Review.inspect([a], destination: UUID(), verified: [receipt])
        guard case .ready = other.results[0] else { return XCTFail() }
    }

    func testWordPreviewAndSynchronousArtifactAreIdenticalForActivePage() async throws {
        let (source, _, _) = try fixture()
        let options = DocsExportOptions(scope: .activePage, format: .word, newPagePerSubpage: true)
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: true, previews: [:])
        let dir = FileManager.default.temporaryDirectory
        var writer = try payload.wordDocument(directory: dir)
        let review = try await writer.preparePreview()
        let file = try payload.render(directory: dir)
        XCTAssertEqual(review.bytes, file.bytes)
        XCTAssertTrue(review.preview.contains("Nested"))
        XCTAssertFalse(review.preview.contains("FORBIDDEN-B"))
        XCTAssertTrue(DocsExportBuilder.sanitizedFilename(title: payload.title, format: .word).hasSuffix(".docx"))
    }

    func testWordProjectionUsesVisibleFieldsAndExcludesSiblingAndPrivateContent() throws {
        let (source, link, projection) = try fixture()
        let options = DocsExportOptions(scope: .activePage, showTitle: false, includeCollectionPreviews: true)
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [link.id: projection])
        var word = try payload.wordDocument(directory: FileManager.default.temporaryDirectory)
        let result = try word.finish()
        let package = String(decoding: result.bytes, as: UTF8.self)
        XCTAssertTrue(result.preview.contains("Alpha"))
        XCTAssertTrue(result.preview.contains("Public <Item>"))
        XCTAssertTrue(package.contains("<w:b/>"))
        for value in ["Nested", "Handbook", "FORBIDDEN-B", "SECRET-FIELD", "SECRET-VALUE", "SECRET-BODY",
                      "FILTERED", "private.pdf", link.collectionID.uuidString] {
            XCTAssertFalse(package.contains(value))
        }
        let missing = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [:])
        XCTAssertThrowsError(try missing.wordDocument(directory: FileManager.default.temporaryDirectory))
    }

    func testWordPicturesRoundTripWithUniquePlacementIDs() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 12)).image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        }
        var writer = DocsWordDocument(options: .init())
        XCTAssertThrowsError(try writer.picture(nil))
        try writer.picture(image)
        try writer.picture(image)
        let result = try writer.finish()
        let xml = String(decoding: result.bytes, as: UTF8.self)
        XCTAssertEqual(result.pictures.count, 2)
        for n in 1...2 {
            XCTAssertTrue(xml.contains("r:embed=\"figure\(n)\""))
            XCTAssertTrue(xml.contains("word/media/figure\(n).png"))
            XCTAssertNotNil(UIImage(data: result.pictures[n - 1]))
        }
    }

    func testWordTablesBookmarksAndExternalLinkTargetsStayDistinct() throws {
        var writer = DocsWordDocument(options: .init(showPageNumbers: false))
        let id = UUID()
        try writer.pageCard(id, name: "Child & More", depth: 0)
        XCTAssertThrowsError(try writer.finish())
        try writer.table([["Key", "Value"], ["A", "<1>"]])
        try writer.pageHeader(id, name: "Child & More", depth: 1, newPage: true)
        try writer.link("Read", url: try XCTUnwrap(URL(string: "https://example.org/?q=one&n=2")))
        XCTAssertThrowsError(try writer.link("Bad", url: URL(fileURLWithPath: "/private")))
        XCTAssertThrowsError(try writer.table([["A", "B"], ["C"]]))
        let result = try writer.finish()
        XCTAssertTrue(result.preview.contains("A\t<1>"))
        let xml = String(decoding: result.bytes, as: UTF8.self)
        for marker in ["<w:tblHeader/>", "w:anchor=\"Page1\"", "w:anchor=\"Card1\"", "q=one&amp;n=2", "TargetMode=\"External\""] {
            XCTAssertTrue(xml.contains(marker))
        }
        XCTAssertFalse(xml.contains(id.uuidString))
        XCTAssertFalse(xml.contains("footer1.xml"))
    }

    func testWordPackageReadsBackTextAndDefersLeadingRepeatedAndFinalBreaks() throws {
        var writer = DocsWordDocument(options: .init(paperSize: .a4, orientation: .landscape))
        writer.pageBreak()
        try writer.paragraph(DocsWordDocument.run("A & B <α>"), heading: true)
        writer.pageBreak()
        writer.pageBreak()
        try writer.paragraph(DocsWordDocument.run("Next\tcell\n終"))
        writer.pageBreak()
        let result = try writer.finish()
        let archive = String(decoding: result.bytes, as: UTF8.self)
        XCTAssertEqual(result.preview, "A & B <α>\nNext\tcell\n終")
        XCTAssertEqual(archive.components(separatedBy: "w:type=\"page\"").count, 2)
        XCTAssertTrue(archive.contains("w:orient=\"landscape\""))
        XCTAssertTrue(archive.contains("w:footerReference"))
        XCTAssertFalse(archive.contains("docProps"))
    }

    func testDirectAssetRootCannotExportLibraryFilesOrFollowLinkedNoteDirectories() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let assets = root.appendingPathComponent("Assets")
        let legacy = assets.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let name = "same.txt"
        try Data("private".utf8).write(to: root.appendingPathComponent(name))
        XCTAssertNil(DocsExportFiles.localAsset(name, directory: assets))
        let local = legacy.appendingPathComponent(name)
        try Data("local".utf8).write(to: local)
        XCTAssertEqual(DocsExportFiles.localAsset(name, directory: legacy), local)
        let shared = assets.appendingPathComponent(name)
        try Data("shared".utf8).write(to: shared)
        XCTAssertEqual(DocsExportFiles.localAsset(name, directory: assets), shared)
        XCTAssertEqual(DocsExportFiles.localAsset(name, directory: legacy), shared)
        let link = assets.appendingPathComponent(UUID().uuidString)
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertNil(DocsExportFiles.localAsset(name, directory: link))
    }

    func testBoundedSketchExportKeepsEmptyPaperAndRequiresVerifiedBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("paper.pkdrawing")
        try PKDrawing().dataRepresentation().write(to: file)
        let pins = [file.lastPathComponent: try DocsExportFiles.fingerprint(file)]
        var images = Set<Data>()
        for background in DocsSketchBackground.allCases {
            let sketch = DocsSketchObject(drawingFilename: file.lastPathComponent, canvasWidth: 280, canvasHeight: 500,
                                          background: background)
            let image = try XCTUnwrap(DocsExportPayload.sketchImage(sketch, directory: root, reviewed: pins))
            XCTAssertEqual(image.size, CGSize(width: 280, height: 500))
            images.insert(try XCTUnwrap(image.pngData()))
            XCTAssertNil(DocsExportPayload.sketchImage(sketch, directory: root, reviewed: [:]))
        }
        XCTAssertEqual(images.count, DocsSketchBackground.allCases.count)
        try Data([1, 2]).write(to: file)
        let sketch = DocsSketchObject(drawingFilename: file.lastPathComponent)
        XCTAssertNil(DocsExportPayload.sketchImage(sketch, directory: root, reviewed: pins))
    }

    func testScopedInlineMarkupEscapesTagsAndKeepsLiteralBackticks() throws {
        let code = "\u{60}<tag>😀\u{60}"
        let body = "SECRET " + code + " HIDDEN"
        let range = (body as NSString).range(of: code)
        let rich = NSMutableAttributedString(string: body)
        rich.addAttributes([.font: DocsInlineCode.font(from: .boldSystemFont(ofSize: 16)),
                            .link: "https://private.invalid"], range: range)
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        let snap = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(body), rich: rich, caret: 0)
        let selected = try XCTUnwrap(DocsExportSource(document: note, snapshot: snap, route: DocsPageRoute(), range: range))
        let payload = DocsExportPayload(source: selected, options: .init(scope: .selection, showTitle: false),
                                        includeSubpages: false, previews: [:])
        let html = payload.text(.html)
        XCTAssertTrue(html.contains("<strong><code>\u{60}&lt;tag&gt;😀\u{60}</code></strong>"))
        XCTAssertFalse(html.contains("<tag>"))
        let md = payload.text(.markdown)
        XCTAssertTrue(md.contains("\u{60}\u{60} " + code + " \u{60}\u{60}"))
        XCTAssertEqual(payload.text(.plain), code)
        for privateValue in ["SECRET", "HIDDEN", "private.invalid"] {
            XCTAssertFalse(html.contains(privateValue))
            XCTAssertFalse(md.contains(privateValue))
        }
    }

    func testInlineCodeSelectionPreservesFontWithoutCopyingLinksOrNeighbors() throws {
        let body = "LEFT let x RIGHT"
        let rich = NSMutableAttributedString(string: body)
        let range = (body as NSString).range(of: "let x")
        rich.addAttributes([.font: DocsInlineCode.font(from: .boldSystemFont(ofSize: 15)),
                            .link: "https://private.invalid"], range: range)
        let doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        let snap = TextBlockSnapshot(noteID: doc.id, index: TextBlockIndex(body), rich: rich, caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap, route: DocsPageRoute(), range: range))
        let output = DocsExportPayload(source: source, options: .init(scope: .selection, showTitle: false),
                                       includeSubpages: false, previews: [:])
        let exported = output.richText()
        XCTAssertEqual(exported.string, "let x\n")
        let font = try XCTUnwrap(exported.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertNil(exported.attribute(.link, at: 0, effectiveRange: nil))
        let rtf = try exported.data(from: NSRange(location: 0, length: exported.length),
                                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let decoded = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil)
        XCTAssertEqual(decoded.string.trimmingCharacters(in: .newlines), "let x")
        XCTAssertNil(decoded.attribute(.link, at: 0, effectiveRange: nil))
    }

    func testNotePreviewPlacementCannotDriftToAnotherCoordinateSpace() throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "😀x")
        let legacy = CollectionReference(collectionID: UUID(), viewID: UUID())
        XCTAssertEqual(try CollectionExportRenderer.checkedPlacement(legacy, in: note).anchor, .text(0))
        let canvas = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.canvas(Vec2(1, 1))))
        XCTAssertThrowsError(try CollectionExportRenderer.checkedPlacement(canvas, in: note))
        let pages = VeritasDocument(layoutMode: .singlePage)
        XCTAssertThrowsError(try CollectionExportRenderer.checkedPlacement(canvas, in: pages))
        let missing = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.page(UUID(), Vec2(1, 1))))
        XCTAssertThrowsError(try CollectionExportRenderer.checkedPlacement(missing, in: pages))
        for position in [-1, 1, 4] {
            XCTAssertThrowsError(try CollectionExportRenderer.insertingPreviews([(position, "a")], into: note))
        }
        let copy = try CollectionExportRenderer.insertingPreviews([(2, "A"), (2, "B"), (3, "C")], into: note)
        XCTAssertEqual(copy.richBodyPlainText, "😀ABxC")
        XCTAssertEqual(note.richBodyPlainText, "😀x")
    }

    func testManageCollectionPreviewRejectsMissingAndDuplicatePlacements() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let item = try await library.collections.create(VeritasCollection(name: "List"))
        let good = CollectionReference(collectionID: item.id, viewID: item.views[0].id, placement: .init(.text(0)))
        let missing = CollectionReference(collectionID: item.id, viewID: UUID(), placement: .init(.text(0)))
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Sample")
        try note.setCollectionReferences([good, missing])
        do {
            _ = try await CollectionExportRenderer.noteData(note, links: [good, missing], store: library,
                                                           matchTheme: false, format: .markdown)
            XCTFail("A missing view must not produce a partial file")
        } catch CollectionExportError.unavailable {}
        do {
            _ = try await CollectionExportRenderer.noteData(note, links: [good, good], store: library,
                                                           matchTheme: false, format: .markdown)
            XCTFail("A duplicate placement must not repeat output")
        } catch CollectionPlacementError.stale {}
        let first = try CollectionPreview.sample(item, view: item.views[0], forExport: true)
        let unchanged = try await library.collections.save(item)
        XCTAssertEqual(unchanged.revision, item.revision)
        XCTAssertEqual(try CollectionPreview.sample(unchanged, view: unchanged.views[0], forExport: true), first)

        // An edit outside the exported view changes its source revision but none of its pixels.
        var edited = unchanged
        edited.views.append(CollectionSavedView(name: "Peer"))
        let updated = try await library.collections.save(edited)
        XCTAssertNotEqual(unchanged.revision, updated.revision)
        let second = try CollectionPreview.sample(updated, view: updated.views[0], forExport: true)
        XCTAssertEqual(first.rows, second.rows)
        XCTAssertNotEqual(first, second)
        var expected = first
        expected.exportRevision = updated.revision
        XCTAssertEqual(second, expected)
    }

    func testSavedViewOutputRejectsStaleAndUnrelatedSnapshots() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let field = CollectionField(name: "Value", kind: .text)
        let item = try await library.collections.create(VeritasCollection(name: "Report", fields: [field]))
        let original = try XCTUnwrap(item.views.first)
        let bytes = try await CollectionExportRenderer.checkedData(item: item, view: original, complete: false,
                                                                    format: .csv, store: library.collections)
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("Value"))
        var renamed = item
        renamed.name = "Changed"
        do {
            _ = try await CollectionExportRenderer.checkedData(item: renamed, view: original, complete: false,
                                                               format: .csv, store: library.collections)
            XCTFail("Accepted unsaved values with the old revision")
        } catch CollectionStoreError.staleRevision {}
        _ = try await library.collections.save(renamed)
        do {
            _ = try await CollectionExportRenderer.checkedData(item: item, view: original, complete: true,
                                                               format: .json, store: library.collections)
            XCTFail("Accepted an obsolete complete export")
        } catch CollectionStoreError.staleRevision {}
    }

    func testBoundedKanbanExportAndTargetsUseTheSameVisibleLanes() throws {
        let lanes = ["Secret", "Two", "Three", "Four"].map { CollectionChoice(name: $0) }
        let status = CollectionField(name: "Status", kind: .multipleChoice, choices: lanes)
        let title = CollectionField(name: "Title", kind: .text)
        var view = CollectionSavedView(name: "Workflow", layout: .kanban)
        view.configuration.grouping = .init(status.id)
        view.configuration.docsHiddenLanes = [lanes[0].id]
        view.configuration.docsHideUnassignedLane = true
        let shared = CollectionRecord(values: [title.id: .text("Blue"), status.id: .multipleChoice([lanes[1].id, lanes[2].id])])
        let last = CollectionRecord(values: [title.id: .text("Last"), status.id: .multipleChoice([lanes[3].id])])
        let item = VeritasCollection(name: "Sample", fields: [title, status], records: [
            CollectionRecord(values: [title.id: .text("Secret"), status.id: .multipleChoice([lanes[0].id])]),
            CollectionRecord(values: [title.id: .text("Unassigned")]), shared, last
        ], views: [view])
        let compact = try CollectionPreview.sample(item, view: view, docs: true)
        let exported = try CollectionPreview.sample(item, view: view, forExport: true)
        XCTAssertEqual(exported.count, 2)
        XCTAssertEqual(exported.rows, compact.rows)
        XCTAssertEqual(exported.columns, ["Two (1)", "Three (1)", "Four (1)"])
        let targets = try XCTUnwrap(compact.docs)
        XCTAssertEqual(targets.columns.compactMap { $0 }, lanes.dropFirst().map(\.id))
        XCTAssertEqual(targets.recordIDs.compactMap { $0 }, [shared.id, shared.id, last.id])
        view.configuration.docsHiddenLanes = Set(lanes.map(\.id))
        let empty = try CollectionPreview.sample(item, view: view, forExport: true)
        XCTAssertEqual(empty.count, 0)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertTrue(empty.columns.isEmpty)
    }

    func testDirectExportShortcutsKeepOnlyTheSelectedRowsAndRejectStaleIDs() throws {
        let body = "RED1\nOMIT2\nBLUE3"
        let blocks = [TextBlock(), TextBlock(), TextBlock()]
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 7, offset: 0)
        let frames = blocks.indices.map { CGRect(x: 0, y: CGFloat($0 * 44), width: 200, height: 44) }
        let layout = try DocsDirectLayout(session: session, note: note, text: frames, placements: [], tops: [:], zoom: 1)
        let origin = DocsInsertionOrigin(mount: UUID(), route: DocsPageRoute(), edit: 3, secondary: true)
        let ids: Set<UUID> = [blocks[0].id, blocks[2].id]
        func source(_ selected: Set<UUID>, _ format: DocsExportFormat, _ live: TextBlockSnapshot) -> DocsExportSource? {
            DocsExportSource.selectedBlocks(selected, layout: layout, document: note, live: live,
                                            origin: origin, revision: 7, format: format, reviewBackup: false)
        }
        for format in DocsExportFormat.allCases {
            let current = try XCTUnwrap(source(ids, format, snapshot))
            XCTAssertEqual(current.initialFormat, format)
            XCTAssertEqual(current.initialScope, .selection)
            XCTAssertEqual(current.selection.count, 2)
            XCTAssertNil(source(ids.union([UUID()]), format, snapshot))
            XCTAssertNil(source([], format, snapshot))
        }
        let changed = TextBlockSnapshot(noteID: note.id, index: index,
                                        rich: NSAttributedString(string: "PINK\nOMIT2\nBLUE3"), caret: 0)
        XCTAssertNil(source(ids, .pdf, changed))
    }

    func testSelectedBreakLabelsSurviveWithoutAdjacentExcludedParagraphs() throws {
        let body = "HIDDEN\nFIRST\nOMIT\nSECOND\n\nLAST"
        let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(),
                      TextBlock(content: .pageBreak), TextBlock(content: .pageBreak), TextBlock()]
        var note = VeritasDocument(title: "HIDDEN", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = blocks
        let snapshot = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(body, saved: blocks),
                                         rich: NSAttributedString(string: body), caret: 0)
        var pick = DocsDirectLayout.Pick()
        pick.covered = IndexSet([1, 3, 4, 5])
        let source = try XCTUnwrap(DocsExportSource(document: note, snapshot: snapshot, route: DocsPageRoute(), pick: pick))
        var options = DocsExportOptions(scope: .selection)
        options.showTitle = false
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [:])
        let pdf = try XCTUnwrap(PDFDocument(data: payload.pdf(directory: FileManager.default.temporaryDirectory)))
        XCTAssertEqual(pdf.pageCount, 3)
        for (index, label) in ["FIRST", "SECOND", "LAST"].enumerated() {
            XCTAssertTrue(try XCTUnwrap(pdf.page(at: index)?.string).contains(label))
        }
        for output in [payload.text(.markdown), payload.text(.html), payload.text(.plain),
                       payload.richText().string, try XCTUnwrap(pdf.string)] {
            for label in ["FIRST", "SECOND", "LAST"] {
                XCTAssertEqual(output.components(separatedBy: label).count, 2)
            }
            XCTAssertFalse(output.contains("HIDDEN"))
            XCTAssertFalse(output.contains("OMIT"))
        }
    }

    func testSharedBackupRejectsIncompletePrivateBoardReferences() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        try store.saveManifest(.init())
        let original = try DocsPrivateBoardStore.stageNew(title: "Board", store: store)
        var parent = VeritasDocument(title: "Owner", layoutMode: .textDocument, richBodyPlainText: "Board")
        parent.textBlocks = [TextBlock(content: .whiteboard(original.id))]
        parent.docsPrivateBoards = [original]
        var board = try DocsPrivateBoardStore.loadPayload(original, parentID: parent.id, store: store)
        let data = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { _ in }
        let name = try store.importDeduplicatedAssetDataOrThrow(data, fileExtension: "png")
        board.images.append(VeritasImageObject(assetFilename: name, rect: RectD(x: 0, y: 0, width: 4, height: 4)))
        let valid = try DocsPrivateBoardStore.commit(board, entry: original, expectedRevision: original.revision,
                                                       into: parent, store: store, previewData: data).updatedParent
        var missing = valid
        missing.docsPrivateBoards?[0].assetRefs = []
        var extra = parent
        extra.docsPrivateBoards?[0].assetRefs = try XCTUnwrap(valid.docsPrivateBoards?.first?.assetRefs)
        let manager = FilesFolderBackupManager()
        for invalid in [missing, extra] {
            try store.saveDocument(invalid)
            XCTAssertThrowsError(try PDFAndExportManager.exportVeritasArchive(
                document: invalid, assetDirectory: store.assetDirectory(for: invalid.id)))
            let folder = await manager.prepareBackupStagingFolder(store: store)
            let zip = await manager.preparePortableZipBackup(store: store)
            let single = await manager.prepareSingleFileCloudBackup(store: store)
            XCTAssertNil(folder)
            XCTAssertNil(zip)
            XCTAssertNil(single)
        }
        try store.saveDocument(valid)
        let bytes = try PDFAndExportManager.exportVeritasArchive(document: valid, assetDirectory: store.assetDirectory(for: valid.id))
        let restored = try PDFAndExportManager.importVeritasArchive(from: bytes)
        XCTAssertEqual(restored.assets[name], data)
        let folder = await manager.prepareBackupStagingFolder(store: store)
        XCTAssertNotNil(folder)
        manager.cleanupBackupStagingFolder()
    }

    func testRestartOfInterruptedProviderAndPeerOnlyNote() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let first = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("A"))
        let second = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("B"))
        let directory = root.appendingPathComponent("VeritasBackup")
        let a = VeritasDocument(title: "A")
        let b = VeritasDocument(title: "B")
        try first.saveDocument(a)
        try second.saveDocument(b)
        try first.saveManifest(.init(summaries: [.init(from: a)]))
        try second.saveManifest(.init(summaries: [.init(from: b)]))
        try FilesFolderBackupManager.publishFolder(to: directory, store: first)
        try FilesFolderBackupManager.publishFolder(to: directory, store: second)
        let note = directory.appendingPathComponent("Notes/\(a.id.uuidString).veritas.json")
        let old = try Data(contentsOf: note)
        let changed = Data("interrupted".utf8)
        let transaction = try FilesFolderBackupManager.FolderPublication(directory, store: second)
        try transaction.stage(changed, at: note)
        try transaction.prepare()
        try changed.write(to: note, options: .atomic)
        XCTAssertThrowsError(try FilesFolderBackupManager.FolderPublication.recover(
            in: directory, receipts: first.rootDirectory.appendingPathComponent("BackupReceipts")))
        XCTAssertEqual(try Data(contentsOf: note), changed)
        try FilesFolderBackupManager.FolderPublication.recover(in: directory, receipts: second.rootDirectory.appendingPathComponent("BackupReceipts"))
        XCTAssertEqual(try Data(contentsOf: note), old)
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("C"))
        try target.saveManifest(.init())
        let count = await FilesFolderBackupManager().restoreFromCloudFolder(from: directory, into: target)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(try target.loadDocument(id: a.id).title, "A")
        XCTAssertEqual(try target.loadDocument(id: b.id).title, "B")
        let catalog = directory.appendingPathComponent("manifest.json")
        let prior = try Data(contentsOf: catalog)
        try fm.removeItem(at: note)
        XCTAssertThrowsError(try FilesFolderBackupManager.publishFolder(to: directory, store: second))
        XCTAssertEqual(try Data(contentsOf: catalog), prior)
        try old.write(to: note)
        try first.deleteDocumentPermanently(id: a.id)
        try first.saveManifest(.init())
        try FilesFolderBackupManager.publishFolder(to: directory, store: first)
        XCTAssertFalse(fm.fileExists(atPath: note.path))
        XCTAssertTrue(fm.fileExists(atPath: directory.appendingPathComponent("Notes/\(b.id.uuidString).veritas.json").path))
    }

    func testBackupRefusesMissingCataloguedNoteAcrossDestinations() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = VeritasLibraryStore(rootDirectory: root)
        let missing = VeritasDocument(title: "Missing source")
        try source.saveManifest(.init(summaries: [NoteCardSummary(from: missing)]))
        let manager = FilesFolderBackupManager()
        defer { manager.cleanupBackupStagingFolder() }
        let folder = await manager.prepareBackupStagingFolder(store: source)
        XCTAssertNil(folder)
        XCTAssertTrue(manager.statusMessage.contains("Incomplete local library"))
        let zip = await manager.preparePortableZipBackup(store: source)
        XCTAssertNil(zip)
        XCTAssertTrue(manager.statusMessage.contains("Incomplete local library"))
        let archive = await manager.prepareSingleFileCloudBackup(store: source)
        XCTAssertNil(archive)
        XCTAssertTrue(manager.statusMessage.contains("Incomplete local library"))
        try source.saveDocument(missing)
        let retry = await manager.prepareBackupStagingFolder(store: source)
        XCTAssertEqual(retry?.count, 1)
    }

    @MainActor
    func testSeparatedMiddleKeepsPeerCaptionsThroughEditorAndPrint() throws {
        let group = UUID()
        let trio = (0..<3).map { index -> VeritasImageObject in
            var image = VeritasImageObject(assetFilename: "\(index).png",
                rect: RectD(x: 0, y: 0, width: 210, height: 120), placement: .anchored, anchorCharIndex: 2)
            image.groupID = group
            image.caption = "Photo \(index)"
            return image
        }
        let visible = Set(trio.map(\.id))
        let separate = try XCTUnwrap(DocsPhotoRows.edit(.separate, id: trio[1].id, images: trio, visible: visible))
        let swapped = try XCTUnwrap(DocsPhotoRows.edit(.swap, id: trio[0].id, images: separate, visible: visible))
        let reopened = try JSONDecoder().decode([VeritasImageObject].self, from: JSONEncoder().encode(swapped))
        for images in [separate, swapped, reopened] {
            let layout = DocsPhotoRows(images, width: 420, captions: [:])
            XCTAssertEqual(layout.slots[images[2].id]?.leader, images[0].id)
            XCTAssertNil(images[1].groupID)
            var source = images.map { DocsExportPlan.Fragment.image($0) }
            let ordered = DocsExportPayload.printFragments(source)
            XCTAssertEqual(ordered.count, 3)
            let pair = DocsExportPayload.photoRow(at: 0, in: ordered)
            XCTAssertEqual(pair.map(\.id), [images[0].id, images[2].id])
            XCTAssertEqual(pair.map(\.caption), [images[0].caption, images[2].caption])
            XCTAssertEqual(DocsExportPayload.photoRow(at: 2, in: ordered).map(\.id), [trio[1].id])
            source[1] = .pageBreak(blockID: nil)
            XCTAssertEqual(DocsExportPayload.photoRow(at: 0, in: DocsExportPayload.printFragments(source)).count, 1)
            var other = images[1]
            other.anchorCharIndex = 7
            source[1] = .image(other)
            XCTAssertEqual(DocsExportPayload.photoRow(at: 0, in: DocsExportPayload.printFragments(source)).count, 1)
        }
        let original = DocsExportPayload.printFragments(trio.map { .image($0) })
        XCTAssertEqual(DocsExportPayload.photoRow(at: 0, in: original).map(\.id), trio.map(\.id))
    }

    func testRestoreRejectsPrivateRootDuplicateBoardsAndUnverifiedRawAssets() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var note = VeritasDocument(title: "Copy", layoutMode: .textDocument)
        let bytes = Data("verified".utf8)
        let name = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "pdf")
        note.images = [VeritasImageObject(assetFilename: name, rect: RectD(x: 0, y: 0, width: 10, height: 10))]
        let raw = try PDFAndExportManager.exportVeritasArchive(document: note)
        XCTAssertThrowsError(try PDFAndExportManager.importVeritasArchive(from: raw, store: VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Empty"))))
        XCTAssertEqual(try PDFAndExportManager.importVeritasArchive(from: raw, store: store).assets[name], bytes)
        try Data("different".utf8).write(to: store.globalAssetURL(for: name))
        XCTAssertThrowsError(try PDFAndExportManager.importVeritasArchive(from: raw, store: store))
        note.images = []
        let board = DocsPrivateBoardRules.makeInitialBoard(title: "Private")
        let privateRaw = try PDFAndExportManager.exportVeritasArchive(document: board)
        XCTAssertThrowsError(try PDFAndExportManager.importVeritasArchive(from: privateRaw))
        let entry = DocsPrivateBoard(title: "Board", payloadFilename: "board.json")
        note.docsPrivateBoards = [entry, entry]
        let duplicate = try PDFAndExportManager.exportVeritasArchive(document: note)
        XCTAssertThrowsError(try PDFAndExportManager.importVeritasArchive(from: duplicate))
    }

    func testRestorePublicationRollsBackEarlierNoteAndKeepsManifest() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let old = VeritasDocument(title: "Original")
        var changed = old
        changed.title = "Replacement"
        let second = VeritasDocument(title: "Second")
        try store.saveDocument(old)
        var catalog = VeritasLibraryStore.LibraryManifest()
        catalog.summaries = [NoteCardSummary(from: old)]
        try store.saveManifest(catalog)
        let before = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        catalog.summaries = [NoteCardSummary(from: changed), NoteCardSummary(from: second)]
        var loaded = [UUID]()
        XCTAssertThrowsError(try store.publishRestoredNotes([old.id, second.id], manifest: catalog) { id in
            loaded.append(id)
            guard id == old.id else { throw CocoaError(.fileWriteNoPermission) }
            return changed
        })
        XCTAssertEqual(loaded, [old.id, second.id])
        XCTAssertEqual(try store.loadDocument(id: old.id).title, old.title)
        XCTAssertThrowsError(try store.loadDocument(id: second.id))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("manifest.json")), before)
        try store.publishRestoredNotes([old.id, second.id], manifest: catalog) { $0 == old.id ? changed : second }
        XCTAssertEqual(try store.loadDocument(id: old.id).title, changed.title)
        XCTAssertEqual(try store.loadDocument(id: second.id).title, second.title)
    }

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
        try PDFAndExportManager.installRestoredAssets(assets, into: &restored.document,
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

    func testFolderPreparesAllRequiredAssetsBeforePublishingNotes() async throws {
        for position in 0..<3 { try await verifyFolderPreflight(position) }
    }

    private func verifyFolderPreflight(_ position: Int) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Source"))
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Target"))
        try source.saveManifest(.init())
        try target.saveManifest(.init())
        let first = VeritasDocument(id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(position == 0 ? 2 : 1)")),
                                    title: "First", layoutMode: .textDocument)
        var missing = VeritasDocument(id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(position + 1)")),
                                      title: "Second", layoutMode: .textDocument)
        let last = VeritasDocument(id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(position == 2 ? 2 : 3)")),
                                   title: "Third", layoutMode: .textDocument)
        let data = Data("synthetic-photo".utf8)
        let asset = try source.importDeduplicatedAssetDataOrThrow(data, fileExtension: "png")
        missing.images = [VeritasImageObject(assetFilename: asset, rect: RectD(x: 0, y: 0, width: 100, height: 50))]
        try source.saveDocument(first)
        try source.saveDocument(missing)
        try source.saveDocument(last)
        let sticker = Data("sticker".utf8)
        try PDFAndExportManager.installOriginal("fixture.png", bytes: sticker, directory: source.stickersDirectory)
        let manager = FilesFolderBackupManager()
        let staging = await manager.prepareBackupStagingFolder(store: source)
        let folder = try XCTUnwrap(staging)
        defer { manager.cleanupBackupStagingFolder() }
        let file = folder.url.appendingPathComponent("Notes/\(missing.id.uuidString).veritas.json")
        let original = try Data(contentsOf: file)
        try fm.removeItem(at: file)
        var count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(manager.statusMessage.contains("Incomplete backup"))
        try Data(contentsOf: folder.url.appendingPathComponent("Notes/\(first.id.uuidString).veritas.json"))
            .write(to: file)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(manager.statusMessage.contains("identity or digest"))
        try (original + Data([32])).write(to: file, options: .atomic)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(manager.statusMessage.contains("identity or digest"))
        try original.write(to: file, options: .atomic)
        let destination = target.stickersDirectory.appendingPathComponent("fixture.png")
        let remote = folder.url.appendingPathComponent("Stickers/fixture.png")
        try Data("changed".utf8).write(to: remote)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        try fm.removeItem(at: remote)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        XCTAssertFalse(fm.fileExists(atPath: destination.path))
        try sticker.write(to: remote)
        let bytes = folder.url.appendingPathComponent("Assets/" + asset)
        try Data(repeating: 66, count: data.count).write(to: bytes)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        try fm.removeItem(at: bytes)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(manager.statusMessage.contains("Missing required asset: " + asset))
        XCTAssertThrowsError(try target.loadDocument(id: first.id))
        XCTAssertThrowsError(try target.loadDocument(id: missing.id))
        XCTAssertThrowsError(try target.loadDocument(id: last.id))
        XCTAssertFalse(fm.fileExists(atPath: destination.path))
        try data.write(to: bytes)
        count = await manager.restoreFromCloudFolder(from: folder.url, into: target)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(try Data(contentsOf: destination), sticker)
        XCTAssertEqual(try target.loadDocument(id: last.id).title, last.title)
        XCTAssertEqual(try target.loadDocument(id: first.id).title, first.title)
        XCTAssertEqual(try target.loadDocument(id: missing.id).images.first?.assetFilename, asset)
        try fm.removeItem(at: source.globalAssetURL(for: asset))
        let rejected = await manager.prepareBackupStagingFolder(store: source)
        XCTAssertNil(rejected)
        XCTAssertTrue(manager.statusMessage.contains("Missing required asset"))
    }

    func testAuditArchiveRejectsFutureIncompleteAndCorruptSources() throws {
        let doc = try fixture().0.document
        let raw = try PDFAndExportManager.exportVeritasArchive(document: doc)
        let object = try JSONSerialization.jsonObject(with: raw)
        for version in [2, 900] {
            let payload = try JSONSerialization.data(withJSONObject: [
                "formatVersion": version, "document": object, "assets": [:] as [String: String]
            ] as [String: Any])
            XCTAssertThrowsError(try PDFAndExportManager.importVeritasArchive(from: payload))
        }
        let empty = VeritasDocument(title: "Control", layoutMode: .textDocument)
        let control = try PDFAndExportManager.exportVeritasArchive(document: empty)
        let future = try JSONSerialization.data(withJSONObject: [
            "formatVersion": 900, "document": try JSONSerialization.jsonObject(with: control),
            "assets": [:] as [String: String]
        ] as [String: Any])
        XCTAssertThrowsError(try PDFAndExportManager.importVeritasArchive(from: future))
        XCTAssertEqual(try PDFAndExportManager.importVeritasArchive(from: control).document.id, empty.id)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let directory = store.assetDirectory(for: doc.id)
        XCTAssertThrowsError(try PDFAndExportManager.exportVeritasArchive(document: doc, assetDirectory: directory))
        let bytes = Data("expected".utf8)
        let name = try store.importDeduplicatedAssetDataOrThrow(bytes, fileExtension: "pdf")
        try Data("corrupt".utf8).write(to: store.globalAssetURL(for: name))
        XCTAssertThrowsError(try PDFAndExportManager.installAsset(name, bytes: bytes, directory: directory, store: store))
        XCTAssertThrowsError(try PDFAndExportManager.installAsset("../escape.m4a", bytes: bytes, directory: directory, store: store))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let audio = directory.appendingPathComponent("legacy.m4a")
        try Data("prior".utf8).write(to: audio)
        XCTAssertThrowsError(try PDFAndExportManager.installAsset("legacy.m4a", bytes: bytes, directory: directory, store: store))
        XCTAssertEqual(try Data(contentsOf: audio), Data("prior".utf8))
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
        let original = doc
        XCTAssertThrowsError(try PDFAndExportManager.installAsset(
            "test.m4a", bytes: bytes, directory: directory, store: store)) { error in
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
        }
        XCTAssertThrowsError(try PDFAndExportManager.installRestoredAssets(
            ["test.m4a": bytes, "private.pdf": bytes], into: &doc, assetDirectory: directory, store: store))
        XCTAssertEqual(doc, original)
        XCTAssertFalse(fm.fileExists(atPath: directory.appendingPathComponent("test.m4a").path))
        XCTAssertThrowsError(try Data(contentsOf: store.resolveAssetURL(filename: "private.pdf", noteID: doc.id)))
        let writable = root.appendingPathComponent("Retry")
        let retryStore = VeritasLibraryStore(rootDirectory: writable)
        let retryDir = retryStore.assetDirectory(for: doc.id)
        XCTAssertEqual(try PDFAndExportManager.installAsset("test.m4a", bytes: bytes,
            directory: retryDir, store: retryStore), "test.m4a")
        XCTAssertEqual(try Data(contentsOf: retryDir.appendingPathComponent("test.m4a")), bytes)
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
        let reviewed = try DocsExportFiles.bundleFingerprints(output.fragments, directory: assets)
        try Data([3, 2, 1]).write(to: assets.appendingPathComponent("a.pdf"))
        XCTAssertThrowsError(try output.writeBundle(directory: assets, reviewed: reviewed))
        try bytes.write(to: assets.appendingPathComponent("a.pdf"))
        let bundle = try output.writeBundle(directory: assets, reviewed: reviewed)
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

    func testPhase10ReviewRefusesStaleRowsAndHiddenFilenames() throws {
        let (source, link, rows) = try fixture()
        var options = DocsExportOptions(scope: .activePage, showTitle: false, includeCollectionPreviews: true)
        func ticket() -> DocsExportRequest {
            DocsExportRequest(sourceID: source.id, generation: UUID(), options: options, includeSubpages: false)
        }
        let divider = VeritasDividerAttachment(isDark: false, width: 200, rule: .dotted)
        let rich = NSAttributedString(attachment: divider)
        let note = VeritasDocument(title: "Legacy", layoutMode: .textDocument, richBodyPlainText: "---")
        let snap = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(rich.string), rich: rich, caret: 0)
        let legacy = try XCTUnwrap(DocsExportSource(document: note, snapshot: snap, route: DocsPageRoute()))
        XCTAssertEqual(try legacy.fullBackupDocument(), note)
        var stale = note
        stale.richBodyPlainText = "newer"
        let changed = try XCTUnwrap(DocsExportSource(document: stale, snapshot: snap, route: DocsPageRoute()))
        XCTAssertThrowsError(try changed.fullBackupDocument())

        let accepted = ticket()
        let saved = [link.id: rows]
        let review = try XCTUnwrap(accepted.review(source, rows: saved))
        XCTAssertTrue(review.accepts(accepted, current: saved))
        XCTAssertFalse(review.accepts(ticket(), current: saved))
        XCTAssertFalse(review.accepts(accepted, current: [:]))
        XCTAssertNil(accepted.review(source, rows: [:]))
        XCTAssertNil(accepted.review(try fixture().0, rows: saved))
        XCTAssertEqual(review.payload.title, "Document")
        XCTAssertFalse(review.payload.text(.html).contains("FORBIDDEN-B"))
        XCTAssertTrue(review.payload.text(.plain).contains("Public <Item>"))
        options.includeCollectionPreviews = false
        XCTAssertNil(ticket().review(source, rows: saved))
        let off = try XCTUnwrap(ticket().review(source, rows: [:]))
        XCTAssertFalse(off.payload.text(.plain).contains("Public <Item>"))
        XCTAssertTrue(off.references.isEmpty)
    }

    func testPrintGroupsOnlyContiguousPhotosAtOneAnchor() {
        let group = UUID()
        let row = (0..<3).map { n -> VeritasImageObject in
            var image = VeritasImageObject(assetFilename: "\(n).png", rect: RectD(x: 0, y: 0, width: 200, height: 120),
                                           placement: .anchored, anchorCharIndex: 1)
            image.groupID = group
            return image
        }
        var fragments = row.map { DocsExportPlan.Fragment.image($0) }
        XCTAssertEqual(DocsExportPayload.photoRow(at: 0, in: fragments).map(\.id), row.map(\.id))
        fragments[1] = .pageBreak(blockID: nil)
        XCTAssertEqual(DocsExportPayload.photoRow(at: 0, in: fragments).count, 1)
        var other = row[2]
        other.anchorCharIndex = 2
        fragments[1] = .image(other)
        XCTAssertEqual(DocsExportPayload.photoRow(at: 0, in: fragments).count, 1)
    }

    func testPhase10TrailingBreakAndTallGridKeepLastPrintedLine() throws {
        // A break carrying text must print that text. Only adjacent empty
        // break rows can coalesce without discarding content.
        let body = "FIRST\n\n\nLAST\n"
        var doc = VeritasDocument(title: "Print", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(content: .pageBreak),
                          TextBlock(), TextBlock(content: .pageBreak)]
        let directory = FileManager.default.temporaryDirectory
        for paper in DocsExportPaperSize.allCases {
            for orientation in DocsExportOrientation.allCases {
                let options = DocsExportOptions(paperSize: paper, orientation: orientation, showTitle: false)
                let bytes = DocsExportRenderer.renderPDF(title: "", body: body, document: doc,
                                                         options: options, assetDirectory: directory)
                let pdf = try XCTUnwrap(PDFDocument(data: bytes))
                XCTAssertEqual(pdf.pageCount, 2)
                XCTAssertTrue(try XCTUnwrap(pdf.page(at: 0)?.string).contains("FIRST"))
                XCTAssertTrue(try XCTUnwrap(pdf.page(at: 1)?.string).contains("LAST"))

                var labeled = doc
                labeled.richBodyPlainText = "FIRST\nBreak\nBreak\nLAST\nEnd"
                let labeledBytes = DocsExportRenderer.renderPDF(title: "", body: labeled.richBodyPlainText,
                    document: labeled, options: options, assetDirectory: directory)
                let printed = try XCTUnwrap(PDFDocument(data: labeledBytes))
                XCTAssertEqual(printed.pageCount, 3)
                XCTAssertTrue(try XCTUnwrap(printed.page(at: 0)?.string).contains("Break"))
                XCTAssertTrue(try XCTUnwrap(printed.page(at: 1)?.string).contains("Break"))
                let last = try XCTUnwrap(printed.page(at: 2)?.string)
                XCTAssertTrue(last.contains("LAST"))
                XCTAssertTrue(last.contains("End"))
                XCTAssertEqual(try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox).width,
                               CGFloat(options.pageSizePoints.width), accuracy: 0.1)
            }
        }
        var grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 240, height: 70), rows: 2, columns: 2)
        grid.setHeaders(row: true, column: false)
        grid.cells[0].text = "Metric"
        grid.cells[2].text = String(repeating: "wrap this value\n", count: 120) + "GRIDTAIL"
        doc.tables = [grid]
        let bytes = DocsExportRenderer.renderPDF(title: "", body: body, document: doc,
                                                 options: .init(showTitle: false), assetDirectory: directory)
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertGreaterThan(pdf.pageCount, 3)
        let last = try XCTUnwrap(pdf.page(at: pdf.pageCount - 1)?.string)
        XCTAssertTrue(last.contains("GRIDTAIL"))
        XCTAssertTrue(last.contains("Metric"))
    }

    func testPhase10PreviewBytesAndCopyUseOnlyAcceptedScope() throws {
        let (source, _, _) = try fixture()
        for format in DocsExportFormat.allCases {
            let options = DocsExportOptions(scope: .activePage, format: format)
            let payload = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [:])
            let artifact = try payload.render(directory: FileManager.default.temporaryDirectory)
            let data = artifact.bytes
            XCTAssertFalse(data.isEmpty)
            let text: String
            switch artifact {
            case .pdf: text = try XCTUnwrap(PDFDocument(data: data)?.string)
            case .image(_, let image, let cropped):
                XCTAssertEqual(try XCTUnwrap(UIImage(data: data)).size, image.size)
                XCTAssertFalse(cropped)
                continue
            case .word(let output):
                XCTAssertEqual(data, output.bytes)
                XCTAssertEqual(format.fileExtension, "docx")
                text = output.preview
            case .rich(_, let decoded): text = decoded.string
            case .text(let value):
                XCTAssertEqual(data, Data(value.utf8))
                text = value
            }
            XCTAssertTrue(text.contains("Alpha"))
            XCTAssertFalse(text.contains("Nested"))
            XCTAssertFalse(text.contains("FORBIDDEN-B"))
        }
    }

    func testPhase10BundleRejectsShortAndMislabeledFiles() throws {
        let (source, _, _) = try fixture()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("note")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = DocsExportPayload(source: source, options: .init(scope: .activePage, format: .markdown),
                                       includeSubpages: false, previews: [:])
        try Data([1]).write(to: dir.appendingPathComponent("a.pdf"))
        XCTAssertThrowsError(try output.writeBundle(directory: dir))
        let wrong = String(repeating: "0", count: 64) + ".pdf"
        try Data([1, 2, 3]).write(to: dir.appendingPathComponent(wrong))
        XCTAssertThrowsError(try DocsExportFiles.fingerprint(dir.appendingPathComponent(wrong)))
    }

    func testPhase10VerifiedArchiveRecoversAndKeepsEqualTitlePriorCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("Assets", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let (source, _, _) = try fixture()
        let doc = source.document
        try Data("ONE".utf8).write(to: dir.appendingPathComponent("a.pdf"))
        do {
            let unexpected = try await DocsExportArchive.prepare(doc, directory: dir)
            try? fm.removeItem(at: unexpected.deletingLastPathComponent())
            XCTFail("Missing private attachment was published")
        } catch DocsExportArchive.Failure.missing(_) {}
        try Data("TWO!".utf8).write(to: dir.appendingPathComponent("private.pdf"))
        let first = try await DocsExportArchive.prepare(doc, directory: dir)
        defer { try? fm.removeItem(at: first.deletingLastPathComponent()) }
        let prior = try Data(contentsOf: first)
        // Keep the conflicting global and legacy files inside our disposable root.
        let nested = dir.appendingPathComponent(doc.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: false)
        try Data("BAD".utf8).write(to: nested.appendingPathComponent("a.pdf"))
        XCTAssertEqual(DocsExportFiles.localAsset("private.pdf", directory: nested)?.standardizedFileURL,
                       dir.appendingPathComponent("private.pdf").standardizedFileURL)
        do {
            _ = try await DocsExportArchive.prepare(doc, directory: nested)
            XCTFail("Conflicting roots were accepted")
        } catch DocsExportArchive.Failure.invalidAsset(_) {}
        let second = try await DocsExportArchive.prepare(doc, directory: dir)
        defer { try? fm.removeItem(at: second.deletingLastPathComponent()) }
        XCTAssertNotEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent())
        XCTAssertEqual(try Data(contentsOf: first), prior)
        let decoded = try PDFAndExportManager.importVeritasArchive(from: prior)
        XCTAssertEqual(decoded.assets, ["a.pdf": Data("ONE".utf8), "private.pdf": Data("TWO!".utf8)])
        XCTAssertEqual(decoded.document.collectionReferences, doc.collectionReferences)
        XCTAssertEqual(decoded.document.textBlocks, doc.textBlocks)
        try Data().write(to: dir.appendingPathComponent("a.pdf"))
        do {
            _ = try await DocsExportArchive.prepare(doc, directory: dir)
            XCTFail("Truncated input was accepted")
        } catch DocsExportArchive.Failure.invalidAsset(_) {}
        XCTAssertEqual(try Data(contentsOf: first), prior)
    }

    func testPhase10ArchiveRejectsFutureSchemaAndDanglingBoard() throws {
        let (source, _, _) = try fixture()
        var doc = source.document
        doc.docsPrivateBoards = [DocsPrivateBoard(title: "Board", schemaVersion: 999, payloadFilename: "x.json")]
        XCTAssertThrowsError(try DocsExportArchive.inventory(doc))
        doc.docsPrivateBoards = nil
        let repeated = TextBlock()
        doc.textBlocks = [repeated, repeated]
        XCTAssertThrowsError(try DocsExportArchive.inventory(doc))
        XCTAssertThrowsError(try DocsExportArchive.checkVersion(Data(#"{"formatVersion":3}"#.utf8)))
        XCTAssertThrowsError(try DocsExportArchive.checkVersion(Data([0, 1])))
        let board = DocsPrivateBoardRules.makeInitialBoard(title: "Parent-only")
        let payload = try DocsPrivateBoardStore.makeEncoder().encode(board)
        let manifest = DocsPrivateBoard(id: board.id, title: "Board", payloadFilename: "board.json",
                                        assetRefs: [.init(assetFilename: "old.png")])
        XCTAssertThrowsError(try DocsExportArchive.checkBoard(manifest, bytes: payload))
    }

    func testPhase10CapEdgesAndSameValuesWithNewRevision() throws {
        for delta in -1...1 {
            let fields = (0..<(8 + delta)).map { CollectionField(name: "Column \($0)", kind: .text) }
            let value = String(repeating: "é", count: 160 + delta)
            let records = (0..<(20 + delta)).map { _ in
                CollectionRecord(values: [fields[0].id: .text(value)], pageText: "BODY6")
            }
            let view = CollectionSavedView(name: "Approved")
            let id = UUID()
            func readRows() throws -> DocsExportRows {
                let saved = VeritasCollection(id: id, name: "Blue", fields: fields, records: records, views: [view])
                return try DocsExportRows(item: saved, viewID: view.id)
            }
            let rows = try readRows()
            XCTAssertEqual(rows.records.count, min(20, records.count))
            XCTAssertEqual(rows.headings.count, min(8, fields.count))
            XCTAssertEqual(rows.records[0][0].count, min(160, value.count))
            XCTAssertEqual(rows.shortened, delta > 0)
            XCTAssertFalse(rows.text.contains("BODY6"))
            let changed = try readRows()
            XCTAssertEqual(rows.records, changed.records)
            XCTAssertNotEqual(rows, changed)
        }
    }

    func testPhase11RawDocumentToArchiveAndRestartKeepsCodeIdentity() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("source"))
        let old = TextBlock(content: .code(.plain, "  x = 1\n// café 👋"))
        var extended = TextBlock(content: .code(.plain, "  /future"))
        extended.codeLanguageID = "future-language"
        extended.codeThemeID = "future-theme"
        var note = VeritasDocument(title: "Compatibility", layoutMode: .textDocument,
                                   richBodyPlainText: "Code\nCode")
        note.textBlocks = [old, extended]
        // Exercise the raw pre-bundle input path with an omitted pair and an unfamiliar pair.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let raw = try encoder.encode(note)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let blocks = try XCTUnwrap(object["textBlocks"] as? [[String: Any]])
        let first = try XCTUnwrap(blocks.first)
        XCTAssertNil(first["codeLanguageID"])
        XCTAssertNil(first["codeThemeID"])
        let input = try PDFAndExportManager.importVeritasArchive(from: raw)
        XCTAssertTrue(input.assets.isEmpty)
        XCTAssertEqual(input.document.textBlocks, [old, extended])

        let file = try await DocsExportArchive.prepare(input.document, directory: store.assetDirectory(for: note.id))
        defer { try? fm.removeItem(at: file.deletingLastPathComponent()) }
        let bytes = try Data(contentsOf: file)
        try DocsExportArchive.checkVersion(bytes)
        let output = try PDFAndExportManager.importVeritasArchive(from: bytes)
        XCTAssertTrue(output.assets.isEmpty)
        XCTAssertEqual(output.document.id, note.id)
        let destination = root.appendingPathComponent("restored")
        try VeritasLibraryStore(rootDirectory: destination).saveDocument(output.document)
        let reopened = try VeritasLibraryStore(rootDirectory: destination).loadDocument(id: note.id)
        XCTAssertEqual(reopened.textBlocks, [old, extended])
        XCTAssertEqual(reopened.richBodyPlainText, note.richBodyPlainText)
    }

    func testPhase10PrivateBoardSurvivesIsolatedRestartEditAndReexport() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("original"))
        let original = try DocsPrivateBoardStore.stageNew(title: "Board", store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument, richBodyPlainText: "Board")
        parent.textBlocks = [TextBlock(content: .whiteboard(original.id))]
        parent.docsPrivateBoards = [original]
        var board = try DocsPrivateBoardStore.loadPayload(original, parentID: parent.id, store: store)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let name = try store.importDeduplicatedAssetDataOrThrow(image, fileExtension: "png")
        for x in [0.0, 20.0] {
            board.images.append(VeritasImageObject(assetFilename: name, rect: RectD(x: x, y: 0, width: 12, height: 12)))
        }
        parent = try DocsPrivateBoardStore.commit(board, entry: original, expectedRevision: original.revision,
                                                  into: parent, store: store, previewData: image).updatedParent
        let first = try await DocsExportArchive.prepare(parent, directory: store.assetDirectory(for: parent.id))
        defer { try? fm.removeItem(at: first.deletingLastPathComponent()) }
        var copy = try PDFAndExportManager.importVeritasArchive(from: Data(contentsOf: first))
        let fresh = root.appendingPathComponent("offline")
        let offline = VeritasLibraryStore(rootDirectory: fresh)
        let assets = copy.assets
        let directory = offline.assetDirectory(for: parent.id)
        try PDFAndExportManager.installRestoredAssets(assets, into: &copy.document, assetDirectory: directory, store: offline)
        let entry = try XCTUnwrap(copy.document.docsPrivateBoards?.first)
        var edited = try DocsPrivateBoardStore.loadPayload(entry, parentID: parent.id, store: offline)
        XCTAssertEqual(edited.images.map(\.assetFilename), [name, name])
        XCTAssertEqual(try Data(contentsOf: offline.resolveAssetURL(filename: name, noteID: parent.id)), image)
        edited.images[0].caption = "Offline edit"
        let updated = try DocsPrivateBoardStore.commit(edited, entry: entry, expectedRevision: entry.revision,
                                                       into: copy.document, store: offline).updatedParent
        try offline.saveDocument(updated)
        let restarted = VeritasLibraryStore(rootDirectory: fresh)
        let reopened = try restarted.loadDocument(id: parent.id)
        let current = try XCTUnwrap(reopened.docsPrivateBoards?.first)
        let draft = try DocsPrivateBoardStore.loadPayload(current, parentID: parent.id, store: restarted)
        XCTAssertEqual(draft.images.first?.caption, "Offline edit")
        XCTAssertNil(draft.images.last?.caption)
        XCTAssertThrowsError(try restarted.loadDocument(id: entry.id))
        let second = try await DocsExportArchive.prepare(reopened, directory: restarted.assetDirectory(for: parent.id))
        defer { try? fm.removeItem(at: second.deletingLastPathComponent()) }
        let final = try PDFAndExportManager.importVeritasArchive(from: Data(contentsOf: second))
        XCTAssertEqual(final.assets[name], image)
        XCTAssertEqual(final.document.docsPrivateBoards?.first?.revision, current.revision)
    }
}
