import Foundation

/// A template is a normal library Text Note. A copy owns its blocks and
/// embedded objects, but still refers to the same assets and Collections.
public struct TextBlockTemplate {
    public let note: VeritasDocument
    public let content: NSAttributedString
    public let first: UUID

    public init(source: VeritasDocument, body: NSAttributedString, destination: VeritasDocument,
                rich: NSAttributedString, index: TextBlockIndex, caret: Int,
                separator: NSAttributedString, linkKey: NSAttributedString.Key, replacingBlank: UUID? = nil) throws {
        guard source.layoutMode == .textDocument, destination.layoutMode == .textDocument,
              source.deletedAt == nil, source.id != destination.id, separator.string == "\n",
              caret >= 0, caret <= rich.length,
              caret == rich.length || (rich.string as NSString).rangeOfComposedCharacterSequence(at: caret).location == caret,
              TextBlockIndex.offsets(rich.string) == index.starts, rich.length == index.length,
              destination.textBlocks == nil || destination.textBlocks == index.blocks else { throw TextBlockError.stale }
        let template = TextBlockIndex(body.string, saved: source.textBlocks)
        guard source.textBlocks == nil || template.blocks == source.textBlocks else { throw TextBlockError.stale }
        let i = index.index(at: caret)
        let owner = index.blocks[i]
        let start = index.starts[i] == caret
        let atEnd = caret == rich.length || [10, 13, 0x2029].contains(Int((rich.string as NSString).character(at: caret)))
        let split = !start && !atEnd
        let depth = owner.depth + (start || owner.kind == .paragraph ? 0 : 1)
        var copies = template.blocks.map { original -> TextBlock in
            var block = TextBlock(kind: original.kind, depth: depth + original.depth, content: original.content)
            block.codeLanguageID = original.codeLanguageID
            block.codeThemeID = original.codeThemeID
            block.focusRule = original.focusRule
            block.card = original.card
            block.isCellPage = original.isCellPage
            return block
        }
        if let replacingBlank {
            // Only the explicit chooser may fill its freshly reserved paragraph.
            guard owner.id == replacingBlank, start, atEnd, owner.kind == .paragraph,
                  owner.content == nil, owner.task == nil else { throw TextBlockError.stale }
            var slot = owner
            slot.kind = copies[0].kind
            slot.content = copies[0].content
            slot.codeLanguageID = copies[0].codeLanguageID
            slot.codeThemeID = copies[0].codeThemeID
            slot.card = copies[0].card
            slot.isCellPage = copies[0].isCellPage
            slot.focusRule = copies[0].focusRule ?? owner.focusRule
            copies[0] = slot
        }
        let ids = Dictionary(uniqueKeysWithValues: zip(template.blocks.map(\.id), copies.map(\.id)))
        first = copies[0].id
        if split { copies.append(TextBlock(depth: depth)) }
        var blocks = index.blocks
        if replacingBlank != nil { blocks.remove(at: i) }
        blocks.insert(contentsOf: copies, at: i + (start ? 0 : 1))

        let addition = NSMutableAttributedString(attributedString: body)
        body.enumerateAttribute(linkKey, in: NSRange(location: 0, length: body.length)) { value, range, _ in
            guard let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:)),
                  let address = TextBlockAddress(url: url), address.noteID == source.id,
                  let newID = ids[address.blockID] else { return }
            let link = TextBlockAddress(noteID: destination.id, blockID: newID)
            addition.addAttribute(linkKey, value: link.url, range: range)
        }
        if !start { addition.insert(separator, at: 0) }
        if replacingBlank == nil && (start || split) { addition.append(separator) }
        let result = NSMutableAttributedString(attributedString: rich)
        result.insert(addition, at: caret)
        guard TextBlockIndex(result.string, saved: blocks).blocks == blocks else { throw TextBlockError.cannotSave }
        content = result

        func shift(_ offset: Int) -> Int {
            let location = min(index.length, max(0, offset))
            return location < caret || (location == caret && atEnd && !start) ? location : location + addition.length
        }
        func inserted(_ offset: Int?) -> Int {
            caret + (start ? 0 : 1) + min(body.length, max(0, offset ?? body.length))
        }
        var groups = [UUID: UUID]()
        func group(_ id: UUID?) -> UUID? {
            guard let id else { return nil }
            if let copy = groups[id] { return copy }
            let copy = UUID()
            groups[id] = copy
            return copy
        }
        var updated = destination
        updated.textBlocks = blocks
        for (j, image) in destination.images.enumerated() where image.isAnchored {
            updated.images[j].anchorCharIndex = image.anchorCharIndex.map(shift)
        }
        for (j, table) in destination.tables.enumerated() where table.isAnchored {
            updated.tables[j].anchorCharIndex = table.anchorCharIndex.map(shift)
        }
        for var image in source.images {
            image.id = UUID()
            image.groupID = group(image.groupID)
            image.anchorCharIndex = inserted(image.isAnchored ? image.anchorCharIndex : nil)
            image.placement = .anchored
            updated.images.append(image)
        }
        // Formula references are local A1 coordinates. The copied grid keeps
        // exactly the same row and column order, including hidden headers.
        for var table in source.tables {
            table.id = UUID()
            table.groupID = group(table.groupID)
            table.anchorCharIndex = inserted(table.isAnchored ? table.anchorCharIndex : nil)
            table.placement = .anchored
            for j in table.cells.indices {
                table.cells[j].id = UUID()
                let page = table.cells[j].docsPageID
                table.cells[j].docsPageID = page.flatMap { ids[$0] }
            }
            updated.tables.append(table)
        }
        var links = destination.collectionReferences.map { link -> CollectionReference in
            var updated = link
            let placement = link.position(in: destination)
            updated.placement = .init(.text(shift(placement.textIndex)), size: placement.size)
            return updated
        }
        for link in source.collectionReferences {
            let placement = link.position(in: source)
            links.append(.init(collectionID: link.collectionID, viewID: link.viewID,
                               placement: .init(.text(inserted(placement.textIndex)), size: placement.size)))
        }
        try updated.setCollectionReferences(links)
        note = updated
    }
}
