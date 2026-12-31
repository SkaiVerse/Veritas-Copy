import SwiftUI
import UniformTypeIdentifiers
import DocumentModel

private extension CollectionExportRenderer.Format {
    var type: UTType {
        switch self {
        case .pdf: return .pdf
        case .rtf: return .rtf
        case .markdown: return UTType(filenameExtension: "md") ?? .plainText
        case .csv: return .commaSeparatedText
        case .json: return .json
        }
    }
}

private struct CollectionOutputFile: FileDocument {
    static var readableContentTypes: [UTType] { CollectionExportRenderer.Format.allCases.map(\.type) }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CollectionExportError.rendering }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct CollectionExportSheet: View {
    enum Source {
        case collection(VeritasCollection, CollectionSavedView, CollectionStore)
        case note(VeritasDocument, [CollectionReference], VeritasLibraryStore, Bool)
    }
    let source: Source
    var noteIsCurrent: (VeritasDocument) -> Bool = { _ in false }
    @Environment(\.dismiss) private var dismiss
    @State private var complete = false
    @State private var format = CollectionExportRenderer.Format.pdf
    @State private var generation: UUID?
    private var generating: Bool { generation != nil }
    @State private var exporting = false
    @State private var file: CollectionOutputFile?
    @State private var failure: String?
    @State private var separateRecords = false
    @State private var properties = true
    @State private var batch: DocsDailyExport.Delivery?

    private var recordOption: Bool {
        guard case .collection(_, _, let store) = source else { return false }
        return format == .markdown && !store.isRecordDraft
    }

    private var individual: Bool { recordOption && separateRecords }

    private func discardBatch() {
        batch?.discard()
        batch = nil
    }

    private var formats: [CollectionExportRenderer.Format] {
        switch source {
        case .collection: return CollectionExportRenderer.Format.allCases.filter { complete || $0 != .json }
        case .note(let note, _, _, _): return note.layoutMode == .textDocument ? [.pdf, .markdown, .rtf] : [.pdf]
        }
    }

    private var filename: String {
        switch source {
        case .collection(let item, _, _): return item.name.replacingOccurrences(of: "/", with: "-")
        case .note(let note, _, _, _): return note.title.replacingOccurrences(of: "/", with: "-") + " with previews"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch source {
                case .collection(let item, let view, _):
                    Section {
                        Picker("Include", selection: $complete) {
                            Text("Saved view · \(view.name)").tag(false)
                            Text("Complete Collection · \(item.records.count) records").tag(true)
                        }.onChange(of: complete) { _, all in if !all && format == .json { format = .pdf } }
                    } footer: {
                        Text(complete
                             ? "Includes hidden fields, all records, page text and relation IDs. Editable JSON also preserves views and field settings."
                             : "Includes visible fields and matching rows in the saved view, even in collapsed groups. Hidden Kanban lanes and temporary searches are excluded. Repeated cards appear once. Page text and linked records are excluded.")
                    }
                case .note(_, let links, _, _):
                    Section("Shared data") {
                        Text("Include \(links.count) placement previews in this note export? Each excerpt can reveal values from up to three visible fields. Missing or changed previews stop the export.")
                        Text("Ordinary note exports exclude these previews.")
                    }
                }
                Picker("Format", selection: $format) {
                    ForEach(formats, id: \.self) { option in Text(option.rawValue).tag(option) }
                }
                if recordOption {
                    Section {
                        Toggle("One File per Record", isOn: $separateRecords)
                        if separateRecords {
                            Toggle("Properties as Frontmatter", isOn: $properties)
                            if properties {
                                Text(complete ? "Includes field types and stable record IDs."
                                              : "Includes visible field types. Record IDs stay private.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } footer: {
                        if separateRecords {
                            Text("Share Markdown text files in record order. Attachments are excluded. Choose Save to Files in the share sheet to keep a copy.")
                        }
                    }
                }
                if format == .csv {
                    Text("Formula-like text is prefixed with an apostrophe. Use complete JSON for exact values.")
                }
                if generating { ProgressView("Preparing export…") }
            }
            .disabled(generating || exporting)
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { generation = nil; dismiss() }.keyboardShortcut(.cancelAction) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(individual ? "Share Files" : "Save to Files") { generation = UUID() }
                        .disabled(generating || exporting).keyboardShortcut(.defaultAction)
                }
            }
            .fileExporter(isPresented: $exporting, document: file, contentType: format.type, defaultFilename: filename) { result in
                file = nil
                switch result {
                case .success: dismiss()
                case .failure(let error): failure = error.localizedDescription
                }
            }
            .sheet(isPresented: Binding(get: { batch != nil }, set: { if !$0 { discardBatch() } })) {
                if let batch { DocsActivityShareSheet(items: batch.files) }
            }
            .onDisappear { generation = nil; discardBatch() }
            .collectionError($failure)
            .task(id: generation) {
                guard let ticket = generation, !Task.isCancelled else { return }
                defer { if generation == ticket { generation = nil } }
                do {
                    let data: Data
                    switch source {
                    case .collection(let item, let view, let store):
                        if individual {
                            let result = try await CollectionExportRenderer.recordFiles(
                                item: item, view: view, complete: complete, includeProperties: properties, store: store)
                            guard generation == ticket, !Task.isCancelled else {
                                result.discard()
                                return
                            }
                            batch = result
                            return
                        }
                        data = try await CollectionExportRenderer.checkedData(item: item, view: view,
                                                                           complete: complete, format: format, store: store)
                case .note(let note, let links, let store, let theme):
                        guard noteIsCurrent(note) else { throw CollectionPlacementError.stale }
                    data = try await CollectionExportRenderer.noteData(note, links: links, store: store, matchTheme: theme, format: format)
                    guard noteIsCurrent(note) else { throw CollectionPlacementError.stale }
                    }
                    try Task.checkCancellation()
                    guard generation == ticket else { return }
                file = CollectionOutputFile(data)
                    exporting = true
                } catch {
                    if !Task.isCancelled, generation == ticket { failure = collectionErrorMessage(error) }
                }
            }
        }
    }
}
