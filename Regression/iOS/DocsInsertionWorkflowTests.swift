import XCTest
import SwiftUI
import UIKit
import DocumentModel
@testable import Veritas

// DI-02...06. Only synthetic documents enter this observer. Record identities and
// comparisons, never attributed strings, user input, file paths or serialized bytes.
@MainActor
final class InsertionRun: ObservableObject, DocsInsertionObserver {
    @Published var note: VeritasDocument
    @Published var jump: TextBlockJump?
    let store: VeritasLibraryStore
    let secondary: Bool
    let audio = AudioSyncManager()
    let indexer = VisionOCRIndexer()
    var railBridge: DocsSplitBridge?
    var tabData: Data?
    weak var presentationWindow: UIWindow?
    var picker: DocsInsertPicker?
    var lastRequest: DocsInsertRequest?
    var preparedNote: VeritasDocument?
    var candidateNote: VeritasDocument?
    var target: UUID?
    var liveIndex: TextBlockIndex?
    var events = [String]()
    var log = [String]()
    var depth = 0
    var probe: DocsInsertionProbe?
    var publishBoard: ((VeritasDocument) -> Void)?
    private var operation: UUID?
    private var attempt = 0
    private var waiter: (Set<String>, XCTestExpectation)?

    init(_ note: VeritasDocument, store: VeritasLibraryStore, secondary: Bool) {
        self.note = note
        self.store = store
        self.secondary = secondary
        log.append("note=\(note.id) secondary=\(secondary)")
    }

    func mark(_ event: String, _ details: String = "") {
        events.append(event)
        let label = probe == nil ? "" : "event=\(events.count) attempt=\(attempt) "
        log.append("\(label)\(operation?.uuidString ?? "-") \(event) \(details)")
        if let (names, expectation) = waiter, names.contains(event) {
            waiter = nil
            expectation.fulfill()
        }
    }

    func startAttempt() {
        guard let probe else { return }
        attempt += 1
        operation = nil
        probe.expectedRevision = nil
        probe.installedRevision = nil
        mark("begin", "owner=\(note.id) secondary=\(secondary)")
    }

    // Record the first violated invariant even if a later reload repairs it.
    // Draft-vs-binding differences during typing and picker presentation are normal.
    func check(_ matches: Bool, _ stage: String, line: UInt = #line) {
        guard let probe, !matches else { return }
        probe.signal(stage)
        if probe.firstMismatch == nil {
            probe.firstMismatch = stage
            mark("firstMismatch", stage)
        }
        XCTFail("Insertion checkpoint failed at \(stage)", line: line)
    }

    // A callback can fire synchronously within a key action or on a later layout pass.
    func waitFor(_ names: Set<String>, since start: Int, line: UInt = #line) async throws {
        if events.dropFirst(start).contains(where: { names.contains($0) }) { return }
        let signal = XCTestExpectation(description: names.sorted().joined(separator: " or "))
        waiter = (names, signal)
        defer { waiter = nil }
        let result = await XCTWaiter.fulfillment(of: [signal], timeout: 15)
        guard result == .completed else {
            if let probe, probe.firstMismatch == nil { probe.firstMismatch = "missing \(names.sorted())" }
            XCTFail("Missing \(names.sorted()) after \(events.dropFirst(start))", line: line)
            throw Failure.noCallback
        }
    }

    enum Failure: Error { case noCallback }

    func captured(_ insertion: DocsInsertion, secondary: Bool, undoDepth: Int) {
        operation = insertion.id
        depth = undoDepth
        XCTAssertEqual(secondary, self.secondary)
        XCTAssertEqual(insertion.source.noteID, note.id)
        mark("capture", "rev=\(insertion.revision) depth=\(depth) selection=\(insertion.selection) " +
             "range=\(String(describing: insertion.slash?.range)) ids=\(insertion.source.index.blocks.map(\.id)) " +
             "length=\(insertion.source.rich.length) anchors=\(insertion.anchors)")
        if probe != nil {
            check(insertion.source.rich.string == note.richBodyPlainText, "capture.body")
            check(insertion.anchors == DocsInsertionProbe.anchors(note), "capture.anchors")
        }
    }

    func validated(_ id: UUID, choice: String, results: [String]) {
        if let probe {
            if results.first != choice { probe.signal("menu.nonLeadingChoice") }
            mark("validated", "choice=\(choice) results=\(results)")
            check(id == operation && results.contains(choice), "validation.choice")
        }
    }

    func prepared(_ request: DocsInsertRequest) {
        lastRequest = request
        preparedNote = note
        XCTAssertEqual(request.id, operation)
        var expected = request.insertion.source.rich.string as NSString
        var blocks = request.insertion.source.index.blocks
        if let gap = request.insertion.boundary {
            XCTAssertNil(request.insertion.slash)
            let extra = [gap.reserved] + [gap.trailing].compactMap { $0 }
            blocks.insert(contentsOf: extra, at: gap.row)
            expected = expected.replacingCharacters(in: NSRange(location: gap.insertion, length: 0),
                                                     with: String(repeating: "\n", count: extra.count)) as NSString
            XCTAssertEqual(request.target.offset, gap.insertion + 1)
        }
        if let typed = request.insertion.typedBlock {
            // A prepared copy consumes the exact typed command. The live document
            // must still retain the literal until the transaction commits.
            XCTAssertNil(request.insertion.slash)
            XCTAssertNil(request.insertion.boundary)
            guard NSMaxRange(typed.range) <= expected.length else {
                XCTFail("Typed command lies outside the captured source")
                return
            }
            XCTAssertEqual(expected.substring(with: typed.range), typed.token)
            XCTAssertEqual(request.target.offset, typed.range.location)
            expected = expected.replacingCharacters(in: typed.range, with: "") as NSString
        } else if let range = request.insertion.slash?.range {
            expected = expected.replacingCharacters(in: range, with: "") as NSString
        }
        mark("prepared", "offset=\(request.target.offset) clean=\(request.target.rich.string == expected as String) " +
             "route=\(request.routePath) block=\(String(describing: request.blockID))")
        check(request.target.rich.string == expected as String, "prepare.token")
        check(request.routePath == probe?.lastContext?.route, "prepare.route")
        XCTAssertEqual(request.target.rich.string, expected as String)
        XCTAssertEqual(request.target.index.blocks, blocks)
    }

    private(set) var inlineTitle = false

    func presented(_ picker: DocsInsertPicker) {
        inlineTitle = picker.request.inlineTitle
        self.picker = picker
        mark("picker")
    }

    var fileStages: [DocsFileTrace] = []
    func fileStage(_ trace: DocsFileTrace) {
        fileStages.append(trace)
        mark("file.\(trace.stage)", "ticket=\(trace.ticket) owner=\(trace.owner) secondary=\(trace.secondary) " +
             "revision=\(trace.revision) focused=\(trace.bodyFocused) uptime=\(trace.uptime) available=\(trace.availableBytes)")
    }

    func dismissed() {
        picker = nil
        mark("dismiss")
    }

    func candidate(_ note: VeritasDocument, focus: UUID?) {
        candidateNote = note
        target = focus
        mark("candidate", "target=\(String(describing: focus)) ids=\(note.textBlocks?.map(\.id) ?? []) " +
             "tables=\(note.tables.map(\.id)) links=\(note.collectionReferences.map(\.id))")
        if probe != nil {
            check(DocsInsertionProbe.decodes(note), "candidate.rtf")
            if let request = lastRequest, focus == nil {
                check(note.richBodyPlainText == request.target.rich.string, "candidate.token")
            }
            mark("candidateBody", "length=\(note.richBodyPlainText.utf16.count) anchors=\(DocsInsertionProbe.anchors(note))")
        }
    }

    func persisted(_ saved: VeritasDocument, operation id: UUID) {
        guard probe != nil else { return }
        check(id == operation && saved == candidateNote, "persist.owner")
        // The original writer may still have work queued. A separate reader
        // cannot drain it and thereby conceal a late overwrite.
        do {
            let reader = VeritasLibraryStore(rootDirectory: store.rootDirectory)
            let disk = try reader.loadDocument(id: saved.id)
            check(DocsInsertionProbe.agrees(disk, with: saved), "persist.snapshot")
            check(DocsInsertionProbe.decodes(disk), "persist.rtf")
            mark("persisted", "length=\(disk.richBodyPlainText.utf16.count) anchors=\(DocsInsertionProbe.anchors(disk))")
        } catch {
            check(false, "persist.read")
        }
    }

    func published(_ note: VeritasDocument, revision: Int, undoDepth: Int) {
        if let probe, let candidateNote {
            probe.expectedRevision = revision
            check(DocsInsertionProbe.agrees(note, with: candidateNote), "publish.candidate")
            check(DocsInsertionProbe.agrees(self.note, with: candidateNote), "publish.binding")
            check(undoDepth == depth + 1, "publish.history")
        }
        mark("published", "rev=\(revision) delta=\(undoDepth - depth) matches=\(note == candidateNote)")
        XCTAssertEqual(undoDepth - depth, 1)
        XCTAssertEqual(note.richBodyRTFData, candidateNote?.richBodyRTFData)
        XCTAssertEqual(note.textBlocks, candidateNote?.textBlocks)
        XCTAssertEqual(note.richBodyPlainText, candidateNote?.richBodyPlainText)
    }

    func body(_ stage: DocsBodyCheckpoint, view: UITextView, index: TextBlockIndex,
              owner: UUID, revision: Int, generation: Int, context: DocsBodyContext) {
        liveIndex = index
        let matches = view.textStorage.string == note.richBodyPlainText
        if let probe {
            probe.lastContext = context
            let details = "route=\(context.route) query=\(String(describing: context.query)) " +
                "ime=\(view.markedTextRange != nil) lengths=\(view.textStorage.length)/\(note.richBodyPlainText.utf16.count) " +
                "offsets=\(context.offsets) pending=\(String(describing: context.pendingOffsets))"
            mark("context", "\(stage.rawValue) \(details)")
            if stage == .installed {
                mark("source", "load=\(context.load?.rawValue ?? "-") rejected=\(context.rejection?.rawValue ?? "-")")
            }
            if stage == .installed || stage == .reload || stage == .jump {
                if let expected = probe.expectedRevision, probe.installedRevision == nil || expected == revision {
                    check(revision == expected && owner == note.id, "install.revision")
                    check(view === probe.mounted, "install.view")
                    check(matches, "install.body")
                    check(index.blocks == note.textBlocks, "install.index")
                    check(context.offsets == DocsInsertionProbe.anchors(note), "install.anchors")
                    if stage == .installed { probe.installedRevision = revision }
                }
            }
        }
        mark(stage.rawValue, "owner=\(owner) rev=\(revision) gen=\(generation) responder=\(view.isFirstResponder) " +
             "selection=\(view.selectedRange) matchesBinding=\(matches) ids=\(index.blocks.map(\.id))")
    }

    var onLayout: ((UUID, [UUID: CGRect]) -> Void)?

    func layout(owner: UUID, revision: Int, route: [UUID], frames: [UUID: CGRect], view: UITextView) {
        onLayout?(owner, frames)
        guard let probe else { return }
        probe.frames = frames
        check(owner == note.id && view === probe.mounted, "layout.owner")
        mark("layout", "rev=\(revision) route=\(route) \(probe.geometry(view))")
        for id in frames.keys { mark("layout-\(id)") }
    }

    func interaction(_ outcome: DocsInputOutcome, point: CGPoint, view: UITextView,
                     touched: UUID?, caret: UUID?, inBand: Bool?) {
        guard let probe else { return }
        mark(outcome.rawValue, "touched=\(String(describing: touched)) caretID=\(String(describing: caret)) " +
             "band=\(String(describing: inBand)) responder=\(view.isFirstResponder) " +
             "ime=\(view.markedTextRange != nil) selection=\(view.selectedRange) \(probe.geometry(view, point: point))")
    }

    func boundary(point: CGPoint, nearest: Int, fragment: CGRect, previous: UUID?, next: UUID?,
                  pending: [UUID: Int]?, offsets: [UUID: Int], scroll: CGPoint) {
        guard probe != nil else { return }
        mark("boundaryHit", "point=\(point) nearest=\(nearest) fragment=\(fragment) scroll=\(scroll) " +
             "previous=\(String(describing: previous)) next=\(String(describing: next)) " +
             "pending=\(String(describing: pending)) anchors=\(offsets)")
    }

    func reopen(expected: VeritasDocument? = nil) throws -> VeritasDocument {
        let target = expected ?? note
        store.flushPendingSaves(for: target.id)
        let disk = try VeritasLibraryStore(rootDirectory: store.rootDirectory).loadDocument(id: target.id)
        if probe != nil {
            check(DocsInsertionProbe.agrees(disk, with: target), "drained.snapshot")
            check(DocsInsertionProbe.decodes(disk), "drained.rtf")
        }
        mark("disk", "body=\(disk.richBodyPlainText == target.richBodyPlainText) ids=\(disk.textBlocks == target.textBlocks) " +
             "tables=\(disk.tables.count) links=\(disk.collectionReferences.count)")
        XCTAssertEqual(disk.id, target.id)
        XCTAssertEqual(disk.richBodyPlainText, target.richBodyPlainText)
        XCTAssertEqual(disk.richBodyRTFData, target.richBodyRTFData)
        XCTAssertEqual(disk.textBlocks, target.textBlocks)
        XCTAssertEqual(disk.tables.map(\.id), target.tables.map(\.id))
        XCTAssertEqual(disk.collectionReferences, target.collectionReferences)
        return disk
    }
}

private struct InsertionPane: View {
    @ObservedObject var run: InsertionRun

    var body: some View {
        editor.onAppear { run.mark("mounted") }
    }

    private var editor: TextDocumentEditorView {
        var editor = TextDocumentEditorView(
            document: $run.note, settings: .constant(VeritasSettings()), store: run.store,
            ocrIndexer: run.indexer, audioManager: run.audio,
            palette: VeritasThemePalette.palette(for: .coreLight),
            assetDirectory: run.store.assetDirectory(for: run.note.id),
            hasNoteSwitcherTarget: run.railBridge == nil, onBack: {}, onToggleSwitcher: {},
            onSaveDocument: { doc in
                run.store.scheduleSaveDocument(doc, debounce: run.secondary ? 0.35 : 0.25)
                run.mark("queued")
            }, onOpenSettings: {}, onOpenTemplates: {}, onOpenAudioSheet: {},
            onInsertPhotoLibrary: {}, onInsertImageFile: {}, onScanDocument: nil,
            onExportPDF: {}, onExportVeritas: {}, isSplitSecondary: run.secondary,
            publishBoard: run.publishBoard, blockJump: $run.jump
        )
        if let bridge = run.railBridge { editor = editor.docsNavigationBridge(bridge) }
        editor.insertionObserver = run
        return editor
    }
}

final class DocsInsertionWorkflowTests: XCTestCase {
    @MainActor
    func testUsageSeparatesSharedFilesFromRepeatedDocReferencesWithoutSaving() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let name = try store.importDeduplicatedAssetDataOrThrow(Data([1, 2, 3]), fileExtension: "m4a")
        var a = VeritasDocument(layoutMode: .textDocument)
        a.audioTracks = [.init(filename: name), .init(filename: name)]
        var b = VeritasDocument(layoutMode: .textDocument)
        b.audioTracks = [.init(filename: name)]
        try store.saveDocument(a)
        try store.saveDocument(b)
        let missing = VeritasDocument(layoutMode: .textDocument)
        var trash = VeritasDocument(layoutMode: .textDocument)
        trash.deletedAt = Date()
        let file = store.noteURL(for: a.id)
        let before = try Data(contentsOf: file)
        let cards = [a, b, missing, trash, VeritasDocument()].map { NoteCardSummary(from: $0) }
        let result = try await DocsLibraryUsage.measure(store: store, cards: cards)
        XCTAssertEqual(result.shared.count, 1)
        XCTAssertEqual(result.shared.bytes, 3)
        XCTAssertEqual(result.referenced.bytes, 3)
        XCTAssertEqual(result.docReferences, 3)
        XCTAssertEqual(result.unscannedDocs, 1)
        XCTAssertEqual(result.trash, 1)
        XCTAssertEqual(result.otherNotes, 1)
        XCTAssertEqual(result.total, result.notes.bytes + 3)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    @MainActor
    func testFolderStageChecksBothMountedAndSavedSourcesBeforeDelivery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var live = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Live unique body")
        let saved = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Closed unique body")
        try store.saveDocument(saved)
        let cards = [NoteCardSummary(from: live), NoteCardSummary(from: saved)]
        try store.saveManifest(.init(summaries: cards))
        let selection = try DocsFolderExport(DocsFolders(.init(), notes: cards), root: nil)
        var reads = 0
        var change = false
        let owners = DocsDailyExport.Owners(mounted: [live.id]) { id in
            reads += 1
            XCTAssertEqual(id, live.id)
            if change && reads == 2 { live.richBodyPlainText = "Replaced" }
            return try XCTUnwrap(DocsExportSource(document: live, snapshot: try DocsCapture.snapshot(live), route: DocsPageRoute()))
        }
        let result = try await selection.stage(store: store, nested: false, owners: { owners })
        let file = try XCTUnwrap(result.files.first)
        let bytes = try Data(contentsOf: file)
        XCTAssertNotNil(bytes.range(of: Data("Live unique body".utf8)))
        XCTAssertNotNil(bytes.range(of: Data("Closed unique body".utf8)))
        result.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        reads = 0
        change = true
        do {
            let stale = try await selection.stage(store: store, nested: false, owners: { owners })
            stale.discard()
            XCTFail("Editor changed before handoff")
        } catch DocsFolderExport.Failure.changed {}
    }

    @MainActor
    func testFolderArchiveMatchesIndependentZipfileBytesAndRejectsAliases() throws {
        typealias Part = DocsOutputArchive.Part
        let a = Part(path: "F1-學/D1-a.md", data: Data("123456789".utf8))
        let b = Part(path: "F1-學/D2-b.md", data: Data("# Test\n".utf8))
        // Python zipfile, ZIP_STORED, DOS, archive bit, default ZipInfo timestamp.
        let fixture = "UEsDBBQAAAgAAAAAIQAmOfTLCQAAAAkAAAAOAAAARjEt5a24L0QxLWEubWQxMjM0NTY3ODlQSwMEFAAACAAAAAAhAJYUz1gHAAAABwAAAA4AAABGMS3lrbgvRDItYi5tZCMgVGVzdApQSwECFAAUAAAIAAAAACEAJjn0ywkAAAAJAAAADgAAAAAAAAAAACAAAAAAAAAARjEt5a24L0QxLWEubWRQSwECFAAUAAAIAAAAACEAlhTPWAcAAAAHAAAADgAAAAAAAAAAACAAAAA1AAAARjEt5a24L0QyLWIubWRQSwUGAAAAAAIAAgB4AAAAaAAAAAAA"
        XCTAssertEqual(try DocsOutputArchive.encode([a, b]), try XCTUnwrap(Data(base64Encoded: fixture)))
        for path in ["../oops", "/a", "a//b", "a\\b", "F1-學", a.path.uppercased(), a.path + "/x"] {
            XCTAssertThrowsError(try DocsOutputArchive.encode([a, Part(path: path, data: b.data)]))
        }
        XCTAssertThrowsError(try DocsOutputArchive.encode([]))
    }

    @MainActor
    func testFolderExportScopesByIdentityAndNeverParsesTitles() throws {
        let a = LibrarySubject(name: "../Same")
        let b = LibrarySubject(name: "../Same")
        let child = LibrarySubject(name: "Same", parentSubjectId: a.id)
        func note(_ subject: UUID?) -> NoteCardSummary {
            var doc = VeritasDocument(layoutMode: .textDocument)
            doc.title = "../CON\\a:b\n"
            doc.subjectId = subject
            return NoteCardSummary(from: doc)
        }
        let items = [note(a.id), note(a.id), note(b.id), note(child.id), note(nil)]
        var trash = note(a.id)
        trash.deletedAt = Date()
        let folders = DocsFolders(.init(subjects: [a, b, child]), notes: items + [trash, NoteCardSummary(from: VeritasDocument())])
        let one = try DocsFolderExport(folders, root: .subject(a.id))
        XCTAssertEqual(Set(one.entries.map(\.id)), [items[0].id, items[1].id, items[3].id])
        XCTAssertEqual(one.entries.last?.path.split(separator: "/").count, 3)
        let all = try DocsFolderExport(folders, root: nil)
        XCTAssertEqual(Set(all.entries.map { $0.path.lowercased() }).count, 5)
        XCTAssertFalse(all.entries.contains { $0.path.contains("..") || $0.path.contains("\\") || $0.path.contains(":") })
        XCTAssertThrowsError(try DocsFolderExport(DocsFolders(.init(subjects: [a, a]), notes: items), root: .subject(a.id)))
        XCTAssertThrowsError(try DocsFolderExport(DocsFolders(.init(), notes: items), root: nil))
    }

    @MainActor
    func testDailyExportNeverFallsBackToDiskForUnavailableLiveOwner() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let day = TextNoteDay(Date())
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Disk")
        note.dailyDate = day
        let card = NoteCardSummary(from: note)
        try store.saveDocument(note)
        try store.saveManifest(.init(summaries: [card]))
        let plan = try XCTUnwrap(DocsDailyExport(cards: [card], start: day, end: day))
        let entry = try XCTUnwrap(plan.entries.first)
        let unavailable = DocsDailyExport.Owners(mounted: [note.id]) { _ in throw DocsDailyExport.Failure.changed }
        XCTAssertThrowsError(try plan.read(entry, store: store, owners: unavailable, includeSubpages: false))
        note.richBodyPlainText = "Mounted"
        let current = DocsDailyExport.Owners(mounted: [note.id]) { id in
            XCTAssertEqual(id, note.id)
            return try XCTUnwrap(DocsExportSource(document: note, snapshot: try DocsCapture.snapshot(note), route: DocsPageRoute()))
        }
        let data = try plan.read(entry, store: store, owners: current, includeSubpages: false)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("Mounted"))
        XCTAssertEqual(try store.loadDocument(id: note.id).richBodyPlainText, "Disk")
    }

    @MainActor
    func testDailyDeliveryChecksEveryByteAndRemovesOnlyStagedFiles() async throws {
        let day = TextNoteDay(Date())
        var a = VeritasDocument(layoutMode: .textDocument)
        var b = VeritasDocument(layoutMode: .textDocument)
        a.dailyDate = day
        b.dailyDate = day
        let cards = [NoteCardSummary(from: a), NoteCardSummary(from: b)]
        let plan = try XCTUnwrap(DocsDailyExport(cards: cards, start: day, end: day))
        let delivery = try await plan.stage { Data($0.filename.utf8) }
        defer { delivery.discard() }
        XCTAssertEqual(delivery.files.count, 2)
        for file in delivery.files {
            XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8))
        }
        var calls = 0
        do {
            _ = try await plan.stage { item in
                calls += 1
                return calls > 2 ? Data("Changed".utf8) : Data(item.filename.utf8)
            }
            XCTFail("Delivery accepted changed content")
        } catch DocsDailyExport.Failure.changed {}
        XCTAssertTrue(delivery.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        delivery.discard()
        XCTAssertTrue(delivery.files.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @MainActor
    func testDailyMarkdownChecksTheOwnerAndDayAndIncludesIndependentMetadata() throws {
        let day = TextNoteDay(Date())
        var note = VeritasDocument(title: "Study", layoutMode: .textDocument, richBodyPlainText: "東京 café")
        note.dailyDate = day
        let plan = try XCTUnwrap(DocsDailyExport(cards: [NoteCardSummary(from: note)], start: day, end: day))
        let entry = try XCTUnwrap(plan.entries.first)
        func source(_ value: VeritasDocument) throws -> DocsExportSource {
            let snapshot = try DocsCapture.snapshot(value)
            return try XCTUnwrap(DocsExportSource(document: value, snapshot: snapshot, route: DocsPageRoute()))
        }
        let result = try DocsDailyExport.markdown(entry, source: source(note), includeSubpages: false)
        let decoded = try XCTUnwrap(String(data: result, encoding: .utf8))
        XCTAssertTrue(decoded.contains("date: " + day.key))
        XCTAssertTrue(decoded.contains("東京 café"))
        XCTAssertFalse(decoded.contains(note.id.uuidString))
        note.dailyDate = day.adding(days: 1)
        XCTAssertThrowsError(try DocsDailyExport.markdown(entry, source: source(note), includeSubpages: false))
        note.dailyDate = day
        note.isContentTemplate = true
        XCTAssertThrowsError(try DocsDailyExport.markdown(entry, source: source(note), includeSubpages: false))
    }

    @MainActor
    func testDailyExportUsesCivilDaysAndRetainsRestoredSiblings() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let leap = TextNoteDay(try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 2, day: 29))), zone: zone)
        let last = try XCTUnwrap(leap.adding(days: 11, zone: zone))
        XCTAssertEqual(last.key, "2024-03-11")
        func note(_ day: TextNoteDay) -> NoteCardSummary {
            var item = VeritasDocument(title: "Same / title", layoutMode: .textDocument)
            item.dailyDate = day
            return NoteCardSummary(from: item)
        }
        let a = note(leap), b = note(leap), c = note(last), deleted = note(last)
        var tombstone = deleted
        tombstone.deletedAt = deleted.modifiedAt.addingTimeInterval(1)
        let cards = [c, a, b, deleted, tombstone]
        let plan = try XCTUnwrap(DocsDailyExport(cards: cards, start: leap, end: last))
        XCTAssertEqual(plan.entries.map(\.filename), ["2024-02-29-1.md", "2024-02-29-2.md", "2024-03-11.md"])
        XCTAssertEqual(Set(plan.entries.map(\.id)), Set([a.id, b.id, c.id]))
        XCTAssertEqual(DocsDailyExport(cards: Array(cards.reversed()), start: leap, end: last), plan)
        XCTAssertNil(DocsDailyExport(cards: cards, start: last, end: leap))
        XCTAssertEqual(DocsDailyExport(cards: cards, start: last, end: last)?.entries.count, 1)
        XCTAssertEqual(DocsDailyExport(cards: [], start: leap, end: last)?.entries.count, 0)
    }

    @MainActor
    func testInlineFormulaDrawRequiresReadableSpaceAndValidSource() throws {
        let font = UIFont.systemFont(ofSize: 16)
        let bounds = CGRect(x: 0, y: 0, width: 84, height: 26)
        let draw = try XCTUnwrap(TextContentRenderer.inline("x^2", font: font, color: .black, bounds: bounds, baseline: 18))
        let image = UIGraphicsImageRenderer(size: bounds.size).image { _ in draw() }
        XCTAssertEqual(image.size, bounds.size)
        XCTAssertNil(TextContentRenderer.inline("x^2", font: font, color: .black, bounds: .zero, baseline: 0))
        XCTAssertNil(TextContentRenderer.inline("x_", font: font, color: .black, bounds: bounds, baseline: 18))
        XCTAssertNil(TextContentRenderer.inline(String(repeating: "a", count: 128), font: font, color: .black,
                                                bounds: bounds, baseline: 18))
    }

    @MainActor
    func testInlineMathUsesExactUTF16RangesAndRevealsSourceForEditing() throws {
        let text = "😀 $$x_i^2$$ $$y$$ $5 $10\n$$ bad$$\n\u{60}$$code$$\u{60}\n\\$$escaped$$\n$$z$$"
        let rich = NSMutableAttributedString(string: text)
        let index = TextBlockIndex(text)
        let first = (text as NSString).range(of: "$$x_i^2$$")
        rich.addAttribute(.link, value: "https://example.org", range: (text as NSString).range(of: "$$y$$"))
        rich.addAttribute(.font, value: UIFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                          range: (text as NSString).range(of: "$$z$$"))
        func find(_ selection: NSRange?) -> [DocsInlineMath] {
            DocsInlineMath.candidates(rich, index: index, visible: NSRange(location: 0, length: rich.length),
                                      selection: selection)
        }
        XCTAssertEqual(find(nil).map(\.range), [first])
        XCTAssertEqual(find(NSRange(location: NSMaxRange(first), length: 0)).first?.source, "x_i^2")
        XCTAssertTrue(find(NSRange(location: first.location + 2, length: 0)).isEmpty)
        XCTAssertTrue(find(first).isEmpty)
        XCTAssertEqual(rich.string, text)
    }

    @MainActor
    func testFormulaTagExclusionStopsAtTheClosingPair() {
        let text = "$$x_1 + #hidden$$ #shown\n#first $$#inside$$ #last\n$$\n#block\n$$\n$#old$ #after"
        let tokens = DocsInlineTags.scan(text, index: TextBlockIndex(text))
        XCTAssertEqual(tokens.map(\.key), ["shown", "first", "last", "after"])
        for token in tokens {
            XCTAssertEqual((text as NSString).substring(with: token.range), "#" + token.name)
        }
    }

    @MainActor
    func testInlineFormulaEditingPreservesBothDelimiterWidths() {
        let modern = DocsInlineFormula(selection: "$$x^2$$")
        XCTAssertEqual(modern.source, "x^2")
        XCTAssertEqual(modern.replacement("y_i"), "$$y_i$$")
        XCTAssertEqual(DocsInlineFormula(selection: "x").replacement("x"), "$$x$$")
        let legacy = DocsInlineFormula(selection: "$x$")
        XCTAssertEqual(legacy.source, "x")
        XCTAssertEqual(legacy.replacement("x_2"), "$x_2$")
        for value in [" x", "x ", "", "x\n2", "x_", "$x$", "a$$b", "x\u{2028}y"] {
            XCTAssertNil(modern.replacement(value))
        }
    }

    @MainActor
    func testMatrixPreviewMeasuresRowsBeforeDrawing() throws {
        let small = try TextContentRenderer.equation(#"\begin{matrix}a&b\end{matrix}"#, dark: false)
        let large = try TextContentRenderer.equation(#"\begin{bmatrix}a&b\\c&\frac{1}{2}\end{bmatrix}"#, dark: true)
        XCTAssertGreaterThan(large.size.width, small.size.width)
        XCTAssertGreaterThan(large.size.height, small.size.height)
        XCTAssertThrowsError(try TextContentRenderer.equation(#"\begin{matrix}a&b\\c\end{matrix}"#, dark: true))
    }

    @MainActor
    func testEquationScriptsUseOneColumnInEitherOrder() throws {
        let first = try TextContentRenderer.equation("x_i^2", dark: false)
        let second = try TextContentRenderer.equation("x^2_i", dark: true)
        let single = try TextContentRenderer.equation("x^2", dark: false)
        XCTAssertEqual(first.size, second.size)
        XCTAssertEqual(first.size.width, single.size.width)
        XCTAssertGreaterThan(first.size.height, single.size.height)
        let tall = try TextContentRenderer.equation(#"x_{\frac{a}{b}}^{\frac{c}{d}}"#, dark: false)
        XCTAssertGreaterThan(tall.size.height, first.size.height)
    }

    @MainActor
    func testTransferRejectsAChangedOwnerAndPublishesBothRevisionsOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        var source = VeritasDocument(title: "Source", layoutMode: .textDocument, richBodyPlainText: "A\nB")
        source.textBlocks = TextBlockIndex(source.richBodyPlainText).blocks
        let other = VeritasDocument(title: "Target", layoutMode: .textDocument, richBodyPlainText: "C")
        let target = NoteCardSummary(from: other)
        try store.saveDocument(source)
        try store.saveDocument(other)
        try store.saveManifest(.init(summaries: [NoteCardSummary(from: source), target]))
        let snap = try DocsCapture.snapshot(source)
        let session = DocsBlockSession(snap, note: source, revision: 2, offset: nil)
        let move = try XCTUnwrap(DocsBlockTransfer(session, selection: try TextBlockSelection(snap.index, from: 1, to: 1)))
        func staged() throws -> DocsBlockTransfer.Publication {
            try move.stage(source: source, to: target, store: store, mounted: [source.id], revision: 2, dark: false, width: 360)
        }
        let first = try staged()
        XCTAssertThrowsError(try first.commit(store: store, current: source, mounted: [other.id]))
        var changed = other
        changed.richBodyPlainText = "Newer"
        try store.saveDocument(changed)
        XCTAssertThrowsError(try first.commit(store: store, current: source, mounted: []))
        XCTAssertEqual(try store.loadDocument(id: source.id).richBodyPlainText, "A\nB")
        XCTAssertEqual(try store.loadDocument(id: other.id).richBodyPlainText, "Newer")
        try store.saveDocument(other)
        let ready = try staged()
        try ready.commit(store: store, current: source, mounted: [source.id])
        XCTAssertThrowsError(try ready.commit(store: store, current: source, mounted: []))
        let reader = VeritasLibraryStore(rootDirectory: root)
        XCTAssertEqual(try reader.loadDocument(id: other.id).richBodyPlainText, "C\nB")
        XCTAssertEqual(try reader.loadDocument(id: source.id).richBodyPlainText, "A")
    }

    @MainActor
    func testTransferPreparesBothOwnersAndRejectsDuplicateIdentity() throws {
        var source = VeritasDocument(layoutMode: .textDocument)
        let destination = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Start")
        let text = "Keep\nThis\nThat\nTail"
        let index = TextBlockIndex(text)
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.boldSystemFont(ofSize: 15)])
        rich.addAttribute(.link, value: TextBlockAddress(noteID: source.id, blockID: index.blocks[2].id).url,
                          range: NSRange(location: index.starts[1], length: 4))
        source.textBlocks = index.blocks
        source = try TextBlockRTF.saving(rich, into: source)
        let snap = TextBlockSnapshot(noteID: source.id, index: index, rich: rich, caret: 0)
        let session = DocsBlockSession(snap, note: source, revision: 7, offset: nil)
        let move = try XCTUnwrap(DocsBlockTransfer(session, selection: try TextBlockSelection(index, from: 1, to: 2)))
        let pair = try move.prepare(source: source, destination: destination, revision: 7, dark: false, width: 400)
        XCTAssertEqual(pair.source.richBodyPlainText, "Keep\nTail")
        XCTAssertEqual(pair.destination.richBodyPlainText, "Start\nThis\nThat")
        XCTAssertEqual(pair.destination.textBlocks?.last?.id, index.blocks[2].id)
        let links = DocsMerge.links(try DocsCapture.snapshot(pair.destination).rich)
        XCTAssertEqual(links.first?.url, TextBlockAddress(noteID: destination.id, blockID: index.blocks[2].id).url.absoluteString)
        XCTAssertThrowsError(try move.prepare(source: source, destination: pair.destination, revision: 7, dark: false, width: 400))
        XCTAssertThrowsError(try move.prepare(source: source, destination: destination, revision: 8, dark: false, width: 400))
        XCTAssertEqual(source.richBodyPlainText, text)
        XCTAssertEqual(destination.richBodyPlainText, "Start")
    }

    @MainActor
    func testTransferScopesSelectionLinksAndDestinations() throws {
        let note = VeritasDocument(layoutMode: .textDocument)
        let text = "أ\nB\n☐ later"
        let index = TextBlockIndex(text)
        let snap = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: text), caret: 0)
        let session = DocsBlockSession(snap, note: note, revision: 3, offset: nil)
        let move = try XCTUnwrap(DocsBlockTransfer(session, selection: try TextBlockSelection(index, from: 0, to: 1)))
        XCTAssertNil(DocsBlockTransfer(session, selection: try TextBlockSelection(index, from: 1, to: 2)))
        XCTAssertEqual((text as NSString).substring(with: move.span), "أ\nB")
        let peer = VeritasDocument(title: "Same", layoutMode: .textDocument)
        let other = VeritasDocument(title: "Same", layoutMode: .textDocument)
        let cards = [note, peer, other].map { NoteCardSummary(from: $0) }
        XCTAssertEqual(move.destinations(cards, mounted: [peer.id]).map(\.id), [other.id])
        func ref(_ i: Int) -> TextBlockBacklink {
            .init(id: .init(source: .init(noteID: note.id, blockID: index.blocks[i].id),
                            target: .init(noteID: note.id, blockID: index.blocks[0].id)), title: "", excerpt: "")
        }
        XCTAssertNoThrow(try move.verifyReferences([ref(1)], failures: 0))
        XCTAssertThrowsError(try move.verifyReferences([ref(2)], failures: 0))
        XCTAssertThrowsError(try move.verifyReferences([], failures: 1))
    }

    @MainActor
    func testNativeMergeNeverExpandsPartialOrHiddenText() throws {
        let note = VeritasDocument(layoutMode: .textDocument)
        let text = "ab\ncd\nef"
        let index = TextBlockIndex(text)
        let source = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: text), caret: 0)
        let session = DocsBlockSession(source, note: note, revision: 0, offset: nil)
        let flow = DocsPageFlow(index, route: DocsPageRoute())
        XCTAssertNotNil(DocsMerge(session, native: NSRange(location: 0, length: 5), flow: flow))
        XCTAssertNotNil(DocsMerge(session, native: NSRange(location: 0, length: 6), flow: flow))
        XCTAssertNil(DocsMerge(session, native: NSRange(location: 1, length: 4), flow: flow))
        XCTAssertNil(DocsMerge(session, native: NSRange(location: 0, length: 4), flow: flow))
        XCTAssertNil(DocsMerge(session, native: NSRange(location: NSNotFound, length: 1), flow: flow))
        let nested = TextBlockIndex(text, saved: [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock(depth: 1)])
        let hidden = TextBlockSnapshot(noteID: note.id, index: nested, rich: source.rich, caret: 0)
        let nestedSession = DocsBlockSession(hidden, note: note, revision: 0, offset: nil)
        XCTAssertNil(DocsMerge(nestedSession, native: NSRange(location: 3, length: 5),
                               flow: DocsPageFlow(nested, route: DocsPageRoute())))
    }

    @MainActor
    func testMergeVerifiesSavedBodyAndRejectsExternalInboundLinks() throws {
        var note = VeritasDocument(layoutMode: .textDocument)
        let rich = NSMutableAttributedString(string: "One\nTwo", attributes: [.font: UIFont.systemFont(ofSize: 15)])
        let url = try XCTUnwrap(URL(string: "https://example.org/"))
        rich.addAttribute(.link, value: url, range: NSRange(location: 4, length: 3))
        let index = TextBlockIndex(rich.string)
        note.textBlocks = index.blocks
        let source = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 0)
        let session = DocsBlockSession(source, note: note, revision: 1, offset: nil)
        let merge = try XCTUnwrap(DocsMerge(session, selection: try TextBlockSelection(index, from: 0, to: 1)))
        let other = TextBlockAddress(noteID: UUID(), blockID: UUID())
        func incoming(_ id: UUID) -> TextBlockBacklink {
            .init(id: .init(source: other, target: .init(noteID: note.id, blockID: id)), title: "Other", excerpt: "")
        }
        XCTAssertThrowsError(try merge.checkReferences([], failures: 1))
        XCTAssertThrowsError(try merge.checkReferences([incoming(index.blocks[1].id)], failures: 0))
        XCTAssertNoThrow(try merge.checkReferences([incoming(merge.survivor)], failures: 0))
        let saved = try merge.prepared(in: note, revision: 1, dark: false, width: 360)
        XCTAssertEqual(saved.body.rich.string, "One\u{2028}Two")
        XCTAssertEqual(saved.body.index.blocks, [index.blocks[0]])
        XCTAssertEqual(saved.note.richBodyPlainText, saved.body.rich.string)
        XCTAssertNil(note.richBodyRTFData)
    }

    @MainActor
    func testMergeKeepsRunsHierarchyAndFollowingAnchors() throws {
        var note = VeritasDocument(layoutMode: .textDocument)
        let rich = NSMutableAttributedString(string: "top\nA\r\nB\n\nend", attributes: [.font: UIFont.systemFont(ofSize: 16)])
        let index = TextBlockIndex(rich.string)
        note.textBlocks = index.blocks
        let ref = TextBlockAddress(noteID: note.id, blockID: index.blocks[2].id)
        let link = try XCTUnwrap(URL(string: "https://example.org/"))
        rich.addAttribute(.link, value: ref.url, range: NSRange(location: 0, length: 3))
        rich.addAttributes([.font: UIFont.boldSystemFont(ofSize: 19), .link: link],
                           range: NSRange(location: index.starts[2], length: 1))
        note.images = [.init(assetFilename: "image.jpg", rect: RectD(x: 0, y: 0, width: 10, height: 10),
                             placement: .anchored, anchorCharIndex: index.starts[4])]
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: nil)
        let merge = try XCTUnwrap(DocsMerge(session, selection: try TextBlockSelection(index, from: 3, to: 1)))
        XCTAssertNil(DocsMerge(session, selection: try TextBlockSelection(index, from: 3, to: 4)))
        XCTAssertThrowsError(try merge.render(in: note, revision: 2))
        let result = try merge.render(in: note, revision: 1)
        XCTAssertEqual(result.rich.string, "top\nA\u{2028}B\u{2028}\nend")
        XCTAssertEqual(result.note.textBlocks, [index.blocks[0], index.blocks[1], index.blocks[4]])
        XCTAssertEqual(result.note.images[0].anchorCharIndex, index.starts[4] - 1)
        XCTAssertEqual(result.rich.attribute(.link, at: 0, effectiveRange: nil) as? URL,
                       TextBlockAddress(noteID: note.id, blockID: merge.survivor).url)
        XCTAssertEqual(result.rich.attribute(.link, at: 6, effectiveRange: nil) as? URL, link)
        XCTAssertNil(result.rich.attribute(.link, at: 5, effectiveRange: nil))
        let font = try XCTUnwrap(result.rich.attribute(.font, at: 6, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertEqual(font.pointSize, 16)
        XCTAssertEqual(note.images[0].anchorCharIndex, index.starts[4])
    }

    @MainActor
    func testMergeClassifiesOnlyIndependentRichSiblings() throws {
        func allowed(_ text: String, _ saved: [TextBlock]? = nil, first: Int = 0, last: Int = 1) throws -> Bool {
            let note = VeritasDocument(layoutMode: .textDocument)
            let index = TextBlockIndex(text, saved: saved)
            let source = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: text), caret: 0)
            let session = DocsBlockSession(source, note: note, revision: 4, offset: nil)
            return DocsMerge(session, selection: try TextBlockSelection(index, from: first, to: last)) != nil
        }
        XCTAssertTrue(try allowed("👩‍💻\r\nمرحبا"))
        XCTAssertTrue(try allowed("a\n"))
        XCTAssertFalse(try allowed("a\nb", last: 0))
        let nested = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock(depth: 1), TextBlock()]
        XCTAssertFalse(try allowed("p\na\nb\nc", nested, last: 3))
        XCTAssertTrue(try allowed("p\na\nb\nc", nested, first: 1, last: 2))
        for row in ["☐ one", "  ✓ two", "○ open", "• list", "\t10. list", "- [X] done", "\u{c}", "\u{fffc}"] {
            XCTAssertFalse(try allowed("a\n" + row), row)
        }
    }

    @MainActor
    func testTitleEmojiSessionRechecksFieldSelectionAndOwnerAndPreservesSuffix() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 480, height: 480))
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let frame = CGRect(x: 10, y: 60, width: 430, height: 80)
        let marker = UIView(frame: frame)
        let field = UITextField(frame: frame)
        controller.view.addSubview(marker)
        controller.view.addSubview(field)
        let title = "😀 :smile rest"
        field.text = title
        XCTAssertTrue(field.becomeFirstResponder())
        let session = DocsTitleEmojiSession()
        let id = UUID()
        let route = DocsPageRoute()
        func menu() throws -> DocsEmojiMenu {
            let caret = try XCTUnwrap(field.position(from: field.beginningOfDocument, offset: 9))
            field.selectedTextRange = field.textRange(from: caret, to: caret)
            session.changed(field, in: marker, owner: id, revision: 1, route: route)
            return try XCTUnwrap(session.menu)
        }
        let first = try menu()
        XCTAssertFalse(session.choose(first.id, glyph: "😄", title: title, owner: UUID(), revision: 1, route: route))
        let second = try menu()
        field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        XCTAssertFalse(session.choose(second.id, glyph: "😄", title: title, owner: id, revision: 1, route: route))
        XCTAssertEqual(field.text, title)
        let third = try menu()
        XCTAssertTrue(session.choose(third.id, glyph: "😄", title: title, owner: id, revision: 1, route: route))
        XCTAssertEqual(field.text, "😀 😄 rest")
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertNil(session.menu)
    }

    @MainActor
    func testBodyEmojiExplicitChoiceAndHardwareUndoInBothPanes() async throws {
        for secondary in [false, true] {
            var note = VeritasDocument(title: "Emoji", layoutMode: .textDocument, richBodyPlainText: "😀 ")
            note.textBlocks = [TextBlock()]
            try await mounted(note, secondary: secondary) { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                body.selectedRange = NSRange(location: 3, length: 0)
                for char in ":smile" { body.insertText(String(char)) }
                XCTAssertEqual(body.mentionKeys?()?.canConfirm, false)
                try key(UIKeyCommand.inputDownArrow, in: body)
                XCTAssertEqual(body.mentionKeys?()?.canConfirm, true)
                let start = run.events.count
                try key("\r", in: body)
                try await run.waitFor(["saved"], since: start)
                XCTAssertEqual(try decoded(run.reopen()), "😀 😄")
                XCTAssertEqual(body.selectedRange, NSRange(location: 5, length: 0))
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(body.textStorage.string, "😀 :smile")
                body.insertText(":")
                try key(UIKeyCommand.inputEscape, in: body)
                XCTAssertNil(body.mentionKeys?())
                XCTAssertEqual(body.textStorage.string, "😀 :smile:")
            }
        }
    }

    @MainActor
    func testEmojiCodesRespectBoundariesAndPreferExactAliases() throws {
        func token(_ text: String) -> DocsEmoji.Token? {
            DocsEmoji.token(text as NSString, selection: NSRange(location: text.utf16.count, length: 0), marked: false)
        }
        XCTAssertEqual(token("😀 :Smi")?.range, NSRange(location: 3, length: 4))
        XCTAssertEqual(token("😀 :Smi")?.key, "smi")
        XCTAssertEqual(token("(:heart:")?.raw, ":heart:")
        XCTAssertEqual(token(":+1")?.key, "+1")
        XCTAssertEqual(DocsEmoji.choices("smile").first?.glyph, "😄")
        XCTAssertEqual(DocsEmoji.choices("+1").first?.glyph, "👍")
        let joined = try XCTUnwrap(DocsEmoji.choices("woman_technologist").first)
        XCTAssertEqual(joined.glyph.count, 1)
        XCTAssertGreaterThan(joined.glyph.utf16.count, 1)
        for text in ["", ":", "12:45", "https://a:b", "a:happy", "👩‍👧:smile", ":" + String(repeating: "x", count: 65)] {
            XCTAssertNil(token(text))
        }
        XCTAssertNil(DocsEmoji.token(":test", selection: NSRange(location: 3, length: 0), marked: false))
        XCTAssertNil(DocsEmoji.token(":test", selection: NSRange(location: 5, length: 0), marked: true))
        XCTAssertNil(DocsEmoji.token(":test", selection: NSRange(location: 2, length: 3), marked: false))
    }

    @MainActor
    func testMountedRecordCapturesFirstInputWithoutPublishingALibraryNote() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let idle = UIApplication.shared.isIdleTimerDisabled
        let window = UIWindow(windowScene: scene)
        let row = CollectionRecord(pageText: "Body")
        let session = try DocsRecordSession(row)
        let host = UIHostingController(rootView: DocsRecordWritingArea(session: session,
            properties: { AnyView(Text("Properties")) }, cover: {}, finish: {}, focusBody: {}))
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
            UIApplication.shared.isIdleTimerDisabled = idle
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        repeat {
            window.layoutIfNeeded()
            if session.flush != nil, let view = descendants(WordUndoTextView.self, in: host.view).first,
               view.window === window, view.text == "Body", view.becomeFirstResponder() {
                view.selectedRange = NSRange(location: 4, length: 0)
                view.insertText("!")
                XCTAssertEqual(session.flush?(), true)
                XCTAssertEqual(session.document.richBodyPlainText, "Body!")
                XCTAssertNotNil(session.document.richBodyRTFData)
                XCTAssertNil(row.docsBody)
                session.store.flushPendingSaves()
                let files = try FileManager.default.contentsOfDirectory(atPath: session.store.notesDirectory.path)
                XCTAssertTrue(files.isEmpty)
                return
            }
            await Task.yield()
        } while clock.now < deadline
        XCTFail("The shared record editor did not accept focus on its first mount")
    }
    private let prefix = "Heading\nRepeat \u{1F30A}\n"
    private let suffix = "\nRepeat \u{1F30A}\nEnd"

    @MainActor
    private func seed(secondBlankLine: Bool = false) throws -> VeritasDocument {
        let text = prefix + (secondBlankLine ? "\n" : "") + suffix
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 16)])
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 24), range: NSRange(location: 0, length: 7))
        var note = VeritasDocument(layoutMode: .textDocument)
        note.textBlocks = TextBlockIndex(text).blocks
        return try TextBlockRTF.saving(rich, into: note)
    }

    @MainActor
    private func descendants<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        if let match = view as? T { return [match] }
        return view.subviews.flatMap { descendants(type, in: $0) }
    }

    // DI-02, DI-09. The body reports .menu during updateUIView. The search
    // field requests focus separately in didMoveToWindow, possibly on a later turn.
    @MainActor
    private func focusedInsertSearch(in body: WordUndoTextView, line: UInt = #line) async throws -> UITextField {
        let window = try XCTUnwrap(body.window, line: line)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        repeat {
            window.layoutIfNeeded()
            if let field = descendants(UITextField.self, in: window).first(where: {
                $0.accessibilityLabel == "Search insert commands" && $0.isFirstResponder
            }) {
                XCTAssertTrue(field.window === window, line: line)
                XCTAssertFalse(body.isFirstResponder, line: line)
                return field
            }
            await Task.yield()
        } while clock.now < deadline
        let fields = descendants(UITextField.self, in: window).filter { $0.accessibilityLabel == "Search insert commands" }
        return try XCTUnwrap(fields.first { $0.isFirstResponder },
                             "Insert search never focused. Mounted fields \(fields.count), body focused \(body.isFirstResponder)",
                             line: line)
    }

    @MainActor
    private func sheet(in body: WordUndoTextView, run: InsertionRun) async throws -> UIView {
        if run.picker?.request.inlineTitle == true {
            let host = try XCTUnwrap(body.window?.rootViewController?.view)
            host.layoutIfNeeded()
            return try XCTUnwrap(descendants(UITextField.self, in: host).first {
                $0.accessibilityIdentifier == "DocsInlineTitle" || $0.placeholder == "Page Title" || $0.placeholder == "Toggle Title"
            })
        }
        // A full-screen presentation can detach the presenting editor from its window.
        let window = try XCTUnwrap(run.presentationWindow)
        let controller = try XCTUnwrap(window.rootViewController?.presentedViewController)
        if let transition = controller.transitionCoordinator {
            let start = run.events.count
            let registered = transition.animate(alongsideTransition: nil) { _ in run.mark("transition") }
            if registered { try await run.waitFor(["transition"], since: start) }
        }
        controller.view.layoutIfNeeded()
        return controller.view
    }

    @MainActor
    private func enterTitle(_ title: String, in sheet: UIView) throws -> String {
        let field = try XCTUnwrap(descendants(UITextField.self, in: sheet).first)
        XCTAssertTrue(field.becomeFirstResponder())
        for character in title { field.insertText(String(character)) }
        XCTAssertEqual(field.text, title)
        return try XCTUnwrap(field.text)
    }

    @MainActor
    private func mounted(_ initial: VeritasDocument, secondary: Bool = false, classic: Bool = false,
                         railSession: DocsRailSession? = nil, traceInsertion: Bool = false,
                         exercise: (InsertionRun, WordUndoTextView) async throws -> Void) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: { $0.isKeyWindow })
        let window = UIWindow(windowScene: scene)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let other = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Other sentinel")
        try store.saveDocument(initial)
        try store.saveDocument(other)
        let run = InsertionRun(initial, store: store, secondary: secondary)
        run.presentationWindow = window
        let control = InsertionRun(other, store: store, secondary: !secondary)
        if traceInsertion {
            run.publishBoard = { [weak run] board in
                run?.mark("boardPublished", "id=\(board.id)")
            }
        }
        if let railSession {
            run.railBridge = DocsSplitBridge(session: railSession, role: secondary ? .secondary : .primary,
                                            primary: secondary ? other.id : initial.id,
                                            secondary: secondary ? initial.id : other.id,
                                            currentNotes: [],
                                            tabData: Binding(get: { [weak run] in run?.tabData },
                                                             set: { [weak run] in run?.tabData = $0 })) { _ in
                XCTFail("Browsing must not switch notes")
            }
        }
        let defaults = UserDefaults.standard
        let keys = ["veritas.textDocViewMode", "veritas.docs.classicToolbars", "veritas.textDocZoom"]
        let saved = keys.map { defaults.object(forKey: $0) }
        let idle = UIApplication.shared.isIdleTimerDisabled
        TextDocViewMode.pageless.persist()
        defaults.set(classic, forKey: keys[1])
        defaults.set(1.0, forKey: keys[2])
        let host = UIHostingController(rootView: HStack(spacing: 1) {
            InsertionPane(run: secondary ? control : run)
            InsertionPane(run: secondary ? run : control)
        })
        defer {
            // End the active test input session while its host is still mounted.
            window.endEditing(true)
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
            run.picker = nil
            store.flushPendingSaves()
            if let probe = run.probe {
                run.mark("summary", "firstSignal=\(probe.firstSignal ?? "-") firstMismatch=\(probe.firstMismatch ?? "-")")
            }
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
            UIApplication.shared.isIdleTimerDisabled = idle
            let trace = XCTAttachment(string: (run.log + control.log).joined(separator: "\n"))
            trace.name = "Docs insertion lifecycle"
            trace.lifetime = .keepAlways
            add(trace)
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await run.waitFor(["mounted"], since: 0)
        try await control.waitFor(["mounted"], since: 0)
        host.view.layoutIfNeeded()
        let views = descendants(WordUndoTextView.self, in: host.view)
        XCTAssertEqual(views.count, 2)
        let body = try XCTUnwrap(views.first { $0.text == initial.richBodyPlainText })
        let sentinel = try XCTUnwrap(views.first { $0 !== body })
        if traceInsertion {
            let probe = DocsInsertionProbe()
            run.probe = probe
            run.mark("environment", probe.environment(body))
        }
        XCTAssertTrue(body.becomeFirstResponder())
        do {
            try await exercise(run, body)
        } catch {
            if let probe = run.probe {
                let stage = run.events.last ?? "mount"
                probe.signal("aborted.after.\(stage)")
                run.mark("aborted", "after=\(stage)")
            }
            throw error
        }
        XCTAssertEqual(sentinel.text, other.richBodyPlainText)
        XCTAssertEqual(control.note, other)
        XCTAssertEqual(try control.reopen().richBodyPlainText, other.richBodyPlainText)
        if traceInsertion {
            window.endEditing(true)
            let saved = try run.reopen()
            window.rootViewController = nil
            store.flushPendingSaves()
            let reader = VeritasLibraryStore(rootDirectory: root)
            let reopened = try reader.loadDocument(id: saved.id)
            let fresh = InsertionRun(reopened, store: reader, secondary: secondary)
            let replacement = UIHostingController(rootView: InsertionPane(run: fresh))
            window.rootViewController = replacement
            try await fresh.waitFor(["mounted"], since: 0)
            replacement.view.layoutIfNeeded()
            let bodies = descendants(WordUndoTextView.self, in: replacement.view)
            let newBody = try XCTUnwrap(bodies.first)
            run.check(bodies.count == 1 && newBody !== body, "reopen.mount")
            run.check(DocsInsertionProbe.agrees(reopened, with: saved), "reopen.snapshot")
            run.check(newBody.textStorage.string == saved.richBodyPlainText, "reopen.body")
            run.check(fresh.liveIndex?.blocks == saved.textBlocks, "reopen.index")
            run.mark("remounted", "length=\(newBody.textStorage.length) anchors=\(DocsInsertionProbe.anchors(reopened))")
            reader.flushPendingSaves()
        }
    }

    @MainActor
    func testQ1SidebarPreservesMountedBodyAndSelectionInEitherRole() async throws {
        for secondary in [false, true] {
            let session = DocsRailSession()
            let initial = try seed()
            try await mounted(initial, secondary: secondary, railSession: session) { run, body in
                let editor = try XCTUnwrap(session.editors[secondary ? .secondary : .primary])
                let sidebar = try XCTUnwrap(editor.sidebar)
                let window = try XCTUnwrap(body.window)
                let selected = NSRange(location: 1, length: 3)
                body.selectedRange = selected
                let saves = run.events.filter { $0 == "queued" }.count
                let modes: [DocsRailMode?] = [.folders, .documents, .split, .documents, nil]
                for mode in modes {
                    sidebar.wrappedValue = mode
                    await Task.yield()
                    window.layoutIfNeeded()
                    XCTAssertEqual(sidebar.wrappedValue, mode)
                    XCTAssertTrue(body.window === window)
                    XCTAssertEqual(body.selectedRange, selected)
                    XCTAssertEqual(run.note, initial)
                    XCTAssertEqual(run.events.filter { $0 == "queued" }.count, saves)
                }
            }
        }
    }

    @MainActor
    func testQ2SidebarRegistersOneRootPerSceneAndLeavesClassicAlone() async throws {
        for secondary in [false, true] {
            let session = DocsRailSession()
            let initial = try seed()
            try await mounted(initial, secondary: secondary, railSession: session) { run, _ in
                let data = try XCTUnwrap(run.tabData)
                let history = try JSONDecoder().decode(DocsTabHistory.self, from: data)
                XCTAssertEqual(history.open, [initial.id])
                XCTAssertTrue(history.closed.isEmpty)
                let role: SplitPaneRole = secondary ? .secondary : .primary
                let sidebar = try XCTUnwrap(session.editors[role]?.sidebar)
                sidebar.wrappedValue = .folders
                await Task.yield()
                sidebar.wrappedValue = nil
                XCTAssertEqual(run.tabData, data)
                XCTAssertEqual(run.note, initial)
            }
        }
        try await mounted(seed(), classic: true, railSession: DocsRailSession()) { run, _ in
            XCTAssertNil(run.tabData)
        }
    }

    @MainActor
    func testQ3MountedInspectorRestoresOnlyTheOwningRootInEitherPane() async throws {
        let session = DocsRailSession()
        for secondary in [false, true] {
            let initial = try seed()
            var saved = DocsNavigationState()
            saved.tab = .find
            saved.find = .init(query: secondary ? "Heading" : "End", replacement: "Changed", match: 0)
            saved.memory.showReplace = true
            saved.memory.findBodyLimit = 650
            session.cache[initial.id] = saved
            try await mounted(initial, secondary: secondary, railSession: session) { run, _ in
                let role: SplitPaneRole = secondary ? .secondary : .primary
                let editor = try XCTUnwrap(session.editors[role])
                XCTAssertEqual(editor.id, initial.id)
                // Require a fresh checkpoint from the mounted editor, not the seed.
                session.cache[initial.id] = nil
                editor.checkpoint()
                let restored = try XCTUnwrap(session.cache[initial.id])
                XCTAssertEqual(restored.tab, .find)
                XCTAssertEqual(restored.find.query, saved.find.query)
                XCTAssertEqual(restored.find.replacement, "Changed")
                XCTAssertEqual(restored.memory.findBodyLimit, 650)
                XCTAssertTrue(restored.memory.showReplace)
                session.retire(role)
                XCTAssertTrue(editor.lease.retired)
                XCTAssertNil(session.editors[role])
                session.cache[initial.id] = nil
                editor.checkpoint()
                XCTAssertNil(session.cache[initial.id], "A retired editor must not restore stale navigation")
                XCTAssertEqual(run.note, initial)
            }
        }
    }

    @MainActor
    func testQ4QuickOpenShortcutsCoexistWithHistoryInEitherPane() async throws {
        for secondary in [false, true] {
            try await mounted(seed(), secondary: secondary, railSession: DocsRailSession()) { _, body in
                let gestures = body.gestureRecognizers ?? []
                XCTAssertEqual(gestures.compactMap { $0 as? DocsQuickTap }.filter(\.isEnabled).count, 1)
                let taps = gestures.compactMap { $0 as? UITapGestureRecognizer }
                for count in [2, 3] {
                    XCTAssertTrue(taps.contains { $0.numberOfTouchesRequired == count })
                }
                XCTAssertTrue(body.keyCommands?.contains { $0.input == "o" && $0.modifierFlags == .command } == true)
                body.isSlashMenuOpen = true
                XCTAssertFalse(body.keyCommands?.contains { $0.input == "o" && $0.modifierFlags == .command } == true)
                body.isSlashMenuOpen = false
            }
        }
        try await mounted(seed(), classic: true, railSession: DocsRailSession()) { _, body in
            XCTAssertNil(body.onQuickOpen)
            XCTAssertFalse(body.gestureRecognizers?.contains { $0 is DocsQuickTap && $0.isEnabled } == true)
        }
    }

    @MainActor
    func testQ4SingleTagSwapReopenUndoAndRedoKeepSiblingAndPeer() async throws {
        let session = DocsRailSession()
        let text = "#one #one\nAnother #one"
        let index = TextBlockIndex(text)
        var note = VeritasDocument(layoutMode: .textDocument)
        note.textBlocks = index.blocks
        note = try TextBlockRTF.saving(NSAttributedString(string: text), into: note)
        try await mounted(note, secondary: true, railSession: session) { run, body in
            let editor = try XCTUnwrap(session.editors[.secondary])
            let token = try XCTUnwrap(DocsInlineTags.scan(text, index: index).first { $0.ordinal == 1 })
            let location = editor.location()
            let edit = DocsTagEdit(owner: note.id, revision: location.revision, edit: location.edit,
                                   token: token, tapped: true)
            let replace = try XCTUnwrap(body.replaceTag)
            let start = run.events.count
            XCTAssertFalse(replace(edit, "two words"))
            XCTAssertTrue(replace(edit, "two"))
            XCTAssertFalse(replace(edit, "stale"))
            try await run.waitFor(["saved"], since: start)
            let expected = "#one #two\nAnother #one"
            XCTAssertEqual(try decoded(run.reopen()), expected)
            XCTAssertEqual(editor.quickIndex?("Desk").names, Set(["one", "two"]))
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: undo)
            XCTAssertEqual(try decoded(run.reopen()), text)
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            try await run.waitFor(["saved"], since: redo)
            XCTAssertEqual(try decoded(run.reopen()), expected)
            XCTAssertEqual(try run.reopen().textBlocks, index.blocks)
        }
    }

    @MainActor
    func testQ1ClassicKeepsOriginalNavigation() async throws {
        let session = DocsRailSession()
        try await mounted(seed(), classic: true, railSession: session) { _, _ in
            let editor = try XCTUnwrap(session.editors[.primary])
            XCTAssertNil(editor.sidebar)
        }
    }

    @MainActor
    private func key(_ input: String, in body: UITextView, modifiers: UIKeyModifierFlags = []) throws {
        // A real hardware history command is delivered to a focused body.
        // Several persistence checks deliberately blur it just before Undo.
        if input == "z", modifiers.contains(.command), !body.isFirstResponder {
            let selection = body.selectedRange
            XCTAssertTrue(body.becomeFirstResponder())
            body.selectedRange = selection
        }
        let key = try XCTUnwrap(body.keyCommands?.first { $0.input == input && $0.modifierFlags == modifiers })
        XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: body, from: key, for: nil))
    }

    @MainActor
    private func select(_ command: String, run: InsertionRun, body: WordUndoTextView,
                        replacement: NSRange? = nil, singleInput: Bool = false, choice: String? = nil) async throws {
        run.startAttempt()
        let start = run.events.count
        let offset = run.note.richBodyPlainText.isEmpty ? 0 : prefix.utf16.count
        body.selectedRange = replacement ?? NSRange(location: offset, length: 0)
        if singleInput {
            body.insertText(command)
        } else {
            for (position, character) in command.enumerated() {
                body.insertText(String(character))
                if position == 0, let probe = run.probe {
                    run.mark("firstKey", "selection=\(body.selectedRange) \(probe.geometry(body))")
                }
            }
        }
        try await run.waitFor(["menu"], since: start)
        XCTAssertTrue(body.isSlashMenuOpen)
        XCTAssertEqual(body.selectedRange.location, (replacement?.location ?? offset) + command.utf16.count)
        if let probe = run.probe {
            let range = NSRange(location: replacement?.location ?? offset, length: command.utf16.count)
            run.check(probe.lastContext?.query == range, "menu.range")
            run.mark("query", "range=\(range) \(probe.geometry(body))")
        }
        if let choice {
            // Choose the named result even when an unrelated substring ranks first.
            // Capture the live ranking independently in validated(_:choice:results:).
            let choices = TextDocSlashOption.filtered(query: command, scan: false, excerpt: false, manage: false)
            let steps = try XCTUnwrap(choices.firstIndex { $0.id == choice })
            for _ in 0..<steps { try key(UIKeyCommand.inputDownArrow, in: body) }
        }
        try key("\r", in: body)
    }

    @MainActor
    private func open(_ command: String, run: InsertionRun, body: WordUndoTextView,
                      replacement: NSRange? = nil, singleInput: Bool = false, choice: String? = nil) async throws -> DocsInsertPicker {
        let start = run.events.count
        try await select(command, run: run, body: body, replacement: replacement, singleInput: singleInput, choice: choice)
        try await run.waitFor(["picker"], since: start)
        _ = try await sheet(in: body, run: run)
        let picker = try XCTUnwrap(run.picker)
        XCTAssertEqual(picker.request.insertion.slash?.query, String(command.dropFirst()))
        XCTAssertEqual(run.note.richBodyPlainText, body.textStorage.string)
        XCTAssertTrue(body.textStorage.string.contains(command))
        XCTAssertFalse(run.events.dropFirst(start).contains("published"))
        return picker
    }

    @MainActor
    private func decoded(_ note: VeritasDocument) throws -> String {
        let data = try XCTUnwrap(note.richBodyRTFData)
        return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                      documentAttributes: nil).string
    }

    @MainActor
    private func verify(_ run: InsertionRun, _ body: WordUndoTextView, since start: Int,
                        expected: String, sheet: Bool = true) async throws -> VeritasDocument {
        let candidate = try XCTUnwrap(run.candidateNote)
        XCTAssertEqual(candidate.richBodyPlainText, expected, "Candidate body")
        XCTAssertEqual(try decoded(candidate), expected, "Candidate RTF")
        let blocks = try XCTUnwrap(candidate.textBlocks)
        let index = TextBlockIndex(expected, saved: blocks)
        XCTAssertEqual(index.blocks, blocks, "Candidate block count or hierarchy")
        if sheet { try await run.waitFor(["dismiss"], since: start) }
        try await run.waitFor(["reload"], since: start)
        if let target = run.target {
            try await run.waitFor(["jump", "missingTarget"], since: start)
            let offset = try XCTUnwrap(index.location(of: target))
            let row = index.index(at: offset)
            if blocks[row].content == .pageBreak {
                XCTAssertTrue(run.events.dropFirst(start).contains("jump"), "Resolve the saved break by ID")
                let next = try XCTUnwrap(index.starts.dropFirst(row + 1).first)
                XCTAssertEqual(body.selectedRange, NSRange(location: next, length: 0), "Continue below the break")
                XCTAssertNil(blocks[row + 1].content)
                XCTAssertEqual(blocks[row + 1].depth, blocks[row].depth)
            } else if run.inlineTitle && blocks[row].kind != .paragraph && row + 1 < index.end(of: row) {
                XCTAssertEqual(body.selectedRange.location, index.starts[row + 1], "Title accepted, first child focused")
            } else {
                XCTAssertEqual(body.selectedRange.location, offset, "Jump into the published revision")
            }
        }
        let events = run.events.dropFirst(start)
        if let probe = run.probe {
            run.check(probe.installedRevision != nil && probe.installedRevision == probe.expectedRevision, "live.revision")
            run.check(body.window != nil && body === probe.mounted, "live.view")
            run.check(body.textStorage.string == expected, "live.token")
            run.check(events.filter { $0 == "persisted" }.count == 1, "live.persistCount")
            run.mark("live", "rev=\(String(describing: probe.installedRevision)) \(probe.geometry(body))")
        }
        for once in ["candidate", "published"] { XCTAssertEqual(events.filter { $0 == once }.count, 1) }
        XCTAssertFalse(events.contains("missingTarget"))
        XCTAssertFalse(events.contains("skippedReload"))
        XCTAssertFalse(events.contains("serializationFailed"))
        XCTAssertEqual(run.liveIndex?.blocks, blocks, "Installed TextKit index")
        XCTAssertEqual(body.textStorage.string, expected, "Visible body")
        XCTAssertEqual(run.note.richBodyPlainText, expected, "Binding after dismissal")
        XCTAssertEqual(run.note.textBlocks, blocks)
        let disk = try run.reopen()
        XCTAssertEqual(try decoded(disk), expected, "Reopened RTF")
        XCTAssertEqual(disk.textBlocks, blocks)
        return disk
    }

    @MainActor
    func testPagelessGapAndAccessibleInsertBelowKeepSeparateUndo() async throws {
        let initial = try seed()
        try await mounted(initial, secondary: true) { run, body in
            let index = TextBlockIndex(initial.richBodyPlainText, saved: initial.textBlocks)
            body.selectedRange = NSRange(location: 2, length: 0)
            body.layoutManager.ensureLayout(for: body.textContainer)
            let recognizer = try XCTUnwrap(body.gestureRecognizers?.compactMap { $0 as? DocsGapTap }.first)
            XCTAssertEqual(recognizer.numberOfTapsRequired, 2)
            let resolve = try XCTUnwrap(recognizer.resolve)
            let header = body.caretRect(for: body.beginningOfDocument)
            let next = try XCTUnwrap(body.position(from: body.beginningOfDocument, offset: index.starts[1]))
            let second = body.caretRect(for: next)
            XCTAssertTrue(body.layoutManager is DocsFlowManager)
            let manager = body.layoutManager
            let upper = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
            let ink = manager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
            let lower = manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: index.starts[1]),
                                                 effectiveRange: nil)
            let detail = "upper=\(upper) ink=\(ink) lower=\(lower) carets=\(header),\(second)"
            // UIKit may include paragraph leading in the used rectangle.
            // Compare the real distance between fragments to the installed font.
            let font = try XCTUnwrap(body.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            XCTAssertGreaterThanOrEqual(lower.minY - upper.minY, floor(font.lineHeight) + DocsTextBoundaries.spacing, detail)
            XCTAssertGreaterThan(header.height, 0, detail)
            XCTAssertGreaterThan(second.minY, header.maxY, "Pageless paragraphs need real layout space. " + detail)
            XCTAssertNil(resolve(CGPoint(x: 12, y: header.midY)))
            XCTAssertNil(resolve(CGPoint(x: 12, y: second.midY)))
            let points = stride(from: header.maxY, to: second.minY, by: 1).map { CGPoint(x: 12, y: $0) }
            let point = try XCTUnwrap(points.first(where: { resolve($0) != nil }), detail)
            XCTAssertEqual(try XCTUnwrap(resolve(point)).gap.right, index.blocks[1].id)
            body.selectedRange = NSRange(location: 2, length: 3)
            XCTAssertNil(resolve(point))
            body.selectedRange = NSRange(location: 2, length: 0)
            let actions = body.accessibilityCustomActions?.map { $0.name } ?? []
            XCTAssertTrue(actions.contains(DocsBodyAction.below.rawValue))
            XCTAssertTrue(actions.contains(DocsBodyAction.choose.rawValue))
            let start = run.events.count
            XCTAssertTrue(body.onBodyAction?(.below) == true)
            try await run.waitFor(["jump", "missingTarget"], since: start)
            let blank = "Heading\n\n" + String(initial.richBodyPlainText.dropFirst("Heading\n".count))
            XCTAssertEqual(body.textStorage.string, blank)
            XCTAssertEqual(body.selectedRange, NSRange(location: index.starts[1], length: 0))
            XCTAssertTrue(body.isFirstResponder)
            var blocks = try XCTUnwrap(try run.reopen().textBlocks)
            XCTAssertEqual(blocks.count, index.blocks.count + 1)
            blocks.remove(at: 1)
            XCTAssertEqual(blocks, index.blocks)
            let typed = run.events.count
            body.insertText("New")
            XCTAssertTrue(body.resignFirstResponder())
            try await run.waitFor(["saved"], since: typed)
            XCTAssertTrue(try decoded(run.reopen()).hasPrefix("Heading\nNew\n"))
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: undo)
            XCTAssertEqual(try decoded(run.reopen()), blank)
            let remove = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: remove)
            XCTAssertEqual(try run.reopen().textBlocks, initial.textBlocks)
            XCTAssertEqual(body.textStorage.string, initial.richBodyPlainText)
        }
    }

    @MainActor
    func testPhase1DismissedSlashStaysLiteralUntilNewToken() async throws {
        for secondary in [false, true] {
            try await mounted(try seed(), secondary: secondary) { run, body in
                body.selectedRange = NSRange(location: prefix.utf16.count, length: 0)
                let start = run.events.count
                body.insertText("/table")
                try await run.waitFor(["menu"], since: start)
                try key(UIKeyCommand.inputEscape, in: body)
                let typed = run.events.count
                body.insertText("K")
                try await run.waitFor(["saved"], since: typed)
                XCTAssertFalse(body.isSlashMenuOpen)
                XCTAssertEqual(body.textStorage.string, prefix + "/tableK" + suffix)
                let fresh = run.events.count
                body.selectedRange = NSRange(location: prefix.utf16.count, length: 7)
                body.insertText("/file")
                try await run.waitFor(["menu"], since: fresh)
                XCTAssertTrue(body.isSlashMenuOpen)
            }
        }
    }

    @MainActor
    func testNewCellChooserEscapeFocusesTheReservedBlank() async throws {
        let initial = try seed()
        try await mounted(initial) { run, body in
            body.selectedRange = NSRange(location: 1, length: 0)
            let start = run.events.count
            XCTAssertTrue(body.onBodyAction?(.choose) == true)
            try await run.waitFor(["menu"], since: start)
            let field = try await focusedInsertSearch(in: body)
            let escape = try XCTUnwrap(field.keyCommands?.first { $0.input == UIKeyCommand.inputEscape })
            let reserved = try XCTUnwrap(run.note.textBlocks)
            XCTAssertEqual(reserved.count, (initial.textBlocks?.count ?? 0) + 1)
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(escape.action), to: field, from: escape, for: nil))
            XCTAssertTrue(body.isFirstResponder)
            XCTAssertEqual(body.selectedRange, NSRange(location: "Heading\n".utf16.count, length: 0))
            // A second delivery from the detached chooser must not close a new owner.
            XCTAssertFalse(field.isFirstResponder)
            _ = UIApplication.shared.sendAction(try XCTUnwrap(escape.action), to: field, from: escape, for: nil)
            XCTAssertTrue(body.isFirstResponder)
            XCTAssertEqual(run.note.textBlocks, reserved)
            let typed = run.events.count
            body.insertText("Kept")
            XCTAssertTrue(body.resignFirstResponder())
            try await run.waitFor(["saved"], since: typed)
            let saved = try run.reopen()
            XCTAssertTrue(saved.richBodyPlainText.hasPrefix("Heading\nKept\nRepeat"))
            XCTAssertEqual(saved.textBlocks, reserved)
        }
    }

    @MainActor
    func testB04MentionHardwareChoiceLinksExactBlockAndUndoRestoresPrefix() async throws {
        for secondary in [false, true] {
            var note = VeritasDocument(title: "Keyboard", layoutMode: .textDocument, richBodyPlainText: "One\nTwo\n")
            let index = TextBlockIndex(note.richBodyPlainText)
            note.textBlocks = index.blocks
            let expected = TextBlockAddress(noteID: note.id, blockID: index.blocks[1].id)
            try await mounted(note, secondary: secondary) { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                body.selectedRange = NSRange(location: index.length, length: 0)
                body.insertText("@")
                XCTAssertEqual(body.mentionKeys?()?.canConfirm, false)
                try key(UIKeyCommand.inputUpArrow, in: body)
                XCTAssertEqual(body.mentionKeys?()?.canConfirm, true)
                let start = run.events.count
                try key("\r", in: body)
                try await run.waitFor(["saved"], since: start)
                XCTAssertEqual(try decoded(run.reopen()), "One\nTwo\nTwo")
                XCTAssertEqual(body.textStorage.attribute(.link, at: index.length, effectiveRange: nil) as? URL, expected.url)
                XCTAssertNil(body.typingAttributes[.link])
                XCTAssertEqual(DocsRecentMentionCache.shared.recentIDs(for: note.id).first, expected.blockID)
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(body.textStorage.string, "One\nTwo\n@")
                body.insertText(" ")
                body.insertText("[")
                body.insertText("[")
                try key(UIKeyCommand.inputEscape, in: body)
                XCTAssertNil(body.mentionKeys?())
                XCTAssertTrue(body.textStorage.string.hasSuffix("@ [["))
            }
        }
    }

    @MainActor
    func testB04TypedMentionDoesNotConsumeLiteralInputOrMail() async throws {
        for token in ["@", "[[", "user@"] {
            let initial = VeritasDocument(title: "Mentions", layoutMode: .textDocument, richBodyPlainText: "First\n")
            try await mounted(initial, secondary: token == "[[") { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                body.selectedRange = NSRange(location: 6, length: 0)
                let start = run.events.count
                for character in token { body.insertText(String(character)) }
                XCTAssertFalse(body.finishMention?(UUID(), UUID()) ?? true)
                XCTAssertEqual(body.textStorage.string, "First\n" + token)
                try await run.waitFor(["saved"], since: start)
                XCTAssertEqual(try decoded(run.reopen()), "First\n" + token)
            }
        }
    }

    @MainActor
    func testB04TypedLinkKeepsLabelRunsAndExcludesUnsupportedSyntax() throws {
        let label = "Café 😀"
        let destination = "https://example.org/path_(part)"
        let phrase = "📌 [\(label)](\(destination)"
        let source = NSMutableAttributedString(string: phrase)
        let match = try XCTUnwrap(DocsInlineShortcut(text: phrase as NSString, from: 0, caret: source.length, typed: ")"))
        source.addAttribute(.foregroundColor, value: UIColor.red, range: NSRange(location: match.body.location, length: 1))
        let rich = try XCTUnwrap(match.formatted(source, dark: true, fallback: UIFont.systemFont(ofSize: 15)))
        XCTAssertEqual(rich.string, label)
        XCTAssertEqual(rich.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, UIColor.red)
        XCTAssertEqual(rich.attribute(.link, at: rich.length - 1, effectiveRange: nil) as? URL, URL(string: destination))
        for literal in ["[x](path", "[x](file:///tmp/test", "[x](https://", "![x](https://example.org",
                        "\\[x](https://example.org", "[x](https://example.org/a(b", "[x\nz](https://example.org"] {
            XCTAssertNil(DocsInlineShortcut(text: literal as NSString, from: 0, caret: literal.utf16.count, typed: ")"))
        }
    }

    @MainActor
    func testDirectTypingRecordsOneHistoryEntryAndDoesNotInterpretBulkInput() async throws {
        let note = VeritasDocument(title: "Input", layoutMode: .textDocument, richBodyPlainText: "==")
        try await mounted(note) { run, body in
            XCTAssertTrue(body.becomeFirstResponder())
            body.selectedRange = NSRange(location: 2, length: 0)
            let start = run.events.count
            body.insertText("a")
            body.insertText("b")
            try await run.waitFor(["saved"], since: start)
            XCTAssertEqual(body.textStorage.string, "==ab")
            XCTAssertEqual(run.events.dropFirst(start).filter { $0 == "textUndoRecorded" }.count, 1)
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: undo)
            XCTAssertEqual(body.textStorage.string, "==")
            let bulk = run.events.count
            body.insertText("=x")
            try await run.waitFor(["saved"], since: bulk)
            XCTAssertEqual(try decoded(run.reopen()), "===x")
            XCTAssertFalse(run.events.dropFirst(bulk).contains("candidate"))
        }
    }

    @MainActor
    func testB04TypedLinkDoesNotLeakAndUndoRestoresMarkup() async throws {
        let source = "See [Veritas](https://example.org"
        let note = VeritasDocument(title: "Link", layoutMode: .textDocument, richBodyPlainText: source)
        try await mounted(note, secondary: true) { run, body in
            body.selectedRange = NSRange(location: source.utf16.count, length: 0)
            let start = run.events.count
            body.insertText(")")
            try await run.waitFor(["saved"], since: start)
            XCTAssertEqual(body.textStorage.string, "See Veritas")
            XCTAssertNotNil(body.textStorage.attribute(.link, at: 4, effectiveRange: nil))
            XCTAssertNil(body.typingAttributes[.link])
            XCTAssertEqual(try decoded(run.reopen()), "See Veritas")
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: undo)
            XCTAssertEqual(try decoded(run.reopen()), source)
        }
    }

    @MainActor
    func testB04TypedCodeFencesPreserveSourceAndCancel() async throws {
        for fence in ["```", "\u{27}\u{27}\u{27}", "‘’’"] {
            let cancel = fence != "```"
            let note = VeritasDocument(title: "Fences", layoutMode: .textDocument, richBodyPlainText: fence)
            try await mounted(note, secondary: cancel) { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                body.selectedRange = NSRange(location: fence.utf16.count, length: 0)
                let input = run.events.count
                body.insertText(" ")
                try await run.waitFor(["picker"], since: input)
                _ = try await sheet(in: body, run: run)
                let picker = try XCTUnwrap(run.picker)
                XCTAssertEqual(picker.request.option.kind, .code)
                XCTAssertEqual(body.textStorage.string, fence + " ")
                let start = run.events.count
                if cancel {
                    picker.cancel()
                    try await run.waitFor(["dismiss"], since: start)
                    XCTAssertEqual(body.textStorage.string, fence + " ")
                    XCTAssertFalse(run.events.contains("published"))
                } else {
                    let code = TextBlockContent.code(.swift, "\tlet s = \"**😀**\"  \n")
                    try picker.commit(.styledCode(code, languageID: "swift", themeID: "dracula"))
                    let saved = try await verify(run, body, since: start, expected: "Swift code\n")
                    let block = try XCTUnwrap(saved.textBlocks?.first)
                    XCTAssertEqual(block.content, code)
                    XCTAssertEqual(block.codeLanguageID, "swift")
                    XCTAssertEqual(block.codeThemeID, "dracula")
                }
            }
        }
    }

    @MainActor
    func testB04MonospacedTypingStaysLiteral() async throws {
        for token in ["#", "==", "```", "**text*"] {
            let note = VeritasDocument(title: "Literal", layoutMode: .textDocument, richBodyPlainText: token)
            try await mounted(note) { run, body in
                let end = NSRange(location: token.utf16.count, length: 0)
                body.selectedRange = end
                body.typingAttributes[.font] = try XCTUnwrap(UIFont(name: "Menlo-Regular", size: 15))
                let key = token == "==" ? "=" : (token == "**text*" ? "*" : " ")
                XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: end, replacementText: key), true)
                XCTAssertEqual(body.textStorage.string, token)
                XCTAssertNil(run.picker)
            }
        }
    }

    @MainActor
    func testB04TypedToggleUsesInlineTitleAndRestoresOnCancel() async throws {
        for cancel in [false, true] {
            let note = VeritasDocument(title: "Toggle", layoutMode: .textDocument, richBodyPlainText: "+")
            try await mounted(note, secondary: cancel) { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                body.selectedRange = NSRange(location: 1, length: 0)
                let input = run.events.count
                body.insertText(" ")
                try await run.waitFor(["picker"], since: input)
                _ = try await sheet(in: body, run: run)
                let picker = try XCTUnwrap(run.picker)
                XCTAssertEqual(picker.request.option.kind, .toggle)
                XCTAssertTrue(picker.request.inlineTitle)
                XCTAssertEqual(body.textStorage.string, "+ ")
                let start = run.events.count
                if cancel {
                    picker.cancel()
                    try await run.waitFor(["dismiss"], since: start)
                    XCTAssertEqual(body.textStorage.string, "+ ")
                    XCTAssertEqual(body.selectedRange.location, 2)
                    XCTAssertFalse(body.isSlashMenuOpen)
                    XCTAssertThrowsError(try picker.insertGroup(named: "Late"))
                    XCTAssertFalse(run.events.contains("published"))
                } else {
                    try picker.insertGroup(named: "Topic")
                    let saved = try await verify(run, body, since: start, expected: "Topic\n\n")
                    XCTAssertEqual(saved.textBlocks?.first?.kind, .section)
                    XCTAssertEqual(saved.textBlocks?.dropFirst().first?.depth, 1)
                }
            }
        }
    }

    @MainActor
    func testB04TypedBreakRejectsSuffixAndStaleRow() throws {
        let original = TextBlockIndex("==")
        let shortcut = try XCTUnwrap(DocsTypedBlock(index: original, text: "==", caret: 2, typed: "="))
        let after = TextBlockIndex("===", saved: original.blocks)
        let caret = NSRange(location: 3, length: 0)
        XCTAssertTrue(shortcut.matches(after, text: "===", selection: caret))
        XCTAssertFalse(shortcut.matches(TextBlockIndex("==="), text: "===", selection: caret))
        XCTAssertFalse(shortcut.matches(after, text: "==x", selection: caret))
        XCTAssertFalse(shortcut.matches(after, text: "===", selection: NSRange(location: 2, length: 0)))
        XCTAssertNil(DocsTypedBlock(index: TextBlockIndex("==suffix"), text: "==suffix", caret: 2, typed: "="))
        XCTAssertNil(DocsTypedBlock(index: original, text: "==", caret: 2, typed: "==="))
    }

    @MainActor
    func testB04TypedBreakFailedWritePreservesLiteral() async throws {
        let note = VeritasDocument(title: "Retry", layoutMode: .textDocument, richBodyPlainText: "==")
        try await mounted(note) { run, body in
            XCTAssertTrue(body.becomeFirstResponder())
            body.selectedRange = NSRange(location: 2, length: 0)
            let url = run.store.noteURL(for: note.id)
            let backup = url.appendingPathExtension("prior")
            let files = FileManager.default
            try files.moveItem(at: url, to: backup)
            try files.createDirectory(at: url, withIntermediateDirectories: false)
            try Data([1]).write(to: url.appendingPathComponent("occupied"))
            defer {
                try? files.removeItem(at: url)
                try? files.moveItem(at: backup, to: url)
            }
            let start = run.events.count
            body.insertText("=")
            try await run.waitFor(["candidate"], since: start)
            XCTAssertFalse(run.events.dropFirst(start).contains("published"))
            XCTAssertEqual(body.textStorage.string, "===")
            XCTAssertEqual(body.selectedRange.location, 3)
        }
    }

    @MainActor
    func testB04TypedBreakUsesDurableInsertionAndUndo() async throws {
        for secondary in [false, true] {
            let note = VeritasDocument(title: "Break", layoutMode: .textDocument, richBodyPlainText: "Above\n==\nBelow")
            try await mounted(note, secondary: secondary) { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                body.selectedRange = NSRange(location: 8, length: 0)
                let start = run.events.count
                body.insertText("=")
                try await run.waitFor(["published"], since: start)
                let saved = try await verify(run, body, since: start, expected: "Above\n\n\nBelow", sheet: false)
                XCTAssertEqual(saved.textBlocks?.filter { $0.content == .pageBreak }.count, 1)
                XCTAssertEqual(body.selectedRange, NSRange(location: 7, length: 0))
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["reload"], since: undo)
                XCTAssertEqual(body.textStorage.string, "Above\n===\nBelow")
            }
        }
    }

    @MainActor
    func testB04DividerShortcutsKeepFollowingTextAndUndo() async throws {
        XCTAssertNil(DocsTypedDivider("==="))
        XCTAssertNil(DocsTypedDivider("a--"))
        let cases: [(String, DocsRule?)] = [("--", .regular), ("=-", .strong), (".-", .dotted), ("..", nil)]
        for (prefix, rule) in cases {
            let text = prefix + "\nNext😀"
            let note = VeritasDocument(title: "Divider", layoutMode: .textDocument, richBodyPlainText: text)
            try await mounted(note, secondary: prefix.first == ".") { run, body in
                body.selectedRange = NSRange(location: 2, length: 0)
                let start = run.events.count
                XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: body.selectedRange, replacementText: "-"), false)
                if let rule {
                    let attachment = try XCTUnwrap(body.textStorage.attribute(.attachment, at: 0, effectiveRange: nil) as? VeritasDividerAttachment)
                    XCTAssertEqual(attachment.rule, rule)
                    XCTAssertEqual(body.selectedRange.location, 2)
                } else {
                    let style = try XCTUnwrap(body.textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
                    XCTAssertEqual(style.alignment, .center)
                    XCTAssertEqual(body.selectedRange.location, "·   ·   ·\n".utf16.count)
                }
                XCTAssertNil(body.typingAttributes[.attachment])
                try await run.waitFor(["saved"], since: start)
                XCTAssertEqual(try run.reopen().richBodyPlainText, (rule == nil ? "·   ·   ·" : "---") + "\n\nNext😀")
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(try decoded(run.reopen()), text)
            }
        }
    }

    @MainActor
    func testB04SpaceCommitsOnlyExactLineShortcuts() throws {
        for literal in ["#####", " #", "# ", "\\#", "xoxo", "[] more", "foo-", "23."] {
            XCTAssertNil(DocsLineShortcut(literal))
        }
        for (token, expected) in [("*", "• "), ("-", "• "), ("x", "○ "), ("[]", "○ "), ("[x]", "☑ ")] {
            guard case .marker(let value)? = DocsLineShortcut(token) else { return XCTFail(token) }
            XCTAssertEqual(value, expected)
        }
        for level in 1...4 {
            guard case .heading(let role)? = DocsLineShortcut(String(repeating: "#", count: level))
            else { return XCTFail("Missing heading") }
            XCTAssertEqual(role, [TextDocBlockStyle.heading1, .heading2, .heading3, .heading4][level - 1])
        }
        XCTAssertEqual(DocsMarker("23. item").next, "24. ")
    }

    @MainActor
    func testB04LineShortcutsUndoKeepsNeighborAndCaret() async throws {
        for (token, expected) in [("###", ""), ("[]", "○ "), ("[x]", "☑ "), (">", "")] {
            let text = "Neighbor😀\n" + token
            let note = VeritasDocument(title: "Line", layoutMode: .textDocument, richBodyPlainText: text)
            try await mounted(note, secondary: token == ">" || token == "[]") { run, body in
                XCTAssertTrue(body.becomeFirstResponder())
                let caret = NSRange(location: text.utf16.count, length: 0)
                body.selectedRange = caret
                let start = run.events.count
                XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: caret, replacementText: " "), false)
                XCTAssertEqual(body.textStorage.string, "Neighbor😀\n" + expected)
                XCTAssertEqual(body.selectedRange.location, body.textStorage.length)
                if token == "###" {
                    let font = try XCTUnwrap(body.typingAttributes[.font] as? UIFont)
                    XCTAssertEqual(font.pointSize, TextDocBlockStyle.heading3.defaultFontSize)
                }
                try await run.waitFor(["saved"], since: start)
                if token == ">" { XCTAssertEqual(try run.reopen().textBlocks?.last?.focusRule, true) }
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(try decoded(run.reopen()), text)
                XCTAssertEqual(body.selectedRange, caret)
            }
        }
    }

    @MainActor
    func testB04InlineShortcutFencesAndProtectedRuns() throws {
        for mark in ["*", "_", "**", "__", "***", "___", "~~", "==", "::", "`"] {
            let prefix = "😀 " + mark + "e\u{301}🧑‍🎨" + String(mark.dropLast())
            let source = NSMutableAttributedString(string: prefix)
            let parsed = try XCTUnwrap(DocsInlineShortcut(text: prefix as NSString, from: 0,
                                                          caret: source.length, typed: String(mark.suffix(1))))
            let font = UIFont.systemFont(ofSize: 16)
            let rich = try XCTUnwrap(parsed.formatted(source, dark: true, fallback: font))
            XCTAssertEqual(rich.string, "e\u{301}🧑‍🎨")
            XCTAssertFalse(rich.attributes(at: 0, effectiveRange: nil).isEmpty)
            source.addAttribute(.link, value: "https://example.org", range: parsed.body)
            XCTAssertNil(parsed.formatted(source, dark: false, fallback: font))
        }
        for prefix in ["**partial", "***bold*", "\\*literal", "a *x\\", "* bad", "*x ", "a*x", "*a\nb", "*a\u{FFFC}"] {
            XCTAssertNil(DocsInlineShortcut(text: prefix as NSString, from: 0, caret: prefix.utf16.count, typed: "*"))
        }
    }

    @MainActor
    func testB04TypedBoldClosesOnceAndUndoRestoresOriginal() async throws {
        let original = "Intro **bold😀*"
        for secondary in [false, true] {
            let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: original)
            try await mounted(note, secondary: secondary) { run, body in
                body.selectedRange = NSRange(location: original.utf16.count, length: 0)
                let start = run.events.count
                XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: body.selectedRange, replacementText: "*"), false)
                XCTAssertEqual(body.textStorage.string, "Intro bold😀")
                let font = try XCTUnwrap(body.textStorage.attribute(.font, at: 6, effectiveRange: nil) as? UIFont)
                XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
                XCTAssertEqual(body.selectedRange.location, body.textStorage.length)
                try await run.waitFor(["saved"], since: start)
                XCTAssertEqual(try decoded(run.reopen()), "Intro bold😀")
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(try decoded(run.reopen()), original)
            }
        }
    }

    @MainActor
    func testQ6BracketWrapAcrossParagraphsPreservesLinkIdentityAndSingleUndo() async throws {
        let text = "First\nMiddle\nThird"
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 16)])
        let index = TextBlockIndex(text)
        rich.addAttribute(.link, value: try XCTUnwrap(URL(string: "https://example.org")),
                          range: NSRange(location: index.starts[1], length: 6))
        var initial = VeritasDocument(layoutMode: .textDocument)
        initial.textBlocks = index.blocks
        initial = try TextBlockRTF.saving(rich, into: initial)
        for secondary in [false, true] {
            try await mounted(initial, secondary: secondary) { run, body in
                let range = NSRange(location: 2, length: index.starts[2])
                body.selectedRange = range
                let start = run.events.count
                XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: range, replacementText: "["), false)
                XCTAssertEqual(body.selectedRange, NSRange(location: 3, length: range.length))
                XCTAssertNotNil(body.textStorage.attribute(.link, at: index.starts[1] + 1, effectiveRange: nil))
                try await run.waitFor(["saved"], since: start)
                let wrapped = try run.reopen()
                XCTAssertEqual(try decoded(wrapped), "Fi[rst\nMiddle\nTh]ird")
                XCTAssertEqual(wrapped.textBlocks, initial.textBlocks)
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(try decoded(run.reopen()), text)
                XCTAssertEqual(body.selectedRange, range)
            }
        }
    }

    @MainActor
    func testThreeParagraphRangeMenuDeleteUndoAndReopen() async throws {
        let text = "First\nשלום e\u{301} \u{1F30A}\nThird"
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 16)])
        let index = TextBlockIndex(text)
        let url = try XCTUnwrap(URL(string: "https://example.org"))
        rich.addAttribute(.link, value: url, range: NSRange(location: index.starts[1], length: 4))
        var initial = VeritasDocument(layoutMode: .textDocument)
        initial.textBlocks = index.blocks
        initial = try TextBlockRTF.saving(rich, into: initial)
        try await mounted(initial) { run, body in
            // RTF can compose e + combining acute. UIKit offsets address
            // the installed string, even when both strings compare equal.
            let live = TextBlockIndex(body.textStorage.string, saved: index.blocks)
            XCTAssertEqual(live.blocks, index.blocks)
            XCTAssertEqual(body.textStorage.string, text)
            let range = NSRange(location: 2, length: live.starts[2])
            body.selectedRange = range
            let pick = body.textStorage.attributedSubstring(from: range)
            XCTAssertEqual(pick.string, "rst\nשלום e\u{301} \u{1F30A}\nTh")
            XCTAssertNotNil(pick.attribute(.link, at: live.starts[1] - 2, effectiveRange: nil))
            let native = UIAction(title: "Copy") { _ in }
            let menu = body.delegate?.textView?(body, editMenuForTextIn: range, suggestedActions: [native])
            XCTAssertTrue(menu?.children.contains(where: { $0 === native }) == true)
            XCTAssertEqual(body.selectedRange, range)
            let start = run.events.count
            guard body.delegate?.textView?(body, shouldChangeTextIn: range, replacementText: "") == true
            else { return XCTFail("Ordinary paragraph selection was blocked") }
            body.textStorage.replaceCharacters(in: range, with: "")
            body.selectedRange = NSRange(location: 2, length: 0)
            body.delegate?.textViewDidChange?(body)
            XCTAssertTrue(body.resignFirstResponder())
            try await run.waitFor(["saved"], since: start)
            XCTAssertEqual(try decoded(run.reopen()), "Fiird")
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: undo)
            XCTAssertEqual(body.selectedRange, range)
            XCTAssertNotNil(body.textStorage.attribute(.link, at: live.starts[1], effectiveRange: nil))
            let reopened = try run.reopen()
            XCTAssertEqual(try decoded(reopened), text)
            XCTAssertEqual(reopened.textBlocks, initial.textBlocks)
        }
    }

    @MainActor
    func testFirstStorageEditAfterLoadAndUndoWithoutDelegatePreflight() async throws {
        for secondary in [false, true] {
            let initial = try seed()
            try await mounted(initial, secondary: secondary) { run, body in
                let caret = NSRange(location: prefix.utf16.count, length: 0)
                for value in ["First", "Branch"] {
                    let start = run.events.count
                    body.selectedRange = caret
                    body.textStorage.replaceCharacters(in: caret, with: value)
                    body.selectedRange = NSRange(location: caret.location + value.utf16.count, length: 0)
                    body.delegate?.textViewDidChange?(body)
                    XCTAssertEqual(run.events.dropFirst(start).filter { $0 == "textUndoRecorded" }.count, 1)
                    XCTAssertEqual(body.textStorage.string, prefix + value + suffix)
                    try key("z", in: body, modifiers: .command)
                    XCTAssertEqual(body.textStorage.string, initial.richBodyPlainText)
                    XCTAssertEqual(try run.reopen().textBlocks, initial.textBlocks)
                }
                try key("z", in: body, modifiers: [.command, .shift])
                XCTAssertEqual(body.textStorage.string, prefix + "Branch" + suffix)
                XCTAssertEqual(try decoded(run.reopen()), body.textStorage.string)
            }
        }
    }

    @MainActor
    func testPhase1ImmediateTextAndBoldRedoInBothRoles() async throws {
        for secondary in [false, true] {
            try await mounted(try seed(), secondary: secondary) { run, body in
                let offset = prefix.utf16.count
                let word = NSRange(location: offset, length: 5)
                body.selectedRange = NSRange(location: offset, length: 0)
                body.insertText("Bold7")
                try key("z", in: body, modifiers: .command)
                XCTAssertEqual(body.textStorage.string, prefix + suffix)
                try key("z", in: body, modifiers: [.command, .shift])
                XCTAssertEqual(body.textStorage.string, prefix + "Bold7" + suffix)
                body.selectedRange = word
                func bold(_ rich: NSAttributedString) throws -> Bool {
                    let font = try XCTUnwrap(rich.attribute(.font, at: offset, effectiveRange: nil) as? UIFont)
                    return font.fontDescriptor.symbolicTraits.contains(.traitBold)
                }
                let before = try bold(body.textStorage)
                let apply = try XCTUnwrap(body.onStyle)
                apply(.toggleBold, nil)
                try key("z", in: body, modifiers: .command)
                XCTAssertEqual(try bold(body.textStorage), before)
                try key("z", in: body, modifiers: [.command, .shift])
                XCTAssertEqual(body.selectedRange, word)
                let bytes = try XCTUnwrap(try run.reopen().richBodyRTFData)
                let rich = try NSAttributedString(data: bytes, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                  documentAttributes: nil)
                XCTAssertEqual(try bold(rich), !before)
            }
        }
    }

    @MainActor
    func testListStyleAndFocusUndoInTheSecondaryBody() async throws {
        let initial = try seed()
        try await mounted(initial, secondary: true) { run, body in
            let apply = try XCTUnwrap(body.onStyle)
            let selection = NSRange(location: 0, length: prefix.utf16.count - 1)
            body.selectedRange = selection
            let start = run.events.count
            apply(.toggleNumberedList, nil)
            try await run.waitFor(["saved"], since: start)
            let numbered = "1. Heading\n2. Repeat \u{1F30A}\n" + suffix
            XCTAssertEqual(body.textStorage.string, numbered)
            XCTAssertEqual(try decoded(run.reopen()), numbered)
            let range = body.selectedRange
            XCTAssertEqual(range.location, 3)
            let focus = run.events.count
            apply(.focusRule, nil)
            try await run.waitFor(["saved"], since: focus)
            XCTAssertEqual(body.selectedRange, range)
            let saved = try run.reopen()
            XCTAssertEqual(saved.textBlocks?.map(\.id), initial.textBlocks?.map(\.id))
            XCTAssertEqual(saved.textBlocks?.filter { $0.focusRule == true }.count, 2)
            let first = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: first)
            XCTAssertEqual(try run.reopen().textBlocks, initial.textBlocks)
            XCTAssertEqual(body.textStorage.string, numbered)
            let second = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: second)
            XCTAssertEqual(try decoded(run.reopen()), initial.richBodyPlainText)
            XCTAssertEqual(body.selectedRange, selection)
        }
    }

    @MainActor
    func testHeadingStylePreservesCaretAndSubsequentTypingInEitherPane() async throws {
        for secondary in [false, true] {
            try await mounted(try seed(), secondary: secondary) { _, body in
                let apply = try XCTUnwrap(body.onStyle)
                let original = body.textStorage.string
                let caret = NSRange(location: secondary ? 7 : 3, length: 0)
                body.selectedRange = caret
                apply(.toggleItalic, nil)
                XCTAssertEqual(body.selectedRange, caret)
                let next = try XCTUnwrap(body.typingAttributes[.font] as? UIFont)
                XCTAssertTrue(next.fontDescriptor.symbolicTraits.contains(.traitItalic))
                for index in [0, 6, 8] {
                    let font = try XCTUnwrap(body.textStorage.attribute(.font, at: index,
                                                                        effectiveRange: nil) as? UIFont)
                    XCTAssertEqual(font.fontDescriptor.symbolicTraits.contains(.traitItalic), index < 7)
                }
                body.insertText("X")
                XCTAssertEqual(body.textStorage.string, (original as NSString).replacingCharacters(in: caret, with: "X"))
                let inserted = try XCTUnwrap(body.textStorage.attribute(.font, at: caret.location,
                                                                       effectiveRange: nil) as? UIFont)
                XCTAssertTrue(inserted.fontDescriptor.symbolicTraits.contains(.traitItalic))

                let explicit = NSRange(location: 1, length: 2)
                body.selectedRange = explicit
                apply(.toggleUnderline, nil)
                XCTAssertEqual(body.selectedRange, explicit)
                XCTAssertEqual(body.textStorage.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int ?? 0, 0)
                XCTAssertEqual(body.textStorage.attribute(.underlineStyle, at: 1, effectiveRange: nil) as? Int,
                               NSUnderlineStyle.single.rawValue)
            }
        }
    }

    @MainActor
    func testHeadingReturnAndFormatOnlyPasteOnDifferentWords() async throws {
        try await mounted(try seed()) { run, body in
            let apply = try XCTUnwrap(body.onStyle)
            let selection = NSRange(location: 8, length: 6)
            body.selectedRange = selection
            let format = DocsFormat(body.textStorage.attributes(at: 0, effectiveRange: nil), line: "Heading", focus: false)
            let start = run.events.count
            apply(.pasteFormat, format)
            try await run.waitFor(["saved"], since: start)
            XCTAssertEqual(body.selectedRange, selection)
            XCTAssertEqual(body.textStorage.attributedSubstring(from: selection).string, "Repeat")
            let font = try XCTUnwrap(body.textStorage.attribute(.font, at: 8, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
            let end = NSRange(location: 7, length: 0)
            body.selectedRange = end
            let enter = run.events.count
            XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: end, replacementText: "\n"), false)
            try await run.waitFor(["saved"], since: enter)
            XCTAssertTrue(try decoded(run.reopen()).hasPrefix("Heading\n\nRepeat"))
            let typing = try XCTUnwrap(body.typingAttributes[.font] as? UIFont)
            XCTAssertFalse(typing.fontDescriptor.symbolicTraits.contains(.traitBold))
        }
    }

    @MainActor
    func testListReturnExitsOneLevelAndRestoresFollowingText() async throws {
        var initial = VeritasDocument(layoutMode: .textDocument)
        let content = "1. First\nTail"
        initial.textBlocks = TextBlockIndex(content).blocks
        initial = try TextBlockRTF.saving(NSAttributedString(string: content, attributes: [.font: UIFont.systemFont(ofSize: 16)]),
                                          into: initial)
        try await mounted(initial) { run, body in
            body.selectedRange = NSRange(location: 8, length: 0)
            @MainActor func enter() {
                XCTAssertEqual(body.delegate?.textView?(body, shouldChangeTextIn: body.selectedRange, replacementText: "\n"), false)
            }
            enter()
            XCTAssertEqual(body.textStorage.string, "1. First\n2. \nTail")
            try key("]", in: body, modifiers: .command)
            XCTAssertEqual(body.textStorage.string, "1. First\n1. \nTail")
            enter()
            XCTAssertEqual(body.textStorage.string, "1. First\n2. \nTail")
            let finish = run.events.count
            enter()
            try await run.waitFor(["saved"], since: finish)
            XCTAssertEqual(try decoded(run.reopen()), "1. First\n\nTail")
            XCTAssertEqual(run.note.textBlocks?.last?.id, initial.textBlocks?.last?.id)
        }
    }

    @MainActor
    func testThreeNestedPagesUseLiveChildAndDistinctIDs() async throws {
        try await mounted(try seed(), secondary: true) { run, body in
            var location = prefix.utf16.count
            var expected = run.note.richBodyPlainText
            var pages = [UUID]()
            for depth in 0...2 {
                let slot = NSRange(location: location, length: 0)
                let picker = try await open("/page", run: run, body: body, replacement: slot)
                XCTAssertTrue(picker.request.inlineTitle)
                let start = run.events.count
                try picker.insertGroup(named: "Same")
                expected = (expected as NSString).replacingCharacters(in: slot, with: "Same\n\n")
                let saved = try await verify(run, body, since: start, expected: expected)
                let index = TextBlockIndex(expected, saved: saved.textBlocks)
                let page = try XCTUnwrap(index.blocks.first { $0.kind == .page && !pages.contains($0.id) }?.id)
                let row = try XCTUnwrap(index.blocks.firstIndex { $0.id == page })
                XCTAssertEqual(index.blocks[row].depth, depth)
                XCTAssertEqual(DocsPageRoute.ancestors(of: row, in: index).map { index.blocks[$0].id }, pages)
                // Explicit-open decision (N03.1): creation stays in the parent continuation line.
                let continuation = index.end(of: row)
                XCTAssertTrue(index.blocks.indices.contains(continuation))
                XCTAssertEqual(run.target, index.blocks[continuation].id)
                XCTAssertEqual(body.selectedRange, NSRange(location: index.starts[continuation], length: 0))
                XCTAssertTrue(body.isFirstResponder)
                pages.append(page)
                if depth < 2 {
                    let enterStart = run.events.count
                    run.jump = TextBlockJump(address: .init(noteID: saved.id, blockID: page))
                    try await run.waitFor(["jump"], since: enterStart)
                    location = index.starts[row + 1]
                }
            }
            XCTAssertEqual(Set(pages).count, 3)
            XCTAssertEqual(try run.reopen().textBlocks?.filter { $0.kind == .page }.map(\.id), pages)
        }
    }

    @MainActor
    func testPageTwiceWithChildTypingAndReopen() async throws {
        // Typing NOW fills the first parent continuation. Reserve a separate
        // blank paragraph for the next command after the archive round trip.
        var source = try seed(secondBlankLine: true)
        for attempt in 1...2 {
            try await mounted(source) { run, body in
                let slot = attempt == 1 ? prefix.utf16.count : source.richBodyPlainText.utf16.count - suffix.utf16.count
                let text = body.textStorage.string as NSString
                let line = text.lineRange(for: NSRange(location: slot, length: 0))
                XCTAssertEqual(text.substring(with: line), "\n", "Page \(attempt) needs a blank parent line")
                let picker = try await open("/page", run: run, body: body,
                                            replacement: NSRange(location: slot, length: 0))
                XCTAssertEqual(picker.request.option.kind, .page)
                XCTAssertTrue(picker.request.inlineTitle)
                XCTAssertThrowsError(try picker.insertGroup(named: "  "))
                let before = run.note
                let old = try XCTUnwrap(before.textBlocks)
                let title = "Page \(attempt)"
                let form = try await sheet(in: body, run: run)
                let entered = try enterTitle(title, in: form)
                let start = run.events.count
                try picker.insertGroup(named: entered)
                if attempt == 1 {
                    // Deliver an old responder callback before SwiftUI can install the new body.
                    body.delegate?.textViewDidEndEditing?(body)
                    XCTAssertTrue(run.events.dropFirst(start).contains("rejectedSave"))
                    // Force the store queue through its barrier before dismissal on the first pass.
                    let early = try run.reopen()
                    XCTAssertEqual(early.textBlocks, run.candidateNote?.textBlocks)
                }
                let expected = (source.richBodyPlainText as NSString).replacingCharacters(
                    in: NSRange(location: slot, length: 0), with: title + "\n\n")
                let inserted = try await verify(run, body, since: start, expected: expected)
                XCTAssertThrowsError(try picker.insertGroup(named: title), "Duplicate completion must be stale")
                let blocks = try XCTUnwrap(inserted.textBlocks)
                XCTAssertEqual(blocks.filter { old.contains($0) }, old)
                let position = try XCTUnwrap(blocks.firstIndex { $0.kind == .page && !old.contains($0) })
                XCTAssertEqual(blocks[position].kind, .page)
                let index = TextBlockIndex(expected, saved: blocks)
                // Explicit-open decision (N03.1): stay in the parent continuation line below Page.
                let continuation = index.end(of: position)
                XCTAssertTrue(blocks.indices.contains(continuation))
                XCTAssertEqual(run.target, blocks[continuation].id)
                XCTAssertEqual(blocks[continuation].depth, blocks[position].depth)
                XCTAssertEqual(blocks[position + 1].depth, blocks[position].depth + 1)
                let nextLine = index.starts[continuation]
                XCTAssertTrue(body.becomeFirstResponder())
                XCTAssertEqual(body.selectedRange, NSRange(location: nextLine, length: 0))
                let save = run.events.count
                body.insertText("NOW")
                XCTAssertTrue(body.resignFirstResponder())
                try await run.waitFor(["saved"], since: save)
                let reopened = try run.reopen()
                let withChild = (expected as NSString).replacingCharacters(
                    in: NSRange(location: nextLine, length: 0), with: "NOW")
                XCTAssertEqual(try decoded(reopened), withChild)
                XCTAssertEqual(reopened.textBlocks, blocks)
                XCTAssertEqual(run.events.dropFirst(save).filter { $0 == "textUndoRecorded" }.count, 1,
                               "Parent continuation input must create one step after the Page")
                let undoText = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undoText)
                XCTAssertEqual(try decoded(run.reopen()), expected)
                let undoPage = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["reload"], since: undoPage)
                XCTAssertEqual(body.textStorage.string, before.richBodyPlainText)
                XCTAssertEqual(try run.reopen().textBlocks, old)
                let redoPage = run.events.count
                try key("z", in: body, modifiers: [.command, .shift])
                try await run.waitFor(["reload"], since: redoPage)
                XCTAssertEqual(body.textStorage.string, expected)
                XCTAssertEqual(try run.reopen().textBlocks, blocks)
                let redoText = run.events.count
                try key("z", in: body, modifiers: [.command, .shift])
                try await run.waitFor(["saved"], since: redoText)
                let redone = try run.reopen()
                XCTAssertEqual(try decoded(redone), withChild)
                let archive = try PDFAndExportManager.exportVeritasArchive(document: redone)
                let restored = try PDFAndExportManager.importVeritasArchive(from: archive).document
                XCTAssertEqual(try decoded(restored), withChild)
                XCTAssertEqual(restored.textBlocks, blocks)
                source = restored
            }
        }
        XCTAssertEqual(try decoded(source), prefix + "Page 1\n\nNOW\nPage 2\n\nNOW" + suffix)
        XCTAssertEqual(source.textBlocks?.filter { $0.kind == .page }.count, 2)
    }

    @MainActor
    func testChildStorageChangeWithoutPreflightUndoesBeforePage() async throws {
        try await mounted(try seed(), secondary: true) { run, body in
            let picker = try await open("/page", run: run, body: body)
            let start = run.events.count
            try picker.insertGroup(named: "Topic")
            let text = prefix + "Topic\n\n" + suffix
            let page = try await verify(run, body, since: start, expected: text)
            let child = (prefix + "Topic\n").utf16.count
            body.selectedRange = NSRange(location: child, length: 0)
            let edit = run.events.count
            // Model TextKit delivering a mutation without shouldChangeTextIn.
            body.textStorage.replaceCharacters(in: body.selectedRange, with: "Child")
            body.selectedRange = NSRange(location: child + 5, length: 0)
            body.delegate?.textViewDidChange?(body)
            try await run.waitFor(["saved"], since: edit)
            XCTAssertEqual(run.events.dropFirst(edit).filter { $0 == "firstEditRecovered" }.count, 1)
            XCTAssertEqual(run.events.dropFirst(edit).filter { $0 == "textUndoRecorded" }.count, 1)
            XCTAssertEqual(try decoded(run.reopen()), prefix + "Topic\nChild\n" + suffix)

            let first = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: first)
            XCTAssertEqual(body.textStorage.string, text)
            XCTAssertEqual(try run.reopen().textBlocks, page.textBlocks)
            let second = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: second)
            XCTAssertEqual(body.textStorage.string, prefix + "/page" + suffix)
            XCTAssertEqual(try run.reopen().textBlocks, picker.request.insertion.source.index.blocks)
        }
    }

    @MainActor
    func testInlineCommandCatalogueThroughLiveBody() async throws {
        // One fresh mount per command keeps neither pending text nor undo from
        // another leaf. Use real Return, flush through the responder and reopen.
        let actions = TextDocSlashOption.allOptions.filter { $0.formatting != nil || $0.kind == .focus }
        for action in actions {
            try await mounted(try seed()) { run, body in
                let token = "/" + action.id
                try await select(token, run: run, body: body, singleInput: true)
                if body.isFirstResponder { XCTAssertTrue(body.resignFirstResponder(), token) }
                let disk = try run.reopen()
                XCTAssertFalse(disk.richBodyPlainText.contains(token), token)
                XCTAssertTrue(disk.richBodyPlainText.hasPrefix(prefix), token)
                XCTAssertTrue(disk.richBodyPlainText.hasSuffix(suffix), token)
                switch action.kind {
                case .todoList: XCTAssertEqual(disk.richBodyPlainText, prefix + "○ " + suffix)
                case .bulletList: XCTAssertEqual(disk.richBodyPlainText, prefix + "• " + suffix)
                case .numberedList: XCTAssertEqual(disk.richBodyPlainText, prefix + "1. " + suffix)
                case .divider: XCTAssertEqual(disk.richBodyPlainText, prefix + "---\n" + suffix)
                case .today: XCTAssertGreaterThan(disk.richBodyPlainText.count, (prefix + suffix).count)
                default: XCTAssertEqual(disk.richBodyPlainText, prefix + suffix, token)
                }
                let undo = run.events.count
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["saved"], since: undo)
                XCTAssertEqual(try decoded(run.reopen()), prefix + token + suffix, token)
            }
        }
    }

    @MainActor
    func testQ5EntryKeyboardRouteAndUnusedCalculatorKeepSlashInEitherRole() async throws {
        for secondary in [false, true] {
            try await mounted(seed(), secondary: secondary, railSession: DocsRailSession()) { run, body in
                XCTAssertTrue(body.keyCommands?.contains {
                    $0.input == "e" && $0.modifierFlags == [.command, .shift] && $0.discoverabilityTitle == "Quick Entry"
                } == true)
                try await select("/calc", run: run, body: body, singleInput: true)
                XCTAssertEqual(body.textStorage.string, prefix + "/calc" + suffix)
                if body.isFirstResponder { XCTAssertTrue(body.resignFirstResponder()) }
                XCTAssertEqual(try decoded(run.reopen()), prefix + "/calc" + suffix)
            }
        }
    }

    @MainActor
    func testDatePickerCancelAndInsertAtCapturedGap() async throws {
        try await mounted(try seed()) { run, body in
            let picker = try await open("/date", run: run, body: body)
            let cancel = run.events.count
            picker.cancel()
            try await run.waitFor(["dismiss"], since: cancel)
            try await run.waitFor(["menu"], since: cancel)
            XCTAssertEqual(try decoded(run.reopen()), prefix + "/date" + suffix)
            let retry = run.events.count
            try key("\r", in: body)
            try await run.waitFor(["picker"], since: retry)
            _ = try await sheet(in: body, run: run)
            let current = try XCTUnwrap(run.picker)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let insert = run.events.count
            try current.commit(.date(date))
            try await run.waitFor(["dismiss"], since: insert)
            try await run.waitFor(["saved"], since: insert)
            let expected = prefix + date.formatted(date: .abbreviated, time: .omitted) + suffix
            XCTAssertEqual(try decoded(run.reopen()), expected)
            let saved = try DocsCapture.snapshot(run.reopen())
            let value = saved.rich.attribute(.link, at: prefix.utf16.count, effectiveRange: nil)
            let url = try XCTUnwrap((value as? URL) ?? (value as? String).flatMap(URL.init(string:)))
            XCTAssertEqual(DocsDayLink.day(url), TextNoteDay(date))
            XCTAssertThrowsError(try current.commit(.date(date)))
        }
    }

    @MainActor
    func testNamedCardAndGroupRoutes() async throws {
        for command in ["/card", "/group"] {
            try await mounted(try seed()) { run, body in
                let picker = try await open(command, run: run, body: body)
                let start = run.events.count
                try picker.insertGroup(named: "Named")
                let note = try await verify(run, body, since: start, expected: prefix + "Named\n\n" + suffix)
                let index = TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks)
                let row = index.index(at: self.prefix.utf16.count)
                let target = index.blocks[row]
                XCTAssertEqual(target.kind, command == "/card" ? .page : .section)
                XCTAssertEqual(target.card != nil, command == "/card")
                if command == "/card" {
                    let continuation = index.end(of: row)
                    guard index.blocks.indices.contains(continuation) else { return XCTFail("Missing parent continuation") }
                    XCTAssertEqual(run.target, index.blocks[continuation].id)
                } else {
                    XCTAssertEqual(run.target, target.id)
                }
            }
        }
    }

    @MainActor
    func testToggleAfterResponderLossAndEarlyFlush() async throws {
        try await mounted(try seed(), secondary: true, classic: true) { run, body in
            let picker = try await open("/toggle", run: run, body: body, singleInput: true)
            let form = try await sheet(in: body, run: run)
            let title = try enterTitle("Topic", in: form)
            XCTAssertFalse(body.isFirstResponder)
            XCTAssertEqual(try run.reopen().richBodyPlainText, prefix + "/toggle" + suffix)
            let start = run.events.count
            try picker.insertGroup(named: title)
            let note = try await verify(run, body, since: start, expected: prefix + "Topic\n\n" + suffix)
            XCTAssertEqual(note.textBlocks?.first(where: { $0.id == run.target })?.kind, .section)
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undo)
            XCTAssertEqual(body.textStorage.string, prefix + "/toggle" + suffix)
            XCTAssertEqual(try run.reopen().textBlocks, picker.request.insertion.source.index.blocks)
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            try await run.waitFor(["reload"], since: redo)
            XCTAssertEqual(body.textStorage.string, note.richBodyPlainText)
            XCTAssertEqual(try run.reopen().textBlocks, note.textBlocks)
        }
    }

    @MainActor
    func testCodeAndFormulaAtEndOfBlankDoc() async throws {
        let cases: [(String, TextBlockContent)] = [("/code", .code(.swift, "let a = 1")), ("/formula", .equation("x^{2}"))]
        for (command, content) in cases {
            try await mounted(VeritasDocument(layoutMode: .textDocument)) { run, body in
                let picker = try await open(command, run: run, body: body)
                XCTAssertEqual(picker.request.option.kind, command == "/code" ? .code : .equation)
                let form = try await sheet(in: body, run: run)
                let window = try XCTUnwrap(run.presentationWindow)
                XCTAssertTrue(form.window === window)
                XCTAssertEqual(form.bounds.width, window.bounds.width, accuracy: 1)
                XCTAssertEqual(form.bounds.height, window.bounds.height, accuracy: 1)
                let field = try XCTUnwrap(descendants(UITextView.self, in: form).first { $0.accessibilityLabel == "Source" })
                XCTAssertTrue(field.becomeFirstResponder())
                field.insertText(content.source)
                let entered = try XCTUnwrap(field.text)
                XCTAssertEqual(entered, content.source)
                let draft: TextBlockContent = command == "/code" ? .code(.swift, entered) : .equation(entered)
                let start = run.events.count
                try picker.commit(.content(draft))
                let note = try await verify(run, body, since: start, expected: content.title + "\n")
                XCTAssertEqual(note.textBlocks?.first?.content, content)
            }
        }
    }

    @MainActor
    func testCancelledTableChooserKeepsPrefixAndRejectsOldResult() async throws {
        try await mounted(try seed(), secondary: true) { run, body in
            let picker = try await open("/table", run: run, body: body)
            let start = run.events.count
            picker.cancel()
            try await run.waitFor(["dismiss"], since: start)
            try await run.waitFor(["menu"], since: start)
            let grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 160, height: 72), rows: 1, columns: 1)
            XCTAssertThrowsError(try picker.commit(.table(grid)))
            let disk = try run.reopen()
            XCTAssertTrue(disk.tables.isEmpty)
            XCTAssertEqual(try decoded(disk), prefix + "/table" + suffix)
            XCTAssertEqual(body.selectedRange, picker.request.insertion.selection)
            XCTAssertFalse(run.events.contains("published"))
        }
    }

    @MainActor
    func testClassicTableInsertionAndReopen() async throws {
        try await mounted(try seed(), secondary: true, classic: true) { run, body in
            let start = run.events.count
            try await select("/3x4", run: run, body: body)
            try await run.waitFor(["published"], since: start)
            let saved = try await verify(run, body, since: start, expected: prefix + suffix, sheet: false)
            XCTAssertEqual(saved.tables.count, 1)
            let table = try XCTUnwrap(saved.tables.first)
            XCTAssertEqual(table.rows, 3)
            XCTAssertEqual(table.columns, 4)
            XCTAssertTrue(table.isAnchored)
            XCTAssertEqual(table.anchorCharIndex, prefix.utf16.count)
        }
    }

    @MainActor
    func testLiveDocsFormulaReturnUndoRedoAndReopen() async throws {
        try await mounted(try seed(), secondary: true) { run, body in
            let start = run.events.count
            try await select("/3x4", run: run, body: body)
            try await run.waitFor(["published"], since: start)
            _ = try await verify(run, body, since: start, expected: prefix + suffix, sheet: false)
            let host = try XCTUnwrap(body.window?.rootViewController?.view)

            @MainActor func ready<T>(_ stage: String, line: UInt = #line, _ find: () -> T?) async throws -> T {
                let deadline = Date().addingTimeInterval(15)
                repeat {
                    host.layoutIfNeeded()
                    if let item = find() { return item }
                    await Task.yield()
                } while Date() < deadline
                return try XCTUnwrap(find(), stage, line: line)
            }

            let cell = try await ready("A1 did not mount") { self.descendants(TableCellUITextView.self, in: host).first }
            XCTAssertTrue(cell.becomeFirstResponder())
            cell.insertText("=")
            XCTAssertEqual(cell.text, "", "The formula trigger must not enter cell storage")
            let field = try await ready("Formula field did not mount") {
                self.descendants(UITextField.self, in: host).first { $0.accessibilityLabel == "Formula source" }
            }
            _ = try await ready("Formula field did not take focus") { field.isFirstResponder ? field : nil }
            XCTAssertEqual(field.text, "=")
            field.insertText("SUM(12,14,18)")
            XCTAssertEqual(field.text, "=SUM(12,14,18)", "First committed input must follow the equals sign")
            _ = try await ready("Live graph did not preview 44") { field.accessibilityHint == "Result 44" ? field : nil }
            let preview = try run.reopen()
            let original = try XCTUnwrap(preview.tables.first)
            XCTAssertEqual(original.cell(row: 0, col: 0).text, "")
            XCTAssertEqual(run.note.tables, [original], "Preview must leave the live grid untouched")

            // Table edits use onSaveDocument. Only a body RTF commit emits "saved".
            // A queued callback alone cannot prove the new grid reached disk.
            @MainActor func persistedTable(since start: Int, line: UInt = #line) async throws -> VeritasTableObject {
                try await run.waitFor(["queued"], since: start, line: line)
                let disk = try run.reopen()
                XCTAssertEqual(disk.tables, run.note.tables, "Persisted grid differs from the editor", line: line)
                XCTAssertEqual(disk.tables.count, 1, line: line)
                let table = try XCTUnwrap(disk.tables.first, line: line)
                XCTAssertEqual(table.id, original.id, line: line)
                return table
            }

            let save = run.events.count
            XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
            let applied = try await persistedTable(since: save)
            XCTAssertEqual(applied.cell(row: 0, col: 0).isFormula, true)
            XCTAssertEqual(applied.cell(row: 0, col: 0).text, "=SUM(12,14,18)")
            XCTAssertEqual(TableCalculation(applied).value(at: TableAddress(0, 0)), .number(44))
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            let undone = try await persistedTable(since: undo)
            XCTAssertEqual(undone, original, "One undo must restore the entire pre-formula grid")
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            let redone = try await persistedTable(since: redo)
            XCTAssertEqual(redone, applied)
        }
    }

    @MainActor
    private func frame(_ id: UUID, run: InsertionRun, body: WordUndoTextView) async throws -> CGRect {
        let probe = try XCTUnwrap(run.probe)
        if probe.frames[id] == nil {
            try await run.waitFor(["layout-\(id)"], since: run.events.count)
        }
        let box = try XCTUnwrap(probe.frames[id])
        run.check(!box.isEmpty && !box.isInfinite, "layout.frame")
        run.mark("frame", "id=\(id) \(probe.geometry(body))")
        return box
    }

    @MainActor
    private func finishFirstCell(in body: WordUndoTextView, run: InsertionRun) async throws {
        let host = try XCTUnwrap(body.window?.rootViewController?.view)
        let deadline = Date().addingTimeInterval(15)
        repeat {
            host.layoutIfNeeded()
            if let cell = descendants(TableCellUITextView.self, in: host).first(where: { $0.isFirstResponder }) {
                run.mark("A1", "focused=true")
                try key(UIKeyCommand.inputEscape, in: cell)
                while cell.window != nil && Date() < deadline { await Task.yield() }
                run.check(cell.window == nil, "cell.dismiss")
                return
            }
            await Task.yield()
        } while Date() < deadline
        run.check(false, "cell.focus")
        throw InsertionRun.Failure.noCallback
    }

    @MainActor
    private func typeAndBlur(_ body: WordUndoTextView, run: InsertionRun) async throws {
        let probe = try XCTUnwrap(run.probe)
        XCTAssertTrue(body.becomeFirstResponder())
        let selection = body.selectedRange
        let before = body.textStorage.string as NSString
        let expected = before.replacingCharacters(in: selection, with: "Z")
        let start = run.events.count
        body.insertText("Z")
        run.check(body.textStorage.string == expected, "nextKey.body")
        run.mark("nextKey", "selection=\(selection) \(probe.geometry(body))")
        XCTAssertTrue(body.resignFirstResponder())
        try await run.waitFor(["saved"], since: start)
        run.check(run.note.richBodyPlainText == expected && body.textStorage.string == expected, "blur.body")
        let saved = try run.reopen()
        run.check(saved.richBodyPlainText == expected, "nextKey.disk")
    }

    /// Modern CL-108 publishes a starter directly. Inspect the actual stored
    /// placement, including the view and address, without manufacturing a ticket.
    @MainActor
    private func directCollection(_ run: InsertionRun, body: WordUndoTextView, since start: Int,
                                  expected: String, layout: CollectionSavedView.Layout,
                                  offset: Int) async throws -> VeritasDocument {
        try await run.waitFor(["published"], since: start)
        let saved = try await verify(run, body, since: start, expected: expected, sheet: false)
        XCTAssertFalse(run.events.dropFirst(start).contains("picker"))
        XCTAssertEqual(saved.collectionReferences.count, 1)
        let link = try XCTUnwrap(saved.collectionReferences.first)
        let item = try await run.store.collections.load(id: link.collectionID)
        let view = try XCTUnwrap(item.views.first { $0.id == link.viewID })
        XCTAssertEqual(view.layout, layout)
        XCTAssertEqual(item.records.count, 3)
        XCTAssertEqual(link.position(in: saved).textIndex, offset)
        XCTAssertEqual(link.position(in: saved).size, .large)
        return saved
    }

    /// Replays the key sequence on one mounted editor. closestPosition is a
    /// UIKit hit-test probe, not a claim about delivery of a physical finger tap.
    @MainActor
    private func belowGrid(_ source: VeritasDocument, at offset: Int, gallery: Bool,
                           throughGap: Bool = false) async throws {
        try await mounted(source, secondary: !gallery, traceInsertion: true) { run, body in
            let probe = try XCTUnwrap(run.probe)
            let first = try await open("/tabl", run: run, body: body, replacement: NSRange(location: offset, length: 0))
            XCTAssertEqual(first.request.option.kind, .table)
            let tableStart = run.events.count
            try first.commit(.table(VeritasTableObject(rect: RectD(x: 0, y: 0, width: 280, height: 132),
                                                       rows: 3, columns: 3)))
            let grid = try await verify(run, body, since: tableStart, expected: source.richBodyPlainText)
            XCTAssertEqual(grid.tables.count, 1)
            let table = try XCTUnwrap(grid.tables.first)
            XCTAssertEqual(table.anchorCharIndex, offset)
            XCTAssertEqual(table.rows, 3)
            XCTAssertEqual(table.columns, 3)
            try await finishFirstCell(in: body, run: run)
            let box = try await frame(table.id, run: run, body: body)
            // Aim half a line below the grid's 10 pt exclusion margin.
            let line = body.caretRect(for: body.endOfDocument)
            let point = CGPoint(x: body.textContainerInset.left + body.textContainer.lineFragmentPadding + 2,
                                y: box.maxY + 10 + line.height / 2)
            run.check(body.bounds.contains(point), "gap.bounds")
            run.mark("belowGrid", "anchor=\(offset) \(probe.geometry(body, point: point))")
            let target = try XCTUnwrap(body.closestPosition(to: point))
            var slot = NSRange(location: body.offset(from: body.beginningOfDocument, to: target), length: 0)
            if body.caretRect(for: target).minY < box.maxY { probe.signal("gap.nearestAboveGrid") }
            run.mark("nearest", "slot=\(slot.location) sameOffset=\(slot.location == offset)")
            XCTAssertTrue(body.becomeFirstResponder())
            let command = gallery ? "/ga" : "/coll"
            let start = run.events.count
            if throughGap {
                run.startAttempt()
                let beforeFocus = run.note
                XCTAssertEqual(body.focusObjectGap?(point), true)
                XCTAssertEqual(body.textStorage.length, 0)
                XCTAssertEqual(run.note, beforeFocus)
                XCTAssertTrue(DocsInsertionProbe.agrees(run.note, with: grid))
                XCTAssertTrue(run.events.dropFirst(start).contains("boundaryHit"))
                XCTAssertFalse(run.events.dropFirst(start).contains("textUndoRecorded"))
                for character in command { body.insertText(String(character)) }
                try await run.waitFor(["menu"], since: start)
                XCTAssertEqual(body.textStorage.string, "\n" + command)
                XCTAssertEqual(body.selectedRange.location, 1 + command.utf16.count)
                try key("\r", in: body)
                slot = NSRange(location: 1, length: 0)
            } else {
                try await select(command, run: run, body: body, replacement: slot,
                                 choice: gallery ? "gallery" : "collection")
            }
            try await run.waitFor(["prepared"], since: start)
            let request = try XCTUnwrap(run.lastRequest)
            XCTAssertEqual(request.option.kind, gallery ? .gallery : .collection)
            let draft = try XCTUnwrap(run.preparedNote)
            let expectedRange = NSRange(location: slot.location, length: command.utf16.count)
            run.check(request.insertion.slash?.range == expectedRange, "second.capture")
            run.check(request.target.offset == slot.location, "second.offset")
            // Report the earliest boundary discrepancy separately from token
            // removal. An empty body can have only one UTF-16 position.
            let queryBox = try XCTUnwrap(request.insertion.slash?.caretRect)
            let during = try XCTUnwrap(request.insertion.anchors[table.id])
            let currentBox = try await frame(table.id, run: run, body: body)
            if queryBox.minY < currentBox.maxY { probe.signal("gap.queryAboveGrid") }
            if throughGap {
                XCTAssertGreaterThanOrEqual(queryBox.minY, currentBox.maxY)
                XCTAssertEqual(during, offset)
                XCTAssertEqual(request.target.index.blocks.first, grid.textBlocks?.first)
            }
            run.mark("boundary", "sameOffset=\(slot.location == offset) shifted=\(during != offset) " +
                     "queryBelow=\(queryBox.minY >= currentBox.maxY) anchor=\(during) caret=\(queryBox)")
            let saved = try await directCollection(run, body: body, since: start,
                                                   expected: throughGap ? "\n" : source.richBodyPlainText,
                                                   layout: gallery ? .gallery : .table, offset: slot.location)
            run.check(saved.tables.map(\.id) == [table.id] && saved.tables.first?.anchorCharIndex == offset, "second.table")
            let link = try XCTUnwrap(saved.collectionReferences.first)
            run.check(link.position(in: saved).textIndex == slot.location, "second.placement")
            let preview = try await frame(link.id, run: run, body: body)
            let held = try await frame(table.id, run: run, body: body)
            run.check(held.maxY <= preview.minY, "second.order")
            if !gallery && !throughGap {
                let font = try XCTUnwrap(body.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
                XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
            }
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undo)
            let reverted = try run.reopen()
            run.check(DocsInsertionProbe.agrees(reverted, with: draft), "undo.snapshot")
            run.check(body.textStorage.string == draft.richBodyPlainText, "undo.live")
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            try await run.waitFor(["reload"], since: redo)
            let replayed = try run.reopen()
            run.check(DocsInsertionProbe.agrees(replayed, with: saved), "redo.snapshot")
            run.check(body.textStorage.string == saved.richBodyPlainText, "redo.live")
            try await typeAndBlur(body, run: run)
        }
    }

    @MainActor
    func testR2TapBelowGridThenGalleryAndCollectionReturnInBothRoles() async throws {
        for gallery in [true, false] {
            try await belowGrid(VeritasDocument(title: "Synthetic", layoutMode: .textDocument),
                                at: 0, gallery: gallery, throughGap: true)
        }
    }

    @MainActor
    func testR2KeyboardGapPasteUndoAndReopen() async throws {
        var note = VeritasDocument(layoutMode: .textDocument)
        note.textBlocks = [TextBlock()]
        note.tables = [.init(rect: RectD(x: 0, y: 0, width: 280, height: 144),
                             placement: .anchored, anchorCharIndex: 0)]
        try await mounted(note, secondary: true) { run, body in
            XCTAssertEqual(body.navigateObjectGap?(true), true)
            XCTAssertNotNil(body.writingCaret)
            XCTAssertEqual(body.navigateObjectGap?(false), true)
            XCTAssertNil(body.writingCaret)
            XCTAssertEqual(body.textStorage.length, 0)
            XCTAssertEqual(body.navigateObjectGap?(true), true)
            let start = run.events.count
            body.insertText("אב😀\nPaste")
            XCTAssertEqual(body.textStorage.string, "\nאב😀\nPaste")
            XCTAssertEqual(run.events.dropFirst(start).filter { $0 == "textUndoRecorded" }.count, 1)
            XCTAssertTrue(body.resignFirstResponder())
            try await run.waitFor(["saved"], since: start)
            let disk = try run.reopen()
            XCTAssertEqual(disk.tables.first?.anchorCharIndex, 0)
            XCTAssertEqual(disk.textBlocks?.first, note.textBlocks?.first)
            XCTAssertEqual(disk.textBlocks?.count, 3)
            XCTAssertTrue(body.becomeFirstResponder())
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: undo)
            XCTAssertEqual(body.textStorage.string, "")
            XCTAssertEqual(try run.reopen().textBlocks, note.textBlocks)
        }
    }

    @MainActor
    func testR2GapPickerCancelPreservesStackAndBeforeTyping() async throws {
        var note = VeritasDocument(layoutMode: .textDocument)
        note.textBlocks = [TextBlock()]
        let rect = RectD(x: 0, y: 0, width: 280, height: 144)
        note.tables = [.init(rect: rect, placement: .anchored, anchorCharIndex: 0),
                       .init(rect: rect, placement: .anchored, anchorCharIndex: 0)]
        try await mounted(note) { run, body in
            XCTAssertEqual(body.navigateObjectGap?(true), true)
            let top = try XCTUnwrap(body.writingCaret?.top)
            let seam = CGPoint(x: 20, y: top + 1)
            let tap = try XCTUnwrap(body.gestureRecognizers?.compactMap { $0 as? DocsGapTap }.first)
            let gap = try XCTUnwrap(tap.resolve?(seam)?.gap)
            XCTAssertTrue(gap.objectPair)
            XCTAssertEqual([gap.left, gap.right], note.tables.map(\.id))
            let start = run.events.count
            try key(TextNoteShortcut.insert.rawValue, in: body, modifiers: [.control, .command])
            try await run.waitFor(["menu"], since: start)
            let field = try await focusedInsertSearch(in: body)
            let down = try XCTUnwrap(field.keyCommands?.first { $0.input == UIKeyCommand.inputDownArrow })
            let row = try XCTUnwrap(TextDocSlashOption.allOptions.firstIndex { $0.kind == .table })
            for _ in 0..<row {
                XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(down.action), to: field, from: down, for: nil))
            }
            XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
            try await run.waitFor(["picker"], since: start)
            _ = try await sheet(in: body, run: run)
            let picker = try XCTUnwrap(run.picker)
            XCTAssertEqual(picker.request.target.rich.string, "\n\n")
            XCTAssertEqual(picker.request.target.offset, 1)
            picker.cancel()
            try await run.waitFor(["dismiss"], since: start)
            XCTAssertFalse(run.events.dropFirst(start).contains("published"))
            XCTAssertEqual(try run.reopen().textBlocks, note.textBlocks)
            XCTAssertEqual(body.textStorage.length, 0)
            XCTAssertTrue(body.becomeFirstResponder())
            XCTAssertEqual(body.focusObjectGap?(CGPoint(x: 20, y: 1)), false)
            XCTAssertNil(body.writingCaret)
            let edit = run.events.count
            body.insertText("a😀")
            XCTAssertTrue(body.resignFirstResponder())
            try await run.waitFor(["saved"], since: edit)
            let disk = try run.reopen()
            XCTAssertEqual(disk.richBodyPlainText, "a😀")
            XCTAssertEqual(disk.tables.compactMap(\.anchorCharIndex), [3, 3])
        }
    }

    @MainActor
    func testR2ReturnUsesLeadingLayoutOrPageWithoutArrows() async throws {
        for (query, id) in [("/co", "collection"), ("/collection", "collection"), ("/kan", "kanban"),
                            ("/tab", "table"), ("/page", "page"), ("/page c", "card")] {
            try await mounted(try seed()) { run, body in
                if id == "collection" || id == "kanban" {
                    let start = run.events.count
                    try await select(query, run: run, body: body)
                    _ = try await directCollection(run, body: body, since: start, expected: prefix + suffix,
                                                   layout: id == "kanban" ? .kanban : .table, offset: prefix.utf16.count)
                    XCTAssertEqual(run.lastRequest?.option.id, id, query)
                    XCTAssertTrue(try XCTUnwrap(run.preparedNote).richBodyPlainText.contains(query))
                    return
                }
                let picker = try await open(query, run: run, body: body)
                XCTAssertEqual(picker.request.option.id, id, query)
                XCTAssertTrue(body.textStorage.string.contains(query))
                XCTAssertFalse(run.events.contains("published"))
            }
        }
    }

    @MainActor
    func testR0TableThenGalleryFromMeasuredGapInEmptyBody() async throws {
        try await belowGrid(VeritasDocument(title: "Synthetic", layoutMode: .textDocument), at: 0, gallery: true)
    }

    @MainActor
    func testR0TableThenCollectionAmongStyledRepeatedRowsInSecondary() async throws {
        let rich = NSMutableAttributedString(string: prefix + "\n\n" + suffix,
                                            attributes: [.font: UIFont.systemFont(ofSize: 16)])
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 24), range: NSRange(location: 0, length: 7))
        var note = VeritasDocument(layoutMode: .textDocument)
        note.textBlocks = TextBlockIndex(rich.string).blocks
        try await belowGrid(TextBlockRTF.saving(rich, into: note), at: prefix.utf16.count, gallery: false)
    }

    @MainActor
    func testModernWhiteboardShortcutPublishesOnePrivateBoardWithoutPicker() async throws {
        try await mounted(try seed(), secondary: true, traceInsertion: true) { run, body in
            let start = run.events.count
            try await select("/white", run: run, body: body)
            try await run.waitFor(["published"], since: start)
            let saved = try await verify(run, body, since: start, expected: prefix + "\n" + suffix, sheet: false)
            let boards = try XCTUnwrap(saved.docsPrivateBoards)
            XCTAssertEqual(boards.count, 1)
            let id = try XCTUnwrap(boards.first?.id)
            // The board is represented by its block identity, never a printed label.
            XCTAssertEqual(saved.textBlocks?.dropFirst(2).first?.content, .whiteboard(id))
            XCTAssertEqual(saved.textBlocks?.filter { $0.content == .whiteboard(id) }.count, 1)
            XCTAssertFalse(run.events.dropFirst(start).contains("picker"))
            XCTAssertFalse(run.events.dropFirst(start).contains("boardPublished"))
        }
    }

    @MainActor
    func testR0WhiteboardCancelThenCreateInDisposableStore() async throws {
        try await mounted(try seed(), secondary: true, traceInsertion: true) { run, body in
            let command = "/" + TextDocSlashOption.boardOptions.id
            let first = try await open(command, run: run, body: body)
            XCTAssertEqual(first.request.option.id, TextDocSlashOption.boardOptions.id)
            XCTAssertEqual(first.request.option.kind, .whiteboard)
            let cancelled = run.events.count
            first.cancel()
            try await run.waitFor(["dismiss"], since: cancelled)
            try await run.waitFor(["menu"], since: cancelled)
            run.check(!run.events.contains("boardPublished") && !run.events.contains("persisted"), "cancel.write")
            XCTAssertEqual(body.textStorage.string, prefix + command + suffix)
            XCTAssertEqual(body.selectedRange, first.request.insertion.selection)
            run.startAttempt()
            let retry = run.events.count
            try key("\r", in: body)
            try await run.waitFor(["picker"], since: retry)
            _ = try await sheet(in: body, run: run)
            let current = try XCTUnwrap(run.picker)
            XCTAssertNotEqual(first.request.id, current.request.id)
            let start = run.events.count
            try current.commit(.board(nil, "Synthetic"))
            let saved = try await verify(run, body, since: start, expected: prefix + "\n" + suffix)
            let boards = (saved.textBlocks ?? []).compactMap { block -> UUID? in
                if case .whiteboard(let id) = block.content { return id }
                return nil
            }
            XCTAssertEqual(boards.count, 1)
            let card = try XCTUnwrap(run.target)
            XCTAssertEqual(saved.textBlocks?.first(where: { $0.id == card })?.content, .whiteboard(try XCTUnwrap(boards.first)))
            _ = try await frame(card, run: run, body: body)
            XCTAssertEqual(saved.docsPrivateBoards?.map(\.id), boards)
            XCTAssertFalse(run.events.contains("boardPublished"))
        }
    }

    @MainActor
    func testR0BreakInRepeatedChildPageBeforeReopening() async throws {
        let text = prefix + "\nRepeat\n\nEnd"
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        let sibling = TextBlock(kind: .page)
        source.textBlocks = [TextBlock(), TextBlock(), TextBlock(), sibling, TextBlock(depth: 1), TextBlock()]
        try await mounted(source, traceInsertion: true) { run, body in
            let picker = try await open("/page", run: run, body: body)
            let pageStart = run.events.count
            try picker.insertGroup(named: "Repeat")
            let parent = try await verify(run, body, since: pageStart, expected: prefix + "Repeat\n\n\nRepeat\n\nEnd")
            let savedIndex = TextBlockIndex(parent.richBodyPlainText, saved: parent.textBlocks)
            let pageRow = savedIndex.index(at: prefix.utf16.count)
            let page = savedIndex.blocks[pageRow].id
            XCTAssertEqual(savedIndex.blocks[pageRow].kind, .page)
            XCTAssertNotEqual(page, sibling.id)
            let next = savedIndex.end(of: pageRow)
            guard savedIndex.blocks.indices.contains(next), pageRow + 1 < next else {
                return XCTFail("Missing child or parent continuation")
            }
            XCTAssertEqual(run.target, savedIndex.blocks[next].id)
            let enter = run.events.count
            run.jump = TextBlockJump(address: .init(noteID: parent.id, blockID: page))
            try await run.waitFor(["jump"], since: enter)
            let slot = NSRange(location: savedIndex.starts[pageRow + 1], length: 0)
            let start = run.events.count
            try await select("/brea", run: run, body: body, replacement: slot)
            try await run.waitFor(["published"], since: start)
            XCTAssertEqual(run.lastRequest?.routePath.last, page)
            let expected = (parent.richBodyPlainText as NSString).replacingCharacters(in: slot, with: "\n")
            let saved = try await verify(run, body, since: start, expected: expected, sheet: false)
            let id = try XCTUnwrap(run.target)
            let index = TextBlockIndex(expected, saved: saved.textBlocks)
            let row = try XCTUnwrap(index.blocks.firstIndex { $0.id == id })
            XCTAssertEqual(index.blocks[row].content, .pageBreak)
            XCTAssertEqual(DocsPageRoute.ancestors(of: row, in: index).map { index.blocks[$0].id }, [page])
            XCTAssertTrue(index.blocks.contains(sibling))
            let box = try await frame(id, run: run, body: body)
            let caret = body.caretRect(for: try XCTUnwrap(body.selectedTextRange).start)
            if caret.minY < box.maxY { run.probe?.signal("break.caretBeforeBottom") }
            run.mark("continuation", "afterBreak=\(caret.minY >= box.maxY) selection=\(body.selectedRange)")
            try await typeAndBlur(body, run: run)
        }
    }

    @MainActor
    private func verifyExport(_ run: InsertionRun, body: WordUndoTextView, excluding token: String) throws {
        let index = try XCTUnwrap(run.liveIndex)
        let snapshot = TextBlockSnapshot(noteID: run.note.id, index: index, rich: body.textStorage,
                                         caret: body.selectedRange.location)
        let source = try XCTUnwrap(DocsExportSource(document: run.note, snapshot: snapshot, route: DocsPageRoute()))
        let output = DocsExportPayload(source: source, options: .init(showTitle: false),
                                       includeSubpages: true, previews: [:])
        for text in [output.text(.plain), output.text(.markdown), output.richText().string] {
            XCTAssertFalse(text.contains(token))
            XCTAssertTrue(text.contains("Heading"))
            XCTAssertTrue(text.contains("End"))
        }
    }

    @MainActor
    func testR1RejectedPassCannotConsumePendingTableOrStealFirstCell() async throws {
        try await mounted(try seed(), secondary: true, traceInsertion: true) { run, body in
            let picker = try await open("/tabl", run: run, body: body)
            let draft = run.note
            let start = run.events.count
            let grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 280, height: 132), rows: 3, columns: 3)
            try picker.commit(.table(grid))
            let committed = run.note
            // Model a render carrying the new nonce and the old binding. No disk rollback.
            run.note = draft
            body.delegate?.textViewDidChange?(body)
            body.delegate?.textViewDidEndEditing?(body)
            try await run.waitFor(["skippedReload"], since: start)
            XCTAssertTrue(run.events.dropFirst(start).contains("rejectedSave"))
            XCTAssertFalse(run.events.dropFirst(start).contains("installed"))
            XCTAssertEqual(body.textStorage.string, draft.richBodyPlainText)
            XCTAssertTrue(DocsInsertionProbe.agrees(try run.reopen(expected: committed), with: committed))
            XCTAssertThrowsError(try picker.commit(.table(grid)))

            run.note = committed
            try await run.waitFor(["reload"], since: start)
            try await run.waitFor(["dismiss"], since: start)
            try await finishFirstCell(in: body, run: run)
            XCTAssertEqual(body.textStorage.string, prefix + suffix)
            XCTAssertEqual(run.liveIndex?.blocks, committed.textBlocks)
            XCTAssertEqual(run.probe?.installedRevision, run.probe?.expectedRevision)
            try verifyExport(run, body: body, excluding: "/tabl")
            for once in ["candidate", "persisted", "published", "installed", "reload"] {
                XCTAssertEqual(run.events.dropFirst(start).filter { $0 == once }.count, 1, once)
            }
            XCTAssertTrue(DocsInsertionProbe.agrees(try run.reopen(expected: committed), with: committed))
            XCTAssertTrue(body.becomeFirstResponder())
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undo)
            XCTAssertEqual(body.textStorage.string, draft.richBodyPlainText)
            XCTAssertTrue(DocsInsertionProbe.agrees(try run.reopen(), with: draft))
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            try await run.waitFor(["reload"], since: redo)
            XCTAssertTrue(DocsInsertionProbe.agrees(try run.reopen(expected: committed), with: committed))
            try await typeAndBlur(body, run: run)
        }
    }

    @MainActor
    func testR1InstallationChecksBodyAnchorsOwnerAndActiveOperation() throws {
        let note = try seed()
        let body = try DocsInsertionBody(note, focus: nil, caret: 0, dark: false, width: 480)
        let id = UUID(), object = UUID()
        let pending = DocsBodyInstallation(operation: id, owner: note.id, revision: 7, body: body, anchors: [object: 3])
        XCTAssertNil(pending.rejection(owner: note.id, revision: 7, data: body.data, plain: body.plain,
                                       blocks: note.textBlocks, anchors: [object: 3]))
        XCTAssertEqual(pending.rejection(owner: UUID(), revision: 7, data: body.data, plain: body.plain,
                                         blocks: note.textBlocks, anchors: [object: 3]), .owner)
        XCTAssertEqual(pending.rejection(owner: note.id, revision: 6, data: body.data, plain: body.plain,
                                         blocks: note.textBlocks, anchors: [object: 3]), .revision)
        XCTAssertEqual(pending.rejection(owner: note.id, revision: 7, data: nil, plain: body.plain,
                                         blocks: note.textBlocks, anchors: [object: 3]), .data)
        XCTAssertEqual(pending.rejection(owner: note.id, revision: 7, data: body.data, plain: "/ga",
                                         blocks: note.textBlocks, anchors: [object: 3]), .plain)
        XCTAssertEqual(pending.rejection(owner: note.id, revision: 7, data: body.data, plain: body.plain,
                                         blocks: TextBlockIndex(body.plain).blocks, anchors: [object: 3]), .blocks)
        XCTAssertEqual(pending.rejection(owner: note.id, revision: 7, data: body.data, plain: body.plain,
                                         blocks: note.textBlocks, anchors: [object: 4]), .anchors)
        XCTAssertFalse(pending.accepts(body.rich, operation: UUID(), active: true))
        XCTAssertFalse(pending.accepts(body.rich, operation: id, active: false))
        XCTAssertFalse(pending.accepts(NSAttributedString(string: "/ga"), operation: id, active: true))
        XCTAssertTrue(pending.accepts(body.rich, operation: id, active: true))
    }

    @MainActor
    func testR1EmptyRTFFallbackKeepsNonemptyDraftAndBlocks() async throws {
        var note = try seed()
        note.richBodyRTFData = try NSAttributedString(string: "").data(from: NSRange(location: 0, length: 0),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let expected = note
        try await mounted(expected) { run, body in
            XCTAssertEqual(body.textStorage.string, expected.richBodyPlainText)
            XCTAssertEqual(run.liveIndex?.blocks, expected.textBlocks)
            XCTAssertEqual(try run.reopen().richBodyRTFData, expected.richBodyRTFData)
        }
    }

    @MainActor
    func testR1BreakNextKeyAndUndoKeepTheLiteralSlash() async throws {
        let text = "Keep /brea 🌊\n"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = TextBlockIndex(text).blocks
        let last = try XCTUnwrap(note.textBlocks?.last)
        try await mounted(note, traceInsertion: true) { run, body in
            let start = run.events.count
            try await select("/brea", run: run, body: body, replacement: NSRange(location: text.utf16.count, length: 0))
            try await run.waitFor(["published"], since: start)
            let saved = try await verify(run, body, since: start, expected: text + "\n", sheet: false)
            XCTAssertEqual(saved.textBlocks?.last, last)
            XCTAssertEqual(body.selectedRange.location, text.utf16.count + 1)
            try await typeAndBlur(body, run: run)
            XCTAssertEqual(try decoded(run.reopen()), text + "\nZ")
            XCTAssertTrue(body.becomeFirstResponder())
            let typing = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["saved"], since: typing)
            XCTAssertEqual(body.textStorage.string, text + "\n")
            let insertion = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: insertion)
            XCTAssertEqual(body.textStorage.string, text + "/brea")
            XCTAssertEqual(try decoded(run.reopen()), text + "/brea")
        }
    }

    @MainActor
    func testR1WidePageUndoesSettingAndQueryTogether() async throws {
        try await mounted(try seed(), traceInsertion: true) { run, body in
            let original = run.note.textPageStyle
            let start = run.events.count
            try await select("/wide", run: run, body: body)
            try await run.waitFor(["published"], since: start)
            let saved = try await verify(run, body, since: start, expected: prefix + suffix, sheet: false)
            XCTAssertEqual(saved.textPageStyle?.wide, true)
            try verifyExport(run, body: body, excluding: "/wide")
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undo)
            XCTAssertEqual(body.textStorage.string, prefix + "/wide" + suffix)
            XCTAssertEqual(try run.reopen().textPageStyle, original)
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            try await run.waitFor(["reload"], since: redo)
            XCTAssertEqual(body.textStorage.string, prefix + suffix)
            XCTAssertEqual(try run.reopen().textPageStyle, saved.textPageStyle)
        }
    }

    @MainActor
    func testR1DelayedMediaAndRevealRequireOriginalPaneRouteAndEdit() {
        let id = UUID(), owner = UUID(), mount = UUID()
        let original = DocsInsertionOrigin(mount: mount, route: DocsPageRoute(), edit: 8, secondary: true)
        let ticket = DocsMediaTicket(operation: id, owner: owner, origin: original, revision: 1)
        let reveal = DocsInsertionReveal(operation: id, owner: owner, revision: 1, origin: original,
                                         target: UUID(), jump: nil)
        XCTAssertTrue(ticket.accepts(presentation: ticket.id, operation: id, owner: owner, origin: original, revision: 1))
        XCTAssertFalse(ticket.accepts(presentation: ticket.id, operation: nil, owner: owner, origin: original, revision: 1))
        XCTAssertFalse(ticket.accepts(presentation: UUID(), operation: id, owner: owner, origin: original, revision: 1))
        XCTAssertFalse(reveal.matches(owner: owner, revision: 2, origin: original))
        XCTAssertFalse(reveal.matches(owner: UUID(), revision: 1, origin: original))
        for changed in [
            DocsInsertionOrigin(mount: UUID(), route: DocsPageRoute(), edit: 8, secondary: true),
            DocsInsertionOrigin(mount: mount, route: DocsPageRoute(path: [UUID()]), edit: 8, secondary: true),
            DocsInsertionOrigin(mount: mount, route: DocsPageRoute(), edit: 9, secondary: true),
            DocsInsertionOrigin(mount: mount, route: DocsPageRoute(), edit: 8, secondary: false)
        ] {
            XCTAssertFalse(ticket.accepts(presentation: ticket.id, operation: id, owner: owner, origin: changed, revision: 1))
            XCTAssertFalse(reveal.matches(owner: owner, revision: 1, origin: changed))
        }
    }

    @MainActor
    func testR1RevealOnlyScrollsToClearTheOccludedPortion() {
        let visible = CGRect(x: 0, y: 100, width: 400, height: 500)
        let keyboard = CGRect(x: 80, y: 380, width: 250, height: 120)
        func delta(_ y: CGFloat, _ height: CGFloat, x: CGFloat = 100) -> CGFloat {
            DocsInsertionReveal.displacement(target: CGRect(x: x, y: y, width: 44, height: height),
                                             visible: visible, keyboard: keyboard)
        }
        XCTAssertEqual(delta(150, 40), 0)
        XCTAssertEqual(delta(360, 40), 20)
        XCTAssertEqual(delta(460, 40), -40)
        XCTAssertEqual(delta(420, 40, x: 8), 0)
        XCTAssertEqual(delta(610, 60), 70)
        XCTAssertEqual(delta(50, 60), -50)
        XCTAssertEqual(delta(800, 900), 700)
    }

    @MainActor
    func testPhase1HistoryKeepsNewestMixedSuffixWithinBothLimits() {
        let sources: [TextDocUndoSource] = [.document, .text, .document, .text]
        let kept = DocsHistoryWindow(sources, documents: [7, 4], text: [2, 3], limit: 4, budget: 9)
        XCTAssertEqual(kept.timeline, [.text, .document, .text])
        XCTAssertEqual(kept.documents, 1)
        XCTAssertEqual(kept.text, 2)
        let trimmed = DocsHistoryWindow(sources, documents: [4], text: [2, 3], limit: 2, budget: 30)
        XCTAssertEqual(trimmed.timeline, [.document, .text])
        let large = DocsHistoryWindow(sources, documents: [7, 4], text: [2, 30], limit: 2, budget: 9)
        XCTAssertEqual(large.timeline, [.text])
    }

    @MainActor
    func testPhase1TableAndTypingBranchPreservesDocumentOrder() async throws {
        try await mounted(try seed(), classic: true) { run, body in
            let start = run.events.count
            try await select("/3x4", run: run, body: body)
            try await run.waitFor(["published"], since: start)
            let saved = try await verify(run, body, since: start, expected: prefix + suffix, sheet: false)
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undo)
            XCTAssertTrue(run.note.tables.isEmpty)
            XCTAssertEqual(body.textStorage.string, prefix + "/3x4" + suffix)
            let redo = run.events.count
            try key("z", in: body, modifiers: [.command, .shift])
            try await run.waitFor(["reload"], since: redo)
            XCTAssertEqual(run.note.tables, saved.tables)
            XCTAssertTrue(body.becomeFirstResponder())
            body.selectedRange = NSRange(location: 0, length: 0)
            body.insertText("Paste A")
            try key("z", in: body, modifiers: .command)
            XCTAssertEqual(body.textStorage.string, prefix + suffix)
            body.insertText("Branch B")
            try key("z", in: body, modifiers: [.command, .shift])
            XCTAssertEqual(body.textStorage.string, "Branch B" + prefix + suffix)
            XCTAssertEqual(run.note.tables.map(\.id), saved.tables.map(\.id))
        }
    }

    @MainActor
    func testTablePickerAndDirectDimensions() async throws {
        for command in ["/table", "/3x4", "/1x1", "/9x9"] {
            try await mounted(try seed()) { run, body in
                let start = run.events.count
                if command == "/table" {
                    let picker = try await open(command, run: run, body: body)
                    XCTAssertEqual(picker.request.option.kind, .table)
                    let grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 280, height: 144), rows: 3, columns: 4)
                    try picker.commit(.table(grid))
                } else {
                    try await select(command, run: run, body: body)
                    try await run.waitFor(["published"], since: start)
                }
                let note = try await verify(run, body, since: start, expected: prefix + suffix, sheet: command == "/table")
                XCTAssertEqual(note.tables.count, 1)
                let table = try XCTUnwrap(note.tables.first)
                XCTAssertEqual(table.anchorCharIndex, prefix.utf16.count)
                let size = command == "/1x1" ? 1 : (command == "/9x9" ? 9 : nil)
                XCTAssertEqual(table.rows, size ?? 3)
                XCTAssertEqual(table.columns, size ?? 4)
                XCTAssertTrue(table.isAnchored)
                XCTAssertEqual(note.textBlocks?.count, TextBlockIndex(prefix + suffix).blocks.count)
            }
        }
    }

    @MainActor
    func testCreateCollectionInEveryLayoutAndUndoOnlyThePlacement() async throws {
        for (command, layout) in [("/collection", CollectionSavedView.Layout.table),
                                  ("/gallery", .gallery), ("/kanban", .kanban)] {
            print("[CL-96] modern start \(command)")
            try await mounted(try seed(), secondary: layout == .kanban) { run, body in
                let start = run.events.count
                try await select(command, run: run, body: body)
                let saved = try await directCollection(run, body: body, since: start, expected: prefix + suffix,
                                                       layout: layout, offset: prefix.utf16.count)
                let link = try XCTUnwrap(saved.collectionReferences.first)
                print("[CL-96] placement verified \(command)")
                let original = try await run.store.collections.load(id: link.collectionID)
                let undo = run.events.count
                print("[CL-96] undo \(command)")
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["reload"], since: undo)
                XCTAssertTrue(try run.reopen().collectionReferences.isEmpty)
                let shared = try await run.store.collections.load(id: link.collectionID)
                XCTAssertEqual(shared.revision, original.revision)
                print("[CL-96] redo \(command)")
                let redo = run.events.count
                try key("z", in: body, modifiers: [.command, .shift])
                try await run.waitFor(["reload"], since: redo)
                XCTAssertEqual(try run.reopen().collectionReferences, saved.collectionReferences)
            }
            print("[CL-96] classic start \(command)")
            // Classic retains the staged setup and picker path.
            try await mounted(try seed(), secondary: layout == .kanban, classic: true) { run, body in
                let picker = try await open(command, run: run, body: body)
                XCTAssertEqual(picker.request.option.layout ?? .table, layout)
                let draft = try DocsCollectionPlacement.starter("Plans", layout: layout)
                let ticket = DocsCollectionPlacement(note: picker.request.target.noteID, item: draft,
                                                     view: try XCTUnwrap(draft.views.first))
                let staged = try await ticket.stage(draft, in: run.store, check: picker.checkCollection)
                let start = run.events.count
                try await ticket.publish(in: run.store, revision: staged.revision, note: run.note.id) {
                    try picker.commit(.collection($0))
                }
                let disk = try await verify(run, body, since: start, expected: prefix + suffix)
                XCTAssertEqual(disk.collectionReferences, [ticket.reference(at: prefix.utf16.count)])
                let undo = run.events.count
                print("[CL-96] undo \(command)")
                try key("z", in: body, modifiers: .command)
                try await run.waitFor(["reload"], since: undo)
                XCTAssertTrue(try run.reopen().collectionReferences.isEmpty)
                let shared = try await run.store.collections.load(id: staged.id)
                XCTAssertEqual(shared.revision, staged.revision)
                print("[CL-96] redo \(command)")
                let redo = run.events.count
                try key("z", in: body, modifiers: [.command, .shift])
                try await run.waitFor(["reload"], since: redo)
                XCTAssertEqual(try run.reopen().collectionReferences, disk.collectionReferences)
            }
        }
    }

    @MainActor
    func testEmptyAndPopulatedCollectionPickers() async throws {
        for command in ["/collection", "/gallery"] {
            try await mounted(try seed(), secondary: command == "/gallery", classic: true) { run, body in
                let picker = try await open(command, run: run, body: body)
                XCTAssertEqual(picker.request.option.kind, command == "/gallery" ? .gallery : .collection)
                let listings = try await run.store.collections.list()
                XCTAssertTrue(listings.isEmpty)
                XCTAssertTrue(run.note.collectionReferences.isEmpty)
                XCTAssertNil(run.candidateNote)
                run.mark("emptyStore")
                let item = try await run.store.collections.create(
                    VeritasCollection(name: "Synthetic", views: [.init(), .init(name: "Gallery", layout: .gallery)]))
                if command == "/gallery" {
                    do {
                        try await picker.insertView(item.views[0], from: item.id)
                        XCTFail("A table view cannot satisfy Gallery")
                    } catch CollectionPlacementError.stale {
                        XCTAssertFalse(run.events.contains("published"))
                    }
                }
                let views = picker.compatibleViews(in: item)
                XCTAssertEqual(views.count, command == "/gallery" ? 1 : 2)
                let view = try XCTUnwrap(views.first)
                XCTAssertEqual(view.layout, command == "/gallery" ? .gallery : .table)
                let start = run.events.count
                try await picker.insertView(view, from: item.id)
                let note = try await verify(run, body, since: start, expected: prefix + suffix)
                XCTAssertEqual(note.collectionReferences.count, 1)
                let link = try XCTUnwrap(note.collectionReferences.first)
                XCTAssertEqual(link.collectionID, item.id)
                XCTAssertEqual(link.viewID, view.id)
                XCTAssertEqual(link.position(in: note).textIndex, prefix.utf16.count)
            }
        }
    }

    @MainActor
    func testStalePickerCannotPublishAfterSelectionChange() async throws {
        let initial = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Replace")
        try await mounted(initial) { run, body in
            let picker = try await open("/page", run: run, body: body,
                                        replacement: NSRange(location: 0, length: 7), singleInput: true)
            XCTAssertEqual(body.textStorage.string, "/page")
            body.selectedRange = NSRange(location: 0, length: 0)
            XCTAssertThrowsError(try picker.insertGroup(named: "Stale"))
            XCTAssertFalse(run.events.contains("published"))
            XCTAssertNil(run.candidateNote)
            XCTAssertEqual(try run.reopen().richBodyPlainText, "/page")
        }
    }

    @MainActor
    func testPickerRejectsChangedBindingBeforeTextKitReload() async throws {
        try await mounted(try seed()) { run, body in
            let picker = try await open("/page", run: run, body: body)
            var replacement = run.note
            let rich = NSAttributedString(string: prefix + "External" + suffix)
            replacement = try TextBlockRTF.saving(rich, into: replacement)
            run.note = replacement
            XCTAssertThrowsError(try picker.insertGroup(named: "Late"))
            XCTAssertNil(run.candidateNote)
            XCTAssertEqual(run.note, replacement)
        }
    }

    @MainActor
    func testLatePageCompletionAfterNoteSwitch() async throws {
        try await mounted(try seed()) { run, body in
            let picker = try await open("/page", run: run, body: body)
            let original = try run.reopen()
            let replacement = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Replacement")
            try run.store.saveDocument(replacement)
            run.note = replacement
            XCTAssertThrowsError(try picker.insertGroup(named: "Late"))
            XCTAssertNil(run.candidateNote)
            XCTAssertEqual(run.note, replacement)
            XCTAssertEqual(try run.reopen().richBodyPlainText, replacement.richBodyPlainText)
            XCTAssertEqual(try run.store.loadDocument(id: original.id).richBodyPlainText, prefix + "/page" + suffix)
        }
    }

    @MainActor
    func testInsertSearchReturnUsesLatestArrowAndCapturedCaret() async throws {
        try await mounted(try seed(), secondary: true) { run, body in
            body.selectedRange = NSRange(location: prefix.utf16.count, length: 0)
            let start = run.events.count
            try key(TextNoteShortcut.insert.rawValue, in: body, modifiers: [.control, .command])
            try await run.waitFor(["menu"], since: start)
            let field = try await focusedInsertSearch(in: body)
            let down = try XCTUnwrap(field.keyCommands?.first { $0.input == UIKeyCommand.inputDownArrow })
            let row = try XCTUnwrap(TextDocSlashOption.allOptions.firstIndex { $0.kind == .table })
            for _ in 0..<row {
                XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(down.action), to: field, from: down, for: nil))
            }
            XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
            try await run.waitFor(["picker"], since: start)
            let picker = try XCTUnwrap(run.picker)
            XCTAssertEqual(picker.request.option.kind, .table)
            XCTAssertEqual(picker.request.target.offset, prefix.utf16.count)
            XCTAssertFalse(run.events.dropFirst(start).contains("reload"))
            XCTAssertFalse(run.events.dropFirst(start).contains("saved"))
            XCTAssertEqual(run.note.richBodyPlainText, prefix + suffix)
        }
    }

    @MainActor
    func testCancelPreservesQueryAndRejectsDismissedPicker() async throws {
        try await mounted(try seed()) { run, body in
            let picker = try await open("/page", run: run, body: body)
            let title = try XCTUnwrap(picker.request.titleFocus.field)
            XCTAssertTrue(title.isFirstResponder)
            let before = run.events.count
            picker.cancel()
            XCTAssertFalse(title.isFirstResponder)
            try await run.waitFor(["dismiss"], since: before)
            try await run.waitFor(["menu"], since: before)
            XCTAssertTrue(body.isFirstResponder)
            XCTAssertTrue(body.isSlashMenuOpen)
            XCTAssertThrowsError(try picker.insertGroup(named: "Late"))
            XCTAssertEqual(body.selectedRange, picker.request.insertion.selection)
            XCTAssertEqual(body.textStorage.string, prefix + "/page" + suffix)
            XCTAssertEqual(try decoded(run.reopen()), body.textStorage.string)
            XCTAssertFalse(run.events.contains("published"))
        }
    }

    @MainActor
    func testInlineCardReturnCommitsTitleAndReleasesField() async throws {
        try await mounted(try seed()) { run, body in
            let picker = try await open("/card", run: run, body: body)
            let title = try XCTUnwrap(picker.request.titleFocus.field)
            XCTAssertTrue(title.isFirstResponder)
            title.text = "Trip"
            title.sendActions(for: .editingChanged)
            let start = run.events.count
            XCTAssertEqual(title.delegate?.textFieldShouldReturn?(title), false)
            let saved = try await verify(run, body, since: start, expected: prefix + "Trip\n\n" + suffix)
            let index = TextBlockIndex(saved.richBodyPlainText, saved: saved.textBlocks)
            let row = index.index(at: prefix.utf16.count)
            XCTAssertEqual(index.blocks[row].kind, .page)
            XCTAssertNotNil(index.blocks[row].card)
            let continuation = index.end(of: row)
            guard index.blocks.indices.contains(continuation) else { return XCTFail("Missing parent continuation") }
            XCTAssertEqual(run.target, index.blocks[continuation].id)
            XCTAssertFalse(title.isFirstResponder)
            XCTAssertTrue(body.isFirstResponder)
        }
    }

    @MainActor
    func testInlineEscapeRestoresToggleAndCancelRespectsOtherPane() async throws {
        try await mounted(try seed(), secondary: true) { run, body in
            let picker = try await open("/toggle", run: run, body: body)
            let title = try XCTUnwrap(picker.request.titleFocus.field)
            let escape = try XCTUnwrap(title.keyCommands?.first { $0.input == UIKeyCommand.inputEscape })
            let start = run.events.count
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(escape.action), to: title, from: escape, for: nil))
            try await run.waitFor(["dismiss"], since: start)
            try await run.waitFor(["menu"], since: start)
            XCTAssertTrue(body.isFirstResponder)
            XCTAssertEqual(body.selectedRange, picker.request.insertion.selection)
            let retry = run.events.count
            try key("\r", in: body)
            try await run.waitFor(["picker"], since: retry)
            let current = try XCTUnwrap(run.picker)
            let host = try XCTUnwrap(body.window?.rootViewController?.view)
            let other = try XCTUnwrap(descendants(WordUndoTextView.self, in: host).first { $0 !== body })
            XCTAssertTrue(other.becomeFirstResponder())
            let cancel = run.events.count
            current.cancel()
            try await run.waitFor(["dismiss"], since: cancel)
            XCTAssertTrue(other.isFirstResponder)
            XCTAssertFalse(body.isSlashMenuOpen)
            XCTAssertEqual(try run.reopen().richBodyPlainText, prefix + "/toggle" + suffix)
            XCTAssertFalse(run.events.contains("published"))
        }
    }

    @MainActor
    func testFailedPageWriteKeepsQueryAndAllowsSingleRetry() async throws {
        try await mounted(try seed()) { run, body in
            let picker = try await open("/page", run: run, body: body)
            let prior = try run.reopen()
            let url = run.store.noteURL(for: prior.id)
            let backup = url.appendingPathExtension("prior")
            let files = FileManager.default
            // Only this fixture's temporary note path is obstructed.
            try files.moveItem(at: url, to: backup)
            try files.createDirectory(at: url, withIntermediateDirectories: false)
            try Data([1]).write(to: url.appendingPathComponent("occupied"))
            XCTAssertThrowsError(try picker.insertGroup(named: "Retry"))
            XCTAssertFalse(run.events.contains("published"))
            XCTAssertEqual(run.note.richBodyPlainText, prior.richBodyPlainText)
            XCTAssertEqual(body.selectedRange, picker.request.insertion.selection)
            XCTAssertEqual(body.textStorage.string, prefix + "/page" + suffix)
            try files.removeItem(at: url)
            try files.moveItem(at: backup, to: url)
            let start = run.events.count
            try picker.insertGroup(named: "Retry")
            _ = try await verify(run, body, since: start, expected: prefix + "Retry\n\n" + suffix)
            let undo = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undo)
            XCTAssertEqual(body.textStorage.string, prior.richBodyPlainText)
            XCTAssertEqual(try run.reopen().textBlocks, prior.textBlocks)
        }
    }

    @MainActor
    func testInsertShortcutUsesCapturedCaretWithoutSlash() async throws {
        try await mounted(try seed()) { run, body in
            body.selectedRange = NSRange(location: prefix.utf16.count, length: 0)
            let start = run.events.count
            try key(TextNoteShortcut.insert.rawValue, in: body, modifiers: [.control, .command])
            try await run.waitFor(["menu"], since: start)
            // A focus transfer to the search field must not rewrite clean RTF.
            XCTAssertFalse(run.events.dropFirst(start).contains("saved"))
            XCTAssertFalse(run.events.dropFirst(start).contains("reload"))
            // Table precedes all capability-dependent rows in the unfiltered catalogue.
            let row = try XCTUnwrap(TextDocSlashOption.allOptions.firstIndex { $0.kind == .table })
            let field = try await focusedInsertSearch(in: body)
            let down = try XCTUnwrap(field.keyCommands?.first { $0.input == UIKeyCommand.inputDownArrow })
            for _ in 0..<row {
                XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(down.action), to: field, from: down, for: nil))
            }
            XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
            try await run.waitFor(["picker"], since: start)
            _ = try await sheet(in: body, run: run)
            let picker = try XCTUnwrap(run.picker)
            XCTAssertNil(picker.request.insertion.slash)
            XCTAssertEqual(picker.request.option.kind, .table)
            let insert = run.events.count
            let grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 280, height: 144), rows: 2, columns: 2)
            try picker.commit(.table(grid))
            try await run.waitFor(["dismiss"], since: insert)
            XCTAssertEqual(body.textStorage.string, prefix + suffix)
            let disk = try run.reopen()
            XCTAssertEqual(try decoded(disk), prefix + suffix)
            XCTAssertEqual(disk.tables.count, 1)
            XCTAssertEqual(disk.tables.first?.anchorCharIndex, prefix.utf16.count)
        }
    }

    // 8P.1 / P03 / R02: Cancelling /sketch must preserve the slash query, caret, and disk bytes.
    @MainActor
    func testSketchSlashCancelPreservesQueryAndNoDiskWrite() async throws {
        for secondary in [false, true] {
            try await mounted(try seed(), secondary: secondary) { run, body in
                let start = run.events.count
                try await select("/sketch", run: run, body: body)
                try await run.waitFor(["prepared"], since: start)
                let req = try XCTUnwrap(run.lastRequest)
                XCTAssertEqual(req.option.kind, .sketch)
                XCTAssertEqual(req.insertion.slash?.query, "sketch")
                XCTAssertNotNil(req.blockID)
                XCTAssertTrue(req.routePath.isEmpty)
                XCTAssertEqual(body.textStorage.string, prefix + "/sketch" + suffix)
                XCTAssertEqual(try run.reopen().richBodyPlainText, prefix + "/sketch" + suffix)
                XCTAssertTrue((try run.reopen().docsSketches ?? []).isEmpty)
                XCTAssertFalse(run.events.dropFirst(start).contains("candidate"))
                XCTAssertFalse(run.events.dropFirst(start).contains("published"))

                let host = try XCTUnwrap(body.window?.rootViewController)
                let deadline = Date().addingTimeInterval(15)
                while host.presentedViewController == nil && Date() < deadline {
                    await Task.yield()
                }
                let presented = try XCTUnwrap(host.presentedViewController, "DocsSketchSheet did not present")
                let dismissStart = run.events.count
                presented.dismiss(animated: true)
                try await run.waitFor(["dismiss"], since: dismissStart)
                let after = try run.reopen()
                XCTAssertEqual(body.textStorage.string, prefix + "/sketch" + suffix)
                XCTAssertEqual(try decoded(after), prefix + "/sketch" + suffix)
                XCTAssertEqual(body.selectedRange, req.insertion.selection)
                XCTAssertTrue((after.docsSketches ?? []).isEmpty)
                XCTAssertFalse(run.events.dropFirst(start).contains("published"))
            }
        }
    }

    // 8P.1 / P03 / R02: Cancelling /file must preserve the slash query, caret, and disk bytes.
    @MainActor
    func testFileSlashCancelPreservesQueryAndNoDiskWrite() async throws {
        for secondary in [false, true] {
            try await mounted(try seed(), secondary: secondary) { run, body in
                let start = run.events.count
                try await select("/file", run: run, body: body)
                try await run.waitFor(["prepared"], since: start)
                let req = try XCTUnwrap(run.lastRequest)
                XCTAssertEqual(req.option.kind, .file)
                XCTAssertEqual(req.insertion.slash?.query, "file")
                XCTAssertNotNil(req.blockID)
                XCTAssertTrue(req.routePath.isEmpty)
                XCTAssertEqual(body.textStorage.string, prefix + "/file" + suffix)
                XCTAssertEqual(try run.reopen().richBodyPlainText, prefix + "/file" + suffix)
                XCTAssertTrue((try run.reopen().docsFiles ?? []).isEmpty)
                XCTAssertFalse(run.events.dropFirst(start).contains("candidate"))
                XCTAssertFalse(run.events.dropFirst(start).contains("published"))

                let host = try XCTUnwrap(body.window?.rootViewController)
                let deadline = Date().addingTimeInterval(15)
                while host.presentedViewController == nil && Date() < deadline {
                    await Task.yield()
                }
                let presented = try XCTUnwrap(host.presentedViewController, "fileImporter did not present")
                let dismissStart = run.events.count
                presented.dismiss(animated: true)
                try await run.waitFor(["dismiss"], since: dismissStart)
                let after = try run.reopen()
                XCTAssertEqual(body.textStorage.string, prefix + "/file" + suffix)
                XCTAssertEqual(try decoded(after), prefix + "/file" + suffix)
                XCTAssertEqual(body.selectedRange, req.insertion.selection)
                XCTAssertTrue((after.docsFiles ?? []).isEmpty)
                XCTAssertEqual(run.fileStages.first?.stage, .present)
                try await run.waitFor(["file.resumed"], since: dismissStart)
                XCTAssertEqual(run.fileStages.map(\.stage).filter { $0 == .dismiss }.count, 1)
                XCTAssertTrue(body.isFirstResponder)
                XCTAssertEqual(Set(run.fileStages.map(\.ticket)).count, 1)
                XCTAssertTrue(run.fileStages.allSatisfy { $0.owner == after.id && $0.secondary == secondary })
                XCTAssertFalse(run.events.dropFirst(start).contains("published"))
                let typed = run.events.count
                body.insertText("Hello")
                try await run.waitFor(["saved"], since: typed)
                XCTAssertEqual(try run.reopen().richBodyPlainText, prefix + "/fileHello" + suffix)
                XCTAssertFalse(body.isSlashMenuOpen)
            }
        }
    }

    // 8P.1 / P02 / R02: Pending DocsInsertRequest preserves immutable ownership context without mutating state.
    @MainActor
    func testPhase1FilePickAndReadFailureThroughDelegate() async throws {
        for missing in [false, true] {
            try await mounted(try seed(), secondary: missing) { run, body in
                let url = run.store.rootDirectory.appendingPathComponent("control.txt")
                let bytes = Data("synthetic control".utf8)
                if !missing { try bytes.write(to: url) }
                let start = run.events.count
                try await select("/file", run: run, body: body)
                try await run.waitFor(["file.present"], since: start)
                let host = try XCTUnwrap(body.window?.rootViewController)
                func picker(_ controller: UIViewController) -> UIDocumentPickerViewController? {
                    if let result = controller as? UIDocumentPickerViewController { return result }
                    for child in controller.children {
                        if let result = picker(child) { return result }
                    }
                    return nil
                }
                let deadline = Date().addingTimeInterval(15)
                var candidate: UIDocumentPickerViewController?
                while candidate == nil && Date() < deadline {
                    await Task.yield()
                    if let panel = host.presentedViewController, panel.viewIfLoaded?.window != nil,
                       !panel.isBeingPresented { candidate = picker(panel) }
                }
                let controller = try XCTUnwrap(candidate)
                let delegate = try XCTUnwrap(controller.delegate)
                delegate.documentPicker?(controller, didPickDocumentsAt: [url])
                delegate.documentPicker?(controller, didPickDocumentsAt: [url])
                try await run.waitFor(["file.resumed"], since: start)
                let disk = try run.reopen()
                let files = disk.docsFiles ?? []
                XCTAssertEqual(files.count, missing ? 0 : 1)
                XCTAssertEqual(run.fileStages.filter { $0.stage == .pick }.count, 1)
                XCTAssertEqual(run.fileStages.filter { $0.stage == .dismiss }.count, 1)
                XCTAssertTrue(run.fileStages.contains { $0.stage == (missing ? .failed : .committed) })
                if !missing {
                    let file = try XCTUnwrap(files.first)
                    let saved = run.store.resolveAssetURL(filename: file.assetFilename, noteID: disk.id)
                    XCTAssertEqual(try Data(contentsOf: saved), bytes)
                }
                let token = missing ? "/file" : ""
                XCTAssertEqual(try decoded(disk), prefix + token + suffix)
                XCTAssertTrue(body.isFirstResponder)
                let typing = run.events.count
                body.insertText("Hello")
                try await run.waitFor(["saved"], since: typing)
                XCTAssertEqual(try decoded(run.reopen()), prefix + token + "Hello" + suffix)
            }
        }
    }

    @MainActor
    func testPhase1FileCallbackAndDismissalEachWinOnce() {
        let ticket = DocsMediaTicket(operation: UUID(), owner: UUID(),
            origin: DocsInsertionOrigin(mount: UUID(), route: DocsPageRoute(), edit: 0, secondary: false), revision: 1)
        let stale = DocsFilePresentation(ticket: ticket, selection: NSRange(location: 2, length: 0),
                                         block: nil, keyboard: true, modifiedAt: Date())
        stale.invalidate()
        XCTAssertFalse(stale.claim(ticket.id))
        XCTAssertTrue(stale.dismiss())
        for swipe in [false, true] {
            let session = DocsFilePresentation(ticket: ticket, selection: NSRange(location: 2, length: 0),
                                               block: nil, keyboard: true, modifiedAt: Date())
            XCTAssertFalse(session.claim(UUID()))
            if !swipe {
                XCTAssertTrue(session.claim(ticket.id))
                XCTAssertFalse(session.claim(ticket.id))
            }
            XCTAssertTrue(session.dismiss())
            XCTAssertFalse(session.claim(ticket.id))
            XCTAssertFalse(session.dismiss())
        }
    }

    @MainActor
    func testPendingMediaRequestPreservesImmutableContext() throws {
        let note = try seed()
        let rich = NSMutableAttributedString(string: note.richBodyPlainText)
        let index = TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: prefix.utf16.count)
        let blockID = try XCTUnwrap(index.blocks.last?.id)
        let childID = UUID()
        let insertion = DocsInsertion(source: snapshot, selection: NSRange(location: prefix.utf16.count, length: 0),
                                      slash: nil, revision: 7, y: 120, anchors: [:],
                                      originalBody: (note.richBodyPlainText, note.richBodyRTFData))
        let option = try XCTUnwrap(TextDocSlashOption.allOptions.first { $0.kind == .sketch })
        let request = DocsInsertRequest(insertion: insertion, option: option, target: snapshot,
                                        inlineTitle: false, blockID: blockID, routePath: [childID])
        XCTAssertEqual(request.blockID, blockID)
        XCTAssertEqual(request.routePath, [childID])
        XCTAssertEqual(request.insertion.revision, 7)
        XCTAssertFalse(request.inlineTitle)
    }

    @MainActor
    func testR3ActiveRowTrailingReserveAndReadOnlyClassicStayIsolated() async throws {
        let note = VeritasDocument(title: "Reserve", layoutMode: .textDocument, richBodyPlainText: "First\nSecond")
        try await mounted(note, secondary: false) { _, body in
            XCTAssertGreaterThanOrEqual(body.textContainerInset.right, DocsActiveRowGeometry.trailingReserve)
            XCTAssertEqual(body.textContainerInset.left, 0)
        }
        try await mounted(note, classic: true) { _, body in
            XCTAssertEqual(body.textContainerInset.right, 0)
        }
        XCTAssertEqual(DocsActiveRowGeometry.trailingReserve(columnWidth: 500, zoom: 1.0, enabled: false), 0)
    }

    @MainActor
    func testR3SwipeRecognizerAcceptsInactiveRowWhileAnotherRowIsFocused() async throws {
        let text = "Alpha editing line\nBeta wrapped inactive paragraph that spans cleanly across the writing column\nGamma"
        let note = VeritasDocument(title: "Swipe", layoutMode: .textDocument, richBodyPlainText: text)
        try await mounted(note, secondary: true) { run, body in
            body.selectedRange = NSRange(location: 0, length: 0)
            XCTAssertTrue(body.becomeFirstResponder())
            body.layoutIfNeeded()
            let index = TextBlockIndex(body.textStorage.string)
            let betaStart = index.starts[1]
            let pos = try XCTUnwrap(body.position(from: body.beginningOfDocument, offset: betaStart))
            let rect = body.caretRect(for: pos)
            XCTAssertTrue(DocsBlockSession.maySwipeBlock(
                start: 120, width: max(600, body.bounds.width), velocity: CGPoint(x: -180, y: 0),
                selected: body.selectedRange, marked: body.markedTextRange != nil,
                bodyFocused: body.isFirstResponder, touchedRow: 1, caretRow: 0, enabled: true
            ))
            XCTAssertFalse(DocsBlockSession.maySwipeBlock(
                start: 120, width: max(600, body.bounds.width), velocity: CGPoint(x: -180, y: 0),
                selected: body.selectedRange, marked: body.markedTextRange != nil,
                bodyFocused: body.isFirstResponder, touchedRow: 0, caretRow: 0, enabled: true
            ))
            // Active row swipe band stays valid and never produces negative geometry.
            XCTAssertGreaterThanOrEqual(rect.minY, 0)
            XCTAssertEqual(try run.reopen().richBodyPlainText, text)
        }
    }

    @MainActor
    func testR3DirectDragTeardownPreservesOtherPaneAndIgnoresStaleRelease() {
        let tracker = VeritasFingerModifierTracker.shared
        XCTAssertFalse(tracker.isActivelyResizingElement)
        let first = DocsDirectResizeLocks.acquire()
        XCTAssertTrue(tracker.isActivelyResizingElement)
        let second = DocsDirectResizeLocks.acquire()
        DocsDirectResizeLocks.release(first)
        XCTAssertTrue(tracker.isActivelyResizingElement)
        DocsDirectResizeLocks.release(first)
        XCTAssertTrue(tracker.isActivelyResizingElement)
        DocsDirectResizeLocks.release(second)
        XCTAssertFalse(tracker.isActivelyResizingElement)

        // A late duplicate must not clear a subsequent gesture outside Docs.
        tracker.isActivelyResizingElement = true
        defer { tracker.isActivelyResizingElement = false }
        DocsDirectResizeLocks.release(second)
        XCTAssertTrue(tracker.isActivelyResizingElement)
    }

    @MainActor
    func testR3SelectionModeMountAndCancelRestoreCleanBodyInBothRoles() async throws {
        for secondary in [false, true] {
            let text = "One\nTwo\nThree"
            let note = VeritasDocument(title: "Select", layoutMode: .textDocument, richBodyPlainText: text)
            try await mounted(note, secondary: secondary) { run, body in
                body.selectedRange = NSRange(location: 0, length: 0)
                let start = run.events.count
                XCTAssertEqual(body.onBodyAction?(.select), true)
                let host = try XCTUnwrap(body.window?.rootViewController?.view)
                let deadline = Date().addingTimeInterval(5)
                var mountedSurface: DocsDirectSurface.Surface?
                repeat {
                    await Task.yield()
                    host.layoutIfNeeded()
                    mountedSurface = self.descendants(DocsDirectSurface.Surface.self, in: host).first
                } while mountedSurface == nil && Date() < deadline
                let surface = try XCTUnwrap(mountedSurface)
                let rows = surface.model.rows
                guard rows.count == 3 else { return XCTFail("Expected three selectable rows") }
                XCTAssertEqual(surface.input.selection, [rows[0].id])
                surface.beginRowHold(at: 1)
                XCTAssertTrue(surface.active)
                XCTAssertEqual(surface.input.selection, [rows[0].id])
                surface.stop()
                surface.finishRowHold()
                XCTAssertEqual(surface.input.selection, [rows[0].id])
                surface.beginRowHold(at: 1)
                surface.finishRowHold()
                XCTAssertEqual(surface.input.selection, [rows[0].id, rows[1].id])
                surface.toggleSelection(at: DocsActiveRowGeometry.circleCenter(in: rows[1].rect, zoom: surface.model.zoom))
                XCTAssertEqual(surface.input.selection, [rows[0].id])
                for index in [2, 0, 2] {
                    let point = DocsActiveRowGeometry.circleCenter(in: rows[index].rect, zoom: surface.model.zoom)
                    XCTAssertTrue(surface.hitTest(point, with: nil) === surface)
                    surface.toggleSelection(at: point)
                    if index == 0 { XCTAssertEqual(surface.input.selection, [rows[2].id]) }
                }
                XCTAssertTrue(surface.input.selection.isEmpty)
                // Selecting and dismissing must leave document content and locks untouched.
                XCTAssertFalse(VeritasFingerModifierTracker.shared.isActivelyResizingElement)
                XCTAssertFalse(run.events.dropFirst(start).contains("saved"))
                XCTAssertEqual(body.textStorage.string, text)
                XCTAssertEqual(try run.reopen().richBodyPlainText, text)
            }
        }
    }

    @MainActor
    func testR3TrailingGripAndEditMenuActionsWorkWithKeyboardOpen() async throws {
        let text = "First line\nSecond line"
        let note = VeritasDocument(title: "Grip", layoutMode: .textDocument, richBodyPlainText: text)
        try await mounted(note) { run, body in
            XCTAssertTrue(body.becomeFirstResponder())
            body.selectedRange = NSRange(location: 0, length: 0)
            let names = Set((body.accessibilityCustomActions ?? []).map(\.name))
            for action in DocsBodyAction.allCases {
                XCTAssertTrue(names.contains(action.rawValue), "Missing accessible action \(action.rawValue)")
            }
            // New Cell Block inserts one empty block immediately below the active row and opens the chooser.
            let start = run.events.count
            XCTAssertEqual(body.onBodyAction?(.choose), true)
            try await run.waitFor(["menu"], since: start)
            let field = try await focusedInsertSearch(in: body)
            let escape = try XCTUnwrap(field.keyCommands?.first { $0.input == UIKeyCommand.inputEscape })
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(escape.action), to: field, from: escape, for: nil))
            XCTAssertTrue(body.isFirstResponder)
            XCTAssertEqual(body.textStorage.string, "First line\n\nSecond line")
            let disk = try run.reopen()
            XCTAssertEqual(disk.textBlocks?.count, 3)
            XCTAssertEqual(disk.richBodyPlainText, "First line\n\nSecond line")
            // Single Undo restores original two paragraphs cleanly.
            let undoStart = run.events.count
            try key("z", in: body, modifiers: .command)
            try await run.waitFor(["reload"], since: undoStart)
            XCTAssertEqual(body.textStorage.string, text)
        }
    }
}
