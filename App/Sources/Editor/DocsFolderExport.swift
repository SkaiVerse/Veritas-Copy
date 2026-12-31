import Foundation
import DocumentModel

/// Frozen review list for a single subtree or all active Docs. A displayed
/// breadcrumb is never interpreted as a path or used to infer membership.
struct DocsFolderExport: Equatable {
    typealias Location = DocsFolders.Location
    struct Entry: Identifiable, Equatable {
        let card: NoteCardSummary
        let path: String
        var id: UUID { card.id }
    }

    enum Failure: LocalizedError {
        case unresolved, size, changed
        var errorDescription: String? {
            switch self {
            case .unresolved: return "A folder is missing or ambiguous. Check the Library or select a different folder."
            case .size: return "Choose a smaller or less deeply nested folder."
            case .changed: return "A Doc or folder changed or is unavailable. Reopen Export and review the list."
            }
        }
    }

    let root: Location?
    let title: String
    let entries: [Entry]

    init(_ folders: DocsFolders, root: Location?) throws {
        self.root = root
        if let root {
            guard let selected = folders.row(root), selected.resolved else { throw Failure.unresolved }
            title = selected.name
        } else {
            title = "All Docs"
        }
        var result = [Entry]()
        var paths = [Location: String]()
        var ambiguous = Set<Location>()
        var index = 0
        for row in folders.rows {
            if case .divider(let id) = row.id, folders.duplicateDividers.contains(id) {
                ambiguous.insert(row.id)
            }
            if let parent = row.parent, ambiguous.contains(parent) { ambiguous.insert(row.id) }
            guard row.count > 0 else { continue }
            let prefix: String
            if root == row.id || (root == nil && row.parent == nil) {
                prefix = ""
            } else if let parent = row.parent, let parentPath = paths[parent] {
                prefix = parentPath
            } else { continue }
            guard row.resolved, !ambiguous.contains(row.id) else { throw Failure.unresolved }
            index += 1
            let path = prefix + "F\(index)-" + Self.component(row.name) + "/"
            guard path.utf8.count <= 800 else { throw Failure.size }
            paths[row.id] = path
            for card in folders.contents(row.id).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
                guard result.count < 1000 else { throw Failure.size }
                let file = path + "D\(result.count + 1)-" + Self.component(card.title) + ".md"
                result.append(Entry(card: card, path: file))
            }
        }
        let expected = root.flatMap { folders.row($0)?.count } ?? folders.docs.count
        guard result.count == expected else { throw Failure.unresolved }
        entries = result
    }

    private static func component(_ title: String) -> String {
        let blocked = CharacterSet.controlCharacters.union(.illegalCharacters)
            .union(.newlines).union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        var name = ""
        var remaining = 96
        for character in title.precomposedStringWithCanonicalMapping {
            let value = character.unicodeScalars.contains(where: blocked.contains) ? "-" : String(character)
            guard value.utf8.count <= remaining else { break }
            name += value
            remaining -= value.utf8.count
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return clean.isEmpty ? "Untitled" : clean
    }
}
