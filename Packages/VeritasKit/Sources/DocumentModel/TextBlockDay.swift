import Foundation

/// A civil day, independent of title and of the time zone used to reopen it.
public struct TextNoteDay: Codable, Hashable, Comparable, Sendable {
    public let key: String

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = zone
        return value
    }

    public init(_ date: Date, zone: TimeZone = .current) {
        let parts = Self.calendar(zone).dateComponents([.year, .month, .day], from: date)
        key = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    public func date(in zone: TimeZone = .current) -> Date? {
        let fields = key.split(separator: "-")
        guard fields.count == 3, let y = Int(fields[0]), let m = Int(fields[1]), let d = Int(fields[2]),
              (1...9999).contains(y), (1...12).contains(m), (1...31).contains(d),
              let noon = Self.calendar(zone).date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
              Self(noon, zone: zone).key == key else { return nil }
        return noon
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.key < rhs.key }

    /// Advances by civil calendar days (DST/leap/month/year safe — never adds 86,400 seconds).
    public func adding(days: Int, zone: TimeZone = .current) -> TextNoteDay? {
        let cal = Self.calendar(zone)
        guard let anchor = date(in: zone),
              let shifted = cal.date(byAdding: .day, value: days, to: anchor) else { return nil }
        return TextNoteDay(shifted, zone: zone)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        key = try c.decode(String.self)
        guard key.utf8.count == 10, date(in: TimeZone(secondsFromGMT: 0)!) != nil else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid daily note date")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(key)
    }
}

/// Use manifest summaries only. Restores may bring several distinct notes for a day.
public struct DailyNoteIndex {
    public let days: [TextNoteDay]
    public let entries: [TextNoteDay: [NoteCardSummary]]

    public init(_ cards: [NoteCardSummary]) {
        var result = [TextNoteDay: [NoteCardSummary]]()
        for card in NoteCardSummary.latestByID(cards).values where card.deletedAt == nil && card.isTextDocument {
            if let day = card.dailyDate { result[day, default: []].append(card) }
        }
        entries = result.mapValues { group in
            group.sorted { $0.modifiedAt == $1.modifiedAt ? $0.id.uuidString < $1.id.uuidString : $0.modifiedAt > $1.modifiedAt }
        }
        days = result.keys.sorted()
    }

    public func previous(_ day: TextNoteDay) -> TextNoteDay? { days.last { $0 < day } }
    public func next(_ day: TextNoteDay) -> TextNoteDay? { days.first { $0 > day } }

    public func accepts(_ note: VeritasDocument, creating: Bool) -> Bool {
        guard note.layoutMode == .textDocument, note.deletedAt == nil, let day = note.dailyDate else { return false }
        if creating { return entries[day] == nil }
        return entries[day]?.contains { $0.id == note.id } == true
    }
}
