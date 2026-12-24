import Foundation

public enum BackupRestoreConflictPolicy: String, Sendable {
    case keepNewer
    case overwriteLocal
    case keepLocal
}

/// Results are per file. One damaged Collection cannot hide a successful note recovery
/// or cause the other Collections to be skipped.
public struct CollectionRestoreReport: Sendable {
    public private(set) var restored = 0
    public private(set) var kept = 0
    public private(set) var failed = 0

    public init() {}

    public var notice: String? {
        failed == 0 ? nil :
            "Could not restore \(failed) Collection file(s). Local copies were protected. Check the backup files and app version before retrying."
    }

    public var summary: String {
        restored + kept + failed == 0 ? "" : " Collections restored: \(restored), kept: \(kept), failed: \(failed)."
    }

    mutating func merge(_ name: String, into store: CollectionStore, policy: BackupRestoreConflictPolicy,
                        read: () throws -> Data) {
        do {
            if try store.mergeBackupFile(named: name, data: read(), policy: policy) {
                restored += 1
            } else {
                kept += 1
            }
        } catch {
            failed += 1
        }
    }
}

public extension CollectionStore {
    /// The legacy single-file archive already materializes its entire JSON payload.
    /// Keep Collection bytes opaque so its ISO 8601 date strategy cannot alter them.
    func legacyBackupFiles() throws -> [String: Data] {
        var files = [String: Data]()
        try snapshotForBackup { files[$0] = $1 }
        return files
    }

    func restoreLegacyBackupFiles(_ files: [String: Data]?, policy: BackupRestoreConflictPolicy) -> CollectionRestoreReport {
        var report = CollectionRestoreReport()
        for (name, bytes) in files ?? [:] {
            report.merge(name, into: self, policy: policy) { bytes }
        }
        return report
    }
}
