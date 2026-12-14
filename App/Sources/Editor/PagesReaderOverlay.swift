import SwiftUI
import UIKit
import PDFKit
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

/// Vector-PDF exports reused across Reading/Presentation sessions. Keyed by document id + modifiedAt,
/// so any edit forces one fresh export and otherwise re-entry is instant.
private enum PagesReaderPDFCache {
    static let cache = NSCache<NSString, NSData>()

    static func key(id: UUID, modifiedAt: Date) -> NSString {
        "\(id.uuidString)|\(modifiedAt.timeIntervalSince1970)" as NSString
    }
}

/// Full-screen reader used by Presentation and Reading Mode.
/// Renders the note through the vector-PDF pipeline and adapts Reading Mode
/// responsively: 2-page spread with center book-spine divider in Landscape,
/// 1 centered single page in Portrait, and 1 full-screen slide in Presentation.
struct PagesReaderOverlay: View {
    let document: VeritasDocument
    let assetDirectory: URL
    let palette: VeritasThemePalette
    let mode: PagesViewMode
    @Binding var currentPage: Int
    var isSplitOpen: Bool = false
    var onCopyLinkedExcerpt: ((_ pageIndex: Int, _ canvasRect: RectD, _ selectedTextBoxIDs: Set<UUID>, _ text: String) -> Void)? = nil
    var onSendExcerptToPage: ((_ pageIndex: Int, _ canvasRect: RectD, _ selectedTextBoxIDs: Set<UUID>, _ text: String) -> Void)? = nil
    var onSendExcerptToSplit: ((_ pageIndex: Int, _ canvasRect: RectD, _ selectedTextBoxIDs: Set<UUID>, _ text: String) -> Void)? = nil
    let onClose: () -> Void
    let onAnnotate: () -> Void

    @State private var readerPDF: PDFDocument?
    @State private var buildToken = UUID()
    @State private var showChrome = true
    @State private var showOverview = false
    @State private var pointerMode = false
    @State private var pointerLocation: CGPoint?
    @State private var hideWorkItem: DispatchWorkItem?
    @State private var isRebuilding = false
    @State private var pdfViewBridge = ReaderPDFViewBridge()
    @State private var readerSelection: ReaderTextSelection?
    @State private var selectionScope: ReaderSelectionScope = .word
    @State private var isDraggingSelectionAnchor = false
    @GestureState private var isAnchorDragGestureActive = false
    @State private var readerHandleDragBasePoint: CGPoint?
    @State private var lookupDictionaryTerm: PDFDictionaryLookupItem?
    @State private var readerToastMessage: String?
    @State private var readerToastTask: Task<Void, Never>?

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

                if let readerPDF {
                    ReaderPDFSurface(
                        pdf: readerPDF,
                        pageIndex: $currentPage,
                        isTwoPageSpread: isTwoPageSpread,
                        isPresentation: mode == .presentation,
                        backgroundColor: mode == .presentation ? .black : UIColor(palette.libraryBackground),
                        isDarkAppearance: palette.isDark,
                        bridge: pdfViewBridge
                    )
                    .ignoresSafeArea()
                } else {
                    ProgressView()
                        .tint(mode == .presentation ? .white : palette.accentBlue)
                }

                if !pointerMode {
                    // Tap / swipe surface: PDFViews are non-interactive so the overlay
                    // handles single tap (chrome/dismiss selection), double tap (text select),
                    // and horizontal swipes (gated so dragging selection anchors NEVER turns pages).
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
                                        .onEnded { _ in
                                            if readerSelection != nil {
                                                clearReaderSelection()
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
                            DragGesture(minimumDistance: 24, coordinateSpace: .local)
                                .onEnded { value in
                                    guard mode == .reading,
                                          !isDraggingSelectionAnchor,
                                          !isAnchorDragGestureActive else { return }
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

                if isRebuilding {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(mode == .presentation ? .white : palette.accentBlue)
                            Text("Updating pages…")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(mode == .presentation ? Color.white.opacity(0.85) : palette.primaryText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    .padding(.bottom, 84)
                    .transition(.opacity)
                    .zIndex(25)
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
            }
            .onChange(of: geo.size) { _, _ in
                if readerSelection != nil {
                    refreshReaderSelectionScreenRects()
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isRebuilding)
        .task(id: document.modifiedAt) {
            await buildReaderPDF()
        }
        .onAppear {
            scheduleAutoHide()
        }
        .onChange(of: currentPage) { _, _ in
            clearReaderSelection()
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
                                    Group {
                                        if let pdf = readerPDF, let page = pdf.page(at: idx) {
                                            Image(uiImage: page.thumbnail(of: CGSize(width: 190, height: 250), for: .cropBox))
                                                .resizable()
                                                .aspectRatio(contentMode: .fit)
                                        } else {
                                            Rectangle().fill(palette.cardBackground)
                                        }
                                    }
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

    private func buildReaderPDF() async {
        let token = UUID()
        buildToken = token
        let cacheKey = PagesReaderPDFCache.key(id: document.id, modifiedAt: document.modifiedAt)
        if let cached = PagesReaderPDFCache.cache.object(forKey: cacheKey) {
            if readerPDF == nil {
                readerPDF = PDFDocument(data: cached as Data)
            }
            isRebuilding = false
            return
        }
        let hasExistingPDF = readerPDF != nil
        if hasExistingPDF { isRebuilding = true }
        defer { if hasExistingPDF { isRebuilding = false } }
        var doc = document
        doc.sanitizeCanvasElements()
        let dir = assetDirectory
        let data = await Task.detached(priority: .userInitiated) {
            PDFAndExportManager.exportVectorPDF(
                document: doc,
                assetDirectory: dir,
                contentMatchesTheme: true,
                skipBlankPages: false
            )
        }.value
        guard !Task.isCancelled, buildToken == token else { return }
        PagesReaderPDFCache.cache.setObject(data as NSData, forKey: cacheKey)
        readerPDF = PDFDocument(data: data)
    }

    // MARK: - Book Reading Mode Text Selection & Draggable Anchors

    private func resetAnchorDragLock() {
        isDraggingSelectionAnchor = false
        readerHandleDragBasePoint = nil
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
            y += document.pages[i].height + 16.0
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
                }
            }
        }

        let startEdgeScreen = CGPoint(x: wScreenRects.first!.minX + 2, y: wScreenRects.first!.midY)
        let endEdgeScreen = CGPoint(x: wScreenRects.last!.maxX - 2, y: wScreenRects.last!.midY)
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
            paragraphLabel: "Paragraph",
            pdfStartPoint: startPDFPt,
            pdfEndPoint: endPDFPt,
            textBoxID: nil,
            textBoxStartOffset: nil,
            textBoxEndOffset: nil
        )
        selectionScope = .word
    }

    private func updateAnchorSelectionDrag(isStartHandle: Bool, toContainerPoint pt: CGPoint) {
        guard var sel = readerSelection,
              let containerView = pdfViewBridge.containerView,
              let target = pdfViewBridge.target(forPageIndex: sel.pageIndex) else { return }
        let pdfView = target.pdfView
        let pdfPage = target.pdfPage
        let pRect = pageCanvasRect(for: sel.pageIndex)

        if let boxID = sel.textBoxID,
           let box = document.textBoxes.first(where: { $0.id == boxID }) {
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

        // PDF text range drag
        let activeScreenRects = sel.screenRects(for: selectionScope)
        let fallbackStart = activeScreenRects.first.map {
            pdfPoint(fromContainerPoint: CGPoint(x: $0.minX + 2, y: $0.midY), pdfView: pdfView, pdfPage: pdfPage, container: containerView)
        } ?? .zero
        let fallbackEnd = activeScreenRects.last.map {
            pdfPoint(fromContainerPoint: CGPoint(x: $0.maxX - 2, y: $0.midY), pdfView: pdfView, pdfPage: pdfPage, container: containerView)
        } ?? .zero

        let movingPDFPt = pdfPoint(fromContainerPoint: pt, pdfView: pdfView, pdfPage: pdfPage, container: containerView)
        let startPDF = isStartHandle ? movingPDFPt : (sel.pdfStartPoint ?? fallbackStart)
        let endPDF = isStartHandle ? (sel.pdfEndPoint ?? fallbackEnd) : movingPDFPt

        guard let rangeSel = pdfPage.selection(from: startPDF, to: endPDF),
              let rawStr = rangeSel.string else { return }
        let cleaned = PDFAndExportManager.cleanExtractedExcerptText(rawStr)
        let sRects = screenRects(for: rangeSel, on: pdfPage, in: pdfView, container: containerView)
        guard !cleaned.isEmpty, !sRects.isEmpty else { return }

        sel.pdfStartPoint = startPDF
        sel.pdfEndPoint = endPDF
        sel.customText = cleaned
        sel.customScreenRects = sRects
        sel.customCanvasRect = canvasRect(for: rangeSel.bounds(for: pdfPage), on: pdfPage, pageCanvasRect: pRect)
        readerSelection = sel
    }

    private func normalizeAnchorEndpointsAfterDrag() {
        guard var sel = readerSelection,
              let containerView = pdfViewBridge.containerView,
              let target = pdfViewBridge.target(forPageIndex: sel.pageIndex) else { return }
        if let s = sel.textBoxStartOffset, let e = sel.textBoxEndOffset, s > e {
            sel.textBoxStartOffset = e
            sel.textBoxEndOffset = s
            readerSelection = sel
            return
        }
        let rects = sel.screenRects(for: selectionScope)
        if let f = rects.first, let l = rects.last {
            sel.pdfStartPoint = pdfPoint(fromContainerPoint: CGPoint(x: f.minX + 2, y: f.midY), pdfView: target.pdfView, pdfPage: target.pdfPage, container: containerView)
            sel.pdfEndPoint = pdfPoint(fromContainerPoint: CGPoint(x: l.maxX - 2, y: l.midY), pdfView: target.pdfView, pdfPage: target.pdfPage, container: containerView)
            readerSelection = sel
        }
    }

    private func refreshReaderSelectionScreenRects() {
        guard var sel = readerSelection,
              let containerView = pdfViewBridge.containerView,
              let target = pdfViewBridge.target(forPageIndex: sel.pageIndex) else { return }
        if let startPDF = sel.pdfStartPoint, let endPDF = sel.pdfEndPoint,
           let rangeSel = target.pdfPage.selection(from: startPDF, to: endPDF) {
            let rects = screenRects(for: rangeSel, on: target.pdfPage, in: target.pdfView, container: containerView)
            if !rects.isEmpty {
                sel.customScreenRects = rects
                readerSelection = sel
            }
        } else if let boxID = sel.textBoxID,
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
        let firstRect = activeRects.first
        let lastRect = activeRects.last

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
                let showAbove = unionRect.minY > 128
                let pillY = showAbove
                    ? max(66, unionRect.minY - 36)
                    : min(max(96, containerSize.height - 96), unionRect.maxY + 40)
                let pillX = max(175, min(max(175, containerSize.width - 175), unionRect.midX))

                readerSelectionPill(
                    sel: sel,
                    activeText: activeText,
                    activeCanvasRect: activeCanvasRect
                )
                .position(x: pillX, y: pillY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func readerSelectionPill(
        sel: ReaderTextSelection,
        activeText: String,
        activeCanvasRect: RectD
    ) -> some View {
        let singleWordLookupTerm = activeText
            .components(separatedBy: .whitespacesAndNewlines)
            .first?
            .trimmingCharacters(in: .punctuationCharacters) ?? ""
        let canLookUp = !singleWordLookupTerm.isEmpty
            && activeText.split(whereSeparator: { $0.isWhitespace }).count <= 3
            && UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: singleWordLookupTerm)

        return HStack(spacing: 10) {
            Text(activeText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .frame(maxWidth: 120)

            Button {
                VeritasEditorClipboard.shared.copyPlainText(activeText)
                showReaderToast("Copied text")
                clearReaderSelection()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)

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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentBlue)
                }
            }

            if canLookUp {
                Button {
                    lookupDictionaryTerm = PDFDictionaryLookupItem(term: singleWordLookupTerm)
                } label: {
                    Label("Look Up", systemImage: "book")
                        .font(.caption.weight(.semibold))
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
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.right.doc.on.clipboard")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Excerpt")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(palette.accentBadgeForeground)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(palette.accentBadgeBackground, in: Capsule())
            }

            Button {
                clearReaderSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 3)
        .fixedSize()
    }
}

private enum ReaderSelectionScope: Equatable {
    case word, line, paragraph
}

private struct ReaderTextSelection {
    let pageIndex: Int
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
    let paragraphLabel: String

    // Draggable anchor state (both PDFKit range & typed NoteTextBox character offsets)
    var pdfStartPoint: CGPoint?
    var pdfEndPoint: CGPoint?
    var textBoxID: UUID?
    var textBoxStartOffset: Int?
    var textBoxEndOffset: Int?
    var customText: String? = nil
    var customScreenRects: [CGRect]? = nil
    var customCanvasRect: RectD? = nil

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

/// Hosts either a single maximized `PDFView` (Portrait Reading Mode & Presentation)
/// or a side-by-side 2-page book spread with a subtle center book-spine shadow/divider
/// and balanced blank placeholder on odd trailing pages (Landscape Reading Mode).
private final class ReaderSpreadContainerView: UIView {
    let leftPDFView = PDFView()
    let rightPDFView = PDFView()
    private let spineView = UIView()
    private let spineGradient = CAGradientLayer()
    private let spineHairline = CALayer()
    private let rightPlaceholderView = UIView()

    var pdfDocument: PDFDocument?
    var isTwoPageSpread: Bool = false
    var isPresentation: Bool = false
    var displayedPageIndex: Int = 0
    var isDarkAppearance: Bool = false
    private var lastLayoutSize: CGSize = .zero
    private var needsScaleRefit: Bool = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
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
        pdf: PDFDocument,
        pageIndex: Int,
        isTwoPageSpread: Bool,
        isPresentation: Bool,
        backgroundColor: UIColor,
        isDarkAppearance: Bool
    ) {
        self.backgroundColor = backgroundColor
        let spreadChanged = (self.isTwoPageSpread != isTwoPageSpread)
        let docChanged = (self.pdfDocument !== pdf)
        let pageChanged = (self.displayedPageIndex != pageIndex)
        let themeChanged = (self.isDarkAppearance != isDarkAppearance)

        self.pdfDocument = pdf
        self.isTwoPageSpread = isTwoPageSpread
        self.isPresentation = isPresentation
        self.displayedPageIndex = pageIndex
        self.isDarkAppearance = isDarkAppearance

        if themeChanged {
            updateSpineAppearance()
        }

        if docChanged {
            leftPDFView.document = pdf
            rightPDFView.document = pdf
        }

        let count = max(1, pdf.pageCount)
        let safeIdx = max(0, min(pageIndex, count - 1))
        let leftIdx = isTwoPageSpread ? (safeIdx - (safeIdx % 2)) : safeIdx
        let rightIdx = leftIdx + 1

        if let leftPage = pdf.page(at: leftIdx) {
            if leftPDFView.currentPage !== leftPage || docChanged || spreadChanged || pageChanged {
                leftPDFView.go(to: leftPage)
            }
        }
        if isTwoPageSpread && rightIdx < pdf.pageCount, let rightPage = pdf.page(at: rightIdx) {
            if rightPDFView.currentPage !== rightPage || docChanged || spreadChanged || pageChanged {
                rightPDFView.go(to: rightPage)
            }
        }

        if spreadChanged || docChanged || pageChanged {
            needsScaleRefit = true
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sizeChanged = bounds.size != lastLayoutSize
        lastLayoutSize = bounds.size

        guard bounds.width > 1, bounds.height > 1 else { return }

        if isTwoPageSpread {
            let padX: CGFloat = 14
            let padY: CGFloat = 12
            let spineW: CGFloat = 14
            let usableW = max(80, bounds.width - padX * 2 - spineW)
            let halfW = floor(usableW * 0.5)
            let availH = max(80, bounds.height - padY * 2)

            leftPDFView.frame = CGRect(x: padX, y: padY, width: halfW, height: availH)
            spineView.frame = CGRect(x: padX + halfW, y: padY, width: spineW, height: availH)
            spineView.isHidden = false
            spineGradient.frame = spineView.bounds
            spineHairline.frame = CGRect(x: floor(spineView.bounds.width * 0.5), y: 0, width: 1, height: spineView.bounds.height)

            let rightX = padX + halfW + spineW
            let rightW = max(40, bounds.width - rightX - padX)
            let leftIdx = max(0, min(displayedPageIndex, max(0, (pdfDocument?.pageCount ?? 1) - 1)))
            let spreadStart = leftIdx - (leftIdx % 2)
            let hasRight = (spreadStart + 1) < (pdfDocument?.pageCount ?? 0)

            if hasRight {
                rightPDFView.frame = CGRect(x: rightX, y: padY, width: rightW, height: availH)
                rightPDFView.isHidden = false
                rightPlaceholderView.isHidden = true
            } else {
                rightPDFView.isHidden = true
                rightPlaceholderView.isHidden = false
                // Match left page aspect ratio cleanly for the right placeholder
                let leftAspect: CGFloat = {
                    guard let p = pdfDocument?.page(at: spreadStart) else { return 612.0 / 792.0 }
                    let crop = p.bounds(for: .cropBox)
                    let rot = (p.rotation % 180 != 0)
                    let uw = rot ? crop.height : crop.width
                    let uh = rot ? crop.width : crop.height
                    return max(0.25, min(4.0, uw / max(1, uh)))
                }()
                let fitW = min(rightW, availH * leftAspect)
                let fitH = fitW / leftAspect
                rightPlaceholderView.frame = CGRect(
                    x: rightX + (rightW - fitW) * 0.5,
                    y: padY + (availH - fitH) * 0.5,
                    width: fitW,
                    height: fitH
                )
            }
        } else {
            let insetX: CGFloat = isPresentation ? 0 : 8
            let insetY: CGFloat = isPresentation ? 0 : 8
            leftPDFView.frame = bounds.insetBy(dx: insetX, dy: insetY)
            spineView.isHidden = true
            rightPDFView.isHidden = true
            rightPlaceholderView.isHidden = true
        }

        if sizeChanged || needsScaleRefit {
            needsScaleRefit = false
            refitScales()
        }
    }

    private func refitScales() {
        for pv in [leftPDFView, rightPDFView] where !pv.isHidden {
            pv.autoScales = true
            let fit = pv.scaleFactorForSizeToFit
            if fit.isFinite && fit > 0.01 {
                pv.minScaleFactor = fit
                pv.scaleFactor = fit
            }
        }
    }

    func hitTestPage(at containerPoint: CGPoint) -> (pdfView: PDFView, pdfPage: PDFPage, pageIndex: Int)? {
        guard let pdf = pdfDocument else { return nil }
        if isTwoPageSpread && !rightPDFView.isHidden && rightPDFView.frame.contains(containerPoint),
           let rightPage = rightPDFView.currentPage {
            let idx = pdf.index(for: rightPage)
            return (rightPDFView, rightPage, idx)
        }
        if leftPDFView.frame.contains(containerPoint), let leftPage = leftPDFView.currentPage {
            let idx = pdf.index(for: leftPage)
            return (leftPDFView, leftPage, idx)
        }
        return nil
    }

    func target(forPageIndex pageIndex: Int) -> (pdfView: PDFView, pdfPage: PDFPage)? {
        guard let pdf = pdfDocument, let page = pdf.page(at: pageIndex) else { return nil }
        if isTwoPageSpread && !rightPDFView.isHidden,
           let rightPage = rightPDFView.currentPage,
           pdf.index(for: rightPage) == pageIndex {
            return (rightPDFView, rightPage)
        }
        return (leftPDFView, page)
    }
}

private struct ReaderPDFSurface: UIViewRepresentable {
    let pdf: PDFDocument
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
            pdf: pdf,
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
            pdf: pdf,
            pageIndex: pageIndex,
            isTwoPageSpread: isTwoPageSpread,
            isPresentation: isPresentation,
            backgroundColor: backgroundColor,
            isDarkAppearance: isDarkAppearance
        )
    }
}
