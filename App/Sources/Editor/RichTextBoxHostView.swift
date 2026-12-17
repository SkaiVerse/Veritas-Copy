import SwiftUI
import UIKit
import DocumentModel

public struct RichTextWordSelectionTrigger: Equatable {
    public let nonce: UUID
    public let localPoint: CGPoint

    public init(nonce: UUID = UUID(), localPoint: CGPoint) {
        self.nonce = nonce
        self.localPoint = localPoint
    }
}

/// The three rich-text line prefixes offered by the canvas text formatting bar.
public enum RichTextListKind: Equatable, Sendable {
    case checklist
    case bullet
    case numbered
}

/// One-shot command that toggles a list prefix on the caret's current line inside a
/// `RichTextBoxHostView`. `nonce` makes each dispatch unique so repeated taps still apply, and
/// `boxID` scopes it to the target text box so a stale command can never hit a later edit.
public struct RichTextListCommand: Equatable {
    public let nonce: UUID
    public let kind: RichTextListKind
    public let boxID: UUID?

    public init(nonce: UUID = UUID(), kind: RichTextListKind, boxID: UUID? = nil) {
        self.nonce = nonce
        self.kind = kind
        self.boxID = boxID
    }
}

/// UIKit UITextView wrapper supporting continuous Word-style line flow across canvas width,
/// automatic virtual keyboard activation, hardware keyboard typing, and rich text formatting.
public struct RichTextBoxHostView: UIViewRepresentable {
    @Binding public var text: String
    @Binding public var fontFamily: String
    @Binding public var fontSize: Double
    @Binding public var isBold: Bool
    @Binding public var isItalic: Bool
    @Binding public var isUnderline: Bool
    @Binding public var textAlignmentRaw: Int
    @Binding public var isRTL: Bool
    @Binding public var narrowMargins: Bool
    @Binding public var color: ColorRGBA
    public let isEditing: Bool
    public let isCentered: Bool
    public let zoom: CGFloat
    public let canvasWidth: Double
    public let displayTextColor: ColorRGBA
    public let showInputAccessoryToolbar: Bool
    public let wordSelectionTrigger: RichTextWordSelectionTrigger?
    public let listCommand: RichTextListCommand?
    public let onMeasuredCanvasHeight: ((Double) -> Void)?
    public let onCommit: () -> Void
    public let onEndEditing: () -> Void

    public init(
        text: Binding<String>,
        fontFamily: Binding<String> = .constant("Inter"),
        fontSize: Binding<Double>,
        isBold: Binding<Bool> = .constant(false),
        isItalic: Binding<Bool> = .constant(false),
        isUnderline: Binding<Bool> = .constant(false),
        textAlignmentRaw: Binding<Int> = .constant(0),
        isRTL: Binding<Bool>,
        narrowMargins: Binding<Bool>,
        color: Binding<ColorRGBA>,
        isEditing: Bool,
        isCentered: Bool = false,
        zoom: CGFloat,
        canvasWidth: Double = 540,
        displayTextColor: ColorRGBA,
        showInputAccessoryToolbar: Bool = false,
        wordSelectionTrigger: RichTextWordSelectionTrigger? = nil,
        listCommand: RichTextListCommand? = nil,
        onMeasuredCanvasHeight: ((Double) -> Void)? = nil,
        onCommit: @escaping () -> Void,
        onEndEditing: @escaping () -> Void
    ) {
        self._text = text
        self._fontFamily = fontFamily
        self._fontSize = fontSize
        self._isBold = isBold
        self._isItalic = isItalic
        self._isUnderline = isUnderline
        self._textAlignmentRaw = textAlignmentRaw
        self._isRTL = isRTL
        self._narrowMargins = narrowMargins
        self._color = color
        self.isEditing = isEditing
        self.isCentered = isCentered
        self.zoom = zoom
        self.canvasWidth = canvasWidth
        self.displayTextColor = displayTextColor
        self.showInputAccessoryToolbar = showInputAccessoryToolbar
        self.wordSelectionTrigger = wordSelectionTrigger
        self.listCommand = listCommand
        self.onMeasuredCanvasHeight = onMeasuredCanvasHeight
        self.onCommit = onCommit
        self.onEndEditing = onEndEditing
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.isScrollEnabled = false
        tv.clipsToBounds = true
        tv.textContainer.widthTracksTextView = true
        tv.textContainer.lineBreakMode = .byWordWrapping
        tv.textContainer.lineFragmentPadding = 0
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.autocorrectionType = .default
        tv.autocapitalizationType = .sentences
        if showInputAccessoryToolbar {
            tv.inputAccessoryView = context.coordinator.buildAccessoryToolbar(for: tv)
        }
        applyProperties(to: tv, coordinator: context.coordinator, forceApply: true)
        return tv
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let maxCanvasScreenW = max(40, CGFloat(canvasWidth) * zoom)
        let targetW = proposal.width.map { min($0, maxCanvasScreenW) } ?? maxCanvasScreenW
        if let fixedH = proposal.height, fixedH > 0, (!isEditing || onMeasuredCanvasHeight == nil) {
            return CGSize(width: targetW, height: fixedH)
        }
        let fitted = uiView.sizeThatFits(CGSize(width: max(36, targetW), height: .greatestFiniteMagnitude))
        return CGSize(width: targetW, height: max(24, fitted.height))
    }

    public func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        applyProperties(to: uiView, coordinator: context.coordinator, forceApply: false)

        if showInputAccessoryToolbar && uiView.inputAccessoryView == nil {
            uiView.inputAccessoryView = context.coordinator.buildAccessoryToolbar(for: uiView)
            if uiView.isFirstResponder {
                uiView.reloadInputViews()
            }
        } else if !showInputAccessoryToolbar && uiView.inputAccessoryView != nil {
            uiView.inputAccessoryView = nil
            if uiView.isFirstResponder {
                uiView.reloadInputViews()
            }
        }

        let pendingTrigger: RichTextWordSelectionTrigger? = {
            guard isEditing,
                  let trigger = wordSelectionTrigger,
                  trigger != context.coordinator.lastWordSelectionTrigger else {
                return nil
            }
            return trigger
        }()

        if isEditing != context.coordinator.lastRequestedEditing {
            context.coordinator.lastRequestedEditing = isEditing
            if isEditing {
                if let pendingTrigger {
                    context.coordinator.lastWordSelectionTrigger = pendingTrigger
                }
                DispatchQueue.main.async { [weak uiView] in
                    guard let uiView, uiView.window != nil else { return }
                    if !uiView.isFirstResponder {
                        _ = uiView.becomeFirstResponder()
                    }
                    if let pendingTrigger {
                        Self.selectWord(at: pendingTrigger.localPoint, in: uiView)
                    }
                }
            } else if uiView.isFirstResponder {
                DispatchQueue.main.async { [weak uiView] in
                    guard let uiView, uiView.isFirstResponder else { return }
                    uiView.resignFirstResponder()
                }
            }
        } else if let pendingTrigger {
            context.coordinator.lastWordSelectionTrigger = pendingTrigger
            DispatchQueue.main.async { [weak uiView] in
                guard let uiView, uiView.window != nil else { return }
                if !uiView.isFirstResponder {
                    _ = uiView.becomeFirstResponder()
                }
                Self.selectWord(at: pendingTrigger.localPoint, in: uiView)
            }
        }

        // One-shot checklist / bullet / numbered toggle from the canvas text formatting bar.
        if let command = listCommand, command != context.coordinator.lastListCommand {
            context.coordinator.lastListCommand = command
            let coordinator = context.coordinator
            DispatchQueue.main.async { [weak uiView] in
                guard let uiView, uiView.window != nil else { return }
                if !uiView.isFirstResponder {
                    _ = uiView.becomeFirstResponder()
                }
                coordinator.applyListCommand(command.kind, to: uiView)
            }
        }
    }

    private static func selectWord(at localPoint: CGPoint, in tv: UITextView) {
        guard let text = tv.text, !text.isEmpty else { return }
        tv.layoutIfNeeded()
        let bounded = CGPoint(
            x: max(2.0, min(max(2.0, tv.bounds.width - 2.0), localPoint.x)),
            y: max(2.0, min(max(2.0, tv.bounds.height - 2.0), localPoint.y))
        )
        let pos = tv.closestPosition(to: bounded) ?? tv.endOfDocument
        if let wordRange = tv.tokenizer.rangeEnclosingPosition(pos, with: .word, inDirection: UITextDirection.storage(.forward)),
           !wordRange.isEmpty {
            tv.selectedTextRange = wordRange
            return
        }
        if let backRange = tv.tokenizer.rangeEnclosingPosition(pos, with: .word, inDirection: UITextDirection.storage(.backward)),
           !backRange.isEmpty {
            tv.selectedTextRange = backRange
            return
        }
        let offset = tv.offset(from: tv.beginningOfDocument, to: pos)
        let nsLen = (text as NSString).length
        tv.selectedRange = NSRange(location: min(max(0, offset), nsLen), length: 0)
    }

    private func resolvedUIFont() -> UIFont {
        let sz = max(4.0, CGFloat(fontSize) * max(zoom, 0.1))
        var baseFont: UIFont
        if fontFamily == "Inter" || fontFamily == "System" {
            baseFont = UIFont.systemFont(ofSize: sz, weight: isBold ? .bold : .regular)
        } else if let direct = UIFont(name: fontFamily, size: sz) {
            baseFont = direct
        } else if let faceName = UIFont.fontNames(forFamilyName: fontFamily).first,
                  let familyFont = UIFont(name: faceName, size: sz) {
            baseFont = familyFont
        } else {
            let desc = UIFontDescriptor(fontAttributes: [.family: fontFamily])
            baseFont = UIFont(descriptor: desc, size: sz)
        }
        var traits: UIFontDescriptor.SymbolicTraits = []
        if isBold { traits.insert(.traitBold) }
        if isItalic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let desc = baseFont.fontDescriptor.withSymbolicTraits(traits) {
            baseFont = UIFont(descriptor: desc, size: sz)
        }
        return baseFont
    }

    /// Typing attributes mirroring `applyProperties`, used when a list prefix is inserted/toggled so
    /// subsequent typing keeps the box's font, color, alignment and underline styling.
    func listTypingAttributes() -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        if isCentered {
            para.alignment = .center
        } else if isRTL {
            para.alignment = .right
        } else {
            switch textAlignmentRaw {
            case 1: para.alignment = .center
            case 2: para.alignment = .right
            default: para.alignment = .left
            }
        }
        para.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        var attrs: [NSAttributedString.Key: Any] = [
            .font: resolvedUIFont(),
            .foregroundColor: UIColor(rgba: displayTextColor),
            .paragraphStyle: para
        ]
        if isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attrs
    }

    private func applyProperties(to tv: UITextView, coordinator: Coordinator, forceApply: Bool) {
        let pad: CGFloat = narrowMargins ? 2 : 6
        tv.textContainerInset = UIEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        tv.isEditable = isEditing
        tv.isSelectable = isEditing
        tv.isUserInteractionEnabled = isEditing
        tv.textColor = UIColor(rgba: displayTextColor)

        if tv.text != text && tv.markedTextRange == nil && !tv.isFirstResponder {
            tv.text = text
        }

        let styleSig = "\(fontFamily)|\(Int((fontSize * 10).rounded()))|\(Int((zoom * 100).rounded()))|\(Int(canvasWidth.rounded()))|\(isBold)|\(isItalic)|\(isUnderline)|\(textAlignmentRaw)|\(isRTL)|\(narrowMargins)|\(displayTextColor.r),\(displayTextColor.g),\(displayTextColor.b),\(String(format: "%.3f", displayTextColor.a))"
        guard forceApply || coordinator.lastStyleSignature != styleSig else { return }
        coordinator.lastStyleSignature = styleSig

        let font = resolvedUIFont()
        tv.font = font
        tv.textColor = UIColor(rgba: displayTextColor)
        tv.tintColor = UIColor.systemBlue

        if isCentered {
            tv.textAlignment = .center
        } else if isRTL {
            tv.textAlignment = .right
        } else {
            switch textAlignmentRaw {
            case 1: tv.textAlignment = .center
            case 2: tv.textAlignment = .right
            default: tv.textAlignment = .left
            }
        }
        tv.semanticContentAttribute = isRTL ? .forceRightToLeft : .forceLeftToRight

        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.alignment = tv.textAlignment
        para.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(rgba: displayTextColor),
            .paragraphStyle: para
        ]
        if isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        tv.typingAttributes = attrs

        if tv.markedTextRange == nil && !(tv.text ?? "").isEmpty {
            let sel = tv.selectedRange
            let m = NSMutableAttributedString(string: tv.text ?? "", attributes: attrs)
            tv.attributedText = m
            let len = (tv.text as NSString?)?.length ?? 0
            let safeLoc = min(sel.location, len)
            let safeLen = min(sel.length, max(0, len - safeLoc))
            tv.selectedRange = NSRange(location: safeLoc, length: safeLen)
        }
    }

    @MainActor
    public final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextBoxHostView
        var lastRequestedEditing: Bool?
        var lastStyleSignature: String = ""
        var lastReportedHeight: Double = 0
        var lastWordSelectionTrigger: RichTextWordSelectionTrigger? = nil
        var lastListCommand: RichTextListCommand? = nil
        private weak var attachedTextView: UITextView?

        init(parent: RichTextBoxHostView) {
            self.parent = parent
        }

        public func textViewDidChange(_ textView: UITextView) {
            let latest = textView.text ?? ""
            let targetWidth = max(40, CGFloat(parent.canvasWidth) * max(parent.zoom, 0.1))
            let fitted = textView.sizeThatFits(CGSize(width: targetWidth, height: .greatestFiniteMagnitude))
            let canvasH = max(36.0, Double(fitted.height / max(parent.zoom, 0.1)) + 8.0)

            DispatchQueue.main.async { [weak self] in
                guard let self, self.parent.isEditing else { return }
                if self.parent.text != latest {
                    self.parent.text = latest
                }
                if abs(self.lastReportedHeight - canvasH) > 3.0 {
                    self.lastReportedHeight = canvasH
                    self.parent.onMeasuredCanvasHeight?(canvasH)
                }
                self.parent.onCommit()
            }
        }

        public func textViewDidEndEditing(_ textView: UITextView) {
            let latest = textView.text ?? ""
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.parent.text != latest {
                    self.parent.text = latest
                }
                self.parent.onCommit()
                self.parent.onEndEditing()
            }
        }

        // MARK: - List Prefix Toggling (checklist / bullet / numbered)

        /// Toggles the checklist / bullet / numbered prefix on the caret's current line, keeping the
        /// caret relative to the typed text. Dispatched from the canvas text formatting bar.
        func applyListCommand(_ kind: RichTextListKind, to tv: UITextView) {
            let text = tv.text ?? ""
            let ns = text as NSString
            let caret: Int = {
                guard let range = tv.selectedTextRange else { return ns.length }
                return tv.offset(from: tv.beginningOfDocument, to: range.start)
            }()
            let clamped = max(0, min(caret, ns.length))
            var lineStart = 0, lineEnd = 0, contentsEnd = 0
            ns.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: clamped, length: 0))
            let lineRange = NSRange(location: lineStart, length: max(0, contentsEnd - lineStart))
            let line = ns.substring(with: lineRange)
            let existing = Self.detectListPrefix(in: line)
            let newPrefix: String
            if existing.kind == kind {
                newPrefix = ""                                   // same list tapped again → toggle off
            } else {
                newPrefix = Self.listPrefix(for: kind, lineStart: lineStart, in: ns)
            }
            let removed = min(existing.length, (line as NSString).length)
            let rest = (line as NSString).substring(from: removed)
            let newLine = newPrefix + rest
            guard newLine != line else { return }

            tv.typingAttributes = parent.listTypingAttributes()
            tv.textStorage.replaceCharacters(in: lineRange, with: newLine)
            let insertedRange = NSRange(location: lineRange.location, length: (newLine as NSString).length)
            if insertedRange.length > 0,
               NSMaxRange(insertedRange) <= tv.textStorage.length {
                tv.textStorage.addAttributes(parent.listTypingAttributes(), range: insertedRange)
            }
            tv.typingAttributes = parent.listTypingAttributes()
            let delta = newPrefix.count - removed
            let newCaret = max(0, min((tv.text as NSString).length, clamped + delta))
            tv.selectedRange = NSRange(location: newCaret, length: 0)
            parent.text = tv.text ?? ""
            parent.onCommit()
        }

        /// Detects a leading checklist / bullet / numbered prefix on a single line.
        static func detectListPrefix(in line: String) -> (kind: RichTextListKind?, length: Int) {
            let ns = line as NSString
            for variant in ["☐ ", "☐", "[ ] ", "[x] ", "▢ "] where ns.hasPrefix(variant) {
                return (.checklist, variant.count)
            }
            for variant in ["• ", "•", "- ", "* ", "· ", "◦ ", "○ "] where ns.hasPrefix(variant) {
                return (.bullet, variant.count)
            }
            var idx = 0
            while idx < ns.length {
                let ch = ns.character(at: idx)
                if ch >= 48 && ch <= 57 { idx += 1 } else { break }
            }
            if idx > 0 {
                let suffix = ns.substring(from: idx)
                if suffix.hasPrefix(". ") { return (.numbered, idx + 2) }
                if suffix.hasPrefix(".") { return (.numbered, idx + 1) }
            }
            return (nil, 0)
        }

        /// The prefix to insert for `kind`; numbered lists continue the run of preceding numbered lines.
        static func listPrefix(for kind: RichTextListKind, lineStart: Int, in ns: NSString) -> String {
            switch kind {
            case .checklist: return "☐ "
            case .bullet: return "• "
            case .numbered: return numberedPrefix(lineStart: lineStart, in: ns)
            }
        }

        private static func numberedPrefix(lineStart: Int, in ns: NSString) -> String {
            var count = 0
            var cursor = lineStart
            while cursor > 0, count < 999 {
                var start = 0, end = 0, prevContentsEnd = 0
                ns.getLineStart(&start, end: &end, contentsEnd: &prevContentsEnd, for: NSRange(location: cursor - 1, length: 0))
                let prevLine = ns.substring(with: NSRange(location: start, length: max(0, prevContentsEnd - start)))
                if detectListPrefix(in: prevLine).kind == .numbered {
                    count += 1
                    cursor = start
                } else {
                    break
                }
            }
            return "\(count + 1). "
        }

        func buildAccessoryToolbar(for textView: UITextView) -> UIView {
            self.attachedTextView = textView
            let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 46))
            toolbar.autoresizingMask = .flexibleWidth

            let smaller = UIBarButtonItem(title: "A-", style: .plain, target: self, action: #selector(decreaseFont))
            let larger = UIBarButtonItem(title: "A+", style: .plain, target: self, action: #selector(increaseFont))
            let bold = UIBarButtonItem(title: "B", style: .plain, target: self, action: #selector(toggleBold))
            let italic = UIBarButtonItem(title: "I", style: .plain, target: self, action: #selector(toggleItalic))
            let underline = UIBarButtonItem(title: "U", style: .plain, target: self, action: #selector(toggleUnderline))
            let bullet = UIBarButtonItem(image: UIImage(systemName: "list.bullet"), style: .plain, target: self, action: #selector(insertBullet))
            let check = UIBarButtonItem(image: UIImage(systemName: "checkmark.circle"), style: .plain, target: self, action: #selector(insertChecklist))
            let rtl = UIBarButtonItem(title: "RTL", style: .plain, target: self, action: #selector(toggleRTL))
            let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
            let done = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(doneTapped))

            toolbar.items = [smaller, larger, bold, italic, underline, bullet, check, rtl, flex, done]
            return toolbar
        }

        @objc private func decreaseFont() {
            parent.fontSize = max(9.0, parent.fontSize - 2.0)
            parent.onCommit()
        }

        @objc private func increaseFont() {
            parent.fontSize = min(72.0, parent.fontSize + 2.0)
            parent.onCommit()
        }

        @objc private func toggleBold() {
            parent.isBold.toggle()
            parent.onCommit()
        }

        @objc private func toggleItalic() {
            parent.isItalic.toggle()
            parent.onCommit()
        }

        @objc private func toggleUnderline() {
            parent.isUnderline.toggle()
            parent.onCommit()
        }

        @objc private func insertBullet() {
            appendPrefixToCurrentLine("• ")
        }

        @objc private func insertChecklist() {
            appendPrefixToCurrentLine("☐ ")
        }

        private func appendPrefixToCurrentLine(_ prefix: String) {
            if parent.text.isEmpty || parent.text.hasSuffix("\n") {
                parent.text += prefix
            } else {
                parent.text += "\n\(prefix)"
            }
            attachedTextView?.text = parent.text
            parent.onCommit()
        }

        @objc private func toggleRTL() {
            parent.isRTL.toggle()
            parent.onCommit()
        }

        @objc private func doneTapped() {
            if attachedTextView?.isFirstResponder == true {
                attachedTextView?.resignFirstResponder()
                return
            }
            parent.onCommit()
            parent.onEndEditing()
        }
    }
}
