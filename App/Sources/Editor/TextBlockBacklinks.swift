import SwiftUI
import DocumentModel

/// Incoming links are a read-only projection of the saved rich text. No
/// parallel link database or document writes when browsing the results.
struct TextBlockBacklink: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let source: TextBlockAddress
        let target: TextBlockAddress
    }
    let id: ID
    let title: String
    let excerpt: String

    static func rows(in note: VeritasDocument, to destination: UUID, page: UUID? = nil) throws -> [Self] {
        guard page != nil || note.id != destination, note.layoutMode == .textDocument, note.deletedAt == nil,
              let saved = note.textBlocks, let data = note.richBodyRTFData else { return [] }
        let rich = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        let index = TextBlockIndex(rich.string, saved: saved)
        guard index.blocks == saved else { throw TextBlockError.stale }
        return rows(owner: note.id, title: note.title, rich: rich, index: index, to: destination, page: page)
    }

    static func rows(owner: UUID, title: String, rich: NSAttributedString, index: TextBlockIndex,
                     to destination: UUID, page: UUID?) -> [Self] {
        guard page != nil || owner != destination, rich.length == index.length else { return [] }
        let saved = index.blocks
        let text = rich.string as NSString
        var seen = Set<ID>()
        var result = [Self]()
        rich.enumerateAttribute(.link, in: NSRange(location: 0, length: rich.length)) { value, range, _ in
            guard range.length > 0,
                  let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)),
                  let target = TextBlockAddress(url: url), target.noteID == destination, page == nil || page == target.blockID else { return }
            let first = index.index(at: range.location)
            let last = index.index(at: NSMaxRange(range) - 1)
            let rootTitle = title.isEmpty ? "Untitled" : title
            for i in first...last {
                let source = TextBlockAddress(noteID: owner, blockID: saved[i].id)
                let id = ID(source: source, target: target)
                guard seen.insert(id).inserted else { continue }
                let line = text.substring(with: index.range(i)).trimmingCharacters(in: .whitespacesAndNewlines)
                let ancestors = DocsPageRoute.ancestors(of: i, in: index).compactMap { row -> String? in
                    guard saved[row].kind == .page else { return nil }
                    return text.substring(with: index.range(row)).trimmingCharacters(in: .newlines)
                }
                let title = ([rootTitle] + ancestors).joined(separator: " › ")
                result.append(Self(id: id, title: title, excerpt: String(line.prefix(160))))
            }
        }
        return result
    }
}

/// Registered Docs supply the current attributed body, never an earlier RTF save.
struct DocsBacklinkOwners: Sendable {
    var mounted = Set<UUID>()
    var rows = [UUID: [TextBlockBacklink]]()

    func scan(_ store: VeritasLibraryStore, cards: [NoteCardSummary], destination: UUID,
              page: UUID?) async -> ([TextBlockBacklink], Int) {
        let active = NoteCardSummary.latestByID(cards).values.filter {
            $0.isTextDocument && $0.deletedAt == nil && (page != nil || $0.id != destination)
        }
        let closed = active.filter { !mounted.contains($0.id) }
        let (saved, skipped) = await TextNoteLibrary.scan(store, summaries: closed) { note in
            try TextBlockBacklink.rows(in: note, to: destination, page: page)
        }
        var found = saved
        var failures = skipped
        for card in active where mounted.contains(card.id) {
            guard let links = rows[card.id] else { failures += 1; continue }
            found.append(contentsOf: links)
        }
        found.sort {
            let order = $0.title.localizedStandardCompare($1.title)
            if order != .orderedSame { return order == .orderedAscending }
            if $0.id.source.noteID != $1.id.source.noteID {
                return $0.id.source.noteID.uuidString < $1.id.source.noteID.uuidString
            }
            return $0.id.source.blockID.uuidString < $1.id.source.blockID.uuidString
        }
        return (found, failures)
    }

    @MainActor static func valid(_ id: TextBlockBacklink.ID, page: UUID?, store: VeritasLibraryStore,
                                 live: @MainActor () -> DocsBacklinkOwners) async -> Bool {
        let owner = id.source.noteID
        let current = live()
        if current.mounted.contains(owner) {
            return current.rows[owner]?.contains { $0.id == id } == true
        }
        let present = await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled, let source = try? store.loadDocument(id: owner), source.id == owner,
                  let rows = try? TextBlockBacklink.rows(in: source, to: id.target.noteID, page: page) else { return false }
            return rows.contains { $0.id == id }
        }.value
        return present && !Task.isCancelled && !live().mounted.contains(owner)
    }
}

struct TextBlockBacklinks: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let destination: UUID
    let targets: Set<UUID>
    var page: UUID? = nil
    var seed: DocsFindState? = nil
    var live: @MainActor () -> DocsBacklinkOwners = { DocsBacklinkOwners() }
    let open: (TextBlockAddress) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var results: [TextBlockBacklink]?
    @State private var failures = 0
    @State private var query = ""
    @State private var selected: TextBlockBacklink.ID?
    @State private var stale = false

    var body: some View {
        NavigationStack {
            List {
                if let results {
                    let options = seed?.options ?? DocsFindOptions()
                    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let filtered = results.filter {
                        trimmed.isEmpty || options.contains(trimmed, in: $0.title) || options.contains(trimmed, in: $0.excerpt)
                    }
                    if filtered.isEmpty {
                        Text(query.isEmpty ? "No links from other Text Notes." : "No matching links.")
                    }
                    ForEach(filtered) { row in
                        Button { selected = row.id } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(row.title, systemImage: "arrow.up.left").font(.headline)
                                Text(row.excerpt).foregroundStyle(.primary).lineLimit(3)
                                if !targets.contains(row.id.target.blockID) {
                                    Text("Linked paragraph unavailable").font(.caption)
                                }
                            }
                        }
                        .accessibilityHint("Open the paragraph that links here")
                    }
                    if failures > 0 { Text("Some Text Notes could not be read.") }
                } else { ProgressView("Finding links…") }
            }
            .disabled(selected != nil)
            .navigationTitle(page == nil ? "Block Backlinks" : "Links to This Page · \(results?.count ?? 0)")
            .searchable(text: $query, prompt: "Note or paragraph")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .alert("This link is no longer available.", isPresented: $stale) { Button("OK") {} }
            .task(id: destination) {
                query = seed?.query ?? ""
                let (found, skipped) = await live().scan(store, cards: summaries, destination: destination, page: page)
                guard !Task.isCancelled else { return }
                results = found
                failures = skipped
            }
            .task(id: selected) {
                guard let id = selected else { return }
                defer { selected = nil }
                let valid = await DocsBacklinkOwners.valid(id, page: page, store: store, live: live)
                guard !Task.isCancelled else { return }
                guard valid else {
                    results?.removeAll { $0.id == id }
                    stale = true
                    return
                }
                dismiss()
                open(id.source)
            }
        }
    }
}
