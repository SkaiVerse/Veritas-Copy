import SwiftUI
import DocumentModel

/// Use civil date identities from the same calendar index as Daily Notes.
/// No traversal by elapsed seconds, implicit creation or filename from a title.
struct DocsDailyExport: Equatable {
    struct Entry: Equatable, Identifiable {
        let day: TextNoteDay
        let card: NoteCardSummary
        let filename: String
        var id: UUID { card.id }
    }

    let start: TextNoteDay
    let end: TextNoteDay
    let entries: [Entry]

    init?(cards: [NoteCardSummary], start: TextNoteDay, end: TextNoteDay) {
        guard start <= end else { return nil }
        let calendar = DailyNoteIndex(cards)
        var result = [Entry]()
        for day in calendar.days where day >= start && day <= end {
            let owners = (calendar.entries[day] ?? []).sorted { $0.id.uuidString < $1.id.uuidString }
            for (offset, owner) in owners.enumerated() {
                let suffix = owners.count > 1 ? "-\(offset + 1)" : ""
                result.append(Entry(day: day, card: owner, filename: day.key + suffix + ".md"))
            }
        }
        self.start = start
        self.end = end
        self.entries = result
    }
}
