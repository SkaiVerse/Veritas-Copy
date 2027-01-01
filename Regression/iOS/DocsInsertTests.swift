import XCTest
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsInsertTests: XCTestCase {
    @MainActor
    func testWritingAfterOwnedPreviewsDoesNotInventOffsets() throws {
        let board = TextBlockContent.whiteboard(UUID())
        XCTAssertEqual(DocsWritingBoundary.anchorText(board), "")
        for isBoard in [true, false] {
            let block = TextBlock(content: isBoard ? board : nil)
            let text = isBoard ? "" : "Caption"
            let index = TextBlockIndex(text, saved: [block])
            let placement = TextDocAnchoredObject(id: isBoard ? block.id : UUID(), charIndex: -1,
                height: 180, gap: 8, mediaOwner: isBoard ? nil : block.id)
            let live = TextDocAnchoredObject.visible([placement], blockIndex: index,
                flow: DocsPageFlow(), pendingOffsets: nil)
            let gap = try XCTUnwrap(DocsWritingBoundary.after(placement.id, in: index,
                text: text as NSString, flow: DocsPageFlow(), visible: live, offsets: [:]))
            let edit = try gap.edit("Next", in: index, text: text as NSString, anchors: [:])
            XCTAssertEqual(edit.index.blocks.first, block)
            XCTAssertEqual(edit.index.blocks.count, 2)
            XCTAssertEqual(edit.replacement, "\nNext")
            XCTAssertTrue(edit.offsets.isEmpty)
            let stale = TextDocAnchoredObject(id: UUID(), charIndex: 0, height: 180, gap: 8, mediaOwner: UUID())
            XCTAssertNil(DocsWritingBoundary.after(stale.id, in: index, text: text as NSString,
                flow: DocsPageFlow(), visible: [stale], offsets: [:]))
        }
    }

    func testRecordOptionsDoNotPromiseLibraryBoardLinks() {
        let nested = TextDocSlashOption.filtered(query: "whiteboard", directBoards: true, privateBoardsOnly: true)
        let ordinary = TextDocSlashOption.filtered(query: "whiteboard", directBoards: true)
        XCTAssertEqual(nested.map(\.id), ordinary.map(\.id))
        XCTAssertEqual(nested.last?.subtitle, "Name a new private board for this page")
        XCTAssertEqual(ordinary.last?.subtitle, "Name a new board or link an existing one")
        XCTAssertFalse(TextDocSlashOption.filtered(query: "existing", directBoards: true,
                                                    privateBoardsOnly: true).contains { $0.kind == .whiteboard })
    }

    @MainActor func testModernBoardInsertsDirectlyAndRetainsNamedCreationAndLinking() throws {
        let matches = TextDocSlashOption.filtered(query: "/whiteboard", directBoards: true)
        XCTAssertEqual(matches.map(\.id), ["whiteboard", "board-options"])
        let primary = try XCTUnwrap(matches.first)
        guard case .insert(.board(let id, let title)) = primary.editorRoute(modern: true) else {
            return XCTFail("Whiteboard should insert a new private block")
        }
        XCTAssertNil(id)
        XCTAssertEqual(title, "Whiteboard")
        guard case .picker = primary.editorRoute(modern: false),
              case .picker = matches[1].editorRoute(modern: true) else { return XCTFail("Lost board picker") }
        let menu = DocsPlusButton.items(TextDocSlashOption.filtered(query: "", directBoards: true)) { _ in }
        let more = try XCTUnwrap(menu.first as? UIMenu)
        XCTAssertEqual(more.children.map(\.title).filter { $0.hasPrefix("Whiteboard") },
                       ["Whiteboard", "Whiteboard Options"])
    }

    @MainActor func testLiveTextHasItsOwnActionOnlyWhenSupported() throws {
        let options = TextDocSlashOption.filtered(query: "", camera: true)
        var captures = 0
        let menu = DocsPlusButton.items(options, liveText: true) { choice in
            if case .liveText = choice { captures += 1 }
        }
        XCTAssertEqual(menu.map(\.title), ["More", "Camera", "Live Text", "File", "Scan", "Gallery"])
        XCTAssertEqual(captures, 0)
        let button = UIButton(type: .system)
        button.addAction(try XCTUnwrap(menu[2] as? UIAction), for: .touchUpInside)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(captures, 1)
    }

    @MainActor func testCameraAvailabilityKeepsGalleryAndScanDistinct() throws {
        let options = TextDocSlashOption.filtered(query: "", camera: true)
        var selected = [String]()
        let menu = DocsPlusButton.items(options) { choice in
            if case .command(let item) = choice { selected.append(item.id) }
        }
        XCTAssertEqual(menu.map(\.title), ["More", "Camera", "File", "Scan", "Gallery"])
        let button = UIButton(type: .system)
        for item in [menu[1], menu[4]] {
            let action = try XCTUnwrap(item as? UIAction)
            button.addAction(action, for: .touchUpInside)
            button.sendActions(for: .touchUpInside)
            button.removeAction(action, for: .touchUpInside)
        }
        XCTAssertEqual(selected, ["camera-photo", "image"])
        XCTAssertFalse(TextDocSlashOption.filtered(query: "camera").contains { $0.id == "camera-photo" })
        XCTAssertTrue(TextDocSlashOption.filtered(query: "/camera", camera: true).contains { $0.id == "camera-photo" })
    }

    @MainActor
    func testB04PlusTreeSeparatesCollectionFromMediaAndOrdinaryTable() throws {
        var selected = [TextDocSlashOption.Kind]()
        let menu = DocsPlusButton.items(TextDocSlashOption.filtered(query: "")) { selection in
            if case .command(let option) = selection { selected.append(option.kind) }
        }
        XCTAssertEqual(menu.map(\.title), ["More", "File", "Scan", "Gallery"])
        let more = try XCTUnwrap(menu.first as? UIMenu)
        XCTAssertEqual(Array(more.children.prefix(5).map(\.title)),
                       ["Text Styles", "Nested Content", "Separators", "Collection", "Table"])
        let collection = try XCTUnwrap(more.children[3] as? UIMenu)
        XCTAssertEqual(collection.children.map(\.title), ["Table", "Gallery", "Kanban"])
        XCTAssertTrue(more.children.contains { $0.title == "All Commands" })
        XCTAssertTrue(more.children.contains { $0.title == "Quick Insert" })
        let button = UIButton(type: .system)
        for item in collection.children + [more.children[4], menu[3]] {
            let action = try XCTUnwrap(item as? UIAction)
            button.addAction(action, for: .touchUpInside)
            button.sendActions(for: .touchUpInside)
            button.removeAction(action, for: .touchUpInside)
        }
        XCTAssertEqual(selected, [.collection, .gallery, .kanban, .table, .image])
        let unavailable = DocsPlusButton.items(TextDocSlashOption.filtered(query: "", scan: false)) { _ in }
        XCTAssertFalse(unavailable.contains { $0.title == "Scan" })
    }

    @MainActor
    func testAuditEachCommandFamilyHasDistinctIdentityAndCategoryRecovery() {
        let all = TextDocSlashOption.allOptions
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertGreaterThanOrEqual(all.count, 55)
        for option in all {
            var menu = DocsInsertNavigation()
            menu.enter(option.category)
            let query = "/" + option.id
            let ranked = TextDocSlashOption.filtered(query: query)
            XCTAssertEqual(menu.results(in: ranked, query: query).first?.id, option.id, query)
            XCTAssertTrue(menu.results(in: all, query: "").contains { $0.id == option.id })
            menu.back()
            XCTAssertNil(menu.category)
        }
        let disabled = TextDocSlashOption.filtered(query: "", scan: false, excerpt: false, manage: false)
        XCTAssertTrue(Set(disabled.map(\.id)).isDisjoint(with: ["scan", "excerpt", "manage"]))
        let cells = DocsCellSlashCommand.allCases
        XCTAssertEqual(Set(cells.map(\.code)).count, cells.count)
        XCTAssertGreaterThanOrEqual(cells.count, 13)
        XCTAssertEqual(Set(TableFormulaEditor.functions).count, TableFormulaEditor.functions.count)
        XCTAssertGreaterThanOrEqual(TableFormulaEditor.functions.count, 27)
    }

    @MainActor
    func testR2OrderedCommandFamiliesAcrossCategories() throws {
        let expected = [
            ("co", "collection"), ("col", "collection"), ("coll", "collection"), ("collection", "collection"),
            ("collapse", "toggle"), ("code", "code"), ("content", "template"), ("ga", "gallery"),
            ("kan", "kanban"), ("tab", "table"), ("3x4", "table-3x4"), ("page", "page"),
            ("page c", "card"), ("brea", "pageBreak"), ("collection g", "gallery"),
            ("gallery collection", "gallery"), ("kanban c", "kanban"), ("table collection", "collection")
        ]
        var menu = DocsInsertNavigation()
        menu.enter("Structure")
        for (query, id) in expected {
            let text = "/" + query
            let state = try XCTUnwrap(TextDocSlashState.detect(text as NSString,
                selection: NSRange(location: text.utf16.count, length: 0)))
            let results = TextDocSlashOption.filtered(query: state.query, scan: false, excerpt: false, manage: false)
            menu.queryChanged()
            XCTAssertEqual(menu.results(in: results, query: query).first?.id, id, query)
            XCTAssertEqual(Set(results.map(\.id)).count, results.count, query)
            XCTAssertEqual(menu.highlight, 0)
        }
        for query in ["coll", "colle", "collect", "collecti", "collectio", "collection"] {
            let results = TextDocSlashOption.filtered(query: query)
            XCTAssertEqual(results.prefix(3).map(\.id), ["collection", "gallery", "kanban"])
            for item in results.prefix(3) {
                XCTAssertNotNil(UIImage(systemName: (item.layout ?? .table).symbol))
            }
        }
        XCTAssertEqual(TextDocSlashOption.filtered(query: "/tab").prefix(9).map(\.id),
                       ["table"] + (2...9).map { "table-\($0)x\($0)" })
        for query in ["scan", "excerpt", "manage"] {
            XCTAssertTrue(TextDocSlashOption.filtered(query: query, scan: false, excerpt: false, manage: false).isEmpty)
        }
    }

    @MainActor
    func testR2SameOffsetStackSplitsOnlyOnEditAndKeepsUnicode() throws {
        let text = "אב😀\r\nNext"
        let index = TextBlockIndex(text)
        let left = UUID(), right = UUID(), later = UUID()
        let anchors = [left: 4, right: 4, later: 6]
        let visible = [left, right, later].map {
            TextDocAnchoredObject(id: $0, charIndex: anchors[$0]!, height: 60, gap: 10)
        }
        let gap = try XCTUnwrap(DocsWritingBoundary.after(left, in: index, text: text as NSString,
            flow: DocsPageFlow(), visible: visible, offsets: anchors))
        XCTAssertEqual(gap.right, right)
        XCTAssertEqual(gap.selection.location, 4)
        let value = "ب😀\r\né"
        let edit = try gap.edit(value, in: index, text: text as NSString, anchors: anchors)
        XCTAssertEqual(edit.replacement, "\nب😀\né\n")
        XCTAssertEqual(edit.caret, 10)
        XCTAssertEqual(edit.offsets, [left: 4, right: 11, later: 13])
        XCTAssertEqual(edit.index.starts, [0, 5, 9, 11, 13])
        XCTAssertEqual(edit.index.blocks.first, index.blocks.first)
        XCTAssertEqual(edit.index.blocks.last, index.blocks.last)
        XCTAssertThrowsError(try gap.edit("x", in: index, text: text as NSString, anchors: [left: 4]))
        // Before an object, normal replacement, paste and deletion still use
        // the shared UTF-16 transform exactly once.
        let before = NSRange(location: 4, length: 0)
        XCTAssertEqual(CollectionPlacement.shiftedTextIndex(4, replacing: before, withLength: 3), 7)
        let across = NSRange(location: 2, length: 4)
        XCTAssertEqual(CollectionPlacement.shiftedTextIndex(4, replacing: across, withLength: 0), 2)
        XCTAssertEqual(CollectionPlacement.shiftedTextIndex(6, replacing: across, withLength: 2), 4)
    }

    @MainActor
    func testR2ReuseRespectsFoldedSubtreesPageDepthAndOccupiedBlanks() throws {
        let blocks = [TextBlock(kind: .page), TextBlock(kind: .section, depth: 1), TextBlock(depth: 2),
                      TextBlock(depth: 1), TextBlock(depth: 1), TextBlock()]
        let text = "Page\nSection\nChild\n\n\nOutside"
        let index = TextBlockIndex(text, saved: blocks)
        let route = DocsPageRoute(path: [blocks[0].id], folded: [blocks[1].id])
        let flow = DocsPageFlow(index, route: route)
        let heading = TextDocAnchoredObject(id: UUID(), charIndex: 0, height: 40, gap: 8)
        let child = try XCTUnwrap(DocsWritingBoundary.after(heading.id, in: index, text: text as NSString,
            flow: flow, visible: [heading], offsets: [heading.id: 0]))
        let nested = try child.edit("inside", in: index, text: text as NSString, anchors: [heading.id: 0])
        XCTAssertEqual(nested.index.blocks[1].depth, 1)
        XCTAssertEqual(nested.index.blocks[2], blocks[1])
        XCTAssertEqual(nested.index.blocks.last, blocks.last)
        let first = TextDocAnchoredObject(id: UUID(), charIndex: index.starts[1], height: 40, gap: 8)
        let occupied = TextDocAnchoredObject(id: UUID(), charIndex: index.starts[3], height: 40, gap: 8)
        let gap = try XCTUnwrap(DocsWritingBoundary.after(first.id, in: index, text: text as NSString,
            flow: flow, visible: [first], offsets: [first.id: first.charIndex]))
        XCTAssertEqual(gap.parent, blocks[0].id)
        XCTAssertEqual(gap.reuse, blocks[3].id)
        let anchors = [first.id: first.charIndex, occupied.id: occupied.charIndex]
        let reserved = try XCTUnwrap(DocsWritingBoundary.after(first.id, in: index, text: text as NSString,
            flow: flow, visible: [first, occupied], offsets: anchors))
        XCTAssertNil(reserved.reuse)
        let edit = try reserved.edit("new", in: index, text: text as NSString, anchors: anchors)
        XCTAssertEqual(edit.index.blocks[2], blocks[2])
        XCTAssertEqual(edit.index.blocks[3].depth, 1)
        XCTAssertEqual(edit.index.blocks[4], blocks[3])
        XCTAssertEqual(edit.offsets[occupied.id], index.starts[3] + 4)
        let hidden = TextDocAnchoredObject(id: UUID(), charIndex: index.starts[2], height: 40, gap: 8)
        XCTAssertNil(DocsWritingBoundary.after(hidden.id, in: index, text: text as NSString, flow: flow,
                                               visible: [hidden], offsets: [hidden.id: hidden.charIndex]))
    }

    @MainActor
    func testR2PlusStagesOneStableBlankOnlyInCandidate() throws {
        var note = VeritasDocument(layoutMode: .textDocument)
        let rect = RectD(x: 0, y: 0, width: 250, height: 100)
        note.tables = [.init(rect: rect, placement: .anchored, anchorCharIndex: 0)]
        let index = TextBlockIndex("")
        note.textBlocks = index.blocks
        let item = TextDocAnchoredObject(id: note.tables[0].id, charIndex: 0, height: 100, gap: 10)
        let anchors = [item.id: 0]
        let gap = try XCTUnwrap(DocsWritingBoundary.after(item.id, in: index, text: "", flow: DocsPageFlow(),
                                                         visible: [item], offsets: anchors))
        let source = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: ""), caret: 0)
        let insert = DocsInsertion(source: source, selection: gap.selection, slash: nil, revision: 0,
                                   y: 120, anchors: anchors, boundary: gap)
        let first = try insert.prepared(note)
        let retry = try insert.prepared(note)
        XCTAssertEqual(first.1.index.blocks, retry.1.index.blocks)
        XCTAssertEqual(first.1.rich.string, "\n")
        XCTAssertEqual(first.1.offset, 1)
        XCTAssertEqual(first.0.tables[0].anchorCharIndex, 0)
        XCTAssertEqual(first.0.textBlocks, index.blocks + [gap.reserved])
        XCTAssertEqual(note.textBlocks, index.blocks)
        XCTAssertEqual(source.rich.length, 0)
    }

    func testCatalogueAndAliases() throws {
        let all = TextDocSlashOption.allOptions
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(all.prefix(31).filter { $0.formatting != nil }.count, 10)
        XCTAssertEqual(all.filter { $0.formatting != nil }.count, 27)
        XCTAssertEqual(all.count, TextDocSlashOption.Kind.allCases.count)
        for kind in TextDocSlashOption.Kind.allCases {
            XCTAssertEqual(all.filter { $0.kind == kind }.count, 1)
        }
        XCTAssertEqual(TextDocSlashOption.filtered(query: "").map(\.id), all.map(\.id))
        let examples: [(String, TextDocSlashOption.Kind)] = [
            ("body", .text), ("h1", .heading1), ("H2", .heading2), ("h3", .heading3), ("h4", .heading4),
            ("checklist", .todoList), ("bullet", .bulletList), ("number", .numberedList), ("hr", .divider),
            ("/mono", .monospaced), ("/code", .code), ("equation", .equation), ("photo", .image),
            ("file", .file), ("imagefile", .imageFile), ("sketch", .sketch), ("scan", .scan), ("excerpt", .excerpt), ("link", .link), ("audio", .audio),
            ("calc", .calculator), ("table", .table), ("custom", .customTable), ("/page", .page),
            ("/toggle", .toggle), ("/task", .task), ("template", .template), ("whiteboard", .whiteboard),
            ("pagebreak", .pageBreak), ("widepage", .widePage), ("collection", .collection), ("gallery", .gallery), ("kanban", .kanban),
            ("manage", .manage),
            ("bold", .bold),
            ("italic", .italic),
            ("underline", .underline),
            ("strike", .strike),
            ("callout", .callout),
            ("clear", .clear),
            ("yellow", .yellow),
            ("mint", .mint),
            ("unmark", .unmark),
            ("blue", .blue),
            ("red", .red),
            ("green", .green),
            ("serif", .serif),
            ("sans", .sans),
            ("larger", .larger),
            ("smaller", .smaller),
            ("focus", .focus),
            ("date", .date),
            ("today", .today),
            ("card", .card),
            ("group", .group)
        ]
        XCTAssertEqual(examples.count, all.count)
        for (query, kind) in examples {
            XCTAssertEqual(TextDocSlashOption.filtered(query: query).first?.kind, kind, query)
        }
        let limited = TextDocSlashOption.filtered(query: "", scan: false, excerpt: false, manage: false, recording: true)
        XCTAssertFalse(limited.contains { [.scan, .excerpt, .manage].contains($0.kind) })
        XCTAssertEqual(limited.first { $0.kind == .audio }?.title, "Stop Recording")
        XCTAssertEqual(all.first { $0.kind == .gallery }?.layout, .gallery)
        XCTAssertEqual(all.first { $0.kind == .kanban }?.layout, .kanban)
        XCTAssertNil(all.first { $0.kind == .collection }?.layout)
        for kind in [TextDocSlashOption.Kind.collection, .gallery, .kanban] {
            let option = try XCTUnwrap(all.first { $0.kind == kind })
            XCTAssertFalse(option.subtitle.isEmpty)
            let layout = option.layout ?? .table
            XCTAssertFalse(layout.symbol.isEmpty)
        }
    }

    func testRouteForEveryCatalogueLeaf() throws {
        let all = TextDocSlashOption.allOptions
        let sheets: [TextDocSlashOption.Kind] = [.table, .customTable, .task, .template, .code, .equation,
            .whiteboard, .collection, .gallery, .kanban, .page, .toggle, .image, .imageFile, .scan, .date, .card, .group]
        for action in all {
            let selected = try XCTUnwrap(TextDocSlashOption.filtered(query: "/" + action.id.uppercased()).first)
            XCTAssertEqual(selected.id, action.id)
            XCTAssertFalse(selected.category.isEmpty)
            switch selected.route {
            case .picker: XCTAssertTrue(sheets.contains(action.kind), action.id)
            case .focus: XCTAssertEqual(action.kind, .focus)
            case .link: XCTAssertEqual(action.kind, .link)
            case .manage: XCTAssertEqual(action.kind, .manage)
            case .widePage: XCTAssertEqual(action.kind, .widePage)
            case .insert(.audio): XCTAssertEqual(action.kind, .audio)
            case .insert(.calculator): XCTAssertEqual(action.kind, .calculator)
            case .insert(.attachFile): XCTAssertEqual(action.kind, .file)
            case .insert(.sketch): XCTAssertEqual(action.kind, .sketch)
            case .insert(.excerpt): XCTAssertEqual(action.kind, .excerpt)
            case .insert(.content(.pageBreak)): XCTAssertEqual(action.kind, .pageBreak)
            case .insert: XCTFail(action.id)
            case .format: XCTAssertNotNil(action.formatting)
            }
        }
        let grid = try XCTUnwrap(TextDocSlashOption.filtered(query: "3×4").first)
        guard case .insert(.table(let table)) = grid.route else { return XCTFail("Missing sized grid") }
        XCTAssertEqual(table.rows, 3)
        XCTAssertEqual(table.columns, 4)
        XCTAssertEqual(TextDocSlashOption.filtered(query: "callout").first?.kind, .callout)
        XCTAssertEqual(TextDocSlashOption.filtered(query: "block").first?.kind, .callout)
        XCTAssertEqual(TextDocSlashOption.filtered(query: "reminder").first?.kind, .task)
    }

    func testPagePrefixAndCardAliasStayDistinct() throws {
        for query in ["/PaG", "/page"] {
            let ids = TextDocSlashOption.filtered(query: query).filter { $0.category == "Structure" }.map(\.id)
            XCTAssertEqual(ids, ["page", "pageBreak"])
        }
        let unfilteredPag = TextDocSlashOption.filtered(query: "/pag").map(\.id)
        XCTAssertTrue(unfilteredPag.prefix(3).contains("page"))
        XCTAssertTrue(unfilteredPag.prefix(3).contains("pageBreak"))
        XCTAssertTrue(unfilteredPag.prefix(3).contains("widePage"))
        XCTAssertEqual(TextDocSlashOption.filtered(query: "/wide").first?.kind, .widePage)
        XCTAssertEqual(TextDocSlashOption.allOptions.first { $0.kind == .widePage }?.category, "Layout")
        for query in ["/card", "/PAGE c", "/Page Card"] {
            let state = try XCTUnwrap(TextDocSlashState.detect(query as NSString,
                selection: NSRange(location: query.utf16.count, length: 0)))
            XCTAssertEqual(TextDocSlashOption.filtered(query: state.query).first?.id, "card")
        }
    }

    func testPageWidthAndCellCommandRanking() throws {
        for (query, id) in [("/page ", "page"), ("/page b", "pageBreak"), ("/page w", "widePage"),
                            ("/Page Width", "widePage"), ("/Page Card", "card")] {
            let slash = try XCTUnwrap(TextDocSlashState.detect(query as NSString,
                selection: NSRange(location: query.utf16.count, length: 0)))
            XCTAssertEqual(TextDocSlashOption.filtered(query: slash.query).first?.id, id, query)
        }
        for command in DocsCellSlashCommand.allCases {
            let items = DocsCellSlashState.filtered(query: command.code, row: 0, col: 0, rows: 1, columns: 1)
            let first = try XCTUnwrap(items.first)
            XCTAssertEqual(first.command.code, command.code)
            XCTAssertTrue(first.isEnabled || first.disabledReason?.isEmpty == false)
        }
        XCTAssertTrue(DocsCellSlashState.filtered(query: "zzzz", row: 1, col: 1, rows: 3, columns: 3).isEmpty)
    }

    func testB04FilteredSuggestionsRespectCaretPaneAndKeyboard() {
        let gallery = TextDocSlashOption.filtered(query: "/gall")
        XCTAssertEqual(gallery.map(\.kind), [.gallery])
        XCTAssertEqual(TextDocSlashOption.filtered(query: "/k").first?.kind, .kanban)
        let pane = CGSize(width: 540, height: 410)
        let caret = CGRect(x: 52, y: 180, width: 2, height: 20)
        let height = DocsInsertLayout.suggestionHeight(count: gallery.count)
        let box = DocsInsertLayout.frame(caret: caret, pane: pane, height: height, compact: false, suggestions: true)
        XCTAssertEqual(box.minX, caret.minX)
        XCTAssertLessThan(box.maxY, caret.minY)
        XCTAssertEqual(box.height, 56)
        let keyboard = CGRect(x: 0, y: 50, width: 520, height: 100)
        let shifted = DocsInsertLayout.frame(caret: caret, pane: pane, height: height, compact: false,
                                              keyboard: keyboard, suggestions: true)
        XCTAssertFalse(shifted.intersects(keyboard))
        XCTAssertFalse(shifted.intersects(caret))
        XCTAssertTrue(CGRect(origin: .zero, size: pane).contains(shifted))
        let top = CGRect(x: 202, y: 6, width: 2, height: 20)
        let narrow = CGSize(width: 240, height: 225)
        let many = DocsInsertLayout.frame(caret: top, pane: narrow,
                                          height: DocsInsertLayout.suggestionHeight(count: 34),
                                          compact: false, suggestions: true)
        XCTAssertGreaterThan(many.minY, top.maxY)
        XCTAssertTrue(CGRect(origin: .zero, size: narrow).contains(many))
    }

    func testB04ClearAndBackRestoreIndependentCategoryAndRootPositions() {
        let all = TextDocSlashOption.filtered(query: "")
        var menu = DocsInsertNavigation()
        menu.highlight = 2
        menu.scrollID = all[2].id
        menu.enter("Structure")
        let structure = menu.results(in: all)
        menu.highlight = 1
        menu.scrollID = structure[1].id
        menu.queryChanged("g")
        menu.queryChanged("gall")
        let matches = menu.results(in: TextDocSlashOption.filtered(query: "gall"), query: "gall")
        XCTAssertEqual(matches[menu.highlight].kind, .gallery)
        menu.queryChanged("")
        XCTAssertEqual(menu.category, "Structure")
        XCTAssertEqual(menu.results(in: all)[menu.highlight].id, structure[1].id)
        XCTAssertEqual(menu.scrollID, structure[1].id)
        menu.back()
        XCTAssertEqual(menu.highlight, 2)
        XCTAssertEqual(menu.scrollID, all[2].id)
        menu.enter("Media")
        menu.queryChanged("page")
        menu.highlight = 1
        menu.scrollID = "pageBreak"
        menu.back()
        XCTAssertNil(menu.category)
        XCTAssertEqual(menu.highlight, 1)
        XCTAssertEqual(menu.scrollID, "pageBreak")
        menu.queryChanged("")
        XCTAssertEqual(menu.highlight, 2)
        XCTAssertEqual(menu.scrollID, all[2].id)
    }

    func testCategoryReturnAndCaretPlacement() {
        let choices = TextDocSlashOption.filtered(query: "pag")
        var menu = DocsInsertNavigation()
        menu.highlight = 1
        menu.scrollID = "pageBreak"
        menu.enter("Structure")
        XCTAssertEqual(menu.highlight, 0)
        XCTAssertEqual(menu.results(in: choices).map(\.id), ["page", "pageBreak"])
        menu.back()
        XCTAssertEqual(menu.scrollID, "pageBreak")
        XCTAssertEqual(menu.highlight, 1)
        XCTAssertEqual(menu.results(in: choices).map(\.id), choices.map(\.id))

        let all = TextDocSlashOption.allOptions
        menu.enter("Lists & Tasks")
        let tableMatches = TextDocSlashOption.filtered(query: "table")
        XCTAssertEqual(menu.results(in: tableMatches, query: "table").first?.id, "table")
        XCTAssertFalse(menu.results(in: all, query: "").contains { $0.id == "table" })
        XCTAssertTrue(menu.results(in: all, query: "").allSatisfy { $0.category == "Lists & Tasks" })
        let keyboard = CGRect(x: 110, y: 170, width: 352, height: 235)
        let popup = DocsInsertLayout.frame(caret: CGRect(x: 142, y: 112, width: 2, height: 21),
                                           pane: CGSize(width: 820, height: 630), height: 330,
                                           compact: false, keyboard: keyboard)
        XCTAssertFalse(popup.intersects(keyboard))
        for size in [CGSize(width: 310, height: 205), CGSize(width: 740, height: 510)] {
            for y in [CGFloat(4), size.height - 30] {
                let caret = CGRect(x: size.width - 18, y: y, width: 2, height: 22)
                let menu = DocsInsertLayout.frame(caret: caret, pane: size, height: 340, compact: false)
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(menu))
                XCTAssertFalse(menu.intersects(caret))
                XCTAssertGreaterThan(menu.height, 120)
            }
        }
    }

    func testTableDimensionsAndKeyboardOrder() {
        for query in ["/3x4", "1×9", "9X9"] {
            let options = TextDocSlashOption.filtered(query: query)
            XCTAssertEqual(options.count, 1)
            XCTAssertEqual(options.first?.kind, .table)
        }
        XCTAssertEqual(TextDocSlashOption.filtered(query: "/3x4").first?.title, "3 × 4 table")
        for query in ["/0x3", "/10x1", "/3x0", "unknown-option"] {
            XCTAssertTrue(TextDocSlashOption.filtered(query: query).isEmpty)
        }
        XCTAssertEqual(TextDocSlashOption.moved(0, by: -1, count: 3), 2)
        XCTAssertEqual(TextDocSlashOption.moved(2, by: 1, count: 3), 0)
        XCTAssertEqual(TextDocSlashOption.moved(0, by: -1, count: 0), 0)
    }

    func testDetectionUsesLiveUTF16Boundaries() throws {
        let text = "😀\r\n  /code" as NSString
        let caret = NSRange(location: text.length, length: 0)
        let slash = try XCTUnwrap(TextDocSlashState.detect(text, selection: caret))
        XCTAssertEqual(slash.range, NSRange(location: 6, length: 5))
        XCTAssertEqual(slash.query, "code")
        XCTAssertNil(TextDocSlashState.detect(text, selection: caret, marked: true))
        XCTAssertNil(TextDocSlashState.detect(text, selection: caret, readOnly: true))
        XCTAssertNil(TextDocSlashState.detect(text, selection: slash.range))
        XCTAssertNil(TextDocSlashState.detect("/😀", selection: NSRange(location: 2, length: 0)))
        XCTAssertNil(TextDocSlashState.detect("/e\u{301}", selection: NSRange(location: 2, length: 0)))
        for query in ["/Page Break", "/pAGe b", "/Heading 2", "/3×4", "/Today"] {
            XCTAssertNotNil(TextDocSlashState.detect(query as NSString, selection: NSRange(location: query.utf16.count, length: 0)))
        }
        for invalid in ["a/code", "NOW/page", "https://example.org", "/two words", "//", "  /x\ty",
                        "12/25/2026", "/tmp/test", "/folder\\file", "/page of notes", "date /today"] {
            XCTAssertNil(TextDocSlashState.detect(invalid as NSString, selection: NSRange(location: invalid.utf16.count, length: 0)))
        }
    }

    @MainActor
    private func example() throws -> (VeritasDocument, DocsInsertion) {
        let text = "😀\n/task\nAfter"
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 16)])
        rich.addAttribute(.link, value: "https://example.com", range: NSRange(location: 9, length: 5))
        let index = TextBlockIndex(text)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = index.blocks
        let rect = RectD(x: 0, y: 0, width: 250, height: 100)
        note.tables = [.init(rect: rect, placement: .anchored, anchorCharIndex: 8)]
        note.images = [.init(assetFilename: "A.jpg", rect: rect, placement: .anchored, anchorCharIndex: 10),
                       .init(assetFilename: "B.jpg", rect: rect)]
        let reference = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.text(9)))
        try note.setCollectionReferences([reference])
        let selection = NSRange(location: 8, length: 0)
        let prefix = try XCTUnwrap(TextDocSlashState.detect(text as NSString, selection: selection))
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 8)
        let anchors = [note.tables[0].id: 8, note.images[0].id: 10, reference.id: 9]
        return (note, DocsInsertion(source: snapshot, selection: selection, slash: prefix, revision: 2, y: 40, anchors: anchors))
    }

    @MainActor
    func testStylePageContinuesOutsideChildAndReusesBlank() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page\nChild")
        let page = TextBlock(kind: .page)
        note.textBlocks = [page, TextBlock(depth: 1)]
        note = try TextBlockRTF.saving(NSAttributedString(string: "Page\nChild"), into: note)
        let before = try DocsInsertionBody(note, focus: page.id, caret: 0, dark: false, width: 300)
        let next = try before.continuation(after: page.id, in: &note, foreground: .black)
        let after = try DocsInsertionBody(note, focus: next, caret: 0, dark: false, width: 300)
        XCTAssertEqual(after.index.blocks.map(\.depth), [0, 1, 0])
        XCTAssertEqual(try after.continuation(after: page.id, in: &note, foreground: .black), next)
        XCTAssertEqual(note.richBodyPlainText, "Page\nChild\n")
        var route = DocsPageRoute()
        route.reveal(next, in: after.index, enter: true)
        XCTAssertNil(route.current)
    }

    @MainActor
    func testSlashReservationBelowTableAndCodeLiteral() throws {
        let (note, action) = try example()
        var (clean, target) = try action.prepared(note)
        clean.tables[0].anchorCharIndex = 0
        XCTAssertEqual(action.blankBelowTable(in: clean, target: target), target.index.blocks[1].id)
        XCTAssertEqual(try action.prepared(note).1.index.blocks, target.index.blocks)
        XCTAssertEqual(note.richBodyPlainText, "😀\n/task\nAfter")
        var other = clean
        other.tables.removeAll()
        XCTAssertNil(action.blankBelowTable(in: other, target: target))
        XCTAssertTrue(TextDocSlashState.literal(TextBlock(content: .code(.plain, "/page")), font: nil))
        XCTAssertFalse(TextDocSlashState.literal(TextBlock(), font: nil))
    }

    @MainActor
    func testPickerDraftIsIsolatedAndCommitKeepsAnchors() throws {
        let (note, action) = try example()
        let (clean, target) = try action.prepared(note)
        XCTAssertEqual(note.richBodyPlainText, "😀\n/task\nAfter")
        XCTAssertEqual(action.source.rich.string, note.richBodyPlainText)
        XCTAssertEqual(action.source.offset, 8)
        XCTAssertEqual(target.rich.string, "😀\n\nAfter")
        XCTAssertEqual(target.offset, 3)
        XCTAssertEqual(clean.textBlocks, note.textBlocks)
        XCTAssertEqual(clean.tables.first?.anchorCharIndex, 3)
        XCTAssertEqual(clean.images.first?.anchorCharIndex, 5)
        XCTAssertEqual(clean.images[1], note.images[1])
        XCTAssertEqual(clean.collectionReferences.first?.placement?.textIndex, 4)
        XCTAssertNotNil(target.rich.attribute(.link, at: 4, effectiveRange: nil))
        var draft = TextTaskDraft(target)
        draft.newTitle = "Read"
        let updated = try draft.applying(to: clean, snapshot: target)
        XCTAssertEqual(updated.richBodyPlainText, "😀\n○ Read\nAfter")
        XCTAssertEqual(updated.images.first?.anchorCharIndex, 11)
        XCTAssertEqual(updated.collectionReferences.first?.placement?.textIndex, 10)
        XCTAssertEqual(note.tables[0].anchorCharIndex, 8)
    }

    @MainActor
    func testInsertionRejectsUnusableRTFMetadataAndTargets() throws {
        let (note, insertion) = try example()
        let (clean, target) = try insertion.prepared(note)
        let valid = try TextBlockRTF.saving(target.rich, into: clean)
        let body = try DocsInsertionBody(valid, focus: nil, caret: target.offset, dark: false, width: 300)
        XCTAssertEqual(body.index.blocks, target.index.blocks)
        XCTAssertEqual(body.rich.string, target.rich.string)
        XCTAssertNotNil(body.rich.attribute(.link, at: 4, effectiveRange: nil))
        for invalid in [target.rich.length + 1, -1] {
            XCTAssertThrowsError(try DocsInsertionBody(valid, focus: nil, caret: invalid, dark: false, width: 300))
        }
        XCTAssertThrowsError(try DocsInsertionBody(valid, focus: UUID(), caret: 0, dark: false, width: 300))
        var broken = valid
        broken.textBlocks = Array(target.index.blocks.dropLast())
        XCTAssertThrowsError(try DocsInsertionBody(broken, focus: nil, caret: 0, dark: false, width: 300))
        broken = valid
        broken.richBodyPlainText += "lost"
        XCTAssertThrowsError(try DocsInsertionBody(broken, focus: nil, caret: 0, dark: false, width: 300))
        broken = valid
        broken.richBodyRTFData = Data()
        XCTAssertThrowsError(try DocsInsertionBody(broken, focus: nil, caret: 0, dark: false, width: 300))
    }

    @MainActor
    func testRejectStalePickerAndReading() throws {
        let (note, action) = try example()
        let source = action.source
        func validate(_ snapshot: TextBlockSnapshot, revision: Int = 2, caret: Int = 8, reading: Bool = false) throws {
            try action.check(live: snapshot, selection: .init(location: caret, length: 0), revision: revision,
                             anchors: action.anchors, reading: reading)
        }
        try validate(source)
        XCTAssertThrowsError(try validate(source, reading: true))
        XCTAssertThrowsError(try validate(source, revision: 3))
        XCTAssertThrowsError(try validate(source, caret: 7))
        XCTAssertThrowsError(try action.check(live: source, selection: action.selection, revision: 2, anchors: [:], reading: false))
        let other = TextBlockSnapshot(noteID: UUID(), index: source.index, rich: source.rich, caret: 8)
        XCTAssertThrowsError(try validate(other))
        let changed = NSMutableAttributedString(attributedString: source.rich)
        changed.addAttribute(.underlineStyle, value: 1, range: .init(location: 0, length: 2))
        XCTAssertThrowsError(try validate(TextBlockSnapshot(noteID: note.id, index: source.index, rich: changed, caret: 8)))
        XCTAssertThrowsError(try action.prepared(VeritasDocument(layoutMode: .textDocument)))
    }

    @MainActor
    func testReceivingTextViewOwnsNavigationAndEscape() throws {
        let view = WordUndoTextView()
        let restore = try mountDocsKeyboard(view)
        defer { restore() }
        view.isSlashMenuOpen = true
        var events = [Int]()
        view.onSlashMoveSelection = { events.append($0) }
        view.onSlashConfirm = { events.append(2) }
        view.onSlashDismiss = { events.append(3) }
        let keys = try XCTUnwrap(view.keyCommands)
        for input in [UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow, "\r", UIKeyCommand.inputEscape] {
            let key = try XCTUnwrap(keys.first { $0.input == input && $0.modifierFlags.isEmpty })
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(key.action), to: view, from: key, for: nil))
        }
        XCTAssertEqual(events, [1, -1, 2, 3])
        view.isReadOnly = true
        let old = try XCTUnwrap(keys.first { $0.input == "\r" })
        _ = UIApplication.shared.sendAction(try XCTUnwrap(old.action), to: view, from: old, for: nil)
        XCTAssertEqual(events.count, 4)
    }

    @MainActor
    func testCompactPanelMountIsInert() {
        for slash in [true, false] {
            let panel = DocsInsertPanel(options: TextDocSlashOption.allOptions, navigation: .constant(DocsInsertNavigation()),
                                        categories: ["Text", "Media"], unavailable: nil, slash: slash,
                                        availableHeight: 360, query: .constant(""), move: { _ in XCTFail() },
                                        accept: { XCTFail() }, choose: { _ in XCTFail() }, clear: { XCTFail() }, close: { XCTFail() },
                                        expanded: .constant(false))
            let host = UIHostingController(rootView: panel)
            host.view.frame = CGRect(x: 0, y: 0, width: 320, height: 360)
            host.view.layoutIfNeeded()
            XCTAssertGreaterThan(host.view.bounds.width, 0)
        }
    }
}
