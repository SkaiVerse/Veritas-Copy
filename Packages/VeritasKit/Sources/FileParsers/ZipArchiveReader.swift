import Foundation
import Compression

/// Minimal read-only ZIP reader built on Foundation + the `Compression`
/// framework (raw DEFLATE). Supports the classic (non-ZIP64) archive layout
/// that Office Open XML and `.fb2.zip` files use, including stored
/// (`method == 0`) and deflated (`method == 8`) entries.
public struct ZipArchiveReader {

    public struct Entry {
        public let name: String
        let compressionMethod: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private final class ExtractionBudget: @unchecked Sendable {
        private let lock = NSLock()
        private var totalExtractedBytes = 0

        func consume(_ bytes: Int, limit: Int) throws {
            lock.lock()
            defer { lock.unlock() }
            let next = totalExtractedBytes + bytes
            guard bytes >= 0, next <= limit else {
                throw FileParseError.fileTooLarge("zip archive exceeds cumulative size limit")
            }
            totalExtractedBytes = next
        }
    }

    private let raw: Data
    private let orderedEntries: [Entry]
    private let entriesByName: [String: Entry]
    private let lowercasedNames: [String: Entry]
    private let budget = ExtractionBudget()

    private static let maxEntryBytes = 256 * 1024 * 1024
    private static let maxTotalExtractedBytes = 512 * 1024 * 1024

    public init(data: Data) throws {
        guard data.count >= 22 else {
            throw FileParseError.corruptFile("not a zip archive")
        }
        self.raw = data

        guard let eocdOffset = Self.findEndOfCentralDirectory(in: data) else {
            throw FileParseError.corruptFile("zip end-of-directory missing")
        }

        func u16(_ offset: Int) -> UInt16 {
            let s = data.startIndex + offset
            return UInt16(data[s]) | (UInt16(data[s + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            let s = data.startIndex + offset
            return UInt32(data[s])
                | (UInt32(data[s + 1]) << 8)
                | (UInt32(data[s + 2]) << 16)
                | (UInt32(data[s + 3]) << 24)
        }

        let entryCount = Int(u16(eocdOffset + 10))
        let centralDirectoryOffset = Int(u32(eocdOffset + 16))

        guard entryCount > 0, entryCount < 200_000 else {
            throw FileParseError.corruptFile("empty zip directory")
        }
        guard centralDirectoryOffset >= 0, centralDirectoryOffset + 46 <= data.count else {
            throw FileParseError.corruptFile("zip directory offset out of range")
        }

        var entries: [Entry] = []
        entries.reserveCapacity(entryCount)
        var cursor = centralDirectoryOffset

        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count, u32(cursor) == 0x0201_4B50 else { break }

            let method = u16(cursor + 10)
            let compressedSize = Int(u32(cursor + 20))
            let uncompressedSize = Int(u32(cursor + 24))
            let nameLength = Int(u16(cursor + 28))
            let extraLength = Int(u16(cursor + 30))
            let commentLength = Int(u16(cursor + 32))
            let localOffset = Int(u32(cursor + 42))

            guard cursor + 46 + nameLength <= data.count else { break }
            let nameStart = data.startIndex + cursor + 46
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""

            if !name.isEmpty {
                entries.append(Entry(
                    name: name,
                    compressionMethod: method,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localOffset
                ))
            }

            cursor += 46 + nameLength + extraLength + commentLength
        }

        self.orderedEntries = entries
        self.entriesByName = Dictionary(entries.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        self.lowercasedNames = Dictionary(entries.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    public init(url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw FileParseError.corruptFile("unreadable archive")
        }
        try self.init(data: data)
    }

    /// True when the payload starts with the local-file-header signature, so
    /// callers can distinguish "zipped container" from a plain file.
    public static func looksLikeZip(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let s = data.startIndex
        return data[s] == 0x50 && data[s + 1] == 0x4B
    }

    public var entryNames: [String] { orderedEntries.map(\.name) }

    public func hasEntry(_ name: String) -> Bool { entriesByName[name] != nil }

    /// Exact-name lookup, then case-insensitive, then suffix match (`"/document.xml"`).
    public func entry(matching name: String) -> Entry? {
        if let exact = entriesByName[name] { return exact }
        if let folded = lowercasedNames[name.lowercased()] { return folded }
        let needle = name.hasPrefix("/") ? String(name.dropFirst()) : name
        if let suffix = orderedEntries.first(where: { $0.name.hasSuffix("/" + needle) }) { return suffix }
        return nil
    }

    public func data(forEntry name: String) throws -> Data? {
        guard let entry = entry(matching: name) else { return nil }
        return try extract(entry)
    }

    /// Non-throwing variant that flattens the optional, handy for parsers that
    /// treat missing/corrupt optional parts as "not present".
    public func dataIfPresent(_ name: String) -> Data? {
        guard let entry = entry(matching: name) else { return nil }
        return try? extract(entry)
    }

    /// Convenience for OOXML parts whose exact path varies (e.g. `slide1.xml`,
    /// `sheet1.xml`) — returns names ending with the given suffix in index order.
    public func entryNames(withSuffix suffix: String) -> [String] {
        orderedEntries.map(\.name).filter { $0.hasSuffix(suffix) }
    }

    // MARK: - Extraction

    private func extract(_ entry: Entry) throws -> Data {
        guard entry.uncompressedSize >= 0, entry.uncompressedSize <= Self.maxEntryBytes else {
            throw FileParseError.fileTooLarge(entry.name)
        }

        let header = entry.localHeaderOffset
        guard header >= 0, header + 30 <= raw.count else {
            throw FileParseError.corruptFile("bad local header")
        }
        let nameLength = Int(UInt16(raw[raw.startIndex + header + 26]) | (UInt16(raw[raw.startIndex + header + 27]) << 8))
        let extraLength = Int(UInt16(raw[raw.startIndex + header + 28]) | (UInt16(raw[raw.startIndex + header + 29]) << 8))
        let dataStart = header + 30 + nameLength + extraLength

        guard dataStart >= 0, dataStart + entry.compressedSize <= raw.count else {
            throw FileParseError.corruptFile("bad entry bounds")
        }

        let payload = raw.subdata(in: (raw.startIndex + dataStart)..<(raw.startIndex + dataStart + entry.compressedSize))

        switch entry.compressionMethod {
        case 0:
            try budget.consume(payload.count, limit: Self.maxTotalExtractedBytes)
            return payload
        case 8:
            let inflated = try Self.inflateRaw(payload, uncompressedSize: entry.uncompressedSize)
            try budget.consume(inflated.count, limit: Self.maxTotalExtractedBytes)
            return inflated
        default:
            throw FileParseError.unsupportedFormat("zip method \(entry.compressionMethod)")
        }
    }

    private static func inflateRaw(_ source: Data, uncompressedSize: Int) throws -> Data {
        guard uncompressedSize > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: uncompressedSize)
        let written = source.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                guard let dstBase = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase,
                    uncompressedSize,
                    srcBase,
                    src.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else {
            throw FileParseError.corruptFile("deflate stream")
        }
        return Data(output[0..<written])
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        let minimumOffset = max(0, data.count - 65_557)
        var offset = data.count - 22
        while offset >= minimumOffset {
            let s = data.startIndex + offset
            if data[s] == 0x50, data[s + 1] == 0x4B, data[s + 2] == 0x05, data[s + 3] == 0x06 {
                return offset
            }
            offset -= 1
        }
        return nil
    }
}
