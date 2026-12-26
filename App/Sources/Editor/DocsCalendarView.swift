import SwiftUI
import DocumentModel

/// Offline-first Home Calendar navigator for Docs (8P.7 / R11–R13 / A01 / A04).
/// Browsing dates never creates empty files. Duplicate restored notes for the same civil day
/// are listed explicitly for owner choice (zero automatic merge). Zero EventKit/Reminders access.
struct DocsCalendarView: View {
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
    @Environment(\.docsFolderSource) private var folderSource
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DocsDailyPlan.preference) private var template = ""
    @State private var selectedDay = TextNoteDay(Date())
    @State private var scan = DocsTaskScan()
    @State private var generation = UUID()
    @State private var refresh = 0
    @State private var isLoadingTasks = true
    @State private var composing: Composer?
    @State private var choosing = false
    @State private var blank = false
    @State private var request: Request?
    @State private var failure: String?

    private struct Composer: Identifiable {
        let id = UUID()
        let day: TextNoteDay
        let card: NoteCardSummary?
        let source: VeritasDocument?
    }
    private enum Request: Equatable {
        case open(UUID), create, add(UUID?)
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
    private var writable: Bool { browseTask == nil || capture != nil }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DatePicker(
                        "Selected Day",
                        selection: Binding(
                            get: { selectedDate },
                            set: { selectedDay = TextNoteDay($0) }
                        ),
                        displayedComponents: .date
                    )
                    HStack {
                        Button("Previous Day", systemImage: "chevron.left") {
                            if let prev = selectedDay.adding(days: -1) { selectedDay = prev }
                        }
                        .accessibilityLabel("Previous civil day")
                        Spacer()
                        Button(selectedDay == today ? "Today (active)" : "Today") {
                            selectedDay = today
                        }
                        .fontWeight(selectedDay == today ? .semibold : .regular)
                        Spacer()
                        Button("Next Day", systemImage: "chevron.right") {
                            if let next = selectedDay.adding(days: 1) { selectedDay = next }
                        }
                        .accessibilityLabel("Next civil day")
                    }
                    .buttonStyle(.borderless)
                }

                Section("Daily Note · \(selectedDay.key)") {
                    if matches.count > 1 { Text("Multiple notes for this day. Choose one.").foregroundStyle(.secondary) }
                    ForEach(matches) { card in
                        Button { request = .open(card.id) } label: {
                            Label(DocsDailyPlan.label(card, folders: folders), systemImage: "doc.text")
                        }
                    }
                    if writable {
                        if matches.isEmpty {
                            if !template.isEmpty { Toggle("Use blank instead of default", isOn: $blank) }
                            Button("Create Daily Note", systemImage: "plus.circle") { request = .create }
                        }
                        Button("Add Task for \(selectedDay.key)", systemImage: "checklist") {
                            if matches.count > 1 { choosing = true }
                            else { request = .add(matches.count == 1 ? matches[0].id : nil) }
                        }
                        .confirmationDialog("Choose Daily Note", isPresented: $choosing) {
                            ForEach(matches) { card in
                                Button(DocsDailyPlan.label(card, folders: folders)) { request = .add(card.id) }
                            }
                            Button("Cancel", role: .cancel) {}
                        }
                    }
                }
                plannedWork
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .disabled(request != nil)
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task(id: revision) { await reload() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                scan = DocsTaskScan()
                refresh += 1
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                refresh += 1
            }
            .refreshable { scan = DocsTaskScan(); refresh += 1 }
            .task(id: request) {
                guard let request else { return }
                defer { self.request = nil }
                do { try await handle(request, day: selectedDay) }
                catch is CancellationError {}
                catch { failure = error.localizedDescription }
            }
            .sheet(item: $composing) { draft in
                DocsQuickTaskComposer(destinationLabel: draft.card.map { DocsDailyPlan.label($0, folders: folders) }
                    ?? "New Daily Note · \(draft.day.key)") { title, details in
                    try addTask(draft, title: title, details: details)
                }
            }
        }
    }

    private var plannedWork: some View {
        Section("Planned Work") {
            if isLoadingTasks { ProgressView() }
            else {
                if scan.failed > 0 {
                    Button("Partial results · \(scan.failed) unreadable Docs · Retry") { refresh += 1 }
                }
                let items = DocsPlannedTask.on(selectedDay, rows: scan.entries.values.flatMap(\.rows))
                    .sorted { $0.row.title.localizedStandardCompare($1.row.title) == .orderedAscending }
                if items.isEmpty { Text("No open tasks found for this day.").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    Button { openTask(item.row) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.row.title)
                            Text(item.row.noteTitle).font(.caption).foregroundStyle(.secondary)
                            Text(item.badges.joined(separator: " · ")).font(.caption.bold())
                        }
                    }
                }
            }
        }
    }

    @MainActor private func reload() async {
        let token = UUID()
        generation = token
        isLoadingTasks = true
        let old = scan
        let worker = Task.detached(priority: .userInitiated) { [summaries, live, store] in
            try DocsTaskScan.scan(summaries, previous: old, live: live) { try store.loadDocument(id: $0) }
        }
        do {
            let next = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                             onCancel: { worker.cancel() })
            guard !Task.isCancelled, generation == token else { return }
            scan = next
            #if DEBUG
            print("Docs Calendar read \(next.reads), failed \(next.failed), seconds \(next.elapsed)")
            #endif
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        if generation == token { isLoadingTasks = false }
    }

    @MainActor private func handle(_ action: Request, day: TextNoteDay) async throws {
        failure = nil
        let key = blank ? "" : template
        switch action {
        case .open(let id):
            let note = try await DailyNoteWorkflow.load(id, day: day, store: store)
            try Task.checkCancellation()
            guard selectedDay == day, index.accepts(note, creating: false) else { throw DocsPlanningError.changed }
            try openDaily(note, false)
            dismiss()
        case .create:
            guard writable else { throw TextBlockError.stale }
            let source = try await DocsDailyPlan.template(key, store: store)
            try Task.checkCancellation()
            _ = try DocsDailyPlan.choice(day, id: nil, in: index)
            let note = try DailyNoteWorkflow.make(day: day, subject: subject, paper: paper, narrow: narrow, template: source)
            try openDaily(note, true)
            dismiss()
        case .add(let id):
            guard writable else { throw TextBlockError.stale }
            let source = try await DocsDailyPlan.template(id == nil ? key : "", store: store)
            try Task.checkCancellation()
            let card = try DocsDailyPlan.choice(day, id: id, in: index)
            composing = Composer(day: day, card: card, source: source)
        }
    }

    @MainActor private func addTask(_ draft: Composer, title: String, details: TextBlockTask) throws {
        guard writable, selectedDay == draft.day, composing?.id == draft.id else { throw DocsPlanningError.changed }
        let card = try DocsDailyPlan.choice(draft.day, id: draft.card?.id, in: index)
        var payload = DocsCapture(kind: .task, text: title, details: details)
        if payload.details.scheduled == nil { payload.details.scheduled = draft.day.date() }
        if let capture {
            try capture(.daily(draft.day, card?.id), payload, draft.source)
        } else {
            guard browseTask == nil else { throw TextBlockError.stale }
            let note: VeritasDocument
            if let card {
                note = try store.loadDocument(id: card.id)
                guard note.id == card.id, note.dailyDate == draft.day, note.isContentTemplate != true else {
                    throw DocsPlanningError.changed
                }
            } else {
                note = try DailyNoteWorkflow.make(day: draft.day, subject: subject, paper: paper, narrow: narrow,
                                                  template: draft.source)
            }
            let result = try payload.append(to: note, snapshot: DocsCapture.snapshot(note), page: nil)
            if card != nil {
                guard try store.loadDocument(id: note.id) == note else { throw DocsPlanningError.changed }
                try store.saveDocument(result.note)
            }
            try openDaily(result.note, card == nil)
            TextTaskAlerts.shared.changed(result.note)
        }
        dismiss()
    }

    private func openTask(_ row: TextTaskRow) {
        do {
            if let browseTask { try browseTask(row) }
            else {
                var doc = try store.loadDocument(id: row.noteID)
                let before = doc.textBlocks
                let address = try row.resolve(in: &doc)
                if before != doc.textBlocks { try store.saveDocument(doc) }
                openTaskSource(doc, address)
            }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
