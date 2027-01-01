import SwiftUI
import DocumentModel

/// A private destination exists before the first capture, without allocating a
/// document. A failed registration read must never become a new Inbox.
struct DocsTaskListInbox {
    let id: UUID?
    let unavailable: Bool

    init(fallback: UUID? = nil, registered: UUID? = nil, readFailed: Bool = false,
         ordinaryIDs: Set<UUID> = []) {
        let candidate = registered ?? fallback
        let conflict = candidate.map { ordinaryIDs.contains($0) } ?? false
        unavailable = readFailed || conflict
        id = (readFailed || conflict) ? nil : candidate
    }

    var destination: DocsTaskGroup? {
        id.map { DocsTaskGroup(id: $0, title: DocsStrings.label("Inbox"), day: nil, rows: [], isInbox: true) }
    }

    func groups(_ ordered: [DocsTaskGroup], includeEmpty: Bool) -> [DocsTaskGroup] {
        guard let owner = destination else { return ordered }
        let items = ordered.first { $0.id == owner.id }?.rows ?? []
        guard includeEmpty || !items.isEmpty else { return ordered }
        return [DocsTaskGroup(id: owner.id, title: owner.title, day: nil, rows: items, isInbox: true)] +
            ordered.filter { $0.id != owner.id }
    }

    func canOpenDocument(_ owner: UUID) -> Bool { owner != id }

    static func sourceDisambiguation(title: String, isInbox: Bool) -> String {
        if isInbox { return DocsStrings.label("Private Inbox") }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let localizedInbox = DocsStrings.label("Inbox")
        if trimmed.localizedCaseInsensitiveCompare("Inbox") == .orderedSame ||
            trimmed.localizedCaseInsensitiveCompare(localizedInbox) == .orderedSame {
            return DocsStrings.label("Document")
        }
        return ""
    }
}

/// Pure presentation helpers shared by standalone-sheet and embedded Tasks modes.
struct DocsTaskListPresentation {
    enum EmptyState: Equatable {
        case loading, incomplete, noDestinations, emptyWithAdd, none
    }

    static func showsDismissButton(embedded: Bool) -> Bool { !embedded }

    static func emptyState(
        loading: Bool,
        matchCount: Int,
        groupCount: Int,
        skipped: Int,
        hasError: Bool,
        hasDestinations: Bool
    ) -> EmptyState {
        if loading { return .loading }
        guard matchCount == 0 && groupCount == 0 else { return .none }
        if skipped > 0 || hasError { return .incomplete }
        return hasDestinations ? .emptyWithAdd : .noDestinations
    }
}

struct TextTaskList: View {
    static func stacksRowActions(compact: Bool, accessible: Bool) -> Bool {
        compact || accessible
    }

    static func taskCountLabel(_ count: Int) -> String {
        count == 1 ? "1 task" : "\(count) tasks"
    }

    static func unreadableNoteWarning(_ count: Int) -> String {
        count == 1 ? "1 note could not be read. Try Refresh." : "\(count) notes could not be read. Try Refresh."
    }

    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    var inboxID: UUID? = nil
    var embedded: Bool = false
    let edit: @MainActor ([UUID], DocsTaskGroup?, (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument]
    let open: (VeritasDocument, TextBlockJump) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var alerts = TextTaskAlerts.shared
    @State private var rows: [TextTaskRow] = []
    @State private var titles = [String: AttributedString]()
    @State private var loading = true
    @State private var skipped = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingAlerts = false
    @State private var timingID: String?
    @State private var moving: TextTaskRow?
    @State private var editing: DocsTaskSession?
    @State private var adding: DocsTaskGroup?
    @State private var composing = false
    @State private var destinations = [DocsTaskGroup]()
    @State private var inbox = DocsTaskListInbox()
    @State private var createdDestination: TextTaskRow?
    @State private var selectedDate = Date()
    @State private var filter = TextTaskRow.Filter.open
    @State private var order = TextTaskRow.Order.note
    @SceneStorage("veritas.docs.tasks.pinnedSources") private var pinnedSources = ""
    private var pins: DocsTaskPins { DocsTaskPins(pinnedSources) }
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var collapsed = Set<UUID>()
    @State private var query = ""
    @State private var errorMessage: String?
    @State private var revision = UUID()

    private var canCompose: Bool {
        !loading && !selecting && !destinations.isEmpty && !composing && !showingAlerts &&
            editing == nil && moving == nil && timingID == nil
    }

    var body: some View {
        Group {
            if embedded { taskContent }
            else { NavigationStack { taskContent } }
        }
    }

    private var taskContent: some View {
            TimelineView(.everyMinute) { time in
                results(now: time.date)
            }
            .searchable(text: $query, prompt: "Task, page or note")
            .onChange(of: query) { _, _ in collapsed.removeAll() }
            .onChange(of: filter) { _, _ in collapsed.removeAll() }
            .navigationTitle(DocsStrings.label("Tasks"))
            .navigationBarTitleDisplayMode(embedded ? .large : .inline)
            .toolbar {
                if DocsTaskListPresentation.showsDismissButton(embedded: embedded) {
                    ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Done")) { dismiss() } }
                }
                ToolbarItemGroup(placement: .secondaryAction) {
                    pinMenu
                    Button(DocsStrings.label("Task Alerts"), systemImage: "bell") { showingAlerts = true }
                    Button(DocsStrings.label("Refresh"), systemImage: "arrow.clockwise") { selecting = false; selection.removeAll(); revision = UUID() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(DocsStrings.label(selecting ? "Cancel Selection" : "Select")) {
                        selecting.toggle()
                        selection.removeAll()
                    }
                    .disabled(loading)
                    Button(DocsStrings.label("Add Task"), systemImage: "plus") {
                        guard canCompose else { return }
                        adding = inbox.destination
                        composing = true
                    }
                    .keyboardShortcut("t", modifiers: [.control, .command])
                    .disabled(!canCompose)
                }
            }
            .sheet(isPresented: $composing, onDismiss: finishAdding) {
                DocsQuickTaskComposer(destinations: destinations, owner: $adding, createAndOpen: { title, details in
                    guard let group = adding else { throw DocsPlanningError.changed }
                    try create(in: group, title: title, details: details, reveal: true)
                }) { title, details in
                    guard let group = adding else { throw DocsPlanningError.changed }
                    try create(in: group, title: title, details: details, reveal: false)
                }
                .interactiveDismissDisabled()
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $moving, onDismiss: resumeReminder) { row in
                DocsTaskMoveSheet(row: row, destinations: destinations.filter { $0.id != row.noteID }) { target, createNew in
                    var transfer = DocsTaskTransfer(row: row, destination: target, inboxID: inbox.id)
                    if createNew {
                        try update([row.noteID, target.id], creating: target) { try transfer.stage($0) }
                    } else {
                        try update([row.noteID, target.id]) { try transfer.stage($0) }
                    }
                    collapsed.remove(target.id)
                    query = ""
                    if filter != .logbook { filter = row.completed ? .completed : .open }
                    moving = nil
                }
            }
            .sheet(item: $editing, onDismiss: resumeReminder) { session in
                DocsTaskDetailsSheet(snapshot: session.snapshot, store: store, summaries: summaries,
                                     ancestorPath: inbox.canOpenDocument(session.row.noteID) ? session.row.origin : DocsStrings.label("Inbox"),
                                     canMoveToDaily: false, moveToDaily: nil,
                                     canConvertToText: inbox.canOpenDocument(session.row.noteID)) { draft, remove in
                    guard !remove || inbox.canOpenDocument(session.row.noteID) else { throw TextBlockError.stale }
                    try update([session.row.noteID]) { source in
                        try session.applying(draft, remove: remove, to: source)
                    }
                    editing = nil
                }
                .interactiveDismissDisabled()
            }
            .sheet(isPresented: $showingAlerts, onDismiss: resumeReminder) {
                NavigationStack {
                    Form { TaskAlertControls(store: store, summaries: summaries) }
                        .navigationTitle(DocsStrings.label("Task Alerts"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(DocsStrings.label("Done")) { showingAlerts = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
            .onChange(of: timingID) { _, id in if id == nil { resumeReminder() } }
            .onChange(of: alerts.tapped) { _, id in
                if id != nil { resumeReminder() }
            }
            .task(id: revision) {
                let ticket = alerts.listTicket
                loading = true
                errorMessage = nil
                do {
                    let result = try await DocsTaskScan.read(summaries, store: store, includeTitles: true)
                    guard !Task.isCancelled else { return }
                    alerts.accept(result, ticket: ticket, summaries: summaries)
                    let owner = DocsTaskListInbox(fallback: inboxID, registered: result.inboxID,
                                                  readFailed: result.inboxUnavailable,
                                                  ordinaryIDs: Set(summaries.map(\.id)))
                    inbox = owner
                    destinations = result.destinations
                    if let destination = owner.destination { destinations.insert(destination, at: 0) }
                    if owner.unavailable { errorMessage = DocsStrings.label("Inbox unavailable. Refresh to try again.") }
                    titles = result.titles
                    rows = result.rows
                    skipped = result.failed
                } catch {
                    guard !Task.isCancelled else { return }
                    inbox = DocsTaskListInbox()
                    destinations = []
                    titles.removeAll()
                    rows = []
                    skipped = 0
                    errorMessage = error.localizedDescription
                    loading = false
                    return
                }
                loading = false
                resumeReminder()
            }
    }

    private func results(now: Date) -> some View {
        let matches = TextTaskRow.select(rows, filter: filter, order: order, query: query, now: now, selectedDate: selectedDate)
        let completedCount = TextTaskRow.select(rows, filter: .completed, order: order, query: query, now: now, selectedDate: selectedDate).count
        let showEmpty = query.isEmpty && (filter == .open || filter == .all)
        let groups = order == .note && filter != .logbook ? inbox.groups(pins.ordered(DocsTaskGroup.grouped(matches),
            includeEmptyFrom: query.isEmpty && (filter == .open || filter == .all) ? destinations : []),
            includeEmpty: showEmpty) : []
        let visible = matches.filter { filter == .logbook || order != .note || !collapsed.contains($0.noteID) }
        let emptyKind = DocsTaskListPresentation.emptyState(
            loading: loading,
            matchCount: matches.count,
            groupCount: groups.count,
            skipped: skipped,
            hasError: errorMessage != nil,
            hasDestinations: !destinations.isEmpty
        )
        return List {
            taskFilters(completedCount: completedCount)
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            if skipped > 0 { Text(Self.unreadableNoteWarning(skipped)) }
            switch emptyKind {
            case .loading:
                ProgressView("Finding tasks…")
            case .incomplete:
                ContentUnavailableView {
                    Label("Task results incomplete", systemImage: "exclamationmark.arrow.circlepath")
                } description: {
                    Text("Refresh to check unavailable documents.")
                } actions: {
                    Button(DocsStrings.label("Refresh")) {
                        selecting = false
                        selection.removeAll()
                        revision = UUID()
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                }
            case .noDestinations:
                ContentUnavailableView(DocsStrings.label("No matching tasks"), systemImage: "checklist",
                    description: Text("Create a document first."))
            case .emptyWithAdd:
                ContentUnavailableView {
                    Label(DocsStrings.label("No matching tasks"), systemImage: "checklist")
                } description: {
                    Text("Use + to add a task to a document.")
                } actions: {
                    if !query.isEmpty {
                        Button("Clear Search") { query = "" }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                    } else if canCompose {
                        Button(DocsStrings.label("Add Task"), systemImage: "plus") {
                            guard canCompose else { return }
                            adding = inbox.destination
                            composing = true
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(minHeight: 44)
                    }
                }
            case .none:
                if filter == .logbook {
                    ForEach(TextTaskRow.logbookDays(matches)) { day in
                        logbookSection(day, now: now)
                    }
                } else if order == .note {
                    ForEach(groups) { group in
                        taskSection(group, now: now)
                    }
                } else {
                    Section(Self.taskCountLabel(matches.count)) {
                        ForEach(matches) { row in
                            taskRow(row, now: now)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            selecting = false
            selection.removeAll()
            revision = UUID()
        }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar(visible) }
        }
        .onChange(of: visible.map(\.id)) { _, ids in selection.formIntersection(ids) }
    }

    private func logbookSection(_ day: TextTaskRow.LogbookDay, now: Date) -> some View {
        Section {
            ForEach(day.rows) { row in taskRow(row, now: now) }
        } header: {
            HStack {
                if let date = day.id {
                    Text(date, format: .dateTime.weekday(.wide).month().day().year())
                } else {
                    Text(DocsStrings.label("Completion date unknown"))
                }
                Spacer()
                Text(day.rows.count, format: .number).monospacedDigit()
            }
        }
    }

    private func selectRows(_ items: [TextTaskRow]) {
        let ids = Set(items.map(\.id))
        if ids.isSubset(of: selection) { selection.subtract(ids) }
        else { selection.formUnion(ids) }
    }

    private func selectionBar(_ visible: [TextTaskRow]) -> some View {
        let picked = visible.filter { selection.contains($0.id) }
        let open = picked.filter { !$0.completed }
        let done = picked.filter(\.completed)
        return ScrollView(.horizontal) {
            HStack(spacing: 16) {
                Button(picked.count == visible.count ? "Deselect All" : "Select All") { selectRows(visible) }
                    .frame(minHeight: 44)
                    .disabled(visible.isEmpty)
                Text("\(picked.count) selected").monospacedDigit()
                Button("Complete (\(open.count))") { setCompletion(true, for: open) }
                    .frame(minHeight: 44)
                    .disabled(open.isEmpty)
                    .accessibilityHint(open.isEmpty ? "No open tasks selected" : "")
                Button("Reopen (\(done.count))") { setCompletion(false, for: done) }
                    .frame(minHeight: 44)
                    .disabled(done.isEmpty)
                    .accessibilityHint(done.isEmpty ? "No completed tasks selected" : "")
            }
            .padding(.horizontal)
            .frame(minHeight: 52)
        }
        .background(.bar)
    }

    @MainActor
    private func setCompletion(_ completed: Bool, for items: [TextTaskRow]) {
        let byOwner = Dictionary(grouping: items, by: \.noteID)
        guard !byOwner.isEmpty else { return }
        let now = Date()
        do {
            try update(Array(byOwner.keys)) { source in
                guard let selected = byOwner[source.id] else { throw TextBlockError.stale }
                return try TextTaskDraft.setting(completed, rows: selected, in: source, now: now)
            }
            selection.removeAll()
            selecting = false
        } catch {
            errorMessage = "Could not save the selected tasks. Refresh and try again. " + error.localizedDescription
        }
    }

    private func taskFilters(completedCount: Int) -> some View {
        Section {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        scope(.open, "Open", "circle")
                        scope(.scheduledToday, "Today", "sunrise")
                        scope(.upcoming, "Upcoming", "calendar")
                        scope(.all, "All Tasks", "checklist")
                        scope(.completed, "Completed", "checkmark.square", count: completedCount)
                        scope(.logbook, "Logbook", "book.closed")
                        if ![TextTaskRow.Filter.open, .scheduledToday, .upcoming, .all, .completed, .logbook].contains(filter) {
                            scope(filter, filter.rawValue, "line.3.horizontal.decrease.circle")
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy, value: filter)
                }
                .scrollIndicators(.hidden)
                .onChange(of: filter) { _, target in reader.scrollTo(target.rawValue, anchor: .center) }
            }
            .listRowSeparator(.hidden)
            if filter == .onDate {
                DatePicker("Task date", selection: $selectedDate, displayedComponents: .date)
                Text("Open tasks from this Daily Note or scheduled, due or set to remind you on this day.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack { options; Spacer(); completedLink(completedCount) }
                VStack(alignment: .leading, spacing: 8) { options; completedLink(completedCount) }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
    }

    private var options: some View {
        Menu {
            Picker(DocsStrings.label("Show"), selection: $filter) {
                ForEach(TextTaskRow.Filter.allCases, id: \.rawValue) { option in
                    Text(DocsStrings.label(option == .today ? "Any date today" : option.rawValue)).tag(option)
                }
            }
            if filter != .logbook {
                Picker(DocsStrings.label("Sort by"), selection: $order) {
                    ForEach(TextTaskRow.Order.allCases, id: \.rawValue) { option in
                        Text(DocsStrings.label(option == .note ? "Group by document" : option.rawValue)).tag(option)
                    }
                }
            }
        } label: {
            let name = filter == .logbook ? "Logbook" : (order == .note ? "By document" : order.rawValue)
            Label(DocsStrings.label(name), systemImage: "slider.horizontal.3")
                .frame(minHeight: 44)
        }
        .accessibilityLabel(DocsStrings.label("Filter and sort tasks"))
    }

    private func completedLink(_ count: Int) -> some View {
        Button { filter = filter == .completed ? .open : .completed } label: {
            if filter == .completed {
                Label(DocsStrings.label("Back to Open Tasks"), systemImage: "checklist")
            } else {
                HStack {
                    Text(DocsStrings.label("View Completed Tasks"))
                    Text("\(count)").monospacedDigit()
                }
            }
        }
        .frame(minHeight: 44)
    }

    private func scope(_ value: TextTaskRow.Filter, _ title: String, _ icon: String, count: Int? = nil) -> some View {
        let active = filter == value
        return Button { filter = value } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                if active { Text(DocsStrings.label(title)).transition(.opacity) }
                if let count { Text("\(count)").monospacedDigit() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 34)
            .background((active ? Color.accentColor : Color.secondary).opacity(0.12), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .id(value.rawValue)
        .buttonStyle(.plain)
        .accessibilityLabel(DocsStrings.label(value == .scheduledToday ? "Scheduled Today" : title))
        .accessibilityValue(count.map { String($0) } ?? "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var pinMenu: some View {
        let titles = Dictionary(grouping: destinations, by: \.title)
        func label(_ group: DocsTaskGroup) -> String {
            let role = DocsTaskListInbox.sourceDisambiguation(title: group.title, isInbox: group.isInbox)
            let suffix = (titles[group.title]?.count ?? 0) > 1 ? " · " + String(group.id.uuidString.prefix(6)) : ""
            return group.title + (role.isEmpty ? "" : " · \(role)") + (group.day.map { " · \($0.key)" } ?? "") + suffix
        }
        return Menu {
            Section("Pinned in this window · \(pins.ids.count) of \(DocsTaskPins.limit)") {
                ForEach(pins.ids, id: \.self) { id in
                    let source = destinations.first { $0.id == id }
                    Button {
                        togglePin(id)
                    } label: {
                        Label("Unpin " + (source.map(label) ?? "Unavailable document · " + String(id.uuidString.prefix(6))), systemImage: "pin.slash")
                    }
                }
            }
            Section("Pin a document") {
                ForEach(destinations.filter { inbox.canOpenDocument($0.id) && !pins.ids.contains($0.id) }) { group in
                    Button { togglePin(group.id) } label: {
                        Label(label(group), systemImage: "pin")
                    }
                    .disabled(pins.ids.count >= DocsTaskPins.limit)
                }
            }
        } label: {
            Label("Pinned Documents", systemImage: "pin")
        }
    }

    private func togglePin(_ id: UUID) {
        var next = pins
        next.toggle(id)
        pinnedSources = next.encoded
        if next.ids.contains(id) { order = .note; collapsed.remove(id) }
    }

    private func taskSection(_ group: DocsTaskGroup, now: Date) -> some View {
        let expanded = !collapsed.contains(group.id)
        let role = DocsTaskListInbox.sourceDisambiguation(title: group.title, isInbox: group.id == inbox.id)
        let headerName = role.isEmpty ? group.title : "\(group.title), \(role)"
        return Section {
            if expanded {
                if group.rows.isEmpty {
                    Text(DocsStrings.label("No matching tasks")).font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(group.rows) { row in taskRow(row, now: now) }
            }
        } header: {
            HStack(spacing: 4) {
                Button {
                    if expanded { collapsed.insert(group.id) } else { collapsed.remove(group.id) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: group.id == inbox.id ? "tray" : (group.day == nil ? "doc.text" : "calendar"))
                            .foregroundStyle(group.id == inbox.id ? Color.accentColor : Color.secondary)
                        Text(group.title).font(.headline)
                        if !role.isEmpty {
                            Text(role)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                        }
                        if let day = group.day { Text(day.key).font(.caption).foregroundStyle(.secondary) }
                        Spacer(minLength: 4)
                        Text("\(group.rows.count)").monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.bold())
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .textCase(nil)
                .accessibilityLabel("Origin: \(headerName), \(Self.taskCountLabel(group.rows.count))")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if selecting {
                    let allPicked = group.rows.allSatisfy { selection.contains($0.id) }
                    Button(allPicked ? "Deselect" : "Select All") { selectRows(group.rows) }
                        .disabled(!expanded || group.rows.isEmpty)
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                } else {
                    if inbox.canOpenDocument(group.id) {
                        Button { togglePin(group.id) } label: {
                            Image(systemName: pins.ids.contains(group.id) ? "pin.fill" : "pin")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(!pins.ids.contains(group.id) && pins.ids.count >= DocsTaskPins.limit)
                        .accessibilityLabel((pins.ids.contains(group.id) ? "Unpin " : "Pin ") + group.title)
                    }
                    Button {
                        guard canCompose else { return }
                        adding = group
                        composing = true
                    } label: {
                        Image(systemName: "plus.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canCompose)
                    .accessibilityLabel("Add task to \(group.title)")
                }
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ row: TextTaskRow, now: Date) -> some View {
        if selecting {
            let picked = selection.contains(row.id)
            let isInboxRow = !inbox.canOpenDocument(row.noteID)
            let role = DocsTaskListInbox.sourceDisambiguation(title: row.origin, isInbox: isInboxRow)
            Button { selectRows([row]) } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(titles[row.id] ?? AttributedString(row.title))
                            .strikethrough(row.completed)
                            .foregroundStyle(.primary)
                        HStack(spacing: 4) {
                            Image(systemName: isInboxRow ? "tray" : "doc.text").font(.caption2)
                            Text(role.isEmpty ? row.origin : "\(row.origin) · \(role)")
                                .font(.caption)
                        }
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(DocsStrings.label(row.completed ? "Completed" : "Open"))
            .accessibilityAddTraits(picked ? .isSelected : [])
        } else {
            regularRow(row, now: now)
        }
    }

    private func taskLabel(_ row: TextTaskRow, now: Date) -> some View {
        let title = Text(titles[row.id] ?? AttributedString(row.title))
            .font(.body).strikethrough(row.completed)
            .foregroundStyle(row.completed ? Color.secondary : Color.primary)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                title
                taskBadges(row, now: now)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 5) {
                title.fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { taskBadges(row, now: now) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) { taskBadges(row, now: now) }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func taskBadges(_ row: TextTaskRow, now: Date) -> some View {
        if filter == .logbook, let event = row.completion {
            badge(event.date.formatted(date: .omitted, time: .shortened),
                  icon: "checkmark.circle", name: DocsStrings.label("Completed"))
        }
        if filter == .logbook || order != .note {
            if inbox.canOpenDocument(row.noteID) {
                let source = row.origin + (row.dailyDate.map { " · Daily Note \($0.key)" } ?? " · Document")
                badge(source, icon: "doc", name: "Origin")
            } else {
                badge(DocsStrings.label("Inbox"), icon: "tray", name: "Origin")
            }
        } else if !row.ancestorTitles.isEmpty {
            badge(row.ancestorTitles.joined(separator: " › "), icon: "doc", name: "Page")
        }
        if row.details.priority != .normal {
            badge(row.details.priority.rawValue.capitalized, icon: "flag", name: "Priority")
        }
        if let start = row.details.scheduled {
            badge(start.formatted(date: .abbreviated, time: .omitted), icon: "calendar", name: "Scheduled")
        }
        if let due = row.details.due {
            let overdue = !row.completed && due < now
            badge(due.formatted(date: .abbreviated, time: .shortened), icon: "flag.fill",
                  name: overdue ? "Overdue" : "Deadline", tint: overdue ? .red : .secondary)
        }
        if let reminder = row.details.reminder {
            badge(reminder.formatted(date: .abbreviated, time: .shortened), icon: "bell", name: "Reminder")
        }
    }

    private func badge(_ text: String, icon: String, name: String, tint: Color = .secondary) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel(DocsStrings.label(name) + ", " + text)
    }

    private func regularRow(_ row: TextTaskRow, now: Date) -> some View {
        let stacked = Self.stacksRowActions(compact: widthClass == .compact, accessible: typeSize.isAccessibilitySize)
        let stateValue = (row.completed ? "Completed" : "Open") +
            (row.details.priority == .normal ? ", Normal priority" : ", \(row.details.priority.rawValue.capitalized) priority")
        let rowActions = HStack(spacing: 4) {
            Button { timingID = row.id } label: {
                Image(systemName: "calendar").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Dates and reminders for " + row.title)
            .popover(isPresented: Binding(
                get: { timingID == row.id },
                set: { if !$0 && timingID == row.id { timingID = nil } }
            )) {
                DocsTaskTimingPicker(details: row.details) { details in
                    try update([row.noteID]) { source in
                        try DocsTaskWorkspace.retime(row, details: details, in: source)
                    }
                    timingID = nil
                }
                .presentationCompactAdaptation(.sheet)
            }
            if inbox.canOpenDocument(row.noteID) {
                Button { follow(row, edit: false) } label: {
                    Image(systemName: "arrow.up.right.square").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Show in Document")
                .accessibilityHint("Navigate to \(row.title) in \(row.origin) without opening Task Details")
            } else {
                Button { moving = row } label: {
                    Image(systemName: "folder").frame(width: 44, height: 44)
                }
                .accessibilityLabel(DocsStrings.label("Move Task"))
            }
        }
        let checkButton = Button { toggle(row) } label: {
            Image(systemName: row.completed ? "checkmark.square.fill" : "square")
                .font(.title3)
                .foregroundStyle(row.completed ? Color.accentColor : Color.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel((row.completed ? "Reopen " : "Complete ") + row.title)
        .accessibilityHint(row.origin)
        let titleButton = Button { editHere(row) } label: {
            taskLabel(row, now: now)
        }
        .accessibilityValue(stateValue)
        .accessibilityHint("Edit without leaving Tasks")
        .contextMenu {
            Button(DocsStrings.label("Move Task"), systemImage: "folder") { moving = row }
            Button("Duplicate Task", systemImage: "plus.square.on.square") { duplicate(row) }
            if inbox.canOpenDocument(row.noteID) {
                Button("Edit in Document", systemImage: "doc.text") { follow(row, edit: true) }
                Button("Show in Document", systemImage: "arrow.up.right.square") { follow(row, edit: false) }
            }
        }
        return Group {
            if stacked {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 4) {
                        checkButton
                        titleButton
                    }
                    HStack(spacing: 4) {
                        Spacer(minLength: 44)
                        rowActions
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 4) {
                    checkButton
                    titleButton
                    rowActions
                }
            }
        }
        .buttonStyle(.borderless)
    }

    @MainActor
    private func create(in group: DocsTaskGroup, title: String, details: TextBlockTask, reveal: Bool) throws {
        var created: TextTaskRow?
        try update([group.id]) { source in
            guard source.dailyDate == group.day else { throw DocsPlanningError.changed }
            let result = try DocsTaskMutation.appendTask(title: title, details: details.atStoragePrecision,
                                                        to: source, snapshot: DocsCapture.snapshot(source))
            guard let task = try TextTaskRow.checkedRows(in: result.note).first(where: { $0.blockID == result.blockID })
            else { throw TextBlockError.cannotSave }
            created = task
            return result.note
        }
        collapsed.remove(group.id)
        if reveal { createdDestination = created }
        if (!reveal || group.id == inbox.id), let created, TextTaskRow.select([created], filter: filter, order: order,
                                               query: query, selectedDate: selectedDate).isEmpty {
            query = ""
            filter = .open
        }
    }

    private func finishAdding() {
        adding = nil
        if let row = createdDestination {
            createdDestination = nil
            follow(row, edit: false)
        } else {
            resumeReminder()
        }
    }

    @MainActor
    private func update(_ owners: [UUID], creating: DocsTaskGroup? = nil, apply: (VeritasDocument) throws -> VeritasDocument) throws {
        guard !loading else { throw TextBlockError.stale }
        let notes = try edit(owners, creating, apply)
        if let creating { destinations.insert(creating, at: 0) }
        let changed = Set(notes.map(\.id))
        var refreshed = titles
        for row in rows where changed.contains(row.noteID) { refreshed.removeValue(forKey: row.id) }
        var next = rows.filter { !changed.contains($0.noteID) }
        for note in notes {
            let items = TextTaskRow.rows(in: note)
            next.append(contentsOf: items)
            refreshed.merge(DocsTaskTitles.project(note, rows: items)) { _, current in current }
        }
        titles = refreshed
        withAnimation(reduceMotion ? nil : .snappy) { rows = next }
        errorMessage = nil
    }

    @MainActor
    private func duplicate(_ row: TextTaskRow) {
        do {
            try update([row.noteID]) { try DocsTaskWorkspace.duplicate(row, in: $0) }
            // Copies have no schedule or alert, so a date filter can hide the new row.
            if filter != .open && filter != .completed && filter != .logbook && filter != .all { filter = .all }
        } catch {
            errorMessage = "Could not duplicate this task. " + error.localizedDescription
        }
    }

    @MainActor
    private func toggle(_ row: TextTaskRow) {
        do {
            try update([row.noteID]) { try DocsTaskWorkspace.toggle(row, in: $0) }
        } catch {
            errorMessage = "Could not update this task. Refresh and try again. " + error.localizedDescription
        }
    }

    @MainActor
    private func editHere(_ row: TextTaskRow, reminder: String? = nil) {
        do {
            let source: VeritasDocument
            if inbox.canOpenDocument(row.noteID) {
                source = try store.loadDocument(id: row.noteID)
            } else {
                guard let owner = try store.readTaskInbox()?.owner, owner.id == row.noteID else {
                    throw TextBlockError.stale
                }
                source = owner
            }
            if let reminder, !TextTaskRow.rows(in: source).contains(where: { TextBlockReminder($0)?.id == reminder }) {
                throw TextBlockError.stale
            }
            editing = try DocsTaskSession(row: row, source: source)
            errorMessage = nil
        } catch {
            errorMessage = "Cannot edit this task. Refresh and try again. " + error.localizedDescription
        }
    }

    private func resumeReminder() {
        guard !loading, editing == nil, !showingAlerts, adding == nil, !composing, timingID == nil, moving == nil, let id = alerts.tapped else { return }
        followReminder(id)
    }

    private func followReminder(_ id: String) {
        TextTaskAlerts.shared.tapped = nil
        guard let row = rows.first(where: { TextBlockReminder($0)?.id == id }) else {
            errorMessage = "This reminder changed or is no longer active."
            return
        }
        follow(row, edit: false, reminder: id)
    }

    private func follow(_ row: TextTaskRow, edit: Bool, reminder: String? = nil) {
        guard inbox.canOpenDocument(row.noteID) else {
            editHere(row, reminder: reminder)
            return
        }
        do {
            guard NoteCardSummary.latestByID(summaries)[row.noteID].map({ $0.deletedAt == nil }) == true
            else { throw TextBlockError.stale }
            var note = try store.loadDocument(id: row.noteID)
            if let reminder, !TextTaskRow.rows(in: note).contains(where: { TextBlockReminder($0)?.id == reminder }) {
                throw TextBlockError.stale
            }
            let address = try row.resolve(in: &note)
            open(note, TextBlockJump(address: address, editTask: edit))
        } catch { errorMessage = "This task changed or is unavailable. Refresh and try again." }
    }
}

private struct DocsTaskMoveSheet: View {
    let row: TextTaskRow
    let destinations: [DocsTaskGroup]
    let move: (DocsTaskGroup, Bool) throws -> Void
    @State private var createNew = false
    @State private var title = ""
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    @State private var target: DocsTaskGroup?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Move from") {
                    Text(row.title).font(.headline)
                    Text(row.origin).foregroundStyle(.secondary)
                }
                Section {
                    Picker("Destination", selection: $createNew) {
                        Text("Existing").tag(false)
                        Text("New Document").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if createNew {
                        TextField("Document title", text: $title)
                    } else {
                        NavigationLink {
                            DocsTaskDestinationSearch(destinations: destinations, owner: $target)
                        } label: {
                            if let target {
                                let role = DocsTaskListInbox.sourceDisambiguation(title: target.title, isInbox: target.isInbox)
                                Label(role.isEmpty ? target.title : "\(target.title) · \(role)", systemImage: target.icon)
                                if let day = target.day { Text(day.key) }
                                if destinations.filter({ $0.title == target.title }).count > 1 {
                                    Text(String(target.id.uuidString.prefix(6))).font(.caption.monospaced())
                                }
                            } else {
                                Label("Choose a document", systemImage: "folder")
                            }
                        }
                    }
                } footer: {
                    Text(target?.isInbox == true && !createNew
                        ? "The task keeps its dates and moves to your private Inbox. Existing links to its old location may stop working."
                        : "The task keeps its dates and moves to the document root. Existing links to its old location may stop working.")
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(DocsStrings.label("Move Task"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        do {
                            if createNew {
                                guard !name.isEmpty else { return }
                                try move(DocsTaskGroup(id: UUID(), title: name, day: nil, rows: []), true)
                            } else if let target {
                                try move(target, false)
                            }
                        } catch { failure = error.localizedDescription }
                    }
                    .disabled(createNew ? name.isEmpty : target == nil)
                }
            }
        }
    }
}
