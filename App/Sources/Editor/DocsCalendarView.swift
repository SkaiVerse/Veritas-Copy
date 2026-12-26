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

    @Environment(\.dismiss) private var dismiss
    @State private var selectedDay = TextNoteDay(Date())
    @State private var allTaskRows: [TextTaskRow] = []
    @State private var isLoadingTasks = false
    @State private var showAddTask = false
    @State private var failure: String?

    private var index: DailyNoteIndex { DailyNoteIndex(summaries) }
    private var today: TextNoteDay { TextNoteDay(Date()) }

    private var selectedDate: Date { selectedDay.date() ?? Date() }

    private var dayScheduledTasks: [TextTaskRow] {
        allTaskRows.filter { row in
            guard !row.completed, let s = row.details.scheduled else { return false }
            return Calendar.current.isDate(s, inSameDayAs: selectedDate)
        }
    }

    private var dayDueTasks: [TextTaskRow] {
        allTaskRows.filter { row in
            guard !row.completed, let d = row.details.due, row.details.scheduled == nil else { return false }
            return Calendar.current.isDate(d, inSameDayAs: selectedDate)
        }
    }

    private var dayReminders: [TextTaskRow] {
        allTaskRows.filter { row in
            guard !row.completed, let r = row.details.reminder, row.details.scheduled == nil, row.details.due == nil else { return false }
            return Calendar.current.isDate(r, inSameDayAs: selectedDate)
        }
    }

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

                // A01: Existing Daily Note candidates or explicit creation (never auto-writes on browse).
                Section("Daily Note · \(selectedDay.key)") {
                    if let matches = index.entries[selectedDay], !matches.isEmpty {
                        if matches.count > 1 {
                            Label("Multiple notes exist for this day — choose one:", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        ForEach(matches) { card in
                            Button {
                                openExisting(card)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("Open \(card.title)", systemImage: "doc.text")
                                    Text(card.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else if browseTask == nil {
                        Button("Create Daily Note for \(selectedDay.key)", systemImage: "plus.circle") {
                            createDailyNote(for: selectedDay)
                        }
                    }
                    if browseTask == nil {
                        Button("Add Task for \(selectedDay.key)", systemImage: "checklist") {
                            showAddTask = true
                        }
                    } else {
                        Text("Use Tasks + in Folders to add a task to the current Doc.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                // R11–R13: Separated Scheduled, Deadline-only, and Reminder-only lists.
                if isLoadingTasks {
                    Section("Planned Work") { ProgressView() }
                } else {
                    Section("Scheduled (\(dayScheduledTasks.count))") {
                        if dayScheduledTasks.isEmpty {
                            Text("No tasks scheduled on this day.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(dayScheduledTasks) { row in taskRowButton(row) }
                        }
                    }
                    if !dayDueTasks.isEmpty {
                        Section("Deadlines (\(dayDueTasks.count))") {
                            ForEach(dayDueTasks) { row in taskRowButton(row) }
                        }
                    }
                    if !dayReminders.isEmpty {
                        Section("Reminders (\(dayReminders.count))") {
                            ForEach(dayReminders) { row in taskRowButton(row) }
                        }
                    }
                }

                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadTasks() }
            .sheet(isPresented: $showAddTask) {
                DocsQuickTaskComposer(
                    destinationLabel: index.entries[selectedDay]?.first.map { "Daily Note: \($0.title)" } ?? "New Daily Note: \(selectedDay.key)"
                ) { title, details in
                    try addTaskToSelectedDay(title: title, details: details)
                }
            }
        }
    }

    private func taskRowButton(_ row: TextTaskRow) -> some View {
        Button {
            openTask(row)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.subheadline)
                    Text(row.noteTitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if row.details.due != nil {
                    Image(systemName: "flag").font(.caption2).foregroundStyle(.orange)
                }
                if row.details.reminder != nil {
                    Image(systemName: "bell").font(.caption2).foregroundStyle(.blue)
                }
            }
        }
    }

    private func loadTasks() async {
        isLoadingTasks = true
        defer { isLoadingTasks = false }
        let cards = NoteCardSummary.latestByID(summaries).values.filter { $0.deletedAt == nil && $0.isTextDocument }
        let loaded = await Task.detached(priority: .userInitiated) {
            cards.flatMap { card -> [TextTaskRow] in
                guard let note = try? store.loadDocument(id: card.id) else { return [] }
                return TextTaskRow.rows(in: note)
            }
        }.value
        allTaskRows = loaded
    }

    private func openExisting(_ card: NoteCardSummary) {
        Task {
            do {
                let doc = try await DailyNoteWorkflow.load(card.id, day: selectedDay, store: store)
                await MainActor.run {
                    do {
                        try openDaily(doc, false)
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }
            } catch {
                await MainActor.run { failure = error.localizedDescription }
            }
        }
    }

    private func createDailyNote(for day: TextNoteDay) {
        do {
            let note = try DailyNoteWorkflow.make(day: day, subject: subject, paper: paper, narrow: narrow, template: nil)
            try openDaily(note, true)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }

    @MainActor
    private func addTaskToSelectedDay(title: String, details: TextBlockTask) throws {
        var datedDetails = details
        if datedDetails.scheduled == nil {
            datedDetails.scheduled = selectedDate
        }
        let target: VeritasDocument
        let creating: Bool
        if let existing = index.entries[selectedDay]?.first {
            target = try store.loadDocument(id: existing.id)
            creating = false
        } else {
            target = try DailyNoteWorkflow.make(day: selectedDay, subject: subject, paper: paper, narrow: narrow, template: nil)
            creating = true
        }
        let baseRich: NSAttributedString = {
            if let rtf = target.richBodyRTFData,
               let attr = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
               attr.string == target.richBodyPlainText {
                return attr
            }
            return NSAttributedString(string: target.richBodyPlainText)
        }()
        let snapshot = TextBlockSnapshot(
            noteID: target.id,
            index: TextBlockIndex(target.richBodyPlainText, saved: target.textBlocks),
            rich: baseRich,
            caret: 0
        )
        let result = try DocsTaskMutation.appendTask(title: title, details: datedDetails, to: target, snapshot: snapshot)
        if !creating {
            try store.saveDocument(result.note)
        }
        try openDaily(result.note, creating)
        dismiss()
    }

    private func openTask(_ row: TextTaskRow) {
        do {
            if let browseTask {
                try browseTask(row)
                dismiss()
                return
            }
            var doc = try store.loadDocument(id: row.noteID)
            let address = try row.resolve(in: &doc)
            try store.saveDocument(doc)
            openTaskSource(doc, address)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
