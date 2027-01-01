import XCTest
import Foundation
import DocumentModel
@testable import Veritas

final class DocsPrivateBoardHostedTests: XCTestCase {
    func testRestartingWithinOneSecondDoesNotOverwriteAnExistingTake() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let when = Date(timeIntervalSince1970: 100)
        let first = AudioSyncManager.takeURL(in: directory, record: false, now: when)
        XCTAssertEqual(first.lastPathComponent, "Recording_100.m4a")
        try Data([1]).write(to: first)
        let second = AudioSyncManager.takeURL(in: directory, record: false, now: when)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(second.pathExtension, "m4a")
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
        XCTAssertNotEqual(AudioSyncManager.takeURL(in: directory, record: true, now: when),
                          AudioSyncManager.takeURL(in: directory, record: true, now: when))
    }

    @MainActor func testBoardTakePromotionIsAtomicAndPreservesLegacyTracks() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var board = DocsPrivateBoardRules.makeInitialBoard(title: "Audio")
        let legacy = VeritasAudioTrack(filename: "legacy.m4a")
        let first = VeritasAudioTrack(filename: "Recording_a.m4a")
        let second = VeritasAudioTrack(filename: "Recording_b.m4a")
        board.audioTracks = [legacy, first, second]
        let directory = store.assetDirectory(for: board.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data([1, 2, 3])
        try bytes.write(to: directory.appendingPathComponent(first.filename))
        XCTAssertThrowsError(try DocsRecordSession.prepareBoardAudio(&board, store: store, preserving: [legacy.id]))
        XCTAssertEqual(board.audioTracks, [legacy, first, second])
        try bytes.write(to: directory.appendingPathComponent(second.filename))
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "m4a")
        try Data([9]).write(to: store.globalAssetURL(for: name))
        XCTAssertThrowsError(try DocsRecordSession.prepareBoardAudio(&board, store: store, preserving: [legacy.id]))
        XCTAssertEqual(board.audioTracks, [legacy, first, second])
        try bytes.write(to: store.globalAssetURL(for: name))
        try DocsRecordSession.prepareBoardAudio(&board, store: store, preserving: [legacy.id])
        XCTAssertEqual(board.audioTracks.map(\.filename), [legacy.filename, name, name])
    }

    @MainActor func testSharedFileDoesNotIdentifyPlaybackOwner() {
        let first = UUID(), second = UUID()
        let shared = URL(fileURLWithPath: "/tmp/shared.m4a")
        let target = AudioSyncManager.PlaybackTarget(owner: first, url: shared)
        XCTAssertEqual(target, AudioSyncManager.PlaybackTarget(owner: first, url: shared))
        XCTAssertNotEqual(target, AudioSyncManager.PlaybackTarget(owner: second, url: shared))
        XCTAssertNotEqual(target, AudioSyncManager.PlaybackTarget(owner: first, url: shared.appendingPathExtension("copy")))
        let manager = AudioSyncManager()
        XCTAssertFalse(manager.ownsPlayback(first))
        XCTAssertFalse(manager.ownsPlayback(second))
    }

    func testTakeBelongsToTheExactRecordingDirectory() {
        let folder = URL(fileURLWithPath: "/tmp/note", isDirectory: true)
        let file = folder.appendingPathComponent("Recording_one.m4a")
        XCTAssertTrue(AudioSyncManager.ownsTake(file, in: folder))
        XCTAssertFalse(AudioSyncManager.ownsTake(file, in: URL(fileURLWithPath: "/tmp/note-copy")))
        XCTAssertFalse(AudioSyncManager.ownsTake(file, in: folder.deletingLastPathComponent()))
        XCTAssertFalse(AudioSyncManager.ownsTake(nil, in: folder))
        XCTAssertFalse(AudioSyncManager.ownsTake(URL(string: "https://example.invalid/tmp/note/recording"), in: folder))
    }

    func testRecordingTargetFollowsAnUnchangedTrackAndProtectsSharedFiles() {
        var note = VeritasDocument(title: "Audio", layoutMode: .textDocument)
        let track = VeritasAudioTrack(filename: "Recording_a.m4a")
        let other = VeritasAudioTrack(filename: track.filename)
        let target = DocsAudioTarget(owner: note.id, track: track)
        let directory = URL(fileURLWithPath: "/tmp/board", isDirectory: true)
        let file = directory.appendingPathComponent(track.filename)
        note.audioTracks = [other, track]
        XCTAssertEqual(target.index(in: note), 1)
        XCTAssertFalse(target.removableLocalFile(file, in: note, directory: directory))
        note.audioTracks.removeFirst()
        XCTAssertEqual(target.index(in: note), 0)
        XCTAssertTrue(target.removableLocalFile(file, in: note, directory: directory))
        XCTAssertFalse(target.removableLocalFile(file, in: note, directory: directory.deletingLastPathComponent()))
        note.audioTracks.append(track)
        XCTAssertNil(target.index(in: note))
        note.audioTracks = [track]
        note.audioTracks[0].filename = "Recording_b.m4a"
        XCTAssertNil(target.index(in: note))
        note.audioTracks = [track]
        note.id = UUID()
        XCTAssertNil(target.index(in: note))
    }

    func testBoardPlacementTracksOneExactSourceEvenWithMultipleReferences() {
        let id = UUID()
        var parent = VeritasDocument(title: "Doc", layoutMode: .textDocument)
        let first = TextBlock(content: .whiteboard(id))
        let second = TextBlock(content: .whiteboard(id))
        let source = TextBlockAddress(noteID: parent.id, blockID: first.id)
        parent.textBlocks = [first, second]
        XCTAssertTrue(DocsPrivateBoardStore.hasPlacement(id, at: source, in: parent))
        XCTAssertFalse(DocsPrivateBoardStore.hasPlacement(UUID(), at: source, in: parent))
        parent.textBlocks = [second]
        XCTAssertFalse(DocsPrivateBoardStore.hasPlacement(id, at: source, in: parent))
        parent.textBlocks = [first, first]
        XCTAssertFalse(DocsPrivateBoardStore.hasPlacement(id, at: source, in: parent))
        parent.textBlocks = [first]
        let entry = DocsPrivateBoard(id: id, title: "Board", payloadFilename: "test.json")
        parent.docsPrivateBoards = [entry, entry]
        XCTAssertFalse(DocsPrivateBoardStore.hasPlacement(id, at: source, in: parent))
    }

    @MainActor func testBoardStartPromptRequiresConfirmedEmptiness() {
        XCTAssertEqual(DocsPrivateBoardCard.startPrompt(for: .empty, readOnly: false), "Tap to start whiteboard")
        XCTAssertEqual(DocsPrivateBoardCard.startPrompt(for: .empty, readOnly: true), "Open empty whiteboard")
        XCTAssertNil(DocsPrivateBoardCard.startPrompt(for: nil, readOnly: false))
        XCTAssertNil(DocsPrivateBoardCard.startPrompt(for: .unavailable, readOnly: false))
        XCTAssertNil(DocsPrivateBoardCard.startPrompt(for: .unsupportedSchema(99), readOnly: false))
    }

    @MainActor func testCopiedDocEditsUseTheRemappedBoardAndRejectCrossedDrafts() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try DocsPrivateBoardStore.stageNew(title: "Board", store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument)
        parent.docsPrivateBoards = [original]
        parent.textBlocks = [TextBlock(content: .whiteboard(original.id))]
        var copy = DocsPrivateBoardRules.remappingCopies(in: parent)
        copy.id = UUID()
        let entry = try XCTUnwrap(copy.docsPrivateBoards?.first)
        XCTAssertNotEqual(entry.id, original.id)
        XCTAssertEqual(entry.payloadFilename, original.payloadFilename)
        var edited = try DocsPrivateBoardStore.editorDraft(for: entry, parent: copy, store: store)
        XCTAssertEqual(edited.id, entry.id)
        edited.title = "Only the copy"
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(edited, entry: original, expectedRevision: 1,
                                                               into: parent, store: store))
        let result = try DocsPrivateBoardStore.commit(edited, entry: entry, expectedRevision: 1,
                                                        into: copy, store: store)
        let reopened = try DocsPrivateBoardStore.loadPayload(result.updatedEntry, parentID: copy.id, store: store)
        XCTAssertEqual(reopened.title, "Only the copy")
        XCTAssertEqual(reopened.id, entry.id)
        XCTAssertEqual(try DocsPrivateBoardStore.loadPayload(original, parentID: parent.id, store: store).title, "Board")
        copy.docsPrivateBoards = [entry, entry]
        XCTAssertThrowsError(try DocsPrivateBoardStore.editorDraft(for: entry, parent: copy, store: store))
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(edited, entry: entry, expectedRevision: 1,
                                                               into: copy, store: store))
        var changed = result.updatedEntry
        changed.revision = entry.revision
        copy.docsPrivateBoards = [changed]
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(edited, entry: entry, expectedRevision: 1,
                                                               into: copy, store: store))
        changed.revision = Int.max
        copy.docsPrivateBoards = [changed]
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(edited, entry: changed, expectedRevision: Int.max,
                                                               into: copy, store: store))
    }

    private func makeTempStore() -> (VeritasLibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("veritas-r4-hosted-\(UUID().uuidString)")
        let store = VeritasLibraryStore(rootDirectory: root)
        return (store, root)
    }

    @MainActor
    func testR4StageNewCreatesAssetOnlyWithoutLibraryNoteOrSummary() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try DocsPrivateBoardStore.stageNew(title: "Doc Private", store: store)
        XCTAssertEqual(entry.title, "Doc Private")
        XCTAssertEqual(entry.revision, 1)
        XCTAssertTrue(entry.isSupportedSchema)

        // Zero standalone note file created under Notes/.
        let notePath = store.notesDirectory.appendingPathComponent("\(entry.id.uuidString).veritas.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: notePath.path))
        // Payload exists in Assets/ and decodes as private whiteboard.
        let loaded = try DocsPrivateBoardStore.loadPayload(entry, parentID: UUID(), store: store)
        XCTAssertEqual(loaded.id, entry.id)
        XCTAssertEqual(loaded.layoutMode, .whiteboard)
        XCTAssertEqual(loaded.isPrivateDocBoard, true)
        XCTAssertNil(loaded.subjectId)
    }

    @MainActor
    func testR4LoadPayloadNeverFallsThroughToSameIDLibraryBoard() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let collidingID = UUID()
        // Deliberately save a normal standalone Library whiteboard with the same UUID.
        let standalone = VeritasDocument(id: collidingID, title: "Standalone Same ID", layoutMode: .whiteboard, paperSize: .whiteboard)
        try store.saveDocument(standalone)

        // Private manifest entry points to a missing payload filename.
        let missingEntry = DocsPrivateBoard(id: collidingID, title: "Missing Private", payloadFilename: "does-not-exist.json")
        XCTAssertThrowsError(try DocsPrivateBoardStore.loadPayload(missingEntry, parentID: UUID(), store: store)) { error in
            XCTAssertEqual(error as? DocsPrivateBoardError, .missingPayload)
        }
    }

    @MainActor
    func testR4CommitRejectsStaleRevisionMissingEntryAndFutureSchema() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try DocsPrivateBoardStore.stageNew(title: "Draft", store: store)
        let draft = try DocsPrivateBoardStore.loadPayload(entry, parentID: UUID(), store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument)
        parent.docsPrivateBoards = [entry]

        // Stale expectedRevision rejected.
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(draft, entry: entry, expectedRevision: 99, into: parent, store: store)) { error in
            XCTAssertEqual(error as? DocsPrivateBoardError, .staleRevision)
        }

        // Missing manifest entry rejected.
        let emptyParent = VeritasDocument(title: "Other", layoutMode: .textDocument)
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(draft, entry: entry, expectedRevision: 1, into: emptyParent, store: store)) { error in
            XCTAssertEqual(error as? DocsPrivateBoardError, .missingManifestEntry)
        }

        // Unsupported future schema rejected without overwriting.
        var futureEntry = entry
        futureEntry.schemaVersion = DocsPrivateBoard.currentSchemaVersion + 5
        parent.docsPrivateBoards = [futureEntry]
        XCTAssertThrowsError(try DocsPrivateBoardStore.commit(draft, entry: futureEntry, expectedRevision: 1, into: parent, store: store)) { error in
            XCTAssertEqual(error as? DocsPrivateBoardError, .unsupportedSchema(DocsPrivateBoard.currentSchemaVersion + 5))
        }
    }

    @MainActor
    func testR4CommitIncrementsRevisionAndUpdatesNestedAssetRefs() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let entry = try DocsPrivateBoardStore.stageNew(title: "Diagram", store: store)
        var draft = try DocsPrivateBoardStore.loadPayload(entry, parentID: UUID(), store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument)
        parent.docsPrivateBoards = [entry]

        let nestedBytes = Data("synthetic-image-bytes".utf8)
        let nestedName = try store.importDeduplicatedAssetDataOrThrow(nestedBytes, fileExtension: "png")
        draft.images.append(VeritasImageObject(assetFilename: nestedName, rect: RectD(x: 0, y: 0, width: 100, height: 100)))
        draft.title = "Updated Diagram"

        let previewBytes = Data("synthetic-preview-png".utf8)
        let result = try DocsPrivateBoardStore.commit(
            draft,
            entry: entry,
            expectedRevision: entry.revision,
            into: parent,
            store: store,
            previewData: previewBytes
        )
        XCTAssertEqual(result.updatedEntry.revision, 2)
        XCTAssertEqual(result.updatedEntry.title, "Updated Diagram")
        XCTAssertNotNil(result.updatedEntry.previewFilename)
        let name = try XCTUnwrap(result.updatedEntry.previewFilename)
        XCTAssertEqual(try Data(contentsOf: store.globalAssetURL(for: name)), previewBytes)
        let retained = try DocsPrivateBoardStore.commit(
            draft, entry: result.updatedEntry, expectedRevision: result.updatedEntry.revision,
            into: result.updatedParent, store: store
        )
        XCTAssertEqual(retained.updatedEntry.previewFilename, name)
        let replacement = Data("replacement-preview".utf8)
        let replaced = try DocsPrivateBoardStore.commit(
            draft, entry: retained.updatedEntry, expectedRevision: retained.updatedEntry.revision,
            into: retained.updatedParent, store: store, previewData: replacement
        )
        let updatedName = try XCTUnwrap(replaced.updatedEntry.previewFilename)
        XCTAssertNotEqual(updatedName, name)
        XCTAssertEqual(try Data(contentsOf: store.globalAssetURL(for: updatedName)), replacement)
        let cleared = try DocsPrivateBoardStore.commit(
            draft, entry: replaced.updatedEntry, expectedRevision: replaced.updatedEntry.revision,
            into: replaced.updatedParent, store: store, previewData: Data(), clearPreviewWhenEmpty: true
        )
        XCTAssertNil(cleared.updatedEntry.previewFilename)
        XCTAssertEqual(cleared.updatedParent.docsPrivateBoards, [cleared.updatedEntry])
        XCTAssertEqual(try Data(contentsOf: store.globalAssetURL(for: name)), previewBytes)
        XCTAssertTrue(result.updatedEntry.assetRefs.contains(.init(assetFilename: nestedName)))
        XCTAssertNotEqual(result.updatedEntry.payloadFilename, entry.payloadFilename)

        // Still zero standalone Notes entry.
        let notePath = store.notesDirectory.appendingPathComponent("\(entry.id.uuidString).veritas.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: notePath.path))
    }

    @MainActor
    func testAuditLegacyBoardRemapsNestedFilenameWithoutChangingLiteralTitle() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var board = VeritasDocument(title: "prior.png", layoutMode: .whiteboard)
        board.isPrivateDocBoard = true
        board.images = [VeritasImageObject(assetFilename: "prior.png", rect: RectD(x: 0, y: 0, width: 80, height: 60))]
        let bytes = Data("image".utf8)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let raw = try encoder.encode(board)
        var parent = VeritasDocument(title: "Owner", layoutMode: .textDocument)
        parent.docsPrivateBoards = [DocsPrivateBoard(title: board.title, payloadFilename: "prior.json",
            assetRefs: [.init(assetFilename: "prior.png")])]
        let folder = store.assetDirectory(for: parent.id)
        let manifest = try XCTUnwrap(parent.docsPrivateBoards?.first)
        XCTAssertThrowsError(try DocsExportArchive.checkBoard(manifest, bytes: raw))
        try DocsExportArchive.checkBoard(manifest, bytes: raw, verifiedAssets: ["prior.png": bytes])
        try PDFAndExportManager.installRestoredAssets(["prior.json": raw, "prior.png": bytes],
            into: &parent, assetDirectory: folder, store: store)
        let entry = try XCTUnwrap(parent.docsPrivateBoards?.first)
        let loaded = try DocsPrivateBoardStore.loadPayload(entry, parentID: parent.id, store: store)
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: bytes, fileExtension: "png")
        XCTAssertEqual(loaded.title, "prior.png")
        XCTAssertEqual(loaded.images.first?.assetFilename, name)
        XCTAssertEqual(entry.assetRefs.first?.assetFilename, name)
        XCTAssertEqual(try Data(contentsOf: store.globalAssetURL(for: name)), bytes)
    }

    @MainActor
    func testR4PortableArchiveBundlesAndRemapsPrivateBoardAssets() throws {
        let (store, root) = makeTempStore()
        let (restoreStore, restoreRoot) = makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: restoreRoot)
        }

        let entry = try DocsPrivateBoardStore.stageNew(title: "Archived Board", store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument)
        parent.docsPrivateBoards = [entry]
        parent.textBlocks = [TextBlock(content: .whiteboard(entry.id))]

        let refs = PDFAndExportManager.referencedAssetNames(in: parent)
        XCTAssertTrue(refs.contains(entry.payloadFilename))

        let archive = try PDFAndExportManager.exportVeritasArchive(document: parent, assetDirectory: store.assetDirectory(for: parent.id))
        var (restoredDoc, assets) = try PDFAndExportManager.importVeritasArchive(from: archive)
        XCTAssertNotNil(assets[entry.payloadFilename])

        try PDFAndExportManager.installRestoredAssets(assets, into: &restoredDoc, assetDirectory: restoreStore.assetDirectory(for: restoredDoc.id), store: restoreStore)
        let restoredEntry = try XCTUnwrap(restoredDoc.docsPrivateBoards?.first)
        let loaded = try DocsPrivateBoardStore.loadPayload(restoredEntry, parentID: restoredDoc.id, store: restoreStore)
        XCTAssertEqual(loaded.title, "Archived Board")
        XCTAssertEqual(loaded.isPrivateDocBoard, true)
    }

    @MainActor
    func testR4StandaloneBoardAndLegacyLinkStayCompletelyUnaffected() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        // Three same-title controls: independent standalone, linked standalone, private Doc board.
        let independent = VeritasDocument(title: "Board", layoutMode: .whiteboard, paperSize: .whiteboard)
        let linked = VeritasDocument(title: "Board", layoutMode: .whiteboard, paperSize: .whiteboard)
        try store.saveDocument(independent)
        try store.saveDocument(linked)

        let privateEntry = try DocsPrivateBoardStore.stageNew(title: "Board", store: store)
        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument)
        parent.docsPrivateBoards = [privateEntry]
        parent.textBlocks = [
            TextBlock(content: .whiteboard(linked.id)),
            TextBlock(content: .whiteboard(privateEntry.id)),
        ]
        try store.saveDocument(parent)

        // Notes directory holds only the 2 standalone boards + 1 parent Doc (never the private board).
        let noteFiles = try FileManager.default.contentsOfDirectory(at: store.notesDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".veritas.json") }
            .map { $0.deletingPathExtension().deletingPathExtension().lastPathComponent }
        XCTAssertEqual(Set(noteFiles), Set([independent.id.uuidString, linked.id.uuidString, parent.id.uuidString]))

        // Removing the parent leaves both standalone boards intact and readable.
        try FileManager.default.removeItem(at: store.noteURL(for: parent.id))
        XCTAssertEqual(try store.loadDocument(id: independent.id).title, "Board")
        XCTAssertEqual(try store.loadDocument(id: linked.id).title, "Board")
    }

    @MainActor
    func testR4StoreBlocksDirectLibraryWriteAndRetainsPrivateAssets() throws {
        let (store, root) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let privateBoard = DocsPrivateBoardRules.makeInitialBoard(title: "Private")
        XCTAssertThrowsError(try store.saveDocument(privateBoard)) { error in
            XCTAssertEqual(error as? DocsPrivateBoardError, .libraryWriteBlocked)
        }
        store.scheduleSaveDocument(privateBoard, debounce: 0)
        store.flushPendingSaves(for: privateBoard.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.notesDirectory.appendingPathComponent("\(privateBoard.id.uuidString).veritas.json").path))

        var parent = VeritasDocument(title: "Parent", layoutMode: .textDocument, richBodyPlainText: "Board")
        parent.docsPrivateBoards = [
            DocsPrivateBoard(
                id: privateBoard.id,
                title: "Private",
                payloadFilename: "payload_sha.json",
                previewFilename: "preview_sha.png",
                assetRefs: [.init(assetFilename: "nested_photo.png")]
            )
        ]
        try store.saveDocument(parent)
        let referenced = store.referencedAssetFilenames()
        XCTAssertTrue(referenced.contains("payload_sha.json"))
        XCTAssertTrue(referenced.contains("preview_sha.png"))
        XCTAssertTrue(referenced.contains("nested_photo.png"))
    }
}
