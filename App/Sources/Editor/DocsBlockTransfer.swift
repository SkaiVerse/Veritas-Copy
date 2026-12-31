import UIKit
import DocumentModel

/// A transfer is a selection of existing paragraphs, never an implicit
/// conversion to plain text. Other owner types keep their own workflows.
struct DocsBlockTransfer {
    enum Failure: LocalizedError {
        case unsupported, changed, referenced, duplicate, incomplete
        var errorDescription: String? {
            switch self {
            case .unsupported: return "Choose ordinary text blocks without tasks, pages or attached content."
            case .changed: return "A document changed. Reopen the selection and check the destination."
            case .referenced: return "Another block links to this selection. Update that link before moving."
            case .duplicate: return "This destination already contains a selected block. Check both documents."
            case .incomplete: return "Not all document links could be checked. Both documents are unchanged."
            }
        }
    }

    let session: DocsBlockSession
    let selection: TextBlockSelection
    let ids: Set<UUID>
    let span: NSRange

    init?(_ session: DocsBlockSession, selection: TextBlockSelection) {
        let snapshot = session.snapshot
        let index = snapshot.index
        guard index.length == snapshot.rich.length,
              selection.range.count == selection.count,
              let current = try? TextBlockSelection(index, from: selection.first, to: selection.last),
              current == selection else { return nil }
        let string = snapshot.rich.string as NSString
        var hasText = false
        for i in selection.range {
            let block = index.blocks[i]
            guard block.kind == .paragraph, block.content == nil, block.task == nil, block.card == nil,
                  block.codeThemeID == nil, block.codeLanguageID == nil, block.isCellPage != true,
                  session.attachments[i] == nil else { return nil }
            let range = index.range(i)
            let line = string.substring(with: range)
            guard TextBlockTask.checklist(line) == nil, !line.contains("\u{fffc}"), !line.contains("\u{c}") else {
                return nil
            }
            if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasText = true }
        }
        guard hasText else { return nil }
        let first = index.starts[selection.first]
        let end = NSMaxRange(TextBlockSnapshot.headingContent(index.range(selection.last), in: string))
        let span = NSRange(location: first, length: end - first)
        var attached = false
        snapshot.rich.enumerateAttribute(.attachment, in: span) { value, _, stop in
            if value != nil { attached = true; stop.pointee = true }
        }
        guard !attached else { return nil }
        self.session = session
        self.selection = selection
        self.ids = Set(index.blocks[selection.range].map(\.id))
        self.span = span
    }

    func verifyReferences(_ links: [TextBlockBacklink], failures: Int) throws {
        guard failures == 0 else { throw Failure.incomplete }
        let owner = session.snapshot.noteID
        for link in links where link.id.target.noteID == owner && ids.contains(link.id.target.blockID) {
            guard link.id.source.noteID == owner, ids.contains(link.id.source.blockID) else {
                throw Failure.referenced
            }
        }
    }

    func destinations(_ cards: [NoteCardSummary], mounted: Set<UUID>) -> [NoteCardSummary] {
        NoteCardSummary.latestByID(cards).values.filter {
            $0.id != session.snapshot.noteID && $0.deletedAt == nil && $0.isTextDocument && !mounted.contains($0.id)
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }
}
