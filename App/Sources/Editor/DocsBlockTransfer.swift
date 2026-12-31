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

extension DocsBlockTransfer {
    struct Candidate {
        let source: VeritasDocument
        let destination: VeritasDocument
        let body: DocsInsertionBody
        let focus: UUID
    }

    @MainActor
    func prepare(source: VeritasDocument, destination: VeritasDocument,
                 revision: Int, dark: Bool, width: CGFloat) throws -> Candidate {
        let snap = session.snapshot
        let blocks = snap.index.blocks
        guard session.accepts(source, revision: revision), source.id != destination.id,
              source.textBlocks == nil || source.textBlocks == blocks,
              source.deletedAt == nil, destination.deletedAt == nil,
              source.isPrivateDocBoard != true, destination.isPrivateDocBoard != true,
              source.isContentTemplate != true, destination.isContentTemplate != true,
              destination.layoutMode == .textDocument else { throw Failure.changed }
        let other = try DocsCapture.snapshot(destination)
        guard !other.index.blocks.contains(where: { ids.contains($0.id) }) else { throw Failure.duplicate }
        let moved = blocks[selection.range].map { $0.movedToDocumentRoot() }
        let fragment = NSMutableAttributedString(attributedString: snap.rich.attributedSubstring(from: span))
        // References within the moved run follow their targets. A link from
        // outside this run must never be left pointing at a retired address.
        for link in DocsMerge.links(snap.rich) {
            guard let url = URL(string: link.url), let address = TextBlockAddress(url: url),
                  address.noteID == source.id, ids.contains(address.blockID) else { continue }
            guard link.range.location >= span.location, NSMaxRange(link.range) <= NSMaxRange(span) else {
                throw Failure.referenced
            }
            let local = NSRange(location: link.range.location - span.location, length: link.range.length)
            fragment.addAttribute(.link, value: TextBlockAddress(noteID: destination.id, blockID: address.blockID).url,
                                  range: local)
        }
        let target = NSMutableAttributedString(attributedString: other.rich)
        let empty = target.length == 0 && destination.textBlocks == nil &&
            !destination.images.contains(where: { $0.isAnchored }) &&
            !destination.tables.contains(where: { $0.isAnchored }) && destination.collectionReferences.isEmpty
        if !empty {
            target.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 15.5)]))
        }
        target.append(fragment)
        var next = destination
        next.textBlocks = empty ? moved : other.index.blocks + moved
        next = try TextBlockRTF.saving(target, into: next)
        let saved = try DocsInsertionBody(next, focus: blocks[selection.first].id, caret: 0,
                                          dark: destination.paperColor.isDarkPaper, width: width)
        guard saved.rich.string.utf16.elementsEqual(target.string.utf16),
              DocsMerge.links(saved.rich) == DocsMerge.links(target) else { throw Failure.changed }

        let removal = try TextBlockPlan(snap.index, first: blocks[selection.first].id,
                                        through: blocks[selection.last].id, action: .delete)
        let remaining = try removal.render(snap.rich) { text, _ in NSAttributedString(string: text) }
        let base = try removal.applying(to: source, rendered: remaining.string)
        guard base.images.map(\.id) == source.images.map(\.id),
              base.tables.map(\.id) == source.tables.map(\.id),
              base.collectionReferences.map(\.id) == source.collectionReferences.map(\.id) else {
            throw Failure.unsupported
        }
        let before = try TextBlockRTF.saving(remaining, into: base)
        let body = try DocsInsertionBody(before, focus: removal.destinationID, caret: 0, dark: dark, width: width)
        guard body.rich.string.utf16.elementsEqual(remaining.string.utf16),
              DocsMerge.links(body.rich) == DocsMerge.links(remaining) else { throw Failure.changed }
        return Candidate(source: before, destination: next, body: body, focus: removal.destinationID)
    }
}
