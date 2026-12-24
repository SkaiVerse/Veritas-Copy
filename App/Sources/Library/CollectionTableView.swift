import SwiftUI
import DocumentModel

/// Shared presentation only. The host owns the draft, history and persistence.
struct CollectionTableView: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let palette: VeritasThemePalette
    let missingView: Bool
    let savedRecord: UUID?
    let select: (UUID) -> Void
    let configure: (CollectionViewDraft.Action) -> Void
    let deleteView: () -> Void
    let editField: (CollectionField) -> Void
    let editRecord: (CollectionRecord, CollectionTablePresentation) -> Void
    let newCard: (CollectionRecord) -> Void
    let moveCard: (CollectionCardSource, UUID?, Bool) -> Void
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 224
    @ScaledMetric(relativeTo: .body) private var cellWidth: CGFloat = 176.0
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 54.0

    @State private var snapshot: CollectionTablePresentation?
    @State private var failure: String?
    @State private var deleting = false
    @State private var collapsed = Set<CollectionValue?>()

    private var key: CollectionTablePresentation.Key { .init(item, view) }
    private var grouping: CollectionField? {
        guard let rule = view.configuration.grouping else { return nil }
        return item.fields.first { $0.id == rule.fieldID }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            if missingView {
                Text("The previous view is unavailable. Showing \(view.name). Note links are unchanged.")
                    .font(.footnote).foregroundStyle(palette.secondaryText).padding(.horizontal)
            }
            if item.fields.isEmpty && item.records.isEmpty && view.layout == .table {
                ContentUnavailableView("No fields", systemImage: "tablecells",
                                       description: Text("Add a field to start recording values."))
            } else if let snapshot, snapshot.key == key {
                summary(snapshot)
                content(snapshot)
            } else if let failure {
                ContentUnavailableView("View unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: key) { @MainActor in
            failure = nil
            guard snapshot?.key != key else { return }
            do {
                let next = try await CollectionTablePresentation.make(item, view: view, savedRecord: savedRecord)
                try Task.checkCancellation()
                snapshot = next
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { failure = collectionErrorMessage(error) }
            }
        }
        .onChange(of: view.layout) { _, _ in collapsed.removeAll() }
        .onChange(of: view.id) { _, _ in collapsed.removeAll() }
        .onChange(of: view.configuration.grouping?.fieldID) { _, _ in collapsed.removeAll() }
        .confirmationDialog("Delete “\(view.name)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete View", role: .destructive, action: deleteView)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Records will stay in this Collection. Notes using this view will have a missing view link. Undo restores the original view and its links.")
        }
    }

    private var controls: some View {
        HStack {
            Menu {
                Picker("Saved views", selection: Binding(get: { view.id }, set: select)) {
                    ForEach(item.views) { other in Label(other.name, systemImage: other.layout.symbol).tag(other.id) }
                }.pickerStyle(.inline)
                Divider()
                Button("New View", systemImage: "plus") { configure(.create) }
                Button("Rename View", systemImage: "pencil") { configure(.rename) }
                Button("Duplicate View", systemImage: "plus.square.on.square") { configure(.duplicate) }
                Button(role: .destructive) { deleting = true } label: {
                    Label("Delete View", systemImage: "trash")
                }.disabled(item.views.count <= 1)
            } label: {
                HStack {
                    Image(systemName: view.layout.symbol)
                    Text(view.name).lineLimit(1).font(.headline)
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(minHeight: 44)
            }.accessibilityLabel("Saved views, \(view.name)")
            Spacer()
            if item.views.count > 1, let index = item.views.firstIndex(where: { $0.id == view.id }) {
                Button {
                    select(item.views[(index + item.views.count - 1) % item.views.count].id)
                } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .accessibilityLabel("Previous view")
                Button {
                    select(item.views[(index + 1) % item.views.count].id)
                } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .accessibilityLabel("Next view")
            }
            Button { configure(.options) } label: {
                ViewThatFits(in: .horizontal) {
                    Label("View Options", systemImage: "slider.horizontal.3").fixedSize()
                    Image(systemName: "slider.horizontal.3")
                }.frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("View options")
            .keyboardShortcut("v", modifiers: [.command, .option])
        }
        .padding(.horizontal)
        .background(palette.cardBackground)
    }

    private func summary(_ snapshot: CollectionTablePresentation) -> some View {
        let result = snapshot.result
        let options = view.configuration
        let showActions = !options.filters.isEmpty || !options.sorts.isEmpty ||
            options.grouping != nil || options.presentation != .init()
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(result.count) of \(item.records.count) records")
                .font(.subheadline.weight(.semibold))
            if showActions {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        if !options.filters.isEmpty {
                            Button("Filters (\(options.filters.count))") { configure(.options) }
                        }
                        if !options.sorts.isEmpty {
                            Button("Sort (\(options.sorts.count))") { configure(.options) }
                        }
                        if let grouping {
                            Button("Group by \(grouping.name)") { configure(.options) }
                            if view.layout != .kanban {
                                Button("Expand All") { collapsed.removeAll() }.disabled(collapsed.isEmpty)
                                Button("Collapse All") { collapsed = Set(result.groups.map(\.id)) }
                                    .disabled(result.groups.isEmpty)
                            }
                        }
                        if options.presentation != .init() {
                            Button("Fields (\(result.fields.count))") { configure(.options) }
                        }
                    }.frame(minHeight: 44).font(.subheadline)
                }
            }
            if !result.summaries.isEmpty {
                CollectionSummaryStrip(rules: options.summaries, result: result)
            }
            if snapshot.filteredOut && savedRecord != nil {
                Label("Record saved. It doesn’t match this view’s filters.", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.vertical, 6)
        .foregroundStyle(palette.primaryText)
    }

    @ViewBuilder private func content(_ presentation: CollectionTablePresentation) -> some View {
        if view.layout == .kanban, let grouping {
            CollectionBoardView(item: item, view: view, field: grouping, result: presentation.result,
                                palette: palette, open: { editRecord($0, presentation) },
                                create: newCard, move: moveCard)
                .id(view.id)
        } else if view.layout == .gallery || item.fields.isEmpty {
            gallery(presentation)
        } else {
            grid(presentation.result)
        }
    }

    private func gallery(_ presentation: CollectionTablePresentation) -> some View {
        let result = presentation.result
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if result.count == 0 {
                    ContentUnavailableView(item.records.isEmpty ? "No records" : "No matches",
                                           systemImage: "square.grid.2x2",
                                           description: Text(item.records.isEmpty ? "Add a record to get started." : "Try changing the filters in View Options."))
                }
                ForEach(result.groups) { group in
                    if let grouping { groupHeader(group, field: grouping) }
                    if view.configuration.grouping == nil || !collapsed.contains(group.id) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 12, alignment: .top)],
                                  spacing: 12) {
                            ForEach(group.rows) { row in
                                let record = item.records[row.index]
                                CollectionCard(record: record, fields: result.fields, palette: palette) {
                                    editRecord(record, presentation)
                                }
                            }
                        }
                    }
                }
            }.padding()
        }.id(view.id)
    }

    private func grid(_ result: CollectionViewResult) -> some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    if result.count == 0 {
                        Text(item.records.isEmpty ? "Add a record to get started." : "No matches. Adjust the filters in View Options.")
                            .foregroundStyle(palette.secondaryText).padding()
                    }
                    ForEach(result.groups) { group in
                        if let grouping { groupHeader(group, field: grouping) }
                        if view.configuration.grouping == nil || !collapsed.contains(group.id) {
                            ForEach(group.rows) { row in
                                HStack(spacing: 0) {
                                    ForEach(result.fields) { field in
                                        cell(item.records[row.index], field, row: row.index + 1)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    headers(result.fields)
                }
            }
        }
        .id(view.id)
        .buttonStyle(.plain)
        .foregroundStyle(palette.primaryText)
    }

    private func groupHeader(_ group: CollectionViewResult.Group, field: CollectionField) -> some View {
        let closed = collapsed.contains(group.id)
        let name = field.display(group.id) ?? "Unassigned"
        return Button {
            if closed { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
        } label: {
            HStack {
                Image(systemName: closed ? "chevron.right" : "chevron.down")
                Text(name).fontWeight(.semibold)
                Text("(\(group.rows.count))").foregroundStyle(palette.secondaryText)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(field.name), \(name), \(group.rows.count) records")
        .accessibilityValue(closed ? "Collapsed" : "Expanded")
        .accessibilityHint(closed ? "Expand group" : "Collapse group")
    }

    private func headers(_ fields: [CollectionField]) -> some View {
        HStack(spacing: 0) {
            ForEach(fields) { field in
                Button { editField(field) } label: {
                    HStack {
                        Image(systemName: field.kind.symbol).foregroundStyle(palette.accentBlue)
                        Text(field.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .frame(width: cellWidth, height: rowHeight)
                    .background(palette.cardBackground)
                    .overlay(Rectangle().strokeBorder(palette.cardBorder, lineWidth: 0.5))
                }
                .accessibilityLabel("Edit field \(field.name), \(field.kind.label)")
            }
        }.accessibilityAddTraits(.isHeader)
    }

    private func cell(_ record: CollectionRecord, _ field: CollectionField, row: Int) -> some View {
        let value = field.display(record.values[field.id])
        return Button {
            if let snapshot, snapshot.key == key { editRecord(record, snapshot) }
        } label: {
            Text(value ?? "—")
                .lineLimit(2)
                .foregroundStyle(value == nil ? palette.secondaryText : palette.primaryText)
                .padding(.horizontal, 10)
                .frame(width: cellWidth, height: rowHeight, alignment: .leading)
                .background(palette.cardBackground)
                .overlay(Rectangle().strokeBorder(palette.cardBorder, lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Record \(row), \(field.name)")
        .accessibilityValue(value ?? "Blank")
        .accessibilityHint("Edit this record")
    }
}

private extension CollectionSavedView.Layout {
    var symbol: String {
        switch self {
        case .table: return "tablecells"
        case .gallery: return "square.grid.2x2"
        case .kanban: return "rectangle.split.3x1"
        }
    }
}

extension CollectionField.Kind {
    var label: String {
        switch self {
        case .text: return "Text"
        case .number: return "Number"
        case .date: return "Date"
        case .checkbox: return "Checkbox"
        case .url: return "URL"
        case .singleChoice: return "Single choice"
        case .multipleChoice: return "Multiple choice"
        case .relation: return "Relation"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .number: return "number"
        case .date: return "calendar"
        case .checkbox: return "checkmark.square"
        case .url: return "link"
        case .singleChoice: return "checkmark.circle"
        case .multipleChoice: return "checklist"
        case .relation: return "arrow.triangle.branch"
        }
    }
}

extension CollectionField {
    func display(_ value: CollectionValue?) -> String? {
        switch value {
        case .none: return nil
        case .text(let text): return text.isEmpty ? "Empty text" : text
        case .url(let url): return url
        case .number(let number): return number.formatted(.number.precision(.significantDigits(1...15)))
        case .date(let year, let month, let day): return String(format: "%04d-%02d-%02d", year, month, day)
        case .checkbox(let checked): return checked ? "Checked" : "Unchecked"
        case .singleChoice(let id): return choices.first { $0.id == id }?.name
        case .multipleChoice(let ids):
            return choices.filter { ids.contains($0.id) }.map(\.name).joined(separator: ", ")
        case .relation(let links): return "\(links.count) related records"
        }
    }
}
