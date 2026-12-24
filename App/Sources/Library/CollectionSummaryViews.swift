import SwiftUI
import DocumentModel

extension CollectionSummary.Operation {
    var label: String {
        switch self {
        case .total: return "Record count"
        case .populated: return "Populated"
        case .empty: return "Empty"
        case .unique: return "Unique values"
        case .emptyPercent: return "Empty %"
        case .populatedPercent: return "Nonempty %"
        case .sum: return "Sum"
        case .mean: return "Mean"
        case .median: return "Median"
        case .minimum: return "Minimum"
        case .maximum: return "Maximum"
        case .spread: return "Spread"
        case .earliest: return "Earliest date"
        case .latest: return "Latest date"
        case .days: return "Span in days"
        case .months: return "Whole months"
        case .checked: return "Checked"
        case .unchecked: return "Unchecked"
        case .checkedPercent: return "Checked %"
        case .uncheckedPercent: return "Unchecked %"
        }
    }
}

struct CollectionSummaryOptions: View {
    @Binding var configuration: CollectionViewConfiguration
    let fields: [CollectionField]

    var body: some View {
        Section {
            ForEach(configuration.summaries, id: \.fieldID) { rule in
                if let field = fields.first(where: { $0.id == rule.fieldID }) {
                    VStack(alignment: .leading) {
                        HStack {
                            Text(field.name).font(.headline)
                            if configuration.presentation.hidden.contains(field.id) { Text("Hidden").font(.caption) }
                            Spacer()
                            Button(role: .destructive) {
                                configuration.summaries.removeAll { $0.fieldID == field.id }
                            } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                                .accessibilityLabel("Remove summary for \(field.name)")
                                .buttonStyle(.borderless)
                        }
                        Picker("Calculation", selection: binding(rule, \.operation)) {
                            ForEach(CollectionSummary.Operation.available(for: field.kind), id: \.self) { op in
                                Text(op.label).tag(op)
                            }
                        }.pickerStyle(.menu)
                        Picker("Records", selection: binding(rule, \.scope)) {
                            Text("Matching").tag(CollectionSummary.Scope.visible)
                            Text("All").tag(CollectionSummary.Scope.all)
                        }.pickerStyle(.segmented)
                    }
                }
            }
            let available = fields.filter { field in !configuration.summaries.contains { $0.fieldID == field.id } }
            Menu {
                ForEach(available) { field in
                    Button(field.name) { configuration.summaries.append(.init(field.id, .total)) }
                }
            } label: { Label("Add Summary", systemImage: "sum") }
            .disabled(available.isEmpty)
        } header: {
            Text("Summaries")
        } footer: {
            Text("Matching uses the filters. All includes every record. Percentages use all records in that scope. Blank checkboxes count as neither checked nor unchecked. Hidden fields hide their summaries. Older versions cannot open Collections with summaries.")
        }
    }

    private func binding<T>(_ rule: CollectionSummary, _ key: WritableKeyPath<CollectionSummary, T>) -> Binding<T> {
        Binding(get: {
            (configuration.summaries.first { $0.fieldID == rule.fieldID } ?? rule)[keyPath: key]
        }, set: { value in
            if let index = configuration.summaries.firstIndex(where: { $0.fieldID == rule.fieldID }) {
                configuration.summaries[index][keyPath: key] = value
            }
        })
    }
}

struct CollectionSummaryStrip: View {
    let rules: [CollectionSummary]
    let result: CollectionViewResult

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 22) {
                ForEach(rules, id: \.fieldID) { rule in
                    if let value = result.summaries[rule.fieldID],
                       let field = result.fields.first(where: { $0.id == rule.fieldID }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(field.name) · \(rule.scope == .visible ? "Matching" : "All")").font(.caption)
                            Text("\(rule.operation.label)  \(display(value, field: field))")
                                .font(.subheadline.weight(.medium)).monospacedDigit()
                        }.accessibilityElement(children: .combine)
                    }
                }
            }.padding(.vertical, 6)
        }
    }

    private func display(_ value: CollectionSummary.Result, field: CollectionField) -> String {
        switch value {
        case .number(let n): return field.display(.number(n)) ?? "—"
        case .day(let date): return field.display(date) ?? "—"
        case .count(let n): return n.formatted()
        case .fraction(let n): return n.formatted(.percent.precision(.fractionLength(0...2)))
        case .unavailable: return "—"
        }
    }
}
