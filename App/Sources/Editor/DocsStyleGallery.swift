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

    static let all: [DocsPagePreset] = [
        DocsPagePreset(id: "original", name: "Original", keywords: "default clean standard light",
                       paper: .white, documentColorHex: nil, textColorHex: nil,
                       backdropKind: .none, backdropPrimaryHex: nil, backdropSecondaryHex: nil,
                       backdropEffect: .immersive, face: .system, separator: .regular),
        DocsPagePreset(id: "midnight", name: "Midnight", keywords: "dark night obsidian black",
                       paper: .dark, documentColorHex: "#191B20", textColorHex: "#F1F3F7",
                       backdropKind: .gradient, backdropPrimaryHex: "#0F1218", backdropSecondaryHex: "#202736",
                       backdropEffect: .immersive, face: .system, separator: .regular),
        DocsPagePreset(id: "paper", name: "Warm Paper", keywords: "cream ivory journal book serif",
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
        DocsPagePreset(id: "sunset", name: "Sunset", keywords: "warm peach coral dusk glow",
                       paper: .white, documentColorHex: "#FFF5EE", textColorHex: "#3C1E14",
                       backdropKind: .gradient, backdropPrimaryHex: "#FFD2B8", backdropSecondaryHex: "#F7A6B2",
                       backdropEffect: .immersive, face: .serif, separator: .wavy),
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
        draft.style.separatorStyle = separator
        draft.style.presetID = id
        draft.backdropPhoto = nil
        draft.removeBackdrop = true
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

/// Pure vector separator preview drawn natively without bundled bitmap assets.
struct DocsSeparatorPreview: View {
    let style: TextPageStyle.SeparatorStyle
    var color: Color = .secondary
    var height: CGFloat = 18

    var body: some View {
        Canvas { ctx, size in
            let midY = size.height * 0.5
            let stroke = StrokeStyle(lineWidth: style == .strong ? 3.2 : (style == .dotted ? 2.6 : 1.5),
                                     lineCap: .round,
                                     lineJoin: .round,
                                     dash: style == .dotted ? [0.1, 7] : (style == .dashed ? [10, 6] : []))
            var path = Path()
            switch style {
            case .regular, .strong, .dotted, .dashed:
                path.move(to: CGPoint(x: 4, y: midY))
                path.addLine(to: CGPoint(x: size.width - 4, y: midY))
                ctx.stroke(path, with: .color(color), style: stroke)
            case .doubleLine:
                path.move(to: CGPoint(x: 4, y: midY - 2.5))
                path.addLine(to: CGPoint(x: size.width - 4, y: midY - 2.5))
                path.move(to: CGPoint(x: 4, y: midY + 2.5))
                path.addLine(to: CGPoint(x: size.width - 4, y: midY + 2.5))
                ctx.stroke(path, with: .color(color), lineWidth: 1.2)
            case .wavy:
                let amp: CGFloat = min(4.2, size.height * 0.28)
                let waveLen: CGFloat = 18
                path.move(to: CGPoint(x: 4, y: midY))
                var x: CGFloat = 4
                while x < size.width - 4 {
                    let next = min(size.width - 4, x + waveLen)
                    let mid = (x + next) * 0.5
                    path.addQuadCurve(to: CGPoint(x: mid, y: midY), control: CGPoint(x: (x + mid) * 0.5, y: midY - amp))
                    path.addQuadCurve(to: CGPoint(x: next, y: midY), control: CGPoint(x: (mid + next) * 0.5, y: midY + amp))
                    x = next
                }
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            case .loop:
                let cx = size.width * 0.5
                path.move(to: CGPoint(x: 4, y: midY + 1))
                path.addCurve(to: CGPoint(x: cx + 10, y: midY + 1),
                              control1: CGPoint(x: cx - 34, y: midY + 1),
                              control2: CGPoint(x: cx + 18, y: midY - 9))
                path.addCurve(to: CGPoint(x: size.width - 4, y: midY + 1),
                              control1: CGPoint(x: cx - 4, y: midY + 11),
                              control2: CGPoint(x: cx + 32, y: midY + 1))
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.35, lineCap: .round))
            case .diamond:
                let cx = size.width * 0.5
                path.move(to: CGPoint(x: 4, y: midY))
                path.addLine(to: CGPoint(x: max(4, cx - 30), y: midY))
                path.move(to: CGPoint(x: min(size.width - 4, cx + 30), y: midY))
                path.addLine(to: CGPoint(x: size.width - 4, y: midY))
                ctx.stroke(path, with: .color(color.opacity(0.65)), lineWidth: 1.2)
                for dx in [-18.0, 0.0, 18.0] {
                    var d = Path()
                    let x = cx + dx
                    d.move(to: CGPoint(x: x, y: midY - 4))
                    d.addLine(to: CGPoint(x: x + 4, y: midY))
                    d.addLine(to: CGPoint(x: x, y: midY + 4))
                    d.addLine(to: CGPoint(x: x - 4, y: midY))
                    d.closeSubpath()
                    ctx.fill(d, with: .color(color))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Craft V07 (2:39) & V51 (0:09–0:35) searchable 3-column visual Style Gallery.
struct DocsStyleGallerySheet: View {
    @Binding var draft: DocsPageDraft
    let onDismiss: () -> Void
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                DocsSavedStylesPanel(draft: $draft, query: query, close: onDismiss)
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(DocsPagePreset.matching(query)) { preset in
                        presetTile(preset)
                    }
                }
                .padding()
            }
            .searchable(text: $query, prompt: "Search")
            .navigationTitle("Style Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Close Style Gallery")
                }
            }
        }
    }

    private func presetTile(_ preset: DocsPagePreset) -> some View {
        let isSelected = draft.style.presetID == preset.id
        let paperColor = preset.documentColorHex.flatMap { DocsPageLayout.color(hex: $0) }
            ?? Color(rgba: preset.paper.lightColor)
        let inkColor = preset.textColorHex.flatMap { DocsPageLayout.color(hex: $0) }
            ?? (preset.paper.isDarkPaper ? Color.white : Color.black)

        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                preset.apply(to: &draft)
            }
            onDismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    backdropFill(preset)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(preset.name)
                            .font(Font(DocsPageLayout.font(preset.face, size: 11, bold: true)))
                            .foregroundStyle(inkColor)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        DocsSeparatorPreview(style: preset.separator, color: inkColor.opacity(0.6), height: 14)
                    }
                    .padding(8)
                    .frame(width: 62, height: 84, alignment: .topLeading)
                    .background(paperColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                }
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.cyan : Color.primary.opacity(0.08), lineWidth: isSelected ? 2.5 : 1)
                )

                Text(preset.name)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.cyan : Color.primary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.name)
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
