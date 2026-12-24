import XCTest
@testable import DocumentModel

final class CollectionStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }
    private var directory: URL { root.appendingPathComponent("Collections") }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".collection.json")
    }

    private func expectFailure<T>(_ error: CollectionStoreError, _ action: () async throws -> T,
                                  file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await action()
            XCTFail("Expected \(error)", file: file, line: line)
        } catch let actual {
            XCTAssertEqual(actual as? CollectionStoreError, error, file: file, line: line)
        }
    }

    // CL-04. Inject failure after staging partial bytes, before replacement.
    func testReopenFailedReplacementAndSnapshot() async throws {
        let initial = try await store.list()
        XCTAssertTrue(initial.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        var item = try await store.create(VeritasCollection(name: "First"))
        let original = try Data(contentsOf: file(item.id))
        await expectFailure(.alreadyExists(item.id)) { try await store.create(item) }
        let unchanged = try await store.save(item)
        XCTAssertEqual(unchanged, item)
        item.name = "Next"
        let failing = CollectionStore(libraryRoot: root) { data, target in
            try data.prefix(8).write(to: target.deletingLastPathComponent().appendingPathComponent(".staging"))
            throw CocoaError(.fileWriteOutOfSpace)
        }
        do {
            _ = try await failing.save(item)
            XCTFail("Save reported success")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
        let reopened = try await store.load(id: item.id)
        XCTAssertEqual(reopened, unchanged)
        XCTAssertEqual(try Data(contentsOf: file(item.id)), original)
        let saved = try await store.save(item)
        XCTAssertNotEqual(saved.revision, item.revision)
        XCTAssertEqual(saved.createdAt, item.createdAt)
        XCTAssertGreaterThanOrEqual(saved.modifiedAt, item.modifiedAt)
        let copy = try await store.duplicate(id: saved.id, revision: saved.revision, named: "Copy")
        let trashed = try await store.trash(id: saved.id, revision: saved.revision)
        let snapshot = root.appendingPathComponent("Stage")
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: false)
        try await store.forEachBackupFile { name, data in try data.write(to: snapshot.appendingPathComponent(name)) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: snapshot.path).count, 2)
        for expected in [trashed, copy] {
            let url = file(expected.id)
            let data = try Data(contentsOf: snapshot.appendingPathComponent(url.lastPathComponent))
            XCTAssertEqual(data, try Data(contentsOf: url))
            XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: data), expected)
        }
        let restored = try await store.restore(id: trashed.id, revision: trashed.revision)
        XCTAssertEqual(restored.name, "Next")
        XCTAssertNotEqual(restored.id, copy.id)
        let untouched = try await store.load(id: copy.id)
        XCTAssertEqual(untouched, copy)
    }

    // CL-06, CL-07, CL-09
    func testTrashAndRestoreReconnectBothKindsOfLink() async throws {
        let record = CollectionRecord()
        let original = VeritasCollection(name: "Source", records: [record])
        let placement = CollectionReference(collectionID: original.id, viewID: original.views[0].id)
        let target = CollectionRelation(collectionID: original.id, recordID: record.id)
        let missing = try await store.resolve(placement)
        XCTAssertEqual(missing, .missingCollection)
        let item = try await store.create(original)
        let recordLink = try await store.resolve(target)
        XCTAssertEqual(recordLink, .available)
        let missingView = try await store.resolve(CollectionReference(collectionID: item.id, viewID: UUID()))
        let missingRow = try await store.resolve(CollectionRelation(collectionID: item.id, recordID: UUID()))
        XCTAssertEqual(missingView, .missingView)
        XCTAssertEqual(missingRow, .missingRecord)
        let trash = try await store.trash(id: item.id, revision: item.revision)
        XCTAssertNotNil(trash.deletedAt)
        let inTrash = try await store.resolve(placement)
        let rowInTrash = try await store.resolve(target)
        XCTAssertEqual(inTrash, .trashed)
        XCTAssertEqual(rowInTrash, .trashed)
        await expectFailure(.staleRevision(item.id)) { try await store.save(item) }
        await expectFailure(.invalidTrashTransition(item.id)) { try await store.save(trash) }
        await expectFailure(.invalidTrashTransition(item.id)) {
            try await store.trash(id: trash.id, revision: trash.revision)
        }
        await expectFailure(.staleRevision(item.id)) { try await store.restore(id: item.id, revision: item.revision) }
        let restored = try await store.restore(id: trash.id, revision: trash.revision)
        XCTAssertNil(restored.deletedAt)
        XCTAssertEqual(restored.records, item.records)
        await expectFailure(.staleRevision(item.id)) { try await store.save(item) }
        let viewAgain = try await store.resolve(placement)
        let rowAgain = try await store.resolve(target)
        XCTAssertEqual(viewAgain, .available)
        XCTAssertEqual(rowAgain, .available)
    }

    // CL-07. Simulate independent readers of the same library, without timing sleeps.
    func testTwoCompetingWritersOnlyOneCanCommit() async throws {
        let item = try await store.create(VeritasCollection(name: "Initial"))
        let root = self.root
        let winners = try await withThrowingTaskGroup(of: VeritasCollection?.self) { tasks in
            for name in ["First", "Second"] {
                tasks.addTask {
                    var edit = item
                    edit.name = name
                    do {
                        return try await CollectionStore(libraryRoot: root).save(edit)
                    } catch CollectionStoreError.staleRevision(let id) where id == item.id {
                        return nil
                    }
                }
            }
            var saved = [VeritasCollection]()
            for try await result in tasks {
                if let result { saved.append(result) }
            }
            return saved
        }
        let current = try await store.load(id: item.id)
        XCTAssertEqual(winners, [current])
        XCTAssertNotEqual(current.revision, item.revision)
        await expectFailure(.staleRevision(item.id)) { try await store.trash(id: item.id, revision: item.revision) }
        await expectFailure(.staleRevision(item.id)) {
            try await store.duplicate(id: item.id, revision: item.revision, named: "Old")
        }
    }

    // CL-08
    func testInvalidEditsFutureSchemaAndCorruptionCannotReplaceFiles() async throws {
        let valid = try await store.create(VeritasCollection(name: "Valid"))
        var invalid = valid
        invalid.records = [CollectionRecord(values: [UUID(): .text("orphan")])]
        do {
            _ = try await store.save(invalid)
            XCTFail("Invalid field committed")
        } catch CollectionValidationError.invalidValue {}
        let intact = try await store.load(id: valid.id)
        XCTAssertEqual(intact, valid)
        let damaged = try await store.create(VeritasCollection(name: "Damaged"))
        let future = try await store.create(VeritasCollection(name: "Future"))
        let swapped = try await store.create(VeritasCollection(name: "Swapped"))
        let files = [(damaged, Data("{".utf8)), (future, Data(#"{"schemaVersion":99,"other":true}"#.utf8)),
                     (swapped, try Data(contentsOf: file(valid.id)))]
        for (item, data) in files {
            try data.write(to: file(item.id))
            await expectFailure(.alreadyExists(item.id)) { try await store.create(item) }
            do {
                _ = try await store.save(item)
                XCTFail("Rewrote unavailable Collection")
            } catch CollectionValidationError.unsupportedSchema(let version) {
                XCTAssertEqual(item, future)
                XCTAssertEqual(version, 99)
            } catch is DecodingError {
                XCTAssertEqual(item, damaged)
            } catch CollectionStoreError.mismatchedIdentity(let id) {
                XCTAssertEqual(id, swapped.id)
            }
            XCTAssertEqual(try Data(contentsOf: file(item.id)), data)
        }
        let listing = try await store.list()
        XCTAssertEqual(listing.count, 4)
        let failures = listing.compactMap { entry -> String? in
            if case .unavailable(let filename, _) = entry { return filename }
            return nil
        }
        XCTAssertEqual(Set(failures), Set(files.map { file($0.0.id).lastPathComponent }))
        let snapshot = root.appendingPathComponent("Stage")
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: false)
        try await store.forEachBackupFile { name, data in try data.write(to: snapshot.appendingPathComponent(name)) }
        for (item, data) in files {
            XCTAssertEqual(try Data(contentsOf: snapshot.appendingPathComponent(file(item.id).lastPathComponent)), data)
        }
    }

    // CL-04, CL-08
    func testSnapshotFailsOnIoErrorsAndRefusesRedirectedFiles() async throws {
        let item = try await store.create(VeritasCollection(name: "Original"))
        do {
            try await store.forEachBackupFile { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
            XCTFail("Snapshot sink error was ignored")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
        let redirected = UUID()
        try FileManager.default.createSymbolicLink(at: file(redirected), withDestinationURL: file(item.id))
        await expectFailure(.unexpectedFile(file(redirected).lastPathComponent)) {
            try await store.load(id: redirected)
        }
        await expectFailure(.unexpectedFile(file(redirected).lastPathComponent)) {
            try await store.forEachBackupFile { _, _ in }
        }
        let secondRoot = root.appendingPathComponent("Second")
        try FileManager.default.createDirectory(at: secondRoot, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: secondRoot.appendingPathComponent("Collections"),
                                                  withDestinationURL: directory)
        let redirectedStore = CollectionStore(libraryRoot: secondRoot)
        await expectFailure(.unexpectedFile("Collections")) { try await redirectedStore.list() }
        await expectFailure(.unexpectedFile("Collections")) {
            try await redirectedStore.create(VeritasCollection(name: "Other"))
        }
        let untouched = try await store.load(id: item.id)
        XCTAssertEqual(item, untouched)
    }

    // CL-10
    func testLargeCollectionAndUnrelatedFiles() async throws {
        let small = try await store.create(VeritasCollection(name: "Separate"))
        let separate = try Data(contentsOf: file(small.id))
        let field = CollectionField(name: "Index", kind: .number)
        let rows = (0..<5_000).map { CollectionRecord(values: [field.id: .number(Double($0))]) }
        var large = try await store.create(VeritasCollection(name: "Large", fields: [field], records: rows))
        large.records.reverse()
        large.fields[0].name = "Position"
        let saved = try await store.save(large)
        let listing = try await store.list()
        XCTAssertEqual(listing.count, 2)
        XCTAssertTrue(listing.contains { entry in
            guard case .collection(saved.id, "Large", saved.revision, _, nil, 5_000) = entry else { return false }
            return true
        })
        let reopened = try await store.load(id: saved.id)
        XCTAssertEqual(reopened, saved)
        XCTAssertEqual(reopened.records.first, rows.last)
        XCTAssertEqual(try Data(contentsOf: file(small.id)), separate)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Collections"])
    }
}
