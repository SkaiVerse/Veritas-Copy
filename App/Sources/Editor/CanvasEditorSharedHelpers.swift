import SwiftUI
import UIKit
import PDFKit
import Combine
import DocumentModel
import InkEngineMath

// MARK: - Deep-Link Excerpt Helpers

enum VeritasExcerptPullKind {
    case visualSnapshot
    case extractedText
}

enum VeritasDeepLinkExcerptHelper {
    static func makePayload(
        kind: VeritasExcerptPullKind,
        from sourceDoc: VeritasDocument,
        sourceAssetDir: URL,
        pageIndex: Int,
        canvasRect: RectD,
        contentMatchesTheme: Bool,
        selectedTextBoxIDs: Set<UUID>,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil,
        clipPolygon: [Vec2] = [],
        store: VeritasLibraryStore
    ) -> VeritasEditorClipboard.LinkedExcerptPayload? {
        let extracted = PDFAndExportManager.extractRegionExcerpt(
            document: sourceDoc,
            assetDirectory: sourceAssetDir,
            stickersDirectory: store.stickersDirectory,
            pageIndex: pageIndex,
            canvasRect: canvasRect,
            contentMatchesTheme: contentMatchesTheme,
            clipPolygon: clipPolygon
        )

        var text = PDFAndExportManager.cleanExtractedExcerptText(explicitText ?? extracted.extractedText)
        if text.isEmpty && clipPolygon.isEmpty {
            let matchingBoxes = sourceDoc.textBoxes
                .filter { box in selectedTextBoxIDs.contains(box.id) || box.rect.intersects(canvasRect) }
                .sorted { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }
            text = PDFAndExportManager.cleanExtractedExcerptText(
                matchingBoxes.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
            )
        }

        let previewSource = text.isEmpty ? "Visual Excerpt" : text
        let preview = String(previewSource.prefix(120))
        let link = VeritasDeepLinkSource(
            sourceNoteID: sourceDoc.id,
            sourceNoteTitle: sourceDoc.title,
            sourcePageID: extracted.pageID,
            sourcePageIndex: extracted.pageIndex,
            normalizedRect: extracted.normalizedRect,
            sourceCanvasRect: extracted.sourceCanvasRect,
            excerptPreviewText: preview
        )

        switch kind {
        case .visualSnapshot:
            if let explicitImageFilename {
                let resolved = PDFAndExportManager.resolveAssetURL(filename: explicitImageFilename, assetDirectory: sourceAssetDir)
                let rawData = try? Data(contentsOf: resolved)
                let dedup = rawData.map { store.importDeduplicatedAssetData($0, fileExtension: (explicitImageFilename as NSString).pathExtension.isEmpty ? "jpg" : (explicitImageFilename as NSString).pathExtension) } ?? explicitImageFilename
                return VeritasEditorClipboard.LinkedExcerptPayload(
                    kind: .image,
                    source: link,
                    text: text.isEmpty ? nil : text,
                    imageAssetFilename: dedup,
                    imageData: rawData,
                    preferredSize: Vec2(max(120.0, canvasRect.width), max(60.0, canvasRect.height))
                )
            }
            if let imgData = extracted.imageData {
                let dedup = store.importDeduplicatedAssetData(imgData, fileExtension: clipPolygon.isEmpty ? "jpg" : "png")
                return VeritasEditorClipboard.LinkedExcerptPayload(
                    kind: .visualSnapshot,
                    source: link,
                    text: text.isEmpty ? nil : text,
                    imageAssetFilename: dedup,
                    imageData: imgData,
                    preferredSize: Vec2(max(140.0, canvasRect.width), max(60.0, canvasRect.height))
                )
            }
            let finalText = text.isEmpty ? "Linked excerpt from \(sourceDoc.title) (p.\(extracted.pageIndex + 1))" : text
            return VeritasEditorClipboard.LinkedExcerptPayload(
                kind: .extractedText,
                source: link,
                text: finalText,
                imageAssetFilename: nil,
                imageData: nil,
                preferredSize: Vec2(320.0, 96.0)
            )

        case .extractedText:
            let finalText = text.isEmpty ? "Linked excerpt from \(sourceDoc.title) (p.\(extracted.pageIndex + 1))" : text
            return VeritasEditorClipboard.LinkedExcerptPayload(
                kind: .extractedText,
                source: link,
                text: finalText,
                imageAssetFilename: nil,
                imageData: nil,
                preferredSize: Vec2(320.0, 96.0)
            )
        }
    }

    static func insertExcerpt(
        kind: VeritasExcerptPullKind,
        from sourceDoc: VeritasDocument,
        sourceAssetDir: URL,
        pageIndex: Int,
        canvasRect: RectD,
        contentMatchesTheme: Bool,
        selectedTextBoxIDs: Set<UUID>,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil,
        clipPolygon: [Vec2] = [],
        into targetDoc: inout VeritasDocument,
        targetStore: VeritasLibraryStore,
        targetAssetDir: URL,
        preferredTargetPageIndex: Int? = nil,
        preferredVisibleCenter: Vec2? = nil,
        preferredCanvasDropPoint: Vec2? = nil,
        preferredCursorY: Double? = nil
    ) -> Bool {
        guard let payload = makePayload(
            kind: kind,
            from: sourceDoc,
            sourceAssetDir: sourceAssetDir,
            pageIndex: pageIndex,
            canvasRect: canvasRect,
            contentMatchesTheme: contentMatchesTheme,
            selectedTextBoxIDs: selectedTextBoxIDs,
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            clipPolygon: clipPolygon,
            store: targetStore
        ) else {
            return false
        }
        return insertPayload(
            payload,
            into: &targetDoc,
            targetStore: targetStore,
            preferredTargetPageIndex: preferredTargetPageIndex,
            preferredVisibleCenter: preferredVisibleCenter,
            preferredCanvasDropPoint: preferredCanvasDropPoint,
            preferredCursorY: preferredCursorY
        )
    }

    static func insertPayload(
        _ payload: VeritasEditorClipboard.LinkedExcerptPayload,
        into targetDoc: inout VeritasDocument,
        targetStore: VeritasLibraryStore,
        preferredTargetPageIndex: Int? = nil,
        preferredVisibleCenter: Vec2? = nil,
        preferredCanvasDropPoint: Vec2? = nil,
        preferredCursorY: Double? = nil
    ) -> Bool {
        let targetPageIndex: Int = {
            if targetDoc.layoutMode == .textDocument || targetDoc.layoutMode == .whiteboard || targetDoc.pages.isEmpty {
                return 0
            }
            if let explicit = preferredTargetPageIndex {
                return max(0, min(explicit, targetDoc.pages.count - 1))
            }
            if let dropPt = preferredCanvasDropPoint {
                return pageIndex(in: targetDoc, at: dropPt)
            }
            if let visCenter = preferredVisibleCenter {
                return pageIndex(in: targetDoc, at: visCenter)
            }
            return 0
        }()

        let targetBounds: RectD = {
            if targetDoc.layoutMode == .whiteboard {
                let first = targetDoc.pages.first
                return RectD(
                    x: first?.originX ?? 0.0,
                    y: first?.originY ?? 0.0,
                    width: first?.width ?? targetDoc.paperSize.pointSize.width,
                    height: first?.height ?? targetDoc.paperSize.pointSize.height
                )
            } else if targetDoc.layoutMode == .textDocument {
                return RectD(x: 0, y: 0, width: 612, height: 10000)
            } else {
                return PDFAndExportManager.pageCanvasRect(in: targetDoc, pageIndex: targetPageIndex)
            }
        }()

        let samePageDeepCount =
            targetDoc.images.filter { $0.pageIndex == targetPageIndex && $0.deepLinkSource != nil }.count +
            targetDoc.textBoxes.filter { $0.pageIndex == targetPageIndex && $0.deepLinkSource != nil }.count
        let nudgeX = Double((samePageDeepCount % 3) * 14 - 14)
        let nudgeY = Double((samePageDeepCount % 3) * 16 - 16)
        let margin = 8.0

        switch payload.kind {
        case .visualSnapshot, .image:
            let savedFilename: String
            if let existingName = payload.imageAssetFilename {
                if let imgData = payload.imageData {
                    let ext = (existingName as NSString).pathExtension.isEmpty ? "jpg" : (existingName as NSString).pathExtension
                    savedFilename = targetStore.importDeduplicatedAssetData(imgData, fileExtension: ext)
                } else {
                    savedFilename = existingName
                }
            } else if let imgData = payload.imageData {
                savedFilename = targetStore.importDeduplicatedAssetData(imgData, fileExtension: "jpg")
            } else {
                return false
            }

            let aspect = max(0.15, payload.preferredSize.y / max(payload.preferredSize.x, 1.0))
            let boxW: Double
            let boxH: Double
            let dropX: Double
            let dropY: Double
            if targetDoc.layoutMode == .textDocument {
                boxW = min(max(180.0, payload.preferredSize.x), 360.0)
                boxH = max(48.0, min(360.0, boxW * aspect))
                dropX = 0.0
                let fallbackY = max(
                    targetDoc.images.map(\.rect.maxY).max() ?? 40.0,
                    60.0
                ) + 16.0
                dropY = preferredCursorY ?? fallbackY
            } else if targetDoc.layoutMode == .whiteboard {
                boxW = min(max(180.0, payload.preferredSize.x), 420.0)
                boxH = max(48.0, min(420.0, boxW * aspect))
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                dropX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                dropY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
            } else {
                let maxPageW = max(60.0, targetBounds.width - margin * 2.0)
                let maxPageH = max(60.0, targetBounds.height - margin * 2.0)
                boxW = min(max(160.0, payload.preferredSize.x), min(380.0, maxPageW))
                boxH = min(max(48.0, boxW * aspect), min(380.0, maxPageH))
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                let rawX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                let rawY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
                let minX = targetBounds.x + margin
                let maxX = max(minX, targetBounds.maxX - margin - boxW)
                let minY = targetBounds.y + margin
                let maxY = max(minY, targetBounds.maxY - margin - boxH)
                dropX = min(max(minX, rawX), maxX)
                dropY = min(max(minY, rawY), maxY)
            }

            let z = max(
                targetDoc.inkZOrder + 2.0,
                (targetDoc.images.map(\.zOrder).max() ?? targetDoc.inkZOrder) + 1.0
            )
            let img = VeritasImageObject(
                assetFilename: savedFilename,
                rect: RectD(x: dropX, y: dropY, width: boxW, height: boxH),
                pageIndex: targetPageIndex,
                zOrder: z,
                textWrapMode: .breakText,
                deepLinkSource: payload.source
            )
            targetDoc.images.append(img)
            targetDoc.modifiedAt = Date()
            return true

        case .extractedText:
            let cleaned = PDFAndExportManager.cleanExtractedExcerptText(payload.text ?? "")
            let finalText = cleaned.isEmpty
                ? "Linked excerpt from \(payload.source.sourceNoteTitle) (p.\(payload.source.sourcePageIndex + 1))"
                : cleaned

            let boxW: Double = {
                if targetDoc.layoutMode == .whiteboard || targetDoc.layoutMode == .textDocument {
                    return 340.0
                }
                return min(340.0, max(200.0, targetBounds.width - 64.0))
            }()

            let measuredTextRect = (finalText as NSString).boundingRect(
                with: CGSize(width: max(120.0, boxW - 22.0), height: 2200.0),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: 13.5)],
                context: nil
            )
            let desiredH = max(66.0, ceil(Double(measuredTextRect.height)) + 32.0)
            let boxH: Double = (targetDoc.layoutMode == .whiteboard || targetDoc.layoutMode == .textDocument)
                ? desiredH
                : min(desiredH, max(66.0, targetBounds.height - margin * 2.0))

            let dropX: Double
            let dropY: Double
            if targetDoc.layoutMode == .textDocument {
                dropX = 24.0
                dropY = preferredCursorY ?? ((targetDoc.textBoxes.map(\.rect.maxY).max() ?? 40.0) + 16.0)
            } else if targetDoc.layoutMode == .whiteboard {
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                dropX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                dropY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
            } else {
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                let rawX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                let rawY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
                let minX = targetBounds.x + margin
                let maxX = max(minX, targetBounds.maxX - margin - boxW)
                let minY = targetBounds.y + margin
                let maxY = max(minY, targetBounds.maxY - margin - boxH)
                dropX = min(max(minX, rawX), maxX)
                dropY = min(max(minY, rawY), maxY)
            }

            let targetPageHasPDF = targetDoc.pages.indices.contains(targetPageIndex) && targetDoc.pages[targetPageIndex].pdfAssetFilename != nil
            let isEffectiveDark = !targetPageHasPDF && targetDoc.paperColor.isDarkPaper
            let boxColor: ColorRGBA = isEffectiveDark ? .white : .black
            let z = max(
                targetDoc.inkZOrder + 2.0,
                (targetDoc.textBoxes.map(\.zOrder).max() ?? targetDoc.inkZOrder) + 1.0
            )
            let box = NoteTextBox(
                rect: RectD(x: dropX, y: dropY, width: boxW, height: boxH),
                text: finalText,
                fontSize: 13.5,
                color: boxColor,
                pageIndex: targetPageIndex,
                cornerRadius: 10.0,
                zOrder: z,
                deepLinkSource: payload.source
            )
            targetDoc.textBoxes.append(box)
            targetDoc.modifiedAt = Date()
            return true
        }
    }

    private static func pageIndex(in doc: VeritasDocument, at pt: Vec2) -> Int {
        guard doc.layoutMode != .whiteboard, !doc.pages.isEmpty else { return 0 }
        var cumulativeY = 0.0
        for (idx, page) in doc.pages.enumerated() {
            let nextY = cumulativeY + page.height + VeritasPageLayout.gap
            if pt.y < nextY || idx == doc.pages.count - 1 {
                return idx
            }
            cumulativeY = nextY
        }
        return 0
    }
}

// MARK: - UIViewRepresentable Bridge to InkCanvasView

final class PaneInkHistoryLink {
    weak var canvas: InkCanvasView?
}

struct InkCanvasViewRepresentable: UIViewRepresentable {
    @Binding var document: VeritasDocument
    let spatialIndex: SpatialStrokeIndex
    let historyLink: PaneInkHistoryLink
    // Value snapshot from the same body evaluation as PaperCanvasUnderlayView.
    // A Binding would expose the next document before its shape layer updates.
    let shapeInkRevision: UUID
    let activeTool: ActiveEditorTool
    let eraserMode: EraserMode
    let eraserRadius: Double
    var eraserTiltToSize: Bool = true
    let activeColor: ColorRGBA
    let activeColorMode: InkColorMode
    let activeBaseWidth: Double
    let zoomLocked: Bool
    let brushResponse: BrushResponse
    let activeDashPattern: InkDashPattern
    let activeShapeKind: GeometricShapeKind
    let activeShapeHasStroke: Bool
    let activeShapeFillColor: ColorRGBA?
    let activeTapeColor: ColorRGBA
    let activeTapeThickness: Double
    let activePointerColor: ColorRGBA
    let activePointerHasTail: Bool
    let lassoBoxMode: Bool
    let lassoCombineModeIsReplace: Bool
    let movableSelection: (rect: RectD, angle: Double)?
    let lassoSelectionRect: RectD?
    let lassoSelectionPolygon: [Vec2]
    let selectedStrokeIDs: Set<UUID>
    let selectedStrokeAffine: CGAffineTransform?
    let selectedStrokeTranslation: Vec2
    let existingTapes: [TapeStrip]
    let layoutMode: CanvasLayoutMode
    let basePageWidth: Double
    let activeRulerGeometry: ActiveRulerGeometry?
    let activeCompassGeometry: ActiveCompassGeometry?
    let calibrationPreset: InkCalibrationPreset
    let settings: VeritasSettings
    let palette: VeritasThemePalette
    let audioClock: AudioSyncClock?
    let isAudioPlaying: Bool
    let activeAudioTimeProvider: () -> Double?
    let pageIndexForPoint: (Vec2) -> Int
    let pageBoundsForPoint: ((Vec2) -> RectD?)?
    var isActiveSplitPane: Bool = true
    var shouldResignFirstResponderOnTouch: Bool = false
    /// Incremented by the host after structural page edits (reorder/delete) so
    /// `applyConfig` can force an immediate Metal redraw of the rebuilt stroke set.
    var structureNonce: Int = 0
    /// Incremented by the host during a live preview that mutates only the spatial index (e.g. a
    /// Notes sticker's ink-only rotation) so `applyConfig` forces a Metal redraw without the
    /// document's `modifiedAt` changing.
    var liveInkNonce: Int = 0

    let onViewportChange: (CanvasViewportTransform) -> Void
    let onCommitStroke: ([InkStroke]) -> Void
    let onHoldShapeSnap: (InkStroke) -> Void
    let onCommitHoldSnappedLine: (Vec2, Vec2, ColorRGBA, Double, InkDashPattern, Int) -> Void
    let onStartDrawingInteraction: () -> Void
    let onCreateInteractiveShape: (GeometricShapeKind, RectD, Vec2?, Vec2?) -> Void
    let onBeginEraseGesture: () -> Void
    let onEraseWhole: ([UUID]) -> Void
    let onPartialErase: ([UUID], [InkStroke]) -> Void
    let onFlushEraseBatch: ([UUID], [InkStroke]) -> Void
    let onEraseShapesAndTapes: (Vec2, Vec2, Double, EraserMode) -> Void
    let onEndEraseGesture: () -> Void
    let onCancelEraseGesture: () -> Void
    let onCompleteLasso: ([Vec2], [UUID]) -> Void
    let onUpdateLassoDrag: (Vec2, Bool) -> Void
    let onClearLassoSelection: () -> Void
    let onTapStrokeAudio: (Double) -> Void
    let onCreateTapeStrip: ([Vec2]) -> Void
    let onTapTapeStrip: (UUID) -> Void
    let onTapTextCanvas: (Vec2) -> Void
    let onSingleFingerTapCanvas: (Vec2) -> Void
    let onTapFillShape: (Vec2) -> Void
    let onTwoFingerUndo: () -> Void
    let onThreeFingerRedo: () -> Void
    let onPencilDoubleTap: () -> Void
    let onPencilSqueezePalette: (CGPoint?) -> Void
    let onMultiNoteSwitcher: () -> Void
    let onLongPressBlankCanvas: (Vec2) -> Void
    var onDoubleTapCanvas: ((Vec2) -> Void)? = nil
    var onLiveLassoPointsChanged: (([Vec2], Bool) -> Void)? = nil
    var onAnyTouchInteraction: (() -> Void)? = nil
    let viewportExternal: CanvasViewportTransform

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InkCanvasView {
        AppLogManager.shared.logSync(.info, category: "CANVAS", "Creating InkCanvasView")
        let canvas = InkCanvasView(frame: .zero)
        historyLink.canvas = canvas
        canvas.interactionDelegate = context.coordinator
        canvas.spatialIndex = spatialIndex
        canvas.renderer?.committedStrokesProvider = { [weak canvas, weak coordinator = context.coordinator] visibleRect in
            let strokes = coordinator?.strokes(in: visibleRect) ?? []
            return canvas?.metalStrokes(in: strokes) ?? strokes
        }
        applyConfig(to: canvas, coordinator: context.coordinator)
        return canvas
    }

    func updateUIView(_ uiView: InkCanvasView, context: Context) {
        context.coordinator.parent = self
        applyConfig(to: uiView, coordinator: context.coordinator)
        uiView.presentShapeInk(revision: shapeInkRevision)
    }

    static func dismantleUIView(_ uiView: InkCanvasView, coordinator: Coordinator) {
        uiView.flushNativeInk()
        coordinator.syncPlaybackSubscription(isPlaying: false, clock: nil, canvas: uiView)
    }

    private func applyConfig(to canvas: InkCanvasView, coordinator: Coordinator) {
        canvas.zoomLocked = zoomLocked
        let tool = activeTool
        let mode = eraserMode, radius = eraserRadius, tilt = eraserTiltToSize
        let color = activeColor, colorMode = activeColorMode, width = activeBaseWidth
        let response = brushResponse, dash = activeDashPattern
        let eraserChanged = canvas.eraserMode != mode || canvas.eraserRadius != radius ||
            canvas.eraserTiltToSize != tilt
        canvas.selectTool(tool, dash: dash, eraserChanged: eraserChanged, documentID: document.id) { target in
            target.activeTool = tool
            target.eraserMode = mode
            target.eraserRadius = radius
            target.eraserTiltToSize = tilt
            target.activeColor = color
            target.activeColorMode = colorMode
            target.activeBaseWidth = width
            target.brushResponse = response
            target.activeDashPattern = dash
        }
        canvas.activeShapeKind = activeShapeKind
        canvas.activeShapeHasStroke = activeShapeHasStroke
        canvas.activeShapeFillColor = activeShapeFillColor
        canvas.activeTapeColor = activeTapeColor
        canvas.activeTapeThickness = activeTapeThickness
        canvas.activePointerColor = activePointerColor
        canvas.activePointerHasTail = activePointerHasTail
        canvas.lassoBoxMode = lassoBoxMode
        canvas.lassoCombineModeIsReplace = lassoCombineModeIsReplace
        canvas.movableSelection = movableSelection
        canvas.currentLassoSelectionRect = lassoSelectionRect
        canvas.currentLassoPolygon = lassoSelectionPolygon
        canvas.existingTapes = existingTapes
        canvas.layoutMode = layoutMode
        canvas.basePageWidth = basePageWidth
        var reordered = false
        if coordinator.lastCachedPagesDocID != document.id ||
            coordinator.lastCachedPagesLayoutMode != document.layoutMode ||
            coordinator.lastCachedPagesStructureNonce != structureNonce ||
            coordinator.cachedPages != document.pages {
            reordered = coordinator.lastCachedPagesDocID == document.id &&
                coordinator.cachedPages.count == document.pages.count &&
                coordinator.cachedPages.map(\.id) != document.pages.map(\.id)
            coordinator.lastCachedPagesDocID = document.id
            coordinator.lastCachedPagesLayoutMode = document.layoutMode
            coordinator.lastCachedPagesStructureNonce = structureNonce
            coordinator.cachedPages = document.pages
            coordinator.cachedContentHeight = (layoutMode == .whiteboard || layoutMode == .textDocument)
                ? 0
                : VeritasPageLayout.contentHeight(pages: document.pages)
            coordinator.cachedPDFPageIndices = document.layoutMode == .whiteboard
                ? []
                : Set(document.pages.indices.filter { document.pages[$0].pdfAssetFilename != nil })
        }
        canvas.canvasContentHeight = coordinator.cachedContentHeight
        canvas.activeRulerGeometry = activeRulerGeometry
        canvas.activeCompassGeometry = activeCompassGeometry
        canvas.calibrationPreset = calibrationPreset
        canvas.settings = settings
        canvas.spatialIndex = spatialIndex
        canvas.activeAudioOffsetProvider = activeAudioTimeProvider
        canvas.pageHeightProvider = pageIndexForPoint
        canvas.pageBoundsForPoint = pageBoundsForPoint
        canvas.isActiveSplitPane = isActiveSplitPane
        canvas.shouldResignFirstResponderOnTouch = shouldResignFirstResponderOnTouch
        canvas.rendersLassoOverlayExternally = (onLiveLassoPointsChanged != nil)
        canvas.onAnyTouchInteraction = onAnyTouchInteraction
        canvas.hasErasableShapesOrTapes = !document.shapes.isEmpty || !document.tapes.isEmpty
        canvas.setPanOneFingerEnabled(activeTool == .pan || settings.fingerPansOnly)

        if let renderer = canvas.renderer {
            let isPaperDark = document.paperColor.isDarkPaper
            // Only paged layouts map a stroke's pageIndex to a real PDF-backed page; `.whiteboard` always
            // reports page 0, so feeding it here would stop adapting every stroke on a dark whiteboard.
            let pdfPageIndices = coordinator.cachedPDFPageIndices
            let structureChanged = reordered || coordinator.lastStructureNonce != structureNonce
            let liveInkChanged = coordinator.lastLiveInkNonce != liveInkNonce
            let needsRedraw = (
                coordinator.lastDocID != document.id ||
                coordinator.lastDocModifiedAt != document.modifiedAt ||
                coordinator.lastStrokeCount != document.strokes.count ||
                coordinator.lastDarkPaper != isPaperDark ||
                coordinator.lastContentMatchesTheme != settings.contentMatchesTheme ||
                coordinator.lastHighlighterBehind != document.isHighlighterBehindText ||
                coordinator.lastPDFPageIndices != pdfPageIndices ||
                coordinator.lastSelectedIDs != selectedStrokeIDs ||
                coordinator.lastTranslation != selectedStrokeTranslation ||
                renderer.selectedStrokeAffine != selectedStrokeAffine ||
                coordinator.lastViewport != viewportExternal ||
                structureChanged ||
                liveInkChanged
            )
            coordinator.lastStructureNonce = structureNonce
            coordinator.lastLiveInkNonce = liveInkNonce
            coordinator.lastDocID = document.id
            coordinator.lastDocModifiedAt = document.modifiedAt
            let strokeCountChanged = (coordinator.lastStrokeCount != document.strokes.count)
            coordinator.lastStrokeCount = document.strokes.count
            coordinator.lastDarkPaper = isPaperDark
            coordinator.lastContentMatchesTheme = settings.contentMatchesTheme
            coordinator.lastHighlighterBehind = document.isHighlighterBehindText
            coordinator.lastPDFPageIndices = pdfPageIndices
            coordinator.lastSelectedIDs = selectedStrokeIDs
            coordinator.lastTranslation = selectedStrokeTranslation
            coordinator.lastViewport = viewportExternal

            renderer.isDarkPaper = isPaperDark
            renderer.isNativeDarkPaper = isPaperDark
            renderer.contentMatchesTheme = settings.contentMatchesTheme
            renderer.isHighlighterBehindText = document.isHighlighterBehindText
            renderer.pdfPageIndices = pdfPageIndices
            renderer.selectedStrokeIDs = selectedStrokeIDs
            renderer.selectedStrokeAffine = selectedStrokeAffine
            if !canvas.isActivelyDraggingLasso {
                renderer.selectedStrokeTranslation = selectedStrokeTranslation
            }
            coordinator.syncPlaybackSubscription(isPlaying: isAudioPlaying, clock: audioClock, canvas: canvas)
            if !canvas.isActivelyNavigating {
                if renderer.viewport != viewportExternal {
                    renderer.viewport = canvas.clampedViewport(viewportExternal)
                }
                if needsRedraw {
                    canvas.mtkView.setNeedsDisplay()
                }
            } else if needsRedraw && (strokeCountChanged || structureChanged) {
                canvas.mtkView.setNeedsDisplay()
            }
            // Page order can arrive before the pane rebuilds its spatial index.
            // The pane publishes the completed move directly after that rebuild.
        }
        canvas.updateWritingSurface(documentID: document.id)
    }

    @MainActor
    final class Coordinator: NSObject, InkCanvasInteractionDelegate {
        var parent: InkCanvasViewRepresentable
        var lastDocID: UUID?
        var lastDocModifiedAt: Date?
        var lastStrokeCount: Int = -1
        var lastDarkPaper: Bool = false
        var lastContentMatchesTheme: Bool = true
        var lastHighlighterBehind: Bool = true
        var lastPDFPageIndices: Set<Int> = []
        var lastSelectedIDs: Set<UUID> = []
        var lastTranslation: Vec2 = .zero
        var lastViewport: CanvasViewportTransform = CanvasViewportTransform()
        var playbackClockCancellable: AnyCancellable?
        weak var subscribedClock: AudioSyncClock?
        var lastStructureNonce: Int = 0
        var lastLiveInkNonce: Int = 0
        var lastCachedPagesDocID: UUID?
        var lastCachedPagesLayoutMode: CanvasLayoutMode?
        var lastCachedPagesStructureNonce: Int = -1
        var cachedPages: [VeritasPage] = []
        var cachedContentHeight: Double = 0
        var cachedPDFPageIndices: Set<Int> = []

        init(parent: InkCanvasViewRepresentable) {
            self.parent = parent
        }

        func syncPlaybackSubscription(isPlaying: Bool, clock: AudioSyncClock?, canvas: InkCanvasView) {
            guard isPlaying, let clock else {
                playbackClockCancellable?.cancel()
                playbackClockCancellable = nil
                subscribedClock = nil
                if canvas.renderer?.audioPlaybackHighlightTime != nil {
                    canvas.renderer?.audioPlaybackHighlightTime = nil
                    canvas.mtkView.setNeedsDisplay()
                }
                return
            }
            if playbackClockCancellable != nil && subscribedClock === clock {
                return
            }
            subscribedClock = clock
            canvas.renderer?.audioPlaybackHighlightTime = clock.currentTimeSeconds
            // The clock publishes synchronously from its main-actor setter. A queued
            // task could redraw a cancelled timestamp after a pane or owner change.
            playbackClockCancellable = clock.$currentTimeSeconds.sink { [weak canvas] time in
                guard let canvas, let renderer = canvas.renderer else { return }
                if abs((renderer.audioPlaybackHighlightTime ?? -1.0) - time) >= 0.05 {
                    renderer.audioPlaybackHighlightTime = time
                    canvas.mtkView.setNeedsDisplay()
                }
            }
        }

        func strokes(in visibleRect: RectD) -> [InkStroke] {
            parent.spatialIndex.queryStrokes(in: visibleRect)
        }

        func canvasDidCommitStroke(_ stroke: InkStroke) {
            parent.onCommitStroke([stroke])
        }

        func canvasDidCommitNativeGesture(_ strokes: [InkStroke]) {
            parent.onCommitStroke(strokes)
        }

        func canvasDidRequestHoldShapeSnap(for stroke: InkStroke) {
            parent.onHoldShapeSnap(stroke)
        }

        func canvasDidCommitHoldSnappedLine(
            start: Vec2,
            end: Vec2,
            color: ColorRGBA,
            width: Double,
            dashPattern: InkDashPattern,
            pageIndex: Int
        ) {
            parent.onCommitHoldSnappedLine(start, end, color, width, dashPattern, pageIndex)
        }

        func canvasDidStartDrawingInteraction() {
            parent.onStartDrawingInteraction()
        }

        func canvasDidCreateInteractiveShape(kind: GeometricShapeKind, rect: RectD, lineStart: Vec2?, lineEnd: Vec2?) {
            parent.onCreateInteractiveShape(kind, rect, lineStart, lineEnd)
        }

        func canvasDidBeginEraseGesture() {
            parent.onBeginEraseGesture()
        }

        func canvasDidCancelEraseGesture() {
            parent.onCancelEraseGesture()
        }

        func canvasDidEraseWholeStrokes(_ ids: [UUID]) {
            parent.onEraseWhole(ids)
        }

        func canvasDidPartialErase(removed: [UUID], replacements: [InkStroke]) {
            parent.onPartialErase(removed, replacements)
        }

        func canvasDidFlushStrokeEraseBatch(removedIDs: [UUID], addedStrokes: [InkStroke]) {
            parent.onFlushEraseBatch(removedIDs, addedStrokes)
        }

        func canvasDidEraseShapesAndTapes(from a: Vec2, to b: Vec2, radius: Double, mode: EraserMode) {
            parent.onEraseShapesAndTapes(a, b, radius, mode)
        }

        func canvasDidEndEraseGesture() {
            parent.onEndEraseGesture()
        }

        func canvasDidCompleteLasso(polygon: [Vec2], selectedIDs: [UUID]) {
            parent.onCompleteLasso(polygon, selectedIDs)
        }

        func canvasDidUpdateLiveLassoPoints(_ points: [Vec2], isClosed: Bool) {
            parent.onLiveLassoPointsChanged?(points, isClosed)
        }

        func canvasDidUpdateLassoDrag(translation: Vec2, ended: Bool) {
            parent.onUpdateLassoDrag(translation, ended)
        }

        func canvasDidClearLassoSelection() {
            parent.onClearLassoSelection()
        }

        func canvasDidTapStrokeWithAudio(offsetSeconds: Double) {
            parent.onTapStrokeAudio(offsetSeconds)
        }

        func canvasDidCreateTapeStrip(points: [Vec2]) {
            parent.onCreateTapeStrip(points)
        }

        func canvasDidTapTapeStrip(id: UUID) {
            parent.onTapTapeStrip(id)
        }

        func canvasDidTapTextCanvas(at point: Vec2) {
            parent.onTapTextCanvas(point)
        }

        func canvasDidSingleFingerTapCanvas(at point: Vec2) {
            parent.onSingleFingerTapCanvas(point)
        }

        func canvasDidDoubleTapCanvas(at point: Vec2) {
            parent.onDoubleTapCanvas?(point)
        }

        func canvasDidTapFillShape(at point: Vec2) {
            parent.onTapFillShape(point)
        }

        func canvasDidRequestTwoFingerUndo() {
            parent.onTwoFingerUndo()
        }

        func canvasDidRequestThreeFingerRedo() {
            parent.onThreeFingerRedo()
        }

        func canvasDidRequestPencilDoubleTapToggle() {
            parent.onPencilDoubleTap()
        }

        func canvasDidRequestPencilSqueezePalette(at viewPoint: CGPoint?) {
            parent.onPencilSqueezePalette(viewPoint)
        }

        func canvasDidRequestMultiNoteSwitcher() {
            parent.onMultiNoteSwitcher()
        }

        func canvasDidLongPressBlankCanvas(at canvasPoint: Vec2) {
            parent.onLongPressBlankCanvas(canvasPoint)
        }

        func canvasDidUpdateViewport(_ viewport: CanvasViewportTransform) {
            parent.onViewportChange(viewport)
        }
    }
}

// MARK: - PDF Page Underlay View (UIView subclass for crisp vector PDF pages)

struct PDFBackgroundCanvasLayer: UIViewRepresentable {
    let document: VeritasDocument
    let viewport: CanvasViewportTransform
    let assetDirectory: URL
    var liveWhiteboardPDFTransform: (id: UUID, rect: RectD, rotation: Double)? = nil
    var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
    var lassoShiftedPDFPageIDs: Set<UUID> = []
    var lassoDragTranslation: Vec2 = .zero

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PDFCanvasHostView {
        let v = PDFCanvasHostView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.isOpaque = false
        v.contentMode = .redraw
        return v
    }

    func updateUIView(_ uiView: PDFCanvasHostView, context: Context) {
        let pageSig = document.pages.map {
            PDFPageLayoutKey(
                id: $0.id,
                pdfAssetFilename: $0.pdfAssetFilename,
                pdfPageIndex: $0.pdfPageIndex,
                originX: $0.originX,
                originY: $0.originY,
                width: $0.width,
                height: $0.height,
                rotationDegrees: $0.rotationDegrees,
                rotation: $0.rotation
            )
        }
        let effectiveLassoTranslation = lassoShiftedPDFPageIDs.isEmpty ? Vec2.zero : lassoDragTranslation
        let c = context.coordinator
        let dirty =
            c.lastDocID != document.id ||
            c.lastLayoutMode != document.layoutMode ||
            c.lastPagesSignature != pageSig ||
            c.lastViewport != viewport ||
            c.lastAssetDir != assetDirectory ||
            c.lastLiveID != liveWhiteboardPDFTransform?.id ||
            c.lastLiveRect != liveWhiteboardPDFTransform?.rect ||
            c.lastLiveRotation != liveWhiteboardPDFTransform?.rotation ||
            c.lastCommittedOverrides != committedWhiteboardPDFOverrides ||
            c.lastLassoIDs != lassoShiftedPDFPageIDs ||
            c.lastLassoTranslation != effectiveLassoTranslation

        uiView.document = document
        uiView.viewport = viewport
        uiView.assetDirectory = assetDirectory
        uiView.liveWhiteboardPDFTransform = liveWhiteboardPDFTransform
        uiView.committedWhiteboardPDFOverrides = committedWhiteboardPDFOverrides
        uiView.lassoShiftedPDFPageIDs = lassoShiftedPDFPageIDs
        uiView.lassoDragTranslation = effectiveLassoTranslation

        if dirty {
            c.lastDocID = document.id
            c.lastLayoutMode = document.layoutMode
            c.lastPagesSignature = pageSig
            c.lastViewport = viewport
            c.lastAssetDir = assetDirectory
            c.lastLiveID = liveWhiteboardPDFTransform?.id
            c.lastLiveRect = liveWhiteboardPDFTransform?.rect
            c.lastLiveRotation = liveWhiteboardPDFTransform?.rotation
            c.lastCommittedOverrides = committedWhiteboardPDFOverrides
            c.lastLassoIDs = lassoShiftedPDFPageIDs
            c.lastLassoTranslation = effectiveLassoTranslation
            uiView.setNeedsDisplay()
        }
    }

    struct PDFPageLayoutKey: Equatable {
        let id: UUID
        let pdfAssetFilename: String?
        let pdfPageIndex: Int?
        let originX: Double?
        let originY: Double?
        let width: Double
        let height: Double
        let rotationDegrees: Int
        let rotation: Double
    }

    final class Coordinator {
        var lastDocID: UUID?
        var lastLayoutMode: CanvasLayoutMode?
        var lastPagesSignature: [PDFPageLayoutKey] = []
        var lastViewport = CanvasViewportTransform()
        var lastAssetDir: URL?
        var lastLiveID: UUID?
        var lastLiveRect: RectD?
        var lastLiveRotation: Double?
        var lastCommittedOverrides: [UUID: RectD] = [:]
        var lastLassoIDs: Set<UUID> = []
        var lastLassoTranslation: Vec2 = .zero
    }

    final class PDFCanvasHostView: UIView {
        var document: VeritasDocument?
        var viewport = CanvasViewportTransform()
        var assetDirectory: URL?
        var liveWhiteboardPDFTransform: (id: UUID, rect: RectD, rotation: Double)?
        var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
        var lassoShiftedPDFPageIDs: Set<UUID> = []
        var lassoDragTranslation: Vec2 = .zero

        private static let renderedPageCache: NSCache<NSString, UIImage> = {
            let c = NSCache<NSString, UIImage>()
            c.countLimit = 48
            c.totalCostLimit = 64 * 1024 * 1024
            return c
        }()

        private static let pdfRenderQueue = DispatchQueue(label: "com.veritas.pdf.bgrender", qos: .userInitiated)
        private static let bgStateLock = NSLock()
        // Main-thread subscribers share the raster job. A pane can vanish
        // or a second pane can request the same page before it completes.
        private static var waitingPanes: [String: NSHashTable<PDFCanvasHostView>] = [:]
        private static var latestRenderedExactKeyByPage: [String: String] = [:]
        private static var bgPDFDocs: [String: PDFDocument] = [:]
        private static var bgPDFDocOrder: [String] = []

        private static func cachedBackgroundPDFDocument(url: URL) -> PDFDocument? {
            let path = url.path
            if let existing = bgPDFDocs[path] {
                return existing
            }
            guard let loaded = PDFDocument(url: url) else { return nil }
            if bgPDFDocOrder.count >= 4 {
                let oldest = bgPDFDocOrder.removeFirst()
                bgPDFDocs.removeValue(forKey: oldest)
            }
            bgPDFDocs[path] = loaded
            bgPDFDocOrder.append(path)
            return loaded
        }

        private func scheduleAsyncPDFRender(
            pdfURL: URL,
            pdfIdx: Int,
            exactKey: String,
            latestKey: String,
            bucketPx: Int
        ) {
            if let waiting = Self.waitingPanes[exactKey] {
                waiting.add(self)
                return
            }
            let waiting = NSHashTable<PDFCanvasHostView>.weakObjects()
            waiting.add(self)
            Self.waitingPanes[exactKey] = waiting

            Self.pdfRenderQueue.async {
                var renderedSuccessfully = false
                defer {
                    DispatchQueue.main.async { [renderedSuccessfully] in
                        let panes = Self.waitingPanes.removeValue(forKey: exactKey)
                        guard renderedSuccessfully, let panes else { return }
                        for pane in panes.allObjects { pane.setNeedsDisplay() }
                    }
                }
                guard let pdfDoc = Self.cachedBackgroundPDFDocument(url: pdfURL),
                      let pdfPage = pdfDoc.page(at: pdfIdx) else { return }
                let crop = pdfPage.bounds(for: .cropBox)
                let isRotated = (pdfPage.rotation % 180 != 0)
                let uprightW = max(1, isRotated ? crop.height : crop.width)
                let uprightH = max(1, isRotated ? crop.width : crop.height)
                let aspect = uprightH / uprightW
                let renderW = uprightW >= uprightH ? CGFloat(bucketPx) : max(64, CGFloat(bucketPx) / aspect)
                let renderH = uprightW >= uprightH ? max(64, CGFloat(bucketPx) * aspect) : CGFloat(bucketPx)
                let renderSize = CGSize(width: renderW, height: renderH)

                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)
                let rendered = renderer.image { ctx in
                    let rcg = ctx.cgContext
                    rcg.setFillColor(UIColor.white.cgColor)
                    rcg.fill(CGRect(origin: .zero, size: renderSize))
                    rcg.translateBy(x: 0, y: renderH)
                    rcg.scaleBy(x: renderW / uprightW, y: -(renderH / uprightH))
                    pdfPage.draw(with: .cropBox, to: rcg)
                }
                let cost = Int(renderW * renderH * 4)
                Self.renderedPageCache.setObject(rendered, forKey: exactKey as NSString, cost: cost)
                Self.bgStateLock.lock()
                if Self.latestRenderedExactKeyByPage.count > 256 {
                    Self.latestRenderedExactKeyByPage.removeAll(keepingCapacity: true)
                }
                Self.latestRenderedExactKeyByPage[latestKey] = exactKey
                Self.bgStateLock.unlock()
                renderedSuccessfully = true
            }
        }

        override func draw(_ rect: CGRect) {
            guard let document, let assetDirectory, let cg = UIGraphicsGetCurrentContext() else { return }

            let visibleCanvas = viewport.visibleCanvasRect(viewSize: bounds.size)
            var cumulativeY = 0.0
            for page in document.pages {
                let pageOrigin: Vec2
                let pageW: Double
                let pageH: Double
                var pageRot: Double = 0.0
                if document.layoutMode == .whiteboard {
                    let committed = committedWhiteboardPDFOverrides[page.id]
                    if let ov = liveWhiteboardPDFTransform, ov.id == page.id {
                        pageOrigin = Vec2(ov.rect.x, ov.rect.y)
                        pageW = ov.rect.width
                        pageH = ov.rect.height
                        pageRot = ov.rotation
                    } else if let committed {
                        pageOrigin = Vec2(committed.x, committed.y)
                        pageW = committed.width
                        pageH = committed.height
                        pageRot = page.rotation
                    } else if lassoShiftedPDFPageIDs.contains(page.id) {
                        pageOrigin = Vec2((page.originX ?? 0.0) + lassoDragTranslation.x, (page.originY ?? 0.0) + lassoDragTranslation.y)
                        pageW = page.width
                        pageH = page.height
                        pageRot = page.rotation
                    } else {
                        pageOrigin = Vec2(page.originX ?? 0.0, page.originY ?? 0.0)
                        pageW = page.width
                        pageH = page.height
                        pageRot = page.rotation
                    }
                } else {
                    if cumulativeY > visibleCanvas.maxY { break }
                    if cumulativeY + page.height < visibleCanvas.minY {
                        cumulativeY += page.height + VeritasPageLayout.gap
                        continue
                    }
                    pageOrigin = Vec2(0.0, cumulativeY)
                    pageW = page.width
                    pageH = page.height
                }
                let origin = viewport.canvasToView(pageOrigin)
                let w = CGFloat(pageW) * viewport.zoom
                let h = CGFloat(pageH) * viewport.zoom
                let pageRect = CGRect(x: origin.x, y: origin.y, width: w, height: h)
                let hitBounds: CGRect = {
                    guard abs(pageRot) > 1e-4 else { return pageRect }
                    let c = abs(CGFloat(cos(pageRot)))
                    let s = abs(CGFloat(sin(pageRot)))
                    let aabbW = pageRect.width * c + pageRect.height * s
                    let aabbH = pageRect.width * s + pageRect.height * c
                    return CGRect(x: pageRect.midX - aabbW * 0.5, y: pageRect.midY - aabbH * 0.5, width: aabbW, height: aabbH)
                }()

                if hitBounds.intersects(bounds),
                   let filename = page.pdfAssetFilename,
                   let pdfIdx = page.pdfPageIndex {
                    let pdfURL = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
                    let scale = max(contentScaleFactor, window?.screen.scale ?? 2.0)
                    let maxPxDim = max(max(64.0, pageRect.width * scale), max(64.0, pageRect.height * scale))
                    let bucketPx = min(1800, max(512, Int(ceil(maxPxDim / 256.0)) * 256))
                    let exactKeyStr = "\(assetDirectory.lastPathComponent)|\(filename)|\(pdfIdx)|\(bucketPx)"
                    let latestKeyStr = "\(assetDirectory.lastPathComponent)|\(filename)|\(pdfIdx)|latest"
                    let exactKey = exactKeyStr as NSString

                    let isActivelyTransforming = (liveWhiteboardPDFTransform?.id == page.id) ||
                        lassoShiftedPDFPageIDs.contains(page.id)

                    var bitmap: UIImage?
                    if let exact = Self.renderedPageCache.object(forKey: exactKey) {
                        bitmap = exact
                    } else {
                        Self.bgStateLock.lock()
                        let fallbackKeyStr = Self.latestRenderedExactKeyByPage[latestKeyStr]
                        Self.bgStateLock.unlock()
                        if let fallbackKeyStr,
                           let fastReuse = Self.renderedPageCache.object(forKey: fallbackKeyStr as NSString) {
                            bitmap = fastReuse
                            if !isActivelyTransforming {
                                scheduleAsyncPDFRender(
                                    pdfURL: pdfURL,
                                    pdfIdx: pdfIdx,
                                    exactKey: exactKeyStr,
                                    latestKey: latestKeyStr,
                                    bucketPx: bucketPx
                                )
                            }
                        } else {
                            // Never block the main thread with synchronous PDFDocument(url:) or
                            // 1800px PDF rasterization; draw crisp white backing immediately and
                            // populate asynchronously on pdfRenderQueue.
                            scheduleAsyncPDFRender(
                                pdfURL: pdfURL,
                                pdfIdx: pdfIdx,
                                exactKey: exactKeyStr,
                                latestKey: latestKeyStr,
                                bucketPx: bucketPx
                            )
                        }
                    }

                    cg.saveGState()
                    cg.setBlendMode(.normal)
                    cg.setAlpha(1.0)
                    if abs(pageRot) > 1e-4 {
                        cg.translateBy(x: pageRect.midX, y: pageRect.midY)
                        cg.rotate(by: CGFloat(pageRot))
                        cg.translateBy(x: -pageRect.midX, y: -pageRect.midY)
                    }
                    cg.clip(to: pageRect)
                    UIColor.white.setFill()
                    cg.fill(pageRect)
                    if let bitmap {
                        bitmap.draw(in: pageRect)
                    }
                    cg.restoreGState()
                }
                cumulativeY += page.height + VeritasPageLayout.gap
            }
        }
    }
}

// MARK: - Shared Shape & Tape Eraser / Hit-Test Helper

enum CanvasShapeEraserHelper {
    static func tapeBoundingRect(_ tape: TapeStrip) -> RectD {
        let pts = tape.pathPoints
        guard let first = pts.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let pad = max(8.0, tape.thickness * 0.5)
        return RectD(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2.0, height: (maxY - minY) + pad * 2.0)
    }

    static func tapeIntersectsPolygon(_ tape: TapeStrip, polygon: [Vec2], spatialIndex: SpatialStrokeIndex) -> Bool {
        let pts = tape.pathPoints
        guard pts.count >= 2 else { return false }
        let pad = max(8.0, tape.thickness * 0.5)
        for k in 0..<(pts.count - 1) {
            let a = pts[k], b = pts[k + 1]
            let segRect = RectD(
                x: min(a.x, b.x) - pad,
                y: min(a.y, b.y) - pad,
                width: abs(b.x - a.x) + pad * 2.0,
                height: abs(b.y - a.y) + pad * 2.0
            )
            if spatialIndex.rectIntersectsPolygon(segRect, polygon: polygon) {
                return true
            }
        }
        return false
    }

    @discardableResult
    static func eraseShapesAndTapes(
        in doc: inout VeritasDocument,
        from a: Vec2,
        to b: Vec2,
        radius: Double,
        mode: EraserMode,
        activeMasks: inout [UUID: Int],
        modifiedShapeIDs: inout Set<UUID>,
        beforeFirstMutation: () -> Void
    ) -> Bool {
        var didMutate = false

        // Shapes that are part of a chain because an arrow/line is attached to them: like the
        // connector itself, they may only be deleted, never erased, until they leave the chain.
        let chainedTargetShapeIDs: Set<UUID> = {
            var ids: Set<UUID> = []
            for shape in doc.shapes {
                if let att = shape.startAttachment, att.targetKind == .shape { ids.insert(att.targetID) }
                if let att = shape.endAttachment, att.targetKind == .shape { ids.insert(att.targetID) }
            }
            return ids
        }()
        func isEraseProtected(_ shape: ShapeObject) -> Bool {
            shape.isEraseProtected || chainedTargetShapeIDs.contains(shape.id)
        }

        // 1. Tapes: .whole deletes entire strip; .partial splits touched segment cleanly
        let tapeSegBaseBox = RectD(
            x: min(a.x, b.x) - radius,
            y: min(a.y, b.y) - radius,
            width: abs(b.x - a.x) + radius * 2.0,
            height: abs(b.y - a.y) + radius * 2.0
        )
        if mode == .whole {
            var erasedAny = false
            let remainingTapes = doc.tapes.filter { tape in
                let pad = tape.thickness * 0.45
                guard tapeBoundingRect(tape).insetBy(dx: -pad, dy: -pad).intersects(tapeSegBaseBox) else {
                    return true
                }
                let pts = tape.pathPoints
                let hitR = radius + pad
                for idx in 0..<max(0, pts.count - 1) {
                    let d0 = HoldToSnapRecognizer.pointToSegmentDistance(pts[idx], a, b)
                    let d1 = HoldToSnapRecognizer.pointToSegmentDistance(pts[idx + 1], a, b)
                    let d2 = HoldToSnapRecognizer.pointToSegmentDistance(a, pts[idx], pts[idx + 1])
                    let d3 = HoldToSnapRecognizer.pointToSegmentDistance(b, pts[idx], pts[idx + 1])
                    if min(min(d0, d1), min(d2, d3)) <= hitR {
                        erasedAny = true
                        return false
                    }
                }
                return true
            }
            if erasedAny {
                beforeFirstMutation()
                doc.tapes = remainingTapes
                didMutate = true
            }
        } else {
            var updatedTapes: [TapeStrip] = []
            var tapeMutated = false
            for tape in doc.tapes {
                let pad = tape.thickness * 0.30
                guard tapeBoundingRect(tape).insetBy(dx: -pad, dy: -pad).intersects(tapeSegBaseBox) else {
                    updatedTapes.append(tape)
                    continue
                }
                let hitR = radius + pad
                let split = splitTapeStrip(tape, erasingFrom: a, to: b, hitRadius: hitR)
                if split.changed {
                    tapeMutated = true
                    updatedTapes.append(contentsOf: split.pieces)
                } else {
                    updatedTapes.append(tape)
                }
            }
            if tapeMutated {
                beforeFirstMutation()
                doc.tapes = updatedTapes
                didMutate = true
            }
        }

        // 2. Shapes: .whole deletes entire shape; .partial carves clean vector cutout mask
        if mode == .whole {
            var shapeHit = false
            let remainingShapes = doc.shapes.filter { shape in
                guard !shape.isLocked else { return true }
                // Chained connectors (attached to a shape/object), shapes another arrow is
                // attached to, and shapes holding text are not erasable — they are only
                // deletable (or become erasable once detached / emptied).
                if isEraseProtected(shape) { return true }
                if shapeIntersectsEraseSegment(shape, a: a, b: b, radius: radius) {
                    shapeHit = true
                    return false
                }
                return true
            }
            if shapeHit {
                beforeFirstMutation()
                doc.shapes = remainingShapes
                didMutate = true
            }
        } else {
            var shapeMasked = false
            for i in doc.shapes.indices {
                let shape = doc.shapes[i]
                guard !shape.isLocked else { continue }
                if isEraseProtected(shape) { continue }
                if shapeIntersectsEraseSegment(shape, a: a, b: b, radius: radius) {
                    beforeFirstMutation()
                    // An ErasedMaskPath has a single radius. Start a new
                    // capsule when tilt changes instead of extending the
                    // first radius across the entire gesture.
                    if let activeMaskIdx = activeMasks[shape.id],
                       shape.erasedPaths.indices.contains(activeMaskIdx),
                       shape.erasedPaths[activeMaskIdx].radius == radius,
                       shape.erasedPaths[activeMaskIdx].points.last == a {
                        if a != b { doc.shapes[i].erasedPaths[activeMaskIdx].points.append(b) }
                    } else {
                        let newMask = ErasedMaskPath(points: a == b ? [a] : [a, b], radius: radius)
                        doc.shapes[i].erasedPaths.append(newMask)
                        activeMasks[shape.id] = doc.shapes[i].erasedPaths.count - 1
                    }
                    shapeMasked = true
                    modifiedShapeIDs.insert(shape.id)
                } else {
                    activeMasks.removeValue(forKey: shape.id)
                }
            }
            if shapeMasked {
                didMutate = true
            }
        }
        return didMutate
    }

    static func shapeIntersectsEraseSegment(_ shape: ShapeObject, a: Vec2, b: Vec2, radius: Double) -> Bool {
        let hitR = radius + max(shape.strokeWidth * 0.5, 4.0)
        let segBox = RectD(
            x: min(a.x, b.x) - hitR,
            y: min(a.y, b.y) - hitR,
            width: abs(b.x - a.x) + hitR * 2.0,
            height: abs(b.y - a.y) + hitR * 2.0
        )
        if shape.isConnectorLike {
            var connBounds = CanvasSelectionTransforms.tightBoundingRect(for: shape)
            if let cp = shape.controlPoint {
                connBounds = connBounds.union(RectD(x: cp.x - 1, y: cp.y - 1, width: 2, height: 2))
            }
            guard connBounds.insetBy(dx: -hitR, dy: -hitR).intersects(segBox) else { return false }
            if shape.kind == .orthogonalArrow {
                let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
                guard route.count >= 2 else { return false }
                let samples = max(2, Int(ceil(a.distance(to: b) / max(2.0, hitR * 0.5))))
                for s in 0...samples {
                    let tSeg = Double(s) / Double(samples)
                    let q = Vec2(a.x + (b.x - a.x) * tSeg, a.y + (b.y - a.y) * tSeg)
                    for k in 1..<route.count where HoldToSnapRecognizer.pointToSegmentDistance(q, route[k - 1], route[k]) <= hitR {
                        return true
                    }
                }
                return false
            }
            let p1 = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
            let p2 = shape.lineEnd ?? Vec2(shape.rect.x + shape.rect.width, shape.rect.y + shape.rect.height)
            let samples = max(2, Int(ceil(a.distance(to: b) / max(2.0, hitR * 0.5))))
            for s in 0...samples {
                let tSeg = Double(s) / Double(samples)
                let q = Vec2(a.x + (b.x - a.x) * tSeg, a.y + (b.y - a.y) * tSeg)
                if let cp = shape.controlPoint {
                    let steps = 12
                    var prev = p1
                    for k in 1...steps {
                        let t = Double(k) / Double(steps)
                        let u = 1.0 - t
                        let cur = Vec2(
                            u * u * p1.x + 2.0 * u * t * cp.x + t * t * p2.x,
                            u * u * p1.y + 2.0 * u * t * cp.y + t * t * p2.y
                        )
                        if HoldToSnapRecognizer.pointToSegmentDistance(q, prev, cur) <= hitR {
                            return true
                        }
                        prev = cur
                    }
                } else if HoldToSnapRecognizer.pointToSegmentDistance(q, p1, p2) <= hitR {
                    return true
                }
            }
            return false
        }

        let r = shape.rect
        let rotatedBroad = r.rotatedBounds(by: shape.rotation).insetBy(dx: -hitR, dy: -hitR)
        guard rotatedBroad.intersects(segBox) else {
            return false
        }

        let localRect = CGRect(x: 0, y: 0, width: max(1, r.width), height: max(1, r.height))
        let swiftPath = PaperCanvasUnderlayView.shapePath(for: shape, in: localRect, zoom: 1.0)
        var xf = CGAffineTransform(translationX: r.midX, y: r.midY)
        if abs(shape.rotation) > 1e-4 {
            xf = xf.rotated(by: CGFloat(shape.rotation))
        }
        xf = xf.translatedBy(x: -CGFloat(r.width) * 0.5, y: -CGFloat(r.height) * 0.5)
        guard let worldPath = swiftPath.cgPath.copy(using: &xf) else { return false }

        let strokedPath = worldPath.copy(
            strokingWithWidth: CGFloat(hitR * 2.0),
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4.0
        )
        let samples = max(2, Int(ceil(a.distance(to: b) / max(2.0, hitR * 0.5))))
        for s in 0...samples {
            let t = Double(s) / Double(samples)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            if shape.fillColor != nil && shape.isOpenOutline != true && worldPath.contains(p, using: .evenOdd) {
                return true
            }
            if strokedPath.contains(p) {
                return true
            }
        }
        return false
    }

    static func splitTapeStrip(_ tape: TapeStrip, erasingFrom a: Vec2, to b: Vec2, hitRadius: Double) -> (changed: Bool, pieces: [TapeStrip]) {
        let raw = tape.pathPoints
        guard raw.count >= 2 else { return (false, [tape]) }
        var dense: [Vec2] = [raw[0]]
        for i in 0..<(raw.count - 1) {
            let p0 = raw[i], p1 = raw[i + 1]
            let dist = p0.distance(to: p1)
            let steps = max(1, Int(ceil(dist / 3.0)))
            for s in 1...steps {
                let t = Double(s) / Double(steps)
                dense.append(Vec2(p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t))
            }
        }
        var didHitAny = false
        var runs: [[Vec2]] = []
        var cur: [Vec2] = []
        for pt in dense {
            let hit = HoldToSnapRecognizer.pointToSegmentDistance(pt, a, b) <= hitRadius
            if hit {
                didHitAny = true
                if cur.count >= 2 { runs.append(cur) }
                cur.removeAll(keepingCapacity: true)
            } else {
                cur.append(pt)
            }
        }
        if cur.count >= 2 { runs.append(cur) }
        guard didHitAny else { return (false, [tape]) }

        let pieces: [TapeStrip] = runs.compactMap { pts in
            guard pts.count >= 2, (pts.first?.distance(to: pts.last!) ?? 0) >= 3.0 || pts.count >= 3 else { return nil }
            return TapeStrip(
                id: UUID(),
                start: pts.first!,
                end: pts.last!,
                points: pts,
                thickness: tape.thickness,
                color: tape.color,
                pattern: tape.pattern,
                isRevealed: tape.isRevealed,
                pageIndex: tape.pageIndex
            )
        }
        return (true, pieces)
    }

    static func isPointMaskedOut(_ pt: Vec2, in erasedPaths: [ErasedMaskPath]) -> Bool {
        guard !erasedPaths.isEmpty else { return false }
        for ep in erasedPaths where !ep.points.isEmpty {
            let r = ep.radius
            if ep.points.count == 1 {
                if pt.distance(to: ep.points[0]) <= r { return true }
                continue
            }
            for i in 0..<(ep.points.count - 1) {
                if HoldToSnapRecognizer.pointToSegmentDistance(pt, ep.points[i], ep.points[i + 1]) <= r {
                    return true
                }
            }
        }
        return false
    }

    static func isShapeFullyMasked(_ shape: ShapeObject) -> Bool {
        guard !shape.erasedPaths.isEmpty, !shape.isEraseProtected else { return false }
        var samples: [Vec2] = []
        if shape.isConnectorLike {
            if shape.kind == .orthogonalArrow {
                let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
                guard route.count >= 2 else { return false }
                for k in 0..<(route.count - 1) {
                    let a = route[k], b = route[k + 1]
                    let steps = max(2, Int(ceil(a.distance(to: b) / 6.0)))
                    for s in 0...steps {
                        let t = Double(s) / Double(steps)
                        samples.append(Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
                    }
                }
            } else {
                let p1 = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
                let p2 = shape.lineEnd ?? Vec2(shape.rect.x + shape.rect.width, shape.rect.y + shape.rect.height)
                let steps = max(8, Int(ceil(p1.distance(to: p2) / 6.0)))
                for s in 0...steps {
                    let t = Double(s) / Double(steps)
                    if let cp = shape.controlPoint {
                        let u = 1.0 - t
                        samples.append(Vec2(
                            u * u * p1.x + 2.0 * u * t * cp.x + t * t * p2.x,
                            u * u * p1.y + 2.0 * u * t * cp.y + t * t * p2.y
                        ))
                    } else {
                        samples.append(Vec2(p1.x + (p2.x - p1.x) * t, p1.y + (p2.y - p1.y) * t))
                    }
                }
            }
        } else {
            let r = shape.rect
            let localRect = CGRect(x: 0, y: 0, width: max(1, r.width), height: max(1, r.height))
            let swiftPath = PaperCanvasUnderlayView.shapePath(for: shape, in: localRect, zoom: 1.0)
            var xf = CGAffineTransform(translationX: r.midX, y: r.midY)
            if abs(shape.rotation) > 1e-4 {
                xf = xf.rotated(by: CGFloat(shape.rotation))
            }
            xf = xf.translatedBy(x: -CGFloat(r.width) * 0.5, y: -CGFloat(r.height) * 0.5)
            guard let worldPath = swiftPath.cgPath.copy(using: &xf) else { return false }

            var pts: [CGPoint] = []
            var subStart: CGPoint = .zero
            var lastPt: CGPoint = .zero
            worldPath.applyWithBlock { elementPtr in
                let el = elementPtr.pointee
                switch el.type {
                case .moveToPoint:
                    let p = el.points[0]
                    subStart = p; lastPt = p
                    pts.append(p)
                case .addLineToPoint:
                    let p = el.points[0]
                    let dist = hypot(p.x - lastPt.x, p.y - lastPt.y)
                    let steps = max(1, Int(ceil(dist / 8.0)))
                    for s in 1...steps {
                        let t = CGFloat(s) / CGFloat(steps)
                        pts.append(CGPoint(x: lastPt.x + (p.x - lastPt.x) * t, y: lastPt.y + (p.y - lastPt.y) * t))
                    }
                    lastPt = p
                case .addQuadCurveToPoint:
                    let c = el.points[0], p = el.points[1]
                    for s in 1...8 {
                        let t = CGFloat(s) / 8.0
                        let u = 1.0 - t
                        pts.append(CGPoint(
                            x: u * u * lastPt.x + 2 * u * t * c.x + t * t * p.x,
                            y: u * u * lastPt.y + 2 * u * t * c.y + t * t * p.y
                        ))
                    }
                    lastPt = p
                case .addCurveToPoint:
                    let c1 = el.points[0], c2 = el.points[1], p = el.points[2]
                    for s in 1...10 {
                        let t = CGFloat(s) / 10.0
                        let u = 1.0 - t
                        pts.append(CGPoint(
                            x: u * u * u * lastPt.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x,
                            y: u * u * u * lastPt.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y
                        ))
                    }
                    lastPt = p
                case .closeSubpath:
                    let dist = hypot(subStart.x - lastPt.x, subStart.y - lastPt.y)
                    let steps = max(1, Int(ceil(dist / 8.0)))
                    for s in 1...steps {
                        let t = CGFloat(s) / CGFloat(steps)
                        pts.append(CGPoint(x: lastPt.x + (subStart.x - lastPt.x) * t, y: lastPt.y + (subStart.y - lastPt.y) * t))
                    }
                    lastPt = subStart
                @unknown default:
                    break
                }
            }
            samples = pts.map { Vec2(Double($0.x), Double($0.y)) }
            if shape.fillColor != nil && shape.isOpenOutline != true {
                let cols = max(3, min(8, Int(ceil(r.width / 16.0))))
                let rows = max(3, min(8, Int(ceil(r.height / 16.0))))
                for ix in 1..<cols {
                    for iy in 1..<rows {
                        let gx = r.x + r.width * (Double(ix) / Double(cols))
                        let gy = r.y + r.height * (Double(iy) / Double(rows))
                        let gp = CGPoint(x: gx, y: gy)
                        if worldPath.contains(gp, using: .evenOdd) {
                            samples.append(Vec2(gx, gy))
                        }
                    }
                }
            }
        }
        guard !samples.isEmpty else { return false }
        return samples.allSatisfy { isPointMaskedOut($0, in: shape.erasedPaths) }
    }

    static func hitTestShape(in document: VeritasDocument, at pt: Vec2, zoom: CGFloat) -> UUID? {
        let zoomScale = max(Double(zoom), 0.25)
        let cgPt = CGPoint(x: pt.x, y: pt.y)

        for shape in document.shapes.reversed() {
            if isPointMaskedOut(pt, in: shape.erasedPaths) {
                continue
            }
            let hitWidth = max(28.0 / zoomScale, shape.strokeWidth + 14.0)
            if shape.isConnectorLike {
                let cgPath: CGPath
                if shape.kind == .orthogonalArrow {
                    cgPath = OrthogonalConnectorRouter.polylineCGPath(
                        UniversalConnectorHelper.orthogonalRoute(for: shape),
                        transform: { CGPoint(x: $0.x, y: $0.y) }
                    )
                } else {
                    let p1 = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
                    let p2 = shape.lineEnd ?? Vec2(shape.rect.x + shape.rect.width, shape.rect.y + shape.rect.height)
                    let mutable = CGMutablePath()
                    mutable.move(to: CGPoint(x: p1.x, y: p1.y))
                    if let cp = shape.controlPoint {
                        mutable.addQuadCurve(to: CGPoint(x: p2.x, y: p2.y), control: CGPoint(x: cp.x, y: cp.y))
                    } else {
                        mutable.addLine(to: CGPoint(x: p2.x, y: p2.y))
                    }
                    cgPath = mutable
                }
                let stroked = cgPath.copy(strokingWithWidth: CGFloat(hitWidth), lineCap: .round, lineJoin: .round, miterLimit: 4.0)
                if stroked.contains(cgPt) && !isShapeFullyMasked(shape) {
                    return shape.id
                }
                continue
            }

            let r = shape.rect
            let broadPad = hitWidth + max(r.width, r.height) * 0.42
            guard r.insetBy(dx: -broadPad, dy: -broadPad).contains(pt) else { continue }

            let localRect = CGRect(x: 0, y: 0, width: max(1, r.width), height: max(1, r.height))
            let swiftPath = PaperCanvasUnderlayView.shapePath(for: shape, in: localRect, zoom: 1.0)
            var xf = CGAffineTransform(translationX: r.midX, y: r.midY)
            if abs(shape.rotation) > 1e-4 {
                xf = xf.rotated(by: CGFloat(shape.rotation))
            }
            xf = xf.translatedBy(x: -CGFloat(r.width) * 0.5, y: -CGFloat(r.height) * 0.5)
            guard let worldPath = swiftPath.cgPath.copy(using: &xf) else { continue }

            if shape.fillColor != nil && shape.isOpenOutline != true && worldPath.contains(cgPt, using: .evenOdd) {
                if !isShapeFullyMasked(shape) { return shape.id }
                continue
            }
            let stroked = worldPath.copy(strokingWithWidth: CGFloat(hitWidth), lineCap: .round, lineJoin: .round, miterLimit: 4.0)
            if stroked.contains(cgPt) {
                if !isShapeFullyMasked(shape) { return shape.id }
                continue
            }
            if let label = shape.labelText, !label.isEmpty, worldPath.contains(cgPt) {
                return shape.id
            }
        }
        return nil
    }
}

// MARK: - Sticker Mini-Canvas Auto-Attachment Helper

enum StickerMiniCanvasAttachmentHelper {
    static func isPaperCanvasSticker(_ sticker: StickerObject) -> Bool {
        VeritasBuiltInSticker(rawValue: sticker.stickerKind)?.family == .paper
    }

    static func hasActiveSticker(_ pid: UUID?, in stickers: [StickerObject]) -> Bool {
        guard let pid else { return false }
        return stickers.contains { $0.id == pid }
    }

    static func owningPaperSticker(
        for point: Vec2,
        pageIndex: Int,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) -> StickerObject? {
        stickers.reversed().first { st in
            guard !excluding.contains(st.id), isPaperCanvasSticker(st) else { return false }
            if layoutMode != .whiteboard && st.pageIndex != pageIndex { return false }
            return st.rect.contains(point)
        }
    }

    /// Whether any part of the element's (optionally rotated) bounding box overlaps the
    /// sticker's rotated rect. Touching a Notes/Tape sticker anywhere — not just resting fully
    /// inside it — is what attaches an element, so a scribble or shape that merely laps over the
    /// sticker's edge still travels with it. `rotation` is the element's own rotation about its
    /// rect centre; pass `0` for bounds that are already world-space / axis-aligned.
    static func stickerOverlapsBounds(
        _ rect: RectD,
        rotation: Double,
        sticker: StickerObject,
        epsilon: Double = 0.5
    ) -> Bool {
        let er = sticker.rect
        guard rect.width > 0.01, rect.height > 0.01,
              er.width > 0.01, er.height > 0.01 else { return false }
        let ex = rect.width * 0.5
        let ey = rect.height * 0.5
        let sx = er.width * 0.5
        let sy = er.height * 0.5
        let eCos = cos(rotation), eSin = sin(rotation)
        let sCos = cos(sticker.rotation), sSin = sin(sticker.rotation)
        let dx = er.midX - rect.midX
        let dy = er.midY - rect.midY
        // Separating-axis test over both boxes' axes: if any axis separates them there is no
        // overlap, otherwise the smallest sliver of contact is a hit.
        let axes = [
            Vec2(eCos, eSin), Vec2(-eSin, eCos),
            Vec2(sCos, sSin), Vec2(-sSin, sCos)
        ]
        for axis in axes {
            let distance = abs(dx * axis.x + dy * axis.y)
            let eRadius = ex * abs(eCos * axis.x + eSin * axis.y)
                + ey * abs(-eSin * axis.x + eCos * axis.y)
            let sRadius = sx * abs(sCos * axis.x + sSin * axis.y)
                + sy * abs(-sSin * axis.x + sCos * axis.y)
            if distance > eRadius + sRadius + epsilon { return false }
        }
        return true
    }

    /// The frontmost paper sticker that (a) lies strictly behind the element in z-order and
    /// (b) overlaps the element's rotated bounds on the same page. Any overlap counts, so an
    /// element that laps over a Notes/Tape sticker's edge is attached to it; stickers drawn in
    /// front of the element are still rejected.
    static func owningPaperSticker(
        forRect rect: RectD,
        rotation: Double,
        elementZOrder: Double,
        pageIndex: Int,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) -> StickerObject? {
        stickers
            .filter { st in
                !excluding.contains(st.id)
                    && isPaperCanvasSticker(st)
                    && st.zOrder < elementZOrder
                    && (layoutMode == .whiteboard || st.pageIndex == pageIndex)
            }
            .sorted { $0.zOrder > $1.zOrder }
            .first { stickerOverlapsBounds(rect, rotation: rotation, sticker: $0) }
    }

    static func attachStrokeIfEligible(
        _ stroke: inout InkStroke,
        in stickers: [StickerObject],
        inkZOrder: Double,
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) {
        if hasActiveSticker(stroke.parentStickerID, in: stickers) { return }
        if let owner = owningPaperSticker(
            forRect: stroke.bounds,
            rotation: 0,
            elementZOrder: inkZOrder,
            pageIndex: stroke.pageIndex,
            in: stickers,
            layoutMode: layoutMode,
            excluding: excluding
        ) {
            stroke.parentStickerID = owner.id
        } else if stroke.parentStickerID != nil {
            stroke.parentStickerID = nil
        }
    }

    static func attachShapeIfEligible(
        _ shape: inout ShapeObject,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) {
        if hasActiveSticker(shape.parentStickerID, in: stickers) { return }
        // Connectors/arrows carry world-space endpoints (their `tightBoundingRect` is already an
        // axis-aligned world-space box), so they are tested with `rotation: 0`. Every other shape
        // is an unrotated rect rotated about its center, so only that rect's corners are rotated —
        // never a world-space box by an additional `shape.rotation`.
        let boundsRect: RectD
        let boundsRotation: Double
        if shape.isConnectorLike {
            boundsRect = CanvasSelectionTransforms.tightBoundingRect(for: shape)
            boundsRotation = 0
        } else {
            boundsRect = shape.rect
            boundsRotation = shape.rotation
        }
        if let owner = owningPaperSticker(
            forRect: boundsRect,
            rotation: boundsRotation,
            elementZOrder: shape.zOrder,
            pageIndex: shape.pageIndex,
            in: stickers,
            layoutMode: layoutMode,
            excluding: excluding
        ) {
            shape.parentStickerID = owner.id
            shape.zOrder = max(shape.zOrder, owner.zOrder + 0.25)
        } else if shape.parentStickerID != nil {
            shape.parentStickerID = nil
        }
    }

    static func attachTextBoxIfEligible(
        _ box: inout NoteTextBox,
        in stickers: [StickerObject],
        inkZOrder: Double,
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) {
        if hasActiveSticker(box.parentStickerID, in: stickers) { return }
        if let owner = owningPaperSticker(
            forRect: box.rect,
            rotation: 0,
            elementZOrder: box.zOrder,
            pageIndex: box.pageIndex,
            in: stickers,
            layoutMode: layoutMode,
            excluding: excluding
        ) {
            box.parentStickerID = owner.id
            box.zOrder = max(box.zOrder, max(inkZOrder + 0.5, owner.zOrder + 0.5))
        } else if box.parentStickerID != nil {
            box.parentStickerID = nil
        }
    }
}

/// Reports the rendered size of a pane-hosted floating menu/flyout so its host can clamp it fully
/// inside the pane, instead of assuming a fixed half-width that lets wide menus hang off-screen.
struct VeritasFloatingMenuSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

// MARK: - Apple-HIG Floating Pill Tokens & Responsive Container

/// Shared sizing tokens for every floating contextual action pill / menu on the canvas,
/// text-document, and reader surfaces. Keeps tap targets, glyphs, and labels consistent with
/// Apple iPadOS proportions (36–40pt targets, 15–17pt symbols, 13–14pt labels).
enum VeritasFloatingPillMetrics {
    /// Minimum row height for any floating action pill (Apple HIG / Prodrafts proportions).
    static let minHeight: CGFloat = 44
    /// Pointer / tap-target frame for a single icon button inside a pill.
    static let minTap: CGFloat = 40
    static let iconSize: CGFloat = 17
    static let iconWeight: Font.Weight = .semibold
    static let labelSize: CGFloat = 15
    static let labelWeight: Font.Weight = .semibold
    static let horizontalPadding: CGFloat = 16
    static let verticalPadding: CGFloat = 6
    static let spacing: CGFloat = 14
    /// Height of the subtle 1pt vertical separators between action groups.
    static let dividerHeight: CGFloat = 22

    static var iconFont: Font { .system(size: iconSize, weight: iconWeight) }
    static var labelFont: Font { .system(size: labelSize, weight: labelWeight) }

    /// Upper bound for a single pill row inside a pane of the given width.
    static func maxPillWidth(paneWidth: CGFloat) -> CGFloat { max(220, paneWidth - 24) }
}

// MARK: - Theme-Default Ink Sync (Light ⇄ Dark Paper)

/// Existing ink/shape/text keeps its own authored paper polarity, so it flips on its own when the
/// paper theme changes. The **active selection** and the **pinned quick-swatch palette** are
/// normalised to the current paper polarity: flipping the paper from white to black switches a
/// selected Black to White (and a pinned Black chip to White) so what you see matches what the next
/// stroke draws. The mirror is reversible, so flipping back restores the original colours.
///
/// Kept as a single shared entry point so both the note editor and the canvas pane keep calling it.
enum VeritasInkThemeDefaultSync {
    /// Normalises the selected colours to the note's paper polarity. `selectionPaperDark` remembers
    /// the polarity the selection was last normalised for, so this is idempotent (safe to call from
    /// both the editor and a split pane, and on appear/note-switch) and `nil` is treated as a
    /// legacy light-paper selection.
    static func synced(
        _ styleState: ToolbarToolStyleState,
        isDarkPaper: Bool,
        contentMatchesTheme: Bool
    ) -> ToolbarToolStyleState {
        guard contentMatchesTheme else { return styleState }
        let previous = styleState.selectionPaperDark ?? false
        guard previous != isDarkPaper else {
            guard styleState.selectionPaperDark != isDarkPaper else { return styleState }
            var normalised = styleState
            normalised.selectionPaperDark = isDarkPaper
            return normalised
        }
        return flippedForPaperChange(styleState, toPolarity: isDarkPaper)
    }

    /// Idempotent wrapper used by the paper-polarity `onChange` handlers.
    static func syncedForPaperPolarity(
        _ styleState: ToolbarToolStyleState,
        isDarkPaper: Bool
    ) -> ToolbarToolStyleState {
        synced(styleState, isDarkPaper: isDarkPaper, contentMatchesTheme: true)
    }

    /// Flips Black ⇄ White across the selections and the pinned quick swatches. Chromatic colours
    /// are untouched by the exact mirror, and the operation is reversible.
    static func flippedForPaperChange(
        _ styleState: ToolbarToolStyleState,
        toPolarity isDarkPaper: Bool
    ) -> ToolbarToolStyleState {
        var updated = styleState
        updated.penColor = updated.penColor.invertedForDarkPaper()
        updated.pencilColor = updated.pencilColor.invertedForDarkPaper()
        updated.shapeStrokeColor = updated.shapeStrokeColor.invertedForDarkPaper()
        if let fill = updated.shapeFillColor {
            updated.shapeFillColor = fill.invertedForDarkPaper()
        }
        // Pinned quick swatches auto-switch Black ⇄ White with the paper (exact mirror, reversible).
        updated.quickPenColors = updated.quickPenColors.map { $0.invertedForDarkPaper() }
        updated.quickHighlighterColors = updated.quickHighlighterColors.map { $0.invertedForDarkPaper() }
        updated.quickTapeColors = updated.quickTapeColors.map { $0.invertedForDarkPaper() }
        updated.quickPointerColors = updated.quickPointerColors.map { $0.invertedForDarkPaper() }
        updated.selectionPaperDark = isDarkPaper
        return updated
    }
}

extension View {
    /// Keeps a wide floating pill from clipping off-screen or overlapping toolbar chrome in narrow
    /// Split View panes: fits at its natural (single-line) size first, otherwise scrolls
    /// horizontally, capped to `maxWidth`.
    func veritasFloatingPillContainer(maxWidth: CGFloat) -> some View {
        modifier(VeritasFloatingPillContainerModifier(maxWidth: maxWidth))
    }
}

private struct VeritasFloatingPillContainerModifier: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        ViewThatFits(in: .horizontal) {
            content
                .fixedSize(horizontal: true, vertical: true)

            ScrollView(.horizontal, showsIndicators: false) {
                content
                    .fixedSize(horizontal: true, vertical: true)
            }
            .frame(maxWidth: maxWidth)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
