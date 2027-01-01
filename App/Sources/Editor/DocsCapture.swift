import UIKit
import DocumentModel

enum DocsCaptureTarget: Hashable {
    case doc(UUID, UUID?)
    case daily(TextNoteDay, UUID?)

    var owner: UUID? {
        switch self {
        case .doc(let id, _): return id
        case .daily(_, let id): return id
        }
    }
    var page: UUID? {
        if case .doc(_, let page) = self { return page }
        return nil
    }
}

struct DocsCapture {
    enum Kind: String, CaseIterable { case text = "Text", link = "Link", task = "Task", image = "Image" }
    var kind: Kind = .text
    var text = ""
    var details = TextBlockTask()
    var photo: UIImage?

    @MainActor static func snapshot(_ note: VeritasDocument) throws -> TextBlockSnapshot {
        let rich: NSMutableAttributedString
        if let data = note.richBodyRTFData {
            rich = try NSMutableAttributedString(data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            guard DocsRule.plain(rich.string) == note.richBodyPlainText else { throw TextBlockError.cannotSave }
            TextBlockRTF.restoreDividers(in: rich, isDark: note.paperColor.isDarkPaper, width: 516)
        } else {
            rich = NSMutableAttributedString(string: note.richBodyPlainText, attributes: [.font: UIFont.systemFont(ofSize: 15.5)])
        }
        let index = TextBlockIndex(rich.string, saved: note.textBlocks)
        guard note.textBlocks == nil || note.textBlocks == index.blocks else { throw TextBlockError.stale }
        return TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: rich.length)
    }

    @MainActor func append(to note: VeritasDocument, snapshot: TextBlockSnapshot, page: UUID?,
                           store: VeritasLibraryStore? = nil) throws -> (note: VeritasDocument, blockID: UUID) {
        guard snapshot.noteID == note.id, note.deletedAt == nil, note.layoutMode == .textDocument,
              note.textBlocks == nil || note.textBlocks == snapshot.index.blocks else { throw TextBlockError.stale }
        let index = snapshot.index
        let end: Int
        let depth: Int
        if let page {
            guard let row = index.blocks.firstIndex(where: { $0.id == page && $0.kind == .page })
            else { throw DocsPlanningError.changed }
            end = index.end(of: row)
            depth = index.blocks[row].depth + 1
        } else {
            end = index.blocks.count
            depth = 0
        }

        let rich = NSMutableAttributedString(attributedString: snapshot.rich)
        let beforeSibling = end < index.blocks.count
        let offset = beforeSibling ? index.starts[end] : rich.length
        let empty = rich.length == 0 && index.blocks[0].kind == .paragraph && index.blocks[0].content == nil
            && note.images.isEmpty && note.tables.isEmpty && note.collectionReferences.isEmpty
            && index.blocks[0].task == nil && note.docsFiles?.isEmpty != false
            && note.docsSketches?.isEmpty != false && note.docsLinkCards?.isEmpty != false
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var content = clean
        var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
        if kind == .task, rich.length > 0 {
            let inherited = rich.attributes(at: max(0, offset - 1), effectiveRange: nil)
            for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle] {
                if let value = inherited[key] { attrs[key] = value }
            }
        }
        switch kind {
        case .task:
            guard !clean.isEmpty, clean.rangeOfCharacter(from: .newlines) == nil else { throw TextBlockError.invalidSelection }
            content = "○ " + clean
        case .link:
            guard let url = URL(string: clean), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false, clean.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            else { throw DocsPlanningError.link }
            attrs[.link] = url
        case .image:
            guard photo != nil, store != nil else { throw DocsPlanningError.image }
            content = ""
        case .text:
            guard !clean.isEmpty else { throw TextBlockError.invalidSelection }
            content = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }
        let separator = NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 15.5)])
        let insertion = NSMutableAttributedString()
        if !beforeSibling && !empty { insertion.append(separator) }
        let start = offset + insertion.length
        insertion.append(NSAttributedString(string: content, attributes: attrs))
        if beforeSibling { insertion.append(separator) }
        rich.insert(insertion, at: offset)
        var added = TextBlockIndex(content).blocks.map { _ in TextBlock(depth: depth) }
        if empty { added[0] = index.blocks[0] }
        if kind == .task && details != TextBlockTask() { added[0].task = details }
        var blocks = empty ? [] : index.blocks
        blocks.insert(contentsOf: added, at: empty ? 0 : end)
        guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else { throw TextBlockError.cannotSave }

        var updated = note
        if beforeSibling {
            func shifted(_ n: Int) -> Int {
                CollectionPlacement.shiftedTextIndex(n, replacing: NSRange(location: offset, length: 0),
                                                      withLength: insertion.length)
            }
            for (i, image) in note.images.enumerated() where image.isAnchored {
                updated.images[i].anchorCharIndex = image.anchorCharIndex.map(shifted)
            }
            for (i, table) in note.tables.enumerated() where table.isAnchored {
                updated.tables[i].anchorCharIndex = table.anchorCharIndex.map(shifted)
            }
            updated.updateCollectionTextOffsets(Dictionary(uniqueKeysWithValues: note.collectionReferences.map {
                ($0.id, shifted($0.position(in: note).textIndex))
            }))
        }
        if kind == .image, let photo, let store {
            guard let asset = PDFAndExportManager.preparedImageAssetData(from: photo) else { throw DocsPlanningError.image }
            let name = try store.importDeduplicatedAssetDataOrThrow(asset.data, fileExtension: asset.fileExtension)
            let destination = store.globalAssetURL(for: name)
            guard let info = try? destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let stored = try? Data(contentsOf: destination, options: .mappedIfSafe), stored == asset.data else {
                throw TextBlockError.cannotSave
            }
            let ratio = Double(photo.size.height / max(1, photo.size.width))
            let width = min(280, 360 / max(0.001, ratio))
            updated.images.append(.init(assetFilename: name,
                rect: RectD(x: 0, y: 0, width: width, height: width * ratio),
                pageIndex: 0, textWrapMode: .breakText, placement: .anchored, anchorCharIndex: start))
        }
        updated.textBlocks = blocks
        return (try TextBlockRTF.saving(rich, into: updated), added[0].id)
    }
}
