import Foundation

/// Only explicit details are stored. Checklist text is still the single source
/// for the task title and completion, including for pre-block notes.
public struct TextBlockTask: Codable, Hashable, Sendable {
    public enum Priority: String, Codable, CaseIterable, Sendable { case normal, low, high }
    public var priority: Priority
    public var scheduled: Date?
    public var due: Date?
    public var reminder: Date?

    public init(priority: Priority = .normal, scheduled: Date? = nil, due: Date? = nil, reminder: Date? = nil) {
        self.priority = priority
        self.scheduled = scheduled
        self.due = due
        self.reminder = reminder
    }

    /// Read legacy checklists without changing the persisted native marker contract.
    public static func checklist(_ line: String) -> (completed: Bool, prefix: String, indent: String)? {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let body = line.dropFirst(indent.count)
        for marker in ["○ ", "☑ ", "☐ ", "✓ ", "- [ ] ", "- [x] ", "- [X] "] where body.hasPrefix(marker) {
            let done = marker == "☑ " || marker == "✓ " || marker == "- [x] " || marker == "- [X] "
            return (done, indent + marker, indent)
        }
        return nil
    }

    public static func completion(_ line: String) -> Bool? {
        if line.hasPrefix("○ ") { return false }
        if line.hasPrefix("☑ ") { return true }
        return nil
    }
}

/// The current checked event belongs to a block. Neither a deadline nor a file timestamp
/// can supply a missing event. Whole seconds match the library's ISO 8601 encoder.
public struct TextTaskCompletion: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let date: Date

    public init(at date: Date) {
        id = UUID()
        self.date = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }
}

public struct TextTaskRow: Identifiable, Sendable, Equatable {
    public let noteID: UUID
    public let noteTitle: String
    /// Derived on read. Labels include sections, while pageID always names a page.
    public let pageID: UUID?
    public let ancestorTitles: [String]
    public var origin: String {
        ([noteTitle.isEmpty ? "Untitled" : noteTitle] + ancestorTitles).joined(separator: " › ")
    }
    public let dailyDate: TextNoteDay?
    public let blockID: UUID?
    public let ordinal: Int
    public let title: String
    public let completed: Bool
    public let completion: TextTaskCompletion?
    public let details: TextBlockTask
    public let modified: Date
    public var id: String { noteID.uuidString + "/" + (blockID?.uuidString ?? String(ordinal)) }

    public static func rows(in note: VeritasDocument) -> [Self] {
        (try? checkedRows(in: note)) ?? []
    }

    public static func checkedRows(in note: VeritasDocument) throws -> [Self] {
        guard note.layoutMode == .textDocument, note.deletedAt == nil, note.isContentTemplate != true else { return [] }
        let text = note.richBodyPlainText as NSString
        let offsets = TextBlockIndex.offsets(note.richBodyPlainText)
        let saved = note.textBlocks?.count == offsets.count ? note.textBlocks : nil
        if let blocks = note.textBlocks, saved == nil || !TextBlockIndex.valid(blocks) { throw TextBlockError.stale }
        var parents = [Int]()
        var labels = [Int: String]()
        return offsets.indices.compactMap { i -> Self? in
            if let saved {
                while parents.count > saved[i].depth { parents.removeLast() }
            }
            defer {
                if let saved, saved[i].kind != .paragraph { parents.append(i) }
            }
            let end = i + 1 < offsets.count ? offsets[i + 1] : text.length
            // Avoid materializing non-task paragraphs during library scans.
            let start = offsets[i]
            guard end - start >= 2 else { return nil }
            switch text.character(at: start) {
            case 0x25CB, 0x2611, 0x2610, 0x2713, 0x2D, 0x20, 0x09: break
            default: return nil
            }
            let line = text.substring(with: NSRange(location: start, length: end - start))
            guard let marker = TextBlockTask.checklist(line) else { return nil }
            let title = String(line.dropFirst(marker.prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let page = parents.last { saved?[$0].kind == .page }
            let titles = parents.map { index -> String in
                if let label = labels[index] { return label }
                let range = NSRange(location: offsets[index], length: offsets[index + 1] - offsets[index])
                let name = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = saved?[index].kind == .page ? "Untitled page" : "Untitled section"
                let label = name.isEmpty ? fallback : name
                labels[index] = label
                return label
            }
            return Self(noteID: note.id, noteTitle: note.title, pageID: page.flatMap { saved?[$0].id },
                        ancestorTitles: titles, dailyDate: note.dailyDate, blockID: saved?[i].id, ordinal: i,
                        title: title, completed: marker.completed,
                        completion: marker.completed ? saved?[i].taskCompletion : nil,
                        details: saved?[i].task ?? .init(), modified: note.modifiedAt)
        }
    }

    /// Legacy identities are assigned only when opening an unchanged result.
    public func resolve(in note: inout VeritasDocument) throws -> TextBlockAddress {
        guard note.id == noteID else { throw TextBlockError.stale }
        let current = Self.rows(in: note)
        if let blockID {
            guard current.contains(where: { $0.blockID == blockID }) else { throw TextBlockError.stale }
            return TextBlockAddress(noteID: note.id, blockID: blockID)
        }
        guard note.textBlocks == nil, current.contains(self) else { throw TextBlockError.stale }
        let index = TextBlockIndex(note.richBodyPlainText)
        note.textBlocks = index.blocks
        return TextBlockAddress(noteID: note.id, blockID: index.blocks[ordinal].id)
    }

    public struct LogbookDay: Identifiable, Sendable {
        public let id: Date?
        public fileprivate(set) var rows: [TextTaskRow]
    }

    /// Input is the existing, query-filtered Logbook selection in newest-first order.
    public static func logbookDays(_ selection: [Self], calendar: Calendar = .current) -> [LogbookDay] {
        var result = [LogbookDay]()
        for row in selection where row.completed {
            let day = row.completion.map { calendar.startOfDay(for: $0.date) }
            if result.isEmpty || result[result.count - 1].id != day {
                result.append(LogbookDay(id: day, rows: []))
            }
            result[result.count - 1].rows.append(row)
        }
        return result
    }

    public enum Filter: String, CaseIterable, Sendable {
        case open = "Open", today = "Today", onDate = "On Date", overdue = "Overdue", scheduled = "Scheduled"
        case reminders = "Reminders", completed = "Completed", all = "All"
        case logbook = "Logbook"
        // 8P.7 / R11–R13: Separated planning predicates (legacy `.today` remains unchanged).
        case scheduledToday = "Scheduled Today", rollover = "Rollover", upcoming = "Upcoming"
        case dueOnly = "Due Only", reminderOnly = "Reminder Only"
    }
    public enum Order: String, CaseIterable, Sendable {
        case due = "Due date", scheduled = "Schedule", priority = "Priority", note = "Note", reminder = "Reminder"
    }

    public static func select(_ rows: [Self], filter: Filter, order: Order, query: String = "",
                              now: Date = Date(), calendar: Calendar = .current, selectedDate: Date? = nil) -> [Self] {
        let day = selectedDate ?? now
        let key = filter == .onDate ? TextNoteDay(day, zone: calendar.timeZone) : nil
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
        let matching = rows.filter { row in
            guard query.isEmpty || row.title.localizedCaseInsensitiveContains(query) ||
                  row.origin.localizedCaseInsensitiveContains(query) else { return false }
            if filter == .all { return true }
            if filter == .completed || filter == .logbook { return row.completed }
            guard !row.completed else { return false }
            switch filter {
            case .today, .onDate:
                if let key, row.dailyDate == key { return true }
                return [row.details.scheduled, row.details.due, row.details.reminder].compactMap { $0 }
                    .contains { calendar.isDate($0, inSameDayAs: filter == .today ? now : day) }
            case .scheduledToday:
                return row.details.scheduled.map { calendar.isDate($0, inSameDayAs: now) } ?? false
            case .rollover:
                // Open task scheduled on a previous civil day — keeps original schedule intact.
                return row.details.scheduled.map { $0 < startOfToday } ?? false
            case .upcoming:
                return row.details.scheduled.map { $0 >= startOfTomorrow } ?? false
            case .dueOnly:
                return row.details.due != nil && row.details.scheduled == nil
            case .reminderOnly:
                return row.details.reminder != nil && row.details.scheduled == nil && row.details.due == nil
            case .overdue: return row.details.due.map { $0 < now } ?? false
            case .scheduled: return row.details.scheduled != nil
            case .reminders: return row.details.reminder != nil
            default: return true
            }
        }
        func date(_ row: Self) -> Date {
            switch order {
            case .due: return row.details.due ?? .distantFuture
            case .scheduled: return row.details.scheduled ?? .distantFuture
            case .reminder: return row.details.reminder ?? .distantFuture
            default: return .distantFuture
            }
        }
        func rank(_ row: Self) -> Int {
            switch row.details.priority { case .high: return 0; case .normal: return 1; case .low: return 2 }
        }
        return matching.sorted { lhs, rhs in
            if filter == .logbook {
                switch (lhs.completion?.date, rhs.completion?.date) {
                case let (a?, b?) where a != b: return a > b
                case (_?, nil): return true
                case (nil, _?): return false
                default: return lhs.id < rhs.id
                }
            }
            if order == .priority, rank(lhs) != rank(rhs) { return rank(lhs) < rank(rhs) }
            if date(lhs) != date(rhs) { return date(lhs) < date(rhs) }
            let comparison = lhs.noteTitle.localizedStandardCompare(rhs.noteTitle)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            if lhs.noteID != rhs.noteID { return lhs.noteID.uuidString < rhs.noteID.uuidString }
            return lhs.ordinal < rhs.ordinal
        }
    }
}
