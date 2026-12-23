import SwiftUI
import UIKit
import DocumentModel

private struct CalculationKey: Equatable {
    let documentID: UUID
    let tableID: UUID
    let rows: Int
    let columns: Int
    let headerRow: Bool
    let headerColumn: Bool
    let locale: Locale
    let cells: [VeritasTableCell]

    init(_ documentID: UUID, _ table: VeritasTableObject, _ locale: Locale) {
        self.locale = locale
        headerRow = table.hasHeaderRow
        headerColumn = table.hasHeaderColumn
        self.documentID = documentID
        tableID = table.id
        rows = table.rows
        columns = table.columns
        cells = table.cells
    }
}

/// Owned by one pane. The task key deliberately excludes viewport and table geometry.
struct TableFormulaHost: ViewModifier {
    @Environment(\.locale) private var locale
    @Binding var document: VeritasDocument
    @Binding var editing: VeritasTableCellSelection?
    @Binding var draft: TableFormulaDraft?
    @Binding var calculations: [UUID: TableCalculation]
    let accent: Color
    var onCalculated: (() -> Void)? = nil
    let commit: (UUID, VeritasTableCell) -> Void

    func body(content: Content) -> some View {
        let tables = document.tables
        let keys = tables.map { CalculationKey(document.id, $0, locale) }
        content
            .task(id: keys) {
                let previous = calculations, displayLocale = locale
                let next = await Task.detached(priority: .userInitiated) {
                    var output = [UUID: TableCalculation]()
                    for table in tables where table.cells.contains(where: { $0.isFormula == true || $0.numberFormat != nil }) {
                        output[table.id] = TableCalculation(table, previous: previous[table.id], locale: displayLocale)
                    }
                    return output
                }.value
                guard !Task.isCancelled, keys == document.tables.map({ CalculationKey(document.id, $0, locale) }) else { return }
                if !next.isEmpty || !calculations.isEmpty {
                    calculations = next
                    onCalculated?()
                }
            }
            .onChange(of: document.id) { _, _ in
                draft = nil
                calculations = [:]
            }
            .onChange(of: editing) { _, selection in
                guard let s = selection, let table = document.tables.first(where: { $0.id == s.tableID }),
                      !table.isLocked else { return }
                let cell = table.cell(row: s.row, col: s.col)
                if cell.isFormula == true {
                    draft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
                }
            }
            .sheet(item: $draft) { item in
                TableFormulaEditor(draft: item) { updated in
                    guard item.matches(document) else { return false }
                    if updated != item.cell { commit(item.table.id, updated) }
                    return true
                }
                .tint(accent)
            }
    }
}

private struct TableFormulaEditor: View {
    let draft: TableFormulaDraft
    let commit: (VeritasTableCell) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var source: String
    @State private var preview: TableCalculation?
    @State private var previewSource: String?
    @State private var conflict = false
    @State private var submitted = false
    @State private var dragging = false
    @State private var anchor: TableAddress?
    @State private var extent: TableAddress?
    @StateObject private var input = FormulaInput()

    init(draft: TableFormulaDraft, commit: @escaping (VeritasTableCell) -> Bool) {
        self.draft = draft
        self.commit = commit
        let existing = draft.cell.text
        _source = State(initialValue: existing.hasPrefix("=") ? existing : "=" + existing)
    }

    private static let functions = [
        "SUM","AVERAGE","COUNT","COUNTA","PRODUCT","MIN","MAX","MEDIAN","MODE",
        "ABS","SIGN","INT","ROUND","ABOVE","BELOW","LEFT","RIGHT",
        "PI","E","LN2","LN10","LOG2E","LOG10E","SQRT1_2","SQRT2","TRUE","FALSE"
    ]

    private func suggestion(_ name: String) -> (label: String, insertion: String) {
        if TableValue.formulaConstants.contains(name) { return (name + "()", name + "()") }
        if ["ABOVE","BELOW","LEFT","RIGHT","TRUE","FALSE"].contains(name) { return (name, name) }
        let hint = name == "ROUND" ? "number, digits" :
            (["ABS","SIGN","INT"].contains(name) ? "number" : "range, …")
        return ("\(name)(\(hint))", name + "(")
    }

    private func save() {
        guard !conflict, !submitted else { return }
        submitted = true
        if commit(draft.editedCell(source)) { dismiss() } else { conflict = true }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                FormulaField(input: input, text: $source, submit: save)
                    .frame(height: 42)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Self.functions, id: \.self) { name in
                            let item = suggestion(name)
                            Button(item.label) { input.insert(item.insertion, completing: name) }
                                .buttonStyle(.bordered)
                                .font(.caption)
                        }
                    }
                }
                if conflict {
                    Text("This table changed. Copy your draft, cancel and reopen the cell.")
                        .foregroundStyle(.red)
                } else if previewSource == source, let preview {
                    let result = preview.value(at: draft.address)
                    if case .error(let error) = result {
                        Text("\(draft.address.name)  \(error.rawValue)  \(error.explanation)")
                            .foregroundStyle(.red)
                    } else {
                        Text("Result  \(preview.display(at: draft.address))").monospacedDigit().lineLimit(2)
                    }
                } else {
                    ProgressView()
                }
                HStack {
                    Text(dragging ? "Drag across cells" : "Tap a cell to insert its address")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(dragging ? "Scroll" : "Select Range") { dragging.toggle() }
                }
                referenceGrid
            }
            .padding()
            .navigationTitle("Formula · " + draft.address.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: save).disabled(conflict)
                }
            }
        }
        .task(id: source) {
            var table = draft.table
            let requested = source
            table.updateCell(draft.editedCell(requested))
            let snapshot = table, old = preview, displayLocale = locale
            let next = await Task.detached(priority: .userInitiated) {
                TableCalculation(snapshot, previous: old, locale: displayLocale)
            }.value
            guard !Task.isCancelled, source == requested else { return }
            preview = next
            previewSource = requested
        }
    }

    private let width: CGFloat = 104, height: CGFloat = 52

    private func address(_ point: CGPoint) -> TableAddress {
        TableAddress(min(draft.table.rows - 1, max(0, Int(point.y / height))),
                     min(draft.table.columns - 1, max(0, Int(point.x / width))))
    }

    private func highlighted(_ a: TableAddress) -> Bool {
        if let start = anchor, let end = extent {
            return (min(start.row,end.row)...max(start.row,end.row)).contains(a.row)
                && (min(start.col,end.col)...max(start.col,end.col)).contains(a.col)
        }
        return preview?.references(at: draft.address).contains(a) == true
    }

    private var referenceGrid: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 0) {
                ForEach(0..<draft.table.rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<draft.table.columns, id: \.self) { c in
                            let a = TableAddress(r,c)
                            Button { input.insert(a.name) } label: {
                                VStack {
                                    Text(a.name).font(.caption2.bold())
                                    Text(preview?.display(at: a) ?? "…")
                                        .lineLimit(1).font(.caption)
                                }
                                .frame(width: width, height: height)
                                .background(Color.accentColor.opacity(highlighted(a) ? 0.22 : (draft.table.isHeader(row: r, col: c) ? 0.10 : 0)))
                                .overlay(Rectangle().stroke(a == draft.address ? Color.accentColor : Color.secondary.opacity(0.3)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .overlay {
                if dragging {
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                anchor = address(value.startLocation)
                                extent = address(value.location)
                            }
                            .onEnded { value in
                                let a = address(value.startLocation), b = address(value.location)
                                input.insert(a == b ? a.name : a.name + ":" + b.name)
                                anchor = nil
                                extent = nil
                                dragging = false
                            })
                }
            }
        }
        .scrollDisabled(dragging)
    }
}

/// Keep UIKit's current selection when a suggestion or a reference is inserted.
@MainActor
private final class FormulaInput: ObservableObject {
    weak var field: UITextField?

    func insert(_ text: String, completing name: String? = nil) {
        guard let field, let range = field.selectedTextRange else { return }
        var start = range.start
        if let name, range.isEmpty, let prefix = field.textRange(from: field.beginningOfDocument, to: start) {
            let token = String((field.text(in: prefix) ?? "").reversed().prefix {
                $0.isLetter || $0.isNumber || $0 == "_"
            }.reversed())
            if !token.isEmpty, name.hasPrefix(token.uppercased()) {
                start = field.position(from: start, offset: -token.utf16.count) ?? start
            }
        }
        guard let replacement = field.textRange(from: start, to: range.end) else { return }
        field.replace(replacement, withText: text)
        field.sendActions(for: .editingChanged)
    }
}

private struct FormulaField: UIViewRepresentable {
    let input: FormulaInput
    @Binding var text: String
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .roundedRect
        field.font = .monospacedSystemFont(ofSize: 16, weight: .regular)
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.returnKeyType = .done
        field.accessibilityLabel = "Formula source"
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.delegate = context.coordinator
        input.field = field
        DispatchQueue.main.async { [weak field] in field?.becomeFirstResponder() }
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: FormulaField
        init(_ parent: FormulaField) { self.parent = parent }
        @objc func changed(_ sender: UITextField) { parent.text = sender.text ?? "" }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.submit()
            return false
        }
    }
}
