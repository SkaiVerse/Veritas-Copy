import Foundation
import XCTest
import DocumentModel

final class TextBlockDayTests: XCTestCase {
    private func day(_ name: String) throws -> TextNoteDay {
        try JSONDecoder().decode(TextNoteDay.self, from: JSONEncoder().encode(name))
    }

    func testCivilDayAcrossZonesAndDST() throws {
        let leap = try day("2024-02-29")
        XCTAssertThrowsError(try day("2025-02-29"))
        XCTAssertThrowsError(try day("2025-01-01Z"))
        for id in ["America/New_York", "Pacific/Kiritimati", "Pacific/Honolulu"] {
            let zone = try XCTUnwrap(TimeZone(identifier: id))
            for date in [leap, try day("2025-03-09"), try day("2025-11-02")] {
                XCTAssertEqual(TextNoteDay(try XCTUnwrap(date.date(in: zone)), zone: zone), date)
            }
        }
    }

    func testLegacyCopyAndRenaming() throws {
        var doc = VeritasDocument(title: "2025-01-01", layoutMode: .textDocument)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        XCTAssertNil(try decoder.decode(VeritasDocument.self, from: encoder.encode(doc)).dailyDate)
        XCTAssertNil(try decoder.decode(NoteCardSummary.self, from: encoder.encode(NoteCardSummary(from: doc))).dailyDate)
        doc.dailyDate = try day("2025-01-01")
        doc.title = "Reflections"
        let data = try encoder.encode(doc)
        var copy = try decoder.decode(VeritasDocument.self, from: data)
        XCTAssertEqual(copy.dailyDate, doc.dailyDate)
        let invalid = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "2025-01-01", with: "2025-13-01")
        XCTAssertNil(try decoder.decode(VeritasDocument.self, from: Data(invalid.utf8)).dailyDate)
        copy.renewIdentityForCopy()
        XCTAssertNotEqual(copy.id, doc.id)
        XCTAssertNil(copy.dailyDate)
    }

    func testNavigationCollisionsAndLatestDeletion() throws {
        var a = VeritasDocument(layoutMode: .textDocument)
        a.dailyDate = try day("2025-01-31")
        var b = VeritasDocument(layoutMode: .textDocument)
        b.dailyDate = try day("2025-03-01")
        var conflict = VeritasDocument(layoutMode: .textDocument)
        conflict.dailyDate = b.dailyDate
        var removed = a
        removed.id = UUID()
        removed.dailyDate = try day("2025-02-04")
        let stale = NoteCardSummary(from: removed)
        removed.deletedAt = removed.modifiedAt.addingTimeInterval(500)
        let index = DailyNoteIndex([a, b, conflict, removed].map { NoteCardSummary(from: $0) } + [stale])
        let mid = try day("2025-02-10")
        XCTAssertEqual(index.previous(mid), a.dailyDate)
        XCTAssertEqual(index.next(mid), b.dailyDate)
        XCTAssertEqual(index.days.count, 2)
        XCTAssertEqual(index.entries[try XCTUnwrap(b.dailyDate)]?.count, 2)
        XCTAssertTrue(index.accepts(b, creating: false))
        XCTAssertFalse(index.accepts(b, creating: true))
        XCTAssertFalse(index.accepts(removed, creating: false))
        b.dailyDate = mid
        XCTAssertFalse(index.accepts(b, creating: false))
        XCTAssertTrue(index.accepts(b, creating: true))
    }
}
