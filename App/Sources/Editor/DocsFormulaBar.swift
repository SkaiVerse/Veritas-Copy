import SwiftUI
import UIKit
import DocumentModel

struct DocsFormulaPreview: Sendable {
    let source: String
    let locale: Locale
    let calculation: TableCalculation
    let completion: String?
    let address: TableAddress

    var error: TableFormulaError? {
        if !source.hasPrefix("=") { return .syntax }
        if case .error(let error) = calculation.value(at: address) { return error }
        return nil
    }

    static func evaluate(_ draft: TableFormulaDraft, source: String, closing: String?,
                         previous: TableCalculation?, locale: Locale) -> Self {
        var snapshot = draft.table
        snapshot.updateCell(draft.editedCell(source))
        let graph = TableCalculation(snapshot, previous: previous, locale: locale)
        if let closing, closing.hasPrefix("="), case .error(.syntax) = graph.value(at: draft.address) {
            snapshot.updateCell(draft.editedCell(closing))
            let closed = TableCalculation(snapshot, previous: graph, locale: locale)
            if case .error = closed.value(at: draft.address) {
                // Never offer a completion that fails the real parser or graph.
            } else {
                return Self(source: source, locale: locale, calculation: closed,
                            completion: closing, address: draft.address)
            }
        }
        return Self(source: source, locale: locale, calculation: graph, completion: nil, address: draft.address)
    }
}

@MainActor
final class DocsFormulaSession: ObservableObject {
    let draft: TableFormulaDraft
    let revision: Int
    @Published var buffer: DocsFormulaBuffer
    @Published var preview: DocsFormulaPreview?
    @Published var composing = false
    @Published var dragging = false
    @Published var retired = false

    init(_ draft: TableFormulaDraft, revision: Int) {
        self.draft = draft
        self.revision = revision
        buffer = DocsFormulaBuffer(draft.initialSource)
    }

    static func acceptsReturn(_ field: UITextField, owner: UITextField?, retired: Bool) -> Bool {
        field === owner && field.window != nil && field.isFirstResponder && !retired
    }

    func accepts(_ document: VeritasDocument, revision: Int) -> Bool {
        !retired && self.revision == revision && draft.matches(document)
    }

    func select(_ cell: TableAddress, from start: TableAddress? = nil) {
        guard !composing, !retired else { return }
        buffer.select(cell, dragStart: start)
    }

    func currentPreview(locale: Locale) -> DocsFormulaPreview? {
        guard !retired, let preview, preview.address == draft.address,
              preview.locale == locale, preview.source == buffer.source,
              preview.completion == nil || preview.completion == buffer.closedCandidate else { return nil }
        return preview
    }

    func referenceValue(_ address: TableAddress, current: DocsFormulaPreview?) -> String {
        if let current { return current.calculation.display(at: address) }
        if address == draft.address { return buffer.source }
        return draft.table.cell(row: address.row, col: address.col).text
    }

    var dependencies: Set<TableAddress> {
        guard let preview, preview.source == buffer.source else { return [] }
        return preview.calculation.references(at: draft.address)
    }
}

private final class DocsFormulaTextField: UITextField {
    var moveSuggestion: ((Int) -> Void)?
    var completion: (() -> Void)?

    var initialCaret: NSRange?
    var committedInput: ((UITextField) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        focusIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        focusIfNeeded()
    }

    private func focusIfNeeded() {
        guard window != nil, let range = initialCaret else { return }
        initialCaret = nil
        guard isFirstResponder || becomeFirstResponder() else { initialCaret = range; return }
        if let start = position(from: beginningOfDocument, offset: range.location),
           let end = position(from: start, offset: range.length) {
            selectedTextRange = textRange(from: start, to: end)
        }
    }

    override func insertText(_ text: String) {
        super.insertText(text)
        if markedTextRange == nil { committedInput?(self) }
    }

    override var keyCommands: [UIKeyCommand]? {
        guard moveSuggestion != nil, markedTextRange == nil else { return super.keyCommands }
        let keys = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, "\t"].map { input in
            let key = UIKeyCommand(input: input, modifierFlags: [], action: #selector(navigate(_:)))
            key.wantsPriorityOverSystemBehavior = true
            return key
        }
        return keys + (super.keyCommands ?? [])
    }

    @objc private func navigate(_ sender: UIKeyCommand) {
        guard window != nil, isFirstResponder, markedTextRange == nil else { return }
        if sender.input == "\t" { completion?() }
        else { moveSuggestion?(sender.input == UIKeyCommand.inputUpArrow ? -1 : 1) }
    }
}

private struct DocsFormulaField: UIViewRepresentable {
    @ObservedObject var session: DocsFormulaSession
    let navigate: ((Int) -> Void)?
    let complete: () -> Void
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> DocsFormulaTextField {
        let field = DocsFormulaTextField()
        field.font = UIFontMetrics.default.scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .medium))
        field.adjustsFontForContentSizeCategory = true
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.returnKeyType = .done
        field.accessibilityLabel = "Formula source"
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.initialCaret = session.buffer.selection
        field.committedInput = { [weak coordinator = context.coordinator] field in coordinator?.changed(field) }
        context.coordinator.owner = field
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: DocsFormulaTextField, context: Context) {
        if field.initialCaret != nil { field.initialCaret = session.buffer.selection }
        field.moveSuggestion = navigate
        field.completion = complete
        let coordinator = context.coordinator
        coordinator.parent = self
        guard field.markedTextRange == nil else { return }
        let buffer = session.buffer
        if let result = session.preview, result.source == buffer.source, result.error == nil,
           result.completion == nil || result.completion == buffer.closedCandidate {
            field.accessibilityHint = "Result " + result.calculation.display(at: session.draft.address)
        } else {
            field.accessibilityHint = nil
        }
        coordinator.syncing = true
        defer { coordinator.syncing = false }
        if coordinator.rendered != buffer.source || coordinator.highlight != buffer.pick {
            let string = NSMutableAttributedString(string: buffer.source, attributes: field.defaultTextAttributes)
            string.addAttribute(.foregroundColor, value: UIColor.label, range: NSRange(location: 0, length: string.length))
            // Mark complete references without treating quoted cell names as dependencies.
            if let tokens = Self.references, buffer.source.utf8.count <= 4096 {
                for match in tokens.matches(in: buffer.source, range: NSRange(location: 0, length: string.length))
                where match.range(at: 1).location != NSNotFound {
                    string.addAttribute(.foregroundColor, value: UIColor.systemGreen, range: match.range(at: 1))
                }
            }
            if let pick = buffer.pick {
                let length = pick.token.utf16.count
                let start = buffer.selection.location - length
                if length > 0, start >= 0, start + length <= string.length {
                    string.addAttribute(.foregroundColor, value: UIColor.systemPurple,
                                        range: NSRange(location: start, length: length))
                }
            }
            field.attributedText = string
            coordinator.rendered = buffer.source
            coordinator.highlight = buffer.pick
        }
        let range = buffer.selection
        if coordinator.selection(field) != range,
           let a = field.position(from: field.beginningOfDocument, offset: range.location),
           let b = field.position(from: a, offset: range.length) {
            field.selectedTextRange = field.textRange(from: a, to: b)
        }
    }

    private static let references = try? NSRegularExpression(
        pattern: #""(?:""|[^"])*"|\b([A-Z]{1,6}[1-9][0-9]*|ABOVE|BELOW|LEFT|RIGHT)\b(?!\s*\()"#,
        options: .caseInsensitive
    )

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        weak var owner: UITextField?
        var parent: DocsFormulaField
        var syncing = false
        var rendered: String?
        var highlight: DocsFormulaBuffer.Pick?
        init(_ parent: DocsFormulaField) { self.parent = parent }

        func selection(_ field: UITextField) -> NSRange? {
            guard let r = field.selectedTextRange else { return nil }
            return NSRange(location: field.offset(from: field.beginningOfDocument, to: r.start),
                           length: field.offset(from: r.start, to: r.end))
        }

        @objc func changed(_ field: UITextField) {
            guard !syncing else { return }
            let session = parent.session
            let marked = field.markedTextRange != nil
            if session.composing != marked { session.composing = marked }
            guard !marked, let range = selection(field) else { return }
            let text = field.text ?? ""
            if text != session.buffer.source || range != session.buffer.selection {
                session.buffer.edit(text, selection: range)
            }
        }

        func textFieldDidChangeSelection(_ textField: UITextField) {
            if textField.text == parent.session.buffer.source { changed(textField) }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            guard DocsFormulaSession.acceptsReturn(textField, owner: owner, retired: parent.session.retired),
                  !syncing, !parent.session.dragging else { return false }
            guard textField.markedTextRange == nil else { return true }
            changed(textField)
            parent.submit()
            return false
        }
    }
}

/// Only the live destination cell contributes an anchor. The draft ID keeps
/// preferences local even when equal cell addresses appear in Split View.
struct DocsFormulaAnchor: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

enum DocsFormulaHelp {
    static func detail(_ name: String) -> String {
        switch name {
        case "SUM": return "Adds the numeric values."
        case "AVERAGE": return "Returns the arithmetic mean."
        case "COUNT": return "Counts numeric values."
        case "COUNTA": return "Counts nonempty values, including text and pages."
        case "PRODUCT": return "Multiplies the numeric values."
        case "MIN": return "Returns the smallest number."
        case "MAX": return "Returns the largest number."
        case "MEDIAN": return "Finds the middle of the sorted numbers."
        case "MODE": return "Finds the most frequent number."
        case "ABS": return "Returns the distance from zero."
        case "SIGN": return "Returns −1, 0 or 1 according to the sign."
        case "INT": return "Rounds down to an integer."
        case "ROUND": return "Rounds a number to the specified digits."
        case "ABOVE": return "Uses this column above the cell, excluding a header."
        case "BELOW": return "Uses this column below the cell."
        case "LEFT": return "Uses this row to the left, excluding a header."
        case "RIGHT": return "Uses this row to the right."
        case "PI": return "Returns the circle constant π."
        case "E": return "Returns the natural logarithm base e."
        case "LN2": return "Returns the natural logarithm of 2."
        case "LN10": return "Returns the natural logarithm of 10."
        case "LOG2E": return "Returns the base-2 logarithm of e."
        case "LOG10E": return "Returns the base-10 logarithm of e."
        case "SQRT1_2": return "Returns the square root of one half."
        case "SQRT2": return "Returns the square root of 2."
        case "TRUE": return "A true logical value."
        case "FALSE": return "A false logical value."
        default: return ""
        }
    }

    static func operatorLabel(_ symbol: String) -> String {
        switch symbol {
        case "+": return "Add"
        case "-": return "Subtract"
        case "*": return "Multiply"
        case "/": return "Divide"
        case "(": return "Open parenthesis"
        case ")": return "Close parenthesis"
        case ":": return "Range colon"
        case ",": return "Argument comma"
        default: return symbol
        }
    }

    static func errorAnnouncement(previous: TableFormulaError?, current: TableFormulaError?,
                                  composing: Bool, dragging: Bool) -> String? {
        guard !composing, !dragging, let current, current != previous else { return nil }
        return "\(current.rawValue), \(current.explanation)"
    }
}

enum DocsFormulaPlacement {
    static func compactTools(width: CGFloat, size: DynamicTypeSize) -> Bool {
        width >= 340 && size <= .xLarge
    }

    static func inlineFeedback(width: CGFloat) -> Bool {
        width >= 400
    }

    /// Offset relative to the bottom center of the editor overlay.
    static func offset(cell: CGRect?, panel: CGSize, pane: CGSize) -> CGSize {
        guard let cell, !cell.isEmpty, !cell.isInfinite, panel.width > 0, panel.height > 0,
              cell.intersects(CGRect(origin: .zero, size: pane)) else { return .zero }
        let gap: CGFloat = 6
        let below = cell.maxY + gap
        let above = cell.minY - gap - panel.height
        var x = cell.midX - panel.width / 2
        let y: CGFloat
        if below + panel.height <= pane.height {
            y = below
        } else if above >= 0 {
            y = above
        } else if cell.maxX + gap + panel.width <= pane.width || cell.minX >= panel.width + gap {
            x = cell.maxX + gap + panel.width <= pane.width ? cell.maxX + gap : cell.minX - gap - panel.width
            y = cell.midY - panel.height / 2
        } else {
            y = cell.midY < pane.height / 2 ? pane.height - panel.height : 0
        }
        let relative = CGSize(width: x + (panel.width - pane.width) / 2, height: y + panel.height - pane.height)
        return DocsStyleScope.clamp(relative, panel: panel, pane: pane)
    }
}

struct DocsFormulaBar: View {
    @ObservedObject var session: DocsFormulaSession
    @Binding var document: VeritasDocument
    let sourceCell: Anchor<CGRect>?
    let revision: Int
    let cancel: () -> Void
    let commit: (VeritasTableCell) -> Bool
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var confirm = false
    @State private var fallback = false
    @State private var discard = false
    @State private var submitted = false
    @State private var announcedError: TableFormulaError?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var highlighted: String?
    @ScaledMetric(relativeTo: .body) private var fieldHeight: CGFloat = 40
    @State private var panel = CGSize.zero
    @State private var manualOffset: CGSize?
    @GestureState private var drag = CGSize.zero

    private struct Request: Equatable {
        let source: String
        let closing: String?
        let locale: Locale
        let dragging: Bool
    }

    private var current: Bool { session.accepts(document, revision: revision) }
    private var draft: TableFormulaDraft { session.draft }
    private var buffer: DocsFormulaBuffer { session.buffer }
    private var latest: DocsFormulaPreview? {
        session.currentPreview(locale: locale)
    }
    private func announceErrorIfReady() {
        guard current, !submitted, let result = latest else { return }
        if let announcement = DocsFormulaHelp.errorAnnouncement(
            previous: announcedError,
            current: result.error,
            composing: session.composing,
            dragging: session.dragging
        ) {
            announcedError = result.error
            UIAccessibility.post(notification: .announcement, argument: announcement)
        } else if result.error == nil {
            announcedError = nil
        }
    }

    private var canApply: Bool {
        current && !session.composing && !session.dragging && !submitted && latest != nil && latest?.error == nil
    }

    private func apply() {
        guard canApply else { return }
        if draft.needsImportWarning(for: latest?.completion ?? buffer.source) { confirm = true }
        else { save() }
    }

    private func save() {
        guard canApply else { return }
        submitted = commit(draft.editedCell(latest?.completion ?? buffer.source))
        if !submitted { session.retired = true }
    }

    private var suggestions: [String] {
        guard buffer.offersCompletion else { return [] }
        let word = buffer.word.uppercased()
        if !word.isEmpty {
            return TableFormulaEditor.functions.filter {
                $0.hasPrefix(word) && TableFormulaEditor.suggestion($0).insertion != word
            }
        }
        if buffer.expectsArgument { return ["ABOVE", "BELOW", "LEFT", "RIGHT"] }
        if buffer.source == "=" || buffer.source.isEmpty {
            return ["SUM", "MIN", "MAX", "AVERAGE", "COUNT"]
        }
        return []
    }

    private func move(_ delta: Int) {
        guard current, !session.retired, !session.composing, !submitted else { return }
        let options = suggestions
        guard !options.isEmpty else { return }
        let old = highlighted.flatMap { options.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
        highlighted = options[(old + delta + options.count) % options.count]
    }

    private func complete(_ name: String) {
        guard !session.composing, current, !session.retired, !submitted else { return }
        session.buffer.insert(TableFormulaEditor.suggestion(name).insertion, completing: name)
        highlighted = nil
    }

    private func acceptSuggestion() {
        if let name = highlighted ?? suggestions.first, suggestions.contains(name) { complete(name) }
    }

    private func submit() {
        if highlighted != nil || (!buffer.word.isEmpty && !canApply && !suggestions.isEmpty) { acceptSuggestion() }
        else { apply() }
    }

    @ViewBuilder private var status: some View {
        if !current {
            Text(DocsStrings.label("Table changed or locked. Copy and reopen.")).foregroundStyle(.red)
        } else if let hint = buffer.hint {
            Text(hint).foregroundStyle(.orange)
        } else if let name = highlighted ?? suggestions.first, !buffer.word.isEmpty {
            Text(TableFormulaEditor.suggestion(name).label).foregroundStyle(.secondary)
        } else if let result = latest {
            if let error = result.error {
                Text(error.rawValue + "  " + error.explanation).foregroundStyle(.red)
            } else {
                Text((result.completion == nil ? "Result  " : "Apply closes parentheses  ") +
                     result.calculation.display(at: draft.address)).monospacedDigit()
            }
        } else {
            Text(DocsStrings.label("Calculating…"))
        }
    }

    private func choice(_ mode: DocsPickMode, _ label: String, _ icon: String) -> some View {
        Button {
            session.buffer.choose(buffer.mode == mode ? .normal : mode)
        } label: {
            Label(label, systemImage: icon).font(.subheadline.weight(.medium))
                .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(DocsToolKey(selected: buffer.mode == mode))
        .accessibilityAddTraits(buffer.mode == mode ? .isSelected : [])
    }

    private var more: some View {
        Menu {
            ForEach(TableFormulaEditor.functions, id: \.self) { name in
                Button(TableFormulaEditor.suggestion(name).label) { complete(name) }
            }
        } label: { Image(systemName: "ellipsis").frame(minWidth: 44, maxWidth: .infinity, minHeight: 44) }
        .buttonStyle(DocsToolKey())
        .accessibilityLabel(DocsStrings.label("All functions"))
    }

    private func suggestion(_ name: String) -> some View {
        Button { complete(name) } label: {
            Text(name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6).frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(DocsToolKey(selected: highlighted == name))
        .accessibilityAddTraits(highlighted == name ? .isSelected : [])
        .accessibilityLabel(TableFormulaEditor.suggestion(name).label)
    }

    @ViewBuilder private var controls: some View {
        if buffer.word.isEmpty && !suggestions.isEmpty {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: buffer.expectsArgument ? 2 : 3)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(suggestions, id: \.self) { suggestion($0).id($0) }
                if !buffer.expectsArgument { more }
            }
            .transition(reduce ? .identity : .scale(scale: 0.96).combined(with: .opacity))
        } else {
            if !suggestions.isEmpty {
                VStack(spacing: 2) {
                    ForEach(suggestions, id: \.self) { name in
                        Button { complete(name) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).font(.subheadline.weight(.medium))
                                Text(DocsFormulaHelp.detail(name)).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(DocsToolKey(selected: highlighted == name))
                        .accessibilityAddTraits(highlighted == name ? .isSelected : [])
                        .accessibilityLabel(TableFormulaEditor.suggestion(name).label)
                        .accessibilityHint(DocsFormulaHelp.detail(name))
                        .id(name)
                    }
                }
            }
            operatorStrip
        }
    }

    private var operatorStrip: some View {
        ScrollView(.horizontal, showsIndicators: typeSize.isAccessibilitySize) {
            HStack(spacing: 5) {
                ForEach(["+", "-", "*", "/", "(", ")", ":", ","], id: \.self) { symbol in
                    Button { session.buffer.insert(symbol) } label: {
                        Text(symbol).font(.body.weight(.medium)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(DocsFormulaHelp.operatorLabel(symbol))
                }
                more
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize)
        .buttonStyle(DocsToolKey()).animation(reduce ? nil : .easeOut(duration: 0.16), value: suggestions)
    }

    var body: some View {
        let request = Request(source: buffer.source, closing: buffer.closedCandidate, locale: locale, dragging: session.dragging)
        return GeometryReader { pane in
            let position = manualOffset ?? DocsFormulaPlacement.offset(
                cell: sourceCell.map { pane[$0] }, panel: panel, pane: pane.size)
            let base = DocsStyleScope.clamp(position, panel: panel, pane: pane.size)
            let translation = CGSize(width: base.width + drag.width, height: base.height + drag.height)
            formulaCard(paneSize: pane.size, origin: base, request: request)
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size, initial: true) { _, size in panel = size }
                    }
                }
                .offset(DocsStyleScope.clamp(translation, panel: panel, pane: pane.size))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .onChange(of: pane.size) { _, newSize in
                    if let manualOffset {
                        self.manualOffset = DocsStyleScope.clamp(manualOffset, panel: panel, pane: newSize)
                    }
                }
        }
    }

    private var referenceTools: some View {
        HStack(spacing: 4) {
            choice(.range, DocsStrings.label("Select Range"), "rectangle.dashed")
            choice(.cells, DocsStrings.label("Select Cells"), "square.grid.3x3")
            Button { fallback = true } label: { Image(systemName: "tablecells").frame(width: 44, height: 44) }
                .buttonStyle(DocsToolKey())
                .accessibilityLabel(DocsStrings.label("Separate reference grid"))
        }
        .disabled(session.composing || !current)
    }

    private var feedback: some View {
        HStack(spacing: 4) {
            if draft.cell.spreadsheetFormula != nil {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityLabel(DocsStrings.label("Imported formula"))
                    .accessibilityHint("Applying replaces the original Excel expression and its cached result.")
            }
            status.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = buffer.source
                UIAccessibility.post(notification: .announcement, argument: "Copied formula source")
            } label: {
                Image(systemName: "doc.on.doc").frame(width: 44, height: 44)
            }.accessibilityLabel(DocsStrings.label("Copy formula source"))
        }
    }

    private func commandRows(compact: Bool, inlineStatus: Bool) -> some View {
        VStack(spacing: 4) {
            controls.disabled(session.composing || !current)
                .animation(reduce ? nil : .easeOut(duration: 0.16), value: suggestions)
            if compact && inlineStatus {
                HStack(spacing: 6) {
                    referenceTools.labelStyle(.iconOnly).fixedSize()
                    feedback.font(.caption)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) { referenceTools }
                    .fixedSize(horizontal: false, vertical: true)
                    .scrollBounceBehavior(.basedOnSize)
                Divider().opacity(0.6)
                feedback
            }
        }
    }

    private func grip(paneSize: CGSize, origin: CGSize) -> some View {
        VStack(spacing: 4) {
            Capsule().fill(.secondary).frame(width: 26, height: 3)
            Text(draft.address.name).font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
        }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        manualOffset = DocsStyleScope.clamp(
                            CGSize(width: origin.width + value.translation.width,
                                   height: origin.height + value.translation.height),
                            panel: panel, pane: paneSize
                        )
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DocsStrings.label("Move formula panel"))
            .accessibilityValue("Editing " + draft.address.name)
            .accessibilityAction(named: Text(DocsStrings.label("Reset position"))) { manualOffset = nil }
    }

    private func formulaCard(paneSize: CGSize, origin: CGSize, request: Request) -> some View {
        let compact = DocsFormulaPlacement.compactTools(width: paneSize.width, size: typeSize)
        let inlineStatus = DocsFormulaPlacement.inlineFeedback(width: paneSize.width)
        return VStack(spacing: 3) {
            HStack(spacing: 4) {
                Button {
                    if buffer.source != draft.initialSource { discard = true } else { cancel() }
                } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel(DocsStrings.label("Cancel formula")).keyboardShortcut(.cancelAction)
                grip(paneSize: paneSize, origin: origin)
                DocsFormulaField(session: session, navigate: suggestions.isEmpty ? nil : move,
                                 complete: acceptSuggestion, submit: submit)
                    .frame(height: max(40, fieldHeight)).padding(.horizontal, 9)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.11), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                Button(action: apply) {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(canApply ? Color.accentColor : Color.secondary)
                        .frame(width: 44, height: 44)
                }
                    .accessibilityLabel(DocsStrings.label("Apply formula")).disabled(!canApply)
            }
            .layoutPriority(1)
            // Keep the only source field and its responder outside both
            // alternatives. Scroll just the commands on a short keyboard pane.
            ViewThatFits(in: .vertical) {
                commandRows(compact: compact, inlineStatus: inlineStatus).fixedSize(horizontal: false, vertical: true)
                ScrollViewReader { proxy in
                    ScrollView {
                        commandRows(compact: compact, inlineStatus: inlineStatus)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: highlighted) { _, name in
                        if let name { proxy.scrollTo(name, anchor: .center) }
                    }
                }
            }
        }
        .font(.subheadline).padding(.horizontal, 12).padding(.vertical, 5)
        .frame(maxWidth: compact ? 356 : 400)
        .onChange(of: buffer.source) { _, _ in highlighted = nil }
        .onChange(of: buffer.selection) { _, _ in highlighted = nil }
        .modifier(DocsToolSurface())
        .padding(5)
        .onChange(of: current, initial: true) { _, valid in if !valid { session.retired = true } }
        .onChange(of: latest?.error?.rawValue) { _, _ in
            announceErrorIfReady()
        }
        .onChange(of: session.composing || session.dragging) { _, busy in
            if !busy { announceErrorIfReady() }
        }
        .task(id: request) {
            guard !request.dragging else { return }
            let previous = session.preview?.calculation, snapshot = draft
            let work = Task.detached(priority: .userInitiated) {
                DocsFormulaPreview.evaluate(snapshot, source: request.source, closing: request.closing,
                                            previous: previous, locale: request.locale)
            }
            let result = await withTaskCancellationHandler {
                await work.value
            } onCancel: { work.cancel() }
            guard !Task.isCancelled, buffer.source == request.source else { return }
            session.preview = result
        }
        .sheet(isPresented: $fallback) {
            TableFormulaEditor(draft: draft, docs: true, document: $document, startingSource: buffer.source,
                               commit: commit)
        }
        .confirmationDialog(DocsStrings.label("Discard this formula draft?"), isPresented: $discard, titleVisibility: .visible) {
            Button(DocsStrings.label("Discard"), role: .destructive, action: cancel)
            Button(DocsStrings.label("Keep Editing"), role: .cancel) {}
        }
        .alert(DocsStrings.label("Replace Excel formula?"), isPresented: $confirm) {
            Button(DocsStrings.label("Replace"), role: .destructive, action: save)
            Button(DocsStrings.label("Keep Editing"), role: .cancel) {}
        } message: { Text(DocsStrings.label("This replaces the original expression and its cached result.")) }
    }
}
