import Foundation

public extension VeritasCollection {
    func searchRow(id: UUID) -> CollectionViewResult.Row? {
        guard deletedAt == nil, let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        return CollectionViewResult.Row(id: id, index: index)
    }
}

public struct CollectionSearchHit: Identifiable, Sendable {
    public let collectionID: UUID
    public let recordID: UUID?
    public let collection: String
    public let title: String
    public let snippet: String
    public var id: String { collectionID.uuidString + "/" + (recordID?.uuidString ?? "") }
}

public struct CollectionSearchResult: Sendable {
    public private(set) var hits = [CollectionSearchHit]()
    public fileprivate(set) var unavailable = 0
    public fileprivate(set) var hasMore = false

    fileprivate mutating func add(_ hit: CollectionSearchHit) { hits.append(hit) }
}

extension CollectionValue {
    /// Non-localized interchange values. Relations stay shallow even in cycles.
    func readable(choices: [UUID: String]) -> String {
        switch self {
        case .text(let value), .url(let value): return value
        case .number(let value):
            let raw = String(value)
            return raw.hasSuffix(".0") ? String(raw.dropLast(2)) : raw
        case .date(let y, let m, let d): return String(format: "%04d-%02d-%02d", y, m, d)
        case .checkbox(let checked): return checked ? "true" : "false"
        case .singleChoice(let id): return choices[id] ?? ""
        case .multipleChoice(let ids): return ids.compactMap { choices[$0] }.joined(separator: ", ")
        case .relation(let links): return links.map { "\($0.collectionID)/\($0.recordID)" }.joined(separator: ", ")
        }
    }
}

/// A transient projection of the library, never of note placements. Only one
/// projection per Collection and only while the search UI is alive.
public actor CollectionSearchIndex {
    private struct Entry {
        let id: UUID?
        let title: String
        let text: String
    }
    private struct Projection {
        let name: String
        var entries = [Entry]()
        var cost = 0
        mutating func append(_ entry: Entry) {
            cost += 128 + entry.title.utf8.count + entry.text.utf8.count
            entries.append(entry)
        }
    }

    private let store: CollectionStore
    private var cache = [CollectionStore.SearchFile: Projection]()
    private let budget: Int

    public init(store: CollectionStore, budget: Int = 16 * 1024 * 1024) {
        self.store = store
        self.budget = max(0, budget)
    }

    private(set) var retainedCost = 0

    private static func match(_ entry: Entry, query: String, id: UUID, name: String,
                              limit: Int, result: inout CollectionSearchResult) {
        guard let range = entry.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return }
        guard result.hits.count < limit else {
            result.hasMore = true
            return
        }
        let start = entry.text.index(range.lowerBound, offsetBy: -24, limitedBy: entry.text.startIndex) ?? entry.text.startIndex
        let snippet = String(entry.text[start...].prefix(128)).replacingOccurrences(of: "\n", with: " · ")
        result.add(CollectionSearchHit(collectionID: id, recordID: entry.id, collection: name,
                                       title: entry.title, snippet: snippet))
    }

    /// Search as we build. Large files that cannot fit never retain a second
    /// full projection. Stop after the first result beyond the requested page.
    private func scan(_ item: VeritasCollection, query: String, limit: Int, space: Int,
                      result: inout CollectionSearchResult) throws -> Projection? {
        guard item.deletedAt == nil else { return Projection(name: "", cost: 128) }
        var projection: Projection? = space > 0 ? Projection(name: item.name) : nil
        func visit(_ entry: Entry) {
            Self.match(entry, query: query, id: item.id, name: item.name, limit: limit, result: &result)
            projection?.append(entry)
            if let size = projection?.cost, size > space { projection = nil }
        }
        let names = [item.name] + item.fields.map(\.name)
        visit(Entry(id: nil, title: item.name, text: names.joined(separator: "\n")))
        let choices = Dictionary(uniqueKeysWithValues: item.fields.flatMap(\.choices).map { ($0.id, $0.name) })
        for record in item.records {
            try Task.checkCancellation()
            if result.hasMore { return nil }
            var parts = [String]()
            for field in item.fields {
                guard let value = record.values[field.id] else { continue }
                if case .checkbox(let checked) = value {
                    parts.append(checked ? "true Checked" : "false Unchecked")
                } else {
                    parts.append(value.readable(choices: choices))
                }
            }
            if let body = record.pageText { parts.append(body) }
            visit(Entry(id: record.id, title: record.relationTitle(in: item.fields), text: parts.joined(separator: "\n")))
        }
        return projection
    }

    public func search(_ input: String, limit: Int = 50) async throws -> CollectionSearchResult {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = CollectionSearchResult()
        guard !query.isEmpty, limit > 0 else { return result }
        let (files, failures) = try await store.searchFiles()
        try Task.checkCancellation()
        result.unavailable = failures
        let live = Set(files)
        cache = cache.filter { live.contains($0.key) }
        retainedCost = cache.values.reduce(0) { $0 + $1.cost }
        for file in files {
            try Task.checkCancellation()
            if let existing = cache[file] {
                for entry in existing.entries {
                    try Task.checkCancellation()
                    Self.match(entry, query: query, id: file.id, name: existing.name, limit: limit, result: &result)
                    if result.hasMore { break }
                }
            } else {
                do {
                    let item = try await store.load(id: file.id)
                    try Task.checkCancellation()
                    // Another caller may have populated this actor during the read.
                    let space = budget - retainedCost
                    if let snapshot = try scan(item, query: query, limit: limit, space: space, result: &result),
                       snapshot.cost <= space {
                        retainedCost -= cache.updateValue(snapshot, forKey: file)?.cost ?? 0
                        retainedCost += snapshot.cost
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    result.unavailable += 1
                }
            }
            if result.hasMore { break }
        }
        return result
    }
}
