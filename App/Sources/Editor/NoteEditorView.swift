import SwiftUI
import UIKit
import PhotosUI
import Vision
import PDFKit
#if canImport(VisionKit)
import VisionKit
#endif
import UniformTypeIdentifiers
import DocumentModel
import InkEngineMath
import SearchCore

/// Primary Veritas note editor hosting single-pane editing as well as
/// full-parity side-by-side Split View (`Canvas ↔ Canvas`, `Canvas ↔ TextDocument`,
/// and `TextDocument ↔ TextDocument`), 4-edge dockable toolbar, unified Squeeze Arch
/// menu, Reading/Presentation modes, and cross-note Deep Link / Excerpt workflows.
public struct NoteEditorView: View {
    @Binding public var document: VeritasDocument
    @Binding public var settings: VeritasSettings
    @Binding public var calibrationPreset: InkCalibrationPreset
    public let store: VeritasLibraryStore
    public let ocrIndexer: VisionOCRIndexer
    @ObservedObject public var audioManager: AudioSyncManager
    public let allSummaries: [NoteCardSummary]
    public let onSaveDocument: (VeritasDocument) -> Void
    public let onDismissWithDocument: (VeritasDocument) -> Void
    public let onOpenSettings: () -> Void
    public let initialSearchJump: (pageIndex: Int, normRect: RectD)?

    // Shared Tool, Ruler & Compass State
    @State private var activeTool: ActiveEditorTool
    @State private var previousInkTool: ActiveEditorTool
    @State private var eraserMode: EraserMode = ToolbarToolStyleState.loadPersistedEraserMode()
    @State private var eraserRadius: Double = ToolbarToolStyleState.loadPersistedEraserRadius()
    @State private var eraserTiltToSize: Bool = ToolbarToolStyleState.loadPersistedEraserTiltToSize()
    /// Row/column axis for the Infinite-Canvas Insert Space tool. A tool preference like
    /// `eraserMode`, persisted app-globally and never written onto the document.
    @State private var insertSpaceAxis: InsertSpaceAxis = ToolbarToolStyleState.loadPersistedInsertSpaceAxis()
    @State private var styleState: ToolbarToolStyleState

    @State private var rulerCenter: CGPoint = CGPoint(x: 512, y: 384)
    @State private var rulerAngleDegrees: Double = 0.0
    @State private var rulerUnit: RulerUnit = .cm
    @State private var showRulerPersistent = false

    @State private var showCompassOverlay = false
    @State private var compassCenterCanvas: Vec2 = Vec2(306, 360)
    @State private var compassRadiusCanvas: Double = RulerUnit.cm.pointsPerUnit * 3.0

    @State private var containerSize: CGSize = CGSize(width: 1024, height: 768)
    @State private var didExplicitlyDismiss = false

    // Split View State & Command Bus
    @State private var secondaryDocument: VeritasDocument?
    @State private var docsRailSession = DocsRailSession()
    @Environment(\.docsFolderSource) private var docsFolderSource
    @SceneStorage("veritas.docs.navigation.tabs.v1") private var docsTabData: Data?
    @State private var focusedPane: SplitPaneRole = .primary
    @State private var splitActionTargetRole: SplitPaneRole = .primary
    @StateObject private var commandBus = SplitPaneCommandBus()
    @State private var isAlignmentBarOpen = false
    @State private var splitRatio: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "veritas.splitPaneRatio")
        if saved >= 0.25 && saved <= 0.75 { return CGFloat(saved) }
        return 0.5
    }()
    @State private var splitDragStartRatio: CGFloat? = nil
    @State private var isDraggingSplitDivider = false
    @State private var isClosingSecondaryPane = false
    /// Last page each note was on, keyed by note id. Lets a pane re-open (e.g. after
    /// swapping split sides) land on the same page instead of falling back to page 1.
    @State private var lastKnownPageByDocID: [UUID: Int] = [:]

    // Navigation & Mode Overlays
    @State private var showNoteSwitcher = false
    @State private var pagesViewMode: PagesViewMode = .editing
    @State private var pagesReaderAnnotating = false
    @State private var pagesReaderTargetRole: SplitPaneRole = .primary
    @State private var pagesReaderCurrentPage: Int = 0
    @State private var readerSnapshotDoc: VeritasDocument? = nil

    // Shared Sheets, Pickers & Alerts
    @State private var showPaperTemplateSheet = false
    @State private var showPDFImportPicker = false
    @State private var showBookImportPicker = false
    @State private var showInsertActionDialog = false
    @State private var showPhotoPicker = false
    @State private var showImageFilePicker = false
    @State private var showDocumentScanner = false
    @State private var showStickerDrawer = false
    @State private var showEmbedArticleAlert = false
    @State private var showEmbedVideoSheet = false
    @State private var showVideoFilePicker = false
    @State private var activeWebArticleEmbed: MediaEmbedObject?
    @State private var activeVideoEmbedTarget: ActiveVideoEmbedTarget?
    @State private var showBacklinksPopover = false
    @State private var boardReturn: [UUID: TextBlockAddress] = [:]
    @State private var privateBoards: [SplitPaneRole: PrivateBoardSession] = [:]

    private var recordBoardReturn: ((TextBlockAddress) -> Void)?

    /// A separate pane host with its own command bus and native private board.
    /// Leave the underlying record editor mounted, including its input and undo state.
    func hostingRecordBoard(_ route: DocsRecordBoardRoute, onReturn: @escaping (TextBlockAddress) -> Void) -> Self {
        var copy = self
        copy.recordBoardReturn = onReturn
        let session = PrivateBoardSession(parentID: route.source.noteID, source: route.source,
                                          entry: route.entry, expectedRevision: route.entry.revision,
                                          initialTrackIDs: Set(route.draft.audioTracks.map(\.id)), draft: route.draft)
        copy._privateBoards = State(initialValue: [.primary: session])
        return copy
    }

    private struct PrivateBoardSession: Identifiable {
        let parentID: UUID
        let source: TextBlockAddress
        let entry: DocsPrivateBoard
        let expectedRevision: Int
        let initialTrackIDs: Set<UUID>
        var draft: VeritasDocument
        var dirty: Bool = false
        var id: UUID { entry.id }
    }
    @State private var blockJump: TextBlockJump?
    @State private var splitHighlightJump: (nonce: UUID, noteID: UUID, pageIndex: Int, normRect: RectD)? = nil
    @State private var pendingDeepLinkJump: (noteID: UUID, pageIndex: Int, normRect: RectD)? = nil
    @State private var sharePDFURL: URL?
    @State private var exportProgressMessage: String? = nil
    @State private var activeExportTask: Task<Void, Never>? = nil
    @State private var showAudioSheet = false
    @State private var toastMessage: String?
    @State private var toastRevision = 0
    @State private var toolbarDockDropTarget: ToolbarDockEdge? = nil

    // Excerpt -> Specific Page Sheet
    @State private var showSendExcerptToPageSheet = false
    @State private var pendingExcerptSourceForPageSheet: PendingExcerptPageTransfer? = nil

    // Apple Pencil Pro Squeeze Arch Menu & Floating Calculator
    @State private var showSqueezeArchMenu = false
    @State private var squeezeArchAnchorPoint: CGPoint = .zero
    @State private var lastPencilSqueezeAt: Date = .distantPast
    @State private var showCalculator = false

    @ObservedObject private var modifierTracker = VeritasFingerModifierTracker.shared
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.scenePhase) private var scenePhase

    private struct ActiveVideoEmbedTarget: Identifiable {
        let embed: MediaEmbedObject
        let assetDirectory: URL
        var id: UUID { embed.id }
    }

    private struct PendingExcerptPageTransfer {
        let sourceRole: SplitPaneRole
        let sourceDoc: VeritasDocument
        let sourceAssetDir: URL
        let kind: VeritasExcerptPullKind
        let pageIndex: Int
        let canvasRect: RectD
        let selectedBoxes: Set<UUID>
        let explicitText: String?
        let explicitImageFilename: String?
        let clipPolygon: [Vec2]
    }

    public init(
        document: Binding<VeritasDocument>,
        settings: Binding<VeritasSettings>,
        calibrationPreset: Binding<InkCalibrationPreset>,
        store: VeritasLibraryStore,
        ocrIndexer: VisionOCRIndexer,
        audioManager: AudioSyncManager,
        allSummaries: [NoteCardSummary],
        onSaveDocument: @escaping (VeritasDocument) -> Void,
        onDismissWithDocument: @escaping (VeritasDocument) -> Void,
        onOpenSettings: @escaping () -> Void,
        initialTaskJump: TextBlockJump? = nil,
        initialSearchJump: (pageIndex: Int, normRect: RectD)? = nil
    ) {
        self._document = document
        self._settings = settings
        self._calibrationPreset = calibrationPreset
        let savedStyle = ToolbarToolStyleState.loadPersisted()
        self._styleState = State(initialValue: savedStyle)
        self._activeTool = State(initialValue: savedStyle.selectedPenTool)
        self._previousInkTool = State(initialValue: savedStyle.selectedPenTool)
        self.store = store
        self.ocrIndexer = ocrIndexer
        self.audioManager = audioManager
        self.allSummaries = allSummaries
        self.onSaveDocument = onSaveDocument
        self.onDismissWithDocument = onDismissWithDocument
        self.onOpenSettings = onOpenSettings
        self._blockJump = State(initialValue: initialTaskJump)
        self.initialSearchJump = initialSearchJump
    }

    private var palette: VeritasThemePalette {
        let effectiveTheme: VeritasThemeID
        if settings.matchSystemAppearance {
            effectiveTheme = (systemColorScheme == .dark) ? .coreDark : .coreLight
        } else {
            effectiveTheme = settings.theme
        }
        return VeritasThemePalette.palette(for: effectiveTheme)
    }

    private var activeSplitRole: SplitPaneRole {
        secondaryDocument == nil ? .primary : focusedPane
    }

    /// D02.1: Resolves the document actually displayed in `role`, preferring an active
    /// private Doc whiteboard draft so toolbars and Back target the canvas instead of
    /// the hidden parent `.textDocument`.
    private func effectiveDocument(for role: SplitPaneRole) -> VeritasDocument {
        if let session = privateBoards[role] {
            return session.draft
        }
        if role == .secondary, let sec = secondaryDocument {
            return sec
        }
        return document
    }

    private func isEmbeddedBoardActive(in role: SplitPaneRole) -> Bool {
        if privateBoards[role] != nil { return true }
        return boardReturn[effectiveDocument(for: role).id] != nil
    }

    private func handleBackAction(for role: SplitPaneRole) {
        if privateBoards[role] != nil {
            returnFromPrivateBoard(role: role)
            return
        }
        let activeDoc = effectiveDocument(for: role)
        if let source = boardReturn[activeDoc.id] {
            returnFromBoard(activeDoc.id, to: source, role: role)
            return
        }
        dismissPrimaryEditor()
    }

    private var isDualCanvasSplit: Bool {
        guard secondaryDocument != nil else { return false }
        return effectiveDocument(for: .primary).layoutMode != .textDocument
            && effectiveDocument(for: .secondary).layoutMode != .textDocument
    }

    /// Compact snapshot of the root editor's churn-sensitive state, built only when the
    /// `EditorOpenBreadcrumbs` storm detector fires (at most once per second). `modMs` and `bus`
    /// are the decisive fields: if either advances at the storm rate, that is the driver.
    private var editorRenderDiagnostics: String {
        "size=\(Int(containerSize.width))x\(Int(containerSize.height))"
            + " split=\(String(format: "%.4f", Double(splitRatio)))"
            + " focus=\(focusedPane.rawValue) tool=\(activeTool.rawValue)"
            + " alignBar=\(isAlignmentBarOpen) switcher=\(showNoteSwitcher)"
            + " modMs=\(Int(document.modifiedAt.timeIntervalSince1970 * 1000))"
            + " strokes=\(document.strokes.count) shapes=\(document.shapes.count)"
            + " sec=\(secondaryDocument.map { String($0.id.uuidString.prefix(8)) } ?? "-")"
            + " bus=\(commandBus.publishCount) busStates=\(commandBus.stateByRole.count)"
            + " pages=\(lastKnownPageByDocID.count)"
    }

    private var shouldHostUnifiedRootChrome: Bool {
        secondaryDocument == nil || isDualCanvasSplit
    }

    private var activeFocusedDocument: VeritasDocument {
        effectiveDocument(for: activeSplitRole)
    }

    private var secondaryDocumentBinding: Binding<VeritasDocument>? {
        guard !isClosingSecondaryPane, let currentSec = secondaryDocument else { return nil }
        return Binding(
            get: { secondaryDocument ?? currentSec },
            set: { updated in
                guard !isClosingSecondaryPane,
                      let activeSec = secondaryDocument,
                      updated.id == activeSec.id else {
                    return
                }
                secondaryDocument = updated
                store.scheduleSaveDocument(updated, debounce: 0.35)
            }
        )
    }

    private var hasActiveToolbarSubTray: Bool {
        switch activeTool {
        case .pen, .fountain, .applePen, .pencil, .highlighter, .eraser, .shapes, .lasso, .tape, .pointer:
            return true
        default:
            return false
        }
    }

    // MARK: - Body

    public var body: some View {
        // Priority 2 localization: records whether the root editor (and therefore both panes) is
        // being re-rendered, so a pane storm can be attributed to its parent.
        let _ = EditorOpenBreadcrumbs.recordNoteEditorEntry(diagnostics: editorRenderDiagnostics)
        let base = GeometryReader { rootGeo in
            ZStack {
                splitPaneContainerView(rootSize: rootGeo.size)
                    .frame(width: rootGeo.size.width, height: rootGeo.size.height)

                if shouldHostUnifiedRootChrome && effectiveDocument(for: .primary).layoutMode != .textDocument {
                    unifiedChromeOverlay(rootSize: rootGeo.size)
                        .frame(width: rootGeo.size.width, height: rootGeo.size.height)
                } else {
                    mixedModeFloatingOverlays(rootSize: rootGeo.size)
                        .frame(width: rootGeo.size.width, height: rootGeo.size.height)
                }

                // The Note Switcher drawer is rendered exactly once, at the root, so it
                // works for every pane combination — including a canvas on the left with a
                // Text Note on the right, where neither pane hosts it. It keeps its own
                // zIndex(70): above the per-pane chrome (60), below the cross-pane drag
                // banner (2800) and the reader overlay (3000).
                if showNoteSwitcher {
                    noteSwitcherDrawerOverlay
                }

                if let targetRole = commandBus.crossPaneDragTarget {
                    crossPaneDragBannerOverlay(targetRole: targetRole, rootSize: rootGeo.size)
                        .allowsHitTesting(false)
                        .zIndex(2800)
                }

                if pagesViewMode != .editing,
                   !pagesReaderAnnotating,
                   let readerDoc = readerSnapshotDoc ?? activeReaderCandidateDocument(),
                   readerDoc.layoutMode != .whiteboard,
                   readerDoc.layoutMode != .textDocument,
                   !readerDoc.pages.isEmpty {
                    PagesReaderOverlay(
                        document: readerDoc,
                        assetDirectory: store.assetDirectory(for: readerDoc.id),
                        palette: palette,
                        mode: pagesViewMode,
                        currentPage: $pagesReaderCurrentPage,
                        isSplitOpen: secondaryDocument != nil,
                        defaultHighlightColor: styleState.highlighterColor,
                        onHighlightSelection: { pageIdx, lineRects, color in
                            highlightReaderSelection(
                                role: pagesReaderTargetRole,
                                pageIndex: pageIdx,
                                lineRects: lineRects,
                                color: color
                            )
                        },
                        onRemoveHighlightSelection: { pageIdx, lineRects in
                            removeHighlightReaderSelection(
                                role: pagesReaderTargetRole,
                                pageIndex: pageIdx,
                                lineRects: lineRects
                            )
                        },
                        onSearchInNote: { _ in
                            let role = pagesReaderTargetRole
                            exitPagesViewMode()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                                commandBus.handlers(for: role)?.toggleInNoteSearch?()
                            }
                        },
                        onCopyLinkedExcerpt: { pageIdx, canvasRect, selectedBoxIDs, text in
                            if let payload = VeritasDeepLinkExcerptHelper.makePayload(
                                kind: .extractedText,
                                from: readerDoc,
                                sourceAssetDir: store.assetDirectory(for: readerDoc.id),
                                pageIndex: pageIdx,
                                canvasRect: canvasRect,
                                contentMatchesTheme: settings.contentMatchesTheme,
                                selectedTextBoxIDs: selectedBoxIDs,
                                explicitText: text,
                                store: store
                            ) {
                                VeritasEditorClipboard.shared.linkedExcerptPayload = payload
                                UIPasteboard.general.string = text
                            }
                        },
                        onSendExcerptToPage: { pageIdx, canvasRect, selectedBoxIDs, text in
                            openSendExcerptToPageSheet(
                                sourceRole: pagesReaderTargetRole,
                                kind: .extractedText,
                                pageIndex: pageIdx,
                                canvasRect: canvasRect,
                                selectedBoxes: selectedBoxIDs,
                                explicitText: text,
                                explicitImageFilename: nil
                            )
                        },
                        onSendExcerptToSplit: secondaryDocument != nil ? { pageIdx, canvasRect, selectedBoxIDs, text in
                            if let payload = VeritasDeepLinkExcerptHelper.makePayload(
                                kind: .extractedText,
                                from: readerDoc,
                                sourceAssetDir: store.assetDirectory(for: readerDoc.id),
                                pageIndex: pageIdx,
                                canvasRect: canvasRect,
                                contentMatchesTheme: settings.contentMatchesTheme,
                                selectedTextBoxIDs: selectedBoxIDs,
                                explicitText: text,
                                store: store
                            ) {
                                _ = sendLinkedExcerptPayload(payload, from: pagesReaderTargetRole, dropCanvasPoint: nil)
                            }
                        } : nil,
                        onClose: { exitPagesViewMode() },
                        onAnnotate: {
                            pagesReaderAnnotating = true
                            commandBus.handlers(for: pagesReaderTargetRole)?.jumpToPage?(pagesReaderCurrentPage)
                        }
                    )
                    .zIndex(3000)
                    .transition(.opacity)
                }

                if pagesViewMode != .editing && pagesReaderAnnotating {
                    VStack {
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if let refreshed = commandBus.handlers(for: pagesReaderTargetRole)?.sanitizeForReaderOrExport?() {
                                    readerSnapshotDoc = refreshed
                                }
                                pagesReaderCurrentPage = commandBus.state(for: pagesReaderTargetRole).currentPageIndex
                                pagesReaderAnnotating = false
                            }
                        } label: {
                            Label(
                                pagesViewMode == .presentation ? "Resume Presentation" : "Resume Reading",
                                systemImage: "play.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(palette.accentBlue, in: Capsule())
                            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 92)
                    }
                    .zIndex(2500)
                }
            }
            .coordinateSpace(name: SplitPaneCommandBus.rootCoordinateSpaceName)
            .onAppear { containerSize = rootGeo.size }
            .onChange(of: rootGeo.size) { _, newSize in containerSize = newSize }
        }
        .ignoresSafeArea(.all, edges: .bottom)
        .background(palette.libraryBackground.ignoresSafeArea())
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .statusBarHidden(!settings.showStatusBarInEditor)
        .sheet(isPresented: $showSendExcerptToPageSheet) {
            sendExcerptToPageSheetContent
        }
        return attachSecondarySheets(to: attachMediaSheets(to: attachLifecycleHooks(to: base)))
    }

    private func activeReaderCandidateDocument() -> VeritasDocument? {
        let candidate = (pagesReaderTargetRole == .secondary ? secondaryDocument : nil) ?? document
        return candidate.layoutMode != .textDocument ? candidate : nil
    }

    // MARK: - Split Pane Container (Unified Reusable Panes)

    @ViewBuilder
    private func splitPaneContainerView(rootSize: CGSize) -> some View {
        let secondaryBinding = secondaryDocumentBinding
        let isSplit = (secondaryBinding != nil)
        let dividerWidth: CGFloat = 10
        let usableWidth = max(1, rootSize.width - dividerWidth)
        let minPaneW = min(280.0, usableWidth * 0.42)
        let minRatio = min(0.45, max(0.25, minPaneW / usableWidth))
        let maxRatio = 1.0 - minRatio
        let clampedRatio = min(max(splitRatio, minRatio), maxRatio)
        let leftWidth = isSplit ? floor(usableWidth * clampedRatio) : rootSize.width
        let rightWidth = max(1, usableWidth - leftWidth)

        // Keep `.primary` structurally stationary in slot 0 whether Split View is open
        // or closed so SwiftUI never tears down Left pane state or command handlers.
        HStack(spacing: 0) {
            paneContentView(
                for: .primary,
                documentBinding: $document,
                rootSize: rootSize
            )
            .frame(width: leftWidth, height: rootSize.height)
            .clipped()
            .overlay(
                RoundedRectangle(cornerRadius: 2)
                    .stroke(
                        (isSplit && focusedPane == .primary) ? palette.accentBlue.opacity(0.45) : Color.clear,
                        lineWidth: 2
                    )
                    .allowsHitTesting(false)
            )

            if let secondaryBinding {
                resizableSplitDivider(
                    dividerWidth: dividerWidth,
                    usableWidth: usableWidth,
                    minRatio: minRatio,
                    maxRatio: maxRatio,
                    currentRatio: clampedRatio,
                    height: rootSize.height
                )

                paneContentView(
                    for: .secondary,
                    documentBinding: secondaryBinding,
                    rootSize: rootSize
                )
                .frame(width: rightWidth, height: rootSize.height)
                .clipped()
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(focusedPane == .secondary ? palette.accentBlue.opacity(0.45) : Color.clear, lineWidth: 2)
                        .allowsHitTesting(false)
                )
            }
        }
    }

    @ViewBuilder
    private func resizableSplitDivider(
        dividerWidth: CGFloat,
        usableWidth: CGFloat,
        minRatio: CGFloat,
        maxRatio: CGFloat,
        currentRatio: CGFloat,
        height: CGFloat
    ) -> some View {
        ZStack {
            Rectangle()
                .fill(isDraggingSplitDivider ? palette.accentBlue : palette.cardBorder)
                .frame(width: isDraggingSplitDivider ? 2.5 : 1.5, height: height)

            Capsule()
                .fill(isDraggingSplitDivider ? palette.accentBlue : palette.secondaryText.opacity(0.75))
                .frame(width: 4, height: 36)
                .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
        }
        .frame(width: dividerWidth, height: height)
        .overlay(
            Color.clear
                .frame(width: 24, height: height)
                .contentShape(Rectangle())
        )
        .zIndex(50)
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                splitRatio = 0.5
            }
            UserDefaults.standard.set(0.5, forKey: "veritas.splitPaneRatio")
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                .onChanged { val in
                    isDraggingSplitDivider = true
                    if splitDragStartRatio == nil {
                        splitDragStartRatio = currentRatio
                    }
                    guard let base = splitDragStartRatio else { return }
                    let deltaRatio = val.translation.width / max(usableWidth, 1)
                    let next = min(max(base + deltaRatio, minRatio), maxRatio)
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        splitRatio = next
                    }
                }
                .onEnded { _ in
                    isDraggingSplitDivider = false
                    splitDragStartRatio = nil
                    UserDefaults.standard.set(Double(splitRatio), forKey: "veritas.splitPaneRatio")
                }
        )
    }

    @ViewBuilder
    private func paneContentView(
        for role: SplitPaneRole,
        documentBinding: Binding<VeritasDocument>,
        rootSize: CGSize
    ) -> some View {
        let doc = documentBinding.wrappedValue
        let paneIdentity = "\(role.rawValue)_\(doc.id.uuidString)"
        IsolatedEditorNode {
            if let session = privateBoards[role] {
                let privateIdentity = "\(role.rawValue)_private_\(session.parentID.uuidString)_\(session.entry.id.uuidString)"
                // D02.1: Use the native Veritas canvas toolbar and single existing Back chevron
                // (`onDismissPrimary` -> `returnFromPrivateBoard`); no redundant Return pill.
                canvasPaneView(
                    role: role,
                    documentBinding: privateBoardBinding(role: role, fallback: documentBinding),
                    rootSize: rootSize,
                    privateBoard: true
                )
                .id(privateIdentity)
            } else if doc.layoutMode == .textDocument {
                textDocumentPaneView(role: role, documentBinding: documentBinding)
                    .id(paneIdentity)
            } else {
                canvasPaneView(role: role, documentBinding: documentBinding, rootSize: rootSize)
                    .id(paneIdentity)
            }
        }
    }

    @ViewBuilder
    private func canvasPaneView(
        role: SplitPaneRole,
        documentBinding: Binding<VeritasDocument>,
        rootSize: CGSize,
        privateBoard: Bool = false
    ) -> some View {
        let docID = documentBinding.wrappedValue.id
        let isSplit = (secondaryDocument != nil)
        let hostsOwn = (isSplit && !isDualCanvasSplit)
        let effectiveInitialJump: (pageIndex: Int, normRect: RectD)? = {
            if role == .primary {
                if let deep = pendingDeepLinkJump, deep.noteID == docID {
                    return (pageIndex: deep.pageIndex, normRect: deep.normRect)
                }
                if docID == document.id {
                    return initialSearchJump
                }
            }
            return nil
        }()

        VeritasCanvasPaneView(
            document: documentBinding,
            settings: $settings,
            calibrationPreset: $calibrationPreset,
            activeTool: $activeTool,
            previousInkTool: $previousInkTool,
            eraserMode: $eraserMode,
            eraserRadius: $eraserRadius,
            eraserTiltToSize: $eraserTiltToSize,
            insertSpaceAxis: $insertSpaceAxis,
            styleState: $styleState,
            showRulerPersistent: $showRulerPersistent,
            rulerCenter: $rulerCenter,
            rulerAngleDegrees: $rulerAngleDegrees,
            rulerUnit: $rulerUnit,
            showCompassOverlay: $showCompassOverlay,
            compassCenterCanvas: $compassCenterCanvas,
            compassRadiusCanvas: $compassRadiusCanvas,
            store: store,
            ocrIndexer: ocrIndexer,
            audioManager: audioManager,
            commandBus: commandBus,
            palette: palette,
            paneRole: role,
            isSplitOpen: isSplit,
            isDualCanvasSplit: isDualCanvasSplit,
            isFocusedPane: (!isSplit || focusedPane == role),
            hostsOwnChrome: hostsOwn,
            showBackForEmbeddedBoard: privateBoard || boardReturn[docID] != nil,
            chromeInsets: hostsOwn ? .zero : chromeInsets(for: role, rootSize: rootSize),
            initialSearchJump: effectiveInitialJump,
            splitHighlightJump: splitHighlightJump,
            restorePageOnAppear: lastKnownPageByDocID[docID],
            onFocusPane: {
                if focusedPane != role {
                    focusedPane = role
                }
            },
            onSaveDocument: { updated in
                if privateBoard {
                    if var session = privateBoards[role], session.entry.id == updated.id {
                        var isolated = updated
                        isolated.isPrivateDocBoard = true
                        isolated.subjectId = nil
                        session.draft = isolated
                        session.dirty = true
                        privateBoards[role] = session
                    }
                } else if role == .secondary {
                    store.scheduleSaveDocument(updated, debounce: 0.35)
                    LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
                        document: updated,
                        store: store,
                        contentMatchesTheme: settings.contentMatchesTheme
                    )
                } else {
                    onSaveDocument(updated)
                }
            },
            onDismissPrimary: {
                if privateBoard {
                    returnFromPrivateBoard(role: role)
                } else if let source = boardReturn[docID] {
                    returnFromBoard(docID, to: source, role: role)
                } else {
                    dismissPrimaryEditor()
                }
            },
            onToggleSwitcher: {
                if privateBoard {
                    returnFromPrivateBoard(role: role)
                } else if let source = boardReturn[docID] {
                    returnFromBoard(docID, to: source, role: role)
                } else {
                    focusedPane = role
                    withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
                }
            },
            onOpenSettings: { onOpenSettings() },
            onOpenTemplates: {
                focusedPane = role
                splitActionTargetRole = role
                showPaperTemplateSheet = true
            },
            onOpenPDFImport: {
                focusedPane = role
                splitActionTargetRole = role
                showPDFImportPicker = true
            },
            onOpenInsertDialog: {
                focusedPane = role
                splitActionTargetRole = role
                showInsertActionDialog = true
            },
            onOpenAudioSheet: {
                focusedPane = role
                splitActionTargetRole = role
                showAudioSheet = true
            },
            onToggleCalculator: {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { showCalculator.toggle() }
            },
            onOpenWebArticle: { embed in
                activeWebArticleEmbed = embed
            },
            onOpenVideoEmbed: { embed, dir in
                activeVideoEmbedTarget = ActiveVideoEmbedTarget(embed: embed, assetDirectory: dir)
            },
            onOpenDeepLink: { link in
                navigateToDeepLink(link)
            },
            onJumpToBacklink: { ref in
                navigateToBacklink(ref)
            },
            onSendExcerptToOtherPane: !isSplit ? nil : { payload, dropCanvasPt in
                sendLinkedExcerptPayload(payload, from: role, dropCanvasPoint: dropCanvasPt)
            },
            onOpenSendExcerptToPageSheet: { kind, pageIdx, canvasRect, selectedBoxes, explicitText, explicitImageFilename, clipPolygon in
                openSendExcerptToPageSheet(
                    sourceRole: role,
                    kind: kind,
                    pageIndex: pageIdx,
                    canvasRect: canvasRect,
                    selectedBoxes: selectedBoxes,
                    explicitText: explicitText,
                    explicitImageFilename: explicitImageFilename,
                    clipPolygon: clipPolygon
                )
            },
            onRequestPagesViewMode: { mode in
                startPagesViewMode(mode, for: role)
            },
            onExportPDF: { exportVectorPDFToShareSheet(role: role) },
            onExportVeritas: { exportVeritasNoteToShareSheet(role: role) },
            onPencilDoubleTap: {
                focusedPane = role
                togglePencilEraser()
            },
            onPencilSqueezePalette: { localPt, paneSize in
                handlePencilSqueezePalette(from: role, localViewPoint: localPt, paneSize: paneSize)
            },
            onDismissSqueezeArchMenu: {
                if showSqueezeArchMenu {
                    showSqueezeArchMenu = false
                }
            },
            onOpenBacklinksPopover: {
                focusedPane = role
                showBacklinksPopover.toggle()
            },
            onShowToast: { msg in
                showToast(msg)
            },
            onSwapSplit: { swapPrimaryAndSecondaryDocuments() },
            onCloseSplit: { closeSecondaryDocument() }
        )
    }

    @ViewBuilder
    private func textDocumentPaneView(
        role: SplitPaneRole,
        documentBinding: Binding<VeritasDocument>
    ) -> some View {
        DocsPaneScope { lease in
            leasedTextPane(role: role, documentBinding: documentBinding, lease: lease)
        }
    }

    private func leasedTextPane(role: SplitPaneRole, documentBinding: Binding<VeritasDocument>,
                                lease: DocsPaneLease) -> some View {
        let doc = documentBinding.wrappedValue
        let initialFocus = focusedPane
        let ownsPane = {
            !lease.retired && (role == .primary ? self.document.id : self.secondaryDocument?.id) == doc.id
        }
        let owned = Binding<VeritasDocument>(
            get: { ownsPane() ? documentBinding.wrappedValue : doc },
            set: { updated in
                guard ownsPane(), updated.id == doc.id else { return }
                documentBinding.wrappedValue = updated
            }
        )
        let assetDir = store.assetDirectory(for: doc.id)
        return GeometryReader { geo in
            TextDocumentEditorView(
                document: owned,
                settings: $settings,
                store: store,
                ocrIndexer: ocrIndexer,
                audioManager: audioManager,
                palette: palette,
                assetDirectory: assetDir,
                hasNoteSwitcherTarget: role == .primary && !allSummaries.isEmpty,
                onBack: { dismissPrimaryEditor() },
                onToggleSwitcher: {
                    focusedPane = role
                    withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
                },
                onSaveDocument: { updated in
                    guard ownsPane(), updated.id == doc.id else { return }
                    if role == .secondary {
                        store.scheduleSaveDocument(updated, debounce: 0.35)
                        LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
                            document: updated,
                            store: store,
                            contentMatchesTheme: settings.contentMatchesTheme
                        )
                    } else {
                        onSaveDocument(updated)
                    }
                },
                onOpenSettings: { onOpenSettings() },
                onOpenTemplates: {
                    focusedPane = role
                    splitActionTargetRole = role
                    showPaperTemplateSheet = true
                },
                onOpenAudioSheet: {
                    focusedPane = role
                    splitActionTargetRole = role
                    showAudioSheet = true
                },
                onInsertPhotoLibrary: {
                    focusedPane = role
                    splitActionTargetRole = role
                    showPhotoPicker = true
                },
                onInsertImageFile: {
                    focusedPane = role
                    splitActionTargetRole = role
                    showImageFilePicker = true
                },
                onScanDocument: {
                    #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
                    if VNDocumentCameraViewController.isSupported {
                        focusedPane = role
                        splitActionTargetRole = role
                        showDocumentScanner = true
                    }
                    #endif
                },
                onExportPDF: { exportVectorPDFToShareSheet(role: role) },
                onExportVeritas: { exportVeritasNoteToShareSheet(role: role) },
                isSplitSecondary: role == .secondary,
                onSwapSplit: role == .secondary ? { swapPrimaryAndSecondaryDocuments() } : nil,
                onCloseSplit: role == .secondary ? { closeSecondaryDocument() } : nil,
                commandBus: commandBus,
                openBoard: { board, source in openEmbeddedBoard(board, source: source, role: role) },
                publishBoard: onSaveDocument,
                openDaily: { note, creating in
                    try navigateDaily(note, creating: creating, from: doc.id, role: role)
                },
                textSummaries: allSummaries,
                blockJump: $blockJump,
                onOrganizeBlocks: { if ownsPane() { focusedPane = role } },
                openBlock: { address in
                    guard ownsPane() else { return }
                    if docsRailSession.editors[role]?.sidebar != nil {
                        do { try docsNavigationBridge(for: role, lease: lease).perform(.block(role, address)) }
                        catch { showToast(error.localizedDescription) }
                    } else { navigateToBlock(address, from: role) }
                },
                onOpenDeepLink: { link in navigateToDeepLink(link) },
                onSendLinkedExcerptToOtherPane: secondaryDocument == nil ? nil : { payload in
                    _ = sendLinkedExcerptPayload(payload, from: role, dropCanvasPoint: nil)
                }
            )
            .docsNavigationBridge(docsNavigationBridge(for: role, lease: lease))
            .onAppear {
                let f = geo.frame(in: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                commandBus.setPaneFrame(f, for: role)
                commandBus.handlersByRole[role] = nil
                var st = PaneToolbarState()
                st.docID = doc.id
                st.paneSize = geo.size
                commandBus.updateState(for: role, st)
            }
            .onChange(of: geo.size) { _, _ in
                let f = geo.frame(in: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                commandBus.setPaneFrame(f, for: role)
            }
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                if ownsPane(), focusedPane == initialFocus, focusedPane != role {
                    focusedPane = role
                }
            }
        )
    }

    /// Used only by the Docs host. The canvas switcher retains its own routes.
    private func docsNavigationBridge(for role: SplitPaneRole, lease: DocsPaneLease) -> DocsSplitBridge {
        let primary = document.id
        let secondary = secondaryDocument?.id
        var notes = [NoteCardSummary(from: document)]
        if let other = secondaryDocument { notes.append(NoteCardSummary(from: other)) }
        return DocsSplitBridge(session: docsRailSession, role: role, primary: primary,
                               secondary: secondary, currentNotes: notes, lease: lease,
                               focus: { focusedPane }, tabData: $docsTabData) { action in
            guard !isClosingSecondaryPane, !isDraggingSplitDivider else { throw DocsNavigationError.changed }
            guard !audioManager.isRecording else { throw DocsNavigationError.pending }
            guard let origin = docsRailSession.origin(role, focus: focusedPane),
                  origin.owner == lease.id, origin.note == (role == .primary ? primary : secondary) else {
                throw DocsNavigationError.changed
            }
            if case .block(_, let address) = action {
                guard blockJump == nil else { throw DocsNavigationError.pending }
                if let target = docsRailSession.editors.values.first(where: { $0.id == address.noteID }),
                   target.hasDraft { throw DocsNavigationError.pending }
            }
            let ticket = action.ticket(from: origin, primary: primary, secondary: secondary)
            try docsRailSession.begin(ticket)
            defer { docsRailSession.finish(ticket) }
            try DocsNavigationTransaction.run(
                action, primary: primary, secondary: secondary,
                current: { $0 == .primary ? document : secondaryDocument },
                load: { try store.loadDocument(id: $0) },
                create: { request in
                    try request.make(in: self.docsFolderSource, paper: self.palette.isDark ? .dark : .white,
                                     narrow: self.settings.narrowMargins)
                },
                valid: {
                    docsRailSession.active == ticket &&
                        docsRailSession.origin(role, focus: focusedPane) == origin
                },
                flush: { side, note in
                    guard privateBoards[side] == nil else { return false }
                    if note.layoutMode == .textDocument {
                        guard let editor = docsRailSession.editors[side], editor.id == note.id,
                              !editor.hasDraft else { return false }
                        return editor.flush()
                    }
                    // Only an explicit Split operation can displace a canvas.
                    guard let flush = commandBus.handlers(for: side)?.syncAndFlushSave else { return false }
                    flush()
                    return true
                },
                save: { note in
                    try store.saveDocument(note)
                    if note.layoutMode == .textDocument {
                        TextTaskAlerts.shared.changed(note)
                        ocrIndexer.syncTypedContentImmediately(document: note)
                    }
                }
            ) { loaded in
                switch action {
                case .focus(let side):
                    focusedPane = side
                case .swap:
                    guard let other = secondaryDocument else { return }
                    docsRailSession.retire(.primary)
                    docsRailSession.retire(.secondary)
                    onSaveDocument(document)
                    publishPaneSwap(primary: document, secondary: other)
                case .close:
                    docsRailSession.retire(.secondary)
                    isClosingSecondaryPane = true
                    finishClosingSecondary()
                case .replace(let side, _), .openDoc(let side, _), .create(let side, _),
                     .block(let side, _), .tag(let side, _):
                    if case .tag(_, let location) = action { docsRailSession.pendingTag = location }
                    if case .block(_, let address) = action {
                        let occurrence = docsRailSession.contentOccurrence
                        blockJump = TextBlockJump(address: address,
                            contentOccurrence: occurrence?.address == address ? occurrence : nil)
                        if loaded == nil {
                            focusedPane = address.noteID == primary ? .primary : .secondary
                            return
                        }
                    }
                    guard let loaded else { return }
                    docsRailSession.retire(side)
                    if side == .primary {
                        onSaveDocument(document)
                        document = loaded
                        onSaveDocument(loaded)
                    } else {
                        if case .create = action { onSaveDocument(loaded) }
                        secondaryDocument = loaded
                    }
                    focusedPane = side
                    ocrIndexer.indexEntireDocument(loaded)
                }
            }
        }
    }

    // MARK: - Chrome Insets & Unified Root Chrome

    private func chromeInsets(for role: SplitPaneRole, rootSize: CGSize) -> PaneChromeInsets {
        let subTrayVisible = hasActiveToolbarSubTray || isAlignmentBarOpen
        let topDockNeedsSecondRow = (settings.toolbarDock == .top && rootSize.width < 680)
        let topClearance: CGFloat = {
            if settings.toolbarDock == .top {
                if !isDualCanvasSplit && rootSize.width >= 920 {
                    return subTrayVisible ? 118 : 68
                }
                return topDockNeedsSecondRow ? (subTrayVisible ? 174 : 124) : (subTrayVisible ? 124 : 72)
            }
            return 66
        }()
        let bottomClearance: CGFloat = settings.toolbarDock == .bottom ? (subTrayVisible ? 116 : 68) : 0
        let leadingClearance: CGFloat = (role == .primary && settings.toolbarDock == .left) ? (subTrayVisible ? 132 : 76) : 0
        let trailingClearance: CGFloat = {
            guard settings.toolbarDock == .right else { return 0 }
            if !isDualCanvasSplit || role == .secondary {
                return subTrayVisible ? 132 : 76
            }
            return 0
        }()
        return PaneChromeInsets(
            top: topClearance,
            bottom: bottomClearance,
            leading: leadingClearance,
            trailing: trailingClearance
        )
    }

    @ViewBuilder
    private func unifiedChromeOverlay(rootSize: CGSize) -> some View {
        let topDockNeedsSecondRow = (settings.toolbarDock == .top && rootSize.width < 680)

        ZStack {
            if let dropTarget = toolbarDockDropTarget {
                toolbarDockDropZonesOverlay(highlighted: dropTarget)
                    .allowsHitTesting(false)
                    .zIndex(5)
            }

            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    topNavLeftCluster
                    Spacer(minLength: 4)
                    if settings.toolbarDock == .top && !topDockNeedsSecondRow {
                        floatingToolbar(containerSize: rootSize)
                    }
                    Spacer(minLength: 4)
                    topNavRightCluster
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if topDockNeedsSecondRow {
                    floatingToolbar(containerSize: rootSize)
                        .padding(.horizontal, 12)
                }

                Spacer()

                if settings.toolbarDock == .bottom {
                    floatingToolbar(containerSize: rootSize)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }

            if settings.toolbarDock == .left {
                HStack {
                    floatingToolbar(containerSize: rootSize)
                        .padding(.leading, 12)
                        .padding(.top, 64)
                        .padding(.bottom, 58)
                    Spacer()
                }
            } else if settings.toolbarDock == .right {
                HStack {
                    Spacer()
                    floatingToolbar(containerSize: rootSize)
                        .padding(.trailing, 12)
                        .padding(.top, 64)
                        .padding(.bottom, 58)
                }
            }

            mixedModeFloatingOverlays(rootSize: rootSize)
        }
        .zIndex(60)
    }

    @ViewBuilder
    private func mixedModeFloatingOverlays(rootSize: CGSize) -> some View {
        let activeState = commandBus.state(for: activeSplitRole)
        ZStack {
            if showSqueezeArchMenu {
                squeezeArchMenuOverlay(containerSize: rootSize)
            }

            if showCalculator {
                FloatingCalculatorView(
                    isPresented: $showCalculator,
                    palette: palette
                )
                .zIndex(48)
            }

            if modifierTracker.isShiftHeldPublished && (activeTool == .shapes || activeState.hasSelectedShape) {
                VStack {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                        Text("1:1 Shift Lock")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.accentBlue.opacity(0.90), in: Capsule())
                    .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
                    .padding(.top, 64)
                    Spacer()
                }
                .allowsHitTesting(false)
                .zIndex(51)
            }

            if let exportProgressMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text(exportProgressMessage)
                            .font(.caption.weight(.semibold))
                        Button("Cancel") {
                            activeExportTask?.cancel()
                            activeExportTask = nil
                            self.exportProgressMessage = nil
                            showToast("Export cancelled")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentBlue)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
                    .shadow(radius: 6)
                    .padding(.bottom, toastMessage != nil ? 114 : 76)
                }
                .zIndex(51)
            }

            if let toastMessage {
                VStack {
                    Spacer()
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 76)
                        .task(id: toastRevision) {
                            do { try await Task.sleep(nanoseconds: 1_800_000_000) }
                            catch { return }
                            guard !Task.isCancelled else { return }
                            withAnimation { self.toastMessage = nil }
                        }
                }
                .transition(.opacity)
                .allowsHitTesting(false)
                .zIndex(52)
            }
        }
    }

    @ViewBuilder
    private func crossPaneDragBannerOverlay(targetRole: SplitPaneRole, rootSize: CGSize) -> some View {
        let targetFrame = commandBus.paneFramesInRoot[targetRole] ?? CGRect(
            x: targetRole == .secondary ? rootSize.width * 0.5 : 0,
            y: 0,
            width: rootSize.width * 0.5,
            height: rootSize.height
        )
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.accentBadgeBackground, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                .background(palette.accentBadgeBackground.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(10)
            Label(commandBus.crossPaneDragKindLabel ?? "Drop to Pull Linked Excerpt", systemImage: "arrow.down.doc.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accentBadgeForeground)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(palette.accentBadgeBackground, in: Capsule())
                .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
        }
        .frame(width: targetFrame.width, height: targetFrame.height)
        .position(x: targetFrame.midX, y: targetFrame.midY)
    }

    // MARK: - Top Navigation & Floating Toolbar

    @ViewBuilder
    private var topNavLeftCluster: some View {
        let summary = backlinksSummary(for: activeSplitRole)
        let embeddedBack = isEmbeddedBoardActive(in: activeSplitRole)
        HStack(spacing: 6) {
            Button {
                handleBackAction(for: activeSplitRole)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 44, height: 44)
                    .background(palette.pillBackground, in: Circle())
                    .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(embeddedBack ? "Back to Doc" : "Back")
            .accessibilityHint(embeddedBack ? "Saves changes and returns to the invoking text block" : "")

            Button {
                withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 40, height: 40)
                    .background(palette.pillBackground, in: Circle())
                    .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            if isDualCanvasSplit && effectiveDocument(for: .primary).layoutMode != .textDocument {
                let leftOpen = commandBus.state(for: .primary).showPageManager
                Button {
                    focusedPane = .primary
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if containerSize.width < 920 {
                            commandBus.handlers(for: .secondary)?.closePageManager?()
                        }
                        commandBus.handlers(for: .primary)?.togglePageManager?()
                    }
                } label: {
                    Image(systemName: leftOpen ? "sidebar.right" : "rectangle.stack")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(leftOpen ? palette.accentBlue : palette.pillIcon)
                        .frame(width: 40, height: 40)
                        .background(palette.pillBackground, in: Circle())
                        .overlay(Circle().stroke(leftOpen ? palette.accentBlue.opacity(0.65) : palette.pillBorder, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Left Pane Pages & Media")
            }

            VeritasBacklinksToolbarButton(
                currentCount: summary.currentCount,
                totalCount: summary.totalCount,
                palette: palette
            ) {
                showBacklinksPopover.toggle()
            }
            .popover(isPresented: $showBacklinksPopover) {
                backlinksPopoverContent(for: activeSplitRole)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var topNavRightCluster: some View {
        let targetRole = activeSplitRole
        let targetState = commandBus.state(for: targetRole)
        let targetHandlers = commandBus.handlers(for: targetRole)
        let targetDoc = activeFocusedDocument
        let isFocusedPagedCanvas = (targetDoc.layoutMode != .whiteboard && targetDoc.layoutMode != .textDocument)

        HStack(spacing: 4) {
            Button {
                targetHandlers?.performUndo?()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(!targetState.canUndo ? palette.secondaryText.opacity(0.45) : palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!targetState.canUndo)

            Button {
                targetHandlers?.performRedo?()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(!targetState.canRedo ? palette.secondaryText.opacity(0.45) : palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!targetState.canRedo)

            Divider().frame(height: 18).overlay(palette.pillBorder)

            if isFocusedPagedCanvas {
                Menu {
                    Button {
                        exitPagesViewMode()
                    } label: {
                        Label("Editing", systemImage: pagesViewMode == .editing ? "checkmark" : "pencil.and.outline")
                    }
                    Button {
                        startPagesViewMode(.presentation, for: targetRole)
                    } label: {
                        Label("Presentation", systemImage: pagesViewMode == .presentation ? "checkmark" : "play.rectangle")
                    }
                    Button {
                        startPagesViewMode(.reading, for: targetRole)
                    } label: {
                        Label("Reading Mode", systemImage: pagesViewMode == .reading ? "checkmark" : "book")
                    }
                } label: {
                    Image(systemName: pagesViewMode == .editing
                          ? "rectangle.on.rectangle.angled"
                          : (pagesViewMode == .presentation ? "play.rectangle.fill" : "book.fill"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(pagesViewMode == .editing ? palette.pillIcon : palette.accentBlue)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Editing, Presentation, Reading Mode")
            }

            Menu {
                Button { exportVectorPDFToShareSheet(role: targetRole) } label: {
                    Label("Export Vector PDF", systemImage: "doc.richtext")
                }
                Button { exportVeritasNoteToShareSheet(role: targetRole) } label: {
                    Label("Export Veritas Note (.veritas)", systemImage: "archivebox")
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }

            Menu {
                Button {
                    targetHandlers?.toggleInNoteSearch?()
                } label: {
                    Label("Search in Note", systemImage: "magnifyingglass")
                }
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showCalculator.toggle()
                    }
                } label: {
                    Label(showCalculator ? "Hide Calculator" : "Calculator", systemImage: "plus.forwardslash.minus")
                }
                Divider()
                Button { targetHandlers?.insertTableAtCenter?() } label: {
                    Label("Insert Table", systemImage: "tablecells")
                }
                Button { targetHandlers?.chooseTableSize?() } label: {
                    Label("Custom Table…", systemImage: "tablecells.badge.ellipsis")
                }
                CollectionPlacementCommands(count: targetDoc.collectionReferences.count) { action in
                    targetHandlers?.presentCollection?(action)
                }
                Button { targetHandlers?.insertMindMapAtCenter?() } label: {
                    Label("Insert Mind Map", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Button {
                    targetHandlers?.togglePinsPanel?()
                } label: {
                    Label("Pins (\(targetDoc.pins.count))", systemImage: "pin")
                }
                Divider()
                Button {
                    splitActionTargetRole = targetRole
                    showPaperTemplateSheet = true
                } label: {
                    Label("Templates & Paper", systemImage: "doc.richtext")
                }
                Button {
                    withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
                } label: {
                    Label("Multi-Note Split View", systemImage: "rectangle.split.2x1")
                }
                Divider()
                Menu("View Mode") {
                    if targetDoc.layoutMode == .whiteboard {
                        Label("Infinite Whiteboard (Locked)", systemImage: "lock.fill")
                    } else {
                        Button {
                            mutateDocument(for: targetRole) { $0.layoutMode = .seamless }
                        } label: {
                            Label("Seamless Vertical Scroll", systemImage: targetDoc.layoutMode == .seamless ? "checkmark" : "arrow.up.and.down")
                        }
                        Button {
                            mutateDocument(for: targetRole) { $0.layoutMode = .singlePage }
                        } label: {
                            Label("Single Page Swipe", systemImage: targetDoc.layoutMode == .singlePage ? "checkmark" : "arrow.left.and.right")
                        }
                    }
                }
                Button {
                    mutateDocument(for: targetRole) { $0.isHighlighterBehindText.toggle() }
                } label: {
                    Label(
                        targetDoc.isHighlighterBehindText ? "Highlighter: Behind Ink" : "Highlighter: Over Ink",
                        systemImage: "highlighter"
                    )
                }
                Divider()
                Button { onOpenSettings() } label: {
                    Label("App Settings", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }

            if secondaryDocument != nil {
                Divider().frame(height: 18).overlay(palette.pillBorder)

                Button { swapPrimaryAndSecondaryDocuments() } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Swap split panes")

                Button { closeSecondaryDocument() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close split pane")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 40)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
    }

    private func floatingToolbar(containerSize: CGSize) -> some View {
        let targetRole = activeSplitRole
        let targetState = commandBus.state(for: targetRole)
        let targetHandlers = commandBus.handlers(for: targetRole)
        let targetDoc = activeFocusedDocument

        return FloatingToolbarView(
            activeTool: $activeTool,
            previousInkTool: $previousInkTool,
            isRulerVisible: $showRulerPersistent,
            isCompassVisible: $showCompassOverlay,
            eraserMode: $eraserMode,
            eraserRadius: $eraserRadius,
            eraserTiltToSize: $eraserTiltToSize,
            insertSpaceAxis: $insertSpaceAxis,
            styleState: $styleState,
            dockEdge: $settings.toolbarDock,
            palette: palette,
            isDarkPaper: targetDoc.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme,
            containerSize: containerSize,
            isRecordingAudio: audioManager.records(in: store.assetDirectory(for: targetDoc.id)),
            onTogglePageManager: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isDualCanvasSplit && containerSize.width < 920 {
                        commandBus.handlers(for: targetRole.opposite)?.closePageManager?()
                    }
                    targetHandlers?.togglePageManager?()
                }
            },
            onInsertAction: {
                splitActionTargetRole = targetRole
                showInsertActionDialog = true
            },
            onToggleAudioRecording: {
                toggleAudioRecording(for: targetRole)
            },
            onOpenEditorSettings: { onOpenSettings() },
            onColorPickCustom: { swiftUIColor in
                let uiColor = UIColor(swiftUIColor)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                switch activeTool {
                case .pencil:
                    styleState.pencilColor = picked
                    styleState.pencilColorMode = InkColorMode.adaptive
                case .highlighter:
                    let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleState.highlighterColor.a)
                    styleState.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                case .shapes: styleState.shapeStrokeColor = picked
                default:
                    styleState.penColor = picked
                    styleState.penColorMode = InkColorMode.adaptive
                }
            },
            onClearAllTapes: {
                targetHandlers?.clearAllTapes?()
            },
            onClearHandwritingOnly: {
                targetHandlers?.clearHandwritingOnly?()
            },
            onClearCanvasEverything: {
                targetHandlers?.clearAllCanvas?()
            },
            onDragDockStateChanged: { hovered in
                if toolbarDockDropTarget != hovered {
                    toolbarDockDropTarget = hovered
                }
            },
            isInfiniteCanvas: targetDoc.layoutMode == .whiteboard,
            selectedElementCount: targetState.selectedElementCount,
            extraHorizontalNavReserve: isDualCanvasSplit ? 164 : 24,
            keyObjectAnchorID: Binding(
                get: { commandBus.state(for: targetRole).alignmentKeyObjectID },
                set: { commandBus.handlers(for: targetRole)?.setAlignmentKeyObject?($0) }
            ),
            isKeyObjectAnchorActive: Binding(
                get: { commandBus.state(for: targetRole).isKeyObjectAlignmentMode },
                set: { commandBus.handlers(for: targetRole)?.setKeyObjectAlignmentMode?($0) }
            ),
            onAlignSelection: { command in
                commandBus.handlers(for: targetRole)?.applyAlignment?(command)
            },
            onDistributeSelection: { horizontal, spacingPoints in
                commandBus.handlers(for: targetRole)?.applyDistribute?(horizontal, spacingPoints)
            },
            onAlignmentBarVisibilityChanged: { isOpen in
                isAlignmentBarOpen = isOpen
            }
        )
    }

    @ViewBuilder
    private func toolbarDockDropZonesOverlay(highlighted: ToolbarDockEdge) -> some View {
        ZStack {
            VStack {
                dockDropZoneCapsule(edge: .top, highlighted: highlighted == .top)
                    .frame(width: 340, height: 42)
                    .padding(.top, 14)
                Spacer()
                dockDropZoneCapsule(edge: .bottom, highlighted: highlighted == .bottom)
                    .frame(width: 340, height: 42)
                    .padding(.bottom, 14)
            }
            HStack {
                dockDropZoneCapsule(edge: .left, highlighted: highlighted == .left)
                    .frame(width: 46, height: 320)
                    .padding(.leading, 14)
                Spacer()
                dockDropZoneCapsule(edge: .right, highlighted: highlighted == .right)
                    .frame(width: 46, height: 320)
                    .padding(.trailing, 14)
            }
        }
    }

    private func dockDropZoneCapsule(edge: ToolbarDockEdge, highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(highlighted ? palette.accentBlue.opacity(0.28) : Color.secondary.opacity(0.14))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        highlighted ? palette.accentBlue : Color.secondary.opacity(0.45),
                        style: StrokeStyle(lineWidth: highlighted ? 2.5 : 1.5, dash: [6, 5])
                    )
            )
    }

    @ViewBuilder
    private func squeezeArchMenuOverlay(containerSize: CGSize) -> some View {
        let targetRole = activeSplitRole
        let activeDoc = activeFocusedDocument
        let activeCanUndo = commandBus.state(for: targetRole).canUndo
        LazyTypeErasedNode {
            PencilSqueezeArchMenu(
                activeTool: $activeTool,
                styleState: $styleState,
                eraserMode: $eraserMode,
                eraserTiltToSize: eraserTiltToSize,
                eraserRadius: $eraserRadius,
                palette: palette,
                isDarkPaper: activeDoc.paperColor.isDarkPaper,
                contentMatchesTheme: settings.contentMatchesTheme,
                anchorPoint: squeezeArchAnchorPoint,
                containerSize: containerSize,
                canUndo: activeCanUndo,
                onUndo: {
                    commandBus.handlers(for: targetRole)?.performUndo?()
                },
                onColorPickCustom: { swiftUIColor in
                    let uiColor = UIColor(swiftUIColor)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                    let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                    switch activeTool {
                    case .pencil:
                        styleState.pencilColor = picked
                        styleState.pencilColorMode = InkColorMode.adaptive
                    case .highlighter:
                        let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleState.highlighterColor.a)
                        styleState.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                    case .shapes: styleState.shapeStrokeColor = picked
                    default:
                        styleState.penColor = picked
                        styleState.penColorMode = InkColorMode.adaptive
                    }
                },
                onSqueezeToggle: {
                    handlePencilSqueezePalette(from: targetRole, localViewPoint: nil, paneSize: commandBus.state(for: targetRole).paneSize)
                },
                onDismiss: {
                    withAnimation(.spring(response: 0.22)) {
                        showSqueezeArchMenu = false
                    }
                }
            )
        }
        .zIndex(55)
    }

    // MARK: - Lifecycle & Sheets

    private func attachLifecycleHooks<V: View>(to content: V) -> some View {
        content
            .onAppear { handleRootAppear() }
            .onDisappear { handleRootDisappear() }
            .onChange(of: document.id) { _, _ in
                if pendingDeepLinkJump?.noteID == document.id {
                    DispatchQueue.main.async {
                        pendingDeepLinkJump = nil
                    }
                }
                syncDefaultColorsToThemeIfNeeded()
            }
            .onChange(of: settings.contentMatchesTheme) { oldVal, newVal in
                if oldVal != newVal { flipSelectionColorsForPaperChange() }
            }
            .onChange(of: document.paperColor) { oldVal, newVal in
                if oldVal.isDarkPaper != newVal.isDarkPaper { flipSelectionColorsForPaperChange() }
                if settings.rememberLastPaperForTheme { settings.lastUsedPaperColor = newVal }
            }
            .onChange(of: document.paperPattern) { _, newVal in
                if settings.rememberLastPaperForTheme { settings.lastUsedPaperPattern = newVal }
            }
            .onChange(of: showRulerPersistent) { _, shown in
                guard shown else { return }
                let st = commandBus.state(for: activeSplitRole)
                let size = (st.paneSize.width > 120 && st.paneSize.height > 120) ? st.paneSize : containerSize
                rulerCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            }
            .onChange(of: showCompassOverlay) { _, shown in
                guard shown else { return }
                let st = commandBus.state(for: activeSplitRole)
                let size = (st.paneSize.width > 120 && st.paneSize.height > 120) ? st.paneSize : containerSize
                guard size.width > 120 && size.height > 120 else { return }
                let vp = commandBus.handlers(for: activeSplitRole)?.currentViewport?() ?? st.viewport
                compassCenterCanvas = vp.viewToCanvas(CGPoint(x: size.width * 0.5, y: size.height * 0.45))
                compassRadiusCanvas = max(RulerUnit.cm.pointsPerUnit, compassRadiusCanvas)
            }
            .onChange(of: styleState) { _, newState in
                newState.persistToDefaults()
            }
            .onChange(of: eraserMode) { _, newMode in
                ToolbarToolStyleState.persistEraserMode(newMode)
            }
            .onChange(of: eraserRadius) { _, newRadius in
                ToolbarToolStyleState.persistEraserRadius(newRadius)
            }
            .onChange(of: eraserTiltToSize) { _, enabled in
                ToolbarToolStyleState.persistEraserTiltToSize(enabled)
            }
            .onChange(of: insertSpaceAxis) { _, newAxis in
                ToolbarToolStyleState.persistInsertSpaceAxis(newAxis)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    flushAllOpenPanesToDisk()
                }
            }
            // Remember each pane's page per note so a re-created pane (split-side swap,
            // note switch) can restore it instead of dropping to page 1.
            .onChange(of: commandBus.state(for: .primary).currentPageIndex) { _, index in
                let state = commandBus.state(for: .primary)
                guard state.docID == document.id else { return }
                if lastKnownPageByDocID[document.id] != index {
                    lastKnownPageByDocID[document.id] = index
                }
            }
            .onChange(of: commandBus.state(for: .secondary).currentPageIndex) { _, index in
                let state = commandBus.state(for: .secondary)
                guard let secondaryID = secondaryDocument?.id, state.docID == secondaryID else { return }
                if lastKnownPageByDocID[secondaryID] != index {
                    lastKnownPageByDocID[secondaryID] = index
                }
            }
    }

    private func attachMediaSheets<V: View>(to content: V) -> some View {
        content
            .confirmationDialog("Insert into Note", isPresented: $showInsertActionDialog, titleVisibility: .visible) {
                insertActionButtons
            }
            .sheet(isPresented: $showStickerDrawer) {
                let targetRole = targetRoleForModal
                VeritasStickerDrawerSheet(
                    stickersDirectory: store.stickersDirectory,
                    palette: palette,
                    onPickBuiltIn: { builtIn in
                        commandBus.handlers(for: targetRole)?.insertBuiltInSticker?(builtIn)
                    },
                    onPickCustom: { custom in
                        commandBus.handlers(for: targetRole)?.insertCustomSticker?(custom)
                    }
                )
            }
            .sheet(isPresented: $showEmbedArticleAlert) {
                let targetRole = targetRoleForModal
                EmbedWebArticleSheet(palette: palette) { urlStr, title in
                    commandBus.handlers(for: targetRole)?.insertMediaEmbed?(.webArticle, title, urlStr, nil, nil)
                }
            }
            .sheet(isPresented: $showEmbedVideoSheet) {
                let targetRole = targetRoleForModal
                EmbedVideoSheet(
                    palette: palette,
                    onEmbedURL: { urlStr, title in
                        commandBus.handlers(for: targetRole)?.insertMediaEmbed?(.videoURL, title, urlStr, nil, nil)
                    },
                    onPickPhotoVideo: { tempURL, title in
                        commandBus.handlers(for: targetRole)?.importLocalVideo?(tempURL, title)
                    },
                    onBrowseFilesVideo: {
                        showVideoFilePicker = true
                    }
                )
            }
            .sheet(isPresented: $showVideoFilePicker) {
                let targetRole = targetRoleForModal
                VideoFileDocumentPicker { url in
                    commandBus.handlers(for: targetRole)?.importLocalVideo?(url, url.deletingPathExtension().lastPathComponent)
                }
            }
            .sheet(item: $activeWebArticleEmbed) { embed in
                if let urlStr = embed.urlString, let url = URL(string: urlStr) {
                    EmbeddedWebViewerSheet(title: embed.title, url: url)
                } else {
                    Text("Invalid Article URL")
                }
            }
            .sheet(item: $activeVideoEmbedTarget) { target in
                if target.embed.kind == .videoFile, let assetName = target.embed.assetFilename {
                    EmbeddedAVPlayerSheet(
                        title: target.embed.title,
                        videoURL: PDFAndExportManager.resolveAssetURL(filename: assetName, assetDirectory: target.assetDirectory)
                    )
                } else if let urlStr = target.embed.urlString, let url = URL(string: urlStr) {
                    EmbeddedWebViewerSheet(title: target.embed.title, url: url)
                } else {
                    Text("Video unavailable")
                }
            }
    }

    private func attachSecondarySheets<V: View>(to content: V) -> some View {
        let targetRole = targetRoleForModal
        let useSecondary = (targetRole == .secondary && secondaryDocument != nil)
        let ordinary = useSecondary ? (secondaryDocumentBinding ?? $document) : $document
        let boardID = privateBoards[targetRole]?.entry.id
        let targetDocBinding = boardID == nil ? ordinary : privateBoardBinding(role: targetRole, fallback: ordinary)
        let targetAssetDir = store.assetDirectory(for: targetDocBinding.wrappedValue.id)

        let owner = targetDocBinding.wrappedValue.id
        let saveTarget: () -> Void = {
            if let boardID {
                guard var session = privateBoards[targetRole], session.entry.id == boardID,
                      session.draft.id == owner, session.dirty else { return }
                session.draft.modifiedAt = Date()
                privateBoards[targetRole] = session
            } else if useSecondary {
                guard var sec = secondaryDocument, sec.id == owner else { return }
                sec.modifiedAt = Date()
                secondaryDocument = sec
                store.scheduleSaveDocument(sec, debounce: 0.15)
            } else if document.id == owner {
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
        }

        return content
            .sheet(isPresented: $showPaperTemplateSheet) {
                PaperTemplateConfigSheet(document: targetDocBinding, palette: palette)
                    .onDisappear {
                        saveTarget()
                    }
            }
            .sheet(isPresented: $showAudioSheet) {
                AudioRecordingsSheet(
                    document: targetDocBinding,
                    assetDirectory: targetAssetDir,
                    audioManager: audioManager,
                    palette: palette,
                    onSave: {
                        saveTarget()
                    }
                )
            }
            .sheet(isPresented: $showPDFImportPicker) {
                PDFImportDocumentPicker { url in
                    commandBus.handlers(for: targetRole)?.importPDF?(url)
                }
            }
            .sheet(isPresented: $showBookImportPicker) {
                BookImportDocumentPicker { url in
                    commandBus.handlers(for: targetRole)?.importBook?(url)
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoLibraryPickerView { images in
                    for img in images {
                        insertPickedImage(img, into: targetRole)
                    }
                }
            }
            .sheet(isPresented: $showImageFilePicker) {
                ImageFileDocumentPicker { url in
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let img = PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 2048.0) {
                        insertPickedImage(img, into: targetRole)
                    }
                    PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
                }
            }
            #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
            .fullScreenCover(isPresented: $showDocumentScanner) {
                DocumentCameraScannerView { scannedImages in
                    for img in scannedImages {
                        insertPickedImage(img, into: targetRole)
                    }
                }
            }
            #endif
            .sheet(item: Binding(
                get: { sharePDFURL.map { ShareURLItem(url: $0) } },
                set: { item in
                    if item == nil {
                        if let url = sharePDFURL { try? FileManager.default.removeItem(at: url) }
                        sharePDFURL = nil
                    }
                }
            )) { item in
                ActivityShareSheet(activityItems: [item.url])
            }
    }

    private var targetRoleForModal: SplitPaneRole {
        (splitActionTargetRole == .secondary && secondaryDocument != nil) ? .secondary : .primary
    }

    private func triggerInsertAfterDialogDismissal(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: action)
    }

    @ViewBuilder
    private var insertActionButtons: some View {
        Button("Stickers") { triggerInsertAfterDialogDismissal { showStickerDrawer = true } }
        Button("Embed Web Article") {
            triggerInsertAfterDialogDismissal {
                showEmbedArticleAlert = true
            }
        }
        Button("Embed Video") { triggerInsertAfterDialogDismissal { showEmbedVideoSheet = true } }
        Button("Import PDF Document") { triggerInsertAfterDialogDismissal { showPDFImportPicker = true } }
        Button("Import Book (EPUB / FB2 / MOBI)") { triggerInsertAfterDialogDismissal { showBookImportPicker = true } }
        Button("Choose Photo from Library") { triggerInsertAfterDialogDismissal { showPhotoPicker = true } }
        Button("Insert Image File") { triggerInsertAfterDialogDismissal { showImageFilePicker = true } }
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        if VNDocumentCameraViewController.isSupported {
            Button("Scan Document (Camera)") { triggerInsertAfterDialogDismissal { showDocumentScanner = true } }
        }
        #endif
        Button("Cancel", role: .cancel) {}
    }

    // MARK: - Split Management & Shared Actions

    private func handleRootAppear() {
        didExplicitlyDismiss = false
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        syncDefaultColorsToThemeIfNeeded()
    }

    private func handleRootDisappear() {
        if !settings.keepScreenAwake {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        if !didExplicitlyDismiss {
            flushAllOpenPanesToDisk()
        }
    }

    private func flushAllOpenPanesToDisk() {
        commandBus.handlers(for: .primary)?.syncAndFlushSave?()
        onSaveDocument(document)
        if let sec = secondaryDocument {
            commandBus.handlers(for: .secondary)?.syncAndFlushSave?()
            let updatedSec = secondaryDocument ?? sec
            try? store.saveDocument(updatedSec)
        }
    }

    private func recordingBelongs(to role: SplitPaneRole) -> Bool {
        guard role == .primary || secondaryDocument != nil else { return false }
        return audioManager.records(in: store.assetDirectory(for: effectiveDocument(for: role).id))
    }

    private func canReplacePane(_ role: SplitPaneRole) -> Bool {
        if privateBoards[role] != nil {
            showToast("Return from the private whiteboard before switching this pane.")
            return false
        }
        if recordingBelongs(to: role) {
            showToast("Stop recording before switching this pane.")
            return false
        }
        return true
    }

    private func dismissPrimaryEditor() {
        // Back in a peer must never destroy a board that still owns its own return action.
        if let boardRole = privateBoards.keys.first {
            focusedPane = boardRole
            showToast("Return from the private whiteboard before closing the editor.")
            return
        }
        if audioManager.isRecording {
            guard let owner = SplitPaneRole.allCases.first(where: { recordingBelongs(to: $0) }),
                  let track = audioManager.stopRecording() else {
                showToast("Stop the recording in its original pane before closing.")
                return
            }
            mutateDocument(for: owner) { $0.audioTracks.append(track) }
        }
        flushAllOpenPanesToDisk()
        didExplicitlyDismiss = true
        onDismissWithDocument(document)
    }

    private func swapPrimaryAndSecondaryDocuments() {
        guard secondaryDocument != nil else { return }
        commandBus.handlers(for: .primary)?.syncAndFlushSave?()
        commandBus.handlers(for: .secondary)?.syncAndFlushSave?()
        let currentPri = document
        guard let currentSec = secondaryDocument else { return }
        onSaveDocument(currentPri)
        try? store.saveDocument(currentSec)
        publishPaneSwap(primary: currentPri, secondary: currentSec)
    }

    private func publishPaneSwap(primary currentPri: VeritasDocument, secondary currentSec: VeritasDocument) {
        document = currentSec
        onSaveDocument(currentSec)
        secondaryDocument = currentPri
        if !privateBoards.isEmpty {
            privateBoards = Dictionary(uniqueKeysWithValues: privateBoards.map { ($0.key.opposite, $0.value) })
        }
        focusedPane = focusedPane.opposite
        splitHighlightJump = nil
        if pagesViewMode != .editing { exitPagesViewMode() }
        showToast("Swapped split panes")
    }

    private func closeSecondaryDocument() {
        guard !isClosingSecondaryPane, secondaryDocument != nil else {
            showNoteSwitcher = false
            return
        }
        guard canReplacePane(.secondary) else { return }
        isClosingSecondaryPane = true
        if let sec = secondaryDocument {
            commandBus.handlers(for: .secondary)?.syncAndFlushSave?()
            let updatedSec = secondaryDocument ?? sec
            try? store.saveDocument(updatedSec)
        }
        finishClosingSecondary()
    }

    private func finishClosingSecondary() {
        showNoteSwitcher = false
        splitDragStartRatio = nil
        isDraggingSplitDivider = false
        commandBus.crossPaneDragTarget = nil
        commandBus.clearPane(.secondary)
        focusedPane = .primary
        secondaryDocument = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            isClosingSecondaryPane = false
        }
    }

    private func mutateDocument(for role: SplitPaneRole, _ mutate: (inout VeritasDocument) -> Void) {
        if var session = privateBoards[role] {
            mutate(&session.draft)
            session.draft.layoutMode = .whiteboard
            session.draft.modifiedAt = Date()
            session.dirty = true
            privateBoards[role] = session
            return
        }
        guard recordBoardReturn == nil else { return }
        if role == .secondary {
            guard !isClosingSecondaryPane, var sec = secondaryDocument else { return }
            mutate(&sec)
            sec.modifiedAt = Date()
            secondaryDocument = sec
            store.scheduleSaveDocument(sec, debounce: 0.20)
            LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
                document: sec,
                store: store,
                contentMatchesTheme: settings.contentMatchesTheme
            )
        } else {
            mutate(&document)
            document.modifiedAt = Date()
            onSaveDocument(document)
        }
    }

    private func insertPickedImage(_ uiImage: UIImage, into role: SplitPaneRole) {
        if let insertHandler = commandBus.handlers(for: role)?.insertImage {
            insertHandler(uiImage)
            return
        }
        // Fallback when target pane is a TextDocument
        guard let prepared = PDFAndExportManager.preparedImageAssetData(from: uiImage) else { return }
        let filename = store.importDeduplicatedAssetData(prepared.data, fileExtension: prepared.fileExtension)
        let aspect = max(0.2, min(4.0, Double(uiImage.size.height / max(uiImage.size.width, 1))))
        mutateDocument(for: role) { targetDoc in
            let targetW = 280.0
            let targetH = min(360.0, targetW * aspect)
            let imgY = 60.0 + Double(targetDoc.images.count) * 44.0
            let obj = VeritasImageObject(
                assetFilename: filename,
                rect: RectD(x: 0.0, y: imgY, width: targetW, height: targetH),
                pageIndex: 0,
                textWrapMode: .wrapSquare
            )
            targetDoc.images.append(obj)
        }
        showToast("Inserted Image")
    }

    private func toggleAudioRecording(for role: SplitPaneRole) {
        guard role == .primary || secondaryDocument != nil,
              recordBoardReturn == nil || privateBoards[role] != nil else { return }
        let directory = store.assetDirectory(for: effectiveDocument(for: role).id)
        guard !audioManager.isRecording || audioManager.records(in: directory) else {
            showToast("Stop recording in the original pane.")
            return
        }
        if let track = audioManager.toggleRecording(in: directory) {
            mutateDocument(for: role) { $0.audioTracks.append(track) }
            showToast(track.displayWholeSeconds.map { "Audio saved (\($0)s)" } ?? "Audio saved")
        } else if audioManager.records(in: directory) {
            showToast("Recording audio synced to ink...")
        } else {
            showToast(audioManager.lastError ?? "Recording could not start")
        }
    }

    private func togglePencilEraser() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            activeTool = activeTool == .eraser ? previousInkTool : .eraser
        }
    }

    private func handlePencilSqueezePalette(from role: SplitPaneRole, localViewPoint: CGPoint?, paneSize: CGSize) {
        focusedPane = role
        let now = Date()
        guard now.timeIntervalSince(lastPencilSqueezeAt) > 0.35 else { return }
        lastPencilSqueezeAt = now
        // The frontmost overlay receives a locationless squeeze on dismissal.
        // Do not animate the previous Arch back to the pane fallback point.
        if showSqueezeArchMenu {
            withAnimation(.spring(response: 0.22)) { showSqueezeArchMenu = false }
            return
        }
        let ratio = secondaryDocument == nil ? 1.0 : (role == .primary ? splitRatio : (1.0 - splitRatio))
        let frame = commandBus.paneFramesInRoot[role] ?? CGRect(
            x: role == .secondary ? (containerSize.width * splitRatio + 5) : 0,
            y: 0,
            width: max(containerSize.width * ratio, paneSize.width),
            height: max(containerSize.height, paneSize.height)
        )
        let localPt = localViewPoint ?? CGPoint(x: frame.width * 0.5, y: frame.height * 0.45)
        squeezeArchAnchorPoint = CGPoint(x: frame.minX + localPt.x, y: frame.minY + localPt.y)
        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
            showSqueezeArchMenu = true
        }
    }

    private func startPagesViewMode(_ mode: PagesViewMode, for role: SplitPaneRole) {
        guard mode != .editing else {
            exitPagesViewMode()
            return
        }
        let prepared = commandBus.handlers(for: role)?.sanitizeForReaderOrExport?()
            ?? ((role == .secondary ? secondaryDocument : nil) ?? document)
        guard prepared.layoutMode != .whiteboard,
              prepared.layoutMode != .textDocument,
              !prepared.pages.isEmpty else { return }
        pagesReaderTargetRole = role
        pagesReaderCurrentPage = commandBus.state(for: role).currentPageIndex
        readerSnapshotDoc = prepared
        pagesReaderAnnotating = false
        withAnimation(.easeInOut(duration: 0.2)) {
            pagesViewMode = mode
        }
    }

    private func exitPagesViewMode() {
        let role = pagesReaderTargetRole
        let landingPage = pagesReaderCurrentPage
        pagesReaderAnnotating = false
        readerSnapshotDoc = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            pagesViewMode = .editing
        }
        commandBus.handlers(for: role)?.jumpToPage?(landingPage)
    }

    private func highlightReaderSelection(
        role: SplitPaneRole,
        pageIndex: Int,
        lineRects: [RectD],
        color: ColorRGBA
    ) {
        guard !lineRects.isEmpty else { return }
        let useSecondary = (role == .secondary && secondaryDocument != nil)
        var target = useSecondary ? (secondaryDocument ?? document) : document
        for r in lineRects {
            let yMid = r.midY
            let width = max(12.0, r.height * 0.92)
            let p0 = Vec2(r.x + 2, yMid)
            let p1 = Vec2(r.maxX - 2, yMid)
            let mid = (p0 + p1) * 0.5
            let seg = CubicInkSegment(
                p0: p0,
                cp1: (p0 + mid) * 0.5,
                cp2: (mid + p1) * 0.5,
                p1: p1,
                width0: width,
                width1: width
            )
            let stroke = InkStroke(
                tool: .highlighter,
                dashPattern: .solid,
                color: color,
                baseWidth: width,
                nibAngle: 0,
                pageIndex: pageIndex,
                segments: [seg]
            )
            target.strokes.append(stroke)
        }
        target.modifiedAt = Date()
        if useSecondary {
            secondaryDocument = target
            store.scheduleSaveDocument(target, debounce: 0.15)
        } else {
            document = target
            onSaveDocument(target)
        }
        LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
            document: target,
            store: store,
            contentMatchesTheme: settings.contentMatchesTheme
        )
        readerSnapshotDoc = target
        commandBus.handlers(for: role)?.rebuildSpatialAndSync?()
    }

    private func removeHighlightReaderSelection(
        role: SplitPaneRole,
        pageIndex: Int,
        lineRects: [RectD]
    ) {
        let useSecondary = (role == .secondary && secondaryDocument != nil)
        var target = useSecondary ? (secondaryDocument ?? document) : document
        let idsToRemove = PagesReaderOverlay.matchingHighlightStrokeIDs(
            in: target,
            pageIndex: pageIndex,
            lineRects: lineRects
        )
        guard !idsToRemove.isEmpty else { return }
        target.strokes.removeAll { idsToRemove.contains($0.id) }
        target.modifiedAt = Date()
        if useSecondary {
            secondaryDocument = target
            store.scheduleSaveDocument(target, debounce: 0.15)
        } else {
            document = target
            onSaveDocument(target)
        }
        LibraryThumbnailWarmScheduler.shared.scheduleIdleWarm(
            document: target,
            store: store,
            contentMatchesTheme: settings.contentMatchesTheme
        )
        readerSnapshotDoc = target
        commandBus.handlers(for: role)?.rebuildSpatialAndSync?()
    }

    private func exportVectorPDFToShareSheet(role: SplitPaneRole) {
        guard exportProgressMessage == nil else {
            showToast("Export in progress…")
            return
        }
        var targetDoc = commandBus.handlers(for: role)?.sanitizeForReaderOrExport?()
            ?? ((role == .secondary ? secondaryDocument : nil) ?? document)
        targetDoc.sanitizeCanvasElements()
        let targetDir = store.assetDirectory(for: targetDoc.id)
        let stickersDir = store.stickersDirectory
        let matchesTheme = settings.contentMatchesTheme
        let trimmedTitle = targetDoc.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = (trimmedTitle.isEmpty ? "Untitled Note" : trimmedTitle).replacingOccurrences(of: "/", with: "-")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).pdf")
        if let prior = sharePDFURL { try? FileManager.default.removeItem(at: prior) }
        exportProgressMessage = "Exporting PDF…"

        activeExportTask?.cancel()
        activeExportTask = Task {
            let exportedURL: URL? = await Task.detached(priority: .userInitiated) {
                let data = PDFAndExportManager.exportVectorPDF(
                    document: targetDoc,
                    assetDirectory: targetDir,
                    stickersDirectory: stickersDir,
                    contentMatchesTheme: matchesTheme,
                    shouldCancel: { Task.isCancelled }
                )
                guard !Task.isCancelled, !data.isEmpty else { return nil }
                do {
                    try? FileManager.default.removeItem(at: outURL)
                    try data.write(to: outURL, options: .atomic)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: outURL)
                        return nil
                    }
                    return outURL
                } catch {
                    return nil
                }
            }.value

            await MainActor.run {
                let wasCancelled = Task.isCancelled
                activeExportTask = nil
                exportProgressMessage = nil
                guard !wasCancelled else { return }
                if let exportedURL {
                    sharePDFURL = exportedURL
                } else {
                    showToast("Export failed")
                }
            }
        }
    }

    private func exportVeritasNoteToShareSheet(role: SplitPaneRole) {
        guard exportProgressMessage == nil else {
            showToast("Export in progress…")
            return
        }
        var targetDoc = commandBus.handlers(for: role)?.sanitizeForReaderOrExport?()
            ?? ((role == .secondary ? secondaryDocument : nil) ?? document)
        targetDoc.sanitizeCanvasElements()
        let targetDir = store.assetDirectory(for: targetDoc.id)
        let trimmedTitle = targetDoc.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = (trimmedTitle.isEmpty ? "Untitled Note" : trimmedTitle).replacingOccurrences(of: "/", with: "-")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).veritas")
        if let prior = sharePDFURL { try? FileManager.default.removeItem(at: prior) }
        exportProgressMessage = "Packaging Veritas Note…"

        activeExportTask?.cancel()
        activeExportTask = Task {
            let exportedURL: URL? = await Task.detached(priority: .userInitiated) {
                do {
                    let data = try PDFAndExportManager.exportVeritasArchive(document: targetDoc, assetDirectory: targetDir)
                    guard !Task.isCancelled else { return nil }
                    try? FileManager.default.removeItem(at: outURL)
                    try data.write(to: outURL, options: .atomic)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: outURL)
                        return nil
                    }
                    return outURL
                } catch {
                    return nil
                }
            }.value

            await MainActor.run {
                let wasCancelled = Task.isCancelled
                activeExportTask = nil
                exportProgressMessage = nil
                guard !wasCancelled else { return }
                if let exportedURL {
                    sharePDFURL = exportedURL
                } else {
                    showToast("Veritas export failed")
                }
            }
        }
    }

    private var noteSwitcherDrawerOverlay: some View {
        let manifestSummaries = store.loadManifestOrBootstrap().summaries
        let liveSummaries = (manifestSummaries.isEmpty ? allSummaries : manifestSummaries)
            .sorted { $0.modifiedAt > $1.modifiedAt }
        return HStack {
            MultiNoteSwitcherDrawer(
                summaries: liveSummaries,
                currentPrimaryID: document.id,
                secondaryNoteID: secondaryDocument?.id,
                palette: palette,
                onOpenPrimary: { chosenID in
                    showNoteSwitcher = false
                    guard chosenID != document.id else { return }
                    if let sec = secondaryDocument, sec.id == chosenID {
                        swapPrimaryAndSecondaryDocuments()
                        return
                    }
                    guard canReplacePane(.primary) else { return }
                    if let loaded = try? store.loadDocument(id: chosenID) {
                        commandBus.handlers(for: .primary)?.syncAndFlushSave?()
                        onSaveDocument(document)
                        focusedPane = .primary
                        document = loaded
                        onSaveDocument(loaded)
                        ocrIndexer.indexEntireDocument(loaded)
                    }
                },
                onOpenSecondary: { chosenID in
                    if chosenID == document.id {
                        showToast("Note is already open on the left side")
                        return
                    }
                    showNoteSwitcher = false
                    if let curSec = secondaryDocument {
                        guard curSec.id != chosenID, canReplacePane(.secondary) else { return }
                        commandBus.handlers(for: .secondary)?.syncAndFlushSave?()
                        try? store.saveDocument(secondaryDocument ?? curSec)
                    }
                    if let loaded = try? store.loadDocument(id: chosenID) {
                        isClosingSecondaryPane = false
                        secondaryDocument = loaded
                        focusedPane = .secondary
                        ocrIndexer.indexEntireDocument(loaded)
                    }
                },
                onCloseSecondary: {
                    showNoteSwitcher = false
                    closeSecondaryDocument()
                },
                onDismiss: { showNoteSwitcher = false }
            )
            Spacer()
        }
        .background(Color.black.opacity(0.24).ignoresSafeArea().onTapGesture { showNoteSwitcher = false })
        .transition(.move(edge: .leading))
        .zIndex(70)
    }

    private func syncDefaultColorsToThemeIfNeeded() {
        // Single source of truth (shared with the canvas pane). Never clobbers an explicit literal
        // Black/White choice, and treats pen & pencil independently.
        styleState = VeritasInkThemeDefaultSync.synced(
            styleState,
            isDarkPaper: activeFocusedDocument.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme
        )
    }

    /// Auto-switches the selected Black ⇄ White when the paper polarity actually changes, so the
    /// active chip follows the canvas. Already-drawn ink keeps its own authored polarity.
    private func flipSelectionColorsForPaperChange() {
        styleState = VeritasInkThemeDefaultSync.synced(
            styleState,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme
        )
    }

    private func showToast(_ msg: String) {
        withAnimation {
            toastRevision &+= 1
            toastMessage = msg
        }
    }

    // MARK: - Backlinks, Deep Links & Cross-Pane Excerpts

    private func backlinksSummary(for role: SplitPaneRole) -> (
        allLinks: [VeritasLibraryStore.VeritasBacklinkReference],
        currentPageLinks: [VeritasLibraryStore.VeritasBacklinkReference],
        totalCount: Int,
        currentCount: Int
    ) {
        let st = commandBus.state(for: role)
        let targetDoc = (role == .secondary ? secondaryDocument : nil) ?? document
        let allLinks = st.backlinksByPage.keys.sorted().flatMap { st.backlinksByPage[$0] ?? [] }
        let currentPageLinks = (targetDoc.layoutMode == .whiteboard)
            ? allLinks
            : (st.backlinksByPage[st.currentPageIndex] ?? [])
        return (allLinks, currentPageLinks, allLinks.count, currentPageLinks.count)
    }

    @ViewBuilder
    private func backlinksPopoverContent(for role: SplitPaneRole) -> some View {
        let st = commandBus.state(for: role)
        let targetDoc = (role == .secondary ? secondaryDocument : nil) ?? document
        VeritasBacklinksPopoverView(
            backlinksByPage: st.backlinksByPage,
            currentPageIndex: st.currentPageIndex,
            isWhiteboard: targetDoc.layoutMode == .whiteboard,
            palette: palette
        ) { ref in
            showBacklinksPopover = false
            navigateToBacklink(ref)
        }
    }

    private func navigateToDeepLink(_ link: VeritasDeepLinkSource) {
        navigateToTargetNote(
            noteID: link.sourceNoteID,
            pageIndex: link.sourcePageIndex,
            normRect: link.normalizedRect,
            fallbackCanvasRect: link.sourceCanvasRect
        )
    }

    private func navigateToBacklink(_ ref: VeritasLibraryStore.VeritasBacklinkReference) {
        navigateToTargetNote(
            noteID: ref.citingNoteID,
            pageIndex: ref.citingPageIndex,
            normRect: nil,
            fallbackCanvasRect: ref.citingRect
        )
    }

    private func navigateDaily(_ target: VeritasDocument, creating: Bool, from sourceID: UUID,
                               role: SplitPaneRole) throws {
        let current = role == .primary ? document : secondaryDocument
        guard let current, current.id == sourceID, current.layoutMode == .textDocument,
              canReplacePane(role), DailyNoteIndex(allSummaries).accepts(target, creating: creating) else { throw TextBlockError.stale }
        if document.id == target.id || secondaryDocument?.id == target.id {
            focusedPane = document.id == target.id ? .primary : .secondary
            return
        }
        try store.saveDocument(current)
        ocrIndexer.syncTypedContentImmediately(document: current)
        onSaveDocument(current)
        if creating {
            try store.saveDocument(target)
            onSaveDocument(target)
        }
        if role == .primary { document = target } else { secondaryDocument = target }
        focusedPane = role
        ocrIndexer.indexEntireDocument(target)
    }

    private func privateBoardBinding(role: SplitPaneRole, fallback: Binding<VeritasDocument>) -> Binding<VeritasDocument> {
        Binding(
            get: { privateBoards[role]?.draft ?? fallback.wrappedValue },
            set: { updated in
                guard var session = privateBoards[role], session.entry.id == updated.id else { return }
                var isolated = updated
                isolated.isPrivateDocBoard = true
                isolated.subjectId = nil
                session.draft = isolated
                session.dirty = true
                privateBoards[role] = session
            }
        )
    }

    private func returnFromPrivateBoard(role: SplitPaneRole) {
        commandBus.handlers(for: role)?.syncAndFlushSave?()
        guard var session = privateBoards[role] else { return }
        let directory = store.assetDirectory(for: session.draft.id)
        if audioManager.records(in: directory) {
            guard let track = audioManager.stopRecording() else {
                showToast("Stop recording before leaving this board.")
                return
            }
            session.draft.audioTracks.append(track)
            session.dirty = true
            privateBoards[role] = session
        }
        if audioManager.ownsPlayback(session.draft.id) {
            audioManager.stopPlayback()
        }
        let parent = role == .primary ? document : secondaryDocument
        guard let parent, parent.id == session.parentID else {
            showToast("Parent Doc unavailable. Keep this whiteboard open to retry.")
            return
        }
        if session.dirty {
            guard DocsPrivateBoardStore.hasPlacement(session.entry.id, at: session.source, in: parent) else {
                showToast("The source block changed. Your whiteboard draft is still open.")
                return
            }
            do {
                try DocsRecordSession.prepareBoardAudio(&session.draft, store: store,
                    preserving: recordBoardReturn == nil ? session.initialTrackIDs : [])
                let rendered = DocsPrivateBoardStore.renderPreviewPNG(
                    for: session.draft,
                    store: store,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    parentID: parent.id
                )
                let committed = try DocsPrivateBoardStore.commit(
                    session.draft,
                    entry: session.entry,
                    expectedRevision: session.expectedRevision,
                    into: parent,
                    store: store,
                    previewData: rendered.png,
                    clearPreviewWhenEmpty: rendered.isEmpty
                )
                if let recordBoardReturn {
                    document = committed.updatedParent
                    recordBoardReturn(session.source)
                    return
                }
                try store.saveDocument(committed.updatedParent)
                if role == .primary { document = committed.updatedParent } else { secondaryDocument = committed.updatedParent }
                onSaveDocument(committed.updatedParent)
                ocrIndexer.syncTypedContentImmediately(document: committed.updatedParent)
            } catch {
                showToast(error.localizedDescription)
                return
            }
        }
        if let recordBoardReturn {
            recordBoardReturn(session.source)
            return
        }
        privateBoards[role] = nil
        focusedPane = role
        blockJump = TextBlockJump(address: session.source)
    }

    private func openEmbeddedBoard(_ id: UUID, source: TextBlockAddress, role: SplitPaneRole) {
        let origin = role == .primary ? document : secondaryDocument
        guard canReplacePane(role) else { return }
        guard let origin, privateBoards[role] == nil,
              DocsPrivateBoardStore.hasPlacement(id, at: source, in: origin)
        else { showToast("Whiteboard unavailable"); return }

        // R4: Explicit Doc-owned private board resolution. NEVER falls through to Library.
        if let entry = DocsPrivateBoardRules.entry(for: id, in: origin) {
            if let existingPane = privateBoards.first(where: { $0.value.parentID == origin.id && $0.value.entry.id == id })?.key {
                focusedPane = existingPane
                return
            }
            do {
                let draft = try DocsPrivateBoardStore.editorDraft(for: entry, parent: origin, store: store)
                try store.saveDocument(origin)
                ocrIndexer.syncTypedContentImmediately(document: origin)
                onSaveDocument(origin)
                privateBoards[role] = PrivateBoardSession(
                    parentID: origin.id,
                    source: source,
                    entry: entry,
                    expectedRevision: entry.revision,
                    initialTrackIDs: Set(draft.audioTracks.map(\.id)),
                    draft: draft
                )
                focusedPane = role
            } catch {
                showToast(error.localizedDescription)
            }
            return
        }

        // Legacy or deliberately linked standalone Library whiteboard (preserved unchanged).
        guard let summary = NoteCardSummary.latestByID(allSummaries)[id], summary.isWhiteboard, summary.deletedAt == nil
        else { showToast("Whiteboard unavailable"); return }
        if document.id == id || secondaryDocument?.id == id {
            focusedPane = document.id == id ? .primary : .secondary
        } else {
            do {
                let target = try store.loadDocument(id: id)
                guard target.id == id, target.layoutMode == .whiteboard, target.deletedAt == nil else {
                    showToast("Whiteboard unavailable")
                    return
                }
                try store.saveDocument(origin)
                ocrIndexer.syncTypedContentImmediately(document: origin)
                onSaveDocument(origin)
                if role == .primary { document = target } else { secondaryDocument = target }
                focusedPane = role
            } catch { showToast("Could not save the note or open the whiteboard"); return }
        }
        boardReturn[id] = source
    }

    private func returnFromBoard(_ id: UUID, to source: TextBlockAddress, role: SplitPaneRole) {
        commandBus.handlers(for: role)?.syncAndFlushSave?()
        let board = role == .primary ? document : secondaryDocument
        guard let board, board.id == id, canReplacePane(role) else { return }
        do { try store.saveDocument(board) }
        catch { showToast("Could not save the whiteboard"); return }
        onSaveDocument(board)
        if document.id == source.noteID || secondaryDocument?.id == source.noteID {
            focusedPane = document.id == source.noteID ? .primary : .secondary
        } else {
            guard let loaded = try? store.loadDocument(id: source.noteID),
                  loaded.id == source.noteID, loaded.deletedAt == nil, loaded.layoutMode == .textDocument else {
                showToast("Original note unavailable")
                return
            }
            if role == .primary { document = loaded } else { secondaryDocument = loaded }
            focusedPane = role
        }
        boardReturn[id] = nil
        blockJump = TextBlockJump(address: source)
    }

    private func navigateToBlock(_ address: TextBlockAddress, from role: SplitPaneRole) {
        if document.id == address.noteID, document.layoutMode == .textDocument, document.deletedAt == nil {
            focusedPane = .primary
        } else if let other = secondaryDocument, other.id == address.noteID,
                  other.layoutMode == .textDocument, other.deletedAt == nil {
            focusedPane = .secondary
        } else {
            guard canReplacePane(role) else { return }
            store.flushPendingSaves(for: address.noteID)
            guard let loaded = try? store.loadDocument(id: address.noteID), loaded.id == address.noteID,
                  loaded.deletedAt == nil, loaded.layoutMode == .textDocument,
                  loaded.textBlocks?.contains(where: { $0.id == address.blockID }) == true else {
                showToast("Linked note or paragraph unavailable")
                return
            }
            let source = role == .primary ? document : secondaryDocument
            guard let source else { return }
            do {
                try store.saveDocument(source)
            } catch {
                showToast("Could not save this note before switching")
                return
            }
            ocrIndexer.syncTypedContentImmediately(document: source)
            if role == .primary {
                onSaveDocument(source)
                document = loaded
                onSaveDocument(loaded)
            } else {
                secondaryDocument = loaded
            }
            focusedPane = role
            ocrIndexer.indexEntireDocument(loaded)
        }
        blockJump = TextBlockJump(address: address)
    }

    private func navigateToTargetNote(
        noteID: UUID,
        pageIndex: Int,
        normRect: RectD?,
        fallbackCanvasRect: RectD?
    ) {
        func computeNormRect(in doc: VeritasDocument) -> RectD {
            if let nr = normRect { return nr }
            if let cr = fallbackCanvasRect {
                let pRect = PDFAndExportManager.pageCanvasRect(in: doc, pageIndex: pageIndex)
                if pRect.width > 1 && pRect.height > 1 {
                    return RectD(
                        x: max(0, min(1, (cr.x - pRect.x) / pRect.width)),
                        y: max(0, min(1, (cr.y - pRect.y) / pRect.height)),
                        width: max(0.05, min(1, cr.width / pRect.width)),
                        height: max(0.04, min(1, cr.height / pRect.height))
                    )
                }
            }
            return RectD(x: 0.1, y: 0.1, width: 0.8, height: 0.25)
        }

        if noteID == document.id {
            let nr = computeNormRect(in: document)
            focusedPane = .primary
            if let jumpHandler = commandBus.handlers(for: .primary)?.jumpToSearchTarget {
                jumpHandler(pageIndex, nr)
            } else {
                splitHighlightJump = (nonce: UUID(), noteID: noteID, pageIndex: pageIndex, normRect: nr)
            }
            return
        }

        if let sec = secondaryDocument, sec.id == noteID {
            let nr = computeNormRect(in: sec)
            focusedPane = .secondary
            if let jumpHandler = commandBus.handlers(for: .secondary)?.jumpToSearchTarget {
                jumpHandler(pageIndex, nr)
            } else {
                splitHighlightJump = (nonce: UUID(), noteID: noteID, pageIndex: pageIndex, normRect: nr)
            }
            return
        }

        guard canReplacePane(.primary) else { return }
        if let loaded = try? store.loadDocument(id: noteID) {
            commandBus.handlers(for: .primary)?.syncAndFlushSave?()
            onSaveDocument(document)
            let nr = computeNormRect(in: loaded)
            pendingDeepLinkJump = (noteID: loaded.id, pageIndex: pageIndex, normRect: nr)
            document = loaded
            focusedPane = .primary
            ocrIndexer.indexEntireDocument(loaded)
        } else {
            showToast("Source note not found")
        }
    }

    private func sendLinkedExcerptPayload(
        _ payload: VeritasEditorClipboard.LinkedExcerptPayload,
        from sourceRole: SplitPaneRole,
        dropCanvasPoint: Vec2?
    ) -> Bool {
        let targetRole = sourceRole.opposite
        if targetRole == .secondary {
            guard var sec = secondaryDocument else { return false }
            if sec.layoutMode != .textDocument, let handler = commandBus.handlers(for: .secondary)?.receiveLinkedExcerptDrop {
                handler(payload, dropCanvasPoint)
                return true
            }
            let ok = VeritasDeepLinkExcerptHelper.insertPayload(
                payload,
                into: &sec,
                targetStore: store,
                preferredVisibleCenter: commandBus.handlers(for: .secondary)?.visibleCanvasCenter?()
                    ?? commandBus.state(for: .secondary).visibleCanvasCenter,
                preferredCanvasDropPoint: dropCanvasPoint,
                preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[sec.id]
            )
            if ok {
                secondaryDocument = sec
                try? store.saveDocument(sec)
                LibraryThumbnailWarmScheduler.shared.warmNow(
                    document: sec,
                    store: store,
                    contentMatchesTheme: settings.contentMatchesTheme
                )
                commandBus.handlers(for: .primary)?.rebuildSpatialAndSync?()
                showToast("Excerpt sent with deep link")
            }
            return ok
        } else {
            if document.layoutMode != .textDocument, let handler = commandBus.handlers(for: .primary)?.receiveLinkedExcerptDrop {
                handler(payload, dropCanvasPoint)
                return true
            }
            var updated = document
            let ok = VeritasDeepLinkExcerptHelper.insertPayload(
                payload,
                into: &updated,
                targetStore: store,
                preferredVisibleCenter: commandBus.handlers(for: .primary)?.visibleCanvasCenter?()
                    ?? commandBus.state(for: .primary).visibleCanvasCenter,
                preferredCanvasDropPoint: dropCanvasPoint,
                preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
            )
            if ok {
                document = updated
                onSaveDocument(updated)
                commandBus.handlers(for: .secondary)?.rebuildSpatialAndSync?()
                showToast("Excerpt sent with deep link")
            }
            return ok
        }
    }

    private func openSendExcerptToPageSheet(
        sourceRole: SplitPaneRole,
        kind: VeritasExcerptPullKind,
        pageIndex: Int,
        canvasRect: RectD,
        selectedBoxes: Set<UUID>,
        explicitText: String?,
        explicitImageFilename: String?,
        clipPolygon: [Vec2] = []
    ) {
        let srcDoc = (sourceRole == .secondary ? secondaryDocument : nil) ?? document
        pendingExcerptSourceForPageSheet = PendingExcerptPageTransfer(
            sourceRole: sourceRole,
            sourceDoc: srcDoc,
            sourceAssetDir: store.assetDirectory(for: srcDoc.id),
            kind: kind,
            pageIndex: pageIndex,
            canvasRect: canvasRect,
            selectedBoxes: selectedBoxes,
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            clipPolygon: clipPolygon
        )
        showSendExcerptToPageSheet = true
    }

    @ViewBuilder
    private var sendExcerptToPageSheetContent: some View {
        NavigationStack {
            List {
                if let pending = pendingExcerptSourceForPageSheet {
                    let targetDocRef = (pending.sourceRole == .secondary ? secondaryDocument : nil) ?? document
                    Section("Choose Target Page in \(targetDocRef.title)") {
                        ForEach(targetDocRef.pages.indices, id: \.self) { idx in
                            Button {
                                applySendExcerptToTargetPage(idx)
                            } label: {
                                HStack {
                                    Text(targetDocRef.pages[idx].pdfAssetFilename != nil ? "PDF Page \(idx + 1)" : "Page \(idx + 1)")
                                        .foregroundStyle(palette.primaryText)
                                    Spacer()
                                    if idx == pending.pageIndex {
                                        Text("Current")
                                            .font(.caption)
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Send Excerpt to Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        pendingExcerptSourceForPageSheet = nil
                        showSendExcerptToPageSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func applySendExcerptToTargetPage(_ targetPageIdx: Int) {
        guard let pending = pendingExcerptSourceForPageSheet else {
            showSendExcerptToPageSheet = false
            return
        }
        pendingExcerptSourceForPageSheet = nil
        showSendExcerptToPageSheet = false

        var inserted = false
        if pending.sourceRole == .secondary, var sec = secondaryDocument {
            inserted = VeritasDeepLinkExcerptHelper.insertExcerpt(
                kind: pending.kind,
                from: sec,
                sourceAssetDir: store.assetDirectory(for: sec.id),
                pageIndex: pending.pageIndex,
                canvasRect: pending.canvasRect,
                contentMatchesTheme: settings.contentMatchesTheme,
                selectedTextBoxIDs: pending.selectedBoxes,
                explicitText: pending.explicitText,
                explicitImageFilename: pending.explicitImageFilename,
                clipPolygon: pending.clipPolygon,
                into: &sec,
                targetStore: store,
                targetAssetDir: store.assetDirectory(for: sec.id),
                preferredTargetPageIndex: targetPageIdx
            )
            if inserted {
                secondaryDocument = sec
                try? store.saveDocument(sec)
                commandBus.handlers(for: .secondary)?.rebuildSpatialAndSync?()
            }
        } else {
            var updated = document
            inserted = VeritasDeepLinkExcerptHelper.insertExcerpt(
                kind: pending.kind,
                from: document,
                sourceAssetDir: store.assetDirectory(for: document.id),
                pageIndex: pending.pageIndex,
                canvasRect: pending.canvasRect,
                contentMatchesTheme: settings.contentMatchesTheme,
                selectedTextBoxIDs: pending.selectedBoxes,
                explicitText: pending.explicitText,
                explicitImageFilename: pending.explicitImageFilename,
                clipPolygon: pending.clipPolygon,
                into: &updated,
                targetStore: store,
                targetAssetDir: store.assetDirectory(for: updated.id),
                preferredTargetPageIndex: targetPageIdx
            )
            if inserted {
                document = updated
                onSaveDocument(updated)
                commandBus.handlers(for: .primary)?.rebuildSpatialAndSync?()
            }
        }
        if inserted {
            showToast("Sent excerpt to Page \(targetPageIdx + 1)")
        }
    }
}


// MARK: - Helper Sheets (Templates, Audio Transcripts, Pickers, Share)

private struct PaperTemplateConfigSheet: View {
    @Binding var document: VeritasDocument
    let palette: VeritasThemePalette
    @Environment(\.dismiss) private var dismiss

    private let colorCols = Array(repeating: GridItem(.adaptive(minimum: 56), spacing: 10), count: 4)

    var body: some View {
        NavigationStack {
            Form {
                Section("Live Preview") {
                    HStack {
                        Spacer()
                        GeometryReader { geo in
                            Canvas { ctx, size in
                                let r = CGRect(origin: .zero, size: size)
                                let bg = document.paperColor.lightColor
                                ctx.fill(Path(r), with: .color(Color(rgba: bg)))
                                PaperCanvasUnderlayView.drawThumbnailPattern(
                                    in: &ctx,
                                    rect: r,
                                    pattern: document.paperPattern,
                                    isDark: document.paperColor.isDarkPaper
                                )
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                        .frame(width: 170, height: 210)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(palette.cardBorder, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Paper Theme") {
                    LazyVGrid(columns: colorCols, spacing: 10) {
                        ForEach(PaperThemeColor.allCases, id: \.self) { tone in
                            let selected = document.paperColor == tone
                            Button {
                                document.paperColor = tone
                                document.modifiedAt = Date()
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(Color(rgba: tone.lightColor))
                                        .frame(width: 32, height: 32)
                                        .overlay(
                                            Circle().stroke(
                                                selected ? palette.accentBlue : Color.gray.opacity(0.35),
                                                lineWidth: selected ? 3 : 1
                                            )
                                        )
                                    Text(tone.displayName)
                                        .font(.caption2.weight(selected ? .bold : .regular))
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Paper Pattern") {
                    Picker("Pattern", selection: $document.paperPattern) {
                        Text("Blank").tag(PaperTemplatePattern.blank)
                        Text("Small Dots").tag(PaperTemplatePattern.dotsSmall)
                        Text("Medium Dots").tag(PaperTemplatePattern.dotsMedium)
                        Text("Narrow Ruled").tag(PaperTemplatePattern.linesNarrow)
                        Text("College Ruled").tag(PaperTemplatePattern.linesCollege)
                        Text("Wide Ruled").tag(PaperTemplatePattern.linesWide)
                        Text("Small Grid").tag(PaperTemplatePattern.gridSmall)
                        Text("Engineering Grid").tag(PaperTemplatePattern.gridEngineering)
                        Text("Cornell").tag(PaperTemplatePattern.cornell)
                        Text("Isometric").tag(PaperTemplatePattern.isometric)
                        Text("Music Staff").tag(PaperTemplatePattern.music)
                        Text("Checklist").tag(PaperTemplatePattern.checklist)
                        Text("Penmanship").tag(PaperTemplatePattern.penmanship)
                        Text("Day Planner").tag(PaperTemplatePattern.dayPlanner)
                        Text("Week Planner").tag(PaperTemplatePattern.weekPlanner)
                        Text("Storyboard").tag(PaperTemplatePattern.storyboard)
                    }
                }

                Section("Paper Size") {
                    if document.layoutMode == .whiteboard {
                        LabeledContent("Paper Size") {
                            Label("Infinite Whiteboard (Locked)", systemImage: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("Paper Size", selection: $document.paperSize) {
                            Text("US Letter").tag(PaperSizePreset.letter)
                            Text("US Legal").tag(PaperSizePreset.legal)
                            Text("Tabloid").tag(PaperSizePreset.tabloid)
                            Text("A4").tag(PaperSizePreset.a4)
                            Text("A5").tag(PaperSizePreset.a5)
                            Text("A3").tag(PaperSizePreset.a3)
                            Text("Widescreen 16:9").tag(PaperSizePreset.widescreen)
                        }
                    }
                }

                Section("Text & Margins") {
                    Toggle("Narrow Margins", isOn: $document.narrowMargins)
                    Picker("Default Font", selection: $document.defaultFontFamily) {
                        ForEach(["Inter"] + UIFont.familyNames.sorted(), id: \.self) { fam in
                            Text(fam).tag(fam)
                        }
                    }
                    Picker("Handwriting Language", selection: $document.handwritingLanguage) {
                        Text("English (US)").tag("en_US")
                        Text("English (UK)").tag("en_GB")
                        Text("Hindi (Devanagari)").tag("hi_IN")
                        Text("Hinglish (English + India)").tag("en_IN")
                        Text("Arabic").tag("ar_SA")
                        Text("Hebrew").tag("he_IL")
                        Text("Spanish").tag("es_ES")
                        Text("French").tag("fr_FR")
                        Text("German").tag("de_DE")
                        Text("Japanese").tag("ja_JP")
                        Text("Chinese (Simplified)").tag("zh_Hans")
                    }
                }
            }
            .navigationTitle("Templates & Paper")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }
}

/// A delayed action must still address the original, unchanged recording.
struct DocsAudioTarget {
    let owner: UUID
    let track: VeritasAudioTrack

    func index(in document: VeritasDocument) -> Int? {
        guard document.id == owner, document.deletedAt == nil,
              let index = document.audioTracks.firstIndex(of: track),
              document.audioTracks.filter({ $0.id == track.id }).count == 1 else { return nil }
        return index
    }

    func removableLocalFile(_ url: URL, in document: VeritasDocument, directory: URL) -> Bool {
        guard index(in: document) != nil, !VeritasLibraryStore.isContentAddressedAssetName(track.filename),
              track.filename.hasPrefix("Recording_"), track.filename.hasSuffix(".m4a"),
              (track.filename as NSString).lastPathComponent == track.filename,
              url.standardizedFileURL.deletingLastPathComponent() == directory.standardizedFileURL,
              url.lastPathComponent == track.filename else { return false }
        return !document.audioTracks.contains { $0.id != track.id && $0.filename == track.filename }
    }
}

struct AudioRecordingsSheet: View {
    @State private var transcriptionRequest: UUID?
    @Binding var document: VeritasDocument
    let assetDirectory: URL
    @ObservedObject var audioManager: AudioSyncManager
    let palette: VeritasThemePalette
    var onSave: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var transcriptionLangCode: String = "auto"

    var body: some View {
        NavigationStack {
            List {
                AudioInspectorPlaybackSection(
                    document: document,
                    assetDirectory: assetDirectory,
                    audioManager: audioManager,
                    clock: audioManager.clock,
                    palette: palette,
                    formatTime: formatTime
                )

                if let err = audioManager.lastError {
                    Section {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("Speech Language & Transcription") {
                    Picker("Language", selection: $transcriptionLangCode) {
                        Text("Auto (Note Default)").tag("auto")
                        Text("English (US)").tag("en-US")
                        Text("Hindi (हिन्दी)").tag("hi-IN")
                        Text("Hinglish (Eng + Hindi)").tag("hi-Latn")
                    }
                }

                Section("Recordings (\(document.audioTracks.count))") {
                    ForEach(document.audioTracks) { track in
                        let target = DocsAudioTarget(owner: document.id, track: track)
                        let fileURL = PDFAndExportManager.resolveAssetURL(filename: track.filename, assetDirectory: assetDirectory)
                        let isActiveTrack = audioManager.ownsPlayback(document.id) && audioManager.activeTrackURL == fileURL
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Button {
                                    audioManager.playOrPause(url: fileURL, owner: document.id)
                                } label: {
                                    Image(systemName: (isActiveTrack && audioManager.isPlaying) ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(palette.accentBlue)
                                }
                                VStack(alignment: .leading) {
                                    Text(track.filename).font(.subheadline.weight(.semibold))
                                    Text(track.displayWholeSeconds.map { "\($0)s recorded" } ?? "Duration unavailable")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    guard target.index(in: document) != nil, transcriptionRequest == nil else { return }
                                    let request = UUID()
                                    transcriptionRequest = request
                                    Task { @MainActor in
                                        defer { if transcriptionRequest == request { transcriptionRequest = nil } }
                                        guard transcriptionRequest == request, target.index(in: document) != nil else { return }
                                        let chosenLocale = transcriptionLangCode == "auto"
                                            ? document.handwritingLanguage
                                            : transcriptionLangCode
                                        let segs = await audioManager.transcribeOnDevice(
                                            url: fileURL,
                                            localeIdentifier: chosenLocale
                                        )
                                        guard transcriptionRequest == request, !Task.isCancelled, !segs.isEmpty,
                                              let live = target.index(in: document), segs != track.transcriptSegments
                                        else { return }
                                        document.audioTracks[live].transcriptSegments = segs
                                        onSave()
                                    }
                                } label: {
                                    if audioManager.isTranscribing {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Text("Transcribe Offline")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(audioManager.isTranscribing || transcriptionRequest != nil)
                            }

                            if !track.transcriptSegments.isEmpty {
                                Divider()
                                ForEach(track.transcriptSegments, id: \.startSeconds) { seg in
                                    let isSpokenNow = isActiveTrack && audioManager.isPlaying
                                        && audioManager.currentTimeSeconds >= seg.startSeconds
                                        && audioManager.currentTimeSeconds <= max(seg.endSeconds, seg.startSeconds + 0.5)
                                    Button {
                                        audioManager.playOrPause(url: fileURL, owner: document.id, seekTo: seg.startSeconds)
                                    } label: {
                                        HStack(alignment: .top, spacing: 6) {
                                            Text(formatTime(seg.startSeconds))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(isSpokenNow ? Color.white : Color.blue)
                                            Text(seg.text)
                                                .font(.caption)
                                                .foregroundStyle(isSpokenNow ? Color.white : Color.primary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(isSpokenNow ? palette.accentBlue : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                guard let live = target.index(in: document) else { return }
                                if audioManager.ownsPlayback(document.id) && audioManager.activeTrackURL == fileURL { audioManager.stopPlayback() }
                                let removeLocal = target.removableLocalFile(fileURL, in: document, directory: assetDirectory)
                                document.audioTracks.remove(at: live)
                                onSave()
                                if removeLocal { try? FileManager.default.removeItem(at: fileURL) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Audio & Transcript")
            .onDisappear { transcriptionRequest = nil }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func formatTime(_ secs: Double) -> String {
        let s = max(0, Int(secs.rounded()))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

private struct PDFImportDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}

/// File picker for the in-note "Import Book" path (EPUB / FB2 / MOBI / zipped FB2).
/// The book is paginated into a text-selectable PDF and appended as pages, exactly
/// like the PDF import.
private struct BookImportDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = []
        // `epub` has no built-in UTType on every OS version, so resolve it by extension.
        for ext in TextAndEbookImportManager.bookExtensions.sorted() {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        if let epub = UTType("org.idpf.epub-container") { types.append(epub) }
        if let fb2 = UTType("com.veritas.fictionbook2") { types.append(fb2) }
        if let mobi = UTType("com.veritas.mobipocket") { types.append(mobi) }
        if types.isEmpty { types = [.data] }

        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}

private struct ShareURLItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct PhotoLibraryPickerView: UIViewControllerRepresentable {
    let onSelect: ([UIImage]) -> Void
    /// D01.1: Default keeps legacy non-Docs callers at the original 4-photo limit.
    /// Docs passes `selectionLimit: 0` (unlimited) and `ordered: true`.
    var selectionLimit: Int = 4
    var ordered: Bool = false
    var autoDismiss: Bool = true
    var onBatchResult: ((DocsPhotoBatchResult) -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = selectionLimit
        if ordered {
            config.selection = .ordered
        }
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: PHPickerViewController, coordinator: Coordinator) {
        coordinator.batchCancellation.cancel()
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let batchCancellation = DocsPhotoBatchCancellation()
        private let finishLock = NSLock()
        private var didFinish = false

        let parent: PhotoLibraryPickerView
        init(parent: PhotoLibraryPickerView) { self.parent = parent }

        private func claimFinish() -> Bool {
            finishLock.lock()
            defer { finishLock.unlock() }
            guard !didFinish else { return false }
            didFinish = true
            return true
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard claimFinish() else { return }
            guard !results.isEmpty else {
                DispatchQueue.main.async {
                    if let onCancel = self.parent.onCancel {
                        onCancel()
                    }
                    if self.parent.autoDismiss {
                        self.parent.dismiss()
                    }
                }
                return
            }

            let providers = results.map(\.itemProvider)
            let targetOrdered = parent.ordered || parent.onBatchResult != nil
            if targetOrdered {
                let cancellation = batchCancellation
                DocsPhotoBatchLoader.loadOrdered(
                    count: providers.count,
                    maxConcurrency: DocsPhotoBatchOrdering.maxConcurrentLoads,
                    isCancelled: { cancellation.isCancelled },
                    loadItem: { index, done in
                        guard !cancellation.isCancelled else { done(nil); return }
                        let provider = providers[index]
                        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
                            done(nil)
                            return
                        }
                        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                            let image: UIImage? = autoreleasepool {
                                guard !cancellation.isCancelled, let data else { return nil }
                                return PDFAndExportManager.downsampledImage(data: data, maxPixelEdge: 2048.0)
                            }
                            done(image)
                        }
                    },
                    completion: { batch in
                        if let onBatchResult = self.parent.onBatchResult {
                            onBatchResult(batch)
                        } else if !batch.orderedImages.isEmpty {
                            self.parent.onSelect(batch.orderedImages)
                        }
                        if self.parent.autoDismiss {
                            self.parent.dismiss()
                        }
                    }
                )
                return
            }

            let group = DispatchGroup()
            let collectorLock = NSLock()
            var items: [Data] = []
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    group.enter()
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        if let data {
                            collectorLock.lock()
                            items.append(data)
                            collectorLock.unlock()
                        }
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) {
                let images = items.compactMap { PDFAndExportManager.downsampledImage(data: $0, maxPixelEdge: 2048.0) }
                if !images.isEmpty {
                    self.parent.onSelect(images)
                }
                if self.parent.autoDismiss {
                    self.parent.dismiss()
                }
            }
        }
    }
}

struct ImageFileDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}

#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
struct DocumentCameraScannerView: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCameraScannerView
        init(parent: DocumentCameraScannerView) { self.parent = parent }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            AppLogManager.shared.log(.error, category: "SCAN", "Document scan failed: \(error.localizedDescription)")
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var imgs: [UIImage] = []
            for idx in 0..<scan.pageCount {
                imgs.append(scan.imageOfPage(at: idx))
            }
            parent.onScan(imgs)
            parent.dismiss()
        }
    }
}
#endif

private struct AudioInspectorPlaybackSection: View {
    let document: VeritasDocument
    let assetDirectory: URL
    @ObservedObject var audioManager: AudioSyncManager
    @ObservedObject var clock: AudioSyncClock
    let palette: VeritasThemePalette
    let formatTime: (Double) -> String

    var body: some View {
        if audioManager.ownsPlayback(document.id), clock.durationSeconds > 0 {
            Section("Playback & Scrubbing") {
                VStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { clock.currentTimeSeconds },
                            set: { if audioManager.ownsPlayback(document.id) { audioManager.seek(to: $0) } }
                        ),
                        in: 0...max(clock.durationSeconds, 0.1)
                    )
                    HStack {
                        Text(formatTime(clock.currentTimeSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Button { if audioManager.ownsPlayback(document.id) { audioManager.skip(by: -15) } } label: {
                            Image(systemName: "gobackward.15")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            if audioManager.ownsPlayback(document.id), let url = audioManager.activeTrackURL {
                                audioManager.playOrPause(url: url, owner: document.id)
                            }
                        } label: {
                            Image(systemName: audioManager.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button { if audioManager.ownsPlayback(document.id) { audioManager.skip(by: 15) } } label: {
                            Image(systemName: "goforward.15")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()
                        Text(formatTime(clock.durationSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.secondaryText)
                    }
                    HStack(spacing: 6) {
                        Text("Speed:")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                        ForEach([Float(0.5), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                            Button(String(format: "%.2gx", rate)) {
                                if audioManager.ownsPlayback(document.id) { audioManager.setPlaybackRate(rate) }
                            }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(abs(audioManager.playbackRate - rate) < 0.05 ? palette.accentBlue : Color.secondary)
                            .controlSize(.mini)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}
