import SwiftUI
import DocumentModel

/// R5 (A08, A09): Pure Docs-only naming, conflict checking, and placement-local view ordering.
/// Shared Library `CollectionViewDraft` and `VeritasCollection.views` remain completely untouched.
enum DocsCollectionViewNaming {
    static func baseName(for layout: CollectionSavedView.Layout) -> String {
        switch layout {
        case .table: return "New Table"
        case .gallery: return "New Gallery"
        case .kanban: return "New Kanban"
        }
    }

    /// Seeds a free case-insensitive view name (`New Gallery`, then `New Gallery 2`, ...).
    static func suggestedName(for layout: CollectionSavedView.Layout, existingNames: [String]) -> String {
        let taken = Set(existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let base = baseName(for: layout)
        if !taken.contains(base.lowercased()) { return base }
        var suffix = 2
        while taken.contains("\(base) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(base) \(suffix)"
    }

    /// Returns a user-facing error if `candidate` is blank or collides case-insensitively with an existing view.
    static func duplicateConflict(_ candidate: String, existingViews: [CollectionSavedView], excluding: UUID? = nil) -> String? {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Enter a view name." }
        if existingViews.contains(where: { $0.id != excluding && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return "A view named “\(trimmed)” already exists."
        }
        return nil
    }

    /// Applies placement-local `viewOrder` to a list of view options.
    /// Deleted IDs are ignored and newly added views appear cleanly at the end in source order.
    static func ordered(_ options: [DocsCollectionViewOption], placementOrder: [UUID]?) -> [DocsCollectionViewOption] {
        guard let placementOrder, !placementOrder.isEmpty else { return options }
        let byID = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0) })
        var result: [DocsCollectionViewOption] = []
        var used = Set<UUID>()
        result.reserveCapacity(options.count)
        for id in placementOrder {
            if let option = byID[id], used.insert(id).inserted {
                result.append(option)
            }
        }
        for option in options where used.insert(option.id).inserted {
            result.append(option)
        }
        return result
    }

    /// Produces a valid deduplicated UUID permutation for `DocsPlacementStyle.viewOrder`.
    static func normalizedOrder(_ ids: [UUID], matching available: [UUID]) -> [UUID]? {
        let allowed = Set(available)
        var result: [UUID] = []
        var seen = Set<UUID>()
        for id in ids where allowed.contains(id) && seen.insert(id).inserted {
            result.append(id)
        }
        for id in available where seen.insert(id).inserted {
            result.append(id)
        }
        return result == available ? nil : result
    }

    /// Returns `true` when `style` should show the calculation footer row (default `true`).
    static func showsCalculationRow(_ style: DocsPlacementStyle?) -> Bool {
        style?.showCalculationRow ?? true
    }

    /// Returns `true` when `style` enables the wide horizontal view-tab strip (default `false`).
    static func showsViewTabs(_ style: DocsPlacementStyle?) -> Bool {
        style?.showViewTabs ?? false
    }
}

/// R5 (A08, U2): Compact Docs-only New View panel matching Craft R5880 (`18.00 s`).
/// Seeds a free name (`New Table` / `New Gallery` / `New Kanban`, numbered on collision),
/// preserves manual user text across layout switches, validates duplicates live against the
/// current revision, and keeps Kanban grouping & lane order inline.
struct DocsNewViewPanel: View {
    let item: VeritasCollection
    let currentView: CollectionSavedView
    let palette: VeritasThemePalette
    let onCommit: (CollectionEdit) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var layout: CollectionSavedView.Layout = .table
    @State private var name: String = ""
    @State private var userEditedName = false
    @State private var groupingFieldID: UUID?
    @State private var groupOrder: CollectionViewConfiguration.DocsGroupOrder = .firstToLast
    @State private var errorMessage: String?
    @State private var saving = false

    private var boardFields: [CollectionField] {
        item.fields.filter(\.supportsBoard)
    }

    private var nameConflict: String? {
        DocsCollectionViewNaming.duplicateConflict(name, existingViews: item.views)
    }

    private var kanbanBlocked: Bool {
        layout == .kanban && (boardFields.isEmpty || groupingFieldID == nil)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    ForEach([CollectionSavedView.Layout.table, .gallery, .kanban], id: \.self) { option in
                        let selected = layout == option
                        Button {
                            layout = option
                            if !userEditedName {
                                name = DocsCollectionViewNaming.suggestedName(
                                    for: option,
                                    existingNames: item.views.map(\.name)
                                )
                            }
                            if option == .kanban && groupingFieldID == nil {
                                groupingFieldID = boardFields.first?.id
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: option.symbol)
                                    .font(.body.weight(.semibold))
                                Text(option.rawValue.capitalized)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(selected ? palette.accentBlue.opacity(0.16) : Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? palette.accentBlue : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("View name").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                    TextField("View name", text: Binding(
                        get: { name },
                        set: { next in
                            name = next
                            userEditedName = true
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { save() }

                    if let nameConflict {
                        Text(nameConflict)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                if layout == .kanban {
                    VStack(alignment: .leading, spacing: 8) {
                        if boardFields.isEmpty {
                            Label("Add a single or multiple choice field to group Kanban columns.",
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Picker("Group by", selection: Binding(
                                get: { groupingFieldID ?? boardFields[0].id },
                                set: { groupingFieldID = $0 }
                            )) {
                                ForEach(boardFields) { field in
                                    Text(field.name).tag(field.id)
                                }
                            }
                            .pickerStyle(.menu)

                            Picker("Column order", selection: $groupOrder) {
                                Text("First to Last").tag(CollectionViewConfiguration.DocsGroupOrder.firstToLast)
                                Text("Last to First").tag(CollectionViewConfiguration.DocsGroupOrder.lastToFirst)
                                Text("Manual").tag(CollectionViewConfiguration.DocsGroupOrder.manual)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("New View")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save() }
                        .disabled(saving || nameConflict != nil || kanbanBlocked)
                }
            }
        }
        .onAppear {
            if name.isEmpty {
                name = DocsCollectionViewNaming.suggestedName(
                    for: layout,
                    existingNames: item.views.map(\.name)
                )
            }
            groupingFieldID = boardFields.first?.id
        }
        .presentationDetents([.height(layout == .kanban ? 360 : 260), .medium])
        .presentationCompactAdaptation(.popover)
    }

    private func save() {
        guard !saving, nameConflict == nil, !kanbanBlocked else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var config = CollectionViewConfiguration()
        if layout == .kanban, let groupingFieldID {
            config.grouping = CollectionSort(groupingFieldID, ascending: groupOrder != .lastToFirst)
            config.docsGroupOrder = groupOrder
        }
        let view = CollectionSavedView(name: trimmed, layout: layout, configuration: config)
        saving = true
        errorMessage = nil
        Task { @MainActor in
            defer { saving = false }
            do {
                try await onCommit(.addView(view))
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// R5 (A09): Placement-local view reordering sheet matching Craft R5880.
/// Commits ONLY to `CollectionPlacement.docsStyle.viewOrder` so shared Library
/// Collections and other Docs placements stay untouched. Supports drag handles
/// plus accessible Move Up / Move Down actions and Reset.
struct DocsReorderViewsSheet: View {
    let options: [DocsCollectionViewOption]
    let defaultOrder: [UUID]
    let palette: VeritasThemePalette
    let onApply: ([UUID]?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var orderedIDs: [UUID]

    init(options: [DocsCollectionViewOption], defaultOrder: [UUID],
         palette: VeritasThemePalette, onApply: @escaping ([UUID]?) -> Void) {
        self.options = options
        self.defaultOrder = defaultOrder
        self.palette = palette
        self.onApply = onApply
        _orderedIDs = State(initialValue: options.map(\.id))
    }

    private var optionsByID: [UUID: DocsCollectionViewOption] {
        Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0) })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(orderedIDs.enumerated()), id: \.element) { idx, id in
                        if let option = optionsByID[id] {
                            HStack(spacing: 10) {
                                Image(systemName: option.layout.symbol)
                                    .foregroundStyle(palette.secondaryText)
                                Text(option.isFavorite ? "\(option.name) ★" : option.name)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    move(from: idx, to: idx - 1)
                                } label: {
                                    Image(systemName: "arrow.up")
                                }
                                .buttonStyle(.borderless)
                                .disabled(idx == 0)
                                .accessibilityLabel("Move \(option.name) up")

                                Button {
                                    move(from: idx, to: idx + 1)
                                } label: {
                                    Image(systemName: "arrow.down")
                                }
                                .buttonStyle(.borderless)
                                .disabled(idx >= orderedIDs.count - 1)
                                .accessibilityLabel("Move \(option.name) down")
                            }
                        }
                    }
                    .onMove { source, destination in
                        orderedIDs.move(fromOffsets: source, toOffset: destination)
                    }
                } footer: {
                    Text("View order applies only to this Doc placement. Library order stays unchanged.")
                }

                if orderedIDs != defaultOrder {
                    Section {
                        Button("Reset to Default Order") {
                            orderedIDs = defaultOrder
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Views")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onApply(DocsCollectionViewNaming.normalizedOrder(orderedIDs, matching: defaultOrder))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func move(from: Int, to: Int) {
        guard orderedIDs.indices.contains(from), orderedIDs.indices.contains(to), from != to else { return }
        orderedIDs.swapAt(from, to)
    }
}
