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
        let text = rich.string as NSString
        var seen = Set<ID>()
        var result = [Self]()
        rich.enumerateAttribute(.link, in: NSRange(location: 0, length: rich.length)) { value, range, _ in
            guard range.length > 0,
                  let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)),
                  let target = TextBlockAddress(url: url), target.noteID == destination, page == nil || page == target.blockID else { return }
            let first = index.index(at: range.location)
            let last = index.index(at: NSMaxRange(range) - 1)
            let rootTitle = note.title.isEmpty ? "Untitled" : note.title
            for i in first...last {
                let source = TextBlockAddress(noteID: note.id, blockID: saved[i].id)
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

struct TextBlockBacklinks: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let destination: UUID
    let targets: Set<UUID>
    var page: UUID? = nil
    var seed: DocsFindState? = nil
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
                let target = destination, pageID = page
                let (found, skipped) = await TextNoteLibrary.scan(store, summaries: summaries) { note in
                    try TextBlockBacklink.rows(in: note, to: target, page: pageID)
                }
                guard !Task.isCancelled else { return }
                results = found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                failures = skipped
            }
            .task(id: selected) {
                guard let id = selected else { return }
                defer { selected = nil }
                let library = store, pageID = page
                let valid = await Task.detached(priority: .userInitiated) {
                    guard let source = try? library.loadDocument(id: id.source.noteID),
                          let rows = try? TextBlockBacklink.rows(in: source, to: id.target.noteID, page: pageID) else { return false }
                    return rows.contains { $0.id == id }
                }.value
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
