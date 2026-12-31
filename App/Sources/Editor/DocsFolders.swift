import SwiftUI
import DocumentModel

/// Value snapshots only. Opening a sidebar must never bootstrap or repair the Library.
struct DocsFolderSource: Equatable {
    var dividers: [LibraryDivider] = []
    var subjects: [LibrarySubject] = []
}

private struct DocsFolderSourceKey: EnvironmentKey {
    static let defaultValue = DocsFolderSource()
}

extension EnvironmentValues {
    var docsFolderSource: DocsFolderSource {
        get { self[DocsFolderSourceKey.self] }
        set { self[DocsFolderSourceKey.self] = newValue }
    }
}

/// Explicit sidebar actions on a closed Doc. Never replace a mounted editor's
/// draft with the saved file. Keep the note and its summary in one publication.
enum DocsFolderChange {
    case favorite(Bool)
    case trash

    static func checked(_ card: NoteCardSummary, mounted: Set<UUID>, store: VeritasLibraryStore) throws
        -> (VeritasLibraryStore.RestoreSnapshot, Int, VeritasDocument) {
        guard card.isTextDocument, !card.isWhiteboard, card.deletedAt == nil,
              !mounted.contains(card.id) else { throw DocsNavigationError.changed }
        let snapshot = try store.taskEditSnapshot(for: [card.id])
        let catalog = snapshot.manifest
        var expected = card
        // The existing manifest and note encoders use whole-second ISO dates.
        expected.createdAt = Date(timeIntervalSince1970: floor(card.createdAt.timeIntervalSince1970))
        expected.modifiedAt = Date(timeIntervalSince1970: floor(card.modifiedAt.timeIntervalSince1970))
        guard let index = catalog.summaries.firstIndex(of: expected) else { throw DocsNavigationError.changed }
        let note = try store.loadDocument(id: card.id)
        guard NoteCardSummary(from: note) == expected, note.layoutMode == .textDocument,
              note.isPrivateDocBoard != true else { throw DocsNavigationError.changed }
        return (snapshot, index, note)
    }

    func publish(_ card: NoteCardSummary, mounted: Set<UUID>, store: VeritasLibraryStore,
                 now: Date = Date()) throws -> NoteCardSummary {
        let (snapshot, index, source) = try Self.checked(card, mounted: mounted, store: store)
        var catalog = snapshot.manifest
        var note = source
        var updated = card
        switch self {
        case .favorite(let enabled):
            guard card.isFavorite != enabled else { throw DocsNavigationError.changed }
            note.isFavorite = enabled
            updated.isFavorite = enabled
        case .trash:
            let date = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
            note.deletedAt = date
            updated.deletedAt = date
        }
        catalog.summaries[index] = NoteCardSummary(from: note)
        try store.publishRestoredNotes([card.id], manifest: catalog, expected: snapshot) { _ in note }
        return updated
    }
}

typealias DocsFolderPublisher = @MainActor (NoteCardSummary, DocsFolderChange, Set<UUID>) throws -> Void
private struct DocsFolderPublisherKey: EnvironmentKey {
    static let defaultValue: DocsFolderPublisher? = nil
}

extension EnvironmentValues {
    var docsFolderPublisher: DocsFolderPublisher? {
        get { self[DocsFolderPublisherKey.self] }
        set { self[DocsFolderPublisherKey.self] = newValue }
    }
}

struct DocsFolders {
    enum Location: Hashable {
        case unfiled, unresolved, divider(UUID), subject(UUID)
    }

    struct Row: Identifiable {
        let id: Location
        let name: String
        let path: String
        let color: String?
        let parent: Location?
        let depth: Int
        var count = 0
        var hasChildren = false

        var canCreate: Bool {
            switch id {
            case .subject: return resolved
            default: return false
            }
        }
        var resolved = true
    }

    private(set) var rows = [Row]()
    private var positions = [Location: Int]()
    private var direct = [Location: [NoteCardSummary]]()
    private(set) var docs = [NoteCardSummary]()
    private(set) var byID = [UUID: NoteCardSummary]()
    private(set) var favorites = [NoteCardSummary]()
    private(set) var duplicateDividers = Set<UUID>()

    init(_ source: DocsFolderSource, notes: [NoteCardSummary]) {
        // Stable sorting keeps the source order for ties. Never key a row by its title.
        var seen = Set<UUID>()
        let subjects = source.subjects.filter { seen.insert($0.id).inserted }.sorted { $0.sortOrder < $1.sortOrder }
        let children = Dictionary(grouping: subjects, by: \.parentSubjectId)
        let roots = Dictionary(grouping: children[nil] ?? [], by: \.dividerId)
        var visited = Set<UUID>()
        var ambiguous = Set<UUID>()
        var ids = Set<UUID>()
        for subject in source.subjects where !ids.insert(subject.id).inserted { ambiguous.insert(subject.id) }

        func add(_ row: Row) {
            if let parent = row.parent, let index = positions[parent] { rows[index].hasChildren = true }
            positions[row.id] = rows.count
            rows.append(row)
        }
        func descend(_ group: [LibrarySubject], under parent: Row?) {
            // Iterative even for malformed imported trees. Each ID gets one parent at most.
            var stack = group.reversed().map { ($0, parent) }
            while let (subject, ancestor) = stack.popLast() {
                guard visited.insert(subject.id).inserted else { continue }
                let row = Row(id: .subject(subject.id), name: subject.name,
                              path: (ancestor.map { $0.path + " › " } ?? "") + subject.name,
                              color: subject.colorHex, parent: ancestor?.id, depth: (ancestor?.depth ?? -1) + 1,
                              resolved: ancestor?.resolved != false && !ambiguous.contains(subject.id))
                add(row)
                for child in (children[subject.id] ?? []).reversed() { stack.append((child, row)) }
            }
        }
        add(Row(id: .unfiled, name: "Unfiled", path: "Unfiled", color: nil, parent: nil, depth: 0))
        for divider in source.dividers.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            guard positions[.divider(divider.id)] == nil else {
                duplicateDividers.insert(divider.id)
                continue
            }
            let row = Row(id: .divider(divider.id), name: divider.name, path: divider.name,
                          color: nil, parent: nil, depth: 0)
            add(row)
            descend(roots[divider.id] ?? [], under: row)
        }
        descend(roots[nil] ?? [], under: nil)
        let unresolved = Row(id: .unresolved, name: "Location unavailable", path: "Location unavailable",
                             color: nil, parent: nil, depth: 0, resolved: false)
        if visited.count < subjects.count {
            add(unresolved)
            for subject in subjects where !visited.contains(subject.id) {
                descend([subject], under: unresolved)
            }
        }
        docs = NoteCardSummary.latestByID(notes).values.filter { $0.isTextDocument && $0.deletedAt == nil }
            .sorted { $0.modifiedAt == $1.modifiedAt ? $0.id.uuidString < $1.id.uuidString : $0.modifiedAt > $1.modifiedAt }
        for note in docs {
            byID[note.id] = note
            if note.isFavorite { favorites.append(note) }
            let key = location(note)
            if key == .unresolved && positions[key] == nil { add(unresolved) }
            direct[key, default: []].append(note)
        }
        for i in rows.indices.reversed() {
            let key = rows[i].id
            rows[i].count += direct[key]?.count ?? 0
            let count = rows[i].count
            if let parent = rows[i].parent, let p = positions[parent] { rows[p].count += count }
        }
    }

    func location(_ note: NoteCardSummary) -> Location {
        guard let id = note.subjectId else { return .unfiled }
        return positions[.subject(id)] == nil ? .unresolved : .subject(id)
    }

    func row(_ key: Location) -> Row? { positions[key].map { rows[$0] } }
    func path(_ note: NoteCardSummary) -> String { row(location(note))?.path ?? "Location unavailable" }
    var destinations: [Row] { rows.filter(\.canCreate) }
    func contents(_ key: Location) -> [NoteCardSummary] { direct[key] ?? [] }

    func visibleRows(expanded: Set<Location>) -> [Row] {
        var visible = Set<Location>()
        return rows.filter { item in
            if let parent = item.parent, !visible.contains(parent) { return false }
            if expanded.contains(item.id) { visible.insert(item.id) }
            return true
        }
    }
}

/// One scene owns a shared list across the two roles. No note names, bodies or editor objects.
struct DocsTabHistory: Codable, Equatable {
    private(set) var open = [UUID]()
    private(set) var closed = [UUID]()
    private(set) var paths = [UUID: [UUID]]()

    mutating func visit(_ id: UUID) {
        closed.removeAll { $0 == id }
        if !open.contains(id) { open.append(id) }
    }

    mutating func remember(_ id: UUID, path: [UUID]) {
        guard open.contains(id) else { return }
        paths[id] = path.isEmpty ? nil : path
    }

    mutating func close(_ id: UUID) {
        guard open.contains(id) else { return }
        open.removeAll { $0 == id }
        closed.insert(id, at: 0)
        if closed.count > 12 { paths[closed.removeLast()] = nil }
    }

    mutating func forget(_ id: UUID) {
        open.removeAll { $0 == id }
        closed.removeAll { $0 == id }
        paths[id] = nil
    }

    mutating func prune(valid: Set<UUID>) {
        open.removeAll { !valid.contains($0) }
        closed.removeAll { !valid.contains($0) }
        paths = paths.filter { valid.contains($0.key) }
    }

    func replacement(excluding occupied: Set<UUID>) -> UUID? {
        open.last { !occupied.contains($0) }
    }

    func restoredRoute(for note: VeritasDocument) -> DocsPageRoute {
        var route = DocsPageRoute()
        if let path = paths[note.id], let blocks = note.textBlocks {
            route.path = path
            _ = route.reconcile(TextBlockIndex(note.richBodyPlainText, saved: blocks))
        }
        return route
    }
}

enum DocsFolderSection: String, CaseIterable, Codable, Identifiable {
    case library = "Library", starred = "Starred", folders = "Folders", tags = "Pinned Tags"
    var id: Self { self }
}

enum DocsFolderShortcut: String, CaseIterable, Codable, Identifiable {
    case create = "New Document", all = "All Docs", tasks = "Tasks", calendar = "Calendar"
    var id: Self { self }
}

struct DocsFolderPreferences: Codable, Equatable {
    var order = DocsFolderSection.allCases
    var hidden = Set<DocsFolderSection>()
    var shortcutsHidden = Set<DocsFolderShortcut>()
    var pins = [String]()

    mutating func pin(_ raw: String) {
        let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" })
        guard !tag.isEmpty, !tag.contains(where: \.isWhitespace),
              !pins.contains(where: { $0.caseInsensitiveCompare(String(tag)) == .orderedSame }) else { return }
        pins.append(String(tag))
    }

    // Compatibility for saved-text pins outside the inline tag grammar.
    static func contains(_ tag: String, in body: String) -> Bool {
        let token = NSRegularExpression.escapedPattern(for: tag)
        let pattern = #"(?<![\p{L}\p{N}\p{M}_/#])#"# + token + #"(?![\p{L}\p{N}\p{M}_/-])"#
        return body.range(of: pattern, options: [.caseInsensitive, .regularExpression]) != nil
    }
}
