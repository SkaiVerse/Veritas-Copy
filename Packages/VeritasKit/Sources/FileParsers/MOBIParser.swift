import Foundation

/// Mobipocket (`.mobi` / `.prc`) reader.
///
/// Handles the classic PalmDOC-compressed, non-DRM layout that most
/// converted/non-store ebooks use. DRM-protected books and HUFF/CDIC
/// (AZW3/KF8-only) containers are rejected with a clear message rather than
/// producing garbled text.
public enum MOBIParser {

    private static let maxBytes = 160 * 1024 * 1024

    /// Cheap container sniff so the importer can route `.prc`/`.mobi` files and
    /// so mis-named files fail fast. Accepts the two PalmDB type/creator pairs
    /// used by Mobipocket (`BOOKMOBI`) and PalmDOC (`TEXTREAD`).
    public static func looksLikeMOBI(_ data: Data) -> Bool {
        guard data.count > 68 else { return false }
        let identBytes = [UInt8](data.dropFirst(60).prefix(8))
        let ident = String(decoding: identBytes, as: UTF8.self).uppercased()
        return ident == "BOOKMOBI" || ident == "TEXTREAD"
    }

    public static func parse(_ data: Data) throws -> ParsedTextDocument {
        guard data.count <= maxBytes else {
            throw FileParseError.fileTooLarge("\(data.count / (1024 * 1024)) MB ebook")
        }
        guard data.count > 100 else {
            throw FileParseError.corruptFile("truncated MOBI")
        }

        let bytes = [UInt8](data)

        // Every header field is big-endian: the PalmDB header, its record-info
        // table, the PalmDOC/MOBI header inside record 0, and the EXTH block.
        func be16(_ offset: Int) -> Int {
            guard offset + 2 <= bytes.count else { return 0 }
            return (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
        }
        func be32(_ offset: Int) -> Int {
            guard offset + 4 <= bytes.count else { return 0 }
            return (Int(bytes[offset]) << 24)
                | (Int(bytes[offset + 1]) << 16)
                | (Int(bytes[offset + 2]) << 8)
                | Int(bytes[offset + 3])
        }

        // MARK: PalmDB header

        let recordCount = be16(76)
        guard recordCount > 1 else {
            throw FileParseError.corruptFile("MOBI record table")
        }
        var recordOffsets: [Int] = []
        recordOffsets.reserveCapacity(recordCount)
        for index in 0..<recordCount {
            let entry = 78 + index * 8
            guard entry + 4 <= bytes.count else {
                throw FileParseError.corruptFile("MOBI record table")
            }
            recordOffsets.append(be32(entry))
        }

        func recordBytes(_ index: Int) -> [UInt8] {
            guard index >= 0, index < recordOffsets.count else { return [] }
            let start = recordOffsets[index]
            let end = index + 1 < recordOffsets.count ? recordOffsets[index + 1] : bytes.count
            guard start >= 0, end <= bytes.count, start < end else { return [] }
            return Array(bytes[start..<end])
        }

        let header0 = recordBytes(0)
        guard header0.count > 16 else {
            throw FileParseError.corruptFile("MOBI header")
        }
        // The PalmDOC/MOBI header is big-endian, exactly like the PalmDB header,
        // record-info table and EXTH block (see KindleUnpack / calibre).
        func h0(_ offset: Int) -> Int {
            guard offset + 4 <= header0.count else { return 0 }
            return (Int(header0[offset]) << 24)
                | (Int(header0[offset + 1]) << 16)
                | (Int(header0[offset + 2]) << 8)
                | Int(header0[offset + 3])
        }
        func h0u16(_ offset: Int) -> Int {
            guard offset + 2 <= header0.count else { return 0 }
            return (Int(header0[offset]) << 8) | Int(header0[offset + 1])
        }

        var hasMOBIHeader = false
        if header0.count >= 20 {
            hasMOBIHeader = String(decoding: header0[16..<20], as: UTF8.self) == "MOBI"
        }

        let compression = h0u16(0)
        let textLength = h0(4)
        let textRecordCount = h0u16(8)
        let encryption = h0u16(12)

        if encryption != 0 {
            throw FileParseError.drmProtected
        }
        if compression != 1 && compression != 2 {
            // 17480 == HUFF/CDIC, used by AZW3/KF8-only containers.
            throw FileParseError.unsupportedEbookVariant("HUFF/CDIC compression")
        }

        var encoding = String.Encoding.windowsCP1252
        if hasMOBIHeader, h0(28) == 65001 {
            encoding = .utf8
        }

        // MARK: Trailing-entry flags (MOBI header 0xF2, 2 bytes big-endian)

        // KindleUnpack/calibre only apply trailing-entry trimming when the MOBI
        // header is at least 0xE4 bytes long and the format version is >= 5.
        var extraFlags = 0
        if hasMOBIHeader, h0(20) >= 0xE4, h0(36) >= 5, header0.count >= 0xF4 {
            extraFlags = h0u16(0xF2)
        }

        // MARK: Text records

        let maxDecompressedBytes = 256 * 1024 * 1024
        guard textLength >= 0, textLength <= maxDecompressedBytes else {
            throw FileParseError.fileTooLarge("MOBI text header exceeds safe limit")
        }

        var raw = [UInt8]()
        raw.reserveCapacity(min(max(textLength, 1_024), 64 * 1024 * 1024))
        let lastTextRecord = min(1 + textRecordCount, recordCount)
        for recordIndex in 1..<max(lastTextRecord, 1) {
            let record = recordBytes(recordIndex)
            guard !record.isEmpty else { continue }
            var payload = record
            if extraFlags != 0 {
                let trailing = Self.trailingDataSize(bytes: record, flags: extraFlags)
                if trailing > 0, trailing < record.count {
                    payload = Array(record[0..<(record.count - trailing)])
                }
            }
            switch compression {
            case 1:
                raw.append(contentsOf: payload)
            default:
                raw.append(contentsOf: Self.palmDocDecompress(payload))
            }
            if raw.count > maxDecompressedBytes {
                throw FileParseError.fileTooLarge("decompressed MOBI exceeds limit")
            }
            if textLength > 0, raw.count >= textLength { break }
        }

        if textLength > 0, raw.count > textLength {
            raw = Array(raw[0..<textLength])
        }

        let html = String(data: Data(raw), encoding: encoding)
            ?? String(data: Data(raw), encoding: .windowsCP1252)
            ?? ""
        guard !html.isEmpty else {
            throw FileParseError.missingContent("MOBI text")
        }

        // MARK: Metadata (full name + EXTH)

        var title: String?
        var author: String?
        if hasMOBIHeader, header0.count >= 92 {
            let nameOffset = h0(84)
            let nameLength = h0(88)
            if nameOffset > 0, nameLength > 0, nameOffset + nameLength <= header0.count {
                title = String(data: Data(header0[nameOffset..<(nameOffset + nameLength)]), encoding: encoding)
                    ?? String(data: Data(header0[nameOffset..<(nameOffset + nameLength)]), encoding: .windowsCP1252)
            }
        }

        var coverOffset: Int?
        if hasMOBIHeader, h0(128) & 0x40 != 0 {
            let exthStart = 16 + h0(20)
            if exthStart + 12 <= header0.count,
               String(decoding: header0[exthStart..<min(exthStart + 4, header0.count)], as: UTF8.self) == "EXTH" {
                let count = h0(exthStart + 8)
                var cursor = exthStart + 12
                for _ in 0..<max(count, 0) {
                    guard cursor + 8 <= header0.count else { break }
                    let type = h0(cursor)
                    let length = h0(cursor + 4)
                    guard length >= 8, cursor + length <= header0.count else { break }
                    let valueRange = (cursor + 8)..<(cursor + length)
                    let valueBytes = Array(header0[valueRange])
                    switch type {
                    case 100:
                        author = String(data: Data(valueBytes), encoding: encoding)
                            ?? String(data: Data(valueBytes), encoding: .windowsCP1252)
                    case 503:
                        if let updated = String(data: Data(valueBytes), encoding: encoding), !updated.isEmpty {
                            title = updated
                        }
                    case 201:
                        // EXTH values are big-endian; the cover record index is
                        // relative to the first image record.
                        if valueBytes.count >= 4 {
                            coverOffset = (Int(valueBytes[0]) << 24)
                                | (Int(valueBytes[1]) << 16)
                                | (Int(valueBytes[2]) << 8)
                                | Int(valueBytes[3])
                        }
                    default:
                        break
                    }
                    cursor += length
                }
            }
        }

        // MOBI header 0x6C (108): index of the first image record (0 when none).
        let firstImageIndex = hasMOBIHeader ? h0(108) : 0

        // MARK: HTML → blocks + images

        var blocks: [ParsedBlock] = []
        var images: [ParsedImage] = []
        var imagesByID: [String: ParsedImage] = [:]

        func imageRecord(forReference reference: Int) -> ParsedImage? {
            guard firstImageIndex > 0, reference > 0 else { return nil }
            let recordIndex = firstImageIndex + reference - 1
            guard recordIndex >= 0, recordIndex < recordCount else { return nil }
            let id = "img-\(reference)"
            if let existing = imagesByID[id] { return existing }
            let payload = recordBytes(recordIndex)
            guard payload.count > 32 else { return nil }
            let imageData = Data(payload)
            let image = ParsedImage(
                id: id,
                data: imageData,
                fileExtension: ImageFormatSniffer.fileExtension(for: imageData)
            )
            imagesByID[id] = image
            images.append(image)
            return image
        }

        let extracted = Self.extractBlocks(fromHTML: html)
        blocks = extracted.blocks
        for reference in extracted.imageReferences {
            _ = imageRecord(forReference: reference)
        }
        var coverImageID: String?
        if let coverOffset, firstImageIndex > 0 {
            coverOffsetLoop: do {
                let recordIndex = firstImageIndex + coverOffset
                guard recordIndex >= 0, recordIndex < recordCount else { break coverOffsetLoop }
                let payload = recordBytes(recordIndex)
                guard payload.count > 32 else { break coverOffsetLoop }
                let imageData = Data(payload)
                // Reuse the already-extracted entry when the cover is also
                // referenced from the book body, so the id stays resolvable.
                if let existing = imagesByID.values.first(where: { $0.data == imageData }) {
                    coverImageID = existing.id
                } else {
                    let cover = ParsedImage(
                        id: "cover",
                        data: imageData,
                        fileExtension: ImageFormatSniffer.fileExtension(for: imageData)
                    )
                    images.append(cover)
                    coverImageID = cover.id
                }
            }
        }

        if blocks.isEmpty {
            throw FileParseError.missingContent("MOBI text body")
        }

        return ParsedTextDocument(
            title: title?.trimmingCharacters(in: .whitespacesAndNewlines),
            author: author?.trimmingCharacters(in: .whitespacesAndNewlines),
            blocks: blocks,
            images: images,
            coverImageID: coverImageID
        )
    }

    // MARK: - PalmDOC decompression

    static func palmDocDecompress(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count * 2)
        var index = 0
        while index < input.count {
            let byte = input[index]
            index += 1

            if byte >= 1, byte <= 8 {
                var remaining = Int(byte)
                while remaining > 0, index < input.count {
                    output.append(input[index])
                    index += 1
                    remaining -= 1
                }
            } else if byte < 128 {
                output.append(byte)
            } else if byte >= 192 {
                output.append(0x20)
                output.append(byte ^ 0x80)
            } else {
                guard index < input.count else { break }
                let second = input[index]
                index += 1
                let pair = (Int(byte) << 8) | Int(second)
                let distance = (pair >> 3) & 0x07FF
                let length = (pair & 0x07) + 3
                guard distance > 0 else { continue }
                var source = output.count - distance
                guard source >= 0 else { continue }
                for _ in 0..<length {
                    guard source >= 0, source < output.count else { break }
                    output.append(output[source])
                    source += 1
                }
            }
        }
        return output
    }

    // MARK: - Trailing data (KindleUnpack-compatible)

    static func trailingDataSize(bytes: [UInt8], flags: Int) -> Int {
        guard !bytes.isEmpty else { return 0 }

        func entryValue(limit: Int) -> Int {
            var bitPosition = 0
            var result = 0
            var size = limit
            while true {
                guard size - 1 >= 0, size - 1 < bytes.count else { return result }
                let value = Int(bytes[size - 1])
                result |= (value & 0x7F) << bitPosition
                bitPosition += 7
                size -= 1
                if (value & 0x80) != 0 || bitPosition >= 28 || size == 0 { return result }
            }
        }

        var total = 0
        var testFlags = flags >> 1
        while testFlags != 0 {
            if testFlags & 1 == 1 {
                total += entryValue(limit: bytes.count - total)
            }
            testFlags >>= 1
        }
        if flags & 1 == 1 {
            let index = bytes.count - total - 1
            if index >= 0, index < bytes.count {
                total += (Int(bytes[index]) & 0x3) + 1
            }
        }
        return total
    }

    // MARK: - Minimal HTML → blocks

    static func extractBlocks(fromHTML html: String) -> (blocks: [ParsedBlock], imageReferences: [Int]) {
        var blocks: [ParsedBlock] = []
        var imageReferences: [Int] = []
        var pendingRuns: [ParsedRun] = []
        var headingLevel: Int?
        var bold = false
        var italic = false
        var underline = false

        func flush() {
            let runs = pendingRuns
            pendingRuns = []
            let trimmed = runs.filter { !$0.text.isEmpty }
            guard !trimmed.isEmpty else {
                headingLevel = nil
                return
            }
            if let level = headingLevel {
                blocks.append(.heading(level: min(max(level, 1), 6), runs: trimmed))
            } else {
                blocks.append(.paragraph(trimmed))
            }
            headingLevel = nil
        }

        var index = html.startIndex
        while index < html.endIndex {
            let character = html[index]
            if character == "<" {
                guard let close = html[index...].firstIndex(of: ">") else { break }
                let tagBody = String(html[html.index(after: index)..<close])
                index = html.index(after: close)

                let isClosing = tagBody.hasPrefix("/")
                var name = isClosing ? String(tagBody.dropFirst()) : tagBody
                name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                var attributes = ""
                if let spaceIndex = name.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" }) {
                    attributes = String(name[name.index(after: spaceIndex)...])
                    name = String(name[..<spaceIndex])
                }
                let lower = name.lowercased()

                switch lower {
                case "p", "div", "blockquote", "li", "td", "tr", "table":
                    flush()
                case "br":
                    if var last = pendingRuns.last {
                        last.text += "\n"
                        pendingRuns[pendingRuns.count - 1] = last
                    }
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    flush()
                    if !isClosing, let digit = lower.last, let level = digit.wholeNumberValue {
                        headingLevel = level
                    }
                case "b", "strong":
                    bold = !isClosing
                case "i", "em":
                    italic = !isClosing
                case "u":
                    underline = !isClosing
                case "img":
                    flush()
                    let raw = Self.attributeValue(named: "recindex", in: attributes)
                        ?? Self.attributeValue(named: "src", in: attributes)
                    if let raw, let reference = Self.imageReference(from: raw), reference > 0 {
                        blocks.append(.image(imageID: "img-\(reference)"))
                        imageReferences.append(reference)
                    }
                case "mbp:pagebreak", "mbp:pagebreak/":
                    flush()
                default:
                    break
                }
                continue
            }

            // Accumulate text up to the next tag, decoding entities.
            var text = ""
            while index < html.endIndex, html[index] != "<" {
                text.append(html[index])
                index = html.index(after: index)
            }
            let decoded = Self.decodeEntities(text)
            guard !decoded.isEmpty else { continue }
            pendingRuns.append(ParsedRun(text: decoded, bold: bold, italic: italic, underline: underline))
        }
        flush()
        return (blocks, imageReferences)
    }

    private static func imageReference(from raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Int(trimmed) { return value }
        // `kindle:embed:0001`
        if let last = trimmed.split(separator: ":").last, let value = Int(last) { return value }
        return nil
    }

    private static func attributeValue(named name: String, in attributes: String) -> String? {
        guard !attributes.isEmpty else { return nil }
        var searchRange = attributes.startIndex..<attributes.endIndex
        while let found = attributes.range(of: name, options: [.caseInsensitive], range: searchRange) {
            var cursor = found.upperBound
            while cursor < attributes.endIndex, attributes[cursor] == " " || attributes[cursor] == "\t" {
                cursor = attributes.index(after: cursor)
            }
            guard cursor < attributes.endIndex, attributes[cursor] == "=" else {
                searchRange = found.upperBound..<attributes.endIndex
                continue
            }
            cursor = attributes.index(after: cursor)
            guard cursor < attributes.endIndex else { return nil }
            let quote = attributes[cursor]
            if quote == "\"" || quote == "'" {
                let valueStart = attributes.index(after: cursor)
                guard let valueEnd = attributes[valueStart...].firstIndex(of: quote) else { return nil }
                return String(attributes[valueStart..<valueEnd])
            }
            let valueStart = cursor
            let valueEnd = attributes[valueStart...].firstIndex(where: { $0 == " " || $0 == "\t" || $0 == ">" }) ?? attributes.endIndex
            return String(attributes[valueStart..<valueEnd])
        }
        return nil
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "nbsp": "\u{00A0}", "mdash": "\u{2014}", "ndash": "\u{2013}",
            "hellip": "\u{2026}", "rsquo": "\u{2019}", "lsquo": "\u{2018}",
            "ldquo": "\u{201C}", "rdquo": "\u{201D}", "copy": "\u{00A9}",
            "trade": "\u{2122}", "reg": "\u{00AE}", "deg": "\u{00B0}",
            "bull": "\u{2022}", "middot": "\u{00B7}", "laquo": "\u{00AB}",
            "raquo": "\u{00BB}", "shy": ""
        ]

        var result = ""
        result.reserveCapacity(text.count)
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let amp = text.range(of: "&", range: cursor..<text.endIndex)?.lowerBound else {
                result.append(contentsOf: text[cursor..<text.endIndex])
                break
            }
            if cursor < amp {
                result.append(contentsOf: text[cursor..<amp])
            }
            let afterAmp = text.index(after: amp)
            let limit = text.index(amp, offsetBy: 13, limitedBy: text.endIndex) ?? text.endIndex
            if afterAmp < limit, let semicolon = text[afterAmp..<limit].firstIndex(of: ";") {
                let body = text[afterAmp..<semicolon]
                if body.hasPrefix("#") {
                    let numeric = body.dropFirst()
                    let scalarValue: UInt32?
                    if numeric.hasPrefix("x") || numeric.hasPrefix("X") {
                        scalarValue = UInt32(numeric.dropFirst(), radix: 16)
                    } else {
                        scalarValue = UInt32(numeric)
                    }
                    if let scalarValue, let scalar = Unicode.Scalar(scalarValue) {
                        result.append(Character(scalar))
                    } else {
                        result.append(contentsOf: text[amp...semicolon])
                    }
                } else if let replacement = named[body.lowercased()] {
                    result.append(replacement)
                } else {
                    result.append(contentsOf: text[amp...semicolon])
                }
                cursor = text.index(after: semicolon)
            } else {
                result.append("&")
                cursor = afterAmp
            }
        }
        return result
    }
}
