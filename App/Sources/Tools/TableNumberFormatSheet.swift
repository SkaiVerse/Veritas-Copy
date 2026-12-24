import SwiftUI
import DocumentModel

/// All controls edit local state. Applying to the range is one editor undo action.
struct TableNumberFormatSheet: View {
    private let inline: Bool
    let table: VeritasTableObject
    let range: VeritasTableCellRange
    let apply: (TableNumberFormat?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var kind: TableNumberFormat.Kind?
    @State private var places: Int
    @State private var grouping: Bool
    @State private var currencyCode: String
    @State private var sample: TableValue?
    private let mixed: Bool

    init(table: VeritasTableObject, range: VeritasTableCellRange, inline: Bool = false, apply: @escaping (TableNumberFormat?) -> Void) {
        self.inline = inline
        self.table = table
        self.range = range
        self.apply = apply
        let formats = Set(table.cells.lazy.filter { range.contains(row: $0.row, col: $0.col) }.map(\.numberFormat))
        mixed = formats.count > 1
        let initial = formats.count == 1 ? formats.first ?? nil : nil
        _kind = State(initialValue: initial?.kind)
        _places = State(initialValue: initial?.places ?? 2)
        _grouping = State(initialValue: initial?.grouping ?? true)
        let currency = initial?.kind == .currency ? initial?.currencyCode : Locale.current.currency?.identifier
        _currencyCode = State(initialValue: currency ?? "USD")
    }

    private var format: TableNumberFormat? {
        kind.map { TableNumberFormat($0, places: places, grouping: grouping, currencyCode: currencyCode) }
    }

    private var example: TableValue {
        sample ?? .number(kind == .percent ? 0.875 : 1250)
    }

    var body: some View {
        Group {
            if inline {
                fields.onChange(of: format) { _, updated in apply(updated) }
            } else {
                NavigationStack {
                    Form { fields }
                    .navigationTitle("Number Format")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Apply") {
                                apply(format)
                                dismiss()
                            }
                        }
                    }
                }
            }
        }
        .task {
            let snapshot = table, selection = range
            let value = await Task.detached(priority: .userInitiated) { () -> TableValue? in
                let calculation = TableCalculation(snapshot)
                for cell in snapshot.cells where selection.contains(row: cell.row, col: cell.col) {
                    let raw = calculation.value(at: TableAddress(cell.row, cell.col))
                    if raw.numeric != nil { return raw }
                }
                return nil
            }.value
            if !Task.isCancelled { sample = value }
        }
    }
    @ViewBuilder private var fields: some View {
        Section {
            LabeledContent(sample == nil ? "Example" : "Preview") {
                Text(format?.display(example, locale: locale) ?? example.display)
                    .monospacedDigit().textSelection(.enabled)
            }
        } header: {
            Text(inline ? range.docsLabel : range.displayBadge)
        } footer: {
            Text("Formatting changes how numbers appear. Calculations use the original values.")
        }

        Section {
            if inline && mixed && kind == nil {
                Button("Use Automatic for All Selected Cells") { apply(nil) }
            }
            Picker("Format", selection: $kind) {
                Text("Automatic").tag(nil as TableNumberFormat.Kind?)
                Text("Number").tag(Optional(TableNumberFormat.Kind.number))
                Text("Currency").tag(Optional(TableNumberFormat.Kind.currency))
                Text("Percentage").tag(Optional(TableNumberFormat.Kind.percent))
            }
            if kind == .currency {
                NavigationLink {
                    TableCurrencyList(code: $currencyCode)
                } label: {
                    LabeledContent("Currency", value: currencyCode)
                }
            }
            if kind != nil {
                Stepper("\(places) decimal places", value: $places, in: TableNumberFormat.precisionRange)
                Toggle("Group digits", isOn: $grouping)
            }
        } footer: {
            if mixed {
                Text(inline ? "Mixed formats. Choose a format to replace them." : "The selection has mixed formats. Apply sets one format for the entire selection.")
            }
            if kind == .percent { Text("A value of 1 represents 100%.") }
            if kind == .currency { Text("Changing currency does not convert amounts.") }
        }
    }
}

private struct TableCurrencyList: View {
    @Binding var code: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var search = ""

    private var matches: [String] {
        TableNumberFormat.currencies.filter {
            search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                || locale.localizedString(forCurrencyCode: $0)?.localizedCaseInsensitiveContains(search) == true
        }
    }

    var body: some View {
        List(matches, id: \.self) { candidate in
            Button {
                code = candidate
                dismiss()
            } label: {
                HStack {
                    Text(candidate).monospaced().bold()
                    Text(locale.localizedString(forCurrencyCode: candidate) ?? candidate).foregroundStyle(.secondary)
                    Spacer()
                    if code == candidate { Image(systemName: "checkmark") }
                }
            }
        }
        .navigationTitle("Currency")
        .searchable(text: $search, prompt: "Name or currency code")
    }
}
