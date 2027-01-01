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

    static func duplicateTitleIDs(in entries: [(id: UUID, title: String)]) -> Set<UUID> {
        let groups = Dictionary(grouping: entries) { entry in
            let trimmed = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Untitled" : trimmed
        }
        return Set(groups.values.filter { $0.count > 1 }.flatMap { $0.map { $0.id } })
    }

    static func splitRowSubtitle(id: UUID, dailyDate: TextNoteDay?, duplicate: Bool) -> String? {
        guard duplicate else { return nil }
        let short = String(id.uuidString.prefix(6))
        if let day = dailyDate {
            return "Daily Note \(day.key) · \(short)"
        }
        return short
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
    @Environment(\.dynamicTypeSize) private var typeSize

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
                    HStack {
                        Button("Swap panes") { navigate(.swap) }.frame(minHeight: 44)
                        Divider().frame(width: 8, height: 12)
                        Button("Close Split") { navigate(.close) }.frame(minHeight: 44)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Button("Swap panes") { navigate(.swap) }.frame(minHeight: 44)
                        Button("Close Split") { navigate(.close) }.frame(minHeight: 44)
                    }
                }
                .font(.subheadline)
                .padding(8)
            }
            if mode == .folders {
                folders()
            } else {
                let duplicateIDs = DocsRailLayout.duplicateTitleIDs(in: notes.map { (id: $0.id, title: $0.title) })
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text("Tap a title to open on the left. Choose Split to open on the right.")
                            .font(.caption).foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 6).padding(.bottom, 6)
                        ForEach(notes) { note in
                            splitRow(note, duplicate: duplicateIDs.contains(note.id)).id(note.id.uuidString)
                        }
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

    private func splitRow(_ note: NoteCardSummary, duplicate: Bool) -> some View {
        let primary = note.id == bridge?.primary
        let secondary = note.id == bridge?.secondary
        let displayTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : note.title
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Button {
                if primary { navigate(.focus(.primary)) }
                else if secondary { navigate(.swap) }
                else if let bridge, bridge.role == .secondary,
                        bridge.currentNotes.contains(where: { $0.id == bridge.primary && !$0.isTextDocument }) {
                    pendingLeft = LeftReplacement(primary: bridge.primary, target: note.id, title: displayTitle)
                } else { navigate(.replace(.primary, note.id)) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(displayTitle).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if let subtitle = DocsRailLayout.splitRowSubtitle(id: note.id, dailyDate: note.dailyDate, duplicate: duplicate) {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    Text(note.modifiedAt, style: .date).font(.caption2).foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .accessibilityValue(primary ? "Left pane" : (secondary ? "Right pane" : ""))
            .accessibilityHint(secondary ? "Swap panes" : "Open on the left")
            .accessibilityAddTraits(primary ? .isSelected : [])
            if primary {
                Text("Active")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentBlue)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 4 : 0)
            } else {
                Button(secondary ? "Opened" : "Split") {
                    navigate(secondary ? .focus(.secondary) : .replace(.secondary, note.id))
                }
                .font(.caption.weight(.medium)).foregroundStyle(palette.accentBlue)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(secondary ? "Focus right pane" : "Open \(displayTitle) on the right")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            primary ? palette.accentBlue.opacity(0.12) : (secondary ? palette.accentBlue.opacity(0.06) : Color.clear),
            in: RoundedRectangle(cornerRadius: 9)
        )
    }
}
