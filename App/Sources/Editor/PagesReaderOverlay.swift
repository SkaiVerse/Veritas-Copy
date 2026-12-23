import SwiftUI
import UIKit
import PDFKit
import PencilKit
import InkEngineMath
import AVFoundation
import DocumentModel

/// Editing / Presentation / Reading Mode switcher for Pages Canvas notes.
enum PagesViewMode: String, CaseIterable, Identifiable {
    case editing
    case presentation
    case reading

    var id: String { rawValue }

    var title: String {
        switch self {
        case .editing: return "Editing"
        case .presentation: return "Presentation"
        case .reading: return "Reading Mode"
        }
    }

    var icon: String {
        switch self {
        case .editing: return "pencil.and.outline"
        case .presentation: return "play.rectangle"
        case .reading: return "book"
        }
    }
}

/// Lazy caches for Reading/Presentation modes so 500+ page PDFs open instantaneously
/// (matching Apple Books) while single native pages & overview thumbnails render on demand.
private enum PagesReaderPDFCache {
    static let sourcePDFs: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 12
        return c
    }()

    static let nativeSinglePages: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 48
        return c
    }()

    static let overviewThumbnails: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 96
        return c
    }()

    static let rotatedSinglePages: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 24
        return c
    }()

    static func sourcePDF(forFilename filename: String, assetDirectory: URL) -> PDFDocument? {
        let url = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
        let key = url.path as NSString
        if let cached = sourcePDFs.object(forKey: key) {
            return cached
        }
        guard let opened = PDFDocument(url: url) else { return nil }
        sourcePDFs.setObject(opened, forKey: key)
        return opened
    }

    static func rotatedSinglePagePDF(
        source: PDFDocument,
        assetFilename: String,
        pdfPageIndex: Int,
        extraDegrees: Int
    ) -> PDFDocument? {
        let key = "\(assetFilename)|\(pdfPageIndex)|rot\(extraDegrees)" as NSString
        if let cached = rotatedSinglePages.object(forKey: key) {
            return cached
        }
        guard let page = source.page(at: pdfPageIndex),
              let copied = page.copy() as? PDFPage else {
            return nil
        }
        copied.rotation = ((copied.rotation + extraDegrees) % 360 + 360) % 360
        let singleDoc = PDFDocument()
        singleDoc.insert(copied, at: 0)
        rotatedSinglePages.setObject(singleDoc, forKey: key)
        return singleDoc
    }

    static func nativePageKey(docID: UUID, pageIndex: Int, rotationDegrees: Int = 0, modifiedAt: Date) -> String {
        "\(docID.uuidString)|\(pageIndex)|rot\(rotationDegrees)|\(modifiedAt.timeIntervalSince1970)"
    }

    @MainActor
    static func paintInk(_ strokes: [InkStroke], dy: Double, adaptive: Bool,
                         document: VeritasDocument, readerDisplay: PencilKitDisplay,
                         cg: CGContext, clip: CGRect, scale: CGFloat) -> Bool {
        guard !clip.isEmpty else { return true }
        let visible = strokes.filter { $0.bounds.maxY + dy >= clip.minY && $0.bounds.minY + dy <= clip.maxY
            && $0.bounds.maxX >= clip.minX && $0.bounds.minX <= clip.maxX }
        readerDisplay.retainDecoded(Set(visible.map(\.id)))
        var paths = [PKStroke]()
        for ink in visible {
            guard ink.dashPattern == .solid, let payload = ink.nativeInk,
                  let edit = NativeInkPlacement(payload, segments: ink.segments) else { return false }
            let color = adaptive && ink.colorMode != .literal
                ? ink.displayColor(isDarkPaper: document.paperColor.isDarkPaper, contentMatchesTheme: true) : ink.color
            let transform = CGAffineTransform(a: edit.a, b: edit.b, c: edit.c, d: edit.d,
                                              tx: edit.tx, ty: edit.ty + dy)
            guard let path = readerDisplay.render(.init(id: ink.id, payload: payload,
                transform: transform, color: color, width: ink.baseWidth,
                tool: ink.tool, movesWithLasso: false)) else { return false }
            paths.append(path)
        }
        guard !paths.isEmpty else { return true }
        let drawing = PKDrawing(strokes: paths)
        let area = drawing.bounds.integral.intersection(clip)
        guard !area.isEmpty, scale.isFinite, scale > 0 else { return true }
        // Bound peak raster memory even for oversize native sheets.
        let side = 2048 / scale
        for y in stride(from: area.minY, to: area.maxY, by: side) {
            for x in stride(from: area.minX, to: area.maxX, by: side) {
                autoreleasepool {
                    let tile = CGRect(x: x, y: y, width: side, height: side).intersection(area)
                    drawing.image(from: tile, scale: scale).draw(in: tile)
                }
            }
        }
        return true
    }

    @MainActor
    static func nativeSinglePagePDF(
        docID: UUID,
        pageIndex: Int,
        modifiedAt: Date,
        document: VeritasDocument,
        assetDirectory: URL,
        contentMatchesTheme: Bool
    ) -> PDFDocument? {
        let rot = (pageIndex >= 0 && pageIndex < document.pages.count) ? document.pages[pageIndex].rotationDegrees : 0
        let key = nativePageKey(docID: docID, pageIndex: pageIndex, rotationDegrees: rot, modifiedAt: modifiedAt)
        if let cached = nativeSinglePages.object(forKey: key as NSString) {
            return cached
        }
        let display = PencilKitDisplay()
        let data = PDFAndExportManager.renderSingleNativePagePDFData(
            pageIndex: pageIndex,
            in: document,
            assetDirectory: assetDirectory,
            contentMatchesTheme: contentMatchesTheme,
            readerInk: { cg, strokes, dy, adaptive in
                UIGraphicsPushContext(cg)
                defer { UIGraphicsPopContext() }
                return paintInk(strokes, dy: dy, adaptive: adaptive, document: document,
                    readerDisplay: display, cg: cg, clip: cg.boundingBoxOfClipPath,
                    scale: UIScreen.main.scale)
            }
        )
        guard !data.isEmpty, let pdf = PDFDocument(data: data) else { return nil }
        nativeSinglePages.setObject(pdf, forKey: key as NSString)
        return pdf
    }
}

private enum ReaderSpeechHelper {
    private static let synthesizer = AVSpeechSynthesizer()

    static func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    static func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }
}

/// Reports the rendered size of the reader's floating selection pill so its host can clamp it
/// inside the window instead of assuming a fixed half-width.
private struct ReaderPillSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// Full-screen reader used by Presentation and Reading Mode.
/// Renders imported PDF pages directly via PDFKit for instant load of 500+ page documents,
/// overlays Veritas strokes/annotations lazily per visible page, and adapts Reading Mode
/// responsively: 2-page spread with center book-spine divider in Landscape,
/// 1 centered single page in Portrait, and 1 full-screen slide in Presentation.
struct PagesReaderOverlay: View {
    let document: VeritasDocument
    let assetDirectory: URL
    let palette: VeritasThemePalette
    let mode: PagesViewMode
    @Binding var currentPage: Int
    var isSplitOpen: Bool = false
    var defaultHighlightColor: ColorRGBA = .highlighterYellow
    var onHighlightSelection: ((_ pageIndex: Int, _ lineCanvasRects: [RectD], _ color: ColorRGBA) -> Void)? = nil
    var onRemoveHighlightSelection: ((_ pageIndex: Int, _ lineCanvasRects: [RectD]) -> Void)? = nil
    var onSearchInNote: ((_ query: String) -> Void)? = nil
    var onCopyLinkedExcerpt: ((_ pageIndex: Int, _ canvasRect: RectD, _ selectedTextBoxIDs: Set<UUID>, _ text: String) -> Void)? = nil
    var onSendExcerptToPage: ((_ pageIndex: Int, _ canvasRect: RectD, _ selectedTextBoxIDs: Set<UUID>, _ text: String) -> Void)? = nil
    var onSendExcerptToSplit: ((_ pageIndex: Int, _ canvasRect: RectD, _ selectedTextBoxIDs: Set<UUID>, _ text: String) -> Void)? = nil
    let onClose: () -> Void
    let onAnnotate: () -> Void

    @State private var showChrome = true
    @State private var showOverview = false
    @State private var pointerMode = false
    @State private var pointerLocation: CGPoint?
    @State private var hideWorkItem: DispatchWorkItem?
    @State private var pdfViewBridge = ReaderPDFViewBridge()
    @State private var readerSelection: ReaderTextSelection?
    @State private var selectionScope: ReaderSelectionScope = .word
    /// Measured size of the floating reader selection pill, used to clamp it fully inside the
    /// window on both axes (a fixed half-width estimate could let a wide pill hang off-screen).
    @State private var readerPillSize: CGSize = .zero
    @State private var isDraggingSelectionAnchor = false
    @GestureState private var isAnchorDragGestureActive = false
    @State private var readerHandleDragBasePoint: CGPoint?
    @State private var lastAnchorFlipAt: Date = .distantPast
    @State private var pendingAnchorContinueAfterFlip: (isStart: Bool, point: CGPoint)? = nil
    @State private var lookupDictionaryTerm: PDFDictionaryLookupItem?
    @State private var readerToastMessage: String?
    @State private var readerToastTask: Task<Void, Never>?

    // Reading Mode pinch-to-zoom & pan (1.0 == fit-to-screen).
    @State private var readerZoom: CGFloat = 1
    @State private var readerZoomBase: CGFloat = 1
    @State private var readerPanBase: CGSize = .zero
    @State private var isReaderPanning = false
    @GestureState private var isReaderPinchGestureActive = false
    @State private var suppressReaderSwipeUntil: Date = .distantPast

    // PDF Table of Contents (outline) drawer.
    @State private var showOutline = false
    @State private var outlineNodes: [ReaderOutlineNode] = []
    @State private var outlineBuilt = false

    private static let readerMaxZoom: CGFloat = 5.0

    private var pageCount: Int { max(document.pages.count, 1) }
    private var safePage: Int { max(0, min(currentPage, pageCount - 1)) }

    private func spreadLabel(isTwoPageSpread: Bool) -> String {
        if isTwoPageSpread {
            let start = safePage - (safePage % 2)
            let end = min(start + 1, pageCount - 1)
            if start == end {
                return "Page \(start + 1) of \(pageCount)"
            }
            return "Pages \(start + 1)–\(end + 1) of \(pageCount)"
        }
        return "Page \(safePage + 1) of \(pageCount)"
    }

    var body: some View {
        GeometryReader { geo in
            let isTwoPageSpread = (mode == .reading && geo.size.width > geo.size.height && pageCount > 1)
            ZStack {
                (mode == .presentation ? Color.black : palette.libraryBackground)
                    .ignoresSafeArea()

                ReaderPDFSurface(
                    document: document,
                    assetDirectory: assetDirectory,
                    pageIndex: $currentPage,
                    isTwoPageSpread: isTwoPageSpread,
                    isPresentation: mode == .presentation,
                    backgroundColor: mode == .presentation ? .black : UIColor(palette.libraryBackground),
                    isDarkAppearance: palette.isDark,
                    bridge: pdfViewBridge
                )
                .ignoresSafeArea()

                if !pointerMode {
                    // Tap / link / swipe surface: PDFViews are non-interactive so the overlay
                    // handles link taps (GoTo destinations & URLs), chrome toggle, double-tap
                    // word selection, and horizontal swipes (gated during anchor dragging).
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .gesture(
                            SpatialTapGesture(count: 2)
                                .onEnded { value in
                                    guard mode == .reading else { return }
                                    handleReadingDoubleTap(at: value.location)
                                }
                                .exclusively(before:
                                    SpatialTapGesture(count: 1)
                                        .onEnded { value in
                                            if readerSelection != nil {
                                                clearReaderSelection()
                                            } else if mode == .reading,
                                                      handleReaderPDFLinkTap(at: value.location, isTwoPageSpread: isTwoPageSpread) {
                                                // Link jumped cleanly
                                            } else {
                                                withAnimation(.easeInOut(duration: 0.18)) {
                                                    showChrome.toggle()
                                                }
                                                scheduleAutoHide()
                                            }
                                        }
                                )
                        )
                        .gesture(
                            // While zoomed in, a drag pans the page instead of turning it;
                            // at fit scale the original horizontal page-turn swipe is kept.
                            DragGesture(minimumDistance: 20, coordinateSpace: .local)
                                .onChanged { value in
                                    guard mode == .reading,
                                          readerZoom > 1.001,
                                          !isReaderPinchGestureActive,
                                          !isDraggingSelectionAnchor,
                                          !isAnchorDragGestureActive else { return }
                                    if !isReaderPanning {
                                        isReaderPanning = true
                                        readerPanBase = pdfViewBridge.containerView?.currentPan ?? .zero
                                    }
                                    let proposed = CGSize(
                                        width: readerPanBase.width + value.translation.width,
                                        height: readerPanBase.height + value.translation.height
                                    )
                                    pdfViewBridge.containerView?.setPan(proposed)
                                    refreshReaderSelectionScreenRects()
                                }
                                .onEnded { value in
                                    isReaderPanning = false
                                    guard mode == .reading,
                                          !isDraggingSelectionAnchor,
                                          !isAnchorDragGestureActive,
                                          Date() >= suppressReaderSwipeUntil else { return }
                                    if readerZoom > 1.001 {
                                        refreshReaderSelectionScreenRects()
                                        return
                                    }
                                    let dx = value.translation.width
                                    let dy = value.translation.height
                                    guard abs(dx) > abs(dy) * 1.15 else { return }
                                    let predicted = abs(value.predictedEndTranslation.width)
                                    guard abs(dx) >= 44 || predicted >= 90 else { return }
                                    clearReaderSelection()
                                    if dx < 0 {
                                        goToNextPageOrSpread(isTwoPageSpread: isTwoPageSpread)
                                    } else {
                                        goToPreviousPageOrSpread(isTwoPageSpread: isTwoPageSpread)
                                    }
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture(minimumScaleDelta: 0.01)
                                .updating($isReaderPinchGestureActive) { _, state, _ in
                                    state = true
                                }
                                .onChanged { value in
                                    guard mode == .reading else { return }
                                    isReaderPanning = false
                                    suppressReaderSwipeUntil = Date().addingTimeInterval(0.35)
                                    let target = min(
                                        Self.readerMaxZoom,
                                        max(1, readerZoomBase * value.magnification)
                                    )
                                    readerZoom = target
                                    pdfViewBridge.containerView?.setZoom(target)
                                    refreshReaderSelectionScreenRects()
                                }
                                .onEnded { _ in
                                    guard mode == .reading else { return }
                                    readerZoomBase = readerZoom
                                    if readerZoom <= 1.02 {
                                        readerZoom = 1
                                        readerZoomBase = 1
                                        pdfViewBridge.containerView?.resetZoom()
                                    }
                                    refreshReaderSelectionScreenRects()
                                }
                        )
                }

                if let sel = readerSelection, mode == .reading, !pointerMode {
                    readerSelectionOverlay(sel, containerSize: geo.size)
                        .zIndex(28)
                }

                if pointerMode {
                    GeometryReader { _ in
                        if let location = pointerLocation {
                            Circle()
                                .fill(Color.red.opacity(0.92))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 2))
                                .shadow(color: .red.opacity(0.75), radius: 14)
                                .position(location)
                        }
                    }
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { pointerLocation = $0.location }
                            .onEnded { pointerLocation = $0.location }
                    )
                }

                if let toast = readerToastMessage {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.78), in: Capsule())
                            .padding(.bottom, 92)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(35)
                }

                if showChrome {
                    chrome(isTwoPageSpread: isTwoPageSpread)
                }

                if showOverview {
                    overview(isTwoPageSpread: isTwoPageSpread)
                }

                if showOutline {
                    outlineDrawer(isTwoPageSpread: isTwoPageSpread, containerWidth: geo.size.width)
                }

                // Hardware keyboard left/right arrow navigation even when chrome is auto-hidden
                HStack(spacing: 0) {
                    Button("") { goToPreviousPageOrSpread(isTwoPageSpread: isTwoPageSpread) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Button("") { goToNextPageOrSpread(isTwoPageSpread: isTwoPageSpread) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                }
                .frame(width: 0, height: 0)
                .opacity(0.001)
                .allowsHitTesting(false)
            }
            .coordinateSpace(name: "PagesReaderSpace")
            .onChange(of: isTwoPageSpread) { _, _ in
                clearReaderSelection()
                resetReaderZoom()
            }
            .onChange(of: geo.size) { _, _ in
                if readerSelection != nil {
                    refreshReaderSelectionScreenRects()
                }
            }
        }
        .onAppear {
            scheduleAutoHide()
        }
        .onChange(of: currentPage) { _, _ in
            if isDraggingSelectionAnchor || isAnchorDragGestureActive {
                if let pending = pendingAnchorContinueAfterFlip {
                    pendingAnchorContinueAfterFlip = nil
                    DispatchQueue.main.async {
                        updateAnchorSelectionDrag(isStartHandle: pending.isStart, toContainerPoint: pending.point)
                    }
                }
            } else {
                clearReaderSelection()
                resetReaderZoom()
            }
            if showChrome {
                scheduleAutoHide()
            }
        }
        .onChange(of: pointerMode) { _, active in
            if active { clearReaderSelection() }
        }
        .onChange(of: isAnchorDragGestureActive) { _, active in
            if !active {
                resetAnchorDragLock()
            }
        }
        .sheet(item: $lookupDictionaryTerm) { item in
            PDFDictionaryLookupSheet(term: item.term)
        }
        .onDisappear {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            ReaderSpeechHelper.stop()
            resetAnchorDragLock()
        }
    }

    // MARK: - Chrome

    private func chrome(isTwoPageSpread: Bool) -> some View {
        VStack {
            HStack(spacing: 10) {
                chromeButton("xmark", help: "Close") { onClose() }

                Text(mode == .presentation ? "Presentation" : "Reading Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mode == .presentation ? Color.white.opacity(0.85) : palette.secondaryText)

                Spacer()

                Text(spreadLabel(isTwoPageSpread: isTwoPageSpread))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(mode == .presentation ? .white : palette.primaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                chromeIconButton(active: pointerMode, help: "Laser Pointer") {
                    pointerMode.toggle()
                    if !pointerMode { pointerLocation = nil }
                } icon: {
                    ToolbarVectorIcon.pointer
                        .scaleEffect(0.85)
                }

                if mode == .reading && readerZoom > 1.001 {
                    chromeButton("arrow.up.left.and.arrow.down.right", help: "Reset Zoom") {
                        resetReaderZoom()
                    }
                }

                if mode == .reading && hasPDFPages {
                    chromeButton("list.bullet.indent", help: "Table of Contents") { openOutline() }
                }

                chromeButton("square.grid.2x2", help: "Page Overview") { showOverview = true }

                chromeButton("pencil.tip.crop.circle", help: "Show / Hide Annotation Tools") { onAnnotate() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            Spacer()

            HStack(spacing: 14) {
                chromeButton("backward.end.fill", help: "First Page") { goTo(0) }
                chromeButton("chevron.left", help: isTwoPageSpread ? "Previous Spread" : "Previous Page") {
                    goToPreviousPageOrSpread(isTwoPageSpread: isTwoPageSpread)
                }
                chromeButton("chevron.right", help: isTwoPageSpread ? "Next Spread" : "Next Page") {
                    goToNextPageOrSpread(isTwoPageSpread: isTwoPageSpread)
                }
                chromeButton("forward.end.fill", help: "Last Page") {
                    if isTwoPageSpread {
                        let lastSpread = (pageCount - 1) - ((pageCount - 1) % 2)
                        goTo(lastSpread)
                    } else {
                        goTo(pageCount - 1)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 22)
        }
        .transition(.opacity)
        .zIndex(20)
    }

    private func chromeButton(
        _ symbol: String,
        active: Bool = false,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        chromeIconButton(active: active, help: help ?? symbol, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
        }
    }

    private func chromeIconButton<Icon: View>(
        active: Bool = false,
        help: String,
        action: @escaping () -> Void,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        Button {
            action()
            scheduleAutoHide()
        } label: {
            icon()
                .foregroundStyle(active ? Color.white : palette.pillIcon)
                .frame(width: 36, height: 36)
                .background(active ? palette.accentBlue : palette.pillBackground, in: Circle())
                .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - Overview

    private func overview(isTwoPageSpread: Bool) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { showOverview = false }

            VStack(spacing: 12) {
                HStack {
                    Text("Pages")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    chromeButton("xmark") { showOverview = false }
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 14)], spacing: 14) {
                        ForEach(0..<pageCount, id: \.self) { idx in
                            let spreadStart = safePage - (safePage % 2)
                            let isCurrent = isTwoPageSpread ? (idx == spreadStart || idx == spreadStart + 1) : (idx == safePage)
                            Button {
                                currentPage = isTwoPageSpread ? (idx - (idx % 2)) : idx
                                showOverview = false
                                scheduleAutoHide()
                            } label: {
                                VStack(spacing: 6) {
                                    ReaderOverviewThumbnailCell(
                                        document: document,
                                        assetDirectory: assetDirectory,
                                        pageIndex: idx,
                                        fallbackColor: palette.cardBackground
                                    )
                                    .frame(height: 118)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(isCurrent ? palette.accentBlue : palette.pillBorder,
                                                    lineWidth: isCurrent ? 2 : 1)
                                    )

                                    Text("\(idx + 1)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.primaryText)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                }
                .background(palette.pillBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .frame(maxWidth: 660, maxHeight: 540)
            }
            .padding(24)
        }
        .transition(.opacity)
        .zIndex(30)
    }

    // MARK: - PDF Table of Contents (Outline Drawer)

    private var hasPDFPages: Bool {
        document.pages.contains { $0.pdfAssetFilename?.isEmpty == false }
    }

    private func openOutline() {
        if !outlineBuilt {
            outlineBuilt = true
            outlineNodes = buildReaderOutline()
        }
        withAnimation(.easeInOut(duration: 0.18)) {
            showOutline = true
        }
    }

    /// Reads each source PDF's embedded outline (`PDFOutline`) and maps every
    /// destination PDF page back to the note's page index, so tapping an entry
    /// jumps straight to that page. Notes built from several PDFs are grouped.
    private func buildReaderOutline() -> [ReaderOutlineNode] {
        var orderedFilenames: [String] = []
        var seenFilenames = Set<String>()
        for page in document.pages {
            guard let name = page.pdfAssetFilename, !name.isEmpty else { continue }
            if seenFilenames.insert(name).inserted { orderedFilenames.append(name) }
        }
        guard !orderedFilenames.isEmpty else { return [] }

        var perFile: [(name: String, display: String, nodes: [ReaderOutlineNode])] = []

        for (fileIdx, filename) in orderedFilenames.enumerated() {
            guard let pdfDoc = PagesReaderPDFCache.sourcePDF(forFilename: filename, assetDirectory: assetDirectory),
                  let root = pdfDoc.outlineRoot,
                  root.numberOfChildren > 0 else { continue }

            let filePageOffsets = document.pages.enumerated()
                .filter { $0.element.pdfAssetFilename == filename }
                .map { $0.offset }
            let firstFilePage = filePageOffsets.first

            func veritasIndex(forPDFIndex pdfIdx: Int) -> Int? {
                if let exact = document.pages.firstIndex(where: {
                    $0.pdfAssetFilename == filename && $0.pdfPageIndex == pdfIdx
                }) {
                    return exact
                }
                // Fallback for notes whose pages were trimmed/reordered: walk the
                // file's contiguous page run sequentially when it still lines up.
                if let first = firstFilePage {
                    let seq = first + pdfIdx
                    if seq >= 0, seq < document.pages.count,
                       document.pages[seq].pdfAssetFilename == filename {
                        return seq
                    }
                }
                return nil
            }

            func pdfPageIndex(for outline: PDFOutline) -> Int? {
                let destination = outline.destination
                    ?? (outline.action as? PDFActionGoTo)?.destination
                guard let destPage = destination?.page else { return nil }
                let idx = pdfDoc.index(for: destPage)
                return idx == NSNotFound ? nil : idx
            }

            var budget = 1500

            func makeNode(from outline: PDFOutline, path: String) -> ReaderOutlineNode? {
                guard budget > 0 else { return nil }
                budget -= 1

                let label = (outline.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let mapped = pdfPageIndex(for: outline).flatMap { veritasIndex(forPDFIndex: $0) }

                var children: [ReaderOutlineNode] = []
                let childCount = outline.numberOfChildren
                if childCount > 0 {
                    for i in 0..<childCount {
                        guard budget > 0, let child = outline.child(at: i),
                              let childNode = makeNode(from: child, path: "\(path).\(i)") else { continue }
                        children.append(childNode)
                    }
                }

                if label.isEmpty && mapped == nil && children.isEmpty { return nil }
                return ReaderOutlineNode(
                    id: path,
                    title: label,
                    pageIndex: mapped,
                    children: children
                )
            }

            var nodes: [ReaderOutlineNode] = []
            let rootCount = root.numberOfChildren
            for i in 0..<rootCount {
                guard budget > 0, let child = root.child(at: i),
                      let node = makeNode(from: child, path: "\(fileIdx).\(i)") else { continue }
                nodes.append(node)
            }
            guard !nodes.isEmpty else { continue }

            let displayName = document.pages.first(where: { $0.pdfAssetFilename == filename })?
                .pdfDisplayName?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            perFile.append((name: filename, display: (displayName?.isEmpty == false ? displayName! : filename), nodes: nodes))
        }

        if perFile.count > 1 {
            return perFile.map { file in
                ReaderOutlineNode(id: "file-\(file.name)", title: file.display, pageIndex: nil, children: file.nodes)
            }
        }
        return perFile.first?.nodes ?? []
    }

    @ViewBuilder
    private func outlineDrawer(isTwoPageSpread: Bool, containerWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.indent")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                    Text("Contents")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Spacer(minLength: 8)
                    chromeButton("xmark") { showOutline = false }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

                Divider().opacity(0.35)

                if outlineNodes.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "list.bullet.indent")
                            .font(.system(size: 30))
                            .foregroundStyle(palette.secondaryText)
                        Text("No table of contents")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("This PDF doesn't include an embedded outline.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 44)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(outlineNodes) { node in
                                ReaderOutlineRow(
                                    node: node,
                                    palette: palette,
                                    depth: 0,
                                    initiallyExpanded: true
                                ) { pageIndex in
                                    showOutline = false
                                    clearReaderSelection()
                                    goTo(pageIndex)
                                    showReaderToast("Page \(pageIndex + 1)")
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .frame(width: min(360, max(240, containerWidth * 0.86)))
            .frame(maxHeight: 620)
            .background(palette.pillBackground)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(palette.pillBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 16, y: 6)

            Spacer(minLength: 0)
        }
        .padding(.leading, isTwoPageSpread ? 26 : 18)
        .padding(.vertical, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showOutline = false }
        )
        .transition(.opacity)
        .zIndex(32)
    }

    // MARK: - Zoom Helpers

    private func resetReaderZoom() {
        readerZoom = 1
        readerZoomBase = 1
        readerPanBase = .zero
        isReaderPanning = false
        pdfViewBridge.containerView?.resetZoom()
    }

    // MARK: - Navigation & Chrome Behavior

    private func goTo(_ index: Int) {
        currentPage = max(0, min(index, pageCount - 1))
    }

    private func goToNextPageOrSpread(isTwoPageSpread: Bool) {
        if isTwoPageSpread {
            let spreadStart = safePage - (safePage % 2)
            let nextSpread = spreadStart + 2
            guard nextSpread < pageCount else { return }
            goTo(nextSpread)
        } else {
            goTo(safePage + 1)
        }
    }

    private func goToPreviousPageOrSpread(isTwoPageSpread: Bool) {
        if isTwoPageSpread {
            let spreadStart = safePage - (safePage % 2)
            if spreadStart - 2 >= 0 {
                goTo(spreadStart - 2)
            } else if safePage > 0 {
                goTo(0)
            }
        } else {
            goTo(safePage - 1)
        }
    }

    private func scheduleAutoHide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        showChrome = true
        guard !pointerMode else { return }
        let item = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.25)) {
                showChrome = false
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private func handleReaderPDFLinkTap(at containerPoint: CGPoint, isTwoPageSpread: Bool) -> Bool {
        guard let containerView = pdfViewBridge.containerView,
              let hit = pdfViewBridge.hitTest(containerPoint: containerPoint) else {
            return false
        }
        let pdfView = hit.pdfView
        let pdfPage = hit.pdfPage
        let pageIdx = hit.pageIndex
        guard pageIdx >= 0, pageIdx < document.pages.count else { return false }

        let ptInPDFView = containerView.convert(containerPoint, to: pdfView)
        guard pdfView.page(for: ptInPDFView, nearest: false) != nil else { return false }
        let pdfPt = pdfView.convert(ptInPDFView, to: pdfPage)

        let annotations = pdfPage.annotations
        for ann in annotations.reversed() {
            let annType = (ann.type ?? "").lowercased()
            let isLink = (annType == "link") || (ann.action != nil) || (ann.url != nil) || (ann.destination != nil)
            guard isLink else { continue }
            guard ann.bounds.insetBy(dx: -10, dy: -10).contains(pdfPt) else { continue }

            // 1. Internal GoTo destination (TOC / Chapter / Index / Page links)
            if let dest = (ann.action as? PDFActionGoTo)?.destination ?? ann.destination,
               let targetPDFPage = dest.page,
               let pdfDoc = pdfView.document {
                let targetPDFIdx = pdfDoc.index(for: targetPDFPage)
                if targetPDFIdx != NSNotFound {
                    let filename = document.pages[pageIdx].pdfAssetFilename
                    let targetVeritasIdx: Int? = {
                        if let filename,
                           let matched = document.pages.firstIndex(where: {
                               $0.pdfAssetFilename == filename && $0.pdfPageIndex == targetPDFIdx
                           }) {
                            return matched
                        }
                        if targetPDFIdx >= 0, targetPDFIdx < document.pages.count {
                            return targetPDFIdx
                        }
                        return nil
                    }()
                    if let targetVeritasIdx {
                        clearReaderSelection()
                        goTo(targetVeritasIdx)
                        showReaderToast("Page \(targetVeritasIdx + 1)")
                        return true
                    }
                }
            }

            // 2. Named navigation actions (Next/Prev/First/Last Page)
            if let named = ann.action as? PDFActionNamed {
                switch named.name {
                case .nextPage:
                    clearReaderSelection()
                    goToNextPageOrSpread(isTwoPageSpread: isTwoPageSpread)
                    return true
                case .previousPage:
                    clearReaderSelection()
                    goToPreviousPageOrSpread(isTwoPageSpread: isTwoPageSpread)
                    return true
                case .firstPage:
                    clearReaderSelection()
                    goTo(0)
                    showReaderToast("Page 1")
                    return true
                case .lastPage:
                    clearReaderSelection()
                    goTo(pageCount - 1)
                    showReaderToast("Page \(pageCount)")
                    return true
                default:
                    break
                }
            }

            // 3. Web / External URL links
            if let url = (ann.action as? PDFActionURL)?.url ?? ann.url {
                UIApplication.shared.open(url)
                return true
            }
        }
        return false
    }

    // MARK: - Book Reading Mode Text Selection & Draggable Anchors

    private func resetAnchorDragLock() {
        isDraggingSelectionAnchor = false
        readerHandleDragBasePoint = nil
        pendingAnchorContinueAfterFlip = nil
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
    }

    private func clearReaderSelection() {
        readerSelection = nil
        selectionScope = .word
        resetAnchorDragLock()
    }

    private func showReaderToast(_ msg: String) {
        readerToastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            readerToastMessage = msg
        }
        readerToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                readerToastMessage = nil
            }
        }
    }

    private func pageCanvasRect(for pageIndex: Int) -> RectD {
        var y = 0.0
        for i in 0..<pageIndex {
            guard i < document.pages.count else { break }
            y += document.pages[i].height + VeritasPageLayout.gap
        }
        let p = (pageIndex >= 0 && pageIndex < document.pages.count) ? document.pages[pageIndex] : VeritasPage(index: pageIndex)
        return RectD(x: 0, y: y, width: p.width, height: p.height)
    }

    private func canvasRect(for pdfBounds: CGRect, on pdfPage: PDFPage, pageCanvasRect pRect: RectD) -> RectD {
        let cropBounds = pdfPage.bounds(for: .cropBox)
        let cropTx = pdfPage.transform(for: .cropBox)
        let upBounds = cropBounds.applying(cropTx)
        let upRect = pdfBounds.applying(cropTx)
        let w = max(1.0, Double(upBounds.width))
        let h = max(1.0, Double(upBounds.height))
        let rx = max(0.0, min(1.0, Double(upRect.minX - upBounds.minX) / w))
        let ry = max(0.0, min(1.0, 1.0 - Double(upRect.maxY - upBounds.minY) / h))
        let rw = max(0.008, min(1.0 - rx, Double(upRect.width) / w))
        let rh = max(0.008, min(1.0 - ry, Double(upRect.height) / h))
        return RectD(
            x: pRect.x + rx * pRect.width,
            y: pRect.y + ry * pRect.height,
            width: rw * pRect.width,
            height: rh * pRect.height
        )
    }

    private func canvasPoint(fromPDFPoint pagePt: CGPoint, on pdfPage: PDFPage, pageCanvasRect pRect: RectD) -> Vec2 {
        let cropBounds = pdfPage.bounds(for: .cropBox)
        let cropTx = pdfPage.transform(for: .cropBox)
        let upBounds = cropBounds.applying(cropTx)
        let upPt = pagePt.applying(cropTx)
        let nx = max(0.0, min(1.0, Double(upPt.x - upBounds.minX) / max(1.0, Double(upBounds.width))))
        let ny = max(0.0, min(1.0, 1.0 - Double(upPt.y - upBounds.minY) / max(1.0, Double(upBounds.height))))
        return Vec2(pRect.x + nx * pRect.width, pRect.y + ny * pRect.height)
    }

    private func pdfPoint(fromContainerPoint ptInContainer: CGPoint, pdfView: PDFView, pdfPage: PDFPage, container: UIView) -> CGPoint {
        let ptInPDFView = container.convert(ptInContainer, to: pdfView)
        let raw = pdfView.convert(ptInPDFView, to: pdfPage)
        let crop = pdfPage.bounds(for: .cropBox)
        return CGPoint(
            x: max(crop.minX, min(crop.maxX, raw.x)),
            y: max(crop.minY, min(crop.maxY, raw.y))
        )
    }

    private func pdfRect(for cRect: RectD, pageCanvasRect pRect: RectD, on pdfPage: PDFPage) -> CGRect {
        let cropBounds = pdfPage.bounds(for: .cropBox)
        let cropTx = pdfPage.transform(for: .cropBox)
        let upBounds = cropBounds.applying(cropTx)
        let nx = max(0.0, min(1.0, (cRect.x - pRect.x) / max(1.0, pRect.width)))
        let ny = max(0.0, min(1.0, (cRect.y - pRect.y) / max(1.0, pRect.height)))
        let nw = max(0.002, min(1.0 - nx, cRect.width / max(1.0, pRect.width)))
        let nh = max(0.002, min(1.0 - ny, cRect.height / max(1.0, pRect.height)))
        let upRect = CGRect(
            x: upBounds.minX + nx * upBounds.width,
            y: upBounds.minY + (1.0 - ny - nh) * upBounds.height,
            width: nw * upBounds.width,
            height: nh * upBounds.height
        )
        return upRect.applying(cropTx.inverted())
    }

    private func lineCanvasRects(for selection: PDFSelection, on pdfPage: PDFPage, pageCanvasRect pRect: RectD) -> [RectD] {
        let lineSels = selection.selectionsByLine()
        let raw: [RectD] = (lineSels.isEmpty ? [selection] : lineSels).compactMap { sub in
            let b = sub.bounds(for: pdfPage)
            guard !b.isNull, !b.isEmpty, b.width > 0.2, b.height > 0.2 else { return nil }
            return canvasRect(for: b, on: pdfPage, pageCanvasRect: pRect)
        }
        if raw.isEmpty {
            let b = selection.bounds(for: pdfPage)
            guard !b.isNull, !b.isEmpty else { return [] }
            return [canvasRect(for: b, on: pdfPage, pageCanvasRect: pRect)]
        }
        return raw
    }

    private func screenRects(for selection: PDFSelection, on pdfPage: PDFPage, in pdfView: PDFView, container: UIView) -> [CGRect] {
        let lineSels = selection.selectionsByLine()
        let raw: [CGRect] = (lineSels.isEmpty ? [selection] : lineSels).compactMap { sub in
            let b = sub.bounds(for: pdfPage)
            guard !b.isNull, !b.isEmpty, b.width > 0.2, b.height > 0.2 else { return nil }
            let inPDFView = pdfView.convert(b, from: pdfPage)
            let inContainer = pdfView.convert(inPDFView, to: container)
            return inContainer.isNull || inContainer.isEmpty ? nil : inContainer
        }
        return raw.sorted { (abs($0.minY - $1.minY) > 3) ? ($0.minY < $1.minY) : ($0.minX < $1.minX) }
    }

    private func textBoxLayoutEngine(for box: NoteTextBox) -> (storage: NSTextStorage, layout: NSLayoutManager, container: NSTextContainer) {
        let baseFont = UIFont(name: box.fontFamily, size: CGFloat(box.fontSize))
            ?? UIFont.systemFont(ofSize: CGFloat(box.fontSize))
        var traits: UIFontDescriptor.SymbolicTraits = []
        if box.isBold { traits.insert(.traitBold) }
        if box.isItalic { traits.insert(.traitItalic) }
        let finalFont = baseFont.fontDescriptor.withSymbolicTraits(traits).map {
            UIFont(descriptor: $0, size: CGFloat(box.fontSize))
        } ?? baseFont
        let para = NSMutableParagraphStyle()
        switch box.textAlignmentRaw {
        case 1: para.alignment = .center
        case 2: para.alignment = .right
        default: para.alignment = box.isRTL ? .right : .left
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: finalFont,
            .paragraphStyle: para
        ]
        if box.isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        let storage = NSTextStorage(attributedString: NSAttributedString(string: box.text, attributes: attrs))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(20.0, box.rect.width), height: max(20.0, box.rect.height + 200)))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return (storage, layout, container)
    }

    private func textBoxScreenRects(
        for box: NoteTextBox,
        charRange: NSRange,
        pageCanvasRect pRect: RectD,
        pdfPage: PDFPage,
        pdfView: PDFView,
        containerView: UIView
    ) -> (screenRects: [CGRect], canvasRect: RectD) {
        let engine = textBoxLayoutEngine(for: box)
        let nsLen = (box.text as NSString).length
        let lo = max(0, min(charRange.location, nsLen))
        let hi = max(lo, min(NSMaxRange(charRange), nsLen))
        guard hi > lo else {
            let boxPDFRect = pdfRect(for: box.rect, pageCanvasRect: pRect, on: pdfPage)
            let inView = pdfView.convert(boxPDFRect, from: pdfPage)
            let inCont = pdfView.convert(inView, to: containerView)
            return ([inCont], box.rect)
        }
        let glyphRange = engine.layout.glyphRange(forCharacterRange: NSRange(location: lo, length: hi - lo), actualCharacterRange: nil)
        var lineRects: [CGRect] = []
        engine.layout.enumerateEnclosingRects(
            forGlyphRange: glyphRange,
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
            in: engine.container
        ) { rect, _ in
            if rect.width > 0.5 && rect.height > 0.5 {
                lineRects.append(rect)
            }
        }
        if lineRects.isEmpty {
            let boxPDFRect = pdfRect(for: box.rect, pageCanvasRect: pRect, on: pdfPage)
            let inView = pdfView.convert(boxPDFRect, from: pdfPage)
            let inCont = pdfView.convert(inView, to: containerView)
            return ([inCont], box.rect)
        }
        var screenOut: [CGRect] = []
        var unionCanvas = RectD(x: 0, y: 0, width: 0, height: 0)
        for (i, lr) in lineRects.enumerated() {
            let cRect = RectD(
                x: box.rect.x + Double(lr.minX),
                y: box.rect.y + Double(lr.minY),
                width: Double(lr.width),
                height: Double(lr.height)
            )
            unionCanvas = (i == 0) ? cRect : unionCanvas.union(cRect)
            let pR = pdfRect(for: cRect, pageCanvasRect: pRect, on: pdfPage)
            let inView = pdfView.convert(pR, from: pdfPage)
            let inCont = pdfView.convert(inView, to: containerView)
            screenOut.append(inCont)
        }
        let sorted = screenOut.sorted { (abs($0.minY - $1.minY) > 3) ? ($0.minY < $1.minY) : ($0.minX < $1.minX) }
        return (sorted, unionCanvas)
    }

    private func handleReadingDoubleTap(at location: CGPoint) {
        guard let containerView = pdfViewBridge.containerView,
              let hit = pdfViewBridge.hitTest(containerPoint: location) else {
            clearReaderSelection()
            return
        }
        let pdfView = hit.pdfView
        let hitPage = hit.pdfPage
        let pageIdx = hit.pageIndex
        guard pageIdx >= 0, pageIdx < document.pages.count else {
            clearReaderSelection()
            return
        }

        let pRect = pageCanvasRect(for: pageIdx)
        let ptInPDFView = containerView.convert(location, to: pdfView)
        guard pdfView.page(for: ptInPDFView, nearest: false) != nil else {
            clearReaderSelection()
            return
        }
        let pagePt = pdfView.convert(ptInPDFView, to: hitPage)
        let canvasPt = canvasPoint(fromPDFPoint: pagePt, on: hitPage, pageCanvasRect: pRect)

        let hitTextBox = document.textBoxes.last { box in
            let matchesPage = (box.pageIndex == pageIdx) || pRect.intersects(box.rect)
            return matchesPage
                && !box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && box.rect.insetBy(dx: -4, dy: -4).contains(canvasPt)
        }

        if let box = hitTextBox {
            let ns = box.text as NSString
            let engine = textBoxLayoutEngine(for: box)
            let localBoxPt = CGPoint(
                x: max(0, min(box.rect.width, canvasPt.x - box.rect.x)),
                y: max(0, min(box.rect.height, canvasPt.y - box.rect.y))
            )
            let tappedIdx = max(0, min(max(0, ns.length - 1), engine.layout.characterIndex(for: localBoxPt, in: engine.container, fractionOfDistanceBetweenInsertionPoints: nil)))

            var wordRange = NSRange(location: tappedIdx, length: min(1, max(0, ns.length - tappedIdx)))
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { _, subRange, _, stop in
                if NSLocationInRange(tappedIdx, subRange) || tappedIdx == NSMaxRange(subRange) {
                    wordRange = subRange
                    stop.pointee = true
                }
            }
            let wordText = PDFAndExportManager.cleanExtractedExcerptText(ns.substring(with: wordRange))
            let wordGeom = textBoxScreenRects(
                for: box,
                charRange: wordRange,
                pageCanvasRect: pRect,
                pdfPage: hitPage,
                pdfView: pdfView,
                containerView: containerView
            )

            var lineRange = ns.lineRange(for: wordRange)
            if lineRange.length == 0 { lineRange = wordRange }
            let lineTextRaw = PDFAndExportManager.cleanExtractedExcerptText(ns.substring(with: lineRange))
            let lineGeom = textBoxScreenRects(
                for: box,
                charRange: lineRange,
                pageCanvasRect: pRect,
                pdfPage: hitPage,
                pdfView: pdfView,
                containerView: containerView
            )
            let hasLine = !lineTextRaw.isEmpty && lineTextRaw != wordText

            let cleanBoxText = PDFAndExportManager.cleanExtractedExcerptText(box.text)
            let boxPDFRect = pdfRect(for: box.rect, pageCanvasRect: pRect, on: hitPage)
            let boxInView = pdfView.convert(boxPDFRect, from: hitPage)
            let boxScreenRect = pdfView.convert(boxInView, to: containerView)
            let boxDiffers = cleanBoxText != wordText && cleanBoxText != (hasLine ? lineTextRaw : "")

            readerSelection = ReaderTextSelection(
                pageIndex: pageIdx,
                selectedTextBoxIDs: [box.id],
                wordText: wordText.isEmpty ? cleanBoxText : wordText,
                wordScreenRects: wordGeom.screenRects,
                wordCanvasRect: wordGeom.canvasRect,
                lineText: hasLine ? lineTextRaw : nil,
                lineScreenRects: hasLine ? lineGeom.screenRects : nil,
                lineCanvasRect: hasLine ? lineGeom.canvasRect : nil,
                paragraphText: boxDiffers ? cleanBoxText : nil,
                paragraphScreenRects: boxDiffers ? [boxScreenRect] : nil,
                paragraphCanvasRect: boxDiffers ? box.rect : nil,
                paragraphLabel: "Box",
                pdfStartPoint: nil,
                pdfEndPoint: nil,
                textBoxID: box.id,
                textBoxStartOffset: wordRange.location,
                textBoxEndOffset: NSMaxRange(wordRange)
            )
            selectionScope = .word
            return
        }

        // 2. PDF word selection on double-tap
        var wordSel: PDFSelection? = nil
        var chosenProbe = pagePt
        let probes: [CGPoint] = [
            .zero,
            CGPoint(x: -5, y: 0), CGPoint(x: 5, y: 0),
            CGPoint(x: 0, y: -5), CGPoint(x: 0, y: 5)
        ]
        for off in probes {
            let probe = CGPoint(x: pagePt.x + off.x, y: pagePt.y + off.y)
            if let s = hitPage.selectionForWord(at: probe),
               let raw = s.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                wordSel = s
                chosenProbe = probe
                break
            }
        }
        if wordSel == nil,
           let boxSel = hitPage.selection(for: CGRect(x: pagePt.x - 8, y: pagePt.y - 6, width: 16, height: 12)),
           let raw = boxSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            wordSel = boxSel
        }

        guard let wSel = wordSel,
              let rawW = wSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawW.isEmpty else {
            clearReaderSelection()
            return
        }

        let cleanedWord = PDFAndExportManager.cleanExtractedExcerptText(rawW)
        let wBounds = wSel.bounds(for: hitPage)
        let wScreenRects = screenRects(for: wSel, on: hitPage, in: pdfView, container: containerView)
        guard !wScreenRects.isEmpty else {
            clearReaderSelection()
            return
        }
        let wCanvas = canvasRect(for: wBounds, on: hitPage, pageCanvasRect: pRect)

        var lineText: String? = nil
        var lineRects: [CGRect]? = nil
        var lineCanvasRect: RectD? = nil
        let lineSel = hitPage.selectionForLine(at: chosenProbe)
        if let lSel = lineSel, let rawL = lSel.string {
            let cleanedL = PDFAndExportManager.cleanExtractedExcerptText(rawL)
            let sRects = screenRects(for: lSel, on: hitPage, in: pdfView, container: containerView)
            if !cleanedL.isEmpty && !sRects.isEmpty && cleanedL != cleanedWord {
                lineText = cleanedL
                lineRects = sRects
                lineCanvasRect = canvasRect(for: lSel.bounds(for: hitPage), on: hitPage, pageCanvasRect: pRect)
            }
        }

        var paraText: String? = nil
        var paraRects: [CGRect]? = nil
        var paraCanvasRect: RectD? = nil
        var paraLineCanvasRects: [RectD]? = nil
        if let baseLine = lineSel {
            let baseBounds = baseLine.bounds(for: hitPage)
            let lineH = max(8.0, baseBounds.height)
            var unionBounds = baseBounds
            let stepY = lineH * 1.15
            var upperY = baseBounds.midY + stepY
            for _ in 0..<8 {
                let probePt = CGPoint(x: chosenProbe.x, y: upperY)
                guard let adj = hitPage.selectionForLine(at: probePt),
                      let adjStr = adj.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !adjStr.isEmpty else { break }
                let adjB = adj.bounds(for: hitPage)
                guard !adjB.isNull, !adjB.isEmpty, abs(adjB.minY - unionBounds.maxY) < lineH * 1.45 else { break }
                unionBounds = unionBounds.union(adjB)
                upperY = adjB.midY + stepY
            }
            var lowerY = baseBounds.midY - stepY
            for _ in 0..<8 {
                let probePt = CGPoint(x: chosenProbe.x, y: lowerY)
                guard let adj = hitPage.selectionForLine(at: probePt),
                      let adjStr = adj.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !adjStr.isEmpty else { break }
                let adjB = adj.bounds(for: hitPage)
                guard !adjB.isNull, !adjB.isEmpty, abs(unionBounds.minY - adjB.maxY) < lineH * 1.45 else { break }
                unionBounds = unionBounds.union(adjB)
                lowerY = adjB.midY - stepY
            }
            if let pSel = hitPage.selection(for: unionBounds.insetBy(dx: -2, dy: -1)),
               let rawP = pSel.string {
                let cleanedP = PDFAndExportManager.cleanExtractedExcerptText(rawP)
                let pRects = screenRects(for: pSel, on: hitPage, in: pdfView, container: containerView)
                if !cleanedP.isEmpty && !pRects.isEmpty && cleanedP != (lineText ?? cleanedWord) {
                    paraText = cleanedP
                    paraRects = pRects
                    paraCanvasRect = canvasRect(for: pSel.bounds(for: hitPage), on: hitPage, pageCanvasRect: pRect)
                    paraLineCanvasRects = lineCanvasRects(for: pSel, on: hitPage, pageCanvasRect: pRect)
                }
            }
        }

        guard let firstRect = wScreenRects.first, let lastRect = wScreenRects.last else {
            clearReaderSelection()
            return
        }
        let startEdgeScreen = CGPoint(x: firstRect.minX + 2, y: firstRect.midY)
        let endEdgeScreen = CGPoint(x: lastRect.maxX - 2, y: lastRect.midY)
        let startPDFPt = pdfPoint(fromContainerPoint: startEdgeScreen, pdfView: pdfView, pdfPage: hitPage, container: containerView)
        let endPDFPt = pdfPoint(fromContainerPoint: endEdgeScreen, pdfView: pdfView, pdfPage: hitPage, container: containerView)

        readerSelection = ReaderTextSelection(
            pageIndex: pageIdx,
            selectedTextBoxIDs: [],
            wordText: cleanedWord,
            wordScreenRects: wScreenRects,
            wordCanvasRect: wCanvas,
            lineText: lineText,
            lineScreenRects: lineRects,
            lineCanvasRect: lineCanvasRect,
            paragraphText: paraText,
            paragraphScreenRects: paraRects,
            paragraphCanvasRect: paraCanvasRect,
            paragraphLineCanvasRects: paraLineCanvasRects,
            paragraphLabel: "Paragraph",
            pdfStartPoint: startPDFPt,
            pdfEndPoint: endPDFPt,
            endPageIndex: pageIdx,
            pdfEndPageIndex: pageIdx,
            textBoxID: nil,
            textBoxStartOffset: nil,
            textBoxEndOffset: nil
        )
        selectionScope = .word
    }

    private func readerPDFPage(at pageIndex: Int) -> PDFPage? {
        if let target = pdfViewBridge.target(forPageIndex: pageIndex) {
            return target.pdfPage
        }
        guard pageIndex >= 0, pageIndex < document.pages.count else { return nil }
        let page = document.pages[pageIndex]
        if let pdfName = page.pdfAssetFilename,
           let pdfIdx = page.pdfPageIndex,
           let sourcePDF = PagesReaderPDFCache.sourcePDF(forFilename: pdfName, assetDirectory: assetDirectory) {
            return sourcePDF.page(at: pdfIdx)
        }
        if let nativePDF = PagesReaderPDFCache.nativeSinglePagePDF(
            docID: document.id,
            pageIndex: pageIndex,
            modifiedAt: document.modifiedAt,
            document: document,
            assetDirectory: assetDirectory,
            contentMatchesTheme: true
        ) {
            return nativePDF.page(at: 0)
        }
        return nil
    }

    private func topBottomPDFPoints(on pdfPage: PDFPage) -> (topLeft: CGPoint, bottomRight: CGPoint) {
        let crop = pdfPage.bounds(for: .cropBox)
        let tx = pdfPage.transform(for: .cropBox)
        let up = crop.applying(tx)
        let inv = tx.inverted()
        let tl = CGPoint(x: up.minX + 1, y: up.maxY - 1).applying(inv)
        let br = CGPoint(x: up.maxX - 1, y: up.minY + 1).applying(inv)
        return (tl, br)
    }

    private func updateAnchorSelectionDrag(isStartHandle: Bool, toContainerPoint pt: CGPoint) {
        guard var sel = readerSelection,
              let containerView = pdfViewBridge.containerView else { return }

        if let boxID = sel.textBoxID,
           let box = document.textBoxes.first(where: { $0.id == boxID }),
           let target = pdfViewBridge.target(forPageIndex: sel.pageIndex) {
            let pdfView = target.pdfView
            let pdfPage = target.pdfPage
            let pRect = pageCanvasRect(for: sel.pageIndex)
            let ns = box.text as NSString
            guard ns.length > 0 else { return }
            let pdfPt = pdfPoint(fromContainerPoint: pt, pdfView: pdfView, pdfPage: pdfPage, container: containerView)
            let canvasPt = canvasPoint(fromPDFPoint: pdfPt, on: pdfPage, pageCanvasRect: pRect)
            let localBoxPt = CGPoint(
                x: max(0, min(box.rect.width, canvasPt.x - box.rect.x)),
                y: max(0, min(box.rect.height, canvasPt.y - box.rect.y))
            )
            let engine = textBoxLayoutEngine(for: box)
            let newOffset = max(0, min(ns.length, engine.layout.characterIndex(for: localBoxPt, in: engine.container, fractionOfDistanceBetweenInsertionPoints: nil)))
            var startOff = sel.textBoxStartOffset ?? 0
            var endOff = sel.textBoxEndOffset ?? ns.length
            if isStartHandle {
                startOff = newOffset
            } else {
                endOff = newOffset
            }
            let lo = min(startOff, endOff)
            let hi = max(startOff, endOff)
            let finalHi = max(lo + 1, hi)
            let clampedHi = min(ns.length, finalHi)
            let clampedLo = min(lo, max(0, clampedHi - 1))
            let rng = NSRange(location: clampedLo, length: clampedHi - clampedLo)
            let sub = PDFAndExportManager.cleanExtractedExcerptText(ns.substring(with: rng))
            let geom = textBoxScreenRects(
                for: box,
                charRange: rng,
                pageCanvasRect: pRect,
                pdfPage: pdfPage,
                pdfView: pdfView,
                containerView: containerView
            )
            sel.textBoxStartOffset = startOff
            sel.textBoxEndOffset = endOff
            sel.customText = sub.isEmpty ? sel.text(for: selectionScope) : sub
            sel.customScreenRects = geom.screenRects
            sel.customCanvasRect = geom.canvasRect
            readerSelection = sel
            return
        }

        // Cross-page PDF edge page turns (Pages modes only; Infinite Canvas stays single-page).
        let containerSize = containerView.bounds.size
        let isSpread = containerView.isTwoPageSpread
        let canCrossPages = (document.layoutMode != .whiteboard && pageCount > 1)
        if canCrossPages {
            let maxDisplayed = isSpread ? max(containerView.displayedLeftIndex, containerView.displayedRightIndex) : containerView.displayedLeftIndex
            let minDisplayed = max(0, containerView.displayedLeftIndex)
            let now = Date()
            if !isStartHandle {
                if pt.y >= containerSize.height - 46 && maxDisplayed < pageCount - 1 && now.timeIntervalSince(lastAnchorFlipAt) >= 0.70 {
                    lastAnchorFlipAt = now
                    pendingAnchorContinueAfterFlip = (isStart: false, point: pt)
                    goToNextPageOrSpread(isTwoPageSpread: isSpread)
                    return
                }
                if sel.pageIndex < minDisplayed && pt.y <= 56 && minDisplayed > 0 && now.timeIntervalSince(lastAnchorFlipAt) >= 0.70 {
                    lastAnchorFlipAt = now
                    pendingAnchorContinueAfterFlip = (isStart: false, point: pt)
                    goToPreviousPageOrSpread(isTwoPageSpread: isSpread)
                    return
                }
            } else {
                if pt.y <= 56 && minDisplayed > 0 && now.timeIntervalSince(lastAnchorFlipAt) >= 0.70 {
                    lastAnchorFlipAt = now
                    pendingAnchorContinueAfterFlip = (isStart: true, point: pt)
                    goToPreviousPageOrSpread(isTwoPageSpread: isSpread)
                    return
                }
                if sel.resolvedEndPageIndex > maxDisplayed && pt.y >= containerSize.height - 46 && maxDisplayed < pageCount - 1 && now.timeIntervalSince(lastAnchorFlipAt) >= 0.70 {
                    lastAnchorFlipAt = now
                    pendingAnchorContinueAfterFlip = (isStart: true, point: pt)
                    goToNextPageOrSpread(isTwoPageSpread: isSpread)
                    return
                }
            }
        }

        let movingTargetPageIdx: Int = {
            if !canCrossPages { return sel.pageIndex }
            if let hit = containerView.hitTestPage(at: pt) {
                return hit.pageIndex
            }
            if isSpread && containerView.displayedRightIndex >= 0 && containerView.displayedRightIndex < pageCount {
                return pt.x >= containerSize.width * 0.5 ? containerView.displayedRightIndex : max(0, containerView.displayedLeftIndex)
            }
            return max(0, containerView.displayedLeftIndex)
        }()
        guard let movingTarget = pdfViewBridge.target(forPageIndex: movingTargetPageIdx) else { return }
        let movingPDFPt = pdfPoint(fromContainerPoint: pt, pdfView: movingTarget.pdfView, pdfPage: movingTarget.pdfPage, container: containerView)

        let activeScreenRects = sel.screenRects(for: selectionScope)
        let curStartIdx = sel.pageIndex
        let curEndIdx = sel.pdfEndPageIndex ?? sel.endPageIndex ?? sel.pageIndex
        let startTargetForFallback = pdfViewBridge.target(forPageIndex: curStartIdx)
        let endTargetForFallback = pdfViewBridge.target(forPageIndex: curEndIdx)

        let fallbackStart: CGPoint = {
            if let st = startTargetForFallback, let f = activeScreenRects.first {
                return pdfPoint(fromContainerPoint: CGPoint(x: f.minX + 2, y: f.midY), pdfView: st.pdfView, pdfPage: st.pdfPage, container: containerView)
            }
            return .zero
        }()
        let fallbackEnd: CGPoint = {
            if let et = endTargetForFallback, let l = activeScreenRects.last {
                return pdfPoint(fromContainerPoint: CGPoint(x: l.maxX - 2, y: l.midY), pdfView: et.pdfView, pdfPage: et.pdfPage, container: containerView)
            }
            return .zero
        }()

        let newStartIdx = isStartHandle ? movingTargetPageIdx : curStartIdx
        let newEndIdx = isStartHandle ? curEndIdx : movingTargetPageIdx
        let newStartPDF = isStartHandle ? movingPDFPt : (sel.pdfStartPoint ?? fallbackStart)
        let newEndPDF = isStartHandle ? (sel.pdfEndPoint ?? fallbackEnd) : movingPDFPt

        if newStartIdx == newEndIdx {
            guard let t = pdfViewBridge.target(forPageIndex: newStartIdx),
                  let rangeSel = t.pdfPage.selection(from: newStartPDF, to: newEndPDF),
                  let rawStr = rangeSel.string else { return }
            let cleaned = PDFAndExportManager.cleanExtractedExcerptText(rawStr)
            let sRects = screenRects(for: rangeSel, on: t.pdfPage, in: t.pdfView, container: containerView)
            guard !cleaned.isEmpty, !sRects.isEmpty else { return }
            let pRect = pageCanvasRect(for: newStartIdx)
            let lineRects = lineCanvasRects(for: rangeSel, on: t.pdfPage, pageCanvasRect: pRect)
            sel.pageIndex = newStartIdx
            sel.endPageIndex = newStartIdx
            sel.pdfEndPageIndex = newStartIdx
            sel.pdfStartPoint = newStartPDF
            sel.pdfEndPoint = newEndPDF
            sel.customText = cleaned
            sel.customScreenRects = sRects
            sel.customCanvasRect = canvasRect(for: rangeSel.bounds(for: t.pdfPage), on: t.pdfPage, pageCanvasRect: pRect)
            sel.customLineCanvasRects = lineRects
            sel.customHighlightsByPage = [newStartIdx: lineRects]
            readerSelection = sel
            return
        }

        let loIdx = min(newStartIdx, newEndIdx)
        let hiIdx = max(newStartIdx, newEndIdx)
        let upperPDF = (newStartIdx <= newEndIdx) ? newStartPDF : newEndPDF
        let lowerPDF = (newStartIdx <= newEndIdx) ? newEndPDF : newStartPDF

        var texts: [String] = []
        var visibleScreenRects: [CGRect] = []
        var highlightsByPage: [Int: [RectD]] = [:]
        var firstCanvasRect: RectD? = nil

        for pIdx in loIdx...hiIdx {
            guard let pdfPage = readerPDFPage(at: pIdx) else { continue }
            let edges = topBottomPDFPoints(on: pdfPage)
            let pageSel: PDFSelection? = {
                if pIdx == loIdx {
                    return pdfPage.selection(from: upperPDF, to: edges.bottomRight)
                } else if pIdx == hiIdx {
                    return pdfPage.selection(from: edges.topLeft, to: lowerPDF)
                } else {
                    return pdfPage.selection(for: pdfPage.bounds(for: .cropBox))
                }
            }()
            guard let resolvedSel = pageSel,
                  let rawStr = resolvedSel.string else { continue }
            let cleaned = PDFAndExportManager.cleanExtractedExcerptText(rawStr)
            guard !cleaned.isEmpty else { continue }
            texts.append(cleaned)

            let pRect = pageCanvasRect(for: pIdx)
            let lCanvas = lineCanvasRects(for: resolvedSel, on: pdfPage, pageCanvasRect: pRect)
            if !lCanvas.isEmpty {
                highlightsByPage[pIdx] = lCanvas
            }
            if firstCanvasRect == nil {
                firstCanvasRect = canvasRect(for: resolvedSel.bounds(for: pdfPage), on: pdfPage, pageCanvasRect: pRect)
            }
            if let visibleTarget = pdfViewBridge.target(forPageIndex: pIdx) {
                let sRects = screenRects(for: resolvedSel, on: visibleTarget.pdfPage, in: visibleTarget.pdfView, container: containerView)
                visibleScreenRects.append(contentsOf: sRects)
            }
        }

        let combinedText = texts.joined(separator: "\n")
        guard !combinedText.isEmpty, !visibleScreenRects.isEmpty else { return }

        sel.pageIndex = loIdx
        sel.endPageIndex = hiIdx
        sel.pdfEndPageIndex = hiIdx
        sel.pdfStartPoint = upperPDF
        sel.pdfEndPoint = lowerPDF
        sel.customText = combinedText
        sel.customScreenRects = visibleScreenRects
        sel.customCanvasRect = firstCanvasRect ?? sel.wordCanvasRect
        sel.customLineCanvasRects = highlightsByPage[loIdx] ?? []
        sel.customHighlightsByPage = highlightsByPage
        readerSelection = sel
    }

    private func normalizeAnchorEndpointsAfterDrag() {
        guard var sel = readerSelection,
              let containerView = pdfViewBridge.containerView else { return }
        if let s = sel.textBoxStartOffset, let e = sel.textBoxEndOffset, s > e {
            sel.textBoxStartOffset = e
            sel.textBoxEndOffset = s
            readerSelection = sel
            return
        }
        let rects = sel.screenRects(for: selectionScope)
        if let f = rects.first,
           let startTarget = pdfViewBridge.target(forPageIndex: sel.pageIndex) {
            sel.pdfStartPoint = pdfPoint(fromContainerPoint: CGPoint(x: f.minX + 2, y: f.midY), pdfView: startTarget.pdfView, pdfPage: startTarget.pdfPage, container: containerView)
        }
        let endIdx = sel.resolvedEndPageIndex
        if let l = rects.last,
           let endTarget = pdfViewBridge.target(forPageIndex: endIdx) {
            sel.pdfEndPoint = pdfPoint(fromContainerPoint: CGPoint(x: l.maxX - 2, y: l.midY), pdfView: endTarget.pdfView, pdfPage: endTarget.pdfPage, container: containerView)
        }
        readerSelection = sel
    }

    private func refreshReaderSelectionScreenRects() {
        guard var sel = readerSelection,
              let containerView = pdfViewBridge.containerView else { return }
        if let startPDF = sel.pdfStartPoint, let endPDF = sel.pdfEndPoint {
            let loIdx = min(sel.pageIndex, sel.resolvedEndPageIndex)
            let hiIdx = max(sel.pageIndex, sel.resolvedEndPageIndex)
            if loIdx == hiIdx,
               let target = pdfViewBridge.target(forPageIndex: loIdx),
               let rangeSel = target.pdfPage.selection(from: startPDF, to: endPDF) {
                let rects = screenRects(for: rangeSel, on: target.pdfPage, in: target.pdfView, container: containerView)
                if !rects.isEmpty {
                    sel.customScreenRects = rects
                    readerSelection = sel
                }
            } else if loIdx < hiIdx {
                var refreshedRects: [CGRect] = []
                for pIdx in loIdx...hiIdx {
                    guard let target = pdfViewBridge.target(forPageIndex: pIdx) else { continue }
                    let edges = topBottomPDFPoints(on: target.pdfPage)
                    let subSel: PDFSelection? = {
                        if pIdx == loIdx { return target.pdfPage.selection(from: startPDF, to: edges.bottomRight) }
                        if pIdx == hiIdx { return target.pdfPage.selection(from: edges.topLeft, to: endPDF) }
                        return target.pdfPage.selection(for: target.pdfPage.bounds(for: .cropBox))
                    }()
                    if let subSel {
                        refreshedRects.append(contentsOf: screenRects(for: subSel, on: target.pdfPage, in: target.pdfView, container: containerView))
                    }
                }
                if !refreshedRects.isEmpty {
                    sel.customScreenRects = refreshedRects
                    readerSelection = sel
                }
            }
        } else if let boxID = sel.textBoxID,
                  let target = pdfViewBridge.target(forPageIndex: sel.pageIndex),
                  let box = document.textBoxes.first(where: { $0.id == boxID }),
                  let sOff = sel.textBoxStartOffset,
                  let eOff = sel.textBoxEndOffset {
            let lo = min(sOff, eOff)
            let hi = max(sOff, eOff)
            let geom = textBoxScreenRects(
                for: box,
                charRange: NSRange(location: lo, length: max(1, hi - lo)),
                pageCanvasRect: pageCanvasRect(for: sel.pageIndex),
                pdfPage: target.pdfPage,
                pdfView: target.pdfView,
                containerView: containerView
            )
            sel.customScreenRects = geom.screenRects
            readerSelection = sel
        }
    }

    @ViewBuilder
    private func readerSelectionOverlay(_ sel: ReaderTextSelection, containerSize: CGSize) -> some View {
        let activeRects = sel.screenRects(for: selectionScope)
        let activeText = sel.text(for: selectionScope)
        let activeCanvasRect = sel.canvasRect(for: selectionScope)
        let unionRect = activeRects.reduce(CGRect.null) { $0.union($1) }
        let startVisible = (pdfViewBridge.target(forPageIndex: sel.pageIndex) != nil)
        let endVisible = (pdfViewBridge.target(forPageIndex: sel.resolvedEndPageIndex) != nil)
        let firstRect = startVisible ? activeRects.first : nil
        let lastRect = endVisible ? activeRects.last : nil

        ZStack(alignment: .topLeading) {
            ForEach(Array(activeRects.enumerated()), id: \.offset) { _, rect in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(palette.accentBlue.opacity(0.24))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(palette.accentBlue.opacity(0.92), lineWidth: 1.5)
                    )
                    .frame(width: max(8, rect.width + 4), height: max(12, rect.height + 2))
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }

            // Draggable Start Lollipop Anchor (top-left of first selected line rect)
            if let firstRect {
                let stalkH = max(12, firstRect.height)
                readerLollipopHandle(barHeight: stalkH, dotOnTop: true)
                    .position(x: firstRect.minX, y: firstRect.midY - 6)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("PagesReaderSpace"))
                            .updating($isAnchorDragGestureActive) { _, state, _ in
                                state = true
                            }
                            .onChanged { val in
                                isDraggingSelectionAnchor = true
                                VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                                if readerHandleDragBasePoint == nil {
                                    readerHandleDragBasePoint = CGPoint(x: firstRect.minX + 2, y: firstRect.midY)
                                }
                                guard let base = readerHandleDragBasePoint else { return }
                                let nextPt = CGPoint(x: base.x + val.translation.width, y: base.y + val.translation.height)
                                updateAnchorSelectionDrag(isStartHandle: true, toContainerPoint: nextPt)
                            }
                            .onEnded { _ in
                                resetAnchorDragLock()
                                normalizeAnchorEndpointsAfterDrag()
                            }
                    )
            }

            // Draggable End Lollipop Anchor (bottom-right of last selected line rect)
            if let lastRect {
                let stalkH = max(12, lastRect.height)
                readerLollipopHandle(barHeight: stalkH, dotOnTop: false)
                    .position(x: lastRect.maxX, y: lastRect.midY + 6)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("PagesReaderSpace"))
                            .updating($isAnchorDragGestureActive) { _, state, _ in
                                state = true
                            }
                            .onChanged { val in
                                isDraggingSelectionAnchor = true
                                VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                                if readerHandleDragBasePoint == nil {
                                    readerHandleDragBasePoint = CGPoint(x: lastRect.maxX - 2, y: lastRect.midY)
                                }
                                guard let base = readerHandleDragBasePoint else { return }
                                let nextPt = CGPoint(x: base.x + val.translation.width, y: base.y + val.translation.height)
                                updateAnchorSelectionDrag(isStartHandle: false, toContainerPoint: nextPt)
                            }
                            .onEnded { _ in
                                resetAnchorDragLock()
                                normalizeAnchorEndpointsAfterDrag()
                            }
                    )
            }

            if !unionRect.isNull {
                let maxPillW = max(220, containerSize.width - 28)
                let edge: CGFloat = 12
                // Clamp against the pill's *measured* size (mirrors the mind-map node action bar).
                // The fallback only applies on the very first layout pass, before the geometry
                // preference arrives. This keeps the pill inside the window on every axis even for
                // a wide row of actions, instead of assuming a fixed half-width.
                let maxHalfW = max(0, (containerSize.width - 2 * edge) * 0.5)
                let maxHalfH = max(0, (containerSize.height - 2 * edge) * 0.5)
                let halfW = min(maxHalfW, readerPillSize.width > 0 ? readerPillSize.width * 0.5 : min(155, maxPillW * 0.5))
                let halfH = min(maxHalfH, readerPillSize.height > 0 ? readerPillSize.height * 0.5 : 28)
                let minCenterX = edge + halfW
                let maxCenterX = max(minCenterX, containerSize.width - edge - halfW)
                let minCenterY = edge + halfH
                let maxCenterY = max(minCenterY, containerSize.height - edge - halfH)
                let pillX = min(max(minCenterX, unionRect.midX), maxCenterX)
                let aboveY = unionRect.minY - 14 - halfH
                let belowY = unionRect.maxY + 14 + halfH
                let pillY = min(max(minCenterY, aboveY >= minCenterY ? aboveY : belowY), maxCenterY)

                readerSelectionPill(
                    sel: sel,
                    activeText: activeText,
                    activeCanvasRect: activeCanvasRect,
                    maxPillWidth: maxPillW
                )
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ReaderPillSizeKey.self, value: proxy.size)
                    }
                )
                .position(x: pillX, y: pillY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onPreferenceChange(ReaderPillSizeKey.self) { size in
            if abs(size.width - readerPillSize.width) > 0.5 || abs(size.height - readerPillSize.height) > 0.5 {
                readerPillSize = size
            }
        }
    }

    @ViewBuilder
    private func readerLollipopHandle(barHeight: CGFloat, dotOnTop: Bool) -> some View {
        let stalkH = max(12, barHeight)
        VStack(spacing: 0) {
            if dotOnTop {
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                Rectangle()
                    .fill(palette.accentBlue)
                    .frame(width: 2.2, height: stalkH)
            } else {
                Rectangle()
                    .fill(palette.accentBlue)
                    .frame(width: 2.2, height: stalkH)
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            }
        }
        .frame(minWidth: 44, minHeight: max(44, stalkH + 24))
        .contentShape(Rectangle())
    }

    static func matchingHighlightStrokeIDs(
        in document: VeritasDocument,
        pageIndex: Int,
        lineRects: [RectD]
    ) -> Set<UUID> {
        guard !lineRects.isEmpty else { return [] }
        var matched = Set<UUID>()
        for stroke in document.strokes where stroke.tool == .highlighter && stroke.pageIndex == pageIndex {
            let sb = stroke.bounds
            for r in lineRects {
                guard sb.intersects(r) else { continue }
                let overlapX = min(sb.maxX, r.maxX) - max(sb.minX, r.minX)
                guard overlapX >= min(6.0, r.width * 0.4) else { continue }
                let overlapY = min(sb.maxY, r.maxY) - max(sb.minY, r.minY)
                if abs(sb.midY - r.midY) <= max(r.height * 0.65, 8.0) || overlapY >= r.height * 0.45 {
                    matched.insert(stroke.id)
                    break
                }
            }
        }
        return matched
    }

    private func readerSelectionPill(
        sel: ReaderTextSelection,
        activeText: String,
        activeCanvasRect: RectD,
        maxPillWidth: CGFloat
    ) -> some View {
        let words = activeText
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
        let singleWordLookupTerm = words.first ?? ""
        let canLookUp = !singleWordLookupTerm.isEmpty && words.count <= 4
        let highlightsByPage = sel.resolvedHighlightsByPage(for: selectionScope)
        let highlightRects = sel.highlightCanvasRects(for: selectionScope)
        let hasExistingHighlight = highlightsByPage.contains { pIdx, rects in
            !Self.matchingHighlightStrokeIDs(
                in: document,
                pageIndex: pIdx,
                lineRects: rects
            ).isEmpty
        }

        let pillRow = HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Button {
                VeritasEditorClipboard.shared.copyPlainText(activeText)
                showReaderToast("Copied text")
                clearReaderSelection()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.plain)

            if let onHighlightSelection, !highlightRects.isEmpty {
                HStack(spacing: 2) {
                    Button {
                        let hl = defaultHighlightColor.withAlpha(max(0.28, min(0.65, defaultHighlightColor.a > 0.05 ? defaultHighlightColor.a : 0.42)))
                        for (pIdx, rList) in highlightsByPage.sorted(by: { $0.key < $1.key }) where !rList.isEmpty {
                            onHighlightSelection(pIdx, rList, hl)
                        }
                        showReaderToast("Highlighted")
                        clearReaderSelection()
                    } label: {
                        Image(systemName: "highlighter")
                            .foregroundStyle(Color(rgba: defaultHighlightColor.withAlpha(1.0)))
                            .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    }
                    .buttonStyle(.plain)
                    .help("Highlight")

                    Menu {
                        let choices: [(String, ColorRGBA)] = [
                            ("Yellow", ColorRGBA(r: 0.99, g: 0.88, b: 0.25, a: 0.42)),
                            ("Green", ColorRGBA(r: 0.42, g: 0.87, b: 0.49, a: 0.40)),
                            ("Blue", ColorRGBA(r: 0.36, g: 0.72, b: 0.98, a: 0.40)),
                            ("Pink", ColorRGBA(r: 0.98, g: 0.50, b: 0.74, a: 0.40)),
                            ("Orange", ColorRGBA(r: 0.99, g: 0.66, b: 0.28, a: 0.42))
                        ]
                        ForEach(choices, id: \.0) { label, color in
                            Button {
                                for (pIdx, rList) in highlightsByPage.sorted(by: { $0.key < $1.key }) where !rList.isEmpty {
                                    onHighlightSelection(pIdx, rList, color)
                                }
                                showReaderToast("Highlighted \(label)")
                                clearReaderSelection()
                            } label: {
                                Label(label, systemImage: "highlighter")
                            }
                        }
                        if hasExistingHighlight, let onRemoveHighlightSelection {
                            Divider()
                            Button(role: .destructive) {
                                for (pIdx, rList) in highlightsByPage.sorted(by: { $0.key < $1.key }) where !rList.isEmpty {
                                    onRemoveHighlightSelection(pIdx, rList)
                                }
                                showReaderToast("Removed highlight")
                                clearReaderSelection()
                            } label: {
                                Label("Remove Highlight", systemImage: "eraser")
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    }
                }
            }

            if hasExistingHighlight, let onRemoveHighlightSelection, !highlightRects.isEmpty {
                Button {
                    for (pIdx, rList) in highlightsByPage.sorted(by: { $0.key < $1.key }) where !rList.isEmpty {
                        onRemoveHighlightSelection(pIdx, rList)
                    }
                    showReaderToast("Removed highlight")
                    clearReaderSelection()
                } label: {
                    Label("Unhighlight", systemImage: "eraser")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }

            if sel.customScreenRects == nil && (sel.hasLineOption || sel.hasParagraphOption) {
                Menu {
                    Button {
                        selectionScope = .word
                    } label: {
                        Label("Word", systemImage: selectionScope == .word ? "checkmark" : "textformat.abc")
                    }
                    if sel.hasLineOption {
                        Button {
                            selectionScope = .line
                        } label: {
                            Label("Line", systemImage: selectionScope == .line ? "checkmark" : "text.alignleft")
                        }
                    }
                    if sel.hasParagraphOption {
                        Button {
                            selectionScope = .paragraph
                        } label: {
                            Label(sel.paragraphLabel, systemImage: selectionScope == .paragraph ? "checkmark" : "text.justify.leading")
                        }
                    }
                } label: {
                    Text(sel.scopeDisplayTitle(for: selectionScope))
                        .foregroundStyle(palette.accentBlue)
                }
            }

            if canLookUp {
                Button {
                    lookupDictionaryTerm = PDFDictionaryLookupItem(term: singleWordLookupTerm)
                } label: {
                    Label("Look Up", systemImage: "book")
                        .foregroundStyle(palette.accentBlue)
                }
                .buttonStyle(.plain)
            }

            Menu {
                if isSplitOpen, let onSendExcerptToSplit {
                    Button {
                        onSendExcerptToSplit(sel.pageIndex, activeCanvasRect, sel.selectedTextBoxIDs, activeText)
                        showReaderToast("Sent excerpt to Split Pane")
                        clearReaderSelection()
                    } label: {
                        Label("Send to Split Pane", systemImage: "text.quote")
                    }
                    Divider()
                }
                if document.layoutMode != .whiteboard && document.pages.count > 1,
                   let onSendExcerptToPage {
                    Button {
                        onSendExcerptToPage(sel.pageIndex, activeCanvasRect, sel.selectedTextBoxIDs, activeText)
                        clearReaderSelection()
                    } label: {
                        Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                    }
                }
                Button {
                    onCopyLinkedExcerpt?(sel.pageIndex, activeCanvasRect, sel.selectedTextBoxIDs, activeText)
                    showReaderToast("Copied linked excerpt")
                    clearReaderSelection()
                } label: {
                    Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 10, weight: .bold))
                    Text("Excerpt")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                }
                .foregroundStyle(palette.accentBadgeForeground)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(palette.accentBadgeBackground, in: Capsule())
            }
            .help("Linked Excerpt")

            Menu {
                Button {
                    ReaderSpeechHelper.speak(activeText)
                } label: {
                    Label("Speak", systemImage: "speaker.wave.2")
                }
                if let q = activeText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                   let url = URL(string: "https://www.google.com/search?q=\(q)") {
                    Button {
                        UIApplication.shared.open(url)
                    } label: {
                        Label("Search Web", systemImage: "safari")
                    }
                }
                if let onSearchInNote {
                    Button {
                        onSearchInNote(activeText)
                        clearReaderSelection()
                    } label: {
                        Label("Find in Note", systemImage: "magnifyingglass")
                    }
                }
                if hasExistingHighlight, let onRemoveHighlightSelection, !highlightRects.isEmpty {
                    Divider()
                    Button(role: .destructive) {
                        for (pIdx, rList) in highlightsByPage.sorted(by: { $0.key < $1.key }) where !rList.isEmpty {
                            onRemoveHighlightSelection(pIdx, rList)
                        }
                        showReaderToast("Removed highlight")
                        clearReaderSelection()
                    } label: {
                        Label("Remove Highlight", systemImage: "eraser")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(palette.primaryText)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }

            Button {
                clearReaderSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
            }
            .buttonStyle(.plain)
        }
        .font(VeritasFloatingPillMetrics.labelFont)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)

        return ViewThatFits(in: .horizontal) {
            pillRow
                .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                pillRow
            }
            .frame(maxWidth: maxPillWidth)
            .fixedSize(horizontal: false, vertical: true)
        }
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 8, y: 2)
    }
}

private enum ReaderSelectionScope: Equatable {
    case word, line, paragraph
}

private struct ReaderTextSelection {
    var pageIndex: Int
    let selectedTextBoxIDs: Set<UUID>
    let wordText: String
    let wordScreenRects: [CGRect]
    let wordCanvasRect: RectD
    let lineText: String?
    let lineScreenRects: [CGRect]?
    let lineCanvasRect: RectD?
    let paragraphText: String?
    let paragraphScreenRects: [CGRect]?
    let paragraphCanvasRect: RectD?
    var paragraphLineCanvasRects: [RectD]? = nil
    let paragraphLabel: String

    // Draggable anchor state (both PDFKit range & typed NoteTextBox character offsets)
    var pdfStartPoint: CGPoint?
    var pdfEndPoint: CGPoint?
    var endPageIndex: Int? = nil
    var pdfEndPageIndex: Int? = nil
    var textBoxID: UUID? = nil
    var textBoxStartOffset: Int? = nil
    var textBoxEndOffset: Int? = nil
    var customText: String? = nil
    var customScreenRects: [CGRect]? = nil
    var customCanvasRect: RectD? = nil
    var customLineCanvasRects: [RectD]? = nil
    var customHighlightsByPage: [Int: [RectD]]? = nil

    var resolvedEndPageIndex: Int { endPageIndex ?? pageIndex }

    func resolvedHighlightsByPage(for scope: ReaderSelectionScope) -> [Int: [RectD]] {
        if let customHighlightsByPage, !customHighlightsByPage.isEmpty {
            return customHighlightsByPage
        }
        return [pageIndex: highlightCanvasRects(for: scope)]
    }

    var hasLineOption: Bool { lineText != nil && !(lineScreenRects?.isEmpty ?? true) }
    var hasParagraphOption: Bool { paragraphText != nil && !(paragraphScreenRects?.isEmpty ?? true) }

    func scopeDisplayTitle(for scope: ReaderSelectionScope) -> String {
        switch scope {
        case .word: return "Word"
        case .line: return "Line"
        case .paragraph: return paragraphLabel
        }
    }

    func text(for scope: ReaderSelectionScope) -> String {
        if let customText { return customText }
        switch scope {
        case .word: return wordText
        case .line: return lineText ?? wordText
        case .paragraph: return paragraphText ?? lineText ?? wordText
        }
    }

    func screenRects(for scope: ReaderSelectionScope) -> [CGRect] {
        if let customScreenRects, !customScreenRects.isEmpty { return customScreenRects }
        switch scope {
        case .word: return wordScreenRects
        case .line: return lineScreenRects ?? wordScreenRects
        case .paragraph: return paragraphScreenRects ?? lineScreenRects ?? wordScreenRects
        }
    }

    func canvasRect(for scope: ReaderSelectionScope) -> RectD {
        if let customCanvasRect { return customCanvasRect }
        switch scope {
        case .word: return wordCanvasRect
        case .line: return lineCanvasRect ?? wordCanvasRect
        case .paragraph: return paragraphCanvasRect ?? lineCanvasRect ?? wordCanvasRect
        }
    }

    func highlightCanvasRects(for scope: ReaderSelectionScope) -> [RectD] {
        if let customLineCanvasRects, !customLineCanvasRects.isEmpty { return customLineCanvasRects }
        if let customCanvasRect { return [customCanvasRect] }
        switch scope {
        case .word: return [wordCanvasRect]
        case .line: return [lineCanvasRect ?? wordCanvasRect]
        case .paragraph:
            if let paragraphLineCanvasRects, !paragraphLineCanvasRects.isEmpty {
                return paragraphLineCanvasRects
            }
            return [paragraphCanvasRect ?? lineCanvasRect ?? wordCanvasRect]
        }
    }
}

private struct ReaderOutlineNode: Identifiable {
    let id: String
    let title: String
    let pageIndex: Int?
    let children: [ReaderOutlineNode]
}

private struct ReaderOutlineRow: View {
    let node: ReaderOutlineNode
    let palette: VeritasThemePalette
    let depth: Int
    let onSelect: (Int) -> Void

    @State private var isExpanded: Bool

    init(
        node: ReaderOutlineNode,
        palette: VeritasThemePalette,
        depth: Int,
        initiallyExpanded: Bool = false,
        onSelect: @escaping (Int) -> Void
    ) {
        self.node = node
        self.palette = palette
        self.depth = depth
        self.onSelect = onSelect
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if node.children.isEmpty {
                    Color.clear.frame(width: 18, height: 18)
                } else {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.secondaryText)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Collapse" : "Expand")
                }

                Button {
                    if let pageIndex = node.pageIndex { onSelect(pageIndex) }
                } label: {
                    Text(node.title.isEmpty ? "Untitled" : node.title)
                        .font(.system(size: 14, weight: depth == 0 ? .semibold : .regular))
                        .foregroundStyle(node.pageIndex != nil ? palette.primaryText : palette.secondaryText)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(node.pageIndex == nil)

                if let pageIndex = node.pageIndex {
                    Text("\(pageIndex + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.pillBorder.opacity(0.22), in: Capsule())
                }
            }
            .padding(.leading, 12 + CGFloat(depth) * 14)
            .padding(.trailing, 12)
            .padding(.vertical, 6)

            if isExpanded {
                ForEach(node.children) { child in
                    ReaderOutlineRow(
                        node: child,
                        palette: palette,
                        depth: depth + 1,
                        initiallyExpanded: false,
                        onSelect: onSelect
                    )
                }
            }
        }
    }
}

private final class ReaderPDFViewBridge {
    weak var containerView: ReaderSpreadContainerView?

    func hitTest(containerPoint: CGPoint) -> (pdfView: PDFView, pdfPage: PDFPage, pageIndex: Int)? {
        containerView?.hitTestPage(at: containerPoint)
    }

    func target(forPageIndex pageIndex: Int) -> (pdfView: PDFView, pdfPage: PDFPage)? {
        containerView?.target(forPageIndex: pageIndex)
    }
}

private enum PagesReaderThumbWorker {
    static let queue = DispatchQueue(label: "com.veritas.reader.thumbnails", qos: .utility)
}

private struct ReaderOverviewThumbnailCell: View {
    let document: VeritasDocument
    let assetDirectory: URL
    let pageIndex: Int
    let fallbackColor: Color
    @State private var thumbImage: UIImage?

    var body: some View {
        Group {
            if let thumbImage {
                Image(uiImage: thumbImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Rectangle()
                    .fill(fallbackColor)
                    .overlay(
                        Text("\(pageIndex + 1)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary.opacity(0.6))
                    )
            }
        }
        .task(id: "\(document.id.uuidString)|\(pageIndex)|rot\((pageIndex >= 0 && pageIndex < document.pages.count) ? document.pages[pageIndex].rotationDegrees : 0)|\(document.modifiedAt.timeIntervalSince1970)") {
            let rot = (pageIndex >= 0 && pageIndex < document.pages.count) ? document.pages[pageIndex].rotationDegrees : 0
            let key = PagesReaderPDFCache.nativePageKey(docID: document.id, pageIndex: pageIndex, rotationDegrees: rot, modifiedAt: document.modifiedAt)
            if let cached = PagesReaderPDFCache.overviewThumbnails.object(forKey: key as NSString) {
                thumbImage = cached
                return
            }
            let doc = document
            let dir = assetDirectory
            let idx = pageIndex
            let rendered: UIImage? = await withCheckedContinuation { cont in
                PagesReaderThumbWorker.queue.async {
                    guard idx >= 0, idx < doc.pages.count else {
                        cont.resume(returning: nil)
                        return
                    }
                    let page = doc.pages[idx]
                    let size = CGSize(width: 190, height: 250)
                    let img: UIImage?
                    if let pdfName = page.pdfAssetFilename,
                       let pdfIdx = page.pdfPageIndex {
                        // Render through the serialized pipeline's own `PDFDocument`
                        // instead of sharing `PagesReaderPDFCache.sourcePDF`, which the
                        // main-thread `PDFView` also drives.
                        img = VeritasThumbnailPipeline.shared.pdfThumbnailImage(
                            at: PDFAndExportManager.resolveAssetURL(filename: pdfName, assetDirectory: dir),
                            pageIndex: pdfIdx,
                            size: size
                        )
                    } else {
                        // Keep worker-thread `PDFDocument` completely isolated from the
                        // main-thread `PagesReaderPDFCache.nativeSinglePages` cache.
                        let data = PDFAndExportManager.renderSingleNativePagePDFData(
                            pageIndex: idx,
                            in: doc,
                            assetDirectory: dir,
                            contentMatchesTheme: true
                        )
                        if !data.isEmpty,
                           let workerPDF = PDFDocument(data: data),
                           let workerPage = workerPDF.page(at: 0) {
                            img = workerPage.thumbnail(of: size, for: .cropBox)
                        } else {
                            img = nil
                        }
                    }
                    if let img {
                        PagesReaderPDFCache.overviewThumbnails.setObject(img, forKey: key as NSString)
                    }
                    cont.resume(returning: img)
                }
            }
            guard !Task.isCancelled else { return }
            if let rendered {
                thumbImage = rendered
            }
        }
    }
}

/// Transparent crisp vector overlay drawn on top of an instant source PDF page
/// only when that visible page actually contains user strokes/shapes/text/stickers/etc.
private final class ReaderAnnotationOverlayView: UIView {
    private var document: VeritasDocument?
    private var pageIndex: Int = -1
    private let readerDisplay = PencilKitDisplay()
    private var assetDirectory: URL?
    private var contentMatchesTheme: Bool = true

    /// Where the (zoomed) PDF page's top-left sits relative to this view's bounds,
    /// and how large the whole page renders. When zoomed in the overlay is clipped
    /// to the visible viewport, so drawing is offset by `pageOriginInOverlay`.
    private var pageOriginInOverlay: CGPoint = .zero
    private var pageDisplaySize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    func update(document: VeritasDocument, pageIndex: Int, assetDirectory: URL, contentMatchesTheme: Bool) {
        self.document = document
        self.pageIndex = pageIndex
        self.assetDirectory = assetDirectory
        self.contentMatchesTheme = contentMatchesTheme
        setNeedsDisplay()
    }

    func updateRenderGeometry(pageOrigin: CGPoint, displaySize: CGSize) {
        guard pageOrigin.x.isFinite, pageOrigin.y.isFinite,
              displaySize.width.isFinite, displaySize.height.isFinite else { return }
        if pageOriginInOverlay != pageOrigin || pageDisplaySize != displaySize {
            pageOriginInOverlay = pageOrigin
            pageDisplaySize = displaySize
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext(),
              let document,
              let assetDirectory,
              pageIndex >= 0, pageIndex < document.pages.count,
              bounds.width > 1, bounds.height > 1 else { return }

        let page = document.pages[pageIndex]
        let pageW = max(1.0, page.width)
        let pageH = max(1.0, page.height)

        let displaySize = (pageDisplaySize.width > 1 && pageDisplaySize.height > 1)
            ? pageDisplaySize
            : bounds.size
        let origin = (pageDisplaySize.width > 1) ? pageOriginInOverlay : .zero

        cg.saveGState()
        cg.clip(to: bounds)
        cg.translateBy(x: origin.x, y: origin.y)
        cg.scaleBy(x: displaySize.width / CGFloat(pageW), y: displaySize.height / CGFloat(pageH))
        PDFAndExportManager.drawPageForegroundElements(
            pageIndex: pageIndex,
            pageRect: CGRect(x: 0, y: 0, width: pageW, height: pageH),
            cumulativeY: PDFAndExportManager.pageCumulativeY(pageIndex, in: document),
            document: document,
            assetDirectory: assetDirectory,
            contentMatchesTheme: contentMatchesTheme,
            readerInk: { [self] strokes, dy, adaptive in
                PagesReaderPDFCache.paintInk(strokes, dy: dy, adaptive: adaptive, document: document,
                    readerDisplay: readerDisplay, cg: cg, clip: cg.boundingBoxOfClipPath,
                    scale: hypot(cg.ctm.a, cg.ctm.b))
            },
            cg: cg,
            pdfContext: nil
        )
        cg.restoreGState()
    }
}

/// Hosts either a single maximized `PDFView` (Portrait Reading Mode & Presentation)
/// or a side-by-side 2-page book spread with a subtle center book-spine shadow/divider
/// and balanced blank placeholder on odd trailing pages (Landscape Reading Mode).
/// Uses source `PDFDocument` directly for instant opening of 500+ page PDFs while
/// preserving PDF annotations/links and compositing per-page Veritas overlays on demand.
private final class ReaderSpreadContainerView: UIView {
    let leftPDFView = PDFView()
    let rightPDFView = PDFView()
    private let leftOverlayView = ReaderAnnotationOverlayView()
    private let rightOverlayView = ReaderAnnotationOverlayView()
    private let spineView = UIView()
    private let spineGradient = CAGradientLayer()
    private let spineHairline = CALayer()
    private let rightPlaceholderView = UIView()

    var document: VeritasDocument?
    var assetDirectory: URL?
    var isTwoPageSpread: Bool = false
    var isPresentation: Bool = false
    var displayedPageIndex: Int = 0
    var displayedLeftIndex: Int = -1
    var displayedRightIndex: Int = -1
    var isDarkAppearance: Bool = false
    private var lastLayoutSize: CGSize = .zero
    private var needsScaleRefit: Bool = true

    /// Reading Mode zoom/pan, expressed relative to fit-to-screen (1.0 == fit).
    private static let maxZoom: CGFloat = 5
    private var zoom: CGFloat = 1
    private var pan: CGSize = .zero
    private var lastAppliedZoom: CGFloat = 1

    var isZoomedIn: Bool { zoom > 1.001 }

    /// Sets the zoom multiplier (1.0 == fit-to-screen). The layout scales the
    /// current spread about the container center; drag pans from there.
    func setZoom(_ newZoom: CGFloat) {
        let clamped = max(1, min(Self.maxZoom, newZoom))
        zoom = clamped
        if clamped <= 1.001 {
            zoom = 1
            pan = .zero
        }
        setNeedsLayout()
    }

    /// Absolute pan offset (used by the gesture layer to rebase a fresh drag).
    var currentPan: CGSize { pan }

    func setPan(_ newPan: CGSize) {
        guard isZoomedIn, newPan.width.isFinite, newPan.height.isFinite else { return }
        pan = newPan
        setNeedsLayout()
    }

    func resetZoom() {
        guard zoom != 1 || pan != .zero else { return }
        zoom = 1
        pan = .zero
        setNeedsLayout()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
        clipsToBounds = true
        for pv in [leftPDFView, rightPDFView] {
            pv.displayMode = .singlePage
            pv.displayDirection = .horizontal
            pv.displaysPageBreaks = false
            pv.autoScales = true
            pv.isUserInteractionEnabled = false
            pv.backgroundColor = .clear
            pv.pageShadowsEnabled = false
            addSubview(pv)
        }

        leftOverlayView.isHidden = true
        rightOverlayView.isHidden = true
        addSubview(leftOverlayView)
        addSubview(rightOverlayView)

        spineGradient.startPoint = CGPoint(x: 0.0, y: 0.5)
        spineGradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        spineView.layer.addSublayer(spineGradient)
        spineView.layer.addSublayer(spineHairline)
        spineView.isUserInteractionEnabled = false
        addSubview(spineView)

        rightPlaceholderView.layer.cornerRadius = 4
        rightPlaceholderView.layer.borderWidth = 1
        rightPlaceholderView.isUserInteractionEnabled = false
        addSubview(rightPlaceholderView)

        updateSpineAppearance()
    }

    func updateSpineAppearance() {
        let shadowAlpha: CGFloat = isDarkAppearance ? 0.34 : 0.14
        spineGradient.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(shadowAlpha * 0.55).cgColor,
            UIColor.black.withAlphaComponent(shadowAlpha).cgColor,
            UIColor.black.withAlphaComponent(shadowAlpha * 0.55).cgColor,
            UIColor.clear.cgColor
        ]
        spineGradient.locations = [0.0, 0.32, 0.50, 0.68, 1.0]
        spineHairline.backgroundColor = (isDarkAppearance ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.16)).cgColor
        rightPlaceholderView.backgroundColor = isDarkAppearance ? UIColor(white: 0.14, alpha: 0.45) : UIColor(white: 0.98, alpha: 0.65)
        rightPlaceholderView.layer.borderColor = (isDarkAppearance ? UIColor.white.withAlphaComponent(0.10) : UIColor.black.withAlphaComponent(0.08)).cgColor
    }

    func applyState(
        document: VeritasDocument,
        assetDirectory: URL,
        pageIndex: Int,
        isTwoPageSpread: Bool,
        isPresentation: Bool,
        backgroundColor: UIColor,
        isDarkAppearance: Bool
    ) {
        self.backgroundColor = backgroundColor
        let spreadChanged = (self.isTwoPageSpread != isTwoPageSpread)
        let docChanged = (self.document?.id != document.id) || (self.document?.modifiedAt != document.modifiedAt)
        let pageChanged = (self.displayedPageIndex != pageIndex)
        let themeChanged = (self.isDarkAppearance != isDarkAppearance)

        self.document = document
        self.assetDirectory = assetDirectory
        self.isTwoPageSpread = isTwoPageSpread
        self.isPresentation = isPresentation
        self.displayedPageIndex = pageIndex
        self.isDarkAppearance = isDarkAppearance

        if themeChanged {
            updateSpineAppearance()
        }

        let count = max(1, document.pages.count)
        let safeIdx = max(0, min(pageIndex, count - 1))
        let leftIdx = isTwoPageSpread ? (safeIdx - (safeIdx % 2)) : safeIdx
        let rightIdx = leftIdx + 1

        if leftIdx != displayedLeftIndex || docChanged || spreadChanged {
            configureSlot(
                pdfView: leftPDFView,
                overlayView: leftOverlayView,
                slotIdx: leftIdx,
                document: document,
                assetDirectory: assetDirectory
            )
            displayedLeftIndex = leftIdx
        }

        if isTwoPageSpread && rightIdx < document.pages.count {
            if rightIdx != displayedRightIndex || docChanged || spreadChanged {
                configureSlot(
                    pdfView: rightPDFView,
                    overlayView: rightOverlayView,
                    slotIdx: rightIdx,
                    document: document,
                    assetDirectory: assetDirectory
                )
                displayedRightIndex = rightIdx
            }
        } else {
            displayedRightIndex = -1
            rightOverlayView.isHidden = true
        }

        if spreadChanged || docChanged || pageChanged {
            needsScaleRefit = true
            setNeedsLayout()
        }
    }

    private func configureSlot(
        pdfView: PDFView,
        overlayView: ReaderAnnotationOverlayView,
        slotIdx: Int,
        document: VeritasDocument,
        assetDirectory: URL
    ) {
        guard slotIdx >= 0, slotIdx < document.pages.count else {
            overlayView.isHidden = true
            return
        }
        let page = document.pages[slotIdx]
        if let pdfName = page.pdfAssetFilename,
           let pdfIdx = page.pdfPageIndex,
           let sourcePDF = PagesReaderPDFCache.sourcePDF(forFilename: pdfName, assetDirectory: assetDirectory) {
            let extraRotation = ((page.rotationDegrees % 360) + 360) % 360
            let targetDoc: PDFDocument?
            let targetPage: PDFPage?
            if extraRotation != 0,
               let rotatedDoc = PagesReaderPDFCache.rotatedSinglePagePDF(
                   source: sourcePDF,
                   assetFilename: pdfName,
                   pdfPageIndex: pdfIdx,
                   extraDegrees: extraRotation
               ),
               let rotatedPage = rotatedDoc.page(at: 0) {
                targetDoc = rotatedDoc
                targetPage = rotatedPage
            } else {
                targetDoc = sourcePDF
                targetPage = sourcePDF.page(at: pdfIdx)
            }
            if let displayDoc = targetDoc, let displayPage = targetPage {
                if pdfView.document !== displayDoc {
                    pdfView.document = displayDoc
                }
                if pdfView.currentPage !== displayPage {
                    pdfView.go(to: displayPage)
                }
                if PDFAndExportManager.pageHasForegroundAnnotations(slotIdx, in: document) {
                    overlayView.update(
                        document: document,
                        pageIndex: slotIdx,
                        assetDirectory: assetDirectory,
                        contentMatchesTheme: true
                    )
                    overlayView.isHidden = false
                } else {
                    overlayView.isHidden = true
                }
            } else {
                overlayView.isHidden = true
            }
        } else if let nativePDF = PagesReaderPDFCache.nativeSinglePagePDF(
            docID: document.id,
            pageIndex: slotIdx,
            modifiedAt: document.modifiedAt,
            document: document,
            assetDirectory: assetDirectory,
            contentMatchesTheme: true
        ), let nativePage = nativePDF.page(at: 0) {
            if pdfView.document !== nativePDF {
                pdfView.document = nativePDF
            }
            pdfView.go(to: nativePage)
            overlayView.isHidden = true
        } else {
            overlayView.isHidden = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sizeChanged = bounds.size != lastLayoutSize
        lastLayoutSize = bounds.size

        guard bounds.width > 1, bounds.height > 1 else { return }

        // 1. Base fit-to-screen layout (zoom == 1), in container coordinates.
        var leftBase = CGRect.zero
        var rightBase = CGRect.zero
        var spineBase = CGRect.zero
        var placeholderBase = CGRect.zero
        var showSpine = false
        var showRight = false
        var showPlaceholder = false

        if isTwoPageSpread {
            let padX: CGFloat = 14
            let padY: CGFloat = 12
            let spineW: CGFloat = 14
            let usableW = max(80, bounds.width - padX * 2 - spineW)
            let halfW = floor(usableW * 0.5)
            let availH = max(80, bounds.height - padY * 2)

            leftBase = CGRect(x: padX, y: padY, width: halfW, height: availH)
            spineBase = CGRect(x: padX + halfW, y: padY, width: spineW, height: availH)
            showSpine = true

            let rightX = padX + halfW + spineW
            let rightW = max(40, bounds.width - rightX - padX)
            let hasRight = displayedRightIndex >= 0 && displayedRightIndex < (document?.pages.count ?? 0)

            if hasRight {
                rightBase = CGRect(x: rightX, y: padY, width: rightW, height: availH)
                showRight = true
            } else {
                showPlaceholder = true
                let leftAspect: CGFloat = {
                    guard let doc = document,
                          displayedLeftIndex >= 0,
                          displayedLeftIndex < doc.pages.count else { return 612.0 / 792.0 }
                    let p = doc.pages[displayedLeftIndex]
                    return max(0.25, min(4.0, CGFloat(p.width / max(1.0, p.height))))
                }()
                let fitW = min(rightW, availH * leftAspect)
                let fitH = fitW / leftAspect
                placeholderBase = CGRect(
                    x: rightX + (rightW - fitW) * 0.5,
                    y: padY + (availH - fitH) * 0.5,
                    width: fitW,
                    height: fitH
                )
            }
        } else {
            let insetX: CGFloat = isPresentation ? 0 : 8
            let insetY: CGFloat = isPresentation ? 0 : 8
            leftBase = bounds.insetBy(dx: insetX, dy: insetY)
        }

        // 2. Scale the layout about the container center by `zoom`, then clamp the
        //    pan so the zoomed pages always cover the viewport (no background gaps).
        let zoomChanged = zoom != lastAppliedZoom
        lastAppliedZoom = zoom
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let z = max(1, zoom)

        func scaled(_ rect: CGRect) -> CGRect {
            CGRect(
                x: center.x + (rect.minX - center.x) * z,
                y: center.y + (rect.minY - center.y) * z,
                width: rect.width * z,
                height: rect.height * z
            )
        }

        if z > 1.001 {
            var content = scaled(leftBase)
            if showRight { content = content.union(scaled(rightBase)) }
            let minPanX = bounds.maxX - content.maxX
            let maxPanX = bounds.minX - content.minX
            let minPanY = bounds.maxY - content.maxY
            let maxPanY = bounds.minY - content.minY
            pan = CGSize(
                width: minPanX <= maxPanX ? min(max(pan.width, minPanX), maxPanX) : (bounds.midX - content.midX),
                height: minPanY <= maxPanY ? min(max(pan.height, minPanY), maxPanY) : (bounds.midY - content.midY)
            )
        } else {
            pan = .zero
        }

        func placed(_ rect: CGRect) -> CGRect {
            scaled(rect).offsetBy(dx: pan.width, dy: pan.height)
        }

        // 3. Apply the transformed frames.
        leftPDFView.frame = placed(leftBase)

        if showSpine {
            spineView.isHidden = false
            spineView.frame = placed(spineBase)
            spineGradient.frame = spineView.bounds
            spineHairline.frame = CGRect(x: floor(spineView.bounds.width * 0.5), y: 0, width: 1, height: spineView.bounds.height)
        } else {
            spineView.isHidden = true
        }

        if showRight {
            rightPDFView.frame = placed(rightBase)
            rightPDFView.isHidden = false
            rightPlaceholderView.isHidden = true
        } else {
            rightPDFView.isHidden = true
            rightOverlayView.isHidden = true
            rightPlaceholderView.isHidden = !showPlaceholder
            if showPlaceholder {
                rightPlaceholderView.frame = placed(placeholderBase)
            }
        }

        if sizeChanged || needsScaleRefit || zoomChanged {
            needsScaleRefit = false
            refitScales()
        }
        syncOverlayFrames()
        DispatchQueue.main.async { [weak self] in
            self?.syncOverlayFrames()
        }
    }

    private func refitScales() {
        for pv in [leftPDFView, rightPDFView] where !pv.isHidden {
            pv.autoScales = true
            let fit = pv.scaleFactorForSizeToFit
            if fit.isFinite && fit > 0.01 {
                pv.minScaleFactor = fit
                pv.maxScaleFactor = max(pv.maxScaleFactor, fit * 4)
                pv.scaleFactor = fit
            }
            pv.layoutIfNeeded()
        }
    }

    private func syncOverlayFrames() {
        syncSlotOverlay(pdfView: leftPDFView, overlayView: leftOverlayView)
        syncSlotOverlay(pdfView: rightPDFView, overlayView: rightOverlayView)
    }

    private func syncSlotOverlay(pdfView: PDFView, overlayView: ReaderAnnotationOverlayView) {
        guard !overlayView.isHidden,
              !pdfView.isHidden,
              let page = pdfView.currentPage else { return }
        let crop = page.bounds(for: .cropBox)
        let inPV = pdfView.convert(crop, from: page)
        let pageInContainer = convert(inPV, from: pdfView)
        guard pageInContainer.width.isFinite, pageInContainer.height.isFinite,
              pageInContainer.origin.x.isFinite, pageInContainer.origin.y.isFinite else { return }

        // Clip the overlay to the visible viewport so a zoomed-in page never
        // allocates an off-screen backing store larger than the screen.
        let visible = pageInContainer.intersection(bounds)
        guard !visible.isNull, visible.width > 1, visible.height > 1 else {
            overlayView.frame = .zero
            return
        }

        if overlayView.frame != visible {
            overlayView.frame = visible
        }
        overlayView.updateRenderGeometry(
            pageOrigin: CGPoint(
                x: pageInContainer.minX - visible.minX,
                y: pageInContainer.minY - visible.minY
            ),
            displaySize: pageInContainer.size
        )
    }

    func hitTestPage(at containerPoint: CGPoint) -> (pdfView: PDFView, pdfPage: PDFPage, pageIndex: Int)? {
        if isTwoPageSpread && !rightPDFView.isHidden && displayedRightIndex >= 0 && rightPDFView.frame.contains(containerPoint),
           let rightPage = rightPDFView.currentPage {
            return (rightPDFView, rightPage, displayedRightIndex)
        }
        if displayedLeftIndex >= 0 && leftPDFView.frame.contains(containerPoint), let leftPage = leftPDFView.currentPage {
            return (leftPDFView, leftPage, displayedLeftIndex)
        }
        return nil
    }

    func target(forPageIndex pageIndex: Int) -> (pdfView: PDFView, pdfPage: PDFPage)? {
        if isTwoPageSpread && !rightPDFView.isHidden && displayedRightIndex == pageIndex,
           let rightPage = rightPDFView.currentPage {
            return (rightPDFView, rightPage)
        }
        if displayedLeftIndex == pageIndex, let leftPage = leftPDFView.currentPage {
            return (leftPDFView, leftPage)
        }
        return nil
    }
}

private struct ReaderPDFSurface: UIViewRepresentable {
    let document: VeritasDocument
    let assetDirectory: URL
    @Binding var pageIndex: Int
    let isTwoPageSpread: Bool
    let isPresentation: Bool
    let backgroundColor: UIColor
    let isDarkAppearance: Bool
    let bridge: ReaderPDFViewBridge

    func makeUIView(context: Context) -> ReaderSpreadContainerView {
        let container = ReaderSpreadContainerView()
        bridge.containerView = container
        container.applyState(
            document: document,
            assetDirectory: assetDirectory,
            pageIndex: pageIndex,
            isTwoPageSpread: isTwoPageSpread,
            isPresentation: isPresentation,
            backgroundColor: backgroundColor,
            isDarkAppearance: isDarkAppearance
        )
        return container
    }

    func updateUIView(_ container: ReaderSpreadContainerView, context: Context) {
        bridge.containerView = container
        container.applyState(
            document: document,
            assetDirectory: assetDirectory,
            pageIndex: pageIndex,
            isTwoPageSpread: isTwoPageSpread,
            isPresentation: isPresentation,
            backgroundColor: backgroundColor,
            isDarkAppearance: isDarkAppearance
        )
    }
}
