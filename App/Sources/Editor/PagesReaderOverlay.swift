import SwiftUI
import UIKit
import PDFKit
import DocumentModel

/// Editing / Presentation / Book Reading switcher for Pages Canvas notes.
enum PagesViewMode: String, CaseIterable, Identifiable {
    case editing
    case presentation
    case reading

    var id: String { rawValue }

    var title: String {
        switch self {
        case .editing: return "Editing"
        case .presentation: return "Presentation"
        case .reading: return "Book Reading"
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

/// Full-screen reader used by Presentation and Book Reading modes.
/// It renders the note through the same vector-PDF pipeline as export, so PDF
/// text layers and typed note text stay selectable/copyable in Reading mode.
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

    private var pageCount: Int { max(document.pages.count, 1) }
    private var safePage: Int { max(0, min(currentPage, pageCount - 1)) }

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

            if mode == .presentation && !pointerMode {
                // Presentation-only tap surface so PDFKit text selection in
                // Reading mode keeps receiving every touch.
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showChrome.toggle()
                        }
                        scheduleAutoHide()
                    }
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

            if showChrome {
                chrome
            }

            if showOverview {
                overview
            }
        }
        .task(id: document.modifiedAt) {
            await buildReaderPDF()
        }
        .onAppear {
            scheduleAutoHide()
        }
        .onChange(of: currentPage) { _, _ in
            scheduleAutoHide()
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

                Text(mode == .presentation ? "Presentation" : "Book Reading")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mode == .presentation ? Color.white.opacity(0.85) : palette.secondaryText)

                Spacer()

                Text("\(safePage + 1) / \(pageCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(mode == .presentation ? .white : palette.primaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                if mode == .presentation {
                    chromeButton("hand.point.up.left.fill", active: pointerMode, help: "Laser Pointer") {
                        pointerMode.toggle()
                        if !pointerMode { pointerLocation = nil }
                    }
                    chromeButton("square.grid.2x2", help: "Slide Overview") { showOverview = true }
                }

                chromeButton("pencil.tip.crop.circle", help: "Show / Hide Annotation Tools") { onAnnotate() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            Spacer()

            HStack(spacing: 14) {
                chromeButton("backward.end.fill", help: "First Page") { goTo(0) }
                chromeButton("chevron.left", help: "Previous Page") { goTo(safePage - 1) }
                chromeButton("chevron.right", help: "Next Page") { goTo(safePage + 1) }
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
        Button {
            action()
            scheduleAutoHide()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? Color.white : palette.pillIcon)
                .frame(width: 36, height: 36)
                .background(active ? palette.accentBlue : palette.pillBackground, in: Circle())
                .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help ?? symbol)
        .accessibilityLabel(help ?? symbol)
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
                                currentPage = idx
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

    private func scheduleAutoHide() {
        guard mode == .presentation else { return }
        hideWorkItem?.cancel()
        showChrome = true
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
        let doc = document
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
        readerPDF = PDFDocument(data: data)
    }
}

/// PDFKit host. Reading mode keeps interaction enabled for text selection and
/// scrolling; Presentation mode disables it so the overlay controls and laser
/// pointer receive every touch.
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
        view.displaysPageBreaks = readingMode
        if readingMode {
            view.displayMode = .singlePageContinuous
            view.displayDirection = .vertical
        } else {
            view.displayMode = .singlePage
            view.displayDirection = .horizontal
        }
        view.isUserInteractionEnabled = readingMode
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
        if view.document !== pdf {
            view.document = pdf
        }
        view.backgroundColor = backgroundColor
        let count = max(pdf.pageCount, 1)
        let target = max(0, min(pageIndex, count - 1))
        if let current = view.currentPage {
            let currentIndex = pdf.index(for: current)
            if currentIndex != target, let page = pdf.page(at: target) {
                view.go(to: page)
            }
        } else if let page = pdf.page(at: target) {
            view.go(to: page)
        }
    }

    final class Coordinator {
        var parent: ReaderPDFSurface
        weak var view: PDFView?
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
                if idx >= 0, idx != self.parent.pageIndex {
                    self.parent.pageIndex = idx
                }
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
