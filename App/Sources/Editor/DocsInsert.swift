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
    public enum Kind: Equatable {
        case text, heading1, heading2, heading3, heading4, todoList, bulletList, numberedList, divider, monospaced, table, image, link, audio, calculator
        case file, scan, excerpt, page, toggle, task, template, code, equation, pageBreak, whiteboard
        case collection, gallery, kanban, manage, customTable
    }
    public let id: String
    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let badge: String
    public let section: String
    public let keywords: String

    static let allOptions: [TextDocSlashOption] = [
        TextDocSlashOption(id: "text", kind: .text, title: "Text", subtitle: "Plain paragraph writing", badge: "T", section: "Basic blocks", keywords: "text body paragraph plain"),
        TextDocSlashOption(id: "h1", kind: .heading1, title: "Heading 1", subtitle: "Big section heading", badge: "H1", section: "Basic blocks", keywords: "heading 1 h1 title header"),
        TextDocSlashOption(id: "h2", kind: .heading2, title: "Heading 2", subtitle: "Medium section heading", badge: "H2", section: "Basic blocks", keywords: "heading 2 h2 section"),
        TextDocSlashOption(id: "h3", kind: .heading3, title: "Heading 3", subtitle: "Small section heading", badge: "H3", section: "Basic blocks", keywords: "heading 3 h3 subheading"),
        TextDocSlashOption(id: "h4", kind: .heading4, title: "Heading 4", subtitle: "Compact minor heading", badge: "H4", section: "Basic blocks", keywords: "heading 4 h4 small"),
        TextDocSlashOption(id: "todo", kind: .todoList, title: "To-do list", subtitle: "Interactive checklist items", badge: "checklist", section: "Basic blocks", keywords: "todo checklist checkbox"),
        TextDocSlashOption(id: "bullet", kind: .bulletList, title: "Bulleted list", subtitle: "Simple bulleted list", badge: "list.bullet", section: "Basic blocks", keywords: "bullet list unordered"),
        TextDocSlashOption(id: "number", kind: .numberedList, title: "Numbered list", subtitle: "Ordered numbered steps", badge: "list.number", section: "Basic blocks", keywords: "numbered list ordered"),
        TextDocSlashOption(id: "divider", kind: .divider, title: "Divider", subtitle: "Visual horizontal separator", badge: "minus", section: "Basic blocks", keywords: "divider line hr separator"),
        TextDocSlashOption(id: "mono", kind: .monospaced, title: "Monospaced", subtitle: "Fixed-width monospace block", badge: "chevron.left.forwardslash.chevron.right", section: "Basic blocks", keywords: "mono monospace fixed width"),
        TextDocSlashOption(id: "table", kind: .table, title: "Table", subtitle: "3 × 3, custom size or Excel worksheet", badge: "tablecells", section: "Insert & Tools", keywords: "table grid cells excel xlsx"),
        TextDocSlashOption(id: "image", kind: .image, title: "Photo Library", subtitle: "Add movable & text-wrapping photo", badge: "photo", section: "Insert & Tools", keywords: "image photo picture wrap"),
        TextDocSlashOption(id: "link", kind: .link, title: "Link", subtitle: "Insert clickable URL link", badge: "link", section: "Insert & Tools", keywords: "link url web hyperlink"),
        TextDocSlashOption(id: "audio", kind: .audio, title: "Record Audio", subtitle: "Record synced voice/lecture audio", badge: "mic", section: "Insert & Tools", keywords: "audio mic voice record"),
        TextDocSlashOption(id: "calc", kind: .calculator, title: "Calculator", subtitle: "Open floating +/- calculator", badge: "plus.forwardslash.minus", section: "Insert & Tools", keywords: "calculator math"),
        TextDocSlashOption(id: "customTable", kind: .customTable, title: "Custom Table", subtitle: "Select a grid size or import a worksheet", badge: "tablecells.badge.ellipsis", section: "Insert & Tools", keywords: "custom size spreadsheet"),
        TextDocSlashOption(id: "file", kind: .file, title: "Choose Image File", subtitle: "Import an image from Files", badge: "folder", section: "Insert & Tools", keywords: "file image png jpeg"),
        TextDocSlashOption(id: "scan", kind: .scan, title: "Scan Document", subtitle: "Capture pages with the camera", badge: "doc.viewfinder", section: "Insert & Tools", keywords: "scan camera"),
        TextDocSlashOption(id: "excerpt", kind: .excerpt, title: "Paste Linked Excerpt", subtitle: "Keep the link to the source note", badge: "doc.on.clipboard", section: "Insert & Tools", keywords: "excerpt clipboard paste"),
        TextDocSlashOption(id: "page", kind: .page, title: "Page", subtitle: "Insert a named page with a child paragraph", badge: "doc.text", section: "Structure & content", keywords: "page subpage child"),
        TextDocSlashOption(id: "toggle", kind: .toggle, title: "Toggle", subtitle: "Insert a collapsible section", badge: "chevron.down.circle", section: "Structure & content", keywords: "toggle section fold collapse"),
        TextDocSlashOption(id: "task", kind: .task, title: "Create or Edit Task", subtitle: "Add details, dates or a reminder", badge: "checkmark.circle", section: "Structure & content", keywords: "task priority reminder due"),
        TextDocSlashOption(id: "template", kind: .template, title: "Content Templates", subtitle: "Insert a layout or manage template status", badge: "doc.on.doc", section: "Structure & content", keywords: "template content layout"),
        TextDocSlashOption(id: "code", kind: .code, title: "Code Snippet", subtitle: "Insert a source card with a language", badge: "chevron.left.forwardslash.chevron.right", section: "Structure & content", keywords: "code snippet source"),
        TextDocSlashOption(id: "equation", kind: .equation, title: "Equation", subtitle: "Write mathematical notation", badge: "function", section: "Structure & content", keywords: "equation formula latex math"),
        TextDocSlashOption(id: "pageBreak", kind: .pageBreak, title: "Page Break", subtitle: "Start a new printed page", badge: "rectangle.split.1x2", section: "Structure & content", keywords: "break pagebreak"),
        TextDocSlashOption(id: "whiteboard", kind: .whiteboard, title: "Whiteboard", subtitle: "Embed a new or existing drawing", badge: "scribble.variable", section: "Structure & content", keywords: "whiteboard board drawing sketch"),
        TextDocSlashOption(id: "collection", kind: .collection, title: "Collection", subtitle: "Place a shared saved view", badge: "rectangle.stack.badge.plus", section: "Collections", keywords: "collection database"),
        TextDocSlashOption(id: "gallery", kind: .gallery, title: "Gallery", subtitle: "Choose a saved Gallery view", badge: "square.grid.2x2", section: "Collections", keywords: "gallery cards"),
        TextDocSlashOption(id: "kanban", kind: .kanban, title: "Kanban", subtitle: "Choose a saved Kanban view", badge: "rectangle.split.3x1", section: "Collections", keywords: "kanban board columns"),
        TextDocSlashOption(id: "manage", kind: .manage, title: "Manage Collections", subtitle: "Review placements in this note", badge: "rectangle.stack", section: "Collections", keywords: "manage placements")
    ]

    static func filtered(query: String, scan: Bool = true, excerpt: Bool = true,
                         manage: Bool = true, recording: Bool = false) -> [Self] {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.hasPrefix("/") { q.removeFirst() }
        if let size = TableDimensions(query: q) {
            return [Self(id: "table-\(q)", kind: .table,
                         title: "\(size.rows) × \(size.columns) table",
                         subtitle: "\(size.rows) rows · \(size.columns) columns", badge: "tablecells",
                         section: "Insert & Tools", keywords: q)]
        }
        var exact = [Self](), matches = [Self]()
        for var item in allOptions {
            if (item.kind == .scan && !scan) || (item.kind == .excerpt && !excerpt) ||
                (item.kind == .manage && !manage) { continue }
            if recording && item.kind == .audio {
                item = Self(id: item.id, kind: .audio, title: "Stop Recording", subtitle: "Save this audio track",
                            badge: "stop.circle", section: item.section, keywords: item.keywords + " audio stop")
            }
            if q.isEmpty { matches.append(item); continue }
            let label = item.title.lowercased()
            let terms = item.keywords.split(separator: " ")
            if item.id.lowercased() == q || label == q || terms.contains(Substring(q)) {
                exact.append(item)
            } else if label.contains(q) || item.keywords.contains(q) {
                matches.append(item)
            }
        }
        return exact + matches
    }

    static func moved(_ current: Int, by delta: Int, count: Int) -> Int {
        count > 0 ? ((current + delta) % count + count) % count : 0
    }

    var formatting: TextDocFormatCommand? {
        switch kind {
        case .text: return .applyBlockStyle(.body)
        case .heading1: return .applyBlockStyle(.heading1)
        case .heading2: return .applyBlockStyle(.heading2)
        case .heading3: return .applyBlockStyle(.heading3)
        case .heading4: return .applyBlockStyle(.heading4)
        case .monospaced: return .applyBlockStyle(.monospaced)
        case .todoList: return .toggleChecklist
        case .bulletList: return .toggleBulletList
        case .numberedList: return .toggleNumberedList
        case .divider: return .insertDivider
        default: return nil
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
        guard !query.contains("/"), query.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return Self(slashLocation: end - query.utf16.count - 1, matchLength: query.utf16.count + 1,
                    query: query, caretRect: caret)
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
        if let slash {
            guard TextDocSlashState.detect(live.rich.string as NSString, selection: current,
                                           caret: slash.caretRect) == slash else { throw TextBlockError.stale }
        }
    }

    func prepared(_ note: VeritasDocument) throws -> (VeritasDocument, TextBlockSnapshot) {
        try checkBody(note)
        guard source.noteID == note.id, note.layoutMode == .textDocument, note.deletedAt == nil,
              note.textBlocks == nil || note.textBlocks == source.index.blocks else { throw TextBlockError.stale }
        guard let slash else { return (note, source) }
        guard TextDocSlashState.detect(source.rich.string as NSString, selection: selection,
                                       caret: slash.caretRect) == slash else { throw TextBlockError.stale }
        let rich = NSMutableAttributedString(attributedString: source.rich)
        rich.deleteCharacters(in: slash.range)
        let index = TextBlockIndex(rich.string, saved: source.index.blocks)
        guard index.blocks == source.index.blocks else { throw TextBlockError.stale }
        var updated = note
        updated.textBlocks = index.blocks
        let shifted = anchors.mapValues { CollectionPlacement.shiftedTextIndex($0, replacing: slash.range, withLength: 0) }
        updated.updateCollectionTextOffsets(shifted)
        for (i, item) in note.images.enumerated() where item.isAnchored {
            updated.images[i].anchorCharIndex = shifted[item.id] ?? item.anchorCharIndex
        }
        for (i, item) in note.tables.enumerated() where item.isAnchored {
            updated.tables[i].anchorCharIndex = shifted[item.id] ?? item.anchorCharIndex
        }
        return (updated, TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: slash.slashLocation))
    }
}

struct DocsInsertPanel: View {
    let options: [TextDocSlashOption]
    let highlighted: Int
    let slash: Bool
    let availableHeight: CGFloat
    @Binding var query: String
    let move: (Int) -> Void
    let accept: () -> Void
    let choose: (TextDocSlashOption) -> Void
    let clear: () -> Void
    let close: () -> Void
    @Binding var expanded: Bool
    private var common: [TextDocSlashOption] {
        let kinds: [TextDocSlashOption.Kind] = [.table, .image, .todoList, .page, .link, .task, .code, .collection, .audio]
        return kinds.compactMap { kind in options.first { $0.kind == kind } }
    }

    var body: some View {
        VStack(spacing: 0) {
            if slash || expanded {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    if slash {
                        Text("/" + query).lineLimit(1).font(.body.monospaced())
                        Spacer(minLength: 2)
                    } else {
                        SearchField(query: $query, move: move, accept: accept, close: close)
                        .frame(height: 44)
                    }
                    if !query.isEmpty {
                        Button("Clear", action: clear).font(.subheadline).frame(minHeight: 44)
                    }
                    closeButton
                }.padding(.leading, 14)
                Divider()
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
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .accessibilityAction(.escape) { close() }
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
                LazyVStack(alignment: .leading, spacing: 2) {
                    if options.isEmpty {
                        Text("No matches. Try table, /3x4 or page.")
                            .foregroundStyle(.secondary).font(.subheadline).padding(12)
                    }
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, option in
                        if query.isEmpty && (i == 0 || options[i - 1].section != option.section) {
                            Text(option.section).font(.caption.bold()).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.top, 8)
                        }
                        row(option, selected: highlighted == i).id(option.id)
                    }
                }
            }
            .frame(height: min(max(60, availableHeight * 0.62 - 60), min(344, CGFloat(max(1, options.count)) * 72 + 16)))
            .onChange(of: highlighted) { _, i in
                if options.indices.contains(i) { proxy.scrollTo(options[i].id, anchor: .center) }
            }
            .onChange(of: query) { _, _ in
                if let first = options.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private func row(_ option: TextDocSlashOption, selected: Bool) -> some View {
        Button { choose(option) } label: {
            HStack(spacing: 12) {
                Group {
                    if ["T", "H1", "H2", "H3", "H4"].contains(option.badge) { Text(option.badge).bold() }
                    else { Image(systemName: option.badge) }
                }
                .font(.body).frame(width: 34, height: 34)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title).font(.subheadline.weight(.semibold))
                    Text(option.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "return").foregroundStyle(.tint).accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading).padding(9).frame(minHeight: 48)
            .background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The receiving field owns navigation. While composing, defer to the IME.
    private struct SearchField: UIViewRepresentable {
        @Binding var query: String
        let move: (Int) -> Void
        let accept: () -> Void
        let close: () -> Void

        final class Field: UITextField, UITextFieldDelegate {
            var owner: SearchField?
            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil { becomeFirstResponder() }
            }
            @objc func changed() {
                if markedTextRange == nil { owner?.query = text ?? "" }
            }
            override var keyCommands: [UIKeyCommand]? {
                guard markedTextRange == nil else { return super.keyCommands }
                return [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputEscape].map {
                    let key = UIKeyCommand(input: $0, modifierFlags: [], action: #selector(route(_:)))
                    key.wantsPriorityOverSystemBehavior = true
                    return key
                } + (super.keyCommands ?? [])
            }
            @objc func route(_ sender: UIKeyCommand) {
                guard markedTextRange == nil else { return }
                if sender.input == UIKeyCommand.inputEscape { owner?.close() }
                else { owner?.move(sender.input == UIKeyCommand.inputUpArrow ? -1 : 1) }
            }
            func textFieldShouldReturn(_ textField: UITextField) -> Bool {
                guard markedTextRange == nil else { return true }
                owner?.accept()
                return false
            }
        }

        func makeUIView(context: Context) -> Field {
            let field = Field()
            field.placeholder = "Search or type /3x4"
            field.accessibilityLabel = "Search insert commands"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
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
