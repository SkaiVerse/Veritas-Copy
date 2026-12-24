import Foundation

/// Derived from note contents. The device queue never owns the task.
public struct TextBlockReminder: Identifiable, Equatable, Sendable {
    public static let prefix = "veritas.text-task."
    public let address: TextBlockAddress
    public let time: Date
    public var id: String {
        Self.prefix + address.noteID.uuidString + "." + address.blockID.uuidString + "." + String(time.timeIntervalSince1970)
    }

    public init?(_ row: TextTaskRow) {
        guard !row.completed, let time = row.details.reminder, let block = row.blockID else { return nil }
        address = TextBlockAddress(noteID: row.noteID, blockID: block)
        // The library encoder persists ISO 8601 dates with whole-second precision.
        self.time = Date(timeIntervalSince1970: floor(time.timeIntervalSince1970))
    }

    public static func pending(_ reminders: [Self], now: Date, limit: Int = 48) -> [Self] {
        var addresses = Set<TextBlockAddress>()
        let sorted = reminders.filter { $0.time > now }.sorted {
            $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time
        }
        return Array(sorted.filter { addresses.insert($0.address).inserted }.prefix(max(0, limit)))
    }

    public static func obsolete(_ identifiers: [String], keeping: [Self]) -> [String] {
        let keep = Set(keeping.map(\.id))
        return identifiers.filter { $0.hasPrefix(prefix) && !keep.contains($0) }
    }
}
