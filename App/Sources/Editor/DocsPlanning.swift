import SwiftUI
import DocumentModel

enum DocsDayLink {
    static func url(_ day: TextNoteDay) -> URL {
        URL(string: "veritas-day://daily/" + day.key)!
    }

    static func day(_ url: URL) -> TextNoteDay? {
        guard url.scheme == "veritas-day", let data = try? JSONEncoder().encode(url.lastPathComponent),
              let day = try? JSONDecoder().decode(TextNoteDay.self, from: data),
              self.url(day) == url else { return nil }
        return day
    }

    static func command(_ date: Date) -> TextDocFormatCommand {
        .insertLink(text: date.formatted(date: .abbreviated, time: .omitted), url: url(TextNoteDay(date)))
    }
}

enum DocsPlanningError: LocalizedError {
    case choose, template, peer, link, image, changed
    var errorDescription: String? {
        switch self {
        case .choose: return "Choose the exact Daily Note for this date."
        case .template: return "The default template is unavailable. Choose Blank or change the default in Daily Notes."
        case .peer: return "This Doc is open in the other pane. Use Quick Entry there or choose another destination."
        case .link: return "Enter a complete http or https address."
        case .image: return "Choose a readable image."
        case .changed: return "The destination changed. Check the destination and try again."
        }
    }
}

enum DocsDailyPlan {
    static let preference = "veritas.docs.daily.defaultTemplate"
    static func choice(_ day: TextNoteDay, id: UUID?, in index: DailyNoteIndex) throws -> NoteCardSummary? {
        let matches = index.entries[day] ?? []
        if let id {
            guard let selected = matches.first(where: { $0.id == id }) else { throw DocsPlanningError.changed }
            return selected
        }
        guard matches.isEmpty else { throw DocsPlanningError.choose }
        return nil
    }

    static func template(_ key: String, store: VeritasLibraryStore) async throws -> VeritasDocument? {
        if key.isEmpty { return nil }
        if let preset = TextTemplatePreset(rawValue: key) { return preset.document }
        guard let id = UUID(uuidString: key) else { throw DocsPlanningError.template }
        do { return try await TextNoteLibrary.template(id, store: store) }
        catch { throw DocsPlanningError.template }
    }

    static func label(_ card: NoteCardSummary, folders: DocsFolders) -> String {
        let stamp = card.modifiedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(card.title) · \(folders.path(card)) · \(stamp) · \(card.id.uuidString.prefix(6))"
    }
}

struct DocsPlannedTask: Identifiable, Equatable {
    let row: TextTaskRow
    let badges: [String]
    var id: String { row.id }

    static func on(_ day: TextNoteDay, rows: [TextTaskRow], zone: TimeZone = .current) -> [Self] {
        var seen = Set<String>()
        return rows.compactMap { row -> Self? in
            guard !row.completed, seen.insert(row.id).inserted else { return nil }
            var badges = [String]()
            if row.dailyDate == day { badges.append("Daily") }
            for (label, date) in [("Scheduled", row.details.scheduled), ("Due", row.details.due),
                                  ("Reminder", row.details.reminder)] {
                if let date, TextNoteDay(date, zone: zone) == day { badges.append(label) }
            }
            return badges.isEmpty ? nil : Self(row: row, badges: badges)
        }
    }

    static func ordered(on day: TextNoteDay, rows: [TextTaskRow], zone: TimeZone = .current) -> [Self] {
        on(day, rows: rows, zone: zone).sorted { lhs, rhs in
            let titleOrder = lhs.row.title.localizedStandardCompare(rhs.row.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            let noteOrder = lhs.row.noteTitle.localizedStandardCompare(rhs.row.noteTitle)
            if noteOrder != .orderedSame { return noteOrder == .orderedAscending }
            if lhs.row.noteID != rhs.row.noteID { return lhs.row.noteID.uuidString < rhs.row.noteID.uuidString }
            return lhs.row.ordinal < rhs.row.ordinal
        }
    }
}

/// The cache lives for one Calendar presentation. Only reuse successful reads
/// with an unchanged summary. Open panes always supply live snapshots.
struct DocsTaskScan {
    struct Entry {
        let card: NoteCardSummary
        let rows: [TextTaskRow]
        let mounted: Bool
    }
    var entries = [UUID: Entry]()
    var failed = 0
    var reads = 0
    var elapsed: TimeInterval = 0

    static func scan(_ cards: [NoteCardSummary], previous: Self, live: [UUID: VeritasDocument],
                     load: (UUID) throws -> VeritasDocument) throws -> Self {
        let started = ProcessInfo.processInfo.systemUptime
        var result = Self()
        for card in NoteCardSummary.latestByID(cards).values where card.deletedAt == nil && card.isTextDocument {
            try Task.checkCancellation()
            if let cached = previous.entries[card.id], cached.card == card, !cached.mounted, live[card.id] == nil {
                result.entries[card.id] = cached
                continue
            }
            do {
                let note: VeritasDocument
                if let open = live[card.id] { note = open }
                else { result.reads += 1; note = try load(card.id) }
                guard note.id == card.id, note.deletedAt == nil, note.layoutMode == .textDocument else {
                    throw DocsPlanningError.changed
                }
                result.entries[card.id] = Entry(card: card, rows: TextTaskRow.rows(in: note), mounted: live[card.id] != nil)
            } catch is CancellationError { throw CancellationError() }
            catch { result.failed += 1 }
        }
        result.elapsed = ProcessInfo.processInfo.systemUptime - started
        return result
    }
}

struct DocsDailyDefaults: View {
    let templates: [NoteCardSummary]?
    @AppStorage(DocsDailyPlan.preference) private var key = ""

    var body: some View {
        Section("Default for new Daily Notes") {
            Picker("Template", selection: $key) {
                Text("Blank").tag("")
                ForEach(TextTemplatePreset.allCases, id: \.rawValue) { preset in
                    Text(preset.rawValue).tag(preset.rawValue)
                }
                ForEach(templates ?? []) { card in Text(card.title).tag(card.id.uuidString) }
                if !key.isEmpty, TextTemplatePreset(rawValue: key) == nil,
                   templates?.contains(where: { $0.id.uuidString == key }) != true {
                    Text(templates == nil ? "Load saved templates below" : "Missing template").tag(key)
                }
            }
        }
    }
}
