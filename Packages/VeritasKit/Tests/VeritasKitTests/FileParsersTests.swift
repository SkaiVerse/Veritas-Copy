import XCTest
import Foundation
import Compression
@testable import FileParsers

// MARK: - Test helpers

/// Builds a classic (non-ZIP64) archive in memory so the ZIP reader can be
/// exercised with both stored and deflated entries.
private struct ZipFixtureBuilder {
    struct Item {
        let name: String
        let payload: Data
        let originalSize: Int
        let method: UInt16
    }

    private var items: [Item] = []

    mutating func add(_ name: String, string: String, deflated: Bool = true) {
        add(name, data: Data(string.utf8), deflated: deflated)
    }

    mutating func add(_ name: String, data: Data, deflated: Bool = true) {
        let compressed = deflated ? ZipFixtureBuilder.rawDeflate(data) : data
        let useDeflate = deflated && compressed.count < data.count
        items.append(Item(
            name: name,
            payload: useDeflate ? compressed : data,
            originalSize: data.count,
            method: useDeflate ? 8 : 0
        ))
    }

    func build() -> Data {
        var output = Data()
        var centralRecords: [(name: String, method: UInt16, compressed: Int, uncompressed: Int, offset: Int)] = []

        for item in items {
            let offset = output.count
            let nameBytes = Data(item.name.utf8)
            output.append(le32(0x0403_4B50))
            output.append(le16(20))
            output.append(le16(0))
            output.append(le16(Int(item.method)))
            output.append(le16(0))
            output.append(le16(0))
            output.append(le32(0))
            output.append(le32(item.payload.count))
            output.append(le32(item.originalSize))
            output.append(le16(nameBytes.count))
            output.append(le16(0))
            output.append(nameBytes)
            output.append(item.payload)
            centralRecords.append((item.name, item.method, item.payload.count, item.originalSize, offset))
        }

        let centralOffset = output.count
        for record in centralRecords {
            let nameBytes = Data(record.name.utf8)
            output.append(le32(0x0201_4B50))
            output.append(le16(20))
            output.append(le16(20))
            output.append(le16(0))
            output.append(le16(Int(record.method)))
            output.append(le16(0))
            output.append(le16(0))
            output.append(le32(0))
            output.append(le32(record.compressed))
            output.append(le32(record.uncompressed))
            output.append(le16(nameBytes.count))
            output.append(le16(0))
            output.append(le16(0))
            output.append(le16(0))
            output.append(le16(0))
            output.append(le32(0))
            output.append(le32(record.offset))
            output.append(nameBytes)
        }
        let centralSize = output.count - centralOffset

        output.append(le32(0x0605_4B50))
        output.append(le16(0))
        output.append(le16(0))
        output.append(le16(centralRecords.count))
        output.append(le16(centralRecords.count))
        output.append(le32(centralSize))
        output.append(le32(centralOffset))
        output.append(le16(0))
        return output
    }

    private func le16(_ value: Int) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    private func le32(_ value: Int) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ])
    }

    private static func rawDeflate(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        let capacity = data.count + 64
        var output = [UInt8](repeating: 0, count: capacity)
        let written = data.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return output.withUnsafeMutableBytes { destination -> Int in
                guard let target = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(target, capacity, base, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(output[0..<written]) : data
    }
}

private func pngBytes(_ seed: UInt8, count: Int = 64) -> Data {
    var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    for index in 8..<count { bytes.append(seed &+ UInt8(index % 200)) }
    return Data(bytes)
}

// MARK: - Tests

final class FileParsersTests: XCTestCase {

    // MARK: ZIP

    func testZipReaderReadsStoredAndDeflatedEntries() throws {
        var builder = ZipFixtureBuilder()
        builder.add("stored.txt", data: Data(repeating: 0x41, count: 400), deflated: false)
        builder.add("deflated.txt", string: String(repeating: "hello world ", count: 200), deflated: true)
        let archive = try ZipArchiveReader(data: builder.build())

        XCTAssertEqual(archive.entryNames.count, 2)
        XCTAssertEqual(try archive.data(forEntry: "stored.txt")?.count, 400)
        let deflated = try archive.data(forEntry: "deflated.txt")
        XCTAssertEqual(deflated.map { String(decoding: $0, as: UTF8.self) }, String(repeating: "hello world ", count: 200))
        XCTAssertNil(try archive.data(forEntry: "missing.txt"))
    }

    // MARK: Plain text

    func testPlainTextDecodingFallsBackAcrossEncodings() throws {
        let utf8 = try PlainTextImporter.textDocument(from: Data("Café\n\nSecond".utf8), fallbackTitle: "T")
        XCTAssertEqual(utf8.blocks.count, 2)

        let utf16 = "Hello UTF16".data(using: .utf16LittleEndian)!
        XCTAssertEqual(try PlainTextImporter.decodeText(utf16), "Hello UTF16")

        XCTAssertThrowsError(try PlainTextImporter.decodeText(Data())) { error in
            XCTAssertEqual(error as? FileParseError, .corruptFile("empty text file"))
        }
    }

    func testCSVParsingHandlesQuotesNewlinesAndSemicolons() {
        let rows = PlainTextImporter.parseCSVRows("a,b\n\"x,y\",\"line\nbreak\"\n")
        XCTAssertEqual(rows, [["a", "b"], ["x,y", "line\nbreak"]])

        let semicolon = PlainTextImporter.parseCSVRows("a;b;c\n1;2;3\n")
        XCTAssertEqual(semicolon.count, 2)
        XCTAssertEqual(semicolon[1], ["1", "2", "3"])
    }

    // MARK: FB2

    func testFB2ParsingExtractsStructureAndImages() throws {
        let png = pngBytes(7).base64EncodedString()
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
          <description><title-info>
            <book-title>Test Book</book-title>
            <author><first-name>Ada</first-name><last-name>Lovelace</last-name></author>
            <coverpage><image l:href="#cover.png"/></coverpage>
          </title-info></description>
          <body>
            <section>
              <title><p>Chapter One</p></title>
              <p>Plain <emphasis>italic</emphasis> and <strong>bold</strong> text.</p>
              <empty-line/>
              <p>Another paragraph</p>
            </section>
          </body>
          <binary id="cover.png" content-type="image/png">\(png)</binary>
        </FictionBook>
        """

        let document = try FB2Parser.parse(Data(xml.utf8))
        XCTAssertEqual(document.title, "Test Book")
        XCTAssertEqual(document.author, "Ada Lovelace")
        XCTAssertEqual(document.images.count, 1)
        XCTAssertEqual(document.images.first?.fileExtension, "png")
        XCTAssertEqual(document.coverImageID, "cover.png")

        guard case let .heading(level, runs)? = document.blocks.first else {
            return XCTFail("expected a heading first")
        }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(runs.first?.text, "Chapter One")

        // Inline styling must keep its position among the surrounding words.
        let paragraphText = document.blocks.compactMap { block -> String? in
            guard case let .paragraph(runs) = block else { return nil }
            return runs.map(\.text).joined()
        }.first
        XCTAssertEqual(paragraphText, "Plain italic and bold text.")

        let hasItalic = document.blocks.contains { block in
            if case let .paragraph(runs) = block {
                return runs.contains { $0.italic && $0.text.contains("italic") }
            }
            return false
        }
        XCTAssertTrue(hasItalic)
    }

    // MARK: EPUB

    private static func makeEPUBFixture(
        encryptionEntry: Bool = false,
        brokenChapter: Bool = false
    ) -> Data {
        var builder = ZipFixtureBuilder()
        builder.add("mimetype", string: "application/epub+zip", deflated: false)
        builder.add("META-INF/container.xml", string: """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """)
        if encryptionEntry {
            builder.add("META-INF/encryption.xml", string: """
            <?xml version="1.0"?>
            <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"/>
            """)
        }
        builder.add("OEBPS/content.opf", string: """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
            <dc:title>Test EPUB</dc:title>
            <dc:creator>Grace Hopper</dc:creator>
            <meta name="cover" content="cover-img"/>
          </metadata>
          <manifest>
            <item id="cover-img" href="images/cover.png" media-type="image/png"/>
            <item id="pic" href="images/pic.png" media-type="image/png"/>
            <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="ch1"/></spine>
        </package>
        """)
        builder.add("OEBPS/images/cover.png", data: pngBytes(3), deflated: false)
        builder.add("OEBPS/images/pic.png", data: pngBytes(9), deflated: false)
        let chapter = brokenChapter
            ? """
              <?xml version="1.0" encoding="utf-8"?>
              <html xmlns="http://www.w3.org/1999/xhtml"><body>
                <h1>Chapter One</h1>
                <p>Unescaped &amp; entity &nbsp; and a raw & ampersand</p>
              </body></html>
              """
            : """
              <?xml version="1.0" encoding="utf-8"?>
              <html xmlns="http://www.w3.org/1999/xhtml">
                <head><title>One</title></head>
                <body>
                  <h1>Chapter One</h1>
                  <p>Hello <strong>bold</strong> and <em>italic</em>&mdash;done.</p>
                  <ul><li>First</li><li>Second</li></ul>
                  <img src="../images/pic.png" alt="pic"/>
                </body>
              </html>
              """
        builder.add("OEBPS/text/ch1.xhtml", string: chapter)
        return builder.build()
    }

    func testEPUBParsingReadsSpineMetadataCoverAndImages() throws {
        let data = Self.makeEPUBFixture()
        XCTAssertTrue(EPUBParser.looksLikeEPUB(data))

        let document = try EPUBParser.parse(data)
        XCTAssertEqual(document.title, "Test EPUB")
        XCTAssertEqual(document.author, "Grace Hopper")
        XCTAssertEqual(document.coverImageID, "OEBPS/images/cover.png")

        guard case let .heading(level, runs)? = document.blocks.first else {
            return XCTFail("expected a heading first")
        }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(runs.map(\.text).joined(), "Chapter One")

        // Named entities (&mdash;) must decode, and inline styling must keep its
        // position among the surrounding words.
        let paragraph = document.blocks.compactMap { block -> [ParsedRun]? in
            guard case let .paragraph(runs) = block else { return nil }
            return runs
        }.first
        let paragraphText = paragraph?.map(\.text).joined() ?? ""
        XCTAssertEqual(paragraphText, "Hello bold and italic\u{2014}done.")
        XCTAssertTrue(paragraph?.contains { $0.bold && $0.text == "bold" } ?? false)
        XCTAssertTrue(paragraph?.contains { $0.italic && $0.text == "italic" } ?? false)

        let listItems = document.blocks.filter { block in
            if case .listItem = block { return true }
            return false
        }
        XCTAssertEqual(listItems.count, 2)

        let hasImageBlock = document.blocks.contains { block in
            if case .image = block { return true }
            return false
        }
        XCTAssertTrue(hasImageBlock)
        XCTAssertEqual(document.images.map(\.id), ["OEBPS/images/cover.png", "OEBPS/images/pic.png"])
    }

    func testEPUBFallsBackToStrippedTextForMalformedChapter() throws {
        let data = Self.makeEPUBFixture(brokenChapter: true)
        let document = try EPUBParser.parse(data)
        let text = document.plainText
        XCTAssertTrue(text.contains("Chapter One"), text)
        XCTAssertTrue(text.contains("ampersand"), text)
    }

    func testEPUBRejectsDRMProtectedBook() throws {
        let data = Self.makeEPUBFixture(encryptionEntry: true)
        XCTAssertThrowsError(try EPUBParser.parse(data)) { error in
            XCTAssertEqual(error as? FileParseError, .drmProtected)
        }
    }

    // MARK: DOCX

    func testWordDeclaredMainPartUsesPackageRootAndItsOwnRelationships() throws {
        let type = "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
        let image = pngBytes(3)
        func package(_ path: String, entries: [String]) -> Data {
            var builder = ZipFixtureBuilder()
            builder.add("[Content_Types].xml", string:
                "<Types><Override PartName=\"\(path)\" ContentType=\"\(type)\"/></Types>")
            builder.add("nested/word/document.xml", string: "<document><body><p><r><t>Wrong</t></r></p></body></document>")
            for name in entries {
                builder.add(name, string: """
                <document><body><p><r><t>Right</t><drawing><blip embed="figure1"/></drawing></r></p></body></document>
                """)
                builder.add("word/_rels/\((name as NSString).lastPathComponent).rels", string:
                    #"<Relationships><Relationship Id="figure1" Target="media/photo.png"/></Relationships>"#)
            }
            builder.add("word/media/photo.png", data: image)
            return builder.build()
        }

        for name in ["word/document.xml", "word/custom.xml"] {
            for path in [name, "/" + name] {
                let result = try DOCXParser.parse(package(path, entries: [name]))
                XCTAssertEqual(result.plainText, "Right")
                XCTAssertEqual(result.images.map(\.data), [image])
            }
        }
        XCTAssertThrowsError(try DOCXParser.parse(package("/word/document.xml", entries: [])))
        XCTAssertThrowsError(try DOCXParser.parse(package("/word/document.xml",
                                                          entries: ["word/document.xml", "word/DOCUMENT.XML"])))
        for invalid in ["//word/document.xml", "../word/document.xml", "/word/../word/document.xml"] {
            XCTAssertThrowsError(try DOCXParser.parse(package(invalid, entries: ["word/document.xml"])))
        }
    }

    func testDOCXParsingExtractsHeadingsRunsListsTablesAndImages() throws {
        let documentXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
                    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
                    xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
                    xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
          <w:body>
            <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Doc Title</w:t></w:r></w:p>
            <w:p><w:r><w:t xml:space="preserve">Hello </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>bold</w:t></w:r></w:p>
            <w:p><w:pPr><w:numPr><w:ilvl w:val="1"/></w:numPr></w:pPr><w:r><w:t>bullet item</w:t></w:r></w:p>
            <w:tbl><w:tr><w:tc><w:p><w:r><w:t>A1</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B1</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
            <w:p><w:r><w:drawing><wp:inline><a:blip r:embed="rId9"/></wp:inline></w:drawing></w:r></w:p>
          </w:body>
        </w:document>
        """
        let stylesXML = """
        <?xml version="1.0"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
          <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/></w:style>
        </w:styles>
        """
        let relsXML = """
        <?xml version="1.0"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId9" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.png"/>
        </Relationships>
        """
        let coreXML = """
        <?xml version="1.0"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
                           xmlns:dc="http://purl.org/dc/elements/1.1/">
          <dc:title>Core Title</dc:title>
        </cp:coreProperties>
        """

        var builder = ZipFixtureBuilder()
        builder.add("word/document.xml", string: documentXML)
        builder.add("word/styles.xml", string: stylesXML)
        builder.add("word/_rels/document.xml.rels", string: relsXML)
        builder.add("docProps/core.xml", string: coreXML)
        builder.add("word/media/image1.png", data: pngBytes(3))

        let document = try DOCXParser.parse(builder.build())
        XCTAssertEqual(document.title, "Core Title")
        XCTAssertEqual(document.images.count, 1)

        guard case let .heading(level, headingRuns)? = document.blocks.first else {
            return XCTFail("expected heading")
        }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(headingRuns.first?.text, "Doc Title")

        let paragraph = document.blocks.compactMap { block -> [ParsedRun]? in
            if case let .paragraph(runs) = block { return runs }
            return nil
        }.first
        XCTAssertEqual(paragraph?.map(\.text).joined(), "Hello bold")
        XCTAssertEqual(paragraph?.last?.bold, true)

        let hasList = document.blocks.contains { block in
            if case let .listItem(_, depth, _) = block { return depth == 1 }
            return false
        }
        XCTAssertTrue(hasList)

        let hasTableRow = document.blocks.contains { block in
            if case let .paragraph(runs) = block { return runs.map(\.text).joined() == "A1\tB1" }
            return false
        }
        XCTAssertTrue(hasTableRow)

        let hasImageBlock = document.blocks.contains { block in
            if case .image = block { return true }
            return false
        }
        XCTAssertTrue(hasImageBlock)
    }

    // MARK: XLSX

    func testXLSXParsingExtractsSharedInlineAndNumericCells() throws {
        let workbookXML = """
        <?xml version="1.0"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
                  xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets><sheet name="Data" sheetId="1" r:id="rId1"/></sheets>
        </workbook>
        """
        let workbookRels = """
        <?xml version="1.0"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
        </Relationships>
        """
        let sharedStrings = """
        <?xml version="1.0"?>
        <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="2" uniqueCount="2">
          <si><t>Name</t></si>
          <si><r><t>Sc</t></r><r><t>ore</t></r></si>
        </sst>
        """
        let sheetXML = """
        <?xml version="1.0"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData>
            <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>
            <row r="2"><c r="A2"><v>42</v></c><c r="B2" t="inlineStr"><is><t>inline</t></is></c></row>
          </sheetData>
        </worksheet>
        """

        var builder = ZipFixtureBuilder()
        builder.add("xl/workbook.xml", string: workbookXML)
        builder.add("xl/_rels/workbook.xml.rels", string: workbookRels)
        builder.add("xl/sharedStrings.xml", string: sharedStrings)
        builder.add("xl/worksheets/sheet1.xml", string: sheetXML)

        let workbook = try XLSXParser.parse(builder.build())
        XCTAssertEqual(workbook.sheets.count, 1)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        XCTAssertEqual(sheet.name, "Data")
        XCTAssertEqual(sheet.rows.count, 2)
        XCTAssertEqual(sheet.rows[0], ["Name", "Score"])
        XCTAssertEqual(sheet.rows[1], ["42", "inline"])
    }

    // MARK: PPTX

    func testPPTXParsingExtractsSlideSizeTextFramesAndPictures() throws {
        let presentationXML = """
        <?xml version="1.0"?>
        <p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
                        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <p:sldSz cx="9144000" cy="6858000"/>
          <p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst>
        </p:presentation>
        """
        let presentationRels = """
        <?xml version="1.0"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>
        </Relationships>
        """
        let slideXML = """
        <?xml version="1.0"?>
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
               xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
               xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <p:cSld><p:spTree>
            <p:sp>
              <p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>
              <p:spPr><a:xfrm><a:off x="914400" y="457200"/><a:ext cx="7315200" cy="1143000"/></a:xfrm></p:spPr>
              <p:txBody><a:p><a:r><a:rPr b="1" sz="3200"/><a:t>Slide Title</a:t></a:r></a:p></p:txBody>
            </p:sp>
            <p:pic>
              <p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1270000" cy="1270000"/></a:xfrm></p:spPr>
              <p:blipFill><a:blip r:embed="rId1"/></p:blipFill>
            </p:pic>
          </p:spTree></p:cSld>
        </p:sld>
        """
        let slideRels = """
        <?xml version="1.0"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>
        </Relationships>
        """

        var builder = ZipFixtureBuilder()
        builder.add("ppt/presentation.xml", string: presentationXML)
        builder.add("ppt/_rels/presentation.xml.rels", string: presentationRels)
        builder.add("ppt/slides/slide1.xml", string: slideXML)
        builder.add("ppt/slides/_rels/slide1.xml.rels", string: slideRels)
        builder.add("ppt/media/image1.png", data: pngBytes(9))

        let presentation = try PPTXParser.parse(builder.build())
        XCTAssertEqual(presentation.slides.count, 1)
        XCTAssertEqual(presentation.size.width, 720, accuracy: 0.5)
        XCTAssertEqual(presentation.size.height, 540, accuracy: 0.5)

        let slide = try XCTUnwrap(presentation.slides.first)
        XCTAssertEqual(slide.textFrames.count, 1)
        let frame = try XCTUnwrap(slide.textFrames.first)
        XCTAssertEqual(frame.runs.map(\.text).joined(), "Slide Title")
        XCTAssertEqual(frame.fontSize, 32, accuracy: 0.01)
        XCTAssertEqual(frame.frame.minX, 72, accuracy: 0.5)
        XCTAssertEqual(slide.images.count, 1)
        let slideImage = try XCTUnwrap(slide.images.first)
        XCTAssertEqual(slideImage.frame.width, 100, accuracy: 0.5)
    }

    // MARK: MOBI

    func testMOBIParsingDecompressesTextAndReadsMetadata() throws {
        let html = "<html><body><h1>Chapter One</h1><p>Hello <b>world</b>!</p><p>Second para</p><img recindex=\"1\"/></body></html>"
        let data = try Self.makeMOBIFixture(html: html, title: "My Book", author: "Jane Doe")

        let document = try MOBIParser.parse(data)
        XCTAssertEqual(document.title, "My Book")
        XCTAssertEqual(document.author, "Jane Doe")
        XCTAssertEqual(document.images.count, 1)

        guard case let .heading(level, runs)? = document.blocks.first else {
            return XCTFail("expected heading")
        }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(runs.map(\.text).joined(), "Chapter One")

        let hasBold = document.blocks.contains { block in
            if case let .paragraph(runs) = block {
                return runs.contains { $0.bold && $0.text == "world" }
            }
            return false
        }
        XCTAssertTrue(hasBold)

        let hasImageBlock = document.blocks.contains { block in
            if case .image = block { return true }
            return false
        }
        XCTAssertTrue(hasImageBlock)
    }

    func testMOBIRejectsDRMAndUnsupportedCompression() throws {
        let html = "<p>Secret</p>"

        var drm = try Self.makeMOBIFixture(html: html, title: "X", author: nil)
        var drmBytes = [UInt8](drm)
        // encryption type at PalmDOC header offset 12 within record 0
        let recordZero = 78 + 3 * 8
        drmBytes[recordZero + 12] = 0
        drmBytes[recordZero + 13] = 2
        drm = Data(drmBytes)
        XCTAssertThrowsError(try MOBIParser.parse(drm)) { error in
            XCTAssertEqual(error as? FileParseError, .drmProtected)
        }

        var huff = try Self.makeMOBIFixture(html: html, title: "X", author: nil)
        var huffBytes = [UInt8](huff)
        // compression type 17480 (0x4448) at PalmDOC header offset 0
        huffBytes[recordZero] = 0x44
        huffBytes[recordZero + 1] = 0x48
        huff = Data(huffBytes)
        XCTAssertThrowsError(try MOBIParser.parse(huff)) { error in
            XCTAssertEqual(error as? FileParseError, .unsupportedEbookVariant("HUFF/CDIC compression"))
        }
    }

    func testPalmDocDecompressionHandlesBackReferences() {
        // "abc" literal run, then a back-reference: distance 3, length 3.
        let pair = ((3 << 3) | (3 - 3))
        let encoded: [UInt8] = [0x03, 0x61, 0x62, 0x63, UInt8(0x80 | (pair >> 8)), UInt8(pair & 0xFF)]
        XCTAssertEqual(MOBIParser.palmDocDecompress(encoded), Array("abcabc".utf8))
    }

    func testTrailingDataSizeAccountsForFlags() {
        // A single trailing entry: length byte with the high bit set (0x85 → 5).
        let bytes: [UInt8] = [0x41, 0x42, 0x43, 0x85]
        XCTAssertEqual(MOBIParser.trailingDataSize(bytes: bytes, flags: 0x02), 5)
        XCTAssertEqual(MOBIParser.trailingDataSize(bytes: bytes, flags: 0x00), 0)
    }

    // MARK: MOBI fixture construction

    private static func makeMOBIFixture(html: String, title: String, author: String?) throws -> Data {
        let textBytes = [UInt8](html.utf8)
        let imageBytes = [UInt8](pngBytes(11))

        // EXTH block (author only) so metadata parsing is exercised.
        var exth: [UInt8] = [UInt8]("EXTH".utf8)
        var exthRecords: [UInt8] = []
        var recordCount = 0
        if let author {
            let value = [UInt8](author.utf8)
            recordCount += 1
            exthRecords += be32(100)
            exthRecords += be32(8 + value.count)
            exthRecords += value
        }
        exth += be32(12 + exthRecords.count)
        exth += be32(recordCount)
        exth += exthRecords

        let titleBytes = [UInt8](title.utf8)

        var record0 = [UInt8](repeating: 0, count: 16 + 232)
        // PalmDOC header
        put16(2, into: &record0, at: 0)                 // compression = PalmDoc
        put32(textBytes.count, into: &record0, at: 4)   // text length
        put16(1, into: &record0, at: 8)                 // text record count
        put16(4096, into: &record0, at: 10)             // record size
        put16(0, into: &record0, at: 12)                // encryption = none
        // MOBI header (starts at 16)
        record0[16] = 0x4D; record0[17] = 0x4F; record0[18] = 0x42; record0[19] = 0x49  // "MOBI"
        put32(232, into: &record0, at: 20)              // header length
        put32(2, into: &record0, at: 24)                // mobi type = book
        put32(1252, into: &record0, at: 28)             // text encoding = cp1252
        put32(6, into: &record0, at: 36)                // file version
        put32(2, into: &record0, at: 108)               // first image index
        put32(0x40, into: &record0, at: 128)            // EXTH present
        put16(0, into: &record0, at: 242)               // trailing data flags (0 = none)

        record0 += exth
        let nameOffset = record0.count
        record0 += titleBytes
        put32(nameOffset, into: &record0, at: 84)
        put32(titleBytes.count, into: &record0, at: 88)

        let records: [[UInt8]] = [record0, textBytes, imageBytes]

        var output = [UInt8](repeating: 0, count: 32)
        output += [0, 0]                       // attributes
        output += be16(0)                      // version
        output += be32(0)                      // creation date
        output += be32(0)                      // modification date
        output += be32(0)                      // backup date
        output += be32(0)                      // modification number
        output += be32(0)                      // app info
        output += be32(0)                      // sort info
        output += Array("BOOK".utf8)           // type
        output += Array("MOBI".utf8)           // creator
        output += be32(0)                      // unique id seed
        output += be32(0)                      // next record list
        output += be16(records.count)          // record count
        // The record-info table starts immediately after the 78-byte header.

        // record offsets table
        var offset = recordZeroOffset(recordCount: records.count)
        var table: [UInt8] = []
        for record in records {
            table += be32(offset)
            table += be32(0)
            offset += record.count
        }
        output += table

        for record in records { output += record }
        return Data(output)
    }

    /// Byte offset of the first record's data (PalmDB header + record-info table).
    private static func recordZeroOffset(recordCount: Int) -> Int {
        78 + recordCount * 8
    }

    /// Writes a big-endian 16-bit value (all PalmDOC/MOBI header fields are BE).
    private static func put16(_ value: Int, into bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 1] = UInt8(value & 0xFF)
    }

    /// Writes a big-endian 32-bit value (all PalmDOC/MOBI header fields are BE).
    private static func put32(_ value: Int, into bytes: inout [UInt8], at offset: Int) {
        bytes[offset] = UInt8((value >> 24) & 0xFF)
        bytes[offset + 1] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 3] = UInt8(value & 0xFF)
    }

    private static func be16(_ value: Int) -> [UInt8] {
        [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private static func be32(_ value: Int) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }
}

extension FileParsersTests {
    func testExcelSourceIsIndependentOfResultAndRowGaps() throws {
        var zip = ZipFixtureBuilder()
        zip.add("xl/workbook.xml", string: "<workbook><sheets><sheet name=\"Sheet\"/></sheets></workbook>")
        zip.add("xl/worksheets/sheet1.xml", string: """
            <worksheet><sheetData>
              <row r="1"><c r="A1" t="inlineStr"><is><t>=1+2</t></is></c></row>
              <row r="4"><c r="B4"><f>1+2</f><v>3</v></c><c r="C4"><f>B4*2</f></c></row>
            </sheetData></worksheet>
            """)
        let sheet = try XCTUnwrap(XLSXParser.parse(zip.build()).sheets.first)
        XCTAssertEqual(sheet.rows.count, 4)
        XCTAssertNil(sheet.formulas[0])
        XCTAssertEqual(sheet.rows[0][0], "=1+2")
        XCTAssertEqual(sheet.formulas[3]?[1]?.expression, "1+2")
        XCTAssertEqual(sheet.formulas[3]?[1]?.cachedValue, "3")
        XCTAssertEqual(sheet.formulas[3]?[2]?.expression, "B4*2")
        XCTAssertNil(sheet.formulas[3]?[2]?.cachedValue)
    }
}
