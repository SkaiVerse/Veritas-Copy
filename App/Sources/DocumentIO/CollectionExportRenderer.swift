import Foundation
import UIKit
import CoreText
import DocumentModel

enum CollectionExportRenderer {
    enum Format: String, CaseIterable, Sendable {
        case pdf = "PDF", csv = "CSV", markdown = "Markdown", rtf = "Rich Text", json = "Editable JSON"
    }

    static func checkedRecords(item: VeritasCollection, view: CollectionSavedView, complete: Bool,
                               includeProperties: Bool, store: CollectionStore) async throws -> [CollectionExport.MarkdownRecord] {
        try Task.checkCancellation()
        guard !store.isRecordDraft, item.views.contains(view) else { throw CollectionExportError.unavailable }
        let saved = try await store.load(id: item.id)
        guard saved == item else { throw CollectionStoreError.staleRevision(item.id) }
        let projection = try CollectionExport(saved, scope: complete ? .complete : .view(view.id))
        let records = try projection.markdownRecords(includeProperties: includeProperties)
        guard try await store.load(id: item.id) == saved else { throw CollectionStoreError.staleRevision(item.id) }
        try Task.checkCancellation()
        return records
    }

    static func recordFiles(item: VeritasCollection, view: CollectionSavedView, complete: Bool,
                            includeProperties: Bool, store: CollectionStore) async throws -> DocsDailyExport.Delivery {
        let records = try await checkedRecords(item: item, view: view, complete: complete,
                                               includeProperties: includeProperties, store: store)
        var batch = DocsDailyExport.Delivery()
        do {
            for record in records { try batch.append(record) }
            guard try await store.load(id: item.id) == item else { throw CollectionStoreError.staleRevision(item.id) }
            try Task.checkCancellation()
            return batch
        } catch {
            batch.discard()
            throw error
        }
    }

    static func checkedData(item: VeritasCollection, view: CollectionSavedView, complete: Bool,
                            format: Format, store: CollectionStore) async throws -> Data {
        try Task.checkCancellation()
        guard item.views.contains(view) else { throw CollectionExportError.unavailable }
        let saved = try await store.load(id: item.id)
        guard saved == item else { throw CollectionStoreError.staleRevision(item.id) }
        let bytes = try await data(item: saved, view: complete ? nil : view.id, format: format)
        try Task.checkCancellation()
        guard try await store.load(id: saved.id) == saved else {
            throw CollectionStoreError.staleRevision(saved.id)
        }
        return bytes
    }

    static func data(item: VeritasCollection, view: UUID?, format: Format) async throws -> Data {
        if format == .json {
            guard view == nil else { throw CollectionExportError.unavailable }
            return try CollectionExport.editable(item)
        }
        let output = try CollectionExport(item, scope: view.map(CollectionExport.Scope.view) ?? .complete)
        switch format {
        case .csv: return try output.csv()
        case .markdown: return try output.markdown()
        case .rtf, .pdf:
            let string = NSAttributedString(string: try output.readableText(), attributes: [
                .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black
            ])
            if format == .rtf { return try rtf(string) }
            return try pdf(string)
        case .json: throw CollectionExportError.unavailable
        }
    }

    private static func rtf(_ string: NSAttributedString) throws -> Data {
        try string.data(from: NSRange(location: 0, length: string.length),
                        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    private static func pdf(_ string: NSAttributedString) throws -> Data {
        let frameSetter = CTFramesetterCreateWithAttributedString(string as CFAttributedString)
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let path = CGPath(rect: bounds.insetBy(dx: 42, dy: 48), transform: nil)
        var offset = 0
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            while offset < string.length && !Task.isCancelled {
                let frame = CTFramesetterCreateFrame(frameSetter, CFRange(location: offset, length: 0), path, nil)
                let count = CTFrameGetVisibleStringRange(frame).length
                guard count > 0 else { break }
                context.beginPage()
                let cg = context.cgContext
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: bounds.height)
                cg.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, cg)
                cg.restoreGState()
                offset += count
            }
        }
        try Task.checkCancellation()
        guard offset == string.length, !data.isEmpty else { throw CollectionExportError.rendering }
        return data
    }

    static func checkedPlacement(_ link: CollectionReference, in note: VeritasDocument) throws -> CollectionPlacement {
        let placement = link.position(in: note)
        switch (note.layoutMode, placement.anchor) {
        case (.textDocument, .text(let offset)) where offset >= 0:
            return placement
        case (.whiteboard, .canvas(let center)) where center.x.isFinite && center.y.isFinite:
            return placement
        case (.singlePage, .page(let id, let center)), (.seamless, .page(let id, let center)):
            guard center.x.isFinite, center.y.isFinite, note.pages.contains(where: { $0.id == id }) else {
                throw CollectionExportError.missingPage
            }
            return placement
        default:
            throw CollectionExportError.missingPage
        }
    }

    /// Used only for an explicit export from Manage Collections. The caller's
    /// note and the standard export, archive and backup paths remain unchanged.
    static func noteData(_ source: VeritasDocument, links: [CollectionReference], store: VeritasLibraryStore,
                         matchTheme: Bool, format: Format) async throws -> Data {
        guard !links.isEmpty, Set(links.map(\.id)).count == links.count,
              links.allSatisfy({ source.collectionReferences.contains($0) }) else {
            throw CollectionPlacementError.stale
        }
        let placements = try links.map { try checkedPlacement($0, in: source) }
        let keys = Set(links.map(CollectionPreview.Key.init))
        let previews = try await CollectionPreview.load(keys, from: store.collections, forExport: true)
        var copy = source
        var insertions = [(Int, String)]()
        for (link, placement) in zip(links, placements) {
            try Task.checkCancellation()
            guard let preview = previews[.init(link)] else { throw CollectionExportError.unavailable }
            guard case .available(let sample) = preview, sample.exportRevision != nil else {
                throw CollectionExportError.unavailable
            }
            var lines = [preview.title + " · \(sample.count) records"]
            if !sample.headings.isEmpty { lines.append(sample.headings.joined(separator: " | ")) }
            for (i, row) in sample.rows.enumerated() {
                let label = sample.columns.indices.contains(i) ? sample.columns[i] + " · " : ""
                lines.append(label + row.joined(separator: " | "))
            }
            if source.layoutMode == .textDocument {
                let safe = format == .markdown ? lines.map(CollectionExport.escapeMarkdown) : lines
                insertions.append((placement.textIndex, "\n\n" + safe.joined(separator: "\n") + "\n\n"))
            } else {
                guard let rect = placement.rect(in: source) else { throw CollectionExportError.missingPage }
                let page = source.layoutMode == .whiteboard ? 0 : VeritasPageLayout.pageIndex(pages: source.pages, atY: rect.midY)
                var table = VeritasTableObject(rect: rect, rows: lines.count, columns: 1, pageIndex: page)
                for i in lines.indices {
                    table.cells[i].text = lines[i]
                    table.cells[i].fontSize = 11
                    table.cells[i].isBold = i == 0
                }
                copy.tables.append(table)
            }
        }
        if !insertions.isEmpty {
            copy = try await insertingPreviews(insertions, into: copy)
        }
        try Task.checkCancellation()
        let rendered: Data?
        switch format {
        case .pdf:
            rendered = PDFAndExportManager.exportVectorPDF(document: copy, assetDirectory: store.assetDirectory(for: source.id),
                stickersDirectory: store.stickersDirectory, contentMatchesTheme: matchTheme, shouldCancel: { Task.isCancelled })
        case .rtf where source.layoutMode == .textDocument:
            rendered = PDFAndExportManager.exportTextDocumentRTF(document: copy)
        case .markdown where source.layoutMode == .textDocument:
            rendered = PDFAndExportManager.exportTextDocumentMarkdown(document: copy)
        default: throw CollectionExportError.unavailable
        }
        try Task.checkCancellation()
        guard let rendered, !rendered.isEmpty else { throw CollectionExportError.rendering }
        let latest = try await CollectionPreview.load(keys, from: store.collections, forExport: true)
        try Task.checkCancellation()
        guard latest == previews else { throw CollectionPlacementError.stale }
        return rendered
    }

    /// Work in live TextKit coordinates before serializing the export copy.
    @MainActor
    static func insertingPreviews(_ insertions: [(Int, String)], into source: VeritasDocument) throws -> VeritasDocument {
        let body: NSMutableAttributedString
        if let data = source.richBodyRTFData {
            body = try NSMutableAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil)
            TextBlockRTF.restoreDividers(in: body, isDark: source.paperColor.isDarkPaper, width: 516)
        } else {
            body = NSMutableAttributedString(string: source.richBodyPlainText)
        }
        // Validate all positions against the original live string. A later insertion
        // must never make an invalid offset appear valid.
        let original = body.string as NSString
        for (offset, _) in insertions {
            guard (0...original.length).contains(offset),
                  offset == original.length || original.rangeOfComposedCharacterSequence(at: offset).location == offset
            else { throw CollectionPlacementError.stale }
        }
        var copy = source
        var structure = source.textBlocks.map { TextBlockIndex(body.string, saved: $0) }
        guard structure?.blocks == source.textBlocks else { throw CollectionExportError.rendering }
        for (index, text) in insertions.reversed().sorted(by: { $0.0 > $1.0 }) {
            try Task.checkCancellation()
            let position = index
            let range = NSRange(location: position, length: 0)
            structure?.replace(range, with: text)
            func shift(_ offset: Int) -> Int {
                CollectionPlacement.shiftedTextIndex(offset, replacing: range, withLength: text.utf16.count)
            }
            for i in copy.images.indices where copy.images[i].isAnchored {
                copy.images[i].anchorCharIndex = copy.images[i].anchorCharIndex.map(shift)
            }
            for i in copy.tables.indices where copy.tables[i].isAnchored {
                copy.tables[i].anchorCharIndex = copy.tables[i].anchorCharIndex.map(shift)
            }
            body.insert(NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 12)]), at: position)
        }
        copy.textBlocks = structure?.blocks
        let (encoded, plain) = TextBlockRTF.prepare(body)
        copy.richBodyPlainText = plain
        copy.richBodyRTFData = try rtf(encoded)
        return copy
    }
}
