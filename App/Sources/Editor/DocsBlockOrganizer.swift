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
        let objects = Self.anchors(note)
        ownership = objects.mapValues { $0.offset }
        var names = [Int: [String]]()
        for object in objects.values {
            names[snapshot.index.index(at: object.offset), default: []].append(object.name)
        }
        attachments = names.mapValues { $0.sorted() }
    }

    private static func anchors(_ note: VeritasDocument) -> [UUID: (offset: Int, name: String)] {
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
        return result
    }

    func accepts(_ note: VeritasDocument, revision: Int) -> Bool {
        note.layoutMode == .textDocument && note.id == snapshot.noteID && self.revision == revision &&
            Self.anchors(note).mapValues { $0.offset } == ownership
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

    /// Only a horizontal, single-finger gesture away from the navigation edges
    /// may claim a paragraph. Native selection and composition always win.
    static func maySwipe(start: CGFloat, width: CGFloat, velocity: CGPoint, selected: NSRange,
                         marked: Bool, editing: Bool, enabled: Bool) -> Bool {
        enabled && !marked && !editing && selected.length == 0 && start >= 28 && start < width - 28 &&
            abs(velocity.x) > abs(velocity.y) * 1.6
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
        .alert(prompt == .section ? "Group as Section" : (prompt == .page ? "Group as Page" : "New Page"),
               isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
               presenting: prompt) { kind in
            TextField("Title", text: $name)
            Button("Create") { perform(kind == .child ? .childPage(name) : .wrap(kind == .page ? .page : .section, name)) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(selection?.range.count ?? 0) blocks including descendants?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Blocks", role: .destructive) { perform(.delete) }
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
            Button("Done", action: close).fontWeight(.semibold).frame(minHeight: 44)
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
        if active { return Color.accentColor.opacity(0.14) }
        return page ? Color(uiColor: .secondarySystemBackground) : .clear
    }

    private func actions(_ selected: TextBlockSelection) -> some View {
        let first = blocks[selected.first]
        let one = selected.count == 1
        return HStack(spacing: 4) {
            Button { select(nil) } label: {
                ViewThatFits(in: .horizontal) {
                    Label("\(selected.count) selected", systemImage: "xmark.circle.fill")
                    Label("\(selected.count)", systemImage: "xmark.circle.fill")
                }
                .font(.headline).frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("Clear selection of \(selected.count) blocks")
            Spacer(minLength: 0)
            Button {
                do { try commands(selected, true) } catch { message = error.localizedDescription }
            } label: {
                Image(systemName: "plus.square").frame(width: 44, height: 44)
            }.accessibilityLabel("New Cell Block").help("New Cell Block")
            Menu {
                Button("Move To…", systemImage: "arrow.right.square") { choosingMove = true }
                Button("Move Up", systemImage: "arrow.up") { perform(.up) }
                Button("Move Down", systemImage: "arrow.down") { perform(.down) }
                Button("Indent into Previous Group", systemImage: "increase.indent") { perform(.indent) }
                Button("Lift to Parent", systemImage: "decrease.indent") { perform(.lift) }.disabled(first.depth == 0)
            } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }
            .accessibilityLabel("Move")
            Menu {
                if !one { Text("Select one block for a child page, ungrouping or a link.") }
                Button("Group as Section") { request(.section) }
                Button("Group as Page") { request(.page) }
                Button(first.kind == .paragraph ? "New Page After" : "New Child Page") { request(.child) }.disabled(!one)
                Button("Ungroup") { perform(.ungroup) }.disabled(!one || first.kind == .paragraph)
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Group", systemImage: "rectangle.3.group")
                    Image(systemName: "rectangle.3.group")
                }.frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Group")
            Menu {
                Button("Block Commands", systemImage: "command") {
                    do { try commands(selected, false) } catch { message = error.localizedDescription }
                }.disabled(!one)
                Button("Go to Text", systemImage: "arrow.up.right") { go(selected.first) }
                Button("Duplicate", systemImage: "plus.square.on.square") { perform(.duplicate) }
                Button(copied ? "Copied" : "Copy Block Link", systemImage: "link") {
                    do { try copy(first.id); copied = true } catch { message = error.localizedDescription }
                }.disabled(!one || !canCopy)
                Divider()
                Button("Delete Blocks…", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            .accessibilityLabel("Block actions")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.bar)
    }
}
