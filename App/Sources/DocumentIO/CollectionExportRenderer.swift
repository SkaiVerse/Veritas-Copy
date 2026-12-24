import Foundation
import UIKit
import CoreText
import DocumentModel

enum CollectionExportRenderer {
    enum Format: String, CaseIterable, Sendable {
        case pdf = "PDF", csv = "CSV", markdown = "Markdown", rtf = "Rich Text", json = "Editable JSON"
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

    /// Used only for an explicit export from Manage Collections. The caller's
    /// note and the standard export, archive and backup paths remain unchanged.
    static func noteData(_ source: VeritasDocument, links: [CollectionReference], store: VeritasLibraryStore,
                         matchTheme: Bool, format: Format) async throws -> Data {
        guard !links.isEmpty, links.allSatisfy({ source.collectionReferences.contains($0) }) else {
            throw CollectionPlacementError.stale
        }
        let previews = try await CollectionPreview.load(Set(links.map(CollectionPreview.Key.init)),
                                                         from: store.collections, forExport: true)
        var copy = source
        var insertions = [(Int, String)]()
        for link in links {
            try Task.checkCancellation()
            let placement = link.position(in: source)
            guard let preview = previews[.init(link)] else { throw CollectionExportError.unavailable }
            var lines = [preview.title]
            if case .available(let sample) = preview {
                lines[0] += " · \(sample.count) records"
                if !sample.headings.isEmpty { lines.append(sample.headings.joined(separator: " | ")) }
                for (i, row) in sample.rows.enumerated() {
                    let label = sample.columns.indices.contains(i) ? sample.columns[i] + " · " : ""
                    lines.append(label + row.joined(separator: " | "))
                }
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
            let body: NSMutableAttributedString
            if let data = source.richBodyRTFData {
                body = try NSMutableAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                     documentAttributes: nil)
            } else {
                body = NSMutableAttributedString(string: source.richBodyPlainText)
            }
            for (index, text) in insertions.reversed().sorted(by: { $0.0 > $1.0 }) {
                let offset = min(max(0, index), body.length)
                let position = offset == body.length ? offset : (body.string as NSString).rangeOfComposedCharacterSequence(at: offset).location
                body.insert(NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 12)]), at: position)
            }
            copy.richBodyPlainText = body.string
            copy.richBodyRTFData = try rtf(body)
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
        return rendered
    }
}
