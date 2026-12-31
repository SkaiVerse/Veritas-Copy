import Foundation

public enum CollectionStoreError: Error, Equatable, Sendable {
    case alreadyExists(UUID)
    case missing(UUID)
    case staleRevision(UUID)
    case invalidTrashTransition(UUID)
    case mismatchedIdentity(UUID)
    case unexpectedFile(String)
}

public enum CollectionResolution: Equatable, Sendable {
    case available, missingCollection, trashed, missingView, missingRecord
}

/// A listing retains no record payloads. An unreadable file must remain visible to recovery tools.
public enum CollectionListing: Sendable {
    case collection(id: UUID, name: String, revision: UUID, modifiedAt: Date, deletedAt: Date?, recordCount: Int)
    case unavailable(filename: String, error: Error)
}

/// All handles, including two opened on the same library, serialize read/check/replace together.
/// Use a dedicated utility queue so a large Collection cannot block the note save queue.
public struct CollectionStore: Sendable {
    /// Published only after durable replacement, including restore. Listeners
    /// reload from their own library. Never hold the store queue while notifying.
    public static let revisionKey = "collectionRevision"
    public static let didChange = Notification.Name("com.veritas.library.collectionDidChange")
    private static let queue = DispatchQueue(label: "com.veritas.library.collections", qos: .utility)
    private static let suffix = ".collection.json"
    // Only for changes through this handle and its copies, e.g. a private
    // record workspace. Cross-handle conflict detection still uses disk revisions.
    private final class WriteMarker: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UUID?
        func set(_ revision: UUID) {
            lock.lock()
            defer { lock.unlock() }
            value = revision
        }
        func get() -> UUID? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }
    private let marker = WriteMarker()
    public var lastWrittenRevision: UUID? { marker.get() }

    /// In-memory provenance only. An unsaved record workspace must not
    /// masquerade as a saved Collection when exporting individual files.
    public let isRecordDraft: Bool
    private let directory: URL
    private let writeAtomically: @Sendable (Data, URL) throws -> Void

    init(libraryRoot: URL, isRecordDraft: Bool = false,
         writeAtomically: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.isRecordDraft = isRecordDraft
        directory = libraryRoot.appendingPathComponent("Collections", isDirectory: true)
        self.writeAtomically = writeAtomically
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    public func create(_ draft: VeritasCollection) async throws -> VeritasCollection {
        try await perform { try insert(draft) }
    }

    /// Includes trashed Collections so the caller can explicitly restore them.
    public func load(id: UUID) async throws -> VeritasCollection {
        try await perform { try read(id) }
    }

    // Store writes atomically replace files. Use file identity and metadata to
    // reuse search entries without decoding every Collection for every keypress.
    struct SearchFile: Hashable, Sendable {
        let id: UUID
        let inode: UInt64
        let modified: Date
        let size: UInt64
    }

    func searchFiles() async throws -> ([SearchFile], Int) {
        try await perform {
            var result = [SearchFile]()
            var failures = 0
            for file in try files() {
                let name = file.lastPathComponent
                guard let id = UUID(uuidString: String(name.dropLast(Self.suffix.count))),
                      name == filename(id),
                      let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
                      attrs[.type] as? FileAttributeType == .typeRegular,
                      let modified = attrs[.modificationDate] as? Date,
                      let size = attrs[.size] as? NSNumber else {
                    failures += 1
                    continue
                }
                result.append(SearchFile(id: id, inode: (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
                                         modified: modified, size: size.uint64Value))
            }
            return (result, failures)
        }
    }

    public func list() async throws -> [CollectionListing] {
        try await perform {
            try files().map { file in
                do {
                    let name = file.lastPathComponent
                    guard let id = UUID(uuidString: String(name.dropLast(Self.suffix.count))),
                          name == filename(id) else { throw CollectionStoreError.unexpectedFile(name) }
                    let item = try read(id)
                    return .collection(id: id, name: item.name, revision: item.revision,
                                       modifiedAt: item.modifiedAt, deletedAt: item.deletedAt,
                                       recordCount: item.records.count)
                } catch {
                    return .unavailable(filename: file.lastPathComponent, error: error)
                }
            }
        }
    }

    /// One read per distinct target Collection, with no graph expansion or cached record payloads.
    public func labels(for targets: Set<CollectionRelation>) async throws -> [CollectionRelation: CollectionLinkLabel] {
        var labels = [CollectionRelation: CollectionLinkLabel]()
        for (id, links) in Dictionary(grouping: targets, by: \.collectionID) {
            try Task.checkCancellation()
            let resolved = try await perform { () -> [CollectionRelation: CollectionLinkLabel] in
                var group = [CollectionRelation: CollectionLinkLabel]()
                let item: VeritasCollection
                do { item = try read(id) }
                catch CollectionStoreError.missing {
                    for link in links { group[link] = .missingCollection }
                    return group
                } catch {
                    for link in links { group[link] = .unreadable }
                    return group
                }
                for link in links { group[link] = item.deletedAt == nil ? .missingRecord : .trashed }
                if item.deletedAt == nil {
                    for row in item.records {
                        let link = CollectionRelation(collectionID: id, recordID: row.id)
                        if group[link] != nil {
                            group[link] = .available(collection: item.name, title: row.relationTitle(in: item.fields))
                        }
                    }
                }
                return group
            }
            labels.merge(resolved) { _, next in next }
        }
        return labels
    }

    /// Supply the revision returned by load or the last write. The caller cannot edit lifecycle metadata.
    public func save(_ draft: VeritasCollection) async throws -> VeritasCollection {
        try await save(draft, checkingLinksOf: nil)
    }

    func save(_ draft: VeritasCollection, checkingLinksOf rowID: UUID?, allowNewSelf: Bool = false) async throws -> VeritasCollection {
        try await perform {
            let current = try checked(draft.id, revision: draft.revision)
            guard current.deletedAt == nil, draft.deletedAt == nil else {
                throw CollectionStoreError.invalidTrashTransition(draft.id)
            }
            guard draft.createdAt == current.createdAt else {
                throw CollectionStoreError.mismatchedIdentity(draft.id)
            }
            // Validate additions atomically with the write. Unrelated edits,
            // history replay and imports must preserve older unresolved links.
            if let rowID, let row = draft.records.first(where: { $0.id == rowID }) {
                let old = current.records.first { $0.id == rowID }
                var additions = Set<CollectionRelation>()
                for (field, value) in row.values {
                    guard case .relation(let targets) = value else { continue }
                    var fresh = Set(targets)
                    if case .relation(let existing) = old?.values[field] { fresh.subtract(existing) }
                    additions.formUnion(fresh)
                }
                // An inserted row may refer to itself. Its identity is part of this
                // same atomic replacement, so it cannot exist in the pre-write file.
                if allowNewSelf, old == nil { additions.remove(CollectionRelation(collectionID: draft.id, recordID: rowID)) }
                for (id, links) in Dictionary(grouping: additions, by: \.collectionID) {
                    guard let target = try? read(id), target.deletedAt == nil,
                          Set(target.records.map(\.id)).isSuperset(of: links.map(\.recordID)) else {
                        throw CollectionLinkError.unavailable
                    }
                }
            }
            if current == draft { return current }
            return try persist(draft, modifiedAt: max(Date(), current.modifiedAt))
        }
    }

    public func duplicate(id: UUID, revision: UUID, named name: String) async throws -> VeritasCollection {
        try await perform {
            let source = try checked(id, revision: revision)
            guard source.deletedAt == nil else { throw CollectionStoreError.invalidTrashTransition(id) }
            return try insert(source.duplicate(named: name))
        }
    }

    public func trash(id: UUID, revision: UUID) async throws -> VeritasCollection {
        try await setTrashed(true, id: id, revision: revision)
    }

    public func restore(id: UUID, revision: UUID) async throws -> VeritasCollection {
        try await setTrashed(false, id: id, revision: revision)
    }

    private func setTrashed(_ trashed: Bool, id: UUID, revision: UUID) async throws -> VeritasCollection {
        try await perform {
            var item = try checked(id, revision: revision)
            guard trashed == (item.deletedAt == nil) else {
                throw CollectionStoreError.invalidTrashTransition(id)
            }
            let now = max(Date(), item.modifiedAt)
            item.deletedAt = trashed ? now : nil
            return try persist(item, modifiedAt: now)
        }
    }

    public func resolve(_ reference: CollectionReference) async throws -> CollectionResolution {
        try await resolve(id: reference.collectionID) { item in
            item.views.contains { $0.id == reference.viewID } ? .available : .missingView
        }
    }

    public func resolve(_ target: CollectionRelation) async throws -> CollectionResolution {
        try await resolve(id: target.collectionID) { item in
            item.records.contains { $0.id == target.recordID } ? .available : .missingRecord
        }
    }

    private func resolve(id: UUID, check: (VeritasCollection) -> CollectionResolution) async throws -> CollectionResolution {
        do {
            let item = try await load(id: id)
            return item.deletedAt == nil ? check(item) : .trashed
        } catch CollectionStoreError.missing {
            return .missingCollection
        }
    }

    /// Stream a consistent snapshot to a staging sink, one file at a time, including trash
    /// and unknown schemas. A failed read or sink aborts the snapshot. No note filtering.
    public func forEachBackupFile(_ consume: @escaping @Sendable (String, Data) throws -> Void) async throws {
        try await perform { try snapshot(consume) }
    }

    // The Files provider drop callback must finish reading before its temporary URL expires.
    // Keep provider I/O outside this queue by staging locally first.
    func snapshotForBackup(_ consume: (String, Data) throws -> Void) throws {
        try Self.queue.sync { try snapshot(consume) }
    }

    private func snapshot(_ consume: (String, Data) throws -> Void) throws {
        for file in try files() {
            guard let data = try bytes(at: file) else {
                throw CollectionStoreError.unexpectedFile(file.lastPathComponent)
            }
            try consume(file.lastPathComponent, data)
        }
    }

    /// Seed an empty record workspace without publishing changes or advancing revisions.
    public func installRecordCollections(_ children: [VeritasCollection]) throws {
        guard !children.isEmpty else { return }
        try Self.queue.sync {
            if try !hasDirectory() {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            guard try files().isEmpty else { throw CollectionValidationError.invalidMetadata }
            for child in children {
                try child.validate()
                let url = directory.appendingPathComponent(filename(child.id))
                guard try fileType(at: url) == nil else { throw CollectionStoreError.alreadyExists(child.id) }
                try writeAtomically(JSONEncoder().encode(child), url)
            }
        }
    }

    /// Preserve unplaced siblings too. Another child may still link to them.
    public func recordCollections() throws -> [VeritasCollection] {
        try Self.queue.sync {
            var values = [VeritasCollection]()
            try snapshot { name, data in
                values.append(try decodeBackupFile(named: name, data: data))
            }
            return values
        }
    }

    func decodeBackupFile(named name: String, data: Data) throws -> VeritasCollection {
        let incoming = try JSONDecoder().decode(VeritasCollection.self, from: data)
        guard name == filename(incoming.id) else { throw CollectionStoreError.mismatchedIdentity(incoming.id) }
        return incoming
    }

    /// Preflight outside the queue, then re-read and compare the actual local version under
    /// the same serialization as edits. Never replace an unreadable local file, even on overwrite.
    func mergeBackupFile(named name: String, data: Data, policy: BackupRestoreConflictPolicy) throws -> Bool {
        let incoming = try decodeBackupFile(named: name, data: data)
        return try Self.queue.sync {
            let local: VeritasCollection?
            do {
                local = try read(incoming.id)
            } catch CollectionStoreError.missing {
                local = nil
            }
            if let local {
                switch policy {
                case .keepLocal: return false
                case .keepNewer where incoming.modifiedAt <= local.modifiedAt: return false
                default: break
                }
            } else if try !hasDirectory() {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            // Retain the backup's time for Keep Newer. A new revision invalidates every
            // outstanding draft, even when restoring a previously seen revision.
            _ = try persist(incoming, modifiedAt: incoming.modifiedAt)
            return true
        }
    }

    private func filename(_ id: UUID) -> String { id.uuidString + Self.suffix }

    /// Only a genuinely absent directory means an empty legacy library. Propagate access
    /// errors and refuse to follow a redirected Collections directory or record file.
    private func fileType(at url: URL) throws -> FileAttributeType? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return attributes[.type] as? FileAttributeType ?? .typeUnknown
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func hasDirectory() throws -> Bool {
        guard let type = try fileType(at: directory) else { return false }
        guard type == .typeDirectory else { throw CollectionStoreError.unexpectedFile(directory.lastPathComponent) }
        return true
    }

    private func files() throws -> [URL] {
        guard try hasDirectory() else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                           options: .skipsHiddenFiles)
            .filter { $0.lastPathComponent.hasSuffix(Self.suffix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func bytes(at url: URL) throws -> Data? {
        guard let type = try fileType(at: url) else { return nil }
        guard type == .typeRegular else { throw CollectionStoreError.unexpectedFile(url.lastPathComponent) }
        return try Data(contentsOf: url)
    }

    private func read(_ id: UUID) throws -> VeritasCollection {
        let file = directory.appendingPathComponent(filename(id))
        guard try hasDirectory(), let data = try bytes(at: file) else { throw CollectionStoreError.missing(id) }
        let item = try JSONDecoder().decode(VeritasCollection.self, from: data)
        guard item.id == id else { throw CollectionStoreError.mismatchedIdentity(id) }
        return item
    }

    private func checked(_ id: UUID, revision: UUID) throws -> VeritasCollection {
        let item = try read(id)
        guard item.revision == revision else { throw CollectionStoreError.staleRevision(id) }
        return item
    }

    private func insert(_ item: VeritasCollection) throws -> VeritasCollection {
        guard item.deletedAt == nil else { throw CollectionStoreError.invalidTrashTransition(item.id) }
        if try !hasDirectory() {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard try fileType(at: directory.appendingPathComponent(filename(item.id))) == nil else {
            throw CollectionStoreError.alreadyExists(item.id)
        }
        return try persist(item, modifiedAt: max(Date(), item.createdAt))
    }

    private func persist(_ draft: VeritasCollection, modifiedAt: Date) throws -> VeritasCollection {
        var item = draft
        item.modifiedAt = modifiedAt
        item.revision = UUID()
        try item.validate()
        let data = try JSONEncoder().encode(item)
        try writeAtomically(data, directory.appendingPathComponent(filename(item.id)))
        marker.set(item.revision)
        let changedID = item.id, revision = item.revision
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didChange, object: changedID,
                                            userInfo: [Self.revisionKey: revision])
        }
        return item
    }
}
