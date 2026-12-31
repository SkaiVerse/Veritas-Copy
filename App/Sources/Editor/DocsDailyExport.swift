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

extension DocsDailyExport {
    enum Failure: LocalizedError {
        case changed, size, empty
        var errorDescription: String? {
            switch self {
            case .changed: return "A Daily Note changed or is unavailable. Reopen Calendar and check the range."
            case .size: return "This export is too large. Choose a shorter date range."
            case .empty: return "There are no Daily Notes in this range."
            }
        }
    }

    struct Owners {
        let mounted: Set<UUID>
        let read: @MainActor (UUID) throws -> DocsExportSource
    }

    /// Never substitute an old saved RTF body for an unavailable mounted editor.
    @MainActor
    static func markdown(_ entry: Entry, source: DocsExportSource, includeSubpages: Bool) throws -> Data {
        let doc = source.document
        guard doc.id == entry.card.id, doc.layoutMode == .textDocument, doc.dailyDate == entry.day,
              doc.deletedAt == nil, doc.isPrivateDocBoard != true, doc.isContentTemplate != true else {
            throw Failure.changed
        }
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown, showTitle: true,
                                        showCover: false, includeFrontmatter: true, includeCollectionPreviews: false)
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: includeSubpages, previews: [:])
        let data = Data(payload.text(.markdown).utf8)
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw Failure.size }
        return data
    }

    @MainActor
    func read(_ entry: Entry, store: VeritasLibraryStore, owners: Owners, includeSubpages: Bool) throws -> Data {
        let source: DocsExportSource
        if owners.mounted.contains(entry.id) {
            source = try owners.read(entry.id)
        } else {
            source = try DocsExportSource.folder(entry.card, mounted: owners.mounted, store: store)
        }
        return try Self.markdown(entry, source: source, includeSubpages: includeSubpages)
    }
}
