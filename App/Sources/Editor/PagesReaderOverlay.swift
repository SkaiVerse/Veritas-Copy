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
        ZStack {
            (mode == .presentation ? Color.black : palette.libraryBackground)
                .ignoresSafeArea()

            if let readerPDF {
                ReaderPDFSurface(
                    pdf: readerPDF,
                    pageIndex: $currentPage,
                    readingMode: mode == .reading,
                    backgroundColor: mode == .presentation ? .black : UIColor(palette.libraryBackground)
                )
                .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(mode == .presentation ? .white : palette.accentBlue)
            }

            if !pointerMode {
                // Tap surface for both Presentation and Reading Mode: the PDFView
                // is non-interactive in both, so taps toggle the chrome and
                // horizontal swipes in Reading Mode turn spreads like a book.
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showChrome.toggle()
                        }
                        scheduleAutoHide()
                    }
                    .gesture(
                        DragGesture(minimumDistance: 24, coordinateSpace: .local)
                            .onEnded { value in
                                guard mode == .reading else { return }
                                let dx = value.translation.width
                                let dy = value.translation.height
                                guard abs(dx) > abs(dy) * 1.15 else { return }
                                let predicted = abs(value.predictedEndTranslation.width)
                                guard abs(dx) >= 44 || predicted >= 90 else { return }
                                if dx < 0 {
                                    goToNextPageOrSpread()
                                } else {
                                    goToPreviousPageOrSpread()
                                }
                            }
                    )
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

            if showChrome {
                chrome
            }

            if showOverview {
                overview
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
            if showChrome {
                scheduleAutoHide()
            }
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
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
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
