import Foundation
import CoreGraphics
import DocumentModel

/// Presentation-only height computation for inline Docs Collections (R06).
/// Fits starter/short views tightly to their rows while capping at the stored
/// `CollectionPlacement.Size` ceiling so legacy saved placements stay untouched.
enum DocsCollectionSizing {
    static let cardHeaderHeight: CGFloat = 44
    static let cardPadding: CGFloat = 24
    static let cardStackGap: CGFloat = 8
    static let searchBarHeight: CGFloat = 40
    static let tableHeaderHeight: CGFloat = 34
    static let tableRowHeight: CGFloat = 42
    static let accessibleTableRowHeight: CGFloat = 56
    static let tableGroupHeaderHeight: CGFloat = 30
    static let tableFooterHeight: CGFloat = 34
    static let minimumCardHeight: CGFloat = 165
    static let galleryGap: CGFloat = 10

    static func galleryColumns(width: CGFloat, size: CollectionViewConfiguration.DocsCardSize) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        let step = CGFloat(size.minCardWidth) + galleryGap
        return max(1, Int(floor((width + galleryGap) / step)))
    }

    static func maxHeight(for size: CollectionPlacement.Size, classic: Bool) -> CGFloat {
        guard !classic else { return CGFloat(size.height) }
        switch size {
        case .compact: return 196
        case .standard: return 312
        case .large: return 420
        }
    }

    static func height(
        for size: CollectionPlacement.Size,
        layout: CollectionSavedView.Layout,
        rowCount: Int,
        groupCount: Int = 0,
        isGrouped: Bool = false,
        isSearching: Bool = false,
        classic: Bool = false,
        columnWidth: CGFloat? = nil,
        cardSize: CollectionViewConfiguration.DocsCardSize = .medium,
        showFooter: Bool = true,
        accessibilitySize: Bool = false,
        previewMode: CollectionViewConfiguration.DocsPreviewMode = .immersive,
        includeAddTile: Bool = false,
        hasHiddenLanes: Bool = false,
        hasBanner: Bool = false,
        measuredContent: CGFloat = 0,
        allGroupsCollapsed: Bool = false
    ) -> CGFloat {
        let cap = maxHeight(for: size, classic: classic)
        guard !classic else { return cap }
        let chrome = cardHeaderHeight + cardPadding + cardStackGap
            + (isSearching ? searchBarHeight : 0)
            + (hasBanner ? 28 : 0)
        let contentHeight: CGFloat
        switch layout {
        case .table:
            // The table renders fixed rows plus one divider per row. Measuring
            // its lazy stack inside a resizing viewport can feed estimates back
            // into the parent and repeatedly invalidate the text exclusion.
            let row = accessibilitySize ? accessibleTableRowHeight : tableRowHeight
            let empty = rowCount <= 0 && !(isGrouped && allGroupsCollapsed)
            let rowsHeight: CGFloat = empty ? 56 : CGFloat(max(0, rowCount)) * (row + 1)
            let groups = isGrouped && !empty ? CGFloat(max(0, groupCount)) * tableGroupHeaderHeight : 0
            let footer = showFooter ? tableFooterHeight : 0
            contentHeight = tableHeaderHeight + rowsHeight + groups + footer + 2
        case .gallery:
            if rowCount <= 0 {
                contentHeight = 108
            } else {
                let columns: Int
                if accessibilitySize {
                    columns = 1
                } else if let columnWidth, columnWidth.isFinite, columnWidth > 0 {
                    columns = galleryColumns(width: columnWidth, size: cardSize)
                } else {
                    columns = 2
                }
                let cardHeight: CGFloat
                switch previewMode {
                case .none:
                    cardHeight = 76
                case .document, .immersive:
                    // Both surfaces reserve the same preview and title area.
                    // Replace the estimate with the measured body after layout.
                    cardHeight = CGFloat(cardSize.previewHeight) + 52
                }
                let tileCount = rowCount + (includeAddTile && !isGrouped ? 1 : 0)
                let rows = max(1, Int(ceil(Double(max(1, tileCount)) / Double(columns))))
                contentHeight = CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * galleryGap + 16
            }
        case .kanban:
            let maxCards = max(1, rowCount)
            let hiddenNotice: CGFloat = hasHiddenLanes ? 24 : 0
            contentHeight = hiddenNotice + 42 + CGFloat(min(maxCards, 4)) * 92 + 44
        }
        let useMeasurement = layout != .table && measuredContent > 0 && measuredContent.isFinite
        let resolved = useMeasurement ? measuredContent : contentHeight
        return min(cap, max(minimumCardHeight, chrome + resolved))
    }
}

/// Stable IDs are allocated before either file is written. The receipt contains
/// no names, records, document text or file paths.
struct DocsCollectionPlacement: Codable, Identifiable, Equatable {
    let id: UUID
    let noteID: UUID
    let collectionID: UUID
    let viewID: UUID
    let layout: CollectionSavedView.Layout

    init(note: UUID, item: VeritasCollection, view: CollectionSavedView) {
        id = UUID()
        noteID = note
        collectionID = item.id
        viewID = view.id
        layout = view.layout
    }

    func reference(at offset: Int) -> CollectionReference {
        .init(id: id, collectionID: collectionID, viewID: viewID, placement: .init(.text(offset), size: .large))
    }

    static func starter(_ name: String, layout: CollectionSavedView.Layout,
                        title: String = "Title", items: String = "Items") throws -> VeritasCollection {
        let names = [name, title, items].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !names.contains(""), names[1].localizedCaseInsensitiveCompare(names[2]) != .orderedSame else {
            throw SetupError.names
        }
        let titleField = CollectionField(name: names[1], kind: .text)
        let choices = ["To do", "In progress", "Done"].map { CollectionChoice(name: $0) }
        let status = CollectionField(name: names[2], kind: .singleChoice, choices: choices)
        var view = CollectionSavedView(name: layout.rawValue.capitalized, layout: layout)
        if layout == .kanban { view.configuration.grouping = CollectionSort(status.id) }
        let fields = [titleField, status]
        let records = try choices.map { option -> CollectionRecord in
            if layout == .kanban { return try view.newCard(in: fields, column: option.id) }
            return CollectionRecord()
        }
        let item = VeritasCollection(name: names[0], fields: fields, records: records, views: [view])
        try item.validate()
        return item
    }

    enum SetupError: LocalizedError {
        case names, damaged, changed
        var errorDescription: String? {
            switch self {
            case .names: return "Enter a Collection name and two distinct field names."
            case .damaged: return "A pending link is unreadable. Check Library → Collections or restore a backup."
            case .changed: return "The Collection or saved view changed. Reload it before placing it."
            }
        }
    }

    private static func directory(_ store: VeritasLibraryStore, note: UUID) -> URL {
        store.rootDirectory.appendingPathComponent("DocsCollectionInsertions", isDirectory: true)
            .appendingPathComponent(note.uuidString, isDirectory: true)
    }

    private func file(_ store: VeritasLibraryStore) -> URL {
        Self.directory(store, note: noteID).appendingPathComponent(id.uuidString + ".json")
    }

    static func pending(in store: VeritasLibraryStore, note: UUID,
                        onDamaged: (() -> Void)? = nil) throws -> [Self] {
        let dir = directory(store, note: note)
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return [] }
        return try files.filter { $0.pathExtension == "json" }.compactMap { url -> Self? in
            guard let data = try? Data(contentsOf: url),
                  let receipt = try? JSONDecoder().decode(Self.self, from: data),
                  receipt.noteID == note, receipt.file(store).lastPathComponent == url.lastPathComponent else {
                guard let onDamaged else { throw SetupError.damaged }
                onDamaged()
                return nil
            }
            return receipt
        }
    }

    struct PendingInspection: Equatable {
        let pending: [DocsCollectionPlacement]
        let damagedCount: Int
        let loadFailed: Bool
    }

    /// Inspects receipts for `note`, dropping any IDs already saved on the note so they never replay.
    static func inspectPending(in store: VeritasLibraryStore, note: UUID, placed: Set<UUID>) -> PendingInspection {
        var damaged = 0
        do {
            let receipts = try pending(in: store, note: note) { damaged += 1 }
            var remaining = [DocsCollectionPlacement]()
            for receipt in receipts {
                if placed.contains(receipt.id) {
                    try? receipt.forget(in: store)
                } else {
                    remaining.append(receipt)
                }
            }
            return PendingInspection(pending: remaining, damagedCount: damaged, loadFailed: false)
        } catch {
            return PendingInspection(pending: [], damagedCount: damaged, loadFailed: true)
        }
    }

    /// Pane-owned direct creation path shared by slash, `+` and blank-block Collection insertion.
    /// Uses the same `stage` receipt and `publish` revalidation contract as the setup sheet.
    @MainActor
    static func createDirect(
        note: UUID,
        name: String = "Collection",
        layout: CollectionSavedView.Layout,
        title: String = "Title",
        items: String = "Items",
        in store: VeritasLibraryStore,
        check: () throws -> Void,
        commit: (DocsCollectionPlacement) throws -> Void
    ) async throws -> DocsCollectionPlacement {
        let draft = try starter(name, layout: layout, title: title, items: items)
        guard let view = draft.views.first else { throw SetupError.changed }
        let ticket = Self(note: note, item: draft, view: view)
        let saved = try await ticket.stage(draft, in: store, check: check)
        try await ticket.publish(in: store, revision: saved.revision, note: note) { receipt in
            // Both create and load can suspend. Revalidate the pane at the
            // actual commit boundary, while recovery still owns the receipt.
            try check()
            try commit(receipt)
        }
        return ticket
    }

    /// Removing a receipt never removes a Collection, even if a note save failed.
    func forget(in store: VeritasLibraryStore) throws {
        do { try FileManager.default.removeItem(at: file(store)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return }
    }

    @MainActor
    func stage(_ draft: VeritasCollection, in store: VeritasLibraryStore,
               check: () throws -> Void) async throws -> VeritasCollection {
        try draft.validate()
        try validate(draft)
        try Task.checkCancellation()
        try check()
        try FileManager.default.createDirectory(at: Self.directory(store, note: noteID),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file(store), options: .atomic)
        do { return try await store.collections.create(draft) }
        catch {
            // A cancelled or interrupted writer may already have published its payload.
            // Only drop the receipt when the store confirms it is absent.
            if (try? await store.collections.resolve(reference(at: 0))) == .missingCollection {
                try? forget(in: store)
            }
            throw error
        }
    }

    func validate(_ item: VeritasCollection) throws {
        guard item.id == collectionID, item.deletedAt == nil,
              item.views.contains(where: { $0.id == viewID && $0.layout == layout }) else {
            throw SetupError.changed
        }
    }

    @MainActor
    func publish(in store: VeritasLibraryStore, revision: UUID, note: UUID,
                 commit: (Self) throws -> Void) async throws {
        guard note == noteID else { throw CollectionPlacementError.stale }
        let current = try await store.collections.load(id: collectionID)
        try Task.checkCancellation()
        try validate(current)
        guard current.revision == revision else { throw SetupError.changed }
        // Synchronous note validation and durable write must finish before acknowledgement.
        try commit(self)
        try? forget(in: store)
    }
}
