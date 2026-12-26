import Foundation
import DocumentModel

/// Shared by the inspector, temporary highlights, navigation and replacement.
/// Row ownership is computed once per index, even for thousands of repeated hits.
struct DocsFindOptions: Hashable, Sendable {
    var pageOnly = false
    var matchCase = false
    var matchAccents = false
    var wholeWords = false

    func rows(in index: TextBlockIndex, page: UUID?) -> Set<Int>? {
        guard pageOnly else { return nil }
        var result = Set<Int>()
        var stack: [(depth: Int, id: UUID)] = []
        for (i, block) in index.blocks.enumerated() {
            while let last = stack.last, last.depth >= block.depth { stack.removeLast() }
            if block.kind == .page { stack.append((block.depth, block.id)) }
            if stack.last?.id == page { result.insert(i) }
        }
        return result
    }

    func ranges(in text: String, query: String, limit: Int = .max,
                index: TextBlockIndex? = nil, page: UUID? = nil) -> [NSRange] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, limit > 0 else { return [] }
        let source = text as NSString
        var flags: NSString.CompareOptions = []
        if !matchCase { flags.insert(.caseInsensitive) }
        if !matchAccents { flags.insert(.diacriticInsensitive) }
        let allowed = index.flatMap { rows(in: $0, page: page) }
        func word(at offset: Int) -> Bool {
            guard offset >= 0, offset < source.length else { return false }
            let cluster = source.substring(with: source.rangeOfComposedCharacterSequence(at: offset))
            return cluster == "_" || cluster.first?.isLetter == true || cluster.first?.isNumber == true
        }
        var hits = [NSRange]()
        var start = 0
        while start < source.length && hits.count < limit {
            let range = source.range(of: needle, options: flags,
                                     range: NSRange(location: start, length: source.length - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            start = NSMaxRange(range)
            guard source.rangeOfComposedCharacterSequences(for: range) == range else { continue }
            if wholeWords && (word(at: range.location - 1) || word(at: start)) { continue }
            if let allowed, let index, !DocsLists.rows(index, range).allSatisfy(allowed.contains) { continue }
            hits.append(range)
        }
        return hits
    }

    func contains(_ query: String, in text: String) -> Bool {
        !ranges(in: text, query: query, limit: 1).isEmpty
    }
}
