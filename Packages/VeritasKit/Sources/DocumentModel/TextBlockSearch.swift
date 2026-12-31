import Foundation

public enum TextBlockSearch {
    /// Extra typed rows only. The original rich body, table and image rows keep
    /// their existing FTS treatment. Never expand standalone linked boards here.
    /// Live Doc-owned private boards referenced by a block route through the parent Doc.
    public static func terms(in note: VeritasDocument, includePrivateBoards: Bool = true) -> [String] {
        guard note.layoutMode == .textDocument, note.deletedAt == nil else { return [] }
        var terms = [String]()
        var seen = Set<String>()
        func add(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            terms.append(trimmed)
        }
        if let date = note.dailyDate { add(date.key) }
        let boardsByID = Dictionary(
            (note.docsPrivateBoards ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for block in note.textBlocks ?? [] {
            if let value = source(block) {
                add(value)
            } else if includePrivateBoards, case .whiteboard(let boardID) = block.content,
                      let board = boardsByID[boardID] {
                add(board.title)
                if let body = board.searchableText {
                    add(body)
                }
            }
        }
        return terms
    }

    private static func source(_ block: TextBlock) -> String? {
        switch block.content {
        case .code(_, let text), .equation(let text): return text
        default: return nil
        }
    }

    public static func destination(in note: VeritasDocument, boardID: UUID, revision: Int) -> TextBlockAddress? {
        guard note.layoutMode == .textDocument, note.deletedAt == nil,
              let entries = note.docsPrivateBoards?.filter({ $0.id == boardID }),
              entries.count == 1, entries[0].isSupportedSchema, entries[0].revision == revision else { return nil }
        let matches = (note.textBlocks ?? []).filter { block in
            if case .whiteboard(let id) = block.content { return id == boardID }
            return false
        }
        guard matches.count == 1 else { return nil }
        return TextBlockAddress(noteID: note.id, blockID: matches[0].id)
    }

    /// Look up the current paragraph on open. FTS rows have no TextKit offsets.
    /// An unresolved or legacy hit can still open the note at the normal position.
    public static func destination(in note: VeritasDocument, matched: String, query: String,
                                   allowLegacyBoardFallback: Bool = true) -> TextBlockAddress? {
        guard note.layoutMode == .textDocument, note.deletedAt == nil, !matched.isEmpty,
              let blocks = note.textBlocks else { return nil }
        let index = TextBlockIndex(note.richBodyPlainText, saved: blocks)
        guard index.blocks == blocks else { return nil }
        let block: TextBlock
        if matched == note.richBodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines) {
            let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return nil }
            let range = (note.richBodyPlainText as NSString).range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive])
            guard range.location != NSNotFound else { return nil }
            block = blocks[index.index(at: range.location)]
        } else if let match = blocks.first(where: { source($0) == matched }) {
            block = match
        } else {
            guard allowLegacyBoardFallback else { return nil }
            // D02.3: Resolve hits coming from a live Doc-owned private whiteboard back to
            // its exact `.whiteboard(board.id)` block inside the parent Doc.
            let boardsByID = Dictionary(
                (note.docsPrivateBoards ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidates = blocks.compactMap { candidate -> (block: TextBlock, body: String, title: String)? in
                guard case .whiteboard(let boardID) = candidate.content,
                      let board = boardsByID[boardID] else { return nil }
                return (candidate,
                        (board.searchableText ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                        board.title.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            // Prefer the exact indexed term over an earlier board that merely contains the query phrase.
            var boardMatch = candidates.first { !$0.body.isEmpty && $0.body == matched }
            if boardMatch == nil {
                boardMatch = candidates.first { $0.title == matched }
            }
            if boardMatch == nil, !phrase.isEmpty {
                boardMatch = candidates.first {
                    !$0.body.isEmpty && matched.localizedCaseInsensitiveContains(phrase) &&
                        $0.body.localizedCaseInsensitiveContains(phrase)
                }
            }
            if boardMatch == nil, !phrase.isEmpty {
                boardMatch = candidates.first {
                    matched.localizedCaseInsensitiveContains(phrase) &&
                        $0.title.localizedCaseInsensitiveContains(phrase)
                }
            }
            guard let boardMatch else { return nil }
            block = boardMatch.block
        }
        return TextBlockAddress(noteID: note.id, blockID: block.id)
    }
}
