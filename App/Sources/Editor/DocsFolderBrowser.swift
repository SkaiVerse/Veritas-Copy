import SwiftUI
import DocumentModel

enum DocsFolderSheet: Identifiable {
    case export(DocsFolders.Location?)
    case chooser, all, starred, recentlyClosed, customize, create(DocsFolders.Row?), tag(String), calendar, quick, entry
    var id: String {
        switch self {
        case .export: return "Export Docs"
        case .quick: return "Quick Open"
        case .entry: return "Quick Entry"
        case .chooser: return "New Tab"
        case .all: return "All Docs"
        case .starred: return "Starred"
        case .recentlyClosed: return "Recently Closed"
        case .customize: return "Customize"
        case .create: return "New Document"
        case .tag(let name): return "#" + name
        case .calendar: return "Calendar"
        }
    }
}

struct DocsFolderState {
    var expanded = Set<DocsFolders.Location>()
    var selected: DocsFolders.Location?
}

struct DocsFolderBrowser: View {
    let folders: DocsFolders
    let palette: VeritasThemePalette
    let tabs: DocsTabHistory
    let current: UUID
    let peer: UUID?
    let child: String?
    let preferences: DocsFolderPreferences
    let writable: Bool
    @Binding var state: DocsFolderState
    @Binding var position: String?
    let present: (DocsFolderSheet) -> Void
    let tasks: (Bool) -> Void
    let open: (UUID) -> Void
    let close: (UUID) -> Void
    var change: ((NoteCardSummary, DocsFolderChange) -> Void)? = nil
    var share: ((NoteCardSummary) -> Void)? = nil
    var canExport = false
    @State private var pendingTrash: NoteCardSummary?
    @State private var exposedRow: String?

    private var target: DocsFolders.Row? {
        let location = state.selected ?? folders.byID[current].map { folders.location($0) } ?? .unfiled
        return folders.row(location)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                shortcut("Quick Open", "magnifyingglass") { present(.quick) }.id("quick")
                if writable {
                    shortcut("Quick Entry", "square.and.pencil") { present(.entry) }.id("entry")
                }
                heading("Tabs")
                ForEach(tabs.open, id: \.self) { id in
                    if let note = folders.byID[id] {
                        tab(note).id("tab-\(id)")
                    }
                }
                shortcut("New Tab", "plus") { present(.chooser) }.id("chooser")
                if !tabs.closed.isEmpty {
                    shortcut("Recently Closed", "clock.arrow.circlepath") { present(.recentlyClosed) }.id("closed")
                }
                ForEach(preferences.order) { section in
                    if !preferences.hidden.contains(section) {
                        sectionRows(section)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 10).padding(.bottom, 12)
        }
        .scrollPosition(id: $position)
        .alert("Move Doc to Trash?", isPresented: Binding(
            get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }
        ), presenting: pendingTrash) { note in
            Button("Move to Trash", role: .destructive) { change?(note, .trash) }
            Button("Cancel", role: .cancel) {}
        } message: { note in
            Text("\(note.title.isEmpty ? "Untitled" : note.title) in \(folders.path(note)). Restore it from Library Trash.")
        }
        .onChange(of: current) { _, _ in pendingTrash = nil }
        .onChange(of: peer) { _, _ in pendingTrash = nil }
    }

    private func tab(_ note: NoteCardSummary) -> some View {
        HStack(spacing: 0) {
            document(note, subtitle: note.id == current ? child : nil, section: "tab")
            Button { close(note.id) } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Close tab \(note.title.isEmpty ? "Untitled" : note.title)")
            .disabled(note.id == peer)
            .help(note.id == peer ? "Manage this tab from its pane" : "Close tab")
        }
        .background(note.id == current ? palette.sidebarSelectedRow : Color.clear, in: RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder private func sectionRows(_ section: DocsFolderSection) -> some View {
        heading(section.rawValue).id(section.rawValue)
        switch section {
        case .library:
            ForEach(DocsFolderShortcut.allCases) { item in
                if !preferences.shortcutsHidden.contains(item) {
                    shortcutRow(item).id(item.rawValue)
                }
            }
        case .starred:
            if folders.favorites.isEmpty { hint("No starred Docs") }
            ForEach(folders.favorites) { note in
                document(note, subtitle: folders.path(note), section: "star").id("star-\(note.id)")
            }
        case .folders:
            hint("Doc counts include subfolders")
            ForEach(folders.visibleRows(expanded: state.expanded)) { row in
                folder(row).id("folder-\(row.id)")
                if state.expanded.contains(row.id) {
                    ForEach(folders.contents(row.id)) { note in
                        document(note, subtitle: nil, section: "folder").padding(.leading, CGFloat(min(4, row.depth + 1)) * 12)
                            .id("doc-\(note.id)")
                    }
                    if row.count == 0 && !row.hasChildren { hint("No Docs") }
                }
            }
        case .tags:
            if preferences.pins.isEmpty { hint("Pin a Docs tag in Customize") }
            ForEach(preferences.pins, id: \.self) { tag in
                shortcut(tag, "number") { present(.tag(tag)) }.id("tag-\(tag)")
            }
        }
    }

    @ViewBuilder private func shortcutRow(_ item: DocsFolderShortcut) -> some View {
        switch item {
        case .create:
            Button {
                present(.create(target?.canCreate == true ? target : nil))
            } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text(item.rawValue)
                        Text(target?.canCreate == true ? target?.path ?? "" : "Choose a subject").lineLimit(1).truncationMode(.head)
                            .font(.caption).foregroundStyle(palette.secondaryText)
                    }
                } icon: { Image(systemName: "square.and.pencil") }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .padding(.horizontal, 8)
            .disabled(!writable)
        case .all:
            shortcut(item.rawValue, "doc.on.doc") { present(.all) }
                .contextMenu {
                    if canExport && !folders.docs.isEmpty {
                        Button("Export All Docs", systemImage: "square.and.arrow.up") { present(.export(nil)) }
                    }
                }
        case .calendar: shortcut(item.rawValue, "calendar") { present(.calendar) }
        case .tasks:
            HStack(spacing: 0) {
                shortcut(item.rawValue, "checklist") { tasks(false) }
                if writable {
                    Button { tasks(true) } label: {
                        Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("New task in current Doc")
                }
            }
        }
    }

    private func folder(_ row: DocsFolders.Row) -> some View {
        let expanded = state.expanded.contains(row.id)
        return Button {
            state.selected = row.id
            if expanded { state.expanded.remove(row.id) } else { state.expanded.insert(row.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                    .font(.caption2.weight(.semibold)).frame(width: 12)
                Image(systemName: row.color == nil ? "folder" : "folder.fill")
                    .foregroundStyle(row.color.map { Color(hex: $0) } ?? palette.secondaryText)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name).lineLimit(1)
                    if row.depth > 0 {
                        Text(row.path).lineLimit(1).truncationMode(.middle)
                            .font(.caption2).foregroundStyle(palette.secondaryText)
                    }
                }
                Spacer(minLength: 2)
                Text("\(row.count)").monospacedDigit().font(.caption).foregroundStyle(palette.secondaryText)
            }
            .padding(.leading, CGFloat(min(4, row.depth)) * 12)
            .frame(minHeight: 44).padding(.horizontal, 8).contentShape(Rectangle())
        }
        .accessibilityLabel(row.path)
        .accessibilityValue("\(row.count) Docs including subfolders, \(expanded ? "expanded" : "collapsed")")
        .accessibilityAddTraits(target?.id == row.id ? .isSelected : [])
        .background(target?.id == row.id ? palette.sidebarSelectedRow : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .contextMenu {
            if canExport && row.resolved && row.count > 0 {
                Button("Export Folder", systemImage: "square.and.arrow.up") { present(.export(row.id)) }
            }
            if writable && row.canCreate {
                Button("New Document", systemImage: "square.and.pencil") { present(.create(row)) }
            }
        }
    }

    private func document(_ note: NoteCardSummary, subtitle: String?, section: String) -> some View {
        let key = "\(section)-\(note.id)"
        let canEdit = writable && change != nil && note.id != peer
        let canShare = share != nil && note.id != peer
        let count = (canShare ? 1 : 0) + (canEdit ? (note.id == current ? 1 : 2) : 0)
        return Button {
            if exposedRow != nil { exposedRow = nil } else { open(note.id) }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title.isEmpty ? "Untitled" : note.title).lineLimit(1)
                    if let subtitle { Text(subtitle).lineLimit(1).font(.caption).foregroundStyle(palette.secondaryText) }
                }
            } icon: { Image(systemName: note.id == peer ? "rectangle.split.2x1" : "doc.text") }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 8).contentShape(Rectangle())
        }
        .accessibilityHint(folders.path(note))
        .accessibilityAddTraits(note.id == current ? .isSelected : [])
        .contextMenu { rowCommands(note) }
        .accessibilityActions { rowCommands(note) }
        .modifier(DocsFolderSwipe(key: key, exposed: $exposedRow, count: count) {
            rowCommands(note)
        })
    }

    @ViewBuilder private func rowCommands(_ note: NoteCardSummary) -> some View {
        if let share, note.id != peer {
            Button("Share…", systemImage: "square.and.arrow.up") {
                exposedRow = nil
                share(note)
            }
        }
        if writable, change != nil, note.id != peer {
            Button(note.isFavorite ? "Unstar" : "Star", systemImage: note.isFavorite ? "star.slash" : "star") {
                exposedRow = nil
                change?(note, .favorite(!note.isFavorite))
            }
            if note.id != current {
                Button("Move to Trash", systemImage: "trash", role: .destructive) {
                    exposedRow = nil
                    pendingTrash = note
                }
            }
        }
    }

    private func shortcut(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 8).contentShape(Rectangle())
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(palette.secondaryText)
            .padding(.horizontal, 8).padding(.top, 12).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(palette.secondaryText).padding(.horizontal, 8).padding(.vertical, 4)
    }
}

/// Lock the initial axis. A vertical scroll cannot turn into a row action.
struct DocsFolderPull {
    private(set) var horizontal: Bool?
    private(set) var distance: CGFloat = 0

    mutating func track(_ translation: CGSize, rtl: Bool, open: Bool, width: CGFloat) {
        if horizontal == nil { horizontal = abs(translation.width) > abs(translation.height) }
        let initial = open ? width : 0
        let delta = rtl ? translation.width : -translation.width
        distance = horizontal == true ? min(width, max(0, initial + delta)) : initial
    }
}

private struct DocsFolderSwipe<Commands: View>: ViewModifier {
    let key: String
    @Binding var exposed: String?
    let count: Int
    @ViewBuilder let commands: () -> Commands
    @GestureState private var pull = DocsFolderPull()
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var open: Bool { exposed == key }
    private var width: CGFloat { CGFloat(count) * 44 }
    private var distance: CGFloat {
        pull.horizontal == true ? pull.distance : (open ? width : 0)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if count == 0 {
            content
        } else {
            content
                .offset(x: direction == .rightToLeft ? distance : -distance)
                .overlay(alignment: .trailing) {
                    if distance > 0 {
                        HStack(spacing: 0) { commands() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(DocsFolderActionStyle())
                            .frame(width: width)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                            .frame(width: distance, alignment: .leading)
                            .clipped()
                            .allowsHitTesting(open && pull.horizontal == nil)
                            .accessibilityHidden(true)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .animation(reduce || pull.horizontal != nil ? nil : .easeOut(duration: 0.18), value: distance)
                .simultaneousGesture(DragGesture(minimumDistance: 14, coordinateSpace: .global)
                    .updating($pull) { value, state, _ in
                        state.track(value.translation, rtl: direction == .rightToLeft, open: open, width: width)
                    }
                    .onEnded { _ in
                        guard pull.horizontal == true else { return }
                        exposed = pull.distance >= width / 2 ? key : nil
                    })
                .onDisappear { if open { exposed = nil } }
        }
    }
}

private struct DocsFolderActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.accentColor)
            .frame(width: 44, height: 44)
            .background(configuration.isPressed ? Color.primary.opacity(0.12) : .clear, in: Circle())
            .contentShape(Rectangle())
    }
}
