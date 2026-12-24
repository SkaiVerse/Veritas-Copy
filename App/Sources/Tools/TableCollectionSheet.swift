import SwiftUI
import DocumentModel

private struct ConvertTableKey: EnvironmentKey {
    static let defaultValue: ((VeritasTableObject) -> Void)? = nil
}

extension EnvironmentValues {
    var convertTable: ((VeritasTableObject) -> Void)? {
        get { self[ConvertTableKey.self] }
        set { self[ConvertTableKey.self] = newValue }
    }
}

/// A pane owns the route even when dismissing the keyboard clears its cell badge.
struct TableCollectionHost: ViewModifier {
    @Binding var document: VeritasDocument
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    var readOnly = false
    let prepare: () -> Void
    let replace: (TableCollectionSource, VeritasCollection) throws -> Void
    @State private var source: TableCollectionSource?

    func body(content: Content) -> some View {
        content
            .environment(\.convertTable, { table in
                guard !readOnly, source == nil else { return }
                prepare()
                let request = TableCollectionSource(note: document, table: table)
                if request.matches(document) { source = request }
            })
            .sheet(item: $source) { request in
                TableCollectionSheet(source: request, document: $document, store: store,
                                     active: { source?.id == request.id && !readOnly }, replace: replace)
                    .tint(palette.accentBlue)
                    .preferredColorScheme(palette.isDark ? .dark : .light)
            }
            .onChange(of: readOnly) { _, value in if value { source = nil } }
    }
}

private struct TableCollectionSheet: View {
    let source: TableCollectionSource
    @Binding var document: VeritasDocument
    let store: VeritasLibraryStore
    let active: () -> Bool
    let replace: (TableCollectionSource, VeritasCollection) throws -> Void
    @EnvironmentObject private var backupManager: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var headerOverride: Bool?
    @State private var suggestedHeader: Bool?
    private var header: Bool { headerOverride ?? suggestedHeader ?? source.table.hasHeaderRow }
    @State private var keep = true
    @State private var conversion: TableCollectionConversion?
    @State private var mapping = [TableCollectionConversion.Column]()
    @State private var failure: String?
    @State private var loadError: String?
    @State private var confirming = false
    @State private var saving = false
    @State private var savedInLibrary: String?

    var body: some View {
        NavigationStack {
            Group {
                if let savedInLibrary {
                    ContentUnavailableView("Saved in Collections", systemImage: "rectangle.stack",
                                           description: Text(savedInLibrary))
                } else if !source.matches(document) {
                    ContentUnavailableView("The table changed", systemImage: "tablecells",
                                           description: Text("Reopen conversion from the current table."))
                } else {
                    form
                }
            }
            .navigationTitle("Convert to Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(savedInLibrary == nil ? "Cancel" : "Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                if savedInLibrary == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(keep ? "Create" : "Replace…") {
                            if keep { save() } else { confirming = true }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(conversion == nil || !source.matches(document)
                                  || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .confirmationDialog("Replace this table with a shared view?", isPresented: $confirming,
                                titleVisibility: .visible) {
                Button("Create and Replace Table", role: .destructive) { save() }
            } message: {
                Text("The Collection stores values only. The original table, formatting and rotation will be removed from this note. Note undo restores the table and keeps the new Collection in Library.")
            }
            .collectionError($failure)
            .disabled(saving)
            .overlay { if saving { ProgressView("Creating Collection…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
        }
        .interactiveDismissDisabled(saving)
        .onAppear {
            if name.isEmpty { name = document.title }
        }
    }

    private var form: some View {
        Form {
            Section("Whole table") {
                TextField("Collection name", text: $name)
                Toggle("Use first row as field names", isOn: Binding(get: { header }, set: { value in
                    conversion = nil
                    headerOverride = value
                }))
                .disabled(suggestedHeader == nil)
                if let conversion {
                    Text("\(conversion.recordCount) records · \(mapping.count) fields")
                    if conversion.formulaCount > 0 {
                        Text("\(conversion.formulaCount) formulas will be copied as results. The editable formulas stay in the original table.")
                    }
                    if conversion.errorCount > 0 {
                        Label("\(conversion.errorCount) calculation errors will appear as text. Cached results are excluded.",
                              systemImage: "exclamationmark.triangle")
                    }
                } else if let loadError {
                    Text(loadError)
                } else {
                    ProgressView("Checking values…")
                }
            }
            if conversion != nil {
                Section {
                    Toggle("Keep original table", isOn: $keep)
                        .disabled(!source.canReplace(in: document))
                } footer: {
                    if !source.canReplace(in: document) {
                        Text("Formula, grouped, connected and floating text tables stay in the note. Open the copy in Library → Collections.")
                    } else if keep {
                        Text("Create an independent copy in Library → Collections. The note stays unchanged.")
                    } else {
                        Text("Replace this table with a link to the new Collection in one note undo step.")
                    }
                }
                Section {
                    ForEach($mapping) { $column in
                        TableCollectionColumnView(column: $column)
                    }
                } header: {
                    Text("Field names, types and first three rows")
                } footer: {
                    Text("Blank cells stay blank. Numbers use a decimal point. Dates use YYYY-MM-DD. Checkboxes use true or false. Choose Text to keep literal input. Changing the header resets all field suggestions.")
                }
            }
        }
        .task(id: header) {
            if suggestedHeader == nil {
                let suggestion = await Self.headerSuggestion(source.table)
                guard !Task.isCancelled else { return }
                suggestedHeader = suggestion
                if suggestion != source.table.hasHeaderRow { return }
            }
            loadError = nil
            do {
                let result = try await Self.analyze(source.table, header: header)
                try Task.checkCancellation()
                mapping = result.columns
                conversion = result
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }

    nonisolated private static func headerSuggestion(_ table: VeritasTableObject) async -> Bool {
        TableCollectionConversion.suggestsHeader(table)
    }

    nonisolated private static func analyze(_ table: VeritasTableObject, header: Bool) async throws -> TableCollectionConversion {
        try TableCollectionConversion(table, header: header)
    }

    nonisolated private static func build(_ conversion: TableCollectionConversion, name: String,
                                          mapping: [TableCollectionConversion.Column]) async throws -> VeritasCollection {
        try conversion.makeCollection(name: name, mapping: mapping)
    }

    private func save() {
        guard let conversion, !saving, savedInLibrary == nil else { return }
        let replacing = !keep
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                let draft = try await Self.build(conversion, name: name, mapping: mapping)
                guard active(), source.matches(document), !replacing || source.canReplace(in: document) else {
                    throw CollectionPlacementError.stale
                }
                let item = try await store.collections.create(draft)
                backupManager.scheduleAutoSync(store: store)
                if replacing {
                    do {
                        guard active() else { throw CollectionPlacementError.stale }
                        try replace(source, item)
                    } catch {
                        savedInLibrary = "“\(item.name)” was created, but the table changed. Your note was left unchanged. Use Insert Collection to link it."
                        return
                    }
                }
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

private struct TableCollectionColumnView: View {
    @Binding var column: TableCollectionConversion.Column
    @Environment(\.dynamicTypeSize) private var typeSize
    private let types: [CollectionField.Kind] = [.text, .number, .date, .checkbox, .url, .singleChoice, .multipleChoice]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Field \(column.id + 1)", text: $column.name)
                .accessibilityLabel("Field \(column.id + 1) name")
            Picker("Column \(column.id + 1) type", selection: $column.kind) {
                ForEach(types, id: \.self) { kind in
                    Label(kind.label, systemImage: kind.symbol).tag(kind)
                }
            }
            if column.kind == .singleChoice || column.kind == .multipleChoice {
                Text(column.kind == .singleChoice
                     ? "Each cell becomes one option. Spaces around labels and differences in case are ignored."
                     : "Commas separate options. Surrounding spaces, duplicate labels and differences in case are ignored. Use Text for labels containing commas.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !column.examples.isEmpty {
                Text(column.examples.map { $0.isEmpty ? "—" : $0 }.joined(separator: "  ·  "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .accessibilityLabel("Sample values")
                    .accessibilityValue(column.examples.map { $0.isEmpty ? "Blank" : $0 }.joined(separator: ", "))
            }
        }
    }
}
