import Foundation
import UIKit
import DocumentModel
import FileParsers

/// Imports non-PDF documents (TXT, CSV, RTF, EPUB, FB2, MOBI/PRC, DOCX, XLSX,
/// PPTX) into Veritas notes.
///
/// Books (EPUB / FB2 / MOBI) are paginated into a text-selectable PDF and
/// imported as page-based notes, so they read and annotate exactly like an
/// imported PDF. TXT/CSV/RTF/DOCX become editable `textDocument` notes, and
/// XLSX/PPTX become page-based notes for ink annotation. PDFs keep their
/// existing dedicated path in `PDFAndExportManager` and are untouched.
enum TextAndEbookImportManager {

    /// Extensions offered by the library import picker.
    static let supportedExtensions: Set<String> = [
        "txt", "csv", "rtf",
        "fb2", "zip",
        "mobi", "prc", "azw",
        "epub",
        "docx", "xlsx", "pptx"
    ]

    /// Legacy binary Office formats: recognised so the picker can show a clear
    /// "save it as .docx/.xlsx/.pptx" message instead of failing silently.
    static let legacyExtensions: Set<String> = ["doc", "xls", "ppt"]

    static func handles(extension ext: String) -> Bool {
        let lowered = ext.lowercased()
        return supportedExtensions.contains(lowered) || legacyExtensions.contains(lowered)
    }

    /// Book containers that are laid out into page-based notes (identical to a PDF import:
    /// page flip, Reading Mode, ink, word selection). Used by the in-note "Import Book" picker.
    static let bookExtensions: Set<String> = ["epub", "fb2", "mobi", "prc", "azw", "zip"]

    /// Builds a ready-to-save note for `fileURL`. Throws `FileParseError` with a
    /// user-presentable `errorDescription`.
    static func makeDocument(fileURL: URL,
                             fallbackTitle: String,
                             subjectId: UUID?,
                             store: VeritasLibraryStore,
                             shouldCancel: (@Sendable () -> Bool)? = nil) throws -> VeritasDocument {
        if shouldCancel?() == true { throw CancellationError() }
        let ext = fileURL.pathExtension.lowercased()
        let cleanTitle = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanTitle.isEmpty ? "Imported Document" : cleanTitle

        switch ext {
        case "txt":
            let data = try readData(fileURL)
            let parsed = try PlainTextImporter.textDocument(from: data, fallbackTitle: title)
            return try textDocument(from: parsed, title: parsed.title ?? title, subjectId: subjectId, store: store)

        case "csv":
            let data = try readData(fileURL)
            let workbook = try PlainTextImporter.workbook(fromCSV: data, sheetName: title)
            var parsed = ParsedTextDocument(title: title)
            parsed.blocks = csvBlocks(workbook)
            return try textDocument(from: parsed, title: title, subjectId: subjectId, store: store)

        case "rtf":
            let data = try readData(fileURL)
            return try textDocument(fromRTF: data, title: title, subjectId: subjectId)

        case "fb2":
            let data = try readData(fileURL)
            let parsed = try FB2Parser.parse(data)
            return try bookDocument(from: parsed, title: parsed.title ?? title, subjectId: subjectId, store: store, shouldCancel: shouldCancel)

        case "epub":
            let data = try readData(fileURL)
            let parsed = try EPUBParser.parse(data)
            return try bookDocument(from: parsed, title: parsed.title ?? title, subjectId: subjectId, store: store, shouldCancel: shouldCancel)

        case "mobi", "prc", "azw":
            let data = try readData(fileURL)
            guard MOBIParser.looksLikeMOBI(data) else {
                throw FileParseError.corruptFile("not a Mobipocket file")
            }
            let parsed = try MOBIParser.parse(data)
            return try bookDocument(from: parsed, title: parsed.title ?? title, subjectId: subjectId, store: store, shouldCancel: shouldCancel)

        case "docx":
            let data = try readData(fileURL)
            let parsed = try DOCXParser.parse(data)
            return try textDocument(from: parsed, title: parsed.title ?? title, subjectId: subjectId, store: store)

        case "xlsx":
            let data = try readData(fileURL)
            let workbook = try XLSXParser.parse(data)
            return try pageDocument(fromWorkbook: workbook, title: title, subjectId: subjectId)

        case "pptx":
            let data = try readData(fileURL)
            let presentation = try PPTXParser.parse(data)
            return try pageDocument(fromPresentation: presentation, title: title, subjectId: subjectId, store: store, shouldCancel: shouldCancel)

        case "zip":
            // `.fb2.zip` books: only accepted when the archive actually contains
            // a FictionBook, so backup/other archives fall through to a clear error.
            let data = try readData(fileURL)
            return try bookDocumentFromZippedFB2(data, title: title, subjectId: subjectId, store: store, shouldCancel: shouldCancel)

        case "doc", "xls", "ppt":
            throw FileParseError.legacyOfficeFormat(ext)

        default:
            throw FileParseError.unsupportedFormat(ext.isEmpty ? "file" : ext)
        }
    }

    // MARK: - Text-like notes

    private static func textDocument(from parsed: ParsedTextDocument,
                                     title: String,
                                     subjectId: UUID?,
                                     store: VeritasLibraryStore) throws -> VeritasDocument {
        let (attributed, imageAnchors) = makeAttributedString(from: parsed)
        let plain = attributed.string

        var document = VeritasDocument(
            title: title,
            subjectId: subjectId,
            layoutMode: .textDocument,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: [VeritasPage(index: 0, width: 612, height: 792)],
            richBodyRTFData: rtfData(from: attributed),
            richBodyPlainText: plain
        )

        // Images are stored content-addressed and anchored into the body so the
        // rich-text editor keeps them inline with the surrounding text.
        let maxAnchor = max(0, (plain as NSString).length)
        for anchor in imageAnchors {
            guard let parsedImage = parsed.images.first(where: { $0.id == anchor.id }) else { continue }
            guard let uiImage = PDFAndExportManager.downsampledImage(data: parsedImage.data, maxPixelEdge: 2048.0) else { continue }
            let prepared = PDFAndExportManager.preparedImageAssetData(from: uiImage, maxPixelEdge: 2048.0)
            let assetBytes = prepared?.data ?? parsedImage.data
            let assetExt = prepared?.fileExtension ?? parsedImage.fileExtension
            let filename = try store.importDeduplicatedAssetDataOrThrow(assetBytes, fileExtension: assetExt)
            let width = min(max(160.0, 320.0), max(160.0, Double(uiImage.size.width)))
            let aspect = uiImage.size.width > 1 ? Double(uiImage.size.height) / Double(uiImage.size.width) : 0.75
            let height = min(max(80.0, width * aspect), 420.0)
            document.images.append(VeritasImageObject(
                assetFilename: filename,
                rect: RectD(x: 24, y: 24, width: width, height: height),
                pageIndex: 0,
                textWrapMode: .breakText,
                placement: .anchored,
                anchorCharIndex: max(0, min(maxAnchor, anchor.charIndex))
            ))
        }

        document.modifiedAt = Date()
        return document
    }

    private static func textDocument(fromRTF data: Data,
                                     title: String,
                                     subjectId: UUID?) throws -> VeritasDocument {
        guard let attributed = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else {
            throw FileParseError.corruptFile("RTF")
        }

        // Re-serialise so the stored RTF matches the editor's expectations and
        // never carries unsupported attachment data.
        let rtf = rtfData(from: attributed) ?? data

        return VeritasDocument(
            title: title,
            subjectId: subjectId,
            layoutMode: .textDocument,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: [VeritasPage(index: 0, width: 612, height: 792)],
            richBodyRTFData: rtf,
            richBodyPlainText: attributed.string
        )
    }

    /// `.fb2.zip` sometimes wraps a FictionBook whose cover lives in sibling
    /// binaries, so the archive is scanned for the first parseable FB2.
    private static func bookDocumentFromZippedFB2(_ data: Data,
                                                  title: String,
                                                  subjectId: UUID?,
                                                  store: VeritasLibraryStore,
                                                  shouldCancel: (@Sendable () -> Bool)? = nil) throws -> VeritasDocument {
        let parsed = try parsedFB2FromZip(data)
        return try bookDocument(from: parsed,
                                title: parsed.title ?? title,
                                subjectId: subjectId,
                                store: store,
                                shouldCancel: shouldCancel)
    }

    private static func parsedFB2FromZip(_ data: Data) throws -> ParsedTextDocument {
        guard ZipArchiveReader.looksLikeZip(data) else {
            throw FileParseError.unsupportedFormat("zip")
        }
        let archive: ZipArchiveReader
        do {
            archive = try ZipArchiveReader(data: data)
        } catch {
            throw FileParseError.corruptFile("zip archive")
        }

        let candidates = archive.entryNames
            .filter { $0.lowercased().hasSuffix(".fb2") }
            .sorted { $0.count < $1.count }
        let fallback = archive.entryNames
            .filter { $0.lowercased().hasSuffix(".xml") }
            .sorted { $0.count < $1.count }

        for name in candidates + fallback {
            guard let payload = archive.dataIfPresent(name), !payload.isEmpty else { continue }
            if let parsed = try? FB2Parser.parse(payload) {
                return parsed
            }
        }
        throw FileParseError.unsupportedFormat("zip (no FictionBook inside)")
    }

    /// Parses a book container into its text/image model. `nil` for non-book extensions.
    private static func parsedBook(fileURL: URL) throws -> ParsedTextDocument? {
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "epub":
            return try EPUBParser.parse(try readData(fileURL))
        case "fb2":
            return try FB2Parser.parse(try readData(fileURL))
        case "mobi", "prc", "azw":
            let data = try readData(fileURL)
            guard MOBIParser.looksLikeMOBI(data) else {
                throw FileParseError.corruptFile("not a Mobipocket file")
            }
            return try MOBIParser.parse(data)
        case "zip":
            return try parsedFB2FromZip(try readData(fileURL))
        default:
            return nil
        }
    }

    // MARK: - Books (EPUB / FB2 / MOBI) → paginated PDF page note

    /// Lays a book out into a text-selectable PDF and imports it as a page-based
    /// note, so it reads and annotates exactly like an imported PDF. The book's
    /// cover (when the format exposes one) becomes the library note cover.
    private static func bookDocument(from parsed: ParsedTextDocument,
                                     title: String,
                                     subjectId: UUID?,
                                     store: VeritasLibraryStore,
                                     shouldCancel: (@Sendable () -> Bool)? = nil) throws -> VeritasDocument {
        guard let built = EBookPDFBuilder.buildPDF(from: parsed, title: title, shouldCancel: shouldCancel),
              !built.data.isEmpty else {
            if shouldCancel?() == true { throw CancellationError() }
            throw FileParseError.missingContent("book text layout")
        }
        AppLogManager.shared.log(.info, category: "IMPORT", "Prepared book '\(title)': pages=\(built.pageCount), toc=\(parsed.tableOfContents.count), blocks=\(parsed.blocks.count)")

        var document = VeritasDocument(
            title: title,
            subjectId: subjectId,
            layoutMode: .seamless,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: []
        )
        try PDFAndExportManager.appendFixedSizePDFPages(
            pdfData: built.data,
            displayName: title,
            pageCount: built.pageCount,
            pageSize: built.pageSize,
            to: &document,
            store: store
        )
        if document.pages.isEmpty {
            throw FileParseError.missingContent("book pages")
        }

        document.modifiedAt = Date()
        return document
    }

    struct PreparedBookPDF: Sendable {
        let title: String
        let pdfData: Data
        let pageCount: Int
        let pageSize: CGSize
        let coverImageData: Data?
        let coverImageExtension: String?
    }

    /// Parses a book container and renders its paginated PDF + cover off the main thread.
    static func prepareBookPDF(fileURL: URL, shouldCancel: (@Sendable () -> Bool)? = nil) throws -> PreparedBookPDF {
        if shouldCancel?() == true { throw CancellationError() }
        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
        guard let parsed = try parsedBook(fileURL: fileURL) else {
            let ext = fileURL.pathExtension.lowercased()
            throw FileParseError.unsupportedFormat(ext.isEmpty ? "file" : ext)
        }
        let title = (parsed.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (fallbackTitle.isEmpty ? "Book" : fallbackTitle)
        guard let built = EBookPDFBuilder.buildPDF(from: parsed, title: title, shouldCancel: shouldCancel),
              !built.data.isEmpty else {
            if shouldCancel?() == true { throw CancellationError() }
            throw FileParseError.missingContent("book text layout")
        }
        AppLogManager.shared.log(.info, category: "IMPORT", "Prepared book '\(title)': pages=\(built.pageCount), toc=\(parsed.tableOfContents.count), blocks=\(parsed.blocks.count)")
        var coverData: Data? = nil
        var coverExt: String? = nil
        if let coverID = parsed.coverImageID,
           let cover = parsed.images.first(where: { $0.id == coverID }),
           let coverImage = PDFAndExportManager.downsampledImage(data: cover.data, maxPixelEdge: 2048.0) {
            let preparedCover = PDFAndExportManager.preparedImageAssetData(from: coverImage, maxPixelEdge: 2048.0)
            coverData = preparedCover?.data ?? cover.data
            coverExt = preparedCover?.fileExtension ?? cover.fileExtension
        }
        return PreparedBookPDF(
            title: title,
            pdfData: built.data,
            pageCount: built.pageCount,
            pageSize: built.pageSize,
            coverImageData: coverData,
            coverImageExtension: coverExt
        )
    }

    /// Appends an already-paginated book into `document` (fast direct asset write + uniform page registration).
    @discardableResult
    static func appendPreparedBook(
        _ prepared: PreparedBookPDF,
        to document: inout VeritasDocument,
        assetDirectory: URL,
        preferredInsertionPage: Int? = nil,
        whiteboardVisibleCenter: Vec2? = nil,
        store: VeritasLibraryStore
    ) throws -> Int {
        try PDFAndExportManager.appendFixedSizePDFPages(
            pdfData: prepared.pdfData,
            displayName: prepared.title,
            pageCount: prepared.pageCount,
            pageSize: prepared.pageSize,
            to: &document,
            preferredInsertionPage: preferredInsertionPage,
            whiteboardVisibleCenter: whiteboardVisibleCenter,
            store: store
        )
    }

    /// Appends a book's paginated pages into an **existing** note, exactly like the
    /// in-note PDF import (page flip, Reading Mode, ink, word selection). Used by the
    /// Insert Media → Import Book path. Returns the index of the first inserted page.
    @discardableResult
    static func appendBookPages(
        fileURL: URL,
        to document: inout VeritasDocument,
        assetDirectory: URL,
        preferredInsertionPage: Int? = nil,
        whiteboardVisibleCenter: Vec2? = nil,
        store: VeritasLibraryStore
    ) throws -> Int {
        let prepared = try prepareBookPDF(fileURL: fileURL)
        return try appendPreparedBook(
            prepared,
            to: &document,
            assetDirectory: assetDirectory,
            preferredInsertionPage: preferredInsertionPage,
            whiteboardVisibleCenter: whiteboardVisibleCenter,
            store: store
        )
    }

    // MARK: - Page-based notes (spreadsheets & slides)

    private static func pageDocument(fromWorkbook workbook: ParsedWorkbook,
                                     title: String,
                                     subjectId: UUID?) throws -> VeritasDocument {
        let rowsPerPage = 28
        var pages: [VeritasPage] = []
        var tables: [VeritasTableObject] = []
        var cumulativeY = 0.0

        for sheet in workbook.sheets {
            guard !sheet.rows.isEmpty else { continue }
            let columnCount = max(1, sheet.rows.map(\.count).max() ?? 1)
            let header = sheet.rows.first ?? []
            let body = Array(sheet.rows.dropFirst())
            let chunks: [[[String]]] = body.isEmpty ? [[]] : stride(from: 0, to: body.count, by: rowsPerPage).map {
                Array(body[$0..<min($0 + rowsPerPage, body.count)])
            }

            for chunk in chunks {
                let pageIndex = pages.count
                let width = max(612.0, min(1_400.0, Double(columnCount) * 92.0 + 48.0))
                let height = 792.0
                let pageTopY = cumulativeY
                cumulativeY += height + VeritasPageLayout.gap
                pages.append(VeritasPage(index: pageIndex, width: width, height: height))

                var grid: [[String]] = []
                if !header.isEmpty { grid.append(header) }
                grid.append(contentsOf: chunk)
                if grid.isEmpty { continue }

                let rowCount = grid.count
                let cells: [VeritasTableCell] = grid.enumerated().flatMap { rowIndex, row -> [VeritasTableCell] in
                    (0..<columnCount).map { columnIndex in
                        VeritasTableCell(
                            row: rowIndex,
                            col: columnIndex,
                            text: columnIndex < row.count ? row[columnIndex] : "",
                            fontSize: columnCount > 10 ? 11 : 13,
                            isBold: rowIndex == 0 && !header.isEmpty
                        )
                    }
                }

                tables.append(VeritasTableObject(
                    rect: RectD(x: 24, y: pageTopY + 24, width: width - 48, height: height - 48),
                    rows: rowCount,
                    columns: columnCount,
                    cells: cells,
                    pageIndex: pageIndex,
                    zOrder: 12,
                    placement: .floating
                ))
            }
        }

        if pages.isEmpty {
            throw FileParseError.missingContent("worksheet cells")
        }

        var document = VeritasDocument(
            title: title,
            subjectId: subjectId,
            layoutMode: .seamless,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: pages,
            tables: tables
        )
        document.modifiedAt = Date()
        return document
    }

    private static func pageDocument(fromPresentation presentation: ParsedPresentation,
                                     title: String,
                                     subjectId: UUID?,
                                     store: VeritasLibraryStore,
                                     shouldCancel: (@Sendable () -> Bool)? = nil) throws -> VeritasDocument {
        guard !presentation.slides.isEmpty else {
            throw FileParseError.missingContent("slides")
        }

        var pages: [VeritasPage] = []
        var textBoxes: [NoteTextBox] = []
        var images: [VeritasImageObject] = []
        var cumulativeY = 0.0
        var assetFilenameByImageID: [String: String] = [:]

        for (index, slide) in presentation.slides.enumerated() {
            if shouldCancel?() == true { throw CancellationError() }
            let width = max(320.0, min(2_000.0, Double(slide.size.width)))
            let height = max(240.0, min(2_000.0, Double(slide.size.height)))
            let pageTopY = cumulativeY
            cumulativeY += height + VeritasPageLayout.gap
            pages.append(VeritasPage(index: index, width: width, height: height))

            for frame in slide.textFrames {
                let text = frame.runs.map(\.text).joined()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }

                let rect = clamp(frame.frame,
                                 pageWidth: width,
                                 pageHeight: height)
                guard rect.width > 4, rect.height > 4 else { continue }

                textBoxes.append(NoteTextBox(
                    rect: RectD(x: rect.minX, y: pageTopY + rect.minY, width: rect.width, height: rect.height),
                    text: text,
                    fontSize: max(8, min(72, frame.fontSize)),
                    color: frame.textHexColor.flatMap(colorRGBA(fromHex:)) ?? .black,
                    isBold: frame.runs.contains { $0.bold },
                    isItalic: frame.runs.contains { $0.italic },
                    isUnderline: frame.runs.contains { $0.underline },
                    textAlignmentRaw: alignmentRaw(frame.alignment),
                    narrowMargins: true,
                    pageIndex: index,
                    zOrder: 10,
                    authoredPaperDark: false
                ))
            }

            for slideImage in slide.images {
                let rect = clamp(slideImage.frame, pageWidth: width, pageHeight: height)
                guard rect.width > 8, rect.height > 8 else { continue }
                let filename: String
                if let cached = assetFilenameByImageID[slideImage.image.id] {
                    filename = cached
                } else {
                    guard let uiImage = PDFAndExportManager.downsampledImage(data: slideImage.image.data, maxPixelEdge: 2048.0),
                          uiImage.size.width > 0, uiImage.size.height > 0 else { continue }
                    let preparedSlide = PDFAndExportManager.preparedImageAssetData(from: uiImage, maxPixelEdge: 2048.0)
                    let saved = try store.importDeduplicatedAssetDataOrThrow(
                        preparedSlide?.data ?? slideImage.image.data,
                        fileExtension: preparedSlide?.fileExtension ?? slideImage.image.fileExtension
                    )
                    assetFilenameByImageID[slideImage.image.id] = saved
                    filename = saved
                }
                images.append(VeritasImageObject(
                    assetFilename: filename,
                    rect: RectD(x: rect.minX, y: pageTopY + rect.minY, width: rect.width, height: rect.height),
                    pageIndex: index,
                    zOrder: -20,
                    textWrapMode: .wrapSquare,
                    placement: .floating
                ))
            }
        }

        var document = VeritasDocument(
            title: title,
            subjectId: subjectId,
            layoutMode: .seamless,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: pages,
            textBoxes: textBoxes,
            images: images
        )
        document.modifiedAt = Date()
        return document
    }

    // MARK: - Helpers

    private static func readData(_ url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw FileParseError.corruptFile(url.lastPathComponent)
        }
    }

    private static func colorRGBA(fromHex hex: String) -> ColorRGBA? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return ColorRGBA(
            r: Double((value >> 16) & 0xFF) / 255.0,
            g: Double((value >> 8) & 0xFF) / 255.0,
            b: Double(value & 0xFF) / 255.0,
            a: 1.0
        )
    }

    private static func alignmentRaw(_ alignment: ParsedTextAlignment) -> Int {
        switch alignment {
        case .leading: return 0
        case .center: return 1
        case .trailing: return 2
        }
    }

    private static func clamp(_ rect: CGRect, pageWidth: Double, pageHeight: Double) -> CGRect {
        let x = max(0, min(rect.minX, pageWidth - 24))
        let y = max(0, min(rect.minY, pageHeight - 24))
        let width = max(8, min(rect.width, pageWidth - x))
        let height = max(8, min(rect.height, pageHeight - y))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func csvBlocks(_ workbook: ParsedWorkbook) -> [ParsedBlock] {
        var blocks: [ParsedBlock] = []
        for sheet in workbook.sheets {
            let lines = sheet.rows.map { $0.joined(separator: "\t") }
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            blocks.append(.paragraph([ParsedRun(text: text)]))
        }
        return blocks
    }

    /// Builds the rich body plus the ordered inline image anchors (UTF-16 body
    /// offsets where each image should attach).
    private static func makeAttributedString(from parsed: ParsedTextDocument) -> (NSAttributedString, [(id: String, charIndex: Int)]) {
        let result = NSMutableAttributedString()
        var imageAnchors: [(id: String, charIndex: Int)] = []

        func append(_ text: String, font: UIFont, bold: Bool, italic: Bool, underline: Bool, alignment: NSTextAlignment) {
            guard !text.isEmpty else { return }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.black
            ]
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            paragraph.paragraphSpacing = 8
            attributes[.paragraphStyle] = paragraph
            if underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }

        func styledFont(size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
            var traits: UIFontDescriptor.SymbolicTraits = []
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            let base = UIFont.systemFont(ofSize: size)
            guard !traits.isEmpty else { return base }
            let descriptor = base.fontDescriptor.withSymbolicTraits(traits)
            return UIFont(descriptor: descriptor ?? base.fontDescriptor, size: size)
        }

        for block in parsed.blocks {
            switch block {
            case let .heading(level, runs):
                let size: CGFloat
                switch level {
                case 1: size = 26
                case 2: size = 22
                case 3: size = 19
                case 4: size = 17
                case 5: size = 16
                default: size = 15.5
                }
                let text = runs.map(\.text).joined() + "\n"
                append(text, font: styledFont(size: size, bold: true, italic: false), bold: true, italic: false, underline: false, alignment: .left)

            case let .paragraph(runs):
                let text = runs.map(\.text).joined() + "\n"
                let bold = runs.contains { $0.bold }
                let italic = runs.contains { $0.italic }
                let underline = runs.contains { $0.underline }
                append(text, font: styledFont(size: 15.5, bold: bold, italic: italic), bold: bold, italic: italic, underline: underline, alignment: .left)

            case let .listItem(ordered, depth, runs):
                let indent = String(repeating: "    ", count: max(0, depth))
                let bullet = ordered ? "1." : "•"
                let text = indent + bullet + " " + runs.map(\.text).joined() + "\n"
                let bold = runs.contains { $0.bold }
                let italic = runs.contains { $0.italic }
                append(text, font: styledFont(size: 15.5, bold: bold, italic: italic), bold: bold, italic: italic, underline: false, alignment: .left)

            case let .image(imageID):
                imageAnchors.append((id: imageID, charIndex: result.length))
            }
        }

        return (result, imageAnchors)
    }

    private static func rtfData(from attributed: NSAttributedString) -> Data? {
        let source: NSAttributedString = attributed.length > 0
            ? attributed
            : NSAttributedString(string: "", attributes: [.font: UIFont.systemFont(ofSize: 15.5), .foregroundColor: UIColor.black])
        let range = NSRange(location: 0, length: source.length)
        return try? source.data(
            from: range,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }
}
