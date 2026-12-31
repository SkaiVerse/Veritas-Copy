import UIKit
import DocumentModel

/// Freeze before presenting the sheet, while TextKit still owns the selection.
/// No references back to the live pane or to a different pane's editor.
struct DocsExportSource: Identifiable {
    typealias Fragment = DocsExportPlan.Fragment
    let id = UUID()
    let initialFormat: DocsExportFormat
    let reviewBackup: Bool
    let document: VeritasDocument
    private let committed: VeritasDocument
    private let origin: DocsInsertionOrigin?
    private let revision: Int

    func matches(_ live: VeritasDocument, origin: DocsInsertionOrigin, revision: Int) -> Bool {
        self.origin == origin && self.revision == revision && live == committed
    }
    private(set) var folderCard: NoteCardSummary?

    @MainActor static func folder(_ card: NoteCardSummary, mounted: Set<UUID>,
                                  store: VeritasLibraryStore) throws -> Self {
        let (_, _, note) = try DocsFolderChange.checked(card, mounted: mounted, store: store)
        let snapshot = try DocsCapture.snapshot(note)
        guard var source = Self(document: note, snapshot: snapshot, route: DocsPageRoute()) else {
            throw DocsNavigationError.changed
        }
        source.folderCard = card
        return source
    }

    static func selectedBlocks(_ ids: Set<UUID>, layout: DocsDirectLayout, document: VeritasDocument,
                               live: TextBlockSnapshot, origin: DocsInsertionOrigin, revision: Int,
                               format: DocsExportFormat, reviewBackup: Bool) -> Self? {
        let captured = layout.session.snapshot
        guard !ids.isEmpty, layout.route == origin.route,
              layout.accepts(document, revision: revision),
              live.noteID == captured.noteID, live.index.blocks == captured.index.blocks,
              live.rich.isEqual(to: captured.rich),
              ids.isSubset(of: Set(layout.rows.map(\.id))) else { return nil }
        let pick = layout.pick(ids)
        guard pick.count > 0 else { return nil }
        return Self(document: document, snapshot: live, route: origin.route, pick: pick,
                    origin: origin, revision: revision, initialFormat: format, reviewBackup: reviewBackup)
    }

    /// Check the entire saved value at delivery, including edits within one timestamp.
    func validateFolderDelivery(mounted: Set<UUID>, store: VeritasLibraryStore) throws {
        guard let folderCard else { return }
        let (_, _, note) = try DocsFolderChange.checked(folderCard, mounted: mounted, store: store)
        guard note == committed else { throw DocsNavigationError.changed }
    }

    let snapshot: TextBlockSnapshot
    let pageID: UUID?
    let selection: [Fragment]
    let rows: [UUID: Int]
    private let textSlices: [UUID: NSRange]

    init?(document: VeritasDocument, snapshot: TextBlockSnapshot, route: DocsPageRoute,
          range: NSRange? = nil, pick: DocsDirectLayout.Pick? = nil,
          origin: DocsInsertionOrigin? = nil, revision: Int = 0,
          initialFormat: DocsExportFormat = .pdf, reviewBackup: Bool = false) {
        self.initialFormat = initialFormat
        self.reviewBackup = reviewBackup
        let index = snapshot.index
        guard document.layoutMode == .textDocument, snapshot.noteID == document.id,
              snapshot.rich.length == index.length,
              Set(index.blocks.map(\.id)).count == index.blocks.count else { return nil }
        let lookup = Dictionary(uniqueKeysWithValues: index.blocks.enumerated().map { ($0.element.id, $0.offset) })
        if let page = route.current {
            guard let row = lookup[page], index.blocks[row].kind == .page else { return nil }
        }
        guard TextBlockIndex.valid(index.blocks), origin == nil || origin?.route == route else { return nil }
        var resolved = route
        _ = resolved.reconcile(index)
        guard resolved.path == route.path else { return nil }
        if let range {
            guard pick == nil, range.location != NSNotFound, range.location >= 0, range.location <= index.length,
                  range.length >= 0, range.length <= index.length - range.location else { return nil }
        }
        committed = document
        self.origin = origin
        self.revision = revision
        var frozen = document
        frozen.textBlocks = index.blocks
        self.document = frozen
        self.snapshot = snapshot
        rows = lookup
        pageID = route.current
        let flow = DocsPageFlow(index, route: route)
        var selected = [Fragment]()
        var slices = [UUID: NSRange]()
        if let pick {
            guard pick.covered.allSatisfy({ index.blocks.indices.contains($0) }) else { return nil }
            var found = Set<UUID>()
            // Only requested placements and visible, explicitly covered blocks.
            // Never traverse a page card to infer consent to export its children.
            var objects = [Int: [Fragment]]()
            func add(_ id: UUID, _ offset: Int?, _ part: Fragment) {
                guard let offset, (0...index.length).contains(offset) else { return }
                let row = index.index(at: offset)
                guard pick.covered.contains(row) || pick.placementIDs.contains(id) else { return }
                guard !flow.hidden.contains(row), !flow.previews.contains(row) else { return }
                found.insert(id)
                objects[row, default: []].append(part)
            }
            for table in frozen.tables where table.isAnchored { add(table.id, table.anchorCharIndex, .table(table)) }
            for photo in frozen.images where photo.isAnchored { add(photo.id, photo.anchorCharIndex, .image(photo)) }
            for (i, link) in frozen.collectionReferences.enumerated() {
                if case .text(let offset) = link.placement?.anchor {
                    add(link.id, offset, .collection(link, index: i))
                } else if link.placement == nil && pick.placementIDs.contains(link.id) {
                    add(link.id, 0, .collection(link, index: i))
                }
            }
            let media = DocsMediaFlowOrder.project(files: frozen.docsFiles ?? [], links: frozen.docsLinkCards ?? [],
                                                   sketches: frozen.docsSketches ?? [], index: index,
                                                   flow: flow, isRoot: route.current == nil)
            for item in media.owned {
                guard let owner = item.blockID, let row = lookup[owner], pick.covered.contains(row) else { continue }
                switch item {
                case .file(let file): objects[row, default: []].append(.file(file))
                case .link(let link):
                    if link.validURL != nil { objects[row, default: []].append(.linkCard(link)) }
                case .sketch(let sketch): objects[row, default: []].append(.sketch(sketch))
                }
            }
            for row in flow.visible {
                let block = index.blocks[row]
                if pick.covered.contains(row) {
                    let text = snapshot.titles[row]
                    switch block.content {
                    case .code(let language, let source):
                        let label = DocsCodeLanguage.resolved(id: block.codeLanguageID, fallback: language).displayName
                        selected.append(.codeBlock(language: label, source: source))
                    case .equation(let source): selected.append(.equationBlock(source: source))
                    case .pageBreak:
                        if !text.isEmpty {
                            selected.append(.line(text: text, blockID: block.id, isDone: text.hasPrefix("☑ "), depth: 0))
                        }
                        selected.append(.pageBreak(blockID: block.id))
                    case .whiteboard(let id): selected.append(.whiteboardBadge(title: text, targetID: id))
                    case nil: selected.append(.line(text: text, blockID: block.id, isDone: text.hasPrefix("☑ "), depth: 0))
                    }
                }
                guard !flow.previews.contains(row) else { continue }
                selected.append(contentsOf: objects[row] ?? [])
            }
            guard !selected.isEmpty, pick.placementIDs.isSubset(of: found) else { return nil }
        } else if let range, range.length > 0 {
            let plain = snapshot.rich.string as NSString
            var hasText = false
            for row in flow.visible {
                let overlap = NSIntersectionRange(index.range(row), range)
                guard overlap.length > 0 else { continue }
                let text = plain.substring(with: overlap).trimmingCharacters(in: .newlines)
                    .replacingOccurrences(of: "\u{FFFC}", with: "---")
                let id = index.blocks[row].id
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasText = true }
                slices[id] = overlap
                selected.append(.line(text: text, blockID: id, isDone: text.hasPrefix("\u{2611} "), depth: 0))
            }
            guard hasText else { return nil }
        }
        textSlices = slices
        selection = selected
    }

    /// Compare the committed representation, including the three-character
    /// divider projection. Never persist synthesized block IDs from a preview.
    @MainActor
    func fullBackupDocument() throws -> VeritasDocument {
        guard committed.richBodyPlainText == TextBlockRTF.prepare(snapshot.rich).1,
              committed.textBlocks?.isEmpty != false || committed.textBlocks == snapshot.index.blocks else {
            throw DocsExportArchive.Failure.document
        }
        return committed
    }

    var initialScope: DocsExportScope {
        if !selection.isEmpty { return .selection }
        return pageID == nil ? .wholeDocument : .activePage
    }

    func title(_ scope: DocsExportScope) -> String {
        switch scope {
        case .selection: return "Selection"
        case .activePage:
            guard let id = pageID, let row = rows[id], !snapshot.titles[row].isEmpty else { return "Untitled Page" }
            return snapshot.titles[row]
        case .wholeDocument: return document.title.isEmpty ? "Untitled Document" : document.title
        }
    }

    func fragments(_ options: DocsExportOptions, includeSubpages: Bool) -> [Fragment] {
        if options.scope == .selection { return selection }
        return DocsExportPlan.build(document: document, title: options.showTitle ? title(options.scope) : "Parent", body: snapshot.rich.string,
                                    scope: options.scope, activePageID: pageID,
                                    newPagePerSubpage: options.newPagePerSubpage,
                                    includeCollectionPreviews: true, includeSubpages: includeSubpages).fragments
    }

    /// Copy only portable emphasis. Never copy an attachment, internal link, hidden
    /// attribute or a neighbouring range from the original RTF.
    func emphasis(for blockID: UUID?, text: String, onto target: NSMutableAttributedString, base: UIFont,
                  selectionOnly: Bool) {
        guard let id = blockID, let row = rows[id], !text.isEmpty else { return }
        let range = selectionOnly ? (textSlices[id] ?? snapshot.index.range(row)) : snapshot.index.range(row)
        guard text.utf16.count <= range.length else { return }
        let source = NSRange(location: range.location, length: text.utf16.count)
        guard (snapshot.rich.string as NSString).substring(with: source) == text else { return }
        snapshot.rich.enumerateAttributes(in: source) { attrs, span, _ in
            let local = NSRange(location: span.location - source.location, length: span.length)
            if let font = attrs[.font] as? UIFont {
                let original = font.fontDescriptor.symbolicTraits
                let emphasis = original.intersection([.traitBold, .traitItalic])
                let mono = original.contains(.traitMonoSpace) || font.familyName == "Menlo"
                if mono || !emphasis.isEmpty {
                    let face = mono ? UIFont.monospacedSystemFont(ofSize: base.pointSize, weight: .regular) : base
                    let traits = face.fontDescriptor.symbolicTraits.union(emphasis)
                    let descriptor = face.fontDescriptor.withSymbolicTraits(traits) ?? face.fontDescriptor
                    target.addAttribute(.font, value: UIFont(descriptor: descriptor, size: base.pointSize), range: local)
                }
            }
            for key in [NSAttributedString.Key.underlineStyle, .strikethroughStyle] {
                if let value = attrs[key] as? NSNumber, value.intValue != 0 {
                    target.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: local)
                }
            }
        }
    }
}

struct DocsExportRows: Equatable, Sendable {
    let collectionID: UUID
    let viewID: UUID
    let revision: UUID
    let title: String
    let headings: [String]
    let records: [[String]]
    let count: Int
    let fieldCount: Int
    let shortened: Bool

    init(item: VeritasCollection, viewID: UUID) throws {
        try item.validate()
        collectionID = item.id
        self.viewID = viewID
        revision = item.revision
        guard item.deletedAt == nil, var view = item.views.first(where: { $0.id == viewID }) else {
            throw CollectionExportError.unavailable
        }
        view.configuration.summaries = []
        let result = try CollectionViewEvaluator.evaluate(item, view: view)
        guard !result.fields.isEmpty else { throw CollectionExportError.noFields }
        let fields = result.fields.prefix(8)
        var clipped = false
        func clean(_ value: String) -> String {
            let text = value.components(separatedBy: .controlCharacters).joined(separator: " ")
            if text.count <= 160 { return text }
            clipped = true
            return String(text.prefix(159)) + "…"
        }
        var seen = Set<UUID>()
        var output = [[String]]()
        for group in result.visibleGroups(in: view) {
            for row in group.rows where seen.insert(row.id).inserted {
                try Task.checkCancellation()
                guard output.count < 20 else { continue }
                let record = item.records[row.index]
                output.append(fields.map { field in clean(field.display(record.values[field.id]) ?? "") })
            }
        }
        title = clean(item.name) + " · " + clean(view.name)
        headings = fields.map { clean($0.name) }
        fieldCount = result.fields.count
        records = output
        count = seen.count
        shortened = clipped
    }

    var label: String {
        "\(title) — \(records.count) of \(count) records, \(headings.count) of \(fieldCount) fields" +
            (shortened ? " (long values shortened)" : "")
    }

    var text: String {
        ([label] + ([headings] + records).map { $0.joined(separator: "  |  ") }).joined(separator: "\n")
    }

    static let unavailable = "Collection preview unavailable. Check the saved view and its visible fields."

    static func load(_ references: [CollectionReference], store: CollectionStore) async throws -> [UUID: Self] {
        var results = [UUID: Self]()
        for (id, links) in Dictionary(grouping: references, by: \.collectionID) {
            try Task.checkCancellation()
            guard let item = try? await store.load(id: id), item.id == id else { continue }
            for (viewID, placements) in Dictionary(grouping: links, by: \.viewID) {
                try Task.checkCancellation()
                guard let rows = try? Self(item: item, viewID: viewID) else { continue }
                for placement in placements { results[placement.id] = rows }
            }
        }
        try Task.checkCancellation()
        return results
    }
}
