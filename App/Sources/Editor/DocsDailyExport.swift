import SwiftUI
import DocumentModel

/// Use civil date identities from the same calendar index as Daily Notes.
/// No traversal by elapsed seconds, implicit creation or filename from a title.
struct DocsDailyExport: Equatable {
    struct Entry: Equatable, Identifiable {
        let day: TextNoteDay
        let card: NoteCardSummary
        let filename: String
        var id: UUID { card.id }
    }

    let start: TextNoteDay
    let end: TextNoteDay
    let entries: [Entry]

    init?(cards: [NoteCardSummary], start: TextNoteDay, end: TextNoteDay) {
        guard start <= end else { return nil }
        let calendar = DailyNoteIndex(cards)
        var result = [Entry]()
        for day in calendar.days where day >= start && day <= end {
            let owners = (calendar.entries[day] ?? []).sorted { $0.id.uuidString < $1.id.uuidString }
            for (offset, owner) in owners.enumerated() {
                let suffix = owners.count > 1 ? "-\(offset + 1)" : ""
                result.append(Entry(day: day, card: owner, filename: day.key + suffix + ".md"))
            }
        }
        self.start = start
        self.end = end
        self.entries = result
    }
}

extension DocsDailyExport {
    enum Failure: LocalizedError {
        case changed, size, empty
        var errorDescription: String? {
            switch self {
            case .changed: return "A Daily Note changed or is unavailable. Reopen Calendar and check the range."
            case .size: return "This export is too large. Choose a shorter date range."
            case .empty: return "There are no Daily Notes in this range."
            }
        }
    }

    struct Owners {
        let mounted: Set<UUID>
        let read: @MainActor (UUID) throws -> DocsExportSource
    }

    /// Never substitute an old saved RTF body for an unavailable mounted editor.
    @MainActor
    static func markdown(_ entry: Entry, source: DocsExportSource, includeSubpages: Bool) throws -> Data {
        let doc = source.document
        guard doc.id == entry.card.id, doc.layoutMode == .textDocument, doc.dailyDate == entry.day,
              doc.deletedAt == nil, doc.isPrivateDocBoard != true, doc.isContentTemplate != true else {
            throw Failure.changed
        }
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown, showTitle: true,
                                        showCover: false, includeFrontmatter: true, includeCollectionPreviews: false)
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: includeSubpages, previews: [:])
        let data = Data(payload.text(.markdown).utf8)
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw Failure.size }
        return data
    }

    @MainActor
    func read(_ entry: Entry, store: VeritasLibraryStore, owners: Owners, includeSubpages: Bool) throws -> Data {
        let source: DocsExportSource
        if owners.mounted.contains(entry.id) {
            source = try owners.read(entry.id)
        } else {
            source = try DocsExportSource.folder(entry.card, mounted: owners.mounted, store: store)
        }
        return try Self.markdown(entry, source: source, includeSubpages: includeSubpages)
    }
}

extension DocsDailyExport {
    struct Delivery: Identifiable {
        let id = UUID()
        fileprivate(set) var files = [URL]()

        mutating func appendArchive(_ data: Data, filename: String = "Docs.zip") throws {
            try Task.checkCancellation()
            files.append(try DocsExportFiles.stage(data, filename: filename))
        }

        mutating func append(_ record: CollectionExport.MarkdownRecord) throws {
            try Task.checkCancellation()
            files.append(try DocsExportFiles.stage(record.data, filename: record.filename))
        }

        func discard() {
            let manager = FileManager.default
            let temp = manager.temporaryDirectory.standardizedFileURL
            for file in files {
                let folder = file.deletingLastPathComponent()
                guard UUID(uuidString: folder.lastPathComponent) != nil,
                      folder.deletingLastPathComponent().standardizedFileURL.path == temp.path else { continue }
                try? manager.removeItem(at: folder)
            }
        }
    }

    /// The renderer is main-actor isolated. Yield between owners and discard
    /// the entire selection if any file or exported value changes before handoff.
    @MainActor
    func stage(render: (Entry) throws -> Data) async throws -> Delivery {
        guard !entries.isEmpty else { throw Failure.empty }
        guard entries.count <= 366 else { throw Failure.size }
        var result = Delivery()
        var total = 0
        do {
            for entry in entries {
                try Task.checkCancellation()
                let data = try autoreleasepool { try render(entry) }
                guard data.count <= 64 * 1024 * 1024 - total else { throw Failure.size }
                total += data.count
                let file = try DocsExportFiles.stage(data, filename: entry.filename)
                result.files.append(file)
                await Task.yield()
            }
            for (entry, file) in zip(entries, result.files) {
                try Task.checkCancellation()
                try autoreleasepool {
                    let expected = try render(entry)
                    guard try Data(contentsOf: file, options: .mappedIfSafe) == expected else { throw Failure.changed }
                }
            }
            try Task.checkCancellation()
            return result
        } catch {
            result.discard()
            throw error
        }
    }
}

struct DocsDailyExportSheet: View {
    let store: VeritasLibraryStore
    let cards: [NoteCardSummary]
    let owners: @MainActor () throws -> DocsDailyExport.Owners
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var subpages = false
    @State private var request: UUID?
    @State private var delivery: DocsDailyExport.Delivery?
    @State private var failure: String?

    init(store: VeritasLibraryStore, cards: [NoteCardSummary], day: Date,
         owners: @escaping @MainActor () throws -> DocsDailyExport.Owners) {
        self.store = store
        self.cards = cards
        self.owners = owners
        _start = State(initialValue: day)
        _end = State(initialValue: day)
    }

    private var plan: DocsDailyExport? {
        DocsDailyExport(cards: cards, start: TextNoteDay(start), end: TextNoteDay(end))
    }

    var body: some View {
        let selection = plan
        let count = selection?.entries.count ?? 0
        return NavigationStack {
            List {
                Section {
                    DatePicker("From", selection: $start, displayedComponents: .date)
                    DatePicker("Through", selection: $end, displayedComponents: .date)
                    Toggle("Include Subpages", isOn: $subpages)
                } footer: {
                    Text("One Markdown file per Daily Note, including its title and dates. Media appears as labels. Attachments and Collection records are excluded.")
                }
                if let selection {
                    if count == 0 {
                        Text(DocsDailyExport.Failure.empty.localizedDescription).foregroundStyle(.secondary)
                    } else {
                        Section("Files (\(count))") {
                            ForEach(selection.entries) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.card.title.isEmpty ? "Untitled" : item.card.title).lineLimit(2)
                                    Text(item.filename).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if count > 366 { Text("Choose up to 366 files at a time.").foregroundStyle(.secondary) }
                } else {
                    Text("The end date must be on or after the start date.").foregroundStyle(.secondary)
                }
            }
            .disabled(request != nil)
            .navigationTitle("Export Daily Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) {
                        if request != nil { request = nil }
                        else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if request != nil { ProgressView().accessibilityLabel("Preparing Markdown") }
                    else {
                        Button("Share") { request = UUID() }
                            .disabled(!(1...366).contains(count) || delivery != nil)
                    }
                }
            }
            .task(id: request) {
                guard let token = request, let selection else { return }
                await prepare(selection, token: token)
            }
            .sheet(isPresented: Binding(get: { delivery != nil }, set: { if !$0 { clearFiles() } })) {
                if let delivery { DocsActivityShareSheet(items: delivery.files) }
            }
            .alert("Unable to Export", isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(failure ?? "") }
            .onDisappear { request = nil; clearFiles() }
        }
    }

    @MainActor private func prepare(_ selected: DocsDailyExport, token: UUID) async {
        defer { if request == token { request = nil } }
        let nested = subpages
        do {
            let result = try await selected.stage { entry in
                guard request == token else { throw CancellationError() }
                return try selected.read(entry, store: store, owners: owners(), includeSubpages: nested)
            }
            guard !Task.isCancelled, request == token, selected == plan, subpages == nested else {
                result.discard()
                return
            }
            delivery = result
        } catch is CancellationError {
            return
        } catch {
            if request == token { failure = error.localizedDescription }
        }
    }

    private func clearFiles() {
        delivery?.discard()
        delivery = nil
    }
}
