import XCTest
@testable import DocumentModel

final class CollectionBackupTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var source: CollectionStore { .init(libraryRoot: root.appendingPathComponent("Source")) }
    private var target: CollectionStore { .init(libraryRoot: root.appendingPathComponent("Target")) }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    // CL-12, CL-13
    func testLegacyBackupAndConflictsNeverReuseOldRevision() async throws {
        let original = try await source.create(VeritasCollection(name: "First"))
        let first = try source.legacyBackupFiles()
        let payload = try JSONEncoder().encode(first)
        let unpacked = try JSONDecoder().decode([String: Data].self, from: payload)
        XCTAssertEqual(target.restoreLegacyBackupFiles(unpacked, policy: .keepLocal).restored, 1)
        let stale = try await target.load(id: original.id)
        XCTAssertNotEqual(stale.revision, original.revision)
        XCTAssertEqual(stale.views, original.views)
        XCTAssertEqual(stale.modifiedAt, original.modifiedAt)
        XCTAssertEqual(target.restoreLegacyBackupFiles(nil, policy: .overwriteLocal).restored, 0)
        XCTAssertEqual(target.restoreLegacyBackupFiles(first, policy: .keepNewer).kept, 1)
        let trash = try await source.trash(id: original.id, revision: original.revision)
        let newer = try source.legacyBackupFiles()
        XCTAssertEqual(target.restoreLegacyBackupFiles(newer, policy: .keepLocal).kept, 1)
        XCTAssertEqual(target.restoreLegacyBackupFiles(newer, policy: .keepNewer).restored, 1)
        let trashed = try await target.load(id: original.id)
        XCTAssertEqual(trashed.deletedAt, trash.deletedAt)
        XCTAssertEqual(target.restoreLegacyBackupFiles(first, policy: .keepNewer).kept, 1)
        XCTAssertEqual(target.restoreLegacyBackupFiles(first, policy: .overwriteLocal).restored, 1)
        let active = try await target.load(id: original.id)
        XCTAssertNil(active.deletedAt)
        XCTAssertNotEqual(active.revision, stale.revision)
        do {
            _ = try await target.save(stale)
            XCTFail("Stale editor survived restore")
        } catch CollectionStoreError.staleRevision(let id) { XCTAssertEqual(id, original.id) }
    }

    // CL-14
    func testUnreadableLocalAndInvalidIncomingAreProtected() async throws {
        let item = try await source.create(VeritasCollection(name: "Source"))
        let valid = try source.legacyBackupFiles()
        let name = try XCTUnwrap(valid.keys.first)
        let data = try XCTUnwrap(valid[name])
        let bad = ["../" + name: data, UUID().uuidString + ".collection.json": data,
                   "future.collection.json": Data(#"{"schemaVersion":999}"#.utf8), "invalid": Data()]
        let result = target.restoreLegacyBackupFiles(bad, policy: .overwriteLocal)
        XCTAssertEqual(result.failed, bad.count)
        XCTAssertNotNil(result.notice)
        let empty = try await target.list()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(target.restoreLegacyBackupFiles(valid, policy: .keepNewer).restored, 1)
        let local = root.appendingPathComponent("Target/Collections/" + name)
        let damaged = Data("unreadable".utf8)
        try damaged.write(to: local)
        _ = try await source.create(VeritasCollection(name: "Independent"))
        let mixed = target.restoreLegacyBackupFiles(try source.legacyBackupFiles(), policy: .overwriteLocal)
        XCTAssertEqual(mixed.failed, 1)
        XCTAssertEqual(mixed.restored, 1)
        XCTAssertEqual(try Data(contentsOf: local), damaged)
        XCTAssertTrue(name.hasPrefix(item.id.uuidString))
    }
}
