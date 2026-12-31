import SwiftUI
import UIKit
import DocumentModel

/// A gesture never owns live document indices. Its rows belong to this immutable snapshot.
struct DocsBlockSession: Identifiable {
    let snapshot: TextBlockSnapshot
    let initial: Int
    let revision: Int
    let attachments: [Int: [String]]
    private let ownership: [UUID: Int]
    var id: UUID { snapshot.id }

    init(_ snapshot: TextBlockSnapshot, note: VeritasDocument, revision: Int, offset: Int?) {
        self.snapshot = snapshot
        self.revision = revision
        initial = offset.map { snapshot.index.index(at: $0) } ?? snapshot.caret
        let objects = Self.anchors(note, index: snapshot.index)
        ownership = objects.mapValues { $0.offset }
        var names = [Int: [String]]()
        for object in objects.values {
            names[snapshot.index.index(at: object.offset), default: []].append(object.name)
        }
        attachments = names.mapValues { $0.sorted() }
    }

    private static func anchors(_ note: VeritasDocument, index: TextBlockIndex) -> [UUID: (offset: Int, name: String)] {
        var result = [UUID: (offset: Int, name: String)]()
        for item in note.images where item.isAnchored {
            if let offset = item.anchorCharIndex { result[item.id] = (offset, "Photo") }
        }
        for item in note.tables where item.isAnchored {
            if let offset = item.anchorCharIndex { result[item.id] = (offset, "Table") }
        }
        for item in note.collectionReferences {
            result[item.id] = (item.position(in: note).textIndex, "Collection")
        }
        // 8O.2 / G6: Include block-owned files, link cards, and sketches in the organizer.
        for item in note.docsFiles ?? [] {
            if let blockID = item.blockID, let offset = index.location(of: blockID) {
                result[item.id] = (offset, "File")
            }
        }
        for item in note.docsLinkCards ?? [] {
            if let blockID = item.blockID, let offset = index.location(of: blockID) {
                result[item.id] = (offset, "Link")
            }
        }
        for item in note.docsSketches ?? [] {
            if let blockID = item.blockID, let offset = index.location(of: blockID) {
                result[item.id] = (offset, "Sketch")
            }
        }
        return result
    }

    func accepts(_ note: VeritasDocument, revision: Int) -> Bool {
        note.layoutMode == .textDocument && note.id == snapshot.noteID && self.revision == revision &&
            Self.anchors(note, index: snapshot.index).mapValues { $0.offset } == ownership
    }

    func pages(containing row: Int) -> [Int] {
        var path = [Int]()
        var parent = snapshot.index.parent(of: row)
        while let current = parent {
            if snapshot.index.blocks[current].kind == .page { path.append(current) }
            parent = snapshot.index.parent(of: current)
        }
        return path.reversed()
    }

    func matches(_ query: String) -> [Int] {
        snapshot.index.blocks.indices.filter { i in
            snapshot.label(at: i).localizedCaseInsensitiveContains(query) ||
                attachments[i]?.contains(where: { $0.localizedCaseInsensitiveContains(query) }) == true
        }
    }

    static func acceptsSwipe(enter: Bool, active: UUID?, current: UUID?) -> Bool {
        if let active { return current == active }
        return enter && current == nil
    }

    /// Only a horizontal, single-finger gesture away from the navigation edges
    /// may claim a paragraph. Native selection and composition always win.
    static func maySwipe(start: CGFloat, width: CGFloat, velocity: CGPoint, selected: NSRange,
                         marked: Bool, editing: Bool, enabled: Bool) -> Bool {
        enabled && !marked && !editing && selected.length == 0 && start >= 28 && start < width - 28 &&
            abs(velocity.x) > abs(velocity.y) * 1.6
    }

    /// An editing swipe changes the paragraph only on lift. A return to
    /// the origin or a depth limit must not add a history entry.
    static func indentationStep(direction: Int, depth: Int) -> Int? {
        guard (direction == 1 || direction == -1), (0...8).contains(depth + direction) else { return nil }
        return direction
    }

    /// 8P.3 / P01 / R04: Classify swipe eligibility against the *touched* block rather than
    /// the whole document's first-responder state. Swiping inactive paragraph B while A has
    /// the caret is allowed; swiping the actively edited block A stays reserved for editing.
    static func maySwipeBlock(start: CGFloat, width: CGFloat, velocity: CGPoint, selected: NSRange,
                              marked: Bool, bodyFocused: Bool, touchedRow: Int, caretRow: Int,
                              enabled: Bool) -> Bool {
        let editingTouchedBlock = bodyFocused && touchedRow == caretRow
        return maySwipe(start: start, width: width, velocity: velocity, selected: selected,
                        marked: marked, editing: editingTouchedBlock, enabled: enabled)
    }
}

/// Pure, UIKit-free geometry for the modern Docs active-row highlight band
/// and trailing in-row `Select Block` grip (owner correction: IMG_0714.jpg +
/// RPReplay_Final1798305381_still.jpeg / R5381 2.683s). Both the editing grip
/// and selection-mode circles share the same trailing edge inside `[0, columnWidth]`
/// so nothing hangs outside the left edge of the writing column and text never overlaps.
enum DocsActiveRowGeometry {
    /// Trailing horizontal padding reserved inside the editable text column so
    /// text and links never collide with the trailing grip or selection circle.
    static let trailingReserve: CGFloat = 32
    /// Center inset from the row's right edge shared by the grip and selection circles.
    static let trailingCenterOffset: CGFloat = 18
    /// Target on-screen touch size for the grip when column width permits.
    static let minimumHitSize: CGFloat = 44
    /// Minimum visible on-screen row width before omitting the inline grip
    /// (accessible alternative remains available via edit menu & VoiceOver).
    static let minimumVisibleRowWidth: CGFloat = 120
    /// Corner radius matching the active row band and cyan selection band.
    static let cornerRadius: CGFloat = 6

    struct Band: Equatable {
        let rect: CGRect
        let gripCenter: CGPoint
        let iconCenter: CGPoint
        let hitFrame: CGRect
        let cornerRadius: CGFloat
    }

    static func trailingReserve(columnWidth: CGFloat, zoom: CGFloat, enabled: Bool) -> CGFloat {
        guard enabled, zoom > 0, columnWidth.isFinite else { return 0 }
        let usable = columnWidth * zoom
        guard usable >= minimumVisibleRowWidth + trailingReserve else { return 0 }
        return trailingReserve / zoom
    }

    static func band(for rowRect: CGRect, paneWidth: CGFloat, columnWidth: CGFloat,
                     zoom: CGFloat, sidebarInset: CGFloat = 0) -> Band? {
        guard zoom.isFinite, zoom > 0,
              rowRect.minX.isFinite, rowRect.width.isFinite,
              rowRect.height > 0, rowRect.minY.isFinite, rowRect.maxY.isFinite,
              paneWidth.isFinite, sidebarInset.isFinite,
              columnWidth.isFinite, columnWidth > 0 else { return nil }
        let safeSidebarInset = max(0, sidebarInset)
        let clampedX = max(0, min(rowRect.minX, columnWidth))
        let width = max(0, min(columnWidth - clampedX, rowRect.width))
        let normalized = CGRect(x: clampedX, y: rowRect.minY, width: width, height: rowRect.height)
        let remainingPaneWidth = max(0, paneWidth - safeSidebarInset - clampedX * zoom)
        guard let handle = DocsBlockGutterLayout.selectBlockHandle(
            paneWidth: remainingPaneWidth,
            columnWidth: width,
            zoom: zoom,
            sidebarInset: 0
        ) else { return nil }
        let hitCenterX = normalized.minX + handle.centerX
        let visiblePaneRight = clampedX + remainingPaneWidth / zoom
        let visibleRow = CGRect(
            x: normalized.minX,
            y: normalized.minY,
            width: max(0, min(normalized.maxX, visiblePaneRight) - normalized.minX),
            height: normalized.height
        )
        let iconCenter = circleCenter(in: visibleRow, zoom: zoom)
        let centerY = normalized.midY
        let hitFrame = CGRect(
            x: hitCenterX - handle.width * 0.5,
            y: centerY - handle.height * 0.5,
            width: handle.width,
            height: handle.height
        )
        return Band(
            rect: normalized,
            gripCenter: CGPoint(x: hitCenterX, y: centerY),
            iconCenter: iconCenter,
            hitFrame: hitFrame,
            cornerRadius: cornerRadius / zoom
        )
    }

    /// Trailing circle / grip icon center shared by painting, sweep hit-testing, and active row.
    static func circleCenter(in rowRect: CGRect, zoom: CGFloat) -> CGPoint {
        let safeZoom = max(0.25, zoom)
        let inset = min(trailingCenterOffset / safeZoom, rowRect.width * 0.5)
        return CGPoint(x: rowRect.maxX - inset, y: rowRect.midY)
    }

    /// True if `point` falls inside the trailing circle's usable touch lane for `rowRect`.
    static func hitsCircle(_ point: CGPoint, in rowRect: CGRect, zoom: CGFloat) -> Bool {
        guard rowRect.contains(point) else { return false }
        let safeZoom = max(0.25, zoom)
        let laneWidth = min(rowRect.width, max(trailingReserve, minimumHitSize) / safeZoom)
        return point.x >= rowRect.maxX - laneWidth
    }

    /// Vertical swipe hit band for a laid-out text line fragment. Covers modest row padding
    /// and trailing paragraph spacing without encroaching into the following paragraph.
    static func swipeBand(for fragmentRect: CGRect, spacing: CGFloat, isLastLineOfParagraph: Bool,
                          nextParagraphMinY: CGFloat? = nil) -> ClosedRange<CGFloat> {
        let padTop: CGFloat = 2
        let padBottom: CGFloat = isLastLineOfParagraph ? max(2, spacing * 0.5) : 2
        let lower = fragmentRect.minY - padTop
        let rawUpper = fragmentRect.maxY + padBottom
        let upper = nextParagraphMinY.map { min(rawUpper, $0 - 0.5) } ?? rawUpper
        return lower...max(lower, upper)
    }
}

/// R3 (owner correction IMG_0714.jpg / RPReplay_Final1798305381_still.jpeg):
/// Pure geometry for the trailing in-row `Select Block` handle in modern Docs.
/// Guarantees the usable hit target stays strictly inside the visible trailing edge
/// of `[0, columnWidth]` without hanging into the left gutter or clipping past the pane edge.
enum DocsBlockGutterLayout {
    struct Placement: Equatable {
        let centerX: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    static func selectBlockHandle(paneWidth: CGFloat, columnWidth: CGFloat, zoom: CGFloat,
                                  sidebarInset: CGFloat = 0) -> Placement? {
        guard zoom > 0, paneWidth.isFinite, columnWidth.isFinite, sidebarInset.isFinite,
              columnWidth > 0 else { return nil }
        let usablePane = max(0, paneWidth - sidebarInset)
        let visibleRowWidth = min(columnWidth, usablePane / zoom)
        guard visibleRowWidth * zoom >= DocsActiveRowGeometry.minimumVisibleRowWidth else { return nil }
        let onScreenTarget = min(DocsActiveRowGeometry.minimumHitSize, visibleRowWidth * zoom)
        guard onScreenTarget >= 28 else { return nil }
        let unzoomedSize = onScreenTarget / zoom
        let centerInset = max(unzoomedSize * 0.5, DocsActiveRowGeometry.trailingCenterOffset / zoom)
        let centerX = visibleRowWidth - centerInset
        guard centerX - unzoomedSize * 0.5 >= -0.001,
              centerX + unzoomedSize * 0.5 <= visibleRowWidth + 0.001,
              centerX + unzoomedSize * 0.5 <= columnWidth + 0.001 else { return nil }
        return Placement(centerX: centerX, width: unzoomedSize, height: unzoomedSize)
    }
}

/// Single subtle active editing row band + trailing three-line grip matching R5381 2.683s.
/// Supports both tap and stationary hold to select the active block without blocking text typing.
struct DocsActiveRowGripButton: View {
    let band: DocsActiveRowGeometry.Band
    let zoom: CGFloat
    let gripColor: Color
    let reduceMotion: Bool
    let onSelect: () -> Void

    var body: some View {
        let safeZoom = max(0.25, zoom)
        Button(action: onSelect) {
            ZStack {
                Color.clear
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 14 / safeZoom, weight: .medium))
                    .foregroundStyle(gripColor.opacity(0.68))
                    .position(
                        x: band.hitFrame.width * 0.5 + (band.iconCenter.x - band.gripCenter.x),
                        y: band.hitFrame.height * 0.5
                    )
            }
            .frame(width: band.hitFrame.width, height: band.hitFrame.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.30, maximumDistance: 12)
                .onEnded { _ in onSelect() }
        )
        .accessibilityLabel("Select Block")
        .accessibilityHint("Tap or hold to select this block")
        .position(x: band.gripCenter.x, y: band.gripCenter.y)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: band.gripCenter)
    }
}

struct DocsActiveRowOverlay: View {
    let band: DocsActiveRowGeometry.Band
    let isPaperDark: Bool
    let zoom: CGFloat
    let gripColor: Color
    let reduceMotion: Bool
    let onSelect: () -> Void

    var body: some View {
        let fill = isPaperDark ? Color.white.opacity(0.055) : Color.black.opacity(0.04)
        let stroke = isPaperDark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
        let safeZoom = max(0.25, zoom)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: band.cornerRadius, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: band.cornerRadius, style: .continuous)
                        .stroke(stroke, lineWidth: 0.5 / safeZoom)
                )
                .frame(width: band.rect.width, height: band.rect.height)
                .position(x: band.rect.midX, y: band.rect.midY)
                .allowsHitTesting(false)

            DocsActiveRowGripButton(
                band: band,
                zoom: zoom,
                gripColor: gripColor,
                reduceMotion: reduceMotion,
                onSelect: onSelect
            )
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: band)
    }
}

struct DocsBlockDrop: Equatable {
    let row: Int
    let below: Bool
    let destination: TextBlockDestination

    static func resolve(_ point: CGPoint, frames: [Int: CGRect], index: TextBlockIndex,
                        selection: TextBlockSelection, expanded: Set<Int> = []) -> Self? {
        guard let (i, frame) = frames.first(where: { $0.value.contains(point) }),
              index.blocks.indices.contains(i), !selection.range.contains(i) else { return nil }
        let below = point.y >= frame.midY
        // The line below an expanded section is above its first child.
        let into = below && expanded.contains(i + 1) && i + 1 < index.blocks.count &&
            index.blocks[i + 1].depth > index.blocks[i].depth
        let target = into ? i + 1 : i
        let slot = below && !into ? index.end(of: i) : target
        let depth = index.blocks[target].depth
        if depth == index.blocks[selection.first].depth &&
            (slot == selection.range.lowerBound || slot == selection.range.upperBound) { return nil }
        let id = index.blocks[target].id
        return Self(row: i, below: below, destination: below && !into ? .after(id) : .before(id))
    }
}

/// Rebuild only on navigation or a fold change, never for each drag event.
struct DocsBlockRows {
    let rows: [Int]
    let visible: Set<Int>
    let following: [Int: Int]
    let limit: Int

    init(_ rows: [Int] = [], limit: Int = 0) {
        self.rows = rows
        self.limit = limit
        visible = Set(rows)
        following = Dictionary(uniqueKeysWithValues: zip(rows, rows.dropFirst()))
    }

    func hidden(after i: Int) -> Int { (following[i] ?? limit) - i - 1 }
}

private struct BlockRowFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] { [:] }
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct DocsBlockOrganizer: View {
    let session: DocsBlockSession
    let title: String
    let readOnly: Bool
    let canCopy: Bool
    @Binding var folded: Set<UUID>
    let close: () -> Void
    let jump: (UUID) throws -> Void
    let copy: (UUID) throws -> Void
    let apply: (TextBlockPlan) throws -> Void
    let commands: (TextBlockSelection, Bool) throws -> Void
    var edit: ((TextBlockSelection, Bool) throws -> Void)? = nil
    var merge: ((DocsMerge, @escaping () -> Bool) async throws -> Void)? = nil
    @State private var checkingMerge = false
    var transfer: (() -> DocsTransferRoute)? = nil
    @State private var transferring: DocsBlockTransfer?

    private enum Prompt { case section, page, child }
    private struct Trace: Equatable {
        let start: Int
        let point: CGPoint
        let moving: Bool
    }
    @GestureState private var trace: Trace?
    @State private var anchor: Int?
    @State private var current: Int?
    @State private var path: [Int] = []
    @State private var outlineRows = DocsBlockRows()
    @State private var frames: [Int: CGRect] = [:]
    @State private var viewport: CGSize = .zero
    @State private var query = ""
    @State private var searching = false
    @State private var choosingMove = false
    @State private var confirmDelete = false
    @State private var cutting = false
    @State private var prompt: Prompt?
    @State private var name = ""
    @State private var message: String?
    @State private var copied = false
    @State private var scrollTarget: Int?
    private var snapshot: TextBlockSnapshot { session.snapshot }
    private var index: TextBlockIndex { snapshot.index }
    private var blocks: [TextBlock] { index.blocks }
    private var page: Int? { path.last }
    private var selection: TextBlockSelection? {
        guard let anchor, let current, !readOnly else { return nil }
        return try? TextBlockSelection(index, from: anchor, to: current)
    }

    private func select(_ i: Int?) {
        anchor = i
        current = i
        copied = false
    }

    private func extend(_ i: Int, from start: Int) {
        guard (try? TextBlockSelection(index, from: start, to: i)) != nil else {
            message = "Select consecutive blocks under one parent. Clear the selection to start elsewhere."
            return
        }
        anchor = start
        current = i
        copied = false
    }

    private func tapCircle(_ i: Int) {
        if let anchor {
            if i == anchor && current == i { select(nil) } else { extend(i, from: anchor) }
        } else { select(i) }
    }

    private func perform(_ action: TextBlockPlan.Action) {
        guard let selection else { return }
        do {
            let plan = try TextBlockPlan(index, first: blocks[selection.first].id,
                                         through: blocks[selection.last].id, action: action)
            try apply(plan)
        } catch { message = error.localizedDescription }
    }

    private func refreshRows() {
        let end = page.map { index.end(of: $0) } ?? blocks.count
        outlineRows = DocsBlockRows(snapshot.rows(page: page, folded: folded), limit: end)
    }

    private func reveal(_ i: Int, selecting: Bool) {
        path = session.pages(containing: i)
        // Reveal a collapsed ancestor, including visual (font-based) headings.
        var visible = snapshot.rows(page: page, folded: folded)
        while !visible.contains(i), let parent = visible.last(where: { $0 < i }),
              folded.remove(blocks[parent].id) != nil {
            visible = snapshot.rows(page: page, folded: folded)
        }
        refreshRows()
        select(selecting && !readOnly ? i : nil)
        scrollTarget = i
    }

    private func go(_ i: Int) {
        do { try jump(blocks[i].id) } catch { message = error.localizedDescription }
    }

    private func openPage(_ i: Int) {
        select(nil)
        path.append(i)
        refreshRows()
        scrollTarget = outlineRows.rows.first
    }

    private func back() {
        select(nil)
        let previous = path.popLast()
        refreshRows()
        scrollTarget = previous
    }

    private func request(_ value: Prompt) {
        name = ""
        prompt = value
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if choosingMove { destinations }
            else if searching { searchResults }
            else { outline }
            Divider()
            if choosingMove {
                Button("Cancel Move") { choosingMove = false }.frame(minHeight: 50)
            } else if !searching, let selection {
                actions(selection)
            } else if !searching {
                Text(readOnly ? "Tap a block to read it in context." : "Tap a circle or sweep the gutter to select blocks.")
                    .font(.footnote).foregroundStyle(.secondary).padding(12)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .onAppear { reveal(session.initial, selecting: true) }
        .sheet(item: $transferring) { move in
            if let transfer {
                DocsTransferPicker(move: move, route: transfer())
            }
        }
        .alert(prompt == .section ? "Group as Section" : (prompt == .page ? "Group as Page" : "New Page"),
               isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
               presenting: prompt) { kind in
            TextField("Title", text: $name)
            Button("Create") { perform(kind == .child ? .childPage(name) : .wrap(kind == .page ? .page : .section, name)) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("\(cutting ? "Cut" : "Delete") \(selection?.range.count ?? 0) blocks including descendants?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(cutting ? "Cut Blocks" : "Delete Blocks", role: .destructive) {
                if cutting {
                    guard let selection, copySelection(selection, as: .rtf) else { return }
                }
                perform(.delete)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Attached tables, photos and placements will also be removed. Shared Collections and whiteboards stay in your library.")
        }
        .alert("Blocks", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private var header: some View {
        HStack(spacing: 2) {
            if !path.isEmpty && !choosingMove && !searching {
                Button(action: back) {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("Back to parent page")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(choosingMove ? "Move To" : (searching ? "Find Block" : "Blocks"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(page.map { snapshot.label(at: $0) } ?? title).font(.headline).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !choosingMove {
                Button {
                    query = ""
                    searching.toggle()
                } label: {
                    Image(systemName: searching ? "xmark.circle" : "magnifyingglass").frame(width: 44, height: 44)
                }.accessibilityLabel(searching ? "Close search" : "Find a block in all pages")
            }
            Button(action: close) {
                Image(systemName: "checkmark").font(.title3.weight(.semibold))
                    .foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(Color(red: 0.1, green: 0.73, blue: 0.94), in: Circle())
            }
            .accessibilityLabel("Done")
            .accessibilityAction(.escape) { close() }
        }.padding(.horizontal, 12).padding(.vertical, 4)
    }

    private var searchResults: some View {
        VStack(spacing: 0) {
            TextField("Search all pages", text: $query).textFieldStyle(.roundedBorder).padding(12)
            List(query.isEmpty ? [] : session.matches(query), id: \.self) { i in
                Button {
                    searching = false
                    reveal(i, selecting: !readOnly)
                } label: {
                    Label(snapshot.label(at: i), systemImage: "arrow.turn.down.right").lineLimit(3)
                }
            }.listStyle(.plain)
        }
    }

    @ViewBuilder private var destinations: some View {
        if let selection {
            List {
                if transfer != nil {
                    if let move = DocsBlockTransfer(session, selection: selection) {
                        Button("Another Document…", systemImage: "doc.on.doc") { transferring = move }
                    } else {
                        Text(DocsBlockTransfer.Failure.unsupported.localizedDescription)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("End of Document", systemImage: "arrow.down.to.line") { perform(.move(.documentEnd)) }
                Section("Choose a block outside the selection") {
                    ForEach(blocks.indices, id: \.self) { i in
                        if !selection.range.contains(i) {
                            let id = blocks[i].id
                            Menu {
                                Button("Before") { perform(.move(.before(id))) }
                                Button("After") { perform(.move(.after(id))) }
                                if blocks[i].kind != .paragraph {
                                    Button("Inside at End") { perform(.move(.inside(id))) }
                                }
                            } label: {
                                HStack {
                                    Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Text(snapshot.label(at: i)).lineLimit(2)
                                    Spacer()
                                    Image(systemName: "ellipsis.circle")
                                }.padding(.leading, CGFloat(min(5, blocks[i].depth)) * 12)
                            }
                        }
                    }
                }
            }.listStyle(.plain)
        }
    }

    private var outline: some View {
        let rows = outlineRows.rows
        let pending = trace.flatMap { item -> TextBlockSelection? in
            guard !item.moving, inside(item.point), let end = frames.first(where: { $0.value.contains(item.point) })?.key else { return nil }
            return try? TextBlockSelection(index, from: item.start, to: end)
        }
        let committed = selection
        let drop = trace.flatMap { item -> DocsBlockDrop? in
            guard item.moving, let committed, inside(item.point) else { return nil }
            return DocsBlockDrop.resolve(item.point, frames: frames, index: index, selection: committed, expanded: outlineRows.visible)
        }
        return ScrollView {
            if let page {
                Button("Go to page title", systemImage: "arrow.up.right") { go(page) }.frame(minHeight: 44)
            }
            LazyVStack(spacing: 0) {
                ForEach(rows, id: \.self) { i in
                    row(i, hidden: outlineRows.hidden(after: i), selected: pending ?? committed,
                        dragHandle: committed?.first == i, drop: drop?.row == i ? drop : nil)
                        .id(i)
                }
            }
            .scrollTargetLayout()
            .frame(maxWidth: 810)
            .padding(.horizontal, 8)
        }
        .background(GeometryReader { proxy in
            Color.clear.onAppear { viewport = proxy.size }
                .onChange(of: proxy.size) { _, size in viewport = size }
        })
        .coordinateSpace(name: session.id)
        .scrollPosition(id: $scrollTarget, anchor: .center)
        .onPreferenceChange(BlockRowFrames.self) { frames = $0 }
    }

    private func inside(_ point: CGPoint) -> Bool {
        CGRect(origin: .zero, size: viewport).contains(point)
    }

    private func gesture(_ i: Int, moving: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(session.id))
            .updating($trace) { value, state, _ in
                state = Trace(start: i, point: value.location, moving: moving)
            }
            .onEnded { value in
                guard !readOnly, inside(value.location) else { return }
                if moving {
                    guard let selection, selection.first == i,
                          let drop = DocsBlockDrop.resolve(value.location, frames: frames,
                                                           index: index, selection: selection,
                                                           expanded: outlineRows.visible) else { return }
                    perform(.move(drop.destination))
                } else if let end = frames.first(where: { $0.value.contains(value.location) })?.key {
                    if i == end { tapCircle(i) } else { extend(end, from: i) }
                }
            }
    }

    @ViewBuilder private func row(_ i: Int, hidden: Int, selected: TextBlockSelection?,
                                   dragHandle: Bool, drop: DocsBlockDrop?) -> some View {
        let block = blocks[i]
        let label = snapshot.label(at: i)
        let highlighted = selected?.range.contains(i) == true
        let base = page.map { blocks[$0].depth + 1 } ?? 0
        let isPage = block.kind == .page
        let heading = block.kind != .paragraph || snapshot.levels[i] != nil
        HStack(spacing: 0) {
            if !readOnly {
                Image(systemName: highlighted ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 48).contentShape(Rectangle())
                    .highPriorityGesture(gesture(i, moving: false))
                    .accessibilityLabel("Select \(label)")
                    .accessibilityAddTraits(highlighted ? [.isSelected, .isButton] : .isButton)
                    .accessibilityAction { tapCircle(i) }
                    .accessibilityAction(named: "Start new selection") { select(i) }
            }
            if heading {
                Button {
                    if isPage { openPage(i) }
                    else {
                        if !folded.insert(block.id).inserted { folded.remove(block.id) }
                        refreshRows()
                        if let selected, !outlineRows.visible.contains(selected.first) ||
                            !outlineRows.visible.contains(selected.last) { select(i) }
                    }
                } label: {
                    Image(systemName: isPage ? "doc.text" : (folded.contains(block.id) ? "chevron.right" : "chevron.down"))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(isPage ? "Open page \(label)" : (folded.contains(block.id) ? "Expand \(label)" : "Collapse \(label)"))
            }
            Button {
                if isPage { openPage(i) } else { go(i) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(heading ? .headline : .body).lineLimit(4)
                        .foregroundStyle(.primary).multilineTextAlignment(.leading)
                    if hidden > 0 {
                        Text("\(hidden) \(isPage ? "inside" : "hidden")").font(.caption).foregroundStyle(.secondary)
                    }
                    if let badges = session.attachments[i] {
                        Text(badges.joined(separator: " · ")).font(.caption.weight(.medium)).foregroundStyle(.tint)
                    }
                }
                .padding(.leading, CGFloat(min(4, max(0, block.depth - base))) * 10)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isPage ? "Open child page" : "Go to text")
            if dragHandle && !readOnly {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tint)
                    .frame(width: 44, height: 48).contentShape(Rectangle())
                    .highPriorityGesture(gesture(i, moving: true))
                    .accessibilityLabel("Move selected blocks")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { choosingMove = true }
                    .accessibilityAction(named: "Move up") { perform(.up) }
                    .accessibilityAction(named: "Move down") { perform(.down) }
            }
        }
        .padding(.trailing, 6)
        .background(rowBackground(highlighted, page: isPage), in: RoundedRectangle(cornerRadius: 12))
        .background(GeometryReader { proxy in
            Color.clear.preference(key: BlockRowFrames.self, value: [i: proxy.frame(in: .named(session.id))])
        })
        .overlay(alignment: drop?.below == true ? .bottom : .top) {
            if drop != nil { Capsule().fill(Color.accentColor).frame(height: 3) }
        }
    }

    private func rowBackground(_ active: Bool, page: Bool) -> Color {
        if active { return Color(red: 0.1, green: 0.73, blue: 0.94).opacity(0.19) }
        return page ? Color(uiColor: .secondarySystemBackground) : .clear
    }

    @discardableResult
    private func copySelection(_ selected: TextBlockSelection, as mode: DocsCopy) -> Bool {
        let range = DocsLists.contentRange(selected, in: snapshot)
        do {
            let rich = snapshot.rich.attributedSubstring(from: range)
            UIPasteboard.general.items = [try mode.payload(rich)]
            copied = true
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    private func tool(_ title: String, _ icon: String, color: Color = .primary) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
            Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(color)
        .frame(minWidth: 58, minHeight: 62)
        .contentShape(Rectangle())
    }

    private func actions(_ selected: TextBlockSelection) -> some View {
        let first = blocks[selected.first]
        let one = selected.count == 1
        return HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        do { try edit?(selected, false) } catch { message = error.localizedDescription }
                    } label: { tool("Style", "textformat", color: .purple) }
                    Button {
                        do { try commands(selected, true) } catch { message = error.localizedDescription }
                    } label: { tool("New Cell Block", "plus.square", color: .accentColor) }
                    .accessibilityLabel("New Cell Block")
                    Menu {
                        Button("Copy", systemImage: "doc.on.doc") { copySelection(selected, as: .rtf) }
                        Button("Cut", systemImage: "scissors") { cutting = true; confirmDelete = true }
                            .disabled(selected.range.contains { session.attachments[$0] != nil || blocks[$0].content != nil || blocks[$0].task != nil || blocks[$0].kind != .paragraph })
                        Button("Duplicate", systemImage: "plus.square.on.square") { perform(.duplicate) }
                        Divider()
                        Menu("Copy As", systemImage: "square.and.arrow.up") {
                            ForEach(DocsCopy.allCases, id: \.self) { mode in
                                Button(mode.rawValue) { copySelection(selected, as: mode) }
                            }
                        }
                        Button("Block Commands", systemImage: "command") {
                            do { try commands(selected, false) } catch { message = error.localizedDescription }
                        }.disabled(!one)
                        Button("Go to Text", systemImage: "arrow.up.right") { go(selected.first) }
                        Button("Copy Block Link", systemImage: "link") {
                            do { try copy(first.id); copied = true } catch { message = error.localizedDescription }
                        }.disabled(!one || !canCopy)
                    } label: { tool(copied ? "Copied" : "Actions", "square.and.arrow.up") }
                    .accessibilityLabel("Block actions")
                    Button { select(nil) } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("\(selected.count) selected", systemImage: "xmark.circle.fill")
                            Label("\(selected.count)", systemImage: "xmark.circle.fill")
                        }
                        .font(.headline).frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Clear selection of \(selected.count) blocks")
                    Menu {
                        Button("Move To…", systemImage: "arrow.right.square") { choosingMove = true }
                        Button("Move Up", systemImage: "arrow.up") { perform(.up) }
                        Button("Move Down", systemImage: "arrow.down") { perform(.down) }
                        Button("Indent into Previous Group", systemImage: "increase.indent") { perform(.indent) }
                        Button("Lift to Parent", systemImage: "decrease.indent") { perform(.lift) }.disabled(first.depth == 0)
                    } label: { tool("Move", "arrow.up.arrow.down") }
                    .accessibilityLabel("Move")
                    Menu {
                        if !one { Text("Select one block for a child page, ungrouping or a link.") }
                        if let merge, let candidate = DocsMerge(session, selection: selected) {
                            Button("Merge Into One Block", systemImage: "text.alignleft") {
                                guard !checkingMerge, selection == selected else { return }
                                checkingMerge = true
                                Task { @MainActor in
                                    defer { checkingMerge = false }
                                    do {
                                        try await merge(candidate) { selection == selected }
                                    } catch { message = error.localizedDescription }
                                }
                            }.disabled(checkingMerge)
                        }
                        Button("Group as Section") { request(.section) }
                        Button("Group as Page") { request(.page) }
                        Button(first.kind == .paragraph ? "New Page After" : "New Child Page") { request(.child) }.disabled(!one)
                        Button("Ungroup") { perform(.ungroup) }.disabled(!one || first.kind == .paragraph)
                    } label: {
                        tool("Group", "rectangle.3.group")
                    }
                    .accessibilityLabel("Group")
                    if one && first.kind == .paragraph && first.content == nil && session.attachments[selected.first] == nil {
                        Button {
                            do { try edit?(selected, true) } catch { message = error.localizedDescription }
                        } label: { tool("Reminder", "bell") }
                    }
                }
                .padding(.horizontal, 10)
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider().frame(height: 54)
            Button(role: .destructive) {
                cutting = false
                confirmDelete = true
            } label: {
                tool("Delete", "trash", color: .red)
                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 540)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .padding(10)
    }
}

/// Unified interleaved media-flow entry for modern Docs (8O.2 / G6).
/// Keeps sketches, file attachments, and rich link cards ordered by block ownership
/// and creation timestamp instead of separate category-grouped loops.
enum DocsMediaFlowItem: Identifiable, Equatable {
    case file(DocsFileAttachment)
    case link(DocsRichLinkCard)
    case sketch(DocsSketchObject)

    struct Anchor: Equatable {
        let blockID: UUID?
        let timestamp: Date
    }

    var id: String {
        switch self {
        case .file(let f): return "file-\(f.id.uuidString)"
        case .link(let l): return "link-\(l.id.uuidString)"
        case .sketch(let s): return "sketch-\(s.id.uuidString)"
        }
    }

    var placementID: UUID {
        switch self {
        case .file(let file): return file.id
        case .link(let link): return link.id
        case .sketch(let sketch): return sketch.id
        }
    }

    var blockID: UUID? { anchor.blockID }

    var anchor: Anchor {
        switch self {
        case .file(let f): return Anchor(blockID: f.blockID, timestamp: f.addedAt)
        case .link(let l): return Anchor(blockID: l.blockID, timestamp: l.addedAt)
        case .sketch(let s): return Anchor(blockID: s.blockID, timestamp: s.createdAt)
        }
    }

    var accessibilityKind: String {
        switch self {
        case .file: return "file"
        case .link: return "link card"
        case .sketch: return "sketch"
        }
    }
}

/// Lossless page/fold visibility projection for Docs media (8P.2 / P11 / R03).
/// Items whose owning block is hidden, previewed in a parent, or inside a folded
/// section are excluded from the active route. Legacy unowned or dangling items
/// appear ONCE in `unassigned` on Root only (never leaking into child pages).
struct DocsMediaProjection: Equatable {
    let owned: [DocsMediaFlowItem]
    let unassigned: [DocsMediaFlowItem]
    var isEmpty: Bool { owned.isEmpty && unassigned.isEmpty }
}

enum DocsMediaFlowOrder {
    /// Sorts mixed media items by their owning block's document index (unanchored items last),
    /// then timestamp ascending, then stable ID.
    static func sorted(
        files: [DocsFileAttachment],
        links: [DocsRichLinkCard],
        sketches: [DocsSketchObject],
        blockOrder: [UUID: Int]
    ) -> [DocsMediaFlowItem] {
        let combined: [DocsMediaFlowItem] =
            sketches.map(DocsMediaFlowItem.sketch) +
            files.map(DocsMediaFlowItem.file) +
            links.map(DocsMediaFlowItem.link)
        return combined.sorted { lhs, rhs in
            let li = lhs.blockID.flatMap { blockOrder[$0] } ?? Int.max
            let ri = rhs.blockID.flatMap { blockOrder[$0] } ?? Int.max
            if li != ri { return li < ri }
            let lt = lhs.anchor.timestamp
            let rt = rhs.anchor.timestamp
            if lt != rt { return lt < rt }
            return lhs.id < rhs.id
        }
    }

    static func project(
        files: [DocsFileAttachment],
        links: [DocsRichLinkCard],
        sketches: [DocsSketchObject],
        index: TextBlockIndex?,
        flow: DocsPageFlow,
        isRoot: Bool
    ) -> DocsMediaProjection {
        var blockOrder = [UUID: Int]()
        if let index {
            blockOrder.reserveCapacity(index.blocks.count)
            for (row, block) in index.blocks.enumerated() {
                blockOrder[block.id] = row
            }
        }
        let all = sorted(files: files, links: links, sketches: sketches, blockOrder: blockOrder)
        var owned = [DocsMediaFlowItem]()
        var unassigned = [DocsMediaFlowItem]()
        for item in all {
            if let bid = item.blockID, let row = blockOrder[bid] {
                guard !flow.hidden.contains(row), !flow.previews.contains(row) else { continue }
                owned.append(item)
            } else if isRoot {
                unassigned.append(item)
            }
        }
        return DocsMediaProjection(owned: owned, unassigned: unassigned)
    }
}
