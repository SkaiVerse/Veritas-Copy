import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Errors

/// User-presentable failures raised by the file parsers. `errorDescription`
/// strings are written to be shown directly in an alert/toast.
public enum FileParseError: Error, LocalizedError, Equatable {
    case unsupportedFormat(String)
    case legacyOfficeFormat(String)
    case drmProtected
    case unsupportedEbookVariant(String)
    case corruptFile(String)
    case fileTooLarge(String)
    case encodingFailure
    case missingContent(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedFormat(ext):
            return "The \(ext.uppercased()) format isn't supported yet."
        case let .legacyOfficeFormat(ext):
            let target: String
            switch ext.lowercased() {
            case "doc": target = ".docx"
            case "xls": target = ".xlsx"
            case "ppt": target = ".pptx"
            default: target = "a modern format"
            }
            return "Legacy \(ext.uppercased()) files aren't supported. Save it as \(target) and try again."
        case .drmProtected:
            return "This ebook is DRM protected and can't be imported."
        case let .unsupportedEbookVariant(variant):
            return "This ebook variant (\(variant)) isn't supported yet."
        case let .corruptFile(detail):
            return "The file appears to be damaged or unsupported (\(detail))."
        case let .fileTooLarge(detail):
            return "The file is too large to import (\(detail))."
        case .encodingFailure:
            return "The file's text encoding couldn't be read."
        case let .missingContent(detail):
            return "The file is missing expected content (\(detail))."
        }
    }
}

// MARK: - Rich text primitives

/// A run of styled text. Styling is intentionally limited to the flags the
/// Veritas rich-text editor can represent losslessly after RTF round-trips.
public struct ParsedRun: Equatable {
    public var text: String
    public var bold: Bool
    public var italic: Bool
    public var underline: Bool

    public init(text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.underline = underline
    }
}

/// An ordered block of document content.
public enum ParsedBlock {
    case heading(level: Int, runs: [ParsedRun])
    case paragraph([ParsedRun])
    case listItem(ordered: Bool, depth: Int, runs: [ParsedRun])
    case image(imageID: String)
}

/// Raw image bytes extracted from a container (FB2 `<binary>`, MOBI image
/// records, OOXML `media/`). The App layer stores these through the SHA-256
/// deduplicating asset store.
public struct ParsedImage: Equatable {
    public var id: String
    public var data: Data
    public var fileExtension: String

    public init(id: String, data: Data, fileExtension: String) {
        self.id = id
        self.data = data
        self.fileExtension = fileExtension
    }
}

/// A single chapter/section entry in a book's Table of Contents, mapped to a
/// zero-based block index inside `ParsedTextDocument.blocks`.
public struct ParsedTOCEntry: Equatable {
    public var title: String
    public var blockIndex: Int
    public var children: [ParsedTOCEntry]

    public init(title: String, blockIndex: Int, children: [ParsedTOCEntry] = []) {
        self.title = title
        self.blockIndex = blockIndex
        self.children = children
    }
}

/// A parsed text-based document (TXT/RTF-adjacent content, FB2, MOBI, DOCX, EPUB).
public struct ParsedTextDocument {
    public var title: String?
    public var author: String?
    public var blocks: [ParsedBlock]
    public var images: [ParsedImage]
    /// `id` of the entry in `images` that is this book's cover, when the format
    /// exposes one (FB2 `<coverpage>`, MOBI EXTH cover, EPUB `cover-image`).
    public var coverImageID: String?
    public var tableOfContents: [ParsedTOCEntry]

    public init(title: String? = nil,
                author: String? = nil,
                blocks: [ParsedBlock] = [],
                images: [ParsedImage] = [],
                coverImageID: String? = nil,
                tableOfContents: [ParsedTOCEntry] = []) {
        self.title = title
        self.author = author
        self.blocks = blocks
        self.images = images
        self.coverImageID = coverImageID
        self.tableOfContents = tableOfContents
    }

    /// Plain-text projection of every block, used for search indexing previews.
    public var plainText: String {
        var lines: [String] = []
        for block in blocks {
            switch block {
            case let .heading(_, runs), let .paragraph(runs):
                lines.append(runs.map(\.text).joined())
            case let .listItem(_, _, runs):
                lines.append(runs.map(\.text).joined())
            case .image:
                continue
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Spreadsheets

/// Only an explicit worksheet formula element supplies formula intent.
/// The cached value may be missing, empty, or older than the formula.
public struct ParsedCellFormula: Equatable {
    public let expression: String
    public let cachedValue: String?
    public let kind: String
    public let sharedIndex: String?

    public init(expression: String, cachedValue: String?, kind: String = "normal", sharedIndex: String? = nil) {
        self.expression = expression
        self.cachedValue = cachedValue
        self.kind = kind
        self.sharedIndex = sharedIndex
    }
}

public struct ParsedSheet: Equatable {
    public var name: String
    public var rows: [[String]]

    /// Zero-based worksheet row and column. CSV and literal strings leave this empty.
    public var formulas: [Int: [Int: ParsedCellFormula]]

    public init(name: String, rows: [[String]], formulas: [Int: [Int: ParsedCellFormula]] = [:]) {
        self.name = name
        self.rows = rows
        self.formulas = formulas
    }
}

public struct ParsedWorkbook {
    public var sheets: [ParsedSheet]

    public init(sheets: [ParsedSheet]) {
        self.sheets = sheets
    }
}

// MARK: - Presentations

public enum ParsedTextAlignment: String {
    case leading
    case center
    case trailing
}

/// A positioned text placeholder/box on a slide, in points with a top-left origin.
public struct ParsedTextFrame {
    public var frame: CGRect
    public var runs: [ParsedRun]
    public var fontSize: Double
    public var alignment: ParsedTextAlignment
    public var textHexColor: String?

    public init(frame: CGRect,
                runs: [ParsedRun],
                fontSize: Double = 18,
                alignment: ParsedTextAlignment = .leading,
                textHexColor: String? = nil) {
        self.frame = frame
        self.runs = runs
        self.fontSize = fontSize
        self.alignment = alignment
        self.textHexColor = textHexColor
    }
}

/// A positioned picture on a slide, in points with a top-left origin.
public struct ParsedSlideImage {
    public var frame: CGRect
    public var image: ParsedImage

    public init(frame: CGRect, image: ParsedImage) {
        self.frame = frame
        self.image = image
    }
}

public struct ParsedSlide {
    public var size: CGSize
    public var textFrames: [ParsedTextFrame]
    public var images: [ParsedSlideImage]

    public init(size: CGSize, textFrames: [ParsedTextFrame] = [], images: [ParsedSlideImage] = []) {
        self.size = size
        self.textFrames = textFrames
        self.images = images
    }
}

public struct ParsedPresentation {
    public var size: CGSize
    public var slides: [ParsedSlide]

    public init(size: CGSize, slides: [ParsedSlide]) {
        self.size = size
        self.slides = slides
    }
}

// MARK: - Small shared helpers

enum OOXMLUnit {
    /// English Metric Units per point (914400 EMU/inch, 72 points/inch).
    static let emuPerPoint: Double = 12700
    /// Twentieths of a point (twips) per point, used by DrawingML/WordprocessingML.
    static let twipsPerPoint: Double = 20

    static func points(fromEMU emu: Double) -> Double { emu / emuPerPoint }
    static func points(fromTwips twips: Double) -> Double { twips / twipsPerPoint }
}

enum ImageFormatSniffer {
    /// Best-effort file extension for raw image bytes, so the asset store keeps
    /// a meaningful `Assets/<sha256>.<ext>` name.
    static func fileExtension(for data: Data) -> String {
        let b = [UInt8](data.prefix(12))
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return "jpg" }
        if b.count >= 6, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return "gif" }
        if b.count >= 2, b[0] == 0x42, b[1] == 0x4D { return "bmp" }
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return "webp" }
        return "png"
    }
}
