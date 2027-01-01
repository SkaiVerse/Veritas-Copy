import XCTest
import UIKit
import PencilKit
import DocumentModel
@testable import Veritas

final class DocsRowsAndMediaTests: XCTestCase {
    @MainActor func testSketchPreviewRequiresVerifiedDrawingBytesBeforeDisplayingEmpty() {
        let blank = PKDrawing().dataRepresentation()
        let file = VeritasLibraryStore.deduplicatedAssetFilename(for: blank, fileExtension: "pkdrawing")
        let sketch = DocsSketchObject(drawingFilename: file)
        guard case .empty = DocsSketchCardView.Preview.render(blank, for: sketch),
              case .unavailable = DocsSketchCardView.Preview.render(nil, for: sketch),
              case .unavailable = DocsSketchCardView.Preview.render(Data([1]), for: sketch)
        else { return XCTFail("Empty and unavailable sketches must be distinct") }
        let wrong = VeritasLibraryStore.deduplicatedAssetFilename(for: Data([3]), fileExtension: "pkdrawing")
        guard case .unavailable = DocsSketchCardView.Preview.render(blank, for: DocsSketchObject(drawingFilename: wrong))
        else { return XCTFail("A different drawing cannot stand in for the named asset") }
    }

    func testOneSketchPageKeepsItsAuthoredDimensionsAtEveryPaneWidth() {
        let sketch = DocsSketchObject(drawingFilename: "fixture.pkdrawing")
        XCTAssertEqual(DocsSketchPage.standard, CGSize(width: sketch.canvasWidth, height: sketch.canvasHeight))
        for page in [DocsSketchPage.standard, CGSize(width: 250, height: 1024)] {
            for bounds in [CGSize(width: 186, height: 500), CGSize(width: 1024, height: 320)] {
                let factor = DocsSketchPage.scale(for: page, in: bounds)
                XCTAssertGreaterThan(factor, 0)
                XCTAssertLessThanOrEqual(page.width * factor, bounds.width - 28 + 0.001)
                XCTAssertLessThanOrEqual(page.height * factor, bounds.height - 28 + 0.001)
            }
        }
        XCTAssertEqual(DocsSketchPage.scale(for: .zero, in: .zero), 0)
    }

    @MainActor func testMarkupRetainsAuthoredSizeWhenTheSheetResizes() {
        let first = CGSize(width: 360, height: 240)
        let second = CGSize(width: 750, height: 500)
        XCTAssertEqual(DocsImageMarkupSheet.drawingSize(authored: .zero, fitted: .zero), .zero)
        XCTAssertEqual(DocsImageMarkupSheet.drawingSize(authored: .zero, fitted: first), first)
        XCTAssertEqual(DocsImageMarkupSheet.drawingSize(authored: first, fitted: second), first)
        XCTAssertEqual(DocsImageMarkupSheet.drawingSize(authored: first, fitted: .zero), first)
        XCTAssertEqual(DocsImageMarkupSheet.drawingSize(authored: CGSize(width: CGFloat.nan, height: 8),
                                                        fitted: second), second)
    }

    func testPhotoEditingRequiresOneUnchangedUnlockedPhoto() {
        let target = photo(0)
        var changed = target
        XCTAssertEqual(DocsPhotoRows.editableIndex(of: target, in: [target]), 0)
        changed.caption = "Newer caption"
        XCTAssertNil(DocsPhotoRows.editableIndex(of: target, in: [changed]))
        XCTAssertNil(DocsPhotoRows.editableIndex(of: target, in: [target, changed]))
        changed.isLocked = true
        XCTAssertNil(DocsPhotoRows.editableIndex(of: changed, in: [changed]))
    }

    func testExplicitLinkRefreshStopsReadingAtTheByteLimit() async throws {
        let cap = DocsMetadataFetcher.maximumBytes
        let sequence = AsyncStream<UInt8> { continuation in
            for _ in 0..<cap { continuation.yield(65) }
            continuation.yield(66)
            continuation.finish()
        }
        let data = try await DocsMetadataFetcher.prefix(sequence)
        XCTAssertEqual(data.count, 256 * 1024)
        XCTAssertEqual(data.last, 65)
        let small = AsyncStream<UInt8> { continuation in
            continuation.yield(42)
            continuation.finish()
        }
        let one = try await DocsMetadataFetcher.prefix(small)
        XCTAssertEqual(one, Data([42]))
    }

    func testQuickLookDoesNotRestartStoppedMovedOrReplacedAudio() {
        let owner = UUID(), track = URL(fileURLWithPath: "/fixture/track.m4a")
        let origin = DocsInsertionOrigin(mount: UUID(), route: DocsPageRoute(), edit: 1, secondary: false)
        let pause = DocsPreviewAudio(owner: owner, origin: origin, url: track, time: 7)
        func accepts(_ active: URL?, time: Double = 7, playing: Bool = false, recording: Bool = false) -> Bool {
            pause.accepts(owner: owner, origin: origin, active: active, time: time, playing: playing, recording: recording)
        }
        XCTAssertTrue(accepts(track))
        XCTAssertFalse(accepts(nil))
        XCTAssertFalse(accepts(track.appendingPathExtension("other")))
        XCTAssertFalse(accepts(track, time: 12))
        XCTAssertFalse(accepts(track, playing: true))
        XCTAssertFalse(accepts(track, recording: true))
        XCTAssertFalse(pause.accepts(owner: UUID(), origin: origin, active: track, time: 7, playing: false, recording: false))
    }

    func testFileProbeReturnsOnlyVerifiedOrdinaryAssetsAndRetriesAtTheCurrentLocation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shared = root.appendingPathComponent("Assets", isDirectory: true)
        let legacy = shared.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func check(_ name: String, attempt: Int = 0) -> DocsFileCheck {
            DocsFileCheck(filename: name, directory: legacy, ext: "txt", media: false, retry: attempt)
        }
        let file = check("memo.txt")
        let absent = await file.inspect()
        XCTAssertEqual(absent.1, .missing)
        try Data("text".utf8).write(to: legacy.appendingPathComponent("memo.txt"))
        let retried = await check("memo.txt", attempt: 1).inspect()
        XCTAssertEqual(retried.1, .loaded)
        XCTAssertNotEqual(file, check("memo.txt", attempt: 1))
        let traversal = await check("../memo.txt").inspect()
        XCTAssertNil(traversal.0)
        let directory = await check(legacy.lastPathComponent).inspect()
        XCTAssertNil(directory.0)
        try Data("outside".utf8).write(to: root.appendingPathComponent("outside.txt"))
        let outside = await check("outside.txt").inspect()
        XCTAssertEqual(outside.1, .missing)
        try fm.createSymbolicLink(at: shared.appendingPathComponent("alias.txt"),
                                  withDestinationURL: legacy.appendingPathComponent("memo.txt"))
        let alias = await check("alias.txt").inspect()
        XCTAssertNil(alias.0)
        try Data().write(to: shared.appendingPathComponent("empty.txt"))
        let emptyStatus = await check("empty.txt").inspect()
        XCTAssertEqual(emptyStatus.1, .unreadable)
        let emptyURL = await check("empty.txt").inspect()
        XCTAssertNil(emptyURL.0)

        let movie = legacy.appendingPathComponent("broken.mp4")
        try Data("not a media container".utf8).write(to: movie)
        let inline = DocsFileCheck(filename: "broken.mp4", directory: legacy, ext: "mp4", media: false, retry: 0)
        let preview = DocsFileCheck(filename: "broken.mp4", directory: legacy, ext: ".MP4", media: true, retry: 0)
        let card = await inline.inspect()
        XCTAssertEqual(card.1, .loaded)
        let unsupported = await preview.inspect()
        XCTAssertEqual(unsupported.1, .unsupportedPlayback)
        XCTAssertEqual(unsupported.0, card.0)
        XCTAssertNotNil(unsupported.0)
        try fm.removeItem(at: movie)
        let missing = await preview.inspect()
        XCTAssertEqual(missing.1, .missing)
        XCTAssertNil(missing.0)
    }

    func testMediaReplacementDuringPlaybackRequiresFreshRetry() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let clip = folder.appendingPathComponent("clip.mp4")
        let original = Data([1, 2, 3, 4])
        let replacement = Data([1, 8, 3, 4])
        try original.write(to: clip)
        let check = DocsFileCheck(filename: "clip.mp4", directory: folder, ext: "mp4", media: true, retry: 0)
        let replaced = await check.inspectPlayback { url in
            try replacement.write(to: url, options: .atomic)
            return true
        }
        XCTAssertNil(replaced.0)
        XCTAssertEqual(replaced.1, .unreadable)
        XCTAssertEqual(try Data(contentsOf: clip), replacement)
        let retry = DocsFileCheck(filename: "clip.mp4", directory: folder, ext: "mp4", media: true, retry: 1)
        let current = await retry.inspectPlayback { url in try Data(contentsOf: url) == replacement }
        XCTAssertEqual(current.0?.path, clip.path)
        XCTAssertEqual(current.1, .loaded)
        let changed = await retry.inspectPlayback { url in
            try original.write(to: url)
            return false
        }
        XCTAssertNil(changed.0)
        XCTAssertEqual(changed.1, .unreadable)
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: original, fileExtension: "mp4")
        try replacement.write(to: folder.appendingPathComponent(name))
        let corrupt = DocsFileCheck(filename: name, directory: folder, ext: "mp4", media: true, retry: 0)
        let rejected = await corrupt.inspectPlayback { _ in true }
        XCTAssertNil(rejected.0)
        XCTAssertEqual(rejected.1, .unreadable)
    }

    func testPhotoLandingUsesTheTouchedLaneAndRequiresWideLayout() throws {
        let frame = CGRect(x: 180, y: 340, width: 100, height: 130)
        let id = UUID()
        func hit(_ x: CGFloat, _ width: CGFloat = 504) -> DocsPhotoRows.Landing? {
            DocsPhotoRows.Landing.edge(at: CGPoint(x: x, y: 390), target: id, frame: frame, width: width)
        }
        XCTAssertEqual(hit(185)?.trailing, false)
        XCTAssertEqual(hit(275)?.trailing, true)
        XCTAssertEqual(hit(275)?.target, id)
        XCTAssertNil(hit(230))
        XCTAssertNil(hit(175))
        XCTAssertNil(hit(275, 299))
    }

    func testSinglePhotoProxyKeepsAspectAndNeverExpandsToColumnWidth() {
        for size in [CGSize(width: 84, height: 192), CGSize(width: 980, height: 110),
                     CGSize(width: 440, height: 680)] {
            let lift = DocsPhotoRows.liftSize(size)
            XCTAssertLessThan(lift.width, size.width)
            XCTAssertLessThan(lift.height, size.height)
            XCTAssertLessThanOrEqual(max(lift.width, lift.height), 212.001)
            XCTAssertEqual(lift.width / lift.height, size.width / size.height, accuracy: 0.001)
        }
        XCTAssertEqual(DocsPhotoRows.liftSize(.zero), .zero)
    }

    func testGroupedDragReordersAndReflowsWithoutCrossingProtectedPeers() throws {
        var photos = (0..<5).map { photo($0 < 2 ? 1 : 2) }
        DocsPhotoRows.pairBatch(&photos, startingAt: 0)
        // Start with two distinct anchors and explicit groups.
        let a = UUID(), b = UUID()
        for i in photos.indices { photos[i].groupID = i < 2 ? a : b }
        let ids = photos.map(\.id)
        let all = Set(ids)
        func move(_ from: Int, _ to: Int, _ trailing: Bool) -> [VeritasImageObject]? {
            DocsPhotoRows.pair(dragged: ids[from], beside: ids[to], trailing: trailing, images: photos, visible: all)
        }
        XCTAssertNil(move(1, 0, true))
        XCTAssertEqual(move(1, 0, false)?.map(\.id), [ids[1], ids[0], ids[2], ids[3], ids[4]])
        XCTAssertEqual(move(2, 4, true)?.map(\.id), [ids[0], ids[1], ids[3], ids[4], ids[2]])
        let result = try XCTUnwrap(move(3, 0, true))
        XCTAssertEqual(result.map(\.id), [ids[0], ids[3], ids[1], ids[2], ids[4]])
        XCTAssertEqual(result.compactMap(\.groupID), [a, a, a, b, b])
        XCTAssertEqual(result.compactMap(\.anchorCharIndex), [1, 1, 1, 2, 2])
        XCTAssertNil(move(0, 3, true))
        XCTAssertFalse(DocsPhotoRows.canPair(photos[3], beside: photos[1], images: photos, visible: all.subtracting([ids[2]])))
        photos[2].isLocked = true
        XCTAssertNil(move(3, 1, true))
    }

    @MainActor func testDirectTouchFindsAllThreeLanesAtTheSameTop() throws {
        var note = VeritasDocument(title: "Trio", layoutMode: .textDocument, richBodyPlainText: "Photos")
        note.textBlocks = [TextBlock()]
        note.images = [photo(0), photo(0), photo(0)]
        let group = UUID()
        for i in note.images.indices { note.images[i].groupID = group }
        let snapshot = try DocsCapture.snapshot(note)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let slots = DocsPhotoRows(note.images, width: 504, captions: [:]).slots
        let placements = try note.images.map { image -> TextDocAnchoredObject in
            let slot = try XCTUnwrap(slots[image.id])
            return TextDocAnchoredObject(id: image.id, charIndex: 0, height: slot.height, gap: 8,
                                         rowLeader: slot.leader, horizontalFrame: slot.frame)
        }
        let tops = Dictionary(uniqueKeysWithValues: note.images.map { ($0.id, CGFloat(44)) })
        let layout = try DocsDirectLayout(session: session, note: note,
            text: [CGRect(x: 0, y: 0, width: 504, height: 22)], placements: placements, tops: tops, zoom: 1)
        for image in note.images {
            let frame = try XCTUnwrap(slots[image.id]).frame
            let point = CGPoint(x: frame.midX, y: 44 + frame.midY)
            let hit = try XCTUnwrap(layout.hit(point))
            XCTAssertEqual(layout.rows[hit].id, image.id)
            XCTAssertEqual(layout.selectionHit(point), hit)
            XCTAssertEqual(layout.sweepRow(at: point), hit)
            XCTAssertNil(layout.hit(CGPoint(x: frame.maxX + 4, y: point.y)))
        }
    }

    @MainActor func testMarkupStartsBlankOnlyForUnmarkedPhotos() {
        XCTAssertNotNil(DocsImageMarkupSheet.initialDrawing(reference: nil, data: nil))
        XCTAssertNil(DocsImageMarkupSheet.initialDrawing(reference: "a.pkdrawing", data: nil))
        XCTAssertNil(DocsImageMarkupSheet.initialDrawing(reference: "a.pkdrawing", data: Data()))
        XCTAssertNil(DocsImageMarkupSheet.initialDrawing(reference: "a.pkdrawing", data: Data("bad".utf8)))
    }

    func testViewerFollowupRequiresTheSameOwnerPaneAndPhotoBytes() throws {
        var note = VeritasDocument(title: "Photos", layoutMode: .textDocument)
        let target = photo(0)
        note.images = [target]
        let mount = UUID()
        func origin(_ secondary: Bool) -> DocsInsertionOrigin {
            .init(mount: mount, route: DocsPageRoute(), edit: 2, secondary: secondary)
        }
        let request = DocsPhotoFollowup(action: .caption, owner: note.id, origin: origin(false), photo: target)
        XCTAssertEqual(request.resolve(in: note, current: origin(false))?.id, target.id)
        XCTAssertNil(request.resolve(in: note, current: origin(true)))
        note.images[0].isLocked = true
        XCTAssertNil(request.resolve(in: note, current: origin(false)))
        note.images[0] = target
        note.images[0].assetFilename = "replacement.png"
        XCTAssertNil(request.resolve(in: note, current: origin(false)))
        note.images = []
        XCTAssertNil(request.resolve(in: note, current: origin(false)))
    }

    func testLargePhotoKeepsRemainingPairAndDoesNotRejoinOnAuto() throws {
        var photos = [photo(1), photo(1), photo(1)]
        let group = UUID()
        for i in photos.indices { photos[i].groupID = group }
        let visible = Set(photos.map(\.id))
        let middle = photos[1].id
        let large = try XCTUnwrap(DocsPhotoRows.sizing(.large, id: middle, images: photos, visible: visible))
        XCTAssertEqual(large.map(\.groupID), [group, nil, group])
        XCTAssertEqual(large[1].displaySize, .large)
        XCTAssertEqual(DocsPhotoRows(large, width: 420, captions: [:]).slots.count, 2)
        let auto = try XCTUnwrap(DocsPhotoRows.sizing(.auto, id: middle, images: large, visible: visible))
        XCTAssertEqual(auto.map(\.id), photos.map(\.id))
        XCTAssertEqual(auto.map(\.groupID), [group, nil, group])
        XCTAssertNil(DocsPhotoRows.sizing(.large, id: middle, images: photos, visible: []))
        photos[1].isLocked = true
        XCTAssertNil(DocsPhotoRows.sizing(.large, id: middle, images: photos, visible: visible))
    }

    func testMixedPairSharesEdgesAndBaselineThroughReversal() throws {
        var photos = [photo(0, height: 120), photo(0, height: 360)]
        let group = UUID()
        photos[0].groupID = group
        photos[1].groupID = group
        photos[1].caption = "Tall"
        let portrait = photos[1].id
        for width: CGFloat in [300, 504, 748] {
            for pair in [photos, Array(photos.reversed())] {
                let row = DocsPhotoRows(pair, width: width, captions: [portrait: 72])
                let first = try XCTUnwrap(row.slots[pair[0].id])
                let last = try XCTUnwrap(row.slots[pair[1].id])
                XCTAssertEqual(first.frame.minX, 0, accuracy: 0.001)
                XCTAssertEqual(last.frame.maxX, width, accuracy: 0.001)
                XCTAssertEqual(last.frame.minX - first.frame.maxX, 12, accuracy: 0.001)
                XCTAssertEqual(first.frame.height, last.frame.height)
                XCTAssertEqual(first.height, last.frame.height + 72, accuracy: 0.001)
                XCTAssertEqual(last.leader, pair[0].id)
                XCTAssertEqual(first.frame.width > last.frame.width, pair[1].id == portrait)
            }
        }
    }

    func testFiveMixedPhotosKeepPickerOrderAsTwoThenThreeWithoutTouchingEarlierImages() throws {
        for count in 5...17 {
            var photos = [photo(3)] + (0..<count).map { photo(3, height: [100.0, 320.0, 200.0][$0 % 3]) }
            let ids = photos.map(\.id)
            DocsPhotoRows.pairBatch(&photos, startingAt: 1)
            XCTAssertNil(photos[0].groupID)
            XCTAssertEqual(photos.map(\.id), ids)
            let batch = photos.dropFirst()
            let groups = try batch.map { try XCTUnwrap($0.groupID) }
            let sizes = Dictionary(grouping: groups, by: { $0 }).values.map(\.count)
            XCTAssertTrue(sizes.allSatisfy { (2...3).contains($0) })
            if count == 5 {
                XCTAssertNotEqual(groups[1], groups[2])
                XCTAssertEqual(groups, [groups[0], groups[0], groups[2], groups[2], groups[2]])
            }
            let restored = try JSONDecoder().decode([VeritasImageObject].self, from: JSONEncoder().encode(photos))
            XCTAssertEqual(restored.map(\.groupID), photos.map(\.groupID))
        }
        var protected = [photo(2), photo(3), photo(3), photo(3), photo(3)]
        protected[2].isLocked = true
        protected[4].displaySize = .large
        DocsPhotoRows.pairBatch(&protected, startingAt: 0)
        XCTAssertTrue(protected.allSatisfy { $0.groupID == nil })
    }

    @MainActor func testCoverOnlyConsumesMatchingFinalLineFromSlash() {
        XCTAssertEqual(DocsRecordPage.coverCommand(in: "Body\n/"), "/")
        XCTAssertNil(DocsRecordPage.coverCommand(in: "Path /cover"))
        XCTAssertNil(DocsRecordPage.coverCommand(in: "/cover\nBody"))
        XCTAssertEqual(DocsRecordPage.afterCover("Body\n/Co", token: "/Co"), "Body\n")
        XCTAssertEqual(DocsRecordPage.afterCover("/cover", token: "/co"), "/cover")
        XCTAssertEqual(DocsRecordPage.afterCover("/", token: nil), "/")
        XCTAssertNil(DocsRecordPage.afterCover("/cover", token: "/cover"))
    }

    @MainActor func testTabsKeepCompactAndAccessibilityMenu() {
        XCTAssertFalse(DocsViewTabs.fits(count: 1, width: 900, accessibility: false))
        XCTAssertFalse(DocsViewTabs.fits(count: 2, width: 499, accessibility: false))
        XCTAssertTrue(DocsViewTabs.fits(count: 25, width: 500, accessibility: false))
        XCTAssertFalse(DocsViewTabs.fits(count: 25, width: 900, accessibility: true))
    }

    func testSavedViewsSeparateSearchAndCalculationScope() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let cost = CollectionField(name: "Cost", kind: .number)
        var records = (12...16).map { value in
            CollectionRecord(values: [title.id: .text("Item \(value)"), cost.id: .number(Double(value))])
        }
        records.append(CollectionRecord(values: [title.id: .text("Empty")]))
        var matching = CollectionSavedView(name: "Matching")
        matching.configuration.filters = [.init(cost.id, .greaterOrEqual, .number(14))]
        matching.configuration.summaries = [.init(cost.id, .sum)]
        var all = CollectionSavedView(name: "All")
        all.configuration.filters = matching.configuration.filters
        all.configuration.summaries = [.init(cost.id, .sum, scope: .all)]
        let item = VeritasCollection(name: "Costs", fields: [title, cost], records: records, views: [matching, all])
        for view in item.views {
            let projection = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
            XCTAssertEqual(projection.matchingCount, 3)
            let rows = projection.result.groups.flatMap { projection.matchingRows(in: $0, query: "Item 15") }
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(projection.result.summaries[cost.id], .number(view.id == matching.id ? 45 : 70))
        }
    }

    private func grid(_ text: String) -> VeritasTableObject {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 360, height: 144), rows: 3, columns: 3)
        var cell = table.cell(row: 1, col: 1)
        cell.text = text
        table.updateCell(cell)
        return table
    }

    private func session(_ table: VeritasTableObject) throws -> DocsCellSlashSession {
        let cell = table.cell(row: 1, col: 1)
        let text = cell.text as NSString
        let state = try XCTUnwrap(DocsCellSlashState.detect(text, selection: NSRange(location: text.length, length: 0)))
        return DocsCellSlashSession(documentID: UUID(), tableID: table.id, cellID: cell.id,
                                    row: 1, col: 1, revision: 4, state: state)
    }

    func testAllCellCommandsAndBoundaries() throws {
        XCTAssertEqual(DocsCellSlashCommand.allCases.count, 13)
        for command in DocsCellSlashCommand.allCases {
            var table = grid("/" + command.code)
            let active = try session(table)
            XCTAssertTrue(active.accepts(command, in: table), command.code)
            let result = DocsCellSlashState.apply(command, to: &table, row: 1, col: 1)
            if command == .insertFormula {
                XCTAssertNil(result)
                continue
            }
            let selected = try XCTUnwrap(result)
            XCTAssertTrue((0..<table.rows).contains(selected.row))
            XCTAssertTrue((0..<table.columns).contains(selected.col))
            XCTAssertEqual(table.rows, command == .deleteRow ? 2 : ([.insertRowsAbove, .insertRowsBelow].contains(command) ? 4 : 3))
            XCTAssertEqual(table.columns, command == .deleteColumn ? 2 : ([.insertColumnsBefore, .insertColumnsAfter].contains(command) ? 4 : 3))
        }
    }

    func testStaleCellMenuAndFormulaCancelLeaveSourceIntact() throws {
        var table = grid("  /ins")
        let active = try session(table)
        let draft = try XCTUnwrap(active.formulaDraft(in: table))
        XCTAssertEqual(draft.initialSource, "=")
        XCTAssertEqual(draft.table.cell(row: 1, col: 1).text, "  /ins")
        XCTAssertEqual(draft.editedCell("=SUM(A1:A3)").text, "=SUM(A1:A3)")
        XCTAssertEqual(table.cell(row: 1, col: 1).text, "  /ins")
        XCTAssertFalse(active.accepts(.deleteRow, in: table))
        var cell = table.cell(row: 1, col: 1)
        cell.text = "  /mov"
        table.updateCell(cell)
        XCTAssertNil(active.formulaDraft(in: table))
        XCTAssertFalse(active.accepts(.insertRowsAbove, in: table))
        let existing = grid("/insSUM(A1:A2)")
        let live = existing.cell(row: 1, col: 1)
        let prefix = try XCTUnwrap(DocsCellSlashState.detect(live.text as NSString, selection: NSRange(location: 4, length: 0)))
        let partial = DocsCellSlashSession(documentID: UUID(), tableID: existing.id, cellID: live.id,
                                           row: 1, col: 1, revision: 1, state: prefix)
        XCTAssertEqual(partial.formulaDraft(in: existing)?.initialSource, "=SUM(A1:A2)")
        var changed = existing
        var later = live
        later.text = "/insSUM(A1:A3)"
        changed.updateCell(later)
        XCTAssertFalse(partial.accepts(.insertFormula, in: changed))
    }

    func testSummaryFollowsSlashMoveAndSurvivesReload() throws {
        var table = grid("/move")
        table.setDocsColumnSummary(.count, column: 1)
        let session = try self.session(table)
        XCTAssertTrue(session.accepts(.moveColumnRight, in: table))
        _ = DocsCellSlashState.apply(.moveColumnRight, to: &table, row: 1, col: 1)
        let reopened = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(table))
        XCTAssertNil(reopened.docsColumnSummary(forColumn: 1))
        XCTAssertEqual(reopened.docsColumnSummary(forColumn: 2)?.operation, .count)
        XCTAssertEqual(reopened.rows, 3)
        XCTAssertEqual(reopened.columns, 3)
    }

    private func photo(_ at: Int, height: Double = 180) -> VeritasImageObject {
        VeritasImageObject(assetFilename: "fixture.png", rect: RectD(x: 0, y: 0, width: 280, height: height),
                           placement: .anchored, anchorCharIndex: at)
    }

    func testPairOnlyNewSimilarPhotosAndReflowAcrossPaneWidths() throws {
        var photos = [photo(3), photo(3), photo(3), photo(3, height: 330), photo(3)]
        photos[2].caption = "A tall caption"
        DocsPhotoRows.pairBatch(&photos, startingAt: 1)
        XCTAssertNil(photos[0].groupID)
        XCTAssertNotNil(photos[1].groupID)
        XCTAssertEqual(photos[1].groupID, photos[2].groupID)
        XCTAssertNil(photos[3].groupID)
        XCTAssertNil(photos[4].groupID)
        let data = try JSONEncoder().encode(photos)
        let saved = try JSONDecoder().decode([VeritasImageObject].self, from: data)
        XCTAssertEqual(saved[2].groupID, photos[1].groupID)
        XCTAssertTrue(DocsPhotoRows(saved, width: 280, captions: [:]).slots.isEmpty)
        let slots = DocsPhotoRows(saved, width: 620, captions: [saved[2].id: 120]).slots
        let a = try XCTUnwrap(slots[saved[1].id]), b = try XCTUnwrap(slots[saved[2].id])
        XCTAssertEqual(a.height, 300)
        XCTAssertEqual(b.height, a.height)
        XCTAssertEqual(b.leader, saved[1].id)
        XCTAssertLessThan(a.frame.maxX, b.frame.minX)
        XCTAssertLessThanOrEqual(b.frame.maxX, 620)
    }

    func testPairSwapSplitAndVisibilityGuards() throws {
        let images = [photo(4), photo(9)]
        let a = images[0].id, b = images[1].id
        XCTAssertNil(DocsPhotoRows.edit(.join, id: b, images: images, visible: [b]))
        var locked = images
        locked[0].isLocked = true
        XCTAssertNil(DocsPhotoRows.edit(.join, id: b, images: locked, visible: [a, b]))
        let pair = try XCTUnwrap(DocsPhotoRows.edit(.join, id: b, images: images, visible: [a, b]))
        XCTAssertEqual(pair[1].anchorCharIndex, 4)
        let swapped = try XCTUnwrap(DocsPhotoRows.edit(.swap, id: a, images: pair, visible: [a, b]))
        XCTAssertEqual(swapped.map(\.id), [b, a])
        let separate = try XCTUnwrap(DocsPhotoRows.edit(.separate, id: a, images: swapped, visible: [a, b]))
        XCTAssertTrue(separate.allSatisfy { $0.groupID == nil })
        var moved = pair
        moved[0].anchorCharIndex = 7
        XCTAssertTrue(DocsPhotoRows(moved, width: 600, captions: [:]).slots.isEmpty)
    }

    func testMediaResolvesByOwnerAfterTypingAndOnlyOnItsPage() throws {
        let blocks = [TextBlock(kind: .paragraph), TextBlock(kind: .page),
                      TextBlock(kind: .paragraph, depth: 1)]
        let index = TextBlockIndex("Root\nChild\nSketch", saved: blocks)
        let child = index.blocks[1].id, owner = index.blocks[2].id
        let sketch = TextDocAnchoredObject(id: UUID(), charIndex: -1, height: 138, gap: 8, mediaOwner: owner)
        let lost = TextDocAnchoredObject(id: UUID(), charIndex: -1, height: 125, gap: 8, mediaOwner: UUID())
        func visible(_ index: TextBlockIndex, _ path: [UUID]) -> [TextDocAnchoredObject] {
            let flow = DocsPageFlow(index, route: DocsPageRoute(path: path))
            return TextDocAnchoredObject.visible([sketch, lost], blockIndex: index, flow: flow, pendingOffsets: nil)
        }
        XCTAssertTrue(visible(index, []).isEmpty)
        let first = try XCTUnwrap(visible(index, [child]).first)
        XCTAssertEqual(first.id, sketch.id)
        let updated = TextBlockIndex("New Root\nChild\nSketch", saved: index.blocks)
        let moved = visible(updated, [child])
        XCTAssertEqual(moved.map(\.id), [sketch.id])
        XCTAssertEqual(moved.first?.charIndex, first.charIndex + 4)
    }

    func testPhotoPairAndMixedMediaHaveSeparateExclusions() {
        let a = UUID(), b = UUID(), owner = UUID()
        let sketch = DocsSketchObject(title: "S", drawingFilename: "s.pkdrawing", blockID: owner)
        let item = DocsMediaFlowItem.sketch(sketch)
        XCTAssertEqual(item.placementID, sketch.id)
        let objects = [
            TextDocAnchoredObject(id: a, charIndex: 1, height: 300, gap: 8),
            TextDocAnchoredObject(id: b, charIndex: 1, height: 300, gap: 8, rowLeader: a),
            TextDocAnchoredObject(id: item.placementID, charIndex: 1, height: 134, gap: 8, mediaOwner: owner)
        ]
        var boxes = [CGRect]()
        let tops = TextDocAnchoredObject.resolve(objects, width: 650, lineBottom: { _ in 20 }, exclude: { boxes.append($0) })
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(tops[a], 28)
        XCTAssertEqual(tops[b], tops[a])
        XCTAssertEqual(tops[sketch.id], 344)
        XCTAssertEqual(boxes.last?.maxY, 486)
    }
}
