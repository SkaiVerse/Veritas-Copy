import SwiftUI
import DocumentModel

extension CollectionField {
    var docsSymbol: String {
        if let docsIcon { return docsIcon }
        switch docsFormat {
        case .email: return "envelope"
        case .phone: return "phone"
        case .block: return "link"
        case nil: return kind.symbol
        }
    }

    var docsLabel: String {
        switch docsFormat {
        case .email: return "Email"
        case .phone: return "Phone"
        case .block: return "Link to Block"
        case nil:
            switch kind {
            case .singleChoice: return "Single Select"
            case .multipleChoice: return "Multi Select"
            default: return kind.label
            }
        }
    }
}

enum DocsChip {
    static let colors: [Color] = [.red, .orange, .yellow, .green, .blue, .indigo, .purple, .gray, .teal]
    static let names = ["Red", "Orange", "Yellow", "Green", "Blue", "Indigo", "Purple", "Gray", "Teal"]

    static func label(_ choice: CollectionChoice, fallback: Int) -> some View {
        let tint = colors[max(0, choice.docsColor ?? fallback) % colors.count]
        return Text(choice.name).font(.subheadline).padding(.horizontal, 6).padding(.vertical, 3)
            .background(tint.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// A missing requested ID must never become an implicit Add Field operation.
struct DocsFieldRouteEditor: View {
    let item: VeritasCollection
    let fieldID: UUID?
    let commit: @MainActor (CollectionEdit) async throws -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let field = item.fields.first { $0.id == fieldID }
        if fieldID != nil && field == nil {
            ContentUnavailableView {
                Label("Field unavailable", systemImage: "rectangle.slash")
            } description: {
                Text("This field no longer exists in this Collection.")
            } actions: {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        } else {
            DocsFieldEditor(item: item, field: field, commit: commit)
        }
    }
}

struct DocsFieldEditor: View {
    private enum FocusField: Hashable { case name, related }

    let item: VeritasCollection
    let isNew: Bool
    let commit: @MainActor (CollectionEdit) async throws -> Void
    @FocusState private var focusedField: FocusField?
    @State private var sourceOwner: UUID
    @State private var sourceRevision: UUID
    @State private var original: CollectionField
    @State private var field: CollectionField
    @State private var option: CollectionChoice?
    @State private var icons = false
    @State private var deleting = false
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce

    init(item: VeritasCollection, field: CollectionField?, commit: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        self.item = item
        isNew = field == nil
        self.commit = commit
        let starting = field ?? CollectionField(name: "", kind: .text)
        _sourceOwner = State(initialValue: item.id)
        _sourceRevision = State(initialValue: item.revision)
        _original = State(initialValue: starting)
        _field = State(initialValue: starting)
    }

    private var usesOptions: Bool { field.kind == .singleChoice || field.kind == .multipleChoice }

    /// Deterministic initial focus target for field editor presentation.
    static func requestsInitialNameFocus(isNew: Bool) -> Bool { isNew }

    var body: some View {
        ScrollView {
            form
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: 340, maxWidth: 450, maxHeight: 560)
        .disabled(busy)
        .interactiveDismissDisabled(busy || field != original)
        .collectionError($error)
        .onAppear {
            if Self.requestsInitialNameFocus(isNew: isNew) { focusedField = .name }
        }
        .onDisappear {
            focusedField = nil
        }
        .confirmationDialog("Delete \(field.name) and its values?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Field and Values", role: .destructive) { submit(.deleteField(field.id)) }
        } message: {
            let count = item.views.filter { $0.configuration.references(field.id) }.count
            Text("This affects every record and \(count) configured view(s). Boards grouped by this field switch to Table.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isNew ? "Add Field" : "Edit Field").font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                    .foregroundStyle(.secondary).accessibilityLabel("Close")
            }
            HStack {
                Button { icons = true } label: {
                    Image(systemName: field.docsSymbol).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                    .accessibilityLabel("Field icon").popover(isPresented: $icons) { iconPicker }
                TextField("Field Name", text: $field.name)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .name)
                    .submitLabel(.done)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            Text("Type").font(.subheadline.weight(.medium))
            Menu {
                ForEach([CollectionField.Kind.text, .number, .checkbox, .date, .url], id: \.self) { type in
                    typeButton(type)
                }
                typeButton(.url, .block)
                typeButton(.text, .email)
                typeButton(.text, .phone)
                Divider()
                typeButton(.singleChoice)
                typeButton(.multipleChoice)
                Divider()
                typeButton(.relation)
            } label: {
                HStack {
                    Label(field.docsLabel, systemImage: field.docsSymbol)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption)
                }.padding(11).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            }.disabled(!isNew)
            if !isNew {
                Text("To use a different type, add a new field. Existing values keep their type.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if usesOptions { options }
            if field.kind == .relation {
                Toggle("Separate Directions", isOn: Binding(
                    get: { field.docsIncomingName != nil },
                    set: { field.docsIncomingName = $0 ? "Linked from" : nil }
                ))
                if field.docsIncomingName != nil {
                    TextField("Related Field", text: Binding(get: { field.docsIncomingName ?? "" },
                                                           set: { field.docsIncomingName = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .related)
                        .frame(minHeight: 44)
                }
                Text("Show incoming links within this Collection as a read-only field. External links stay one-way.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !isNew {
                Button("Delete Field", role: .destructive) { deleting = true }
                    .frame(minHeight: 44)
            }
            HStack {
                Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.bordered)
                Button(isNew ? "Add" : "Save") {
                    var value = field
                    value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !usesOptions { value.choices = [] }
                    if value.kind != .relation { value.docsIncomingName = nil }
                    submit(isNew ? .addField(value) : .changeField(value))
                }
                .keyboardShortcut(.defaultAction).frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.borderedProminent)
                .disabled(field.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (usesOptions && field.choices.isEmpty)
                          || (field.kind == .relation && field.docsIncomingName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true))
            }.buttonBorderShape(.capsule)
        }
        .padding(18).animation(reduce ? nil : .easeInOut(duration: 0.2), value: field.kind)
        .popover(item: $option) { value in
            DocsChoiceEditor(choice: value, field: field) { updated in
                if let i = field.choices.firstIndex(where: { $0.id == value.id }) {
                    if let updated { field.choices[i] = updated } else { field.choices.remove(at: i) }
                } else if let updated { field.choices.append(updated) }
            }
        }
    }

    private var iconPicker: some View {
        VStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                ForEach(["textformat", "number", "calendar", "checkmark.square", "link", "envelope", "phone",
                         "person", "star", "flag", "tag", "circle", "bookmark", "clock", "folder",
                         "globe", "heart", "house", "briefcase", "graduationcap"], id: \.self) { icon in
                    Button { field.docsIcon = icon; icons = false } label: {
                        Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel(icon)
                }
            }
            Button("Use default") { field.docsIcon = nil; icons = false }
                .frame(minHeight: 44)
        }.padding().frame(width: 270).presentationCompactAdaptation(.popover)
    }

    private var options: some View {
        VStack(alignment: .leading) {
            Text("Possible Values").font(.subheadline.weight(.medium))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78))], alignment: .leading) {
                ForEach(field.choices) { choice in
                    Button { option = choice } label: {
                        DocsChip.label(choice, fallback: 4)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("Edit option")
                }
            }
            Button("Add Value", systemImage: "plus") { option = CollectionChoice(name: "") }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
        }
    }

    private func typeButton(_ kind: CollectionField.Kind, _ format: DocsPropertyFormat? = nil) -> some View {
        var target = CollectionField(name: "", kind: kind)
        target.docsFormat = format
        return Button {
            field.kind = kind
            field.docsFormat = format
        } label: { Label(target.docsLabel, systemImage: target.docsSymbol) }
    }

    private func submit(_ edit: CollectionEdit) {
        guard !busy else { return }
        guard item.id == sourceOwner, item.revision == sourceRevision, item.deletedAt == nil else {
            error = collectionErrorMessage(CollectionPlacementError.stale)
            return
        }
        if case .changeField(let next) = edit, next == original { dismiss(); return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await commit(edit); dismiss() }
            catch { self.error = collectionErrorMessage(error) }
        }
    }
}

private struct DocsChoiceEditor: View {
    @State var choice: CollectionChoice
    let field: CollectionField
    let update: (CollectionChoice?) -> Void
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let existing = field.choices.contains { $0.id == choice.id }
        let name = choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "Edit Option" : "Add Option").font(.headline)
            TextField("Name", text: $choice.name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .submitLabel(.done)
                .frame(minHeight: 44)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(DocsChip.colors.indices, id: \.self) { i in
                    Button { choice.docsColor = i } label: {
                        RoundedRectangle(cornerRadius: 6).fill(DocsChip.colors[i])
                            .overlay { if choice.docsColor == i { Image(systemName: "checkmark").foregroundStyle(.white) } }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(DocsChip.names[i])
                    .accessibilityAddTraits(choice.docsColor == i ? .isSelected : [])
                }
            }
            HStack {
                if existing {
                    Button("Remove", role: .destructive) { update(nil); dismiss() }
                        .frame(minHeight: 44)
                }
                Spacer()
                Button(DocsStrings.label("Cancel")) { dismiss() }
                    .frame(minHeight: 44)
                Button(existing ? "Save" : "Add") {
                    choice.name = name
                    update(choice)
                    dismiss()
                }.buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                    .disabled(name.isEmpty || field.choices.contains {
                        $0.id != choice.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
                    })
            }
        }.padding().frame(width: 314).presentationCompactAdaptation(.popover)
            .onAppear { if !existing { nameFocused = true } }
            .onDisappear { nameFocused = false }
    }
}
