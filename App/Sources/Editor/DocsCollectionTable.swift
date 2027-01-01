import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import DocumentModel

private struct DocsTableHScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Real browsable inline Table for modern Docs Collections (8L.3b, V21 & V27).
/// Header, rows and summary footer share one horizontal ScrollView so columns and
/// summaries stay aligned while scrolling, with the `#` / row-number / `+` gutter
/// counter-offset pinned horizontally (DS-16) and zero vertical drift.
struct DocsCollectionTable: View {
    let context: DocsRecordContext
    @Binding var tableWidths: DocsTableWidths
    @Binding var rowOrder: DocsRowOrder
    let commitEdit: @MainActor (CollectionEdit, UUID) async throws -> Void
    let projection: DocsCollectionInlineProjection
    let palette: VeritasThemePalette
    let searchQuery: String
    @Binding var collapsedGroups: Set<CollectionValue?>
    let selectedRecord: UUID?
    let readOnly: Bool
    let isExpanded: Bool
    var showFooter: Bool = true
    var onClearSearch: (() -> Void)? = nil
    var onHorizontalOffsetChange: ((CGFloat) -> Void)? = nil
    var recordReturn: DocsRecordReturn? = nil
    var onSelectRecord: ((UUID) -> Void)? = nil
    var onOpenRecordWithOrigin: ((UUID, String?, Int?) -> Void)? = nil
    let onOpenRecord: (UUID) -> Void
    let onDuplicateRecord: (UUID) -> Void
    let onDeleteRecord: (UUID) -> Void
    let onAddRecord: (UUID?) -> Void
    let onEditField: (CollectionField?) -> Void
    let onSetSummary: (UUID, CollectionSummary.Operation?, CollectionSummary.Scope) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var baseColumnWidth: CGFloat = 152
    @State private var pinnedGutterOffset: CGFloat = 0
    @State private var filter: DocsTableFilter?
    @State private var savingView = false
    @State private var tableSession = UUID()
    @State private var lifted: DocsRowLift?
    @GestureState private var resizing: DocsTableWidths.Preview?
    @Environment(\.layoutDirection) private var direction
    @State private var failure: String?

    private var reorderGuidance: String {
        let views = projection.item.views
        let sorted = views.contains { !$0.configuration.sorts.isEmpty }
        let filtered = views.contains { !$0.configuration.filters.isEmpty }
        if sorted && filtered {
            return "Remove sorting and filters from every view in this Collection to move rows."
        }
        if sorted { return "Remove sorting to move rows in this Collection." }
        if filtered { return "Remove filters from every view in this Collection to move rows." }
        return "Remove sorting to move rows"
    }

    private var rowHint: String {
        let tap = onSelectRecord == nil ? "Open record page" : "Toggle selection"
        return tap + (projection.view.configuration.sorts.isEmpty && !projection.item.manualRowOrderLocked
            ? ". Move rows in this shared Collection using actions." : ". " + reorderGuidance)
    }

    // A scrolled column must not show through the pinned numbers.
    @ViewBuilder private var pinnedBacking: some View {
        if pinnedGutterOffset > 0 { palette.cardBackground }
    }

    private var gutterWidth: CGFloat { 52 }
    private var trailingPlusWidth: CGFloat { 34 }
    private var rowHeight: CGFloat {
        typeSize.isAccessibilitySize ? DocsCollectionSizing.accessibleTableRowHeight : DocsCollectionSizing.tableRowHeight
    }
    private var headerHeight: CGFloat { DocsCollectionSizing.tableHeaderHeight }
    private var footerHeight: CGFloat { DocsCollectionSizing.tableFooterHeight }

    private var visibleFields: [CollectionField] { projection.result.fields }
    private var groupedField: CollectionField? { projection.groupedField }
    private var isGrouped: Bool { projection.view.configuration.grouping != nil && groupedField != nil }

    private func columnWidth(for field: CollectionField, index: Int) -> CGFloat {
        if index == 0 && field.kind == .text {
            return max(baseColumnWidth + 38, isExpanded ? 240 : 196)
        }
        switch field.kind {
        case .checkbox: return max(88, baseColumnWidth * 0.62)
        case .number: return max(112, baseColumnWidth * 0.78)
        default: return max(128, baseColumnWidth)
        }
    }

    private func preferredWidth(_ field: CollectionField, _ index: Int, _ extra: CGFloat) -> CGFloat {
        if let saved = projection.view.configuration.docsFieldWidths?[field.id] { return CGFloat(saved) }
        return columnWidth(for: field, index: index) + extra
    }

    private func saveWidth(_ width: CGFloat?, for field: UUID) {
        guard !readOnly, !savingView, width?.isFinite != false else { return }
        var next = projection.view
        do {
            try next.configuration.setDocsWidth(width.map { Double(max(80, min(720, $0))) }, field: field)
        } catch { failure = collectionErrorMessage(error); return }
        saveLayout(next)
    }

    private func saveLayout(_ next: CollectionSavedView) {
        guard !readOnly, !savingView, next.id == projection.view.id, next != projection.view else { return }
        let revision = projection.item.revision
        savingView = true
        Task { @MainActor in
            defer { savingView = false }
            do { try await commitEdit(.changeView(next), revision) }
            catch { failure = collectionErrorMessage(error) }
        }
    }

    private func displayWidth(_ field: CollectionField, _ index: Int, _ extra: CGFloat) -> CGFloat {
        tableWidths.width(view: projection.view.id, field: field.id,
                          automatic: preferredWidth(field, index, extra), preview: resizing)
    }

    private func resizeHandle(_ field: CollectionField, _ index: Int, _ extra: CGFloat) -> some View {
        let view = projection.view.id
        let automatic = preferredWidth(field, index, extra)
        let base = tableWidths.width(view: view, field: field.id, automatic: automatic)
        let sign: CGFloat = direction == .rightToLeft ? -1 : 1
        return Rectangle()
            .fill(resizing?.field == field.id ? palette.accentBlue : palette.cardBorder)
            .frame(width: resizing?.field == field.id ? 2 : 1, height: headerHeight)
            .frame(width: 22, alignment: .trailing)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($resizing) { input, state, _ in
                    state = .init(view: view, field: field.id, width: base + sign * input.translation.width)
                }
                .onEnded { input in
                    guard !readOnly, input.translation.width != 0 else { return }
                    saveWidth(base + sign * input.translation.width, for: field.id)
                })
            .accessibilityElement()
            .accessibilityLabel("Resize \(field.name)")
            .accessibilityValue("\(Int(base.rounded())) points")
            .accessibilityAdjustableAction { action in
                saveWidth(base + (action == .increment ? 16 : -16), for: field.id)
            }
            .accessibilityAction(named: "Automatic Width") { saveWidth(nil, for: field.id) }
    }

    private func summaryRule(for fieldID: UUID) -> CollectionSummary? {
        projection.view.configuration.summaries.first { $0.fieldID == fieldID }
    }

    var body: some View {
        let fields = visibleFields
        if fields.isEmpty {
            VStack(spacing: 8) {
                Text("No visible fields").font(.subheadline).foregroundStyle(palette.secondaryText)
                if !readOnly {
                    Button("Add Field", systemImage: "plus") { onEditField(nil) }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 100)
        } else {
            GeometryReader { proxy in
                let dataWidth = fields.enumerated().reduce(CGFloat.zero) { $0 + columnWidth(for: $1.element, index: $1.offset) }
                let minFill = max(0, proxy.size.width - gutterWidth - trailingPlusWidth)
                let extraPerCol = dataWidth < minFill && !fields.isEmpty ? (minFill - dataWidth) / CGFloat(fields.count) : 0
                let totalDataWidth = fields.enumerated().reduce(CGFloat.zero) {
                    $0 + displayWidth($1.element, $1.offset, extraPerCol)
                }
                let groupsWithRows = projection.result.groups.enumerated().map { offset, group in
                    (group: group, rows: rowOrder.rows(in: group, projection: projection, query: searchQuery), ordinal: offset)
                }
                let totalMatched = groupsWithRows.reduce(0) { $0 + $1.rows.count }

                // Outer horizontal ScrollView keeps header, rows and footer at 0.0 pt horizontal drift;
                // inner vertical ScrollView pins header & summary footer to the viewport (8P.6 / P12 / R10).
                // One outer preference read pins the `#`/`1..N`/`+` gutter horizontally (DS-16).
                ScrollView(.horizontal, showsIndicators: isExpanded) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            HStack(spacing: 0) {
                                Text("#")
                                    .font(.caption.weight(.medium)).monospacedDigit()
                                    .foregroundStyle(palette.secondaryText)
                                    .frame(width: gutterWidth, height: headerHeight)
                                Divider().frame(height: headerHeight)
                            }
                            .background { pinnedBacking }
                            .offset(x: pinnedGutterOffset)
                            .zIndex(2)
                            headerRow(fields, extra: extraPerCol)
                        }
                        .background(Color.secondary.opacity(0.06))
                        Divider()
                        ScrollView(.vertical, showsIndicators: isExpanded || totalMatched > 6) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if totalMatched == 0 {
                                    HStack(spacing: 0) {
                                        HStack(spacing: 0) {
                                            Color.clear.frame(width: gutterWidth, height: 56)
                                            Divider().frame(height: 56)
                                        }
                                        .background { pinnedBacking }
                                        .offset(x: pinnedGutterOffset)
                                        .zIndex(2)
                                        emptyState(extra: extraPerCol, fields: fields)
                                    }
                                } else {
                                    ForEach(groupsWithRows, id: \.group.id) { entry in
                                        if isGrouped, let gf = groupedField {
                                            HStack(spacing: 0) {
                                                HStack(spacing: 0) {
                                                    Color.clear.frame(width: gutterWidth, height: DocsCollectionSizing.tableGroupHeaderHeight)
                                                    Divider().frame(height: DocsCollectionSizing.tableGroupHeaderHeight)
                                                }
                                                .background { pinnedBacking }
                                                .offset(x: pinnedGutterOffset)
                                                .zIndex(2)
                                                groupHeader(entry.group, field: gf, visibleCount: entry.rows.count)
                                            }
                                            .background(Color.secondary.opacity(0.10))
                                        }
                                        if !isGrouped || !collapsedGroups.contains(entry.group.id) {
                                            ForEach(Array(entry.rows.enumerated()), id: \.element.id) { localIndex, row in
                                                positionedRow(row, group: entry.group, ordinal: entry.ordinal,
                                                              rows: entry.rows, localIndex: localIndex, extra: extraPerCol)
                                                Divider().opacity(0.55)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .returningRecord(recordReturn, key: recordReturn?.origin.rowKey)
                        if showFooter {
                            Divider()
                            HStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    Button {
                                        if !readOnly { onAddRecord(nil) }
                                    } label: {
                                        Image(systemName: "plus").font(.caption.weight(.medium))
                                            .frame(width: gutterWidth, height: footerHeight)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(palette.secondaryText)
                                    .disabled(readOnly)
                                    .accessibilityLabel("Add row")
                                    Divider().frame(height: footerHeight)
                                }
                                .background { pinnedBacking }
                                .offset(x: pinnedGutterOffset)
                                .zIndex(2)
                                footerRow(fields, extra: extraPerCol)
                            }
                            .background(Color.secondary.opacity(0.04))
                        }
                    }
                    .frame(minWidth: gutterWidth + 1 + totalDataWidth + trailingPlusWidth, alignment: .leading)
                    .background(palette.cardBackground)
                    .background(DocsCollectionOffsetRestore(request: recordReturn).allowsHitTesting(false))
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: DocsTableHScrollOffsetKey.self,
                                value: max(0, -geo.frame(in: .named("docsCollectionTableHScroll")).minX)
                            )
                        }
                    )
                }
                .coordinateSpace(name: "docsCollectionTableHScroll")
                .onPreferenceChange(DocsTableHScrollOffsetKey.self) { next in
                    if abs(pinnedGutterOffset - next) > 0.5 {
                        pinnedGutterOffset = next
                        onHorizontalOffsetChange?(next)
                    }
                }
            }
            .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .popover(item: $filter) { source in
                DocsFilterPopover(item: source.item, view: source.view, palette: palette,
                                  initialField: source.field) { edit in
                    try await commitEdit(edit, source.item.revision)
                }
                .presentationCompactAdaptation(.popover)
            }
            .collectionError($failure)
        }
    }

    private func apply(_ action: DocsTableHeaderAction, _ field: CollectionField) {
        guard !readOnly, !savingView else { return }
        let source = projection
        savingView = true
        Task { @MainActor in
            defer { savingView = false }
            do {
                let next = try action.updated(source.view, item: source.item, fieldID: field.id)
                guard next != source.view else { return }
                try await commitEdit(.changeView(next), source.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func headerRow(_ fields: [CollectionField], extra: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                Menu {
                    Button("Edit Field", systemImage: "slider.horizontal.3") { onEditField(field) }
                    Button("Automatic Width", systemImage: "arrow.left.and.right") {
                        saveWidth(nil, for: field.id)
                    }
                    Divider()
                    if field.kind != .relation {
                        Button("Sort Ascending", systemImage: "arrow.up") { apply(.sort(true), field) }
                        Button("Sort Descending", systemImage: "arrow.down") { apply(.sort(false), field) }
                        if projection.view.configuration.sorts.contains(where: { $0.fieldID == field.id }) {
                            Button("Remove Sort", systemImage: "xmark") { apply(.sort(nil), field) }
                        }
                        let grouped = projection.view.configuration.grouping?.fieldID == field.id
                        Button(grouped ? "Remove Grouping" : "Group by This Field", systemImage: "rectangle.3.group") {
                            apply(.group, field)
                        }
                    }
                    Button("Filter", systemImage: "line.3.horizontal.decrease.circle") {
                        filter = DocsTableFilter(item: projection.item, view: projection.view, field: field)
                    }
                    Divider()
                    Button("Move Left", systemImage: "arrow.left") { apply(.move(-1), field) }.disabled(index == 0)
                    Button("Move Right", systemImage: "arrow.right") { apply(.move(1), field) }.disabled(index + 1 == fields.count)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: field.docsSymbol).font(.caption2)
                        Text(field.name).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 2)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: displayWidth(field, index, extra), height: headerHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryText)
                .disabled(readOnly || savingView)
                .accessibilityLabel("Field options for \(field.name), \(field.docsLabel)")
                .overlay(alignment: .trailing) {
                    if !readOnly { resizeHandle(field, index, extra) }
                }
                Divider().frame(height: headerHeight).allowsHitTesting(false)
            }
            Button {
                if !readOnly { onEditField(nil) }
            } label: {
                Image(systemName: "plus").font(.caption.weight(.medium))
                    .frame(width: trailingPlusWidth, height: headerHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.secondaryText)
            .disabled(readOnly)
            .accessibilityLabel("Add field")
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func rowsArea(_ fields: [CollectionField],
                          groupsWithRows: [(group: CollectionViewResult.Group, rows: [CollectionViewResult.Row])],
                          totalMatched: Int,
                          extra: CGFloat,
                          availableHeight: CGFloat) -> some View {
        return LazyVStack(alignment: .leading, spacing: 0) {
            if totalMatched == 0 {
                emptyState(extra: extra, fields: fields)
            } else {
                ForEach(groupsWithRows, id: \.group.id) { entry in
                    if isGrouped, let gf = groupedField {
                        groupHeader(entry.group, field: gf, visibleCount: entry.rows.count)
                    }
                    if !isGrouped || !collapsedGroups.contains(entry.group.id) {
                        ForEach(Array(entry.rows.enumerated()), id: \.element.id) { localIndex, row in
                            dataRow(row, displayNumber: localIndex + 1, fields: fields, extra: extra, groupID: entry.group.id)
                            Divider().opacity(0.55)
                        }
                    }
                }
            }
        }
    }

    private func emptyState(extra: CGFloat, fields: [CollectionField]) -> some View {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let message: String
        if !trimmed.isEmpty {
            message = "No matching records for “\(trimmed)”."
        } else if !projection.view.configuration.filters.isEmpty {
            message = "No records match the current filters."
        } else {
            message = "No records yet. Tap + to add one."
        }
        return HStack(spacing: 10) {
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
            if !trimmed.isEmpty, let onClearSearch {
                Button("Clear Search", action: onClearSearch)
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
    }

    private func groupHeader(_ group: CollectionViewResult.Group, field: CollectionField, visibleCount: Int) -> some View {
        let closed = collapsedGroups.contains(group.id)
        let title = field.display(group.id) ?? "Unassigned"
        return Button {
            if closed { collapsedGroups.remove(group.id) } else { collapsedGroups.insert(group.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: closed ? "chevron.right" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 20)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                Text("\(visibleCount)").font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.secondaryText)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: DocsCollectionSizing.tableGroupHeaderHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(field.name), \(title), \(visibleCount) records")
        .accessibilityValue(closed ? "Collapsed" : "Expanded")
    }

    private func positionedRow(_ row: CollectionViewResult.Row, group: CollectionViewResult.Group,
                               ordinal: Int, rows: [CollectionViewResult.Row], localIndex: Int,
                               extra: CGFloat) -> some View {
        let record = projection.item.records[row.index]
        let isSelected = selectedRecord == record.id
        let groupKey = String(describing: group.id)
        let identity = DocsRowLift(session: tableSession, revision: projection.item.revision,
                                       view: projection.view.id, group: ordinal, record: record.id)
        let enabled = !readOnly && projection.view.configuration.sorts.isEmpty && rows.count > 1 && !projection.item.manualRowOrderLocked
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    if !readOnly {
                        if let onSelectRecord { onSelectRecord(record.id) }
                        else if let onOpenRecordWithOrigin { onOpenRecordWithOrigin(record.id, groupKey, localIndex) }
                        else { onOpenRecord(record.id) }
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accentBlue)
                        } else {
                            Text("\(localIndex + 1)").font(.caption.monospacedDigit())
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 24, height: 24)
                        }
                    }
                    .frame(width: gutterWidth, height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(readOnly)
                .accessibilityLabel("Row \(localIndex + 1)")
                .accessibilityHint(rowHint)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .modifier(DocsNumberLift(enabled: enabled, identity: identity, number: localIndex + 1, lifted: $lifted))
                .contextMenu {
                    positionActions(row, group: group, rows: rows, index: localIndex)
                }
                .accessibilityActions {
                    positionActions(row, group: group, rows: rows, index: localIndex)
                }
                Divider().frame(height: rowHeight).opacity(0.55)
            }
            .background { pinnedBacking }
            .offset(x: pinnedGutterOffset)
            .zIndex(2)
            dataRow(row, displayNumber: localIndex + 1, fields: visibleFields, extra: extra, groupID: group.id)
        }
        .modifier(DocsRowLanding(enabled: enabled, identity: identity, rows: rows,
                                 indicatorColor: palette.accentBlue, lifted: $lifted) { source in
            rowOrder.move(source, onto: row.id, in: group, projection: projection, query: searchQuery, save: saveLayout)
        })
    }

    @ViewBuilder
    private func positionActions(_ row: CollectionViewResult.Row, group: CollectionViewResult.Group,
                                 rows: [CollectionViewResult.Row], index: Int) -> some View {
        if !readOnly {
            Button("Open Record", systemImage: "doc.text") {
                if let onOpenRecordWithOrigin {
                    onOpenRecordWithOrigin(row.id, String(describing: group.id), index)
                } else {
                    onOpenRecord(row.id)
                }
            }
            if projection.view.configuration.sorts.isEmpty && !projection.item.manualRowOrderLocked {
                if index > 0 {
                    Button("Move Row Up", systemImage: "arrow.up") {
                        rowOrder.move(row.id, onto: rows[index - 1].id, in: group, projection: projection, query: searchQuery, save: saveLayout)
                    }
                }
                if index + 1 < rows.count {
                    Button("Move Row Down", systemImage: "arrow.down") {
                        rowOrder.move(row.id, onto: rows[index + 1].id, in: group, projection: projection, query: searchQuery, save: saveLayout)
                    }
                }
                Button(projection.view.configuration.grouping == nil ? "Reset Row Order" : "Reset Group Order", systemImage: "arrow.counterclockwise") {
                    rowOrder.reset(projection, group: group.id, save: saveLayout)
                }
            } else {
                Text(reorderGuidance)
            }
        }
    }

    private func dataRow(_ row: CollectionViewResult.Row, displayNumber: Int,
                         fields: [CollectionField], extra: CGFloat, groupID: CollectionValue?) -> some View {
        let record = projection.item.records[row.index]
        let isSelected = selectedRecord == record.id
        let titleID = DocsRecordDraft.titleField(in: projection.item.fields)?.id
        func openPage() {
            if let onOpenRecordWithOrigin {
                onOpenRecordWithOrigin(record.id, String(describing: groupID), displayNumber - 1)
            } else { onOpenRecord(record.id) }
        }
        return HStack(spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                let title = field.id == titleID
                let width = displayWidth(field, index, extra)
                DocsTableCell(item: projection.item, recordID: record.id, field: field, context: context,
                              opensPage: title, open: openPage, commit: commitEdit,
                              readOnly: readOnly, failure: $failure) {
                    cellContent(record, field: field, index: index, width: width)
                }
                .disabled(readOnly)
                .accessibilityLabel("Row \(displayNumber), \(field.name), \(DocsCollectionCheckboxActions.accessibilityText(field, record.values[field.id]))")
                .accessibilityHint(title ? "Open record page" : (field.kind == .checkbox ? "Toggle checkbox" : "Edit value"))
                .overlay {
                    if isSelected && index == 0 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(palette.accentBlue, lineWidth: 1.5).allowsHitTesting(false)
                    }
                }
                Divider().frame(height: rowHeight).opacity(0.45)
            }
            Color.clear.frame(width: trailingPlusWidth, height: rowHeight)
        }
        .background(isSelected ? palette.accentBlue.opacity(palette.isDark ? 0.16 : 0.12) : Color.clear)
        .contentShape(Rectangle())
        .contextMenu {
            if !readOnly {
                Button("Edit Properties", systemImage: "slider.horizontal.3", action: openPage)
                Button("Duplicate Item", systemImage: "doc.on.doc") { onDuplicateRecord(record.id) }
                Button(role: .destructive) { onDeleteRecord(record.id) } label: {
                    Label("Delete Item", systemImage: "trash")
                }
            }
        }
        .id("\(String(describing: groupID))-\(record.id.uuidString)")
    }

    static func hasPageContent(_ record: CollectionRecord) -> Bool {
        if record.pageText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { return true }
        guard let body = record.docsBody else { return false }
        let note = body.document
        return !note.images.isEmpty || !note.tables.isEmpty || !note.collectionReferences.isEmpty ||
            note.docsSketches?.isEmpty == false || note.docsLinkCards?.isEmpty == false ||
            note.docsFiles?.isEmpty == false || !note.audioTracks.isEmpty ||
            note.textBlocks?.contains { $0.content != nil || $0.task != nil || $0.kind != .paragraph } == true
    }

    @ViewBuilder
    private func cellContent(_ record: CollectionRecord, field: CollectionField, index: Int, width: CGFloat) -> some View {
        let value = record.values[field.id]
        let checkboxChecked = DocsCollectionCheckboxActions.isChecked(value)
        HStack(spacing: 6) {
            if field.id == DocsRecordDraft.titleField(in: projection.item.fields)?.id && Self.hasPageContent(record) {
                Image(systemName: "text.alignleft")
                    .font(.caption2).foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
            }
            if field.kind == .checkbox {
                Image(systemName: checkboxChecked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(checkboxChecked ? palette.accentBlue : palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                switch value {
                case .singleChoice(let choiceID):
                    if let choice = field.choices.first(where: { $0.id == choiceID }),
                       let choiceIdx = field.choices.firstIndex(where: { $0.id == choiceID }) {
                        DocsChip.label(choice, fallback: choiceIdx).lineLimit(1)
                    } else {
                        Text("—").foregroundStyle(palette.secondaryText)
                    }
                case .multipleChoice(let ids):
                    let chosen = field.choices.enumerated().filter { ids.contains($0.element.id) }
                    if chosen.isEmpty {
                        Text("—").foregroundStyle(palette.secondaryText)
                    } else {
                        HStack(spacing: 4) {
                            ForEach(chosen.prefix(3), id: \.element.id) { idx, choice in
                                DocsChip.label(choice, fallback: idx).lineLimit(1)
                            }
                            if chosen.count > 3 {
                                Text("+\(chosen.count - 3)").font(.caption2).foregroundStyle(palette.secondaryText)
                            }
                        }
                    }
                case .checkbox(let checked):
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .foregroundStyle(checked ? palette.accentBlue : palette.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .center)
                case .number:
                    Text(field.display(value) ?? "")
                        .font(.subheadline.monospacedDigit())
                        .frame(maxWidth: .infinity, alignment: .trailing)
                case .relation(let links):
                    Label("\(links.count)", systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                case .none:
                    Text(index == 0 ? "" : " ")
                default:
                    Text(field.display(value) ?? "")
                        .font(.subheadline)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: rowHeight, alignment: .leading)
    }

    private func footerRow(_ fields: [CollectionField], extra: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                DocsSummaryFooterCell(
                    field: field,
                    rule: summaryRule(for: field.id),
                    result: projection.result.summaries[field.id],
                    palette: palette,
                    readOnly: readOnly,
                    isSearchActive: !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    width: displayWidth(field, index, extra),
                    height: footerHeight,
                    onSelect: { op, scope in onSetSummary(field.id, op, scope) }
                )
                Divider().frame(height: footerHeight).opacity(0.4)
            }
            Color.clear.frame(width: trailingPlusWidth, height: footerHeight)
        }
    }
}

/// Craft V27 74s / 108s / 142s nested column calculation menu (`None`, `Count >`, `Percent >`, `More >` + `Scope`).
struct DocsSummaryFooterCell: View {
    let field: CollectionField
    let rule: CollectionSummary?
    let result: CollectionSummary.Result?
    let palette: VeritasThemePalette
    let readOnly: Bool
    var isSearchActive: Bool = false
    let width: CGFloat
    let height: CGFloat
    let onSelect: (CollectionSummary.Operation?, CollectionSummary.Scope) -> Void

    private var currentScope: CollectionSummary.Scope { rule?.scope ?? .visible }

    var body: some View {
        Menu {
            Button {
                onSelect(nil, currentScope)
            } label: {
                Label("None", systemImage: rule == nil ? "checkmark" : "")
            }

            let counts = CollectionSummary.Operation.docsCountOperations(for: field.kind)
            if !counts.isEmpty {
                Menu("Count") {
                    ForEach(counts, id: \.self) { op in
                        Button {
                            onSelect(op, currentScope)
                        } label: {
                            Label(op.docsLabel, systemImage: rule?.operation == op ? "checkmark" : "")
                        }
                    }
                }
            }

            let percents = CollectionSummary.Operation.docsPercentOperations(for: field.kind)
            if !percents.isEmpty {
                Menu("Percent") {
                    ForEach(percents, id: \.self) { op in
                        Button {
                            onSelect(op, currentScope)
                        } label: {
                            Label(op.docsLabel, systemImage: rule?.operation == op ? "checkmark" : "")
                        }
                    }
                }
            }

            let more = CollectionSummary.Operation.docsMoreOperations(for: field.kind)
            if !more.isEmpty {
                Menu("More") {
                    ForEach(more, id: \.self) { op in
                        Button {
                            onSelect(op, currentScope)
                        } label: {
                            Label(op.docsLabel, systemImage: rule?.operation == op ? "checkmark" : "")
                        }
                    }
                }
            }

            if let rule {
                Divider()
                Menu("Scope: \(rule.scope == .visible ? "Matching (saved filters)" : "All records")") {
                    Button {
                        onSelect(rule.operation, .visible)
                    } label: {
                        Label("Matching (saved filters)", systemImage: rule.scope == .visible ? "checkmark" : "")
                    }
                    Button {
                        onSelect(rule.operation, .all)
                    } label: {
                        Label("All records", systemImage: rule.scope == .all ? "checkmark" : "")
                    }
                }
                if isSearchActive {
                    Text(rule.scope == .visible
                            ? "This calculation uses the saved filters. Search only narrows the list."
                            : "This calculation includes all records, even those hidden by filters or search.")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Spacer(minLength: 2)
                if let rule, let result {
                    Text(rule.scope == .visible ? "MATCH" : "ALL")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(palette.secondaryText.opacity(isSearchActive ? 0.95 : 0.72))
                    Text(rule.operation.docsShortCode)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.secondaryText.opacity(0.85))
                    Text(result.docsDisplay(field: field))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                } else {
                    Text("#")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryText.opacity(0.6))
                }
            }
            .padding(.horizontal, 8)
            .frame(width: width, height: height, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(readOnly)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        guard let rule, let result else { return "Calculate \(field.name)" }
        let scope = rule.scope == .visible ? "Matching" : "All"
        return "\(field.name) \(rule.operation.docsLabel) (\(scope)): \(result.docsDisplay(field: field))"
    }
}

/// Single checked checkbox write path shared by the inline table cell and deterministic tests.
/// Every action is resolved against the captured row/field and committed with the caller's revision.
/// One in-flight checkbox write per row revision. While a write for the shown revision
/// is pending, further taps and Clear are ignored until the commit settles or the
/// caller publishes the new revision. A cancellation or error releases the gate.
struct DocsCollectionCheckboxGate: Equatable {
    private(set) var pendingRevision: UUID?

    func isBusy(revision: UUID) -> Bool {
        pendingRevision == revision
    }

    @discardableResult
    mutating func begin(revision: UUID) -> Bool {
        guard pendingRevision != revision else { return false }
        pendingRevision = revision
        return true
    }

    mutating func finish(revision: UUID) {
        if pendingRevision == revision { pendingRevision = nil }
    }

    mutating func reconcile(revision: UUID) {
        if let pending = pendingRevision, pending != revision { pendingRevision = nil }
    }
}

enum DocsCollectionCheckboxActions {
    static func isChecked(_ value: CollectionValue?) -> Bool {
        if case .checkbox(let checked) = value { return checked }
        return false
    }

    static func accessibilityText(_ field: CollectionField, _ value: CollectionValue?) -> String {
        if field.kind == .checkbox { return isChecked(value) ? "Checked" : "Unchecked" }
        return field.display(value) ?? "Empty"
    }

    static func edit(item: VeritasCollection, recordID: UUID, fieldID: UUID,
                     value: CollectionValue?) throws -> CollectionEdit {
        guard let field = item.fields.first(where: { $0.id == fieldID }), field.kind == .checkbox,
              let row = item.records.first(where: { $0.id == recordID }) else {
            throw CollectionEditError.missing
        }
        var next = row
        if let value = value { next.values[fieldID] = value }
        else { next.values.removeValue(forKey: fieldID) }
        return .changeRecord(next)
    }

    static func toggleEdit(item: VeritasCollection, recordID: UUID, fieldID: UUID) throws -> CollectionEdit {
        guard let row = item.records.first(where: { $0.id == recordID }),
              let field = item.fields.first(where: { $0.id == fieldID }), field.kind == .checkbox else {
            throw CollectionEditError.missing
        }
        return try edit(item: item, recordID: recordID, fieldID: fieldID,
                        value: .checkbox(!isChecked(row.values[fieldID])))
    }

    static func clearEdit(item: VeritasCollection, recordID: UUID, fieldID: UUID) throws -> CollectionEdit {
        try edit(item: item, recordID: recordID, fieldID: fieldID, value: nil)
    }

    @MainActor
    static func perform(_ edit: CollectionEdit, revision: UUID,
                        commit: @MainActor (CollectionEdit, UUID) async throws -> Void) async throws {
        try Task.checkCancellation()
        try await commit(edit, revision)
    }

    @MainActor
    static func toggle(item: VeritasCollection, recordID: UUID, fieldID: UUID,
                       commit: @MainActor (CollectionEdit, UUID) async throws -> Void) async throws {
        try Task.checkCancellation()
        let edit = try toggleEdit(item: item, recordID: recordID, fieldID: fieldID)
        try await commit(edit, item.revision)
    }

    @MainActor
    static func clear(item: VeritasCollection, recordID: UUID, fieldID: UUID,
                      commit: @MainActor (CollectionEdit, UUID) async throws -> Void) async throws {
        try Task.checkCancellation()
        let edit = try clearEdit(item: item, recordID: recordID, fieldID: fieldID)
        try await commit(edit, item.revision)
    }
}

private struct DocsTableCell<Label: View>: View {
    let item: VeritasCollection
    let recordID: UUID
    let field: CollectionField
    let context: DocsRecordContext
    let opensPage: Bool
    let open: () -> Void
    let commit: @MainActor (CollectionEdit, UUID) async throws -> Void
    let readOnly: Bool
    @Binding var failure: String?
    @ViewBuilder let label: () -> Label
    @State private var page: CollectionRecordPage?
    @State private var checkboxGate = DocsCollectionCheckboxGate()
    @State private var toggleTask: Task<Void, Never>?

    private var currentValue: CollectionValue? {
        item.records.first(where: { $0.id == recordID })?.values[field.id]
    }

    private var checkboxBusy: Bool {
        checkboxGate.isBusy(revision: item.revision)
    }

    @ViewBuilder
    var body: some View {
        if field.kind == .checkbox {
            checkboxCell
                .onChange(of: item.revision) { _, _ in clearStaleToggle() }
                .onDisappear { toggleTask?.cancel() }
        } else {
            Button {
                if opensPage { open() }
                else { page = CollectionRecordPage(item: item, searchID: recordID) }
            } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .popover(item: $page) { source in
                DocsCellEditor(draft: DocsRecordDraft(source), fieldID: field.id, context: context, commit: commit)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var checkboxButton: some View {
        Button { toggleCheckbox() } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .disabled(readOnly || checkboxBusy)
    }

    @ViewBuilder
    private var checkboxCell: some View {
        if !readOnly, !checkboxBusy, currentValue != nil {
            checkboxButton
                .contextMenu {
                    Button("Clear Value", systemImage: "xmark") { clearCheckbox() }
                }
                .accessibilityActions {
                    Button("Clear Value") { clearCheckbox() }
                }
        } else {
            checkboxButton
        }
    }

    private func toggleCheckbox() {
        guard !readOnly, !checkboxBusy else { return }
        do {
            let edit = try DocsCollectionCheckboxActions.toggleEdit(item: item, recordID: recordID, fieldID: field.id)
            commitCheckbox(edit)
        } catch { failure = collectionErrorMessage(error) }
    }

    private func clearCheckbox() {
        guard !readOnly, !checkboxBusy, currentValue != nil else { return }
        do {
            let edit = try DocsCollectionCheckboxActions.clearEdit(item: item, recordID: recordID, fieldID: field.id)
            commitCheckbox(edit)
        } catch { failure = collectionErrorMessage(error) }
    }

    private func commitCheckbox(_ edit: CollectionEdit) {
        let revision = item.revision
        guard checkboxGate.begin(revision: revision) else { return }
        toggleTask?.cancel()
        toggleTask = Task { @MainActor in
            do {
                // Success waits for the caller's refreshed revision to reopen the gate;
                // it never clears here, so a stale second tap cannot be sent with the old revision.
                try await DocsCollectionCheckboxActions.perform(edit, revision: revision, commit: commit)
            } catch is CancellationError {
                checkboxGate.finish(revision: revision)
            } catch {
                checkboxGate.finish(revision: revision)
                failure = collectionErrorMessage(error)
            }
        }
    }

    private func clearStaleToggle() {
        checkboxGate.reconcile(revision: item.revision)
    }
}

private struct DocsCellEditor: View {
    @State var draft: DocsRecordDraft
    let fieldID: UUID
    let context: DocsRecordContext
    let commit: @MainActor (CollectionEdit, UUID) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var labels = [CollectionRelation: CollectionLinkLabel]()
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            if let field = draft.fields.first(where: { $0.id == fieldID }) {
                HStack {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Text(field.name).font(.headline).lineLimit(1)
                    Spacer()
                    Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!draft.dirty)
                }.padding()
                Divider()
                DocsRecordProperty(field: field, draft: $draft, context: context, labels: labels,
                                   follow: { _ in }, cellMode: true)
            }
        }
        .frame(width: 345)
        .disabled(saving)
        .interactiveDismissDisabled(draft.dirty || saving)
        .overlay { if saving { ProgressView() } }
        .collectionError($failure)
        .task(id: draft.record.values[fieldID]) {
            guard case .relation(let targets) = draft.record.values[fieldID] else { return }
            if let result = try? await context.store.collections.labels(for: Set(targets)), !Task.isCancelled {
                labels = result
            }
        }
    }

    private func save() {
        guard !saving, draft.dirty else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                let edit = try draft.cellEdit(fieldID: fieldID)
                try await commit(edit, draft.page.item.revision)
                dismiss()
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

private struct DocsTableFilter: Identifiable {
    let item: VeritasCollection
    let view: CollectionSavedView
    let field: CollectionField
    var id: UUID { field.id }
}

enum DocsTableHeaderAction {
    case sort(Bool?), group, move(Int)

    func updated(_ view: CollectionSavedView, item: VeritasCollection, fieldID: UUID) throws -> CollectionSavedView {
        var draft = CollectionViewDraft(.options, current: view, item: item)
        let presentation = view.configuration.presentation
        guard view.layout == .table, item.views.contains(view), item.fields.contains(where: { $0.id == fieldID }),
              !presentation.hidden.contains(fieldID) else { throw CollectionEditError.missing }
        switch self {
        case .sort(let direction):
            draft.view.configuration.sorts.removeAll { $0.fieldID == fieldID }
            if let direction {
                draft.view.configuration.sorts.insert(CollectionSort(fieldID, ascending: direction), at: 0)
            }
        case .group:
            let current = view.configuration.grouping?.fieldID
            draft.setGroupingField(current == fieldID ? nil : fieldID, fields: item.fields)
        case .move(let step):
            var ids = presentation.ordered(item.fields).map(\.id)
            let visible = ids.indices.filter { !presentation.hidden.contains(ids[$0]) }
            guard step == 1 || step == -1, let start = visible.firstIndex(where: { ids[$0] == fieldID }),
                  visible.indices.contains(start + step) else { throw CollectionEditError.missing }
            ids.swapAt(visible[start], visible[start + step])
            draft.view.configuration.presentation.order = ids
        }
        try draft.view.configuration.validate(fields: item.fields)
        return draft.view
    }
}

// Widths belong to this placement and saved view only. Gesture previews never enter history.
struct DocsTableWidths: Equatable {
    struct Preview: Equatable {
        let view: UUID
        let field: UUID
        let width: CGFloat
    }
    private var values: [UUID: [UUID: CGFloat]] = [:]

    private func bounded(_ value: CGFloat) -> CGFloat { max(80, min(720, value)) }

    func width(view: UUID, field: UUID, automatic: CGFloat, preview: Preview? = nil) -> CGFloat {
        if let preview, preview.view == view, preview.field == field, preview.width.isFinite {
            return bounded(preview.width)
        }
        return values[view]?[field] ?? automatic
    }

    mutating func set(_ width: CGFloat, view: UUID, field: UUID) {
        guard width.isFinite else { return }
        values[view, default: [:]][field] = bounded(width)
    }

    mutating func reset(view: UUID, field: UUID) {
        values[view]?[field] = nil
        if values[view]?.isEmpty == true { values[view] = nil }
    }
}

struct DocsRowLift: Codable, Transferable, Equatable {
    let session: UUID
    let revision: UUID
    let view: UUID
    let group: Int
    let record: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.veritas.notes.collection-row", conformingTo: .data))
            .visibility(.ownProcess)
    }

    func accepts(_ source: Self) -> Bool {
        session == source.session && revision == source.revision && view == source.view &&
        group == source.group && record != source.record
    }
}

private struct DocsNumberLift: ViewModifier {
    let enabled: Bool
    let identity: DocsRowLift
    let number: Int
    @Binding var lifted: DocsRowLift?

    func body(content: Content) -> some View {
        if enabled {
            content.draggable(identity) {
                Label("Row \(number)", systemImage: "line.3.horizontal")
                    .font(.callout.weight(.medium)).padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .onAppear { lifted = identity }
            }
        } else { content }
    }
}

private struct DocsRowLanding: ViewModifier {
    let enabled: Bool
    let identity: DocsRowLift
    let rows: [CollectionViewResult.Row]
    let indicatorColor: Color
    @Binding var lifted: DocsRowLift?
    let move: (UUID) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        if enabled {
            content
                .overlay {
                    if targeted, let source = lifted, identity.accepts(source),
                       let from = rows.firstIndex(where: { $0.id == source.record }),
                       let to = rows.firstIndex(where: { $0.id == identity.record }) {
                        Capsule().fill(indicatorColor).frame(height: 2.5)
                            .frame(maxHeight: .infinity, alignment: from < to ? .bottom : .top)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for: DocsRowLift.self) { items, _ in
                    targeted = false
                    lifted = nil
                    guard items.count == 1, let source = items.first, identity.accepts(source) else { return false }
                    return move(source.record)
                } isTargeted: { targeted = $0 }
                .onDisappear { targeted = false }
        } else { content }
    }
}
