import SwiftUI
import ImageIO
import CoreTransferable
import UniformTypeIdentifiers
import DocumentModel

/// Manages the visible civil-day window for Calendar so fresh entries start at
/// local Today while pull-to-reveal prepends earlier days with a stable anchor.
struct DocsCalendarWindow: Equatable {
    private(set) var startDay: TextNoteDay
    private(set) var days: [TextNoteDay]

    static func initial(today: TextNoteDay, forwardDays: Int = 6, zone: TimeZone = .current) -> DocsCalendarWindow {
        guard today.date(in: zone) != nil else {
            return DocsCalendarWindow(startDay: today, days: [])
        }
        var list = [today]
        var cursor = today
        var steps = 0
        let targetCount = max(1, forwardDays + 1)
        while list.count < targetCount && steps < targetCount * 2 {
            steps += 1
            guard let next = cursor.adding(days: 1, zone: zone), next > cursor else { break }
            if !list.contains(next) { list.append(next) }
            cursor = next
        }
        return DocsCalendarWindow(startDay: today, days: list)
    }

    /// Prepends up to `count` distinct valid civil days before the first visible day
    /// and returns the previous top day so the scroll view can stay anchored to it.
    mutating func revealPrevious(count: Int = 7, zone: TimeZone = .current) -> TextNoteDay? {
        guard count > 0, let anchor = days.first else { return nil }
        var earlier = [TextNoteDay]()
        var cursor = anchor
        var seen = Set(days)
        var steps = 0
        while earlier.count < count && steps < count * 2 {
            steps += 1
            guard let prev = cursor.adding(days: -1, zone: zone), prev < cursor else { break }
            if seen.insert(prev).inserted { earlier.append(prev) }
            cursor = prev
        }
        guard !earlier.isEmpty else { return nil }
        days = earlier.reversed() + days
        startDay = days[0]
        return anchor
    }

    /// Ensures a valid civil day is present without discarding revealed history when
    /// navigating nearby; jumps beyond `maxSpan` reset around the target day.
    mutating func ensureVisible(_ target: TextNoteDay, paddingForward: Int = 6, maxSpan: Int = 31, zone: TimeZone = .current) {
        guard target.date(in: zone) != nil else { return }
        if days.contains(target) { return }
        guard let first = days.first, let last = days.last else {
            self = Self.initial(today: target, forwardDays: paddingForward, zone: zone)
            return
        }
        if target < first {
            var prepend = [TextNoteDay]()
            var cursor = first
            var seen = Set(days)
            var steps = 0
            while cursor > target && steps < maxSpan {
                steps += 1
                guard let prev = cursor.adding(days: -1, zone: zone), prev < cursor else { break }
                if seen.insert(prev).inserted { prepend.append(prev) }
                cursor = prev
            }
            if prepend.contains(target) {
                days = prepend.reversed() + days
                startDay = days[0]
            } else {
                self = Self.initial(today: target, forwardDays: paddingForward, zone: zone)
            }
        } else if target > last {
            var append = [TextNoteDay]()
            var cursor = last
            var seen = Set(days)
            var steps = 0
            while cursor < target && steps < maxSpan {
                steps += 1
                guard let next = cursor.adding(days: 1, zone: zone), next > cursor else { break }
                if seen.insert(next).inserted { append.append(next) }
                cursor = next
            }
            if append.contains(target) {
                days += append
            } else {
                self = Self.initial(today: target, forwardDays: paddingForward, zone: zone)
            }
        }
    }

    mutating func refreshToday(_ newToday: TextNoteDay, zone: TimeZone = .current) {
        ensureVisible(newToday, zone: zone)
    }

    static func groupedRows(
        for days: [TextNoteDay],
        rows: [TextTaskRow],
        zone: TimeZone = .current
    ) -> (pending: [TextNoteDay: [TextTaskRow]], completed: [TextNoteDay: [TextTaskRow]]) {
        guard !days.isEmpty else { return ([:], [:]) }
        let keys = Set(days)
        var pending = [TextNoteDay: [TextTaskRow]]()
        var completed = [TextNoteDay: [TextTaskRow]]()
        var seen = Set<String>()
        for row in rows where seen.insert(row.id).inserted {
            let scheduled = row.details.scheduled.map { TextNoteDay($0, zone: zone) }
            if row.completed {
                if let scheduled, keys.contains(scheduled) { completed[scheduled, default: []].append(row) }
                continue
            }
            let due = row.details.due.map { TextNoteDay($0, zone: zone) }
            let reminder = row.details.reminder.map { TextNoteDay($0, zone: zone) }
            for key in Set([row.dailyDate, scheduled, due, reminder].compactMap({ $0 })) where keys.contains(key) {
                pending[key, default: []].append(row)
            }
        }
        return (pending, completed)
    }
}

/// Offline-first Home Calendar navigator for Docs (8P.7 / R11–R13 / A01 / A04).
/// Browsing dates never creates empty files. Duplicate restored notes for the same civil day
/// are listed explicitly for owner choice (zero automatic merge). Zero EventKit/Reminders access.
struct DocsCalendarView: View {
    static func unreadableDocsLabel(_ count: Int) -> String {
        count == 1 ? "Partial results · 1 unreadable Doc · Retry" : "Partial results · \(count) unreadable Docs · Retry"
    }

    static func noteCountLabel(_ count: Int) -> String {
        count == 1 ? "1 note" : "\(count) notes"
    }

    static func dailyDisplayTitle(_ title: String, day: TextNoteDay) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Daily Note · \(day.key)" : title
    }

    static func dailyMenuTitle(_ card: NoteCardSummary, day: TextNoteDay, folders: DocsFolders) -> String {
        guard card.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return DocsDailyPlan.label(card, folders: folders)
        }
        let stamp = card.modifiedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(Self.dailyDisplayTitle(card.title, day: day)) · \(folders.path(card)) · \(stamp) · \(card.id.uuidString.prefix(6))"
    }

    static func sourceSubtitle(origin: String, dailyDate: TextNoteDay?, isInbox: Bool) -> String {
        if isInbox {
            return DocsTaskListInbox.sourceDisambiguation(title: origin, isInbox: true)
        }
        let kind = dailyDate.map { "Daily Note \($0.key)" } ?? "Document"
        return "Origin: \(origin) · \(kind)"
    }

    static func savedTaskNotice(title: String, isInbox: Bool) -> String {
        if isInbox {
            return "Saved in \(DocsTaskListInbox.sourceDisambiguation(title: title, isInbox: true)) without creating a Daily Note."
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Saved in Document without creating a Daily Note."
        }
        let role = DocsTaskListInbox.sourceDisambiguation(title: title, isInbox: false)
        return role.isEmpty
            ? "Saved in \(title) without creating a Daily Note."
            : "Saved in \(role) “\(title)” without creating a Daily Note."
    }

    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let subject: UUID?
    let paper: PaperThemeColor
    let narrow: Bool
    let openDaily: (VeritasDocument, Bool) throws -> Void
    let openTaskSource: (VeritasDocument, TextBlockAddress) -> Void

    // The Docs sidebar browses live editor destinations. Never write to a second
    // copy of an open Doc from the Calendar sheet.
    var browseTask: ((TextTaskRow) throws -> Void)? = nil

    var capture: ((DocsCaptureTarget, DocsCapture, VeritasDocument?) throws -> Void)? = nil
    var live: [UUID: VeritasDocument] = [:]
    var editOwners: (@MainActor ([UUID], (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument])? = nil
    var inboxID: UUID? = nil
    var embedded: Bool = false
    @State private var inboxPreview: TextTaskRow?
    var pane: SplitPaneRole? = nil
    var exportOwners: (@MainActor () throws -> DocsDailyExport.Owners)? = nil
    @SceneStorage("docs.calendar.return.home") private var homeReturn = Data()
    @SceneStorage("docs.calendar.return.primary") private var primaryReturn = Data()
    @SceneStorage("docs.calendar.return.secondary") private var secondaryReturn = Data()
    @State private var didRestore = false
    @Environment(\.docsFolderSource) private var folderSource
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DocsDailyPlan.preference) private var template = ""
    @SceneStorage("docs.calendar.start") private var weekStart = 0
    @SceneStorage("docs.calendar.tasks") private var showTasks = true
    @SceneStorage("docs.calendar.notes") private var showNotes = true
    @SceneStorage("docs.calendar.finished") private var showFinished = true
    @State private var selectedDay = TextNoteDay(Date())
    @State private var dayWindow = DocsCalendarWindow.initial(today: TextNoteDay(Date()))
    @State private var showPreviousControl = false
    @State private var pendingAnchor: TextNoteDay?
    @State private var showDateControls = false
    @State private var showingDailyExport = false
    @State private var scan = DocsTaskScan()
    @State private var generation = UUID()
    @State private var refresh = 0
    @State private var isLoadingTasks = true
    @State private var composing: Composer?
    @State private var editing: DocsTaskSession?
    @State private var review: DayReview?
    @State private var targetedDay: TextNoteDay?
    @State private var dropped: CalendarDrop?

    private struct DayReview: Identifiable {
        let id = UUID()
        let day: TextNoteDay
        let tasks: [DocsPlannedTask]
    }
    @State private var showCompletedOnDay = false
    @State private var showAllCompleted = false
    @State private var blank = false
    @State private var notice: String?
    @State private var request: Request?
    @State private var failure: String?
    @State private var taskFailure: String?

    private struct Composer: Identifiable {
        let id = UUID()
        let day: TextNoteDay
        let dailyMatches: [NoteCardSummary]
        let docs: [NoteCardSummary]
        let initialDestination: DocsDayTaskDestination?
    }
    private enum Request: Equatable {
        case open(UUID, TextNoteDay)
        case create(TextNoteDay, template: String)
    }
    private struct Revision: Equatable {
        let cards: [NoteCardSummary]
        let live: [UUID: Date]
        let refresh: Int
    }
    private var revision: Revision {
        Revision(cards: summaries, live: live.mapValues(\.modifiedAt), refresh: refresh)
    }
    private var index: DailyNoteIndex { DailyNoteIndex(summaries) }
    private var folders: DocsFolders { DocsFolders(folderSource, notes: summaries) }
    private var today: TextNoteDay { TextNoteDay(Date()) }
    private var selectedDate: Date { selectedDay.date() ?? Date() }
    private var matches: [NoteCardSummary] { index.entries[selectedDay] ?? [] }
    private var nonDailyDocs: [NoteCardSummary] { DocsTaskDestinationResolver.availableDocs(in: summaries) }
    private var writable: Bool { (browseTask == nil && editOwners != nil) || capture != nil }
    private var weekCalendar: Calendar { DocsCalendarWeek.calendar(startingOn: weekStart) }

    private var returnDay: Binding<Data> {
        switch pane {
        case .primary: return $primaryReturn
        case .secondary: return $secondaryReturn
        case nil: return $homeReturn
        }
    }

    private func rememberAndDismiss() {
        returnDay.wrappedValue = (try? JSONEncoder().encode(selectedDay)) ?? Data()
        if !embedded { dismiss() }
    }

    private func restoreDay() {
        guard !didRestore else { return }
        didRestore = true
        let data = returnDay.wrappedValue
        guard !data.isEmpty else { return }
        returnDay.wrappedValue = Data()
        guard let day = try? JSONDecoder().decode(TextNoteDay.self, from: data) else { return }
        // Keep a now-skipped civil date unresolved until the user chooses another.
        selectedDay = day
    }

    private var dateControls: some View {
        VStack(spacing: 8) {
            DatePicker(
                "Selected Day",
                selection: Binding(
                    get: { selectedDate },
                    set: { selectedDay = TextNoteDay($0) }
                ),
                displayedComponents: .date
            )
            .environment(\.calendar, weekCalendar)
            HStack {
                Button("Previous Day", systemImage: "chevron.left") {
                    if let prev = selectedDay.adding(days: -1) { selectedDay = prev }
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Previous civil day")
                Spacer()
                Button(DocsStrings.label("Today")) {
                    selectedDay = today
                }
                .fontWeight(selectedDay == today ? .semibold : .regular)
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .background(selectedDay == today ? Color.accentColor.opacity(0.14) : Color.clear, in: Capsule())
                .contentShape(Capsule())
                .accessibilityValue(selectedDay == today ? "Selected" : "")
                .accessibilityAddTraits(selectedDay == today ? .isSelected : [])
                Spacer()
                Button("Next Day", systemImage: "chevron.right") {
                    if let next = selectedDay.adding(days: 1) { selectedDay = next }
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Next civil day")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func prependPreviousDays() {
        guard let anchor = dayWindow.revealPrevious(count: 7, zone: weekCalendar.timeZone) else { return }
        pendingAnchor = anchor
        showPreviousControl = false
    }

    private var calendarList: some View {
        ScrollViewReader { proxy in
            List {
                GeometryReader { geo in
                    let offset = geo.frame(in: .named("calendarListScroll")).minY
                    Color.clear
                        .onChange(of: offset) { _, value in
                            if value > 28 && !showPreviousControl {
                                withAnimation(reduceMotion ? nil : .snappy) { showPreviousControl = true }
                            }
                        }
                }
                .frame(height: 0)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityHidden(true)

                if showPreviousControl {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            prependPreviousDays()
                        } label: {
                            Label("Show Previous Days", systemImage: "clock.arrow.circlepath")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                                .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Loads 7 earlier days above the current top day.")
                        Spacer(minLength: 0)
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
                dayCards
                if !showTasks && showFinished && scan.failed > 0 {
                    Button(Self.unreadableDocsLabel(scan.failed)) { refresh += 1 }
                }
                if showFinished { completedWork }
                if let notice {
                    Section { Text(notice).foregroundStyle(.secondary).font(.caption) }
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .coordinateSpace(name: "calendarListScroll")
            .onAppear { restoreDay() }
            .onChange(of: pendingAnchor) { _, anchor in
                guard let anchor else { return }
                proxy.scrollTo(anchor, anchor: .top)
                pendingAnchor = nil
            }
            .onChange(of: selectedDay, initial: true) { _, day in
                guard day.date() != nil else { return }
                dayWindow.ensureVisible(day, zone: weekCalendar.timeZone)
                proxy.scrollTo(day, anchor: .top)
            }
        }
    }

    private var displayMenu: some View {
        Menu {
            Button("Show Previous Days", systemImage: "clock.arrow.circlepath") { prependPreviousDays() }
            if embedded {
                Button(showDateControls ? "Hide Date Controls" : "Jump to Date…", systemImage: "calendar") {
                    withAnimation(reduceMotion ? nil : .snappy) { showDateControls.toggle() }
                }
            }
            Button("Export Daily Notes…", systemImage: "square.and.arrow.up") { showingDailyExport = true }
            Section("Show on Day Cards") {
                Toggle(DocsStrings.label("Tasks"), isOn: $showTasks)
                Toggle(DocsStrings.label("Daily Notes"), isOn: $showNotes)
                Toggle("Completed Tasks", isOn: $showFinished)
            }
            Picker("Start Week On", selection: $weekStart) {
                Text("System Default").tag(0)
                let names = weekCalendar.standaloneWeekdaySymbols
                ForEach(names.indices, id: \.self) { i in Text(names[i]).tag(i + 1) }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Calendar Display")
    }

    var body: some View {
        Group {
            if embedded { calendarContent }
            else { NavigationStack { calendarContent } }
        }
    }

    private var calendarContent: some View {
            calendarList
            .safeAreaInset(edge: .top, spacing: 0) {
                if !embedded || showDateControls { dateControls }
            }
            .disabled(request != nil)
            .navigationTitle(DocsStrings.label("Calendar"))
            .navigationBarTitleDisplayMode(embedded ? .large : .inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Done")) { dismiss() } }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) { showDateControls.toggle() }
                        } label: {
                            Image(systemName: "calendar")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(showDateControls ? "Hide Date Controls" : "Jump to Date")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { displayMenu }
            }
            .task(id: revision) { await reload() }
            .sheet(isPresented: $showingDailyExport) {
                DocsDailyExportSheet(store: store, cards: summaries, day: selectedDate) {
                    if let exportOwners { return try exportOwners() }
                    guard live.isEmpty, browseTask == nil else { throw DocsDailyExport.Failure.changed }
                    return DocsDailyExport.Owners(mounted: []) { _ in throw DocsDailyExport.Failure.changed }
                }
            }
            .alert("Task Unavailable", isPresented: Binding(
                get: { taskFailure != nil }, set: { if !$0 { taskFailure = nil } }
            )) {
                Button(DocsStrings.label("Refresh")) { scan = DocsTaskScan(); refresh += 1 }
                Button(DocsStrings.label("Dismiss"), role: .cancel) {}
            } message: {
                Text(taskFailure ?? "")
            }
            .onChange(of: selectedDay) { _, _ in
                notice = nil
                failure = nil
                blank = false
                showCompletedOnDay = false
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                dayWindow.refreshToday(TextNoteDay(Date()), zone: weekCalendar.timeZone)
                scan = DocsTaskScan()
                refresh += 1
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                dayWindow.refreshToday(TextNoteDay(Date()), zone: weekCalendar.timeZone)
                refresh += 1
            }
            .refreshable {
                showPreviousControl = true
                scan = DocsTaskScan()
                refresh += 1
            }
            .task(id: request) {
                guard let request else { return }
                defer { self.request = nil }
                do { try await handle(request) }
                catch is CancellationError {}
                catch { failure = error.localizedDescription }
            }
            .alert("Reschedule Task?", isPresented: Binding(
                get: { dropped != nil }, set: { if !$0 { dropped = nil } }
            ), presenting: dropped) { proposal in
                Button(DocsStrings.label("Schedule")) { confirmDrop(proposal) }
                Button(DocsStrings.label("Cancel"), role: .cancel) {}
            } message: { proposal in
                Text("Schedule “\(proposal.row.title)” for \(proposal.target.key)? The original note, deadline and reminder stay in place.")
            }
            .sheet(item: $review) { session in
                CalendarReviewSheet(day: session.day, tasks: session.tasks) { rows, target in
                    guard selectedDay == session.day, review?.id == session.id, !rows.isEmpty,
                          session.day.date() != nil, !isLoadingTasks, scan.failed == 0 else {
                        throw DocsPlanningError.changed
                    }
                    let valid = DocsPlannedTask.on(session.day, rows: rows)
                    guard valid.count == rows.count else { throw DocsPlanningError.changed }
                    let grouped = Dictionary(grouping: rows, by: \.noteID)
                    try updateOwners(Array(grouped.keys)) { source in
                        guard let tasks = grouped[source.id] else { throw DocsPlanningError.changed }
                        if let target { return try DocsTaskWorkspace.reschedule(tasks, to: target, in: source) }
                        return try TextTaskDraft.setting(true, rows: tasks, in: source)
                    }
                    review = nil
                }
                .environment(\.calendar, weekCalendar)
            }
            .sheet(item: $inboxPreview) { InboxTaskPreview(row: $0) }
            .sheet(item: $editing) { session in
                DocsTaskDetailsSheet(snapshot: session.snapshot, store: store, summaries: summaries,
                                     ancestorPath: session.row.origin, canMoveToDaily: false, moveToDaily: nil,
                                         canConvertToText: session.row.noteID != scan.inboxID) { draft, remove in
                        guard !remove || session.row.noteID != scan.inboxID else { throw TextBlockError.stale }
                    try updateOwners([session.row.noteID]) { source in
                        try session.applying(draft, remove: remove, to: source)
                    }
                    editing = nil
                }
                .interactiveDismissDisabled()
            }
            .sheet(item: $composing) { draft in
                DocsCalendarTaskSheet(
                    day: draft.day,
                    dailyMatches: draft.dailyMatches,
                    docs: draft.docs,
                    folders: folders,
                    defaultTemplateKey: template,
                    initialDestination: draft.initialDestination, inboxID: inboxDestination
                ) { destination, title, details, useBlank in
                    try await addTask(draft, destination: destination, title: title, details: details, useBlank: useBlank)
                }
            }
    }

    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dayCards: some View {
        let week = DocsCalendarWeek(containing: selectedDay, rows: scan.rows, calendar: weekCalendar)
        let daily = index.entries
        let weekSet = Set(week.days)
        let extraDays = dayWindow.days.filter { !weekSet.contains($0) }
        let extraRows = DocsCalendarWindow.groupedRows(for: extraDays, rows: scan.rows, zone: weekCalendar.timeZone)
        let earlierDays = extraDays.filter { day in week.days.first.map { day < $0 } ?? true }
        let followingDays = extraDays.filter { day in week.days.last.map { day > $0 } ?? false }
        let dayFloor = dayWindow.startDay
        let dayCeiling = dayWindow.days.last ?? dayFloor
        return Section {
            if week.days.isEmpty {
                Text("This day is unavailable in the current time zone. Choose another date.")
            }
            ForEach(earlierDays, id: \.self) { day in
                let tasks = extraRows.pending[day] ?? []
                let notes = daily[day] ?? []
                dayCardRow(day, tasks: tasks, finished: extraRows.completed[day]?.count ?? 0, notes: notes)
            }
            ForEach(week.days, id: \.self) { day in
                if day >= dayFloor && day <= dayCeiling {
                    let tasks = week.pending[day] ?? []
                    let notes = daily[day] ?? []
                    dayCardRow(day, tasks: tasks, finished: week.completed[day]?.count ?? 0, notes: notes)
                }
            }
            ForEach(followingDays, id: \.self) { day in
                let tasks = extraRows.pending[day] ?? []
                let notes = daily[day] ?? []
                dayCardRow(day, tasks: tasks, finished: extraRows.completed[day]?.count ?? 0, notes: notes)
            }
        }
    }

    private func dayCardRow(_ day: TextNoteDay, tasks: [TextTaskRow], finished: Int, notes: [NoteCardSummary]) -> some View {
        dayCard(day, tasks: tasks, finished: finished, notes: notes)
            .overlay {
                if targetedDay == day {
                    RoundedRectangle(cornerRadius: 17).stroke(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: CalendarDrag.self) { items, _ in
                targetedDay = nil
                guard canScheduleDrag, items.count == 1, let item = items.first,
                      item.generation == generation, item.origin == selectedDay,
                      day != item.origin, day.date() != nil,
                      let row = scan.rows.first(where: { $0.id == item.id && !$0.completed }) else { return false }
                dropped = CalendarDrop(row: row, target: day, drag: item)
                return true
            } isTargeted: { active in
                if active && canScheduleDrag && day != selectedDay { targetedDay = day }
                else if targetedDay == day { targetedDay = nil }
            }
            .id(day)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            .listRowBackground(Color.clear)
    }

    private func dayCard(_ day: TextNoteDay, tasks: [TextTaskRow], finished: Int,
                         notes: [NoteCardSummary]) -> some View {
        let active = day == selectedDay
        let previewNotes = showNotes ? notes : []
        let previewTasks = showTasks ? tasks : []
        let hasPreview = !previewNotes.isEmpty || !previewTasks.isEmpty || (showFinished && finished > 0)
        let counts = [showTasks ? "\(tasks.count) open" : nil, showFinished ? "\(finished) completed" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let vertical = typeSize.isAccessibilitySize || widthClass == .compact
        let compactEmpty = !active && !hasPreview && !vertical
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                              : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                if let date = day.date() {
                    HStack(alignment: .top, spacing: 4) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) { selectedDay = day }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(date.formatted(.dateTime.day().month(.abbreviated))).font(.headline)
                                if let relative = DocsTaskMutation.formatRelativeDayHeader(day).prefix {
                                    Text(relative).foregroundStyle(Color.accentColor)
                                }
                                Text(date.formatted(.dateTime.weekday(.wide))).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.key)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        dayMenu(day, notes: notes)
                            .frame(width: 44, height: 44)
                            .padding(.top, -8)
                            .padding(.trailing, -8)
                    }
                } else {
                    dayMenu(day, notes: notes)
                        .frame(width: 44, height: 44)
                }
            }
            .font(.subheadline)
            .padding(12)
            .frame(minWidth: vertical ? 0 : 148,
                   maxWidth: compactEmpty ? 168 : (vertical ? .infinity : 168),
                   minHeight: active && !vertical ? 112 : 56,
                   alignment: .topLeading)
            .background(active ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 12))
            if active {
                selectedContent(tasks)
            } else if hasPreview {
                Button { selectedDay = day } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        if !previewNotes.isEmpty {
                            Label(notes.count == 1 ? (notes.first.map { Self.dailyDisplayTitle($0.title, day: day) } ?? "Daily Note") : "\(notes.count) Daily Notes",
                                  systemImage: "doc.text")
                        }
                        if let task = previewTasks.min(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
                            Label(task.title, systemImage: "square")
                        }
                        if !isLoadingTasks && (!previewTasks.isEmpty || (showFinished && finished > 0)) {
                            Text(counts).font(.caption)
                        }
                    }
                    .lineLimit(2)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Select \(day.key)" + (showNotes ? ", \(Self.noteCountLabel(notes.count))" : "") + (counts.isEmpty ? "" : ", " + counts))
            }
        }
        .padding(active ? 10 : (compactEmpty ? 0 : 4))
        .frame(maxWidth: compactEmpty ? 176 : .infinity, alignment: .leading)
        .background(active ? Color(uiColor: .secondarySystemGroupedBackground)
                           : (compactEmpty ? Color(uiColor: .secondarySystemGroupedBackground).opacity(0.75) : Color.clear),
                    in: RoundedRectangle(cornerRadius: compactEmpty ? 12 : 17))
        .overlay(
            RoundedRectangle(cornerRadius: compactEmpty ? 12 : 17)
                .stroke(Color.primary.opacity(active || compactEmpty ? 0.06 : 0), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func selectedContent(_ tasks: [TextTaskRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if showTasks {
                if isLoadingTasks { ProgressView() }
                else {
                    if scan.failed > 0 {
                        Button(Self.unreadableDocsLabel(scan.failed)) { refresh += 1 }
                    }
                    let carried = DocsPlannedTask.carried(to: selectedDay, rows: scan.rows, calendar: weekCalendar)
                    if tasks.isEmpty && carried.isEmpty && scan.failed == 0 {
                        Text("No open tasks found for this day.").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(DocsPlannedTask.ordered(on: selectedDay, rows: tasks)) { item in
                        plannedTaskButton(item)
                    }
                    if !carried.isEmpty {
                        DisclosureGroup("Earlier unfinished tasks (\(carried.count))") {
                            ForEach(carried) { item in plannedTaskButton(item) }
                        }
                    }
                }
                if writable {
                    Button("Add Task for \(selectedDay.key)", systemImage: "checklist") { startTask(for: selectedDay) }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44, alignment: .leading)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHint("Choose an existing document to schedule without creating a Daily Note.")
                }
            }
            if showNotes {
                if matches.count > 1 { Text("Multiple notes for this day. Choose one.").foregroundStyle(.secondary) }
                ForEach(matches) { card in
                    Button { request = .open(card.id, selectedDay) } label: {
                        let preview = scan.entries[card.id]?.preview
                        HStack(spacing: 10) {
                            DailyThumbnail(card: card, preview: preview, store: store)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(matches.count > 1 ? Self.dailyMenuTitle(card, day: selectedDay, folders: folders) : Self.dailyDisplayTitle(card.title, day: selectedDay))
                                    .font(.subheadline.weight(.semibold))
                                if let preview, !preview.excerpt.isEmpty {
                                    Text(preview.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .multilineTextAlignment(.leading)
                    }
                }
                if writable && matches.isEmpty {
                    if !template.isEmpty { Toggle("Use blank instead of default", isOn: $blank) }
                    Button("Create Daily Note", systemImage: "plus.circle") { request = .create(selectedDay, template: blank ? "" : template) }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44, alignment: .leading)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                } else if !writable && matches.isEmpty {
                    Text("No Daily Note for this day.").foregroundStyle(.secondary)
                }
            }
            if !showNotes && !showTasks {
                Text("Use the day menu for actions.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayMenu(_ day: TextNoteDay, notes: [NoteCardSummary]) -> some View {
        Menu {
            Button("Show Day", systemImage: "calendar") { selectedDay = day }
            if canEditTasks && showTasks && !isLoadingTasks && scan.failed == 0 {
                Button("Select Tasks…", systemImage: "checkmark.circle") {
                    selectedDay = day
                    let tasks = DocsPlannedTask.ordered(on: day, rows: scan.rows)
                    review = DayReview(day: day, tasks: tasks)
                }
            }
            if writable {
                Button(DocsStrings.label("Add Task"), systemImage: "checklist") { startTask(for: day) }
            }
            if notes.isEmpty {
                if writable {
                    Button("Create Daily Note", systemImage: "doc.badge.plus") {
                        selectedDay = day
                        request = .create(day, template: template)
                    }
                    if !template.isEmpty {
                        Button("Create Blank Daily Note", systemImage: "doc") {
                            selectedDay = day
                            request = .create(day, template: "")
                        }
                    }
                }
            } else {
                Section(DocsStrings.label("Daily Notes")) {
                    ForEach(notes) { card in
                        Button {
                            selectedDay = day
                            request = .open(card.id, day)
                        } label: {
                            Label(Self.dailyMenuTitle(card, day: day, folders: folders), systemImage: "doc.text")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for \(day.key)")
    }

    private func startTask(for day: TextNoteDay) {
        guard writable, day.date() != nil else { return }
        selectedDay = day
        failure = nil
        notice = nil
        let currentMatches = index.entries[day] ?? []
        let currentDocs = nonDailyDocs
        let initial = DocsTaskDestinationResolver.defaultDestination(
            dailyMatches: currentMatches,
            docs: currentDocs
        )
        composing = Composer(
            day: day,
            dailyMatches: currentMatches,
            docs: currentDocs,
            initialDestination: inboxDestination.map(DocsDayTaskDestination.inbox) ?? initial
        )
    }

    private var completedWork: some View {
        let allRows = scan.rows
        let completedOnDay = DocsPlannedTask.completed(on: selectedDay, rows: allRows)
        let allCompleted = DocsPlannedTask.allCompleted(rows: allRows)
        return Group {
            Section("Completed Tasks") {
                if isLoadingTasks {
                    ProgressView()
                } else if scan.unavailable {
                    Text("Completed tasks unavailable. Retry above.")
                } else {
                    DisclosureGroup(isExpanded: $showCompletedOnDay) {
                        if completedOnDay.isEmpty {
                            Text(scan.failed > 0 ? "No matches in readable Docs." : "No completed tasks scheduled for \(selectedDay.key).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(completedOnDay) { item in
                                plannedTaskButton(item)
                            }
                        }
                    } label: {
                        HStack {
                            Text("Completed tasks scheduled for \(selectedDay.key)")
                            Spacer()
                            Text("\(completedOnDay.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityValue(showCompletedOnDay ? "Expanded" : "Collapsed")
                    }
                    DisclosureGroup(isExpanded: $showAllCompleted) {
                        if allCompleted.isEmpty {
                            Text(scan.failed > 0 ? "No matches in readable Docs." : "No completed tasks across active Documents.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(allCompleted) { item in
                                plannedTaskButton(item)
                            }
                        }
                    } label: {
                        HStack {
                            Text("View All Completed Tasks")
                            Spacer()
                            Text("\(allCompleted.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityValue(showAllCompleted ? "Expanded" : "Collapsed")
                    }
                }
            }
        }
    }

    private var inboxDestination: UUID? {
        guard canEditTasks, capture == nil, !scan.inboxUnavailable, let inboxID,
              scan.inboxID == nil || scan.inboxID == inboxID,
              !summaries.contains(where: { $0.id == inboxID }) else { return nil }
        return inboxID
    }

    private var canEditTasks: Bool { editOwners != nil && browseTask == nil && live.isEmpty }

    private var canScheduleDrag: Bool {
        canEditTasks && showTasks && !isLoadingTasks && scan.failed == 0 && request == nil &&
            review == nil && editing == nil && composing == nil
    }

    @MainActor
    private func confirmDrop(_ proposal: CalendarDrop) {
        do {
            guard canScheduleDrag, proposal.drag.generation == generation,
                  proposal.drag.origin == selectedDay, proposal.target.date() != nil,
                  proposal.drag.id == proposal.row.id else { throw DocsPlanningError.changed }
            try updateOwners([proposal.row.noteID]) { source in
                try DocsTaskWorkspace.reschedule([proposal.row], to: proposal.target, in: source)
            }
            selectedDay = proposal.target
        } catch { taskFailure = error.localizedDescription }
    }

    @MainActor
    private func toggle(_ row: TextTaskRow) {
        do {
            try updateOwners([row.noteID]) { try DocsTaskWorkspace.toggle(row, in: $0) }
        } catch { taskFailure = error.localizedDescription }
    }

    @MainActor
    private func editHere(_ row: TextTaskRow) {
        guard canEditTasks else { openTask(row); return }
        do {
            let source: VeritasDocument
            if row.noteID == scan.inboxID {
                guard let owner = try store.readTaskInbox()?.owner, owner.id == row.noteID else {
                    throw TextBlockError.stale
                }
                source = owner
            } else {
                source = try store.loadDocument(id: row.noteID)
            }
            editing = try DocsTaskSession(row: row, source: source)
        } catch { taskFailure = error.localizedDescription }
    }

    private func plannedTaskButton(_ item: DocsPlannedTask) -> some View {
        let stack = typeSize.isAccessibilitySize || widthClass == .compact
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                           : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
        return layout {
            if canEditTasks {
                Button { toggle(item.row) } label: {
                    Image(systemName: item.row.completed ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(item.row.completed ? Color.accentColor : Color.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel((item.row.completed ? "Reopen " : "Complete ") + item.row.title)
                .accessibilityHint(item.row.origin)
            }
            Button { editHere(item.row) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.row.title)
                        .strikethrough(item.row.completed)
                        .foregroundStyle(item.row.completed ? .secondary : .primary)
                    Text(Self.sourceSubtitle(origin: item.row.origin, dailyDate: item.row.dailyDate, isInbox: item.row.noteID == scan.inboxID))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.badges.joined(separator: " · "))
                        .font(.caption.bold())
                        .foregroundStyle(item.row.completed ? .secondary : .primary)
                }
            }
            .accessibilityHint(canEditTasks ? "Edit without leaving Calendar" : (item.row.noteID == scan.inboxID ? "Preview Inbox task" : "Show in Document"))
            .modifier(CalendarTaskLift(drag: canScheduleDrag && !item.row.completed
                                        ? CalendarDrag(id: item.id, generation: generation, origin: selectedDay) : nil))
            if !stack { Spacer(minLength: 0) }
            if canEditTasks {
                HStack(spacing: 2) {
                    CalendarTaskDateButton(row: item.row) { details in
                        try updateOwners([item.row.noteID]) { source in
                            try DocsTaskWorkspace.retime(item.row, details: details, in: source)
                        }
                    }
                    .environment(\.calendar, weekCalendar)
                    if item.row.noteID != scan.inboxID {
                        Button { openTask(item.row) } label: {
                            Image(systemName: "arrow.up.right.square").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Show in Document")
                        .accessibilityHint(item.row.origin)
                    }
                }
            }
        }
        .buttonStyle(.borderless)
    }

    @MainActor private func reload() async {
        let token = UUID()
        generation = token
        isLoadingTasks = true
        do {
            let next = try await DocsTaskScan.read(summaries, store: store, previous: scan, live: live)
            guard !Task.isCancelled, generation == token else { return }
            scan = next
            #if DEBUG
            print("Docs Calendar read \(next.reads), failed \(next.failed), seconds \(next.elapsed)")
            #endif
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        if generation == token { isLoadingTasks = false }
    }

    @MainActor private func handle(_ action: Request) async throws {
        failure = nil
        switch action {
        case .open(let id, let day):
            guard selectedDay == day else { throw DocsPlanningError.changed }
            let note = try await DailyNoteWorkflow.load(id, day: day, store: store)
            try Task.checkCancellation()
            guard selectedDay == day, index.accepts(note, creating: false) else { throw DocsPlanningError.changed }
            try openDaily(note, false)
            rememberAndDismiss()
        case .create(let day, let key):
            guard writable, selectedDay == day, day.date() != nil else { throw TextBlockError.stale }
            _ = try DocsDailyPlan.choice(day, id: nil, in: index)
            let source = try await DocsDailyPlan.template(key, store: store)
            try Task.checkCancellation()
            guard selectedDay == day, writable else { throw DocsPlanningError.changed }
            _ = try DocsDailyPlan.choice(day, id: nil, in: index)
            let note = try DailyNoteWorkflow.make(day: day, subject: subject, paper: paper, narrow: narrow, template: source)
            try openDaily(note, true)
            rememberAndDismiss()
        }
    }

    /// Resolves and validates destination BEFORE any template lookup.
    /// Template loading runs exclusively when the user explicitly selects `.newDaily`.
    @MainActor private func addTask(
        _ draft: Composer,
        destination: DocsDayTaskDestination,
        title: String,
        details: TextBlockTask,
        useBlank: Bool
    ) async throws {
        guard writable, selectedDay == draft.day, composing?.id == draft.id,
              draft.day.date() != nil else { throw DocsPlanningError.changed }
        let target = try DocsTaskDestinationResolver.validate(destination, day: draft.day, summaries: summaries, inboxID: inboxDestination)
        let source: VeritasDocument?
        if destination.requiresTemplateLookup {
            source = try await DocsDailyPlan.template(useBlank ? "" : template, store: store)
            try Task.checkCancellation()
            guard selectedDay == draft.day, composing?.id == draft.id else { throw DocsPlanningError.changed }
            _ = try DocsTaskDestinationResolver.validate(destination, day: draft.day, summaries: summaries)
        } else {
            source = nil
        }

        try Task.checkCancellation()
        guard writable, draft.day.date() != nil else { throw DocsPlanningError.changed }
        let payload = DocsCapture(kind: .task, text: title, details: details.atStoragePrecision)

        if let capture {
            try capture(target, payload, source)
            rememberAndDismiss()
            return
        }

        guard browseTask == nil else { throw TextBlockError.stale }
        switch destination {
        case .inbox(let id), .existingDoc(let id), .existingDaily(let id):
            let expectedDay: TextNoteDay? = destination == .existingDaily(id) ? draft.day : nil
            let updated = try updateOwners([id]) { note in
                guard note.id == id, note.dailyDate == expectedDay else { throw DocsPlanningError.changed }
                return try payload.append(to: note, snapshot: DocsCapture.snapshot(note), page: nil).note
            }
            if let note = updated.first {
                if expectedDay != nil {
                    // The task is already durable. Do not let a failed navigation offer a second Save.
                    do { try openDaily(note, false); rememberAndDismiss() }
                    catch { failure = "Task saved. Could not open its Daily Note. " + error.localizedDescription }
                } else {
                    let isInbox: Bool
                    if case .inbox = destination { isInbox = true } else { isInbox = false }
                    notice = Self.savedTaskNotice(title: note.title, isInbox: isInbox)
                }
            }
        case .newDaily(let day):
            let note = try DailyNoteWorkflow.make(day: day, subject: subject, paper: paper, narrow: narrow, template: source)
            let result = try payload.append(to: note, snapshot: DocsCapture.snapshot(note), page: nil)
            try openDaily(result.note, true)
            TextTaskAlerts.shared.changed(result.note)
            rememberAndDismiss()
        }
    }

    @MainActor
    @discardableResult
    private func updateOwners(_ ids: [UUID],
                              apply: (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument] {
        guard let editOwners, browseTask == nil, live.isEmpty else { throw DocsPlanningError.changed }
        let result = try editOwners(ids, apply)
        // Two commits in the same storage second can have identical card revisions.
        for id in ids { scan.entries[id] = nil }
        failure = nil
        notice = nil
        refresh += 1
        return result
    }

    private func openTask(_ row: TextTaskRow) {
        if row.noteID == scan.inboxID {
            if canEditTasks { editHere(row) } else { inboxPreview = row }
            return
        }
        do {
            if let browseTask { try browseTask(row) }
            else {
                guard let card = NoteCardSummary.latestByID(summaries)[row.noteID],
                      card.deletedAt == nil, card.isTextDocument, card.dailyDate == row.dailyDate else {
                    throw DocsPlanningError.changed
                }
                var doc = try store.loadDocument(id: row.noteID)
                // Resolve legacy identities on the document handed to the editor, just like Tasks.
                // A navigation action must never replace a newer disk revision.
                let address = try DocsTaskWorkspace.locate(row, in: &doc)
                openTaskSource(doc, address)
            }
            rememberAndDismiss()
        } catch { taskFailure = error.localizedDescription }
    }
}

private struct CalendarDrag: Codable, Transferable {
    let id: String
    let generation: UUID
    let origin: TextNoteDay

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.veritas.notes.calendar-task", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

private struct CalendarDrop {
    let row: TextTaskRow
    let target: TextNoteDay
    let drag: CalendarDrag
}

private struct CalendarTaskLift: ViewModifier {
    let drag: CalendarDrag?
    @ViewBuilder func body(content: Content) -> some View {
        if let drag { content.draggable(drag) }
        else { content }
    }
}

private struct DailyThumbnail: View {
    let card: NoteCardSummary
    let preview: DocsDailyPreview?
    let store: VeritasLibraryStore
    @State private var loaded: (String, UIImage)?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let loaded, loaded.0 == preview?.cover {
                GeometryReader { geo in
                    let rect = DocsPageLayout.crop(loaded.1.size, in: CGRect(origin: .zero, size: geo.size),
                                                   position: preview?.position ?? 0.5)
                    Image(uiImage: loaded.1).resizable().frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                .frame(height: 18)
                .clipped()
            }
            Text(card.title).font(.system(size: 7, weight: .bold)).lineLimit(2)
            if let preview {
                Text(preview.excerpt).font(.system(size: 5)).lineLimit(4)
            }
        }
        .foregroundStyle(.primary)
        .padding(5)
        .frame(width: 56, height: 70, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
        .task(id: preview?.cover) {
            loaded = nil
            guard let name = preview?.cover else { return }
            let url = store.globalAssetURL(for: name)
            let image = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                                 kCGImageSourceThumbnailMaxPixelSize: 192]
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return UIImage(cgImage: thumbnail)
            }.value
            if !Task.isCancelled, let image { loaded = (name, image) }
        }
    }
}

private struct CalendarReviewSheet: View {
    let day: TextNoteDay
    let tasks: [DocsPlannedTask]
    let commit: ([TextTaskRow], TextNoteDay?) throws -> Void
    @State private var rescheduling = false
    @State private var target: TextNoteDay?
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if let failure { Text(failure).foregroundStyle(.red) }
                if tasks.isEmpty {
                    Text("No open tasks for this day.")
                } else {
                    Picker("Action", selection: $rescheduling) {
                        Text("Complete").tag(false)
                        Text("Reschedule").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if rescheduling {
                        DatePicker("Schedule for", selection: Binding(
                            get: { (target ?? day).date() ?? Date() },
                            set: { target = TextNoteDay($0) }
                        ), displayedComponents: .date)
                        if target == nil {
                            Button("Use \(day.key)") { target = day }
                        }
                        Text("Only the schedule changes. Deadlines, reminders and source notes stay in place.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(selection.count == tasks.count ? "Deselect All" : "Select All") {
                        selection = selection.count == tasks.count ? [] : Set(tasks.map(\.id))
                    }
                    ForEach(tasks) { item in
                        Button {
                            if !selection.insert(item.id).inserted { selection.remove(item.id) }
                        } label: {
                            HStack {
                                Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.row.title)
                                    Text(item.row.origin).font(.caption).foregroundStyle(.secondary)
                                    Text(item.badges.joined(separator: " · ")).font(.caption)
                                }
                            }
                        }
                        .accessibilityAddTraits(selection.contains(item.id) ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Tasks · \(day.key)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(rescheduling ? "Schedule (\(selection.count))" : "Complete (\(selection.count))") {
                        do {
                            guard !rescheduling || target?.date() != nil else { throw DocsPlanningError.changed }
                            try commit(tasks.filter { selection.contains($0.id) }.map(\.row),
                                       rescheduling ? target : nil)
                        }
                        catch { failure = error.localizedDescription }
                    }
                    .disabled(selection.isEmpty || (rescheduling && target?.date() == nil))
                }
            }
        }
    }
}

/// A row may appear in both completion lists. Anchor presentation to this instance.
private struct CalendarTaskDateButton: View {
    let row: TextTaskRow
    let commit: (TextBlockTask) throws -> Void
    @State private var presenting = false

    var body: some View {
        Button { presenting = true } label: {
            Image(systemName: "calendar").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Dates and reminders for " + row.title)
        .popover(isPresented: $presenting) {
            DocsTaskTimingPicker(details: row.details, commit: commit)
                .presentationCompactAdaptation(.sheet)
        }
    }
}

private struct DocsCalendarTaskSheet: View {
    let day: TextNoteDay
    let dailyMatches: [NoteCardSummary]
    let docs: [NoteCardSummary]
    let folders: DocsFolders
    let defaultTemplateKey: String
    let inboxID: UUID?
    let commit: (DocsDayTaskDestination, String, TextBlockTask, Bool) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var selectedDestination: DocsDayTaskDestination?
    @State private var title = ""
    @State private var details: TextBlockTask
    @State private var useBlank = false
    @State private var saving = false
    @State private var failure: String?

    init(
        day: TextNoteDay,
        dailyMatches: [NoteCardSummary],
        docs: [NoteCardSummary],
        folders: DocsFolders,
        defaultTemplateKey: String,
        initialDestination: DocsDayTaskDestination?, inboxID: UUID? = nil,
        commit: @escaping (DocsDayTaskDestination, String, TextBlockTask, Bool) async throws -> Void
    ) {
        self.day = day
        self.dailyMatches = dailyMatches
        self.docs = docs
        self.folders = folders
        self.defaultTemplateKey = defaultTemplateKey
        self.inboxID = inboxID
        self.commit = commit
        _selectedDestination = State(initialValue: initialDestination)
        _details = State(initialValue: TextBlockTask(scheduled: day.date()))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Destination") {
                    Picker("Owner", selection: $selectedDestination) {
                        Text("Choose destination…").tag(nil as DocsDayTaskDestination?)
                        if let inboxID {
                            Label(DocsStrings.label("Inbox"), systemImage: "tray")
                                .tag(Optional(DocsDayTaskDestination.inbox(inboxID)))
                        }
                        ForEach(docs) { card in
                            Text("Doc · \(card.title) · \(folders.path(card)) · \(card.id.uuidString.prefix(6))")
                                .tag(Optional(DocsDayTaskDestination.existingDoc(card.id)))
                        }
                        ForEach(dailyMatches) { card in
                            Text("Daily · \(DocsDailyPlan.label(card, folders: folders))")
                                .tag(Optional(DocsDayTaskDestination.existingDaily(card.id)))
                        }
                        if dailyMatches.isEmpty {
                            Text("New Daily Note · \(day.key)")
                                .tag(Optional(DocsDayTaskDestination.newDaily(day)))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    if case .newDaily = selectedDestination, !defaultTemplateKey.isEmpty {
                        Toggle("Use blank instead of default template", isOn: $useBlank)
                    }
                    Text(destinationNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Task") {
                    TextField("What needs to be done?", text: $title, axis: .vertical)
                        .focused($titleFocused)
                        .lineLimit(1...3)
                    Picker(DocsStrings.label("Priority"), selection: $details.priority) {
                        ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Dates & Alerts") {
                    dateToggle(.schedule, icon: "calendar", value: $details.scheduled)
                    dateToggle(.deadline, icon: "flag", value: $details.due)
                    dateToggle(.reminder, icon: "bell", value: $details.reminder)
                    Text("Deadline and Reminder are independent from Schedule.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .navigationTitle(DocsStrings.label("Add Task"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(failure == nil ? "Add" : "Retry") { saving = true }
                        .disabled(saving || selectedDestination == nil ||
                                  title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { titleFocused = true }
            .onChange(of: selectedDestination) { _, _ in failure = nil }
            .task(id: saving) {
                guard saving else { return }
                defer { saving = false }
                guard let destination = selectedDestination else { return }
                do {
                    try await commit(destination, title, details, useBlank)
                    dismiss()
                } catch is CancellationError {}
                catch { failure = error.localizedDescription }
            }
        }
    }

    private var destinationNote: String {
        switch selectedDestination {
        case .inbox:
            return "Saves in your private Tasks Inbox without creating a Daily Note."
        case .existingDoc:
            let schedule = details.scheduled.map { "Scheduled for \(TextNoteDay($0).key)." } ?? "No schedule."
            return "Saves in the chosen Document. \(schedule) No Daily Note is created."
        case .existingDaily:
            return "Adds directly to this existing Daily Note."
        case .newDaily:
            return "Explicitly creates a new Daily Note for \(day.key) on Save."
        case nil:
            return dailyMatches.count > 1
                ? "Multiple Daily Notes share \(day.key). Choose a Document or one specific Daily Note."
                : "Choose an existing Document or explicitly opt into creating a new Daily Note."
        }
    }

    @ViewBuilder
    private func dateToggle(_ field: DocsTaskTiming.Field, icon: String, value: Binding<Date?>) -> some View {
        let label = field.rawValue
        let components: DatePickerComponents = field == .reminder ? [.date, .hourAndMinute] : .date
        Toggle(isOn: Binding(
            get: { value.wrappedValue != nil },
            set: { enabled in
                guard enabled else { value.wrappedValue = nil; return }
                guard let initial = day.date() else { failure = DocsPlanningError.changed.localizedDescription; return }
                let date = field == .reminder && day == TextNoteDay(Date()) ? Date().addingTimeInterval(3600) : initial
                value.wrappedValue = DocsTaskTiming.date(date, for: field)
            }
        )) {
            Label(label, systemImage: icon)
        }
        if let date = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { value.wrappedValue ?? date }, set: { picked in
                if let adjusted = DocsTaskTiming.date(picked, for: field) { value.wrappedValue = adjusted }
                else { failure = DocsPlanningError.changed.localizedDescription }
            }),
                       displayedComponents: components)
                .labelsHidden()
                .accessibilityLabel(label)
        }
    }
}
