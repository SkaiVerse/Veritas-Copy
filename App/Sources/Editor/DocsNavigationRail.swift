import SwiftUI
import DocumentModel

enum DocsRailMode: Int, CaseIterable, Identifiable {
    case folders, documents, split
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .folders: return "Folders"
        case .documents: return "Documents"
        case .split: return "Split"
        }
    }
    var icon: String {
        switch self {
        case .folders: return "folder"
        case .documents: return "doc.text"
        case .split: return "rectangle.split.2x1"
        }
    }
}

struct DocsRailLayout {
    let paneWidth: CGFloat
    var docked: Bool { paneWidth >= 780 }
    var width: CGFloat { min(276, max(0, paneWidth - 44)) }
    var inset: CGFloat { docked ? width : 0 }

    func visible(open: Bool, focus: Bool, inserting: Bool) -> Bool {
        open && !focus && (docked || !inserting)
    }
}

/// Kept by the editor (one instance per pane and document) across panel changes.
struct DocsRailMemory {
    var foldedIDs = Set<UUID>()
    var showReplace = false
    var showCompletedTasks = false
    var findBodyLimit = DocsInspectorProjection.defaultBodyFindLimit
    var outlineRow: UUID?
    var taskRow: UUID?
    var attachmentRow: String?
    var findRow: String?
    var folderRow: String?
    var splitRow: String?
}

struct DocsRailMenu: View {
    let mode: DocsRailMode
    let select: (DocsRailMode) -> Void
    let enableFocus: (() -> Void)?
    let pages: () -> Void
    let customize: () -> Void

    var body: some View {
        if let enableFocus {
            Button("Enable Focus Mode", systemImage: "scope", action: enableFocus)
        }
        Section("Show") {
            Picker("Sidebar mode", selection: Binding(get: { mode }, set: select)) {
                ForEach(DocsRailMode.allCases) { item in
                    Label(item.title, systemImage: item.icon).tag(item)
                }
            }
            .pickerStyle(.inline)
        }
        if mode == .folders {
            Button("Customize", systemImage: "slider.horizontal.3", action: customize)
        }
        Button("Pages & Blocks", systemImage: "rectangle.3.group", action: pages)
    }
}

/// Only the selected panel is mounted. The editor and its scroll proxy stay
/// outside the transition, and the footer takes its own space below the list.
struct DocsNavigationRail<Inspector: View, Folders: View>: View {
    let mode: DocsRailMode
    let select: (DocsRailMode) -> Void
    let palette: VeritasThemePalette
    let notes: [NoteCardSummary]
    let bridge: DocsSplitBridge?
    let navigate: (DocsNavigationAction) -> Void
    let close: () -> Void
    @Binding var memory: DocsRailMemory
    @ViewBuilder let folders: () -> Folders
    @ViewBuilder let inspector: () -> Inspector
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Group {
                    if mode == .documents {
                        inspector()
                    } else {
                        browser
                    }
                }
                .id(mode)
                .transition(reduceMotion ? .identity : .push(from: entryEdge))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: mode)
            Divider()
            HStack(spacing: 0) {
                ForEach(DocsRailMode.allCases) { item in
                    Button { select(item) } label: {
                        Circle()
                            .fill(item == mode ? palette.primaryText : palette.secondaryText.opacity(0.42))
                            .frame(width: item == mode ? 9 : 6, height: item == mode ? 9 : 6)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityValue("\(item.rawValue + 1) of 3")
                    .accessibilityAddTraits(item == mode ? .isSelected : [])
                    .help(item.title)
                }
            }
            .background(.thinMaterial, in: Capsule())
            .padding(.vertical, 6)
        }
        .background(palette.sidebarBackground)
        .accessibilityAction(.escape) { close() }
        .onAppear { previous = mode }
        .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { value in
            let dx = value.translation.width
            guard abs(dx) > 2 * abs(value.translation.height), abs(dx) > 55 else { return }
            let forward = direction == .leftToRight ? dx < 0 : dx > 0
            if let next = DocsRailMode(rawValue: mode.rawValue + (forward ? 1 : -1)) { select(next) }
        })
        .onChange(of: mode) { _, next in
            previous = next
            pendingLeft = nil
        }
        .confirmationDialog("Open on the left?", isPresented: Binding(
            get: { pendingLeft != nil }, set: { if !$0 { pendingLeft = nil } }
        ), titleVisibility: .visible, presenting: pendingLeft) { request in
            Button("Open on the left") {
                guard bridge?.primary == request.primary, mode == .split else { return }
                navigate(.replace(.primary, request.target))
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("The handwritten note on the left will close. Open \(request.title) in its place?")
        }
    }

    @State private var previous: DocsRailMode = .folders
    @State private var pendingLeft: LeftReplacement?

    private struct LeftReplacement {
        let primary: UUID
        let target: UUID
        let title: String
    }
    private var entryEdge: Edge { mode.rawValue < previous.rawValue ? .leading : .trailing }

    private var browser: some View {
        VStack(spacing: 0) {
            HStack {
                Label(mode.title, systemImage: mode.icon).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close sidebar")
            }
            .padding(.horizontal, 14)
            Divider()
            if mode == .split, let bridge, bridge.secondary != nil {
                ViewThatFits(in: .horizontal) {
                    HStack { splitCommands }
                    VStack { splitCommands }
                }
                .font(.subheadline)
                .padding(8)
            }
            if mode == .folders {
                folders()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text("Tap a title to open on the left. Choose Split to open on the right.")
                            .font(.caption).foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 6).padding(.bottom, 6)
                        ForEach(notes) { note in splitRow(note).id(note.id.uuidString) }
                    }
                    .scrollTargetLayout()
                    .padding(10)
                }
                .scrollPosition(id: $memory.splitRow)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.primaryText)
    }

    @ViewBuilder private var splitCommands: some View {
        Button("Swap panes") { navigate(.swap) }.frame(minHeight: 44)
        Divider().frame(width: 8, height: 12)
        Button("Close Split") { navigate(.close) }.frame(minHeight: 44)
    }

    private func splitRow(_ note: NoteCardSummary) -> some View {
        let primary = note.id == bridge?.primary
        let secondary = note.id == bridge?.secondary
        return HStack(spacing: 6) {
            Button {
                if primary { navigate(.focus(.primary)) }
                else if secondary { navigate(.swap) }
                else if let bridge, bridge.role == .secondary,
                        bridge.currentNotes.contains(where: { $0.id == bridge.primary && !$0.isTextDocument }) {
                    pendingLeft = LeftReplacement(primary: bridge.primary, target: note.id,
                                                  title: note.title.isEmpty ? "Untitled" : note.title)
                } else { navigate(.replace(.primary, note.id)) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.title.isEmpty ? "Untitled" : note.title).lineLimit(2)
                    Text(note.modifiedAt, style: .date).font(.caption2).foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityHint(secondary ? "Swap panes" : "Open on the left")
            if primary {
                Text("Active").font(.caption.weight(.semibold)).foregroundStyle(palette.accentBlue)
            } else {
                let displayTitle = note.title.isEmpty ? "Untitled" : note.title
                Button(secondary ? "Opened" : "Split") {
                    navigate(secondary ? .focus(.secondary) : .replace(.secondary, note.id))
                }
                .font(.caption.weight(.medium)).foregroundStyle(palette.accentBlue)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(secondary ? "Focus right pane" : "Open \(displayTitle) on the right")
            }
        }
        .padding(.horizontal, 6)
    }
}
