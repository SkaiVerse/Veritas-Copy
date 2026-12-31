import Foundation
import FileParsers

/// Bounded ZIP32 output. Stored entries keep text legible for independent
/// inspection. No filesystem enumeration, private metadata or source paths.
enum DocsOutputArchive {
    struct Part: Sendable {
        let path: String
        let data: Data
    }

    enum Failure: LocalizedError {
        case invalid
        var errorDescription: String? { "The archive could not be verified. No files were shared." }
    }

    private static let checksums: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value >> 1) ^ (value & 1 == 0 ? 0 : 0xEDB88320)
        }
        return value
    }

    private static func checksum(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data {
            crc = checksums[Int(UInt8(truncatingIfNeeded: crc) ^ byte)] ^ (crc >> 8)
        }
        return ~crc
    }

    static func encode(_ parts: [Part]) throws -> Data {
        guard (1...1000).contains(parts.count) else { throw Failure.invalid }
        var paths = Set<String>()
        var folders = Set<String>()
        var output = Data()
        var directory = Data()
        var remaining = 64 * 1024 * 1024
        for part in parts {
            try Task.checkCancellation()
            let path = part.path
            let size = part.data.count
            guard size > 0, size <= remaining, path.utf8.count <= 1024,
                  path.rangeOfCharacter(from: .controlCharacters) == nil,
                  !path.contains("\\"), !path.contains(":") else { throw Failure.invalid }
            let key = path.lowercased()
            let pieces = key.split(separator: "/", omittingEmptySubsequences: false)
            guard !pieces.isEmpty, pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }),
                  !folders.contains(key), paths.insert(key).inserted else { throw Failure.invalid }
            var parent = ""
            for piece in pieces.dropLast() {
                parent += String(piece)
                guard !paths.contains(parent) else { throw Failure.invalid }
                folders.insert(parent)
                parent += "/"
            }
            remaining -= size
            let offset = UInt32(output.count)
            var fields = Data()
            fields.word(20)
            fields.word(path.utf8.contains(where: { $0 >= 128 }) ? 0x0800 : 0)
            fields.word(0)
            fields.word(0)
            fields.word(0x21) // DOS epoch, 1980-01-01
            fields.number(checksum(part.data))
            fields.number(UInt32(size))
            fields.number(UInt32(size))
            fields.word(UInt16(path.utf8.count))
            fields.word(0)
            output.number(0x04034B50)
            output.append(fields)
            output.append(contentsOf: path.utf8)
            output.append(part.data)

            directory.number(0x02014B50)
            directory.word(20)
            directory.append(fields)
            directory.word(0)
            directory.word(0)
            directory.word(0)
            directory.number(0x20)
            directory.number(offset)
            directory.append(contentsOf: path.utf8)
        }
        let start = UInt32(output.count)
        output.append(directory)
        output.number(0x06054B50)
        output.word(0)
        output.word(0)
        output.word(UInt16(parts.count))
        output.word(UInt16(parts.count))
        output.number(UInt32(directory.count))
        output.number(start)
        output.word(0)

        let reader = try ZipArchiveReader(data: output)
        guard reader.entryNames == parts.map(\.path) else { throw Failure.invalid }
        for part in parts {
            try Task.checkCancellation()
            guard try reader.data(forEntry: part.path) == part.data else { throw Failure.invalid }
        }
        return output
    }
}

private extension Data {
    mutating func word(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func number(_ value: UInt32) {
        word(UInt16(truncatingIfNeeded: value))
        word(UInt16(truncatingIfNeeded: value >> 16))
    }
}
