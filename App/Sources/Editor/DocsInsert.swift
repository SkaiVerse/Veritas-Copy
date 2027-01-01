import SwiftUI
import UIKit
import DocumentModel

public struct TextDocSlashState: Equatable {
    public let slashLocation: Int
    public let matchLength: Int
    public let query: String
    public let caretRect: CGRect
}

public struct TextDocSlashOption: Identifiable {
    public enum Kind: Equatable, CaseIterable {
        case text, heading1, heading2, heading3, heading4, todoList, bulletList, numberedList, divider, monospaced, table, image, link, audio, calculator
        case file, imageFile, sketch, scan, excerpt, page, toggle, task, template, code, equation, pageBreak, widePage, whiteboard
        case collection, gallery, kanban, manage, customTable
        case bold, italic, underline, strike, callout, clear, yellow, mint, unmark
        case blue, red, green, serif, sans, larger, smaller, focus, date, today, card, group
    }
    public let id: String
    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let badge: String
    public let section: String
    public let keywords: String
    var dimensions: TableDimensions? = nil

    static let boardOptions = Self(id: "board-options", kind: .whiteboard, title: "Whiteboard Options",
        subtitle: "Name a new board or link an existing one", badge: "rectangle.stack.badge.plus",
        section: "Structure & content", keywords: "whiteboard board link existing embed drawing")
    static let cameraPhoto = Self(id: "camera-photo", kind: .image, title: "Camera",
        subtitle: "Take a photo for this Doc", badge: "camera", section: "Insert & Tools", keywords: "camera photo capture")

    static let allOptions: [TextDocSlashOption] = [
        TextDocSlashOption(id: "text", kind: .text, title: "Text", subtitle: "Plain paragraph writing", badge: "T", section: "Basic blocks", keywords: "text body paragraph plain"),
        TextDocSlashOption(id: "h1", kind: .heading1, title: "Heading 1", subtitle: "Big section heading", badge: "H1", section: "Basic blocks", keywords: "heading 1 h1 title header"),
        TextDocSlashOption(id: "h2", kind: .heading2, title: "Heading 2", subtitle: "Medium section heading", badge: "H2", section: "Basic blocks", keywords: "heading 2 h2 section"),
        TextDocSlashOption(id: "h3", kind: .heading3, title: "Heading 3", subtitle: "Small section heading", badge: "H3", section: "Basic blocks", keywords: "heading 3 h3 subheading"),
        TextDocSlashOption(id: "h4", kind: .heading4, title: "Heading 4", subtitle: "Compact minor heading", badge: "H4", section: "Basic blocks", keywords: "heading 4 h4 small"),
        TextDocSlashOption(id: "todo", kind: .todoList, title: "To-do list", subtitle: "Interactive checklist items", badge: "checklist", section: "Basic blocks", keywords: "todo checklist checkbox"),
        TextDocSlashOption(id: "bullet", kind: .bulletList, title: "Bulleted list", subtitle: "Simple bulleted list", badge: "list.bullet", section: "Basic blocks", keywords: "bullet list unordered"),
        TextDocSlashOption(id: "number", kind: .numberedList, title: "Numbered list", subtitle: "Ordered numbered steps", badge: "list.number", section: "Basic blocks", keywords: "numbered list ordered"),
        TextDocSlashOption(id: "divider", kind: .divider, title: "Divider", subtitle: "Visual horizontal separator", badge: "minus", section: "Basic blocks", keywords: "divider line hr separator rule"),
        TextDocSlashOption(id: "mono", kind: .monospaced, title: "Monospaced", subtitle: "Inline fixed-width code span", badge: "chevron.left.forwardslash.chevron.right", section: "Basic blocks", keywords: "mono monospace fixed width inline code"),
        TextDocSlashOption(id: "table", kind: .table, title: "Table", subtitle: "3 × 3, custom size or Excel worksheet", badge: "tablecells", section: "Insert & Tools", keywords: "table grid cells excel xlsx"),
        TextDocSlashOption(id: "image", kind: .image, title: "Photo Library", subtitle: "Add movable & text-wrapping photo", badge: "photo", section: "Insert & Tools", keywords: "image photo picture wrap"),
        TextDocSlashOption(id: "link", kind: .link, title: "Link", subtitle: "Insert clickable URL link", badge: "link", section: "Insert & Tools", keywords: "link url web hyperlink"),
        TextDocSlashOption(id: "audio", kind: .audio, title: "Record Audio", subtitle: "Record synced voice/lecture audio", badge: "mic", section: "Insert & Tools", keywords: "audio mic voice record"),
        TextDocSlashOption(id: "calc", kind: .calculator, title: "Calculator", subtitle: "Open floating +/- calculator", badge: "plus.forwardslash.minus", section: "Insert & Tools", keywords: "calculator math"),
        TextDocSlashOption(id: "customTable", kind: .customTable, title: "Custom Table", subtitle: "Select a grid size or import a worksheet", badge: "tablecells.badge.ellipsis", section: "Insert & Tools", keywords: "custom size spreadsheet"),
        TextDocSlashOption(id: "file", kind: .file, title: "Attach File", subtitle: "Attach a PDF or any file", badge: "paperclip", section: "Insert & Tools", keywords: "file attach attachment pdf document"),
        TextDocSlashOption(id: "imageFile", kind: .imageFile, title: "Choose Image File", subtitle: "Import an image from Files", badge: "folder", section: "Insert & Tools", keywords: "imagefile picture png jpeg"),
        TextDocSlashOption(id: "sketch", kind: .sketch, title: "Sketch", subtitle: "Create a bounded single-page sketch", badge: "scribble", section: "Structure & content", keywords: "sketch draw doodle ink"),
        TextDocSlashOption(id: "scan", kind: .scan, title: "Scan Document", subtitle: "Capture pages with the camera", badge: "doc.viewfinder", section: "Insert & Tools", keywords: "scan camera"),
        TextDocSlashOption(id: "excerpt", kind: .excerpt, title: "Paste Linked Excerpt", subtitle: "Keep the link to the source note", badge: "doc.on.clipboard", section: "Insert & Tools", keywords: "excerpt clipboard paste"),
        TextDocSlashOption(id: "page", kind: .page, title: "Page", subtitle: "Insert a named page with a child paragraph", badge: "doc.text", section: "Structure & content", keywords: "page subpage child"),
        TextDocSlashOption(id: "toggle", kind: .toggle, title: "Toggle", subtitle: "Insert a collapsible section", badge: "chevron.down.circle", section: "Structure & content", keywords: "toggle section fold collapse"),
        TextDocSlashOption(id: "task", kind: .task, title: "Create or Edit Task", subtitle: "Add details, dates or a reminder", badge: "checkmark.circle", section: "Structure & content", keywords: "task priority reminder due"),
        TextDocSlashOption(id: "template", kind: .template, title: "Content Templates", subtitle: "Insert a layout or manage template status", badge: "doc.on.doc", section: "Structure & content", keywords: "template content layout"),
        TextDocSlashOption(id: "code", kind: .code, title: "Code Snippet", subtitle: "Multi-line code block with language & theme", badge: "chevron.left.forwardslash.chevron.right", section: "Structure & content", keywords: "code snippet source"),
        TextDocSlashOption(id: "equation", kind: .equation, title: "Equation", subtitle: "Write mathematical notation", badge: "function", section: "Structure & content", keywords: "equation formula latex math"),
        TextDocSlashOption(id: "pageBreak", kind: .pageBreak, title: "Page Break", subtitle: "Start a new printed page", badge: "rectangle.split.1x2", section: "Structure & content", keywords: "break pagebreak"),
        TextDocSlashOption(id: "widePage", kind: .widePage, title: "Wide Page", subtitle: "Expand or restore the writing width", badge: "rectangle.arrowtriangle.2.outward", section: "Layout", keywords: "wide page width full"),
        TextDocSlashOption(id: "whiteboard", kind: .whiteboard, title: "Whiteboard", subtitle: "Embed a new or existing drawing", badge: "scribble.variable", section: "Structure & content", keywords: "whiteboard board drawing"),
        TextDocSlashOption(id: "collection", kind: .collection, title: "Collection", subtitle: "Create a Table or link a saved view", badge: "rectangle.stack.badge.plus", section: "Collections", keywords: "collection database"),
        TextDocSlashOption(id: "gallery", kind: .gallery, title: "Gallery", subtitle: "Create or link a Gallery", badge: "square.grid.2x2", section: "Collections", keywords: "gallery cards"),
        TextDocSlashOption(id: "kanban", kind: .kanban, title: "Kanban", subtitle: "Create or link a Kanban board", badge: "rectangle.split.3x1", section: "Collections", keywords: "kanban board columns"),
        TextDocSlashOption(id: "manage", kind: .manage, title: "Manage Collections", subtitle: "Review placements in this note", badge: "rectangle.stack", section: "Collections", keywords: "manage placements"),
        TextDocSlashOption(id: "bold", kind: .bold, title: "Bold", subtitle: "Toggle bold text", badge: "bold", section: "Decoration", keywords: "bold strong"),
        TextDocSlashOption(id: "italic", kind: .italic, title: "Italic", subtitle: "Toggle italic text", badge: "italic", section: "Decoration", keywords: "italic emphasis"),
        TextDocSlashOption(id: "underline", kind: .underline, title: "Underline", subtitle: "Toggle underline", badge: "underline", section: "Decoration", keywords: "underline"),
        TextDocSlashOption(id: "strike", kind: .strike, title: "Strikethrough", subtitle: "Cross out text", badge: "strikethrough", section: "Decoration", keywords: "strike strikethrough"),
        TextDocSlashOption(id: "callout", kind: .callout, title: "Block", subtitle: "Shade the current paragraph", badge: "text.quote", section: "Decoration", keywords: "block callout quote"),
        TextDocSlashOption(id: "clear", kind: .clear, title: "Clear formatting", subtitle: "Restore default text styling", badge: "eraser", section: "Decoration", keywords: "clear plainformat"),
        TextDocSlashOption(id: "yellow", kind: .yellow, title: "Yellow highlight", subtitle: "Highlight selected or new text", badge: "highlighter", section: "Colors", keywords: "highlight yellow"),
        TextDocSlashOption(id: "mint", kind: .mint, title: "Mint highlight", subtitle: "Highlight selected or new text", badge: "highlighter", section: "Colors", keywords: "mint"),
        TextDocSlashOption(id: "unmark", kind: .unmark, title: "Remove highlight", subtitle: "Remove background color", badge: "highlighter", section: "Colors", keywords: "unmark unhighlight"),
        TextDocSlashOption(id: "blue", kind: .blue, title: "Blue text", subtitle: "Change text color", badge: "paintpalette", section: "Colors", keywords: "blue color colour"),
        TextDocSlashOption(id: "red", kind: .red, title: "Red text", subtitle: "Change text color", badge: "paintpalette", section: "Colors", keywords: "red crimson"),
        TextDocSlashOption(id: "green", kind: .green, title: "Green text", subtitle: "Change text color", badge: "paintpalette", section: "Colors", keywords: "green"),
        TextDocSlashOption(id: "serif", kind: .serif, title: "Serif", subtitle: "Georgia", badge: "textformat", section: "Fonts", keywords: "serif georgia font"),
        TextDocSlashOption(id: "sans", kind: .sans, title: "Sans serif", subtitle: "Helvetica Neue", badge: "textformat", section: "Fonts", keywords: "sans helvetica"),
        TextDocSlashOption(id: "larger", kind: .larger, title: "Larger", subtitle: "Increase font size", badge: "plus.magnifyingglass", section: "Fonts", keywords: "larger bigger"),
        TextDocSlashOption(id: "smaller", kind: .smaller, title: "Smaller", subtitle: "Decrease font size", badge: "minus.magnifyingglass", section: "Fonts", keywords: "smaller shrink"),
        TextDocSlashOption(id: "focus", kind: .focus, title: "Focus mode", subtitle: "Show or hide writing controls", badge: "viewfinder", section: "Actions", keywords: "focus zen"),
        TextDocSlashOption(id: "date", kind: .date, title: "Date", subtitle: "Choose a date to insert as text", badge: "calendar", section: "Actions", keywords: "date calendar"),
        TextDocSlashOption(id: "today", kind: .today, title: "Today", subtitle: "Insert the current date", badge: "calendar.circle", section: "Actions", keywords: "today"),
        TextDocSlashOption(id: "card", kind: .card, title: "Page card", subtitle: "Create a named page with an editable child", badge: "rectangle.on.rectangle", section: "Actions", keywords: "card"),
        TextDocSlashOption(id: "group", kind: .group, title: "Group", subtitle: "Create a named section with a child", badge: "rectangle.3.group", section: "Actions", keywords: "group")
    ]

    var modernSourceLabel: Self {
        let label: String
        switch kind {
        case .code: label = "Insert Code Block"
        case .monospaced: label = "Code"
        default: return self
        }
        return Self(id: id, kind: kind, title: label, subtitle: subtitle, badge: badge,
                    section: section, keywords: keywords, dimensions: dimensions)
    }

    private var layoutAliases: [String] {
        switch kind {
        case .monospaced: return ["inline code"]
        case .code: return ["insert code block", "code block"]
        case .widePage: return ["page width", "page wide"]
        case .collection: return ["co", "table collection", "collection table"]
        case .gallery: return ["gallery collection", "collection gallery"]
        case .kanban: return ["kanban collection", "collection kanban"]
        default: return []
        }
    }

    func acceptsPhrase(_ query: String) -> Bool {
        title.lowercased().hasPrefix(query) || layoutAliases.contains { $0.hasPrefix(query) }
    }

    // Keep catalogue order within a tier. In particular "collapse" must
    // remain findable without taking Return from Collection at "/coll".
    private enum Match: Int, CaseIterable { case command, alias, prefix, layout, word, substring }

    private func match(_ q: String) -> Match? {
        let command = id.lowercased()
        let label = kind == .card && !q.contains(" ") ? "card" : title.lowercased()
        if q.isEmpty || command == q || label == q { return .command }
        if layoutAliases.contains(q) || keywords.split(separator: " ").contains(Substring(q)) { return .alias }
        if command.hasPrefix(q) || label.hasPrefix(q) { return .prefix }
        if q.count >= 2 && layoutAliases.contains(where: { $0.hasPrefix(q) }) { return .layout }
        if (" " + label).contains(" " + q) || (" " + keywords).contains(" " + q) { return .word }
        // "subpage child" cannot match "page c".
        if !q.contains(" ") && (label.contains(q) || keywords.contains(q)) { return .substring }
        return nil
    }

    static func filtered(query: String, scan: Bool = true, excerpt: Bool = true,
                         manage: Bool = true, recording: Bool = false, timedDates: Bool = false, camera: Bool = false,
                         directBoards: Bool = false, privateBoardsOnly: Bool = false) -> [Self] {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.hasPrefix("/") { q.removeFirst() }
        if let size = TableDimensions(query: q) {
            return [Self(id: "table-\(size.rows)x\(size.columns)", kind: .table,
                         title: "\(size.rows) × \(size.columns) table",
                         subtitle: "\(size.rows) rows · \(size.columns) columns", badge: "tablecells",
                         section: "Insert & Tools", keywords: q, dimensions: size)]
        }
        var tiers = Array(repeating: [Self](), count: Match.allCases.count)
        var catalogue = allOptions
        if camera { catalogue.append(cameraPhoto) }
        if directBoards {
            catalogue.append(privateBoardsOnly ? Self(id: boardOptions.id, kind: .whiteboard,
                title: boardOptions.title, subtitle: "Name a new private board for this page",
                badge: boardOptions.badge, section: boardOptions.section, keywords: "whiteboard board drawing") : boardOptions)
        }
        for var item in catalogue {
            if directBoards && item.id == "whiteboard" {
                item = Self(id: item.id, kind: item.kind, title: item.title,
                            subtitle: "Insert a private board here", badge: item.badge,
                            section: item.section, keywords: item.keywords)
            }
            if (item.kind == .scan && !scan) || (item.kind == .excerpt && !excerpt) ||
                (item.kind == .manage && !manage) { continue }
            if timedDates && item.kind == .date {
                item = Self(id: item.id, kind: .date, title: "Date & Time", subtitle: "Link to a day with optional time",
                            badge: item.badge, section: item.section, keywords: item.keywords + " time")
            }
            if recording && item.kind == .audio {
                item = Self(id: item.id, kind: .audio, title: "Stop Recording", subtitle: "Save this audio track",
                            badge: "stop.circle", section: item.section, keywords: item.keywords + " audio stop")
            }
            if let tier = item.match(q) { tiers[tier.rawValue].append(item) }
        }
        let options = tiers.flatMap { $0 }
        if ["ta", "tab", "tabl", "table"].contains(q) {
            // Keep the chooser as Return's first result. Presets use the same
            // checked route and stable IDs as an explicit /NxN command.
            let sizes = (2...9).compactMap { side -> Self? in
                guard let size = TableDimensions(rows: side, columns: side) else { return nil }
                return Self(id: "table-\(side)x\(side)", kind: .table, title: "Table – \(side) × \(side)",
                            subtitle: "\(side) rows · \(side) columns", badge: "tablecells",
                            section: "Insert & Tools", keywords: q, dimensions: size)
            }
            if let i = options.firstIndex(where: { $0.id == "table" }) {
                return Array(options[...i]) + sizes + Array(options.dropFirst(i + 1))
            }
        }
        return options
    }

    static func moved(_ current: Int, by delta: Int, count: Int) -> Int {
        count > 0 ? ((current + delta) % count + count) % count : 0
    }

    enum Route {
        case format(TextDocFormatCommand), focus, link, manage, widePage, picker, insert(DocsInsertResult)
    }

    var formatting: TextDocFormatCommand? {
        if case .format(let command) = route { return command }
        return nil
    }

    // All entry points resolve the same leaf, including the dimensions in
    // the preview. Never reinterpret search after closing the menu.
    func editorRoute(modern: Bool) -> Route {
        if modern && kind == .monospaced { return .format(.toggleInlineCode) }
        if modern && kind == .whiteboard && id == "whiteboard" {
            return .insert(.board(nil, "Whiteboard"))
        }
        return route
    }

    var route: Route {
        switch kind {
        case .text: return .format(.applyBlockStyle(.body))
        case .heading1: return .format(.applyBlockStyle(.heading1))
        case .heading2: return .format(.applyBlockStyle(.heading2))
        case .heading3: return .format(.applyBlockStyle(.heading3))
        case .heading4: return .format(.applyBlockStyle(.heading4))
        case .monospaced: return .format(.applyBlockStyle(.monospaced))
        case .todoList: return .format(.toggleChecklist)
        case .bulletList: return .format(.toggleBulletList)
        case .numberedList: return .format(.toggleNumberedList)
        case .divider: return .format(.insertDivider)
        case .bold: return .format(.toggleBold)
        case .italic: return .format(.toggleItalic)
        case .underline: return .format(.toggleUnderline)
        case .strike: return .format(.toggleStrikethrough)
        case .callout: return .format(.callout)
        case .clear: return .format(.clearTextFormatting)
        case .yellow: return .format(.highlight(.yellow))
        case .mint: return .format(.highlight(.mint))
        case .unmark: return .format(.highlight(nil))
        case .blue: return .format(.setTextColor(ColorRGBA(hex: "#2563EB")))
        case .red: return .format(.setTextColor(ColorRGBA(hex: "#DC2626")))
        case .green: return .format(.setTextColor(ColorRGBA(hex: "#16A34A")))
        case .serif: return .format(.setFontFamily("Georgia"))
        case .sans: return .format(.setFontFamily("Helvetica Neue"))
        case .larger: return .format(.adjustFontSize(2))
        case .smaller: return .format(.adjustFontSize(-2))
        case .today: return .format(.insertText(Date.now.formatted(date: .abbreviated, time: .omitted)))
        case .focus: return .focus
        case .link: return .link
        case .manage: return .manage
        case .widePage: return .widePage
        case .audio: return .insert(.audio)
        case .calculator: return .insert(.calculator)
        case .file: return .insert(.attachFile)
        case .sketch: return .insert(.sketch)
        case .excerpt: return .insert(.excerpt)
        case .pageBreak: return .insert(.content(.pageBreak))
        case .table:
            guard let dimensions else { return .picker }
            return .insert(.table(VeritasTableObject(rect: dimensions.canvasRect(center: .zero),
                                                      rows: dimensions.rows, columns: dimensions.columns)))
        case .image, .imageFile, .customTable, .scan, .page, .toggle, .group, .card, .date, .task, .template,
             .whiteboard, .collection, .gallery, .kanban, .code, .equation: return .picker
        }
    }

    var category: String {
        switch kind {
        case .todoList, .bulletList, .numberedList, .task: return "Lists & Tasks"
        case .table, .customTable, .template: return "Tables & Templates"
        case .image, .imageFile, .file, .sketch, .scan, .audio, .whiteboard: return "Media"
        case .text, .heading1, .heading2, .heading3, .heading4, .monospaced: return "Text"
        case .page, .pageBreak, .toggle, .group, .card, .divider: return "Structure"
        case .widePage: return "Layout"
        case .code, .equation, .calculator, .link, .excerpt: return "Actions"
        default: return section
        }
    }

    var layout: CollectionSavedView.Layout? {
        switch kind {
        case .gallery: return .gallery
        case .kanban: return .kanban
        default: return nil
        }
    }
}

extension TextDocSlashState {
    var range: NSRange { NSRange(location: slashLocation, length: matchLength) }

    static func literal(_ block: TextBlock, font: UIFont?) -> Bool {
        if case .code? = block.content { return true }
        return font?.familyName == "Menlo"
    }

    static func detect(_ text: NSString, selection: NSRange, caret: CGRect = .zero,
                       marked: Bool = false, readOnly: Bool = false) -> Self? {
        let end = selection.location
        guard !marked, !readOnly, selection.length == 0, end > 0, end <= text.length,
              end == text.length || text.rangeOfComposedCharacterSequence(at: end).location == end else { return nil }
        let start = text.lineRange(for: selection).location
        guard end > start, end - start <= 64 else { return nil }
        let prefix = text.substring(with: NSRange(location: start, length: end - start))
        guard let slash = prefix.firstIndex(of: "/"),
              prefix[..<slash].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let query = String(prefix[prefix.index(after: slash)...])
        guard !query.contains("/"), !query.contains("\\"), !query.contains("\t") else { return nil }
        if query.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            guard (TextDocSlashOption.allOptions + [.boardOptions]).contains(where: { $0.acceptsPhrase(query.lowercased()) })
            else { return nil }
        }
        return Self(slashLocation: end - query.utf16.count - 1, matchLength: query.utf16.count + 1,
                    query: query, caretRect: caret)
    }
}

/// An equal selection can belong to a different editor, page or edit after a picker returns.
struct DocsInsertionOrigin: Equatable {
    let mount: UUID
    let route: DocsPageRoute
    let edit: Int
    let secondary: Bool
}

/// A nil operation denotes the standalone attachment menu, never an expired slash request.
struct DocsMediaTicket: Identifiable {
    let id = UUID()
    let operation: UUID?
    let owner: UUID
    let origin: DocsInsertionOrigin
    let revision: Int

    func accepts(presentation: UUID?, operation: UUID?, owner: UUID, origin: DocsInsertionOrigin, revision: Int) -> Bool {
        id == presentation && self.operation == operation && self.owner == owner &&
            self.origin == origin && self.revision == revision
    }
}

/// The delegate can fire twice or after interactive dismissal. Keep a single identity
/// through the sheet transition, even when SwiftUI has already cleared its binding.
@MainActor
final class DocsFilePresentation {
    let ticket: DocsMediaTicket
    let selection: NSRange
    let block: UUID?
    let keyboard: Bool
    let modifiedAt: Date
    private(set) var invalidated = false
    func invalidate() { invalidated = true }
    var committedRevision: Int?
    var committedCaret: Int?
    private var claimed = false
    private var dismissed = false

    init(ticket: DocsMediaTicket, selection: NSRange, block: UUID?, keyboard: Bool, modifiedAt: Date) {
        self.ticket = ticket
        self.selection = selection
        self.block = block
        self.keyboard = keyboard
        self.modifiedAt = modifiedAt
    }

    func claim(_ id: UUID) -> Bool {
        guard id == ticket.id, !invalidated, !claimed, !dismissed else { return false }
        claimed = true
        return true
    }

    func dismiss() -> Bool {
        guard !dismissed else { return false }
        dismissed = true
        return true
    }
}

/// Ephemeral delivery to one mounted pane. Never persist scroll or focus requests.
struct DocsInsertionReveal: Equatable {
    let operation: UUID
    let owner: UUID
    let revision: Int
    let origin: DocsInsertionOrigin
    let target: UUID
    let jump: UUID?

    func matches(owner: UUID, revision: Int, origin: DocsInsertionOrigin) -> Bool {
        self.owner == owner && self.revision == revision && self.origin == origin
    }

    /// All inputs are in scroll-view coordinates. Prefer the closest clear band.
    /// For a tall card expose its top, not the middle of its contents.
    static func displacement(target: CGRect, visible: CGRect, keyboard: CGRect) -> CGFloat {
        guard !visible.isEmpty, !target.isEmpty else { return 0 }
        let obstruction = keyboard.intersection(visible)
        var bands = [visible]
        if !obstruction.isEmpty && obstruction.minX < target.maxX && obstruction.maxX > target.minX {
            bands = [
                CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: obstruction.minY - visible.minY),
                CGRect(x: visible.minX, y: obstruction.maxY, width: visible.width, height: visible.maxY - obstruction.maxY)
            ].filter { !$0.isEmpty }
        }
        guard let largest = bands.map(\.height).max() else { return 0 }
        let height = min(largest, target.height)
        return bands.filter { $0.height >= height }.map { band -> CGFloat in
            if target.minY < band.minY { return target.minY - band.minY }
            return max(0, target.minY + height - band.maxY)
        }.min { abs($0) < abs($1) } ?? 0
    }
}

/// A typed structural command is ordinary text until the insert transaction
/// succeeds. It never opens a slash menu or consumes a neighboring row.
struct DocsTypedBlock {
    let id: UUID
    let range: NSRange
    let token: String
    let kind: TextDocSlashOption.Kind

    init?(index: TextBlockIndex, text: NSString, caret: Int, typed: String) {
        guard typed == "=" || typed == " ", caret > 0, caret <= text.length, text.length == index.length else { return nil }
        let row = index.index(at: caret)
        let start = index.starts[row]
        let block = index.blocks[row]
        guard (1...3).contains(caret - start),
              block.kind == .paragraph, block.content == nil, block.task == nil,
              caret == text.length || [10, 13, 0x2029].contains(Int(text.character(at: caret))) else { return nil }
        let command = text.substring(with: NSRange(location: start, length: caret - start)) + typed
        switch command {
        case "===": kind = .pageBreak
        case "+ ": kind = .toggle
        case "``` ": kind = .code
        case _ where typed == " " && command.count == 4 &&
            command.dropLast().allSatisfy({ "'‘’".contains($0) }):
            kind = .code
        default: return nil
        }
        id = block.id
        token = command
        range = NSRange(location: start, length: command.utf16.count)
    }

    func matches(_ index: TextBlockIndex, text: NSString, selection: NSRange) -> Bool {
        guard text.length == index.length, NSMaxRange(range) <= text.length,
              selection == NSRange(location: NSMaxRange(range), length: 0),
              text.substring(with: range) == token else { return false }
        let row = index.index(at: range.location)
        let block = index.blocks[row]
        return index.starts[row] == range.location && block.id == id && block.kind == .paragraph &&
            block.content == nil && block.task == nil &&
            (selection.location == text.length || [10, 13, 0x2029].contains(Int(text.character(at: selection.location))))
    }
}

/// Keep the real TextKit body untouched throughout a picker. Only the successful
/// result and its adjusted anchors enter the document history.
struct DocsInsertion: Identifiable {
    let id = UUID()
    let source: TextBlockSnapshot
    let selection: NSRange
    let slash: TextDocSlashState?
    let revision: Int
    let y: Double
    let anchors: [UUID: Int]
    var originalBody: (plain: String, rtf: Data?)?
    var origin: DocsInsertionOrigin?
    var returnKeyboard = false
    var reservedBlock: UUID?
    var selectedBlock: UUID?
    var stayInParent = false
    var boundary: DocsWritingBoundary?
    var typedBlock: DocsTypedBlock?
    var changesBody: Bool { slash != nil || boundary != nil || typedBlock != nil }

    // A cleaned command immediately below an anchored table already owns a row.
    // Never claim its neighbour, a task, or a line with a surviving suffix.
    func blankBelowTable(in note: VeritasDocument, target: TextBlockSnapshot) -> UUID? {
        guard slash != nil, note.id == source.noteID, target.noteID == note.id, target.caret > 0,
              target.offset == target.index.starts[target.caret],
              (target.rich.string as NSString).substring(with: target.index.range(target.caret))
                .trimmingCharacters(in: .newlines).isEmpty else { return nil }
        let block = target.index.blocks[target.caret]
        guard block.kind == .paragraph, block.content == nil, block.task == nil,
              source.index.blocks[source.caret].id == block.id,
              note.tables.contains(where: { table in
                  guard table.isAnchored, let offset = table.anchorCharIndex,
                        offset >= 0, offset < target.offset else { return false }
                  return target.index.index(at: offset) == target.caret - 1
              }) else { return nil }
        return block.id
    }

    func checkBody(_ note: VeritasDocument) throws {
        if let originalBody {
            guard originalBody.plain == note.richBodyPlainText, originalBody.rtf == note.richBodyRTFData
            else { throw TextBlockError.stale }
        }
    }

    func check(live: TextBlockSnapshot, selection current: NSRange, revision currentRevision: Int,
               anchors currentAnchors: [UUID: Int], reading: Bool) throws {
        guard !reading, revision == currentRevision, anchors == currentAnchors, current == selection,
              source.noteID == live.noteID, live.offset == source.offset,
              live.index.blocks == source.index.blocks, live.rich.isEqual(to: source.rich)
        else { throw TextBlockError.stale }
        try checkToken(in: live.rich.string, selection: current)
    }

    private func checkToken(in text: String, selection: NSRange) throws {
        if let typedBlock {
            guard slash == nil, boundary == nil,
                  typedBlock.matches(source.index, text: text as NSString, selection: selection) else {
                throw TextBlockError.stale
            }
        }
        guard let slash else { return }
        guard let detected = TextDocSlashState.detect(text as NSString, selection: selection, caret: slash.caretRect),
              detected.range == slash.range, detected.query.utf16.elementsEqual(slash.query.utf16)
        else { throw TextBlockError.stale }
    }

    func prepared(_ note: VeritasDocument) throws -> (VeritasDocument, TextBlockSnapshot) {
        try checkBody(note)
        guard source.noteID == note.id, note.layoutMode == .textDocument, note.deletedAt == nil,
              note.textBlocks == nil || note.textBlocks == source.index.blocks else { throw TextBlockError.stale }
        guard changesBody else { return (note, source) }
        try checkToken(in: source.rich.string, selection: selection)
        let rich = NSMutableAttributedString(attributedString: source.rich)
        let index: TextBlockIndex
        let shifted: [UUID: Int]
        let caret: Int
        if let boundary, slash == nil, selection == boundary.selection {
            let edit = try boundary.edit("", in: source.index, text: rich.string as NSString, anchors: anchors)
            rich.insert(NSAttributedString(string: edit.replacement), at: boundary.insertion)
            index = edit.index
            shifted = edit.offsets
            caret = edit.caret
        } else if let range = slash?.range ?? typedBlock?.range, boundary == nil {
            rich.deleteCharacters(in: range)
            index = TextBlockIndex(rich.string, saved: source.index.blocks)
            guard index.blocks == source.index.blocks else { throw TextBlockError.stale }
            shifted = anchors.mapValues { CollectionPlacement.shiftedTextIndex($0, replacing: range, withLength: 0) }
            caret = range.location
        } else { throw TextBlockError.stale }
        var updated = note
        updated.textBlocks = index.blocks
        updated.updateCollectionTextOffsets(shifted)
        for (i, item) in note.images.enumerated() where item.isAnchored {
            updated.images[i].anchorCharIndex = shifted[item.id] ?? item.anchorCharIndex
        }
        for (i, item) in note.tables.enumerated() where item.isAnchored {
            updated.tables[i].anchorCharIndex = shifted[item.id] ?? item.anchorCharIndex
        }
        return (updated, TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: caret))
    }
}

struct DocsInsertNavigation {
    var category: String?
    var highlight = 0
    var scrollID: String?
    private typealias Position = (index: Int, scroll: String?)
    private var previous: Position?
    private var browsing: Position?
    private var searching = false

    mutating func enter(_ category: String) {
        if !searching { previous = (highlight, scrollID) }
        self.category = category
        browsing = nil
        highlight = 0
        scrollID = nil
    }

    mutating func queryChanged(_ query: String = "") {
        let next = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if next && !searching { browsing = (highlight, scrollID) }
        if !next && searching {
            highlight = browsing?.index ?? 0
            scrollID = browsing?.scroll
            browsing = nil
        } else {
            highlight = 0
            scrollID = nil
        }
        searching = next
    }

    mutating func back() {
        category = nil
        if searching {
            // Search already shows every category. Preserve its active result,
            // and return to the root's position when the query clears.
            browsing = previous
        } else {
            highlight = previous?.index ?? 0
            scrollID = previous?.scroll
        }
        previous = nil
    }

    func results(in choices: [TextDocSlashOption]) -> [TextDocSlashOption] {
        guard let category else { return choices }
        return choices.filter { $0.category == category }
    }

    /// Non-empty search queries search across all allowed commands even while drilled into a category.
    /// Clearing the query restores the active category branch.
    func results(in choices: [TextDocSlashOption], query: String) -> [TextDocSlashOption] {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return choices }
        return results(in: choices)
    }
}

struct DocsCaretAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

enum DocsInsertLayout {
    // Clip 05 shows results above the line. Retain a full-size target per
    // command and let the list scroll when available room is shorter.
    static func suggestionHeight(count: Int) -> CGFloat {
        12 + 44 * CGFloat(max(1, min(7, count)))
    }

    // The hosting ScrollView already excludes the docked keyboard and toolbars.
    static func frame(caret: CGRect, pane: CGSize, height: CGFloat, compact: Bool, keyboard: CGRect? = nil,
                      suggestions: Bool = false) -> CGRect {
        let normal = fit(caret: caret, pane: pane, height: height, compact: compact, suggestions: suggestions)
        guard let keyboard, normal.intersects(keyboard) else { return normal }
        let bounds = CGRect(origin: .zero, size: pane)
        let blocked = bounds.intersection(keyboard)
        let regions = [
            CGRect(x: 0, y: 0, width: pane.width, height: blocked.minY),
            CGRect(x: 0, y: blocked.maxY, width: pane.width, height: pane.height - blocked.maxY),
            CGRect(x: 0, y: 0, width: blocked.minX, height: pane.height),
            CGRect(x: blocked.maxX, y: 0, width: pane.width - blocked.maxX, height: pane.height)
        ]
        // A floating keyboard can leave two short horizontal strips. Prefer
        // a full command row on either side over returning the obstructed menu.
        let usable = regions.filter { $0.width >= 220 && $0.height >= 68 }
        let candidates = (usable.isEmpty ? regions : usable).compactMap { region -> CGRect? in
            guard region.width >= 100, region.height >= 56 else { return nil }
            let local = caret.offsetBy(dx: -region.minX, dy: -region.minY)
            let box = fit(caret: local, pane: region.size, height: height, compact: compact, suggestions: suggestions)
            guard !box.isEmpty else { return nil }
            return box.offsetBy(dx: region.minX, dy: region.minY)
        }
        return candidates.min { lhs, rhs in
            if lhs.intersects(caret) != rhs.intersects(caret) { return !lhs.intersects(caret) }
            let usableHeight = min(height, suggestions ? 56 : (compact ? 74 : 112))
            if (lhs.height >= usableHeight) != (rhs.height >= usableHeight) { return lhs.height >= usableHeight }
            return hypot(lhs.midX - caret.midX, lhs.midY - caret.midY) < hypot(rhs.midX - caret.midX, rhs.midY - caret.midY)
        } ?? normal
    }

    private static func fit(caret: CGRect, pane: CGSize, height: CGFloat, compact: Bool, suggestions: Bool) -> CGRect {
        let width = min(max(0, pane.width - 12), suggestions ? 288 : (compact ? 640 : 370))
        let x = min(max(6, caret.minX - (suggestions ? 0 : 18)), max(6, pane.width - width - 6))
        let above = max(0, min(pane.height, caret.minY) - 12)
        let below = max(0, pane.height - max(0, caret.maxY) - 12)
        // Keep the filtered suggestion strip above when it fits. The full
        // command list prefers below. Neither may grow across the caret.
        let down = suggestions ? above < height && below > above : below >= height || below >= above
        let h = min(height, down ? below : above)
        let y = down ? caret.maxY + 6 : caret.minY - h - 6
        return CGRect(x: x, y: min(max(6, y), max(6, pane.height - h - 6)), width: width, height: h)
    }
}

/// Clip 05, 00:46–00:51. Keep the palette and full search reachable
/// without forcing a second tap before the native branching menu.
@MainActor
struct DocsPlusButton: UIViewRepresentable {
    enum Selection {
        case command(TextDocSlashOption), separator(DocsRule), browse(expanded: Bool), liveText
    }
    let tint: UIColor
    let capture: () -> DocsInsertion?
    let choices: () -> [TextDocSlashOption]
    let select: (DocsInsertion, Selection) -> Void
    var canCaptureText: (DocsInsertion) -> Bool = { _ in false }

    @MainActor final class Coordinator {
        var button: DocsPlusButton
        init(_ button: DocsPlusButton) { self.button = button }

        func menu() -> [UIMenuElement] {
            guard let target = button.capture() else {
                return [UIAction(title: "Finish editing to insert", attributes: .disabled) { _ in }]
            }
            return DocsPlusButton.items(button.choices(), liveText: button.canCaptureText(target)) { [weak self] selection in
                self?.button.select(target, selection)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIButton {
        let view = UIButton(type: .system)
        view.accessibilityLabel = "Insert"
        let symbol = UIImage.SymbolConfiguration(pointSize: 26, weight: .medium)
        view.setImage(UIImage(systemName: "plus.circle.fill", withConfiguration: symbol), for: .normal)
        view.showsMenuAsPrimaryAction = true
        view.preferredMenuElementOrder = .fixed
        view.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak coordinator = context.coordinator] complete in
                complete(coordinator?.menu() ?? [])
            }
        ])
        return view
    }

    func updateUIView(_ view: UIButton, context: Context) {
        context.coordinator.button = self
        view.tintColor = tint
    }

    static func items(_ options: [TextDocSlashOption], liveText: Bool = false,
                      perform: @escaping (Selection) -> Void) -> [UIMenuElement] {
        typealias Kind = TextDocSlashOption.Kind
        func actions(_ choices: [(Kind, String, String)]) -> [UIMenuElement] {
            choices.compactMap { kind, title, symbol in
                guard let option = options.first(where: { $0.kind == kind && $0.id != "record-cover" && $0.id != TextDocSlashOption.cameraPhoto.id && $0.id != TextDocSlashOption.boardOptions.id }) else { return nil }
                return UIAction(title: title, image: UIImage(systemName: symbol)) { _ in perform(.command(option)) }
            }
        }
        func branch(_ title: String, _ symbol: String, _ children: [UIMenuElement]) -> UIMenu {
            UIMenu(title: title, image: UIImage(systemName: symbol), children: children)
        }
        let styles = actions([(.text, "Body", "textformat"), (.heading1, "Title", "textformat.size.larger"),
                              (.heading2, "Subtitle", "textformat.size"), (.heading3, "Heading", "textformat"),
                              (.heading4, "Strong", "bold"), (.monospaced, "Code", "chevron.left.forwardslash.chevron.right")])
        let nested = actions([(.page, "Page", "doc"), (.card, "Card", "rectangle"), (.toggle, "Toggle", "chevron.right"),
                              (.group, "Group", "rectangle.3.group")])
        var separators: [UIMenuElement] = DocsRule.allCases.map { rule in
            UIAction(title: rule.preview + "  " + rule.rawValue) { _ in perform(.separator(rule)) }
        }
        separators += actions([(.pageBreak, "Page Break", "rectangle.split.1x2")])
        let collections = actions([(.collection, "Table", "tablecells"), (.gallery, "Gallery", "square.grid.2x2"),
                                   (.kanban, "Kanban", "rectangle.split.3x1")])
        var more: [UIMenuElement] = [
            branch("Text Styles", "textformat", styles), branch("Nested Content", "arrow.turn.down.right", nested),
            branch("Separators", "minus", separators)
        ]
        if !collections.isEmpty { more.append(branch("Collection", "rectangle.stack", collections)) }
        more += actions([(.table, "Table", "tablecells"), (.code, "Code Block", "chevron.left.forwardslash.chevron.right"),
                         (.equation, "Formula", "function"), (.sketch, "Sketch", "scribble"),
                         (.whiteboard, "Whiteboard", "rectangle.and.pencil.and.ellipsis")])
        if let option = options.first(where: { $0.id == TextDocSlashOption.boardOptions.id }) {
            more.append(UIAction(title: option.title, image: UIImage(systemName: option.badge)) { _ in
                perform(.command(option))
            })
        }
        more.append(UIAction(title: "Quick Insert", image: UIImage(systemName: "rectangle.grid.1x2")) { _ in
            perform(.browse(expanded: false))
        })
        more.append(UIAction(title: "All Commands", image: UIImage(systemName: "magnifyingglass")) { _ in
            perform(.browse(expanded: true))
        })
        let media = actions([(.file, "File", "folder"), (.scan, "Scan", "doc.viewfinder"),
                             (.image, "Gallery", "photo.on.rectangle")])
        var top: [UIMenuElement] = [branch("More", "ellipsis", more)]
        if let capture = options.first(where: { $0.id == TextDocSlashOption.cameraPhoto.id }) {
            top.append(UIAction(title: capture.title, image: UIImage(systemName: capture.badge)) { _ in
                perform(.command(capture))
            })
        }
        if liveText {
            top.append(UIAction(title: "Live Text", image: UIImage(systemName: "text.viewfinder")) { _ in
                perform(.liveText)
            })
        }
        return top + media
    }
}

struct DocsInsertPanel: View {
    let options: [TextDocSlashOption]
    @Binding var navigation: DocsInsertNavigation
    let categories: [String]
    let unavailable: String?
    private var highlighted: Int { navigation.highlight }
    let slash: Bool
    let availableHeight: CGFloat
    @Binding var query: String
    let move: (Int) -> Void
    let accept: () -> Void
    let choose: (TextDocSlashOption) -> Void
    let clear: () -> Void
    let close: () -> Void
    @Binding var expanded: Bool
    var suggestions = false
    private var compactResults: Bool { suggestions || (slash && availableHeight < 110) }
    private var common: [TextDocSlashOption] {
        let kinds: [TextDocSlashOption.Kind] = [.table, .image, .todoList, .page, .link, .task, .code, .collection, .audio]
        return kinds.compactMap { kind in options.first { $0.kind == kind } }
    }

    var body: some View {
        VStack(spacing: 0) {
            if compactResults {
                HStack(spacing: 0) {
                    results
                    Menu {
                        Button("Clear", action: clear)
                        Button("Close Insert", action: close)
                        if navigation.category != nil {
                            Button("Back to all commands") { navigation.back() }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Insert options")
                }
            } else if slash || expanded {
                HStack(spacing: 8) {
                    if navigation.category != nil {
                        Button { navigation.back() } label: {
                            Image(systemName: "chevron.left").frame(width: 34, height: 44)
                        }.accessibilityLabel("Back to all commands")
                    } else if availableHeight < 180 && !categories.isEmpty {
                        Menu {
                            ForEach(categories, id: \.self) { category in
                                Button(category) { navigation.enter(category) }
                            }
                        } label: {
                            Image(systemName: "square.grid.2x2").frame(width: 34, height: 44)
                        }.accessibilityLabel("Categories")
                    } else {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    }
                    if slash {
                        Text("/" + query).lineLimit(1).truncationMode(.head).font(.body.monospaced())
                        Spacer(minLength: 2)
                    } else {
                        InputField(query: $query, move: move, accept: accept, close: {
                            if navigation.category != nil { navigation.back() } else { close() }
                        })
                        .frame(height: 44)
                    }
                    if !query.isEmpty {
                        Button("Clear", action: clear).font(.subheadline).frame(minHeight: 44)
                    }
                    closeButton
                }.padding(.leading, 14)
                Divider()
                if availableHeight >= 180 {
                    if let category = navigation.category {
                        Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? category : "All matching commands")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(categories, id: \.self) { category in
                                    Button { navigation.enter(category) } label: {
                                        Label(category, systemImage: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(.quaternary, in: Capsule()).frame(minHeight: 44)
                                    }
                                }
                            }
                        }.frame(height: 44)
                    }
                }
                results
            } else {
                HStack(spacing: 0) {
                    Button { expanded = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "square.grid.2x2").font(.title3)
                            Text("All").font(.caption.bold())
                        }.frame(minWidth: 56, minHeight: 60)
                    }.accessibilityLabel("All insert commands")
                    Divider().frame(height: 36)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(common) { item in
                                Button { choose(item) } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: item.badge).font(.title3)
                                        Text(item.title).font(.caption).lineLimit(1)
                                    }
                                    .padding(.horizontal, 8).frame(minWidth: 60, minHeight: 60)
                                    .contentShape(Rectangle())
                                }
                            }
                        }.padding(.horizontal, 6)
                    }
                    closeButton
                }
            }
        }
        .padding(6)
        .frame(maxWidth: slash || expanded ? 430 : 760)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.secondary.opacity(0.3)))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { if navigation.category != nil { navigation.back() } else { close() } }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
        }.accessibilityLabel("Close Insert")
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compactResults ? 0 : 2) {
                    if options.isEmpty {
                        Text(unavailable ?? "No matches. Try table, /3x4 or page.")
                            .foregroundStyle(.secondary).font(.subheadline).padding(12)
                    }
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, option in
                        if navigation.category == nil && query.isEmpty && (i == 0 || options[i - 1].section != option.section) {
                            Text(option.section).font(.caption.bold()).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.top, 8)
                        }
                        Group {
                            if compactResults { suggestion(option, selected: highlighted == i) }
                            else { row(option, selected: highlighted == i) }
                        }.id(option.id)
                    }
                }.scrollTargetLayout()
            }
            .scrollPosition(id: $navigation.scrollID, anchor: .top)
            .frame(height: max(0, availableHeight - (compactResults ? 12 : (availableHeight >= 180 ? 102 : 58))))
            .onChange(of: highlighted) { _, i in
                if options.indices.contains(i), navigation.scrollID == nil { proxy.scrollTo(options[i].id, anchor: .center) }
            }
            .onChange(of: query) { _, _ in
                if let saved = navigation.scrollID, options.contains(where: { $0.id == saved }) {
                    proxy.scrollTo(saved, anchor: .top)
                } else if let first = options.first {
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
        }
    }

    private func suggestion(_ option: TextDocSlashOption, selected: Bool) -> some View {
        let collection = [TextDocSlashOption.Kind.collection, .gallery, .kanban].contains(option.kind)
        let layout = option.layout ?? .table
        let title = collection ? "Insert \(layout.rawValue.capitalized) Collection" : option.title
        let symbol = collection ? layout.symbol : option.badge
        return Button { choose(option) } label: {
            HStack(spacing: 10) {
                Group {
                    if ["T", "H1", "H2", "H3", "H4"].contains(symbol) { Text(symbol).bold() }
                    else { Image(systemName: UIImage(systemName: symbol) == nil ? "rectangle.stack" : symbol) }
                }
                .frame(width: 22).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.subheadline).padding(.horizontal, 9).padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(selected ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(option.subtitle)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func row(_ option: TextDocSlashOption, selected: Bool) -> some View {
        if [.collection, .gallery, .kanban].contains(option.kind) {
            let layout = option.layout ?? .table
            Button { choose(option) } label: {
                HStack(spacing: 12) {
                    Image(systemName: UIImage(systemName: layout.symbol) == nil ? "rectangle.stack" : layout.symbol)
                        .accessibilityHidden(true)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Insert \(layout.rawValue.capitalized) Collection")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(option.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "return").foregroundStyle(.tint).accessibilityHidden(true) }
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 9).padding(.vertical, 9)
                .frame(minHeight: 48)
                .background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insert \(layout.rawValue.capitalized) Collection")
            .accessibilityHint(option.subtitle)
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else { regularRow(option, selected: selected) }
    }

    private func regularRow(_ option: TextDocSlashOption, selected: Bool) -> some View {
        Button { choose(option) } label: {
            HStack(spacing: 12) {
                Group {
                    if ["T", "H1", "H2", "H3", "H4"].contains(option.badge) { Text(option.badge).bold() }
                    else { Image(systemName: option.badge) }
                }
                .font(.body).frame(width: 34, height: 34)
                .background(Color.secondary.opacity(option.dimensions == nil ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(.subheadline.weight(option.dimensions == nil ? .semibold : .regular))
                    if option.dimensions == nil { Text(option.subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "return").foregroundStyle(.tint).accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading).padding(.horizontal, 9).padding(.vertical, option.dimensions == nil ? 9 : 4)
            .frame(minHeight: option.dimensions == nil ? 48 : 44)
            .background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(option.title)
            .accessibilityHint(option.subtitle)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Each inline title request owns only its field, even with two Docs open.
    final class TitleFocus {
        weak var field: UITextField?

        @MainActor func releaseField() {
            if let field, field.isFirstResponder { field.resignFirstResponder() }
        }
    }

    /// The receiving field owns navigation. While composing, defer to the IME.
    struct InputField: UIViewRepresentable {
        @Binding var query: String
        var move: ((Int) -> Void)? = nil
        let accept: () -> Void
        let close: () -> Void
        var titleFocus: TitleFocus? = nil
        var placeholder = "Search or type /3x4"

        final class Field: UITextField, UITextFieldDelegate {
            var owner: InputField?
            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil { becomeFirstResponder() }
            }
            @objc func changed() {
                if markedTextRange == nil { owner?.query = text ?? "" }
            }
            override var keyCommands: [UIKeyCommand]? {
                guard markedTextRange == nil else { return super.keyCommands }
                let inputs = owner?.move == nil ? [UIKeyCommand.inputEscape] :
                    [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputEscape]
                return inputs.map {
                    let key = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(route(_:)))
                    key.wantsPriorityOverSystemBehavior = true
                    return key
                } + (super.keyCommands ?? [])
            }
            @objc func route(_ sender: UIKeyCommand) {
                guard window != nil, isFirstResponder, markedTextRange == nil else { return }
                if sender.input == UIKeyCommand.inputEscape {
                    resignFirstResponder()
                    owner?.close()
                }
                else { owner?.move?(sender.input == UIKeyCommand.inputUpArrow ? -1 : 1) }
            }
            func textFieldShouldReturn(_ textField: UITextField) -> Bool {
                guard textField === self, window != nil, isFirstResponder else { return false }
                guard markedTextRange == nil else { return true }
                owner?.accept()
                return false
            }
        }

        func makeUIView(context: Context) -> Field {
            let field = Field()
            field.placeholder = placeholder
            if let titleFocus {
                titleFocus.field = field
                field.accessibilityIdentifier = "DocsInlineTitle"
                field.accessibilityLabel = placeholder
                field.returnKeyType = .next
                let size = UIFont.preferredFont(forTextStyle: .body).pointSize
                field.font = .systemFont(ofSize: size, weight: .medium)
                field.adjustsFontForContentSizeCategory = true
            } else {
                field.accessibilityLabel = "Search insert commands"
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
            }
            field.delegate = field
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.addTarget(field, action: #selector(Field.changed), for: .editingChanged)
            return field
        }

        func updateUIView(_ field: Field, context: Context) {
            field.owner = self
            if field.markedTextRange == nil && field.text != query { field.text = query }
        }
    }
}
