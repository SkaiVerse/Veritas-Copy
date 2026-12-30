import SwiftUI
import UIKit
import DocumentModel

/// Read on demand, without a second task/template database. Keep only projections.
enum TextNoteLibrary {
    static func scan<Item: Sendable>(_ store: VeritasLibraryStore, summaries: [NoteCardSummary],
                                     project: @escaping @Sendable (VeritasDocument) throws -> [Item]) async -> ([Item], Int) {
        let worker = Task.detached(priority: .utility) { () -> ([Item], Int) in
            var result = [Item]()
            var failures = 0
            for summary in NoteCardSummary.latestByID(summaries).values where summary.deletedAt == nil && summary.isTextDocument {
                if Task.isCancelled { break }
                autoreleasepool {
                    guard let doc = try? store.loadDocument(id: summary.id), doc.id == summary.id else {
                        failures += 1
                        return
                    }
                    if doc.deletedAt == nil, doc.layoutMode == .textDocument {
                        do { result.append(contentsOf: try project(doc)) }
                        catch { failures += 1 }
                    }
                }
            }
            return (result, failures)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    private static func readTemplate(_ id: UUID, store: VeritasLibraryStore) throws -> VeritasDocument {
        let source = try store.loadDocument(id: id)
        guard source.id == id, source.isContentTemplate == true,
              source.deletedAt == nil, source.layoutMode == .textDocument else { throw TextBlockError.stale }
        return source
    }

    /// Browsing must not import legacy photos or change any assets.
    static func preview(_ id: UUID, store: VeritasLibraryStore) async throws -> VeritasDocument {
        try await Task.detached(priority: .userInitiated) { try readTemplate(id, store: store) }.value
    }

    static func template(_ id: UUID, store: VeritasLibraryStore,
                         expected: VeritasDocument? = nil) async throws -> VeritasDocument {
        let worker = Task.detached(priority: .userInitiated) {
            var source = try readTemplate(id, store: store)
            if let expected, source != expected { throw TextBlockError.stale }
            for i in source.images.indices {
                try Task.checkCancellation()
                let name = source.images[i].assetFilename
                guard name == (name as NSString).lastPathComponent, !name.isEmpty,
                      name != ".", name != ".." else { throw TextBlockError.cannotSave }
                let url = store.resolveAssetURL(filename: name, noteID: id)
                guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
                if url != store.globalAssetURL(for: name) {
                    source.images[i].assetFilename = try store.importDeduplicatedAsset(from: url)
                }
            }
            try Task.checkCancellation()
            if let expected, !source.images.isEmpty, try readTemplate(id, store: store) != expected {
                throw TextBlockError.stale
            }
            return source
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
}

enum TextTemplatePreset: String, CaseIterable {
    case lab = "Lab Report"
    case revision = "Revision Schedule"
    case expenses = "Expense Tracker"

    var document: VeritasDocument {
        let lines: [String]
        switch self {
        case .lab: lines = ["Lab Report", "Question", "Hypothesis", "Method", "Results", "Conclusion"]
        case .revision: lines = ["Revision Schedule", "○ Review notes", "○ Practice questions", "○ Check answers"]
        case .expenses: lines = ["Expense Tracker", "Expenses"]
        }
        var source = VeritasDocument(title: rawValue, layoutMode: .textDocument,
                                     richBodyPlainText: lines.joined(separator: "\n"))
        source.textBlocks = [TextBlock(kind: .section)] + lines.dropFirst().map { _ in TextBlock(depth: 1) }
        if self == .expenses {
            var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 300, height: 168),
                                           rows: 5, columns: 2, placement: .anchored,
                                           anchorCharIndex: lines[0].utf16.count + 1)
            table.cells[0].text = "Item"
            table.cells[1].text = "Amount"
            table.cells[8].text = "Total"
            table.cells[9].text = "=SUM(B2:B4)"
            table.cells[9].isFormula = true
            source.tables = [table]
        }
        return source
    }
}

struct TextTemplateSheet: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let currentID: UUID
    let designated: Bool
    let toggle: () throws -> Void
    let insert: (VeritasDocument) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sources: [NoteCardSummary]?
    @State private var failures = 0
    @State private var error: String?
    @State private var loading: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section("Insert at Cursor") {
                    ForEach(TextTemplatePreset.allCases, id: \.rawValue) { preset in
                        Button(preset.rawValue) {
                            do { try insert(preset.document) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
                Section {
                    Button(designated ? "Stop Using This Note as a Template" : "Use This Note as a Template") {
                        do { try toggle() }
                        catch { self.error = error.localizedDescription }
                    }
                    if let sources {
                        ForEach(sources) { source in
                            Button { loading = source.id } label: {
                                Label(source.title, systemImage: "doc.richtext")
                            }
                        }
                        if failures > 0 { Text("Some Text Notes could not be read.").foregroundStyle(.secondary) }
                    } else { ProgressView() }
                } header: { Text("My Templates") } footer: {
                    Text("Edit the source Text Note to change future copies. Inserts the rich body, tables, photos and linked Collections. Floating objects anchor at the end. Audio and paper settings stay in the source.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(loading != nil)
            .overlay { if loading != nil { ProgressView() } }
            .navigationTitle("Content Templates")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                let (cards, skipped) = await TextNoteLibrary.scan(store, summaries: summaries) { doc -> [NoteCardSummary] in
                    doc.isContentTemplate == true ? [NoteCardSummary(from: doc)] : []
                }
                sources = cards.filter { $0.id != currentID }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                failures = skipped
            }
            .task(id: loading) {
                guard let id = loading else { return }
                defer { loading = nil }
                do {
                    let template = try await TextNoteLibrary.template(id, store: store)
                    try Task.checkCancellation()
                    try insert(template)
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
