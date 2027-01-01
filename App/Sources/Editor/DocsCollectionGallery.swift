import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import DocumentModel

/// Own-process identity-only drag payload for Gallery card reordering.
/// Distinct UTI from Kanban lane drags so a Gallery drag never alters status fields.
private struct DocsGalleryDrag: Codable, Transferable, Equatable {
    let source: CollectionCardSource
    let session: UUID
    let groupIndex: Int

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.veritas.notes.collection-gallery-card", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

/// Deterministic Gallery/connected-view reorder and sort/filter lock rules.
struct DocsGalleryReorder {
    enum DropDecision: Equatable {
        case reject
        case reorder(before: Bool)
    }

    /// Blocks manual reordering whenever any connected saved view has active sorting or filtering.
    static func lockReason(view: CollectionSavedView, connectedViews: [CollectionSavedView]) -> String? {
        let views = connectedViews.isEmpty ? [view] : connectedViews
        let hasSort = views.contains { !$0.configuration.sorts.isEmpty }
        let hasFilter = views.contains { !$0.configuration.filters.isEmpty }
        if hasSort && hasFilter {
            return "Remove sorting and filters in connected views to reorder cards."
        }
        if hasSort {
            return "Remove sorting in connected views to reorder cards."
        }
        if hasFilter {
            return "Clear filters in connected views to reorder cards."
        }
        return nil
    }

    static func resolveDrop(
        source: CollectionCardSource,
        target: CollectionCardSource,
        local: Bool,
        lockReason: String?,
        fromIndex: Int?,
        toIndex: Int?
    ) -> DropDecision {
        guard lockReason == nil,
              local,
              source.collectionID == target.collectionID,
              source.revision == target.revision,
              source.viewID == target.viewID,
              source.recordID != target.recordID,
              let from = fromIndex,
              let to = toIndex,
              from != to else {
            return .reject
        }
        return .reorder(before: to < from)
    }

    static func applyMove(ids: [UUID], moving: UUID, target: UUID) -> [UUID]? {
        guard moving != target,
              Set(ids).count == ids.count,
              let from = ids.firstIndex(of: moving),
              let to = ids.firstIndex(of: target) else { return nil }
        var next = ids
        next.remove(at: from)
        next.insert(moving, at: to)
        return next
    }
}

/// Subtle dotted gradient placeholder cover without a heavy centered icon.
private struct DocsGalleryPlaceholderCover: View {
    let dark: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: dark
                    ? [Color.white.opacity(0.07), Color.white.opacity(0.03)]
                    : [Color.black.opacity(0.045), Color.black.opacity(0.015)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Canvas { context, size in
                let step: CGFloat = 10
                let dotColor = dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
                var y: CGFloat = step * 0.5
                while y < size.height {
                    var x: CGFloat = step * 0.5
                    while x < size.width {
                        let rect = CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)
                        context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                        x += step
                    }
                    y += step
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Consume only fields exposed by the current view. Empty properties must
/// not displace an actual value from a limited card or inflate its overflow.
struct DocsCardFields {
    let title: String
    let shown: [CollectionField]
    let hiddenCount: Int

    init(_ fields: [CollectionField], record: CollectionRecord, limit: Int?) {
        if let field = fields.first, case .text(let value)? = record.values[field.id] {
            title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            title = fields.first.flatMap { $0.display(record.values[$0.id]) } ?? ""
        }
        let populated = fields.dropFirst().filter { field in
            guard let value = record.values[field.id] else { return false }
            switch value {
            case .text(let text), .url(let text):
                return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .relation(let links): return !links.isEmpty
            case .singleChoice(let id): return field.choices.contains { $0.id == id }
            case .multipleChoice(let ids): return field.choices.contains { ids.contains($0.id) }
            case .number, .date, .checkbox: return true
            }
        }
        let count = max(0, limit ?? populated.count)
        shown = Array(populated.prefix(count))
        hiddenCount = max(0, populated.count - count)
    }

    func accessibilitySummary(record: CollectionRecord) -> String {
        var parts = shown.compactMap { field in
            field.display(record.values[field.id]).map { field.name + ", " + $0 }
        }
        if hiddenCount > 0 {
            parts.append(hiddenCount == 1 ? "1 more field" : "\(hiddenCount) more fields")
        }
        return parts.joined(separator: ". ")
    }
}

/// Native button tracking owns cancellation when a scroll or menu takes over.
struct DocsRecordCardStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        return configuration.label
            .overlay {
                if pressed {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: pressed)
    }
}

/// Adaptive lazy Gallery view for modern Docs Collections (8L.3c, V23 149s, V26, V42).
/// Note: `Move Out` remains intentionally gated until property/relation conversion rules are agreed.
struct DocsCollectionGallery: View {
    let projection: DocsCollectionInlineProjection
    let palette: VeritasThemePalette
    let searchQuery: String
    @Binding var collapsedGroups: Set<CollectionValue?>
    let selectedRecord: UUID?
    let readOnly: Bool
    var onClearSearch: (() -> Void)? = nil
    var recordReturn: DocsRecordReturn? = nil
    var onSelectRecord: ((UUID) -> Void)? = nil
    var onOpenRecordWithOrigin: ((UUID, String?, Int?) -> Void)? = nil
    var rowOrder: Binding<DocsRowOrder>? = nil
    var saveLayout: ((CollectionSavedView) -> Void)? = nil
    let onOpenRecord: (UUID) -> Void
    let onDuplicateRecord: (UUID) -> Void
    let onDeleteRecord: (UUID) -> Void
    let onAddRecord: (UUID?) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gallerySession = UUID()
    @State private var draggingSource: DocsGalleryDrag?
    @State private var targetedRecord: UUID?

    static func recordCountLabel(_ count: Int) -> String {
        count == 1 ? "1 record" : "\(count) records"
    }

    private var cardSize: CollectionViewConfiguration.DocsCardSize {
        projection.view.configuration.docsCardSize ?? .medium
    }

    private var previewMode: CollectionViewConfiguration.DocsPreviewMode {
        projection.view.configuration.docsPreviewMode ?? .immersive
    }

    private var limitFieldSpace: Bool {
        projection.view.configuration.docsLimitFieldSpace ?? false
    }

    private var groupedField: CollectionField? { projection.groupedField }
    private var isGrouped: Bool { projection.view.configuration.grouping != nil && groupedField != nil }

    private var coverHeight: CGFloat { CGFloat(cardSize.previewHeight) }

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: DocsCollectionSizing.galleryGap, alignment: .top)]
        }
        return [GridItem(.adaptive(minimum: CGFloat(cardSize.minCardWidth), maximum: 380), spacing: DocsCollectionSizing.galleryGap, alignment: .top)]
    }

    var body: some View {
        let totalMatched = projection.result.groups.reduce(0) { $0 + projection.matchingRows(in: $1, query: searchQuery).count }
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if totalMatched == 0 {
                        emptyState
                    } else {
                        ForEach(projection.result.groups) { group in
                            let rows = rowOrder?.wrappedValue.rows(in: group, projection: projection, query: searchQuery)
                                ?? projection.matchingRows(in: group, query: searchQuery)
                            if isGrouped, let gf = groupedField {
                                groupHeader(group, field: gf, count: rows.count)
                            }
                            if !isGrouped || !collapsedGroups.contains(group.id) {
                                LazyVGrid(columns: columns, alignment: .leading, spacing: DocsCollectionSizing.galleryGap) {
                                    ForEach(Array(rows.enumerated()), id: \.element.id) { localIndex, row in
                                        let record = projection.item.records[row.index]
                                        card(record, group: group, rows: rows, groupKey: String(describing: group.id), rowIndex: localIndex)
                                            .id(String(describing: group.id) + "-" + record.id.uuidString)
                                    }
                                    if !readOnly && !isGrouped {
                                        addCardTile
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 16)
                .measuredCollectionBody()
            }
            .onDisappear {
                draggingSource = nil
                targetedRecord = nil
            }
            .onChange(of: recordReturn?.id, initial: true) { _, _ in
                if let key = recordReturn?.origin.rowKey, recordReturn?.claim(.row) == true { proxy.scrollTo(key, anchor: .center) }
            }
            .onChange(of: selectedRecord, initial: true) { _, id in
                guard let id, recordReturn?.ownsRowScroll(for: id) != true else { return }
                if let group = projection.result.groups.first(where: { group in
                    projection.matchingRows(in: group, query: searchQuery).contains { projection.item.records[$0.index].id == id }
                }) {
                    proxy.scrollTo(String(describing: group.id) + "-" + id.uuidString, anchor: .center)
                }
            }
        }
    }

    private var emptyState: some View {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let message: String
        if !trimmed.isEmpty {
            message = "No matching records for “\(trimmed)”."
        } else if !projection.view.configuration.filters.isEmpty {
            message = "No records match the current filters."
        } else {
            message = "No records yet."
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.subheadline).foregroundStyle(palette.secondaryText)
            HStack(spacing: 8) {
                if !trimmed.isEmpty, let onClearSearch {
                    Button(DocsStrings.label("Clear Search"), action: onClearSearch)
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                } else if !readOnly {
                    Button("Add Record", systemImage: "plus") { onAddRecord(nil) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(.vertical, 16)
    }

    private func groupHeader(_ group: CollectionViewResult.Group, field: CollectionField, count: Int) -> some View {
        let closed = collapsedGroups.contains(group.id)
        let title = field.display(group.id) ?? "Unassigned"
        return Button {
            if closed { collapsedGroups.remove(group.id) } else { collapsedGroups.insert(group.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: closed ? "chevron.right" : "chevron.down").font(.caption2.weight(.semibold))
                Text(title).font(.subheadline.weight(.semibold))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondaryText)
                Spacer()
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(field.name), \(title), \(Self.recordCountLabel(count))")
        .accessibilityValue(closed ? "Collapsed" : "Expanded")
    }

    private func card(
        _ record: CollectionRecord,
        group: CollectionViewResult.Group,
        rows: [CollectionViewResult.Row],
        groupKey: String,
        rowIndex: Int
    ) -> some View {
        let fields = DocsCardFields(projection.result.fields, record: record, limit: limitFieldSpace ? 3 : nil)
        let titleText = fields.title
        let shownFields = fields.shown
        let isSelected = selectedRecord == record.id
        let lockReason = DocsGalleryReorder.lockReason(view: projection.view, connectedViews: projection.item.views)
        let source = CollectionCardSource(item: projection.item, viewID: projection.view.id, recordID: record.id, column: nil)
        let groupIndex = projection.result.groups.firstIndex { $0.id == group.id }
        let drag = DocsGalleryDrag(source: source, session: gallerySession, groupIndex: groupIndex ?? -1)
        let canDrag = groupIndex != nil && !readOnly && lockReason == nil && rowOrder != nil && rows.count > 1
        let dropDecision: DocsGalleryReorder.DropDecision = {
            guard targetedRecord == record.id, let active = draggingSource, active.groupIndex == groupIndex else { return .reject }
            return DocsGalleryReorder.resolveDrop(
                source: active.source,
                target: source,
                local: true,
                lockReason: lockReason,
                fromIndex: rows.firstIndex(where: { $0.id == active.source.recordID }),
                toIndex: rowIndex
            )
        }()

        let cardButton = Button {
            if !readOnly {
                if let onOpenRecordWithOrigin {
                    onOpenRecordWithOrigin(record.id, groupKey, rowIndex)
                } else {
                    onOpenRecord(record.id)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                if previewMode != .none {
                    // Let the adaptive column set both the real cover and the fallback size.
                    Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            GeometryReader { box in
                                previewArea(record, coverHeight: box.size.height)
                                    .frame(width: box.size.width, height: box.size.height)
                                    .clipped()
                            }
                        }
                    Rectangle()
                        .fill(palette.cardBorder.opacity(0.65))
                        .frame(height: 0.75)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(titleText.isEmpty ? "Title" : titleText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(titleText.isEmpty ? palette.secondaryText.opacity(0.68) : palette.primaryText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if !shownFields.isEmpty {
                        propertyChips(record, fields: shownFields)
                    }
                    if fields.hiddenCount > 0 {
                        Text("+\(fields.hiddenCount) more")
                            .font(.caption2).foregroundStyle(palette.secondaryText)
                    }
                }
                .padding(10)
                .padding(.trailing, previewMode == .none && !readOnly && onSelectRecord != nil ? 44 : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? palette.accentBlue : palette.cardBorder.opacity(0.7),
                              lineWidth: isSelected ? (differentiateWithoutColor ? 3 : 2) : 0.75))
            .opacity(draggingSource == drag ? 0.55 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(DocsRecordCardStyle())
        .disabled(readOnly)
        .accessibilityLabel(titleText.isEmpty ? "Untitled" : titleText)
        .accessibilityHint(readOnly ? "" : (lockReason ?? "Open record page"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(fields.accessibilitySummary(record: record))
        .overlay(alignment: .topTrailing) {
            // Avoid permanent corner dots at rest; show while selecting.
            if !readOnly, selectedRecord != nil, let onSelectRecord {
                DocsRecordSelectionButton(selected: isSelected, title: titleText.isEmpty ? "Untitled" : titleText) {
                    onSelectRecord(record.id)
                }
            }
        }
        .overlay(alignment: dropDecision == .reorder(before: true) ? .leading : .trailing) {
            if case .reorder(let before) = dropDecision {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2.5)
                    .offset(x: before ? -5 : 5)
                    .transition(reduceMotion ? .identity : .opacity)
                    .allowsHitTesting(false)
            }
        }

        return cardButton.modifier(DocsGalleryLift(enabled: canDrag, payload: drag) {
            liftPreview(record, title: titleText, drag: drag)
        })
        .dropDestination(for: DocsGalleryDrag.self) { items, _ in
            targetedRecord = nil
            draggingSource = nil
            guard canDrag, let rowOrder, items.count == 1, let payload = items.first,
                  payload.groupIndex == groupIndex else { return false }
            let decision = DocsGalleryReorder.resolveDrop(
                source: payload.source,
                target: source,
                local: payload.session == gallerySession,
                lockReason: lockReason,
                fromIndex: rows.firstIndex(where: { $0.id == payload.source.recordID }),
                toIndex: rowIndex
            )
            guard case .reorder = decision else { return false }
            return rowOrder.wrappedValue.move(
                payload.source.recordID,
                onto: record.id,
                in: group,
                projection: projection,
                query: searchQuery,
                save: saveLayout
            )
        } isTargeted: { active in
            if active && canDrag { targetedRecord = record.id }
            else if targetedRecord == record.id { targetedRecord = nil }
        }
        .contextMenu {
            if !readOnly {
                if let onSelectRecord {
                    Button(isSelected ? "Deselect" : "Select", systemImage: isSelected ? "checkmark.circle" : "circle") {
                        onSelectRecord(record.id)
                    }
                }
                Button("Edit Properties", systemImage: "slider.horizontal.3") { onOpenRecord(record.id) }
                Button("Duplicate Item", systemImage: "doc.on.doc") { onDuplicateRecord(record.id) }
                galleryPositionActions(group: group, rows: rows, index: rowIndex, lockReason: lockReason)
                Divider()
                Button(role: .destructive) { onDeleteRecord(record.id) } label: {
                    Label("Delete Item", systemImage: "trash")
                }
            }
        }
        .accessibilityActions {
            if !readOnly {
                if let onSelectRecord {
                    Button(isSelected ? "Deselect" : "Select") { onSelectRecord(record.id) }
                }
                galleryPositionActions(group: group, rows: rows, index: rowIndex, lockReason: lockReason)
                Button("Duplicate Item") { onDuplicateRecord(record.id) }
                Button("Delete Item") { onDeleteRecord(record.id) }
            }
        }
    }

    private func liftPreview(_ record: CollectionRecord, title: String, drag: DocsGalleryDrag) -> some View {
        let width: CGFloat = 196
        let height = width * 9 / 16
        return VStack(alignment: .leading, spacing: 0) {
            if previewMode != .none {
                previewArea(record, coverHeight: height)
                    .frame(width: width, height: height)
                    .clipped()
                Rectangle().fill(palette.cardBorder.opacity(0.65)).frame(height: 0.75)
            }
            Text(title.isEmpty ? "Title" : title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(title.isEmpty ? palette.secondaryText : palette.primaryText)
                .lineLimit(1)
                .padding(8)
        }
        .frame(width: width, alignment: .leading)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        .onAppear { draggingSource = drag }
        .onDisappear { if draggingSource == drag { draggingSource = nil } }
    }

    @ViewBuilder
    private func galleryPositionActions(
        group: CollectionViewResult.Group,
        rows: [CollectionViewResult.Row],
        index: Int,
        lockReason: String?
    ) -> some View {
        if let lockReason {
            Text(lockReason)
        } else if let rowOrder {
            if index > 0 {
                Button("Move Earlier", systemImage: "arrow.left") {
                    rowOrder.wrappedValue.move(rows[index].id, onto: rows[index - 1].id, in: group, projection: projection, query: searchQuery, save: saveLayout)
                }
            }
            if index + 1 < rows.count {
                Button("Move Later", systemImage: "arrow.right") {
                    rowOrder.wrappedValue.move(rows[index].id, onto: rows[index + 1].id, in: group, projection: projection, query: searchQuery, save: saveLayout)
                }
            }
            if rows.count > 1 {
                Button("Reset Order", systemImage: "arrow.counterclockwise") {
                    rowOrder.wrappedValue.reset(projection, group: group.id, save: saveLayout)
                }
            }
        }
    }

    @ViewBuilder
    private func previewArea(_ record: CollectionRecord, coverHeight: CGFloat) -> some View {
        let embedded = record.docsBody.flatMap { body in
            body.document.images.first.flatMap { body.assets[$0.assetFilename] }
        }
        let cover = record.docsCoverJPEG ?? embedded
        switch previewMode {
        case .none:
            EmptyView()
        case .document:
            if let page = record.pageText, !page.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(String(page.prefix(200)))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(4)
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: coverHeight, alignment: .topLeading)
                    .background(Color.secondary.opacity(0.06))
            } else if let cover {
                DocsCoverView(data: cover, pixels: cardSize == .large ? 560 : 380, cornerRadius: 0)
                    .frame(height: coverHeight)
                    .clipped()
            } else {
                DocsGalleryPlaceholderCover(dark: palette.isDark)
                    .frame(height: coverHeight)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "doc.text")
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText.opacity(0.28))
                            .padding(8)
                            .accessibilityHidden(true)
                    }
            }
        case .immersive:
            if let cover {
                DocsCoverView(data: cover, pixels: cardSize == .large ? 560 : 380, cornerRadius: 0)
                    .frame(height: coverHeight)
                    .clipped()
            } else {
                DocsGalleryPlaceholderCover(dark: palette.isDark)
                    .frame(height: coverHeight)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "photo")
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText.opacity(0.28))
                            .padding(8)
                            .accessibilityHidden(true)
                    }
            }
        }
    }

    private func propertyChips(_ record: CollectionRecord, fields: [CollectionField]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(fields) { field in
                if let value = record.values[field.id] {
                    propertyBadge(field: field, value: value)
                }
            }
        }
    }

    @ViewBuilder
    private func propertyBadge(field: CollectionField, value: CollectionValue) -> some View {
        switch value {
        case .singleChoice(let choiceID):
            if let idx = field.choices.firstIndex(where: { $0.id == choiceID }) {
                DocsChip.label(field.choices[idx], fallback: idx)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
        case .multipleChoice(let ids):
            let choices = field.choices.enumerated().filter { ids.contains($0.element.id) }
            let direction = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
            direction {
                ForEach(Array(choices.prefix(3)), id: \.element.id) { idx, choice in
                    DocsChip.label(choice, fallback: idx)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
                if choices.count > 3 {
                    Text("+\(choices.count - 3)").font(.caption2).fixedSize()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(field.name)
            .accessibilityValue(choices.map { $0.element.name }.joined(separator: ", "))
        case .checkbox(let checked):
            Label(field.name, systemImage: checked ? "checkmark.square.fill" : "square")
                .font(.caption)
                .foregroundStyle(checked ? palette.accentBlue : palette.secondaryText)
                .accessibilityValue(checked ? "Checked" : "Unchecked")
        default:
            if let text = field.display(value), !text.isEmpty {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private var addCardTile: some View {
        Button { onAddRecord(nil) } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.title3)
                Text("New").font(.caption)
            }
            .foregroundStyle(palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: max(96, coverHeight))
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(palette.cardBorder.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add record")
    }
}

private struct DocsGalleryLift<Preview: View>: ViewModifier {
    let enabled: Bool
    let payload: DocsGalleryDrag
    @ViewBuilder let preview: () -> Preview

    func body(content: Content) -> some View {
        if enabled {
            content.draggable(payload, preview: preview)
        } else {
            content
        }
    }
}
