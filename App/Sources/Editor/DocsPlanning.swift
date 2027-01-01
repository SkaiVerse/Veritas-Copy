import SwiftUI
import UIKit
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

    static func command(_ date: Date, includeTime: Bool = false) -> TextDocFormatCommand {
        .insertLink(text: date.formatted(date: .abbreviated, time: includeTime ? .shortened : .omitted),
                    url: url(TextNoteDay(date)))
    }
}

enum DocsPlanningError: LocalizedError {
    case choose, template, peer, link, image, changed, inspectMove, attachedMove
    var errorDescription: String? {
        switch self {
        case .choose: return "Choose the exact Daily Note for this date."
        case .template: return "The default template is unavailable. Choose Blank or change the default in Daily Notes."
        case .peer: return "This Doc is open in the other pane. Use Quick Entry there or choose another destination."
        case .link: return "Enter a complete http or https address."
        case .image: return "Choose a readable image."
        case .attachedMove: return "Move attached items to another block first. Both notes are unchanged."
        case .inspectMove: return "The Daily Note may already contain this item. Check both documents before retrying."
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

enum DocsDayTaskDestination: Hashable, Identifiable {
    case inbox(UUID)
    case existingDoc(UUID)
    case existingDaily(UUID)
    case newDaily(TextNoteDay)

    var id: String {
        switch self {
        case .inbox(let id): return "inbox:\(id.uuidString)"
        case .existingDoc(let id): return "doc:\(id.uuidString)"
        case .existingDaily(let id): return "daily:\(id.uuidString)"
        case .newDaily(let day): return "new-daily:\(day.key)"
        }
    }

    var targetOwnerID: UUID? {
        switch self {
        case .inbox(let id), .existingDoc(let id), .existingDaily(let id): return id
        case .newDaily: return nil
        }
    }

    /// Template lookup is forbidden unless the user explicitly opts into creating a new Daily Note.
    var requiresTemplateLookup: Bool {
        if case .newDaily = self { return true }
        return false
    }
}

enum DocsTaskDestinationResolver {
    static func availableDocs(in summaries: [NoteCardSummary]) -> [NoteCardSummary] {
        NoteCardSummary.latestByID(summaries).values
            .filter { $0.deletedAt == nil && $0.isTextDocument && $0.dailyDate == nil }
            .sorted { lhs, rhs in
                let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    /// Prefers a single existing Daily Note for the day, otherwise an explicit non-daily Doc.
    /// Never implicitly selects a new Daily Note or the first of multiple conflicting Daily Notes.
    static func defaultDestination(
        dailyMatches: [NoteCardSummary],
        docs: [NoteCardSummary],
        preferredDocID: UUID? = nil
    ) -> DocsDayTaskDestination? {
        if dailyMatches.count == 1 { return .existingDaily(dailyMatches[0].id) }
        if let preferredDocID, docs.contains(where: { $0.id == preferredDocID }) {
            return .existingDoc(preferredDocID)
        }
        if let firstDoc = docs.first { return .existingDoc(firstDoc.id) }
        return nil
    }

    static func validate(
        _ destination: DocsDayTaskDestination,
        day: TextNoteDay,
        summaries: [NoteCardSummary], inboxID: UUID? = nil
    ) throws -> DocsCaptureTarget {
        let latest = NoteCardSummary.latestByID(summaries)
        switch destination {
        case .inbox(let id):
            guard id == inboxID, latest[id] == nil else { throw DocsPlanningError.changed }
            return .doc(id, nil)
        case .existingDoc(let id):
            guard let card = latest[id], card.deletedAt == nil, card.isTextDocument, card.dailyDate == nil else {
                throw DocsPlanningError.changed
            }
            return .doc(id, nil)
        case .existingDaily(let id):
            _ = try DocsDailyPlan.choice(day, id: id, in: DailyNoteIndex(summaries))
            return .daily(day, id)
        case .newDaily(let targetDay):
            guard targetDay == day, (DailyNoteIndex(summaries).entries[day] ?? []).isEmpty else {
                throw DocsPlanningError.changed
            }
            return .daily(day, nil)
        }
    }
}

struct DocsPlannedTask: Identifiable, Equatable {
    let row: TextTaskRow
    let badges: [String]
    var id: String { row.id }

    private static func matching(
        _ day: TextNoteDay,
        rows: [TextTaskRow],
        completed: Bool,
        zone: TimeZone
    ) -> [Self] {
        var seen = Set<String>()
        return rows.compactMap { row -> Self? in
            guard row.completed == completed, seen.insert(row.id).inserted else { return nil }
            var badges = [String]()
            if completed {
                guard let scheduled = row.details.scheduled, TextNoteDay(scheduled, zone: zone) == day else { return nil }
            }
            if row.dailyDate == day { badges.append("Daily") }
            for (label, date) in [("Scheduled", row.details.scheduled), ("Due", row.details.due),
                                  ("Reminder", row.details.reminder)] {
                if let date, TextNoteDay(date, zone: zone) == day { badges.append(label) }
            }
            return badges.isEmpty ? nil : Self(row: row, badges: badges)
        }
    }

    private static func sorted(_ items: [Self]) -> [Self] {
        items.sorted { lhs, rhs in
            let titleOrder = lhs.row.title.localizedStandardCompare(rhs.row.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            let noteOrder = lhs.row.noteTitle.localizedStandardCompare(rhs.row.noteTitle)
            if noteOrder != .orderedSame { return noteOrder == .orderedAscending }
            if lhs.row.noteID != rhs.row.noteID { return lhs.row.noteID.uuidString < rhs.row.noteID.uuidString }
            return lhs.row.ordinal < rhs.row.ordinal
        }
    }

    static func on(_ day: TextNoteDay, rows: [TextTaskRow], zone: TimeZone = .current) -> [Self] {
        matching(day, rows: rows, completed: false, zone: zone)
    }

    static func ordered(on day: TextNoteDay, rows: [TextTaskRow], zone: TimeZone = .current) -> [Self] {
        sorted(on(day, rows: rows, zone: zone))
    }

    /// Rollover is a view of earlier schedules, never an edit to a source Doc.
    static func carried(to day: TextNoteDay, rows: [TextTaskRow], now: Date = Date(),
                        calendar: Calendar = .current) -> [Self] {
        let zone = calendar.timeZone
        guard day == TextNoteDay(now, zone: zone) else { return [] }
        let earlier = TextTaskRow.select(rows, filter: .rollover, order: .scheduled, now: now, calendar: calendar)
        var seen = Set(on(day, rows: earlier, zone: zone).map(\.id))
        return earlier.compactMap { row in
            guard seen.insert(row.id).inserted, let original = row.details.scheduled else { return nil }
            return Self(row: row, badges: ["Scheduled \(TextNoteDay(original, zone: zone).key)"])
        }
    }

    /// Owner Test 25 uses scheduled civil day. No completion timestamp is inferred.
    static func completed(on day: TextNoteDay, rows: [TextTaskRow], zone: TimeZone = .current) -> [Self] {
        sorted(matching(day, rows: rows, completed: true, zone: zone))
    }

    /// Unscheduled completed tasks stay recoverable from the Completed destination alongside dated ones.
    static func allCompleted(rows: [TextTaskRow]) -> [Self] {
        var seen = Set<String>()
        let items = rows.compactMap { row -> Self? in
            guard row.completed, seen.insert(row.id).inserted else { return nil }
            var badges = [String]()
            if let day = row.dailyDate { badges.append("Daily \(day.key)") }
            if row.details.scheduled != nil { badges.append("Scheduled") }
            if row.details.due != nil { badges.append("Due") }
            if row.details.reminder != nil { badges.append("Reminder") }
            return Self(row: row, badges: badges.isEmpty ? ["Unscheduled"] : badges)
        }
        return sorted(items)
    }
}

enum DocsTaskTiming {
    enum Field: String, CaseIterable { case schedule = "Schedule", deadline = "Deadline", reminder = "Remind Me" }

    static func initialDate(for field: Field, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        field == .reminder ? now.addingTimeInterval(3600) : date(now, for: field, calendar: calendar)
    }

    static func date(_ day: Date, for field: Field, calendar: Calendar = .current) -> Date? {
        if field == .reminder { return day }
        if field == .deadline {
            return calendar.dateInterval(of: .day, for: day)?.end.addingTimeInterval(-1)
        }
        return TextNoteDay(day, zone: calendar.timeZone).date(in: calendar.timeZone)
    }

    static func nextWeek(from now: Date, calendar: Calendar = .current) -> Date? {
        calendar.dateInterval(of: .weekOfYear, for: now)?.end
    }

    static func assigning(_ value: Date?, to field: Field, in original: TextBlockTask) -> TextBlockTask {
        var details = original
        switch field {
        case .schedule: details.scheduled = value
        case .deadline: details.due = value
        case .reminder: details.reminder = value
        }
        return details.atStoragePrecision
    }
}

/// Calendar uses local civil dates. A skipped date never becomes a duplicate neighbour.
struct DocsCalendarWeek {
    let days: [TextNoteDay]
    private(set) var pending = [TextNoteDay: [TextTaskRow]]()
    private(set) var completed = [TextNoteDay: [TextTaskRow]]()

    static func calendar(startingOn weekday: Int, system: Calendar = .current) -> Calendar {
        guard (1...7).contains(weekday) else { return system }
        var result = system
        result.firstWeekday = weekday
        return result
    }

    // Compute the seven nominal weekday slots independently of offset jumps.
    // Local dates that never occurred leave a gap rather than borrowing a day
    // from the next week. Task instants still use the caller's actual zone.
    private static func civilDays(containing day: TextNoteDay, in local: Calendar) -> [TextNoteDay] {
        guard day.date(in: local.timeZone) != nil, let zone = TimeZone(secondsFromGMT: 0),
              let anchor = day.date(in: zone) else { return [] }
        var calendar = local
        calendar.timeZone = zone
        guard let week = calendar.dateInterval(of: .weekOfYear, for: anchor) else { return [] }
        var cursor = TextNoteDay(week.start, zone: zone)
        var visible = [TextNoteDay]()
        for _ in 0..<7 {
            if cursor.date(in: local.timeZone) != nil { visible.append(cursor) }
            guard let next = cursor.adding(days: 1, zone: zone), next > cursor else { break }
            cursor = next
        }
        return visible
    }

    init(containing day: TextNoteDay, rows: [TextTaskRow], calendar: Calendar = .current) {
        let zone = calendar.timeZone
        days = Self.civilDays(containing: day, in: calendar)
        let keys = Set(days)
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
    }
}

struct DocsTaskSession: Identifiable {
    let id = UUID()
    let row: TextTaskRow
    let snapshot: TextBlockSnapshot

    @MainActor
    init(row: TextTaskRow, source: VeritasDocument) throws {
        self.row = row
        var current = source
        let address = try DocsTaskWorkspace.locate(row, in: &current)
        let body = try DocsCapture.snapshot(current)
        guard let i = body.index.blocks.firstIndex(where: { $0.id == address.blockID }) else {
            throw TextBlockError.stale
        }
        snapshot = TextBlockSnapshot(noteID: source.id, index: body.index, rich: body.rich,
                                     caret: body.index.starts[i])
    }

    @MainActor
    func applying(_ draft: TextTaskDraft, remove: Bool, to source: VeritasDocument) throws -> VeritasDocument {
        // Read the current attributed body again to retain unrelated formatting and attachments.
        let current = try Self(row: row, source: source)
        guard current.snapshot.titles[current.snapshot.caret] == snapshot.titles[snapshot.caret] else {
            throw TextBlockError.stale
        }
        var next = draft
        next.details = next.details.atStoragePrecision
        return try next.applying(to: source, snapshot: current.snapshot, remove: remove)
    }
}

extension TextBlockTask {
    /// Match ISO 8601 storage so the next immediate action resolves the same task.
    var atStoragePrecision: Self {
        func seconds(_ date: Date) -> Date { Date(timeIntervalSince1970: floor(date.timeIntervalSince1970)) }
        return Self(priority: priority, scheduled: scheduled.map(seconds),
                    due: due.map(seconds), reminder: reminder.map(seconds))
    }
}

/// The workspace stages these in source-then-destination order before publishing either one.
struct DocsTaskTransfer {
    let row: TextTaskRow
    let destination: DocsTaskGroup
    private let inboxID: UUID?
    private var block: TextBlock?
    private var rich: NSAttributedString?

    init(row: TextTaskRow, destination: DocsTaskGroup, inboxID: UUID? = nil) {
        self.row = row
        self.destination = destination
        self.inboxID = inboxID
    }

    @MainActor
    mutating func stage(_ note: VeritasDocument) throws -> VeritasDocument {
        guard row.noteID != destination.id else { throw TextBlockError.invalidDestination }
        if note.id == row.noteID {
            var current = note
            let address = try DocsTaskWorkspace.locate(row, in: &current)
            let body = try DocsCapture.snapshot(current)
            let extracted = try DocsTaskMutation.extractBlock(blockID: address.blockID, from: current, snapshot: body)
            block = body.index.blocks[row.ordinal]
            rich = extracted.richContent
            return extracted.sourceAfterRemoval
        }
        guard note.id == destination.id, note.dailyDate == destination.day, let block, let rich else {
            throw DocsPlanningError.changed
        }
        // Only use the confirmed private owner identity. A Doc can also be titled Inbox.
        let placement: DocsTaskMutation.MovePlacement
        if note.id == inboxID { placement = .inbox }
        else if row.noteID == inboxID { placement = .first }
        else { placement = .last }
        let result = try DocsTaskMutation.appendingMovedItem(title: row.title, taskDetails: row.details,
                                                            completed: row.completed, isTask: true,
                                                            richContent: rich, moving: block,
                                                            placement: placement, to: note)
        guard let moved = try TextTaskRow.checkedRows(in: result).first(where: { $0.blockID == block.id }),
              moved.title == row.title, moved.completed == row.completed, moved.details == row.details,
              moved.completion == row.completion, moved.pageID == nil,
              placement != .first || moved.ordinal == 0 else {
            throw TextBlockError.cannotSave
        }
        return result
    }
}

/// An operation on the Library Tasks sheet must never act on a live pane or
/// resolve an obsolete checkbox by its title. The caller owns the Library binding.
@MainActor
enum DocsTaskWorkspace {
    static func edit(owners: [UUID], cards: [NoteCardSummary], store: VeritasLibraryStore,
                     creating: VeritasDocument? = nil, inboxID: UUID? = nil,
                     didPublishInbox: (ManagedTaskInbox) -> Void = { _ in },
                     apply: (VeritasDocument) throws -> VeritasDocument) throws -> [VeritasDocument] {
        let baseline = try store.taskEditSnapshot(for: owners, creating: creating?.id, inboxID: inboxID)
        var catalog = baseline.manifest
        let displayed = Dictionary(grouping: cards, by: \.id)
        var edits = [UUID: VeritasDocument]()
        for id in owners {
            let source: VeritasDocument
            if id == inboxID {
                guard displayed[id] == nil else { throw TextBlockError.stale }
                source = catalog.taskInbox?.owner ?? VeritasDocument(id: id, title: "Inbox", layoutMode: .textDocument)
            } else if let creating, creating.id == id {
                guard displayed[id] == nil, creating.dailyDate == nil,
                      !creating.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TextBlockError.stale
                }
                source = creating
            } else {
                guard let visible = displayed[id], visible.count == 1, let card = visible.first,
                      card.deletedAt == nil, card.isTextDocument,
                      let index = catalog.summaries.firstIndex(where: { $0.id == id }) else {
                    throw TextBlockError.stale
                }
                // Disk stores ISO 8601 dates at second precision. Preserve the original
                // in-memory timestamps for unrelated cards.
                var comparable = card
                comparable.modifiedAt = Date(timeIntervalSince1970: floor(card.modifiedAt.timeIntervalSince1970))
                comparable.createdAt = Date(timeIntervalSince1970: floor(card.createdAt.timeIntervalSince1970))
                guard comparable == catalog.summaries[index] else { throw TextBlockError.stale }
                source = try store.loadDocument(id: id)
            }
            guard source.id == id, source.layoutMode == .textDocument, source.deletedAt == nil,
                  source.isContentTemplate != true, source.isPrivateDocBoard != true else {
                throw TextBlockError.stale
            }
            var changed = try apply(source)
            guard changed.id == id, changed.layoutMode == .textDocument, changed.deletedAt == nil,
                  changed.isContentTemplate != true, changed.isPrivateDocBoard != true else {
                throw TextBlockError.stale
            }
            changed.modifiedAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            if id == inboxID {
                if let previous = catalog.taskInbox {
                    catalog.taskInbox = try previous.replacing(with: changed)
                } else {
                    catalog.taskInbox = try ManagedTaskInbox(owner: changed)
                }
            } else if id == creating?.id {
                guard try !TextTaskRow.checkedRows(in: changed).isEmpty else { throw TextBlockError.cannotSave }
                catalog.summaries.insert(NoteCardSummary(from: changed), at: 0)
            } else if let index = catalog.summaries.firstIndex(where: { $0.id == id }) {
                catalog.summaries[index].modifiedAt = changed.modifiedAt
            } else { throw TextBlockError.stale }
            edits[id] = changed
        }
        try publishDocuments(owners.filter { $0 != inboxID }, store: store, catalog: catalog,
                             baseline: baseline, edits: edits)
        if let inbox = catalog.taskInbox, inbox.owner.id == inboxID { didPublishInbox(inbox) }
        return owners.compactMap { edits[$0] }
    }

    private static func publishDocuments(_ owners: [UUID], store: VeritasLibraryStore,
                                         catalog: VeritasLibraryStore.LibraryManifest,
                                         baseline: VeritasLibraryStore.RestoreSnapshot,
                                         edits: [UUID: VeritasDocument]) throws {
        try store.publishRestoredNotes(owners, manifest: catalog, expected: baseline) { id in
            guard let note = edits[id] else { throw TextBlockError.stale }
            return note
        }
    }

    static func duplicate(_ row: TextTaskRow, in source: VeritasDocument) throws -> VeritasDocument {
        var note = source
        let address = try locate(row, in: &note)
        let body = try DocsCapture.snapshot(note)
        let block = body.index.blocks[row.ordinal]
        guard block.kind == .paragraph, block.content == nil,
              note.docsFiles?.contains(where: { $0.blockID == address.blockID }) != true,
              note.docsSketches?.contains(where: { $0.blockID == address.blockID }) != true,
              note.docsLinkCards?.contains(where: { $0.blockID == address.blockID }) != true else {
            throw TextBlockError.invalidSelection
        }
        let plan = try TextBlockPlan(body.index, selected: [address.blockID], action: .duplicate)
        let color = note.paperColor.isDarkPaper ? UIColor(white: 0.93, alpha: 1) : UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)
        let result = try TextBlockRTF.applying(plan, rich: body.rich, to: note, foreground: color)
        guard let copy = try TextTaskRow.checkedRows(in: result).first(where: { $0.blockID == plan.destinationID }),
              copy.blockID != address.blockID, copy.pageID == row.pageID, copy.details == TextBlockTask(),
              copy.title == row.title, copy.completed == row.completed, copy.completion == nil else {
            throw TextBlockError.cannotSave
        }
        return result
    }

    /// Only change schedule metadata. Leave rich runs, attachments and legacy markers untouched.
    static func reschedule(_ rows: [TextTaskRow], to day: TextNoteDay,
                           in source: VeritasDocument) throws -> VeritasDocument {
        let current = try TextTaskRow.checkedRows(in: source)
        let byOrdinal = Dictionary(uniqueKeysWithValues: current.map { ($0.ordinal, $0) })
        guard let date = day.date(), !rows.isEmpty, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ !$0.completed && byOrdinal[$0.ordinal] == $0 }) else {
            throw TextBlockError.stale
        }
        var blocks = try DocsCapture.snapshot(source).index.blocks
        for row in rows {
            guard blocks.indices.contains(row.ordinal) else { throw TextBlockError.stale }
            var details = row.details
            details.scheduled = date
            blocks[row.ordinal].task = details
        }
        var result = source
        result.textBlocks = blocks
        return result
    }

    static func retime(_ row: TextTaskRow, details: TextBlockTask, in source: VeritasDocument) throws -> VeritasDocument {
        let session = try DocsTaskSession(row: row, source: source)
        var draft = TextTaskDraft(session.snapshot, recognizeLegacy: true)
        draft.details = details
        return try session.applying(draft, remove: false, to: source)
    }

    static func toggle(_ row: TextTaskRow, in source: VeritasDocument) throws -> VeritasDocument {
        try TextTaskDraft.setting(!row.completed, rows: [row], in: source)
    }

    static func locate(_ row: TextTaskRow, in note: inout VeritasDocument) throws -> TextBlockAddress {
        guard try TextTaskRow.checkedRows(in: note).contains(row) else { throw TextBlockError.stale }
        return try row.resolve(in: &note)
    }
}

/// Scene presentation only. No role or ordering field is written into the document.
struct DocsTaskPins {
    static let limit = 20
    private(set) var ids: [UUID] = []

    init(_ value: String) {
        for token in value.split(separator: ",") {
            if let id = UUID(uuidString: String(token)), !ids.contains(id) { ids.append(id) }
            if ids.count == Self.limit { break }
        }
    }

    var encoded: String { ids.map(\.uuidString).joined(separator: ",") }

    mutating func toggle(_ id: UUID) {
        if ids.contains(id) { ids.removeAll { $0 == id } }
        else if ids.count < Self.limit { ids.append(id) }
    }

    func ordered(_ matches: [DocsTaskGroup], includeEmptyFrom sources: [DocsTaskGroup]) -> [DocsTaskGroup] {
        let visible = Dictionary(grouping: matches, by: \.id)
        let available = Dictionary(grouping: sources, by: \.id)
        let pinned = ids.compactMap { visible[$0]?.first ?? available[$0]?.first }
        return pinned + matches.filter { !ids.contains($0.id) }
    }
}

/// Keep task order within each Doc. Equal titles and duplicate restored days are independent.
struct DocsTaskGroup: Identifiable {
    let id: UUID
    let title: String
    let day: TextNoteDay?
    let rows: [TextTaskRow]
    var isInbox = false
    var icon: String { isInbox ? "tray" : (day == nil ? "doc.text" : "calendar") }

    static func grouped(_ matches: [TextTaskRow]) -> [Self] {
        let byID = Dictionary(grouping: matches, by: \.noteID)
        var seen = Set<UUID>()
        return matches.compactMap { row in
            guard seen.insert(row.noteID).inserted, let items = byID[row.noteID] else { return nil }
            return Self(id: row.noteID, title: row.noteTitle.isEmpty ? "Untitled" : row.noteTitle,
                        day: row.dailyDate, rows: items)
        }
    }
}

/// Read only the title runs. Keep document fonts, paragraph layout, attachments and
/// links out of the row's hit testing. A mismatched RTF body falls back to the exact saved text.
enum DocsTaskTitles {
    static func project(_ note: VeritasDocument, rows: [TextTaskRow]) -> [String: AttributedString] {
        guard !rows.isEmpty, let data = note.richBodyRTFData else { return [:] }
        return autoreleasepool {
            guard let body = try? NSAttributedString(data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else { return [:] }
            let ns = body.string as NSString
            let index = TextBlockIndex(body.string, saved: note.textBlocks)
            guard note.textBlocks == nil || index.blocks == note.textBlocks else { return [:] }
            var titles = [String: AttributedString]()
            for row in rows where row.noteID == note.id && index.blocks.indices.contains(row.ordinal) {
                let range = index.range(row.ordinal)
                let text = ns.substring(with: range)
                guard let marker = TextBlockTask.checklist(text), marker.completed == row.completed else { continue }
                let title = String(text.dropFirst(marker.prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard title == row.title, !title.isEmpty else { continue }
                let prefix = marker.prefix.utf16.count
                let remaining = NSRange(location: range.location + prefix, length: range.length - prefix)
                let content = ns.range(of: title, options: .literal, range: remaining)
                guard content.location != NSNotFound else { continue }
                var result = AttributedString()
                body.enumerateAttributes(in: content) { attributes, part, _ in
                    var run = AttributedString(ns.substring(with: part))
                    if let font = attributes[.font] as? UIFont {
                        let traits = font.fontDescriptor.symbolicTraits
                        var intent: InlinePresentationIntent = []
                        if traits.contains(.traitBold) { intent.insert(.stronglyEmphasized) }
                        if traits.contains(.traitItalic) { intent.insert(.emphasized) }
                        if !intent.isEmpty { run.inlinePresentationIntent = intent }
                    }
                    if let highlight = attributes[.backgroundColor] as? UIColor {
                        run.backgroundColor = Color(uiColor: highlight).opacity(0.4)
                    }
                    if attributes[.link] != nil || (attributes[.underlineStyle] as? NSNumber)?.intValue ?? 0 != 0 {
                        run.underlineStyle = Text.LineStyle(pattern: .solid)
                    }
                    if attributes[.link] != nil { run.foregroundColor = Color.accentColor }
                    result.append(run)
                }
                if String(result.characters) == row.title { titles[row.id] = result }
            }
            return titles
        }
    }
}

/// Copy a bounded root excerpt, never a nested page body or the entire note.
struct DocsDailyPreview {
    let excerpt: String
    let cover: String?
    let position: Double

    init?(_ note: VeritasDocument, card: NoteCardSummary) {
        guard note.id == card.id, note.dailyDate != nil, note.dailyDate == card.dailyDate,
              note.deletedAt == nil, note.isContentTemplate != true, note.isPrivateDocBoard != true,
              note.layoutMode == .textDocument else { return nil }
        cover = note.textPageStyle?.coverFilename.flatMap {
            VeritasLibraryStore.isContentAddressedAssetName($0) ? $0 : nil
        }
        position = note.textPageStyle?.coverPosition ?? 0.5
        // Match TextBlockIndex.offsets. Swift treats CRLF as one Character.
        // A soft line break (U+2028) stays inside its owning paragraph.
        let lines = note.richBodyPlainText.prefix(256).split(omittingEmptySubsequences: false) {
            $0 == "\n" || $0 == "\r" || $0 == "\r\n" || $0 == "\u{2029}"
        }
        var values: [String] = []
        for (index, line) in lines.enumerated() {
            if let blocks = note.textBlocks {
                guard blocks.indices.contains(index), blocks[index].depth == 0 else { continue }
            }
            let text = line.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty && text != card.title { values.append(text) }
            if values.count == 3 { break }
        }
        excerpt = String(values.joined(separator: " · ").prefix(120))
    }
}

/// The optional cache lives for one Calendar presentation. Only reuse successful reads
/// with an unchanged summary. Open panes always supply live snapshots.
struct DocsTaskScan {
    struct Entry {
        let card: NoteCardSummary
        let rows: [TextTaskRow]
        let mounted: Bool
        var preview: DocsDailyPreview? = nil
    }
    var titles = [String: AttributedString]()
    var entries = [UUID: Entry]()
    // Managed ownership is independent of the ordinary Library membership list.
    private(set) var inboxID: UUID?
    private(set) var inboxUnavailable = false
    private(set) var failedOwnerIDs = Set<UUID>()
    var failed = 0
    var reads = 0
    var elapsed: TimeInterval = 0

    var destinations: [DocsTaskGroup] {
        entries.values.filter { $0.card.id != inboxID }.map { entry in
            let card = entry.card
            return DocsTaskGroup(id: card.id, title: card.title.isEmpty ? "Untitled" : card.title,
                                 day: card.dailyDate, rows: [])
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }

    var rows: [TextTaskRow] { entries.values.flatMap(\.rows) }
    var remindersByOwner: [UUID: [TextBlockReminder]] {
        entries.mapValues { $0.rows.compactMap(TextBlockReminder.init) }.filter { !$0.value.isEmpty }
    }

    var unavailable: Bool { failed > 0 && entries.isEmpty }

    static func read(_ cards: [NoteCardSummary], store: VeritasLibraryStore,
                     previous: Self = .init(), live: [UUID: VeritasDocument] = [:],
                     remindersOnly: Bool = false, includeTitles: Bool = false) async throws -> Self {
        guard !store.isRecordDraft else { throw DocsPlanningError.changed }
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated) {
            try scan(cards, previous: previous, live: live, remindersOnly: remindersOnly,
                     includeTitles: includeTitles, readInbox: { try store.readTaskInbox() }) {
                try store.loadDocument(id: $0)
            }
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value },
                                                     onCancel: { worker.cancel() })
    }

    static func scan(_ cards: [NoteCardSummary], previous: Self, live: [UUID: VeritasDocument],
                     remindersOnly: Bool = false, includeTitles: Bool = false,
                     readInbox: () throws -> ManagedTaskInbox? = { nil },
                     load: (UUID) throws -> VeritasDocument) throws -> Self {
        let started = ProcessInfo.processInfo.systemUptime
        var result = Self()
        let ordinary = NoteCardSummary.latestByID(cards)
        try Task.checkCancellation()
        // Never derive this owner from a title, a cache hit or a synthetic Library card.
        // A failed read is distinct from a verified Library with no Inbox.
        var reserved = previous.inboxID
        do {
            if let snapshot = try readInbox() {
                let note = snapshot.owner
                reserved = note.id
                guard ordinary[note.id] == nil, live[note.id] == nil else { throw DocsPlanningError.changed }
                let rows = try TextTaskRow.checkedRows(in: note)
                result.inboxID = note.id
                result.entries[note.id] = Entry(card: NoteCardSummary(from: note), rows: rows, mounted: false)
                if includeTitles { result.titles = DocsTaskTitles.project(note, rows: rows) }
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            result.inboxUnavailable = true
            result.failed += 1
        }
        try Task.checkCancellation()
        for card in ordinary.values where card.deletedAt == nil && card.isTextDocument {
            if card.id == reserved {
                if !result.inboxUnavailable {
                    result.inboxUnavailable = true
                    result.failed += 1
                }
                continue
            }
            try Task.checkCancellation()
            if card.id != previous.inboxID, !includeTitles, let cached = previous.entries[card.id],
               cached.card == card, !cached.mounted, live[card.id] == nil {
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
                if note.isContentTemplate == true || note.isPrivateDocBoard == true { continue }
                if remindersOnly && note.textBlocks?.contains(where: { $0.task?.reminder != nil }) != true {
                    continue
                }
                let rows = try TextTaskRow.checkedRows(in: note)
                result.entries[card.id] = Entry(card: card, rows: rows, mounted: live[card.id] != nil,
                                                preview: remindersOnly || includeTitles ? nil : DocsDailyPreview(note, card: card))
                if includeTitles {
                    result.titles.merge(DocsTaskTitles.project(note, rows: rows)) { _, fresh in fresh }
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                result.failedOwnerIDs.insert(card.id)
                result.failed += 1
            }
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
