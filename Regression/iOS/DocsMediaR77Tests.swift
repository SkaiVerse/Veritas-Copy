import XCTest
import CoreGraphics
import UIKit
import DocumentModel
@testable import Veritas

final class DocsMediaR77Tests: XCTestCase {
    func testFileEditRejectsReplacementAndDuplicateIdentity() throws {
        let target = DocsFileAttachment(assetFilename: "a.pdf", displayName: "Notes.pdf",
                                        fileExtension: "pdf", byteCount: 14)
        var replacement = target
        replacement.assetFilename = "b.pdf"
        let rename = DocsFileEdit.rename("  Class  ")
        XCTAssertThrowsError(try rename.applying(to: target, in: [replacement]))
        XCTAssertThrowsError(try DocsFileEdit.remove.applying(to: target, in: [target, replacement]))
        XCTAssertThrowsError(try DocsFileEdit.rename(".pdf").applying(to: target, in: [target]))
        var expected = target
        expected.displayName = "Class.pdf"
        XCTAssertEqual(try rename.applying(to: target, in: [target]), [expected])
        XCTAssertEqual(try DocsFileEdit.remove.applying(to: expected, in: [expected]), [])
    }

    func testAttachmentLayoutsBoundThumbnailWork() {
        XCTAssertEqual(DocsFileLayout.allCases.map(\.rawValue), ["Compact", "Preview", "Wide"])
        XCTAssertEqual(DocsFileLayout.allCases.map(\.edge), [48, 96, 188])
    }

    @MainActor func testFilePreviewRequiresAUsableLocalSource() {
        let file = URL(fileURLWithPath: "/tmp/fixture.pdf")
        for status in [DocsFileAvailability.missing, .unreadable, .pendingDownload] {
            XCTAssertNil(DocsFileAttachmentCard.previewURL(file, availability: status))
        }
        XCTAssertNil(DocsFileAttachmentCard.previewURL(nil, availability: .loaded))
        XCTAssertNil(DocsFileAttachmentCard.previewURL(URL(string: "https://example.invalid"), availability: .loaded))
        XCTAssertEqual(DocsFileAttachmentCard.previewURL(file, availability: .loaded), file)
        XCTAssertEqual(DocsFileAttachmentCard.previewURL(file, availability: .unsupportedPlayback), file)
    }

    @MainActor
    func testIncompletePhotoOnlyPrivatePreviewCanRetry() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let asset = try store.importDeduplicatedAssetDataOrThrow(photo, fileExtension: "png")
        var board = DocsPrivateBoardRules.makeInitialBoard(title: "Image")
        board.images.append(VeritasImageObject(assetFilename: asset, rect: RectD(x: 0, y: 0, width: 12, height: 12)))
        let payload = try store.importDeduplicatedAssetDataOrThrow(DocsPrivateBoardStore.makeEncoder().encode(board),
                                                                    fileExtension: "json")
        let entry = DocsPrivateBoard(id: board.id, title: "Photo", payloadFilename: payload,
                                     assetRefs: [.init(assetFilename: asset)])
        let owner = UUID()
        func preview() -> DocsPrivateBoardStore.PreviewState {
            DocsPrivateBoardStore.previewState(for: entry, parentID: owner, store: store)
        }
        guard case .available = preview() else { return XCTFail("Valid image was not rendered") }
        let url = store.globalAssetURL(for: asset)
        try fm.removeItem(at: url)
        guard case .unavailable = preview() else { return XCTFail("Cache concealed a missing image") }
        let missing = DocsPrivateBoardStore.renderPreviewPNG(for: board, store: store, parentID: owner)
        XCTAssertNil(missing.png)
        XCTAssertFalse(missing.isEmpty, "An unavailable asset must not clear the last saved preview")
        try Data("bad".utf8).write(to: url)
        guard case .unavailable = preview() else { return XCTFail("Corrupt image looked current") }
        try photo.write(to: url, options: .atomic)
        guard case .available = preview() else { return XCTFail("Retry must use the restored file") }
        let restored = DocsPrivateBoardStore.renderPreviewPNG(for: board, store: store, parentID: owner)
        XCTAssertFalse(restored.isEmpty)
        let png = try XCTUnwrap(restored.png)
        XCTAssertNotNil(UIImage(data: png))

        board.images.removeAll()
        let cleared = DocsPrivateBoardStore.renderPreviewPNG(for: board, store: store, parentID: owner)
        XCTAssertNil(cleared.png)
        XCTAssertTrue(cleared.isEmpty)
    }

    @MainActor
    func testDamagedDrawingAndStaleNamedPreviewAreNotCurrent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let bytes = Data("drawing-control".utf8)
        let dir = store.assetDirectory(for: UUID())
        let name = try PDFAndExportManager.installAsset("sketch.pkdrawing", bytes: bytes, directory: dir, store: store)
        try Data("damaged".utf8).write(to: store.globalAssetURL(for: name))
        XCTAssertThrowsError(try PDFAndExportManager.installAsset("sketch.pkdrawing", bytes: bytes, directory: dir, store: store))
        let board = DocsPrivateBoardRules.makeInitialBoard(title: "Empty")
        let payload = try store.importDeduplicatedAssetDataOrThrow(DocsPrivateBoardStore.makeEncoder().encode(board),
                                                                    fileExtension: "json")
        let entry = DocsPrivateBoard(id: board.id, title: "Empty", payloadFilename: payload, previewFilename: "lost.png")
        if case .empty = DocsPrivateBoardStore.previewState(for: entry, parentID: UUID(), store: store) {} else {
            XCTFail("A stale named image cannot establish current content")
        }
        if case .empty = DocsPrivateBoardStore.currentPreview(for: entry, parentID: UUID(), store: store,
                                                              contentMatchesTheme: false) {} else {
            XCTFail("A missing named preview must not mask the current empty payload")
        }
    }

    func testLiveBoardMembershipAndUnavailablePayloadInvalidateBothFamilies() {
        let board = DocsPrivateBoard(title: "A", payloadFilename: "one.json")
        let live = [TextBlock(content: .whiteboard(board.id))]
        let removed = VisionOCRIndexer.textIndexVersion([board], blocks: [])
        let ready = VisionOCRIndexer.textIndexVersion([board], blocks: live)
        XCTAssertNotEqual(removed, ready)
        XCTAssertEqual(removed, VisionOCRIndexer.textIndexVersion(nil, blocks: []))
        XCTAssertNotEqual(ready, VisionOCRIndexer.textIndexVersion([board], blocks: live, complete: false))
        XCTAssertEqual(ready, VisionOCRIndexer.textIndexVersion([board], blocks: live, complete: true))
        XCTAssertEqual(removed, VisionOCRIndexer.textIndexVersion([board], blocks: live + live))
    }

    func testBoardIndexSignatureDetectsInterruptedRefresh() {
        var board = DocsPrivateBoard(title: "A", payloadFilename: "one.json")
        let initial = VisionOCRIndexer.textIndexVersion([board])
        board.revision += 1
        XCTAssertNotEqual(VisionOCRIndexer.textIndexVersion([board]), initial)
        board.revision -= 1
        board.payloadFilename = "replacement.json"
        XCTAssertNotEqual(VisionOCRIndexer.textIndexVersion([board]), initial)
        XCTAssertNotEqual(VisionOCRIndexer.textIndexVersion(nil), initial)
    }

    func testR77SameAssetIndependentPlacementsStackNarrowAndProtectLockedPeer() {
        let group = UUID()
        var first = VeritasImageObject(assetFilename: "shared.jpg", rect: RectD(x: 0, y: 0, width: 200, height: 150))
        first.placement = .anchored
        first.anchorCharIndex = 0
        first.groupID = group
        var second = VeritasImageObject(assetFilename: "shared.jpg", rect: RectD(x: 0, y: 0, width: 200, height: 150))
        second.placement = .anchored
        second.anchorCharIndex = 0
        second.groupID = group
        second.isLocked = true

        // Wide pane pairs them into two lanes; narrow pane (<300 pt) stacks them cleanly.
        let wide = DocsPhotoRows([first, second], width: 480, captions: [:])
        XCTAssertEqual(wide.slots.count, 2)
        XCTAssertEqual(wide.slots[second.id]?.leader, first.id)

        let narrow = DocsPhotoRows([first, second], width: 260, captions: [:])
        XCTAssertTrue(narrow.slots.isEmpty)

        // Separating the unlocked placement leaves the locked peer's groupID untouched.
        let separated = DocsPhotoRows.edit(.separate, id: first.id, images: [first, second],
                                           visible: Set([first.id, second.id]))
        XCTAssertNil(separated?[0].groupID)
        XCTAssertEqual(separated?[1].groupID, group)
    }

    func testR77MetadataFetchRejectsNonWebSchemes() async {
        let fileURL = URL(fileURLWithPath: "/etc/passwd")
        do {
            _ = try await DocsMetadataFetcher.fetch(url: fileURL)
            XCTFail("Expected unsupportedURL for file:// scheme")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .unsupportedURL)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testR77PrivateAndStandaloneSameTitleBoardsStayDistinctOnDuplicate() {
        let privateBoard = DocsPrivateBoard(title: "Diagram", payloadFilename: "priv.json")
        let standaloneID = UUID()
        var doc = VeritasDocument(title: "Spec", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        doc.docsPrivateBoards = [privateBoard]
        doc.textBlocks = [
            TextBlock(content: .whiteboard(privateBoard.id)),
            TextBlock(content: .whiteboard(standaloneID)),
        ]
        XCTAssertTrue(DocsPrivateBoardRules.isPrivate(id: privateBoard.id, in: doc))
        XCTAssertFalse(DocsPrivateBoardRules.isPrivate(id: standaloneID, in: doc))

        let copy = DocsPrivateBoardRules.remappingCopies(in: doc)
        guard case .whiteboard(let copiedPrivID) = copy.textBlocks?[0].content,
              case .whiteboard(let copiedExternalID) = copy.textBlocks?[1].content else {
            return XCTFail("Expected both whiteboard blocks to remain intact")
        }
        XCTAssertNotEqual(copiedPrivID, privateBoard.id)
        XCTAssertEqual(copiedExternalID, standaloneID)
        XCTAssertTrue(DocsPrivateBoardRules.isPrivate(id: copiedPrivID, in: copy))
        XCTAssertFalse(DocsPrivateBoardRules.isPrivate(id: standaloneID, in: copy))
    }

    private func syntheticImage(width: CGFloat = 120, height: CGFloat = 90) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func testPhase7OrderedPhotoBatchLoaderRespectsConcurrencyAndSelectionOrder() {
        let expected = expectation(description: "ordered batch completes")
        let lock = NSLock()
        var active = 0
        var maxActive = 0
        let images = (0..<5).map { idx in syntheticImage(width: CGFloat(100 + idx * 10), height: 80) }
        var captured: DocsPhotoBatchResult?

        DocsPhotoBatchLoader.loadOrdered(
            count: 5,
            maxConcurrency: 2,
            loadItem: { index, done in
                lock.lock()
                active += 1
                maxActive = max(maxActive, active)
                lock.unlock()
                let delay: TimeInterval = index == 1 ? 0.06 : Double(5 - index) * 0.01
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    lock.lock()
                    active -= 1
                    lock.unlock()
                    done(index == 1 ? nil : images[index])
                }
            },
            completion: { result in
                captured = result
                expected.fulfill()
            }
        )

        wait(for: [expected], timeout: 3.0)
        XCTAssertLessThanOrEqual(maxActive, 2)
        XCTAssertEqual(captured?.failedPositions, [2])
        XCTAssertEqual(captured?.prepared.count, 4)
        XCTAssertEqual(captured?.totalCount, 5)
        XCTAssertEqual(captured?.orderedImages.map(\.size.width), [100, 120, 130, 140])
    }

    func testPhase7ThreePhotoRowAspectRatioAndSeparateLeavesPair() throws {
        let gid = UUID()
        var p1 = VeritasImageObject(assetFilename: "1.png", rect: RectD(x: 0, y: 0, width: 320, height: 180), placement: .anchored, anchorCharIndex: 2)
        var p2 = VeritasImageObject(assetFilename: "2.png", rect: RectD(x: 0, y: 0, width: 180, height: 240), placement: .anchored, anchorCharIndex: 2)
        var p3 = VeritasImageObject(assetFilename: "3.png", rect: RectD(x: 0, y: 0, width: 240, height: 180), placement: .anchored, anchorCharIndex: 2)
        p1.groupID = gid
        p2.groupID = gid
        let visible = Set([p1.id, p2.id, p3.id])

        // Join a 3rd photo beside an existing 2-photo row.
        let trio = try XCTUnwrap(DocsPhotoRows.pair(dragged: p3.id, beside: p2.id, trailing: true, images: [p1, p2, p3], visible: visible))
        XCTAssertEqual(trio.compactMap(\.groupID), [gid, gid, gid])
        let layout = DocsPhotoRows(trio, width: 420, captions: [:])
        XCTAssertEqual(layout.slots.count, 3)
        XCTAssertEqual(layout.slots[trio[1].id]?.leader, trio[0].id)
        XCTAssertEqual(layout.slots[trio[2].id]?.leader, trio[0].id)
        XCTAssertLessThanOrEqual(try XCTUnwrap(layout.slots[trio[2].id]).frame.maxX, 420.1)

        for wide in 0..<3 {
            var extremes = trio
            for index in extremes.indices {
                extremes[index].rect = RectD(x: 0, y: 0, width: index == wide ? 350 : 35, height: 100)
            }
            for width: CGFloat in [300, 320, 504] {
                let row = DocsPhotoRows(extremes, width: width, captions: [:])
                let frames = try extremes.map { try XCTUnwrap(row.slots[$0.id]).frame }
                XCTAssertTrue(frames.allSatisfy { $0.width >= 44 })
                XCTAssertEqual(frames[1].minX - frames[0].maxX, 12, accuracy: 0.001)
                XCTAssertEqual(frames[2].minX - frames[1].maxX, 12, accuracy: 0.001)
                XCTAssertEqual(frames[2].maxX, width, accuracy: 0.001)
            }
        }

        // Separating one photo leaves the remaining two paired.
        let afterSeparate = try XCTUnwrap(DocsPhotoRows.edit(.separate, id: trio[1].id, images: trio, visible: visible))
        XCTAssertNil(afterSeparate[1].groupID)
        XCTAssertEqual(afterSeparate[0].groupID, gid)
        XCTAssertEqual(afterSeparate[2].groupID, gid)
    }

    func testPhase7FileAvailabilityStatesAndSafeDisplayRename() throws {
        let missingURL = FileManager.default.temporaryDirectory.appendingPathComponent("veritas-missing-\(UUID().uuidString).mp4")
        XCTAssertEqual(DocsFileAvailabilityResolver.inspect(url: missingURL, fileExtension: "mp4"), .missing)

        let emptyURL = FileManager.default.temporaryDirectory.appendingPathComponent("veritas-empty-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: emptyURL.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: emptyURL) }
        XCTAssertEqual(DocsFileAvailabilityResolver.inspect(url: emptyURL, fileExtension: "txt"), .unreadable)

        let validURL = FileManager.default.temporaryDirectory.appendingPathComponent("veritas-ok-\(UUID().uuidString).txt")
        try Data("Hello".utf8).write(to: validURL)
        defer { try? FileManager.default.removeItem(at: validURL) }
        XCTAssertEqual(DocsFileAvailabilityResolver.inspect(url: validURL, fileExtension: "txt"), .loaded)

        XCTAssertEqual(
            DocsMediaValidation.displayRenamePreservingExtension(current: "video.mp4", proposed: "Cut 1", fileExtension: "mp4"),
            "Cut 1.mp4"
        )
    }

    @MainActor
    func testPhase7PrivateBoardPreviewBoundsIncludeRotatedSquareAndKeepPreviousOnEmptyFlagFalse() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("veritas-p7-board-\(UUID().uuidString)")
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try DocsPrivateBoardStore.stageNew(title: "Previewed", store: store)
        var draft = try DocsPrivateBoardStore.loadPayload(entry, parentID: UUID(), store: store)
        draft.shapes.append(ShapeObject(
            kind: .rectangle,
            rect: RectD(x: 320, y: 80, width: 100, height: 100),
            rotation: .pi / 4.0,
            strokeColor: .veritasBlue
        ))
        draft.textBoxes.append(NoteTextBox(
            rect: RectD(x: -140, y: 40, width: 120, height: 36),
            text: "UniqueBoardToken77"
        ))

        let rendered = DocsPrivateBoardStore.renderPreviewPNG(for: draft, store: store)
        XCTAssertFalse(rendered.isEmpty)
        let firstPNG = try XCTUnwrap(rendered.png)

        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument, richBodyPlainText: "Board")
        parent.docsPrivateBoards = [entry]
        let rev2 = try DocsPrivateBoardStore.commit(
            draft,
            entry: entry,
            expectedRevision: entry.revision,
            into: parent,
            store: store,
            previewData: firstPNG
        )
        XCTAssertEqual(rev2.updatedEntry.searchableText, "UniqueBoardToken77")
        let keptPreview = try XCTUnwrap(rev2.updatedEntry.previewFilename)

        // When previewData is nil and clearPreviewWhenEmpty == false, keep last good preview.
        let rev3 = try DocsPrivateBoardStore.commit(
            draft,
            entry: rev2.updatedEntry,
            expectedRevision: rev2.updatedEntry.revision,
            into: rev2.updatedParent,
            store: store,
            previewData: nil,
            clearPreviewWhenEmpty: false
        )
        XCTAssertEqual(rev3.updatedEntry.previewFilename, keptPreview)

        // When board is genuinely cleared and clearPreviewWhenEmpty == true, clear preview.
        let rev4 = try DocsPrivateBoardStore.commit(
            DocsPrivateBoardRules.makeInitialBoard(title: "Previewed", id: entry.id),
            entry: rev3.updatedEntry,
            expectedRevision: rev3.updatedEntry.revision,
            into: rev3.updatedParent,
            store: store,
            previewData: nil,
            clearPreviewWhenEmpty: true
        )
        XCTAssertNil(rev4.updatedEntry.previewFilename)
        XCTAssertNil(rev4.updatedEntry.searchableText)
    }

    @MainActor
    func testPhase7PrivateBoardParentOnlySearchMatchesSameTitleBoardWithoutLibraryLeak() throws {
        let boardA = DocsPrivateBoard(title: "Canvas", payloadFilename: "a.json", searchableText: "OvalAlpha")
        let boardB = DocsPrivateBoard(title: "Canvas", payloadFilename: "b.json", searchableText: "SquareOmega")
        let blockA = TextBlock(content: .whiteboard(boardA.id))
        let blockB = TextBlock(content: .whiteboard(boardB.id))
        var parent = VeritasDocument(title: "Doc", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        parent.docsPrivateBoards = [boardA, boardB]
        parent.textBlocks = [blockA, blockB]

        let index = TextBlockIndex("A\nB", saved: [blockA, blockB])
        let snapshot = TextBlockSnapshot(noteID: parent.id, index: index, rich: NSAttributedString(string: "A\nB"), caret: 0)
        let attachments = DocsInspectorProjection.attachments(document: parent, snapshot: snapshot)
        XCTAssertEqual(attachments.filter { $0.subtitle == "Private whiteboard" }.count, 2)

        let findResult = DocsInspectorProjection.findWithLimit(
            query: "SquareOmega",
            document: parent,
            snapshot: snapshot,
            attachments: attachments,
            limit: 50
        )
        XCTAssertEqual(findResult.hits.count, 1)
        XCTAssertEqual(findResult.hits.first?.blockID, blockB.id)
        XCTAssertEqual(
            TextBlockSearch.destination(in: parent, matched: "SquareOmega", query: "SquareOmega"),
            TextBlockAddress(noteID: parent.id, blockID: blockB.id)
        )
    }
}
