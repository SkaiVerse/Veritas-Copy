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

/// Vector-PDF exports reused across Reading/Presentation sessions. The state
/// dies with the overlay, so without this cache every re-entry re-exported the
/// whole note (seconds on large documents). Keyed by document id + modifiedAt,
/// so any edit (e.g. ink added while annotating) forces exactly one fresh
/// export and otherwise re-entry is instant.
private enum PagesReaderPDFCache {
    static let cache = NSCache<NSString, NSData>()

    static func key(id: UUID, modifiedAt: Date) -> NSString {
        "\(id.uuidString)|\(modifiedAt.timeIntervalSince1970)" as NSString
    }
}

/// Full-screen reader used by Presentation and Reading Mode.
/// It renders the note through the same vector-PDF pipeline as export, so PDF
/// text layers and typed note text stay crisp in both modes. Reading Mode works
/// exactly like Presentation but pages through two-page spreads like a book.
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
    /// True while a fresh export runs on top of an already-visible PDF (e.g.
    /// after annotating and resuming), so the reader explains why the newest ink
    /// isn't on the rendered pages yet instead of looking broken.
    @State private var isRebuilding = false
    @State private var pdfViewBridge = ReaderPDFViewBridge()
    @State private var readerSelection: ReaderTextSelection?
    @State private var selectionScope: ReaderSelectionScope = .word
    @State private var lookupDictionaryTerm: PDFDictionaryLookupItem?
    @State private var readerToastMessage: String?
    @State private var readerToastTask: Task<Void, Never>?

    private var pageCount: Int { max(document.pages.count, 1) }
    private var safePage: Int { max(0, min(currentPage, pageCount - 1)) }

    /// Reading Mode pages through two-page spreads, so prev/next advance a full
    /// spread; Presentation advances a single page.
    private var navigationStep: Int { mode == .reading ? 2 : 1 }

    /// Two-page spread indicator for Reading Mode, e.g. "1–2 / 12". PDFKit pairs
    /// pages evenly (0–1, 2–3, …) in `.twoUp` mode; a lone trailing page on an
    /// odd-count document falls back to the plain "11 / 11" form.
    private var spreadLabel: String {
        let start = safePage - (safePage % 2)
        let end = min(start + 1, pageCount - 1)
        if start == end {
            return "\(start + 1) / \(pageCount)"
        }
        return "\(start + 1)–\(end + 1) / \(pageCount)"
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                (mode == .presentation ? Color.black : palette.libraryBackground)
                    .ignoresSafeArea()

                if let readerPDF {
                    ReaderPDFSurface(
                        pdf: readerPDF,
                        pageIndex: $currentPage,
                        readingMode: mode == .reading,
                        backgroundColor: mode == .presentation ? .black : UIColor(palette.libraryBackground),
                        bridge: pdfViewBridge
                    )
                    .ignoresSafeArea()
                } else {
                    ProgressView()
                        .tint(mode == .presentation ? .white : palette.accentBlue)
                }

                if !pointerMode {
                    // Tap surface for both Presentation and Reading Mode: the PDFView
                    // is non-interactive in both, so single taps clear any active text
                    // selection or toggle chrome, double-taps in Reading Mode select
                    // typed or PDF text, and horizontal swipes turn spreads like a book.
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
                                    guard mode == .reading else { return }
                                    let dx = value.translation.width
                                    let dy = value.translation.height
                                    guard abs(dx) > abs(dy) * 1.15 else { return }
                                    let predicted = abs(value.predictedEndTranslation.width)
                                    guard abs(dx) >= 44 || predicted >= 90 else { return }
                                    clearReaderSelection()
                                    if dx < 0 {
                                        goToNextPageOrSpread()
                                    } else {
                                        goToPreviousPageOrSpread()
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
                    chrome
                }

                if showOverview {
                    overview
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
        .sheet(item: $lookupDictionaryTerm) { item in
            PDFDictionaryLookupSheet(term: item.term)
        }
        .onDisappear {
            hideWorkItem?.cancel()
            hideWorkItem = nil
        }
    }

    // MARK: - Chrome

    private var chrome: some View {
        VStack {
            HStack(spacing: 10) {
                chromeButton("xmark", help: "Close") { onClose() }

                Text(mode == .presentation ? "Presentation" : "Reading Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mode == .presentation ? Color.white.opacity(0.85) : palette.secondaryText)

                Spacer()

                Text(mode == .reading ? spreadLabel : "\(safePage + 1) / \(pageCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(mode == .presentation ? .white : palette.primaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                // Reading Mode mirrors Presentation chrome exactly; the only
                // difference is the two-page spread surface underneath.
                // Toggling the Laser Pointer on keeps the chrome pinned (no auto
                // hide) so the same button always stays tappable to toggle
                // back out — pointer mode used to strand the user once the
                // chrome faded away and taps only moved the laser dot.
                chromeIconButton(active: pointerMode, help: "Laser Pointer") {
                    pointerMode.toggle()
                    if !pointerMode { pointerLocation = nil }
                } icon: {
                    ToolbarVectorIcon.pointer
                        .scaleEffect(0.85)
                }
                // Page Overview in both modes: Reading Mode needs the same jump
                // navigation as slides on long documents.
                chromeButton("square.grid.2x2", help: "Page Overview") { showOverview = true }

                chromeButton("pencil.tip.crop.circle", help: "Show / Hide Annotation Tools") { onAnnotate() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            Spacer()

            HStack(spacing: 14) {
                chromeButton("backward.end.fill", help: "First Page") { goTo(0) }
                chromeButton("chevron.left", help: mode == .reading ? "Previous Spread" : "Previous Page") { goToPreviousPageOrSpread() }
                chromeButton("chevron.right", help: mode == .reading ? "Next Spread" : "Next Page") { goToNextPageOrSpread() }
                chromeButton("forward.end.fill", help: "Last Page") { goTo(pageCount - 1) }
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

    private var overview: some View {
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
                            Button {
                                // Align to the left page of the spread in Reading
                                // Mode so the chosen page is always on-screen.
                                currentPage = mode == .reading ? idx - (idx % 2) : idx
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
                                            .stroke(idx == safePage ? palette.accentBlue : palette.pillBorder,
                                                    lineWidth: idx == safePage ? 2 : 1)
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

    // MARK: - Behaviour

    private func goTo(_ index: Int) {
        currentPage = max(0, min(index, pageCount - 1))
    }

    private func goToNextPageOrSpread() {
        if mode == .reading {
            let spreadStart = safePage - (safePage % 2)
            let nextSpread = spreadStart + 2
            guard nextSpread < pageCount else { return }
            goTo(nextSpread)
        } else {
            goTo(safePage + 1)
        }
    }

    private func goToPreviousPageOrSpread() {
        if mode == .reading {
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
        // Laser Pointer (hand) mode pins the chrome: with the surface
        // consuming taps as pointer moves, an auto-hidden chrome would leave
        // no way to toggle the mode back off.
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
        // A cached export for this exact document revision renders instantly —
        // re-entering Reading mode must not re-export the whole note.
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
        // Render off the main actor and hand back `Data` (Sendable); the
        // PDFKit object is created back on the main actor.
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

    // MARK: - Book Reading Mode Text Selection

    private func clearReaderSelection() {
        readerSelection = nil
        selectionScope = .word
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

    private func pdfRect(for cRect: RectD, pageCanvasRect pRect: RectD, on pdfPage: PDFPage) -> CGRect {
        let cropBounds = pdfPage.bounds(for: .cropBox)
        let cropTx = pdfPage.transform(for: .cropBox)
        let upBounds = cropBounds.applying(cropTx)
        let nx = max(0.0, min(1.0, (cRect.x - pRect.x) / max(1.0, pRect.width)))
        let ny = max(0.0, min(1.0, (cRect.y - pRect.y) / max(1.0, pRect.height)))
        let nw = max(0.005, min(1.0 - nx, cRect.width / max(1.0, pRect.width)))
        let nh = max(0.005, min(1.0 - ny, cRect.height / max(1.0, pRect.height)))
        let upRect = CGRect(
            x: upBounds.minX + nx * upBounds.width,
            y: upBounds.minY + (1.0 - ny - nh) * upBounds.height,
            width: nw * upBounds.width,
            height: nh * upBounds.height
        )
        return upRect.applying(cropTx.inverted())
    }

    private func screenRects(for selection: PDFSelection, on pdfPage: PDFPage, in pdfView: PDFView) -> [CGRect] {
        let lineSels = selection.selectionsByLine()
        let raw: [CGRect] = (lineSels.isEmpty ? [selection] : lineSels).compactMap { sub in
            let b = sub.bounds(for: pdfPage)
            guard !b.isNull, !b.isEmpty, b.width > 0.2, b.height > 0.2 else { return nil }
            let converted = pdfView.convert(b, from: pdfPage)
            return converted.isNull || converted.isEmpty ? nil : converted
        }
        return raw.sorted { (abs($0.minY - $1.minY) > 3) ? ($0.minY < $1.minY) : ($0.minX < $1.minX) }
    }

    private func handleReadingDoubleTap(at location: CGPoint) {
        guard let pdfView = pdfViewBridge.pdfView,
              let pdfDoc = pdfView.document else { return }

        let ptInPDF = location
        guard let hitPage = pdfView.page(for: ptInPDF, nearest: false) else {
            clearReaderSelection()
            return
        }
        let pageIdx = pdfDoc.index(for: hitPage)
        guard pageIdx >= 0, pageIdx < document.pages.count else {
            clearReaderSelection()
            return
        }

        let pRect = pageCanvasRect(for: pageIdx)
        let pagePt = pdfView.convert(ptInPDF, to: hitPage)
        let cropBounds = hitPage.bounds(for: .cropBox)
        let cropTx = hitPage.transform(for: .cropBox)
        let upBounds = cropBounds.applying(cropTx)
        let upPt = pagePt.applying(cropTx)
        let nx = max(0.0, min(1.0, Double(upPt.x - upBounds.minX) / max(1.0, Double(upBounds.width))))
        let ny = max(0.0, min(1.0, 1.0 - Double(upPt.y - upBounds.minY) / max(1.0, Double(upBounds.height))))
        let canvasPt = Vec2(pRect.x + nx * pRect.width, pRect.y + ny * pRect.height)

        let hitTextBox = document.textBoxes.last { box in
            let matchesPage = (box.pageIndex == pageIdx) || pRect.intersects(box.rect)
            return matchesPage
                && !box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && box.rect.insetBy(dx: -4, dy: -4).contains(canvasPt)
        }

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

        if let box = hitTextBox {
            let cleanBoxText = PDFAndExportManager.cleanExtractedExcerptText(box.text)
            let boxPDFRect = pdfRect(for: box.rect, pageCanvasRect: pRect, on: hitPage)
            let boxScreenRect = pdfView.convert(boxPDFRect, from: hitPage)

            let wordText: String
            let wordScreenRects: [CGRect]
            let wordCanvasRect: RectD
            if let wSel = wordSel,
               let rawW = wSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawW.isEmpty {
                let wBounds = wSel.bounds(for: hitPage)
                let wCanvas = canvasRect(for: wBounds, on: hitPage, pageCanvasRect: pRect)
                if wCanvas.intersects(box.rect.insetBy(dx: -6, dy: -6)) {
                    wordText = PDFAndExportManager.cleanExtractedExcerptText(rawW)
                    let sRects = screenRects(for: wSel, on: hitPage, in: pdfView)
                    wordScreenRects = sRects.isEmpty ? [boxScreenRect] : sRects
                    wordCanvasRect = wCanvas
                } else {
                    wordText = cleanBoxText
                    wordScreenRects = [boxScreenRect]
                    wordCanvasRect = box.rect
                }
            } else {
                wordText = cleanBoxText
                wordScreenRects = [boxScreenRect]
                wordCanvasRect = box.rect
            }

            var lineText: String? = nil
            var lineRects: [CGRect]? = nil
            var lineCanvasRect: RectD? = nil
            if let lSel = hitPage.selectionForLine(at: chosenProbe),
               let rawL = lSel.string {
                let cleanedL = PDFAndExportManager.cleanExtractedExcerptText(rawL)
                let lBounds = lSel.bounds(for: hitPage)
                let lCanvas = canvasRect(for: lBounds, on: hitPage, pageCanvasRect: pRect)
                if !cleanedL.isEmpty && cleanedL != wordText && lCanvas.intersects(box.rect.insetBy(dx: -6, dy: -6)) {
                    lineText = cleanedL
                    lineRects = screenRects(for: lSel, on: hitPage, in: pdfView)
                    lineCanvasRect = lCanvas
                }
            }

            let boxDiffers = cleanBoxText != wordText && cleanBoxText != (lineText ?? "")
            readerSelection = ReaderTextSelection(
                pageIndex: pageIdx,
                selectedTextBoxIDs: [box.id],
                wordText: wordText,
                wordScreenRects: wordScreenRects,
                wordCanvasRect: wordCanvasRect,
                lineText: lineText,
                lineScreenRects: lineRects,
                lineCanvasRect: lineCanvasRect,
                paragraphText: boxDiffers ? cleanBoxText : nil,
                paragraphScreenRects: boxDiffers ? [boxScreenRect] : nil,
                paragraphCanvasRect: boxDiffers ? box.rect : nil,
                paragraphLabel: "Box"
            )
            selectionScope = .word
            return
        }

        guard let wSel = wordSel,
              let rawW = wSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawW.isEmpty else {
            clearReaderSelection()
            return
        }

        let cleanedWord = PDFAndExportManager.cleanExtractedExcerptText(rawW)
        let wBounds = wSel.bounds(for: hitPage)
        let wScreenRects = screenRects(for: wSel, on: hitPage, in: pdfView)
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
            let sRects = screenRects(for: lSel, on: hitPage, in: pdfView)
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
                let pRects = screenRects(for: pSel, on: hitPage, in: pdfView)
                if !cleanedP.isEmpty && !pRects.isEmpty && cleanedP != (lineText ?? cleanedWord) {
                    paraText = cleanedP
                    paraRects = pRects
                    paraCanvasRect = canvasRect(for: pSel.bounds(for: hitPage), on: hitPage, pageCanvasRect: pRect)
                }
            }
        }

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
            paragraphLabel: "Paragraph"
        )
        selectionScope = .word
    }

    @ViewBuilder
    private func readerSelectionOverlay(_ sel: ReaderTextSelection, containerSize: CGSize) -> some View {
        let activeRects = sel.screenRects(for: selectionScope)
        let activeText = sel.text(for: selectionScope)
        let activeCanvasRect = sel.canvasRect(for: selectionScope)
        let unionRect = activeRects.reduce(CGRect.null) { $0.union($1) }

        ZStack(alignment: .topLeading) {
            ForEach(Array(activeRects.enumerated()), id: \.offset) { idx, rect in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(palette.accentBlue.opacity(0.24))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(palette.accentBlue.opacity(0.92), lineWidth: 1.5)
                    )
                    .frame(width: max(8, rect.width + 4), height: max(12, rect.height + 2))
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)

                if idx == 0 {
                    Circle()
                        .fill(palette.accentBlue)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .position(x: rect.minX - 2, y: rect.minY)
                        .allowsHitTesting(false)
                }
                if idx == activeRects.count - 1 {
                    Circle()
                        .fill(palette.accentBlue)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .position(x: rect.maxX + 2, y: rect.maxY)
                        .allowsHitTesting(false)
                }
            }

            if !unionRect.isNull {
                let showAbove = unionRect.minY > 120
                let pillY = showAbove
                    ? max(66, unionRect.minY - 30)
                    : min(max(96, containerSize.height - 96), unionRect.maxY + 34)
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

            if sel.hasLineOption || sel.hasParagraphOption {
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
        switch scope {
        case .word: return wordText
        case .line: return lineText ?? wordText
        case .paragraph: return paragraphText ?? lineText ?? wordText
        }
    }

    func screenRects(for scope: ReaderSelectionScope) -> [CGRect] {
        switch scope {
        case .word: return wordScreenRects
        case .line: return lineScreenRects ?? wordScreenRects
        case .paragraph: return paragraphScreenRects ?? lineScreenRects ?? wordScreenRects
        }
    }

    func canvasRect(for scope: ReaderSelectionScope) -> RectD {
        switch scope {
        case .word: return wordCanvasRect
        case .line: return lineCanvasRect ?? wordCanvasRect
        case .paragraph: return paragraphCanvasRect ?? lineCanvasRect ?? wordCanvasRect
        }
    }
}

private final class ReaderPDFViewBridge {
    weak var pdfView: PDFView?
}

/// PDFKit host. Both modes are non-interactive so the overlay owns every touch
/// (tap toggles chrome, chrome buttons and the laser pointer navigate):
/// Presentation pages one slide at a time, Reading Mode pages through two-page
/// spreads laid out like an open book.
private struct ReaderPDFSurface: UIViewRepresentable {
    let pdf: PDFDocument
    @Binding var pageIndex: Int
    let readingMode: Bool
    let backgroundColor: UIColor
    let bridge: ReaderPDFViewBridge

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = pdf
        view.autoScales = true
        view.backgroundColor = backgroundColor
        context.coordinator.applyMode(to: view, readingMode: readingMode)
        context.coordinator.view = view
        bridge.pdfView = view
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
        bridge.pdfView = view
        if view.document !== pdf {
            view.document = pdf
            context.coordinator.lastReportedPageIndex = nil
        }
        view.backgroundColor = backgroundColor
        context.coordinator.applyMode(to: view, readingMode: readingMode)
        let count = max(pdf.pageCount, 1)
        let target = max(0, min(pageIndex, count - 1))
        guard let current = view.currentPage, view.document === pdf else {
            if let page = pdf.page(at: target) {
                view.go(to: page)
            }
            return
        }
        let currentIndex = pdf.index(for: current)
        // The PDFView itself reported this page (user scrolling in continuous
        // mode), so it is already on screen. Jumping again would yank the
        // scroll out from under the user's gesture.
        guard currentIndex != target,
              context.coordinator.lastReportedPageIndex != target,
              let page = pdf.page(at: target) else { return }
        view.go(to: page)
    }

    final class Coordinator {
        var parent: ReaderPDFSurface
        weak var view: PDFView?
        /// Last page index the PDFView reported via `.PDFViewPageChanged`.
        /// Lets `updateUIView` tell reader-initiated scrolling apart from
        /// external navigation (chrome buttons, editor page index) and never
        /// fight an in-flight scroll gesture.
        var lastReportedPageIndex: Int?
        private var lastAppliedReadingMode: Bool?
        private var observer: NSObjectProtocol?

        init(parent: ReaderPDFSurface) {
            self.parent = parent
            self.observer = nil
            self.observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self,
                      let changed = note.object as? PDFView,
                      changed === self.view,
                      let doc = changed.document,
                      let current = changed.currentPage else { return }
                let idx = doc.index(for: current)
                guard idx >= 0 else { return }
                self.lastReportedPageIndex = idx
                if idx != self.parent.pageIndex {
                    self.parent.pageIndex = idx
                }
            }
        }

        func applyMode(to view: PDFView, readingMode: Bool) {
            // Reassigning displayMode forces a PDFView relayout, so only touch
            // these when the mode actually changed.
            guard lastAppliedReadingMode != readingMode else { return }
            lastAppliedReadingMode = readingMode
            view.displaysPageBreaks = readingMode
            // Reading Mode = Presentation behavior with a two-page spread:
            // horizontal, one spread at a time, overlay-driven navigation.
            view.displayMode = readingMode ? .twoUp : .singlePage
            view.displayDirection = .horizontal
            view.isUserInteractionEnabled = false
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
