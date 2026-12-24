import XCTest
import DocumentModel

final class TextBlockStressTests: XCTestCase {
    func testTwentyThousandParagraphsAcrossEditsAndReopen() throws {
        let count = 20_000
        let lines = (0..<count).map { i in
            i % 100 == 0 ? "Section \(i)" : "Paragraph \(i) 🖋 e\u{301}"
        }
        let body = lines.joined(separator: "\n")
        let blocks: [TextBlock] = lines.indices.map { i in
            if i % 100 == 0 { return TextBlock(kind: .section) }
            return TextBlock(depth: 1, content: i % 100 == 1 ? .code(.swift, "let scope = 1") : nil)
        }
        var index = TextBlockIndex(body, saved: blocks)
        let prefix = "Before 😀\n"
        index.replace(NSRange(location: 0, length: 0), with: prefix)
        index.replace(NSRange(location: index.length, length: 0), with: " ✓")
        let updated = prefix + body + " ✓"
        XCTAssertEqual(index.starts, TextBlockIndex(updated).starts)
        XCTAssertEqual(index.location(of: blocks[0].id), prefix.utf16.count)
        XCTAssertEqual(index.blocks.last?.id, blocks.last?.id)

        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: updated)
        note.textBlocks = index.blocks
        let plan = try TextBlockPlan(index, first: blocks[count - 100].id, action: .up)
        let rendered = try plan.render(NSAttributedString(string: updated)) { text, _ in NSAttributedString(string: text) }
        var result = try plan.applying(to: note, rendered: rendered.string)
        result.richBodyPlainText = rendered.string
        let loaded = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(result))
        let reordered = try XCTUnwrap(loaded.textBlocks)
        XCTAssertEqual(reordered.count, count + 1)
        XCTAssertEqual(reordered[count - 199].id, blocks[count - 100].id)
        XCTAssertEqual(reordered.last?.id, blocks[count - 101].id)
        XCTAssertTrue(loaded.richBodyPlainText.hasSuffix(lines[count - 101]))
        XCTAssertEqual(TextBlockSearch.terms(in: loaded), ["let scope = 1"])
        XCTAssertEqual(TextBlockSearch.destination(in: loaded, matched: "let scope = 1", query: "scope")?.blockID,
                       blocks[1].id)
    }

    func testDenseDailyTaskQueueIsBoundedAndStable() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var lines = [String]()
        var blocks = [TextBlock]()
        for i in 0..<10_000 {
            let task = i.isMultiple(of: 2)
            lines.append(task ? "○ Review \(i)" : "🖋 Notes \(i)")
            var block = TextBlock()
            if task { block.task = .init(reminder: base.addingTimeInterval(Double(i + 1))) }
            blocks.append(block)
        }
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: lines.joined(separator: "\r\n"))
        note.textBlocks = blocks
        note.dailyDate = TextNoteDay(base)
        let rows = TextTaskRow.rows(in: note)
        XCTAssertEqual(rows.count, 5000)
        XCTAssertEqual(TextTaskRow.select(rows, filter: .onDate, order: .reminder, selectedDate: base).last?.ordinal, 9998)
        let all = rows.compactMap(TextBlockReminder.init)
        let pending = TextBlockReminder.pending(Array(all.reversed()) + all, now: base)
        XCTAssertEqual(pending, Array(all.prefix(48)))
        note.isContentTemplate = true
        XCTAssertTrue(TextTaskRow.rows(in: note).isEmpty)
        note.isContentTemplate = nil
        note.deletedAt = base
        XCTAssertTrue(TextTaskRow.rows(in: note).isEmpty)
    }
}
