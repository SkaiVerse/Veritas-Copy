import SwiftUI
import DocumentModel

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
    let onOpenRecord: (UUID) -> Void
    let onDuplicateRecord: (UUID) -> Void
    let onDeleteRecord: (UUID) -> Void
    let onAddRecord: (UUID?) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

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
                            let rows = projection.matchingRows(in: group, query: searchQuery)
                            if isGrouped, let gf = groupedField {
                                groupHeader(group, field: gf, count: rows.count)
                            }
                            if !isGrouped || !collapsedGroups.contains(group.id) {
                                LazyVGrid(columns: columns, alignment: .leading, spacing: DocsCollectionSizing.galleryGap) {
                                    ForEach(Array(rows.enumerated()), id: \.element.id) { localIndex, row in
                                        let record = projection.item.records[row.index]
                                        card(record, groupKey: String(describing: group.id), rowIndex: localIndex)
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
                .padding(.vertical, 4)
                .measuredCollectionBody()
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

    private func card(_ record: CollectionRecord, groupKey: String, rowIndex: Int) -> some View {
        let fields = DocsCardFields(projection.result.fields, record: record, limit: limitFieldSpace ? 3 : nil)
        let titleText = fields.title
        let shownFields = fields.shown
        let isSelected = selectedRecord == record.id

        return Button {
            if !readOnly {
                if let onOpenRecordWithOrigin {
                    onOpenRecordWithOrigin(record.id, groupKey, rowIndex)
                } else {
                    onOpenRecord(record.id)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                previewArea(record)
                VStack(alignment: .leading, spacing: 6) {
                    Text(titleText.isEmpty ? "Title" : titleText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(titleText.isEmpty ? palette.secondaryText : palette.primaryText)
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
                .strokeBorder(isSelected ? Color.cyan : palette.cardBorder,
                              lineWidth: isSelected ? (differentiateWithoutColor ? 3 : 2) : 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(DocsRecordCardStyle())
        .disabled(readOnly)
        .accessibilityLabel(titleText.isEmpty ? "Untitled" : titleText)
        .accessibilityHint(readOnly ? "" : "Open record page")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(fields.accessibilitySummary(record: record))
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
                Divider()
                Button(role: .destructive) { onDeleteRecord(record.id) } label: {
                    Label("Delete Item", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func previewArea(_ record: CollectionRecord) -> some View {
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
                Rectangle()
                    .fill(Color.secondary.opacity(0.06))
                    .frame(height: coverHeight)
                    .overlay {
                        Image(systemName: "doc.text")
                            .font(.title3)
                            .foregroundStyle(palette.secondaryText.opacity(0.35))
                            .accessibilityHidden(true)
                    }
            }
        case .immersive:
            if let cover {
                DocsCoverView(data: cover, pixels: cardSize == .large ? 560 : 380, cornerRadius: 0)
                    .frame(height: coverHeight)
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.08))
                    .frame(height: coverHeight)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.title3)
                            .foregroundStyle(palette.secondaryText.opacity(0.35))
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
