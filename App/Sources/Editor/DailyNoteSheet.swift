import SwiftUI
import DocumentModel

enum DailyNoteWorkflow {
    @MainActor static func make(day: TextNoteDay, subject: UUID?, paper: PaperThemeColor, narrow: Bool,
                                template: VeritasDocument?) throws -> VeritasDocument {
        var note = VeritasDocument(title: day.key, subjectId: subject, layoutMode: .textDocument,
                                   paperColor: paper, narrowMargins: narrow)
        note.dailyDate = day
        guard let template else { return note }
        let empty = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(""),
                                      rich: NSAttributedString(string: ""), caret: 0)
        return try TextBlockRTF.insert(template, at: empty, into: note, dark: paper.isDarkPaper, width: 516).note
    }

    static func load(_ id: UUID, day: TextNoteDay, store: VeritasLibraryStore) async throws -> VeritasDocument {
        try await Task.detached(priority: .userInitiated) {
            let note = try store.loadDocument(id: id)
            guard note.id == id, note.layoutMode == .textDocument,
                  note.deletedAt == nil, note.dailyDate == day else { throw TextBlockError.stale }
            return note
        }.value
    }
}

struct DailyNoteSheet: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let subject: UUID?
    let paper: PaperThemeColor
    let narrow: Bool
    let canCreate: Bool
    let open: (VeritasDocument, Bool) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DocsDailyPlan.preference) private var defaultTemplate = ""
    @Environment(\.docsFolderSource) private var source
    @State private var day: TextNoteDay
    @State private var templates: [NoteCardSummary]?
    @State private var skipped = 0
    @State private var choosing = false
    @State private var request: Request?
    @State private var failure: String?

    private enum Request: Equatable {
        case existing(UUID), blank, preferred(String), preset(TextTemplatePreset), custom(UUID)
    }

    init(store: VeritasLibraryStore, summaries: [NoteCardSummary], subject: UUID?, paper: PaperThemeColor,
         narrow: Bool, current: TextNoteDay?, canCreate: Bool,
         open: @escaping (VeritasDocument, Bool) throws -> Void) {
        self.store = store
        self.summaries = summaries
        self.subject = subject
        self.paper = paper
        self.narrow = narrow
        self.canCreate = canCreate
        self.open = open
        _day = State(initialValue: current ?? TextNoteDay(Date()))
    }

    var body: some View {
        let index = DailyNoteIndex(summaries)
        let folders = DocsFolders(source, notes: summaries)
        NavigationStack {
            List {
                Section {
                    DatePicker("Date", selection: Binding(get: { day.date() ?? Date() },
                                                          set: { day = TextNoteDay($0) }),
                               displayedComponents: .date)
                    HStack {
                        Button("Previous", systemImage: "chevron.left") {
                            if let previous = index.previous(day) { day = previous }
                        }
                        .disabled(index.previous(day) == nil)
                        .accessibilityLabel("Previous daily note")
                        Spacer()
                        Button("Today") { day = TextNoteDay(Date()) }
                        Spacer()
                        Button("Next", systemImage: "chevron.right") {
                            if let next = index.next(day) { day = next }
                        }
                        .disabled(index.next(day) == nil)
                        .accessibilityLabel("Next daily note")
                    }
                    .buttonStyle(.borderless)
                }
                Section(day.key) {
                    if let matches = index.entries[day] {
                        ForEach(matches) { card in
                            Button { request = .existing(card.id) } label: {
                                VStack(alignment: .leading) {
                                    Label("Open \(card.title)", systemImage: "doc.text")
                                    Text(DocsDailyPlan.label(card, folders: folders))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else if canCreate {
                        if !defaultTemplate.isEmpty {
                            Button("Create with Default Template", systemImage: "doc.badge.plus") {
                                request = .preferred(defaultTemplate)
                            }
                        }
                        Button("Create Blank Note", systemImage: "plus") { request = .blank }
                        DisclosureGroup("Create from Template", isExpanded: $choosing) {
                            ForEach(TextTemplatePreset.allCases, id: \.rawValue) { preset in
                                Button(preset.rawValue) { request = .preset(preset) }
                            }
                            if let templates {
                                ForEach(templates) { card in
                                    Button(card.title) { request = .custom(card.id) }
                                }
                                if skipped > 0 { Text("Some templates could not be read.") }
                            } else { ProgressView() }
                        }
                    } else {
                        Text("No daily note. Leave Reading to create one.")
                    }
                }
                if canCreate {
                    DocsDailyDefaults(templates: templates)
                    if templates == nil {
                        Button("Load Saved Templates") { choosing = true }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                if !index.days.isEmpty {
                    Section("All Daily Notes") {
                        ForEach(index.days.reversed(), id: \.self) { date in
                            ForEach(index.entries[date] ?? []) { card in
                                Button {
                                    day = date
                                    request = .existing(card.id)
                                } label: {
                                    HStack {
                                        Text(date.key)
                                        if (index.entries[date]?.count ?? 0) > 1 {
                                            Text(DocsDailyPlan.label(card, folders: folders))
                                                .foregroundStyle(.secondary).lineLimit(3)
                                        } else if card.title != date.key {
                                            Text(card.title).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        if date == day { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .disabled(request != nil)
            .overlay { if request != nil { ProgressView() } }
            .navigationTitle(DocsStrings.label("Daily Notes"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: day) { _, _ in failure = nil }
            .task(id: choosing) {
                guard choosing, templates == nil else { return }
                let result = await TextNoteLibrary.scan(store, summaries: summaries) { doc -> [NoteCardSummary] in
                    doc.isContentTemplate == true ? [NoteCardSummary(from: doc)] : []
                }
                guard !Task.isCancelled else { return }
                templates = result.0.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                skipped = result.1
            }
            .task(id: request) {
                guard let request else { return }
                defer { self.request = nil }
                do { try await resolve(request, date: day) }
                catch is CancellationError { }
                catch { failure = error.localizedDescription }
            }
        }
    }

    @MainActor private func resolve(_ action: Request, date: TextNoteDay) async throws {
        let note: VeritasDocument
        let creating: Bool
        if case .existing(let id) = action {
            creating = false
            note = try await DailyNoteWorkflow.load(id, day: date, store: store)
        } else {
            guard canCreate else { throw TextBlockError.stale }
            creating = true
            let source: VeritasDocument?
            switch action {
            case .blank: source = nil
            case .preferred(let key): source = try await DocsDailyPlan.template(key, store: store)
            case .preset(let preset): source = preset.document
            case .custom(let id): source = try await TextNoteLibrary.template(id, store: store)
            case .existing: throw TextBlockError.stale
            }
            try Task.checkCancellation()
            note = try DailyNoteWorkflow.make(day: date, subject: subject, paper: paper, narrow: narrow, template: source)
        }
        try Task.checkCancellation()
        guard request == action, day == date else { throw TextBlockError.stale }
        guard DailyNoteIndex(summaries).accepts(note, creating: creating) else { throw DocsPlanningError.changed }
        try open(note, creating)
        dismiss()
    }
}
