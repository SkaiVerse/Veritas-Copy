import Foundation
import SwiftUI
import DocumentModel

/// Frozen review list for a single subtree or all active Docs. A displayed
/// breadcrumb is never interpreted as a path or used to infer membership.
struct DocsFolderExport: Equatable {
    typealias Location = DocsFolders.Location
    struct Entry: Identifiable, Equatable {
        let card: NoteCardSummary
        let path: String
        var id: UUID { card.id }
    }

    enum Failure: LocalizedError {
        case unresolved, size, changed
        var errorDescription: String? {
            switch self {
            case .unresolved: return "A folder is missing or ambiguous. Check the Library or select a different folder."
            case .size: return "Choose a smaller or less deeply nested folder."
            case .changed: return "A Doc or folder changed or is unavailable. Reopen Export and review the list."
            }
        }
    }

    let root: Location?
    let title: String
    let entries: [Entry]

    init(_ folders: DocsFolders, root: Location?) throws {
        self.root = root
        if let root {
            guard let selected = folders.row(root), selected.resolved else { throw Failure.unresolved }
            title = selected.name
        } else {
            title = "All Docs"
        }
        var result = [Entry]()
        var paths = [Location: String]()
        var ambiguous = Set<Location>()
        var index = 0
        for row in folders.rows {
            if case .divider(let id) = row.id, folders.duplicateDividers.contains(id) {
                ambiguous.insert(row.id)
            }
            if let parent = row.parent, ambiguous.contains(parent) { ambiguous.insert(row.id) }
            guard row.count > 0 else { continue }
            let prefix: String
            if root == row.id || (root == nil && row.parent == nil) {
                prefix = ""
            } else if let parent = row.parent, let parentPath = paths[parent] {
                prefix = parentPath
            } else { continue }
            guard row.resolved, !ambiguous.contains(row.id) else { throw Failure.unresolved }
            index += 1
            let path = prefix + "F\(index)-" + Self.component(row.name) + "/"
            guard path.utf8.count <= 800 else { throw Failure.size }
            paths[row.id] = path
            for card in folders.contents(row.id).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
                guard result.count < 1000 else { throw Failure.size }
                let file = path + "D\(result.count + 1)-" + Self.component(card.title) + ".md"
                result.append(Entry(card: card, path: file))
            }
        }
        let expected = root.flatMap { folders.row($0)?.count } ?? folders.docs.count
        guard result.count == expected else { throw Failure.unresolved }
        entries = result
    }

    private static func component(_ title: String) -> String {
        let blocked = CharacterSet.controlCharacters.union(.illegalCharacters)
            .union(.newlines).union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        var name = ""
        var remaining = 96
        for character in title.precomposedStringWithCanonicalMapping {
            let value = character.unicodeScalars.contains(where: blocked.contains) ? "-" : String(character)
            guard value.utf8.count <= remaining else { break }
            name += value
            remaining -= value.utf8.count
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return clean.isEmpty ? "Untitled" : clean
    }
}

extension DocsFolderExport {
    private typealias Snapshot = VeritasLibraryStore.RestoreSnapshot

    /// Hash closed files in one batch away from the main actor. Mounted values
    /// are taken only from their current editor, even if a disk copy exists.
    private func baseline(_ store: VeritasLibraryStore, ids: [UUID]) async throws -> Snapshot? {
        guard !ids.isEmpty else { return nil }
        try Task.checkCancellation()
        let snapshot = try store.taskEditSnapshot(for: ids)
        let manifest = snapshot.manifest
        let folders = DocsFolders(.init(dividers: manifest.dividers, subjects: manifest.subjects),
                                  notes: manifest.summaries)
        let saved = try DocsFolderExport(folders, root: root)
        guard saved.title == title, saved.entries.map(\.id) == entries.map(\.id) else { throw Failure.changed }
        let closed = Set(ids)
        for (old, new) in zip(saved.entries, entries) where closed.contains(old.id) {
            guard old.path == new.path, old.card == Self.persisted(new.card) else { throw Failure.changed }
        }
        return snapshot
    }

    private static func persisted(_ card: NoteCardSummary) -> NoteCardSummary {
        var expected = card
        expected.createdAt = Date(timeIntervalSince1970: floor(card.createdAt.timeIntervalSince1970))
        expected.modifiedAt = Date(timeIntervalSince1970: floor(card.modifiedAt.timeIntervalSince1970))
        return expected
    }

    private func load(_ store: VeritasLibraryStore, id: UUID, from snapshot: Snapshot) async throws -> VeritasDocument {
        try Task.checkCancellation()
        return try store.readExportDocument(id, from: snapshot)
    }

    @MainActor private func markdown(_ entry: Entry, source: DocsExportSource, live: Bool, nested: Bool) throws -> Data {
        let doc = source.document
        let expected = live ? entry.card : Self.persisted(entry.card)
        guard source.pageID == nil, source.selection.isEmpty, NoteCardSummary(from: doc) == expected,
              doc.layoutMode == .textDocument, doc.deletedAt == nil, doc.isPrivateDocBoard != true,
              doc.isContentTemplate != true else { throw Failure.changed }
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown, showTitle: true,
                                        showCover: false, includeFrontmatter: true, includeCollectionPreviews: false)
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: nested, previews: [:])
        let bytes = Data(payload.text(.markdown).utf8)
        guard !bytes.isEmpty, bytes.count <= 8 * 1024 * 1024 else { throw Failure.size }
        return bytes
    }

    private func package(_ parts: [DocsOutputArchive.Part]) async throws -> DocsDailyExport.Delivery {
        let bytes = try DocsOutputArchive.encode(parts)
        var result = DocsDailyExport.Delivery()
        try result.appendArchive(bytes)
        return result
    }

    @MainActor
    func stage(store: VeritasLibraryStore, nested: Bool,
               owners: @MainActor () throws -> DocsDailyExport.Owners) async throws -> DocsDailyExport.Delivery {
        guard !entries.isEmpty, !store.isRecordDraft else { throw Failure.changed }
        let mounted = try owners().mounted
        let closed = entries.map(\.id).filter { !mounted.contains($0) }
        let initial = try await baseline(store, ids: closed)
        var parts = [DocsOutputArchive.Part]()
        var remaining = 64 * 1024 * 1024
        for entry in entries {
            try Task.checkCancellation()
            let current = try owners()
            guard current.mounted == mounted else { throw Failure.changed }
            let bytes: Data
            if mounted.contains(entry.id) {
                bytes = try markdown(entry, source: current.read(entry.id), live: true, nested: nested)
            } else {
                guard let initial else { throw Failure.changed }
                let note = try await load(store, id: entry.id, from: initial)
                bytes = try autoreleasepool {
                    guard let source = DocsExportSource(document: note, snapshot: try DocsCapture.snapshot(note),
                                                        route: DocsPageRoute()) else { throw Failure.changed }
                    return try markdown(entry, source: source, live: false, nested: nested)
                }
            }
            guard bytes.count <= remaining else { throw Failure.size }
            remaining -= bytes.count
            parts.append(.init(path: entry.path, data: bytes))
            await Task.yield()
        }
        let delivery = try await package(parts)
        do {
            if let initial {
                guard let final = try await baseline(store, ids: closed),
                      initial.matchesExportRevision(final) else { throw Failure.changed }
            }
            try Task.checkCancellation()
            let current = try owners()
            guard current.mounted == mounted else { throw Failure.changed }
            for (entry, part) in zip(entries, parts) where mounted.contains(entry.id) {
                guard try markdown(entry, source: current.read(entry.id), live: true, nested: nested) == part.data
                else { throw Failure.changed }
            }
            return delivery
        } catch {
            delivery.discard()
            throw error
        }
    }
}

struct DocsFolderExportSheet: View {
    let store: VeritasLibraryStore
    let selection: @MainActor () throws -> DocsFolderExport
    let owners: @MainActor () throws -> DocsDailyExport.Owners
    @Environment(\.dismiss) private var dismiss
    @State private var review: DocsFolderExport?
    @State private var nested = false
    @State private var request: UUID?
    @State private var delivery: DocsDailyExport.Delivery?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if let review {
                    Section {
                        Toggle("Include Subpages", isOn: $nested)
                    } footer: {
                        Text("One Markdown file per Doc in a ZIP, including titles and dates. Subfolders are included. Media appears as labels. Attachments, empty folders and Collection records are excluded.")
                    }
                    Section("Files (\(review.entries.count))") {
                        ForEach(review.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.card.title.isEmpty ? "Untitled" : entry.card.title)
                                Text(entry.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.secondary) }
            }
            .disabled(request != nil)
            .navigationTitle(review?.title ?? "Export Docs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if request == nil { dismiss() } else { request = nil }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if request != nil { ProgressView().accessibilityLabel("Preparing ZIP") }
                    else {
                        Button("Share ZIP") { request = UUID() }
                            .disabled(review?.entries.isEmpty != false || delivery != nil)
                    }
                }
            }
            .onAppear {
                guard review == nil else { return }
                do { review = try selection() } catch { failure = error.localizedDescription }
            }
            .task(id: request) {
                if let token = request, let review { await prepare(review, token: token) }
            }
            .sheet(isPresented: Binding(get: { delivery != nil }, set: { if !$0 { discard() } })) {
                if let delivery { DocsActivityShareSheet(items: delivery.files) }
            }
            .onDisappear { request = nil; discard() }
        }
    }

    @MainActor private func prepare(_ plan: DocsFolderExport, token: UUID) async {
        defer { if token == request { request = nil } }
        failure = nil
        let include = nested
        do {
            guard try selection() == plan else { throw DocsFolderExport.Failure.changed }
            let output = try await plan.stage(store: store, nested: include, owners: owners)
            do {
                try Task.checkCancellation()
                guard request == token, include == nested, try selection() == plan else {
                    throw DocsFolderExport.Failure.changed
                }
                delivery = output
            } catch {
                output.discard()
                throw error
            }
        } catch is CancellationError {
            return
        } catch {
            if request == token { failure = error.localizedDescription }
        }
    }

    private func discard() {
        delivery?.discard()
        delivery = nil
    }
}
