import Foundation

public enum TextBlockSearch {
    /// Extra typed rows only. The original rich body, table and image rows keep
    /// their existing FTS treatment. Never expand an independent drawing here.
    public static func terms(in note: VeritasDocument) -> [String] {
        guard note.layoutMode == .textDocument, note.deletedAt == nil else { return [] }
        var terms = [String]()
        var seen = Set<String>()
        if let date = note.dailyDate { terms.append(date.key); seen.insert(date.key) }
        for block in note.textBlocks ?? [] {
            guard let value = source(block), !value.isEmpty, seen.insert(value).inserted else { continue }
            terms.append(value)
        }
        return terms
    }

    private static func source(_ block: TextBlock) -> String? {
        switch block.content {
        case .code(_, let text), .equation(let text): return text
        default: return nil
        }
    }

    /// Look up the current paragraph on open. FTS rows have no TextKit offsets.
    /// An unresolved or legacy hit can still open the note at the normal position.
    public static func destination(in note: VeritasDocument, matched: String, query: String) -> TextBlockAddress? {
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
        } else {
            guard let match = blocks.first(where: { source($0) == matched }) else { return nil }
            block = match
        }
        return TextBlockAddress(noteID: note.id, blockID: block.id)
    }
}
