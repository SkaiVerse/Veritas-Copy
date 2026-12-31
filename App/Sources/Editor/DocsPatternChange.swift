import UIKit
import DocumentModel

/// Stage against one live owner. Only the caller may publish, after a checked
/// RTF round trip and a successful save (or the enclosing record transaction).
@MainActor
enum DocsPatternChange {
    enum Target {
        case body(NSRange)
        case cell(UUID, Int, Int, NSRange)
    }

    enum Failure: LocalizedError {
        case protected, stale, unchanged

        var errorDescription: String? {
            switch self {
            case .protected: return "Edit this structure, link or protected cell at its source."
            case .stale: return "The search results changed. Choose the match again."
            case .unchanged: return "No text changed."
            }
        }
    }

    static func prepare(_ target: Target, note: VeritasDocument, snapshot: TextBlockSnapshot,
                        options: DocsFindOptions, page: UUID?, query: String, replacement: String,
                        anchors: [UUID: Int]) throws -> (note: VeritasDocument, text: String) {
        guard note.id == snapshot.noteID, options.regularExpression,
              note.textBlocks == nil || note.textBlocks == snapshot.index.blocks else { throw Failure.stale }
        let forbidden = CharacterSet.newlines.union(CharacterSet(charactersIn: "\u{FFFC}\u{0}"))
        guard replacement.rangeOfCharacter(from: forbidden) == nil,
              replacement.utf16.count <= 4096 else { throw Failure.protected }
        var updated = note
        let rich = NSMutableAttributedString(attributedString: snapshot.rich)
        var offsets = anchors
        let index = snapshot.index
        switch target {
        case .body(let expected):
            let hits = try options.checkedRanges(in: rich.string, query: query, index: index, page: page)
            guard hits.contains(expected) else { throw Failure.stale }
            let source = rich.string as NSString
            let row = index.index(at: expected.location)
            let line = TextBlockSnapshot.headingContent(index.range(row), in: source)
            let old = source.substring(with: line)
            let relative = NSRange(location: expected.location - line.location, length: expected.length)
            let marker = DocsMarker(old).text
            guard index.blocks[row].content == nil, NSMaxRange(expected) <= NSMaxRange(line),
                  relative.location >= marker.utf16.count,
                  !anchors.values.contains(where: { NSLocationInRange($0, expected) }),
                  source.substring(with: expected).rangeOfCharacter(from: forbidden) == nil else { throw Failure.protected }
            let changed = (old as NSString).replacingCharacters(in: relative, with: replacement)
            guard DocsMarker(changed).text == marker else { throw Failure.protected }
            guard !changed.utf16.elementsEqual(old.utf16) else { throw Failure.unchanged }
            var link: Any?
            rich.enumerateAttribute(.link, in: expected) { value, _, stop in
                if let value { link = value; stop.pointee = true }
            }
            guard link == nil else { throw Failure.protected }
            let attributes = rich.attributes(at: expected.location, effectiveRange: nil)
            rich.replaceCharacters(in: expected, with: NSAttributedString(string: replacement, attributes: attributes))
            offsets = offsets.mapValues {
                CollectionPlacement.shiftedTextIndex($0, replacing: expected, withLength: replacement.utf16.count)
            }
        case let .cell(id, row, column, expected):
            let tables = note.tables.indices.filter { note.tables[$0].id == id }
            guard tables.count == 1, let t = tables.first else { throw Failure.stale }
            let table = note.tables[t]
            if let allowed = options.rows(in: index, page: page) {
                guard table.anchorCharIndex.map({ allowed.contains(index.index(at: $0)) }) ?? (page == nil)
                else { throw Failure.stale }
            }
            let cells = table.cells.indices.filter { table.cells[$0].row == row && table.cells[$0].col == column }
            guard cells.count == 1, let c = cells.first else { throw Failure.stale }
            let cell = table.cells[c]
            guard !table.isLocked, cell.docsPageID == nil, cell.isFormula != true else { throw Failure.protected }
            guard try options.checkedRanges(in: cell.text, query: query).contains(expected) else { throw Failure.stale }
            let changed = (cell.text as NSString).replacingCharacters(in: expected, with: replacement)
            guard !cell.text.utf16.elementsEqual(changed.utf16) else { throw Failure.unchanged }
            updated.tables[t].cells[c].text = changed
        }
        updated.textBlocks = index.blocks
        updated.updateCollectionTextOffsets(offsets)
        for i in updated.images.indices where updated.images[i].isAnchored {
            if let value = offsets[updated.images[i].id] { updated.images[i].anchorCharIndex = value }
        }
        for t in updated.tables.indices where updated.tables[t].isAnchored {
            if let value = offsets[updated.tables[t].id] { updated.tables[t].anchorCharIndex = value }
        }
        return (try TextBlockRTF.saving(rich, into: updated), rich.string)
    }
}
