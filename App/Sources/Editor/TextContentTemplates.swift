import SwiftUI
import UIKit
import DocumentModel

/// Read on demand, without a second task/template database. Keep only projections.
enum TextNoteLibrary {
    static func scan<Item: Sendable>(_ store: VeritasLibraryStore, summaries: [NoteCardSummary],
                                     project: @escaping @Sendable (VeritasDocument) throws -> [Item]) async -> ([Item], Int) {
        let worker = Task.detached(priority: .utility) { () -> ([Item], Int) in
            var result = [Item]()
            var failures = 0
            for summary in NoteCardSummary.latestByID(summaries).values where summary.deletedAt == nil && summary.isTextDocument {
                if Task.isCancelled { break }
                autoreleasepool {
                    guard let doc = try? store.loadDocument(id: summary.id), doc.id == summary.id else {
                        failures += 1
                        return
                    }
                    if doc.deletedAt == nil, doc.layoutMode == .textDocument {
                        do { result.append(contentsOf: try project(doc)) }
                        catch { failures += 1 }
                    }
                }
            }
            return (result, failures)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    private static func readTemplate(_ id: UUID, store: VeritasLibraryStore, fromPreview: Bool = true) throws -> VeritasDocument {
        let source: VeritasDocument
        do {
            source = try store.loadDocument(id: id)
        } catch let error as CocoaError where fromPreview && (error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile) {
            // Only the note read maps to stale. Missing image data remains a recoverable asset error.
            throw TextBlockError.stale
        }
        guard source.id == id, source.isContentTemplate == true,
              source.deletedAt == nil, source.layoutMode == .textDocument else { throw TextBlockError.stale }
        return source
    }

    /// Browsing must not import legacy photos or change any assets.
    static func preview(_ id: UUID, store: VeritasLibraryStore) async throws -> VeritasDocument {
        try await Task.detached(priority: .userInitiated) { try readTemplate(id, store: store) }.value
    }

    static func template(_ id: UUID, store: VeritasLibraryStore,
                         expected: VeritasDocument? = nil) async throws -> VeritasDocument {
        let worker = Task.detached(priority: .userInitiated) {
            var source = try readTemplate(id, store: store, fromPreview: expected != nil)
            if let expected, source != expected { throw TextBlockError.stale }
            for i in source.images.indices {
                try Task.checkCancellation()
                let name = source.images[i].assetFilename
                guard name == (name as NSString).lastPathComponent, !name.isEmpty,
                      name != ".", name != ".." else { throw TextBlockError.cannotSave }
                let url = store.resolveAssetURL(filename: name, noteID: id)
                guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
                if url != store.globalAssetURL(for: name) {
                    source.images[i].assetFilename = try store.importDeduplicatedAsset(from: url)
                }
            }
            try Task.checkCancellation()
            if let expected, !source.images.isEmpty, try readTemplate(id, store: store) != expected {
                throw TextBlockError.stale
            }
            return source
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
}

/// Native blocks only. Each build creates new identities and no scheduled work.
/// Tables follow their prompt at a UTF-16 boundary, even after composed text.
struct DocsTemplateBuilder {
    private let title: String
    private var lines: [String]
    private var blocks = [TextBlock(kind: .section)]
    private var tables = [VeritasTableObject]()

    init(_ title: String) {
        self.title = title
        lines = [title]
    }

    mutating func section(_ heading: String, _ prompts: [String]) {
        lines.append(heading)
        blocks.append(TextBlock(kind: .section, depth: 1))
        for prompt in prompts {
            lines.append(prompt)
            var row = TextBlock(depth: 2)
            if TextBlockTask.completion(prompt) != nil { row.task = TextBlockTask() }
            blocks.append(row)
        }
    }

    mutating func grid(_ values: [[String]]) {
        let count = values.map(\.count).max() ?? 0
        guard count > 0 else { return }
        let anchor = lines.dropLast().reduce(0) { $0 + $1.utf16.count + 1 }
        let bounds = RectD(x: 0, y: 0, width: Double(count * 144), height: Double(values.count * 40))
        var table = VeritasTableObject(rect: bounds, rows: values.count, columns: count,
                                       placement: .anchored, anchorCharIndex: anchor)
        table.setHeaders(row: true, column: false)
        for (row, cells) in values.enumerated() {
            for (column, text) in cells.enumerated() {
                let index = row * count + column
                table.cells[index].text = text
                if text.hasPrefix("=") { table.cells[index].isFormula = true }
            }
        }
        tables.append(table)
    }

    func build() -> VeritasDocument {
        var note = VeritasDocument(title: title, layoutMode: .textDocument,
                                   richBodyPlainText: lines.joined(separator: "\n"))
        note.textBlocks = blocks
        note.tables = tables
        return note
    }
}

extension DocsTemplateBuilder {
    static func workflow(_ id: String, filled: Bool) -> VeritasDocument? {
        switch id {
        case "meeting-notes":
            var plan = Self("Meeting Notes")
            plan.section("Agenda", filled ? [
                "Library reading room · Monday · Isha and Alex",
                "Decide whether the quiet hour should run before or after lunch."
            ] : ["Where, when and who attended?", "What decision needs to be made today?"])
            plan.section("Discussion", filled ? [
                "Morning attendance is higher. The adjoining class uses the hall until noon.",
                "Try two afternoon sessions before changing the permanent schedule."
            ] : ["Record the options and the strongest objection.", "What evidence would change the decision?"])
            plan.section("Decision log", ["Capture the person responsible and the review date."])
            plan.grid([["Decision", "Owner", "Review"],
                       filled ? ["Pilot 2–3 pm", "Isha", "Friday"] : ["", "", ""],
                       filled ? ["Count visits", "Alex", "Friday"] : ["", "", ""]])
            plan.section("Action items", filled ? [
                "○ Isha · Post the trial hours at the entrance",
                "○ Alex · Send the visit count before Friday’s review"
            ] : ["○ Share the decision with everyone affected", "○ Confirm the next review with the owner"])
            return plan.build()
        case "weekly-review":
            var plan = Self("Weekly Review")
            plan.section("Wins", filled ? [
                "The reading group finished its first anthology. Eleven people attended the final discussion."
            ] : ["What did you finish?", "What evidence shows that it mattered?"])
            plan.section("Lessons learned", filled ? [
                "A question shared in advance led to a livelier discussion than a long introduction."
            ] : ["What worked?", "What would you stop or change?"])
            plan.section("Open loops", [filled ? "○ Return the borrowed copies on Monday" :
                "○ Close, delegate or carry forward one unfinished commitment"])
            plan.section("Next week", ["Choose a day and the smallest sign of progress."])
            plan.grid([["Priority", "Day", "Evidence"],
                       filled ? ["Next title", "Tue", "Shortlist of three"] : ["", "", ""],
                       filled ? ["Venue", "Thu", "Confirmed room"] : ["", "", ""]])
            plan.section("First steps", filled ? ["○ Ask for one book suggestion per person", "○ Check room availability"] :
                ["○ Start the first priority", "○ Remove one obstacle to the second priority"])
            return plan.build()
        case "reading-log":
            var plan = Self("Reading Log")
            plan.section("Source and summary", filled ? [
                "Field notebook · The estuary walk · pages 12–18",
                "The narrator measures the tide by what disappears from view."
            ] : ["Title · author · chapter or pages", "Explain the central idea in two sentences."])
            plan.section("Key quotes", ["Record a passage with the page you can return to."])
            plan.grid([["Page", "Passage", "My reading"],
                       filled ? ["14", "The sea put away the steps.", "The tide becomes a housekeeper."] : ["", "", ""],
                       filled ? ["17", "At noon we borrowed the shore.", "The foothold is temporary."] : ["", "", ""]])
            plan.section("Questions", filled ? [
                "Does the narrator feel safer when the tide comes in?",
                "○ Compare the final scene with the opening walk"
            ] : ["Which detail challenges your first reading?", "○ Find a second passage to test your interpretation"])
            return plan.build()
        case "daily-plan":
            var plan = Self("Daily Plan")
            plan.section("One outcome", [filled ? "Send the edited field guide to the printer by four." :
                "Which result would make today worthwhile?"])
            plan.section("Time blocks", ["Set aside space for interruptions."])
            plan.grid([["When", "Focus", "Finish line"],
                       filled ? ["09:00", "Proofread", "Mark corrections"] : ["", "", ""],
                       filled ? ["11:30", "Review photos", "Confirm credits"] : ["", "", ""],
                       filled ? ["15:00", "Final proof", "Send PDF"] : ["", "", ""]])
            plan.section("Two actions", filled ? ["○ Check the map legend", "○ Confirm the delivery address"] :
                ["○ Take the first step", "○ Confirm the handoff"])
            plan.section("Close the day", [filled ? "Proof sent. Check for delivery confirmation tomorrow." :
                "What is done, and what needs a new time?"])
            return plan.build()
        case "project-tracker":
            var plan = Self("Project Tracker")
            plan.section("Outcome", [filled ? "Open a neighborhood tool library with thirty cataloged items." :
                "What will be delivered, to whom and by when?"])
            plan.section("Milestones", ["Update the state and next dependency after every review."])
            plan.grid([["Milestone", "Owner", "State", "Blocked by"],
                       filled ? ["Inventory", "Ash", "Done", ""] : ["", "", "", ""],
                       filled ? ["Labels", "Fern", "Active", "Printer"] : ["", "", "", ""],
                       filled ? ["Opening", "Dev", "Waiting", "Labels"] : ["", "", "", ""]])
            plan.section("Sign-off", filled ? ["○ Test a checkout with one volunteer", "○ Confirm the returns desk is staffed"] :
                ["○ Test the finished work with its recipient", "○ Record acceptance and the next owner"])
            return plan.build()
        case "trip-planner":
            var plan = Self("Trip Planner")
            plan.section("Route", [filled ? "Two days on the coast by rail · Friday to Saturday" :
                "Destination · departure · return · travelers"])
            plan.section("Connections", ["Include local times and a backup for tight connections."])
            plan.grid([["When", "Route", "Alternative"],
                       filled ? ["Fri 08:10", "Train to harbor", "09:20 train"] : ["", "", ""],
                       filled ? ["Fri 10:00", "Lighthouse path", "Maritime museum if wet"] : ["", "", ""],
                       filled ? ["Sat 16:40", "Return train", "18:00 coach"] : ["", "", ""]])
            plan.section("Before leaving", filled ? ["○ Save rail tickets offline", "○ Pack a rain shell", "○ Confirm the return platform"] :
                ["○ Save tickets and directions offline", "○ Pack for the forecast", "○ Check the return connection"])
            return plan.build()
        case "portfolio":
            var plan = Self("Portfolio")
            plan.section("Brief", [filled ? "Make the library entrance easier to find from the bus stop." :
                "Who needed help and what was your role?"])
            plan.section("Work samples", ["Add an image beneath each decision you want to explain."])
            plan.grid([["Artifact", "Decision", "Evidence"],
                       filled ? ["Site plan", "Move sign west", "Bus stop sightline"] : ["", "", ""],
                       filled ? ["Lettering", "Raise contrast", "Dusk photo test"] : ["", "", ""]])
            plan.section("Outcome", filled ? ["Four of five first-time visitors found the entrance without asking.",
                "○ Add a before and after photo with permission"] :
                ["Describe the result and the next improvement.", "○ Verify credits and image permissions"])
            return plan.build()
        case "household-list":
            var plan = Self("Household List")
            plan.section("Supplies", ["Check what is on hand before buying more."])
            plan.grid([["Item", "On hand", "Buy", "Who"],
                       filled ? ["Oats", "1 jar", "1 bag", "Sam"] : ["", "", "", ""],
                       filled ? ["Soap", "2 bars", "None", "Sam"] : ["", "", "", ""],
                       filled ? ["Tea", "4 bags", "1 box", "Jo"] : ["", "", "", ""]])
            plan.section("Errands", filled ? ["○ Bring the refill jars", "○ Collect the repaired kettle"] :
                ["○ Check reusable containers", "○ Confirm who will make each stop"])
            plan.section("Restock", [filled ? "Move the tea tin to the front of the shelf." :
                "Which item should be checked first next time?"])
            return plan.build()
        case "personal-journal":
            var plan = Self("Personal Journal")
            plan.section("A moment", filled ? ["Near the footbridge at dusk", "A heron stood still beside the bicycles. I stopped too."] :
                ["Day and place", "What detail would you like to remember?"])
            plan.section("What changed", filled ? ["I had been rushing all afternoon. Five quiet minutes made the walk feel longer."] :
                ["How did you feel before and after?", "Add a sketch, a photo or one line of dialogue."])
            plan.section("Tomorrow", [filled ? "Leave early enough to walk home by the water." :
                "Write a small intention for your future self."])
            return plan.build()
        default: return nil
        }
    }
}

enum TextTemplatePreset: String, CaseIterable {
    case lab = "Lab Report"
    case revision = "Revision Schedule"
    case expenses = "Expense Tracker"

    static func labReport(filled: Bool) -> VeritasDocument {
        var draft = DocsTemplateBuilder(Self.lab.rawValue)
        draft.section("Question and prediction", filled ? [
            "How does pendulum length affect the time for one swing?",
            "A longer pendulum should take more time to complete a swing."
        ] : ["What will you change and measure?", "What do you expect, and why?"])
        draft.section("Method", filled ? [
            "1. Measure from the pivot to the center of the bob.",
            "2. Release from the same small angle each time. Keep the bob and timing method fixed.",
            "3. Time ten complete swings at each length. Divide the time by ten."
        ] : ["1. List equipment and record the starting conditions.",
             "2. Describe what changes and what stays fixed.",
             "3. Define a trial and how you will repeat it."])
        draft.section("Results", [filled ? "Illustrative readings for ten swings" : "Add the measured quantities and units to the column headings."])
        if filled {
            draft.grid([["Length (cm)", "10 swings (s)", "Period (s)"],
                        ["25", "10.0", "=B2/10"], ["50", "14.2", "=B3/10"], ["100", "20.1", "=B4/10"]])
        } else {
            draft.grid([["Trial", "Input (unit)", "Result (unit)"], ["1", "", ""], ["2", "", ""], ["3", "", ""]])
        }
        draft.section("Evidence and limits", filled ? [
            "The period rose from 1.00 s to 2.01 s as length increased from 25 cm to 100 cm.",
            "Starting the stopwatch by hand adds uncertainty. Repeat each length three times."
        ] : ["Compare two measurements. Attach a graph or a photo here.", "Which limitation most affects your conclusion?"])
        draft.section("Conclusion", [filled ?
            "The results support the prediction. Quadrupling the length roughly doubled the period in these trials." :
            "Answer the question using the evidence. What would you test next?"])
        return draft.build()
    }

    static func revisionWeek(filled: Bool, start: TextNoteDay = TextNoteDay(Date())) -> VeritasDocument {
        var draft = DocsTemplateBuilder(Self.revision.rawValue)
        draft.section("Target", filled ? [
            "Explain how a graph changes when a coefficient changes. Solve eight of ten questions without notes."
        ] : ["What can you demonstrate by the end of the week?", "Topic · assessment date · target score"])
        draft.section("Seven-day plan", [filled ? "Illustrative week beginning \(start.key)" :
            "Enter a date for each study session. These dates are editable text."])
        let sessions = [
            ("Linear graphs", "Sketch two slopes", "2 graphs"),
            ("Intercepts", "Explain the sign", "3 examples"),
            ("Quadratics", "Find the roots", "5 questions"),
            ("Mixed review", "Draw from memory", "6 minutes"),
            ("Corrections", "Redo missed items", "2 retries"),
            ("Practice test", "Work without notes", "8 of 10"),
            ("Reflection", "Explain one error", "1 new prompt")
        ]
        var grid = [["Date", "Topic", "Recall", "Checkpoint"]]
        for (offset, session) in sessions.enumerated() {
            let day = start.adding(days: offset)?.key ?? ""
            grid.append(filled ? [day, session.0, session.1, session.2] : ["", "", "", ""])
        }
        draft.grid(grid)
        draft.section("Recall without notes", [
            filled ? "How does replacing x with x − 3 move the graph?" : "What question will you answer from memory?",
            "○ Write a first answer before opening the source",
            "○ Mark the first gap and explain the correction",
            "○ Repeat the missed question the next day"
        ])
        draft.section("Review", filled ? [
            "Practice score 8/10. I mixed up two horizontal shifts.",
            "Next session · Sketch both signs before checking the answer."
        ] : ["Score and evidence", "What changed after the second attempt?", "Next session · date and focus"])
        return draft.build()
    }

    /// The modern gallery has room for a budget comparison. Keep the saved
    /// Daily and Classic two-column preset and its original B5 total intact.
    static func expenseReview(filled: Bool) -> VeritasDocument {
        var draft = DocsTemplateBuilder(Self.expenses.rawValue)
        draft.section("Budget period", [filled ? "Weekend trip · Friday to Sunday · USD" :
            "Name the period and currency. Use one currency for the whole grid."])
        draft.section("Plan and spending", [
            "Enter a category, planned amount and actual cost. A negative balance marks an overrun."
        ])
        draft.grid([
            ["Category", "Planned", "Actual", "Balance"],
            [filled ? "Train" : "", filled ? "80" : "", filled ? "72" : "", "=B2-C2"],
            [filled ? "Meals" : "", filled ? "60" : "", filled ? "68" : "", "=B3-C3"],
            [filled ? "Entry fees" : "", filled ? "40" : "", filled ? "30" : "", "=B4-C4"],
            ["Total", "=SUM(B2:B4)", "=SUM(C2:C4)", "=B5-C5"]
        ])
        draft.section("Close the period", filled ? [
            "Meals ran over by 8. Train and entry savings left 10 overall.",
            "Next time move 8 from transport to meals before booking."
        ] : ["Which category changed the most?", "Record the adjustment for next time."])
        return draft.build()
    }

    var document: VeritasDocument {
        let lines: [String]
        switch self {
        case .lab: return Self.labReport(filled: false)
        case .revision: return Self.revisionWeek(filled: false)
        case .expenses: lines = ["Expense Tracker", "Expenses"]
        }
        var source = VeritasDocument(title: rawValue, layoutMode: .textDocument,
                                     richBodyPlainText: lines.joined(separator: "\n"))
        source.textBlocks = [TextBlock(kind: .section)] + lines.dropFirst().map { _ in TextBlock(depth: 1) }
        if self == .expenses {
            var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 300, height: 168),
                                           rows: 5, columns: 2, placement: .anchored,
                                           anchorCharIndex: lines[0].utf16.count + 1)
            table.cells[0].text = "Item"
            table.cells[1].text = "Amount"
            table.cells[8].text = "Total"
            table.cells[9].text = "=SUM(B2:B4)"
            table.cells[9].isFormula = true
            source.tables = [table]
        }
        return source
    }
}

struct TextTemplateSheet: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let currentID: UUID
    let designated: Bool
    let toggle: () throws -> Void
    let insert: (VeritasDocument) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sources: [NoteCardSummary]?
    @State private var failures = 0
    @State private var error: String?
    @State private var loading: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section("Insert at Cursor") {
                    ForEach(TextTemplatePreset.allCases, id: \.rawValue) { preset in
                        Button(preset.rawValue) {
                            do { try insert(preset.document) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                }
                Section {
                    Button(designated ? "Stop Using This Note as a Template" : "Use This Note as a Template") {
                        do { try toggle() }
                        catch { self.error = error.localizedDescription }
                    }
                    if let sources {
                        ForEach(sources) { source in
                            Button { loading = source.id } label: {
                                Label(source.title, systemImage: "doc.richtext")
                            }
                        }
                        if failures > 0 { Text("Some Text Notes could not be read.").foregroundStyle(.secondary) }
                    } else { ProgressView() }
                } header: { Text("My Templates") } footer: {
                    Text("Edit the source Text Note to change future copies. Inserts the rich body, tables, photos and linked Collections. Floating objects anchor at the end. Audio and paper settings stay in the source.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(loading != nil)
            .overlay { if loading != nil { ProgressView() } }
            .navigationTitle("Content Templates")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                let (cards, skipped) = await TextNoteLibrary.scan(store, summaries: summaries) { doc -> [NoteCardSummary] in
                    doc.isContentTemplate == true ? [NoteCardSummary(from: doc)] : []
                }
                sources = cards.filter { $0.id != currentID }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                failures = skipped
            }
            .task(id: loading) {
                guard let id = loading else { return }
                defer { loading = nil }
                do {
                    let template = try await TextNoteLibrary.template(id, store: store)
                    try Task.checkCancellation()
                    try insert(template)
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
