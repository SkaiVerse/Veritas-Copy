import SwiftUI
import UIKit
import DocumentModel

private struct CalculationKey: Equatable, Sendable {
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
    @State private var completedKeys: [UUID: CalculationKey] = [:]
    @Binding var document: VeritasDocument
    @Binding var editing: VeritasTableCellSelection?
    @Binding var draft: TableFormulaDraft?
    @Binding var calculations: [UUID: TableCalculation]
    let accent: Color
    var docs = false
    var inlineDocs = false
    var onCalculated: (() -> Void)? = nil
    let commit: (UUID, VeritasTableCell) -> Void

    func body(content: Content) -> some View {
        let tables = document.tables
        let keys = tables.map { CalculationKey(document.id, $0, locale) }
        let validEditor = editing.map { selected in
            tables.contains { table in
                table.id == selected.tableID && !table.isLocked
                    && (0..<table.rows).contains(selected.row) && (0..<table.columns).contains(selected.col)
            }
        } ?? true
        content
            .onChange(of: validEditor, initial: true) { _, valid in
                if !valid { editing = nil }
            }
            .task(id: keys) {
                let previous = calculations, priorKeys = completedKeys, displayLocale = locale
                let work = Task.detached(priority: .userInitiated) {
                    var output = [UUID: TableCalculation]()
                    var completed = [UUID: CalculationKey]()
                    for (table, key) in zip(tables, keys) {
                        if Task.isCancelled { break }
                        // Editing one imported page should not rebuild every other page's graph.
                        if priorKeys[table.id] == key, let cached = previous[table.id] {
                            output[table.id] = cached
                        } else if table.cells.contains(where: { $0.isFormula == true || $0.numberFormat != nil }) {
                            output[table.id] = TableCalculation(table, previous: previous[table.id], locale: displayLocale)
                        } else {
                            continue
                        }
                        completed[table.id] = key
                    }
                    return (output, completed)
                }
                let (next, completed) = await withTaskCancellationHandler {
                    await work.value
                } onCancel: { work.cancel() }
                guard !Task.isCancelled, keys == document.tables.map({ CalculationKey(document.id, $0, locale) }) else { return }
                if !next.isEmpty || !calculations.isEmpty {
                    completedKeys = completed
                    calculations = next
                    onCalculated?()
                }
            }
            .onChange(of: document.id) { _, _ in
                editing = nil
                draft = nil
                completedKeys = [:]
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
            .sheet(item: inlineDocs ? .constant(nil) : $draft) { item in
                TableFormulaEditor(draft: item, docs: docs, document: $document) { updated in
                    guard (!docs || draft?.id == item.id), item.matches(document) else { return false }
                    if updated != item.cell { commit(item.table.id, updated) }
                    return true
                }
                .tint(accent)
            }
    }
}

private struct FormulaPreviewKey: Equatable {
    let source: String
    let locale: Locale
    let draft: UUID
}

extension TableFormulaDraft {
    var initialSource: String { cell.text.hasPrefix("=") ? cell.text : "=" + cell.text }
    func needsImportWarning(for source: String) -> Bool {
        cell.spreadsheetFormula != nil && source != cell.text
    }
}

struct TableFormulaEditor: View {
    let draft: TableFormulaDraft
    let docs: Bool
    @Binding var document: VeritasDocument
    private let liveFallback: Bool
    @State private var confirmReplacement = false
    @State private var discard = false
    @State private var pickingStart = false
    @State private var previewLocale: Locale?
    @State private var references: [TableAddress] = []
    let commit: (VeritasTableCell) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var source: String
    @State private var preview: TableCalculation?
    @State private var previewSource: String?
    @State private var conflict = false
    @State private var submitted = false
    @State private var dragging = false
    @State private var rangeStart: TableAddress?
    @State private var anchor: TableAddress?
    @State private var extent: TableAddress?
    @StateObject private var input = FormulaInput()

    init(draft: TableFormulaDraft, docs: Bool, document: Binding<VeritasDocument>, startingSource: String? = nil,
         commit: @escaping (VeritasTableCell) -> Bool) {
        self.docs = docs
        self._document = document
        self.draft = draft
        self.commit = commit
        liveFallback = startingSource != nil
        _source = State(initialValue: startingSource ?? draft.initialSource)
    }

    static let functions = [
        "SUM","AVERAGE","COUNT","COUNTA","PRODUCT","MIN","MAX","MEDIAN","MODE",
        "ABS","SIGN","INT","ROUND","ABOVE","BELOW","LEFT","RIGHT",
        "PI","E","LN2","LN10","LOG2E","LOG10E","SQRT1_2","SQRT2","TRUE","FALSE"
    ]

    static func suggestion(_ name: String) -> (label: String, insertion: String) {
        if TableValue.formulaConstants.contains(name) { return (name + "()", name + "()") }
        if ["ABOVE","BELOW","LEFT","RIGHT","TRUE","FALSE"].contains(name) { return (name, name) }
        let hint = name == "ROUND" ? "number, digits" :
            (["ABS","SIGN","INT"].contains(name) ? "number" : "range, …")
        return ("\(name)(\(hint))", name + "(")
    }

    private var current: Bool { !conflict && (!docs || draft.matches(document)) }
    private var latest: TableCalculation? {
        if !docs { return preview }
        guard previewSource == source, previewLocale == locale, !conflict else { return nil }
        return preview
    }

    private var maySave: Bool {
        guard liveFallback else { return true }
        guard source.hasPrefix("="), let latest else { return false }
        if case .error = latest.value(at: draft.address) { return false }
        return true
    }

    private func save() {
        guard maySave else { return }
        guard !docs || input.field?.markedTextRange == nil else { return }
        if docs && draft.needsImportWarning(for: source) {
            confirmReplacement = true
        } else { commitSource() }
    }

    private func commitSource() {
        guard maySave, !conflict, !submitted else { return }
        submitted = true
        if commit(draft.editedCell(source)) { dismiss() } else { conflict = true }
    }

    var body: some View {
        Group {
            if docs { docsPopup } else { standardEditor }
        }
        .task(id: FormulaPreviewKey(source: source, locale: locale, draft: draft.id)) {
            var table = draft.table
            let requested = source
            table.updateCell(draft.editedCell(requested))
            let snapshot = table, old = preview, displayLocale = locale
            let next = await Task.detached(priority: .userInitiated) {
                TableCalculation(snapshot, previous: old, locale: displayLocale)
            }.value
            guard !Task.isCancelled, source == requested else { return }
            preview = next
            previewLocale = displayLocale
            previewSource = requested
            if docs { references = next.references(at: draft.address).sorted { ($0.row, $0.col) < ($1.row, $1.col) } }
        }
    }

    private var standardEditor: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                FormulaField(input: input, text: $source, submit: save)
                    .frame(height: 42)
                if let imported = draft.cell.spreadsheetFormula {
                    importedDetails(imported)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Self.functions, id: \.self) { name in
                            let item = Self.suggestion(name)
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
                    if let start = rangeStart {
                        Text("Choose end of range from \(start.name)").font(.caption)
                        Spacer()
                        Button("Cancel Range") { rangeStart = nil }
                    } else {
                        Text(dragging ? "Drag across cells" : "Tap a cell to insert its address")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(dragging ? "Scroll" : "Select Range") { dragging.toggle() }
                    }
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
    }

    private func referenceColor(_ address: TableAddress) -> Color {
        [Color.blue, .orange, .purple, .teal][(address.row + address.col) % 4]
    }

    private var docsPopup: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    Text(draft.address.name).font(.headline.monospaced())
                        .padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                    FormulaField(input: input, text: $source, submit: save, docs: true).frame(height: 44)
                    Button {
                        UIPasteboard.general.string = source
                        UIAccessibility.post(notification: .announcement, argument: "Formula copied")
                    } label: { Image(systemName: "doc.on.doc").frame(width: 36, height: 44) }
                    .accessibilityLabel("Copy formula source")
                }
                GeometryReader { area in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            resultPanel
                            if let imported = draft.cell.spreadsheetFormula { importedDetails(imported) }
                            tokens
                            rangeActions
                            if current {
                                referenceGrid.frame(height: max(180, area.size.height - 200))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .navigationTitle("Formula")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: save).disabled(!current || submitted || !maySave)
                }
            }
        }
        .background {
            DocsDraftDismissal(dirty: source != draft.initialSource) { discard = true }
        }
        .confirmationDialog("Discard this formula draft?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        .alert("Replace Excel formula?", isPresented: $confirmReplacement) {
            Button("Replace", role: .destructive, action: commitSource)
            Button("Keep Editing", role: .cancel) {}
        } message: { Text("This replaces the original expression and its cached result.") }
    }

    private var resultPanel: some View {
        Group {
            if !current {
                Label("Table changed or locked. Copy your draft and reopen the cell.", systemImage: "lock")
                    .foregroundStyle(.secondary)
            } else if let latest {
                if case .error(let error) = latest.value(at: draft.address) {
                    Label(error.rawValue + "  " + error.explanation, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                } else {
                    LabeledContent("Result", value: latest.display(at: draft.address))
                        .font(.headline.monospacedDigit()).textSelection(.enabled)
                }
            } else {
                ProgressView("Calculating…")
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var tokens: some View {
        VStack(alignment: .leading) {
            if latest != nil && current && !references.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack {
                        ForEach(references, id: \.self) { a in
                            Label(a.name, systemImage: "square").foregroundStyle(referenceColor(a))
                                .font(.callout.monospaced()).padding(6)
                                .background(referenceColor(a).opacity(0.1), in: Capsule())
                                .accessibilityLabel("Reference " + a.name)
                        }
                    }
                }.frame(height: 36)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(Self.functions, id: \.self) { name in
                        let item = Self.suggestion(name)
                        Button(item.label) { input.insert(item.insertion, completing: name) }
                            .font(.callout.monospaced()).buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var rangeActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                if let start = rangeStart {
                    Text("End range from \(start.name)").font(.callout)
                } else if pickingStart {
                    Text("Choose start cell").font(.callout)
                } else {
                    Button(dragging ? "Scroll" : "Select Range") { dragging.toggle() }
                    if !dragging { Button("Start Range") { pickingStart = true } }
                }
                if pickingStart || rangeStart != nil || dragging {
                    Button("Cancel Range") {
                        rangeStart = nil
                        pickingStart = false
                        anchor = nil
                        extent = nil
                        dragging = false
                    }
                } else {
                    Text("Tap a cell to insert").font(.caption).foregroundStyle(.secondary)
                }
            }.buttonStyle(.bordered)
        }
    }

    private func importedDetails(_ imported: TableSpreadsheetFormula) -> some View {
        DisclosureGroup(imported.unsupportedReason == nil ? "Original Excel formula" : "Unsupported Excel formula") {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(imported.worksheet) · \(imported.address)")
                    Text(verbatim: imported.source).font(.caption.monospaced()).textSelection(.enabled)
                    if let cached = imported.cachedValue {
                        Text("Cached value · \(cached)").textSelection(.enabled)
                    }
                    if let reason = imported.unsupportedReason {
                        Text(reason).foregroundStyle(.secondary)
                    }
                    Text("Changing the source replaces the imported formula and its cache.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 120)
        }
        .font(.caption)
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
        return latest?.references(at: draft.address).contains(a) == true
    }

    private var referenceGrid: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 0) {
                ForEach(0..<draft.table.rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<draft.table.columns, id: \.self) { c in
                            let a = TableAddress(r,c)
                            Button {
                                if pickingStart {
                                    rangeStart = a
                                    pickingStart = false
                                } else if let start = rangeStart {
                                    input.insert(start.name + ":" + a.name)
                                    rangeStart = nil
                                } else {
                                    input.insert(a.name)
                                }
                            } label: {
                                VStack {
                                    Text(docs && a == draft.address ? "ƒx " + a.name : a.name).font(.caption2.bold())
                                    Text(latest?.display(at: a) ?? "…")
                                        .lineLimit(1).font(.caption)
                                }
                                .frame(width: width, height: height)
                                .background(Color.accentColor.opacity(highlighted(a) ? 0.22 : (draft.table.isHeader(row: r, col: c) ? 0.10 : 0)))
                                .overlay {
                                    if docs && (a == draft.address || highlighted(a) || a == rangeStart) {
                                        Rectangle().inset(by: 2).stroke(a == draft.address ? Color.primary : referenceColor(a),
                                            style: StrokeStyle(lineWidth: 2, dash: a == draft.address ? [4, 2] : []))
                                    } else {
                                        Rectangle().stroke(a == draft.address ? Color.accentColor : Color.secondary.opacity(0.3))
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(docs && a == draft.address ? "Destination " + a.name : a.name)
                            .accessibilityValue(latest?.display(at: a) ?? "Calculating")
                            .accessibilityHint(rangeStart == nil ? "Insert reference" : "End range here")
                            .accessibilityAddTraits(highlighted(a) ? .isSelected : [])
                            .accessibilityAction(named: "Start range here") {
                                dragging = false
                                pickingStart = false
                                rangeStart = a
                            }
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
    var protectComposition = false

    func insert(_ text: String, completing name: String? = nil) {
        guard let field, !protectComposition || field.markedTextRange == nil,
              let range = field.selectedTextRange else { return }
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
    var docs = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .roundedRect
        field.font = UIFontMetrics.default.scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular))
        field.adjustsFontForContentSizeCategory = true
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.returnKeyType = .done
        field.accessibilityLabel = "Formula source"
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.delegate = context.coordinator
        input.protectComposition = docs
        input.field = field
        DispatchQueue.main.async { [weak field] in field?.becomeFirstResponder() }
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if (!docs || field.markedTextRange == nil), field.text != text { field.text = text }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: FormulaField
        init(_ parent: FormulaField) { self.parent = parent }
        @objc func changed(_ sender: UITextField) { parent.text = sender.text ?? "" }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if parent.docs && textField.markedTextRange != nil { return true }
            parent.submit()
            return false
        }
    }
}
