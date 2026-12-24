import Foundation

/// The folder manifest maps local filenames to immutable content hashes. Publish the
/// manifest last so an interrupted transfer leaves its previous Collection files usable.
public struct LibraryCollectionBackup: Codable, Sendable {
    public let hashes: [String: String]

    /// An incremental destination can contain Collections unseen by this installation.
    public func preservingMissing(from previous: Self?) -> Self {
        Self(hashes: hashes.merging(previous?.hashes ?? [:]) { current, _ in current })
    }

    /// Only blobs explicitly superseded by a successful publish are cleanup candidates.
    public func supersededFiles(from previous: Self?) -> [String] {
        guard let previous else { return [] }
        return Set(previous.hashes.values).subtracting(hashes.values).compactMap { try? Self.payloadName($0) }
    }

    private static func payloadName(_ digest: String) throws -> String {
        let name = digest + ".json"
        guard VeritasLibraryStore.isContentAddressedAssetName(name),
              digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw CollectionStoreError.unexpectedFile(name)
        }
        return name
    }

    /// Called by the background Files worker. The local snapshot is serialized, but a
    /// slow or disconnected provider cannot hold up edits during the upload.
    public static func stage(from store: CollectionStore, replacing previous: Self? = nil,
                             publish: (String, Data) throws -> Void) throws -> Self {
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        var hashes = [String: String]()
        try store.snapshotForBackup { name, bytes in
            if hashes.isEmpty { try fm.createDirectory(at: stage, withIntermediateDirectories: false) }
            let digest = VeritasLibraryStore.sha256Hex(of: bytes)
            let file = stage.appendingPathComponent(try payloadName(digest))
            try bytes.write(to: file)
            hashes[name] = digest
        }
        // A fresh export retains opaque files for recovery. A damaged or unsupported
        // local replacement must never displace the last usable copy on a provider.
        if let previous {
            for (name, oldHash) in previous.hashes {
                _ = try payloadName(oldHash)
                guard let hash = hashes[name], hash != oldHash else { continue }
                let bytes = try Data(contentsOf: stage.appendingPathComponent(try payloadName(hash)))
                do { _ = try store.decodeBackupFile(named: name, data: bytes) }
                catch {
                    throw NSError(domain: "VeritasBackup", code: 6, userInfo: [
                        NSLocalizedDescriptionKey: "Kept the previous backup. Veritas cannot read the changed Collection \(name). Export a separate copy for recovery."
                    ])
                }
            }
        }
        for hash in Set(hashes.values) {
            let name = try payloadName(hash)
            try publish(name, Data(contentsOf: stage.appendingPathComponent(name)))
        }
        return Self(hashes: hashes)
    }

    public func restore(into store: CollectionStore, policy: BackupRestoreConflictPolicy,
                        read: (String) throws -> Data) -> CollectionRestoreReport {
        var report = CollectionRestoreReport()
        for (name, hash) in hashes {
            report.merge(name, into: store, policy: policy) {
                let bytes = try read(Self.payloadName(hash))
                guard VeritasLibraryStore.sha256Hex(of: bytes) == hash else { throw CocoaError(.fileReadCorruptFile) }
                return bytes
            }
        }
        return report
    }
}
