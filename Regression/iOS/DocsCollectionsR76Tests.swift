import XCTest
import CoreGraphics
import DocumentModel
@testable import Veritas

final class DocsCollectionsR76Tests: XCTestCase {
    func testLiveSearchCountsDistinctRecordsAndPreservesSavedSummary() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let first = CollectionChoice(name: "One"), second = CollectionChoice(name: "Two")
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [first, second])
        let both = CollectionRecord(values: [title.id: .text("Visible"), tags.id: .multipleChoice([first.id, second.id])])
        let only = CollectionRecord(values: [title.id: .text("Private"), tags.id: .multipleChoice([first.id])])
        var view = CollectionSavedView(name: "Board", layout: .kanban)
        view.configuration.grouping = CollectionSort(tags.id)
        view.configuration.summaries = [CollectionSummary(title.id, .total, scope: .all)]
        var item = VeritasCollection(name: "Test", fields: [title, tags], records: [both, only], views: [view])
        let all = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        XCTAssertEqual(all.searchCount("Visible"), 1)
        XCTAssertEqual(all.searchCount("  "), 2)
        view.configuration.docsHiddenLanes = [first.id]
        item.views = [view]
        let subset = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        XCTAssertEqual(subset.searchCount("Private"), 0)
        XCTAssertEqual(subset.searchCount(""), 1)
        XCTAssertEqual(subset.result.summaries[title.id], .count(2))
        XCTAssertEqual(subset.matchingCount, 2)
    }

    func testCollectionSettingsRejectAnotherOwnerOrViewAndSkipUnchangedWrites() throws {
        let title = CollectionField(name: "Title", kind: .text)
        let first = CollectionSavedView(name: "One")
        let second = CollectionSavedView(name: "Two")
        let item = VeritasCollection(name: "Test", fields: [title], records: [], views: [first, second])
        var draft = CollectionViewDraft(.options, current: first, item: item)
        XCTAssertNil(try draft.preparedOptions(in: item, source: first))
        draft.view.configuration.sorts = [CollectionSort(title.id)]
        let edit = try XCTUnwrap(draft.preparedOptions(in: item, source: first))
        guard case .changeView(let next) = edit else { return XCTFail() }
        XCTAssertEqual(next, draft.view)
        XCTAssertThrowsError(try draft.preparedOptions(in: item, source: second))
        let other = VeritasCollection(name: "Other", fields: [title], records: [], views: [first])
        XCTAssertThrowsError(try draft.preparedOptions(in: other, source: first))
        draft.view.configuration.sorts.append(CollectionSort(title.id))
        XCTAssertThrowsError(try draft.preparedOptions(in: item, source: first))
    }

    @MainActor
    func testMicrophoneRequestIsOwnedByOneMountedRecordAndConsumedOnlyOnce() throws {
        let session = try DocsRecordSession(CollectionRecord())
        let other = try DocsRecordSession(CollectionRecord())
        let detached = session.beginCaptureRequest()
        XCTAssertFalse(session.takeCaptureRequest(detached))
        session.flush = { true }
        other.flush = { true }
        let stale = session.beginCaptureRequest()
        let current = session.beginCaptureRequest()
        XCTAssertFalse(session.takeCaptureRequest(stale))
        XCTAssertFalse(other.takeCaptureRequest(current))
        XCTAssertTrue(session.takeCaptureRequest(current))
        XCTAssertFalse(session.takeCaptureRequest(current))
        let exiting = session.beginCaptureRequest()
        session.cancelCaptureRequest()
        XCTAssertFalse(session.takeCaptureRequest(exiting))
        XCTAssertFalse(session.hasCapture)
    }

    @MainActor
    func testRecordOpenFailurePreservesSavedBodyAndAllowsCleanRetry() throws {
        var good = CollectionRecord(pageText: "Original")
        let session = try DocsRecordSession(good)
        good.docsBody = try DocsRecordSession.snapshot(session.document, store: session.store)
        let original = good
        var mismatch = good
        mismatch.pageText = "Changed"
        XCTAssertThrowsError(try DocsRecordSession(mismatch))
        let retry = try DocsRecordSession(good)
        XCTAssertFalse(retry.dirty)
        XCTAssertEqual(retry.document.richBodyPlainText, "Original")
        XCTAssertEqual(good, original)
    }

    @MainActor
    func testRecordExitRequiresBothDraftResolutionAndSuccessfulTextFlush() throws {
        let session = try DocsRecordSession(CollectionRecord())
        XCTAssertFalse(session.prepareToLeave())
        var attempts = 0
        session.flush = { attempts += 1; return true }
        session.hasEditorDraft = true
        XCTAssertFalse(session.prepareToLeave())
        XCTAssertEqual(attempts, 0)
        session.hasEditorDraft = false
        XCTAssertTrue(session.prepareToLeave())
        XCTAssertEqual(attempts, 1)
        session.flush = { false }
        XCTAssertFalse(session.prepareToLeave())
        XCTAssertFalse(session.dirty)
    }

    @MainActor
    func testRecordWorkspaceCannotActAsTheLibrarySyncSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        XCTAssertFalse(library.isRecordDraft)
        let child = try DocsRecordSession(CollectionRecord())
        XCTAssertTrue(child.store.isRecordDraft)
        XCTAssertNotEqual(child.store.rootDirectory, library.rootDirectory)
        XCTAssertFalse(child.dirty)
    }

    func testSavedDestinationUsesVisibleIdentityAndCurrentGroup() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let lane = CollectionField(name: "Lane", kind: .text)
        let hidden = CollectionRecord(values: [title.id: .text("Gone"), lane.id: .text("A")])
        let next = CollectionRecord(values: [title.id: .text("Match"), lane.id: .text("B")])
        var view = CollectionSavedView(name: "Main")
        view.configuration.grouping = CollectionSort(lane.id)
        let item = VeritasCollection(name: "Pages", fields: [title, lane], records: [hidden, next], views: [view])
        let projection = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        let source = DocsRecordOrigin(placementID: UUID(), viewID: view.id, recordID: hidden.id,
                                      groupOccurrence: "old", rowIndex: 9, horizontalOffset: 48, searchQuery: "Match",
                                      isSearching: true, collapsedGroups: [], isSecondaryPane: true)
        XCTAssertNil(source.destination(for: hidden.id, in: projection))
        let found = try XCTUnwrap(source.destination(for: next.id, in: projection))
        XCTAssertEqual(found.recordID, next.id)
        XCTAssertEqual(found.rowIndex, 0)
        XCTAssertEqual(found.placementID, source.placementID)
        XCTAssertEqual(found.horizontalOffset, 48)
        XCTAssertTrue(found.isSecondaryPane)
        XCTAssertEqual(found.rowKey, String(describing: Optional(CollectionValue.text("B"))) + "-" + next.id.uuidString)
    }

    func testRecordPagingRespectsLiveSearchLocalOrderAndCollapsedGroups() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let group = CollectionField(name: "Group", kind: .text)
        let records = ["Match A", "Other", "Match C", "Match D"].enumerated().map { i, name in
            CollectionRecord(values: [title.id: .text(name), group.id: .text(i == 3 ? "Closed" : "Open")])
        }
        var view = CollectionSavedView(name: "Main")
        view.configuration.grouping = CollectionSort(group.id)
        let item = VeritasCollection(name: "Work", fields: [title, group], records: records, views: [view])
        let projection = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        var origin = DocsRecordOrigin(placementID: UUID(), viewID: view.id, recordID: records[2].id,
                                      groupOccurrence: nil, rowIndex: nil, horizontalOffset: 0, searchQuery: "Match",
                                      isSearching: true, collapsedGroups: [.text("Closed")], isSecondaryPane: true)
        let open = try XCTUnwrap(projection.result.groups.first { $0.id == .text("Open") })
        XCTAssertTrue(origin.rowOrder.move(records[2].id, onto: records[0].id, in: open,
                                           projection: projection, query: "Match"))
        let snapshot = origin.navigationSnapshot(in: projection)
        XCTAssertEqual(snapshot.pageOrder.map(\.index), [2, 0])
        let page = try XCTUnwrap(CollectionRecordPage(item: item, record: records[2], snapshot: snapshot))
        XCTAssertEqual(page.initialPosition, 0)
        XCTAssertEqual(page.record(at: 1), records[0])
        XCTAssertNil(page.record(at: 2))
        XCTAssertNil(CollectionRecordPage(item: item, record: records[3], snapshot: snapshot))
    }

    func testBoardOnlyRepositionsOnAnUnsortedCardInTheSameSession() {
        let view = CollectionSavedView(name: "Work")
        let item = VeritasCollection(name: "Cards", fields: [], records: [], views: [view])
        let lane = UUID()
        let a = CollectionCardSource(item: item, viewID: view.id, recordID: UUID(), column: lane)
        let b = CollectionCardSource(item: item, viewID: view.id, recordID: UUID(), column: lane)
        let other = CollectionCardSource(item: item, viewID: view.id, recordID: UUID(), column: nil)
        let peer = CollectionCardSource(item: item, viewID: UUID(), recordID: UUID(), column: nil)
        XCTAssertEqual(DocsCardDrop.resolve(a, target: b, local: true, sorted: false), .position)
        XCTAssertEqual(DocsCardDrop.resolve(a, target: a, local: true, sorted: false), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(a, target: b, local: false, sorted: false), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(a, target: b, local: true, sorted: true), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(a, target: other, local: true, sorted: true), .lane)
        XCTAssertEqual(DocsCardDrop.resolve(a, target: peer, local: true, sorted: false), .reject)
    }

    func testRowLandingRejectsStaleRevisionOtherGroupAndPeerPane() throws {
        let pane = UUID(), revision = UUID(), view = UUID(), record = UUID()
        let target = DocsRowLift(session: pane, revision: revision, view: view, group: 1, record: record)
        XCTAssertFalse(target.accepts(target))
        let source = DocsRowLift(session: pane, revision: revision, view: view, group: 1, record: UUID())
        XCTAssertTrue(target.accepts(source))
        XCTAssertEqual(try JSONDecoder().decode(DocsRowLift.self, from: JSONEncoder().encode(source)), source)
        XCTAssertFalse(target.accepts(.init(session: UUID(), revision: revision, view: view, group: 1, record: UUID())))
        XCTAssertFalse(target.accepts(.init(session: pane, revision: UUID(), view: view, group: 1, record: UUID())))
        XCTAssertFalse(target.accepts(.init(session: pane, revision: revision, view: UUID(), group: 1, record: UUID())))
        XCTAssertFalse(target.accepts(.init(session: pane, revision: revision, view: view, group: 2, record: UUID())))
    }

    func testSessionPositionsKeepSearchGapsAndRejectSortedMoves() async throws {
        let field = CollectionField(name: "Name", kind: .text)
        let records = ["Match A", "Hidden", "Match C"].map { CollectionRecord(values: [field.id: .text($0)]) }
        var view = CollectionSavedView(name: "Main")
        var item = VeritasCollection(name: "Work", fields: [field], records: records, views: [view])
        let projection = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        let group = try XCTUnwrap(projection.result.groups.first)
        var ordering = DocsRowOrder()
        XCTAssertFalse(ordering.move(records[1].id, onto: records[0].id, in: group, projection: projection, query: "Match"))
        XCTAssertTrue(ordering.move(records[0].id, onto: records[2].id, in: group, projection: projection, query: "Match"))
        let result = ordering.rows(in: group, projection: projection, query: "")
        XCTAssertEqual(result.map(\.index), [2, 1, 0])
        XCTAssertEqual(result.map(\.id), records.reversed().map(\.id))
        view.configuration.sorts = [CollectionSort(field.id)]
        item.views = [view]
        let sorted = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        let sortedGroup = try XCTUnwrap(sorted.result.groups.first)
        XCTAssertFalse(ordering.move(records[0].id, onto: records[2].id, in: sortedGroup, projection: sorted, query: ""))
        XCTAssertEqual(ordering.rows(in: sortedGroup, projection: sorted, query: "").map(\.id), sortedGroup.rows.map(\.id))
        ordering.reset(projection, group: group.id)
        XCTAssertEqual(ordering, DocsRowOrder())
        XCTAssertEqual(item.records, records)
    }

    func testColumnWidthsFollowTheFieldAndPreviewNeverCommits() {
        var widths = DocsTableWidths()
        let view = UUID(), field = UUID()
        let preview = DocsTableWidths.Preview(view: view, field: field, width: 230)
        XCTAssertEqual(widths.width(view: view, field: field, automatic: 144, preview: preview), 230)
        XCTAssertEqual(widths.width(view: view, field: field, automatic: 144), 144)
        widths.set(12, view: view, field: field)
        widths.set(.nan, view: view, field: field)
        XCTAssertEqual(widths.width(view: view, field: field, automatic: 144), 80)
        XCTAssertEqual(widths.width(view: UUID(), field: field, automatic: 144, preview: preview), 144)
        XCTAssertEqual(widths.width(view: view, field: UUID(), automatic: 144, preview: preview), 144)
        widths.set(900, view: view, field: field)
        XCTAssertEqual(widths.width(view: view, field: field, automatic: 144), 720)
        widths.reset(view: view, field: field)
        XCTAssertEqual(widths, DocsTableWidths())
    }

    func testTableHeadersPreserveHiddenSlotsAndOtherSorts() throws {
        let a = CollectionField(name: "Name", kind: .text)
        let b = CollectionField(name: "Hidden", kind: .text)
        let c = CollectionField(name: "Rank", kind: .number)
        var view = CollectionSavedView(name: "Main")
        view.configuration.presentation.hidden = [b.id]
        view.configuration.sorts = [CollectionSort(a.id), CollectionSort(c.id)]
        let item = VeritasCollection(name: "Example", fields: [a, b, c], records: [], views: [view])
        let sorted = try DocsTableHeaderAction.sort(false).updated(view, item: item, fieldID: c.id)
        XCTAssertEqual(sorted.configuration.sorts, [CollectionSort(c.id, ascending: false), CollectionSort(a.id)])
        let moved = try DocsTableHeaderAction.move(-1).updated(view, item: item, fieldID: c.id)
        XCTAssertEqual(moved.configuration.presentation.order, [c.id, b.id, a.id])
        XCTAssertEqual(moved.configuration.presentation.hidden, [b.id])
        XCTAssertThrowsError(try DocsTableHeaderAction.move(-1).updated(view, item: item, fieldID: a.id))
        XCTAssertThrowsError(try DocsTableHeaderAction.group.updated(view, item: item, fieldID: b.id))
        XCTAssertEqual(item.views, [view])
    }

    func testTableCellSaveScopesValidationAndKeepsTheOriginalRecord() throws {
        let title = CollectionField(name: "Title", kind: .text)
        let amount = CollectionField(name: "Amount", kind: .number)
        let site = CollectionField(name: "Site", kind: .url)
        var row = CollectionRecord(values: [title.id: .text("Keep"), site.id: .url("example.org")], pageText: "Body")
        row.docsCoverJPEG = Data([4, 5])
        let item = VeritasCollection(name: "Work", fields: [title, amount, site], records: [row],
                                     views: [CollectionSavedView(name: "Table")])
        var draft = DocsRecordDraft(try XCTUnwrap(CollectionRecordPage(item: item, searchID: row.id)))
        draft.record.values[title.id] = .text("Unrelated")
        draft.numbers[amount.id] = "oops"
        XCTAssertThrowsError(try draft.cellEdit(fieldID: amount.id))
        draft.numbers[amount.id] = "14"
        guard case .changeRecord(let saved) = try draft.cellEdit(fieldID: amount.id) else { return XCTFail() }
        row.values[amount.id] = .number(14)
        XCTAssertEqual(saved, row)
        XCTAssertThrowsError(try draft.cellEdit(fieldID: UUID()))
    }

    func testCardFieldLimitSkipsEmptyValuesAndKeepsZeroAndFalse() {
        let title = CollectionField(name: "Title", kind: .text)
        let empty = CollectionField(name: "Blank", kind: .text)
        let amount = CollectionField(name: "Total", kind: .number)
        let checked = CollectionField(name: "Done", kind: .checkbox)
        let choices = (1...4).map { CollectionChoice(name: "Choice \($0)") }
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: choices)
        let secret = CollectionField(name: "Hidden", kind: .text)
        let record = CollectionRecord(values: [title.id: .text("  "), empty.id: .text("\n"),
                                               amount.id: .number(0), checked.id: .checkbox(false),
                                               tags.id: .multipleChoice(choices.map(\.id)), secret.id: .text("Private")])
        let visible = [title, empty, amount, checked, tags]
        let summary = DocsCardFields(visible, record: record, limit: 2)
        XCTAssertTrue(summary.title.isEmpty)
        XCTAssertEqual(summary.shown.map(\.id), [amount.id, checked.id])
        XCTAssertEqual(summary.hiddenCount, 1)
        let full = DocsCardFields(visible, record: record, limit: nil)
        XCTAssertEqual(full.shown.map(\.id), [amount.id, checked.id, tags.id])
        XCTAssertEqual(full.hiddenCount, 0)
    }

    func testGalleryThumbnailRequestFollowsSizeAndImageReplacement() {
        let first = DocsCoverRequest(data: Data([1, 2]), pixels: 380)
        XCTAssertEqual(first, DocsCoverRequest(data: first.data, pixels: 380))
        XCTAssertNotEqual(first, DocsCoverRequest(data: first.data, pixels: 560))
        XCTAssertNotEqual(first, DocsCoverRequest(data: Data([1, 3]), pixels: 380))
    }

    func testGalleryMidpointAndExactAdaptiveBoundaries() {
        typealias Size = CollectionViewConfiguration.DocsCardSize
        XCTAssertEqual(Size.medium.minCardWidth, (Size.small.minCardWidth + Size.large.minCardWidth) / 2)
        XCTAssertEqual(Size.medium.previewHeight, (Size.small.previewHeight + Size.large.previewHeight) / 2)
        XCTAssertEqual(Size.medium.dimension(small: 65.5, large: 100, scale: 2), 83)
        for size in Size.allCases {
            let width = CGFloat(size.minCardWidth) * 3 + 2 * DocsCollectionSizing.galleryGap
            XCTAssertEqual(DocsCollectionSizing.galleryColumns(width: width - 0.5, size: size), 2)
            XCTAssertEqual(DocsCollectionSizing.galleryColumns(width: width, size: size), 3)
            XCTAssertEqual(DocsCollectionSizing.galleryColumns(width: width + 0.5, size: size), 3)
        }
    }

    @MainActor
    func testDirectCollectionRevalidatesAfterStagingAndRetainsOneRecoverableReceipt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let owner = UUID()
        var checks = 0
        do {
            _ = try await DocsCollectionPlacement.createDirect(note: owner, layout: .gallery, in: store, check: {
                checks += 1
                if checks > 1 { throw CollectionPlacementError.stale }
            }, commit: { _ in XCTFail("Retired pane linked a staged collection") })
            XCTFail("Expected a stale pane")
        } catch CollectionPlacementError.stale {}
        XCTAssertEqual(checks, 2)
        let pending = DocsCollectionPlacement.inspectPending(in: store, note: owner, placed: [])
        XCTAssertEqual(pending.pending.count, 1)
        let receipt = try XCTUnwrap(pending.pending.first)
        let item = try await store.collections.load(id: receipt.collectionID)
        XCTAssertEqual(item.records.count, 3)
        var links = [UUID]()
        try await receipt.publish(in: store, revision: item.revision, note: owner) { links.append($0.id) }
        XCTAssertEqual(links, [receipt.id])
        XCTAssertTrue(try DocsCollectionPlacement.pending(in: store, note: owner).isEmpty)
        let listing = try await store.collections.list()
        XCTAssertEqual(listing.count, 1)
    }

    func testViewPreferencesDoNotAddAnUnrequestedOuterCard() {
        XCTAssertFalse(DocsPlacementPalette.hasContainer(nil))
        XCTAssertFalse(DocsPlacementPalette.hasContainer(.init(viewOrder: [UUID()], showViewTabs: true)))
        XCTAssertTrue(DocsPlacementPalette.hasContainer(.init(blockStyle: .card)))
        XCTAssertTrue(DocsPlacementPalette.hasContainer(.init(tintIndex: 5)))
        XCTAssertTrue(DocsPlacementPalette.hasContainer(.init(borderStyle: .accent)))
    }
    func testTappingRecordSelectionDoesNotReuseNavigationOrClearSearch() {
        var state = DocsCollectionUIState()
        let first = UUID(), other = UUID()
        state.searchQuery = "Blue"
        state.isSearching = true
        state.horizontalOffset = 86
        state.scrollRowID = "old"
        state.toggleRecord(first)
        XCTAssertEqual(state.activeRecordID, first)
        XCTAssertNil(state.scrollRowID)
        state.toggleRecord(other)
        XCTAssertEqual(state.activeRecordID, other)
        state.toggleRecord(other)
        XCTAssertNil(state.activeRecordID)
        XCTAssertTrue(state.isSearching)
        XCTAssertEqual(state.searchQuery, "Blue")
        XCTAssertEqual(state.horizontalOffset, 86)
    }

    @MainActor
    func testEditorPresentationStorageDoesNotInlineInsertionSnapshots() {
        XCTAssertLessThan(MemoryLayout<DocsPresentationState<DocsInsertRequest>>.size,
                          MemoryLayout<DocsInsertRequest>.size)
        XCTAssertEqual(MemoryLayout<DocsPresentationState<DocsInsertRequest>>.size,
                       MemoryLayout<DocsPresentationState<UUID>>.size)
    }
    func testR76GallerySizingRespectsAccessibilitySingleColumnAndRowCounts() {
        let wideThreeCol = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium, accessibilitySize: false
        )
        let wideAccessible = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium, accessibilitySize: true
        )
        XCTAssertLessThan(wideThreeCol, wideAccessible)
        XCTAssertEqual(wideAccessible, 420) // capped at .large ceiling for 3 stacked rows

        for count in [0, 1, 3, 4, 6, 30] {
            let h = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: count, columnWidth: 600)
            XCTAssertGreaterThanOrEqual(h, DocsCollectionSizing.minimumCardHeight)
            XCTAssertLessThanOrEqual(h, 420)
        }
    }

    func testR76FilteredSummaryMatches45AndAllNumericSum70() throws {
        let valueField = CollectionField(name: "Amount", kind: .number)
        let records: [CollectionRecord] = [12, 13, 14, 15, 16].map {
            CollectionRecord(values: [valueField.id: .number(Double($0))])
        } + [CollectionRecord(values: [:])]
        var view = CollectionSavedView(name: "Filtered")
        view.configuration.filters = [.init(valueField.id, .greaterOrEqual, .number(14))]
        let item = VeritasCollection(name: "Numbers", fields: [valueField], records: records, views: [view])
        let result = try CollectionViewEvaluator.evaluate(item, view: view)
        let visibleIndices = result.groups.flatMap(\.rows).map(\.index)
        XCTAssertEqual(visibleIndices.count, 3)

        let visibleSum = visibleIndices.compactMap { i -> Double? in
            if case .number(let n) = item.records[i].values[valueField.id] { return n }
            return nil
        }.reduce(0, +)
        let allSum = item.records.compactMap { r -> Double? in
            if case .number(let n) = r.values[valueField.id] { return n }
            return nil
        }.reduce(0, +)
        XCTAssertEqual(visibleSum, 45)
        XCTAssertEqual(allSum, 70)
    }

    func testR76InlineCacheRejectsStaleGenerationAndRecordDuplicateRemapsSelfLink() {
        var cache = DocsCollectionInlineCache()
        let colID = UUID(), viewID = UUID()
        let key = CollectionPreview.Key(.init(collectionID: colID, viewID: viewID))
        let staleGen = cache.generation
        cache.invalidate(colID)
        cache.publish(key, state: .missingCollection, generation: staleGen)
        XCTAssertNil(cache.states[key])

        let relField = CollectionField(name: "Rel", kind: .relation)
        var row = CollectionRecord()
        let item = VeritasCollection(name: "Tasks", fields: [relField], records: [row], views: [CollectionSavedView(name: "All")])
        row.values[relField.id] = .relation([CollectionRelation(collectionID: item.id, recordID: row.id)])
        let copy = DocsRecordDraft.duplicate(row, in: item)
        XCTAssertNotEqual(copy.id, row.id)
        if case .relation(let links) = copy.values[relField.id] {
            XCTAssertEqual(links.first?.recordID, copy.id)
        } else {
            XCTFail("Expected self-relation to remain populated and remapped to copied ID")
        }
    }

    // C01.1 / CL-96, CL-98, CL-108: Direct creation skips setup form, preserves single receipt on failure, cleans placed IDs.
    @MainActor
    func testPhase6DirectCollectionCreationAndPendingInspection() async throws {
        enum SimulatedFailure: Error { case noteSave }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let noteID = UUID()

        for layout in [CollectionSavedView.Layout.table, .gallery, .kanban] {
            var placedIDs = Set<UUID>()
            let receipt = try await DocsCollectionPlacement.createDirect(
                note: noteID, layout: layout, in: store, check: {}, commit: { ticket in
                    placedIDs.insert(ticket.id)
                }
            )
            XCTAssertEqual(receipt.layout, layout)
            XCTAssertEqual(placedIDs, [receipt.id])
            let loaded = try await store.collections.load(id: receipt.collectionID)
            XCTAssertEqual(loaded.records.count, 3)
            let inspect = DocsCollectionPlacement.inspectPending(in: store, note: noteID, placed: placedIDs)
            XCTAssertTrue(inspect.pending.isEmpty)
            XCTAssertEqual(inspect.damagedCount, 0)
            XCTAssertFalse(inspect.loadFailed)
        }

        // Stale check before stage must write zero Collections and zero receipts.
        let beforeCount = try await store.collections.list().count
        let staleNote = UUID()
        do {
            _ = try await DocsCollectionPlacement.createDirect(
                note: staleNote, layout: .table, in: store,
                check: { throw CollectionPlacementError.stale },
                commit: { _ in XCTFail("Commit must not run after stale check") }
            )
            XCTFail("Expected stale error")
        } catch CollectionPlacementError.stale {}
        let afterStaleCount = try await store.collections.list().count
        XCTAssertEqual(afterStaleCount, beforeCount)
        XCTAssertTrue(DocsCollectionPlacement.inspectPending(in: store, note: staleNote, placed: []).pending.isEmpty)

        // Failed note write after stage keeps exactly one pending receipt for Retry without duplicating.
        let retryNote = UUID()
        do {
            _ = try await DocsCollectionPlacement.createDirect(
                note: retryNote, layout: .gallery, in: store,
                check: {}, commit: { _ in throw SimulatedFailure.noteSave }
            )
            XCTFail("Expected note save failure")
        } catch SimulatedFailure.noteSave {}
        let broken = root.appendingPathComponent("DocsCollectionInsertions")
            .appendingPathComponent(retryNote.uuidString).appendingPathComponent("broken.json")
        try Data([0xff]).write(to: broken)
        let pending = DocsCollectionPlacement.inspectPending(in: store, note: retryNote, placed: [])
        XCTAssertEqual(pending.pending.count, 1)
        XCTAssertEqual(pending.damagedCount, 1)
        XCTAssertFalse(pending.loadFailed)
        let placedAfterCleanup = DocsCollectionPlacement.inspectPending(
            in: store, note: retryNote, placed: [pending.pending[0].id]
        )
        XCTAssertTrue(placedAfterCleanup.pending.isEmpty)
        XCTAssertEqual(placedAfterCleanup.damagedCount, 1)
    }

    // C01.2 / CL-40, CL-102, CL-108: One data set across views and placement-local ordering.
    @MainActor
    func testPhase6PlacementLocalViewOrderAndIndependentViews() async throws {
        var seed = try DocsCollectionPlacement.starter("Fruit", layout: .table)
        let gallery = CollectionSavedView(name: "Gallery", layout: .gallery)
        var board = CollectionSavedView(name: "Board", layout: .kanban)
        board.configuration.grouping = CollectionSort(seed.fields[1].id)
        seed.views.append(contentsOf: [gallery, board])
        let recordIDs = Set(seed.records.map(\.id))

        XCTAssertNotNil(DocsCollectionViewNaming.duplicateConflict(" gallery ", existingViews: seed.views))
        XCTAssertNil(DocsCollectionViewNaming.duplicateConflict("Weekly", existingViews: seed.views))

        let options = seed.views.map {
            DocsCollectionViewOption(id: $0.id, name: $0.name, layout: $0.layout, isFavorite: $0.docsFavorite == true)
        }
        let customOrder = [board.id, seed.views[0].id, gallery.id]
        XCTAssertEqual(DocsCollectionViewNaming.ordered(options, placementOrder: customOrder).map(\.id), customOrder)

        for view in seed.views {
            let proj = try await DocsCollectionInlineProjection.make(seed, viewID: view.id)
            let projectedIDs = Set(proj.result.groups.flatMap(\.rows).map(\.id))
            XCTAssertEqual(projectedIDs, recordIDs)
        }
    }

    // C01.3 / CL-101, CL-109: Legacy pageText compatibility, future schema rejection and duplicate safety.
    func testPhase6LegacyRecordBodyCompatibilityAndFutureSchemaRejection() throws {
        let title = CollectionField(name: "Title", kind: .text)
        let rel = CollectionField(name: "Self", kind: .relation)
        let empty = CollectionRecord(values: [title.id: .text("Empty")])
        var richPlain = CollectionRecord(values: [title.id: .text("Unicode")], pageText: "Line 1\nمرحبا 🌊\nLine 3")
        let base = VeritasCollection(name: "Legacy", fields: [title, rel], records: [empty], views: [CollectionSavedView(name: "All")])
        XCTAssertEqual(base.schemaVersion, 1)

        var withPlain = VeritasCollection(name: "Legacy", fields: [title, rel], records: [empty, richPlain], views: [CollectionSavedView(name: "All")])
        withPlain.records[1].values[rel.id] = .relation([CollectionRelation(collectionID: withPlain.id, recordID: richPlain.id)])
        richPlain = withPlain.records[1]
        XCTAssertEqual(withPlain.schemaVersion, 3)
        let encoded = try JSONEncoder().encode(withPlain)
        let decoded = try JSONDecoder().decode(VeritasCollection.self, from: encoded)
        XCTAssertEqual(decoded.records[1].pageText, "Line 1\nمرحبا 🌊\nLine 3")

        // Schema 6 requires a real body. Unknown newer versions must still fail closed.
        var futureObj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        futureObj["schemaVersion"] = 6
        let missingBody = try JSONSerialization.data(withJSONObject: futureObj)
        XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: missingBody)) { error in
            XCTAssertEqual(error as? CollectionValidationError, .invalidMetadata)
        }
        futureObj["schemaVersion"] = 7
        let missingLayout = try JSONSerialization.data(withJSONObject: futureObj)
        XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: missingLayout)) { error in
            XCTAssertEqual(error as? CollectionValidationError, .invalidMetadata)
        }
        let futureVersion = VeritasCollection.currentSchemaVersion + 1
        futureObj["schemaVersion"] = futureVersion
        let futureData = try JSONSerialization.data(withJSONObject: futureObj)
        XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: futureData)) { error in
            XCTAssertEqual(error as? CollectionValidationError, .unsupportedSchema(futureVersion))
        }

        // Mismatched schema version (claiming schema 2 while carrying pageText) must fail closed.
        var mismatchObj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        mismatchObj["schemaVersion"] = 2
        let mismatchData = try JSONSerialization.data(withJSONObject: mismatchObj)
        XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: mismatchData)) { error in
            XCTAssertEqual(error as? CollectionValidationError, .invalidMetadata)
        }

        // Duplication creates independent IDs, remaps self-links, and preserves plain pageText.
        let copy = try withPlain.duplicate(named: "Legacy Copy")
        XCTAssertEqual(copy.records[1].pageText, richPlain.pageText)
        XCTAssertNotEqual(copy.records[1].id, richPlain.id)
        if case .relation(let links) = copy.records[1].values[copy.fields[1].id] {
            XCTAssertEqual(links, [CollectionRelation(collectionID: copy.id, recordID: copy.records[1].id)])
        } else {
            XCTFail("Expected duplicated self-link to remap to copy ID")
        }
    }

    // C01.4 / CL-99, CL-109: Record origin preserves return state and flags filtered-out records.
    @MainActor
    func testPhase6RecordOriginRoundTripAndFilteredOutState() async throws {
        let nameField = CollectionField(name: "Name", kind: .text)
        let scoreField = CollectionField(name: "Score", kind: .number)
        let apple = CollectionRecord(values: [nameField.id: .text("Apple"), scoreField.id: .number(10)])
        var view = CollectionSavedView(name: "High", layout: .table)
        view.configuration.filters = [.init(scoreField.id, .greaterOrEqual, .number(14))]
        let item = VeritasCollection(name: "Items", fields: [nameField, scoreField], records: [apple], views: [view])

        let placementID = UUID()
        let origin = DocsRecordOrigin(
            placementID: placementID,
            viewID: view.id,
            recordID: apple.id,
            groupOccurrence: "nil",
            rowIndex: 2,
            horizontalOffset: 128,
            searchQuery: "App",
            isSearching: true,
            collapsedGroups: [nil],
            isSecondaryPane: true
        )
        XCTAssertEqual(origin.placementID, placementID)
        XCTAssertEqual(origin.horizontalOffset, 128)
        var state = DocsCollectionUIState()
        let request = DocsRecordReturn(origin: origin)
        state.restore(request, placement: placementID, view: view.id, secondary: false)
        XCTAssertNil(state.activeRecordID)
        state.restore(request, placement: placementID, view: view.id, secondary: true)
        XCTAssertEqual(state.activeRecordID, apple.id)
        XCTAssertEqual(state.horizontalOffset, 128)
        XCTAssertEqual(state.searchQuery, "App")
        XCTAssertEqual(state.scrollRowID, "nil-" + apple.id.uuidString)
        state.searchQuery = "Changed after return"
        state.activeRecordID = nil
        state.restore(request, placement: placementID, view: view.id, secondary: true)
        XCTAssertNil(state.activeRecordID)
        XCTAssertEqual(state.searchQuery, "Changed after return")
        var remount = DocsCollectionUIState()
        remount.restore(request, placement: placementID, view: view.id, secondary: true)
        XCTAssertNil(remount.activeRecordID)
        XCTAssertTrue(request.ownsRowScroll(for: apple.id))
        XCTAssertFalse(request.ownsRowScroll(for: UUID()))
        XCTAssertTrue(request.claim(.lane))
        XCTAssertTrue(request.claim(.row))
        XCTAssertFalse(request.claim(.row))
        XCTAssertTrue(request.claim(.horizontal))
        XCTAssertFalse(request.claim(.horizontal))
        XCTAssertEqual(state.restored?.origin.rowIndex, 2)
        state.clearRecordSelection()
        XCTAssertNil(state.restored)
        XCTAssertNil(state.lastRecordOrigin)
        XCTAssertNil(state.scrollRowID)
        let added = DocsRecordReturn(origin: origin, selectionOnly: true)
        XCTAssertFalse(added.ownsRowScroll(for: apple.id))
        state.restore(added, placement: placementID, view: UUID(), secondary: true)
        XCTAssertNil(state.activeRecordID)
        state.restore(added, placement: placementID, view: view.id, secondary: true)
        XCTAssertEqual(state.activeRecordID, apple.id)
        XCTAssertNil(state.scrollRowID)
        XCTAssertEqual(state.searchQuery, "Changed after return")
        state.clearRecordSelection()
        remount.restore(added, placement: placementID, view: view.id, secondary: true)
        XCTAssertNil(remount.activeRecordID)
        XCTAssertEqual(DocsCollectionSizing.height(for: .large, layout: .gallery, rowCount: 1,
                                                 measuredContent: 301), 377)
        XCTAssertTrue(origin.isSecondaryPane)
        XCTAssertEqual(origin.collapsedGroups, [nil])

        let snapshot = try await CollectionTablePresentation.make(item, view: view, savedRecord: apple.id)
        XCTAssertTrue(snapshot.filteredOut)
        XCTAssertTrue(snapshot.pageOrder.isEmpty)
    }

    // C02.1 / CL-59, CL-82, CL-103, CL-110: Summary scopes + Blue/Mira/BODY6 privacy across exports.
    func testPhase6SummaryScopesAndBlueMiraPrivacyAcrossExports() throws {
        let amount = CollectionField(name: "Amount", kind: .number)
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [
            .init(name: "A"), .init(name: "B")
        ])
        let grouped = CollectionRecord(values: [
            amount.id: .number(16),
            tags.id: .multipleChoice(tags.choices.map(\.id))
        ])
        let rows: [CollectionRecord] = [12, 13, 14, 15].map {
            CollectionRecord(values: [amount.id: .number(Double($0))])
        } + [grouped, CollectionRecord(values: [:])]
        var numView = CollectionSavedView(name: "Filtered")
        numView.configuration.filters = [.init(amount.id, .greaterOrEqual, .number(14))]
        numView.configuration.grouping = CollectionSort(tags.id)
        numView.configuration.summaries = [
            CollectionSummary(amount.id, .sum, scope: .visible)
        ]
        let numItem = VeritasCollection(name: "Totals", fields: [amount, tags], records: rows, views: [numView])
        let visibleResult = try CollectionViewEvaluator.evaluate(numItem, view: numView)
        XCTAssertEqual(visibleResult.count, 3)
        XCTAssertEqual(visibleResult.summaries[amount.id], .number(45))

        var allView = numView
        allView.configuration.summaries = [CollectionSummary(amount.id, .sum, scope: .all)]
        let allResult = try CollectionViewEvaluator.evaluate(numItem, view: allView)
        XCTAssertEqual(allResult.summaries[amount.id], .number(70))

        // Blue/Mira/BODY6 privacy fixture across preview and Collection exports.
        let nameField = CollectionField(name: "Name", kind: .text)
        let secretField = CollectionField(name: "Internal", kind: .text)
        let blue = CollectionRecord(values: [nameField.id: .text("Blue"), secretField.id: .text("HIDDEN_BLUE")])
        let mira = CollectionRecord(values: [nameField.id: .text("Mira")], pageText: "BODY6")
        var blueView = CollectionSavedView(name: "BlueOnly")
        blueView.configuration.filters = [.init(nameField.id, .equals, .text("Blue"))]
        blueView.configuration.presentation.hidden = [secretField.id]
        let privacyItem = VeritasCollection(name: "Privacy", fields: [nameField, secretField],
                                            records: [blue, mira], views: [blueView])

        let previewRows = try DocsExportRows(item: privacyItem, viewID: blueView.id)
        XCTAssertTrue(previewRows.text.contains("Blue"))
        XCTAssertFalse(previewRows.text.contains("Mira"))
        XCTAssertFalse(previewRows.text.contains("BODY6"))
        XCTAssertFalse(previewRows.text.contains("HIDDEN_BLUE"))

        let viewExport = try CollectionExport(privacyItem, scope: .view(blueView.id)).readableText()
        XCTAssertTrue(viewExport.contains("Blue"))
        XCTAssertFalse(viewExport.contains("Mira"))
        XCTAssertFalse(viewExport.contains("BODY6"))
        XCTAssertFalse(viewExport.contains("HIDDEN_BLUE"))

        let completeExport = try CollectionExport(privacyItem, scope: .complete).readableText()
        XCTAssertTrue(completeExport.contains("Blue"))
        XCTAssertTrue(completeExport.contains("Mira"))
        XCTAssertTrue(completeExport.contains("BODY6"))
    }

    func testInlineTableHeightDoesNotDependOnLazyViewport() {
        for measurement: CGFloat in [0, 60, 250, 600] {
            let normal = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3,
                                                       measuredContent: measurement)
            XCTAssertEqual(normal, 275) // chrome 76, header and footer 68, three 43-point rows, rules 2
            let accessible = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3,
                                                           accessibilitySize: true, measuredContent: measurement)
            XCTAssertEqual(accessible - normal, 42)
            let collapsed = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 0,
                                                          groupCount: 3, isGrouped: true,
                                                          measuredContent: measurement, allGroupsCollapsed: true)
            XCTAssertEqual(collapsed, 236)
            let empty = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 0,
                                                      groupCount: 3, isGrouped: true, measuredContent: measurement)
            XCTAssertEqual(empty, 202)
        }
    }

    // C03.1 / CL-92, CL-104, CL-105, CL-110: Sizing for 0/1/3/4 items, Add tile, preview modes, hidden lanes & banner.
    func testPhase6CollectionSizingForZeroOneThreeFourItemsAndAddTile() {
        let emptyTable = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 0)
        XCTAssertEqual(emptyTable, 202)
        let withBanner = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 1, hasBanner: true)
        let noBanner = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 1, hasBanner: false)
        XCTAssertEqual(withBanner - noBanner, 28)

        let threeNoAdd = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium, includeAddTile: false
        )
        let threeWithAdd = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium, includeAddTile: true
        )
        XCTAssertGreaterThan(threeWithAdd, threeNoAdd)

        let noPreview = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 1, columnWidth: 720, cardSize: .medium, previewMode: .none
        )
        let immersive = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 1, columnWidth: 720, cardSize: .medium, previewMode: .immersive
        )
        XCTAssertLessThan(noPreview, immersive)

        let boardPlain = DocsCollectionSizing.height(for: .large, layout: .kanban, rowCount: 1, hasHiddenLanes: false)
        let boardHidden = DocsCollectionSizing.height(for: .large, layout: .kanban, rowCount: 1, hasHiddenLanes: true)
        XCTAssertEqual(boardHidden - boardPlain, 24)
    }
}
