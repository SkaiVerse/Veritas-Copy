import SwiftUI
import DocumentModel

/// Only query Collections placed in this scope. Never open the global index or edit a record.
struct DocsFindRecords: View {
    struct Placement: Hashable {
        let link: CollectionReference
        let block: UUID
        let path: String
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

    static func placements(_ doc: VeritasDocument, snapshot: TextBlockSnapshot?,
                           options: DocsFindOptions, page: UUID?) -> [Placement] {
        guard let snapshot, snapshot.noteID == doc.id else { return [] }
        let index = snapshot.index
        let rows = options.rows(in: index, page: page)
        let rootTitle = doc.title.isEmpty ? "Document" : doc.title
        return doc.collectionReferences.compactMap { link in
            let row = index.index(at: link.position(in: doc).textIndex)
            guard rows?.contains(row) != false else { return nil }
            let names = DocsPageRoute.ancestors(of: row, in: index).map { idx in
                let raw = String(snapshot.titles[idx].prefix(50)).trimmingCharacters(in: .whitespacesAndNewlines)
                return "\(raw.isEmpty ? "Untitled" : raw) (#\(idx + 1))"
            }
            return Placement(link: link, block: index.blocks[row].id,
                             path: ([rootTitle] + names).joined(separator: " › "))
        }
    }

    static func matches(_ record: CollectionRecord, fields: [CollectionField],
                        query: String, options: DocsFindOptions) -> Bool {
        if options.contains(query, in: record.relationTitle(in: fields)) ||
            options.contains(query, in: record.pageText ?? "") { return true }
        return record.values.values.contains { value in
            switch value {
            case .text(let text), .url(let text): return options.contains(query, in: text)
            default: return false
            }
        }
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
                            Label(hit.label, systemImage: "rectangle.stack").lineLimit(2)
                        }.multilineTextAlignment(.leading)
                    }
                }
                if skipped > 0 {
                    Button("Couldn’t read \(skipped) Collections. Retry") { attempt += 1 }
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
            var found = [Hit]()
            var failures = 0
            for placement in request.placements {
                guard !Task.isCancelled else { return }
                do {
                    let item = try await store.collections.load(id: placement.link.collectionID)
                    for (i, record) in item.records.enumerated() {
                        if i.isMultiple(of: 64) { await Task.yield() }
                        guard !Task.isCancelled else { return }
                        if Self.matches(record, fields: item.fields, query: request.query, options: request.options) {
                            found.append(Hit(placement: placement, revision: item.revision, record: record.id,
                                             label: "\(item.name) › \(record.relationTitle(in: item.fields))"))
                        }
                    }
                } catch { failures += 1 }
            }
            guard !Task.isCancelled else { return }
            matches = found
            skipped = failures
            completed = request
        }
    }
}
