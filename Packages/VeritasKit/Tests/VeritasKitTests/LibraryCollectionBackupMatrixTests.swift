import XCTest
import DocumentModel

final class LibraryCollectionBackupMatrixTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private func library() -> VeritasLibraryStore {
        VeritasLibraryStore(rootDirectory: root.appendingPathComponent(UUID().uuidString))
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func converted() throws -> VeritasCollection {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 300, height: 140), rows: 3, columns: 3)
        let values = ["Status", "Tags", "Points", "Open", "Work, Home", "9", "Done", "Home", "3"]
        for index in values.indices { table.cells[index].text = values[index] }
        let plan = try TableCollectionConversion(table, header: true)
        var mapping = plan.columns
        mapping[0].kind = .singleChoice
        mapping[1].kind = .multipleChoice
        var item = try plan.makeCollection(name: "Tasks", mapping: mapping)
        item.records[0].pageText = "Restored body"
        let fields = item.fields
        var configuration = CollectionViewConfiguration()
        configuration.grouping = .init(fields[1].id)
        configuration.filters = [.init(fields[2].id, .greater, .number(5))]
        configuration.sorts = [.init(fields[2].id, ascending: false)]
        configuration.presentation.order = fields.reversed().map(\.id)
        configuration.presentation.hidden = [fields[0].id]
        configuration.summaries = [.init(fields[2].id, .sum), .init(fields[1].id, .total, scope: .all)]
        item.views = [CollectionSavedView.Layout.table, .gallery, .kanban].map {
            CollectionSavedView(name: $0.rawValue, layout: $0, configuration: configuration)
        }
        return item
    }

    func testConvertedViewsAndConflictsAcrossFolderAndLegacy() async throws {
        let source = library()
        let original = try await source.collections.create(converted())
        XCTAssertEqual(original.schemaVersion, 4)
        var blobs = [String: Data]()
        let manifest = try LibraryCollectionBackup.stage(from: source.collections) { blobs[$0] = $1 }
        let legacy = try source.collections.legacyBackupFiles()
        for useFolder in [true, false] {
            for policy in [BackupRestoreConflictPolicy.keepLocal, .keepNewer, .overwriteLocal] {
                let target = library()
                func restore() -> CollectionRestoreReport {
                    if useFolder {
                        return manifest.restore(into: target.collections, policy: policy) { try XCTUnwrap(blobs[$0]) }
                    }
                    return target.collections.restoreLegacyBackupFiles(legacy, policy: policy)
                }
                XCTAssertEqual(restore().restored, 1)
                var local = try await target.collections.load(id: original.id)
                XCTAssertEqual(local.fields, original.fields)
                XCTAssertEqual(local.records, original.records)
                XCTAssertEqual(local.views, original.views)
                XCTAssertNotEqual(local.revision, original.revision)
                for view in local.views {
                    let result = try CollectionViewEvaluator.evaluate(local, view: view)
                    XCTAssertEqual(result.count, 1)
                    XCTAssertEqual(result.summaries[local.fields[2].id], .number(9))
                    XCTAssertEqual(result.summaries[local.fields[1].id], .count(2))
                    XCTAssertEqual(result.fields.map(\.id), [local.fields[2].id, local.fields[1].id])
                }
                local.records[0].pageText = "Locally edited"
                local = try await target.collections.save(local)
                let index = CollectionSearchIndex(store: target.collections)
                let prior = try await index.search("Locally")
                XCTAssertEqual(prior.hits.count, 1)
                let report = restore()
                let after = try await target.collections.load(id: original.id)
                let search = try await index.search("Locally")
                if policy == .overwriteLocal {
                    XCTAssertEqual(report.restored, 1)
                    XCTAssertEqual(after.records, original.records)
                    XCTAssertTrue(search.hits.isEmpty)
                    do {
                        _ = try await target.collections.save(local)
                        XCTFail("Restore must invalidate the old revision")
                    } catch CollectionStoreError.staleRevision {}
                } else {
                    XCTAssertEqual(report.kept, 1)
                    XCTAssertEqual(after, local)
                    XCTAssertEqual(search.hits.first?.recordID, local.records[0].id)
                }
                let absent = target.collections.restoreLegacyBackupFiles(nil, policy: .overwriteLocal)
                XCTAssertEqual(absent.restored + absent.failed, 0)
                let unchanged = try await target.collections.load(id: original.id)
                XCTAssertEqual(unchanged, after)
            }
        }
    }

    func testInterruptedPublishAndPartialRecoveryProtectPriorData() async throws {
        let source = library(), target = library()
        var original = try await source.collections.create(converted())
        let second = try await source.collections.create(VeritasCollection(name: "Unaffected"))
        var blobs = [String: Data]()
        let published = try LibraryCollectionBackup.stage(from: source.collections) { blobs[$0] = $1 }
        let hash = try XCTUnwrap(published.hashes[original.id.uuidString + ".collection.json"])
        original.name = "Changed"
        original = try await source.collections.save(original)
        XCTAssertThrowsError(try LibraryCollectionBackup.stage(from: source.collections, replacing: published) { _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        for missing in [true, false] {
            let report = published.restore(into: target.collections, policy: .overwriteLocal) { file in
                if file == hash + ".json" {
                    if missing { throw CocoaError(.fileReadNoSuchFile) }
                    return Data("partial".utf8)
                }
                return try XCTUnwrap(blobs[file])
            }
            XCTAssertEqual(report.failed, 1)
            XCTAssertEqual(report.restored, 1)
            let healthy = try await target.collections.load(id: second.id)
            XCTAssertEqual(healthy.name, second.name)
        }
        let retry = published.restore(into: target.collections, policy: .keepLocal) { try XCTUnwrap(blobs[$0]) }
        XCTAssertEqual(retry.restored, 1)
        let recovered = try await target.collections.load(id: original.id)
        XCTAssertEqual(recovered.name, "Tasks")
        XCTAssertEqual(recovered.views, original.views)
    }
}
