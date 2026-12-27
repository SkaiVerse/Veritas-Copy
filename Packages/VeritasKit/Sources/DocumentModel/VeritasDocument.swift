import Foundation

// MARK: - Color Representation

public struct ColorRGBA: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public init(hex: String, alpha: Double = 1.0) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 8 {
            self.r = Double((value >> 24) & 0xFF) / 255.0
            self.g = Double((value >> 16) & 0xFF) / 255.0
            self.b = Double((value >> 8) & 0xFF) / 255.0
            self.a = Double(value & 0xFF) / 255.0
        } else {
            self.r = Double((value >> 16) & 0xFF) / 255.0
            self.g = Double((value >> 8) & 0xFF) / 255.0
            self.b = Double(value & 0xFF) / 255.0
            self.a = alpha
        }
    }

    public var relativeLuminance: Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// `true` for the pure / near-pure Black & White pair that mirrors with the paper theme.
    /// Very dark near-black ink (including the default pencil charcoal) counts as Black; mid and
    /// light grays (e.g. `#48484A`, `#D1D1D6`) are **not** included, so the palette keeps them exact.
    public var isThemeSwapInk: Bool {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        guard (maxC - minC) < 0.06 else { return false }
        return maxC <= 0.25 || minC >= 0.92
    }

    /// Exact **Black ⇄ White mirror** of the neutral pair; every other colour is returned unchanged.
    ///
    /// Black maps to *exact* White and White to *exact* Black so the pair stays legible in both
    /// polarities, and the value is its own inverse (mirroring twice restores the original).
    public func invertedForDarkPaper() -> ColorRGBA {
        guard isThemeSwapInk else { return self }
        if min(r, min(g, b)) >= 0.92 { return ColorRGBA(r: 0, g: 0, b: 0, a: a) }
        if max(r, max(g, b)) <= 0.25 { return ColorRGBA(r: 1, g: 1, b: 1, a: a) }
        return self
    }

    /// Applies the Black ⇄ White theme mirror.
    ///
    /// The historic `preserveLightColors` guard is accepted for source compatibility but is
    /// intentionally ignored: White mirrors to exact Black and back, so a note keeps reading
    /// correctly after the paper theme is switched.
    public func adaptedForDarkPaper(preserveLightColors: Bool = true) -> ColorRGBA {
        _ = preserveLightColors
        return invertedForDarkPaper()
    }

    /// Resolves the colour to **render** for the current paper polarity.
    ///
    /// A colour is mirrored only when the current paper polarity differs from the polarity it was
    /// authored on. That means a freshly picked Black always draws Black (literal), while existing
    /// Black/White content flips to the opposite tone as soon as the paper theme changes — and
    /// flips back when it changes again. Chromatic colours and mid greys never change.
    ///
    /// `authoredPaperDark == nil` is the legacy case (content generated before this field existed);
    /// it keeps the historic "mirror on dark paper" behaviour so old notes look unchanged.
    public func resolvedForPaper(
        isDarkPaper: Bool,
        contentMatchesTheme: Bool,
        authoredPaperDark: Bool?
    ) -> ColorRGBA {
        guard contentMatchesTheme, isThemeSwapInk else { return self }
        let authored = authoredPaperDark ?? false
        return authored == isDarkPaper ? self : invertedForDarkPaper()
    }

    public func withAlpha(_ alpha: Double) -> ColorRGBA {
        ColorRGBA(r: r, g: g, b: b, a: alpha)
    }

    public static let black = ColorRGBA(r: 0, g: 0, b: 0, a: 1)
    public static let white = ColorRGBA(r: 1, g: 1, b: 1, a: 1)
    public static let clear = ColorRGBA(r: 0, g: 0, b: 0, a: 0)
    public static let veritasBlue = ColorRGBA(hex: "#006FFF")
    public static let veritasRed = ColorRGBA(hex: "#F05F50")
    public static let veritasGreen = ColorRGBA(hex: "#5FB945")
    public static let highlighterYellow = ColorRGBA(r: 1.0, g: 0.96, b: 0.15, a: 0.42)
}

// MARK: - Geometry Primitives

public struct Vec2: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double = 0, _ y: Double = 0) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 { Vec2(lhs.x + rhs.x, lhs.y + rhs.y) }
    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 { Vec2(lhs.x - rhs.x, lhs.y - rhs.y) }
    public static func * (lhs: Vec2, s: Double) -> Vec2 { Vec2(lhs.x * s, lhs.y * s) }

    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { hypot(x, y) }

    public func normalized() -> Vec2 {
        let len = length
        return len > 1e-8 ? Vec2(x / len, y / len) : Vec2(1, 0)
    }

    public func distance(to other: Vec2) -> Double {
        hypot(x - other.x, y - other.y)
    }
}

public struct RectD: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public static let zero = RectD(x: 0, y: 0, width: 0, height: 0)

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }

    public func insetBy(dx: Double, dy: Double) -> RectD {
        RectD(x: x + dx, y: y + dy, width: max(0, width - dx * 2), height: max(0, height - dy * 2))
    }

    public func intersects(_ other: RectD) -> Bool {
        minX <= other.maxX && maxX >= other.minX && minY <= other.maxY && maxY >= other.minY
    }

    public func contains(_ p: Vec2) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }

    public func union(_ other: RectD) -> RectD {
        let nx = min(minX, other.minX)
        let ny = min(minY, other.minY)
        let mx = max(maxX, other.maxX)
        let my = max(maxY, other.maxY)
        return RectD(x: nx, y: ny, width: mx - nx, height: my - ny)
    }

    public static func bounding(points: [Vec2], padding: Double = 0) -> RectD {
        guard let first = points.first else { return .zero }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in points {
            minX = min(minX, p.x)
            minY = min(minY, p.y)
            maxX = max(maxX, p.x)
            maxY = max(maxY, p.y)
        }
        return RectD(
            x: minX - padding,
            y: minY - padding,
            width: (maxX - minX) + padding * 2,
            height: (maxY - minY) + padding * 2
        )
    }

    /// Axis-aligned bounding box that fully encloses this rect after rotating it by `angle` radians
    /// about `pivot` (defaults to this rect's center). Used for hit-testing and selection bounds of
    /// rotated objects so a rotated box stays fully selectable/draggable.
    public func rotatedBounds(by angle: Double, around pivot: Vec2? = nil) -> RectD {
        guard abs(angle) > 1e-5 else { return self }
        let c = pivot ?? Vec2(midX, midY)
        let cosA = cos(angle)
        let sinA = sin(angle)
        let corners = [
            Vec2(minX, minY),
            Vec2(maxX, minY),
            Vec2(maxX, maxY),
            Vec2(minX, maxY)
        ].map { p -> Vec2 in
            let dx = p.x - c.x
            let dy = p.y - c.y
            return Vec2(c.x + dx * cosA - dy * sinA, c.y + dx * sinA + dy * cosA)
        }
        return RectD.bounding(points: corners)
    }
}

// MARK: - Ink Tools & Stroke Data Model

public enum InkToolKind: String, Codable, CaseIterable, Sendable {
    case pen
    case applePen
    case fountain
    case pencil
    // Kept for strokes authored with the retired nib.
    case calligraphy
    case highlighter

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = InkToolKind(rawValue: raw) ?? .pen
    }
}

public enum InkDashPattern: String, Codable, CaseIterable, Sendable {
    case solid
    case dashed
    case dotted

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = InkDashPattern(rawValue: raw) ?? .solid
    }
}

public struct StrokeInputSample: Codable, Hashable, Sendable {
    public var position: Vec2
    public var timestamp: TimeInterval
    public var force: Double          // Normalized pressure (typical Pencil ~0.0...4.0, default 1.0)
    public var altitude: Double       // Radians [0 ... pi/2] (pi/2 = perpendicular)
    public var azimuth: Double        // Radians [-pi ... pi]
    public var isPredicted: Bool
    public var estimationIndex: Int?

    public init(
        position: Vec2,
        timestamp: TimeInterval,
        force: Double = 1.0,
        altitude: Double = .pi / 2.0,
        azimuth: Double = 0.0,
        isPredicted: Bool = false,
        estimationIndex: Int? = nil
    ) {
        self.position = position
        self.timestamp = timestamp
        self.force = force
        self.altitude = altitude
        self.azimuth = azimuth
        self.isPredicted = isPredicted
        self.estimationIndex = estimationIndex
    }

    enum CodingKeys: String, CodingKey {
        case position, timestamp, force, altitude, azimuth, isPredicted, estimationIndex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = try c.decodeIfPresent(Vec2.self, forKey: .position) ?? .zero
        timestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0
        force = try c.decodeIfPresent(Double.self, forKey: .force) ?? 1.0
        altitude = try c.decodeIfPresent(Double.self, forKey: .altitude) ?? (.pi / 2.0)
        azimuth = try c.decodeIfPresent(Double.self, forKey: .azimuth) ?? 0.0
        isPredicted = try c.decodeIfPresent(Bool.self, forKey: .isPredicted) ?? false
        estimationIndex = try c.decodeIfPresent(Int.self, forKey: .estimationIndex)
    }
}

public struct CubicInkSegment: Codable, Hashable, Sendable {
    public var p0: Vec2
    public var cp1: Vec2
    public var cp2: Vec2
    public var p1: Vec2
    public var width0: Double
    public var width1: Double
    public var force0: Double
    public var force1: Double
    public var altitude0: Double
    public var altitude1: Double
    public var azimuth0: Double
    public var azimuth1: Double

    public init(
        p0: Vec2,
        cp1: Vec2,
        cp2: Vec2,
        p1: Vec2,
        width0: Double,
        width1: Double,
        force0: Double = 1.0,
        force1: Double = 1.0,
        altitude0: Double = .pi / 2.0,
        altitude1: Double = .pi / 2.0,
        azimuth0: Double = 0.0,
        azimuth1: Double = 0.0
    ) {
        self.p0 = p0
        self.cp1 = cp1
        self.cp2 = cp2
        self.p1 = p1
        self.width0 = width0
        self.width1 = width1
        self.force0 = force0
        self.force1 = force1
        self.altitude0 = altitude0
        self.altitude1 = altitude1
        self.azimuth0 = azimuth0
        self.azimuth1 = azimuth1
    }

    enum CodingKeys: String, CodingKey {
        case p0, cp1, cp2, p1, width0, width1, force0, force1, altitude0, altitude1, azimuth0, azimuth1
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        p0 = try c.decodeIfPresent(Vec2.self, forKey: .p0) ?? .zero
        cp1 = try c.decodeIfPresent(Vec2.self, forKey: .cp1) ?? .zero
        cp2 = try c.decodeIfPresent(Vec2.self, forKey: .cp2) ?? .zero
        p1 = try c.decodeIfPresent(Vec2.self, forKey: .p1) ?? .zero
        width0 = try c.decodeIfPresent(Double.self, forKey: .width0) ?? 2.0
        width1 = try c.decodeIfPresent(Double.self, forKey: .width1) ?? 2.0
        force0 = try c.decodeIfPresent(Double.self, forKey: .force0) ?? 1.0
        force1 = try c.decodeIfPresent(Double.self, forKey: .force1) ?? 1.0
        altitude0 = try c.decodeIfPresent(Double.self, forKey: .altitude0) ?? (.pi / 2.0)
        altitude1 = try c.decodeIfPresent(Double.self, forKey: .altitude1) ?? (.pi / 2.0)
        azimuth0 = try c.decodeIfPresent(Double.self, forKey: .azimuth0) ?? 0.0
        azimuth1 = try c.decodeIfPresent(Double.self, forKey: .azimuth1) ?? 0.0
    }
}

/// How a stroke's stored colour relates to the document paper theme.
///
/// `nil` / `.adaptive` is the default: Black and White are a mirrored pair that swaps exactly with
/// the paper theme (stored Black renders exact White on dark paper and back), and every other
/// colour renders exactly as picked.
///
/// `.literal` means the user explicitly picked that exact swatch (e.g. true Black from the full
/// palette) and the stroke must keep rendering that exact colour on any paper.
/// See `ColorRGBA.invertedForDarkPaper()`.
public enum InkColorMode: String, Codable, Hashable, Sendable {
    case adaptive
    case literal

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = InkColorMode(rawValue: raw) ?? .adaptive
    }
}

public extension InkColorMode {
    /// Derives the mode for an explicitly chosen colour: true-Black / White picks are `.literal`
    /// (render verbatim), everything else stays `.adaptive`.
    static func explicit(forColor color: ColorRGBA) -> InkColorMode {
        let maxC = max(color.r, max(color.g, color.b))
        let minC = min(color.r, min(color.g, color.b))
        let isAchromatic = (maxC - minC) < 0.06
        if isAchromatic && maxC <= 0.08 { return .literal }
        if isAchromatic && minC >= 0.92 { return .literal }
        return .adaptive
    }
}

/// A native drawing in canvas coordinates and landmarks from its editable twin.
/// The whole payload is optional so older notes and non-native ink stay valid.
public struct NativeInkPayload: Codable, Hashable, Sendable {
    /// Shared by the paths of one confirmed PencilKit hold. A cut makes
    /// a new payload without this identity. Missing in pre-integration notes.
    public var snapID: UUID? = nil
    public var snapCount: Int? = nil
    /// Guided graphite should stay on live PencilKit tiles at rest.
    public var guidedPencil: Bool? = nil
    public let data: Data
    public let width: Double
    public let segmentCount: Int
    public let origin: Vec2
    public let axis: Vec2
    public let side: Vec2
    public let axisIndex: Int
    public let sideIndex: Int

    public init?(data: Data, width: Double, segments: [CubicInkSegment]) {
        guard let start = segments.first?.p0, !data.isEmpty else { return nil }
        self.data = data
        self.width = width
        segmentCount = segments.count
        origin = start
        let far = segments.indices.max { (segments[$0].p1 - start).lengthSquared < (segments[$1].p1 - start).lengthSquared } ?? 0
        let a = segments[far].p1 - start
        func area(_ i: Int) -> Double {
            let p = segments[i].p1 - start
            return abs(a.x * p.y - a.y * p.x)
        }
        let third = segments.indices.max { area($0) < area($1) } ?? far
        axisIndex = far
        sideIndex = third
        axis = a
        side = segments[third].p1 - start
    }
}

public struct InkStroke: Identifiable, Codable, Hashable, Sendable {
    /// Optional one-stroke PencilKit archive. Segments remain authoritative for
    /// selection, spatial queries, vector export and readers without PencilKit.
    public var nativeInk: NativeInkPayload? = nil
    public var id: UUID
    public var tool: InkToolKind
    public var dashPattern: InkDashPattern
    public var color: ColorRGBA
    public var fillColor: ColorRGBA?
    public var baseWidth: Double
    public var nibAngle: Double
    public var pageIndex: Int
    public var createdAtMs: UInt64
    public var audioOffsetSeconds: Double?
    public var parentStickerID: UUID?
    public var groupID: UUID?
    public var segments: [CubicInkSegment]
    public var bounds: RectD
    /// Optional literal-color intent; `nil` behaves as `.adaptive` for backwards compatibility.
    public var colorMode: InkColorMode?
    /// Paper polarity this stroke was drawn on (`nil` for legacy notes). Black/White ink only
    /// mirrors when the current paper polarity differs from this value, so a fresh pick draws
    /// literally while older ink swaps to contrast when the paper theme changes.
    public var authoredPaperDark: Bool?

    public init(
        id: UUID = UUID(),
        tool: InkToolKind = .pen,
        dashPattern: InkDashPattern = .solid,
        color: ColorRGBA = .black,
        fillColor: ColorRGBA? = nil,
        baseWidth: Double = 3.1875,
        nibAngle: Double = .pi / 4.0,
        pageIndex: Int = 0,
        createdAtMs: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000.0),
        audioOffsetSeconds: Double? = nil,
        parentStickerID: UUID? = nil,
        groupID: UUID? = nil,
        segments: [CubicInkSegment],
        colorMode: InkColorMode? = nil,
        authoredPaperDark: Bool? = nil
    ) {
        self.id = id
        self.tool = tool
        self.dashPattern = dashPattern
        self.color = color
        self.fillColor = fillColor
        self.baseWidth = baseWidth
        self.nibAngle = nibAngle
        self.pageIndex = pageIndex
        self.createdAtMs = createdAtMs
        self.audioOffsetSeconds = audioOffsetSeconds
        self.parentStickerID = parentStickerID
        self.groupID = groupID
        self.segments = segments
        self.bounds = Self.computeBounds(segments: segments, baseWidth: baseWidth)
        self.colorMode = colorMode
        self.authoredPaperDark = authoredPaperDark
    }

    enum CodingKeys: String, CodingKey {
        case id, tool, dashPattern, color, fillColor, baseWidth, nibAngle
        case pageIndex, createdAtMs, audioOffsetSeconds, parentStickerID, groupID
        case segments, bounds, colorMode, authoredPaperDark, nativeInk
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        tool = try c.decodeIfPresent(InkToolKind.self, forKey: .tool) ?? .pen
        dashPattern = try c.decodeIfPresent(InkDashPattern.self, forKey: .dashPattern) ?? .solid
        color = try c.decode(ColorRGBA.self, forKey: .color)
        fillColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .fillColor)
        baseWidth = try c.decode(Double.self, forKey: .baseWidth)
        nibAngle = try c.decodeIfPresent(Double.self, forKey: .nibAngle) ?? (.pi / 4.0)
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        createdAtMs = try c.decodeIfPresent(UInt64.self, forKey: .createdAtMs) ?? 0
        audioOffsetSeconds = try c.decodeIfPresent(Double.self, forKey: .audioOffsetSeconds)
        parentStickerID = try c.decodeIfPresent(UUID.self, forKey: .parentStickerID)
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        segments = try c.decodeIfPresent([CubicInkSegment].self, forKey: .segments) ?? []
        nativeInk = try? c.decodeIfPresent(NativeInkPayload.self, forKey: .nativeInk)
        bounds = try c.decodeIfPresent(RectD.self, forKey: .bounds) ?? Self.computeBounds(segments: segments, baseWidth: baseWidth)
        colorMode = try c.decodeIfPresent(InkColorMode.self, forKey: .colorMode)
        authoredPaperDark = try c.decodeIfPresent(Bool.self, forKey: .authoredPaperDark)
    }

    public mutating func recomputeBounds() {
        self.bounds = Self.computeBounds(segments: segments, baseWidth: baseWidth)
    }

    public static func computeBounds(segments: [CubicInkSegment], baseWidth: Double) -> RectD {
        guard let first = segments.first else { return .zero }
        var minX = first.p0.x, minY = first.p0.y, maxX = first.p0.x, maxY = first.p0.y
        var maxW = baseWidth
        for seg in segments {
            for pt in [seg.p0, seg.cp1, seg.cp2, seg.p1] {
                minX = min(minX, pt.x)
                minY = min(minY, pt.y)
                maxX = max(maxX, pt.x)
                maxY = max(maxY, pt.y)
            }
            maxW = max(maxW, max(seg.width0, seg.width1))
        }
        let pad = maxW * 1.5
        return RectD(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
    }
}

public extension InkStroke {
    /// The color this stroke should actually render/display with.
    ///
    /// A stroke drawn on the current paper polarity renders **literally** (fresh Black draws exact
    /// Black). When the paper polarity later changes, neutral Black/White ink mirrors to the
    /// opposite extreme so it keeps contrasting. Chromatic colours never change. Legacy strokes
    /// (`authoredPaperDark == nil`) keep the historic "mirror on dark paper" behaviour.
    /// A stroke explicitly frozen with `colorMode == .literal` never mirrors.
    /// Highlighter ink and imported PDF pages never adapt.
    func displayColor(
        isDarkPaper: Bool,
        contentMatchesTheme: Bool,
        isNativeDarkPaper: Bool = true,
        isPDFPage: Bool = false
    ) -> ColorRGBA {
        guard contentMatchesTheme, tool != .highlighter, !isPDFPage else { return color }
        if colorMode == .literal { return color }
        _ = isNativeDarkPaper
        return color.resolvedForPaper(
            isDarkPaper: isDarkPaper,
            contentMatchesTheme: true,
            authoredPaperDark: authoredPaperDark
        )
    }
}

public enum ConnectorTargetKind: String, Codable, Hashable, Sendable {
    case shape, textBox, image, sticker, mediaEmbed, table, whiteboardPDF

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ConnectorTargetKind(rawValue: raw) ?? .shape
    }
}

public enum ConnectorAnchorEdge: String, Codable, Hashable, Sendable {
    case auto, top, right, bottom, left

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ConnectorAnchorEdge(rawValue: raw) ?? .auto
    }
}

public struct ArrowEndpointAttachment: Codable, Hashable, Sendable {
    public var targetID: UUID
    public var targetKind: ConnectorTargetKind
    public var anchor: ConnectorAnchorEdge
    /// Optional precise anchor in the target's normalized local space (`-0.5...0.5` on each
    /// axis, rotated by the target's rotation). Used for corner/vertex snapping while keeping
    /// the coarse `anchor` enum for legacy decode. Optional → older notes decode cleanly.
    public var normalizedAnchor: Vec2?

    public init(
        targetID: UUID,
        targetKind: ConnectorTargetKind,
        anchor: ConnectorAnchorEdge = .auto,
        normalizedAnchor: Vec2? = nil
    ) {
        self.targetID = targetID
        self.targetKind = targetKind
        self.anchor = anchor
        self.normalizedAnchor = normalizedAnchor
    }

    enum CodingKeys: String, CodingKey {
        case targetID, targetKind, anchor, normalizedAnchor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        targetID = try c.decode(UUID.self, forKey: .targetID)
        targetKind = try c.decodeIfPresent(ConnectorTargetKind.self, forKey: .targetKind) ?? .shape
        anchor = try c.decodeIfPresent(ConnectorAnchorEdge.self, forKey: .anchor) ?? .auto
        normalizedAnchor = try c.decodeIfPresent(Vec2.self, forKey: .normalizedAnchor)
    }
}

// MARK: - Secondary Canvas Items (Shapes, Tape, Text)

public enum GeometricShapeKind: String, Codable, CaseIterable, Sendable {
    case connector
    case arrow
    /// Freeform-style orthogonal (90° elbow) connector with rounded bends and an arrowhead.
    case orthogonalArrow
    case rectangle
    case circle
    case triangle
    case star
    case diamond
    case hexagon
    case cloud
    case speechBubble

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GeometricShapeKind(rawValue: raw) ?? .rectangle
    }
}

public struct ErasedMaskPath: Codable, Hashable, Sendable {
    public var points: [Vec2]
    public var radius: Double

    public init(points: [Vec2] = [], radius: Double = 14.0) {
        self.points = points
        self.radius = radius
    }

    enum CodingKeys: String, CodingKey {
        case points, radius
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decodeIfPresent([Vec2].self, forKey: .points) ?? []
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? 14.0
    }
}

public struct ShapeObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: GeometricShapeKind
    public var rect: RectD
    public var rotation: Double
    public var strokeColor: ColorRGBA
    public var fillColor: ColorRGBA?
    public var strokeWidth: Double
    public var dashPattern: InkDashPattern
    public var pageIndex: Int
    public var labelText: String?
    /// Exact snapped polygon vertices in canvas coordinates (used for right-angle or oblique snapped triangles).
    public var customVertices: [Vec2]?
    /// Normalized [0,1] interior cutout hole polygons inside `rect` (rendered with eoFill + stroked perimeter).
    public var customHoles: [[Vec2]]?
    /// True when partial erasing opened an unfilled shape's outline into an open polyline.
    public var isOpenOutline: Bool?
    /// True once partial erasing has cut/notched/split this shape into real geometry.
    public var isPartiallyErased: Bool?
    /// Polygon side count (5, 6, 7, 8) when kind == .hexagon or regular N-gon.
    public var polygonSides: Int?
    public var cornerRadius: Double
    public var isLocked: Bool
    /// Explicit directional start/end points and optional quadratic bend handle in canvas space for `.connector` and `.arrow`.
    public var lineStart: Vec2?
    public var lineEnd: Vec2?
    public var controlPoint: Vec2?
    /// User-adjusted interior bend points (canvas space, excluding `lineStart`/`lineEnd`)
    /// for `.orthogonalArrow` elbow routing. When nil (or no longer orthogonal) the route
    /// is derived automatically from the endpoints.
    public var orthogonalWaypoints: [Vec2]?
    /// Partial-eraser cutout strokes masking portions of this shape cleanly.
    public var erasedPaths: [ErasedMaskPath]
    /// Original ink tool that created a Hold-to-Snap shape (`.pen`, `.pencil`, `.highlighter`, etc.).
    public var toolKind: InkToolKind
    /// Present only on outlines recognized from a held ink stroke.
    public struct SnappedInk: Codable, Hashable, Sendable {
        /// Relative dimensions follow subsequent shape resizing.
        public struct Nib: Codable, Hashable, Sendable {
            public let width, height, opacity, force, altitude, azimuth, secondaryScale: Double
            public init(width: Double, height: Double, opacity: Double, force: Double,
                        altitude: Double, azimuth: Double, secondaryScale: Double = 1) {
                self.width = width
                self.height = height
                self.opacity = opacity
                self.force = force
                self.altitude = altitude
                self.azimuth = azimuth
                self.secondaryScale = secondaryScale
            }
        }
        /// View scale at which PencilKit generated this nib. Older profiles
        /// were authored directly in document coordinates.
        public var referenceZoom: Double?
        /// New held shapes use the selected point size directly. Older shapes
        /// and compass references retain their sampled width profiles.
        public var literalNib: Bool?
        /// Native path templates for held Pencil shapes. Optional for older notes.
        public var pencilTemplates: Data?
        public var templateWidth: Double?
        public var profile: [Nib]?

        /// A single scribble contains the shaft, turns and both wings.
        /// Replaying it on each component repeats the turns on the shaft.
        /// Use one real, median-area nib for the complete pen arrow.
        public func uniformArrowProfile() -> Self {
            guard pencilTemplates == nil, let profile else { return self }
            let visible = profile.filter {
                $0.width > 0 && $0.height > 0 && $0.opacity > 0 &&
                    ($0.width * $0.height).isFinite
            }.sorted { $0.width * $0.height < $1.width * $1.height }
            guard !visible.isEmpty else { return self }
            let nib = visible[visible.count / 2]
            var copy = self
            copy.profile = [nib, nib]
            return copy
        }
        public var seed: UInt32?
        public var force: Double
        public var altitude: Double
        public var azimuth: Double
        public init(force: Double = 1, altitude: Double = .pi / 2, azimuth: Double = 0) {
            self.force = force
            self.altitude = altitude
            self.azimuth = azimuth
        }
    }
    public var snappedInk: SnappedInk?
    /// Unified canvas stacking order (relative to `VeritasDocument.inkZOrder`).
    public var zOrder: Double
    /// Optional ID of a `Family.paper` ("Notes and Tape") sticker that acts as this shape's mini-canvas parent.
    public var parentStickerID: UUID?
    public var groupID: UUID?
    public var startAttachment: ArrowEndpointAttachment?
    public var endAttachment: ArrowEndpointAttachment?
    /// Paper polarity this shape was drawn on (`nil` for legacy shapes). Its Black/White stroke
    /// and fill mirror only when the current paper polarity differs from this value.
    public var authoredPaperDark: Bool?

    public init(
        id: UUID = UUID(),
        kind: GeometricShapeKind,
        rect: RectD,
        rotation: Double = 0,
        strokeColor: ColorRGBA,
        fillColor: ColorRGBA? = nil,
        strokeWidth: Double = 3.1875,
        dashPattern: InkDashPattern = .solid,
        pageIndex: Int = 0,
        labelText: String? = nil,
        customVertices: [Vec2]? = nil,
        customHoles: [[Vec2]]? = nil,
        isOpenOutline: Bool? = nil,
        isPartiallyErased: Bool? = nil,
        polygonSides: Int? = nil,
        cornerRadius: Double = 0,
        isLocked: Bool = false,
        lineStart: Vec2? = nil,
        lineEnd: Vec2? = nil,
        controlPoint: Vec2? = nil,
        orthogonalWaypoints: [Vec2]? = nil,
        erasedPaths: [ErasedMaskPath] = [],
        toolKind: InkToolKind = .pen,
        zOrder: Double = -10.0,
        parentStickerID: UUID? = nil,
        groupID: UUID? = nil,
        startAttachment: ArrowEndpointAttachment? = nil,
        endAttachment: ArrowEndpointAttachment? = nil,
        authoredPaperDark: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.rotation = rotation
        self.strokeColor = strokeColor
        self.fillColor = fillColor
        self.strokeWidth = strokeWidth
        self.dashPattern = dashPattern
        self.pageIndex = pageIndex
        self.labelText = labelText
        self.customVertices = customVertices
        self.customHoles = customHoles
        self.isOpenOutline = isOpenOutline
        self.isPartiallyErased = isPartiallyErased
        self.polygonSides = polygonSides
        self.cornerRadius = cornerRadius
        self.isLocked = isLocked
        self.lineStart = lineStart
        self.lineEnd = lineEnd
        self.controlPoint = controlPoint
        self.orthogonalWaypoints = orthogonalWaypoints
        self.erasedPaths = erasedPaths
        self.toolKind = toolKind
        self.zOrder = zOrder
        self.parentStickerID = parentStickerID
        self.groupID = groupID
        self.startAttachment = startAttachment
        self.endAttachment = endAttachment
        self.authoredPaperDark = authoredPaperDark
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, rect, rotation, strokeColor, fillColor, strokeWidth, dashPattern
        case pageIndex, labelText, customVertices, customHoles, isOpenOutline, isPartiallyErased, polygonSides, cornerRadius, isLocked
        case lineStart, lineEnd, controlPoint, orthogonalWaypoints, erasedPaths, toolKind, zOrder, parentStickerID, groupID
        case snappedInk
        case startAttachment, endAttachment, authoredPaperDark
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(GeometricShapeKind.self, forKey: .kind)
        rect = try c.decode(RectD.self, forKey: .rect)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        strokeColor = try c.decode(ColorRGBA.self, forKey: .strokeColor)
        fillColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .fillColor)
        strokeWidth = try c.decode(Double.self, forKey: .strokeWidth)
        dashPattern = try c.decodeIfPresent(InkDashPattern.self, forKey: .dashPattern) ?? .solid
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        labelText = try c.decodeIfPresent(String.self, forKey: .labelText)
        customVertices = try c.decodeIfPresent([Vec2].self, forKey: .customVertices)
        customHoles = try c.decodeIfPresent([[Vec2]].self, forKey: .customHoles)
        isOpenOutline = try c.decodeIfPresent(Bool.self, forKey: .isOpenOutline)
        isPartiallyErased = try c.decodeIfPresent(Bool.self, forKey: .isPartiallyErased)
        polygonSides = try c.decodeIfPresent(Int.self, forKey: .polygonSides)
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        lineStart = try c.decodeIfPresent(Vec2.self, forKey: .lineStart)
        lineEnd = try c.decodeIfPresent(Vec2.self, forKey: .lineEnd)
        controlPoint = try c.decodeIfPresent(Vec2.self, forKey: .controlPoint)
        orthogonalWaypoints = try c.decodeIfPresent([Vec2].self, forKey: .orthogonalWaypoints)
        erasedPaths = try c.decodeIfPresent([ErasedMaskPath].self, forKey: .erasedPaths) ?? []
        toolKind = try c.decodeIfPresent(InkToolKind.self, forKey: .toolKind) ?? .pen
        snappedInk = try c.decodeIfPresent(SnappedInk.self, forKey: .snappedInk)
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? -10.0
        parentStickerID = try c.decodeIfPresent(UUID.self, forKey: .parentStickerID)
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        startAttachment = try c.decodeIfPresent(ArrowEndpointAttachment.self, forKey: .startAttachment)
        endAttachment = try c.decodeIfPresent(ArrowEndpointAttachment.self, forKey: .endAttachment)
        authoredPaperDark = try c.decodeIfPresent(Bool.self, forKey: .authoredPaperDark)
    }
}

// MARK: - Ghost element defence

public extension ShapeObject {
    /// Black/White stroke colour resolved for the current paper polarity.
    func displayStrokeColor(isDarkPaper: Bool, contentMatchesTheme: Bool) -> ColorRGBA {
        strokeColor.resolvedForPaper(
            isDarkPaper: isDarkPaper,
            contentMatchesTheme: contentMatchesTheme,
            authoredPaperDark: authoredPaperDark
        )
    }

    /// Black/White fill colour resolved for the current paper polarity.
    func displayFillColor(isDarkPaper: Bool, contentMatchesTheme: Bool) -> ColorRGBA? {
        fillColor?.resolvedForPaper(
            isDarkPaper: isDarkPaper,
            contentMatchesTheme: contentMatchesTheme,
            authoredPaperDark: authoredPaperDark
        )
    }
}

public extension InkStroke {
    /// True only when the stroke carries drawable geometry with finite
    /// coordinates. Interrupted gestures and older builds could persist
    /// zero-segment or NaN strokes: they are invisible on the live canvas yet
    /// remain hittable and can smear across an exported PDF.
    var isRenderableInk: Bool {
        guard !segments.isEmpty else { return false }
        guard baseWidth.isFinite, baseWidth > 0 else { return false }
        guard color.a > 0.0001 else { return false }
        var hasVisibleWidth = false
        var hasGeometry = false
        for seg in segments {
            guard seg.p0.x.isFinite, seg.p0.y.isFinite,
                  seg.cp1.x.isFinite, seg.cp1.y.isFinite,
                  seg.cp2.x.isFinite, seg.cp2.y.isFinite,
                  seg.p1.x.isFinite, seg.p1.y.isFinite,
                  seg.width0.isFinite, seg.width1.isFinite else { return false }
            if seg.width0 > 0.01 || seg.width1 > 0.01 {
                hasVisibleWidth = true
            }
            if seg.p0.distance(to: seg.p1) > 0.005 ||
                seg.p0.distance(to: seg.cp1) > 0.005 ||
                seg.p1.distance(to: seg.cp2) > 0.005 {
                hasGeometry = true
            }
        }
        guard hasVisibleWidth else { return false }
        // A deliberate single-tap dot (period, dot over an "i") is a zero-length
        // segment carrying a real nib width. Keep it instead of silently deleting it.
        let isIntentionalDot = baseWidth > 0.01
        return hasGeometry || isIntentionalDot
    }
}

public extension ShapeObject {
    /// Connector-style shapes carry world-space endpoints instead of an axis-aligned
    /// content box: straight connectors, curved arrows, and orthogonal elbow arrows.
    var isConnectorLike: Bool {
        kind == .connector || kind == .arrow || kind == .orthogonalArrow
    }

    /// True when this connector is part of a chain — at least one endpoint is attached to
    /// another canvas element. Chained connectors follow their targets (and re-route when
    /// those move) instead of being freely dragged or erased on their own.
    var isChainLocked: Bool {
        isConnectorLike && (startAttachment != nil || endAttachment != nil)
    }

    /// True when the shape carries non-empty label text "inside" it. Erasing such a shape
    /// would destroy the user's text, so it is only deletable, never erasable.
    var hasShapeLabelText: Bool {
        guard let text = labelText else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Match the vector fallback and arrow wings to the same measured
    /// nib used for a snapped shaft. The stored toolbar width stays editable.
    var arrowOutlineWidth: Double {
        guard kind == .arrow, toolKind == .applePen || toolKind == .pen || toolKind == .fountain,
              let profile = snappedInk?.profile, profile.count == 2, profile[0] == profile[1] else {
            return strokeWidth
        }
        let width = strokeWidth * profile[0].width
        return width.isFinite && width > 0 ? width : strokeWidth
    }

    /// The split geometry and the live eraser mask both break a chain target.
    var canParticipateInChain: Bool {
        isPartiallyErased != true && isOpenOutline != true &&
            erasedPaths.isEmpty && (customHoles?.isEmpty ?? true)
    }

    var canStartChain: Bool { !isConnectorLike && canParticipateInChain }

    /// Only complete, intact, non-connector shapes offer "Add text".
    /// Partially erased, split, notched, holed, or opened shapes are excluded
    /// (while preserving editability if they already hold text).
    var canHoldShapeLabelText: Bool {
        guard !isConnectorLike else { return false }
        if hasShapeLabelText { return true }
        return canStartChain
    }

    /// Elements the eraser intentionally skips: chained connectors (must be removed from the
    /// chain first) and shapes that hold text (must be deleted). Everything else — plain
    /// shapes and free-standing lines/arrows — erases normally.
    var isEraseProtected: Bool {
        isChainLocked || hasShapeLabelText
    }

    /// Rejects degenerate, non-finite, or fully invisible shapes (the shape
    /// equivalent of a ghost stroke).
    var isRenderableShape: Bool {
        guard rect.x.isFinite, rect.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              strokeWidth.isFinite, rotation.isFinite else { return false }
        if let ls = lineStart, let le = lineEnd {
            guard ls.x.isFinite, ls.y.isFinite, le.x.isFinite, le.y.isFinite else { return false }
        }
        if let cp = controlPoint {
            guard cp.x.isFinite, cp.y.isFinite else { return false }
        }
        let hasVisibleStroke = strokeWidth > 0.01 && strokeColor.a > 0.0001
        let hasVisibleFill = (fillColor?.a ?? 0) > 0.0001
        switch kind {
        case .connector, .arrow, .orthogonalArrow:
            let visible = hasVisibleStroke || hasVisibleFill
            if let start = lineStart, let end = lineEnd {
                return visible && start.distance(to: end) > 0.01
            }
            // Legacy arrows stored only a frame; accept them while still
            // rejecting zero-extent ghosts.
            return visible && (rect.width > 0.01 || rect.height > 0.01)
        default:
            if isOpenOutline == true {
                guard let verts = customVertices, verts.count >= 2 else { return false }
                return hasVisibleStroke && (rect.width > 0.01 || rect.height > 0.01)
            }
            guard rect.width > 0.01, rect.height > 0.01 else { return false }
            return hasVisibleStroke || hasVisibleFill
        }
    }
}

public extension VeritasDocument {
    /// Drops ghost ink/shapes and repairs stale bounds. Safe to call on load,
    /// before export, and after paste/undo restoration.
    mutating func sanitizeCanvasElements() {
        strokes.removeAll { !$0.isRenderableInk }
        shapes.removeAll { !$0.isRenderableShape }
        for i in strokes.indices {
            strokes[i].recomputeBounds()
        }

        // Only elements that survived the ghost filter may remain connector targets.
        let validShapeIDs = Set(shapes.map(\.id))
        let validTextBoxIDs = Set(textBoxes.map(\.id))
        let validImageIDs = Set(images.map(\.id))
        let validStickerIDs = Set(stickers.map(\.id))
        let validMediaEmbedIDs = Set(mediaEmbeds.map(\.id))
        let validTableIDs = Set(tables.map(\.id))
        let validPageIDs = Set(pages.map(\.id))
        let maxPageIndex = max(0, pages.count - 1)
        let plainTextLength = (richBodyPlainText as NSString).length

        func isAvailableTarget(_ attachment: ArrowEndpointAttachment) -> Bool {
            switch attachment.targetKind {
            case .shape: return validShapeIDs.contains(attachment.targetID)
            case .textBox: return validTextBoxIDs.contains(attachment.targetID)
            case .image: return validImageIDs.contains(attachment.targetID)
            case .sticker: return validStickerIDs.contains(attachment.targetID)
            case .mediaEmbed: return validMediaEmbedIDs.contains(attachment.targetID)
            case .table: return validTableIDs.contains(attachment.targetID)
            case .whiteboardPDF: return validPageIDs.contains(attachment.targetID)
            }
        }

        for i in shapes.indices {
            if let start = shapes[i].startAttachment, !isAvailableTarget(start) {
                shapes[i].startAttachment = nil
            }
            if let end = shapes[i].endAttachment, !isAvailableTarget(end) {
                shapes[i].endAttachment = nil
            }
            if let parent = shapes[i].parentStickerID, !validStickerIDs.contains(parent) {
                shapes[i].parentStickerID = nil
            }
            shapes[i].pageIndex = min(max(shapes[i].pageIndex, 0), maxPageIndex)
        }

        for i in strokes.indices {
            if let parent = strokes[i].parentStickerID, !validStickerIDs.contains(parent) {
                strokes[i].parentStickerID = nil
            }
            strokes[i].pageIndex = min(max(strokes[i].pageIndex, 0), maxPageIndex)
        }

        for i in textBoxes.indices {
            if let parent = textBoxes[i].parentStickerID, !validStickerIDs.contains(parent) {
                textBoxes[i].parentStickerID = nil
            }
            textBoxes[i].pageIndex = min(max(textBoxes[i].pageIndex, 0), maxPageIndex)
        }

        for i in tapes.indices {
            tapes[i].pageIndex = min(max(tapes[i].pageIndex, 0), maxPageIndex)
        }
        for i in images.indices {
            images[i].pageIndex = min(max(images[i].pageIndex, 0), maxPageIndex)
            if let anchor = images[i].anchorCharIndex {
                images[i].anchorCharIndex = min(max(0, anchor), plainTextLength)
            }
        }
        for i in stickers.indices {
            stickers[i].pageIndex = min(max(stickers[i].pageIndex, 0), maxPageIndex)
        }
        for i in mediaEmbeds.indices {
            mediaEmbeds[i].pageIndex = min(max(mediaEmbeds[i].pageIndex, 0), maxPageIndex)
        }
        for i in tables.indices {
            tables[i].pageIndex = min(max(tables[i].pageIndex, 0), maxPageIndex)
            if let anchor = tables[i].anchorCharIndex {
                tables[i].anchorCharIndex = min(max(0, anchor), plainTextLength)
            }
        }
        for i in mindMaps.indices {
            mindMaps[i].pageIndex = min(max(mindMaps[i].pageIndex, 0), maxPageIndex)
        }
        for i in pins.indices {
            pins[i].pageIndex = min(max(pins[i].pageIndex, 0), maxPageIndex)
        }
    }
}

public enum TapePatternStyle: String, Codable, CaseIterable, Sendable {
    case solid
    case diagonalStripes
    case checkerboard
    case dots
    case crosshatch

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TapePatternStyle(rawValue: raw) ?? .solid
    }
}

public struct TapeStrip: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var start: Vec2
    public var end: Vec2
    public var points: [Vec2]
    public var thickness: Double
    public var color: ColorRGBA
    public var pattern: TapePatternStyle
    public var isRevealed: Bool
    public var pageIndex: Int
    public var groupID: UUID?

    public var pathPoints: [Vec2] {
        points.count >= 2 ? points : [start, end]
    }

    public init(
        id: UUID = UUID(),
        start: Vec2,
        end: Vec2,
        points: [Vec2] = [],
        thickness: Double = 28.0,
        color: ColorRGBA = ColorRGBA(hex: "#414754"),
        pattern: TapePatternStyle = .diagonalStripes,
        isRevealed: Bool = false,
        pageIndex: Int = 0,
        groupID: UUID? = nil
    ) {
        self.id = id
        self.start = points.first ?? start
        self.end = points.last ?? end
        self.points = points.count >= 2 ? points : [start, end]
        self.thickness = thickness
        self.color = color
        self.pattern = pattern
        self.isRevealed = isRevealed
        self.pageIndex = pageIndex
        self.groupID = groupID
    }

    enum CodingKeys: String, CodingKey {
        case id, start, end, points, thickness, color, pattern, isRevealed, pageIndex, groupID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(Vec2.self, forKey: .start)
        end = try c.decode(Vec2.self, forKey: .end)
        let decodedPts = try c.decodeIfPresent([Vec2].self, forKey: .points) ?? []
        points = decodedPts.count >= 2 ? decodedPts : [start, end]
        thickness = try c.decode(Double.self, forKey: .thickness)
        color = try c.decode(ColorRGBA.self, forKey: .color)
        pattern = try c.decodeIfPresent(TapePatternStyle.self, forKey: .pattern) ?? .diagonalStripes
        isRevealed = try c.decode(Bool.self, forKey: .isRevealed)
        pageIndex = try c.decode(Int.self, forKey: .pageIndex)
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
    }
}

/// Persistent cross-note deep-link reference attached to a pulled excerpt (image or text box).
public struct VeritasDeepLinkSource: Codable, Hashable, Sendable {
    public var sourceNoteID: UUID
    public var sourceNoteTitle: String
    public var sourcePageID: UUID?
    public var sourcePageIndex: Int
    /// Normalized rectangle (`0...1`) within the source page for jump-back highlight.
    public var normalizedRect: RectD
    /// Optional exact canvas rectangle in source note coordinates.
    public var sourceCanvasRect: RectD?
    /// Short preview caption for backlink lists.
    public var excerptPreviewText: String?

    public init(
        sourceNoteID: UUID,
        sourceNoteTitle: String,
        sourcePageID: UUID? = nil,
        sourcePageIndex: Int,
        normalizedRect: RectD,
        sourceCanvasRect: RectD? = nil,
        excerptPreviewText: String? = nil
    ) {
        self.sourceNoteID = sourceNoteID
        self.sourceNoteTitle = sourceNoteTitle
        self.sourcePageID = sourcePageID
        self.sourcePageIndex = sourcePageIndex
        self.normalizedRect = normalizedRect
        self.sourceCanvasRect = sourceCanvasRect
        self.excerptPreviewText = excerptPreviewText
    }

    enum CodingKeys: String, CodingKey {
        case sourceNoteID, sourceNoteTitle, sourcePageID, sourcePageIndex, normalizedRect, sourceCanvasRect, excerptPreviewText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceNoteID = try c.decode(UUID.self, forKey: .sourceNoteID)
        sourceNoteTitle = try c.decodeIfPresent(String.self, forKey: .sourceNoteTitle) ?? "Note"
        sourcePageID = try c.decodeIfPresent(UUID.self, forKey: .sourcePageID)
        sourcePageIndex = try c.decodeIfPresent(Int.self, forKey: .sourcePageIndex) ?? 0
        normalizedRect = try c.decodeIfPresent(RectD.self, forKey: .normalizedRect) ?? .zero
        sourceCanvasRect = try c.decodeIfPresent(RectD.self, forKey: .sourceCanvasRect)
        excerptPreviewText = try c.decodeIfPresent(String.self, forKey: .excerptPreviewText)
    }
}

public struct NoteTextBox: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var rect: RectD
    public var text: String
    public var fontFamily: String
    public var fontSize: Double
    public var color: ColorRGBA
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderline: Bool
    public var textAlignmentRaw: Int
    public var isRTL: Bool
    public var narrowMargins: Bool
    public var isDocumentFlow: Bool
    public var pageIndex: Int
    public var cornerRadius: Double
    public var isLocked: Bool
    public var audioOffsetSeconds: Double?
    public var zOrder: Double
    /// Optional ID of a `Family.paper` ("Notes and Tape") sticker that acts as this text box's mini-canvas parent.
    public var parentStickerID: UUID?
    /// Optional cross-note deep link pointing back to the source note/page/region this excerpt came from.
    public var deepLinkSource: VeritasDeepLinkSource?
    public var groupID: UUID?
    /// In-plane rotation (radians) applied about the box center. Defaults to 0 for every legacy note.
    /// Used so text attached to a rotated sticker (`parentStickerID`) rotates with it.
    public var rotation: Double
    /// Paper polarity this text box was authored on (`nil` for legacy boxes). Black/White text
    /// mirrors only when the current paper polarity differs from this value.
    public var authoredPaperDark: Bool?

    public init(
        id: UUID = UUID(),
        rect: RectD,
        text: String,
        fontFamily: String = "Inter",
        fontSize: Double = 14.0,
        color: ColorRGBA = .black,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        textAlignmentRaw: Int = 0,
        isRTL: Bool = false,
        narrowMargins: Bool = false,
        isDocumentFlow: Bool = false,
        pageIndex: Int = 0,
        cornerRadius: Double = 0,
        isLocked: Bool = false,
        audioOffsetSeconds: Double? = nil,
        zOrder: Double = 10.0,
        parentStickerID: UUID? = nil,
        deepLinkSource: VeritasDeepLinkSource? = nil,
        groupID: UUID? = nil,
        rotation: Double = 0,
        authoredPaperDark: Bool? = nil
    ) {
        self.id = id
        self.rect = rect
        self.text = text
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.color = color
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.textAlignmentRaw = textAlignmentRaw
        self.isRTL = isRTL
        self.narrowMargins = narrowMargins
        self.isDocumentFlow = isDocumentFlow
        self.pageIndex = pageIndex
        self.cornerRadius = cornerRadius
        self.isLocked = isLocked
        self.audioOffsetSeconds = audioOffsetSeconds
        self.zOrder = zOrder
        self.parentStickerID = parentStickerID
        self.deepLinkSource = deepLinkSource
        self.groupID = groupID
        self.rotation = rotation
        self.authoredPaperDark = authoredPaperDark
    }

    enum CodingKeys: String, CodingKey {
        case id, rect, text, fontFamily, fontSize, color, isBold, isItalic, isUnderline
        case textAlignmentRaw, isRTL, narrowMargins, isDocumentFlow, pageIndex
        case cornerRadius, isLocked, audioOffsetSeconds, zOrder, parentStickerID, deepLinkSource, groupID
        case rotation, authoredPaperDark
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        rect = try c.decode(RectD.self, forKey: .rect)
        text = try c.decode(String.self, forKey: .text)
        fontFamily = try c.decodeIfPresent(String.self, forKey: .fontFamily) ?? "Inter"
        fontSize = try c.decode(Double.self, forKey: .fontSize)
        color = try c.decode(ColorRGBA.self, forKey: .color)
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline) ?? false
        textAlignmentRaw = try c.decodeIfPresent(Int.self, forKey: .textAlignmentRaw) ?? 0
        isRTL = try c.decodeIfPresent(Bool.self, forKey: .isRTL) ?? false
        narrowMargins = try c.decodeIfPresent(Bool.self, forKey: .narrowMargins) ?? false
        isDocumentFlow = try c.decodeIfPresent(Bool.self, forKey: .isDocumentFlow) ?? false
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        audioOffsetSeconds = try c.decodeIfPresent(Double.self, forKey: .audioOffsetSeconds)
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? 10.0
        parentStickerID = try c.decodeIfPresent(UUID.self, forKey: .parentStickerID)
        deepLinkSource = try c.decodeIfPresent(VeritasDeepLinkSource.self, forKey: .deepLinkSource)
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        authoredPaperDark = try c.decodeIfPresent(Bool.self, forKey: .authoredPaperDark)
    }
}

public extension NoteTextBox {
    /// Black/White text colour resolved for the current paper polarity.
    func displayColor(isDarkPaper: Bool, contentMatchesTheme: Bool) -> ColorRGBA {
        color.resolvedForPaper(
            isDarkPaper: isDarkPaper,
            contentMatchesTheme: contentMatchesTheme,
            authoredPaperDark: authoredPaperDark
        )
    }
}

public enum TextFlowWrapMode: String, Codable, CaseIterable, Sendable {
    case wrapSquare
    case breakText
    case inFront

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TextFlowWrapMode(rawValue: raw) ?? .breakText
    }
}

/// How a rich-text-document image/table is positioned on the flowing page.
///
/// - `.floating` (the historic behaviour, and the default for every legacy note) keeps the object
///   pinned to its stored `rect`, so it stays put when text above it grows or shrinks.
/// - `.anchored` binds the object to a surrounding text position via `anchorCharIndex`: inserting
///   or deleting text above the anchor shifts the object down or up with the flow of the document.
///
/// Decoded with a `.floating` fallback so older `.veritas.json` notes always load.
public enum TextObjectPlacement: String, Codable, CaseIterable, Sendable {
    case floating
    case anchored

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TextObjectPlacement(rawValue: raw) ?? .floating
    }
}

/// An embedded raster photo, scanned page image, or PNG/JPEG asset placed on a note canvas.
public struct VeritasImageObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var isLocked = false
    public var assetFilename: String
    public var rect: RectD
    public var rotation: Double
    public var pageIndex: Int
    public var zOrder: Double
    public var textWrapMode: TextFlowWrapMode
    /// Floating vs. text-anchored placement inside a `textDocument` note. Legacy notes decode as
    /// `.floating`, preserving their exact stored geometry.
    public var placement: TextObjectPlacement
    /// UTF-16 character index into the document's plain text that this object follows while
    /// `placement == .anchored`. `nil` for floating objects.
    public var anchorCharIndex: Int?
    /// Optional cross-note deep link pointing back to the source note/page/region this excerpt came from.
    public var deepLinkSource: VeritasDeepLinkSource?
    public var tags: [String]
    public var groupID: UUID?
    /// Optional modern Docs (`!classicToolbars`) display & non-destructive markup metadata (8M.4).
    public var displayFit: DocsImageFit? = nil
    public var displaySize: DocsImageSize? = nil
    public var markupFilename: String? = nil
    /// Canonical authored canvas dimensions for `markupFilename` (8O.4 / G11).
    /// Nil for legacy drawings so we never distort old ink.
    public var markupCanvasWidth: Double? = nil
    public var markupCanvasHeight: Double? = nil
    public var caption: String? = nil

    public var isAnchored: Bool { placement == .anchored && anchorCharIndex != nil }

    public init(
        id: UUID = UUID(),
        assetFilename: String,
        rect: RectD,
        rotation: Double = 0,
        pageIndex: Int = 0,
        zOrder: Double = -20.0,
        textWrapMode: TextFlowWrapMode = .wrapSquare,
        placement: TextObjectPlacement = .floating,
        anchorCharIndex: Int? = nil,
        deepLinkSource: VeritasDeepLinkSource? = nil,
        tags: [String] = [],
        groupID: UUID? = nil
    ) {
        self.id = id
        self.assetFilename = assetFilename
        self.rect = rect
        self.rotation = rotation
        self.pageIndex = pageIndex
        self.zOrder = zOrder
        self.textWrapMode = textWrapMode
        self.placement = placement
        self.anchorCharIndex = anchorCharIndex
        self.deepLinkSource = deepLinkSource
        self.tags = tags
        self.groupID = groupID
    }

    enum CodingKeys: String, CodingKey {
        case id, isLocked, assetFilename, rect, rotation, pageIndex, zOrder, textWrapMode, placement, anchorCharIndex, deepLinkSource, tags, groupID
        case displayFit, displaySize, markupFilename, markupCanvasWidth, markupCanvasHeight, caption
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        assetFilename = try c.decode(String.self, forKey: .assetFilename)
        rect = try c.decode(RectD.self, forKey: .rect)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? -20.0
        textWrapMode = try c.decodeIfPresent(TextFlowWrapMode.self, forKey: .textWrapMode) ?? .wrapSquare
        placement = try c.decodeIfPresent(TextObjectPlacement.self, forKey: .placement) ?? .floating
        anchorCharIndex = try c.decodeIfPresent(Int.self, forKey: .anchorCharIndex)
        deepLinkSource = try c.decodeIfPresent(VeritasDeepLinkSource.self, forKey: .deepLinkSource)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        displayFit = try c.decodeIfPresent(DocsImageFit.self, forKey: .displayFit)
        displaySize = try c.decodeIfPresent(DocsImageSize.self, forKey: .displaySize)
        markupFilename = try c.decodeIfPresent(String.self, forKey: .markupFilename)
        markupCanvasWidth = try c.decodeIfPresent(Double.self, forKey: .markupCanvasWidth)
        markupCanvasHeight = try c.decodeIfPresent(Double.self, forKey: .markupCanvasHeight)
        caption = try c.decodeIfPresent(String.self, forKey: .caption)
    }
}

/// Built-in vector sticker (or user photo-cutout sticker) placed beneath ink on a note canvas.
public struct StickerObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var stickerKind: String
    public var customAssetFilename: String?
    public var rect: RectD
    public var rotation: Double
    public var pageIndex: Int
    public var isLocked: Bool
    public var zOrder: Double
    public var tags: [String]
    public var groupID: UUID?

    public init(
        id: UUID = UUID(),
        stickerKind: String,
        customAssetFilename: String? = nil,
        rect: RectD,
        rotation: Double = 0,
        pageIndex: Int = 0,
        isLocked: Bool = false,
        zOrder: Double = -15.0,
        tags: [String] = [],
        groupID: UUID? = nil
    ) {
        self.id = id
        self.stickerKind = stickerKind
        self.customAssetFilename = customAssetFilename
        self.rect = rect
        self.rotation = rotation
        self.pageIndex = pageIndex
        self.isLocked = isLocked
        self.zOrder = zOrder
        self.tags = tags
        self.groupID = groupID
    }

    enum CodingKeys: String, CodingKey {
        case id, stickerKind, customAssetFilename, rect, rotation, pageIndex, isLocked, zOrder, tags, groupID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        stickerKind = try c.decode(String.self, forKey: .stickerKind)
        customAssetFilename = try c.decodeIfPresent(String.self, forKey: .customAssetFilename)
        rect = try c.decode(RectD.self, forKey: .rect)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? -15.0
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
    }
}

public enum MediaEmbedKind: String, Codable, CaseIterable, Sendable {
    case webArticle
    case videoURL
    case videoFile

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MediaEmbedKind(rawValue: raw) ?? .webArticle
    }
}

/// Embedded clickable Web Article card or playable Video card placed on a note canvas.
public struct MediaEmbedObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: MediaEmbedKind
    public var title: String
    public var urlString: String?
    public var assetFilename: String?
    public var thumbnailFilename: String?
    public var rect: RectD
    public var pageIndex: Int
    public var isLocked: Bool
    public var zOrder: Double
    public var tags: [String]
    public var groupID: UUID?
    public var rotation: Double

    public init(
        id: UUID = UUID(),
        kind: MediaEmbedKind,
        title: String,
        urlString: String? = nil,
        assetFilename: String? = nil,
        thumbnailFilename: String? = nil,
        rect: RectD,
        pageIndex: Int = 0,
        isLocked: Bool = false,
        zOrder: Double = 5.0,
        tags: [String] = [],
        groupID: UUID? = nil,
        rotation: Double = 0.0
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.urlString = urlString
        self.assetFilename = assetFilename
        self.thumbnailFilename = thumbnailFilename
        self.rect = rect
        self.pageIndex = pageIndex
        self.isLocked = isLocked
        self.zOrder = zOrder
        self.tags = tags
        self.groupID = groupID
        self.rotation = rotation
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, urlString, assetFilename, thumbnailFilename, rect, pageIndex, isLocked, zOrder, tags, groupID, rotation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(MediaEmbedKind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        urlString = try c.decodeIfPresent(String.self, forKey: .urlString)
        assetFilename = try c.decodeIfPresent(String.self, forKey: .assetFilename)
        thumbnailFilename = try c.decodeIfPresent(String.self, forKey: .thumbnailFilename)
        rect = try c.decode(RectD.self, forKey: .rect)
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? 5.0
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0.0
    }
}

// MARK: - Paper & Page Specifications

public enum PaperSizePreset: String, Codable, CaseIterable, Sendable {
    case letter
    case legal
    case tabloid
    case a5
    case a4
    case a3
    case widescreen
    case whiteboard

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PaperSizePreset(rawValue: raw) ?? .letter
    }

    /// Exact dimensions in points from standard paper PDF MediaBoxes + Widescreen (16:9).
    public var pointSize: (width: Double, height: Double) {
        switch self {
        case .letter: return (612.0, 792.0)
        case .legal: return (612.0, 1008.0)
        case .tabloid: return (792.0, 1224.0)
        case .a5: return (419.528, 595.276)
        case .a4: return (595.276, 841.89)
        case .a3: return (841.89, 1190.55)
        case .widescreen: return (960.0, 540.0)
        case .whiteboard: return (4096.0, 4096.0)
        }
    }

    public var displayName: String {
        switch self {
        case .letter: return "US Letter"
        case .legal: return "US Legal"
        case .tabloid: return "Tabloid"
        case .a5: return "A5"
        case .a4: return "A4"
        case .a3: return "A3"
        case .widescreen: return "Widescreen (16:9)"
        case .whiteboard: return "Whiteboard"
        }
    }
}

public enum PaperTemplatePattern: String, Codable, CaseIterable, Sendable {
    case blank
    case dotsSmall
    case dotsMedium
    case linesCollege
    case linesNarrow
    case linesWide
    case gridSmall
    case gridEngineering
    case cornell
    case isometric
    // Extended paper patterns
    case music
    case checklist
    case penmanship
    case dayPlanner
    case weekPlanner
    case storyboard

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PaperTemplatePattern(rawValue: raw) ?? .blank
    }

    public var displayName: String {
        switch self {
        case .blank: return "Blank"
        case .dotsSmall: return "Small Dots"
        case .dotsMedium: return "Medium Dots"
        case .linesCollege: return "College Ruled"
        case .linesNarrow: return "Narrow Ruled"
        case .linesWide: return "Wide Ruled"
        case .gridSmall: return "Small Grid"
        case .gridEngineering: return "Engineering Grid"
        case .cornell: return "Cornell"
        case .isometric: return "Isometric"
        case .music: return "Music Staff"
        case .checklist: return "Checklist"
        case .penmanship: return "Penmanship"
        case .dayPlanner: return "Day Planner"
        case .weekPlanner: return "Week Planner"
        case .storyboard: return "Storyboard"
        }
    }
}

public enum PaperThemeColor: String, Codable, CaseIterable, Sendable {
    case white
    case cream
    case dark
    // Extended paper tones
    case ivory
    case legalPad
    case slateGray
    case kraft
    case sage
    case blush
    case charcoal
    case chalkboard

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PaperThemeColor(rawValue: raw) ?? .white
    }

    public var displayName: String {
        switch self {
        case .white: return "White"
        case .cream: return "Cream / Sepia"
        case .dark: return "Midnight Dark"
        case .ivory: return "Ivory"
        case .legalPad: return "Legal Yellow"
        case .slateGray: return "Warm Gray"
        case .kraft: return "Kraft"
        case .sage: return "Sage"
        case .blush: return "Blush"
        case .charcoal: return "Charcoal"
        case .chalkboard: return "Chalkboard"
        }
    }

    public var isDarkPaper: Bool {
        switch self {
        case .dark, .charcoal, .chalkboard: return true
        default: return false
        }
    }

    public var lightColor: ColorRGBA {
        switch self {
        case .white: return ColorRGBA(hex: "#FFFFFF")
        case .cream: return ColorRGBA(hex: "#F8F1BF")
        case .dark: return ColorRGBA(hex: "#000000")
        case .ivory: return ColorRGBA(r: 0.992, g: 0.976, b: 0.925, a: 1.0)
        case .legalPad: return ColorRGBA(r: 1.0, g: 0.973, b: 0.765, a: 1.0)
        case .slateGray: return ColorRGBA(r: 0.925, g: 0.929, b: 0.937, a: 1.0)
        case .kraft: return ColorRGBA(r: 0.851, g: 0.769, b: 0.627, a: 1.0)
        case .sage: return ColorRGBA(r: 0.867, g: 0.898, b: 0.843, a: 1.0)
        case .blush: return ColorRGBA(r: 0.965, g: 0.894, b: 0.878, a: 1.0)
        case .charcoal: return ColorRGBA(r: 0.165, g: 0.169, b: 0.184, a: 1.0)
        case .chalkboard: return ColorRGBA(r: 0.169, g: 0.243, b: 0.212, a: 1.0)
        }
    }

    public var patternColor: ColorRGBA {
        if isDarkPaper {
            return ColorRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.24)
        }
        return ColorRGBA(r: 0.45, g: 0.49, b: 0.56, a: 0.45)
    }
}

// MARK: - Veritas Note Cover Models

public enum VeritasCoverStyle: String, Codable, CaseIterable, Sendable {
    case firstPage
    case cloth
    case print
    case customImage

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VeritasCoverStyle(rawValue: raw) ?? .firstPage
    }
}

public enum VeritasClothColor: String, Codable, CaseIterable, Sendable {
    case oxblood, tomato, mustard, moss, jade, cobalt, navy, plum, slate, rose, oat

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VeritasClothColor(rawValue: raw) ?? .cobalt
    }

    public var displayName: String { rawValue.capitalized }

    public var hexRGB: String {
        switch self {
        case .oxblood: return "#6E2326"
        case .tomato: return "#C9452F"
        case .mustard: return "#D49B28"
        case .moss: return "#4C6245"
        case .jade: return "#3E6B64"
        case .cobalt: return "#2747B8"
        case .navy: return "#1E2D52"
        case .plum: return "#563254"
        case .slate: return "#4A5260"
        case .rose: return "#B66872"
        case .oat: return "#CEC2AC"
        }
    }
}

public enum VeritasRisoInk: String, Codable, CaseIterable, Sendable {
    case pink, yellow, teal, blue, black

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VeritasRisoInk(rawValue: raw) ?? .blue
    }

    public var hexRGB: String {
        switch self {
        case .pink: return "#FF48B0"
        case .yellow: return "#FFE800"
        case .teal: return "#00A99D"
        case .blue: return "#0078BF"
        case .black: return "#1E1E24"
        }
    }
}

public struct VeritasCoverSpec: Codable, Hashable, Sendable {
    public var style: VeritasCoverStyle
    public var cloth: VeritasClothColor
    public var primaryInk: VeritasRisoInk
    public var secondaryInk: VeritasRisoInk
    public var seed: UInt32
    public var customImageFilename: String?

    public init(
        style: VeritasCoverStyle = .cloth,
        cloth: VeritasClothColor = .cobalt,
        primaryInk: VeritasRisoInk = .blue,
        secondaryInk: VeritasRisoInk = .yellow,
        seed: UInt32 = 1,
        customImageFilename: String? = nil
    ) {
        self.style = style
        self.cloth = cloth
        self.primaryInk = primaryInk
        self.secondaryInk = secondaryInk
        self.seed = seed
        self.customImageFilename = customImageFilename
    }

    enum CodingKeys: String, CodingKey {
        case style, cloth, primaryInk, secondaryInk, seed, customImageFilename
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(VeritasCoverStyle.self, forKey: .style) ?? .firstPage
        cloth = try c.decodeIfPresent(VeritasClothColor.self, forKey: .cloth) ?? .cobalt
        primaryInk = try c.decodeIfPresent(VeritasRisoInk.self, forKey: .primaryInk) ?? .blue
        secondaryInk = try c.decodeIfPresent(VeritasRisoInk.self, forKey: .secondaryInk) ?? .yellow
        seed = try c.decodeIfPresent(UInt32.self, forKey: .seed) ?? 1
        customImageFilename = try c.decodeIfPresent(String.self, forKey: .customImageFilename)
    }
}

public enum CanvasLayoutMode: String, Codable, CaseIterable, Sendable {
    case seamless
    case singlePage
    case whiteboard
    case textDocument

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CanvasLayoutMode(rawValue: raw) ?? .seamless
    }
}

// MARK: - Interactive Tables, Mind Maps & Pins

public struct VeritasTableCell: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var row: Int
    public var col: Int
    public var text: String
    /// Only explicit formula edits enable evaluation. Old and pasted text stays inert.
    public var isFormula: Bool? {
        didSet { if isFormula != true { spreadsheetFormula = nil } }
    }
    public internal(set) var spreadsheetFormula: TableSpreadsheetFormula?
    public var numberFormat: TableNumberFormat?
    /// Optional presentation overrides used only by Docs tables.
    public var docsFont: String?
    public var docsCode: Bool?
    /// Note-local Docs page. Text is its literal title for search and calculations.
    public var docsPageID: UUID?
    public var fillColor: ColorRGBA?
    public var textColor: ColorRGBA?
    public var fontSize: Double
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderline: Bool
    public var isStrikethrough: Bool
    public var alignmentRaw: Int

    public init(
        id: UUID = UUID(),
        row: Int,
        col: Int,
        text: String = "",
        fillColor: ColorRGBA? = nil,
        textColor: ColorRGBA? = nil,
        fontSize: Double = 15.0,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false,
        alignmentRaw: Int = 0
    ) {
        self.id = id
        self.row = row
        self.col = col
        self.text = text
        self.fillColor = fillColor
        self.textColor = textColor
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.alignmentRaw = alignmentRaw
    }

    enum CodingKeys: String, CodingKey {
        case id, row, col, text, isFormula, spreadsheetFormula, numberFormat, docsFont, docsCode, docsPageID, fillColor, textColor, fontSize, isBold, isItalic, isUnderline, isStrikethrough, alignmentRaw
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        row = try c.decodeIfPresent(Int.self, forKey: .row) ?? 0
        col = try c.decodeIfPresent(Int.self, forKey: .col) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        isFormula = try c.decodeIfPresent(Bool.self, forKey: .isFormula)
        if isFormula == true {
            spreadsheetFormula = try c.decodeIfPresent(TableSpreadsheetFormula.self, forKey: .spreadsheetFormula)
        }
        // A future display style must not prevent loading the underlying cell.
        numberFormat = try? c.decode(TableNumberFormat.self, forKey: .numberFormat)
        docsFont = try c.decodeIfPresent(String.self, forKey: .docsFont)
        docsCode = try c.decodeIfPresent(Bool.self, forKey: .docsCode)
        docsPageID = try c.decodeIfPresent(UUID.self, forKey: .docsPageID)
        fillColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .fillColor)
        textColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .textColor)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 15.0
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline) ?? false
        isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
        alignmentRaw = try c.decodeIfPresent(Int.self, forKey: .alignmentRaw) ?? 0
    }
}

public struct VeritasTableObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var rect: RectD
    public var rows: Int
    public var columns: Int
    public internal(set) var hasHeaderRow = false
    public internal(set) var hasHeaderColumn = false
    /// Relative widths. A missing array uses the original equal-width grid.
    public internal(set) var columnWidths: [Double]?
    /// Optional stable column IDs backing ordinary-table Docs summary footers (8P.6 / P12 / R10).
    /// Nil for legacy and Handwritten Notes tables.
    public var docsColumnIDs: [UUID]?
    /// Optional ordinary-table summary footer operations keyed by stable column ID (outside `rows`/`cells`).
    public var docsColumnSummaries: [UUID: String]?
    public var bandColor: ColorRGBA?
    public var headerColor: ColorRGBA?
    public var cells: [VeritasTableCell]
    public var borderColor: ColorRGBA
    public var borderWidth: Double
    public var pageIndex: Int
    public var zOrder: Double
    public var isLocked: Bool
    public var textWrapMode: TextFlowWrapMode
    /// Floating vs. text-anchored placement inside a `textDocument` note. Legacy notes decode as
    /// `.floating`, preserving their exact stored geometry.
    public var placement: TextObjectPlacement
    /// UTF-16 character index into the document's plain text that this table follows while
    /// `placement == .anchored`. `nil` for floating tables.
    public var anchorCharIndex: Int?
    public var groupID: UUID?
    public var rotation: Double

    public var isAnchored: Bool { placement == .anchored && anchorCharIndex != nil }

    public init(
        id: UUID = UUID(),
        rect: RectD,
        rows: Int = 2,
        columns: Int = 2,
        cells: [VeritasTableCell]? = nil,
        borderColor: ColorRGBA = VeritasTableObject.defaultBorderColor,
        borderWidth: Double = VeritasTableObject.defaultBorderWidth,
        pageIndex: Int = 0,
        zOrder: Double = 12.0,
        isLocked: Bool = false,
        textWrapMode: TextFlowWrapMode = .breakText,
        placement: TextObjectPlacement = .floating,
        anchorCharIndex: Int? = nil,
        groupID: UUID? = nil,
        rotation: Double = 0.0
    ) {
        self.id = id
        self.rect = rect
        let rCount = max(1, rows)
        let cCount = max(1, columns)
        self.rows = rCount
        self.columns = cCount
        if let cells {
            self.cells = cells
        } else {
            var created: [VeritasTableCell] = []
            for r in 0..<rCount {
                for c in 0..<cCount {
                    created.append(VeritasTableCell(row: r, col: c))
                }
            }
            self.cells = created
        }
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.pageIndex = pageIndex
        self.zOrder = zOrder
        self.isLocked = isLocked
        self.textWrapMode = textWrapMode
        self.placement = placement
        self.anchorCharIndex = anchorCharIndex
        self.groupID = groupID
        self.rotation = rotation
    }

    enum CodingKeys: String, CodingKey {
        case id, rect, rows, columns, hasHeaderRow, hasHeaderColumn, columnWidths, docsColumnIDs, docsColumnSummaries, bandColor, headerColor, cells, borderColor, borderWidth, pageIndex, zOrder, isLocked, textWrapMode, placement, anchorCharIndex, groupID, rotation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        rect = try c.decode(RectD.self, forKey: .rect)
        // Corrupted/legacy JSON can carry 0 or negative dimensions; always clamp so
        // `rect.height / Double(rows)` and `0..<columns` can never divide by zero or crash.
        let decodedRows = try c.decode(Int.self, forKey: .rows)
        let decodedColumns = try c.decode(Int.self, forKey: .columns)
        rows = max(1, decodedRows)
        columns = max(1, decodedColumns)
        hasHeaderRow = try c.decodeIfPresent(Bool.self, forKey: .hasHeaderRow) ?? false
        hasHeaderColumn = try c.decodeIfPresent(Bool.self, forKey: .hasHeaderColumn) ?? false
        if let widths = try? c.decode([Double].self, forKey: .columnWidths),
           TableColumnLayout.valid(widths, count: columns) { columnWidths = widths }
        if let colIDs = try? c.decode([UUID].self, forKey: .docsColumnIDs), colIDs.count == columns {
            docsColumnIDs = colIDs
        }
        docsColumnSummaries = try? c.decode([UUID: String].self, forKey: .docsColumnSummaries)
        bandColor = try? c.decode(ColorRGBA.self, forKey: .bandColor)
        headerColor = try? c.decode(ColorRGBA.self, forKey: .headerColor)
        cells = try c.decode([VeritasTableCell].self, forKey: .cells)
        borderColor = try c.decode(ColorRGBA.self, forKey: .borderColor)
        borderWidth = try c.decode(Double.self, forKey: .borderWidth)
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? 12.0
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        textWrapMode = try c.decodeIfPresent(TextFlowWrapMode.self, forKey: .textWrapMode) ?? .breakText
        placement = try c.decodeIfPresent(TextObjectPlacement.self, forKey: .placement) ?? .floating
        anchorCharIndex = try c.decodeIfPresent(Int.self, forKey: .anchorCharIndex)
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0.0
    }

    public func cell(row: Int, col: Int) -> VeritasTableCell {
        if let index = cellIndex(row: row, col: col) { return cells[index] }
        return VeritasTableCell(row: row, col: col)
    }

    /// Reject callbacks from a departed field after a move, delete, lock or formula edit.
    public func canEditCell(_ original: VeritasTableCell) -> Bool {
        guard !isLocked, original.docsPageID == nil, original.isFormula != true, (0..<rows).contains(original.row),
              (0..<columns).contains(original.col) else { return false }
        guard let i = cellIndex(row: original.row, col: original.col) else {
            // A sparse, never-written coordinate is materialized on its first edit.
            return original.text.isEmpty
        }
        return cells[i].id == original.id && cells[i].docsPageID == nil && cells[i].isFormula != true
    }

    private func cellIndex(row: Int, col: Int) -> Int? {
        guard row >= 0, col >= 0, col < columns, row < rows else { return nil }
        if row <= (Int.max - col) / columns {
            let index = row * columns + col
            if cells.indices.contains(index), cells[index].row == row, cells[index].col == col { return index }
        }
        return cells.firstIndex { $0.row == row && $0.col == col }
    }

    public mutating func updateCell(_ updated: VeritasTableCell) {
        if let idx = cellIndex(row: updated.row, col: updated.col) {
            cells[idx] = updated
        } else {
            cells.append(updated)
        }
    }

    public mutating func addRow(preserveHeightPerRow: Bool = true) {
        insertRow(at: max(1, rows), preserveHeightPerRow: preserveHeightPerRow)
    }

    public mutating func insertRow(at index: Int, preserveHeightPerRow: Bool = true) {
        guard !isLocked else { return }
        let oldRows = max(1, rows)
        let clamped = max(0, min(oldRows, index))
        remapFormulas(rows: true, edit: .insert(clamped))
        let rowH = rect.height / Double(oldRows)
        for i in cells.indices where cells[i].row >= clamped {
            cells[i].row += 1
        }
        rows = oldRows + 1
        for c in 0..<columns {
            cells.append(VeritasTableCell(row: clamped, col: c))
        }
        if preserveHeightPerRow {
            rect.height += max(32.0, rowH)
        }
    }

    public mutating func addColumn(preserveWidthPerCol: Bool = true) {
        insertColumn(at: max(1, columns), preserveWidthPerCol: preserveWidthPerCol)
    }

    public mutating func insertColumn(at index: Int, preserveWidthPerCol: Bool = true) {
        guard !isLocked else { return }
        let oldCols = max(1, columns)
        let clamped = max(0, min(oldCols, index))
        remapFormulas(rows: false, edit: .insert(clamped))
        let colW = rect.width / Double(oldCols)
        var widths = columnWidths == nil ? nil : currentColumnWidths
        widths?.insert(preserveWidthPerCol ? max(64, colW) : colW, at: clamped)
        if var colIDs = docsColumnIDs, colIDs.count == oldCols {
            colIDs.insert(UUID(), at: clamped)
            docsColumnIDs = colIDs
        }
        for i in cells.indices where cells[i].col >= clamped {
            cells[i].col += 1
        }
        columns = oldCols + 1
        if let widths { storeWidths(widths) }
        for r in 0..<rows {
            cells.append(VeritasTableCell(row: r, col: clamped))
        }
        if preserveWidthPerCol {
            rect.width += max(64.0, colW)
        }
    }

    public mutating func removeRow(at index: Int) {
        guard !isLocked else { return }
        guard rows > 1, index >= 0, index < rows else { return }
        remapFormulas(rows: true, edit: .remove(index))
        let rowH = rect.height / Double(rows)
        cells.removeAll { $0.row == index }
        for i in cells.indices where cells[i].row > index {
            cells[i].row -= 1
        }
        rows -= 1
        rect.height = max(36.0, rect.height - rowH)
    }

    public mutating func removeColumn(at index: Int) {
        guard !isLocked else { return }
        guard columns > 1, index >= 0, index < columns else { return }
        remapFormulas(rows: false, edit: .remove(index))
        var widths = columnWidths == nil ? nil : currentColumnWidths
        let colW = widths?.remove(at: index) ?? rect.width / Double(columns)
        if var colIDs = docsColumnIDs, colIDs.indices.contains(index) {
            let removedID = colIDs.remove(at: index)
            docsColumnIDs = colIDs
            docsColumnSummaries?[removedID] = nil
            if docsColumnSummaries?.isEmpty == true { docsColumnSummaries = nil }
        }
        cells.removeAll { $0.col == index }
        for i in cells.indices where cells[i].col > index {
            cells[i].col -= 1
        }
        columns -= 1
        if let widths { storeWidths(widths) }
        rect.width = max(80.0, rect.width - colW)
    }
}

public struct VeritasMindMapNode: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var parentId: UUID?
    public var text: String
    public var position: Vec2
    public var color: ColorRGBA
    /// 0 = capsule pill, 1 = rounded rectangle, 2 = circle/oval, 3 = clean underline
    public var shapeStyle: Int
    public var isCollapsed: Bool

    public init(
        id: UUID = UUID(),
        parentId: UUID? = nil,
        text: String = "Topic",
        position: Vec2 = .zero,
        color: ColorRGBA = .veritasBlue,
        shapeStyle: Int = 0,
        isCollapsed: Bool = false
    ) {
        self.id = id
        self.parentId = parentId
        self.text = text
        self.position = position
        self.color = color
        self.shapeStyle = shapeStyle
        self.isCollapsed = isCollapsed
    }

    enum CodingKeys: String, CodingKey {
        case id, parentId, text, position, color, shapeStyle, isCollapsed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        parentId = try c.decodeIfPresent(UUID.self, forKey: .parentId)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? "Topic"
        position = try c.decodeIfPresent(Vec2.self, forKey: .position) ?? .zero
        color = try c.decodeIfPresent(ColorRGBA.self, forKey: .color) ?? .veritasBlue
        shapeStyle = try c.decodeIfPresent(Int.self, forKey: .shapeStyle) ?? 0
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
    }
}

public struct VeritasMindMapObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var nodes: [VeritasMindMapNode]
    public var pageIndex: Int
    public var zOrder: Double
    public var isLocked: Bool
    public var groupID: UUID?

    public init(
        id: UUID = UUID(),
        nodes: [VeritasMindMapNode] = [],
        pageIndex: Int = 0,
        zOrder: Double = 14.0,
        isLocked: Bool = false,
        groupID: UUID? = nil
    ) {
        self.id = id
        self.nodes = nodes
        self.pageIndex = pageIndex
        self.zOrder = zOrder
        self.isLocked = isLocked
        self.groupID = groupID
    }

    enum CodingKeys: String, CodingKey {
        case id, nodes, pageIndex, zOrder, isLocked, groupID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        nodes = try c.decodeIfPresent([VeritasMindMapNode].self, forKey: .nodes) ?? []
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        zOrder = try c.decodeIfPresent(Double.self, forKey: .zOrder) ?? 14.0
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
    }

    public static func starterMap(centeredAt center: Vec2, pageIndex: Int = 0) -> VeritasMindMapObject {
        let rootID = UUID()
        let root = VeritasMindMapNode(
            id: rootID,
            parentId: nil,
            text: "Central Idea",
            position: center,
            color: ColorRGBA(hex: "#006FFF"),
            shapeStyle: 1
        )
        let leftChild = VeritasMindMapNode(
            parentId: rootID,
            text: "Branch 1",
            position: Vec2(center.x - 165, center.y - 68),
            color: ColorRGBA(hex: "#FF9F0A"),
            shapeStyle: 0
        )
        let rightTop = VeritasMindMapNode(
            parentId: rootID,
            text: "Branch 2",
            position: Vec2(center.x + 165, center.y - 68),
            color: ColorRGBA(hex: "#30D158"),
            shapeStyle: 0
        )
        let rightBottom = VeritasMindMapNode(
            parentId: rootID,
            text: "Branch 3",
            position: Vec2(center.x + 165, center.y + 68),
            color: ColorRGBA(hex: "#AF52DE"),
            shapeStyle: 0
        )
        return VeritasMindMapObject(nodes: [root, leftChild, rightTop, rightBottom], pageIndex: pageIndex)
    }
}

public struct VeritasPinObject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var showTitle: Bool
    public var iconName: String
    public var color: ColorRGBA
    public var position: Vec2
    public var zoomLock: Bool
    public var savedZoom: Double
    /// 0 = Top Left, 1 = Center, 2 = Top Center
    public var jumpAnchorRaw: Int
    public var pageIndex: Int
    public var createdAt: Date
    public var groupID: UUID?

    private enum CodingKeys: String, CodingKey {
        case id, title, showTitle, iconName, color, position, zoomLock, savedZoom, jumpAnchorRaw, pageIndex, createdAt, groupID
    }

    public init(
        id: UUID = UUID(),
        title: String = "Pin",
        showTitle: Bool = true,
        iconName: String = "pin.fill",
        color: ColorRGBA = ColorRGBA(hex: "#FF9F0A"),
        position: Vec2 = .zero,
        zoomLock: Bool = false,
        savedZoom: Double = 1.0,
        jumpAnchorRaw: Int = 1,
        pageIndex: Int = 0,
        createdAt: Date = Date(),
        groupID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.showTitle = showTitle
        self.iconName = iconName
        self.color = color
        self.position = position
        self.zoomLock = zoomLock
        self.savedZoom = savedZoom
        self.jumpAnchorRaw = jumpAnchorRaw
        self.pageIndex = pageIndex
        self.createdAt = createdAt
        self.groupID = groupID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Pin"
        showTitle = try c.decodeIfPresent(Bool.self, forKey: .showTitle) ?? true
        iconName = try c.decodeIfPresent(String.self, forKey: .iconName) ?? "pin.fill"
        color = try c.decodeIfPresent(ColorRGBA.self, forKey: .color) ?? ColorRGBA(hex: "#FF9F0A")
        position = try c.decodeIfPresent(Vec2.self, forKey: .position) ?? .zero
        zoomLock = try c.decodeIfPresent(Bool.self, forKey: .zoomLock) ?? false
        savedZoom = try c.decodeIfPresent(Double.self, forKey: .savedZoom) ?? 1.0
        jumpAnchorRaw = try c.decodeIfPresent(Int.self, forKey: .jumpAnchorRaw) ?? 1
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
    }
}

public struct VeritasPage: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var index: Int
    public var width: Double
    public var height: Double
    public var isBookmarked: Bool
    public var pdfAssetFilename: String?
    public var pdfDisplayName: String?
    public var pdfPageIndex: Int?
    public var rotationDegrees: Int
    /// Optional explicit canvas placement (used for PDFs placed onto Infinite Whiteboard).
    public var originX: Double?
    public var originY: Double?
    /// Page-level study tags (e.g. `#formula`, `#exam`, `#doubt`).
    public var tags: [String]
    public var groupID: UUID?
    /// Free-angle continuous rotation (radians) used for PDF/EPUB pages placed on Infinite Whiteboard.
    public var rotation: Double

    public init(
        id: UUID = UUID(),
        index: Int,
        width: Double = 612.0,
        height: Double = 792.0,
        isBookmarked: Bool = false,
        pdfAssetFilename: String? = nil,
        pdfDisplayName: String? = nil,
        pdfPageIndex: Int? = nil,
        rotationDegrees: Int = 0,
        originX: Double? = nil,
        originY: Double? = nil,
        tags: [String] = [],
        groupID: UUID? = nil,
        rotation: Double = 0.0
    ) {
        self.id = id
        self.index = index
        self.width = width
        self.height = height
        self.isBookmarked = isBookmarked
        self.pdfAssetFilename = pdfAssetFilename
        self.pdfDisplayName = pdfDisplayName
        self.pdfPageIndex = pdfPageIndex
        self.rotationDegrees = rotationDegrees
        self.originX = originX
        self.originY = originY
        self.tags = tags
        self.groupID = groupID
        self.rotation = rotation
    }

    enum CodingKeys: String, CodingKey {
        case id, index, width, height, isBookmarked, pdfAssetFilename, pdfDisplayName, pdfPageIndex, rotationDegrees, originX, originY, tags, groupID, rotation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        index = try c.decode(Int.self, forKey: .index)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        isBookmarked = try c.decodeIfPresent(Bool.self, forKey: .isBookmarked) ?? false
        pdfAssetFilename = try c.decodeIfPresent(String.self, forKey: .pdfAssetFilename)
        pdfDisplayName = try c.decodeIfPresent(String.self, forKey: .pdfDisplayName)
        pdfPageIndex = try c.decodeIfPresent(Int.self, forKey: .pdfPageIndex)
        rotationDegrees = try c.decodeIfPresent(Int.self, forKey: .rotationDegrees) ?? 0
        originX = try c.decodeIfPresent(Double.self, forKey: .originX)
        originY = try c.decodeIfPresent(Double.self, forKey: .originY)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0.0
    }
}

public struct VeritasAudioTrack: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var filename: String
    public var durationSeconds: Double
    public var recordedAt: Date
    public var transcriptSegments: [AudioTranscriptSegment]

    public init(
        id: UUID = UUID(),
        filename: String,
        durationSeconds: Double = 0,
        recordedAt: Date = Date(),
        transcriptSegments: [AudioTranscriptSegment] = []
    ) {
        self.id = id
        self.filename = filename
        self.durationSeconds = durationSeconds
        self.recordedAt = recordedAt
        self.transcriptSegments = transcriptSegments
    }

    enum CodingKeys: String, CodingKey {
        case id, filename, durationSeconds, recordedAt, transcriptSegments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        filename = try c.decode(String.self, forKey: .filename)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        recordedAt = try c.decodeIfPresent(Date.self, forKey: .recordedAt) ?? Date()
        transcriptSegments = try c.decodeIfPresent([AudioTranscriptSegment].self, forKey: .transcriptSegments) ?? []
    }
}

public struct AudioTranscriptSegment: Codable, Hashable, Sendable {
    public var startSeconds: Double
    public var endSeconds: Double
    public var text: String

    public init(startSeconds: Double, endSeconds: Double, text: String) {
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case startSeconds, endSeconds, text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startSeconds = try c.decodeIfPresent(Double.self, forKey: .startSeconds) ?? 0
        endSeconds = try c.decodeIfPresent(Double.self, forKey: .endSeconds) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

// MARK: - Complete Offline Document Model

public struct VeritasDocument: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var subjectId: UUID?
    public var isFavorite: Bool
    public var createdAt: Date
    public var modifiedAt: Date
    public var deletedAt: Date?

    public var layoutMode: CanvasLayoutMode
    public var paperSize: PaperSizePreset
    public var paperPattern: PaperTemplatePattern
    public var paperColor: PaperThemeColor
    public var defaultFontFamily: String
    public var defaultFontSize: Double
    public var handwritingLanguage: String
    public var isHighlighterBehindText: Bool
    public var narrowMargins: Bool

    public var pages: [VeritasPage]
    public var strokes: [InkStroke]
    public var shapes: [ShapeObject]
    public var tapes: [TapeStrip]
    public var textBoxes: [NoteTextBox]
    public var images: [VeritasImageObject]
    public var stickers: [StickerObject]
    public var mediaEmbeds: [MediaEmbedObject]
    public var audioTracks: [VeritasAudioTrack]
    public var tables: [VeritasTableObject]
    /// Optional modern Docs (`!classicToolbars`) file attachments and rich link cards (8M.4).
    public var docsFiles: [DocsFileAttachment]? = nil
    public var docsLinkCards: [DocsRichLinkCard]? = nil
    /// Optional modern Docs (`!classicToolbars`) bounded single-page sketches (8M.6, V41).
    public var docsSketches: [DocsSketchObject]? = nil
    /// Optional R4 Doc-owned private Whiteboards. Never written to `Notes/` or `manifest.json`.
    public var docsPrivateBoards: [DocsPrivateBoard]? = nil
    /// Explicit R4 marker set strictly on private Doc-owned whiteboard payloads to block
    /// accidental standalone persistence or global OCR indexing. Always `nil` on Library notes.
    public var isPrivateDocBoard: Bool? = nil

    // Omit the key entirely for notes without placements, including pre-Collections notes.
    private var storedCollectionReferences: [CollectionReference]?
    public var collectionReferences: [CollectionReference] { storedCollectionReferences ?? [] }

    public mutating func removeAllCollectionReferences() {
        storedCollectionReferences = nil
    }

    /// Apply a text edit or its undo only to surviving instances, without
    /// restoring a removed reference or overwriting its target or size.
    public mutating func updateCollectionTextOffsets(_ offsets: [UUID: Int]) {
        guard layoutMode == .textDocument, !offsets.isEmpty else { return }
        var links = collectionReferences
        for i in links.indices {
            guard let index = offsets[links[i].id], index >= 0 else { continue }
            let old = links[i].position(in: self)
            if index != old.textIndex {
                links[i].placement = .init(.text(index), size: old.size, docsStyle: old.docsStyle)
            }
        }
        if links != collectionReferences { storedCollectionReferences = links }
    }

    public mutating func setCollectionReferences(_ references: [CollectionReference]) throws {
        try Self.validateCollectionReferences(references)
        storedCollectionReferences = references.isEmpty ? nil : references
    }

    static func validateCollectionReferences(_ references: [CollectionReference]) throws {
        var ids = Set<UUID>()
        for reference in references {
            guard ids.insert(reference.id).inserted else { throw CollectionValidationError.duplicateID(reference.id) }
            guard reference.placement?.isValid != false else { throw CollectionValidationError.invalidMetadata }
        }
    }

    public var mindMaps: [VeritasMindMapObject]
    public var pins: [VeritasPinObject]
    public var richBodyRTFData: Data?
    public var richBodyPlainText: String
    public var textPageStyle: TextPageStyle? = nil
    /// Paragraph identities in live TextKit order. RTF remains authoritative.
    public var textBlocks: [TextBlock]? = nil
    public var isContentTemplate: Bool? = nil
    public var dailyDate: TextNoteDay? = nil
    public var coverSpec: VeritasCoverSpec?
    public var inkZOrder: Double
    public var lastViewportX: Double?
    public var lastViewportY: Double?
    public var lastViewportZoom: Double?
    /// Page-layout schema the stored canvas coordinates were written against.
    /// `nil` / `0` = legacy 16 pt inter-page gap; `1` = zero-gap joined pages.
    /// Drives the one-time coordinate migration in `migratePageGapIfNeeded()`.
    public var pageLayoutVersion: Int?

    public init(
        id: UUID = UUID(),
        title: String = "Note",
        subjectId: UUID? = nil,
        isFavorite: Bool = false,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        deletedAt: Date? = nil,
        layoutMode: CanvasLayoutMode = .seamless,
        paperSize: PaperSizePreset = .letter,
        paperPattern: PaperTemplatePattern = .dotsMedium,
        paperColor: PaperThemeColor = .white,
        defaultFontFamily: String = "Inter",
        defaultFontSize: Double = 14.0,
        handwritingLanguage: String = "en_US",
        isHighlighterBehindText: Bool = true,
        narrowMargins: Bool = false,
        pages: [VeritasPage]? = nil,
        strokes: [InkStroke] = [],
        shapes: [ShapeObject] = [],
        tapes: [TapeStrip] = [],
        textBoxes: [NoteTextBox] = [],
        images: [VeritasImageObject] = [],
        stickers: [StickerObject] = [],
        mediaEmbeds: [MediaEmbedObject] = [],
        audioTracks: [VeritasAudioTrack] = [],
        tables: [VeritasTableObject] = [],
        mindMaps: [VeritasMindMapObject] = [],
        pins: [VeritasPinObject] = [],
        richBodyRTFData: Data? = nil,
        richBodyPlainText: String = "",
        coverSpec: VeritasCoverSpec? = nil,
        inkZOrder: Double = 0.0,
        lastViewportX: Double? = nil,
        lastViewportY: Double? = nil,
        lastViewportZoom: Double? = nil,
        pageLayoutVersion: Int? = VeritasPageLayout.currentSchemaVersion
    ) {
        self.id = id
        self.title = title
        self.subjectId = subjectId
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.deletedAt = deletedAt
        self.layoutMode = layoutMode
        self.paperSize = paperSize
        self.paperPattern = paperPattern
        self.paperColor = paperColor
        self.defaultFontFamily = defaultFontFamily
        self.defaultFontSize = defaultFontSize
        self.handwritingLanguage = handwritingLanguage
        self.isHighlighterBehindText = isHighlighterBehindText
        self.narrowMargins = narrowMargins
        let sz = paperSize.pointSize
        if let pages {
            self.pages = pages
        } else if layoutMode == .whiteboard {
            self.pages = [VeritasPage(index: 0, width: sz.width, height: sz.height)]
        } else {
            self.pages = [
                VeritasPage(index: 0, width: sz.width, height: sz.height),
                VeritasPage(index: 1, width: sz.width, height: sz.height)
            ]
        }
        self.strokes = strokes
        self.shapes = shapes
        self.tapes = tapes
        self.textBoxes = textBoxes
        self.images = images
        self.stickers = stickers
        self.mediaEmbeds = mediaEmbeds
        self.audioTracks = audioTracks
        self.tables = tables
        self.mindMaps = mindMaps
        self.pins = pins
        self.richBodyRTFData = richBodyRTFData
        self.richBodyPlainText = richBodyPlainText
        self.coverSpec = coverSpec
        self.inkZOrder = inkZOrder
        self.lastViewportX = lastViewportX
        self.lastViewportY = lastViewportY
        self.lastViewportZoom = lastViewportZoom
        self.pageLayoutVersion = pageLayoutVersion
    }

    enum CodingKeys: String, CodingKey {
        case id, title, subjectId, isFavorite, createdAt, modifiedAt, deletedAt
        case layoutMode, paperSize, paperPattern, paperColor
        case defaultFontFamily, defaultFontSize, handwritingLanguage
        case isHighlighterBehindText, narrowMargins
        case pages, strokes, shapes, tapes, textBoxes, images, stickers, mediaEmbeds, audioTracks
        case textPageStyle
        case tables, mindMaps, pins, richBodyRTFData, richBodyPlainText, textBlocks, isContentTemplate, dailyDate
        case storedCollectionReferences = "collectionReferences"
        case docsFiles, docsLinkCards, docsSketches, docsPrivateBoards, isPrivateDocBoard
        case coverSpec, inkZOrder, lastViewportX, lastViewportY, lastViewportZoom
        case pageLayoutVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        subjectId = try c.decodeIfPresent(UUID.self, forKey: .subjectId)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        layoutMode = try c.decode(CanvasLayoutMode.self, forKey: .layoutMode)
        paperSize = try c.decode(PaperSizePreset.self, forKey: .paperSize)
        paperPattern = try c.decode(PaperTemplatePattern.self, forKey: .paperPattern)
        paperColor = try c.decode(PaperThemeColor.self, forKey: .paperColor)
        defaultFontFamily = try c.decodeIfPresent(String.self, forKey: .defaultFontFamily) ?? "Inter"
        defaultFontSize = try c.decodeIfPresent(Double.self, forKey: .defaultFontSize) ?? 14.0
        handwritingLanguage = try c.decodeIfPresent(String.self, forKey: .handwritingLanguage) ?? "en_US"
        isHighlighterBehindText = try c.decodeIfPresent(Bool.self, forKey: .isHighlighterBehindText) ?? true
        narrowMargins = try c.decodeIfPresent(Bool.self, forKey: .narrowMargins) ?? false
        pages = try c.decode([VeritasPage].self, forKey: .pages)
        strokes = try c.decodeIfPresent([InkStroke].self, forKey: .strokes) ?? []
        shapes = try c.decodeIfPresent([ShapeObject].self, forKey: .shapes) ?? []
        tapes = try c.decodeIfPresent([TapeStrip].self, forKey: .tapes) ?? []
        textBoxes = try c.decodeIfPresent([NoteTextBox].self, forKey: .textBoxes) ?? []
        images = try c.decodeIfPresent([VeritasImageObject].self, forKey: .images) ?? []
        stickers = try c.decodeIfPresent([StickerObject].self, forKey: .stickers) ?? []
        mediaEmbeds = try c.decodeIfPresent([MediaEmbedObject].self, forKey: .mediaEmbeds) ?? []
        audioTracks = try c.decodeIfPresent([VeritasAudioTrack].self, forKey: .audioTracks) ?? []
        tables = try c.decodeIfPresent([VeritasTableObject].self, forKey: .tables) ?? []
        mindMaps = try c.decodeIfPresent([VeritasMindMapObject].self, forKey: .mindMaps) ?? []
        pins = try c.decodeIfPresent([VeritasPinObject].self, forKey: .pins) ?? []
        richBodyRTFData = try c.decodeIfPresent(Data.self, forKey: .richBodyRTFData)
        richBodyPlainText = try c.decodeIfPresent(String.self, forKey: .richBodyPlainText) ?? ""
        dailyDate = try? c.decode(TextNoteDay.self, forKey: .dailyDate)
        isContentTemplate = try c.decodeIfPresent(Bool.self, forKey: .isContentTemplate)
        textPageStyle = try c.decodeIfPresent(TextPageStyle.self, forKey: .textPageStyle)
        if let saved = try? c.decode([TextBlock].self, forKey: .textBlocks), TextBlockIndex.valid(saved) {
            textBlocks = saved
        }
        coverSpec = try c.decodeIfPresent(VeritasCoverSpec.self, forKey: .coverSpec)
        inkZOrder = try c.decodeIfPresent(Double.self, forKey: .inkZOrder) ?? 0.0
        lastViewportX = try c.decodeIfPresent(Double.self, forKey: .lastViewportX)
        lastViewportY = try c.decodeIfPresent(Double.self, forKey: .lastViewportY)
        lastViewportZoom = try c.decodeIfPresent(Double.self, forKey: .lastViewportZoom)
        pageLayoutVersion = try c.decodeIfPresent(Int.self, forKey: .pageLayoutVersion)
        docsFiles = try c.decodeIfPresent([DocsFileAttachment].self, forKey: .docsFiles)
        docsLinkCards = try c.decodeIfPresent([DocsRichLinkCard].self, forKey: .docsLinkCards)
        docsSketches = try c.decodeIfPresent([DocsSketchObject].self, forKey: .docsSketches)
        docsPrivateBoards = try c.decodeIfPresent([DocsPrivateBoard].self, forKey: .docsPrivateBoards)
        isPrivateDocBoard = try c.decodeIfPresent(Bool.self, forKey: .isPrivateDocBoard)
        if let references = try c.decodeIfPresent([CollectionReference].self, forKey: .storedCollectionReferences) {
            try setCollectionReferences(references)
        }
        migratePageGapIfNeeded()
    }

    /// Import as a copy or duplicate in this library. Shared targets retain their identities.
    public mutating func renewIdentityForCopy() {
        dailyDate = nil
        id = UUID()
        storedCollectionReferences = storedCollectionReferences?.map {
            CollectionReference(collectionID: $0.collectionID, viewID: $0.viewID, placement: $0.placement)
        }
    }

    /// Outgoing deep-link excerpt references carried by images and text boxes in this note.
    public func outgoingDeepLinkSources() -> [VeritasDeepLinkSource] {
        images.compactMap(\.deepLinkSource) + textBoxes.compactMap(\.deepLinkSource)
    }

    /// Outgoing deep-link excerpt references only while the note is active (not trashed).
    public func effectiveOutgoingDeepLinkSources() -> [VeritasDeepLinkSource] {
        deletedAt == nil ? outgoingDeepLinkSources() : []
    }
}

// MARK: - Page-Gap Coordinate Migration

public extension VeritasDocument {
    /// One-time coordinate migration for paged notes written while pages were
    /// separated by `VeritasPageLayout.legacyGap`.
    ///
    /// Element geometry is stored in absolute canvas coordinates, so content on
    /// page `p` sat `legacyGap * p` points lower than it does in the zero-gap
    /// layout. Shifting each element up by exactly that amount keeps it aligned
    /// with its own page. Guarded by `pageLayoutVersion`, so it is idempotent and
    /// safe to run on every decode (including `.veritasbackup` restores).
    mutating func migratePageGapIfNeeded() {
        guard (pageLayoutVersion ?? 0) < VeritasPageLayout.currentSchemaVersion else { return }

        let perPageShift = VeritasPageLayout.legacyGap
        let isPaged = (layoutMode == .seamless || layoutMode == .singlePage)

        if isPaged && perPageShift != 0 {
            func dy(forPage pageIndex: Int) -> Double {
                -perPageShift * Double(max(0, pageIndex))
            }

            for i in strokes.indices {
                let d = dy(forPage: strokes[i].pageIndex)
                guard d != 0, !strokes[i].segments.isEmpty else { continue }
                for s in strokes[i].segments.indices {
                    strokes[i].segments[s].p0.y += d
                    strokes[i].segments[s].cp1.y += d
                    strokes[i].segments[s].cp2.y += d
                    strokes[i].segments[s].p1.y += d
                }
                strokes[i].recomputeBounds()
            }

            for i in shapes.indices {
                let d = dy(forPage: shapes[i].pageIndex)
                guard d != 0 else { continue }
                shapes[i].rect.y += d
                if var vertices = shapes[i].customVertices {
                    for j in vertices.indices { vertices[j].y += d }
                    shapes[i].customVertices = vertices
                }
                if var start = shapes[i].lineStart { start.y += d; shapes[i].lineStart = start }
                if var end = shapes[i].lineEnd { end.y += d; shapes[i].lineEnd = end }
                if var control = shapes[i].controlPoint { control.y += d; shapes[i].controlPoint = control }
                if var waypoints = shapes[i].orthogonalWaypoints {
                    for j in waypoints.indices { waypoints[j].y += d }
                    shapes[i].orthogonalWaypoints = waypoints
                }
                for j in shapes[i].erasedPaths.indices {
                    for k in shapes[i].erasedPaths[j].points.indices {
                        shapes[i].erasedPaths[j].points[k].y += d
                    }
                }
            }

            for i in tapes.indices {
                let d = dy(forPage: tapes[i].pageIndex)
                guard d != 0 else { continue }
                tapes[i].start.y += d
                tapes[i].end.y += d
                for j in tapes[i].points.indices { tapes[i].points[j].y += d }
            }

            for i in textBoxes.indices { textBoxes[i].rect.y += dy(forPage: textBoxes[i].pageIndex) }
            for i in images.indices { images[i].rect.y += dy(forPage: images[i].pageIndex) }
            for i in stickers.indices { stickers[i].rect.y += dy(forPage: stickers[i].pageIndex) }
            for i in mediaEmbeds.indices { mediaEmbeds[i].rect.y += dy(forPage: mediaEmbeds[i].pageIndex) }
            for i in tables.indices { tables[i].rect.y += dy(forPage: tables[i].pageIndex) }

            for i in mindMaps.indices {
                let d = dy(forPage: mindMaps[i].pageIndex)
                guard d != 0 else { continue }
                for j in mindMaps[i].nodes.indices { mindMaps[i].nodes[j].position.y += d }
            }

            for i in pins.indices { pins[i].position.y += dy(forPage: pins[i].pageIndex) }

            // The saved viewport centre is also stored in canvas coordinates.
            // Re-map it through the page it sat on in the legacy layout so deep
            // notes reopen at the same relative position.
            if let centerY = lastViewportY {
                var legacyTop = 0.0
                var legacyPage = 0
                for (idx, page) in pages.enumerated() {
                    let nextTop = legacyTop + page.height + perPageShift
                    if centerY < nextTop || idx == pages.count - 1 {
                        legacyPage = idx
                        break
                    }
                    legacyTop = nextTop
                }
                lastViewportY = centerY + dy(forPage: legacyPage)
            }
        }

        pageLayoutVersion = VeritasPageLayout.currentSchemaVersion
    }
}

// MARK: - Library Organization, Themes & Editor Preferences

public struct LibraryDivider: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var isCollapsed: Bool
    public var sortOrder: Int

    public init(id: UUID = UUID(), name: String, isCollapsed: Bool = false, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.isCollapsed = isCollapsed
        self.sortOrder = sortOrder
    }

    enum CodingKeys: String, CodingKey {
        case id, name, isCollapsed, sortOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Section"
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }
}

public struct LibrarySubject: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String
    public var dividerId: UUID?
    /// Optional parent subject for nested (hierarchical) folders. `nil` means a top-level folder
    /// inside its divider. Decoded as `nil` for every pre-nesting library, so flat folders and
    /// existing saved manifests load with zero migration.
    public var parentSubjectId: UUID?
    public var sortOrder: Int

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#D33157",
        dividerId: UUID? = nil,
        parentSubjectId: UUID? = nil,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.dividerId = dividerId
        self.parentSubjectId = parentSubjectId
        self.sortOrder = sortOrder
    }

    enum CodingKeys: String, CodingKey {
        case id, name, colorHex, dividerId, parentSubjectId, sortOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Subject"
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#D33157"
        dividerId = try c.decodeIfPresent(UUID.self, forKey: .dividerId)
        parentSubjectId = try c.decodeIfPresent(UUID.self, forKey: .parentSubjectId)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }

    /// True when this subject is nested inside another subject folder.
    public var isNested: Bool { parentSubjectId != nil }
}

public struct NoteCardSummary: Identifiable, Codable, Hashable, Sendable {
    /// A merged Files manifest may contain multiple revisions of one ID.
    /// Use the latest edit or deletion for both restore and index lookups.
    public static func latestByID(_ summaries: [Self]) -> [UUID: Self] {
        Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, second in
            let a = max(first.modifiedAt, first.deletedAt ?? first.modifiedAt)
            let b = max(second.modifiedAt, second.deletedAt ?? second.modifiedAt)
            return b > a ? second : first
        })
    }

    public var id: UUID
    public var title: String
    public var subjectId: UUID?
    public var isFavorite: Bool
    public var isWhiteboard: Bool
    public var isTextDocument: Bool
    public var dailyDate: TextNoteDay?
    public var pageCount: Int
    public var strokeCount: Int
    public var createdAt: Date
    public var modifiedAt: Date
    public var deletedAt: Date?
    public var paperColor: PaperThemeColor
    public var coverSpec: VeritasCoverSpec?

    public init(from doc: VeritasDocument) {
        self.id = doc.id
        self.title = doc.title
        self.subjectId = doc.subjectId
        self.isFavorite = doc.isFavorite
        self.isWhiteboard = doc.layoutMode == .whiteboard
        self.isTextDocument = doc.layoutMode == .textDocument
        self.dailyDate = doc.layoutMode == .textDocument ? doc.dailyDate : nil
        self.pageCount = doc.pages.count
        self.strokeCount = doc.strokes.count
        self.createdAt = doc.createdAt
        self.modifiedAt = doc.modifiedAt
        self.deletedAt = doc.deletedAt
        self.paperColor = doc.paperColor
        self.coverSpec = doc.coverSpec
    }

    enum CodingKeys: String, CodingKey {
        case id, title, subjectId, isFavorite, isWhiteboard, isTextDocument, dailyDate, pageCount, strokeCount, createdAt, modifiedAt, deletedAt, paperColor, coverSpec
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        subjectId = try c.decodeIfPresent(UUID.self, forKey: .subjectId)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isWhiteboard = try c.decodeIfPresent(Bool.self, forKey: .isWhiteboard) ?? false
        dailyDate = try? c.decode(TextNoteDay.self, forKey: .dailyDate)
        isTextDocument = try c.decodeIfPresent(Bool.self, forKey: .isTextDocument) ?? false
        pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1
        strokeCount = try c.decodeIfPresent(Int.self, forKey: .strokeCount) ?? 0
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        paperColor = try c.decodeIfPresent(PaperThemeColor.self, forKey: .paperColor) ?? .white
        coverSpec = try c.decodeIfPresent(VeritasCoverSpec.self, forKey: .coverSpec)
    }
}

public enum VeritasThemeID: String, Codable, CaseIterable, Sendable {
    case coreLight = "Core Light"
    case coreDark = "Core Dark"
    case darkBlue = "Dark Blue"
    case jetBlack = "Jet Black"
    case sepia = "Sepia"
    // Editorial UI themes
    case editorialPaper = "Editorial Paper"
    case editorialNight = "Editorial Night"

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "OwlLuna Paper", "Editorial Paper": self = .editorialPaper
        case "OwlLuna Night", "Editorial Night": self = .editorialNight
        default:
            self = VeritasThemeID(rawValue: raw) ?? .coreLight
        }
    }

    public var isDark: Bool {
        switch self {
        case .coreLight, .sepia, .editorialPaper: return false
        case .coreDark, .darkBlue, .jetBlack, .editorialNight: return true
        }
    }
}

public enum ToolbarDockEdge: String, Codable, CaseIterable, Sendable {
    case top
    case bottom
    case left
    case right

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ToolbarDockEdge(rawValue: raw) ?? .top
    }
}

public struct VeritasSettings: Codable, Hashable, Sendable {
    public var theme: VeritasThemeID = .coreLight
    public var matchSystemAppearance: Bool = false
    public var contentMatchesTheme: Bool = true
    public var colorfulFolders: Bool = true
    public var keepScreenAwake: Bool = false
    public var toolbarDock: ToolbarDockEdge = .top
    public var defaultLayoutMode: CanvasLayoutMode = .seamless
    public var defaultPaperPattern: PaperTemplatePattern = .dotsMedium
    public var defaultPaperColor: PaperThemeColor = .white
    public var rememberLastPaperForTheme: Bool = false
    public var lastUsedPaperPattern: PaperTemplatePattern? = nil
    public var lastUsedPaperColor: PaperThemeColor? = nil
    public var narrowMargins: Bool = false
    public var sharpMediaCorners: Bool = true
    public var showStatusBarInEditor: Bool = false
    public var twoFingerTapUndoEnabled: Bool = true
    public var threeFingerTapRedoEnabled: Bool = true
    public var applePencilHoverEnabled: Bool = true
    public var pencilDoubleTapTogglesEraser: Bool = true
    public var fingerPansOnly: Bool = true
    /// Default OFF: backups stay lean unless the user opts into readable PDF mirrors.
    public var autoExportReadablePDFsOnBackup: Bool = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case theme, matchSystemAppearance, contentMatchesTheme, colorfulFolders, keepScreenAwake
        case toolbarDock, defaultLayoutMode, defaultPaperPattern, defaultPaperColor
        case rememberLastPaperForTheme, lastUsedPaperPattern, lastUsedPaperColor
        case narrowMargins, sharpMediaCorners, showStatusBarInEditor
        case twoFingerTapUndoEnabled, threeFingerTapRedoEnabled, applePencilHoverEnabled
        case pencilDoubleTapTogglesEraser, fingerPansOnly
        case autoExportReadablePDFsOnBackup
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(VeritasThemeID.self, forKey: .theme) ?? .coreLight
        matchSystemAppearance = try c.decodeIfPresent(Bool.self, forKey: .matchSystemAppearance) ?? false
        contentMatchesTheme = try c.decodeIfPresent(Bool.self, forKey: .contentMatchesTheme) ?? true
        colorfulFolders = try c.decodeIfPresent(Bool.self, forKey: .colorfulFolders) ?? true
        keepScreenAwake = try c.decodeIfPresent(Bool.self, forKey: .keepScreenAwake) ?? false
        toolbarDock = try c.decodeIfPresent(ToolbarDockEdge.self, forKey: .toolbarDock) ?? .top
        defaultLayoutMode = try c.decodeIfPresent(CanvasLayoutMode.self, forKey: .defaultLayoutMode) ?? .seamless
        defaultPaperPattern = try c.decodeIfPresent(PaperTemplatePattern.self, forKey: .defaultPaperPattern) ?? .dotsMedium
        defaultPaperColor = try c.decodeIfPresent(PaperThemeColor.self, forKey: .defaultPaperColor) ?? .white
        rememberLastPaperForTheme = try c.decodeIfPresent(Bool.self, forKey: .rememberLastPaperForTheme) ?? false
        lastUsedPaperPattern = try c.decodeIfPresent(PaperTemplatePattern.self, forKey: .lastUsedPaperPattern)
        lastUsedPaperColor = try c.decodeIfPresent(PaperThemeColor.self, forKey: .lastUsedPaperColor)
        narrowMargins = try c.decodeIfPresent(Bool.self, forKey: .narrowMargins) ?? false
        sharpMediaCorners = try c.decodeIfPresent(Bool.self, forKey: .sharpMediaCorners) ?? true
        showStatusBarInEditor = try c.decodeIfPresent(Bool.self, forKey: .showStatusBarInEditor) ?? false
        twoFingerTapUndoEnabled = try c.decodeIfPresent(Bool.self, forKey: .twoFingerTapUndoEnabled) ?? true
        threeFingerTapRedoEnabled = try c.decodeIfPresent(Bool.self, forKey: .threeFingerTapRedoEnabled) ?? true
        applePencilHoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .applePencilHoverEnabled) ?? true
        pencilDoubleTapTogglesEraser = try c.decodeIfPresent(Bool.self, forKey: .pencilDoubleTapTogglesEraser) ?? true
        fingerPansOnly = try c.decodeIfPresent(Bool.self, forKey: .fingerPansOnly) ?? true
        autoExportReadablePDFsOnBackup = try c.decodeIfPresent(Bool.self, forKey: .autoExportReadablePDFsOnBackup) ?? false
    }
}
