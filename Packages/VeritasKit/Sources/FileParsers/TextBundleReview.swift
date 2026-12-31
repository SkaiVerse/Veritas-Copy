import Foundation

/// Read-only inspection of already supplied TextBundle v2 members. Nothing
/// here resolves a URL, reads a path, or authorizes a Library publication.
public struct TextBundleReview: Sendable {
    public struct Member: Sendable {
        public let path: String
        public let bytes: Data
        public init(path: String, bytes: Data) {
            self.path = path
            self.bytes = bytes
        }
    }

    public enum Failure: LocalizedError {
        case invalid, unsupported, collision, missing, excess
        public var errorDescription: String? {
            switch self {
            case .invalid: return "Check the Markdown and package layout."
            case .unsupported: return "Only Markdown TextBundle version 2 is supported."
            case .collision: return "The package contains conflicting names."
            case .missing: return "An attachment is missing or empty."
            case .excess: return "The package exceeds the review limits."
            }
        }
    }

    public let document: ParsedMarkdownDocument
    public let assets: [Member]
    public let unused: [String]
    private struct Info: Decodable {
        let version: Int
        let type: String
        let transient: Bool?
    }

    public init(_ members: [Member], title: String) throws {
        guard members.count <= 1002 else { throw Failure.excess }
        var remaining = 64 * 1024 * 1024
        var seen = Set<String>()
        var files = [String: Data]()
        for member in members {
            try Task.checkCancellation()
            let path = member.path
            guard member.bytes.count <= remaining else { throw Failure.excess }
            remaining -= member.bytes.count
            guard seen.insert(path.lowercased()).inserted else { throw Failure.collision }
            if path != "info.json", path != "text.md", path != "text.markdown" {
                guard Self.safeAsset(path) else { throw Failure.invalid }
            }
            files[path] = member.bytes
        }
        guard let raw = files.removeValue(forKey: "info.json"), raw.count <= 64 * 1024,
              let info = try? JSONDecoder().decode(Info.self, from: raw),
              info.version == 2, info.type == "net.daringfireball.markdown", info.transient != true else {
            throw Failure.unsupported
        }
        let texts = ["text.md", "text.markdown"].compactMap { files.removeValue(forKey: $0) }
        guard texts.count == 1, texts[0].count <= MarkdownImporter.maxFileBytes,
              let text = String(data: texts[0], encoding: .utf8), !text.contains("\0") else { throw Failure.invalid }
        document = try MarkdownImporter.parse(data: texts[0], fallbackTitle: title)
        var selected = [Member]()
        var used = Set<String>()
        // Inspect standalone inline asset links written by Docs. Other syntax
        // stays in the Markdown parser's literal, reviewable projection.
        var fence: (Character, Int)?
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
            try Task.checkCancellation()
            let value = line.trimmingCharacters(in: .whitespaces)
            if let c = value.first, c == "~" || c == "\u{60}" {
                let run = value.prefix { $0 == c }.count
                if let open = fence {
                    if open.0 == c && run >= open.1 && run == value.count { fence = nil }
                } else if run >= 3 { fence = (c, run) }
                continue
            }
            guard fence == nil, value.hasPrefix("[") || value.hasPrefix("!["),
                  let marker = value.range(of: "](assets/", options: .backwards) else { continue }
            let suffix = value[marker.lowerBound...].dropFirst(2)
            guard suffix.last == ")", suffix.utf8.count <= 1024,
                  let path = String(suffix.dropLast()).removingPercentEncoding, Self.safeAsset(path) else {
                throw Failure.invalid
            }
            guard let bytes = files[path], !bytes.isEmpty else { throw Failure.missing }
            if used.insert(path).inserted { selected.append(Member(path: path, bytes: bytes)) }
        }
        assets = selected
        unused = files.keys.filter { !used.contains($0) }.sorted()
    }

    private static func safeAsset(_ path: String) -> Bool {
        guard path.hasPrefix("assets/"), path.utf8.count <= 262 else { return false }
        let leaf = String(path.dropFirst(7))
        let blocked = CharacterSet.controlCharacters.union(.newlines)
            .union(CharacterSet(charactersIn: "/\\:%?#"))
        return !leaf.isEmpty && !leaf.hasPrefix(".") && !leaf.hasSuffix(".") &&
            leaf.trimmingCharacters(in: .whitespaces) == leaf && leaf.rangeOfCharacter(from: blocked) == nil
    }
}
