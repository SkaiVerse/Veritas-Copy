import UIKit
import DocumentModel

/// A merge consumes sibling identities. It must never flatten a subtree,
/// reinterpret a checklist or detach a placement that belongs to a row.
struct DocsMerge {
    let session: DocsBlockSession
    let selection: TextBlockSelection

    init?(_ session: DocsBlockSession, selection: TextBlockSelection) {
        let source = session.snapshot
        let index = source.index
        guard selection.count > 1, selection.range.count == selection.count,
              source.rich.length == index.length,
              let checked = try? TextBlockSelection(index, from: selection.first, to: selection.last),
              checked == selection else { return nil }
        let text = source.rich.string as NSString
        for row in selection.range {
            let block = index.blocks[row]
            guard block.kind == .paragraph, block.task == nil, block.content == nil,
                  block.card == nil, block.isCellPage != true,
                  block.codeLanguageID == nil, block.codeThemeID == nil,
                  row == selection.first || block.focusRule != true,
                  session.attachments[row] == nil else { return nil }
            let span = index.range(row)
            let line = text.substring(with: TextBlockSnapshot.headingContent(span, in: text))
            guard TextBlockTask.checklist(line) == nil,
                  DocsMarker(String(line.drop(while: { $0 == " " || $0 == "\t" }))).text.isEmpty,
                  !line.contains("\u{fffc}"), !line.contains("\u{c}") else { return nil }
            var unsafe = false
            source.rich.enumerateAttributes(in: span) { attrs, _, stop in
                let paragraph = attrs[.paragraphStyle] as? NSParagraphStyle
                if attrs[.attachment] != nil || paragraph?.textLists.isEmpty == false {
                    unsafe = true
                    stop.pointee = true
                }
            }
            if unsafe { return nil }
        }
        self.session = session
        self.selection = selection
    }
}

extension DocsMerge {
    var survivor: UUID { session.snapshot.index.blocks[selection.first].id }
    var retired: Set<UUID> {
        Set(session.snapshot.index.blocks[selection.range].dropFirst().map(\.id))
    }

    /// All offsets refer to the live one-character divider representation.
    /// Only CRLF contracts. No anchored object may originate inside this span.
    @MainActor
    func render(in note: VeritasDocument, revision: Int) throws -> (note: VeritasDocument, rich: NSAttributedString) {
        let snapshot = session.snapshot
        let index = snapshot.index
        let rich = snapshot.rich
        guard session.accepts(note, revision: revision),
              note.textBlocks == nil || note.textBlocks == index.blocks,
              TextBlockIndex(rich.string, saved: index.blocks).starts == index.starts else {
            throw TextBlockError.stale
        }
        let first = index.starts[selection.first]
        let end = NSMaxRange(index.range(selection.last))
        let paragraph = rich.attribute(.paragraphStyle, at: first, effectiveRange: nil) as? NSParagraphStyle
        let font = rich.attribute(.font, at: first, effectiveRange: nil) as? UIFont
        let source = rich.string as NSString
        let merged = NSMutableAttributedString(string: "")
        for row in selection.range {
            let span = index.range(row)
            let run = row == selection.last ? span : TextBlockSnapshot.headingContent(span, in: source)
            let segment = NSMutableAttributedString(attributedString: rich.attributedSubstring(from: run))
            if row != selection.first, let font {
                // Keep inline family, emphasis and links. Match the first block's
                // type size and heading weight without promoting leading bold text.
                rich.enumerateAttribute(.font, in: run) { value, range, _ in
                    guard let old = value as? UIFont else { return }
                    var scaled = old.withSize(font.pointSize)
                    if snapshot.levels[selection.first] != nil,
                       let descriptor = scaled.fontDescriptor.withSymbolicTraits(
                           scaled.fontDescriptor.symbolicTraits.union(.traitBold)) {
                        scaled = UIFont(descriptor: descriptor, size: font.pointSize)
                    }
                    segment.addAttribute(.font, value: scaled, range: NSRange(
                        location: range.location - run.location, length: range.length))
                }
            }
            merged.append(segment)
            if row != selection.last {
                var attrs = [NSAttributedString.Key: Any]()
                if let font { attrs[.font] = font }
                merged.append(NSAttributedString(string: "\u{2028}", attributes: attrs))
            }
        }
        let entire = NSRange(location: 0, length: merged.length)
        if let paragraph { merged.addAttribute(.paragraphStyle, value: paragraph, range: entire) }
        else { merged.removeAttribute(.paragraphStyle, range: entire) }
        let result = NSMutableAttributedString(attributedString: rich)
        result.replaceCharacters(in: NSRange(location: first, length: end - first), with: merged)
        let removed = retired
        let target = TextBlockAddress(noteID: note.id, blockID: survivor).url
        var redirect = [NSRange]()
        result.enumerateAttribute(.link, in: NSRange(location: 0, length: result.length)) { value, range, _ in
            guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)),
                  let address = TextBlockAddress(url: url), address.noteID == note.id,
                  removed.contains(address.blockID) else { return }
            redirect.append(range)
        }
        for range in redirect { result.addAttribute(.link, value: target, range: range) }

        var updated = note
        var blocks = index.blocks
        blocks.removeSubrange((selection.first + 1)...selection.last)
        guard TextBlockIndex(result.string, saved: blocks).blocks == blocks else { throw TextBlockError.stale }
        updated.textBlocks = blocks
        let delta = result.length - rich.length
        if delta != 0 {
            func shifted(_ offset: Int) -> Int { offset >= end ? offset + delta : offset }
            for i in note.images.indices where note.images[i].isAnchored {
                updated.images[i].anchorCharIndex = note.images[i].anchorCharIndex.map(shifted)
            }
            for i in note.tables.indices where note.tables[i].isAnchored {
                updated.tables[i].anchorCharIndex = note.tables[i].anchorCharIndex.map(shifted)
            }
            var offsets = [UUID: Int]()
            for ref in note.collectionReferences {
                offsets[ref.id] = shifted(ref.position(in: note).textIndex)
            }
            updated.updateCollectionTextOffsets(offsets)
        }
        return (updated, result)
    }
}

extension DocsMerge {
    enum Failure: LocalizedError {
        case linked, incomplete, changed
        var errorDescription: String? {
            switch self {
            case .linked: return "Another document links to a block that would disappear. Keep the blocks separate or update the link."
            case .incomplete: return "Some documents could not be checked for links. Try again after reopening them."
            case .changed: return "This merge could not preserve the text or links. The original blocks are unchanged."
            }
        }
    }

    func checkReferences(_ rows: [TextBlockBacklink], failures: Int) throws {
        let removed = retired
        let owner = session.snapshot.noteID
        if rows.contains(where: {
            $0.id.source.noteID != owner && $0.id.target.noteID == owner && removed.contains($0.id.target.blockID)
        }) { throw Failure.linked }
        if failures != 0 { throw Failure.incomplete }
    }

    private struct Link: Equatable {
        let range: NSRange
        let url: String
    }

    private static func links(_ rich: NSAttributedString) -> [Link] {
        var result = [Link]()
        rich.enumerateAttribute(.link, in: NSRange(location: 0, length: rich.length)) { value, range, _ in
            guard let value else { return }
            let name = (value as? URL)?.absoluteString ?? String(describing: value)
            result.append(Link(range: range, url: name))
        }
        return result
    }

    /// Refuse a candidate if RTF changed the soft separators, link destinations
    /// or UTF-16 positions. Never use regenerated IDs as a repair strategy.
    @MainActor
    func prepared(in note: VeritasDocument, revision: Int, dark: Bool, width: CGFloat) throws
        -> (note: VeritasDocument, body: DocsInsertionBody) {
        let result = try render(in: note, revision: revision)
        let saved = try TextBlockRTF.saving(result.rich, into: result.note)
        let body = try DocsInsertionBody(saved, focus: survivor, caret: 0, dark: dark, width: width)
        guard result.rich.string.utf16.elementsEqual(body.rich.string.utf16),
              Self.links(result.rich) == Self.links(body.rich) else { throw Failure.changed }
        return (saved, body)
    }
}

extension DocsMerge {
    /// Native text handles can bisect words. Never silently expand them to
    /// include unselected text. A selected final terminator belongs to its row.
    init?(_ session: DocsBlockSession, native range: NSRange, flow: DocsPageFlow) {
        let index = session.snapshot.index
        guard range.location >= 0, range.location < index.length, range.length > 0,
              range.length <= index.length - range.location else { return nil }
        let rows = DocsLists.rows(index, range)
        guard let selection = try? TextBlockSelection(index, from: rows.lowerBound, to: rows.upperBound),
              range.location == index.starts[selection.first],
              range == DocsLists.contentRange(selection, in: session.snapshot) ||
                NSMaxRange(range) == NSMaxRange(index.range(selection.last)),
              selection.range.allSatisfy({ !flow.hidden.contains($0) && !flow.previews.contains($0) })
        else { return nil }
        self.init(session, selection: selection)
    }
}
