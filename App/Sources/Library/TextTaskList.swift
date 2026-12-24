import SwiftUI
import DocumentModel

struct TextTaskList: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let open: (VeritasDocument, TextBlockJump) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [TextTaskRow] = []
    @State private var loading = true
    @State private var skipped = 0
    @State private var filter = TextTaskRow.Filter.open
    @State private var order = TextTaskRow.Order.due
    @State private var query = ""
    @State private var errorMessage: String?
    @State private var revision = UUID()

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { time in
                let matches = TextTaskRow.select(rows, filter: filter, order: order, query: query, now: time.date)
                List {
                    Section {
                        Picker("Show", selection: $filter) {
                            ForEach(TextTaskRow.Filter.allCases, id: \.rawValue) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        Picker("Sort by", selection: $order) {
                            ForEach(TextTaskRow.Order.allCases, id: \.rawValue) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                    } footer: { Text("Open a task in its Text Note to edit or complete it. Template sources are excluded.") }
                    if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                    if skipped > 0 { Text("\(skipped) notes could not be read. Try Refresh.") }
                    if loading { ProgressView("Finding tasks…") }
                    else if matches.isEmpty {
                        ContentUnavailableView("No matching tasks", systemImage: "checklist",
                            description: Text("Use Insert → Create or Edit Task in a Text Note."))
                    } else {
                        Section("\(matches.count) tasks") {
                            ForEach(matches) { row in
                                taskRow(row, now: time.date)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Task or note")
            .navigationTitle("Tasks")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") { revision = UUID() }
                }
            }
            .task(id: revision) {
                loading = true
                errorMessage = nil
                let result = await TextNoteLibrary.scan(store, summaries: summaries) { TextTaskRow.rows(in: $0) }
                guard !Task.isCancelled else { return }
                rows = result.0
                skipped = result.1
                loading = false
            }
        }
    }

    private func taskRow(_ row: TextTaskRow, now: Date) -> some View {
        HStack {
            Button { follow(row, edit: true) } label: {
                HStack(alignment: .top) {
                    Image(systemName: row.completed ? "checkmark.circle.fill" : "circle")
                        .accessibilityLabel(row.completed ? "Completed" : "Open")
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.title.isEmpty ? "Untitled task" : row.title)
                            .font(.headline).strikethrough(row.completed).foregroundStyle(.primary)
                        Text(row.noteTitle + " · " + row.details.priority.rawValue.capitalized + " priority")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let start = row.details.scheduled { Text("Scheduled \(start.formatted())") }
                        if let due = row.details.due {
                            Text("Due \(due.formatted())").foregroundStyle(!row.completed && due < now ? Color.red : Color.secondary)
                        }
                        if let reminder = row.details.reminder { Text("Reminder \(reminder.formatted())") }
                    }
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHint("Open task details in the note")
            Button { follow(row, edit: false) } label: {
                Image(systemName: "arrow.up.right.square").frame(width: 44, height: 44)
            }.accessibilityLabel("Show original paragraph")
        }
        .buttonStyle(.borderless)
    }

    private func follow(_ row: TextTaskRow, edit: Bool) {
        do {
            guard NoteCardSummary.latestByID(summaries)[row.noteID].map({ $0.deletedAt == nil }) == true
            else { throw TextBlockError.stale }
            var note = try store.loadDocument(id: row.noteID)
            let address = try row.resolve(in: &note)
            open(note, TextBlockJump(address: address, editTask: edit))
        } catch { errorMessage = "This task changed or is unavailable. Refresh and try again." }
    }
}
