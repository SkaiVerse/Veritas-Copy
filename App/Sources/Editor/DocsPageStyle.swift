import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import DocumentModel

public enum DocsHighlight: CaseIterable {
    case yellow, mint, blue

    func color(dark: Bool) -> UIColor {
        switch self {
        case .yellow: return dark ? UIColor(red: 0.38, green: 0.29, blue: 0.06, alpha: 1) : UIColor(red: 1, green: 0.94, blue: 0.64, alpha: 1)
        case .mint: return dark ? UIColor(red: 0.07, green: 0.32, blue: 0.24, alpha: 1) : UIColor(red: 0.75, green: 0.94, blue: 0.84, alpha: 1)
        case .blue: return dark ? UIColor(red: 0.11, green: 0.24, blue: 0.42, alpha: 1) : UIColor(red: 0.78, green: 0.89, blue: 1, alpha: 1)
        }
    }
}

private struct DocsInheritedInk: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var docsInheritedInk: String? {
        get { self[DocsInheritedInk.self] }
        set { self[DocsInheritedInk.self] = newValue }
    }
}

extension VeritasThemePalette {
    /// Project the page's ink into embedded controls, leaving app chrome and
    /// status badges on their own contrast-tested palette.
    func documentInk(_ ink: Color, paper: Color) -> Self {
        Self(id: id, isDark: isDark, sidebarBackground: sidebarBackground,
             sidebarSelectedRow: sidebarSelectedRow, libraryBackground: libraryBackground,
             cardBackground: paper, cardBorder: ink.opacity(0.14),
             primaryText: ink, secondaryText: ink.opacity(0.72), accentBlue: ink,
             pillBackground: pillBackground, pillBorder: pillBorder, pillIcon: ink,
             pillActiveIndicator: pillActiveIndicator, accentBadgeBackground: accentBadgeBackground,
             accentBadgeForeground: accentBadgeForeground, backlinkTint: backlinkTint,
             defaultInkColor: defaultInkColor, defaultPaperBackground: defaultPaperBackground,
             defaultPaperPatternInk: defaultPaperPatternInk)
    }
}

/// Shared measurements for the local style preview, document header, backdrop, and PDF.
enum DocsPageLayout {
    static func gradientPoints(_ style: TextPageStyle) -> (start: UnitPoint, end: UnitPoint) {
        switch style.gradientDirection ?? .diagonal {
        case .diagonal: return (.topLeading, .bottomTrailing)
        case .horizontal: return (.leading, .trailing)
        case .vertical: return (.top, .bottom)
        case .rising: return (.bottomLeading, .topTrailing)
        }
    }

    static func inheritsInk(_ color: UIColor, previous: UIColor?) -> Bool {
        if DocsPaste.automatic(color) { return true }
        let hex = hexString(from: color)
        guard let hex else { return false }
        return hex == previous.flatMap { hexString(from: $0) } ||
            hex == hexString(from: DocsWritingPalette.defaultInk(dark: false)) ||
            hex == hexString(from: DocsWritingPalette.defaultInk(dark: true))
    }

    static func uiColor(hex: String?) -> UIColor? {
        guard let normalized = TextPageStyle.normalizedHex(hex) else { return nil }
        let raw = String(normalized.dropFirst())
        guard let value = UInt64(raw, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1)
    }

    static func color(hex: String?) -> Color? {
        uiColor(hex: hex).map { Color(uiColor: $0) }
    }

    static func hexString(from color: Color) -> String? {
        hexString(from: UIColor(color))
    }

    static func hexString(from uiColor: UIColor) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        let ri = Int((min(1, max(0, r)) * 255).rounded())
        let gi = Int((min(1, max(0, g)) * 255).rounded())
        let bi = Int((min(1, max(0, b)) * 255).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    static func isDarkColor(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return 0.299 * r + 0.587 * g + 0.114 * b < 0.48
    }

    static func contrastRatio(_ a: UIColor, _ b: UIColor) -> Double {
        DocsFormat.contrast(a, b)
    }

    static func hasBackdrop(_ style: TextPageStyle?) -> Bool {
        guard let style, let kind = style.backdropKind else { return false }
        return kind != .none
    }

    /// Craft 3.7.3 `PageStyles/default.css` iOS dynamic page-title tiers:
    /// `<= 50` chars = full title, `51...100` = medium, `> 100` = small.
    static func dynamicTitleFontSize(for title: String, compact: Bool) -> CGFloat {
        let count = title.count
        if compact {
            if count > 100 { return 21 }
            if count > 50 { return 26 }
            return 32
        }
        if count > 100 { return 24 }
        if count > 50 { return 30 }
        return 40
    }

    static func dynamicTitleWeight(for title: String) -> Font.Weight {
        let count = title.count
        if count > 100 { return .medium }
        if count > 50 { return .semibold }
        return .bold
    }

    static func effectivePaperUIColor(paper: PaperThemeColor, style: TextPageStyle?) -> UIColor {
        if let custom = style?.documentColorHex.flatMap({ uiColor(hex: $0) }) { return custom }
        return UIColor(rgba: paper.lightColor)
    }

    static func effectiveTextUIColor(paper: PaperThemeColor, style: TextPageStyle?) -> UIColor {
        if let custom = style?.textColorHex.flatMap({ uiColor(hex: $0) }) { return custom }
        let dark = isDarkColor(effectivePaperUIColor(paper: paper, style: style))
        return dark ? UIColor(white: 0.94, alpha: 1) : UIColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1)
    }

    static func format(_ attributes: inout [NSAttributedString.Key: Any], clearing: Bool,
                       highlight: UIColor?, defaults: [NSAttributedString.Key: Any]) {
        guard attributes[.attachment] == nil else { return }
        attributes[.backgroundColor] = highlight
        guard clearing else { return }
        attributes[.font] = defaults[.font]
        attributes.removeValue(forKey: .strikethroughStyle)
        if attributes[.link] == nil {
            attributes.removeValue(forKey: .underlineStyle)
            attributes[.foregroundColor] = defaults[.foregroundColor]
        }
    }

    /// RTF stores RGB components as bytes. Limit remapping to the three Docs swatches.
    static func adaptHighlights(in text: NSMutableAttributedString, darkPaper: Bool) {
        func rgb(_ value: Any?) -> (CGFloat, CGFloat, CGFloat)? {
            guard let color = value as? UIColor else { return nil }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a == 1 else { return nil }
            return (r, g, b)
        }
        let range = NSRange(location: 0, length: text.length)
        text.enumerateAttributes(in: range) { attributes, run, _ in
            guard let fill = rgb(attributes[.backgroundColor]), attributes[.attachment] == nil else { return }
            let dark: Bool
            if let ink = rgb(attributes[.foregroundColor]) {
                dark = 0.299 * ink.0 + 0.587 * ink.1 + 0.114 * ink.2 > 0.6
            } else {
                dark = darkPaper
            }
            for shade in DocsHighlight.allCases {
                guard let opposite = rgb(shade.color(dark: !dark)) else { continue }
                let tolerance: CGFloat = 1.0 / 255.0
                if abs(fill.0 - opposite.0) <= tolerance, abs(fill.1 - opposite.1) <= tolerance,
                   abs(fill.2 - opposite.2) <= tolerance {
                    text.addAttribute(.backgroundColor, value: shade.color(dark: dark), range: run)
                    break
                }
            }
        }
    }

    static func columnWidth(pane: CGFloat, wide: Bool) -> CGFloat {
        max(240, min(wide ? 1080 : 760, pane - (pane < 560 ? 32 : 64)))
    }

    static let coverAspect: CGFloat = 4.6

    static func crop(_ image: CGSize, in bounds: CGRect, position: Double) -> CGRect {
        guard image.width > 0, image.height > 0 else { return bounds }
        let scale = max(bounds.width / image.width, bounds.height / image.height)
        let w = image.width * scale, h = image.height * scale
        return CGRect(x: bounds.midX - w / 2, y: bounds.minY + (bounds.height - h) * CGFloat(min(1, max(0, position))),
                      width: w, height: h)
    }

    static func cover(_ name: String?, directory: URL) -> UIImage? {
        guard let name else { return nil }
        let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: directory)
        return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 2048)
    }

    static func font(_ face: TextPageStyle.Face, size: CGFloat, bold: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        switch face {
        case .system: return base
        case .mono: return .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        case .serif:
            guard let desc = base.fontDescriptor.withDesign(.serif) else { return base }
            return UIFont(descriptor: desc, size: size)
        case .rounded:
            guard let desc = base.fontDescriptor.withDesign(.rounded) else { return base }
            return UIFont(descriptor: desc, size: size)
        }
    }

    static func spacing(_ style: TextPageStyle.Spacing) -> CGFloat {
        switch style {
        case .tight: return 0
        case .regular: return 3
        case .relaxed: return 7
        }
    }

    static func body(_ style: TextPageStyle?, color: UIColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.map { spacing($0.spacing) } ?? 0
        return [.foregroundColor: color, .font: font(style?.face ?? .system, size: 15.5), .paragraphStyle: paragraph]
    }

    /// Explicit opt-in. Skip headings, links, attachments, custom type and custom line spacing.
    static func restyle(_ source: NSAttributedString, from old: TextPageStyle?, to new: TextPageStyle) -> NSAttributedString {
        let original = font(old?.face ?? .system, size: 15.5)
        let result = NSMutableAttributedString(attributedString: source)
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { attributes, range, _ in
            guard attributes[.attachment] == nil, attributes[.link] == nil,
                  let current = attributes[.font] as? UIFont,
                  current.fontName == original.fontName, abs(current.pointSize - original.pointSize) < 0.1 else { return }
            if (old?.face ?? .system) != new.face {
                result.addAttribute(.font, value: font(new.face, size: current.pointSize), range: range)
            }
            let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle) ?? NSParagraphStyle.default
            if old?.spacing != new.spacing,
               abs(paragraph.lineSpacing - (old.map { spacing($0.spacing) } ?? 0)) < 0.1,
               let copy = paragraph.mutableCopy() as? NSMutableParagraphStyle {
                copy.lineSpacing = spacing(new.spacing)
                result.addAttribute(.paragraphStyle, value: copy, range: range)
            }
        }
        return result
    }
}

/// Shared first-sheet header metrics for modern Docs Pages and PDF export.
enum DocsSheetHeader {
    static let titlePointSize: CGFloat = 24
    static let coverGap: CGFloat = 14
    static let titleGap: CGFloat = 10
    static let sectionSpacing: CGFloat = 6
    static let bodyHeadroom: CGFloat = 6

    static func titleLineHeight() -> CGFloat {
        let font = UIFont.systemFont(ofSize: titlePointSize, weight: .bold)
        return max(font.lineHeight + 2, ceil(font.lineHeight))
    }

    static func estimate(columnWidth: CGFloat, hasCover: Bool, hasTitle: Bool) -> CGFloat {
        var height: CGFloat = 0
        if hasCover, columnWidth.isFinite, columnWidth > 0 {
            height += columnWidth / DocsPageLayout.coverAspect + coverGap
        }
        if hasTitle { height += titleLineHeight() + titleGap }
        return height
    }

    static func bodyOffset(columnWidth: CGFloat, hasCover: Bool, hasTitle: Bool) -> CGFloat {
        estimate(columnWidth: columnWidth, hasCover: hasCover, hasTitle: hasTitle) + bodyHeadroom
    }
}

/// Live Backdrop renderer behind modern Docs paper sheets (8M.1, V07 0:45).
struct DocsBackdropView: View {
    let style: TextPageStyle
    let paperColor: Color
    let directory: URL
    var previewImage: UIImage? = nil
    var extendsUnderSafeArea = true
    @State private var loaded: UIImage?
    @State private var loadedName: String?

    var body: some View {
        let kind = style.backdropKind ?? .none
        let blurRadius: CGFloat = style.backdropBlur == true ? 22 : 0
        let faded = style.backdropEffect == .faded
        let content = ZStack {
            paperColor
            switch kind {
            case .none:
                EmptyView()
            case .solid:
                (style.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? paperColor)
            case .gradient:
                let c1 = style.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? paperColor
                let c2 = style.backdropSecondaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? c1.opacity(0.6)
                LinearGradient(colors: [c1, c2], startPoint: DocsPageLayout.gradientPoints(style).start,
                               endPoint: DocsPageLayout.gradientPoints(style).end)
                    .blur(radius: blurRadius)
            case .image:
                if let img = previewImage ?? (loadedName == style.backdropFilename ? loaded : nil) {
                    GeometryReader { geo in
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .blur(radius: blurRadius)
                    }
                } else {
                    let c1 = style.backdropPrimaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color.secondary.opacity(0.18)
                    let c2 = style.backdropSecondaryHex.flatMap { DocsPageLayout.color(hex: $0) } ?? Color.secondary.opacity(0.06)
                    LinearGradient(colors: [c1, c2], startPoint: DocsPageLayout.gradientPoints(style).start,
                               endPoint: DocsPageLayout.gradientPoints(style).end)
                }
            }
            if faded && kind != .none {
                LinearGradient(colors: [paperColor.opacity(0.0), paperColor.opacity(0.88), paperColor],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: style.backdropFilename) {
            guard style.backdropKind == .image, let name = style.backdropFilename else {
                loaded = nil
                loadedName = nil
                return
            }
            let dir = directory
            let image = await Task.detached(priority: .userInitiated) {
                DocsPageLayout.cover(name, directory: dir)
            }.value
            guard !Task.isCancelled else { return }
            loaded = image
            loadedName = name
        }
        if extendsUnderSafeArea {
            content.ignoresSafeArea()
        } else {
            content
        }
    }
}

struct DocsPageDraft: Identifiable {
    let id: UUID
    let presentationID = UUID()

    func belongs(to active: DocsPageDraft?, document: UUID) -> Bool {
        id == document && presentationID == active?.presentationID
    }
    let original: TextPageStyle?
    let originalPaper: PaperThemeColor
    let initialStyle: TextPageStyle
    var style: TextPageStyle
    var paper: PaperThemeColor
    var updateBody = false
    var opensCover = false
    var coverPhoto: UIImage?
    var backdropPhoto: UIImage?
    var removeBackdrop = false

    init(_ document: VeritasDocument) {
        id = document.id
        original = document.textPageStyle
        originalPaper = document.paperColor
        paper = originalPaper
        initialStyle = document.textPageStyle ?? Self.legacy
        style = initialStyle
    }

    private static var legacy: TextPageStyle {
        var value = TextPageStyle()
        value.spacing = .tight // Legacy body paragraphs have zero extra leading.
        return value
    }

    var typographyChanged: Bool {
        initialStyle.face != style.face || initialStyle.spacing != style.spacing
    }

    var resolvedStyle: TextPageStyle {
        var value = style
        if removeBackdrop && value.backdropKind != .image { value.backdropFilename = nil }
        return value
    }

    var hasChanges: Bool {
        paper != originalPaper || resolvedStyle != initialStyle || coverPhoto != nil || backdropPhoto != nil
    }

    mutating func resetToOriginal() {
        style = original == nil ? Self.legacy : TextPageStyle()
        paper = originalPaper
        coverPhoto = nil
        backdropPhoto = nil
        removeBackdrop = true
        updateBody = false
    }

    mutating func restoreInitial() {
        style = initialStyle
        paper = originalPaper
        coverPhoto = nil
        backdropPhoto = nil
        removeBackdrop = false
        updateBody = false
    }

    func accepts(_ document: VeritasDocument, reading: Bool) -> Bool {
        !reading && document.layoutMode == .textDocument && id == document.id &&
            original == document.textPageStyle && originalPaper == document.paperColor
    }
}

/// All replacements stay in the existing page-style draft until Apply.
struct DocsCoverMenu: View {
    enum Choice {
        case position, image(UIImage), illustration(DocsCoverDesign), remove
    }
    let style: TextPageStyle
    let directory: URL
    let stage: (Choice) -> Void
    @State private var viewImage = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var file: URL?
    @State private var failed = false
    @State private var preview: UIImage?

    var body: some View {
        Menu {
            Button("View", systemImage: "arrow.up.left.and.arrow.down.right") { viewImage = true }
            Button("Reposition or Crop", systemImage: "pencil") { stage(.position) }
            Divider()
            Button("Choose an Image", systemImage: "photo") { showPhotos = true }
            Menu("Create Image", systemImage: "paintpalette") {
                ForEach(DocsCoverDesign.allCases, id: \.rawValue) { design in
                    Button(design.rawValue) { stage(.illustration(design)) }
                }
            }
            Button("Take Photo", systemImage: "camera") { showCamera = true }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button("Browse Files", systemImage: "folder") { showFiles = true }
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive) { stage(.remove) }
        } label: {
            DocsCover(style: style, directory: directory)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.coverDescription.isEmpty ? "Document cover" : style.coverDescription)
        .sheet(isPresented: $viewImage) {
            NavigationStack {
                Group {
                    if let preview { Image(uiImage: preview).resizable().scaledToFit() }
                    else { Text("Cover unavailable") }
                }
                .toolbar { Button("Done") { viewImage = false } }
                .task {
                    let name = style.coverFilename, dir = directory
                    let image = await Task.detached { DocsPageLayout.cover(name, directory: dir) }.value
                    if !Task.isCancelled { preview = image }
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            DocsCameraStep(commit: { image in
                showCamera = false
                stage(.image(image))
            }, cancel: { showCamera = false })
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { result in
            do { file = try result.get() } catch { failed = true }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .task(id: photo) {
            guard let item = photo else { return }
            defer { if photo == item { photo = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let image = await Task.detached {
                    PDFAndExportManager.downsampledImage(data: data, maxPixelEdge: 2048)
                }.value
                guard !Task.isCancelled else { return }
                if let image { stage(.image(image)) } else { failed = true }
            } catch { if !Task.isCancelled { failed = true } }
        }
        .task(id: file) {
            guard let url = file else { return }
            let image = await Task.detached {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 2048)
            }.value
            guard !Task.isCancelled else { return }
            file = nil
            if let image { stage(.image(image)) } else { failed = true }
        }
        .alert("Could not load cover photo.", isPresented: $failed) { Button("OK") {} }
    }
}

struct DocsCover: View {
    let style: TextPageStyle
    let directory: URL
    var preview: UIImage? = nil
    @State private var loaded: UIImage?
    @State private var loadedName: String?

    var body: some View {
        GeometryReader { proxy in
            if let image = preview ?? (loadedName == style.coverFilename ? loaded : nil) {
                let rect = DocsPageLayout.crop(image.size, in: CGRect(origin: .zero, size: proxy.size),
                                               position: style.coverPosition)
                Image(uiImage: image).resizable()
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .accessibilityLabel(style.coverDescription.isEmpty ? "Document cover" : style.coverDescription)
            } else if loadedName == style.coverFilename {
                Label("Cover unavailable", systemImage: "photo")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .aspectRatio(DocsPageLayout.coverAspect, contentMode: .fit)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: style.coverFilename) {
            guard let name = style.coverFilename else {
                loaded = nil
                loadedName = nil
                return
            }
            let dir = directory
            let image = await Task.detached(priority: .userInitiated) {
                DocsPageLayout.cover(name, directory: dir)
            }.value
            guard !Task.isCancelled else { return }
            loaded = image
            loadedName = name
        }
    }
}

/// Classic toolbars Page Style sheet (kept unchanged for Classic fallback).
struct DocsPageInspector: View {
    @State var draft: DocsPageDraft
    let title: String
    let directory: URL
    let apply: (DocsPageDraft, UIImage?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picker: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var loading = false
    @State private var failure: String?

    private var hasCover: Bool { photo != nil || draft.style.coverFilename != nil }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasCover {
                DocsCover(style: draft.style, directory: directory, preview: photo)
            }
            if draft.style.showTitle {
                Text(title.isEmpty ? "Untitled" : title)
                    .font(Font(DocsPageLayout.font(draft.style.face, size: 23, bold: true)))
                    .lineLimit(2)
            }
            Text("A change of scenery.\nA little space to write.")
                .font(Font(DocsPageLayout.font(draft.style.face, size: 16)))
                .lineSpacing(DocsPageLayout.spacing(draft.style.spacing))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, draft.style.wide ? 10 : 26)
        .padding(.vertical, 12)
        .foregroundStyle(draft.paper.isDarkPaper ? Color.white : Color.black)
        .background(Color(rgba: draft.paper.lightColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.3)))
    }

    private var coverControls: some View {
        Group {
            PhotosPicker(selection: $picker, matching: .images) {
                Label(hasCover ? "Change cover" : "Add cover", systemImage: "photo")
            }
            if loading { ProgressView("Preparing photo") }
            if hasCover {
                TextField("Cover description", text: $draft.style.coverDescription)
                HStack {
                    Image(systemName: "arrow.up")
                    Slider(value: $draft.style.coverPosition, in: 0...1)
                        .accessibilityLabel("Cover position")
                    Image(systemName: "arrow.down")
                }
                Button("Remove cover", role: .destructive) {
                    photo = nil
                    picker = nil
                    draft.style.coverFilename = nil
                    draft.style.coverDescription = ""
                    draft.style.coverPosition = 0.5
                }
            }
        }
    }

    private var styleControls: some View {
        Group {
            Toggle("Show title", isOn: $draft.style.showTitle)
            Toggle("Wide pageless layout", isOn: $draft.style.wide)
            Text("Paper").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 2) {
                ForEach(PaperThemeColor.allCases, id: \.self) { tone in
                    Button { draft.paper = tone } label: {
                        Circle().fill(Color(rgba: tone.lightColor))
                            .overlay(Circle().stroke(.secondary.opacity(0.45)))
                            .overlay {
                                if draft.paper == tone {
                                    Image(systemName: "checkmark").foregroundStyle(tone.isDarkPaper ? Color.white : Color.black)
                                }
                            }
                            .frame(width: 30, height: 30)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tone.displayName)
                    .accessibilityAddTraits(tone == draft.paper ? .isSelected : [])
                }
            }
            Text("Typeface").font(.headline)
            Picker("Typeface", selection: $draft.style.face) {
                ForEach(TextPageStyle.Face.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }.pickerStyle(.segmented)
            Text("Line spacing").font(.headline)
            Picker("Line spacing", selection: $draft.style.spacing) {
                ForEach(TextPageStyle.Spacing.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.segmented)
            if draft.typographyChanged {
                Toggle("Update matching body text", isOn: $draft.updateBody)
                Text("New body text uses these defaults. Existing custom fonts and links stay intact.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    preview
                    coverControls
                    Divider()
                    styleControls
                    if let failure { Text(failure).foregroundStyle(.red) }
                }.padding()
            }
            .navigationTitle("Page Style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        do {
                            try apply(draft, photo)
                            dismiss()
                        } catch { failure = error.localizedDescription }
                    }.disabled(loading)
                }
            }
        }
        .task(id: picker) {
            guard let picker else { loading = false; return }
            loading = true
            failure = nil
            defer { if !Task.isCancelled { loading = false } }
            do {
                guard let data = try await picker.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                let image = await Task.detached(priority: .userInitiated) {
                    PDFAndExportManager.downsampledImage(data: data, maxPixelEdge: 2048)
                }.value
                try Task.checkCancellation()
                guard let image else { throw CocoaError(.fileReadCorruptFile) }
                photo = image
                draft.style.coverPosition = 0.5
                draft.style.coverDescription = ""
            } catch {
                if !Task.isCancelled { failure = "Could not load this photo. Choose a different image." }
            }
        }
    }
}

/// The shared editor host extends under the keyboard for canvas gestures.
/// Measure the actual overlap of this pane without changing its sibling's layout.
struct DocsKeyboardGuide: UIViewRepresentable {
    @Binding var inset: CGFloat
    @Binding var floatingFrame: CGRect?

    final class Probe: UIView {
        var report: ((CGFloat, CGRect?) -> Void)?
        private var last: CGFloat = -1
        private var lastFloating: CGRect?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            keyboardLayoutGuide.followsUndockedKeyboard = true
            // Let UIKit invalidate layout whenever the keyboard guide moves.
            let indicator = UIView()
            indicator.translatesAutoresizingMaskIntoConstraints = false
            addSubview(indicator)
            NSLayoutConstraint.activate([
                indicator.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
                indicator.bottomAnchor.constraint(equalTo: bottomAnchor),
                indicator.leadingAnchor.constraint(equalTo: keyboardLayoutGuide.leadingAnchor),
                indicator.trailingAnchor.constraint(equalTo: keyboardLayoutGuide.trailingAnchor)
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard window != nil, bounds.height > 0 else { return }
            let frame = keyboardLayoutGuide.layoutFrame.intersection(bounds)
            let covered = !frame.isNull && frame.maxY >= bounds.maxY - 64
                ? max(0, bounds.maxY - frame.minY) : 0
            let value = max(safeAreaInsets.bottom, covered)
            let floating = covered == 0 && !frame.isEmpty && !frame.isNull ? frame : nil
            guard value != last || floating != lastFloating else { return }
            last = value
            lastFloating = floating
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.last == value, self.lastFloating == floating else { return }
                self.report?(value, floating)
            }
        }
    }

    func makeUIView(context: Context) -> Probe { Probe(frame: .zero) }

    func updateUIView(_ view: Probe, context: Context) {
        view.report = { bottom, frame in
            if inset != bottom { inset = bottom }
            if floatingFrame != frame { floatingFrame = frame }
        }
    }
}
