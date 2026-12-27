import Foundation

/// Note-owned container styling for an individual Docs placement (V26).
/// Stored strictly on `CollectionPlacement`, never on the shared Collection or view.
public struct DocsPlacementStyle: Codable, Hashable, Sendable {
    public enum BorderStyle: String, CaseIterable, Codable, Sendable {
        case none, subtle, accent
    }
    public enum BlockStyle: String, CaseIterable, Codable, Sendable {
        case card, tinted, outline
    }
    public var tintIndex: Int?
    public var customHex: String?
    public var borderStyle: BorderStyle?
    public var blockStyle: BlockStyle?
    /// R5 (A09): Placement-local saved-view order permutation. Never mutates shared Library Collections.
    public var viewOrder: [UUID]?
    /// R5 (A10): Independent Table calculation-row visibility (`nil` defaults to `true` to keep prior height).
    /// Hiding preserves every saved summary rule and field ID.
    public var showCalculationRow: Bool?
    /// R5 (U2): Optional wide horizontal view-tab strip (`nil` defaults to `false` so the compact
    /// single named selector is the ordinary iPad default matching Craft R5880).
    public var showViewTabs: Bool?

    public init(tintIndex: Int? = nil, customHex: String? = nil,
                borderStyle: BorderStyle? = nil, blockStyle: BlockStyle? = nil,
                viewOrder: [UUID]? = nil, showCalculationRow: Bool? = nil,
                showViewTabs: Bool? = nil) {
        self.tintIndex = tintIndex
        self.customHex = customHex
        self.borderStyle = borderStyle
        self.blockStyle = blockStyle
        self.viewOrder = viewOrder
        self.showCalculationRow = showCalculationRow
        self.showViewTabs = showViewTabs
    }

    public var isDefault: Bool {
        tintIndex == nil && customHex == nil && borderStyle == nil && blockStyle == nil &&
            (viewOrder?.isEmpty != false) && showCalculationRow == nil && showViewTabs == nil
    }

    var isValid: Bool {
        if let tintIndex, !(0...11).contains(tintIndex) { return false }
        if let hex = customHex {
            let trimmed = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            guard trimmed.count == 6, trimmed.allSatisfy(\.isHexDigit) else { return false }
        }
        if let viewOrder, Set(viewOrder).count != viewOrder.count { return false }
        return true
    }
}

/// Geometry belongs to the note. Position is a centre in page-local or world
/// units. UTF-16 offsets use the same text layout path as anchored tables.
public struct CollectionPlacement: Hashable, Codable, Sendable {
    public enum Anchor: Hashable, Codable, Sendable {
        case text(Int)
        case page(UUID, Vec2)
        case canvas(Vec2)
    }
    public enum Size: String, CaseIterable, Codable, Sendable {
        case compact, standard, large
        public var width: Double {
            switch self { case .compact: return 260; case .standard: return 360; case .large: return 520 }
        }
        public var height: Double {
            switch self { case .compact: return 132; case .standard: return 192; case .large: return 264 }
        }
    }
    public var anchor: Anchor
    public var size: Size
    public var docsStyle: DocsPlacementStyle?

    public init(_ anchor: Anchor, size: Size = .standard, docsStyle: DocsPlacementStyle? = nil) {
        self.anchor = anchor
        self.size = size
        self.docsStyle = docsStyle?.isDefault == true ? nil : docsStyle
    }

    var isValid: Bool {
        if let docsStyle, !docsStyle.isValid { return false }
        switch anchor {
        case .text(let index): return index >= 0
        case .canvas(let p), .page(_, let p): return p.x.isFinite && p.y.isFinite
        }
    }

    public var textIndex: Int {
        if case .text(let index) = anchor { return index }
        return 0
    }

    /// Offsets use TextKit's UTF-16 units. Inserting at the caret keeps the
    /// placement attached to the following content. A deleted span collapses
    /// to the end of its replacement.
    public static func shiftedTextIndex(_ index: Int, replacing range: NSRange, withLength length: Int) -> Int {
        guard index >= range.location else { return index }
        let retained = index - range.location > range.length ? index - range.length : range.location
        return retained + min(length, Int.max - retained)
    }

    public static func at(_ point: Vec2, in note: VeritasDocument, size: Size = .standard) -> Self {
        guard note.layoutMode != .whiteboard, !note.pages.isEmpty else { return Self(.canvas(point), size: size) }
        let index = VeritasPageLayout.pageIndex(pages: note.pages, atY: point.y)
        let bounds = VeritasPageLayout.pageRect(pages: note.pages, index: index)
        return Self(.page(note.pages[index].id, point - Vec2(bounds.x, bounds.y)), size: size)
    }

    /// A missing sheet has no canvas position. Keep the reference reachable
    /// from the placement list instead of drawing it on an unrelated page.
    public func rect(in note: VeritasDocument) -> RectD? {
        switch anchor {
        case .text: return nil
        case .canvas(let p):
            return RectD(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height)
        case let .page(id, center):
            guard let index = note.pages.firstIndex(where: { $0.id == id }) else { return nil }
            let bounds = VeritasPageLayout.pageRect(pages: note.pages, index: index)
            let width = min(size.width, bounds.width), height = min(size.height, bounds.height)
            return RectD(x: bounds.x + min(max(0, center.x - width / 2), bounds.width - width),
                         y: bounds.y + min(max(0, center.y - height / 2), bounds.height - height),
                         width: width, height: height)
        }
    }
}

public extension CollectionReference {
    func position(in note: VeritasDocument) -> CollectionPlacement {
        if let placement { return placement }
        if note.layoutMode == .textDocument { return CollectionPlacement(.text(0)) }
        return .at(Vec2(200, 120), in: note)
    }
}

public enum CollectionPlacementError: LocalizedError {
    case stale
    public var errorDescription: String? { "The note or placement changed. Reopen Collections in this note." }
}

/// Compare the original instance before committing a sheet or gesture. Two
/// identical targets in the same document are still separate placements.
public struct CollectionPlacementChange: Sendable {
    public let noteID: UUID
    public let original: CollectionReference?
    public let replacement: CollectionReference?

    public init(noteID: UUID, original: CollectionReference?, replacement: CollectionReference?) {
        self.noteID = noteID
        self.original = original
        self.replacement = replacement
    }

    public func updatedReferences(in note: VeritasDocument) throws -> [CollectionReference]? {
        guard note.id == noteID else { throw CollectionPlacementError.stale }
        var links = note.collectionReferences
        if let original {
            guard let index = links.firstIndex(of: original) else { throw CollectionPlacementError.stale }
            if let replacement {
                guard replacement.id == original.id else { throw CollectionPlacementError.stale }
                links[index] = replacement
            } else {
                links.remove(at: index)
            }
        } else if let replacement {
            links.append(replacement)
        }
        guard links != note.collectionReferences else { return nil }
        try VeritasDocument.validateCollectionReferences(links)
        return links
    }
}
