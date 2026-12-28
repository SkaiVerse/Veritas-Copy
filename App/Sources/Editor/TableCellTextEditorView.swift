import SwiftUI
import UIKit
import DocumentModel

public enum VeritasTableNavAction: Equatable, Sendable {
    case tab
    case backtab
    case enter
    case escape
}

public enum VeritasTableNavigationHelper {
    /// Applies Tab / Shift+Tab / Enter / Escape cell navigation for both Canvas and Text Document tables.
    public static func navigate(
        action: VeritasTableNavAction,
        tableID: UUID,
        row: Int,
        col: Int,
        rows: Int,
        columns: Int,
        appendRow: () -> Void,
        updateSelection: (VeritasTableCellSelection?) -> Void
    ) {
        let safeRows = max(1, rows)
        let safeCols = max(1, columns)
        let safeRow = max(0, min(safeRows - 1, row))
        let safeCol = max(0, min(safeCols - 1, col))

        switch action {
        case .escape:
            updateSelection(nil)

        case .tab:
            if safeCol + 1 < safeCols {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRow, col: safeCol + 1))
            } else if safeRow + 1 < safeRows {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRow + 1, col: 0))
            } else {
                appendRow()
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRows, col: 0))
            }

        case .backtab:
            if safeCol > 0 {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRow, col: safeCol - 1))
            } else if safeRow > 0 {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRow - 1, col: safeCols - 1))
            } else {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: 0, col: 0))
            }

        case .enter:
            if safeRow + 1 < safeRows {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRow + 1, col: safeCol))
            } else if safeCol + 1 < safeCols {
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: 0, col: safeCol + 1))
            } else {
                appendRow()
                updateSelection(VeritasTableCellSelection(tableID: tableID, row: safeRows, col: safeCol))
            }
        }
    }
}

/// UIKit-backed table cell editor supporting reliable iPadOS keyboard navigation
/// (`Tab`, `Shift+Tab`, `Enter`, `Shift/Option+Enter` literal newline, and `Escape`).
public struct TableCellTextEditorView: UIViewRepresentable {
    @Binding public var text: String
    public var fontSize: CGFloat
    public var isBold: Bool
    public var isItalic: Bool = false
    public var isUnderline: Bool = false
    public var isStrikethrough: Bool = false
    public var textColor: UIColor
    public var textAlignment: NSTextAlignment
    public var horizontalInset: CGFloat = 6
    public var verticalInset: CGFloat = 4
    /// Docs can apply a command between keystrokes without resigning first responder.
    let undoGroup: Int
    let docsInput: Bool
    private let docsTypeface: UIFont?
    public var cellLabel: String
    public var isCurrent: () -> Bool
    public var onPasteFormula: (() -> Void)?
    public var onStartFormula: (() -> Void)?
    public var onBeginFirstEdit: (() -> Void)? = nil
    public var onCommit: (() -> Void)? = nil
    private let cellSlashVisible: Bool?
    public var onCellSlashState: ((DocsCellSlashState?) -> Void)? = nil
    public var onCellSlashMove: ((Int) -> Void)? = nil
    public var onCellSlashConfirm: (() -> Void)? = nil
    public var onCellSlashDismiss: (() -> Void)? = nil
    public var onNavigate: (VeritasTableNavAction) -> Void

    public init(
        text: Binding<String>,
        fontSize: CGFloat,
        isBold: Bool,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false,
        textColor: UIColor,
        textAlignment: NSTextAlignment,
        horizontalInset: CGFloat = 6,
        verticalInset: CGFloat = 4,
        cellLabel: String = "Table cell",
        undoGroup: Int = 0,
        docsInput: Bool = false,
        docsTypeface: UIFont? = nil,
        isCurrent: @escaping () -> Bool = { true },
        onPasteFormula: (() -> Void)? = nil,
        onStartFormula: (() -> Void)? = nil,
        onBeginFirstEdit: (() -> Void)? = nil,
        onCommit: (() -> Void)? = nil,
        cellSlashVisible: Bool? = nil,
        onCellSlashState: ((DocsCellSlashState?) -> Void)? = nil,
        onCellSlashMove: ((Int) -> Void)? = nil,
        onCellSlashConfirm: (() -> Void)? = nil,
        onCellSlashDismiss: (() -> Void)? = nil,
        onNavigate: @escaping (VeritasTableNavAction) -> Void
    ) {
        self._text = text
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.textColor = textColor
        self.textAlignment = textAlignment
        self.horizontalInset = horizontalInset
        self.verticalInset = verticalInset
        self.cellLabel = cellLabel
        self.undoGroup = undoGroup
        self.docsInput = docsInput
        self.docsTypeface = docsInput ? docsTypeface : nil
        self.isCurrent = isCurrent
        self.onPasteFormula = onPasteFormula
        self.onStartFormula = onStartFormula
        self.onBeginFirstEdit = onBeginFirstEdit
        self.onCommit = onCommit
        self.cellSlashVisible = docsInput ? cellSlashVisible : nil
        self.onCellSlashState = docsInput ? onCellSlashState : nil
        self.onCellSlashMove = docsInput ? onCellSlashMove : nil
        self.onCellSlashConfirm = docsInput ? onCellSlashConfirm : nil
        self.onCellSlashDismiss = docsInput ? onCellSlashDismiss : nil
        self.onNavigate = onNavigate
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeUIView(context: Context) -> TableCellUITextView {
        let tv = TableCellUITextView()
        tv.delegate = context.coordinator
        tv.accessibilityLabel = cellLabel
        tv.isCurrentEditor = isCurrent
        tv.docsInput = docsInput
        tv.startDocsFormula = docsInput ? onStartFormula : nil
        tv.onCellSlashMove = docsInput ? onCellSlashMove : nil
        tv.onCellSlashConfirm = docsInput ? onCellSlashConfirm : nil
        tv.onCellSlashDismiss = docsInput ? onCellSlashDismiss : nil
        tv.onPasteFormula = onPasteFormula
        tv.backgroundColor = .clear
        tv.textContainer.lineFragmentPadding = 0
        tv.showsVerticalScrollIndicator = false
        tv.showsHorizontalScrollIndicator = false
        tv.bounces = false
        tv.autocorrectionType = .default
        tv.returnKeyType = .default
        tv.onNavCommand = { [weak coordinator = context.coordinator, weak tv] action in
            guard let tv else { return }
            coordinator?.handleNavigation(action, from: tv)
        }
        applyStyling(to: tv, rewriteStorage: true)
        if tv.text != text {
            tv.attributedText = buildAttributedText(text)
        }
        // Park the caret at the *end* of a pre-filled cell immediately, before the async
        // first-responder hop. Otherwise a keystroke that lands between focus and that hop is
        // inserted at offset 0 and the rest of the word is typed in front of it.
        if !text.isEmpty, tv.selectedRange.location == 0 {
            tv.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        context.coordinator.lastKnownText = text
        return tv
    }

    public func updateUIView(_ uiView: TableCellUITextView, context: Context) {
        context.coordinator.parent = self
        uiView.accessibilityLabel = cellLabel
        uiView.isCurrentEditor = isCurrent
        uiView.docsInput = docsInput
        uiView.startDocsFormula = docsInput ? onStartFormula : nil
        uiView.onCellSlashMove = docsInput ? onCellSlashMove : nil
        uiView.onCellSlashConfirm = docsInput ? onCellSlashConfirm : nil
        uiView.onCellSlashDismiss = docsInput ? onCellSlashDismiss : nil
        if cellSlashVisible == false && uiView.hasActiveCellSlash { uiView.dismissCellToken() }
        uiView.onPasteFormula = onPasteFormula
        uiView.onNavCommand = { [weak coordinator = context.coordinator, weak uiView] action in
            guard let uiView else { return }
            coordinator?.handleNavigation(action, from: uiView)
        }

        // A re-entrant pass while a local keystroke is committing (the first-edit undo push can
        // pump SwiftUI before the binding write lands) must never rewrite storage/attributes or
        // move the caret: while committing, the live text view is the source of truth. This guard
        // runs *before* `applyStyling` so a mid-keystroke restyle can never reset the caret either.
        let coordinator = context.coordinator
        guard !coordinator.isCommittingLocalChange else { return }

        // While this cell is the *live* editor (first responder, or mid-autocorrection) the text
        // view is the single source of truth. Reloading its storage — `attributedText = …` or the
        // `textColor` / `textAlignment` convenience setters — makes UIKit reset the selection to
        // offset 0, and every following keystroke is then inserted *before* the previous one
        // ("Formula" → "OrmulaF"). So in that state only caret-safe properties are synced.
        let isLiveEditing = uiView.isFirstResponder || uiView.markedTextRange != nil
        applyStyling(to: uiView, rewriteStorage: !isLiveEditing)

        // Prefer the coordinator's own last-committed value so a self-originated keystroke is never
        // mistaken for an external mutation (which would rewrite text storage and reset the caret).
        let committed = coordinator.lastKnownText ?? uiView.text ?? ""
        if !isLiveEditing {
            if (uiView.text ?? "") != text {
                // Capture the caret before the rewrite so a background/external update never
                // leaves a non-empty cell parked at offset 0.
                let captured = capturedSelection(in: uiView)
                coordinator.isApplyingProgrammaticText = true
                uiView.attributedText = buildAttributedText(text)
                coordinator.isApplyingProgrammaticText = false
                coordinator.lastKnownText = text
                restoreSelection(start: captured.start, end: captured.end, in: uiView)
            }
        } else if text != committed, uiView.markedTextRange == nil {
            // Genuine external mutation while editing (e.g. Split View / programmatic edit): apply
            // it but keep the exact caret/selection instead of clamping to 0. A caret that was
            // parked at the end follows the new end of the text.
            let captured = capturedSelection(in: uiView)
            let wasAtEnd = captured.start == captured.end
                && captured.start == (uiView.text as NSString).length
            coordinator.isApplyingProgrammaticText = true
            uiView.attributedText = buildAttributedText(text)
            coordinator.isApplyingProgrammaticText = false
            coordinator.lastKnownText = text
            if wasAtEnd {
                let end = (text as NSString).length
                restoreSelection(start: end, end: end, in: uiView)
            } else {
                restoreSelection(start: captured.start, end: captured.end, in: uiView)
            }
        }

        if !context.coordinator.didRequestInitialFocus, uiView.window != nil, !uiView.isFirstResponder {
            context.coordinator.didRequestInitialFocus = true
            DispatchQueue.main.async {
                guard uiView.isCurrentEditor(), uiView.window != nil, !uiView.isFirstResponder else { return }
                uiView.becomeFirstResponder()
                let end = uiView.endOfDocument
                uiView.selectedTextRange = uiView.textRange(from: end, to: end)
            }
        }
    }

    /// Captures the caret/selection offsets before an `attributedText` rewrite. A `nil`
    /// `selectedTextRange` (e.g. a just-created, not-yet-focused field) falls back to the *end* of
    /// the text — never offset 0 — so a non-empty cell is never parked at the start.
    private func capturedSelection(in tv: TableCellUITextView) -> (start: Int, end: Int) {
        let length = (tv.text as NSString).length
        guard let selection = tv.selectedTextRange else { return (length, length) }
        let start = tv.offset(from: tv.beginningOfDocument, to: selection.start)
        let end = tv.offset(from: tv.beginningOfDocument, to: selection.end)
        return (start, end)
    }

    /// Restores a captured caret/selection after a programmatic `attributedText` rewrite without
    /// ever collapsing it to offset 0. Offsets are captured before the rewrite because replacing
    /// `attributedText` invalidates any previously-held `UITextRange` instances.
    private func restoreSelection(start: Int, end: Int, in tv: TableCellUITextView) {
        let length = (tv.text as NSString).length
        let safeStart = max(0, min(start, length))
        let safeEnd = max(safeStart, min(end, length))
        if let s = tv.position(from: tv.beginningOfDocument, offset: safeStart),
           let e = tv.position(from: tv.beginningOfDocument, offset: safeEnd) {
            tv.selectedTextRange = tv.textRange(from: s, to: e)
        } else {
            tv.selectedRange = NSRange(location: safeStart, length: 0)
        }
    }

    private func resolvedUIFont() -> UIFont {
        if let docsTypeface { return docsTypeface }
        let weight: UIFont.Weight = isBold ? .bold : .regular
        let base = UIFont.systemFont(ofSize: max(10, fontSize), weight: weight)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if isBold { traits.insert(.traitBold) }
        if isItalic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let desc = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: desc, size: max(10, fontSize))
        }
        return base
    }

    private func styleAttributes() -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.alignment = textAlignment
        var attrs: [NSAttributedString.Key: Any] = [
            .font: resolvedUIFont(),
            .foregroundColor: textColor,
            .paragraphStyle: para
        ]
        if isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if isStrikethrough {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return attrs
    }

    private func buildAttributedText(_ value: String) -> NSAttributedString {
        NSAttributedString(string: value, attributes: styleAttributes())
    }

    /// - Parameter rewriteStorage: pass `false` while this cell is the live editor. When `false`
    ///   an existing style change is applied *in place* (`textStorage.setAttributes`), which never
    ///   moves the caret or cancels marked text. Re-assigning `attributedText` (or the `textColor` /
    ///   `textAlignment` convenience setters) reloads the storage and resets the caret to offset 0.
    private func applyStyling(to tv: TableCellUITextView, rewriteStorage: Bool) {
        let insets = UIEdgeInsets(
            top: verticalInset,
            left: horizontalInset,
            bottom: verticalInset,
            right: horizontalInset
        )
        if tv.textContainerInset != insets {
            tv.textContainerInset = insets
        }
        // Nothing about the cell's styling changed: leave the live text view completely untouched.
        // (Touching `typingAttributes`/`attributedText` on every SwiftUI pass is exactly what used
        // to reset a mid-typing caret.)
        let styleKey = (docsTypeface?.fontName ?? "") + "\(Int((max(10, fontSize) * 10).rounded()))|\(isBold)|\(isItalic)|\(isUnderline)|\(isStrikethrough)|\(textAlignment.rawValue)|\(textColor.description)"
        guard tv.lastAppliedStyleKey != styleKey else { return }
        // A style change that lands mid-autocorrection is retried after the marked text commits:
        // touching the storage (or `typingAttributes`) during composition cancels it.
        if tv.markedTextRange != nil { return }
        tv.lastAppliedStyleKey = styleKey
        let attrs = styleAttributes()
        tv.typingAttributes = attrs
        if rewriteStorage, !tv.isFirstResponder {
            let captured = capturedSelection(in: tv)
            tv.attributedText = buildAttributedText(tv.text ?? "")
            restoreSelection(start: captured.start, end: captured.end, in: tv)
        } else if tv.textStorage.length > 0 {
            // Attribute-only edit: the caret, selection and marked text are all preserved.
            let full = NSRange(location: 0, length: tv.textStorage.length)
            tv.textStorage.beginEditing()
            tv.textStorage.setAttributes(attrs, range: full)
            tv.textStorage.endEditing()
        }
    }

    public final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TableCellTextEditorView {
            didSet {
                if oldValue.undoGroup != parent.undoGroup { didPushUndoForSession = false }
            }
        }
        var isEditing = false
        var didRequestInitialFocus = false
        /// The last text value this editor itself committed/observed, used to distinguish a
        /// self-originated keystroke from a genuine external mutation during `updateUIView`.
        var lastKnownText: String?
        /// True while `attributedText` is being replaced programmatically, so programmatic edits
        /// re-entering the delegate are ignored.
        var isApplyingProgrammaticText = false
        /// True while a local keystroke is being written to the binding. A re-entrant
        /// `updateUIView` (e.g. triggered synchronously by the first-edit undo push) must not
        /// rewrite the text storage or move the caret while this editor is the source of truth.
        var isCommittingLocalChange = false
        private var didPushUndoForSession = false
        private var didTriggerNavigation = false

        init(_ parent: TableCellTextEditorView) {
            self.parent = parent
        }

        public func textViewDidBeginEditing(_ textView: UITextView) {
            isEditing = true
            didPushUndoForSession = false
        }

        public func textViewDidChange(_ textView: UITextView) {
            guard parent.isCurrent() else { return }
            if isApplyingProgrammaticText {
                // A programmatic `attributedText` rewrite must not clobber the value this editor
                // last committed; `updateUIView` re-assigns `lastKnownText` after the rewrite.
                return
            }
            let latest = textView.text ?? ""
            // Record the self-originated value before the undo push / binding write, so an async
            // next-tick `updateUIView` pass sees `text == lastKnownText` and skips rewriting.
            lastKnownText = latest
            guard latest != parent.text else { return }
            isCommittingLocalChange = true
            defer { isCommittingLocalChange = false }
            if !didPushUndoForSession {
                didPushUndoForSession = true
                parent.onBeginFirstEdit?()
            }
            parent.text = latest
            if parent.docsInput, let handler = parent.onCellSlashState {
                let tv = textView as? TableCellUITextView
                var state = DocsCellSlashState.detect(
                    latest as NSString,
                    selection: textView.selectedRange,
                    marked: textView.markedTextRange != nil,
                    readOnly: false
                )
                if let location = tv?.literalSlash, state?.slashLocation == location { state = nil }
                tv?.activeSlashLocation = state?.slashLocation
                tv?.hasActiveCellSlash = (state != nil)
                handler(state)
            }
        }

        public func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText replacement: String
        ) -> Bool {
            guard parent.isCurrent() else { return false }
            guard let tv = textView as? TableCellUITextView else { return true }
            if parent.docsInput && (tv.markedTextRange != nil || tv.isPastingText) { return true }
            if let token = tv.literalSlash, range.location <= token { tv.literalSlash = nil }
            if replacement == "=", !tv.isPastingText, tv.text.isEmpty,
               range.location == 0, range.length == 0, let start = parent.onStartFormula {
                start()
                return false
            }
            if tv.isInsertingLiteralNewline { return true }
            if replacement == "\t" {
                let action: VeritasTableNavAction = tv.activeKeyModifiers.contains(.shift) ? .backtab : .tab
                handleNavigation(action, from: tv)
                return false
            }
            if replacement == "\n" || replacement == "\r" {
                if tv.activeKeyModifiers.contains(.shift) || tv.activeKeyModifiers.contains(.alternate) {
                    return true
                }
                if parent.docsInput && tv.hasActiveCellSlash {
                    parent.onCellSlashConfirm?()
                    return false
                }
                handleNavigation(.enter, from: tv)
                return false
            }
            return true
        }

        public func textViewDidEndEditing(_ textView: UITextView) {
            isEditing = false
            guard parent.isCurrent() else { return }
            let latest = textView.text ?? ""
            lastKnownText = latest
            if latest != parent.text {
                if !didPushUndoForSession {
                    didPushUndoForSession = true
                    parent.onBeginFirstEdit?()
                }
                parent.text = latest
            }
            didPushUndoForSession = false
            if parent.docsInput {
                (textView as? TableCellUITextView)?.hasActiveCellSlash = false
                parent.onCellSlashState?(nil)
            }
            parent.onCommit?()
        }

        func handleNavigation(_ action: VeritasTableNavAction, from textView: UITextView) {
            guard parent.isCurrent(), !didTriggerNavigation else { return }
            didTriggerNavigation = true
            DispatchQueue.main.async { [weak self] in self?.didTriggerNavigation = false }
            let latest = textView.text ?? ""
            lastKnownText = latest
            if latest != parent.text {
                if !didPushUndoForSession {
                    didPushUndoForSession = true
                    parent.onBeginFirstEdit?()
                }
                parent.text = latest
            }
            parent.onCommit?()
            if action == .escape {
                textView.resignFirstResponder()
            }
            parent.onNavigate(action)
        }
    }
}

public final class TableCellUITextView: UITextView {
    var docsInput = false
    var hasActiveCellSlash = false
    fileprivate var literalSlash: Int?
    fileprivate var activeSlashLocation: Int?
    fileprivate func dismissCellToken() {
        literalSlash = activeSlashLocation
        hasActiveCellSlash = false
    }
    var onCellSlashMove: ((Int) -> Void)?
    var onCellSlashConfirm: (() -> Void)?
    var onCellSlashDismiss: (() -> Void)?
    private var composing: Bool { docsInput && markedTextRange != nil }
    fileprivate var isCurrentEditor: () -> Bool = { true }
    var onNavCommand: ((VeritasTableNavAction) -> Void)?
    var activeKeyModifiers: UIKeyModifierFlags = []
    var isInsertingLiteralNewline = false
    fileprivate var isPastingText = false
    fileprivate var onPasteFormula: (() -> Void)?
    fileprivate var startDocsFormula: (() -> Void)?

    // UIKeyInput can deliver a committed keystroke directly. Intercept the
    // standalone trigger before UIKit edits storage or schedules typing undo.
    public override func insertText(_ text: String) {
        if docsInput, text == "=", !isPastingText, !composing, textStorage.length == 0,
           selectedRange == NSRange(location: 0, length: 0), let startDocsFormula {
            if isCurrentEditor() { startDocsFormula() }
            return
        }
        super.insertText(text)
    }

    public override func paste(_ sender: Any?) {
        guard isCurrentEditor() else { return }
        if VeritasTableRangeHelper.hasFormulaCopy, let onPasteFormula {
            onPasteFormula()
            return
        }
        isPastingText = true
        defer { isPastingText = false }
        super.paste(sender)
    }
    var lastAppliedStyleKey: String = ""

    private lazy var navKeyCommands: [UIKeyCommand] = {
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTabKey))
        let backtab = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(handleBacktabKey))
        let ret = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleEnterKey))
        let shiftRet = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(handleLiteralNewlineKey))
        let optRet = UIKeyCommand(input: "\r", modifierFlags: .alternate, action: #selector(handleLiteralNewlineKey))
        let esc = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleEscapeKey))
        tab.discoverabilityTitle = "Next cell"
        backtab.discoverabilityTitle = "Previous cell"
        ret.discoverabilityTitle = "Next row"
        shiftRet.discoverabilityTitle = "New line in cell"
        esc.discoverabilityTitle = "Finish editing cell"
        let cmds = [tab, backtab, ret, shiftRet, optRet, esc]
        for cmd in cmds {
            cmd.wantsPriorityOverSystemBehavior = true
        }
        return cmds
    }()

    private lazy var slashKeyCommands: [UIKeyCommand] = {
        let up = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleSlashUpKey))
        let down = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleSlashDownKey))
        let ret = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleSlashConfirmKey))
        let esc = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleSlashDismissKey))
        for cmd in [up, down, ret, esc] { cmd.wantsPriorityOverSystemBehavior = true }
        return [up, down, ret, esc]
    }()

    public override var keyCommands: [UIKeyCommand]? {
        if composing { return super.keyCommands }
        if docsInput && hasActiveCellSlash { return slashKeyCommands }
        return navKeyCommands
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !isFirstResponder else { return }
        // Place the caret at the end *synchronously* too: `becomeFirstResponder()` below hops a
        // runloop turn, and a keystroke that arrives in that window would otherwise be inserted at
        // offset 0 in front of the existing cell text.
        let initialEnd = endOfDocument
        selectedTextRange = textRange(from: initialEnd, to: initialEnd)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrentEditor(), self.window != nil, !self.isFirstResponder else { return }
            self.becomeFirstResponder()
            let end = self.endOfDocument
            self.selectedTextRange = self.textRange(from: end, to: end)
        }
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            if let flags = press.key?.modifierFlags {
                activeKeyModifiers.formUnion(flags)
            }
        }
        super.pressesBegan(presses, with: event)
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesEnded(presses, with: event)
        recomputeModifiers(from: event)
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesCancelled(presses, with: event)
        recomputeModifiers(from: event)
    }

    private func recomputeModifiers(from event: UIPressesEvent?) {
        var remaining: UIKeyModifierFlags = []
        for press in event?.allPresses ?? [] where press.phase != .ended && press.phase != .cancelled {
            if let flags = press.key?.modifierFlags {
                remaining.formUnion(flags)
            }
        }
        activeKeyModifiers = remaining
    }

    private var acceptsDeliveredKey: Bool {
        !docsInput || (window != nil && isFirstResponder && isCurrentEditor() && !composing)
    }

    @objc private func handleTabKey() {
        guard acceptsDeliveredKey else { return }
        onNavCommand?(.tab)
    }

    @objc private func handleBacktabKey() {
        guard acceptsDeliveredKey else { return }
        onNavCommand?(.backtab)
    }

    @objc private func handleEnterKey() {
        guard acceptsDeliveredKey else { return }
        onNavCommand?(.enter)
    }

    @objc private func handleEscapeKey() {
        guard acceptsDeliveredKey else { return }
        onNavCommand?(.escape)
    }

    @objc private func handleLiteralNewlineKey() {
        guard acceptsDeliveredKey else { return }
        isInsertingLiteralNewline = true
        insertText("\n")
        isInsertingLiteralNewline = false
    }

    @objc private func handleSlashUpKey() {
        guard docsInput && hasActiveCellSlash && acceptsDeliveredKey else { return }
        onCellSlashMove?(-1)
    }

    @objc private func handleSlashDownKey() {
        guard docsInput && hasActiveCellSlash && acceptsDeliveredKey else { return }
        onCellSlashMove?(1)
    }

    @objc private func handleSlashConfirmKey() {
        guard docsInput && hasActiveCellSlash && acceptsDeliveredKey else { return }
        onCellSlashConfirm?()
    }

    @objc private func handleSlashDismissKey() {
        guard docsInput && hasActiveCellSlash && acceptsDeliveredKey else { return }
        dismissCellToken()
        onCellSlashDismiss?()
    }
}
