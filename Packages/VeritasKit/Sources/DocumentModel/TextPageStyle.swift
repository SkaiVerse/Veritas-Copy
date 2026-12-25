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

/// Page presentation only. No second copy of the child body.
public struct TextPageCard: Codable, Hashable, Sendable {
    public enum Shape: Int, Codable, CaseIterable, Sendable { case small, tile, tall, wide, banner }
    public enum Preview: Int, Codable, CaseIterable, Sendable { case text, emoji, split, photo, stack, none }
    public var shape: Shape = .small
    public var preview: Preview = .text
    public var background = 0
    public var emoji = "🚀"
    public var imageCount = 3
    public var backgroundFilename: String?

    public init() {}

    public var imageName: String? {
        guard let name = backgroundFilename, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\") else { return nil }
        return name
    }
}

extension VeritasDocument {
    public mutating func remapTextCover(_ names: [String: String]) {
        if layoutMode == .textDocument, let blocks = textBlocks {
            for (i, block) in blocks.enumerated() {
                if let name = block.card?.imageName, let replacement = names[name] {
                    textBlocks?[i].card?.backgroundFilename = replacement
                }
            }
        }
        if let name = textPageStyle?.coverFilename, let replacement = names[name] {
            textPageStyle?.coverFilename = replacement
        }
    }
}
