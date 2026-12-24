import SwiftUI
import DocumentModel

struct CollectionFilterSheet: View {
    @State private var draft: CollectionFilterDraft
    let fields: [CollectionField]
    let apply: (CollectionFilter) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    init(draft: CollectionFilterDraft, fields: [CollectionField], apply: @escaping (CollectionFilter) -> Void) {
        _draft = State(initialValue: draft)
        self.fields = fields
        self.apply = apply
    }

    private var field: CollectionField? { fields.first { $0.id == draft.fieldID } }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Field", selection: Binding(get: { draft.fieldID }, set: { id in
                    if let next = fields.first(where: { $0.id == id }) {
                        draft = CollectionFilterDraft(field: next, index: draft.index)
                    }
                })) {
                    ForEach(fields) { column in
                        Label(column.name, systemImage: column.kind.symbol).tag(column.id)
                    }
                }
                if let field {
                    Picker("Condition", selection: Binding(get: { draft.operation }, set: { op in
                        draft.operation = op
                        if draft.choices.count > 1 && (op == .equals || op == .differs) {
                            draft.choices.removeAll()
                        }
                    })) {
                        ForEach(CollectionFilter.Operation.available(for: field.kind), id: \.self) { op in
                            Text(op.label(field.kind)).tag(op)
                        }
                    }
                    if draft.operation != .isBlank && draft.operation != .isPresent {
                        values(field)
                    } else {
                        Text("Blank means no value was set. Empty text, zero and unchecked are values.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(draft.index == nil ? "Add Filter" : "Edit Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        guard let field else { return }
                        do {
                            apply(try draft.rule(for: field))
                            dismiss()
                        } catch { failure = collectionErrorMessage(error) }
                    }.keyboardShortcut("s")
                }
            }
            .collectionError($failure)
        }
    }

    @ViewBuilder private func values(_ field: CollectionField) -> some View {
        switch field.kind {
        case .checkbox:
            Picker("Value", selection: $draft.checked) {
                Text("Checked").tag(true)
                Text("Unchecked").tag(false)
            }
        case .singleChoice, .multipleChoice:
            if draft.operation == .equals || draft.operation == .differs {
                Picker("Choice", selection: Binding<UUID?>(get: { draft.choices.first }, set: { id in
                    draft.choices = id.map { [$0] } ?? []
                })) {
                    Text("Select a choice").tag(UUID?.none)
                    ForEach(field.choices) { choice in Text(choice.name).tag(Optional(choice.id)) }
                }
            } else {
                Section("Choices") {
                    ForEach(field.choices) { choice in
                        Toggle(choice.name, isOn: Binding(get: { draft.choices.contains(choice.id) }, set: { isOn in
                            if isOn { draft.choices.insert(choice.id) }
                            else { draft.choices.remove(choice.id) }
                        }))
                    }
                }
            }
        case .date, .number:
            Section {
                TextField(draft.operation == .between ? "From" : "Value", text: $draft.lower)
                if draft.operation == .between { TextField("Through", text: $draft.upper) }
            } footer: {
                Text(field.kind == .date ? "Use YYYY-MM-DD, for example 2024-02-29." : "Enter numbers without grouping separators.")
            }.keyboardType(.numbersAndPunctuation)
        case .text, .url:
            Section {
                TextField("Match text", text: $draft.lower)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
            } footer: {
                Text(field.kind == .url ? "Match the address or part of it, ignoring case." : "Ignores case. Use Is with an empty value to match empty text.")
            }
        case .relation:
            EmptyView()
        }
    }
}

extension CollectionFilter {
    func summary(_ field: CollectionField) -> String {
        let parts = [operation.label(field.kind), field.display(operand), field.display(upper)]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
}

private extension CollectionFilter.Operation {
    func label(_ kind: CollectionField.Kind) -> String {
        switch self {
        case .isBlank: return "Is blank"
        case .isPresent: return "Is not blank"
        case .equals: return kind == .date ? "On" : "Is"
        case .differs: return kind == .date ? "Not on" : "Is not"
        case .contains: return "Contains"
        case .excludes: return "Does not contain"
        case .startsWith: return "Starts with"
        case .endsWith: return "Ends with"
        case .less: return kind == .date ? "Before" : "Less than"
        case .lessOrEqual: return kind == .date ? "On or before" : "At most"
        case .greater: return kind == .date ? "After" : "Greater than"
        case .greaterOrEqual: return kind == .date ? "On or after" : "At least"
        case .between: return "Between (inclusive)"
        case .anyOf: return kind == .singleChoice ? "Is any of" : "Contains any"
        case .noneOf: return kind == .singleChoice ? "Is none of" : "Contains none"
        case .allOf: return "Contains all"
        }
    }
}
