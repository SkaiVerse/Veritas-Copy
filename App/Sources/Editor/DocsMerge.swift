import UIKit
import DocumentModel

/// A merge consumes sibling identities. It must never flatten a subtree,
/// reinterpret a checklist or detach a placement that belongs to a row.
struct DocsMerge {
    let session: DocsBlockSession
    let selection: TextBlockSelection

    init?(_ session: DocsBlockSession, selection: TextBlockSelection) {
        let source = session.snapshot
        let index = source.index
        guard selection.count > 1, selection.range.count == selection.count,
              source.rich.length == index.length,
              let checked = try? TextBlockSelection(index, from: selection.first, to: selection.last),
              checked == selection else { return nil }
        let text = source.rich.string as NSString
        for row in selection.range {
            let block = index.blocks[row]
            guard block.kind == .paragraph, block.task == nil, block.content == nil,
                  block.card == nil, block.isCellPage != true,
                  block.codeLanguageID == nil, block.codeThemeID == nil,
                  row == selection.first || block.focusRule != true,
                  session.attachments[row] == nil else { return nil }
            let span = index.range(row)
            let line = text.substring(with: TextBlockSnapshot.headingContent(span, in: text))
            guard TextBlockTask.checklist(line) == nil,
                  DocsMarker(String(line.drop(while: { $0 == " " || $0 == "\t" }))).text.isEmpty,
                  !line.contains("\u{fffc}"), !line.contains("\u{c}") else { return nil }
            var unsafe = false
            source.rich.enumerateAttributes(in: span) { attrs, _, stop in
                let paragraph = attrs[.paragraphStyle] as? NSParagraphStyle
                if attrs[.attachment] != nil || paragraph?.textLists.isEmpty == false {
                    unsafe = true
                    stop.pointee = true
                }
            }
            if unsafe { return nil }
        }
        self.session = session
        self.selection = selection
    }
}
