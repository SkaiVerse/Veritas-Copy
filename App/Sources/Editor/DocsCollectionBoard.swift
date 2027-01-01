import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import DocumentModel

/// Own-process identity-only payload matching CollectionCards' drag contract.
private struct DocsBoardDrag: Codable, Transferable {
    let source: CollectionCardSource
    // Optional for interoperability with existing Library lane transfers.
    var session: UUID? = nil

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.veritas.notes.collection-card", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

/// Craft V25-matched Kanban board for modern Docs Collections (8L.3d).
/// Preserves multi-choice memberships, cyan drop indicator, accessible Move menu,
/// lane colors, hidden/empty lanes, and confirmation before clearing multiple choices.
struct DocsCollectionBoard: View {
    @Binding var rowOrder: DocsRowOrder
    let projection: DocsCollectionInlineProjection
    let palette: VeritasThemePalette
    let searchQuery: String
    let selectedRecord: UUID?
    let readOnly: Bool
    var onClearSearch: (() -> Void)? = nil
    var recordReturn: DocsRecordReturn? = nil
    var onSelectRecord: ((UUID) -> Void)? = nil
    var onOpenRecordWithOrigin: ((UUID, String?, Int?) -> Void)? = nil
    let onOpenRecord: (UUID) -> Void
    let onDuplicateRecord: (UUID) -> Void
    let onDeleteRecord: (UUID) -> Void
    let onAddRecord: (UUID?) -> Void
    let saveLayout: (CollectionSavedView) -> Void
    let onMoveCard: (CollectionCardSource, UUID?, Bool) -> Void
    let onHideLane: (UUID?) -> Void
    let onMoveLane: (UUID, Int) -> Void
    let onOpenGroupSettings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @State private var boardSession = UUID()
    @State private var targetedLaneKey: String?
    @State private var draggingSource: CollectionCardSource?
    @State private var targetCard: CollectionCardSource?
    @State private var clearingSource: CollectionCardSource?

    private var boardField: CollectionField? { projection.boardField }
    private var showColors: Bool { projection.view.configuration.docsShowColumnColors ?? true }
    private var limitFieldSpace: Bool { projection.view.configuration.docsLimitFieldSpace ?? false }
    private var laneWidth: CGFloat { CGFloat((projection.view.configuration.docsColumnWidth ?? .regular).points) }

    var body: some View {
        if let field = boardField {
            let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let visibleMatched = projection.visibleGroups.reduce(0) {
                $0 + projection.matchingRows(in: $1, query: searchQuery).count
            }
            VStack(alignment: .leading, spacing: 6) {
                if projection.hiddenLaneCount > 0 && !readOnly {
                    Button {
                        onOpenGroupSettings()
                    } label: {
                        Label("\(projection.hiddenLaneCount) hidden \(projection.hiddenLaneCount == 1 ? "lane" : "lanes") — Manage",
                              systemImage: "eye.slash")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if projection.visibleGroups.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("All columns are hidden. Totals and exports still include all matching records.")
                            .font(.caption).foregroundStyle(palette.secondaryText)
                        Button("Manage Columns", action: onOpenGroupSettings).disabled(readOnly)
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                } else {
                    if !trimmedSearch.isEmpty && visibleMatched == 0 {
                        HStack(spacing: 8) {
                            Text("No matching cards for “\(trimmedSearch)”.")
                                .font(.caption).foregroundStyle(palette.secondaryText)
                            if let onClearSearch {
                                Button(DocsStrings.label("Clear Search"), action: onClearSearch)
                                    .font(.caption.weight(.medium))
                                    .buttonStyle(.borderless)
                            }
                        }
                    } else if projection.matchingCount == 0 && !projection.view.configuration.filters.isEmpty {
                        Text("No records match the current filters.")
                            .font(.caption).foregroundStyle(palette.secondaryText)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 10) {
                            ForEach(Array(projection.visibleGroups.enumerated()), id: \.element.id) { index, group in
                                laneView(group, field: field, index: index)
                                    .frame(width: laneWidth)
                                .id(returnLaneKey(group.id))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .returningRecord(recordReturn, key: recordReturn?.origin.groupOccurrence, part: .lane)
                }
            }
            .onDisappear {
                targetedLaneKey = nil
                draggingSource = nil
                targetCard = nil
            }
            .confirmationDialog("Clear all choices for \(field.name)?", isPresented: Binding(
                get: { clearingSource != nil }, set: { if !$0 { clearingSource = nil } }
            ), titleVisibility: .visible, presenting: clearingSource) { source in
                Button("Move to Unassigned", role: .destructive) {
                    onMoveCard(source, nil, true)
                }
                Button(DocsStrings.label("Cancel"), role: .cancel) {}
            } message: { _ in
                Text("This record will leave every assigned column for this field.")
            }
        } else {
            VStack(spacing: 8) {
                Text("Choose a Single Select or Multi Select field for Kanban columns.")
                    .font(.subheadline).foregroundStyle(palette.secondaryText)
                Button("Configure Columns", action: onOpenGroupSettings).disabled(readOnly)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func returnLaneKey(_ value: CollectionValue?) -> String {
        if case .singleChoice(let id) = value { return laneKey(id) }
        return laneKey(nil)
    }

    private func laneKey(_ choiceID: UUID?) -> String {
        choiceID?.uuidString ?? "unassigned"
    }

    private func laneView(_ group: CollectionViewResult.Group, field: CollectionField, index: Int) -> some View {
        let choiceID: UUID? = {
            if case .singleChoice(let id) = group.id { return id }
            return nil
        }()
        let choice = choiceID.flatMap { id in field.choices.first { $0.id == id } }
        let choiceIdx = choiceID.flatMap { id in field.choices.firstIndex { $0.id == id } } ?? index
        let title = choice?.name ?? "Unassigned"
        let tint = showColors ? DocsPlacementPalette.laneTint(for: choice, fallbackIndex: choiceIdx) : Color.secondary
        let rows = rowOrder.rows(in: group, projection: projection, query: searchQuery)
        let key = laneKey(choiceID)
        let overCard = targetCard.map { $0.column == choiceID } == true
        let sameLane = draggingSource.map { $0.column == choiceID } == true
        let isTargeted = !readOnly && !sameLane && (targetedLaneKey == key || overCard)

        return VStack(alignment: .leading, spacing: 8) {
            laneHeader(title: title, choice: choice, choiceID: choiceID, tint: tint, count: rows.count, field: field)
                .overlay(alignment: .bottom) {
                    // V25 at 31 seconds. The insertion line lives in the existing gap.
                    if isTargeted {
                        Capsule().fill(Color.cyan).frame(height: 2.5).offset(y: 5)
                            .transition(reduce ? .identity : .opacity)
                            .allowsHitTesting(false)
                    }
                }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { localIndex, row in
                        let record = projection.item.records[row.index]
                        boardCard(record, field: field, columnID: choiceID, groupKey: key, rowIndex: localIndex,
                                  group: group, rows: rows)
                            .id(key + "-" + record.id.uuidString)
                    }

                    if !readOnly {
                        Button { onAddRecord(choiceID) } label: {
                            Image(systemName: "plus")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryText)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Color.primary.opacity(palette.isDark ? 0.06 : 0.04),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add record to \(title)")
                    }
                }
                .measuredCollectionBody(extra: 62)
            }
            .returningRecord(recordReturn, key: key == recordReturn?.origin.groupOccurrence ? recordReturn?.origin.rowKey : nil)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(showColors ? tint.opacity(palette.isDark ? 0.12 : 0.075) : Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .dropDestination(for: DocsBoardDrag.self) { items, _ in
            targetedLaneKey = nil
            draggingSource = nil
            targetCard = nil
            guard !readOnly, items.count == 1, let source = items.first?.source,
                  source.collectionID == projection.item.id,
                  source.revision == projection.item.revision,
                  source.viewID == projection.view.id,
                  source.column != choiceID else { return false }
            requestMove(source, to: choiceID, field: field)
            return true
        } isTargeted: { active in
            withAnimation(reduce ? nil : .easeInOut(duration: 0.12)) {
                if active && !readOnly { targetedLaneKey = key }
                else if targetedLaneKey == key { targetedLaneKey = nil }
            }
        }
    }

    private func laneHeader(title: String, choice: CollectionChoice?, choiceID: UUID?,
                            tint: Color, count: Int, field: CollectionField) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(showColors && choice != nil ? tint : palette.primaryText)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(tint.opacity(showColors ? (palette.isDark ? 0.24 : 0.18) : 0.12),
                            in: RoundedRectangle(cornerRadius: 6))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("\(title), \(DocsCollectionGallery.recordCountLabel(count))")

            if count > 0 {
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 2)

            if !readOnly {
                Menu {
                    Button("Add Record", systemImage: "plus") { onAddRecord(choiceID) }
                    if let choiceID {
                        let ordered = projection.orderedBoardChoices()
                        if let pos = ordered.firstIndex(where: { $0.id == choiceID }) {
                            Divider()
                            Button("Move Lane Left", systemImage: "arrow.left") { onMoveLane(choiceID, -1) }
                                .disabled(pos == 0)
                            Button("Move Lane Right", systemImage: "arrow.right") { onMoveLane(choiceID, 1) }
                                .disabled(pos + 1 == ordered.count)
                        }
                    }
                    Divider()
                    Button("Hide Lane", systemImage: "eye.slash") { onHideLane(choiceID) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryText)
                .accessibilityLabel("Lane options for \(title)")

                Button { onAddRecord(choiceID) } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryText)
                .accessibilityLabel("Add to \(title)")
            }
        }
    }

    private func boardCard(_ record: CollectionRecord, field: CollectionField, columnID: UUID?,
                           groupKey: String, rowIndex: Int, group: CollectionViewResult.Group,
                           rows: [CollectionViewResult.Row]) -> some View {
        let source = CollectionCardSource(item: projection.item, viewID: projection.view.id, recordID: record.id, column: columnID)
        let fields = DocsCardFields(projection.result.fields, record: record, limit: limitFieldSpace ? 2 : nil)
        let titleText = fields.title
        let shownFields = fields.shown
        let isSelected = selectedRecord == record.id
        let isDragging = draggingSource == source

        return Button {
            if !readOnly {
                if let onOpenRecordWithOrigin {
                    onOpenRecordWithOrigin(record.id, groupKey, rowIndex)
                } else {
                    onOpenRecord(record.id)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(titleText.isEmpty ? "Title" : titleText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(titleText.isEmpty ? palette.secondaryText : palette.primaryText)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .padding(.trailing, !readOnly && onSelectRecord != nil ? 44 : 0)

                ForEach(shownFields) { property in
                    if let value = record.values[property.id] {
                        compactPropertyBadge(field: property, value: value)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                }
                if fields.hiddenCount > 0 {
                    Text("+\(fields.hiddenCount) more")
                        .font(.caption2).foregroundStyle(palette.secondaryText)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .strokeBorder(isSelected ? Color.cyan : palette.cardBorder.opacity(0.75),
                              lineWidth: isSelected ? (differentiateWithoutColor ? 3 : 2) : 0.75))
            .opacity(isDragging ? 0.55 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(DocsRecordCardStyle())
        .modifier(DocsBoardLift(enabled: !readOnly, payload: DocsBoardDrag(source: source, session: boardSession)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(titleText.isEmpty ? "Title" : titleText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                if let choiceID = columnID, let idx = field.choices.firstIndex(where: { $0.id == choiceID }) {
                    DocsChip.label(field.choices[idx], fallback: idx)
                }
            }
            .padding(10)
            .frame(width: min(laneWidth - 20, 220), alignment: .leading)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            .onAppear { draggingSource = source }
            .onDisappear { if draggingSource == source { draggingSource = nil } }
        })
        .modifier(DocsCardLanding(enabled: !readOnly, session: boardSession, target: source,
                                  sorted: DocsGalleryReorder.lockReason(view: projection.view, connectedViews: projection.item.views) != nil,
                                  rows: rows,
                                  lifted: draggingSource, targeted: $targetCard) { drag, action in
            targetedLaneKey = nil
            draggingSource = nil
            switch action {
            case .position:
                return rowOrder.move(drag.recordID, onto: record.id, in: group,
                                     projection: projection, query: searchQuery, save: saveLayout)
            case .lane:
                requestMove(drag, to: columnID, field: field)
                return true
            case .reject:
                return false
            }
        })
        .overlay(alignment: .topTrailing) {
            if !readOnly, let onSelectRecord {
                DocsRecordSelectionButton(selected: isSelected, title: titleText.isEmpty ? "Untitled" : titleText) {
                    onSelectRecord(record.id)
                }
            }
        }
        .contextMenu {
            if !readOnly {
                Button("Edit Properties", systemImage: "slider.horizontal.3") { onOpenRecord(record.id) }
                Button("Duplicate Item", systemImage: "doc.on.doc") { onDuplicateRecord(record.id) }
                cardPositions(group, rows: rows, index: rowIndex)
                Menu("Move to…", systemImage: "arrow.left.arrow.right") {
                    ForEach(projection.result.groups) { destination in
                        let destID: UUID? = {
                            if case .singleChoice(let id) = destination.id { return id }
                            return nil
                        }()
                        if destID != columnID {
                            let destName = field.display(destination.id) ?? "Unassigned"
                            Button(destName) {
                                requestMove(source, to: destID, field: field)
                            }
                        }
                    }
                }
                Divider()
                Button(role: .destructive) { onDeleteRecord(record.id) } label: {
                    Label("Delete Item", systemImage: "trash")
                }
            }
        }
        .accessibilityLabel((titleText.isEmpty ? "Untitled" : titleText) + ", in \(field.display(columnID.map { .singleChoice($0) }) ?? "Unassigned")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(fields.accessibilitySummary(record: record))
        .accessibilityHint(readOnly ? "" : (!projection.item.manualRowOrderLocked
            ? "Move cards within this lane. Moving to another lane changes the record."
            : "Remove sorting and filters from all views to position cards. Moving to another lane changes the record."))
        .accessibilityActions {
            if !readOnly {
                ForEach(projection.result.groups) { destination in
                    let destID: UUID? = {
                        if case .singleChoice(let id) = destination.id { return id }
                        return nil
                    }()
                    if destID != columnID {
                        let destName = field.display(destination.id) ?? "Unassigned"
                        Button("Move to \(destName)") {
                            requestMove(source, to: destID, field: field)
                        }
                    }
                }
                cardPositions(group, rows: rows, index: rowIndex)
                Button("Duplicate Item") { onDuplicateRecord(record.id) }
                Button("Delete Item") { onDeleteRecord(record.id) }
            }
        }
    }

    @ViewBuilder
    private func cardPositions(_ group: CollectionViewResult.Group, rows: [CollectionViewResult.Row],
                               index: Int) -> some View {
        let lockReason = DocsGalleryReorder.lockReason(view: projection.view, connectedViews: projection.item.views)
        if lockReason == nil {
            if index > 0 {
                Button("Move Card Up", systemImage: "arrow.up") {
                    rowOrder.move(rows[index].id, onto: rows[index - 1].id, in: group, projection: projection, query: searchQuery, save: saveLayout)
                }
            }
            if index + 1 < rows.count {
                Button("Move Card Down", systemImage: "arrow.down") {
                    rowOrder.move(rows[index].id, onto: rows[index + 1].id, in: group, projection: projection, query: searchQuery, save: saveLayout)
                }
            }
            Button("Reset Group Order", systemImage: "arrow.counterclockwise") {
                rowOrder.reset(projection, group: group.id, save: saveLayout)
            }
        } else {
            Text(projection.view.configuration.sorts.isEmpty ? (lockReason ?? "Remove sorting to position cards") : "Remove sorting to position cards")
        }
    }

    @ViewBuilder
    private func compactPropertyBadge(field: CollectionField, value: CollectionValue) -> some View {
        switch value {
        case .singleChoice(let choiceID):
            if let idx = field.choices.firstIndex(where: { $0.id == choiceID }) {
                DocsChip.label(field.choices[idx], fallback: idx)
            }
        case .multipleChoice(let ids):
            let choices = field.choices.enumerated().filter { ids.contains($0.element.id) }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                ForEach(Array(choices.prefix(2)), id: \.element.id) { idx, choice in
                    DocsChip.label(choice, fallback: idx)
                }
                if choices.count > 2 {
                    Text("+\(choices.count - 2)").font(.caption2).fixedSize()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(field.name)
            .accessibilityValue(choices.map { $0.element.name }.joined(separator: ", "))
        case .checkbox(let checked):
            Label(field.name, systemImage: checked ? "checkmark.square.fill" : "square")
                .font(.caption)
                .foregroundStyle(checked ? palette.accentBlue : palette.secondaryText)
        default:
            if let text = field.display(value), !text.isEmpty {
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func requestMove(_ source: CollectionCardSource, to destination: UUID?, field: CollectionField) {
        if destination == nil, field.kind == .multipleChoice,
           let record = projection.item.records.first(where: { $0.id == source.recordID }),
           case .multipleChoice(let choices) = record.values[field.id], choices.count > 1 {
            clearingSource = source
        } else {
            onMoveCard(source, destination, false)
        }
    }
}

private struct DocsBoardLift<Preview: View>: ViewModifier {
    let enabled: Bool
    let payload: DocsBoardDrag
    @ViewBuilder let preview: () -> Preview

    func body(content: Content) -> some View {
        if enabled {
            content.draggable(payload, preview: preview)
        } else {
            content.disabled(true)
        }
    }
}

enum DocsCardDrop: Equatable {
    case reject, lane, position

    static func resolve(_ source: CollectionCardSource, target: CollectionCardSource,
                        local: Bool, sorted: Bool) -> Self {
        guard source.collectionID == target.collectionID, source.revision == target.revision,
              source.viewID == target.viewID else { return .reject }
        if source.column != target.column { return .lane }
        return local && !sorted && source.recordID != target.recordID ? .position : .reject
    }
}

private struct DocsCardLanding: ViewModifier {
    let enabled: Bool
    let session: UUID
    let target: CollectionCardSource
    let sorted: Bool
    let rows: [CollectionViewResult.Row]
    let lifted: CollectionCardSource?
    @Binding var targeted: CollectionCardSource?
    let perform: (CollectionCardSource, DocsCardDrop) -> Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .overlay {
                    if targeted == target, let source = lifted,
                       DocsCardDrop.resolve(source, target: target, local: true, sorted: sorted) == .position,
                       let from = rows.firstIndex(where: { $0.id == source.recordID }),
                       let to = rows.firstIndex(where: { $0.id == target.recordID }) {
                        Capsule().fill(Color.cyan).frame(height: 2.5)
                            .offset(y: from < to ? 3 : -3)
                            .frame(maxHeight: .infinity, alignment: from < to ? .bottom : .top)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for: DocsBoardDrag.self) { items, _ in
                    targeted = nil
                    guard items.count == 1, let payload = items.first else { return false }
                    let action = DocsCardDrop.resolve(payload.source, target: target,
                                                      local: payload.session == session, sorted: sorted)
                    return perform(payload.source, action)
                } isTargeted: { active in
                    if active { targeted = target }
                    else if targeted == target { targeted = nil }
                }
                .onDisappear { if targeted == target { targeted = nil } }
        } else { content }
    }
}
