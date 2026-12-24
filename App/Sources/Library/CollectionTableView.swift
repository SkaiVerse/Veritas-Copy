import SwiftUI
import DocumentModel

/// Shared presentation only. The host owns the draft, history and persistence.
struct CollectionTableView: View {
    let item: VeritasCollection
    let palette: VeritasThemePalette
    let editField: (CollectionField) -> Void
    let editRecord: (CollectionRecord) -> Void
    @ScaledMetric(relativeTo: .body) private var cellWidth: CGFloat = 176.0
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 54.0

    var body: some View {
        if item.fields.isEmpty {
            ContentUnavailableView("No fields", systemImage: "tablecells",
                                   description: Text("Add a field to start recording values."))
        } else {
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        if item.records.isEmpty {
                            Text("Add a record to get started.")
                                .foregroundStyle(palette.secondaryText).padding()
                        }
                        ForEach(Array(item.records.enumerated()), id: \.element.id) { index, record in
                            HStack(spacing: 0) {
                                ForEach(item.fields) { field in
                                    cell(record, field, row: index + 1)
                                }
                            }
                        }
                    } header: {
                        HStack(spacing: 0) {
                            ForEach(item.fields) { field in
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
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.primaryText)
        }
    }

    private func cell(_ record: CollectionRecord, _ field: CollectionField, row: Int) -> some View {
        let value = field.display(record.values[field.id])
        return Button { editRecord(record) } label: {
            Text(value ?? "—")
                .lineLimit(2)
                .foregroundStyle(value == nil ? palette.secondaryText : palette.primaryText)
                .padding(.horizontal, 10)
                .frame(width: cellWidth, height: rowHeight, alignment: .leading)
                .background(palette.cardBackground)
                .overlay(Rectangle().strokeBorder(palette.cardBorder, lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Row \(row), \(field.name)")
        .accessibilityValue(value ?? "Blank")
        .accessibilityHint("Edit this record")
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

private extension CollectionField {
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
