import SwiftUI
import DocumentModel

/// Owned by one editor window. A canvas never registers here.
final class DocsRailSession {
    struct Editor {
        let id: UUID
        var hasDraft: Bool
        let sidebar: Binding<DocsRailMode?>?
        let lease: DocsPaneLease
        let location: @MainActor () -> (path: [UUID], revision: Int, edit: Int)
        var prepareTask: (@MainActor (TextTaskRow) throws -> () -> Void)? = nil
        var planningNote: (@MainActor () -> VeritasDocument?)? = nil
        var dailyExport: (@MainActor () throws -> DocsExportSource)? = nil
        var quickIndex: (@MainActor (String) -> DocsQuickIndex)? = nil
        var backlinks: (@MainActor (UUID, UUID?) -> [TextBlockBacklink]?)? = nil
        var prepareTag: (@MainActor (DocsTagLocation) throws -> () -> Void)? = nil
        let checkpoint: @MainActor () -> Void
        let flush: @MainActor () -> Bool
    }

    var editors: [SplitPaneRole: Editor] = [:]
    var modes: [SplitPaneRole: DocsRailMode] = [:]
    var cache = DocsNavigationCache()
    var pendingTag: DocsTagLocation?
    var contentOccurrence: DocsContentSearch.Occurrence?
    var pendingTask: TextTaskRow?
    private(set) var recentTargets = [DocsQuickTarget]()
    func visited(_ target: DocsQuickTarget) {
        recentTargets.removeAll { $0 == target }
        recentTargets.insert(target, at: 0)
        recentTargets = Array(recentTargets.prefix(12))
    }
    let scene = UUID()
    private(set) var active: DocsNavigationTicket?

    @MainActor func origin(_ role: SplitPaneRole, focus: SplitPaneRole) -> DocsNavigationOrigin? {
        guard let editor = editors[role], !editor.lease.retired else { return nil }
        let location = editor.location()
        return DocsNavigationOrigin(scene: scene, owner: editor.lease.id, role: role, note: editor.id,
                                    focus: focus, path: location.path, revision: location.revision, edit: location.edit)
    }

    func begin(_ ticket: DocsNavigationTicket) throws {
        guard active == nil, ticket.origin.scene == scene else { throw DocsNavigationError.changed }
        active = ticket
    }

    func finish(_ ticket: DocsNavigationTicket) {
        if active?.id == ticket.id { active = nil }
    }

    @MainActor func retire(_ role: SplitPaneRole) {
        guard let editor = editors[role] else { return }
        editor.checkpoint()
        editor.lease.retired = true
        editors[role] = nil
    }
}

struct DocsSplitBridge {
    let session: DocsRailSession
    let role: SplitPaneRole
    let primary: UUID
    let secondary: UUID?
    let currentNotes: [NoteCardSummary]
    var lease = DocsPaneLease()
    var focus: () -> SplitPaneRole = { .primary }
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
        var doc = VeritasDocument(title: clean.isEmpty ? "Untitled Note" : clean, subjectId: subject,
                               layoutMode: .textDocument, paperSize: .letter, paperPattern: .blank,
                               paperColor: paper, narrowMargins: narrow)
        if let data = UserDefaults.standard.data(forKey: DocsSavedStyles.key),
           let styles = DocsSavedStyles.read(data) { styles.applyDefault(to: &doc) }
        return doc
    }
}

enum DocsNavigationAction: Equatable {
    case focus(SplitPaneRole)
    case replace(SplitPaneRole, UUID)
    case openDoc(SplitPaneRole, UUID)
    case block(SplitPaneRole, TextBlockAddress)
    case tag(SplitPaneRole, DocsTagLocation)
    case create(SplitPaneRole, DocsNewDocument)
    case swap
    case close

    func ticket(from origin: DocsNavigationOrigin, primary: UUID, secondary: UUID?) -> DocsNavigationTicket {
        let target: UUID?
        var block: UUID?
        switch self {
        case .block(_, let address): target = address.noteID; block = address.blockID
        case .tag(_, let location): target = location.note; block = location.block
        case .replace(_, let id), .openDoc(_, let id): target = id
        case .focus(let side): target = side == .primary ? primary : secondary
        case .swap: target = origin.role == .primary ? secondary : primary
        case .close: target = primary
        case .create: target = nil
        }
        return DocsNavigationTicket(origin: origin, target: target, block: block)
    }

    static func browse(_ id: UUID, from role: SplitPaneRole, primary: UUID, secondary: UUID?) -> Self {
        if id == primary { return .focus(.primary) }
        if id == secondary { return .focus(.secondary) }
        return .replace(role, id)
    }
}

enum DocsNavigationError: LocalizedError {
    case unavailable, pending, changed, missingBlock

    var errorDescription: String? {
        switch self {
        case .missingBlock: return "The linked paragraph is unavailable. Check the destination Doc."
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
        valid: () -> Bool = { true },
        flush: (SplitPaneRole, VeritasDocument) -> Bool,
        save: (VeritasDocument) throws -> Void,
        publish: (VeritasDocument?) -> Void
    ) throws {
        func validate() throws {
            guard valid(), current(.primary)?.id == primary, current(.secondary)?.id == secondary else {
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
        case .tag(let role, let location):
            guard location.note != primary, location.note != secondary,
                  current(role)?.layoutMode == .textDocument else { throw DocsNavigationError.changed }
            let note = try load(location.note)
            guard note.id == location.note, note.deletedAt == nil, note.layoutMode == .textDocument else {
                throw DocsNavigationError.unavailable
            }
            let rich = DocsQuickIndex.richBody(note)
            let text = rich?.string ?? note.richBodyPlainText
            let index = TextBlockIndex(text, saved: note.textBlocks)
            let tokens = DocsInlineTags.scan(text, index: index, rich: rich)
            guard location.resolve(tokens, text: text) != nil else { throw DocsNavigationError.missingBlock }
            staged = note
            outgoing = [role]
        case .block(let role, let address):
            let peer: SplitPaneRole? = address.noteID == primary ? .primary :
                (address.noteID == secondary ? .secondary : nil)
            let note: VeritasDocument
            if let peer, let live = current(peer) { note = live }
            else { note = try load(address.noteID) }
            guard note.id == address.noteID, note.layoutMode == .textDocument, note.deletedAt == nil,
                  current(role)?.layoutMode == .textDocument,
                  note.textBlocks?.contains(where: { $0.id == address.blockID }) == true else {
                throw DocsNavigationError.missingBlock
            }
            staged = peer == nil ? note : nil
            outgoing = peer == nil ? [role] : []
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
        if case .create = action, let staged {
            try save(staged)
            try validate()
        }
        publish(staged)
    }
}
