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
    var tabData: Binding<Data?> = .constant(nil)
    let perform: @MainActor (DocsNavigationAction) throws -> Void
}

struct DocsNewDocument: Equatable {
    let title: String
    let subject: UUID
    let path: String

    func make(in source: DocsFolderSource, paper: PaperThemeColor, narrow: Bool) throws -> VeritasDocument {
        let key = DocsFolders.Location.subject(subject)
        guard let folder = DocsFolders(source, notes: []).row(key), folder.canCreate,
              folder.path == path else { throw DocsNavigationError.changed }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return VeritasDocument(title: clean.isEmpty ? "Untitled Note" : clean, subjectId: subject,
                               layoutMode: .textDocument, paperSize: .letter, paperPattern: .blank,
                               paperColor: paper, narrowMargins: narrow)
    }
}

enum DocsNavigationAction: Equatable {
    case focus(SplitPaneRole)
    case replace(SplitPaneRole, UUID)
    case openDoc(SplitPaneRole, UUID)
    case create(SplitPaneRole, DocsNewDocument)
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
        create: ((DocsNewDocument) throws -> VeritasDocument)? = nil,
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
        case .create(let role, let request):
            guard let create, current(role)?.layoutMode == .textDocument else { throw DocsNavigationError.changed }
            let note = try create(request)
            guard note.layoutMode == .textDocument, note.deletedAt == nil, note.id != primary,
                  note.id != secondary, note.subjectId == request.subject else { throw DocsNavigationError.changed }
            staged = note
            outgoing = [role]
        case .replace(let role, let id), .openDoc(let role, let id):
            guard id != primary, id != secondary else { throw DocsNavigationError.changed }
            let note: VeritasDocument
            do { note = try load(id) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                throw DocsNavigationError.unavailable
            }
            guard note.id == id, note.deletedAt == nil else { throw DocsNavigationError.unavailable }
            if case .openDoc = action {
                guard note.layoutMode == .textDocument, current(role)?.layoutMode == .textDocument
                else { throw DocsNavigationError.unavailable }
            }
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
        if case .create = action, let staged { try save(staged) }
        publish(staged)
    }
}
