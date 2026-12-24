import Foundation

/// Optional Text Note presentation. The Library's cover and global view mode are independent.
public struct TextPageStyle: Codable, Hashable, Sendable {
    public enum Face: String, Codable, CaseIterable, Sendable { case system, serif, mono }
    public enum Spacing: String, Codable, CaseIterable, Sendable { case tight, regular, relaxed }

    public var face: Face = .system
    public var spacing: Spacing = .regular
    public var wide = false
    public var showTitle = true
    public var coverFilename: String?
    public var coverPosition = 0.5
    public var coverDescription = ""

    public init() {}

    private enum CodingKeys: CodingKey {
        case face, spacing, wide, showTitle, coverFilename, coverPosition, coverDescription
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        face = (try? c.decode(Face.self, forKey: .face)) ?? .system
        spacing = (try? c.decode(Spacing.self, forKey: .spacing)) ?? .regular
        wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
        showTitle = try c.decodeIfPresent(Bool.self, forKey: .showTitle) ?? true
        if let name = try c.decodeIfPresent(String.self, forKey: .coverFilename),
           !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\") {
            coverFilename = name
        }
        coverPosition = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .coverPosition) ?? 0.5))
        coverDescription = try c.decodeIfPresent(String.self, forKey: .coverDescription) ?? ""
    }
}

extension VeritasDocument {
    public mutating func remapTextCover(_ names: [String: String]) {
        if let name = textPageStyle?.coverFilename, let replacement = names[name] {
            textPageStyle?.coverFilename = replacement
        }
    }
}
