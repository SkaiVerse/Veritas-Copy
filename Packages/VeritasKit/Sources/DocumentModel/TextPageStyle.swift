import Foundation

/// Optional Text Note presentation. The Library's cover and global view mode are independent.
/// All 8M.1 properties are optional with default `nil` so legacy notes decode unchanged.
public struct TextPageStyle: Codable, Hashable, Sendable {
    public enum Face: String, Codable, CaseIterable, Sendable {
        case system, serif, mono, rounded
    }
    public enum Spacing: String, Codable, CaseIterable, Sendable {
        case tight, regular, relaxed
    }
    public enum BackdropKind: String, Codable, CaseIterable, Sendable {
        case none, solid, gradient, image
    }
    public enum BackdropEffect: String, Codable, CaseIterable, Sendable {
        case immersive, faded
    }
    public enum SeparatorStyle: String, Codable, CaseIterable, Sendable {
        case regular, dotted, strong, dashed, doubleLine, wavy, loop, diamond
    }

    public var face: Face = .system
    public var spacing: Spacing = .regular
    public var wide = false
    public var showTitle = true
    public var coverFilename: String?
    public var coverPosition = 0.5
    public var coverDescription = ""

    // 8M.1 optional Docs Page Style bento properties (default nil; untouched legacy notes stay clean)
    public var textColorHex: String?
    public var documentColorHex: String?
    public var backdropKind: BackdropKind?
    public var backdropPrimaryHex: String?
    public var backdropSecondaryHex: String?
    public enum GradientDirection: String, Codable, CaseIterable, Sendable {
        case diagonal, horizontal, vertical, rising
    }
    public var gradientDirection: GradientDirection?
    public var backdropFilename: String?
    public var backdropBlur: Bool?
    public var backdropEffect: BackdropEffect?
    public var separatorStyle: SeparatorStyle?
    public var presetID: String?

    public init() {}

    private enum CodingKeys: CodingKey {
        case face, spacing, wide, showTitle, coverFilename, coverPosition, coverDescription
        case textColorHex, documentColorHex
        case backdropKind, backdropPrimaryHex, backdropSecondaryHex, backdropFilename, gradientDirection
        case backdropBlur, backdropEffect, separatorStyle, presetID
    }

    public static func sanitizedFilename(_ raw: String?) -> String? {
        guard let name = raw, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\") else { return nil }
        return name
    }

    /// Validates and canonicalizes `#RRGGBB` hex colors. Returns `nil` for malformed values.
    public static func normalizedHex(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let body = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard body.count == 6, body.allSatisfy({ $0.isHexDigit }) else { return nil }
        return "#" + body
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        face = (try? c.decode(Face.self, forKey: .face)) ?? .system
        spacing = (try? c.decode(Spacing.self, forKey: .spacing)) ?? .regular
        wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
        showTitle = try c.decodeIfPresent(Bool.self, forKey: .showTitle) ?? true
        coverFilename = Self.sanitizedFilename(try c.decodeIfPresent(String.self, forKey: .coverFilename))
        coverPosition = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .coverPosition) ?? 0.5))
        coverDescription = try c.decodeIfPresent(String.self, forKey: .coverDescription) ?? ""

        textColorHex = Self.normalizedHex(try c.decodeIfPresent(String.self, forKey: .textColorHex))
        documentColorHex = Self.normalizedHex(try c.decodeIfPresent(String.self, forKey: .documentColorHex))
        backdropKind = try? c.decodeIfPresent(BackdropKind.self, forKey: .backdropKind)
        backdropPrimaryHex = Self.normalizedHex(try c.decodeIfPresent(String.self, forKey: .backdropPrimaryHex))
        backdropSecondaryHex = Self.normalizedHex(try c.decodeIfPresent(String.self, forKey: .backdropSecondaryHex))
        gradientDirection = try? c.decodeIfPresent(GradientDirection.self, forKey: .gradientDirection)
        backdropFilename = Self.sanitizedFilename(try c.decodeIfPresent(String.self, forKey: .backdropFilename))
        backdropBlur = try c.decodeIfPresent(Bool.self, forKey: .backdropBlur)
        backdropEffect = try? c.decodeIfPresent(BackdropEffect.self, forKey: .backdropEffect)
        separatorStyle = try? c.decodeIfPresent(SeparatorStyle.self, forKey: .separatorStyle)
        if let pid = try c.decodeIfPresent(String.self, forKey: .presetID), !pid.isEmpty {
            presetID = pid
        }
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
        TextPageStyle.sanitizedFilename(backgroundFilename)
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
        if let name = textPageStyle?.backdropFilename, let replacement = names[name] {
            textPageStyle?.backdropFilename = replacement
        }
    }
}
