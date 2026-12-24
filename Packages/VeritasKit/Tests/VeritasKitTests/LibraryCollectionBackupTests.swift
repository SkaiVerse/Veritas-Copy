import XCTest
import DocumentModel

final class LibraryCollectionBackupTests: XCTestCase {
    // CL-48
    func testBoardAndPageFolderRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = VeritasLibraryStore(rootDirectory: root)
        let choice = CollectionChoice(name: "Open")
        let field = CollectionField(name: "Status", kind: .singleChoice, choices: [choice])
        var config = CollectionViewConfiguration()
        config.grouping = .init(field.id)
        let board = CollectionSavedView(name: "Tasks", layout: .kanban, configuration: config)
        var card = try board.newCard(in: [field], column: choice.id)
        card.pageText = "Only in this library"
        let item = try await source.collections.create(.init(name: "Board", fields: [field], records: [card], views: [board]))
        var files = [String: Data]()
        let folder = try LibraryCollectionBackup.stage(from: source.collections) { files[$0] = $1 }
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Recovered"))
        XCTAssertEqual(folder.restore(into: target.collections, policy: .keepLocal) { try XCTUnwrap(files[$0]) }.restored, 1)
        let restored = try await target.collections.load(id: item.id)
        XCTAssertEqual(restored.records, item.records)
        XCTAssertEqual(restored.views, item.views)
    }

    // CL-36
    func testConfiguredFolderRestoresActiveAndTrashedViews() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = VeritasLibraryStore(rootDirectory: root)
        let field = CollectionField(name: "Pages", kind: .number)
        var config = CollectionViewConfiguration()
        config.filters = [.init(field.id, .greater, .number(20))]
        config.grouping = .init(field.id)
        let view = CollectionSavedView(name: "Long", configuration: config)
        let active = try await source.collections.create(.init(name: "Books", fields: [field], views: [view]))
        let other = try await source.collections.duplicate(id: active.id, revision: active.revision, named: "Other")
        let trash = try await source.collections.trash(id: other.id, revision: other.revision)
        var files = [String: Data]()
        let folder = try LibraryCollectionBackup.stage(from: source.collections) { files[$0] = $1 }
        for policy in [BackupRestoreConflictPolicy.keepLocal, .keepNewer, .overwriteLocal] {
            let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent(UUID().uuidString))
            XCTAssertEqual(folder.restore(into: target.collections, policy: policy) { try XCTUnwrap(files[$0]) }.restored, 2)
            for original in [active, trash] {
                let restored = try await target.collections.load(id: original.id)
                XCTAssertEqual(restored.views, original.views)
                XCTAssertEqual(restored.deletedAt, original.deletedAt)
            }
        }
    }

    // CL-11, CL-14, CL-15. Real folder payloads with an injectable Files transport.
    func testFolderSnapshotAndInterruptedPublish() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Source"))
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Target"))
        var item = try await source.collections.create(VeritasCollection(name: "Before"))
        let other = try await source.collections.create(VeritasCollection(name: "Trash"))
        let trash = try await source.collections.trash(id: other.id, revision: other.revision)
        let stats = source.computeStorageBreakdown()
        XCTAssertEqual(stats.noteCount, 0)
        XCTAssertEqual(stats.collectionCount, 2)
        XCTAssertGreaterThan(stats.collectionBytes, 0)
        XCTAssertEqual(stats.totalLocalBytes, stats.collectionBytes)
        var files = [String: Data]()
        let original = try LibraryCollectionBackup.stage(from: source.collections) { files[$0] = $1 }
        let manifest = try JSONEncoder().encode(original)
        let published = try JSONDecoder().decode(LibraryCollectionBackup.self, from: manifest)
        XCTAssertEqual(files.count, 2)
        item.name = "After"
        _ = try await source.collections.save(item)
        XCTAssertThrowsError(try LibraryCollectionBackup.stage(from: source.collections) { _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        let restored = published.restore(into: target.collections, policy: .keepNewer) { try XCTUnwrap(files[$0]) }
        XCTAssertEqual(restored.restored, 2)
        let active = try await target.collections.load(id: item.id)
        let deleted = try await target.collections.load(id: trash.id)
        XCTAssertEqual(active.name, "Before")
        XCTAssertEqual(deleted.deletedAt, trash.deletedAt)
        let next = try LibraryCollectionBackup.stage(from: source.collections, replacing: published) { files[$0] = $1 }
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(next.supersededFiles(from: published).count, 1)
        let empty = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Empty"))
        let missing = try LibraryCollectionBackup.stage(from: empty.collections) { _, _ in XCTFail() }
        XCTAssertEqual(missing.preservingMissing(from: next).hashes, next.hashes)
        let corrupt = next.restore(into: target.collections, policy: .overwriteLocal) { _ in Data("corrupt".utf8) }
        XCTAssertEqual(corrupt.failed, 2)
        let missingFiles = next.restore(into: target.collections, policy: .overwriteLocal) { _ in
            throw CocoaError(.fileReadNoSuchFile)
        }
        XCTAssertEqual(missingFiles.failed, 2)
        let untouched = try await target.collections.load(id: item.id)
        XCTAssertEqual(untouched, active)
        let retry = next.restore(into: target.collections, policy: .keepNewer) { try XCTUnwrap(files[$0]) }
        XCTAssertEqual(retry.restored, 1)
        XCTAssertEqual(retry.kept, 1)
        let changed = try await target.collections.load(id: item.id)
        XCTAssertEqual(changed.name, "After")
    }

    func testDamagedLocalReplacementCannotDisplacePublishedCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = VeritasLibraryStore(rootDirectory: root)
        let item = try await library.collections.create(VeritasCollection(name: "Before"))
        var files = [String: Data]()
        let first = try LibraryCollectionBackup.stage(from: library.collections) { files[$0] = $1 }
        let name = try XCTUnwrap(first.hashes.keys.first)
        let damaged = Data("damaged".utf8)
        try damaged.write(to: root.appendingPathComponent("Collections").appendingPathComponent(name))
        XCTAssertThrowsError(try LibraryCollectionBackup.stage(from: library.collections, replacing: first) { _, _ in
            XCTFail("Invalid replacement reached the provider")
        })
        let target = VeritasLibraryStore(rootDirectory: root.appendingPathComponent("Target"))
        let result = first.restore(into: target.collections, policy: .keepLocal) { try XCTUnwrap(files[$0]) }
        XCTAssertEqual(result.restored, 1)
        let restored = try await target.collections.load(id: item.id)
        XCTAssertEqual(restored.name, item.name)
        let recovery = try LibraryCollectionBackup.stage(from: library.collections) { _, bytes in
            XCTAssertEqual(bytes, damaged)
        }
        XCTAssertNotEqual(recovery.hashes[name], first.hashes[name])
    }

    func testBadManifestCannotChooseAProviderPath() throws {
        let raw = Data(#"{"hashes":{"record":"../Notes/file"}}"#.utf8)
        let index = try JSONDecoder().decode(LibraryCollectionBackup.self, from: raw)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = VeritasLibraryStore(rootDirectory: root)
        let result = index.restore(into: target.collections, policy: .overwriteLocal) { _ in
            XCTFail("Invalid provider file path")
            return Data()
        }
        XCTAssertEqual(result.failed, 1)
        XCTAssertTrue(index.supersededFiles(from: index).isEmpty)
    }
}
