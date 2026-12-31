import SwiftUI
import DocumentModel

/// Only query Collections placed in this scope. Never open the global index or edit a record.
struct DocsFindRecords: View {
    struct Placement: Hashable {
        let link: CollectionReference
        let block: UUID
        let path: String

        func accepts(_ collection: VeritasCollection) -> Bool {
            collection.id == link.collectionID && collection.deletedAt == nil &&
                collection.views.contains { $0.id == link.viewID }
        }
    }
    private struct Request: Hashable {
        let owner: UUID
        let placements: [Placement]
        let query: String
        let options: DocsFindOptions
        let attempt: Int
    }
    private struct Hit: Identifiable {
        let placement: Placement
        let revision: UUID
        let record: UUID
        let label: String
        let snippet: String
        var id: String { "\(placement.link.id)/\(record)" }
    }
    let store: VeritasLibraryStore
    let document: VeritasDocument
    let snapshot: TextBlockSnapshot?
    let page: UUID?
    let query: String
    let options: DocsFindOptions
    let open: (UUID, DocsRecordDestination) -> Void
    @State private var attempt = 0
    @State private var completed: Request?
    @State private var matches = [Hit]()
    @State private var skipped = 0
    @State private var limitedRecords = 0

    static func placements(_ doc: VeritasDocument, snapshot: TextBlockSnapshot?,
                           options: DocsFindOptions, page: UUID?) -> [Placement] {
        guard let snapshot, snapshot.noteID == doc.id else { return [] }
        let index = snapshot.index
        let rows = options.rows(in: index, page: page)
        let rootTitle = doc.title.isEmpty ? "Document" : doc.title
        return doc.collectionReferences.compactMap { link in
            guard case let .text(offset) = link.position(in: doc).anchor,
                  (0...snapshot.rich.length).contains(offset) else { return nil }
            let row = index.index(at: offset)
            guard index.blocks.indices.contains(row), rows?.contains(row) != false else { return nil }
            let names = DocsPageRoute.ancestors(of: row, in: index).map { idx in
                let raw = String(snapshot.titles[idx].prefix(50)).trimmingCharacters(in: .whitespacesAndNewlines)
                return "\(raw.isEmpty ? "Untitled" : raw) (#\(idx + 1))"
            }
            return Placement(link: link, block: index.blocks[row].id,
                             path: ([rootTitle] + names).joined(separator: " › "))
        }
    }

    /// Both the old block and the reference can survive an edit while no longer
    /// pointing at each other. Recompute the scoped association before navigation.
    static func accepts(_ link: CollectionReference, at block: UUID, in document: VeritasDocument,
                        snapshot: TextBlockSnapshot?, options: DocsFindOptions, page: UUID?) -> Bool {
        placements(document, snapshot: snapshot, options: options, page: page).contains {
            $0.link == link && $0.block == block
        }
    }

    static func matches(_ record: CollectionRecord, fields: [CollectionField],
                        query: String, options: DocsFindOptions) -> Bool {
        snippet(record, fields: fields, query: query, options: options) != nil
    }

    /// Use the full value, even when the visible title ends before the match.
    static func snippet(_ record: CollectionRecord, fields: [CollectionField],
                        query: String, options: DocsFindOptions, onLimit: () -> Void = {}) -> String? {
        var limited = false
        func excerpt(_ text: String) -> String? {
            let ranges: [NSRange]
            if options.regularExpression {
                do { ranges = try options.checkedRanges(in: text, query: query, limit: 1) }
                catch {
                    if !limited { limited = true; onLimit() }
                    return nil
                }
            } else {
                ranges = options.ranges(in: text, query: query, limit: 1)
            }
            guard let match = ranges.first else { return nil }
            let source = text as NSString
            return DocsInspectorProjection.occurrenceSnippet(in: source, range: match,
                rowRange: NSRange(location: 0, length: source.length))
        }
        if let body = record.pageText, let match = excerpt(body) { return match }
        func value(_ id: UUID) -> String? {
            switch record.values[id] {
            case .text(let text)?, .url(let text)?: return excerpt(text)
            default: return nil
            }
        }
        for field in fields {
            if let match = value(field.id) { return match }
        }
        if !record.values.isEmpty {
            let known = Set(fields.map(\.id))
            for id in record.values.keys.filter({ !known.contains($0) }).sorted(by: { $0.uuidString < $1.uuidString }) {
                if let match = value(id) { return match }
            }
        }
        return excerpt(record.relationTitle(in: fields))
    }

    private func highlighted(_ value: String) -> Text {
        Text(DocsInspectorProjection.highlighted(value, query: query, options: options, tint: .accentColor))
    }

    var body: some View {
        let request = Request(owner: document.id,
                              placements: Self.placements(document, snapshot: snapshot, options: options, page: page),
                              query: query, options: options, attempt: attempt)
        LazyVStack(alignment: .leading, spacing: 8) {
            if completed == request {
                ForEach(matches) { hit in
                    Button {
                        open(hit.placement.block, .init(link: hit.placement.link,
                             route: .init(action: .record(hit.record), revision: hit.revision)))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(hit.placement.path).foregroundStyle(.secondary)
                            Label { highlighted(hit.label) } icon: { Image(systemName: "rectangle.stack") }
                                .lineLimit(2)
                            highlighted(hit.snippet).foregroundStyle(.secondary).lineLimit(2)
                        }.multilineTextAlignment(.leading)
                    }
                }
                if limitedRecords > 0 {
                    Text("Pattern limits reached in \(limitedRecords) records. Use Text to search their full content.")
                        .foregroundStyle(.secondary)
                }
                if skipped > 0 {
                    Button("Couldn’t read \(skipped) Collection placements. Retry") { attempt += 1 }
                }
            } else if !request.placements.isEmpty { ProgressView("Searching records") }
        }
        .font(.caption)
        .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
            if let id = event.object as? UUID, request.placements.contains(where: { $0.link.collectionID == id }) {
                attempt += 1
            }
        }
        .task(id: request) {
            // Read once per owner, preserving the route and order of every placement.
            let groups = Dictionary(grouping: request.placements, by: \.link.collectionID)
            var results = [UUID: [Hit]]()
            var visited = Set<UUID>()
            var failures = 0
            var limited = 0
            for first in request.placements {
                guard !Task.isCancelled else { return }
                let id = first.link.collectionID
                guard visited.insert(id).inserted, let placements = groups[id] else { continue }
                do {
                    let item = try await store.collections.load(id: id)
                    guard !Task.isCancelled else { return }
                    let valid = placements.filter { $0.accepts(item) }
                    failures += placements.count - valid.count
                    guard !valid.isEmpty else { continue }
                    for (i, record) in item.records.enumerated() {
                        if i.isMultiple(of: 64) { await Task.yield() }
                        guard !Task.isCancelled else { return }
                        if let snippet = Self.snippet(record, fields: item.fields, query: request.query,
                                                      options: request.options, onLimit: { limited += 1 }) {
                            let label = "\(item.name) › \(record.relationTitle(in: item.fields))"
                            for placement in valid {
                                results[placement.link.id, default: []].append(
                                    Hit(placement: placement, revision: item.revision, record: record.id, label: label, snippet: snippet))
                            }
                        }
                    }
                } catch { failures += placements.count }
            }
            guard !Task.isCancelled else { return }
            matches = request.placements.flatMap { results[$0.link.id] ?? [] }
            limitedRecords = limited
            skipped = failures
            completed = request
        }
    }
}
