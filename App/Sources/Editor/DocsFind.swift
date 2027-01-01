import Foundation
import DocumentModel

/// Reuse immutable compiled expressions across cells and snippets. Never cache
/// document text, matches, owners or navigation destinations here.
private final class DocsFindPattern {
    private static let recent: NSCache<NSString, DocsFindPattern> = {
        let cache = NSCache<NSString, DocsFindPattern>()
        cache.countLimit = 8
        return cache
    }()
    private let value: Result<DocsSearchPattern, Error>

    private init(_ query: String, matchCase: Bool) {
        value = Result { try DocsSearchPattern(query, matchCase: matchCase) }
    }

    static func compile(_ query: String, matchCase: Bool) throws -> DocsSearchPattern {
        guard query.utf16.prefix(129).count <= 128 else { throw DocsSearchPattern.Failure.tooLong }
        let key = ((matchCase ? "C" : "i") + query) as NSString
        if let stored = recent.object(forKey: key) { return try stored.value.get() }
        let stored = DocsFindPattern(query, matchCase: matchCase)
        recent.setObject(stored, forKey: key)
        return try stored.value.get()
    }
}

/// One work budget across a grid search, including formatted cell results.
struct DocsFindTableScan {
    private let start = ProcessInfo.processInfo.systemUptime
    private var remaining = 10_000

    mutating func scan(_ text: String, query: String, options: DocsFindOptions) throws -> [NSRange] {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.systemUptime - start <= 0.1 else {
            throw DocsSearchPattern.Failure.tooMuchWork
        }
        let hits = try options.checkedRanges(in: text, query: query)
        guard hits.count <= remaining else { throw DocsSearchPattern.Failure.tooMuchWork }
        remaining -= hits.count
        return hits
    }
}

/// Shared by the inspector, temporary highlights, navigation and replacement.
/// Row ownership is computed once per index, even for thousands of repeated hits.
struct DocsFindOptions: Hashable, Sendable {
    var pageOnly = false
    var matchCase = false
    var matchAccents = false
    var wholeWords = false
    var regularExpression = false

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
        (try? checkedRanges(in: text, query: query, limit: limit, index: index, page: page)) ?? []
    }

    func checkedRanges(in text: String, query: String, limit: Int = .max,
                       index: TextBlockIndex? = nil, page: UUID? = nil) throws -> [NSRange] {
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
        if regularExpression {
            let pattern = try DocsFindPattern.compile(needle, matchCase: matchCase)
            // With no word/page post-filter the engine can stop at the caller's
            // limit without enumerating thousands of otherwise valid later hits.
            // Keep exact matches for post-filtered queries so rejected candidates
            // never hide a later eligible hit.
            if !wholeWords && allowed == nil {
                return try pattern.ranges(in: text, limit: limit)
            }
            for range in try pattern.ranges(in: text) {
                if wholeWords && (word(at: range.location - 1) || word(at: NSMaxRange(range))) { continue }
                if let allowed, let index, !DocsLists.rows(index, range).allSatisfy(allowed.contains) { continue }
                hits.append(range)
                if hits.count == limit { break }
            }
            return hits
        }
        var start = 0
        while start < source.length && hits.count < limit {
            let found = source.range(of: needle, options: flags,
                                     range: NSRange(location: start, length: source.length - start))
            guard found.location != NSNotFound, found.length > 0 else { break }
            let range = source.rangeOfComposedCharacterSequences(for: found)
            start = NSMaxRange(range)
            if range != found {
                // NSString can stop before the combining accent on the final
                // letter. Include it only for an equivalent complete match.
                // Never expand a partial emoji, joiner or variation selector.
                guard !matchAccents, range.location == found.location else { continue }
                let tail = NSRange(location: NSMaxRange(found), length: range.length - found.length)
                guard source.substring(with: tail).unicodeScalars.allSatisfy({
                    $0.properties.canonicalCombiningClass.rawValue != 0
                }), source.substring(with: range).folding(options: flags, locale: nil)
                    == needle.folding(options: flags, locale: nil) else { continue }
            }
            if wholeWords && (word(at: range.location - 1) || word(at: start)) { continue }
            if let allowed, let index, !DocsLists.rows(index, range).allSatisfy(allowed.contains) { continue }
            hits.append(range)
        }
        return hits
    }

    /// The inspector can outlive the layout it searched. Translate by block identity
    /// only while the matched paragraph still has exactly the same UTF-16 content.
    func relocated(_ range: NSRange, block: UUID, from previous: TextBlockSnapshot,
                   to current: TextBlockSnapshot, query: String, page: UUID?) -> NSRange? {
        guard previous.noteID == current.noteID, range.location >= 0, range.length > 0,
              range.location <= previous.rich.length, range.length <= previous.rich.length - range.location,
              let old = previous.index.blocks.firstIndex(where: { $0.id == block }),
              let new = current.index.blocks.firstIndex(where: { $0.id == block }),
              previous.index.index(at: range.location) == old else { return nil }
        let prior = previous.rich.string as NSString
        let live = current.rich.string as NSString
        let before = TextBlockSnapshot.headingContent(previous.index.range(old), in: prior)
        let after = TextBlockSnapshot.headingContent(current.index.range(new), in: live)
        guard before.length == after.length,
              prior.substring(with: before).utf16.elementsEqual(live.substring(with: after).utf16) else { return nil }
        let offset = range.location - before.location
        guard offset >= 0, offset <= after.length, range.length <= live.length - after.location - offset else { return nil }
        let result = NSRange(location: after.location + offset, length: range.length)
        // Cross-paragraph searches also need to retain every participating block.
        if NSMaxRange(range) > NSMaxRange(before) {
            let oldEnd = previous.index.index(at: NSMaxRange(range) - 1)
            let newEnd = current.index.index(at: NSMaxRange(result) - 1)
            guard previous.index.blocks[old...oldEnd].map(\.id) == current.index.blocks[new...newEnd].map(\.id),
                  prior.substring(with: range).utf16.elementsEqual(live.substring(with: result).utf16) else { return nil }
        }
        guard ranges(in: current.rich.string, query: query, index: current.index, page: page).contains(result) else {
            return nil
        }
        return result
    }

    /// Source results are block destinations, not text ranges in the body.
    func acceptsSource(_ block: UUID, from previous: TextBlockSnapshot, boards: [DocsPrivateBoard],
                       current: TextBlockSnapshot, document: VeritasDocument, query: String, page: UUID?) -> Bool {
        guard previous.noteID == document.id, current.noteID == document.id,
              let old = previous.index.blocks.first(where: { $0.id == block }),
              let row = current.index.blocks.firstIndex(where: { $0.id == block }),
              rows(in: current.index, page: page)?.contains(row) != false,
              let content = current.index.blocks[row].content, content == old.content else { return false }
        if case .whiteboard(let id) = content {
            let freshBoard = DocsPrivateBoardRules.entry(for: id, in: document)
            guard let shown = boards.first(where: { $0.id == id }) else {
                return freshBoard == nil && contains(query, in: content.source)
            }
            guard let fresh = freshBoard, fresh.isSupportedSchema, fresh.revision == shown.revision,
                  fresh.payloadFilename == shown.payloadFilename else { return false }
            if contains(query, in: content.source) { return true }
            guard let text = fresh.searchableText else { return false }
            return contains(query, in: text)
        }
        return contains(query, in: content.source)
    }

    func contains(_ query: String, in text: String) -> Bool {
        !ranges(in: text, query: query, limit: 1).isEmpty
    }
}
