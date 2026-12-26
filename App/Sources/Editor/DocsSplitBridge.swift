import SwiftUI
import DocumentModel

/// Owned by one editor window. A canvas never registers here.
final class DocsRailSession {
    struct Editor {
        let id: UUID
        var hasDraft: Bool
        let sidebar: Binding<DocsRailMode?>?
        let flush: @MainActor () -> Bool
    }

    var editors: [SplitPaneRole: Editor] = [:]
    var modes: [SplitPaneRole: DocsRailMode] = [:]
}

struct DocsSplitBridge {
    let session: DocsRailSession
    let role: SplitPaneRole
    let primary: UUID
    let secondary: UUID?
    let currentNotes: [NoteCardSummary]
    let perform: @MainActor (DocsNavigationAction) throws -> Void
}

enum DocsNavigationAction: Equatable {
    case focus(SplitPaneRole)
    case replace(SplitPaneRole, UUID)
    case swap
    case close

    static func browse(_ id: UUID, from role: SplitPaneRole, primary: UUID, secondary: UUID?) -> Self {
        if id == primary { return .focus(.primary) }
        if id == secondary { return .focus(.secondary) }
        return .replace(role, id)
    }
}

enum DocsNavigationError: LocalizedError {
    case unavailable, pending, changed

    var errorDescription: String? {
        switch self {
        case .unavailable: return "This note is no longer available. Reopen the sidebar to refresh."
        case .pending: return "Finish the current edit or recording before switching notes."
        case .changed: return "The open notes changed. Please select the note again."
        }
    }
}

/// Synchronous by design. No pane mutation until the destination and outgoing
/// documents have all been checked. Always read the binding again after flush.
enum DocsNavigationTransaction {
    @MainActor static func run(
        _ action: DocsNavigationAction, primary: UUID, secondary: UUID?,
        current: (SplitPaneRole) -> VeritasDocument?,
        load: (UUID) throws -> VeritasDocument,
        flush: (SplitPaneRole, VeritasDocument) -> Bool,
        save: (VeritasDocument) throws -> Void,
        publish: (VeritasDocument?) -> Void
    ) throws {
        func validate() throws {
            guard current(.primary)?.id == primary, current(.secondary)?.id == secondary else {
                throw DocsNavigationError.changed
            }
        }
        try validate()
        let staged: VeritasDocument?
        let outgoing: [SplitPaneRole]
        switch action {
        case .focus(let role):
            guard current(role) != nil else { throw DocsNavigationError.changed }
            staged = nil
            outgoing = []
        case .replace(let role, let id):
            guard id != primary, id != secondary else { throw DocsNavigationError.changed }
            let note = try load(id)
            guard note.id == id, note.deletedAt == nil else { throw DocsNavigationError.unavailable }
            staged = note
            outgoing = current(role) == nil ? [] : [role]
        case .swap, .close:
            guard secondary != nil else { throw DocsNavigationError.changed }
            staged = nil
            outgoing = action == .swap ? [.primary, .secondary] : [.secondary]
        }
        for role in outgoing {
            try validate()
            guard let before = current(role), flush(role, before) else { throw DocsNavigationError.pending }
            try validate()
            guard let updated = current(role), updated.deletedAt == nil else { throw DocsNavigationError.changed }
            try save(updated)
        }
        try validate()
        publish(staged)
    }
}
