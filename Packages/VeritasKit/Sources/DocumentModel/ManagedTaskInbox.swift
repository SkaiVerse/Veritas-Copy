import Foundation

/// A library-owned task document, never a Notes file or a visible Library card.
/// Native archives carry the entire envelope, including the ordered block inventory.
public struct ManagedTaskInbox: Codable, Sendable, Equatable {
    public let libraryID: UUID
    public let owner: VeritasDocument
    public let revision: UUID
    public let ancestors: [UUID]
    private let version: Int
    private let taskIDs: [UUID]

    public init(owner: VeritasDocument) throws {
        try self.init(owner: owner, library: UUID(), parents: [])
        guard !taskIDs.isEmpty else { throw TaskInbox.Failure.invalidTask }
    }

    private init(owner: VeritasDocument, library: UUID, parents: [UUID]) throws {
        self.owner = owner
        libraryID = library
        version = 1
        revision = UUID()
        ancestors = parents
        taskIDs = try TextTaskRow.checkedRows(in: owner).compactMap(\.blockID)
        try validate(ordinaryIDs: [])
    }

    public func replacing(with document: VeritasDocument) throws -> Self {
        guard owner.id == document.id else { throw TaskInbox.Failure.wrongOwner }
        return try Self(owner: document, library: libraryID, parents: ancestors + [revision])
    }

    public func validate(ordinaryIDs: Set<UUID>) throws {
        guard version == 1, !ancestors.contains(revision), Set(ancestors).count == ancestors.count,
              !ancestors.isEmpty || !taskIDs.isEmpty else { throw TaskInbox.Failure.invalidInventory }
        let state = try TaskInbox.inspectRestore(libraryID: libraryID, local: [], localOwners: [],
            incoming: [.init(libraryID: libraryID, ownerID: owner.id)], candidates: [owner],
            ordinaryIDs: ordinaryIDs, taskIDs: taskIDs, assets: [:])
        guard case let .registered(_, rows) = state, let blocks = owner.textBlocks,
              owner.strokes.isEmpty, owner.shapes.isEmpty, owner.tapes.isEmpty, owner.textBoxes.isEmpty,
              owner.images.isEmpty, owner.stickers.isEmpty, owner.mediaEmbeds.isEmpty, owner.audioTracks.isEmpty,
              owner.tables.isEmpty, owner.mindMaps.isEmpty, owner.pins.isEmpty, owner.collectionReferences.isEmpty,
              owner.pages.allSatisfy({ $0.pdfAssetFilename == nil }), owner.coverSpec == nil,
              owner.docsFiles?.isEmpty != false, owner.docsLinkCards?.isEmpty != false,
              owner.docsSketches?.isEmpty != false, owner.docsPrivateBoards?.isEmpty != false else {
            throw TaskInbox.Failure.invalidContents
        }
        let index = TextBlockIndex(owner.richBodyPlainText, saved: blocks)
        let text = owner.richBodyPlainText as NSString
        let tasks = Set(rows.map(\.ordinal))
        for (i, block) in blocks.enumerated() {
            guard block.kind == .paragraph, block.depth == 0, block.content == nil else {
                throw TaskInbox.Failure.invalidContents
            }
            if !tasks.contains(i) {
                guard block.task == nil, block.taskCompletion == nil,
                      text.substring(with: index.range(i)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { throw TaskInbox.Failure.invalidTask }
            }
        }
    }

    // A date read back from the native archive has whole-second precision.
    func persisted() throws -> Self {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Self.self, from: encoder.encode(self))
    }

    func descends(from other: Self) -> Bool {
        libraryID == other.libraryID && owner.id == other.owner.id &&
            ancestors.starts(with: other.ancestors + [other.revision])
    }
}

extension VeritasLibraryStore.LibraryManifest {
    /// Preserve the newer revision only along one uninterrupted history.
    /// Never union two stores by title or silently overwrite a fork.
    public mutating func mergeTaskInbox(from source: Self) throws {
        let ordinary = Set(summaries.map(\.id)).union(source.summaries.map(\.id))
        try taskInbox?.validate(ordinaryIDs: ordinary)
        guard let incoming = source.taskInbox else { return }
        try incoming.validate(ordinaryIDs: ordinary)
        if let local = taskInbox {
            if local.revision == incoming.revision {
                guard try local.persisted() == incoming.persisted() else { throw TaskInbox.Failure.conflictingOwner }
                return
            }
            if local.descends(from: incoming) { return }
            guard incoming.descends(from: local) else { throw TaskInbox.Failure.conflictingOwner }
        }
        taskInbox = incoming
    }
}
