import Foundation

/// Checks managed-owner candidates before any planning surface can consume them.
/// The caller supplies the independent registration and the complete set of candidates.
/// These values deliberately cannot create or publish a library document.
public enum TaskInbox {
    public struct Registration: Equatable, Sendable {
        public let libraryID: UUID
        public let ownerID: UUID

        public init(libraryID: UUID, ownerID: UUID) {
            self.libraryID = libraryID
            self.ownerID = ownerID
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case orphan, ambiguous, foreignLibrary, missingOwner, wrongOwner, visibleOwner, invalidOwner
        case invalidTask, conflictingOwner, invalidInventory, invalidContents
    }

    public enum State: Equatable, Sendable {
        case unallocated
        case registered(UUID, [TextTaskRow])
    }

    /// Validate a staged, populated Inbox before restore. Never infer permission to
    /// overwrite or merge a local copy. A known missing owner must match exactly.
    public static func inspectRestore(libraryID: UUID, local: [Registration], localOwners: [VeritasDocument],
                                      incoming: [Registration], candidates: [VeritasDocument],
                                      ordinaryIDs: Set<UUID>, taskIDs: [UUID], assets: [String: Data]) throws -> State {
        guard localOwners.isEmpty, local.isEmpty || local == incoming else { throw Failure.conflictingOwner }
        let state = try inspect(libraryID: libraryID, registrations: incoming, candidates: candidates,
                                ordinaryIDs: ordinaryIDs)
        guard case .registered(_, let rows) = state, let owner = candidates.first else {
            throw Failure.missingOwner
        }
        guard rows.compactMap(\.blockID) == taskIDs else { throw Failure.invalidInventory }
        // Reuse the existing self-contained Docs body checks only as a validator.
        // No row, Collection or new backup representation is persisted.
        do { _ = try CollectionRecordBody(document: owner, assets: assets) }
        catch { throw Failure.invalidContents }
        return state
    }

    /// A missing registered owner is a recovery event. Only a completely empty
    /// registration and candidate set can represent a never-used Inbox.
    public static func inspect(libraryID: UUID, registrations: [Registration],
                               candidates: [VeritasDocument], ordinaryIDs: Set<UUID>) throws -> State {
        guard registrations.count <= 1, candidates.count <= 1 else { throw Failure.ambiguous }
        guard let registration = registrations.first else {
            guard candidates.isEmpty else { throw Failure.orphan }
            return .unallocated
        }
        guard registration.libraryID == libraryID else { throw Failure.foreignLibrary }
        guard !ordinaryIDs.contains(registration.ownerID) else { throw Failure.visibleOwner }
        guard let owner = candidates.first else { throw Failure.missingOwner }
        guard owner.id == registration.ownerID else { throw Failure.wrongOwner }
        guard owner.layoutMode == .textDocument, owner.dailyDate == nil, owner.deletedAt == nil,
              owner.isContentTemplate != true, owner.isPrivateDocBoard != true,
              owner.subjectId == nil else { throw Failure.invalidOwner }
        let rows: [TextTaskRow]
        do { rows = try TextTaskRow.checkedRows(in: owner) }
        catch { throw Failure.invalidTask }
        let ids = Set(rows.compactMap(\.blockID))
        guard ids.count == rows.count else { throw Failure.invalidTask }
        return .registered(owner.id, rows)
    }
}
