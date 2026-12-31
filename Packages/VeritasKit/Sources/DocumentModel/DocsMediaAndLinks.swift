import Foundation

/// Display fit preference for images inside modern Docs (`!classicToolbars`). Craft V38 (0:11).
public enum DocsImageFit: String, Codable, CaseIterable, Sendable {
    case fit
    case fill
}

/// Display width preference for images inside modern Docs (`!classicToolbars`). Craft V38 (0:11).
public enum DocsImageSize: String, Codable, CaseIterable, Sendable {
    case auto
    case large
}

/// Display variant for rich URL cards inside modern Docs (`!classicToolbars`). Craft V45 (0:21–0:35).
public enum DocsLinkDisplayStyle: String, Codable, CaseIterable, Sendable {
    case small
    case regular
    case card

    public var label: String {
        switch self {
        case .small: return "Small"
        case .regular: return "Regular"
        case .card: return "Card"
        }
    }
}

/// Attached immutable file reference inside modern Docs (`!classicToolbars`). Craft V12 (0:44), V44 (0:24).
/// Separate from importing/converting a file's contents into note text.
public struct DocsFileAttachment: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var assetFilename: String
    public var displayName: String
    public var fileExtension: String
    public var byteCount: Int64
    public var addedAt: Date
    public var blockID: UUID?

    public init(
        id: UUID = UUID(),
        assetFilename: String,
        displayName: String,
        fileExtension: String,
        byteCount: Int64,
        addedAt: Date = Date(),
        blockID: UUID? = nil
    ) {
        self.id = id
        self.assetFilename = assetFilename
        self.displayName = displayName
        self.fileExtension = fileExtension.lowercased()
        self.byteCount = max(0, byteCount)
        self.addedAt = addedAt
        self.blockID = blockID
    }

    public var typeLabel: String {
        let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch ext {
        case "pdf": return "PDF Document"
        case "doc", "docx": return "Word Document"
        case "xls", "xlsx", "csv": return "Spreadsheet"
        case "ppt", "pptx": return "Presentation"
        case "txt", "md", "rtf": return "Text Document"
        case "zip", "gz", "tar": return "Archive"
        case "png", "jpg", "jpeg", "webp", "heic", "gif": return "Image File"
        case "mp3", "m4a", "wav", "aac", "ogg": return "Audio File"
        case "mp4", "mov", "webm": return "Video File"
        case "epub", "fb2", "mobi": return "eBook"
        default: return ext.isEmpty ? "Document" : "\(ext.uppercased()) File"
        }
    }

    public var systemImage: String {
        let ext = fileExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "doc", "docx", "txt", "md", "rtf": return "doc.text"
        case "xls", "xlsx", "csv": return "tablecells"
        case "ppt", "pptx": return "rectangle.on.rectangle"
        case "zip", "gz", "tar": return "archivebox"
        case "png", "jpg", "jpeg", "webp", "heic", "gif": return "photo"
        case "mp3", "m4a", "wav", "aac", "ogg": return "waveform"
        case "mp4", "mov", "webm": return "film"
        case "epub", "fb2", "mobi": return "book"
        default: return "doc"
        }
    }

    public var humanReadableSize: String {
        let bytes = Double(max(0, byteCount))
        if bytes < 1024 { return "\(Int(bytes)) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", bytes / 1024.0) }
        return String(format: "%.1f MB", bytes / (1024.0 * 1024.0))
    }

    enum CodingKeys: String, CodingKey {
        case id, assetFilename, displayName, fileExtension, byteCount, addedAt, blockID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        assetFilename = try c.decode(String.self, forKey: .assetFilename)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? assetFilename
        fileExtension = (try c.decodeIfPresent(String.self, forKey: .fileExtension) ?? "").lowercased()
        byteCount = max(0, try c.decodeIfPresent(Int64.self, forKey: .byteCount) ?? 0)
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        blockID = try c.decodeIfPresent(UUID.self, forKey: .blockID)
    }
}

/// Offline-first rich link card inside modern Docs (`!classicToolbars`). Craft V45 (0:21–0:35).
/// Metadata fetching is strictly opt-in (user taps "Reload Link Info"); never auto-fetched.
public struct DocsRichLinkCard: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var urlString: String
    public var title: String
    public var snippet: String
    public var displayStyle: DocsLinkDisplayStyle
    public var thumbnailFilename: String?
    public var blockID: UUID?
    public var addedAt: Date
    public var lastFetchedAt: Date?

    public init(
        id: UUID = UUID(),
        urlString: String,
        title: String = "",
        snippet: String = "",
        displayStyle: DocsLinkDisplayStyle = .regular,
        thumbnailFilename: String? = nil,
        blockID: UUID? = nil,
        addedAt: Date = Date(),
        lastFetchedAt: Date? = nil
    ) {
        self.id = id
        self.urlString = urlString
        self.title = title
        self.snippet = snippet
        self.displayStyle = displayStyle
        self.thumbnailFilename = thumbnailFilename
        self.blockID = blockID
        self.addedAt = addedAt
        self.lastFetchedAt = lastFetchedAt
    }

    public var validURL: URL? {
        DocsMediaValidation.safeExternalURL(from: urlString)
    }

    public var hostLabel: String {
        // A previously stored URL may contain credentials. Never fall back to the raw URL.
        guard let host = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines))?.host,
              !host.isEmpty, host.utf8.count <= 255 else { return "Link" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == urlString && validURL == nil ? hostLabel : trimmed
    }

    public var isOfflineOnly: Bool { lastFetchedAt == nil }

    enum CodingKeys: String, CodingKey {
        case id, urlString, title, snippet, displayStyle, thumbnailFilename, blockID, addedAt, lastFetchedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        urlString = try c.decode(String.self, forKey: .urlString)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? ""
        displayStyle = try c.decodeIfPresent(DocsLinkDisplayStyle.self, forKey: .displayStyle) ?? .regular
        thumbnailFilename = try c.decodeIfPresent(String.self, forKey: .thumbnailFilename)
        blockID = try c.decodeIfPresent(UUID.self, forKey: .blockID)
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        lastFetchedAt = try c.decodeIfPresent(Date.self, forKey: .lastFetchedAt)
    }
}

/// Pure validation helpers for local Docs attachments and external link metadata (V44, V45).
public enum DocsMediaValidation {
    /// Local device safety cap (250 MB) — not a subscription limit.
    public static let defaultMaxAttachmentBytes: Int64 = 250 * 1024 * 1024

    public static func safeExternalURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false,
              url.user == nil, url.password == nil,
              url.absoluteString.utf8.count <= 8192 else {
            return nil
        }
        return url
    }

    public static func validateAttachmentSize(bytes: Int64, maxBytes: Int64 = defaultMaxAttachmentBytes) -> String? {
        guard bytes >= 0 else { return "Could not read file size." }
        if bytes > maxBytes {
            let mb = maxBytes / (1024 * 1024)
            return "File exceeds the \(mb) MB local attachment safety limit."
        }
        return nil
    }

    public static func extractHTMLTitle(from html: String) -> String? {
        let patterns = [
            #"<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["']"#,
            #"<meta[^>]*content=["']([^"']+)["'][^>]*property=["']og:title["']"#,
            #"<title[^>]*>([^<]+)</title>"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let decoded = decodeBasicEntities(String(html[range]))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !decoded.isEmpty { return String(decoded.prefix(180)) }
            }
        }
        return nil
    }

    public static func extractHTMLDescription(from html: String) -> String? {
        let patterns = [
            #"<meta[^>]*property=["']og:description["'][^>]*content=["']([^"']+)["']"#,
            #"<meta[^>]*name=["']description["'][^>]*content=["']([^"']+)["']"#,
            #"<meta[^>]*content=["']([^"']+)["'][^>]*name=["']description["']"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let decoded = decodeBasicEntities(String(html[range]))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !decoded.isEmpty { return String(decoded.prefix(240)) }
            }
        }
        return nil
    }

    private static func decodeBasicEntities(_ value: String) -> String {
        let replacements: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"",
            "#39": "'", "apos": "'", "nbsp": " "
        ]
        let units = Array(value.utf16)
        var output = [UInt16]()
        var i = 0
        while i < units.count {
            guard units[i] == 38 else {
                output.append(units[i])
                i += 1
                continue
            }
            var j = i + 1
            let limit = min(units.count, i + 11)
            while j < limit && units[j] != 59 { j += 1 }
            if j < units.count, units[j] == 59, j > i + 1 {
                let body = String(decoding: units[(i + 1)..<j], as: UTF16.self)
                if let replacement = replacements[body] {
                    output.append(contentsOf: replacement.utf16)
                    i = j + 1
                    continue
                }
            }
            output.append(38)
            i += 1
        }
        return String(decoding: output, as: UTF16.self)
    }

    /// D01.3: Computes a safe display rename that preserves the original file extension
    /// without touching `assetFilename` on disk. Returns `nil` for blank input.
    public static func displayRenamePreservingExtension(
        current: String,
        proposed: String,
        fileExtension: String
    ) -> String? {
        let trimmed = proposed
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !trimmed.isEmpty else { return nil }
        let ext = fileExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n"))
            .lowercased()
        guard !ext.isEmpty else { return trimmed }
        let suffix = ".\(ext)"
        if trimmed.lowercased().hasSuffix(suffix) {
            let base = trimmed.dropLast(suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return base.isEmpty ? nil : "\(base)\(suffix)"
        }
        return "\(trimmed)\(suffix)"
    }
}

/// D01.3: Distinguishes local availability and playback readiness for attached Docs files
/// without mutating or removing the underlying immutable asset on disk.
public enum DocsFileAvailability: Equatable, Sendable {
    case loaded
    case pendingDownload
    case unreadable
    case unsupportedPlayback
    case missing

    public var isPreviewable: Bool {
        self == .loaded
    }

    public var statusLabel: String? {
        switch self {
        case .loaded: return nil
        case .pendingDownload: return "Waiting for local download"
        case .unreadable: return "Unreadable file"
        case .unsupportedPlayback: return "Unsupported playback format"
        case .missing: return "Missing file"
        }
    }

    public var canRetry: Bool {
        switch self {
        case .pendingDownload, .unreadable, .missing: return true
        case .loaded, .unsupportedPlayback: return false
        }
    }
}

/// D01.1: Pure ordering and partial-error helper for bounded concurrent multi-photo imports.
/// Keeps original picker order regardless of async completion order and avoids logging filenames.
public enum DocsPhotoBatchOrdering {
    public static let maxConcurrentLoads = 2

    public struct Assembled<Item> {
        public let items: [Item]
        public let failedPositions: [Int]
        public let totalCount: Int

        public var hasFailures: Bool { !failedPositions.isEmpty }
        public var isEmpty: Bool { items.isEmpty }

        public var failureSummary: String {
            guard !failedPositions.isEmpty else { return "" }
            let labels = failedPositions.map(String.init).joined(separator: ", ")
            if failedPositions.count == 1 {
                return "Photo \(labels) could not be loaded."
            }
            return "Photos \(labels) could not be loaded."
        }
    }

    /// Assembles indexed load results (`0..<totalCount`) in strict picker selection order.
    /// Any missing or `nil` slot is reported by its 1-based picker position.
    public static func assemble<Item>(
        totalCount: Int,
        resultsByIndex: [Int: Item]
    ) -> Assembled<Item> {
        let count = max(0, totalCount)
        var ordered: [Item] = []
        ordered.reserveCapacity(count)
        var failed: [Int] = []
        for idx in 0..<count {
            if let item = resultsByIndex[idx] {
                ordered.append(item)
            } else {
                failed.append(idx + 1)
            }
        }
        return Assembled(items: ordered, failedPositions: failed, totalCount: count)
    }
}

extension DocsPhotoBatchOrdering.Assembled: Sendable where Item: Sendable {}
