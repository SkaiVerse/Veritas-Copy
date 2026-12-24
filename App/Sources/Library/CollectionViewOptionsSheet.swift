import SwiftUI
import DocumentModel

/// The sheet owns a value copy. Even confirmed filter edits remain local until Apply.
struct CollectionViewOptionsSheet: View {
    @State private var draft: CollectionViewDraft
    let fields: [CollectionField]
    let save: @MainActor (CollectionEdit) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var condition: CollectionFilterDraft?
    @State private var failure: String?
    @State private var saving = false

    init(draft: CollectionViewDraft, fields: [CollectionField],
         save: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        _draft = State(initialValue: draft)
        self.fields = fields
        self.save = save
    }

    private var config: CollectionViewConfiguration { draft.view.configuration }
    private var sortable: [CollectionField] { fields.filter { $0.kind != .relation } }

    var body: some View {
        NavigationStack {
            Form {
                if draft.action != .rename { layoutPicker }
                if draft.action == .options {
                    filters
                    sorting
                    if draft.view.layout != .kanban { grouping }
                    presentation
                    CollectionSummaryOptions(configuration: $draft.view.configuration, fields: fields)
                    Section {
                        Button("Reset View Options") {
                            draft.view.configuration = .init()
                            draft.setLayout(draft.view.layout, fields: fields)
                        }
                        .disabled(config == .init())
                    } footer: {
                        Text("Settings apply only to this view. Older versions of Veritas cannot open Collections with custom view settings.")
                    }
                } else {
                    Section {
                        TextField("View name", text: $draft.view.name)
                    } footer: {
                        if draft.action == .duplicate {
                            Text("The new view shares these records and has its own copy of the view options.")
                        }
                    }
                }
            }
            .navigationTitle(draft.action.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.action == .options ? "Apply" : "Save") { submit() }.keyboardShortcut("s")
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .overlay { if saving { ProgressView() } }
            .collectionError($failure)
            .sheet(item: $condition) { input in
                CollectionFilterSheet(draft: input, fields: fields) { rule in
                    if let index = input.index {
                        draft.view.configuration.filters[index] = rule
                    } else {
                        draft.view.configuration.filters.append(rule)
                    }
                }
            }
        }
    }

    private var layoutPicker: some View {
        let eligible = fields.filter(\.supportsBoard)
        return Section {
            Picker("Layout", selection: Binding(get: { draft.view.layout }, set: {
                draft.setLayout($0, fields: fields)
            })) {
                Text("Table").tag(CollectionSavedView.Layout.table)
                Text("Gallery").tag(CollectionSavedView.Layout.gallery)
                if !eligible.isEmpty { Text("Kanban").tag(CollectionSavedView.Layout.kanban) }
            }.pickerStyle(.segmented)
            if draft.view.layout == .kanban {
                Picker("Columns", selection: Binding(get: { config.grouping?.fieldID }, set: { id in
                    if let id { draft.view.configuration.grouping = CollectionSort(id) }
                })) {
                    ForEach(eligible) { field in Text(field.name).tag(Optional(field.id)) }
                }
                Toggle("Ascending column order", isOn: Binding(get: { config.grouping?.ascending ?? true }, set: {
                    draft.view.configuration.grouping?.ascending = $0
                }))
            }
        } footer: {
            if eligible.isEmpty {
                Text("Add a single or multiple choice field to use Kanban.")
            }
            if draft.view.layout == .kanban {
                Text("Drag a card or use Move. A multiple choice card can appear in several columns. Moving changes the source choice and keeps the others.")
            } else if draft.view.layout == .gallery {
                Text("The first visible field is the card title. Use Fields in View Options to choose and order properties.")
            }
            if draft.view.layout != .table {
                Text("Older versions of Veritas cannot open Collections with Gallery or Kanban views.")
            }
        }
    }

    private func submit() {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                try config.validate(fields: fields)
                if draft.view.layout == .kanban { _ = try draft.view.boardField(in: fields) }
                try await save(draft.edit())
                dismiss()
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private var filters: some View {
        Section("Filters") {
            if !config.filters.isEmpty {
                Picker("Match", selection: $draft.view.configuration.mode) {
                    Text("All conditions").tag(CollectionFilterMode.all)
                    Text("Any condition").tag(CollectionFilterMode.any)
                }
            }
            ForEach(Array(config.filters.enumerated()), id: \.offset) { index, rule in
                if let field = fields.first(where: { $0.id == rule.fieldID }) {
                    HStack {
                        Button {
                            condition = CollectionFilterDraft(field: field, index: index, rule: rule)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(field.name).foregroundStyle(.primary)
                                Text(rule.summary(field)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            draft.view.configuration.filters.remove(at: index)
                            if config.filters.isEmpty { draft.view.configuration.mode = .all }
                        } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                            .accessibilityLabel("Remove filter on \(field.name)")
                    }.buttonStyle(.borderless)
                }
            }
            Button("Add Filter", systemImage: "plus") {
                if let first = fields.first { condition = CollectionFilterDraft(field: first) }
            }.disabled(fields.isEmpty)
            if !config.filters.isEmpty {
                Button("Clear Filters") {
                    draft.view.configuration.filters = []
                    draft.view.configuration.mode = .all
                }
            }
        }
    }

    private var sorting: some View {
        Section("Sort priority") {
            ForEach(Array(config.sorts.enumerated()), id: \.element.fieldID) { index, sort in
                if let field = fields.first(where: { $0.id == sort.fieldID }) {
                    VStack(alignment: .leading) {
                        Text("\(index + 1). \(field.name)")
                        HStack {
                            Button(sort.ascending ? "Ascending" : "Descending") {
                                draft.view.configuration.sorts[index].ascending.toggle()
                            }.accessibilityHint("Reverse sort direction")
                            Spacer()
                            moves(field.name, index: index, count: config.sorts.count) {
                                draft.moveSort(field.id, by: $0)
                            }
                            Button(role: .destructive) {
                                draft.view.configuration.sorts.remove(at: index)
                            } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                                .accessibilityLabel("Remove sort on \(field.name)")
                        }.buttonStyle(.borderless)
                    }
                }
            }
            let available = sortable.filter { field in !config.sorts.contains { $0.fieldID == field.id } }
            Menu {
                ForEach(available) { field in
                    Button(field.name) { draft.view.configuration.sorts.append(CollectionSort(field.id)) }
                }
            } label: { Label("Add Sort", systemImage: "plus") }
            .disabled(available.isEmpty)
            if !config.sorts.isEmpty {
                Button("Clear Sorting") { draft.view.configuration.sorts = [] }
            }
        }
    }

    private var grouping: some View {
        Section("Grouping") {
            Picker("Group by", selection: Binding<UUID?>(get: { config.grouping?.fieldID }, set: { id in
                draft.view.configuration.grouping = id.map { CollectionSort($0) }
            })) {
                Text("None").tag(UUID?.none)
                ForEach(sortable) { field in Text(field.name).tag(Optional(field.id)) }
            }
            if let group = config.grouping {
                Toggle("Ascending group order", isOn: Binding(get: { group.ascending }, set: {
                    draft.view.configuration.grouping?.ascending = $0
                }))
                if fields.first(where: { $0.id == group.fieldID })?.kind == .multipleChoice {
                    Text("Each selected choice shows the same record. The total counts each record once.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var presentation: some View {
        Section {
            let ordered = config.presentation.ordered(fields)
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, field in
                HStack {
                    let hidden = config.presentation.hidden.contains(field.id)
                    Button {
                        if hidden { draft.view.configuration.presentation.hidden.remove(field.id) }
                        else { draft.view.configuration.presentation.hidden.insert(field.id) }
                    } label: {
                        Label(field.name, systemImage: hidden ? "eye.slash" : "eye")
                    }
                    .accessibilityValue(hidden ? "Hidden" : "Visible")
                    .accessibilityHint(hidden ? "Show this field" : "Hide this field")
                    .disabled(!hidden && fields.count - config.presentation.hidden.count <= 1)
                    Spacer()
                    moves(field.name, index: index, count: ordered.count) { draft.moveField(field.id, by: $0, fields: fields) }
                }.buttonStyle(.borderless)
            }
            Button("Restore Default Fields") { draft.view.configuration.presentation = .init() }
                .disabled(config.presentation == .init())
        } header: {
            Text("Fields")
        } footer: {
            Text("Hidden fields are still available when editing records. Keep at least one field visible.")
        }
    }

    @ViewBuilder private func moves(_ name: String, index: Int, count: Int, move: @escaping (Int) -> Void) -> some View {
        Button { move(-1) } label: { Image(systemName: "arrow.up").frame(width: 44, height: 44) }
            .accessibilityLabel("Move \(name) up").disabled(index == 0)
        Button { move(1) } label: { Image(systemName: "arrow.down").frame(width: 44, height: 44) }
            .accessibilityLabel("Move \(name) down").disabled(index + 1 == count)
    }
}
