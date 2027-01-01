import SwiftUI
import PhotosUI
import DocumentModel

struct DocsQuickEntry: View {
    let folders: DocsFolders
    let store: VeritasLibraryStore
    let current: UUID
    let currentPages: () -> [DocsQuickRow]
    let save: (DocsCaptureTarget, DocsCapture, VeritasDocument?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DocsDailyPlan.preference) private var template = ""
    @State private var owner: UUID
    @State private var page: UUID?
    @State private var pages = [DocsQuickRow]()
    @State private var pagesLoadedForOwner: UUID?
    @State private var pageLoadFailed = false
    @State private var pageLoadNonce = 0
    private struct PageLoadKey: Equatable {
        let owner: UUID
        let nonce: Int
    }
    @State private var daily: Bool
    @State private var date: Date
    @State private var chosen: UUID?
    @State private var blank = false
    @State private var draft: DocsCapture
    @State private var item: PhotosPickerItem?
    @State private var failure: String?
    @State private var saving = false
    @FocusState private var typing: Bool

    init(folders: DocsFolders, store: VeritasLibraryStore, current: UUID, startPage: UUID?,
         day: TextNoteDay? = nil, currentPages: @escaping () -> [DocsQuickRow],
         save: @escaping (DocsCaptureTarget, DocsCapture, VeritasDocument?) throws -> Void) {
        self.folders = folders
        self.store = store
        self.current = current
        self.currentPages = currentPages
        self.save = save
        _owner = State(initialValue: current)
        _page = State(initialValue: startPage)
        _daily = State(initialValue: day != nil)
        _date = State(initialValue: day?.date() ?? Date())
        _draft = State(initialValue: DocsCapture(kind: day == nil ? .text : .task))
    }

    private var day: TextNoteDay { TextNoteDay(date) }
    private var matches: [NoteCardSummary] { DailyNoteIndex(folders.docs).entries[day] ?? [] }
    private var isSelectedPageMissing: Bool {
        guard !daily, let page, pagesLoadedForOwner == owner else { return false }
        return !pages.contains { row in
            if case .page(let address) = row.target { return address.blockID == page }
            return false
        }
    }
    private var ownerDescription: String {
        if daily {
            if let chosen, let card = matches.first(where: { $0.id == chosen }) {
                return "Daily Note · \(DocsDailyPlan.label(card, folders: folders))"
            }
            if matches.isEmpty {
                return "New Daily Note · \(day.key) (created on Save)"
            }
            return "Choose a Daily Note for \(day.key)"
        }
        guard let card = folders.byID[owner] else { return "Unavailable document" }
        let docLabel = "\(card.title) · \(folders.path(card))"
        if let page {
            if let row = pages.first(where: {
                if case .page(let address) = $0.target { return address.blockID == page }
                return false
            }) {
                return "\(docLabel) › \(row.title)"
            }
            return isSelectedPageMissing ? "\(docLabel) › Unavailable page" : "\(docLabel) › Selected page"
        }
        return "\(docLabel) (Root)"
    }
    private var target: DocsCaptureTarget {
        guard daily else { return .doc(owner, page) }
        return .daily(day, chosen)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Capture", selection: $draft.kind) {
                        ForEach(DocsCapture.Kind.allCases, id: \.rawValue) { kind in Text(kind.rawValue).tag(kind) }
                    }.pickerStyle(.segmented)
                    if draft.kind == .image {
                        PhotosPicker(selection: $item, matching: .images) {
                            Label(draft.photo == nil ? "Choose Photo" : "Change Photo", systemImage: "photo")
                        }
                        if let photo = draft.photo {
                            Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 180)
                        }
                    } else {
                        TextField(draft.kind == .link ? "https://" : draft.kind == .task ? "Task title" : "Write something",
                                  text: $draft.text, axis: .vertical)
                            .lineLimit(2...8).focused($typing)
                            .textInputAutocapitalization(draft.kind == .link ? .never : .sentences)
                            .autocorrectionDisabled(draft.kind == .link)
                    }
                }
                destination
                if draft.kind == .task {
                    Section(DocsStrings.label("Planning")) {
                        Picker(DocsStrings.label("Priority"), selection: $draft.details.priority) {
                            ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                                Text(p.rawValue.capitalized).tag(p)
                            }
                        }
                        dateField("Schedule", $draft.details.scheduled)
                        dateField("Deadline", $draft.details.due)
                        dateField("Reminder", $draft.details.reminder, time: true)
                        if daily && draft.details.scheduled == nil {
                            Text("Scheduled for \(day.key) unless you choose another date.").font(.caption)
                        }
                        Label("Owner: \(ownerDescription)", systemImage: daily ? "calendar" : "folder")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("Quick Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(failure == nil ? "Save" : "Retry") { saving = true }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(saving || isSelectedPageMissing || (daily && matches.count > 1 && chosen == nil) ||
                                  (draft.kind == .image ? draft.photo == nil : draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
            .interactiveDismissDisabled(saving)
            .onAppear {
                if chosen == nil && matches.count == 1 { chosen = matches[0].id }
                typing = true
            }
            .onChange(of: draft.kind) { _, kind in typing = kind != .image }
            .onChange(of: owner) { _, _ in page = nil; failure = nil }
            .onChange(of: daily) { _, _ in failure = nil }
            .onChange(of: chosen) { _, _ in failure = nil }
            .onChange(of: page) { _, _ in failure = nil }
            .onChange(of: day) { _, _ in
                chosen = matches.count == 1 ? matches[0].id : nil
                failure = nil
            }
            .onChange(of: matches.map(\.id)) { _, ids in
                if let chosen, !ids.contains(chosen) { failure = DocsPlanningError.changed.localizedDescription }
            }
            .task(id: PageLoadKey(owner: owner, nonce: pageLoadNonce)) { await loadPages() }
            .task(id: item) { await loadPhoto() }
            .task(id: saving) { await submit() }
        }
    }

    @MainActor private func loadPhoto() async {
        draft.photo = nil
        guard let item else { return }
        do {
            let data = try await item.loadTransferable(type: Data.self)
            try Task.checkCancellation()
            guard let data, let photo = UIImage(data: data) else { throw DocsPlanningError.image }
            draft.photo = photo
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    @MainActor private func submit() async {
        guard saving else { return }
        defer { saving = false }
        do {
            let request = target
            if daily { _ = try DocsDailyPlan.choice(day, id: chosen, in: DailyNoteIndex(folders.docs)) }
            var payload = draft
            if daily && payload.kind == .task && payload.details.scheduled == nil {
                payload.details.scheduled = day.date()
            }
            let key = daily && request.owner == nil && !blank ? template : ""
            let source = try await DocsDailyPlan.template(key, store: store)
            try Task.checkCancellation()
            guard target == request else { throw DocsPlanningError.changed }
            try save(request, payload, source)
            dismiss()
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private var destination: some View {
        Section("Destination") {
            Picker("Save in", selection: $daily) {
                Text("Document").tag(false)
                Text("Daily Note").tag(true)
            }.pickerStyle(.segmented)
            if daily {
                DatePicker("Day", selection: $date, displayedComponents: .date)
                if matches.isEmpty && chosen != nil {
                    Button("Destination unavailable. Choose a new Daily Note") { chosen = nil }
                } else if matches.isEmpty {
                    Label("Create Daily Note for \(day.key) on Save", systemImage: "plus.circle")
                    if !template.isEmpty { Toggle("Start blank instead of using default", isOn: $blank) }
                } else if matches.count == 1 && chosen == matches[0].id {
                    Text(DocsDailyPlan.label(matches[0], folders: folders))
                } else {
                    Picker("Daily Note", selection: $chosen) {
                        Text("Choose a note").tag(nil as UUID?)
                        ForEach(matches) { card in Text(DocsDailyPlan.label(card, folders: folders)).tag(Optional(card.id)) }
                    }
                }
            } else {
                Picker("Doc", selection: $owner) {
                    ForEach(folders.docs) { card in
                        Text("\(card.title) · \(folders.path(card)) · \(card.id.uuidString.prefix(6))").tag(card.id)
                    }
                }.pickerStyle(.navigationLink)
                Picker("Page", selection: $page) {
                    Text("Root of Doc").tag(nil as UUID?)
                    ForEach(pages) { row in
                        if case .page(let address) = row.target {
                            Text("\(row.path) › \(row.title)").tag(Optional(address.blockID))
                        }
                    }
                }.pickerStyle(.navigationLink)
                if isSelectedPageMissing {
                    Text("Selected page is unavailable. Choose Root of Doc or another page before saving.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if pageLoadFailed {
                    Button("Retry loading pages", systemImage: "arrow.clockwise") {
                        failure = nil
                        pageLoadNonce += 1
                    }
                    .font(.caption)
                    .frame(minHeight: 44)
                }
                Label(ownerDescription, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func dateField(_ label: String, _ value: Binding<Date?>, time: Bool = false) -> some View {
        Toggle(label, isOn: Binding(get: { value.wrappedValue != nil }, set: {
            value.wrappedValue = $0 ? (time ? Date().addingTimeInterval(3600) : date) : nil
        }))
        if let date = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { value.wrappedValue ?? date }, set: { value.wrappedValue = $0 }),
                       displayedComponents: time ? [.date, .hourAndMinute] : .date)
        }
    }

    @MainActor private func loadPages() async {
        pages = []
        pagesLoadedForOwner = nil
        pageLoadFailed = false
        let id = owner
        let rows: [DocsQuickRow]
        if id == current { rows = currentPages() }
        else if let card = folders.byID[id] {
            let index = await DocsQuickIndex.build(cards: [card], paths: [id: folders.path(card)], store: store, excluding: [])
            guard !Task.isCancelled, id == owner else { return }
            if index.skipped != 0 {
                pageLoadFailed = true
                failure = "Cannot load pages. Choose another Doc or retry."
            }
            rows = index.rows
        } else { return }
        pages = DocsQuickIndex.distinguish(rows.filter { if case .page = $0.target { return true }; return false })
        pagesLoadedForOwner = id
    }
}
