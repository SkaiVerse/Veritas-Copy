import SwiftUI
import UIKit
import PencilKit
import QuickLook
import UniformTypeIdentifiers
import DocumentModel

// MARK: - Explicit-Only Privacy-First Metadata Fetcher (Craft V45)

/// Fetches page title & description ONLY when the user explicitly taps "Reload Link Info".
/// Never runs automatically; bounded payload (256 KB) and 8-second timeout.
enum DocsMetadataFetcher {
    struct Metadata: Equatable, Sendable {
        let title: String
        let snippet: String
    }

    static func fetch(url: URL) async throws -> Metadata {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw URLError(.unsupportedURL)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let capped = data.prefix(256 * 1024)
        let html = String(data: capped, encoding: .utf8)
            ?? String(data: capped, encoding: .isoLatin1)
            ?? ""
        let title = DocsMediaValidation.extractHTMLTitle(from: html) ?? (url.host ?? url.absoluteString)
        let snippet = DocsMediaValidation.extractHTMLDescription(from: html) ?? ""
        return Metadata(title: title, snippet: snippet)
    }
}

// MARK: - Craft V38 Floating Image Fit & Size Popover

struct DocsImageStylePopover: View {
    let fit: DocsImageFit
    let size: DocsImageSize
    let hasMarkup: Bool
    let caption: String
    let setFit: (DocsImageFit) -> Void
    let setSize: (DocsImageSize) -> Void
    let openMarkup: () -> Void
    let editCaption: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                VStack(spacing: 8) {
                    Text("Image Fit")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        optionTile(title: "Fit", systemImage: "arrow.down.right.and.arrow.up.left",
                                   selected: fit == .fit) { setFit(.fit) }
                        optionTile(title: "Fill", systemImage: "arrow.up.left.and.arrow.down.right",
                                   selected: fit == .fill) { setFit(.fill) }
                    }
                }
                Divider().frame(height: 68)
                VStack(spacing: 8) {
                    Text("Image Size")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        optionTile(title: "Auto", systemImage: "rectangle.center.inset.filled",
                                   selected: size == .auto) { setSize(.auto) }
                        optionTile(title: "Large", systemImage: "rectangle.inset.filled",
                                   selected: size == .large) { setSize(.large) }
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    close()
                    openMarkup()
                } label: {
                    Label(hasMarkup ? "Edit Markup" : "Markup Photo", systemImage: "pencil.tip.crop.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    close()
                    editCaption()
                } label: {
                    Label(caption.isEmpty ? "Add Caption" : "Edit Caption", systemImage: "text.below.photo")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func optionTile(title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .frame(width: 68, height: 58)
            .background(
                selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 1.6 : 0.75)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Craft V37 Non-Destructive Photo Markup Overlay & Sheet

/// Lightweight display-only renderer for an image's stored PencilKit drawing (original asset untouched).
struct DocsImageMarkupOverlay: View {
    let drawingURL: URL
    let size: CGSize
    var canvasSize: CGSize? = nil
    var isFill: Bool = false

    var body: some View {
        if size.width > 1, size.height > 1,
           let data = try? Data(contentsOf: drawingURL),
           let drawing = try? PKDrawing(data: data),
           !drawing.strokes.isEmpty {
            // 8O.4 / G11: Use canonical authored canvas dimensions when stored; keep legacy fallback untouched.
            let sourceRect: CGRect = {
                if let canvasSize, canvasSize.width > 1, canvasSize.height > 1 {
                    return CGRect(origin: .zero, size: canvasSize)
                }
                return drawing.bounds.union(CGRect(origin: .zero, size: CGSize(width: 1000, height: 1000)))
            }()
            let rendered = drawing.image(from: sourceRect, scale: 1.0)
            Group {
                if isFill {
                    Image(uiImage: rendered)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(uiImage: rendered)
                        .resizable()
                        .scaledToFit()
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
        }
    }
}

/// Full-screen photo markup editor using UIKit `PKCanvasView` + `PKToolPicker` (Craft V37 0:31, 0:45).
/// Stores markup separately as a SHA-256 `pkdrawing` asset; the original photo is never modified.
struct DocsImageMarkupSheet: View {
    let baseImage: UIImage
    let existingDrawingData: Data?
    let onSave: (Data?, CGSize?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var drawing: PKDrawing
    @State private var canvasUndoTrigger = 0
    @State private var canvasRedoTrigger = 0
    @State private var clearTrigger = 0
    @State private var lastCanvasSize: CGSize = .zero

    init(baseImage: UIImage, existingDrawingData: Data?, onSave: @escaping (Data?, CGSize?) -> Void) {
        self.baseImage = baseImage
        self.existingDrawingData = existingDrawingData
        self.onSave = onSave
        let initial = existingDrawingData.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
        _drawing = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let fitted = fittedImageSize(for: baseImage.size, inside: geo.size)
                ZStack {
                    Color.black.ignoresSafeArea()
                    ZStack {
                        Image(uiImage: baseImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: fitted.width, height: fitted.height)
                        DocsMarkupCanvasRepresentable(
                            drawing: $drawing,
                            undoTrigger: canvasUndoTrigger,
                            redoTrigger: canvasRedoTrigger,
                            clearTrigger: clearTrigger
                        )
                        .frame(width: fitted.width, height: fitted.height)
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .clipped()
                }
                .onAppear { lastCanvasSize = fitted }
                .onChange(of: fitted) { _, next in lastCanvasSize = next }
            }
            .navigationTitle("Markup Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Cancel markup")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { canvasUndoTrigger += 1 } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .accessibilityLabel("Undo stroke")
                    Button { canvasRedoTrigger += 1 } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .accessibilityLabel("Redo stroke")
                    if !drawing.strokes.isEmpty {
                        Button(role: .destructive) { clearTrigger += 1 } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Clear markup")
                    }
                    Button {
                        if drawing.strokes.isEmpty {
                            onSave(nil, nil)
                        } else {
                            let validSize = (lastCanvasSize.width > 1 && lastCanvasSize.height > 1) ? lastCanvasSize : nil
                            onSave(drawing.dataRepresentation(), validSize)
                        }
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                            .fontWeight(.bold)
                    }
                    .tint(.accentColor)
                    .accessibilityLabel("Save markup")
                }
            }
        }
    }

    private func fittedImageSize(for imageSize: CGSize, inside container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              container.width > 0, container.height > 0 else { return container }
        let ratio = min(container.width / imageSize.width, container.height / imageSize.height)
        return CGSize(width: max(1, imageSize.width * ratio), height: max(1, imageSize.height * ratio))
    }
}

private struct DocsMarkupCanvasRepresentable: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let undoTrigger: Int
    let redoTrigger: Int
    let clearTrigger: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.drawing = drawing
        canvas.delegate = context.coordinator

        let picker = PKToolPicker()
        context.coordinator.toolPicker = picker
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        DispatchQueue.main.async {
            canvas.becomeFirstResponder()
        }
        return canvas
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        if context.coordinator.lastUndo != undoTrigger {
            context.coordinator.lastUndo = undoTrigger
            uiView.undoManager?.undo()
            drawing = uiView.drawing
        }
        if context.coordinator.lastRedo != redoTrigger {
            context.coordinator.lastRedo = redoTrigger
            uiView.undoManager?.redo()
            drawing = uiView.drawing
        }
        if context.coordinator.lastClear != clearTrigger {
            context.coordinator.lastClear = clearTrigger
            uiView.drawing = PKDrawing()
            drawing = PKDrawing()
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: DocsMarkupCanvasRepresentable
        var toolPicker: PKToolPicker?
        var lastUndo = 0
        var lastRedo = 0
        var lastClear = 0

        init(_ parent: DocsMarkupCanvasRepresentable) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            parent.drawing = canvasView.drawing
        }
    }
}

// MARK: - Craft V12 / V38 / V44 Compact File Attachment Card & QuickLook Preview

struct DocsFileAttachmentCard: View {
    let attachment: DocsFileAttachment
    let fileURL: URL?
    let palette: VeritasThemePalette
    let readOnly: Bool
    let openPreview: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 44, height: 48)
                .overlay(
                    Image(systemName: attachment.systemImage)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(fileURL == nil ? Color.red : palette.accentBlue)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Text(fileURL == nil ? "\(attachment.typeLabel) • Missing file" : attachment.typeLabel)
                    .font(.caption)
                    .foregroundStyle(fileURL == nil ? Color.red : palette.secondaryText)
                    .lineLimit(1)
                Text(attachment.humanReadableSize)
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .monospacedDigit()
            }

            Spacer(minLength: 4)

            Menu {
                Button("Preview", systemImage: "eye", action: openPreview)
                    .disabled(fileURL == nil)
                if let fileURL {
                    ShareLink(item: fileURL) {
                        Label("Share File", systemImage: "square.and.arrow.up")
                    }
                }
                if !readOnly {
                    Divider()
                    Button("Remove from Doc", systemImage: "trash", role: .destructive, action: remove)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Options for \(attachment.displayName)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            if fileURL != nil { openPreview() }
        }
    }
}

struct DocsQuickLookSheet: View {
    let url: URL
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DocsQuickLookRepresentable(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
        }
    }
}

private struct DocsQuickLookRepresentable: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            uiViewController.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

// MARK: - Craft V45 Rich Link Card (`Small` / `Regular` / `Card`)

struct DocsRichLinkCardView: View {
    let card: DocsRichLinkCard
    let assetDirectory: URL
    let palette: VeritasThemePalette
    let readOnly: Bool
    let isReloading: Bool
    let openURL: (URL) -> Void
    let setStyle: (DocsLinkDisplayStyle) -> Void
    let reloadInfo: () -> Void
    let turnIntoText: () -> Void
    let remove: () -> Void

    @State private var showStylePicker = false

    private var thumbnailImage: UIImage? {
        guard let name = card.thumbnailFilename else { return nil }
        let url = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: assetDirectory)
        return PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 900.0)
    }

    var body: some View {
        Group {
            switch card.displayStyle {
            case .small: smallLayout
            case .regular: regularLayout
            case .card: heroCardLayout
            }
        }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.11), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            if let url = card.validURL { openURL(url) }
        }
        .popover(isPresented: $showStylePicker) {
            DocsLinkStylePicker(selected: card.displayStyle) { next in
                setStyle(next)
                showStylePicker = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private var smallLayout: some View {
        HStack(spacing: 10) {
            linkBadge(size: 30)
            Text(card.displayTitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            trailingMenu
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var regularLayout: some View {
        HStack(spacing: 12) {
            if let thumb = thumbnailImage {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                linkBadge(size: 46)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(card.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                if !card.snippet.isEmpty {
                    Text(card.snippet)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Text(card.urlString)
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText.opacity(0.85))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            trailingMenu
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private var heroCardLayout: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let thumb = thumbnailImage {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 152)
                    .clipped()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [palette.accentBlue.opacity(0.26), palette.accentBlue.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "globe")
                        .font(.largeTitle)
                        .foregroundStyle(palette.accentBlue.opacity(0.75))
                }
                .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 88)
            }
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                    if !card.snippet.isEmpty {
                        Text(card.snippet)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(2)
                    }
                    HStack(spacing: 5) {
                        Image(systemName: card.isOfflineOnly ? "icloud.slash" : "link")
                            .font(.system(size: 9))
                        Text(card.hostLabel)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.secondaryText.opacity(0.85))
                    .padding(.top, 2)
                }
                Spacer(minLength: 4)
                trailingMenu
            }
            .padding(12)
        }
    }

    private func linkBadge(size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(palette.accentBlue.opacity(0.14))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "link")
                    .font(size < 36 ? .caption.weight(.semibold) : .body.weight(.semibold))
                    .foregroundStyle(palette.accentBlue)
            )
    }

    private var trailingMenu: some View {
        HStack(spacing: 2) {
            if isReloading {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            }
            Menu {
                if let url = card.validURL {
                    Button("Open Link", systemImage: "safari") { openURL(url) }
                }
                Button("Copy URL", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = card.urlString
                }
                if !readOnly {
                    Divider()
                    Button("Display Style…", systemImage: "rectangle.grid.1x2") {
                        showStylePicker = true
                    }
                    Button("Turn into Text Link", systemImage: "textformat", action: turnIntoText)
                    Button("Reload Link Info", systemImage: "arrow.clockwise", action: reloadInfo)
                        .disabled(isReloading || card.validURL == nil)
                    Divider()
                    Button("Remove Card", systemImage: "trash", role: .destructive, action: remove)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Options for \(card.displayTitle)")
        }
    }
}

/// Craft V45 3-tile visual picker (`Small`, `Regular`, `Card`).
struct DocsLinkStylePicker: View {
    let selected: DocsLinkDisplayStyle
    let choose: (DocsLinkDisplayStyle) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(DocsLinkDisplayStyle.allCases, id: \.rawValue) { style in
                let active = selected == style
                Button {
                    choose(style)
                } label: {
                    VStack(spacing: 6) {
                        previewGlyph(style)
                            .frame(width: 68, height: 42)
                        Text(style.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? Color.accentColor : Color.primary)
                    }
                    .padding(8)
                    .background(
                        active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(active ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: active ? 1.6 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(10)
    }

    @ViewBuilder
    private func previewGlyph(_ style: DocsLinkDisplayStyle) -> some View {
        switch style {
        case .small:
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6)).frame(width: 14, height: 10)
                Capsule().fill(Color.primary.opacity(0.45)).frame(width: 38, height: 5)
            }
        case .regular:
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.6)).frame(width: 24, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(Color.primary.opacity(0.55)).frame(width: 30, height: 4)
                    Capsule().fill(Color.primary.opacity(0.28)).frame(width: 22, height: 3)
                }
            }
        case .card:
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.6)).frame(width: 44, height: 20)
                Capsule().fill(Color.primary.opacity(0.55)).frame(width: 40, height: 4)
                Capsule().fill(Color.primary.opacity(0.28)).frame(width: 28, height: 3)
            }
        }
    }
}
