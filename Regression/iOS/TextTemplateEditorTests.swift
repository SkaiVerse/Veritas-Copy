import UIKit
import XCTest
import DocumentModel
@testable import Veritas

final class TextTemplateEditorTests: XCTestCase {
    @MainActor
    func testAllPresetsRoundTripAtCursor() throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "AB")
        let target = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex("AB"),
                                       rich: NSAttributedString(string: "AB"), caret: 1)
        for preset in TextTemplatePreset.allCases {
            let source = preset.document
            let inserted = try TextBlockRTF.insert(source, at: target, into: note, dark: true, width: 300)
            XCTAssertEqual(inserted.note.richBodyPlainText, "A\n" + source.richBodyPlainText + "\nB")
            XCTAssertEqual(inserted.note.textBlocks?[1].id, inserted.first)
            let rtf = try NSAttributedString(data: XCTUnwrap(inserted.note.richBodyRTFData),
                                             options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil)
            XCTAssertEqual(rtf.string, inserted.note.richBodyPlainText)
            if preset == .expenses {
                XCTAssertEqual(inserted.note.tables.first?.cells.last?.text, "=SUM(B2:B4)")
                XCTAssertNotEqual(inserted.note.tables.first?.id, source.tables.first?.id)
            }
        }
        XCTAssertThrowsError(try TextBlockRTF.insert(TextTemplatePreset.lab.document, at: target,
                                                      into: VeritasDocument(layoutMode: .textDocument), dark: false, width: 300))
    }
}
