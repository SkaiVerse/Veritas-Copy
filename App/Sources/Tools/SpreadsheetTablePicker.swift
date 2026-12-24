import SwiftUI
import UniformTypeIdentifiers
import DocumentModel
import FileParsers

/// In-note import is additive. Selecting a part never replaces an existing grid.
struct SpreadsheetTablePicker: View {
    let insert: (VeritasTableObject) -> Void
    @State private var choosing = false
    @State private var file: URL?
    @State private var parts: [SpreadsheetTableImporter.Part] = []
    @State private var failure: String?

    var body: some View {
        List {
            Button("Choose XLSX File…") { choosing = true }
                .disabled(file != nil)
            if file != nil { ProgressView("Reading workbook") }
            if let failure { Text(failure).foregroundStyle(.red) }
            if !parts.isEmpty {
                Section {
                    ForEach(parts) { part in
                        let table = part.table
                        Button {
                            var template = table
                            template.rect.height = min(template.rect.height, max(48, Double(table.rows) * 40))
                            insert(template)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(part.name)
                                Text("\(table.rows) rows, \(table.columns) columns")
                                    .font(.caption).foregroundStyle(.secondary)
                                if table.cells.contains(where: \.hasUnsupportedFormula) {
                                    Text("Contains unsupported formulas").font(.caption)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Insert one table")
                } footer: {
                    Text("Long worksheets repeat the first row in each part. Formulas that need another part are marked unsupported. Cached results are for reference only.")
                }
            }
        }
        .navigationTitle("Import Excel Table")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
            do {
                file = try result.get()
                failure = nil
                parts = []
            } catch {
                failure = error.localizedDescription
            }
        }
        .task(id: file) {
            guard let url = file else { return }
            let load = Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                try Task.checkCancellation()
                let workbook = try XLSXParser.parse(data)
                return try SpreadsheetTableImporter.parts(from: workbook, shouldCancel: { Task.isCancelled })
            }
            do {
                let loaded = try await withTaskCancellationHandler {
                    try await load.value
                } onCancel: { load.cancel() }
                guard !Task.isCancelled else { return }
                parts = loaded
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            file = nil
        }
    }
}
