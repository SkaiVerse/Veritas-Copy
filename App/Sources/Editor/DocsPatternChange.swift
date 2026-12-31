import UIKit
import DocumentModel

/// Stage against one live owner. Only the caller may publish, after a checked
/// RTF round trip and a successful save (or the enclosing record transaction).
@MainActor
enum DocsPatternChange {
    enum Target {
        case body(NSRange)
        case all([NSRange])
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
        let started = ProcessInfo.processInfo.systemUptime
        var remaining = 10_000
        var outputBudget = 1_048_576
        var didChange = false
        func charge(_ count: Int) throws {
            try Task.checkCancellation()
            guard count <= remaining, count * replacement.utf16.count <= outputBudget,
                  ProcessInfo.processInfo.systemUptime - started <= 0.25 else {
                throw DocsSearchPattern.Failure.tooMuchWork
            }
            remaining -= count
            outputBudget -= count * replacement.utf16.count
        }
        func replaceBody(_ ranges: [NSRange]) throws {
            guard !ranges.isEmpty else { return }
            try charge(ranges.count)
            guard anchors.count <= 1_000_000 / ranges.count else { throw DocsSearchPattern.Failure.tooMuchWork }
            let source = snapshot.rich.string as NSString
            let result = NSMutableAttributedString()
            var cursor = 0
            var markers = [Int: String]()
            for expected in ranges {
                let row = index.index(at: expected.location)
                let line = TextBlockSnapshot.headingContent(index.range(row), in: source)
                if markers[row] == nil {
                    let old = source.substring(with: line)
                    let marker = DocsMarker(old).text
                    markers[row] = old.hasPrefix("☐ ") ? "☐ " : marker
                }
                guard index.blocks[row].content == nil, NSMaxRange(expected) <= NSMaxRange(line),
                      expected.location >= line.location + (markers[row]?.utf16.count ?? 0),
                      !anchors.values.contains(where: { NSLocationInRange($0, expected) }),
                      source.substring(with: expected).rangeOfCharacter(from: forbidden) == nil else { throw Failure.protected }
                var linked = false
                snapshot.rich.enumerateAttribute(.link, in: expected) { value, _, stop in
                    if value != nil { linked = true; stop.pointee = true }
                }
                guard !linked else { throw Failure.protected }
                if source.substring(with: expected).utf16.elementsEqual(replacement.utf16) { continue }
                result.append(snapshot.rich.attributedSubstring(from: NSRange(location: cursor, length: expected.location - cursor)))
                let attributes = snapshot.rich.attributes(at: expected.location, effectiveRange: nil)
                result.append(NSAttributedString(string: replacement, attributes: attributes))
                cursor = NSMaxRange(expected)
            }
            guard cursor > 0 else { return }
            result.append(snapshot.rich.attributedSubstring(from: NSRange(location: cursor, length: source.length - cursor)))
            let next = TextBlockIndex(result.string, saved: index.blocks)
            guard next.blocks == index.blocks else { throw Failure.protected }
            let rendered = result.string as NSString
            for (row, marker) in markers {
                let changed = rendered.substring(with: TextBlockSnapshot.headingContent(next.range(row), in: rendered))
                if marker == "☐ " {
                    guard changed.hasPrefix(marker) else { throw Failure.protected }
                } else {
                    guard !changed.hasPrefix("☐ "), DocsMarker(changed).text == marker else { throw Failure.protected }
                }
            }
            for expected in ranges.reversed() where expected.length != replacement.utf16.count {
                offsets = offsets.mapValues {
                    CollectionPlacement.shiftedTextIndex($0, replacing: expected, withLength: replacement.utf16.count)
                }
            }
            rich.setAttributedString(result)
            didChange = true
            try charge(0)
        }
        switch target {
        case .body(let expected):
            let hits = try options.checkedRanges(in: rich.string, query: query, index: index, page: page)
            guard hits.contains(expected) else { throw Failure.stale }
            try replaceBody([expected])
        case .all(let displayed):
            let hits = try options.checkedRanges(in: rich.string, query: query, index: index, page: page)
            guard hits == displayed else { throw Failure.stale }
            try replaceBody(hits)
            let allowed = options.rows(in: index, page: page)
            var seen = Set<UUID>()
            for (t, table) in note.tables.enumerated() {
                guard seen.insert(table.id).inserted else { throw Failure.stale }
                if let allowed, !(table.anchorCharIndex.map({ allowed.contains(index.index(at: $0)) }) ?? (page == nil)) {
                    continue
                }
                for (c, cell) in table.cells.enumerated() {
                    if c.isMultiple(of: 64) { try charge(0) }
                    let matches = try options.checkedRanges(in: cell.text, query: query)
                    guard !matches.isEmpty else { continue }
                    guard !table.isLocked, cell.docsPageID == nil, cell.isFormula != true else { throw Failure.protected }
                    try charge(matches.count)
                    let value = NSMutableString(string: cell.text)
                    for match in matches.reversed() { value.replaceCharacters(in: match, with: replacement) }
                    if !cell.text.utf16.elementsEqual((value as String).utf16) {
                        updated.tables[t].cells[c].text = value as String
                        didChange = true
                    }
                }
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
            didChange = true
        }
        try charge(0)
        guard didChange else { throw Failure.unchanged }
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
