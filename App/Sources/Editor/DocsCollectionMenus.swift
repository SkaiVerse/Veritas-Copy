import SwiftUI
import DocumentModel

/// Craft-matched Docs Collection popover sheets & menus (V23, V25, V26).
enum DocsCollectionPopover: Identifiable {
    case layout
    case filter
    case sort
    case group
    case configure
    case newView
    case renameView
    case duplicateView
    case reorderViews
    case renameCollection
    case placementStyle
    case field(UUID?)

    var anchored: Bool {
        switch self {
        case .layout, .filter, .sort, .group: return true
        default: return false
        }
    }

    var id: String {
        switch self {
        case .layout: return "layout"
        case .filter: return "filter"
        case .sort: return "sort"
        case .group: return "group"
        case .configure: return "configure"
        case .newView: return "newView"
        case .renameView: return "renameView"
        case .duplicateView: return "duplicateView"
        case .reorderViews: return "reorderViews"
        case .renameCollection: return "renameCollection"
        case .placementStyle: return "placementStyle"
        case .field(let id): return "field-\(id?.uuidString ?? "new")"
        }
    }
}

/// Craft V23-ordered sliders menu for Docs inline and expanded Collection headers.
struct DocsCollectionSlidersMenu: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let readOnly: Bool
    let canUndo: Bool
    let canRedo: Bool
    let onSelect: () -> Void
    let onOpen: (DocsCollectionPopover) -> Void
    let onToggleFavorite: () -> Void
    let onRequestDeleteView: () -> Void
    let onExport: () -> Void
    let onManagePlacement: (() -> Void)?
    let onWriteBelow: (() -> Void)?
    let onUndo: () -> Void
    let onRedo: () -> Void
    var showCalculationRow: Bool = true
    var showViewTabs: Bool = false
    var onToggleCalculationRow: (() -> Void)? = nil
    var onToggleViewTabs: (() -> Void)? = nil

    private var canDeleteView: Bool { item.views.count > 1 }
    private var isFavorite: Bool { view.docsFavorite == true }

    var body: some View {
        Menu {
            Button(DocsStrings.label("Select"), systemImage: "checkmark.circle", action: onSelect)
            Button("Layout & Visibility", systemImage: "rectangle.grid.1x2") { onOpen(.layout) }
            Divider()
            Button(filterTitle, systemImage: "line.3.horizontal.decrease") { onOpen(.filter) }
            Button(sortTitle, systemImage: "arrow.up.arrow.down") { onOpen(.sort) }
            Button(groupTitle, systemImage: "square.stack.3d.down.right") { onOpen(.group) }
            Divider()
            Button(isFavorite ? "Unstar View" : "Star View", systemImage: isFavorite ? "star.fill" : "star", action: onToggleFavorite)
            Button("Rename View", systemImage: "character.cursor.ibeam") { onOpen(.renameView) }
            Button("Duplicate View", systemImage: "doc.on.doc") { onOpen(.duplicateView) }
            if item.views.count > 1 {
                Button("Reorder Views…", systemImage: "arrow.up.arrow.down.circle") { onOpen(.reorderViews) }
            }
            if view.layout == .table, let onToggleCalculationRow {
                Button {
                    onToggleCalculationRow()
                } label: {
                    Label("Show Calculation Row", systemImage: showCalculationRow ? "checkmark" : "")
                }
            }
            if item.views.count > 1, let onToggleViewTabs {
                Button {
                    onToggleViewTabs()
                } label: {
                    Label("Show View Tabs", systemImage: showViewTabs ? "checkmark" : "")
                }
            }
            Button(role: .destructive, action: onRequestDeleteView) {
                Label("Delete View", systemImage: "trash")
            }
            .disabled(!canDeleteView)
            Divider()
            Button("Export…", systemImage: "square.and.arrow.up", action: onExport)
            Divider()
            Button("Configure Collection", systemImage: "circle.grid.2x1") { onOpen(.configure) }
            Button("Style Container…", systemImage: "paintpalette") { onOpen(.placementStyle) }
            if onManagePlacement != nil || onWriteBelow != nil {
                Divider()
                if let onManagePlacement {
                    Button("Manage Placement", systemImage: "ellipsis.circle", action: onManagePlacement)
                }
                if let onWriteBelow {
                    Button("Write Below", systemImage: "return", action: onWriteBelow)
                }
            }
            if canUndo || canRedo {
                Divider()
                if canUndo { Button("Undo Collection Edit", systemImage: "arrow.uturn.backward", action: onUndo) }
                if canRedo { Button("Redo Collection Edit", systemImage: "arrow.uturn.forward", action: onRedo) }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(readOnly)
        .accessibilityLabel("Collection view settings")
    }

    private var filterTitle: String {
        let count = view.configuration.filters.count
        return count == 0 ? "Filter" : "Filter (\(count))"
    }

    private var sortTitle: String {
        let count = view.configuration.sorts.count
        return count == 0 ? "Sort" : "Sort (\(count))"
    }

    private var groupTitle: String {
        view.configuration.grouping == nil ? "Group" : "Group (Active)"
    }
}

extension CollectionViewDraft {
    /// A mounted settings sheet can receive a newer projection from another pane.
    /// Its original draft must never inherit the new writer's revision.
    func preparedOptions(in item: VeritasCollection, source: CollectionSavedView) throws -> CollectionEdit? {
        guard action == .options, item.id == sourceCollectionID, revision == item.revision,
              item.deletedAt == nil, source.id == view.id, item.views.contains(source) else {
            throw CollectionPlacementError.stale
        }
        guard view != source else { return nil }
        try view.configuration.validate(fields: item.fields)
        if view.layout == .kanban { _ = try view.boardField(in: item.fields) }
        return edit()
    }
}

/// Craft V23 149s & V25 192s Layout & Visibility popover.
struct DocsLayoutVisibilityPopover: View {
    let item: VeritasCollection
    let initialView: CollectionSavedView
    let palette: VeritasThemePalette
    let onCommit: @MainActor (CollectionEdit) async throws -> Void
    let onAddChoiceField: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var draft: CollectionViewDraft
    @State private var choosingKanban = false
    @State private var confirmAdd = false
    @State private var busy = false
    @State private var failure: String?

    init(item: VeritasCollection, view: CollectionSavedView, palette: VeritasThemePalette,
         onCommit: @escaping @MainActor (CollectionEdit) async throws -> Void,
         onAddChoiceField: @escaping () -> Void) {
        self.item = item
        self.initialView = view
        self.palette = palette
        self.onCommit = onCommit
        self.onAddChoiceField = onAddChoiceField
        _draft = State(initialValue: CollectionViewDraft(.options, current: view, item: item))
    }

    private var config: CollectionViewConfiguration { draft.view.configuration }
    private var orderedFields: [CollectionField] { config.presentation.ordered(item.fields) }
    private var eligibleBoardFields: [CollectionField] { item.fields.filter(\.supportsBoard) }

    var body: some View {
        if choosingKanban {
            DocsSwitchToKanbanPopover(item: item, view: draft.view, palette: palette,
                                      onCancel: { choosingKanban = false },
                                      onAddChoiceField: {
                if draft.view != initialView { confirmAdd = true }
                else { openChoiceEditor() }
            }) { edit in
                guard case .changeView(let next) = edit else { throw CollectionPlacementError.stale }
                var candidate = draft
                candidate.view = next
                if let checked = try candidate.preparedOptions(in: item, source: initialView) {
                    try await onCommit(checked)
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy || draft.view != initialView)
            .confirmationDialog("Save layout changes before adding a field?", isPresented: $confirmAdd,
                                titleVisibility: .visible) {
                Button("Save and Continue") { save(addField: true) }
                Button("Keep Editing", role: .cancel) {}
            }
            .collectionError($failure)
        } else { layoutForm }
    }

    private func openChoiceEditor() {
        onAddChoiceField()
        dismiss()
    }

    private var layoutForm: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    layoutSelector
                    if draft.view.layout == .gallery {
                        galleryOptions
                    } else if draft.view.layout == .kanban {
                        kanbanOptions
                    }
                    visibleFieldsSection
                }
                .padding(16)
            }
            .background(palette.cardBackground)
            .navigationTitle("Layout & Visibility")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy)
                }
            }
            .disabled(busy)
            .collectionError($failure)
        }
        .frame(idealWidth: 340, idealHeight: 520)
        .background {
            DocsDraftDismissal(dirty: busy || draft.view != initialView) {
                guard !busy, failure == nil else { return }
                save()
            }
        }
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private var layoutSelector: some View {
        HStack(spacing: 6) {
            ForEach([CollectionSavedView.Layout.table, .gallery, .kanban], id: \.self) { layout in
                let selected = draft.view.layout == layout
                Button {
                    if layout == .kanban && !selected &&
                        !eligibleBoardFields.contains(where: { $0.id == config.grouping?.fieldID }) {
                        choosingKanban = true
                        return
                    }
                    withAnimation(reduce ? nil : .easeInOut(duration: 0.16)) {
                        draft.setLayout(layout, fields: item.fields)
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: layout.symbol).font(.body.weight(.medium))
                        Text(layout.rawValue.capitalized).font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(selected ? palette.accentBlue.opacity(0.18) : Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? palette.accentBlue : .clear, lineWidth: 1.25))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var galleryOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            rowMenu("Card Size", selection: Binding(
                get: { config.docsCardSize ?? .medium },
                set: { draft.view.configuration.docsCardSize = $0 }
            ), options: CollectionViewConfiguration.DocsCardSize.allCases.map { ($0, $0.label) })
            rowMenu("Preview", selection: Binding(
                get: { config.docsPreviewMode ?? .immersive },
                set: { draft.view.configuration.docsPreviewMode = $0 }
            ), options: CollectionViewConfiguration.DocsPreviewMode.allCases.map { ($0, $0.label) })
            Toggle("Limit space for visible fields", isOn: Binding(
                get: { config.docsLimitFieldSpace ?? false },
                set: { draft.view.configuration.docsLimitFieldSpace = $0 ? true : nil }
            ))
            .font(.subheadline)
        }
    }

    private var kanbanOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            rowMenu("Column Width", selection: Binding(
                get: { config.docsColumnWidth ?? .regular },
                set: { draft.view.configuration.docsColumnWidth = $0 }
            ), options: CollectionViewConfiguration.DocsColumnWidth.allCases.map { ($0, $0.label) })
            Toggle("Show column colors", isOn: Binding(
                get: { config.docsShowColumnColors ?? true },
                set: { draft.view.configuration.docsShowColumnColors = $0 }
            ))
            .font(.subheadline)
            Toggle("Limit space for visible fields", isOn: Binding(
                get: { config.docsLimitFieldSpace ?? false },
                set: { draft.view.configuration.docsLimitFieldSpace = $0 ? true : nil }
            ))
            .font(.subheadline)
        }
    }

    private var visibleFieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Visible Fields").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
            let visibleCount = orderedFields.filter { !config.presentation.hidden.contains($0.id) }.count
            ForEach(Array(orderedFields.enumerated()), id: \.element.id) { index, field in
                let isHidden = config.presentation.hidden.contains(field.id)
                let disableHide = !isHidden && visibleCount <= 1
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText.opacity(0.75))
                        .frame(width: 18, height: 32)
                        .accessibilityHidden(true)
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(reduce ? nil : .easeInOut(duration: 0.14)) {
                                draft.moveField(field.id, by: -1, fields: item.fields)
                            }
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption2)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(index == 0)
                        .accessibilityLabel("Move \(field.name) up")
                        Button {
                            withAnimation(reduce ? nil : .easeInOut(duration: 0.14)) {
                                draft.moveField(field.id, by: 1, fields: item.fields)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(index + 1 == orderedFields.count)
                        .accessibilityLabel("Move \(field.name) down")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.secondaryText)

                    HStack(spacing: 6) {
                        Image(systemName: field.docsSymbol).font(.caption)
                        Text(field.name).font(.subheadline).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))

                    Spacer(minLength: 4)

                    Toggle("", isOn: Binding(
                        get: { !isHidden },
                        set: { visible in
                            if visible { draft.view.configuration.presentation.hidden.remove(field.id) }
                            else if visibleCount > 1 { draft.view.configuration.presentation.hidden.insert(field.id) }
                        }
                    ))
                    .labelsHidden()
                    .disabled(disableHide)
                    .accessibilityLabel("Show \(field.name)")
                }
                .contentShape(Rectangle())
                .draggable(field.id.uuidString)
                .dropDestination(for: String.self) { items, _ in
                    guard let draggedStr = items.first,
                          let draggedID = UUID(uuidString: draggedStr),
                          draggedID != field.id,
                          let fromIdx = orderedFields.firstIndex(where: { $0.id == draggedID }),
                          let toIdx = orderedFields.firstIndex(where: { $0.id == field.id }) else { return false }
                    let delta = toIdx - fromIdx
                    let step = delta > 0 ? 1 : -1
                    withAnimation(reduce ? nil : .easeInOut(duration: 0.14)) {
                        for _ in 0..<abs(delta) {
                            draft.moveField(draggedID, by: step, fields: item.fields)
                        }
                    }
                    return true
                }
            }
            if config.presentation != .init() {
                Button("Restore Default Fields") {
                    draft.view.configuration.presentation = .init()
                }
                .font(.caption)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
    }

    private func rowMenu<T: Hashable>(_ title: String, selection: Binding<T>, options: [(T, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
            Menu {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Button {
                        selection.wrappedValue = option.0
                    } label: {
                        if selection.wrappedValue == option.0 {
                            Label(option.1, systemImage: "checkmark")
                        } else {
                            Text(option.1)
                        }
                    }
                }
            } label: {
                HStack {
                    Text(options.first(where: { $0.0 == selection.wrappedValue })?.1 ?? "")
                        .font(.subheadline)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(minHeight: 44)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
    }

    private func save(addField: Bool = false) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let edit = try draft.preparedOptions(in: item, source: initialView) {
                    try await onCommit(edit)
                }
                if addField { openChoiceEditor() } else { dismiss() }
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

/// Craft V23 118s "Switch to Kanban" required-grouping prompt.
/// Canceling leaves the previous layout completely untouched.
struct DocsSwitchToKanbanPopover: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let palette: VeritasThemePalette
    let onCancel: () -> Void
    let onAddChoiceField: () -> Void
    let onCommit: @MainActor (CollectionEdit) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFieldID: UUID?
    @State private var order: CollectionViewConfiguration.DocsGroupOrder = .firstToLast
    @State private var busy = false
    @State private var failure: String?

    private var eligible: [CollectionField] { item.fields.filter(\.supportsBoard) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Switch to Kanban").font(.headline)
                Spacer()
                Button { onCancel() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Cancel switching to Kanban")
            }

            if eligible.isEmpty {
                Text("Kanban requires a Single Select or Multi Select field to organize columns.")
                    .font(.subheadline).foregroundStyle(palette.secondaryText)
                Button {
                        onAddChoiceField()
                } label: {
                    Label("Add Choice Field", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button(DocsStrings.label("Cancel"), action: onCancel)
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.bordered)
            } else {
                Text("Group By").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                HStack(spacing: 8) {
                    Menu {
                        ForEach(eligible) { field in
                            Button {
                                selectedFieldID = field.id
                            } label: {
                                Label(field.name, systemImage: selectedFieldID == field.id ? "checkmark" : field.docsSymbol)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            let field = eligible.first { $0.id == selectedFieldID } ?? eligible[0]
                            Image(systemName: field.docsSymbol).font(.caption)
                            Text(field.name).font(.subheadline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach(CollectionViewConfiguration.DocsGroupOrder.allCases, id: \.self) { option in
                            Button {
                                order = option
                            } label: {
                                Label(option.label, systemImage: order == option ? "checkmark" : "")
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(order.label).font(.subheadline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 10) {
                    Button(DocsStrings.label("Cancel"), action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    Button("Save") { apply() }
                        .keyboardShortcut(.defaultAction)
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .disabled(busy)
                }
            }
        }
        .padding(18)
        .frame(idealWidth: 320)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .onAppear {
            if let existing = view.configuration.grouping?.fieldID,
               eligible.contains(where: { $0.id == existing }) {
                selectedFieldID = existing
            } else {
                selectedFieldID = eligible.first?.id
            }
            order = view.configuration.docsGroupOrder ?? (view.configuration.grouping?.ascending == false ? .lastToFirst : .firstToLast)
        }
        .collectionError($failure)
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func apply() {
        guard !busy, let field = eligible.first(where: { $0.id == selectedFieldID }) ?? eligible.first else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                var next = view
                next.layout = .kanban
                if next.configuration.grouping?.fieldID != field.id {
                    next.configuration.clearDocsLaneMetadata()
                }
                next.configuration.grouping = CollectionSort(field.id, ascending: order != .lastToFirst)
                next.configuration.docsGroupOrder = order
                if order == .manual && (next.configuration.docsManualLaneOrder ?? []).isEmpty {
                    next.configuration.docsManualLaneOrder = field.choices.map(\.id)
                }
                try next.configuration.validate(fields: item.fields)
                try await onCommit(.changeView(next))
                dismiss()
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

/// Craft V25 111s Group By popover (supports manual/first/last lane ordering + show/hide lanes).
struct DocsGroupByPopover: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let palette: VeritasThemePalette
    let onCommit: @MainActor (CollectionEdit) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var draft: CollectionViewDraft
    @State private var busy = false
    @State private var failure: String?

    init(item: VeritasCollection, view: CollectionSavedView, palette: VeritasThemePalette,
         onCommit: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        self.item = item
        self.view = view
        self.palette = palette
        self.onCommit = onCommit
        _draft = State(initialValue: CollectionViewDraft(.options, current: view, item: item))
    }

    private var groupableFields: [CollectionField] {
        let base = item.fields.filter { $0.kind != .relation }
        return view.layout == .kanban ? base.filter(\.supportsBoard) : base
    }

    private var activeField: CollectionField? {
        guard let id = draft.view.configuration.grouping?.fieldID else { return nil }
        return item.fields.first { $0.id == id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Menu {
                            if view.layout != .kanban {
                                Button {
                                    draft.setGroupingField(nil, fields: item.fields)
                                } label: {
                                    Label("None", systemImage: draft.view.configuration.grouping == nil ? "checkmark" : "nosign")
                                }
                                Divider()
                            }
                            ForEach(groupableFields) { field in
                                Button {
                                    draft.setGroupingField(field.id, fields: item.fields)
                                } label: {
                                    Label(field.name, systemImage: activeField?.id == field.id ? "checkmark" : field.docsSymbol)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: activeField?.docsSymbol ?? "square.stack.3d.down.right").font(.caption)
                                Text(activeField?.name ?? "None").font(.subheadline).lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)

                        if let field = activeField, field.supportsBoard {
                            Menu {
                                ForEach(CollectionViewConfiguration.DocsGroupOrder.allCases, id: \.self) { option in
                                    Button {
                                        draft.setGroupOrder(option, field: field)
                                    } label: {
                                        Label(option.label, systemImage: (draft.view.configuration.docsGroupOrder ?? .firstToLast) == option ? "checkmark" : "")
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text((draft.view.configuration.docsGroupOrder ?? (draft.view.configuration.grouping?.ascending == false ? .lastToFirst : .firstToLast)).label)
                                        .font(.subheadline).lineLimit(1)
                                    Image(systemName: "chevron.down").font(.caption2)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                        } else if let group = draft.view.configuration.grouping {
                            Button(group.ascending ? "Ascending" : "Descending") {
                                draft.view.configuration.grouping?.ascending.toggle()
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                            .buttonStyle(.plain)
                        }
                    }

                    if let field = activeField, field.supportsBoard {
                        laneVisibilitySection(field)
                    } else if let field = activeField, field.kind == .multipleChoice {
                        Text("Records with multiple choices appear in each group. Summary totals count each record once.")
                            .font(.caption).foregroundStyle(palette.secondaryText)
                    }

                    if view.layout != .kanban && draft.view.configuration.grouping != nil {
                        Button("Clear Grouping", role: .destructive) {
                            draft.setGroupingField(nil, fields: item.fields)
                        }
                        .font(.subheadline)
                    }
                }
                .padding(16)
            }
            .background(palette.cardBackground)
            .navigationTitle("Group By")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy)
                }
            }
            .disabled(busy)
            .collectionError($failure)
        }
        .frame(idealWidth: 340, idealHeight: 400)
        .background {
            DocsDraftDismissal(dirty: busy || draft.view != view) {
                guard !busy, failure == nil else { return }
                save()
            }
        }
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func laneVisibilitySection(_ field: CollectionField) -> some View {
        let ordered = orderedChoices(for: field)
        let hidden = draft.view.configuration.docsHiddenLanes ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Show/Hide groups").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
            ForEach(Array(ordered.enumerated()), id: \.element.id) { index, choice in
                HStack(spacing: 8) {
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(reduce ? nil : .easeInOut(duration: 0.14)) {
                                draft.moveLane(choice.id, by: -1, field: field)
                            }
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption2)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(index == 0)
                        .accessibilityLabel("Move \(choice.name) earlier")
                        Button {
                            withAnimation(reduce ? nil : .easeInOut(duration: 0.14)) {
                                draft.moveLane(choice.id, by: 1, field: field)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(index + 1 == ordered.count)
                        .accessibilityLabel("Move \(choice.name) later")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.secondaryText)

                    DocsChip.label(choice, fallback: index)
                    Spacer(minLength: 4)
                    Toggle("", isOn: Binding(
                        get: { !hidden.contains(choice.id) },
                        set: { draft.setLaneHidden(choice.id, hidden: !$0) }
                    ))
                    .labelsHidden()
                    .accessibilityLabel("Show \(choice.name) lane")
                }
            }
            if view.layout == .kanban {
                HStack {
                    Text("Unassigned")
                        .font(.subheadline)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { draft.view.configuration.docsHideUnassignedLane != true },
                        set: { draft.setUnassignedHidden(!$0) }
                    ))
                    .labelsHidden()
                    .accessibilityLabel("Show Unassigned lane")
                }
            }
            Text("Hidden lanes keep all their records and remain included in totals and exports.")
                .font(.caption).foregroundStyle(palette.secondaryText)
        }
    }

    private func orderedChoices(for field: CollectionField) -> [CollectionChoice] {
        let choices = field.choices
        switch draft.view.configuration.docsGroupOrder {
        case .firstToLast: return choices
        case .lastToFirst: return choices.reversed()
        case .manual:
            guard let manual = draft.view.configuration.docsManualLaneOrder, !manual.isEmpty else { return choices }
            var remaining = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
            let ordered = manual.compactMap { remaining.removeValue(forKey: $0) }
            return ordered + choices.filter { remaining[$0.id] != nil }
        case nil:
            return draft.view.configuration.grouping?.ascending == false ? choices.reversed() : choices
        }
    }

    private func save() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let edit = try draft.preparedOptions(in: item, source: view) {
                    try await onCommit(edit)
                }
                dismiss()
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

/// Craft V23 20–40s & V25 223–225s focused Filter / Sort popovers (reusing CollectionViewDraft validation).
struct DocsFilterPopover: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let palette: VeritasThemePalette
    let onCommit: @MainActor (CollectionEdit) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: CollectionViewDraft
    @State private var editingFilter: CollectionFilterDraft?
    @State private var busy = false
    @State private var failure: String?

    init(item: VeritasCollection, view: CollectionSavedView, palette: VeritasThemePalette, initialField: CollectionField? = nil,
         onCommit: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        self.item = item
        self.view = view
        self.palette = palette
        self.onCommit = onCommit
        _editingFilter = State(initialValue: initialField.map { CollectionFilterDraft(field: $0) })
        _draft = State(initialValue: CollectionViewDraft(.options, current: view, item: item))
    }

    var body: some View {
        NavigationStack {
            Form {
                if !draft.view.configuration.filters.isEmpty {
                    Picker("Match", selection: $draft.view.configuration.mode) {
                        Text("All conditions").tag(CollectionFilterMode.all)
                        Text("Any condition").tag(CollectionFilterMode.any)
                    }
                }
                Section("Rules") {
                    ForEach(Array(draft.view.configuration.filters.enumerated()), id: \.offset) { index, rule in
                        if let field = item.fields.first(where: { $0.id == rule.fieldID }) {
                            HStack {
                                Button {
                                    editingFilter = CollectionFilterDraft(field: field, index: index, rule: rule)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Label(field.name, systemImage: field.docsSymbol).foregroundStyle(.primary)
                                        Text(rule.summary(field)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    draft.view.configuration.filters.remove(at: index)
                                    if draft.view.configuration.filters.isEmpty {
                                        draft.view.configuration.mode = .all
                                    }
                                } label: {
                                    Image(systemName: "minus.circle").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove filter on \(field.name)")
                            }
                        }
                    }
                    Button("Add Filter", systemImage: "plus") {
                        if let first = item.fields.first { editingFilter = CollectionFilterDraft(field: first) }
                    }
                    .disabled(item.fields.isEmpty)
                    if !draft.view.configuration.filters.isEmpty {
                        Button("Clear Filters", role: .destructive) {
                            draft.view.configuration.filters = []
                            draft.view.configuration.mode = .all
                        }
                    }
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { save() }.keyboardShortcut(.defaultAction).disabled(busy)
                }
            }
            .sheet(item: $editingFilter) { input in
                CollectionFilterSheet(draft: input, fields: item.fields) { rule in
                    if let index = input.index {
                        draft.view.configuration.filters[index] = rule
                    } else {
                        draft.view.configuration.filters.append(rule)
                    }
                }
            }
            .disabled(busy)
            .collectionError($failure)
        }
        .frame(idealWidth: 360, idealHeight: 420)
        .background {
            DocsDraftDismissal(dirty: busy || draft.view != view) {
                guard !busy, failure == nil else { return }
                save()
            }
        }
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func save() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let edit = try draft.preparedOptions(in: item, source: view) {
                    try await onCommit(edit)
                }
                dismiss()
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

struct DocsSortPopover: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let palette: VeritasThemePalette
    let onCommit: @MainActor (CollectionEdit) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: CollectionViewDraft
    @State private var busy = false
    @State private var failure: String?

    init(item: VeritasCollection, view: CollectionSavedView, palette: VeritasThemePalette,
         onCommit: @escaping @MainActor (CollectionEdit) async throws -> Void) {
        self.item = item
        self.view = view
        self.palette = palette
        self.onCommit = onCommit
        _draft = State(initialValue: CollectionViewDraft(.options, current: view, item: item))
    }

    private var sortable: [CollectionField] { item.fields.filter { $0.kind != .relation } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort Priority") {
                    ForEach(Array(draft.view.configuration.sorts.enumerated()), id: \.element.fieldID) { index, sort in
                        if let field = item.fields.first(where: { $0.id == sort.fieldID }) {
                            HStack(spacing: 8) {
                                Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                                Text(field.name).lineLimit(1)
                                Spacer()
                                Button(sort.ascending ? "Asc" : "Desc") {
                                    draft.view.configuration.sorts[index].ascending.toggle()
                                }
                                .buttonStyle(.bordered)
                                Button { draft.moveSort(field.id, by: -1) } label: { Image(systemName: "arrow.up") }
                                    .disabled(index == 0).buttonStyle(.borderless)
                                Button { draft.moveSort(field.id, by: 1) } label: { Image(systemName: "arrow.down") }
                                    .disabled(index + 1 == draft.view.configuration.sorts.count).buttonStyle(.borderless)
                                Button(role: .destructive) {
                                    draft.view.configuration.sorts.remove(at: index)
                                } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Remove sort on \(field.name)")
                            }
                        }
                    }
                    let available = sortable.filter { field in
                        !draft.view.configuration.sorts.contains { $0.fieldID == field.id }
                    }
                    Menu {
                        ForEach(available) { field in
                            Button {
                                draft.view.configuration.sorts.append(CollectionSort(field.id))
                            } label: {
                                Label(field.name, systemImage: field.docsSymbol)
                            }
                        }
                    } label: {
                        Label("Add Sort", systemImage: "plus")
                    }
                    .disabled(available.isEmpty)
                    if !draft.view.configuration.sorts.isEmpty {
                        Button("Clear Sorting", role: .destructive) { draft.view.configuration.sorts = [] }
                    }
                }
            }
            .navigationTitle("Sort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { save() }.keyboardShortcut(.defaultAction).disabled(busy)
                }
            }
            .disabled(busy)
            .collectionError($failure)
        }
        .frame(idealWidth: 360, idealHeight: 380)
        .background {
            DocsDraftDismissal(dirty: busy || draft.view != view) {
                guard !busy, failure == nil else { return }
                save()
            }
        }
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func save() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if let edit = try draft.preparedOptions(in: item, source: view) {
                    try await onCommit(edit)
                }
                dismiss()
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

/// Craft V26 9–37s Configure Collection (schema & field chips — strictly separate from view rename/options).
struct DocsConfigureCollectionSheet: View {
    let item: VeritasCollection
    let palette: VeritasThemePalette
    let onCommit: @MainActor (CollectionEdit) async throws -> Void
    let onEditField: (CollectionField?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var originalRevision: UUID
    @State private var originalOwner: UUID
    @State private var pendingField: CollectionField?
    @State private var confirmRename = false
    @State private var busy = false
    @State private var failure: String?

    init(item: VeritasCollection, palette: VeritasThemePalette,
         onCommit: @escaping @MainActor (CollectionEdit) async throws -> Void,
         onEditField: @escaping (CollectionField?) -> Void) {
        self.item = item
        self.palette = palette
        self.onCommit = onCommit
        self.onEditField = onEditField
        _name = State(initialValue: item.name)
        _originalOwner = State(initialValue: item.id)
        _originalRevision = State(initialValue: item.revision)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Collection Name").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                        TextField("Collection name", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Fields").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                        VStack(spacing: 8) {
                            ForEach(item.fields) { field in
                                Button {
                                    requestField(field)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: field.docsSymbol).frame(width: 24)
                                            .foregroundStyle(palette.accentBlue)
                                        Text(field.name).font(.subheadline.weight(.medium))
                                        Spacer()
                                        Text(field.docsLabel).font(.caption).foregroundStyle(palette.secondaryText)
                                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(palette.secondaryText)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 10)
                                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                            Button {
                                requestField(nil)
                            } label: {
                                Label("Add field", systemImage: "plus.circle.fill")
                                    .frame(maxWidth: .infinity, minHeight: 42)
                                    .background(palette.accentBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Field changes apply to all views and records in this Collection.")
                        .font(.caption).foregroundStyle(palette.secondaryText)
                }
                .padding(18)
            }
            .navigationTitle("Configure Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveName() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .disabled(busy)
            .collectionError($failure)
        }
        .frame(idealWidth: 380, idealHeight: 460)
        .interactiveDismissDisabled(busy || name != item.name)
        .confirmationDialog("Save the Collection name before editing fields?", isPresented: $confirmRename,
                            titleVisibility: .visible) {
            Button("Save and Continue") { saveName(thenEdit: true) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Discard Name Change", role: .destructive) { continueToField() }
            Button("Keep Editing", role: .cancel) {}
        }
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func requestField(_ field: CollectionField?) {
        guard !busy, item.id == originalOwner, item.revision == originalRevision else {
            failure = collectionErrorMessage(CollectionPlacementError.stale)
            return
        }
        pendingField = field
        if name.trimmingCharacters(in: .whitespacesAndNewlines) == item.name {
            continueToField()
        } else {
            confirmRename = true
        }
    }

    private func continueToField() {
        onEditField(pendingField)
        dismiss()
    }

    private func saveName(thenEdit: Bool = false) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        guard item.id == originalOwner, item.revision == originalRevision else {
            failure = collectionErrorMessage(CollectionPlacementError.stale)
            return
        }
        if trimmed == item.name {
            if thenEdit { continueToField() } else { dismiss() }
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await onCommit(.rename(trimmed))
                if thenEdit { continueToField() } else { dismiss() }
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

/// Craft V26 68s container styling palette (writes ONLY `CollectionPlacement.docsStyle`).
struct DocsPlacementStylePopover: View {
    let initialStyle: DocsPlacementStyle?
    let palette: VeritasThemePalette
    let onApply: (DocsPlacementStyle?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var style: DocsPlacementStyle
    @State private var customColor: Color

    init(style: DocsPlacementStyle?, palette: VeritasThemePalette, onApply: @escaping (DocsPlacementStyle?) -> Void) {
        self.initialStyle = style
        self.palette = palette
        self.onApply = onApply
        _style = State(initialValue: style ?? DocsPlacementStyle())
        _customColor = State(initialValue: DocsPlacementPalette.color(for: style) ?? palette.accentBlue)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Container Color").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(DocsPlacementPalette.swatches) { swatch in
                        let active = style.customHex == nil && style.tintIndex == swatch.id
                        Button {
                            style.tintIndex = swatch.id
                            style.customHex = nil
                            if style.blockStyle == nil { style.blockStyle = .tinted }
                        } label: {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(swatch.color)
                                .frame(minHeight: 44)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(active ? palette.accentBlue : Color.primary.opacity(0.18),
                                                      lineWidth: active ? 2.5 : 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(swatch.name)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }

                ColorPicker("Custom Tint", selection: $customColor, supportsOpacity: false)
                    .font(.subheadline)
                    .onChange(of: customColor) { _, next in
                        style.customHex = DocsPlacementPalette.hexString(from: next)
                        style.tintIndex = nil
                        if style.blockStyle == nil { style.blockStyle = .tinted }
                    }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Style").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                    Picker("Block style", selection: Binding(
                        get: { style.blockStyle ?? .tinted },
                        set: { style.blockStyle = $0 }
                    )) {
                        Text("Card").tag(DocsPlacementStyle.BlockStyle.card)
                        Text("Tinted").tag(DocsPlacementStyle.BlockStyle.tinted)
                        Text("Outline").tag(DocsPlacementStyle.BlockStyle.outline)
                    }
                    .pickerStyle(.segmented)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Border").font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
                    Picker("Border", selection: Binding(
                        get: { style.borderStyle ?? .subtle },
                        set: { style.borderStyle = $0 }
                    )) {
                        Text("None").tag(DocsPlacementStyle.BorderStyle.none)
                        Text("Subtle").tag(DocsPlacementStyle.BorderStyle.subtle)
                        Text("Accent").tag(DocsPlacementStyle.BorderStyle.accent)
                    }
                    .pickerStyle(.segmented)
                }

                Button("Reset to Default Style") {
                    onApply(nil)
                    dismiss()
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .disabled((initialStyle ?? DocsPlacementStyle()).isDefault && style.isDefault)

                Text("Applies only to this placement. Shared records, other links and view settings stay unchanged.")
                    .font(.caption).foregroundStyle(palette.secondaryText)
            }
            .padding(16)
            .navigationTitle("Placement Style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(style.isDefault ? nil : style)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(idealWidth: 330, idealHeight: 410)
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }
}
