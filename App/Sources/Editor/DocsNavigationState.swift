import SwiftUI
import DocumentModel

/// A single mounting, even if the same root is reopened on the same side.
final class DocsPaneLease {
    let id = UUID()
    var retired = false
}

struct DocsPaneScope<Content: View>: View {
    @State private var lease = DocsPaneLease()
    @ViewBuilder let content: (DocsPaneLease) -> Content
    var body: some View { content(lease) }
}

struct DocsNavigationOrigin: Equatable {
    let scene: UUID
    let owner: UUID
    let role: SplitPaneRole
    let note: UUID
    let focus: SplitPaneRole
    let path: [UUID]
    let revision: Int
    let edit: Int
}

struct DocsNavigationTicket: Equatable {
    let id = UUID()
    let origin: DocsNavigationOrigin
    let target: UUID?
    let block: UUID?
}

struct DocsFindState: Equatable {
    var query = ""
    var replacement = ""
    var match = 0
    var options = DocsFindOptions()
}

struct DocsInspectorReturn {
    let destination: [UUID]
    let route: DocsPageRoute
    let position: DocsPagePosition
    let find: DocsFindState
}

struct DocsNavigationState {
    var memory = DocsRailMemory()
    var tab: DocsInspectorTab = .contents
    var find = DocsFindState()
    var route = DocsPageRoute()
    var parents = [UUID: DocsPagePosition]()
    var cells = [UUID: DocsCellOrigin]()
    var history = [DocsInspectorReturn]()
    var position: DocsPagePosition?

    mutating func reconcile(with index: TextBlockIndex) -> Bool {
        let live = Set(index.blocks.map(\.id))
        let pages = Set(index.blocks.filter { $0.kind == .page }.map(\.id))
        memory.foldedIDs.formIntersection(live)
        route.folded.formIntersection(live)
        parents = parents.filter { live.contains($0.key) }
        cells = cells.reduce(into: [UUID: DocsCellOrigin]()) { result, item in
            guard pages.contains(item.key) else { return }
            result[item.key] = DocsCellOrigin(table: item.value.table, cell: item.value.cell,
                                              path: Self.reconciledPath(item.value.path, in: index))
        }
        if let id = memory.outlineRow, !live.contains(id) { memory.outlineRow = nil }
        if let id = memory.taskRow, !live.contains(id) { memory.taskRow = nil }
        let lost = route.reconcile(index)
        if lost { position = nil }
        if find.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { find.match = 0 }
        history = history.compactMap { entry -> DocsInspectorReturn? in
            if entry.destination.isEmpty { return entry }
            guard let last = entry.destination.last, pages.contains(last) else { return nil }
            return DocsInspectorReturn(destination: Self.reconciledPath(entry.destination, in: index),
                                       route: entry.route, position: entry.position, find: entry.find)
        }
        return lost
    }

    private static func reconciledPath(_ path: [UUID], in index: TextBlockIndex) -> [UUID] {
        var reconciled = DocsPageRoute()
        reconciled.path = path
        _ = reconciled.reconcile(index)
        return reconciled.path
    }
}

/// This cache never enters a note, the manifest, or scene restoration data.
struct DocsNavigationCache {
    private var states = [UUID: DocsNavigationState]()
    private var recent = [UUID]()
    subscript(id: UUID) -> DocsNavigationState? {
        get { states[id] }
        set {
            recent.removeAll { $0 == id }
            states[id] = newValue
            if newValue != nil { recent.append(id) }
            if recent.count > 12 { states[recent.removeFirst()] = nil }
        }
    }
}
