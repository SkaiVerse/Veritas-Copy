import SwiftUI
import UIKit
import AVFoundation
import PencilKit
import QuickLook
import QuickLookThumbnailing
import UniformTypeIdentifiers
import DocumentModel

// MARK: - D01.3: File Availability Inspection

/// An old successful probe cannot enable a different attachment's actions.
struct DocsFileCheck: Hashable, Sendable {
    let filename: String
    let directory: URL
    let ext: String
    let media: Bool
    let retry: Int

    func inspectLocalFile() -> (URL?, DocsFileAvailability) {
        guard let location = DocsExportFiles.assetLocation(filename, directory: directory) else {
            return (nil, .unreadable)
        }
        let availability = DocsFileAvailabilityResolver.inspect(url: location, fileExtension: ext)
        guard availability == .loaded else { return (nil, availability) }
        guard let verified = DocsExportFiles.localAsset(filename, directory: directory),
              verified == location else { return (nil, .unreadable) }
        return (verified, availability)
    }

    func inspect() async -> (URL?, DocsFileAvailability) {
        await inspectPlayback(nil)
    }

    func inspectPlayback(_ load: (@Sendable (URL) async throws -> Bool)?) async -> (URL?, DocsFileAvailability) {
        let current = inspectLocalFile()
        guard media, let url = current.0,
              DocsFileAvailabilityResolver.requiresPlaybackCheck(ext) else { return current }
        // Only a requested media preview reads the full file. The inline card
        // keeps its lightweight availability check. Fingerprinting is chunked
        // and validates addressed names as well as legacy media bytes.
        guard !Task.isCancelled, let before = try? DocsExportFiles.fingerprint(url) else {
            return (nil, .unreadable)
        }
        let playable: Bool?
        if let load {
            playable = try? await load(url)
        } else {
            playable = try? await AVURLAsset(url: url).load(.isPlayable)
        }
        // A replacement can have the same path and length as the old clip.
        let refreshed = inspectLocalFile()
        guard let verified = refreshed.0 else { return refreshed }
        guard verified == url, !Task.isCancelled,
              let after = try? DocsExportFiles.fingerprint(verified), before == after,
              !Task.isCancelled else { return (nil, .unreadable) }
        return (verified, playable == true ? .loaded : .unsupportedPlayback)
    }
}

struct DocsFileProbe<Content: View>: View {
    let check: DocsFileCheck
    @ViewBuilder let content: (URL?, DocsFileAvailability) -> Content
    @State private var result: (DocsFileCheck, URL?, DocsFileAvailability)?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let result, result.0 == check { content(result.1, result.2) }
            else { ProgressView("Checking file") }
        }
        .task(id: phase == .active ? check : nil) {
            guard phase == .active else { return }
            // Retire the previous URL and its mounted preview on reactivation.
            result = nil
            let request = check
            let probe = Task.detached(priority: .utility) { await request.inspect() }
            let value = await withTaskCancellationHandler {
                await probe.value
            } onCancel: {
                probe.cancel()
            }
            guard !Task.isCancelled else { return }
            result = (request, value.0, value.1)
        }
    }
}

enum DocsFileAvailabilityResolver {
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "ogg", "flac", "aiff"]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi"]

    static func requiresPlaybackCheck(_ fileExtension: String) -> Bool {
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n")).lowercased()
        return audioExtensions.contains(ext) || videoExtensions.contains(ext)
    }

    static func inspect(url: URL, fileExtension _: String) -> DocsFileAvailability {
        let fm = FileManager.default
        if let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus != .current {
            return .pendingDownload
        }
        guard fm.fileExists(atPath: url.path) else {
            return .missing
        }
        guard let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              properties.isRegularFile == true, properties.isSymbolicLink != true,
              fm.isReadableFile(atPath: url.path),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return .unreadable
        }
        let header = (try? handle.read(upToCount: 16)) ?? Data()
        try? handle.close()
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        if fileSize == 0 || header.isEmpty {
            return .unreadable
        }
        return .loaded
    }
}

// MARK: - Explicit-Only Privacy-First Metadata Fetcher (Craft V45)

/// Fetches page title & description ONLY when the user explicitly taps "Reload Link Info".
/// Never runs automatically; bounded payload (256 KB) and 8-second timeout.
enum DocsMetadataFetcher {
    struct Metadata: Equatable, Sendable {
        let title: String
        let snippet: String
    }

    static let maximumBytes = 256 * 1024

    static func prefix<Bytes: AsyncSequence>(_ bytes: Bytes) async throws -> Data where Bytes.Element == UInt8 {
        var payload = Data()
        payload.reserveCapacity(maximumBytes)
        for try await byte in bytes {
            if payload.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            payload.append(byte)
            if payload.count == maximumBytes { break }
        }
        try Task.checkCancellation()
        return payload
    }

    static func fetch(url: URL) async throws -> Metadata {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw URLError(.unsupportedURL)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        if let type = http.mimeType?.lowercased(),
           !["text/html", "application/xhtml+xml", "text/plain"].contains(type) {
            throw URLError(.cannotDecodeContentData)
        }
        let capped = try await prefix(bytes)
        guard !capped.isEmpty else { throw URLError(.zeroByteResource) }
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
    let onSave: (Data?, CGSize?) throws -> Void
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    @State private var drawing: PKDrawing
    @State private var canvasUndoTrigger = 0
    @State private var canvasRedoTrigger = 0
    @State private var clearTrigger = 0
    @State private var lastCanvasSize: CGSize = .zero

    static func initialDrawing(reference: String?, data: Data?) -> PKDrawing? {
        guard reference != nil else { return PKDrawing() }
        guard let data, !data.isEmpty else { return nil }
        return try? PKDrawing(data: data)
    }

    // Keep one drawing coordinate system through rotation and Split View resizing.
    static func drawingSize(authored: CGSize, fitted: CGSize) -> CGSize {
        for size in [authored, fitted] where size.width.isFinite && size.height.isFinite &&
            size.width > 1 && size.height > 1 {
            return size
        }
        return .zero
    }

    init(baseImage: UIImage, initial: PKDrawing, authored: CGSize = .zero,
         onSave: @escaping (Data?, CGSize?) throws -> Void) {
        _lastCanvasSize = State(initialValue: Self.drawingSize(authored: authored, fitted: .zero))
        self.baseImage = baseImage
        self.onSave = onSave
        _drawing = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let fitted = fittedImageSize(for: baseImage.size, inside: geo.size)
                let coordinates = Self.drawingSize(authored: lastCanvasSize, fitted: fitted)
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
                        .frame(width: coordinates.width, height: coordinates.height)
                        .scaleEffect(x: fitted.width / max(1, coordinates.width),
                                     y: fitted.height / max(1, coordinates.height))
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .clipped()
                }
                .onChange(of: fitted, initial: true) { _, next in
                    if lastCanvasSize == .zero {
                        lastCanvasSize = Self.drawingSize(authored: .zero, fitted: next)
                    }
                }
            }
            .navigationTitle("Markup Photo")
            .alert("Couldn’t save markup", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) { Button("OK") { saveError = nil } } message: {
                Text(saveError ?? "Your drawing is still open. Try saving again.")
            }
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
                        do {
                            if drawing.strokes.isEmpty {
                                try onSave(nil, nil)
                            } else {
                                guard lastCanvasSize.width > 1, lastCanvasSize.height > 1 else {
                                    throw TextBlockError.cannotSave
                                }
                                try onSave(drawing.dataRepresentation(), lastCanvasSize)
                            }
                            dismiss()
                        } catch {
                            saveError = error.localizedDescription
                        }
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

// MARK: - D01.2 / Clip-11 Full-Screen Image Viewer

/// Black-backdrop viewer preserving orientation and original asset bytes.
/// Display Fit/Fill and Auto/Large adjustments remain presentation metadata only.
struct DocsImageViewerSheet: View {
    let image: UIImage
    let markupURL: URL?
    let markupCanvasSize: CGSize?
    let fit: DocsImageFit
    let size: DocsImageSize
    let caption: String
    let readOnly: Bool
    let setFit: (DocsImageFit) -> Void
    let setSize: (DocsImageSize) -> Void
    let openMarkup: () -> Void
    let editCaption: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var zoomScale: CGFloat = 1.0
    @GestureState private var pinchScale: CGFloat = 1.0

    var body: some View {
        let effectiveZoom = max(1.0, min(4.0, zoomScale * pinchScale))
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical], showsIndicators: false) {
                        // Clip 11 shows the full original on black. Fit and Fill
                        // describe placement in the Doc, independent of viewer zoom.
                        ZStack {
                            Image(uiImage: image).resizable().scaledToFit()
                            if let markupURL {
                                DocsImageMarkupOverlay(drawingURL: markupURL, size: geo.size,
                                                       canvasSize: markupCanvasSize, isFill: false)
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(effectiveZoom)
                        .frame(width: max(1, geo.size.width * effectiveZoom),
                               height: max(1, geo.size.height * effectiveZoom))
                    }
                    .gesture(
                        MagnificationGesture()
                            .updating($pinchScale) { value, state, _ in state = value }
                            .onEnded { value in
                                zoomScale = max(1.0, min(4.0, zoomScale * value))
                            }
                    )
                    .onTapGesture(count: 2) {
                        zoomScale = zoomScale > 1.05 ? 1.0 : 2.0
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if !caption.isEmpty {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 16)
                    }
                    if !readOnly {
                        HStack(spacing: 10) {
                            Menu {
                                Button { setFit(.fit) } label: {
                                    Label("Fit", systemImage: fit == .fit ? "checkmark" : "arrow.down.right.and.arrow.up.left")
                                }
                                Button { setFit(.fill) } label: {
                                    Label("Fill", systemImage: fit == .fill ? "checkmark" : "arrow.up.left.and.arrow.down.right")
                                }
                            } label: {
                                Label(fit == .fit ? "Fit" : "Fill", systemImage: "aspectratio")
                                .accessibilityLabel(fit == .fit ? "Image Fit in Doc: Fit" : "Image Fit in Doc: Fill")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                            .foregroundStyle(.white)

                            Menu {
                                Button { setSize(.auto) } label: {
                                    Label("Auto", systemImage: size == .auto ? "checkmark" : "rectangle.center.inset.filled")
                                }
                                Button { setSize(.large) } label: {
                                    Label("Large", systemImage: size == .large ? "checkmark" : "rectangle.inset.filled")
                                }
                            } label: {
                                Label(size == .auto ? "Auto" : "Large", systemImage: "arrow.left.and.right")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                            .foregroundStyle(.white)

                            Button {
                                openMarkup()
                                dismiss()
                            } label: {
                                Label("Markup", systemImage: "pencil.tip.crop.circle")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                            .foregroundStyle(.white)

                            Button {
                                editCaption()
                                dismiss()
                            } label: {
                                Label(caption.isEmpty ? "Caption" : "Edit", systemImage: "text.below.photo")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                            .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(.ultraThinMaterial)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.85), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Done")) { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Craft V12 / V38 / V44 Compact File Attachment Card & QuickLook Preview

private struct DocsFileThumbnail: View {
    let url: URL
    let edge: CGFloat
    let fallback: String
    let tint: Color
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: fallback).font(.title2).foregroundStyle(tint)
            }
        }
        .frame(maxWidth: edge * 0.8)
        .frame(height: edge)
        .accessibilityHidden(true)
        .task(id: edge * scale) {
            // The outer identity follows the verified local file. Never archive preview pixels.
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: edge, height: edge),
                                                       scale: min(max(scale, 1), 3), representationTypes: .thumbnail)
            let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled else { return }
            image = result?.uiImage
        }
    }
}

enum DocsFileEdit {
    case rename(String)
    case remove

    func applying(to target: DocsFileAttachment, in files: [DocsFileAttachment]) throws -> [DocsFileAttachment] {
        guard let index = files.firstIndex(of: target),
              files.filter({ $0.id == target.id }).count == 1 else { throw TextBlockError.stale }
        var updated = files
        switch self {
        case .rename(let proposed):
            guard let name = DocsMediaValidation.displayRenamePreservingExtension(
                current: target.displayName, proposed: proposed, fileExtension: target.fileExtension
            ) else { throw TextBlockError.invalidSelection }
            updated[index].displayName = name
        case .remove:
            updated.remove(at: index)
        }
        return updated
    }
}

/// Pane-local presentation. The attached file and its export stay identical.
enum DocsFileLayout: String, CaseIterable {
    case compact = "Compact"
    case preview = "Preview"
    case wide = "Wide"

    var edge: CGFloat {
        switch self {
        case .compact: return 48
        case .preview: return 96
        case .wide: return 188
        }
    }
}

struct DocsFileAttachmentCard: View {
    @Binding var layout: DocsFileLayout
    let attachment: DocsFileAttachment
    let fileURL: URL?
    var availability: DocsFileAvailability = .loaded
    let palette: VeritasThemePalette
    let readOnly: Bool
    let openPreview: () -> Void
    var onRetry: (() -> Void)? = nil
    var onRename: (() -> Void)? = nil
    let remove: () -> Void

    private var effectiveAvailability: DocsFileAvailability {
        fileURL == nil ? (availability == .loaded ? .missing : availability) : availability
    }

    private var isWarning: Bool { effectiveAvailability != .loaded }

    static func previewURL(_ url: URL?, availability: DocsFileAvailability) -> URL? {
        guard let url, url.isFileURL, availability == .loaded || availability == .unsupportedPlayback else {
            return nil
        }
        return url
    }

    private var previewURL: URL? {
        Self.previewURL(fileURL, availability: effectiveAvailability)
    }

    @ViewBuilder private var fileArt: some View {
        if let previewURL, !isWarning {
            DocsFileThumbnail(url: previewURL, edge: layout.edge, fallback: iconName, tint: statusTint)
                .id(previewURL)
        } else {
            Image(systemName: iconName)
                .font(.title3.weight(.medium))
                .foregroundStyle(statusTint)
                .frame(width: 38, height: 48)
                .accessibilityHidden(true)
        }
    }

    private var details: some View {
        VStack(alignment: layout == .compact ? .leading : .center, spacing: 2) {
            Text(attachment.displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
            Text(statusLine)
                .font(.caption)
                .foregroundStyle(isWarning ? statusTint : palette.secondaryText)
                .lineLimit(1)
            Text(attachment.humanReadableSize)
                .font(.caption2)
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: openPreview) {
                Group {
                    if layout == .compact {
                        HStack(spacing: 10) {
                            fileArt
                            details
                        }
                    } else {
                        VStack(spacing: 8) {
                            fileArt
                            details
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: layout == .compact ? .leading : .center)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(previewURL == nil)
            .accessibilityHint("Preview attachment")

            if effectiveAvailability.canRetry, let onRetry {
                Button(DocsStrings.label("Retry"), action: onRetry)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            Menu {
                Button(DocsStrings.label("Preview"), systemImage: "eye", action: openPreview)
                    .disabled(previewURL == nil)
                Picker("Layout in This Pane", selection: $layout) {
                    ForEach(DocsFileLayout.allCases, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.menu)
                if effectiveAvailability.canRetry, let onRetry {
                    Button("Retry Check", systemImage: "arrow.clockwise", action: onRetry)
                }
                if let fileURL = previewURL {
                    ShareLink(item: fileURL) {
                        Label("Share File", systemImage: "square.and.arrow.up")
                    }
                }
                if !readOnly {
                    if let onRename {
                        Button("Rename Display Name…", systemImage: "pencil", action: onRename)
                    }
                    Divider()
                    Button("Remove from Doc", systemImage: "trash", role: .destructive, action: remove)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Options for \(attachment.displayName)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isWarning ? statusTint.opacity(0.45) : Color.primary.opacity(0.10), lineWidth: 0.75)
        )
        .frame(maxWidth: layout == .preview && !isWarning ? 232 : .infinity)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var iconName: String {
        switch effectiveAvailability {
        case .loaded: return attachment.systemImage
        case .pendingDownload: return "icloud.and.arrow.down"
        case .unreadable: return "exclamationmark.triangle"
        case .unsupportedPlayback: return "play.slash"
        case .missing: return "doc.badge.exclamationmark"
        }
    }

    private var statusTint: Color {
        switch effectiveAvailability {
        case .loaded: return palette.accentBlue
        case .pendingDownload: return .orange
        case .unsupportedPlayback: return .orange
        case .unreadable, .missing: return .red
        }
    }

    private var statusLine: String {
        if let status = effectiveAvailability.statusLabel {
            return "\(attachment.typeLabel) • \(status)"
        }
        return attachment.typeLabel
    }
}

/// Return only to the exact player position this preview paused.
struct DocsPreviewAudio {
    let owner: UUID
    let origin: DocsInsertionOrigin
    let url: URL
    let time: Double

    func accepts(owner: UUID, origin: DocsInsertionOrigin, active: URL?, time: Double,
                 playing: Bool, recording: Bool) -> Bool {
        self.owner == owner && self.origin == origin && active == url &&
            self.time.isFinite && self.time == time && !playing && !recording
    }
}

struct DocsQuickLookSheet: View {
    let url: URL?
    let title: String
    var availability: DocsFileAvailability = .loaded
    var onRetry: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let url, availability.isPreviewable {
                    DocsQuickLookRepresentable(url: url)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView {
                        Label(availability.statusLabel ?? "File unavailable", systemImage: availability == .unsupportedPlayback ? "play.slash" : "doc.badge.exclamationmark")
                    } description: {
                        Text(unavailableDetail)
                    } actions: {
                        if availability.canRetry, let onRetry {
                            Button(DocsStrings.label("Retry"), action: onRetry)
                                .buttonStyle(.borderedProminent)
                        }
                        Button(DocsStrings.label("Done")) { dismiss() }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Done")) { dismiss() }
                }
                if let url, availability == .loaded || availability == .unsupportedPlayback {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }

    private var unavailableDetail: String {
        switch availability {
        case .pendingDownload:
            return "This file has not finished downloading locally. The attachment reference stays preserved."
        case .unreadable:
            return "This file could not be read. Its original bytes remain preserved in local assets."
        case .unsupportedPlayback:
            return "This media format cannot be played inline on this device. You can still share or export the original file."
        case .missing:
            return "The local asset file could not be found. The attachment record stays preserved so you can recover or remove it."
        case .loaded:
            return ""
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
                Text(card.validURL?.absoluteString ?? card.hostLabel)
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
                    Button("Copy URL", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = url.absoluteString
                    }
                }
                if !readOnly {
                    Divider()
                    Button("Display Style…", systemImage: "rectangle.grid.1x2") {
                        showStylePicker = true
                    }
                    Button("Turn into Text Link", systemImage: "textformat", action: turnIntoText)
                        .disabled(card.validURL == nil)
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
