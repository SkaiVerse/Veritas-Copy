import SwiftUI
import DocumentModel

enum CollectionDraft: Identifiable {
    case rename
    case field(CollectionField, isNew: Bool)
    case record(CollectionRecord, isNew: Bool)

    var id: String {
        switch self {
        case .rename: return "rename"
        case .field(let field, _): return field.id.uuidString
        case .record(let record, _): return record.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .rename: return "Rename Collection"
        case .field(_, let isNew): return isNew ? "New Field" : "Edit Field"
        case .record(_, let isNew): return isNew ? "New Record" : "Edit Record"
        }
    }
}

struct CollectionDraftView: View {
    let draft: CollectionDraft
    let item: VeritasCollection
    let store: CollectionStore
    let page: CollectionRecordPage?
    let save: @MainActor (CollectionEdit) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var field = CollectionField(name: "", kind: .text)
    @State private var record = CollectionRecord()
    @State private var numberText = [UUID: String]()
    @State private var linkLabels = [CollectionRelation: CollectionLinkLabel]()
    @State private var saving = false
    @State private var failure: String?
    @State private var deleting = false
    @State private var position = 0
    private enum PageExit { case cancel, navigate(Int) }
    @State private var pendingExit: PageExit?

    init(draft: CollectionDraft, item: VeritasCollection, store: CollectionStore, page: CollectionRecordPage? = nil,
         save: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        self.draft = draft
        self.item = item
        self.store = store
        self.page = page
        if let page { _position = State(initialValue: page.initialPosition) }
        self.save = save
        switch draft {
        case .rename: _name = State(initialValue: item.name)
        case .field(let value, _): _field = State(initialValue: value)
        case .record(let value, _): _record = State(initialValue: value)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch draft {
                case .rename:
                    TextField("Collection name", text: $name)
                case .field(_, let isNew):
                    fieldForm(isNew: isNew)
                case .record(_, let isNew):
                    recordForm(isNew: isNew)
                }
            }
            .id(record.id)
            .task(id: record.relationTargets) {
                let links = record.relationTargets
                if links.isEmpty { linkLabels = [:] }
                else if let labels = try? await store.labels(for: links), !Task.isCancelled { linkLabels = labels }
            }
            .navigationTitle(pageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { requestExit(.cancel) }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { submit() }.keyboardShortcut("s")
                }
            }
            .disabled(saving)
            .overlay { if saving { ProgressView() } }
            .interactiveDismissDisabled(saving || page != nil)
            .collectionError($failure)
            .alert("Discard changes to this record?", isPresented: Binding(
                get: { pendingExit != nil }, set: { if !$0 { pendingExit = nil } }
            ), presenting: pendingExit) { destination in
                Button("Discard Changes", role: .destructive) { finishExit(destination) }
                Button("Keep Editing", role: .cancel) {}
            } message: { _ in
                Text("Stay on this page and choose Save to keep your changes.")
            }
            .confirmationDialog("Confirm deletion", isPresented: $deleting, titleVisibility: .visible) {
                switch draft {
                case .field: Button("Delete Field and Values", role: .destructive) { submit(.deleteField(field.id)) }
                case .record: Button("Delete Record", role: .destructive) { submit(.deleteRecord(record.id)) }
                case .rename: EmptyView()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if case .field = draft {
                    let count = item.views.filter { $0.configuration.references(field.id) }.count
                    let boards = item.views.filter { $0.layout == .kanban && $0.configuration.grouping?.fieldID == field.id }.count
                    Text("This removes the field and its values from all records and settings from \(count) affected view(s). \(boards) Kanban view(s) using it for columns will switch to Table.")
                } else {
                    Text("This removes the entire record and its page text from every view. Links to it will be unavailable.")
                }
            }
        }
    }

    @ViewBuilder private func recordForm(isNew: Bool) -> some View {
        if let page, !isNew { pageNavigation(page) }
        Section {
            if record.docsBody != nil {
                Text(record.pageText ?? "").textSelection(.enabled)
                Label("Open this record in Docs to edit its blocks.", systemImage: "lock")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                TextEditor(text: Binding(get: { record.pageText ?? "" }, set: {
                    record.pageText = $0.isEmpty ? nil : $0
                }))
                .frame(minHeight: 150)
                .accessibilityLabel("Record page text")
            }
        } header: {
            Label("Page text", systemImage: "doc.text")
        } footer: {
            Text("Saved with this record across all views. Older versions cannot open Collections with page text.")
        }
        ForEach(item.fields) { column in
            Section {
                input(for: column)
                if column.kind != .relation && (record.values[column.id] != nil || numberText[column.id] != nil) {
                    Button("Clear value") {
                        record.values[column.id] = nil
                        numberText[column.id] = nil
                    }.font(.caption)
                }
            } header: {
                Label(column.name, systemImage: column.kind.symbol)
            }
        }
        if !isNew { deleteButton("Delete Record") }
    }

    private var pageTitle: String {
        guard let page, !page.isNew else { return draft.title }
        if let first = item.fields.first, case .text(let name) = record.values[first.id], !name.isEmpty {
            return String(name.prefix(80))
        }
        return "Record \(position + 1)"
    }

    private func pageNavigation(_ page: CollectionRecordPage) -> some View {
        HStack {
            Button { requestExit(.navigate(position - 1)) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous record")
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(position == 0)
            Spacer()
            Text("\(position + 1) of \(page.order.count)").monospacedDigit()
            Spacer()
            Button { requestExit(.navigate(position + 1)) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next record")
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(position + 1 >= page.order.count)
        }.buttonStyle(.borderless)
    }

    private func requestExit(_ destination: PageExit) {
        guard !saving else { return }
        if let page, page.hasEdits(record, at: position, numberText: numberText) {
            pendingExit = destination
        } else {
            finishExit(destination)
        }
    }

    private func finishExit(_ destination: PageExit) {
        pendingExit = nil
        switch destination {
        case .cancel:
            dismiss()
        case .navigate(let index):
            guard let next = page?.record(at: index) else { return }
            numberText = [:]
            record = next
            position = index
        }
    }

    private func deleteButton(_ title: String) -> some View {
        Section { Button(title, role: .destructive) { deleting = true } }
    }

    @ViewBuilder private func fieldForm(isNew: Bool) -> some View {
        Section {
            TextField("Field name", text: $field.name)
            if isNew {
                Picker("Type", selection: $field.kind) {
                    ForEach([CollectionField.Kind.text, .number, .date, .checkbox, .url, .singleChoice, .multipleChoice, .relation],
                            id: \.self) { kind in
                        Label(kind.label, systemImage: kind.symbol).tag(kind)
                    }
                }
            } else {
                LabeledContent("Type", value: field.kind.label)
            }
        }
        if field.kind == .singleChoice || field.kind == .multipleChoice {
            Section {
                ForEach($field.choices) { $choice in
                    HStack {
                        TextField("Choice name", text: $choice.name)
                        Button(role: .destructive) {
                            let id = choice.id
                            field.choices.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove choice \(choice.name)")
                    }
                }
                Button("Add Choice", systemImage: "plus") { field.choices.append(CollectionChoice(name: "")) }
            } header: {
                Text("Choices")
            } footer: {
                Text("A choice in use can be renamed. Clear it from records and saved filters before removing it.")
            }
        }
        if !isNew { deleteButton("Delete Field") }
    }

    @ViewBuilder private func input(for column: CollectionField) -> some View {
        let id = column.id
        let value = record.values[id]
        switch column.kind {
        case .text:
            TextField(column.name, text: Binding(get: {
                if case .text(let text) = record.values[id] { return text }
                return ""
            }, set: { record.values[id] = .text($0) }), axis: .vertical)
        case .url:
            TextField("https://example.org", text: Binding(get: {
                if case .url(let url) = record.values[id] { return url }
                return ""
            }, set: { record.values[id] = $0.isEmpty ? nil : .url($0) }))
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .accessibilityLabel(column.name)
        case .number:
            TextField(column.name, text: Binding(get: {
                if let raw = numberText[id] { return raw }
                if case .number(let number) = record.values[id] { return String(number) }
                return ""
            }, set: { numberText[id] = $0 })).keyboardType(.numbersAndPunctuation)
        case .date:
            dateInput(column)
        case .checkbox:
            Picker(column.name, selection: Binding<Bool?>(get: {
                if case .checkbox(let checked) = record.values[id] { return checked }
                return nil
            }, set: { record.values[id] = $0.map(CollectionValue.checkbox) })) {
                Text("Blank").tag(Bool?.none)
                Text("Checked").tag(Optional(true))
                Text("Unchecked").tag(Optional(false))
            }
        case .singleChoice:
            Picker(column.name, selection: Binding<UUID?>(get: {
                if case .singleChoice(let choice) = record.values[id] { return choice }
                return nil
            }, set: { record.values[id] = $0.map(CollectionValue.singleChoice) })) {
                Text("Blank").tag(UUID?.none)
                ForEach(column.choices) { option in Text(option.name).tag(Optional(option.id)) }
            }
        case .multipleChoice:
            ForEach(column.choices) { option in
                Toggle(option.name, isOn: Binding(get: {
                    if case .multipleChoice(let ids) = record.values[id] { return ids.contains(option.id) }
                    return false
                }, set: { selected in
                    var ids = [UUID]()
                    if case .multipleChoice(let existing) = record.values[id] { ids = existing }
                    ids.removeAll { $0 == option.id }
                    if selected { ids.append(option.id) }
                    record.values[id] = ids.isEmpty ? nil : .multipleChoice(ids)
                }))
            }
        case .relation:
            CollectionRelationField(field: column, store: store, record: $record, labels: linkLabels)
        }
    }

    @ViewBuilder private func dateInput(_ column: CollectionField) -> some View {
        let calendar = Calendar(identifier: .gregorian)
        if case .date(let year, let month, let day) = record.values[column.id],
           let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) {
            DatePicker(column.name, selection: Binding(get: { date }, set: { setDay($0, for: column.id) }),
                       displayedComponents: .date)
                .environment(\.calendar, calendar)
        } else {
            Button("Set Date", systemImage: "calendar.badge.plus") { setDay(Date(), for: column.id) }
        }
    }

    private func setDay(_ date: Date, for id: UUID) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        if let year = parts.year, let month = parts.month, let day = parts.day {
            record.values[id] = .date(year: year, month: month, day: day)
        }
    }

    private func makeEdit() throws -> CollectionEdit {
        switch draft {
        case .rename: return .rename(name)
        case .field(_, let isNew):
            var edited = field
            if edited.kind != .singleChoice && edited.kind != .multipleChoice { edited.choices = [] }
            return isNew ? .addField(edited) : .changeField(edited)
        case .record(_, let isNew):
            var edited = record
            for (key, raw) in numberText { edited.values[key] = try CollectionValue.numberInput(raw) }
            return isNew ? .addRecord(edited) : .changeRecord(edited)
        }
    }

    private func submit(_ explicit: CollectionEdit? = nil) {
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                let edit = try explicit ?? makeEdit()
                try await save(edit)
                dismiss()
            } catch {
                failure = collectionErrorMessage(error)
            }
        }
    }
}
