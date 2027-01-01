import SwiftUI
import UIKit
import DocumentModel

/// Pure original Veritas Style Gallery presets for Docs (8M.1, V07, V51).
/// Contains zero proprietary artwork or third-party assets.
struct DocsPagePreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let keywords: String
    let paper: PaperThemeColor
    let documentColorHex: String?
    let textColorHex: String?
    let backdropKind: TextPageStyle.BackdropKind
    let backdropPrimaryHex: String?
    let backdropSecondaryHex: String?
    let backdropEffect: TextPageStyle.BackdropEffect
    let face: TextPageStyle.Face
    let separator: TextPageStyle.SeparatorStyle

    struct Layout: Hashable, Sendable {
        let spacing: TextPageStyle.Spacing
        let wide: Bool
    }

    /// Only an explicit gallery selection writes these values to the draft.
    /// Loaded snapshots never infer typography from an older preset ID.
    var layout: Layout? {
        switch id {
        case "midnight": return Layout(spacing: .tight, wide: true)
        case "paper": return Layout(spacing: .relaxed, wide: false)
        case "meadow": return Layout(spacing: .relaxed, wide: true)
        case "skylight": return Layout(spacing: .regular, wide: true)
        case "sunset": return Layout(spacing: .regular, wide: false)
        case "slate": return Layout(spacing: .tight, wide: false)
        case "lavender": return Layout(spacing: .relaxed, wide: false)
        case "nordic": return Layout(spacing: .regular, wide: false)
        case "charcoal": return Layout(spacing: .tight, wide: true)
        case "mint": return Layout(spacing: .regular, wide: true)
        case "forest": return Layout(spacing: .regular, wide: false)
        case "sepia": return Layout(spacing: .tight, wide: false)
        case "blueprint": return Layout(spacing: .regular, wide: true)
        case "citrus": return Layout(spacing: .tight, wide: false)
        case "rose": return Layout(spacing: .relaxed, wide: true)
        default: return nil // Original keeps the current reading width and leading.
        }
    }

    func matches(_ draft: DocsPageDraft) -> Bool {
        guard draft.style.presetID == id else { return false }
        var sample = draft
        apply(to: &sample)
        return sample.paper == draft.paper && sample.resolvedStyle == draft.resolvedStyle &&
            draft.backdropPhoto == nil
    }

    static let all: [DocsPagePreset] = [
        DocsPagePreset(id: "original", name: "Original", keywords: "default clean standard light",
                       paper: .white, documentColorHex: nil, textColorHex: nil,
                       backdropKind: .none, backdropPrimaryHex: nil, backdropSecondaryHex: nil,
                       backdropEffect: .immersive, face: .system, separator: .regular),
        DocsPagePreset(id: "midnight", name: "Midnight", keywords: "dark night obsidian black planner schedule",
                       paper: .dark, documentColorHex: "#191B20", textColorHex: "#F1F3F7",
                       backdropKind: .gradient, backdropPrimaryHex: "#0F1218", backdropSecondaryHex: "#202736",
                       backdropEffect: .immersive, face: .system, separator: .doubleLine),
        DocsPagePreset(id: "paper", name: "Warm Paper", keywords: "cream ivory journal book serif study essay editorial",
                       paper: .cream, documentColorHex: "#FBF6EC", textColorHex: "#2B241D",
                       backdropKind: .gradient, backdropPrimaryHex: "#EADBC6", backdropSecondaryHex: "#D8C4A8",
                       backdropEffect: .faded, face: .serif, separator: .loop),
        DocsPagePreset(id: "meadow", name: "Meadow", keywords: "green sage nature spring calm",
                       paper: .white, documentColorHex: "#F3FAF4", textColorHex: "#1B3323",
                       backdropKind: .gradient, backdropPrimaryHex: "#CDE8D3", backdropSecondaryHex: "#9ED0AC",
                       backdropEffect: .immersive, face: .rounded, separator: .wavy),
        DocsPagePreset(id: "skylight", name: "Skylight", keywords: "blue sky airy soft morning",
                       paper: .white, documentColorHex: "#EEF6FF", textColorHex: "#14273D",
                       backdropKind: .gradient, backdropPrimaryHex: "#FFF4C8", backdropSecondaryHex: "#B7DBFF",
                       backdropEffect: .immersive, face: .system, separator: .loop),
        DocsPagePreset(id: "sunset", name: "Sunset", keywords: "warm peach coral dusk glow photo journal",
                       paper: .white, documentColorHex: "#FFF5EE", textColorHex: "#3C1E14",
                       backdropKind: .gradient, backdropPrimaryHex: "#FFD2B8", backdropSecondaryHex: "#F7A6B2",
                       backdropEffect: .faded, face: .rounded, separator: .wavy),
        DocsPagePreset(id: "slate", name: "Slate Studio", keywords: "gray monochrome minimal cool",
                       paper: .white, documentColorHex: "#F4F5F7", textColorHex: "#1E222A",
                       backdropKind: .solid, backdropPrimaryHex: "#CFD4DC", backdropSecondaryHex: nil,
                       backdropEffect: .immersive, face: .mono, separator: .dashed),
        DocsPagePreset(id: "lavender", name: "Lavender", keywords: "purple lilac pastel violet",
                       paper: .white, documentColorHex: "#F7F3FF", textColorHex: "#2A1F42",
                       backdropKind: .gradient, backdropPrimaryHex: "#E3D6FF", backdropSecondaryHex: "#C7DCFF",
                       backdropEffect: .immersive, face: .rounded, separator: .dotted),
        DocsPagePreset(id: "nordic", name: "Nordic", keywords: "teal pine frost minimal winter",
                       paper: .white, documentColorHex: "#F0F6F7", textColorHex: "#172D32",
                       backdropKind: .gradient, backdropPrimaryHex: "#B9D4D9", backdropSecondaryHex: "#7EA8B2",
                       backdropEffect: .faded, face: .system, separator: .doubleLine),
        DocsPagePreset(id: "charcoal", name: "Charcoal", keywords: "graphite dark code mono",
                       paper: .charcoal, documentColorHex: "#25262B", textColorHex: "#ECEEF2",
                       backdropKind: .solid, backdropPrimaryHex: "#17181C", backdropSecondaryHex: nil,
                       backdropEffect: .immersive, face: .mono, separator: .strong),
        DocsPagePreset(id: "mint", name: "Fresh Mint", keywords: "aqua mint bright clean",
                       paper: .white, documentColorHex: "#EDFCF7", textColorHex: "#12342C",
                       backdropKind: .gradient, backdropPrimaryHex: "#B8F2DF", backdropSecondaryHex: "#8EDFD8",
                       backdropEffect: .immersive, face: .rounded, separator: .diamond),
        DocsPagePreset(id: "forest", name: "Deep Forest", keywords: "dark green pine emerald mood",
                       paper: .dark, documentColorHex: "#172620", textColorHex: "#E6F4EC",
                       backdropKind: .gradient, backdropPrimaryHex: "#0E1A15", backdropSecondaryHex: "#244235",
                       backdropEffect: .immersive, face: .serif, separator: .loop),
        DocsPagePreset(id: "sepia", name: "Archive", keywords: "vintage sepia history classic",
                       paper: .cream, documentColorHex: "#F4EBDC", textColorHex: "#3A2C1E",
                       backdropKind: .solid, backdropPrimaryHex: "#CBB89D", backdropSecondaryHex: nil,
                       backdropEffect: .faded, face: .serif, separator: .doubleLine),
        DocsPagePreset(id: "blueprint", name: "Blueprint", keywords: "navy blue tech draft engineering",
                       paper: .dark, documentColorHex: "#142744", textColorHex: "#EAF2FF",
                       backdropKind: .gradient, backdropPrimaryHex: "#0D1B30", backdropSecondaryHex: "#1E3E6C",
                       backdropEffect: .immersive, face: .mono, separator: .dashed),
        DocsPagePreset(id: "citrus", name: "Citrus", keywords: "yellow sunny bright cheerful",
                       paper: .white, documentColorHex: "#FFFCEB", textColorHex: "#332C0D",
                       backdropKind: .gradient, backdropPrimaryHex: "#FFF09E", backdropSecondaryHex: "#FFD180",
                       backdropEffect: .immersive, face: .rounded, separator: .wavy),
        DocsPagePreset(id: "rose", name: "Blush Note", keywords: "pink rose soft diary",
                       paper: .white, documentColorHex: "#FFF4F7", textColorHex: "#3D1D28",
                       backdropKind: .gradient, backdropPrimaryHex: "#FAD4DF", backdropSecondaryHex: "#EED6F5",
                       backdropEffect: .immersive, face: .serif, separator: .diamond)
    ]

    static func matching(_ query: String) -> [DocsPagePreset] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.lowercased().contains(q) || $0.keywords.lowercased().contains(q)
        }
    }

    func apply(to draft: inout DocsPageDraft) {
        draft.paper = paper
        draft.style.documentColorHex = documentColorHex
        draft.style.textColorHex = textColorHex
        draft.style.backdropKind = backdropKind
        draft.style.backdropPrimaryHex = backdropPrimaryHex
        draft.style.backdropSecondaryHex = backdropSecondaryHex
        draft.style.backdropFilename = nil
        draft.style.backdropBlur = false
        draft.style.backdropEffect = backdropEffect
        draft.style.face = face
        if let layout {
            draft.style.spacing = layout.spacing
            draft.style.wide = layout.wide
        }
        draft.style.separatorStyle = separator
        draft.style.presetID = id
        draft.backdropPhoto = nil
        draft.removeBackdrop = true
    }
}

/// Original offline header illustrations. A user selects one in Cover. It
/// follows the same draft, crop, deduplication and backup path as a photo.
enum DocsCoverDesign: String, CaseIterable {
    case botanical = "Herbarium"
    case orbit = "Night sky"
    case shoreline = "Last light"

    var description: String {
        switch self {
        case .botanical: return "Pressed olive branches on oat paper"
        case .orbit: return "Moon and fine orbital paths in a blue night sky"
        case .shoreline: return "Evening sun behind layers of terracotta hills"
        }
    }

    @MainActor func stage(in draft: inout DocsPageDraft) {
        draft.coverPhoto = render()
        draft.style.coverPosition = 0.5
        draft.style.coverDescription = description
    }

    @MainActor func render() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 1840, height: 560), format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.scaleBy(x: 2, y: 2)
            func color(_ hex: String) -> CGColor {
                (DocsPageLayout.uiColor(hex: hex) ?? .black).cgColor
            }
            func wash(_ start: String, _ end: String) {
                let stops = [color(start), color(end)] as CFArray
                if let blend = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: stops, locations: nil) {
                    ctx.drawLinearGradient(blend, start: .zero, end: CGPoint(x: 80, y: 280), options: [.drawsAfterEndLocation])
                }
            }
            func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hex: String) {
                ctx.setFillColor(color(hex))
                ctx.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            }
            switch self {
            case .botanical:
                wash("#FAEFDA", "#E3CFAD")
                disc(270, 155, 102, "#D28959")
                disc(270, 155, 91, "#F6E9CD")
                for index in 0..<7 {
                    ctx.saveGState()
                    ctx.translateBy(x: CGFloat(index) * 158 - 70, y: 310)
                    ctx.rotate(by: index.isMultiple(of: 2) ? 0.49 : -0.28)
                    let length: CGFloat = index % 3 == 0 ? 315 : 230
                    ctx.setStrokeColor(color("#4E5942"))
                    ctx.setLineWidth(1.8)
                    ctx.move(to: .zero)
                    ctx.addQuadCurve(to: CGPoint(x: 32, y: -length), control: CGPoint(x: 0, y: -length / 2))
                    ctx.strokePath()
                    for i in 1...8 {
                        ctx.saveGState()
                        let t = CGFloat(i) / 9
                        ctx.translateBy(x: 32 * t * t, y: -length * t)
                        ctx.rotate(by: i.isMultiple(of: 2) ? -0.85 : 0.68)
                        ctx.setFillColor(color((index + i).isMultiple(of: 3) ? "#85845D" : "#405342"))
                        ctx.move(to: .zero)
                        ctx.addQuadCurve(to: CGPoint(x: 0, y: -76), control: CGPoint(x: -25, y: -26))
                        ctx.addQuadCurve(to: .zero, control: CGPoint(x: 20, y: -46))
                        ctx.fillPath()
                        ctx.restoreGState()
                    }
                    ctx.restoreGState()
                }
            case .orbit:
                wash("#0C122C", "#344F85")
                for i in 1...120 {
                    let x = CGFloat((i * 179 + i * i * 31) % 919)
                    let y = CGFloat((i * 59 + i * i * 7) % 277)
                    disc(x, y, i.isMultiple(of: 9) ? 1.7 : 0.65, "#DAE4FF")
                }
                ctx.saveGState()
                ctx.translateBy(x: 530, y: 275)
                ctx.rotate(by: -0.23)
                for i in 0..<9 {
                    let radius = 92 + CGFloat(i) * 49
                    ctx.setLineWidth(i == 5 ? 1.5 : 0.6)
                    ctx.setStrokeColor(color(i == 5 ? "#F4BF87" : "#8CA5D4"))
                    ctx.strokeEllipse(in: CGRect(x: -radius, y: -radius * 0.57, width: radius * 2, height: radius * 1.14))
                }
                ctx.restoreGState()
                disc(646, 116, 52, "#FFE4AE")
                disc(665, 101, 48, "#24365A")
                disc(215, 137, 9, "#F4BF87")
            case .shoreline:
                wash("#CF6977", "#FFD397")
                disc(580, 131, 64, "#FFE7AF")
                let hills = ["#D57554", "#AE5049", "#783749", "#40283D"]
                for (i, shade) in hills.enumerated() {
                    ctx.setFillColor(color(shade))
                    ctx.move(to: CGPoint(x: 0, y: 281))
                    for x in stride(from: 0, through: 928, by: 4) {
                        let phase = CGFloat(x) / 103 + CGFloat(i) * 1.9
                        let baseY = CGFloat(141 + 32 * i)
                        let y = baseY + 27 * sin(phase) + 9 * sin(phase * 2.4)
                        ctx.addLine(to: CGPoint(x: CGFloat(x), y: y))
                    }
                    ctx.addLine(to: CGPoint(x: 928, y: 281))
                    ctx.fillPath()
                }
            }
        }
    }
}

extension TextPageStyle.SeparatorStyle {
    var displayName: String {
        switch self {
        case .regular: return "Regular"
        case .dotted: return "Dotted"
        case .strong: return "Strong"
        case .dashed: return "Dashed"
        case .doubleLine: return "Double"
        case .wavy: return "Wavy"
        case .loop: return "Loop"
        case .diamond: return "Diamond"
        }
    }

    var legacyRule: DocsRule {
        switch self {
        case .regular: return .regular
        case .dotted: return .dotted
        case .strong: return .strong
        case .dashed: return .dashed
        case .doubleLine, .wavy, .loop, .diamond: return .pattern
        }
    }
}

extension TextPageStyle.Face {
    var displayName: String {
        switch self {
        case .system: return "System"
        case .serif: return "Serif"
        case .mono: return "Mono"
        case .rounded: return "Round"
        }
    }

    var shortGlyph: String {
        switch self {
        case .system: return "Aa"
        case .serif: return "Ss"
        case .mono: return "00"
        case .rounded: return "Rr"
        }
    }
}

/// The dock, gallery and TextKit use one set of vector strokes. Small cards
/// compress the horizontal extent of the ornament without losing its ends.
enum DocsSeparatorDrawing {
    static func draw(_ sep: TextPageStyle.SeparatorStyle, size bounds: CGSize,
                     in cg: CGContext, color: CGColor) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        let size = CGSize(width: max(72, bounds.width), height: bounds.height)
        cg.scaleBy(x: bounds.width / size.width, y: 1)
        cg.setStrokeColor(color)
        cg.setFillColor(color)
        let midY = size.height * 0.5
        switch sep {
        case .regular:
            cg.setLineWidth(1.5)
            cg.move(to: CGPoint(x: 0, y: midY))
            cg.addLine(to: CGPoint(x: size.width, y: midY))
            cg.strokePath()
        case .strong:
            cg.setLineWidth(4)
            cg.move(to: CGPoint(x: 0, y: midY))
            cg.addLine(to: CGPoint(x: size.width, y: midY))
            cg.strokePath()
        case .dotted:
            cg.setLineCap(.round)
            cg.setLineWidth(3)
            cg.setLineDash(phase: 0, lengths: [0, 8])
            cg.move(to: CGPoint(x: 2, y: midY))
            cg.addLine(to: CGPoint(x: size.width - 2, y: midY))
            cg.strokePath()
        case .dashed:
            cg.setLineWidth(1.6)
            cg.setLineDash(phase: 0, lengths: [12, 6])
            cg.move(to: CGPoint(x: 0, y: midY))
            cg.addLine(to: CGPoint(x: size.width, y: midY))
            cg.strokePath()
        case .doubleLine:
            cg.setLineWidth(1.2)
            cg.move(to: CGPoint(x: 0, y: midY - 2.5))
            cg.addLine(to: CGPoint(x: size.width, y: midY - 2.5))
            cg.move(to: CGPoint(x: 0, y: midY + 2.5))
            cg.addLine(to: CGPoint(x: size.width, y: midY + 2.5))
            cg.strokePath()
        case .wavy:
            cg.setLineWidth(1.4)
            cg.setLineCap(.round)
            let waveLen: CGFloat = 20
            let amp: CGFloat = 4.2
            cg.move(to: CGPoint(x: 0, y: midY))
            var x: CGFloat = 0
            while x < size.width {
                let next = min(size.width, x + waveLen)
                let mid = (x + next) * 0.5
                cg.addQuadCurve(to: CGPoint(x: mid, y: midY), control: CGPoint(x: (x + mid) * 0.5, y: midY - amp))
                cg.addQuadCurve(to: CGPoint(x: next, y: midY), control: CGPoint(x: (mid + next) * 0.5, y: midY + amp))
                x = next
            }
            cg.strokePath()
        case .loop:
            cg.setLineWidth(1.4)
            cg.setLineCap(.round)
            let cx = size.width * 0.5
            cg.move(to: CGPoint(x: 0, y: midY + 1))
            cg.addCurve(to: CGPoint(x: cx + 10, y: midY + 1),
                        control1: CGPoint(x: cx - 34, y: midY + 1),
                        control2: CGPoint(x: cx + 18, y: midY - 9))
            cg.addCurve(to: CGPoint(x: size.width, y: midY + 1),
                        control1: CGPoint(x: cx - 4, y: midY + 11),
                        control2: CGPoint(x: cx + 32, y: midY + 1))
            cg.strokePath()
        case .diamond:
            let cx = size.width * 0.5
            cg.setLineWidth(1.2)
            cg.move(to: CGPoint(x: 0, y: midY))
            cg.addLine(to: CGPoint(x: max(0, cx - 32), y: midY))
            cg.move(to: CGPoint(x: min(size.width, cx + 32), y: midY))
            cg.addLine(to: CGPoint(x: size.width, y: midY))
            cg.strokePath()
            for x in [cx - 20, cx, cx + 20] {
                cg.move(to: CGPoint(x: x, y: midY - 4.5))
                cg.addLine(to: CGPoint(x: x + 4.5, y: midY))
                cg.addLine(to: CGPoint(x: x, y: midY + 4.5))
                cg.addLine(to: CGPoint(x: x - 4.5, y: midY))
                cg.fillPath()
            }
        }
    }
}

/// Pure vector separator preview drawn natively without bundled bitmap assets.
struct DocsSeparatorPreview: View {
    let style: TextPageStyle.SeparatorStyle
    var color: Color = .secondary
    var height: CGFloat = 18

    var body: some View {
        color.mask {
            Canvas { context, size in
                context.withCGContext { cg in
                    DocsSeparatorDrawing.draw(style, size: size, in: cg, color: CGColor(gray: 0, alpha: 1))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// V07 and V51 show three 4:5 tiles with a portrait paper sample inside.
/// Leave room for larger type or a narrow pane instead of compressing the labels.
enum DocsStyleGrid {
    static let spacing: CGFloat = 12
    static let inset: CGFloat = 16
    static let maxWidth: CGFloat = 540

    static func columns(width: CGFloat, accessibility: Bool) -> Int {
        let minimum: CGFloat = accessibility ? 196 : 112
        let usable = max(0, min(width, maxWidth) - 2 * inset)
        return max(1, min(3, Int((usable + spacing) / (minimum + spacing))))
    }

    static func sample(in tile: CGSize) -> CGSize {
        CGSize(width: tile.width * 0.46, height: tile.height * 0.56)
    }
}

struct DocsStyleGallerySheet: View {
    @Binding var draft: DocsPageDraft
    let onDismiss: () -> Void
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var saved = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let count = DocsStyleGrid.columns(width: proxy.size.width, accessibility: typeSize.isAccessibilitySize)
                let grid = Array(repeating: GridItem(.flexible(), spacing: DocsStyleGrid.spacing), count: count)
                let matches = DocsPagePreset.matching(query)
                ScrollView {
                    VStack(spacing: 0) {
                        if saved || !query.isEmpty {
                            DocsSavedStylesPanel(draft: $draft, query: query, close: onDismiss)
                        }
                        if !saved {
                            if matches.isEmpty {
                                Text("No built-in styles match this search.")
                                    .foregroundStyle(.secondary).padding()
                            }
                            LazyVGrid(columns: grid, spacing: 14) {
                                ForEach(matches) { preset in presetTile(preset) }
                            }
                            .padding(.horizontal, DocsStyleGrid.inset)
                            .padding(.vertical, 12)
                        }
                    }
                    .frame(maxWidth: DocsStyleGrid.maxWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .id(saved)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .navigationTitle(saved ? "Saved Styles" : "Style Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(saved ? "Gallery" : "Saved") { saved.toggle() }
                        .frame(minHeight: 44)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close Style Gallery")
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private func presetTile(_ preset: DocsPagePreset) -> some View {
        let isSelected = preset.matches(draft)
        let wide = preset.layout?.wide ?? draft.style.wide
        let spacing = preset.layout?.spacing ?? draft.style.spacing
        let paperColor = preset.documentColorHex.flatMap { DocsPageLayout.color(hex: $0) }
            ?? Color(rgba: preset.paper.lightColor)
        let inkColor = preset.textColorHex.flatMap { DocsPageLayout.color(hex: $0) }
            ?? (preset.paper.isDarkPaper ? Color(white: 0.94) : Color(red: 0.10, green: 0.11, blue: 0.14))

        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                preset.apply(to: &draft)
            }
            onDismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(4.0 / 5.0, contentMode: .fit)
                    .overlay {
                        GeometryReader { geometry in
                            let sample = DocsStyleGrid.sample(in: geometry.size)
                            let paperWidth = wide ? sample.width * 1.2 : sample.width
                            ZStack {
                                backdropFill(preset)
                                if preset.backdropEffect == .faded {
                                    LinearGradient(colors: [paperColor.opacity(0), paperColor.opacity(0.88), paperColor],
                                                   startPoint: .top, endPoint: .bottom)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(Font(DocsPageLayout.font(preset.face, size: sample.width * 0.15, bold: true)))
                                        .foregroundStyle(inkColor)
                                        .lineSpacing(DocsPageLayout.spacing(spacing) * 0.3)
                                        .lineLimit(3)
                                        .minimumScaleFactor(0.8)
                                    Spacer(minLength: 0)
                                    DocsSeparatorPreview(style: preset.separator, color: inkColor.opacity(0.78), height: 14)
                                }
                                .padding(sample.width * 0.09)
                                .frame(width: paperWidth, height: sample.height, alignment: .topLeading)
                                .background(paperColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .shadow(color: .black.opacity(0.2), radius: 7, y: 3)
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? Color.cyan : Color.primary.opacity(0.08),
                                          lineWidth: isSelected ? (differentiateWithoutColor ? 3 : 2) : 1)
                    }
                Text(preset.name)
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .padding(.horizontal, 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
        .accessibilityValue(Text([preset.face.displayName, spacing.rawValue,
                                  wide ? "wide" : "standard", preset.separator.displayName].joined(separator: ", ")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private func backdropFill(_ preset: DocsPagePreset) -> some View {
        switch preset.backdropKind {
        case .none:
            Color(white: 0.88)
        case .solid:
            preset.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color(white: 0.88)
        case .gradient, .image:
            let c1 = preset.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color(white: 0.88)
            let c2 = preset.backdropSecondaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? c1.opacity(0.7)
            LinearGradient(colors: [c1, c2], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}
