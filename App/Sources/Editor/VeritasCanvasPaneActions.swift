import SwiftUI
import UIKit
import Vision
import PDFKit
import DocumentModel
import InkEngineMath
import SearchCore

extension VeritasCanvasPaneView {
    func focusPane() {
        if commandBus.handlers(for: paneRole) == nil {
            registerCommandBusHandlers()
            publishToolbarState(paneSize: containerSize)
        }
        if !isFocusedPane {
            onFocusPane()
        }
    }

    func oppositePaneFrameForRootPoint(_ rootPoint: CGPoint) -> CGRect? {
        guard isSplitOpen else { return nil }
        if let oppFrame = commandBus.paneFramesInRoot[paneRole.opposite], oppFrame.contains(rootPoint) {
            return oppFrame
        }
        return nil
    }

    var currentPageBacklinks: [VeritasLibraryStore.VeritasBacklinkReference] {
        let pageLinks = backlinksByPage[currentPageIndex] ?? []
        if !pageLinks.isEmpty { return pageLinks }
        if document.layoutMode == .whiteboard {
            return backlinksByPage.keys.sorted().flatMap { backlinksByPage[$0] ?? [] }
        }
        return []
    }

    func visibleCanvasCenterPoint(size: CGSize) -> Vec2 {
        let w = max(120, size.width)
        let h = max(120, size.height)
        return viewport.viewToCanvas(CGPoint(x: w * 0.5, y: h * 0.45))
    }

    func publishToolbarState(paneSize: CGSize) {
        var st = PaneToolbarState()
        st.docID = document.id
        st.canUndo = !undoStack.isEmpty
        st.canRedo = !redoStack.isEmpty
        st.selectedElementCount = lassoSelectionElementCount
        st.alignmentKeyObjectID = alignmentKeyObjectID
        st.isKeyObjectAlignmentMode = isKeyObjectAlignmentMode
        st.hasSelectedShape = (selectedShapeID != nil)
        st.currentPageIndex = currentPageIndex
        st.showPageManager = showPageManager
        st.showInNoteSearch = showInNoteSearch
        st.showPinsPanel = showPinsPanel
        st.backlinksByPage = backlinksByPage
        st.viewport = viewport
        st.paneSize = paneSize
        st.visibleCanvasCenter = visibleCanvasCenterPoint(size: paneSize)
        commandBus.updateState(for: paneRole, st)
    }

    /// Priority 2: coalesced toolbar publish. Several `.onChange` handlers can fire inside a
    /// single SwiftUI update, and `commandBus.updateState` writes a `@Published` property that
    /// re-enters this pane's body. Publishing it synchronously from an update could snowball
    /// into a 40+/s render storm, so the request is deferred to the next runloop turn and
    /// deduplicated — at most one publish per frame per pane.
    func scheduleToolbarPublish() {
        guard !toolbarPublishScheduled else { return }
        toolbarPublishScheduled = true
        DispatchQueue.main.async {
            toolbarPublishScheduled = false
            publishToolbarState(paneSize: containerSize)
        }
    }

    /// Compact snapshot of the state that can churn the pane body. Built only when the
    /// `EditorOpenBreadcrumbs` storm detector fires (at most once per second), so it adds no
    /// cost to the normal render path.
    var paneRenderDiagnostics: String {
        "size=\(Int(containerSize.width))x\(Int(containerSize.height))"
            + " zoom=\(String(format: "%.4f", Double(viewport.zoom)))"
            + " off=(\(Int(viewport.offset.x)),\(Int(viewport.offset.y)))"
            + " page=\(currentPageIndex)"
            + " undo=\(undoStack.count) redo=\(redoStack.count)"
            + " sel=\(lassoSelectionElementCount) backlinks=\(backlinksByPage.count)"
            + " focus=\(isFocusedPane) drawer=\(showPageManager) search=\(showInNoteSearch) pins=\(showPinsPanel)"
            + " tool=\(activeTool.rawValue) split=\(isSplitOpen) owners=\(hostsOwnChrome)"
            + " modMs=\(Int(document.modifiedAt.timeIntervalSince1970 * 1000))"
            + " bus=\(commandBus.publishCount)"
            + " style=\(styleState.penStyle.rawValue)/\(styleState.penColorMode.rawValue)/\(styleState.activeShapeKind.rawValue)"
            + " settings=\(settings.hashValue)"
    }

    func registerCommandBusHandlers() {
        var handlers = PaneCommandHandlers()
        handlers.performUndo = {
            performUndo()
        }
        handlers.performRedo = {
            performRedo()
        }
        handlers.toggleInNoteSearch = {
            withAnimation(.easeInOut(duration: 0.2)) {
                showInNoteSearch.toggle()
            }
        }
        handlers.togglePinsPanel = {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                showPinsPanel.toggle()
            }
        }
        handlers.togglePageManager = {
            withAnimation(.easeInOut(duration: 0.2)) {
                showPageManager.toggle()
            }
        }
        handlers.closePageManager = {
            if showPageManager {
                showPageManager = false
            }
        }
        handlers.insertTableAtCenter = {
            insertTableAtViewportCenter()
        }
        handlers.chooseTableSize = { chooseTableSize() }
        let owner = document.id
        handlers.presentCollection = { action in
            guard document.id == owner else { return }
            presentCollection(action)
        }
        handlers.insertMindMapAtCenter = {
            insertMindMapAtViewportCenter()
        }
        handlers.clearAllTapes = {
            clearAllTapes()
        }
        handlers.clearHandwritingOnly = {
            clearHandwritingOnly()
        }
        handlers.clearAllCanvas = {
            clearAllCanvas()
        }
        handlers.applyAlignment = { cmd in
            applySelectionAlignment(cmd)
        }
        handlers.applyDistribute = { horizontal, spacingPts in
            applySelectionAlignment(
                horizontal ? .distributeHorizontally : .distributeVertically,
                spacing: spacingPts
            )
        }
        handlers.setAlignmentKeyObject = { keyID in
            alignmentKeyObjectID = keyID
        }
        handlers.setKeyObjectAlignmentMode = { isActive in
            isKeyObjectAlignmentMode = isActive
        }
        handlers.jumpToPage = { idx in
            jumpToPage(index: idx)
        }
        handlers.jumpToCanvasRect = { rect in
            jumpToCanvasRect(rect)
        }
        handlers.jumpToSearchTarget = { pIdx, normRect in
            highlightedHitRect = (pageIndex: pIdx, normRect: normRect)
            jumpToSearchTarget(pageIndex: pIdx, normRect: normRect, containerSize: containerSize, animated: true)
        }
        handlers.jumpToBacklink = { ref in
            onJumpToBacklink(ref)
        }
        handlers.insertBuiltInSticker = { builtIn in
            insertBuiltInSticker(builtIn)
        }
        handlers.insertCustomSticker = { custom in
            insertCustomSticker(custom)
        }
        handlers.insertMediaEmbed = { kind, title, urlStr, assetName, thumbName in
            insertMediaEmbed(kind: kind, title: title, urlString: urlStr, assetFilename: assetName, thumbFilename: thumbName)
        }
        handlers.importLocalVideo = { url, title in
            importLocalVideoIntoCurrentNote(url: url, customTitle: title)
        }
        handlers.insertImage = { img in
            insertImageIntoCurrentNote(img)
        }
        handlers.importPDF = { url in
            importPDFIntoCurrentNote(url: url)
        }
        handlers.importBook = { url in
            importBookIntoCurrentNote(url: url)
        }
        handlers.sanitizeForReaderOrExport = {
            syncLastViewportToDocument(size: containerSize)
            document.sanitizeCanvasElements()
            spatialIndex.rebuild(from: document.strokes)
            onSaveDocument(document)
            return document
        }
        handlers.syncAndFlushSave = {
            syncAndFlushSave()
        }
        handlers.rebuildSpatialAndSync = {
            spatialIndex.rebuild(from: document.strokes)
            canvasStructureNonce += 1
            refreshBacklinks()
            ocrIndexer.syncImagesImmediately(document: document)
        }
        handlers.centerViewport = { size in
            centerDocumentInViewport(size: size)
        }
        handlers.receiveLinkedExcerptDrop = { payload, dropCanvasPt in
            receiveLinkedExcerptPayload(payload, canvasDropPoint: dropCanvasPt)
        }
        handlers.currentViewport = {
            viewport
        }
        handlers.visibleCanvasCenter = {
            visibleCanvasCenterPoint(size: containerSize)
        }
        commandBus.setHandlers(for: paneRole, handlers, registrationID: commandBusRegistrationID)
    }

    func syncAndFlushSave() {
        syncLastViewportToDocument(size: containerSize)
        onSaveDocument(document)
    }

    func handlePaneAppear(size: CGSize) {
        paneDocID = document.id
        if undoStack.isEmpty && redoStack.isEmpty,
           let savedUndo = commandBus.restoreCanvasUndo(for: document.id) {
            undoStack = savedUndo.undoStack
            redoStack = savedUndo.redoStack
        }
        document.sanitizeCanvasElements()
        spatialIndex.rebuild(from: document.strokes)
        syncDefaultColorsToThemeIfNeeded()
        refreshBacklinks()
        if initialSearchJump != nil && !hasAppliedInitialSearchJump && size.width > 120 && size.height > 120 {
            applyInitialSearchJumpIfNeeded(size: size)
        } else if !hasAppliedInitialCentering && size.width > 120 && size.height > 120 {
            if restoreSavedViewportIfAvailable(size: size) {
                hasAppliedInitialCentering = true
                userHasManuallyNavigated = true
            } else if restoreRequestedPageIfNeeded(size: size) {
                hasAppliedInitialCentering = true
                userHasManuallyNavigated = true
            } else {
                centerDocumentInViewport(size: size)
                hasAppliedInitialCentering = true
            }
        }
        registerCommandBusHandlers()
        publishToolbarState(paneSize: size)
    }

    /// Restores the page this note was last on (tracked per note by `NoteEditorView`).
    /// Fallback for when no saved viewport exists, so swapping split sides or switching
    /// notes never drops the pane back to page 1.
    func restoreRequestedPageIfNeeded(size: CGSize) -> Bool {
        guard !hasAppliedRestoredPage,
              let page = restorePageOnAppear,
              document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              size.width > 120,
              size.height > 120 else { return false }
        hasAppliedRestoredPage = true
        jumpToPage(index: min(max(0, page), document.pages.count - 1), animated: false)
        return true
    }

    func handlePaneDisappear() {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        stagedLiveDocument = nil
        liveChildTextBoxTransforms.removeAll()
        liveShapeCustomVertices = nil
        stickerRotateBaseShapes = []
        stickerRotateBaseTextBoxes = []
        let ownerDocID = paneDocID ?? document.id
        commandBus.saveCanvasUndo(for: ownerDocID, undoStack: undoStack, redoStack: redoStack)
        scheduleToolbarPublish()
        // Only persist when this pane still owns the document it appeared with: during a
        // split-side swap (or a note replacement) the binding already points at the
        // incoming note, and writing this pane's stale viewport would reset that note's
        // saved scroll position — which showed up as "sometimes jumps to page 1".
        if paneDocID == nil || paneDocID == document.id {
            syncLastViewportToDocument(size: containerSize)
            onSaveDocument(document)
            ocrIndexer.indexEntireDocument(document)
        }
        commandBus.clearPane(paneRole, ifDocID: paneDocID, ifRegistrationID: commandBusRegistrationID)
    }

    func handlePaneSizeChanged(_ newSize: CGSize) {
        guard newSize.width > 120, newSize.height > 120 else { return }
        if initialSearchJump != nil && !hasAppliedInitialSearchJump {
            applyInitialSearchJumpIfNeeded(size: newSize)
        } else if !hasAppliedInitialCentering {
            if restoreSavedViewportIfAvailable(size: newSize) {
                hasAppliedInitialCentering = true
                userHasManuallyNavigated = true
            } else {
                centerDocumentInViewport(size: newSize)
                hasAppliedInitialCentering = true
            }
        } else if !userHasManuallyNavigated {
            centerDocumentInViewport(size: newSize)
            hasAppliedInitialCentering = true
        } else {
            viewport = clampedViewport(viewport, containerWidth: newSize.width)
        }
    }

    func applyInitialSearchJumpIfNeeded(size: CGSize) {
        guard !hasAppliedInitialSearchJump,
              let jump = initialSearchJump,
              size.width > 120,
              size.height > 120 else { return }
        hasAppliedInitialSearchJump = true
        hasAppliedInitialCentering = true
        userHasManuallyNavigated = true
        highlightedHitRect = jump
        jumpToSearchTarget(
            pageIndex: jump.pageIndex,
            normRect: jump.normRect,
            containerSize: size,
            animated: false
        )
    }

    func syncLastViewportToDocument(size: CGSize) {
        guard size.width > 120, size.height > 120 else { return }
        guard hasAppliedInitialCentering || hasAppliedInitialSearchJump || userHasManuallyNavigated else { return }
        let mid = viewport.viewToCanvas(CGPoint(x: size.width * 0.5, y: size.height * 0.45))
        document.lastViewportX = mid.x
        document.lastViewportY = mid.y
        document.lastViewportZoom = Double(viewport.zoom)
    }

    func restoreSavedViewportIfAvailable(size: CGSize) -> Bool {
        guard size.width > 120, size.height > 120,
              let cx = document.lastViewportX,
              let cy = document.lastViewportY,
              let savedZoom = document.lastViewportZoom,
              savedZoom > 0.05 else {
            return false
        }
        let z = CGFloat(min(max(savedZoom, 0.10), 10.0))
        let ox = size.width * 0.5 - CGFloat(cx) * z
        let oy = size.height * 0.45 - CGFloat(cy) * z
        viewport = clampedViewport(
            CanvasViewportTransform(offset: CGPoint(x: ox, y: oy), zoom: z),
            containerWidth: size.width,
            containerHeight: size.height
        )
        if document.layoutMode != .whiteboard {
            currentPageIndex = pageIndex(at: Vec2(cx, cy))
        }
        return true
    }

    func receiveLinkedExcerptPayload(
        _ payload: VeritasEditorClipboard.LinkedExcerptPayload,
        canvasDropPoint: Vec2? = nil
    ) {
        pushUndoSnapshot()
        var updated = document
        let ok = VeritasDeepLinkExcerptHelper.insertPayload(
            payload,
            into: &updated,
            targetStore: store,
            preferredVisibleCenter: visibleCanvasCenterPoint(size: containerSize),
            preferredCanvasDropPoint: canvasDropPoint,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
        )
        if ok {
            document = updated
            onSaveDocument(updated)
            refreshBacklinks()
            onShowToast("Excerpt received with deep link")
        }
    }

    func pullExcerptToOppositePane(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil,
        explicitDropPoint: Vec2? = nil
    ) {
        guard isSplitOpen, let send = onSendExcerptToOtherPane else { return }
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? pageIndex(at: Vec2(r.midX, r.midY))
        } else if let pdfReg = lassoPDFRegion {
            srcPageIdx = pdfReg.pageIndex
            srcRect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = pageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }
        guard let payload = VeritasDeepLinkExcerptHelper.makePayload(
            kind: kind,
            from: document,
            sourceAssetDir: assetDirectory,
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            contentMatchesTheme: settings.contentMatchesTheme,
            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            clipPolygon: explicitRect == nil && lassoPDFRegion != nil ? lassoSelectionPolygon : [],
            store: store
        ) else {
            onShowToast("Could not extract text or image from selection")
            return
        }
        if send(payload, explicitDropPoint) {
            clearLassoSelection()
            onShowToast("Excerpt sent with deep link")
        } else {
            onShowToast("Could not insert excerpt into other pane")
        }
    }

    func openSendExcerptToPageSheet(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil
    ) {
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? pageIndex(at: Vec2(r.midX, r.midY))
        } else if let pdfReg = lassoPDFRegion {
            srcPageIdx = pdfReg.pageIndex
            srcRect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = pageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }
        onOpenSendExcerptToPageSheet(
            kind,
            srcPageIdx,
            srcRect,
            Set(lassoSelectedTextBoxIDs),
            explicitText,
            explicitImageFilename,
            explicitRect == nil && lassoPDFRegion != nil ? lassoSelectionPolygon : []
        )
    }

    func formatSeconds(_ t: Double) -> String {
        let secs = max(0, Int(t.rounded()))
        return String(format: "%02d:%02d", secs / 60, secs % 60)
    }


    func handleActiveToolChanged(_ newTool: ActiveEditorTool) {
        highlightedHitRect = nil
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        imageDragStartRect = nil
        hasPushedImageMoveUndo = false
        directDraggedImageID = nil
        directImageDragDelta = .zero
        if previousInkTool != newTool && [.pen, .fountain, .pencil, .applePen, .highlighter].contains(newTool) {
            previousInkTool = newTool
        }
        if newTool != .shapes {
            selectedShapeID = nil
            editingShapeLabelID = nil
            liveShapeTransform = nil
            liveArrowTransform = nil
            liveOrthogonalRoute = nil
            arrowDragStart = nil
        }
        if newTool != .textBox {
            editingTextBoxID = nil
            selectedTextBoxID = nil
        }
        if newTool != .lasso && (hasLassoSelection || !lassoSelectionPolygon.isEmpty ||
            lassoSelectionRect != .zero || lassoCombineMode != .replace ||
            alignmentKeyObjectID != nil || committedLassoBoundsOverride != nil || lassoDragTranslationCanvas != .zero) {
            clearLassoSelection()
        }
        if newTool != .lasso && newTool != .shapes {
            selectedImageID = nil
        }
        if newTool == .insertSpace {
            // Toolbar activation places the rail at the visible viewport center on the active
            // axis; the press-and-hold capsule pre-seeds `insertSpacePendingPlacePos` with the
            // pressed point so the rail lands exactly where the user held.
            if let pending = insertSpacePendingPlacePos {
                insertSpaceLinePos = pending
                insertSpaceRailAxis = insertSpaceAxis
            } else if insertSpaceLinePos == nil {
                placeInsertSpaceRailAtViewportCenter()
            }
            insertSpacePendingPlacePos = nil
            insertSpaceHasDraggedOnce = false
        } else if insertSpaceLinePos != nil || insertSpaceIsDragging || insertSpacePendingPlacePos != nil {
            // Leaving the tool mid-drag must roll back the in-flight gap, then clear state.
            if insertSpaceIsDragging {
                handleInsertSpaceGestureCancelled()
            }
            insertSpaceLinePos = nil
            insertSpacePendingPlacePos = nil
            insertSpaceRailAxis = nil
            insertSpaceHasDraggedOnce = false
        }
    }

    /// Drops the rail at the visible viewport centre along the active axis. Row mode keeps
    /// its top-page clamp; column mode is Infinite-Canvas-only and therefore unbounded.
    func placeInsertSpaceRailAtViewportCenter() {
        let center = viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.5))
        switch insertSpaceAxis {
        case .row:
            insertSpaceLinePos = insertSpaceTopLimitCanvasY.map { max(center.y, $0) } ?? center.y
        case .column:
            insertSpaceLinePos = center.x
        }
        insertSpaceRailAxis = insertSpaceAxis
    }

    /// Switches the rail between the row and column axes while the tool is live: any
    /// in-flight gap is rolled back and the rail re-seeds on the new axis at the centre of
    /// the visible viewport, so the two axes can never leave a half-applied translation.
    ///
    /// A no-op unless the rail actually belongs to a different axis, so a press-and-hold
    /// placement (which pins `.row`) keeps the exact point the user held.
    func handleInsertSpaceAxisChanged() {
        guard activeTool == .insertSpace else { return }
        guard insertSpaceRailAxis != insertSpaceAxis else { return }
        if insertSpaceIsDragging {
            handleInsertSpaceGestureCancelled()
        }
        insertSpaceLinePos = nil
        insertSpacePendingPlacePos = nil
        insertSpaceHasDraggedOnce = false
        placeInsertSpaceRailAtViewportCenter()
    }

    /// Starts the Apple-Notes-style Insert Space tool with the rail placed at `canvasPt`
    /// (used by the press-and-hold capsule and its "Space" action). The capsule is a
    /// Pages-notes affordance, so it always pins the row axis and therefore behaves exactly
    /// as it did before the column axis existed.
    func beginInsertSpace(at canvasPt: Vec2) {
        focusPane()
        longPressCanvasMenuPoint = nil
        resetInsertSpaceGestureState()
        insertSpaceAxis = .row
        // Keep the rail on the page even when the press-and-hold landed above the top edge.
        let placedY = insertSpaceTopLimitCanvasY.map { max(canvasPt.y, $0) } ?? canvasPt.y
        insertSpacePendingPlacePos = placedY
        insertSpaceLinePos = placedY
        insertSpaceRailAxis = .row
        insertSpaceHasDraggedOnce = false
        activeTool = .insertSpace
    }

    /// Leaves the Insert Space tool and returns to the previously active ink tool. Any in-flight
    /// drag is rolled back by `handleActiveToolChanged`, which also clears the rail state.
    func exitInsertSpaceTool() {
        guard activeTool == .insertSpace else { return }
        activeTool = previousInkTool == .insertSpace ? .pen : previousInkTool
    }

    /// Canvas Y of the top edge the Insert Space tool may not push content past — the
    /// first page's top edge plus a small margin. `nil` on Infinite Canvas (unbounded).
    var insertSpaceTopLimitCanvasY: Double? {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return nil }
        return pageBoundsRect(forPageIndex: 0).y + 8.0
    }

    /// Lower bound for the rail along the active axis. Row mode stops at the top edge of the
    /// first page (Pages notes only); column mode exists only on the unbounded Infinite
    /// Canvas, so it never clamps.
    var insertSpaceAxisLimit: Double? {
        switch insertSpaceAxis {
        case .row: return insertSpaceTopLimitCanvasY
        case .column: return nil
        }
    }

    /// Builds the document state for an Insert Space drag on the given axis.
    ///
    /// Row mode grows the page stack when the shift pushes content past the last page's
    /// bottom edge, then translates everything below `linePos` — exactly the behaviour that
    /// shipped before the column axis, so Pages notes cannot regress. Column mode is
    /// Infinite-Canvas-only: no page growth, and it translates everything to the right of
    /// `linePos`. The caller owns any limit clamping of `delta`.
    func insertSpaceAppliedDocument(
        base: VeritasDocument,
        axis: InsertSpaceAxis,
        linePos: Double,
        delta: Double,
        includeStrokes: Bool
    ) -> VeritasDocument {
        var doc = base
        if axis == .row, doc.layoutMode != .whiteboard, !doc.pages.isEmpty,
           let bottom = railContentBottom {
            // Dragging past the bottom edge of the last page adds pages so the moved
            // content always lands on real paper.
            let neededBottom = bottom + delta + 8.0
            while VeritasPageLayout.contentHeight(pages: doc.pages) < neededBottom {
                if let preview = stagedLiveDocument, preview.id == base.id,
                   preview.pages.indices.contains(doc.pages.count) {
                    doc.pages.append(preview.pages[doc.pages.count])
                } else {
                    appendInsertSpacePage(into: &doc)
                }
            }
        }
        let pageLayout = doc.pages
        let pageIndexForPoint: ((Vec2) -> Int)? = doc.layoutMode == .whiteboard
            ? nil
            : { VeritasPageLayout.pageIndex(pages: pageLayout, atY: $0.y) }
        if !includeStrokes, let ids = insertSpaceObjectIDs {
            guard !ids.isEmpty else { return doc }
            let shift = axis == .row ? Vec2(0, delta) : Vec2(delta, 0)
            CanvasSelectionTransforms.applyDeltas(Dictionary(uniqueKeysWithValues: ids.map { ($0, shift) }),
                                                  to: &doc, pageIndexForPoint: pageIndexForPoint)
            return doc
        }
        switch axis {
        case .row:
            CanvasSelectionTransforms.insertVerticalSpace(
                in: &doc,
                lineY: linePos,
                deltaY: delta,
                includeStrokes: includeStrokes,
                pageIndexForPoint: pageIndexForPoint
            )
        case .column:
            CanvasSelectionTransforms.insertHorizontalSpace(
                in: &doc,
                lineX: linePos,
                deltaX: delta,
                includeStrokes: includeStrokes,
                pageIndexForPoint: pageIndexForPoint
            )
        }
        return doc
    }

    /// Appends one page matching the current last page's size (or the paper size).
    func appendInsertSpacePage(into doc: inout VeritasDocument) {
        let last = doc.pages.last
        let size = doc.paperSize.pointSize
        let width = max(1.0, last.map { $0.width > 0 ? $0.width : size.width } ?? size.width)
        let height = max(1.0, last.map { $0.height > 0 ? $0.height : size.height } ?? size.height)
        doc.pages.append(VeritasPage(index: doc.pages.count, width: width, height: height))
    }

    /// Live handler for the Insert Space overlay's drag gesture. Pressing near the rail
    /// grabs it; pressing anywhere else drops a fresh rail at the finger. Travel along the
    /// active axis then opens or closes a gap by pushing the content on the far side.
    ///
    /// Non-ink elements are moved by mutating the document, while the ink itself is
    /// offset through the Metal renderer's live stroke translation (see
    /// `insertSpaceShiftedStrokeIDs`) — this keeps the 240Hz ink preview smooth instead of
    /// rebuilding the spatial index on every frame. The final stroke translation is baked
    /// into the document once, on release.
    func handleInsertSpaceDragChanged(_ value: DragGesture.Value) {
        if !insertSpaceIsDragging { focusPane() }
        let panePoint = viewport.viewToCanvas(CGPoint(x: value.location.x, y: value.location.y))
        // Position of the finger along the push axis: canvas Y for rows, canvas X for columns.
        func axisPos(_ axis: InsertSpaceAxis) -> Double {
            axis == .row ? panePoint.y : panePoint.x
        }

        if !insertSpaceIsDragging {
            let axis = insertSpaceAxis
            let fingerPos = axisPos(axis)
            let zoom = max(Double(viewport.zoom), 0.05)
            let existingLine = insertSpaceLinePos
            let grabsLine = existingLine.map { abs(fingerPos - $0) * zoom <= 48 } ?? false
            // A fresh rail is clamped to the page's top edge (row axis, Pages notes only);
            // an existing one is grabbed exactly where it sits.
            let placedPos = insertSpaceAxisLimit.map { max(fingerPos, $0) } ?? fingerPos
            insertSpaceIsDragging = true
            insertSpaceDragAxis = axis
            insertSpaceDragAnchorPos = grabsLine ? fingerPos : placedPos
            insertSpaceDragStartLinePos = grabsLine ? existingLine : placedPos
            insertSpaceLinePos = insertSpaceDragStartLinePos
            insertSpaceDragBaseDocument = document
            if axis == .row, document.layoutMode != .whiteboard {
                railContentBottom = CanvasSelectionTransforms.verticalExtentBelow(
                    lineY: insertSpaceDragStartLinePos ?? fingerPos, in: document)?.maxY
            }
            var rects = [UUID: RectD]()
            for shape in document.shapes where !shape.isConnectorLike { rects[shape.id] = shape.rect }
            for image in document.images { rects[image.id] = image.rect }
            for sticker in document.stickers { rects[sticker.id] = sticker.rect }
            railSourceRects = rects
            let moved = CanvasSelectionTransforms.atomicInsertSpaceMovedIDs(
                in: document, axis: axis, line: insertSpaceDragStartLinePos ?? fingerPos)
            let strokes = Set(document.strokes.map(\.id))
            insertSpaceShiftedStrokeIDs = moved.intersection(strokes)
            insertSpaceObjectIDs = moved.subtracting(strokes)
            insertSpaceLiveStrokeDelta = .zero
            insertSpaceDidPushUndo = false
            insertSpaceDidMutate = false
            insertSpaceHasDraggedOnce = true
            return
        }

        guard let dragAxis = insertSpaceDragAxis,
              let anchorPos = insertSpaceDragAnchorPos,
              let startLinePos = insertSpaceDragStartLinePos,
              let base = insertSpaceDragBaseDocument else { return }
        var delta = axisPos(dragAxis) - anchorPos
        // Never let the rail — and therefore the content on its far side — cross the very
        // top edge of the page stack (Infinite Canvas stays unbounded, as does every column).
        let dragLimit = dragAxis == .row ? insertSpaceTopLimitCanvasY : nil
        if let limit = dragLimit {
            delta = max(delta, limit - startLinePos)
        }
        // The rail follows the finger; it marks the near edge of the content it pushes.
        guard insertSpaceLinePos != (startLinePos + delta) else { return }
        insertSpaceLinePos = startLinePos + delta

        if abs(delta) >= 0.5 {
            if !insertSpaceDidPushUndo {
                insertSpaceDidPushUndo = true
                pushUndoSnapshot()
                insertSpaceUndoMarker = undoStack.count - 1
            }
            insertSpaceDidMutate = true
            // Non-ink elements preview into the pane-local staged document and ink offsets
            // via Metal; both commit cleanly to `document` once on release.
            let preview = insertSpaceAppliedDocument(
                base: base,
                axis: dragAxis,
                linePos: startLinePos,
                delta: delta,
                includeStrokes: false
            )
            if insertSpaceObjectIDs?.isEmpty != true || preview.pages.count != base.pages.count {
                stagedLiveDocument = preview
            } else if stagedLiveDocument != nil {
                stagedLiveDocument = nil
            }
            insertSpaceLiveStrokeDelta = dragAxis.translation(delta: delta)
        } else if insertSpaceDidPushUndo {
            // Dragged back to the exact origin: return to the clean pre-drag base.
            insertSpaceDidMutate = false
            stagedLiveDocument = nil
            insertSpaceLiveStrokeDelta = .zero
        }
    }

    func handleInsertSpaceDragEnded() {
        let wasDragging = insertSpaceIsDragging
        let didMutate = insertSpaceDidMutate
        let didPush = insertSpaceDidPushUndo
        let undoMarker = insertSpaceUndoMarker
        let dragAxis = insertSpaceDragAxis ?? insertSpaceAxis
        let startLinePos = insertSpaceDragStartLinePos
        let liveDelta = insertSpaceLiveStrokeDelta ?? .zero
        let delta = dragAxis == .row ? liveDelta.y : liveDelta.x
        let base = insertSpaceDragBaseDocument
        defer { resetInsertSpaceGestureState() }
        guard wasDragging else { return }
        guard didMutate else {
            // Nothing actually moved — discard exactly the entry this drag pushed, and never a
            // newer one that may have landed on top of it in the meantime.
            if didPush, let undoMarker, undoStack.count == undoMarker + 1 {
                undoStack.removeLast()
                syncSessionUndoToCommandBus()
            }
            return
        }
        // Re-apply from the pristine base with the ink included and any needed pages
        // grown, so the committed document matches exactly what the drag previewed.
        if let base {
            var updated = insertSpaceAppliedDocument(
                base: base,
                axis: dragAxis,
                linePos: startLinePos ?? 0,
                delta: delta,
                includeStrokes: true
            )
            updated.modifiedAt = Date()
            spatialIndex.rebuild(from: updated.strokes)
            document = updated
            onSaveDocument(updated)
            ocrIndexer.syncImagesImmediately(document: updated)
        }
    }

    /// Rolls back an in-flight Insert Space drag (tool switch, gesture cancellation,
    /// view teardown) so the document and its undo history stay exactly as before.
    func handleInsertSpaceGestureCancelled() {
        guard insertSpaceIsDragging else { return }
        let didPushDuringDrag = insertSpaceDidPushUndo
        let undoMarker = insertSpaceUndoMarker
        if didPushDuringDrag {
            if let base = insertSpaceDragBaseDocument {
                document = base
                spatialIndex.rebuild(from: document.strokes)
                onSaveDocument(document)
            }
            // Remove only the snapshot this drag pushed (see `insertSpaceUndoMarker`).
            if let undoMarker, undoStack.count == undoMarker + 1 {
                undoStack.removeLast()
                syncSessionUndoToCommandBus()
            }
        }
        resetInsertSpaceGestureState()
    }

    func resetInsertSpaceGestureState() {
        insertSpaceIsDragging = false
        insertSpaceDragAxis = nil
        insertSpaceDragAnchorPos = nil
        insertSpaceDragStartLinePos = nil
        insertSpaceDragBaseDocument = nil
        railContentBottom = nil
        railSourceRects = [:]
        stagedLiveDocument = nil
        insertSpaceShiftedStrokeIDs = nil
        insertSpaceObjectIDs = nil
        insertSpaceLiveStrokeDelta = nil
        insertSpaceDidPushUndo = false
        insertSpaceDidMutate = false
        insertSpaceUndoMarker = nil
    }

    func tapeBounds(_ tape: TapeStrip) -> RectD {
        let pts = tape.pathPoints
        let xs = pts.map { $0.x }
        let ys = pts.map { $0.y }
        let minX = xs.min() ?? tape.start.x
        let maxX = xs.max() ?? tape.end.x
        let minY = ys.min() ?? tape.start.y
        let maxY = ys.max() ?? tape.end.y
        return RectD(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }


    var effectiveAlignmentSelectionSets: CanvasSelectionSets {
        let lasso = currentLassoSelectionSets
        if !lasso.isEmpty { return lasso }
        var single = CanvasSelectionSets()
        if let id = selectedShapeID { single.shapes.insert(id) }
        else if let id = selectedTextBoxID { single.textBoxes.insert(id) }
        else if let id = selectedImageID { single.images.insert(id) }
        else if let id = selectedStickerID { single.stickers.insert(id) }
        else if let id = selectedMediaEmbedID { single.mediaEmbeds.insert(id) }
        else if let id = selectedTableID { single.tables.insert(id) }
        else if document.layoutMode == .whiteboard, let id = selectedWhiteboardPDFPageID {
            single.whiteboardPDFPages.insert(id)
        }
        return single
    }

    var lassoSelectionElementCount: Int {
        CanvasSelectionTransforms.alignmentUnitCount(in: document, selection: effectiveAlignmentSelectionSets)
    }

    /// Runs an Alignment tool command against the current lasso or single tap-selected element.
    func applySelectionAlignment(_ command: SelectionAlignmentCommand, spacing: Double? = nil) {
        let selection = effectiveAlignmentSelectionSets
        guard !selection.isEmpty else { return }
        if command.needsPageAnchor && document.layoutMode == .whiteboard { return }
        let unitCount = CanvasSelectionTransforms.alignmentUnitCount(in: document, selection: selection)
        if command.needsMultipleElements && unitCount < 2 { return }

        var chosenKeyID: UUID? = nil
        if command.needsKeyObject {
            guard let explicitKey = alignmentKeyObjectID,
                  CanvasSelectionTransforms.rectForSelectedElement(id: explicitKey, in: document, selection: selection) != nil else {
                onShowToast("Tap one of the selected objects first to set it as Key Object")
                return
            }
            chosenKeyID = explicitKey
        }

        pushUndoSnapshot()
        lassoCommittedShapeOverrides.removeAll()
        committedStickerOverrides.removeAll()
        committedTextBoxOverrides.removeAll()
        committedImageOverrides.removeAll()
        committedTableOverrides.removeAll()
        committedWhiteboardPDFOverrides.removeAll()
        committedMediaOverrides.removeAll()
        committedLassoBoundsOverride = nil
        liveShapeTransform = nil
        liveArrowTransform = nil
        liveOrthogonalRoute = nil
        liveStickerTransform = nil
        stickerRotateStartAngle = nil
        liveWhiteboardPDFRect = nil
        pdfRotateStartAngle = nil
        liveMediaTransform = nil
        mediaRotateStartAngle = nil
        liveImageTransform = nil
        imageRotateStartAngle = nil
        liveTextBoxTransform = nil
        lassoDragTranslationCanvas = .zero

        var doc = document
        let targetPageIndex: Int = {
            if let b = CanvasSelectionTransforms.selectionBounds(of: doc, selection: selection) {
                return pageIndex(at: Vec2(b.midX, b.midY))
            }
            return currentPageIndex
        }()
        let pageRect = document.layoutMode == .whiteboard ? nil : pageBoundsRect(forPageIndex: targetPageIndex)
        let applied = CanvasSelectionTransforms.align(
            command,
            to: &doc,
            selection: selection,
            pageRect: pageRect,
            keyObjectID: chosenKeyID,
            fixedSpacing: spacing,
            pageIndexForPoint: { pageIndex(at: $0) }
        )
        guard applied else { return }

        // Sticker mini-canvas auto-attach: aligning elements onto a Notes/Tape sticker (or off it)
        // should update `parentStickerID` so they travel with the sticker afterwards.
        let selectionStickerIDs = selection.stickers
        for i in doc.strokes.indices where selection.strokes.contains(doc.strokes[i].id) {
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &doc.strokes[i],
                in: doc.stickers,
                inkZOrder: doc.inkZOrder,
                layoutMode: doc.layoutMode,
                excluding: selectionStickerIDs
            )
        }
        for i in doc.shapes.indices where selection.shapes.contains(doc.shapes[i].id) && !doc.shapes[i].isLocked {
            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                &doc.shapes[i],
                in: doc.stickers,
                layoutMode: doc.layoutMode,
                excluding: selectionStickerIDs
            )
        }
        for i in doc.textBoxes.indices where selection.textBoxes.contains(doc.textBoxes[i].id) && !doc.textBoxes[i].isLocked {
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &doc.textBoxes[i],
                in: doc.stickers,
                inkZOrder: doc.inkZOrder,
                layoutMode: doc.layoutMode,
                excluding: selectionStickerIDs
            )
        }

        document = doc
        spatialIndex.rebuild(from: document.strokes)
        canvasStructureNonce += 1
        if !currentLassoSelectionSets.isEmpty {
            recomputeLassoSelectionBounds()
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    var shouldShowNewNoteQuickBar: Bool {
        !hideNewNoteQuickBar &&
        document.layoutMode != .whiteboard &&
        document.layoutMode != .textDocument &&
        document.strokes.isEmpty &&
        document.shapes.isEmpty &&
        document.textBoxes.isEmpty &&
        document.tables.isEmpty &&
        document.mindMaps.isEmpty &&
        document.tapes.isEmpty &&
        document.pages.allSatisfy { $0.pdfAssetFilename == nil }
    }

    /// Matching `New Note.mp4`: generously sized bottom quick setup bar inside freshly opened blank notes.
    var newNoteQuickBar: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                quickSetupChoices.fixedSize()
                ScrollView(.horizontal, showsIndicators: false) { quickSetupChoices.fixedSize() }
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                withAnimation { hideNewNoteQuickBar = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .padding(.bottom, 8)
    }

    private var quickSetupChoices: some View {
        HStack(spacing: 16) {
            quickSetupChip("Text", icon: "doc.text") {
                document.layoutMode = .textDocument
                document.paperPattern = .blank
                onSaveDocument(document)
            }
            quickSetupChip("Whiteboard", icon: "scribble.variable") {
                document.layoutMode = .whiteboard
                document.paperSize = .whiteboard
                document.paperPattern = .dotsMedium
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Rule", icon: "line.3.horizontal") {
                document.layoutMode = .seamless
                document.paperSize = .letter
                document.paperPattern = .linesCollege
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Grid", icon: "grid") {
                document.layoutMode = .seamless
                document.paperSize = .letter
                document.paperPattern = .gridEngineering
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Dot", icon: "circle.grid.3x3") {
                document.layoutMode = .seamless
                document.paperSize = .letter
                document.paperPattern = .dotsMedium
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Import PDF", icon: "square.and.arrow.down") {
                onOpenPDFImport()
            }
            quickSetupChip("Templates", icon: "doc.richtext") {
                onOpenTemplates()
            }
        }
    }

    func quickSetupChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(VeritasFloatingPillMetrics.iconFont)
                Text(title)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(palette.pillIcon)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }


    func shapeSelectedActionPill(shapeID: UUID) -> some View {
        let currentIdx = document.shapes.firstIndex(where: { $0.id == shapeID })
        let shape = currentIdx.map { document.shapes[$0] }
        let kindSymbol: String = {
            switch shape?.kind ?? .rectangle {
            case .circle: return "circle"
            case .triangle: return "triangle"
            case .star: return "star"
            case .diamond: return "diamond"
            case .cloud: return "cloud"
            case .speechBubble: return "bubble.left"
            case .hexagon: return "hexagon"
            case .connector: return "line.diagonal"
            case .arrow: return "arrow.up.right"
            case .orthogonalArrow: return "arrow.turn.down.right"
            case .rectangle: return "square"
            }
        }()
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            // 1. Shape Switcher + Polygon Sides (5 / 6 / 7 / 8)
            Menu {
                Button("Circle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .circle, sides: nil, cornerRadius: 0) } }
                Button("Rectangle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .rectangle, sides: nil, cornerRadius: 0) } }
                Button("Rounded Rectangle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .rectangle, sides: nil, cornerRadius: 16) } }
                Button("Cloud") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .cloud, sides: nil, cornerRadius: 0) } }
                Button("Speech Bubble") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .speechBubble, sides: nil, cornerRadius: 0) } }
                Button("Triangle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .triangle, sides: nil, cornerRadius: 0) } }
                Button("Diamond") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .diamond, sides: nil, cornerRadius: 0) } }
                Button("Star") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .star, sides: nil, cornerRadius: 0) } }
                Button("Elbow Arrow") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .orthogonalArrow, sides: nil, cornerRadius: OrthogonalConnectorRouter.defaultCornerRadius) } }
                Divider()
                Menu("Polygon Sides") {
                    ForEach([5, 6, 7, 8], id: \.self) { sides in
                        Button("\(sides) Sides") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .hexagon, sides: sides, cornerRadius: 0) } }
                    }
                }
            } label: {
                Image(systemName: kindSymbol)
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }

            // 2. Fill Color Swatch Grid + Custom + No Fill (visual swatches instead of hex strings!)
            Button {
                showShapeActionFillPopover.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(shape?.fillColor.map { Color(rgba: $0) } ?? Color.clear)
                        .frame(width: 20, height: 20)
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1.5))
                    if shape?.fillColor == nil {
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 18, height: 1.6)
                            .rotationEffect(.degrees(-45))
                    }
                }
                .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showShapeActionFillPopover) {
                shapeFillPopoverEditor(shapeID: shapeID)
            }

            // 3. Stroke Width Slider + Dash + Color Swatches Popover (slider instead of pt dropdown!)
            Button {
                if let shape {
                    actionShapeStrokeOpacity = max(0.05, shape.strokeColor.a)
                    actionCustomStrokeColor = Color(rgba: ColorRGBA(r: shape.strokeColor.r, g: shape.strokeColor.g, b: shape.strokeColor.b, a: 1.0))
                }
                showShapeActionStrokePopover.toggle()
            } label: {
                let sw = shape?.strokeWidth ?? 0
                let sc = shape?.strokeColor ?? .black
                let dispCol = shape?.displayStrokeColor(
                    isDarkPaper: isPageBackgroundDark(atPageIndex: shape?.pageIndex ?? currentPageIndex),
                    contentMatchesTheme: settings.contentMatchesTheme
                ) ?? sc
                Circle()
                    .stroke(sw > 0 ? Color(rgba: dispCol) : Color.red, lineWidth: 2.4)
                    .frame(width: 20, height: 20)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showShapeActionStrokePopover) {
                shapeStrokePopoverEditor(shapeID: shapeID)
            }

            // 4. Edit Text inside Shape (complete shapes only)
            if let shape, shape.canHoldShapeLabelText {
                Button {
                    editingShapeLabelID = shape.id
                } label: {
                    Image(systemName: "textformat.abc")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // 5. Duplicate Shape
            Button {
                if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                    duplicateShape(at: i)
                }
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let shape, !shape.isConnectorLike {
                Button {
                    convertShapesToMindMap(rootShapeID: shapeID, explicitShapeIDs: nil)
                } label: {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.accentBlue)
                        .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Turn connected shapes into Mind Map")
            }

            // 6. More (Mirror H/V, Lock, Layer Order)
            Menu {
                Button("Mirror Horizontal") {
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    pushUndoSnapshot()
                    if let verts = document.shapes[i].customVertices {
                        document.shapes[i].customVertices = verts.map { Vec2(1.0 - $0.x, $0.y) }
                    }
                    if let holes = document.shapes[i].customHoles {
                        document.shapes[i].customHoles = holes.map { $0.map { Vec2(1.0 - $0.x, $0.y) } }
                    }
                    document.shapes[i].rotation = -document.shapes[i].rotation
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Button("Mirror Vertical") {
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    pushUndoSnapshot()
                    if let verts = document.shapes[i].customVertices {
                        document.shapes[i].customVertices = verts.map { Vec2($0.x, 1.0 - $0.y) }
                    }
                    if let holes = document.shapes[i].customHoles {
                        document.shapes[i].customHoles = holes.map { $0.map { Vec2($0.x, 1.0 - $0.y) } }
                    }
                    document.shapes[i].rotation = .pi - document.shapes[i].rotation
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                if shape?.controlPoint != nil {
                    Button("Straighten Curve") {
                        guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                        pushUndoSnapshot()
                        document.shapes[i].controlPoint = nil
                        liveArrowTransform = nil
                        liveOrthogonalRoute = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
                    Divider()
                }
                if shape?.startAttachment != nil || shape?.endAttachment != nil {
                    Button("Detach Connector Links") {
                        guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                        pushUndoSnapshot()
                        document.shapes[i].startAttachment = nil
                        document.shapes[i].endAttachment = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        onShowToast("Detached connector links")
                    }
                    Divider()
                }
                if shape?.parentStickerID != nil {
                    Button("Detach from Sticker") {
                        guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                        pushUndoSnapshot()
                        document.shapes[i].parentStickerID = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        onShowToast("Detached shape from sticker")
                    }
                }
                Button((shape?.isLocked ?? false) ? "Unlock Shape" : "Lock Shape") {
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    pushUndoSnapshot()
                    document.shapes[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedShapeIDs: [shapeID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }

            if let shape {
                Menu {
                    if isSplitOpen {
                        Button {
                            pullExcerptToOppositePane(
                                kind: .visualSnapshot,
                                explicitRect: shape.rect,
                                explicitPageIndex: shape.pageIndex
                            )
                        } label: {
                            Label("Send Visual Excerpt to Split →", systemImage: "photo.badge.arrow.down")
                        }
                        if let rawLabel = shape.labelText,
                           !rawLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                pullExcerptToOppositePane(
                                    kind: .extractedText,
                                    explicitRect: shape.rect,
                                    explicitPageIndex: shape.pageIndex,
                                    explicitText: rawLabel
                                )
                            } label: {
                                Label("Send Text Excerpt to Split →", systemImage: "text.quote")
                            }
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheet(
                                kind: .visualSnapshot,
                                explicitRect: shape.rect,
                                explicitPageIndex: shape.pageIndex
                            )
                        } label: {
                            Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        copyExcerptToClipboard(
                            kind: .visualSnapshot,
                            explicitRect: shape.rect,
                            explicitPageIndex: shape.pageIndex
                        )
                    } label: {
                        Label("Copy Visual Excerpt", systemImage: "camera.viewfinder")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }

            // 7. Delete Shape
            Button(role: .destructive) {
                pushUndoSnapshot()
                document.shapes.removeAll { $0.id == shapeID }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                selectedShapeID = nil
                editingShapeLabelID = nil
                liveShapeTransform = nil
                liveArrowTransform = nil
            liveOrthogonalRoute = nil
                arrowDragStart = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: "trash")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .foregroundStyle(.red)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 8. Done
            Button {
                selectedShapeID = nil
                editingShapeLabelID = nil
                liveShapeTransform = nil
                liveArrowTransform = nil
            liveOrthogonalRoute = nil
                arrowDragStart = nil
                onSaveDocument(document)
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: VeritasFloatingPillMetrics.iconSize, weight: .bold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.pillIcon)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 10)
        .padding(.bottom, 6)
    }

    func shapeFillPopoverEditor(shapeID: UUID) -> some View {
        let currentFill = document.shapes.first(where: { $0.id == shapeID })?.fillColor
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Shape Fill")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showShapeActionFillPopover = false }
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = currentFill.map {
                        abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                    } ?? false
                    Button {
                        if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                            pushUndoSnapshot()
                            document.shapes[i].fillColor = ColorRGBA(r: col.r, g: col.g, b: col.b, a: actionShapeFillOpacity)
                            document.shapes[i].authoredPaperDark = document.paperColor.isDarkPaper
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fill Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round((currentFill?.a ?? actionShapeFillOpacity) * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { currentFill?.a ?? actionShapeFillOpacity },
                        set: { newAlpha in
                            let clamped = max(0.05, min(1.0, newAlpha))
                            actionShapeFillOpacity = clamped
                            guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                            let base = document.shapes[i].fillColor ?? document.shapes[i].strokeColor
                            document.shapes[i].fillColor = ColorRGBA(r: base.r, g: base.g, b: base.b, a: clamped)
                            document.modifiedAt = Date()
                        }
                    ),
                    in: 0.05...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            if !hasPushedShapeFillUndo {
                                pushUndoSnapshot()
                                hasPushedShapeFillUndo = true
                            }
                        } else {
                            hasPushedShapeFillUndo = false
                            onSaveDocument(document)
                        }
                    }
                )
            }

            ColorPicker("Custom Fill", selection: $actionCustomFillColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: actionCustomFillColor) { _, picked in
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    pushUndoSnapshot()
                    document.shapes[i].fillColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: actionShapeFillOpacity)
                    document.shapes[i].authoredPaperDark = document.paperColor.isDarkPaper
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }

            Button {
                if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                    pushUndoSnapshot()
                    document.shapes[i].fillColor = nil
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                showShapeActionFillPopover = false
            } label: {
                Text("No Fill")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 248)
        .onAppear {
            hasPushedShapeFillUndo = false
            if let fill = document.shapes.first(where: { $0.id == shapeID })?.fillColor {
                actionShapeFillOpacity = max(0.05, min(1.0, fill.a))
                actionCustomFillColor = Color(rgba: ColorRGBA(r: fill.r, g: fill.g, b: fill.b, a: 1.0))
            } else {
                actionShapeFillOpacity = 1.0
            }
        }
    }

    func shapeStrokePopoverEditor(shapeID: UUID) -> some View {
        let idx = document.shapes.firstIndex(where: { $0.id == shapeID })
        let currentDash = idx.map { document.shapes[$0].dashPattern } ?? .solid
        let currentWidth = idx.map { document.shapes[$0].strokeWidth } ?? 0.0
        let currentStrokeColor = idx.map { document.shapes[$0].strokeColor } ?? .black
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Stroke Width")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: {
                            guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return 3.1875 }
                            return document.shapes[i].strokeWidth
                        },
                        set: { newW in
                            if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                                if !hasPushedShapeStrokeUndo {
                                    pushUndoSnapshot()
                                    hasPushedShapeStrokeUndo = true
                                }
                                document.shapes[i].strokeWidth = newW
                            }
                        }
                    ),
                    in: 1.0...20.0,
                    onEditingChanged: { editing in
                        if !editing {
                            hasPushedShapeStrokeUndo = false
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                Text("\(Int((idx.map { document.shapes[$0].strokeWidth } ?? 3.1875).rounded()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Solid") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeStroke(at: i, dash: .solid) } }
                    .font(.caption.weight(currentDash == .solid ? .bold : .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("Dashed") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeStroke(at: i, dash: .dashed) } }
                    .font(.caption.weight(currentDash == .dashed ? .bold : .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("Dotted") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeStroke(at: i, dash: .dotted) } }
                    .font(.caption.weight(currentDash == .dotted ? .bold : .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = currentWidth > 0 && abs(currentStrokeColor.r - col.r) < 0.04 && abs(currentStrokeColor.g - col.g) < 0.04 && abs(currentStrokeColor.b - col.b) < 0.04
                    Button {
                        if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                            updateShapeStroke(at: i, color: col.withAlpha(actionShapeStrokeOpacity))
                        }
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Stroke Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round(currentStrokeColor.a * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: $actionShapeStrokeOpacity,
                    in: 0.05...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            if !hasPushedShapeStrokeOpacityUndo {
                                pushUndoSnapshot()
                                hasPushedShapeStrokeOpacityUndo = true
                            }
                        } else {
                            hasPushedShapeStrokeOpacityUndo = false
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                .onChange(of: actionShapeStrokeOpacity) { _, newAlpha in
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    if !hasPushedShapeStrokeOpacityUndo {
                        pushUndoSnapshot()
                        hasPushedShapeStrokeOpacityUndo = true
                    }
                    document.shapes[i].strokeColor = document.shapes[i].strokeColor.withAlpha(newAlpha)
                }
            }

            ColorPicker("Custom Stroke", selection: $actionCustomStrokeColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: actionCustomStrokeColor) { _, picked in
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    updateShapeStroke(at: i, color: ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: actionShapeStrokeOpacity))
                }

            Button {
                if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                    updateShapeStroke(at: i, width: 0)
                }
                showShapeActionStrokePopover = false
            } label: {
                Text("No Stroke")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 248)
        .onAppear {
            hasPushedShapeStrokeUndo = false
            hasPushedShapeStrokeOpacityUndo = false
        }
        .onDisappear {
            hasPushedShapeStrokeUndo = false
            hasPushedShapeStrokeOpacityUndo = false
        }
    }

    func updateShapeKind(at idx: Int, kind: GeometricShapeKind, sides: Int?, cornerRadius: Double) {
        guard document.shapes.indices.contains(idx) else { return }
        pushUndoSnapshot()
        document.shapes[idx].kind = kind
        document.shapes[idx].customVertices = nil
        document.shapes[idx].customHoles = nil
        document.shapes[idx].isOpenOutline = nil
        document.shapes[idx].isPartiallyErased = nil
        document.shapes[idx].polygonSides = sides
        document.shapes[idx].cornerRadius = (kind == .orthogonalArrow && cornerRadius <= 0)
            ? OrthogonalConnectorRouter.defaultCornerRadius
            : cornerRadius
        if kind == .orthogonalArrow {
            if document.shapes[idx].lineStart == nil || document.shapes[idx].lineEnd == nil {
                let r = document.shapes[idx].rect
                document.shapes[idx].lineStart = Vec2(r.minX, r.minY)
                document.shapes[idx].lineEnd = Vec2(r.maxX, r.maxY)
            }
        } else {
            document.shapes[idx].orthogonalWaypoints = nil
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func updateShapeStroke(at idx: Int, color: ColorRGBA? = nil, width: Double? = nil, dash: InkDashPattern? = nil) {
        guard document.shapes.indices.contains(idx) else { return }
        pushUndoSnapshot()
        if let color {
            document.shapes[idx].strokeColor = color
            document.shapes[idx].authoredPaperDark = document.paperColor.isDarkPaper
            if document.shapes[idx].strokeWidth <= 0 { document.shapes[idx].strokeWidth = 3.1875 }
        }
        if let width { document.shapes[idx].strokeWidth = width }
        if let dash { document.shapes[idx].dashPattern = dash }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func duplicateShape(at idx: Int) {
        guard document.shapes.indices.contains(idx) else { return }
        pushUndoSnapshot()
        var copy = document.shapes[idx]
        copy.id = UUID()
        copy.startAttachment = nil
        copy.endAttachment = nil
        copy.rect.x += 28
        copy.rect.y += 28
        if let ls = copy.lineStart, let le = copy.lineEnd {
            let off = Vec2(28, 28)
            copy.lineStart = ls + off
            copy.lineEnd = le + off
        }
        if let cp = copy.controlPoint {
            copy.controlPoint = cp + Vec2(28, 28)
        }
        if let way = copy.orthogonalWaypoints {
            copy.orthogonalWaypoints = way.map { $0 + Vec2(28, 28) }
        }
        copy.isLocked = false
        document.shapes.append(copy)
        selectedShapeID = copy.id
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    /// Floating Text Box Capsule Menu — strictly UUID-safe (zero index-out-of-range crashes!)
    func textBoxSelectedActionPill(boxID: UUID) -> some View {
        let currentBox = document.textBoxes.first(where: { $0.id == boxID })
        let hasWideFlow = (currentBox?.rect.width ?? 0) > 340
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            // 1. Style / Edit Formatting
            Button {
                if let currentBox { editingTextBoxID = currentBox.id }
            } label: {
                Image(systemName: "textformat")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 2. Duplicate
            Button {
                guard let currentBox else { return }
                pushUndoSnapshot()
                var copy = currentBox
                copy.id = UUID()
                copy.rect.x += 24
                copy.rect.y += 24
                copy.isLocked = false
                document.textBoxes.append(copy)
                selectedTextBoxID = copy.id
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 3. Cut
            Button {
                guard let currentBox else { return }
                copiedTextBoxPayload = currentBox
                UIPasteboard.general.string = currentBox.text
                pushUndoSnapshot()
                document.textBoxes.removeAll { $0.id == boxID }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                selectedTextBoxID = nil
                editingTextBoxID = nil
                pendingTextBoxWordSelect = nil
                highlightedHitRect = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
                onShowToast("Cut text box (1-finger tap anywhere to Paste)")
            } label: {
                Image(systemName: "scissors")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 4. Copy
            Button {
                guard let currentBox else { return }
                copiedTextBoxPayload = currentBox
                UIPasteboard.general.string = currentBox.text
                onShowToast("Copied text box")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 5. Paste
            if copiedTextBoxPayload != nil {
                Button {
                    guard var pasted = copiedTextBoxPayload else { return }
                    pushUndoSnapshot()
                    pasted.id = UUID()
                    pasted.rect.x = (currentBox?.rect.x ?? 80) + 28
                    pasted.rect.y = (currentBox?.rect.maxY ?? 100) + 14
                    pasted.isLocked = false
                    document.textBoxes.append(pasted)
                    selectedTextBoxID = pasted.id
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // 6. More (Disable/Enable Text Wrap, Round Corners, Lock, Bring Front/Send Back)
            Menu {
                Button("Edit Text") {
                    editingTextBoxID = boxID
                }
                Button(hasWideFlow ? "Disable Text Wrap (Compact Card)" : "Enable Text Wrap (Full Width)") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    pushUndoSnapshot()
                    if hasWideFlow {
                        document.textBoxes[i].rect.width = max(180, min(260, document.textBoxes[i].rect.width * 0.52))
                    } else {
                        let pageW = document.layoutMode == .whiteboard
                            ? 760.0
                            : (document.pages.indices.contains(document.textBoxes[i].pageIndex) ? document.pages[document.textBoxes[i].pageIndex].width : 612.0)
                        let margin = document.narrowMargins ? 24.0 : 42.0
                        document.textBoxes[i].rect.width = document.layoutMode == .whiteboard ? 640.0 : max(240, pageW - document.textBoxes[i].rect.x - margin)
                    }
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Button((currentBox?.cornerRadius ?? 0) > 0.5 ? "Square Corners" : "Round Corners") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    pushUndoSnapshot()
                    document.textBoxes[i].cornerRadius = document.textBoxes[i].cornerRadius > 0.5 ? 0 : 12
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                if currentBox?.parentStickerID != nil {
                    Button("Detach from Sticker") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        pushUndoSnapshot()
                        document.textBoxes[i].parentStickerID = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        onShowToast("Detached text from sticker")
                    }
                }
                Button((currentBox?.isLocked ?? false) ? "Unlock Text Box" : "Lock Text Box") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    pushUndoSnapshot()
                    document.textBoxes[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedTextBoxIDs: [boxID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }

            if let currentBox {
                Menu {
                    if isSplitOpen {
                        Button {
                            pullExcerptToOppositePane(
                                kind: .extractedText,
                                explicitRect: currentBox.rect,
                                explicitPageIndex: currentBox.pageIndex,
                                explicitText: currentBox.text
                            )
                        } label: {
                            Label("Send Text Excerpt to Split →", systemImage: "text.quote")
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheet(
                                kind: .extractedText,
                                explicitRect: currentBox.rect,
                                explicitPageIndex: currentBox.pageIndex,
                                explicitText: currentBox.text
                            )
                        } label: {
                            Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        copyExcerptToClipboard(
                            kind: .extractedText,
                            explicitRect: currentBox.rect,
                            explicitPageIndex: currentBox.pageIndex,
                            explicitText: currentBox.text
                        )
                    } label: {
                        Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }

            // 7. Delete
            Button(role: .destructive) {
                pushUndoSnapshot()
                document.textBoxes.removeAll { $0.id == boxID }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                selectedTextBoxID = nil
                editingTextBoxID = nil
                pendingTextBoxWordSelect = nil
                highlightedHitRect = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: "trash")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .foregroundStyle(.red)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 8. Done
            Button {
                selectedTextBoxID = nil
                editingTextBoxID = nil
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: VeritasFloatingPillMetrics.iconSize, weight: .bold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.pillIcon)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 10)
        .padding(.bottom, 6)
    }

    func fullWidthTextFormattingBar(boxID: UUID) -> some View {
        let current = document.textBoxes.first(where: { $0.id == boxID })
        let currentFontSize = current?.fontSize ?? 14.0
        let currentFontFamily = current?.fontFamily ?? "Inter"
        let currentBold = current?.isBold ?? false
        let currentItalic = current?.isItalic ?? false
        let currentUnderline = current?.isUnderline ?? false
        let currentAlign = current?.textAlignmentRaw ?? 0
        let currentRTL = current?.isRTL ?? false
        let currentColor = current?.color ?? canonicalDefaultInkForCurrentTheme()
        let pageForBox = current?.pageIndex ?? currentPageIndex
        let isDarkBoxPage = isPageBackgroundDark(atPageIndex: pageForBox)
        let displayCol = current?.displayColor(isDarkPaper: isDarkBoxPage, contentMatchesTheme: settings.contentMatchesTheme)
            ?? currentColor.resolvedForPaper(isDarkPaper: isDarkBoxPage, contentMatchesTheme: settings.contentMatchesTheme, authoredPaperDark: nil)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("Title (24pt Bold)") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = 24
                        document.textBoxes[i].isBold = true
                        onSaveDocument(document)
                    }
                    Button("Heading (18pt Bold)") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = 18
                        document.textBoxes[i].isBold = true
                        onSaveDocument(document)
                    }
                    Button("Body (14pt)") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = 14
                        document.textBoxes[i].isBold = false
                        onSaveDocument(document)
                    }
                } label: {
                    Text(currentFontSize >= 22 ? "Title" : (currentFontSize >= 17 ? "Heading" : "Body"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                // Searchable System Font Family Picker (all installed iPadOS fonts!)
                Button {
                    fontSearchQuery = ""
                    showTextFontPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(currentFontFamily)
                            .fixedSize()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.primaryText)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showTextFontPopover) {
                    fontPickerPopover(boxID: boxID, currentFontFamily: currentFontFamily)
                }

                HStack(spacing: 6) {
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = max(9, document.textBoxes[i].fontSize - 2)
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.body)
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text("\(Int(currentFontSize.rounded()))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(palette.primaryText)
                        .fixedSize()
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = min(72, document.textBoxes[i].fontSize + 2)
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.body)
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(minHeight: 38)
                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))

                // Visual 24-color swatch popover (replaces raw hex dropdown!)
                Button {
                    if let cur = document.textBoxes.first(where: { $0.id == boxID })?.color {
                        actionTextOpacity = max(0.05, cur.a)
                        actionCustomTextColor = Color(rgba: ColorRGBA(r: cur.r, g: cur.g, b: cur.b, a: 1.0))
                    }
                    showTextActionColorPopover.toggle()
                } label: {
                    Circle()
                        .fill(Color(rgba: displayCol))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1.5))
                        .frame(minWidth: 38, minHeight: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showTextActionColorPopover) {
                    textColorPopoverEditor(boxID: boxID)
                }

                Divider().frame(height: 20)

                Group {
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isBold.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text("B").font(.headline.bold())
                            .foregroundStyle(currentBold ? palette.accentBlue : palette.primaryText)
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isItalic.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text("I").font(.headline.italic())
                            .foregroundStyle(currentItalic ? palette.accentBlue : palette.primaryText)
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isUnderline.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text("U").font(.headline).underline()
                            .foregroundStyle(currentUnderline ? palette.accentBlue : palette.primaryText)
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 20)

                Group {
                    Button {
                        // Toggle a checklist prefix on the caret's line of the active text box.
                        textBoxListCommand = RichTextListCommand(kind: .checklist, boxID: boxID)
                    } label: {
                        Image(systemName: "checkmark.circle")
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        textBoxListCommand = RichTextListCommand(kind: .bullet, boxID: boxID)
                    } label: {
                        Image(systemName: "list.bullet")
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        textBoxListCommand = RichTextListCommand(kind: .numbered, boxID: boxID)
                    } label: {
                        Image(systemName: "list.number")
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].textAlignmentRaw = (document.textBoxes[i].textAlignmentRaw + 1) % 3
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: currentAlign == 1 ? "text.aligncenter" : (currentAlign == 2 ? "text.alignright" : "text.alignleft"))
                            .frame(minWidth: 38, minHeight: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isRTL.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text(currentRTL ? "RTL" : "LTR")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .frame(minWidth: 40, minHeight: 38)
                            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button("Done") {
                    editingTextBoxID = nil
                    pendingTextBoxWordSelect = nil
                    onSaveDocument(document)
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        }
        .background(palette.pillBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.pillBorder), alignment: .top)
    }

    func textColorPopoverEditor(boxID: UUID) -> some View {
        let curColor = document.textBoxes.first(where: { $0.id == boxID })?.color
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Text Color")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showTextActionColorPopover = false }
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = curColor.map {
                        abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                    } ?? false
                    Button {
                        if let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) {
                            pushUndoSnapshot()
                            document.textBoxes[i].color = col.withAlpha(actionTextOpacity)
                            document.textBoxes[i].authoredPaperDark = document.paperColor.isDarkPaper
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round((curColor?.a ?? actionTextOpacity) * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: $actionTextOpacity,
                    in: 0.05...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            if !hasPushedTextOpacityUndo {
                                pushUndoSnapshot()
                                hasPushedTextOpacityUndo = true
                            }
                        } else {
                            hasPushedTextOpacityUndo = false
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                .onChange(of: actionTextOpacity) { _, newAlpha in
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    if !hasPushedTextOpacityUndo {
                        pushUndoSnapshot()
                        hasPushedTextOpacityUndo = true
                    }
                    document.textBoxes[i].color = document.textBoxes[i].color.withAlpha(newAlpha)
                }
            }
            ColorPicker("Custom Color", selection: $actionCustomTextColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: actionCustomTextColor) { _, picked in
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    pushUndoSnapshot()
                    document.textBoxes[i].color = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: actionTextOpacity)
                    document.textBoxes[i].authoredPaperDark = document.paperColor.isDarkPaper
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
        }
        .padding(14)
        .frame(width: 248)
        .onAppear {
            hasPushedTextOpacityUndo = false
        }
        .onDisappear {
            hasPushedTextOpacityUndo = false
        }
    }

    func shapeTextFormattingBar(shapeID: UUID) -> some View {
        HStack(spacing: 14) {
            Text("Shape Text")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryText)
            Spacer()
            Button("Done") {
                editingShapeLabelID = nil
                onSaveDocument(document)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(palette.pillBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.pillBorder), alignment: .top)
    }

    var zoomPillControl: some View {
        HStack(spacing: 4) {
            Button {
                focusPane()
                zoomLocked.toggle()
            } label: {
                Image(systemName: zoomLocked ? "lock.fill" : "lock.open")
                    .foregroundStyle(zoomLocked ? palette.accentBlue : palette.pillIcon)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel(zoomLocked ? "Unlock zoom" : "Lock zoom")
            Button {
                applyZoomPreset(max(0.10, viewport.zoom - 0.25))
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 28, height: 28)
            }
            .disabled(zoomLocked)

            Menu {
                if document.layoutMode == .whiteboard {
                    Button {
                        jumpToWhiteboardOrigin()
                    } label: {
                        Label("Origin (Start)", systemImage: "scope")
                    }
                    Divider()
                }
                ForEach([0.10, 0.25, 0.50, 0.75, 1.0, 2.0, 3.0, 4.0, 5.0], id: \.self) { z in
                    Button("\(Int(z * 100))%") { applyZoomPreset(z) }.disabled(zoomLocked)
                }
            } label: {
                HStack(spacing: 3) {
                    Text("\(Int((viewport.zoom * 100).rounded()))%")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(palette.pillIcon)
                .padding(.horizontal, 6)
            }

            Button {
                applyZoomPreset(min(10.0, viewport.zoom + 0.25))
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 28, height: 28)
            }
            .disabled(zoomLocked)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }

    var audioBarPill: some View {
        HStack(spacing: 10) {
            if audioManager.records(in: assetDirectory) {
                VeritasRecordingLiveBadge(clock: audioManager.clock, formatSeconds: formatSeconds)
                Button("Stop") {
                    guard audioManager.records(in: assetDirectory) else { return }
                    if let newTrack = audioManager.stopRecording() {
                        pushUndoSnapshot()
                        document.audioTracks.append(newTrack)
                        onSaveDocument(document)
                        onShowToast("Audio saved (\(Int(newTrack.durationSeconds))s)")
                    }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.mini)
            } else if let firstTrack = document.audioTracks.first {
                let ownsPlayer = audioManager.ownsPlayback(document.id)
                let playing = ownsPlayer && audioManager.isPlaying
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 8, height: 8)
                VeritasPlaybackLiveLabel(
                    clock: audioManager.clock,
                    isPlaying: playing, ownsPlayer: ownsPlayer,
                    fallbackDuration: firstTrack.durationSeconds,
                    trackCount: document.audioTracks.count,
                    primaryText: palette.primaryText,
                    formatSeconds: formatSeconds
                )

                if playing {
                    Button { if audioManager.ownsPlayback(document.id) { audioManager.skip(by: -15) } } label: {
                        Image(systemName: "gobackward.15").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    playFirstAudioTrack(seekTo: nil)
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if playing {
                    Button { if audioManager.ownsPlayback(document.id) { audioManager.skip(by: 15) } } label: {
                        Image(systemName: "goforward.15").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    guard audioManager.activeTrackURL == nil || audioManager.ownsPlayback(document.id) else { return }
                    audioManager.cyclePlaybackRate()
                } label: {
                    Text(String(format: "%.2gx", audioManager.playbackRate))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                .disabled(audioManager.activeTrackURL != nil && !ownsPlayer)
                Button("Tracks & Transcript") { onOpenAudioSheet() }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(firstTrack.filename)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
    }

    var hasLassoSelection: Bool {
        lassoPDFRegion != nil ||
        !lassoSelectedStrokeIDs.isEmpty ||
        !lassoSelectedShapeIDs.isEmpty ||
        !lassoSelectedTextBoxIDs.isEmpty ||
        !lassoSelectedImageIDs.isEmpty ||
        !lassoSelectedStickerIDs.isEmpty ||
        !lassoSelectedMediaIDs.isEmpty ||
        !lassoSelectedTapeIDs.isEmpty ||
        !lassoSelectedPDFPageIDs.isEmpty ||
        !lassoSelectedMindMapIDs.isEmpty ||
        !lassoSelectedPinIDs.isEmpty ||
        !lassoSelectedTableIDs.isEmpty
    }

    /// The single sticker that owns the entire lasso selection, or `nil`. The selection
    /// may also contain that sticker's attached ink/text/shapes (they travel with it),
    /// which still counts as a lone sticker. Used to show the sticker's own rotate/resize
    /// box and to hide the generic lasso rectangle, so the Lasso tool looks identical to
    /// tap-to-select for a lone sticker.
    var lassoSelectionSingleStickerID: UUID? {
        let sets = currentLassoSelectionSets
        guard sets.stickers.count == 1, let stickerID = sets.stickers.first else { return nil }
        guard sets.images.isEmpty,
              sets.mediaEmbeds.isEmpty,
              sets.tapes.isEmpty,
              sets.mindMaps.isEmpty,
              sets.pins.isEmpty,
              sets.tables.isEmpty,
              sets.whiteboardPDFPages.isEmpty else { return nil }
        // Only the sticker's own attached children may accompany it (they travel with it).
        let childStrokeIDs = Set(document.strokes.lazy.filter { $0.parentStickerID == stickerID }.map(\.id))
        let childShapeIDs = Set(document.shapes.lazy.filter { $0.parentStickerID == stickerID }.map(\.id))
        let childBoxIDs = Set(document.textBoxes.lazy.filter { $0.parentStickerID == stickerID }.map(\.id))
        guard sets.strokes.isSubset(of: childStrokeIDs),
              sets.shapes.isSubset(of: childShapeIDs),
              sets.textBoxes.isSubset(of: childBoxIDs) else { return nil }
        return stickerID
    }

    /// True when the lasso selection resolves to one lone sticker (with or without its
    /// attached children). That sticker already draws its own rotate/resize box, so the
    /// generic lasso rectangle is hidden to avoid a duplicate bounding box.
    var lassoSelectionIsSingleSticker: Bool {
        lassoSelectionSingleStickerID != nil
    }

    /// True when the lasso selection is exactly one media embed (article/video). The card
    /// draws its own border/resize handles, and its inline body must stay interactive
    /// (scroll/navigate/play), so the generic lasso rectangle (whose transparent drag
    /// layer would otherwise swallow touches) is hidden.
    var lassoSelectionIsSingleMediaEmbed: Bool {
        let sets = currentLassoSelectionSets
        return sets.count == 1 && sets.mediaEmbeds.count == 1
    }

    /// True when the lasso selection is exactly one arrow/line (a connector-like shape).
    /// Lines and arrows draw their own endpoint/midpoint handles, so the generic lasso
    /// bounding rectangle is suppressed for them.
    var lassoSelectionIsSingleConnector: Bool {
        let sets = currentLassoSelectionSets
        guard sets.count == 1, sets.shapes.count == 1, let id = sets.shapes.first else { return false }
        return document.shapes.first(where: { $0.id == id })?.isConnectorLike ?? false
    }

    /// Floating Lasso Capsule Menu with `+` / `−` selection modes
    var lassoActionPill: some View {
        let pillMaxWidth = max(220, containerSize.width - 28)
        return ViewThatFits(in: .horizontal) {
            lassoActionPillRow
                .fixedSize(horizontal: true, vertical: true)
                .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
                .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
                .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)

            ScrollView(.horizontal, showsIndicators: false) {
                lassoActionPillRow
                    .fixedSize(horizontal: true, vertical: true)
                    .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
                    .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
                    .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
            }
            .frame(maxWidth: pillMaxWidth)
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(palette.pillIcon)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .clipShape(Capsule())
        .shadow(radius: 10)
        .padding(.bottom, 6)
    }

    /// Per-type actions surfaced inside the unified lasso pill for a lone selected element, restoring
    /// parity with the former per-type pills (Edit Text / Edit Label / shape kind / Open / PDF
    /// Duplicate / Lock). Everything else (style, fill, layer order, delete, duplicate, excerpt,
    /// detach, mind-map convert) already lives in the shared lasso pill.
    func singleHasActions(_ kind: LassoSingleKind) -> Bool {
        switch kind {
        case .textBox, .shape, .media, .pdfPage, .sticker: return true
        default: return false
        }
    }

    @ViewBuilder
    func singleElementActionButtons(_ single: (kind: LassoSingleKind, id: UUID)) -> some View {
        switch single.kind {
        case .textBox:
            Button {
                focusPane()
                selectedShapeID = nil
                // Only drive the editor; leaving `selectedTextBoxID` nil keeps the unified lasso pill
                // (not the legacy text-box pill) as the one and only action bar.
                editingTextBoxID = single.id
            } label: {
                Label("Edit Text", systemImage: "textformat.abc")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
            }
            .buttonStyle(.plain)
            .help("Edit this text box")

            // The remaining text-box pill actions (text wrap, corners, detach, lock) folded in so a
            // tapped text box loses nothing versus the former per-type pill.
            Menu {
                Button(((document.textBoxes.first(where: { $0.id == single.id })?.rect.width ?? 0) > 340)
                       ? "Disable Text Wrap (Compact Card)"
                       : "Enable Text Wrap (Full Width)") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == single.id }) else { return }
                    pushUndoSnapshot()
                    if document.textBoxes[i].rect.width > 340 {
                        document.textBoxes[i].rect.width = max(180, min(260, document.textBoxes[i].rect.width * 0.52))
                    } else {
                        let pageW = document.layoutMode == .whiteboard
                            ? 760.0
                            : (document.pages.indices.contains(document.textBoxes[i].pageIndex) ? document.pages[document.textBoxes[i].pageIndex].width : 612.0)
                        let margin = document.narrowMargins ? 24.0 : 42.0
                        document.textBoxes[i].rect.width = document.layoutMode == .whiteboard ? 640.0 : max(240, pageW - document.textBoxes[i].rect.x - margin)
                    }
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Button(((document.textBoxes.first(where: { $0.id == single.id })?.cornerRadius ?? 0) > 0.5) ? "Square Corners" : "Round Corners") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == single.id }) else { return }
                    pushUndoSnapshot()
                    document.textBoxes[i].cornerRadius = document.textBoxes[i].cornerRadius > 0.5 ? 0 : 12
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                if document.textBoxes.first(where: { $0.id == single.id })?.parentStickerID != nil {
                    Button("Detach from Sticker") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == single.id }) else { return }
                        pushUndoSnapshot()
                        document.textBoxes[i].parentStickerID = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
                }
                Button(((document.textBoxes.first(where: { $0.id == single.id })?.isLocked ?? false) ? "Unlock Text Box" : "Lock Text Box")) {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == single.id }) else { return }
                    pushUndoSnapshot()
                    document.textBoxes[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("More text box actions")

        case .shape:
            Menu {
                Button("Circle") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .circle, sides: nil, cornerRadius: 0) } }
                Button("Rectangle") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .rectangle, sides: nil, cornerRadius: 0) } }
                Button("Rounded Rectangle") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .rectangle, sides: nil, cornerRadius: 16) } }
                Button("Triangle") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .triangle, sides: nil, cornerRadius: 0) } }
                Button("Diamond") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .diamond, sides: nil, cornerRadius: 0) } }
                Button("Star") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .star, sides: nil, cornerRadius: 0) } }
                Button("Elbow Arrow") { if let i = document.shapes.firstIndex(where: { $0.id == single.id }) { updateShapeKind(at: i, kind: .orthogonalArrow, sides: nil, cornerRadius: OrthogonalConnectorRouter.defaultCornerRadius) } }
            } label: {
                Image(systemName: "square.on.circle")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Change shape")

            if let currentShape = document.shapes.first(where: { $0.id == single.id }), currentShape.canHoldShapeLabelText {
                Button {
                    focusPane()
                    selectedTextBoxID = nil
                    // Drive the label editor without selecting the shape, so the lasso pill stays the only
                    // action bar before/during/after label editing.
                    editingShapeLabelID = single.id
                } label: {
                    Image(systemName: "textformat.abc")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Edit text inside shape")
            }

        case .media:
            if let current = document.mediaEmbeds.first(where: { $0.id == single.id }) {
                Button {
                    focusPane()
                    openMediaEmbed(current)
                } label: {
                    Label("Open", systemImage: "play.rectangle")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .buttonStyle(.plain)
            }

        case .pdfPage:
            Button {
                focusPane()
                guard let current = document.pages.first(where: { $0.id == single.id }) else { return }
                pushUndoSnapshot()
                var copy = current
                copy.id = UUID()
                copy.index = document.pages.count
                copy.originX = (current.originX ?? 0.0) + 28.0
                copy.originY = (current.originY ?? 0.0) + 28.0
                document.pages.append(copy)
                document.modifiedAt = Date()
                onSaveDocument(document)
                selectElementAsLasso(pdfPageID: copy.id)
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Duplicate PDF page")

        case .sticker:
            Button {
                focusPane()
                guard let i = document.stickers.firstIndex(where: { $0.id == single.id }) else { return }
                pushUndoSnapshot()
                document.stickers[i].isLocked.toggle()
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: (document.stickers.first(where: { $0.id == single.id })?.isLocked ?? false) ? "lock.open" : "lock")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Lock / unlock sticker")

        default:
            EmptyView()
        }
    }

    var lassoActionPillRow: some View {
        HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            // Single-element type actions: fold the few per-type pill actions (Edit Text / Edit Label
            // / shape kind / Open / PDF Duplicate / Lock) into the unified lasso pill so tap-to-select
            // loses nothing vs. the former per-type pills.
            if let single = singleSelectedElement, singleHasActions(single.kind) {
                singleElementActionButtons(single)
                Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)
            }

            // 1. Add (+) / Subtract (−) selection modes. These only make sense while the
            // Lasso tool is active; tap-to-select (any other tool) hides them so the pill
            // stays clean and identical no matter how the element was selected.
            if activeTool == .lasso {
                Button {
                    focusPane()
                    lassoCombineMode = (lassoCombineMode == .add) ? .replace : .add
                } label: {
                    Image(systemName: "plus.circle\(lassoCombineMode == .add ? ".fill" : "")")
                        .font(VeritasFloatingPillMetrics.iconFont)
                        .foregroundStyle(lassoCombineMode == .add ? .white : palette.accentBlue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(lassoCombineMode == .add ? palette.accentBlue : palette.cardBackground))
                }
                .buttonStyle(.plain)
                .help("Add next lasso to selection")

                Button {
                    focusPane()
                    lassoCombineMode = (lassoCombineMode == .subtract) ? .replace : .subtract
                } label: {
                    Image(systemName: "minus.circle\(lassoCombineMode == .subtract ? ".fill" : "")")
                        .font(VeritasFloatingPillMetrics.iconFont)
                        .foregroundStyle(lassoCombineMode == .subtract ? .white : .orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(lassoCombineMode == .subtract ? Color.orange : palette.cardBackground))
                }
                .buttonStyle(.plain)
                .help("Subtract next lasso from selection")
            }

            if lassoPDFRegion != nil || (lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10) {
                Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)

                Menu {
                    if isSplitOpen {
                        Button {
                            pullExcerptToOppositePane(kind: .visualSnapshot)
                        } label: {
                            Label("Send Visual Excerpt to Split →", systemImage: "photo.badge.arrow.down")
                        }
                        Button {
                            pullExcerptToOppositePane(kind: .extractedText)
                        } label: {
                            Label("Send Text Excerpt to Split →", systemImage: "text.quote")
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheet(kind: .visualSnapshot)
                        } label: {
                            Label("Send Visual Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                        Button {
                            openSendExcerptToPageSheet(kind: .extractedText)
                        } label: {
                            Label("Send Text Excerpt to Page…", systemImage: "doc.text")
                        }
                        Divider()
                    }
                    Button {
                        copyExcerptToClipboard(kind: .visualSnapshot)
                    } label: {
                        Label("Copy Visual Excerpt", systemImage: "camera.viewfinder")
                    }
                    Button {
                        copyExcerptToClipboard(kind: .extractedText)
                    } label: {
                        Label("Copy Text Excerpt", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Excerpt")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
                }
                .fixedSize(horizontal: true, vertical: true)
                .help("Pull or copy linked excerpt")
            }

            Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)

            // 2. Style Popover (24 Color Swatches + Stroke Width + Shape Fill + Tape Design)
            Button {
                if let firstStroke = document.strokes.first(where: { lassoSelectedStrokeIDs.contains($0.id) }) {
                    lassoStrokeWidthSlider = firstStroke.baseWidth
                    lassoStrokeOpacitySlider = max(0.05, firstStroke.color.a)
                } else if let firstShape = document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) }) {
                    lassoStrokeWidthSlider = max(1.0, firstShape.strokeWidth)
                    lassoStrokeOpacitySlider = max(0.05, firstShape.strokeColor.a)
                } else if let firstTape = document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) }) {
                    lassoStrokeOpacitySlider = max(0.05, firstTape.color.a)
                }
                if let firstShape = document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) }) {
                    if let fill = firstShape.fillColor {
                        lassoFillOpacity = max(0.05, fill.a)
                        lassoCustomFillColor = Color(rgba: ColorRGBA(r: fill.r, g: fill.g, b: fill.b, a: 1.0))
                    } else {
                        lassoFillOpacity = 1.0
                    }
                }
                if let firstTape = document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) }) {
                    lassoTapeWidthSlider = firstTape.thickness
                }
                showLassoStylePopover.toggle()
            } label: {
                Image(systemName: "paintbrush")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showLassoStylePopover) {
                lassoStylePopoverEditor
            }

            // 3. Duplicate
            Button { duplicateLassoSelection() } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 4. Cut
            Button { cutLassoSelection() } label: {
                Image(systemName: "scissors")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 5. Copy
            Button { copyLassoSelection() } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 6. Paste (if clipboard populated)
            if copiedLassoPayload != nil {
                Button { pasteLassoSelection() } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if lassoHasDetachableMiniCanvasItems {
                Button { detachLassoMiniCanvasItems() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.on.rectangle.slash")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Detach")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
                }
                .buttonStyle(.plain)
                .help("Ungroup / detach attached text and drawings from sticker")
            }

            let lassoConvertibleShapes = document.shapes.contains {
                lassoSelectedShapeIDs.contains($0.id) && !$0.isConnectorLike
            }
            if lassoConvertibleShapes {
                Button {
                    convertShapesToMindMap(rootShapeID: nil, explicitShapeIDs: Set(lassoSelectedShapeIDs))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Mind Map")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.accentBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBlue.opacity(0.12), in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
                }
                .buttonStyle(.plain)
                .help("Convert selected shapes into an editable Mind Map")
            }

            let lassoSelSets = currentLassoSelectionSets
            let canGroup = lassoSelSets.count >= 2 && !CanvasSelectionTransforms.allElementsInSelectionShareSingleGroup(in: document, selection: lassoSelSets)
            let canUngroup = !CanvasSelectionTransforms.distinctGroupIDs(in: document, selection: lassoSelSets).isEmpty
            if canGroup {
                Button { groupPrimaryLassoSelection() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.3.group")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Group")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.accentBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBlue.opacity(0.12), in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
                }
                .buttonStyle(.plain)
                .help("Group selected objects")
            }
            if canUngroup {
                Button { ungroupPrimaryLassoSelection() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.3.group.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Ungroup")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
                }
                .buttonStyle(.plain)
                .help("Ungroup selected group")
            }

            // 7. Rotate 90°
            Button { rotateLassoSelection(by: .pi * 0.5) } label: {
                Image(systemName: "rotate.right")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 8. More (Convert to Text, Mirror H/V, Rotate 45°, Layer Order)
            Menu {
                if !lassoSelectedStrokeIDs.isEmpty {
                    Button {
                        convertSelectedStrokesToText()
                    } label: {
                        Label("Convert to Text", systemImage: "textformat.abc")
                    }
                    Divider()
                }
                Button("Mirror Horizontal") { mirrorLassoSelection(horizontal: true) }
                Button("Mirror Vertical") { mirrorLassoSelection(horizontal: false) }
                Button("Rotate 45° Clockwise") { rotateLassoSelection(by: .pi * 0.25) }
                Divider()
                if currentLassoSelectionSets.count == 1,
                   let id = lassoSelectedImageIDs.first ?? lassoSelectedMediaIDs.first {
                    mediaLockAction(id)
                }
                Menu("Arrange Layer") {
                    layerOrderingMenuContent { action in
                        pushUndoSnapshot()
                        applyUnifiedLayerOrder(
                            selectedStrokeIDs: Set(lassoSelectedStrokeIDs),
                            selectedShapeIDs: Set(lassoSelectedShapeIDs),
                            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
                            selectedImageIDs: Set(lassoSelectedImageIDs),
                            selectedStickerIDs: Set(lassoSelectedStickerIDs),
                            selectedMediaIDs: Set(lassoSelectedMediaIDs),
                            action: action
                        )
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }

            // 9. Delete
            Button(role: .destructive) { deleteLassoSelection() } label: {
                Image(systemName: "trash")
                    .font(VeritasFloatingPillMetrics.iconFont)
                    .foregroundStyle(.red)
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 10. Deselect
            Button { clearLassoSelection() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: VeritasFloatingPillMetrics.iconSize, weight: .bold))
                    .frame(width: VeritasFloatingPillMetrics.minTap, height: VeritasFloatingPillMetrics.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    var lassoStylePopoverEditor: some View {
        let hasStrokesOrShapes = !lassoSelectedStrokeIDs.isEmpty || !lassoSelectedShapeIDs.isEmpty
        let hasShapes = !lassoSelectedShapeIDs.isEmpty
        let hasTapes = !lassoSelectedTapeIDs.isEmpty
        let activeInkColor = document.strokes.first(where: { lassoSelectedStrokeIDs.contains($0.id) })?.color
            ?? document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) })?.strokeColor
            ?? document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) })?.color
        let activeFill = document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) })?.fillColor
        let activeTape = document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) })

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Style Selection")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { showLassoStylePopover = false }
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                }

                if hasStrokesOrShapes {
                    HStack {
                        Text(hasShapes && lassoSelectedStrokeIDs.isEmpty ? "Stroke Width" : "Width")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(
                            value: $lassoStrokeWidthSlider,
                            in: 1.0...22.0,
                            onEditingChanged: { editing in
                                if editing {
                                    if !hasPushedLassoStyleUndo {
                                        pushUndoSnapshot()
                                        hasPushedLassoStyleUndo = true
                                    }
                                } else {
                                    hasPushedLassoStyleUndo = false
                                    resizeLassoSelectionWidth(lassoStrokeWidthSlider, commitSave: true)
                                }
                            }
                        )
                        .onChange(of: lassoStrokeWidthSlider) { _, newWidth in
                            if !hasPushedLassoStyleUndo {
                                pushUndoSnapshot()
                                hasPushedLassoStyleUndo = true
                            }
                            resizeLassoSelectionWidth(newWidth, commitSave: false)
                        }
                        Text("\(Int(lassoStrokeWidthSlider.rounded()))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(hasTapes && !hasStrokesOrShapes ? "Tape Color" : (hasShapes ? "Stroke / Ink Color" : "Color"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                        let col = ColorRGBA(hex: hex)
                        let isSel = activeInkColor.map {
                            abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                        } ?? false
                        Button {
                            recolorLassoSelection(col.withAlpha(lassoStrokeOpacitySlider))
                        } label: {
                            Circle()
                                .fill(Color(rgba: col))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(hasShapes ? "Stroke / Ink Opacity" : "Opacity")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int(round((activeInkColor?.a ?? lassoStrokeOpacitySlider) * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $lassoStrokeOpacitySlider,
                        in: 0.05...1.0,
                        onEditingChanged: { editing in
                            if editing {
                                if !hasPushedLassoOpacityUndo {
                                    pushUndoSnapshot()
                                    hasPushedLassoOpacityUndo = true
                                }
                            } else {
                                hasPushedLassoOpacityUndo = false
                                updateLassoStrokeOpacity(lassoStrokeOpacitySlider, commitSave: true)
                            }
                        }
                    )
                    .onChange(of: lassoStrokeOpacitySlider) { _, newAlpha in
                        if !hasPushedLassoOpacityUndo {
                            pushUndoSnapshot()
                            hasPushedLassoOpacityUndo = true
                        }
                        updateLassoStrokeOpacity(newAlpha, commitSave: false)
                    }
                }

                ColorPicker("Custom Color", selection: $lassoCustomColor, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: lassoCustomColor) { _, picked in
                        let ui = UIColor(picked)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                        recolorLassoSelection(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: lassoStrokeOpacitySlider))
                    }

                if hasShapes {
                    Divider()

                    HStack {
                        Text("Shape Fill")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("No Fill") {
                            recolorLassoShapeFill(nil)
                        }
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                        ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                            let col = ColorRGBA(hex: hex)
                            let isSel = activeFill.map {
                                abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                            } ?? false
                            Button {
                                recolorLassoShapeFill(ColorRGBA(r: col.r, g: col.g, b: col.b, a: lassoFillOpacity))
                            } label: {
                                Circle()
                                    .fill(Color(rgba: col))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Fill Opacity")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("\(Int(round((activeFill?.a ?? lassoFillOpacity) * 100)))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: $lassoFillOpacity,
                            in: 0.05...1.0,
                            onEditingChanged: { editing in
                                if editing {
                                    if !hasPushedLassoFillUndo {
                                        pushUndoSnapshot()
                                        hasPushedLassoFillUndo = true
                                    }
                                } else {
                                    hasPushedLassoFillUndo = false
                                    updateLassoShapeFillOpacity(lassoFillOpacity, commitSave: true)
                                }
                            }
                        )
                        .onChange(of: lassoFillOpacity) { _, newAlpha in
                            if !hasPushedLassoFillUndo {
                                pushUndoSnapshot()
                                hasPushedLassoFillUndo = true
                            }
                            updateLassoShapeFillOpacity(newAlpha, commitSave: false)
                        }
                    }

                    ColorPicker("Custom Fill", selection: $lassoCustomFillColor, supportsOpacity: false)
                        .font(.caption)
                        .onChange(of: lassoCustomFillColor) { _, picked in
                            let ui = UIColor(picked)
                            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                            recolorLassoShapeFill(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: lassoFillOpacity))
                        }
                }

                if hasTapes {
                    Divider()

                    Text("Tape Design")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .foregroundStyle(.secondary)

                    let previewColor = activeTape?.color ?? styleState.tapeColor
                    VStack(spacing: 6) {
                        ForEach(TapePatternStyle.allCases, id: \.self) { pat in
                            let isActivePat = activeTape?.pattern == pat
                            let tileImg = PaperCanvasUnderlayView.makeTapeTileImage(pattern: pat, baseColor: previewColor)
                            Button {
                                setLassoTapePattern(pat)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(uiImage: tileImg)
                                        .resizable(resizingMode: .tile)
                                        .frame(width: 58, height: 18)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.primary.opacity(0.25), lineWidth: 1))
                                    Text(tapePatternTitle(pat))
                                        .font(.caption.weight(isActivePat ? .bold : .medium))
                                        .foregroundStyle(palette.primaryText)
                                    Spacer()
                                    if isActivePat {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(palette.accentBlue)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8).fill(isActivePat ? palette.accentBlue.opacity(0.14) : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        Text("Tape Width")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(
                            value: $lassoTapeWidthSlider,
                            in: 4.0...60.0,
                            onEditingChanged: { editing in
                                if editing {
                                    if !hasPushedLassoTapeWidthUndo {
                                        pushUndoSnapshot()
                                        hasPushedLassoTapeWidthUndo = true
                                    }
                                } else {
                                    hasPushedLassoTapeWidthUndo = false
                                    resizeLassoTapeWidth(lassoTapeWidthSlider, commitSave: true)
                                }
                            }
                        )
                        .onChange(of: lassoTapeWidthSlider) { _, newThick in
                            if !hasPushedLassoTapeWidthUndo {
                                pushUndoSnapshot()
                                hasPushedLassoTapeWidthUndo = true
                            }
                            resizeLassoTapeWidth(newThick, commitSave: false)
                        }
                        Text("\(Int(lassoTapeWidthSlider.rounded()))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
        }
        .frame(width: 264)
        .frame(maxHeight: hasShapes || hasTapes ? 460 : 320)
        .onAppear {
            hasPushedLassoStyleUndo = false
            hasPushedLassoOpacityUndo = false
            hasPushedLassoFillUndo = false
            hasPushedLassoTapeWidthUndo = false
        }
        .onDisappear {
            hasPushedLassoStyleUndo = false
            hasPushedLassoOpacityUndo = false
            hasPushedLassoFillUndo = false
            hasPushedLassoTapeWidthUndo = false
        }
    }

    var inNoteSearchPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.secondaryText)
                TextField("Search handwriting, text boxes, or PDFs...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .foregroundStyle(palette.primaryText)
                    .task(id: searchQuery) {
                        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else {
                            searchHits = []
                            selectedSearchHitIndex = 0
                            highlightedHitRect = nil
                            isNoteOCRIndexing = false
                            return
                        }
                        isNoteOCRIndexing = ocrIndexer.hasPendingIndexing(for: document.id)
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        guard !Task.isCancelled else { return }
                        let noteID = document.id
                        let indexer = ocrIndexer
                        let hits = await Task.detached(priority: .userInitiated) {
                            indexer.search(query: trimmed, noteID: noteID)
                        }.value
                        guard !Task.isCancelled else { return }
                        searchHits = hits
                        selectedSearchHitIndex = 0
                        if let first = hits.first {
                            jumpToSearchHit(first)
                        } else {
                            highlightedHitRect = nil
                        }
                        isNoteOCRIndexing = indexer.hasPendingIndexing(for: noteID)
                        if isNoteOCRIndexing {
                            try? await Task.sleep(nanoseconds: 650_000_000)
                            guard !Task.isCancelled else { return }
                            let refreshedHits = await Task.detached(priority: .userInitiated) {
                                indexer.search(query: trimmed, noteID: noteID)
                            }.value
                            guard !Task.isCancelled else { return }
                            searchHits = refreshedHits
                            selectedSearchHitIndex = min(selectedSearchHitIndex, max(0, refreshedHits.count - 1))
                            if highlightedHitRect == nil, let first = refreshedHits.first {
                                jumpToSearchHit(first)
                            }
                            isNoteOCRIndexing = indexer.hasPendingIndexing(for: noteID)
                        }
                    }

                if isNoteOCRIndexing {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Indexing…")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(palette.cardBackground.opacity(0.85), in: Capsule())
                }

                if !searchHits.isEmpty {
                    let safeIdx = min(selectedSearchHitIndex, searchHits.count - 1)
                    Text("\(safeIdx + 1) / \(searchHits.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accentBlue)

                    Button {
                        cycleSearchHit(delta: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        cycleSearchHit(delta: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No matches")
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                }

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        searchHits = []
                        selectedSearchHitIndex = 0
                        highlightedHitRect = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                Button("Close") {
                    showInNoteSearch = false
                    highlightedHitRect = nil
                }
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.pillBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.pillBorder, lineWidth: 1))

            if !searchHits.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(searchHits.enumerated()), id: \.element.id) { idx, hit in
                            let isCurrent = idx == selectedSearchHitIndex
                            let iconName: String = {
                                switch hit.sourceType {
                                case "pdf": return "doc.richtext"
                                case "handwriting": return "scribble.variable"
                                case "image": return "photo"
                                case "media": return "play.circle.fill"
                                default: return "text.alignleft"
                                }
                            }()
                            Button {
                                selectedSearchHitIndex = idx
                                jumpToSearchHit(hit)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Image(systemName: iconName)
                                            .font(.caption2)
                                        Text("Page \(hit.pageIndex + 1)")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .foregroundStyle(palette.accentBlue)
                                    Text(hit.matchedText)
                                        .font(.caption)
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isCurrent ? palette.accentBlue : palette.cardBorder, lineWidth: isCurrent ? 2.0 : 1.0)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func cycleSearchHit(delta: Int) {
        guard !searchHits.isEmpty else { return }
        let count = searchHits.count
        selectedSearchHitIndex = ((selectedSearchHitIndex + delta) % count + count) % count
        let hit = searchHits[selectedSearchHitIndex]
        jumpToSearchHit(hit)
    }

    func jumpToSearchHit(_ hit: HandwritingSearchHit) {
        jumpToSearchTarget(pageIndex: hit.pageIndex, normRect: hit.normalizedRect, animated: true)
    }

    func jumpToSearchTarget(
        pageIndex: Int,
        normRect: RectD,
        containerSize overrideSize: CGSize? = nil,
        animated: Bool = true
    ) {
        highlightedHitRect = (pageIndex, normRect)
        let targetSize = overrideSize ?? containerSize
        if document.layoutMode == .whiteboard {
            if document.pages.indices.contains(pageIndex),
               document.pages[pageIndex].pdfAssetFilename != nil,
               let ox = document.pages[pageIndex].originX,
               let oy = document.pages[pageIndex].originY {
                let p = document.pages[pageIndex]
                let rect = RectD(
                    x: ox + normRect.x * p.width,
                    y: oy + normRect.y * p.height,
                    width: max(24.0, normRect.width * p.width),
                    height: max(16.0, normRect.height * p.height)
                )
                jumpToCanvasRect(rect, containerSize: targetSize, minimumZoom: 1.25, animated: animated)
                return
            }
            let wbW = max(1.0, document.pages.first?.width ?? 4096.0)
            let wbH = max(1.0, document.pages.first?.height ?? 4096.0)
            let rect = RectD(
                x: normRect.x * wbW,
                y: normRect.y * wbH,
                width: max(20.0, normRect.width * wbW),
                height: max(14.0, normRect.height * wbH)
            )
            jumpToCanvasRect(rect, containerSize: targetSize, minimumZoom: 1.25, animated: animated)
            return
        }
        guard document.pages.indices.contains(pageIndex) else { return }
        currentPageIndex = pageIndex
        var yOffset = 0.0
        for i in 0..<pageIndex {
            yOffset += document.pages[i].height + VeritasPageLayout.gap
        }
        let p = document.pages[pageIndex]
        let hitRect = RectD(
            x: normRect.x * p.width,
            y: yOffset + normRect.y * p.height,
            width: max(24.0, normRect.width * p.width),
            height: max(16.0, normRect.height * p.height)
        )
        jumpToCanvasRect(hitRect, containerSize: targetSize, minimumZoom: 1.05, animated: animated)
    }

    // MARK: - Actions & Business Logic

    func makeCurrentUndoSnapshot() -> EditorUndoSnapshot {
        EditorUndoSnapshot(
            document: document,
            lassoStrokeIDs: lassoSelectedStrokeIDs,
            lassoShapeIDs: lassoSelectedShapeIDs,
            lassoTextBoxIDs: lassoSelectedTextBoxIDs,
            lassoImageIDs: lassoSelectedImageIDs,
            lassoStickerIDs: lassoSelectedStickerIDs,
            lassoMediaIDs: lassoSelectedMediaIDs,
            lassoTapeIDs: lassoSelectedTapeIDs,
            lassoPDFPageIDs: lassoSelectedPDFPageIDs,
            lassoMindMapIDs: lassoSelectedMindMapIDs,
            lassoPinIDs: lassoSelectedPinIDs,
            lassoTableIDs: lassoSelectedTableIDs,
            lassoPDFRegion: lassoPDFRegion,
            lassoPolygon: lassoSelectionPolygon,
            lassoRect: lassoSelectionRect,
            estimatedBytes: veritasEstimatedUndoBytes(document)
        )
    }

    private func coordinateShapeInkChange() {
        let revision = UUID()
        inkHistoryLink.canvas?.expectShapeInk(revision: revision)
        shapeInkRevision = revision
    }

    func applyUndoSnapshot(_ snap: EditorUndoSnapshot) {
        if document.shapes.count != snap.document.shapes.count &&
            document.strokes != snap.document.strokes {
            coordinateShapeInkChange()
        }
        spatialIndex.rebuild(from: snap.document.strokes)
        document = snap.document
        canvasStructureNonce += 1
        lassoSelectedStrokeIDs = snap.lassoStrokeIDs
        lassoSelectedShapeIDs = snap.lassoShapeIDs
        lassoSelectedTextBoxIDs = snap.lassoTextBoxIDs
        lassoSelectedImageIDs = snap.lassoImageIDs
        lassoSelectedStickerIDs = snap.lassoStickerIDs
        lassoSelectedMediaIDs = snap.lassoMediaIDs
        lassoSelectedTapeIDs = snap.lassoTapeIDs
        lassoSelectedPDFPageIDs = snap.lassoPDFPageIDs
        lassoSelectedMindMapIDs = snap.lassoMindMapIDs
        lassoSelectedPinIDs = []
        lassoSelectedTableIDs = snap.lassoTableIDs
        lassoPDFRegion = snap.lassoPDFRegion
        lassoSelectionPolygon = snap.lassoPolygon
        lassoSelectionRect = snap.lassoRect
        lassoSelectionPose = nil
        lassoDragTranslationCanvas = .zero
        arrowPendingAttachments = nil
        arrowSnapIndicator = nil
        recomputeLassoSelectionBounds(in: snap.document)
        onSaveDocument(snap.document)
        ocrIndexer.syncImagesImmediately(document: snap.document)
    }

    private func syncSessionUndoToCommandBus() {
        let ownerDocID = paneDocID ?? document.id
        commandBus.saveCanvasUndo(for: ownerDocID, undoStack: undoStack, redoStack: redoStack)
    }

    func pushUndoSnapshot() {
        undoStack.append(.snapshot(makeCurrentUndoSnapshot()))
        trimUndoHistory(&undoStack) { $0.estimatedBytes }
        redoStack.removeAll()
        syncSessionUndoToCommandBus()
    }

    /// Pushes a compact ink-only undo delta (single-stroke commit) instead of a full document copy.
    func pushInkDelta(_ delta: InkDelta) {
        undoStack.append(.inkDelta(delta))
        trimUndoHistory(&undoStack) { $0.estimatedBytes }
        redoStack.removeAll()
        syncSessionUndoToCommandBus()
    }

    /// Applies an ink delta to the live document (adds `addedStrokes`, removes `removedStrokes`),
    /// keeping the spatial index, persistence, and OCR in sync exactly like a full snapshot restore.
    func applyInkDelta(_ delta: InkDelta) {
        if !delta.removedStrokes.isEmpty {
            let removeIDs = Set(delta.removedStrokes.map(\.id))
            document.strokes.removeAll { removeIDs.contains($0.id) }
            for id in removeIDs { spatialIndex.remove(id: id) }
        }
        if !delta.addedStrokes.isEmpty {
            // Re-insert at the recorded index so z-order matches the original commit. Appending
            // at the tail changed which overlapping strokes drew on top, which is what made
            // undone/redone writing look like "random words".
            let index = min(max(0, delta.insertionIndex ?? document.strokes.count), document.strokes.count)
            document.strokes.insert(contentsOf: delta.addedStrokes, at: index)
            if index + delta.addedStrokes.count == document.strokes.count {
                for stroke in delta.addedStrokes { spatialIndex.insert(stroke) }
            } else {
                // A restored stroke can belong under an existing marker.
                spatialIndex.rebuild(from: document.strokes)
            }
        }
        if let targetPageCount = delta.pagesAfter, targetPageCount != document.pages.count {
            reconcileAutoPageCount(to: targetPageCount)
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        ocrIndexer.syncImagesImmediately(document: document)
    }

    /// Adds or trims the trailing auto-appended page(s) as part of an ink history step, so a
    /// stroke drawn on the last page undoes (and redoes) as one symmetric operation.
    private func reconcileAutoPageCount(to target: Int) {
        let current = document.pages.count
        guard target != current, target >= 1 else { return }
        if target > current {
            let last = document.pages.last
            let size = document.paperSize.pointSize
            for index in current..<target {
                document.pages.append(VeritasPage(
                    index: index,
                    width: last?.width ?? size.width,
                    height: last?.height ?? size.height
                ))
            }
        } else {
            document.pages.removeLast(current - target)
            if currentPageIndex >= document.pages.count {
                currentPageIndex = max(0, document.pages.count - 1)
            }
        }
    }

    /// Clears transient live-transform state shared by undo/redo of both entry kinds.
    private func resetLiveTransformStateForHistoryApply() {
        lassoCommittedShapeOverrides.removeAll()
        committedStickerOverrides.removeAll()
        committedTextBoxOverrides.removeAll()
        committedImageOverrides.removeAll()
        committedTableOverrides.removeAll()
        committedWhiteboardPDFOverrides.removeAll()
        committedMediaOverrides.removeAll()
        committedLassoBoundsOverride = nil
        liveStickerTransform = nil
        stickerRotateStartAngle = nil
        stickerRotateBaseShapes = []
        stickerRotateBaseTextBoxes = []
        liveChildTextBoxTransforms.removeAll()
        stagedLiveDocument = nil
        liveShapeCustomVertices = nil
        stickerRotateAttachedStrokes = []
        liveWhiteboardPDFRect = nil
        pdfRotateStartAngle = nil
        liveMediaTransform = nil
        mediaRotateStartAngle = nil
        liveImageTransform = nil
        imageRotateStartAngle = nil
        liveTextBoxTransform = nil
        directDraggedStickerID = nil
        directStickerDragDelta = .zero
        dragBaselinePageCount = nil
    }

    /// Rolls the document back to the snapshot captured when the (finger) erase
    /// gesture began, discarding that gesture's undo entry. Used when a long-press
    /// interrupts a stationary erase hold to summon the press-and-hold menu, so the
    /// dot erased under the finger before the gesture recognized is undone.
    func revertInFlightEraseGesture() {
        activePartialEraseMaskIndexByShape.removeAll()
        eraseGesturePartialShapeIDs.removeAll()
        guard hasPushedUndoInEraseGesture, didEraseMutateDocument, let previous = undoStack.last else {
            hasPushedUndoInEraseGesture = false
            didEraseMutateDocument = false
            return
        }
        undoStack.removeLast()
        switch previous {
        case .snapshot(let snap):
            applyUndoSnapshot(snap)
        case .inkDelta(let delta):
            applyInkDelta(delta.inverse)
        }
        hasPushedUndoInEraseGesture = false
        didEraseMutateDocument = false
        syncSessionUndoToCommandBus()
    }

    func performUndo() {
        inkHistoryLink.canvas?.finishPendingErase()
        guard let previous = undoStack.popLast() else { return }
        resetLiveTransformStateForHistoryApply()
        switch previous {
        case .snapshot(let snap):
            redoStack.append(.snapshot(makeCurrentUndoSnapshot()))
            trimUndoHistory(&redoStack) { $0.estimatedBytes }
            applyUndoSnapshot(snap)
        case .inkDelta(let delta):
            // Undo the operation by applying its inverse; redo re-applies the forward operation.
            redoStack.append(.inkDelta(delta))
            trimUndoHistory(&redoStack) { $0.estimatedBytes }
            applyInkDelta(delta.inverse)
        }
        syncSessionUndoToCommandBus()
        inkHistoryLink.canvas?.refreshNativeHistory()
        onShowToast("Undo")
    }

    func performRedo() {
        inkHistoryLink.canvas?.finishPendingErase()
        guard let next = redoStack.popLast() else { return }
        resetLiveTransformStateForHistoryApply()
        switch next {
        case .snapshot(let snap):
            undoStack.append(.snapshot(makeCurrentUndoSnapshot()))
            trimUndoHistory(&undoStack) { $0.estimatedBytes }
            applyUndoSnapshot(snap)
        case .inkDelta(let delta):
            // performUndo inverts the stored operation. Keep the forward
            // operation here so undo after redo cannot add the stroke twice.
            undoStack.append(.inkDelta(delta))
            trimUndoHistory(&undoStack) { $0.estimatedBytes }
            applyInkDelta(delta)
        }
        syncSessionUndoToCommandBus()
        inkHistoryLink.canvas?.refreshNativeHistory()
        onShowToast("Redo")
    }


    func applyZoomPreset(_ z: CGFloat) {
        guard !zoomLocked else { return }
        let clampedZ = max(0.10, min(10.0, z))
        let screenAnchor = CGPoint(
            x: max(120, containerSize.width) * 0.5,
            y: max(120, containerSize.height) * 0.45
        )
        let canvasFocus = viewport.viewToCanvas(screenAnchor)
        var next = CanvasViewportTransform(
            offset: CGPoint(
                x: screenAnchor.x - CGFloat(canvasFocus.x) * clampedZ,
                y: screenAnchor.y - CGFloat(canvasFocus.y) * clampedZ
            ),
            zoom: clampedZ
        )
        if document.layoutMode != .whiteboard {
            next = clampedViewport(next, containerWidth: containerSize.width)
        }
        userHasManuallyNavigated = true
        viewport = next
    }

    func jumpToWhiteboardOrigin() {
        userHasManuallyNavigated = true
        withAnimation(.easeOut(duration: 0.25)) {
            if let first = document.strokes.first {
                let targetX = CGFloat(first.bounds.minX) * viewport.zoom
                let targetY = CGFloat(first.bounds.minY) * viewport.zoom
                viewport.offset = CGPoint(x: 60 - targetX, y: 84 - targetY)
            } else {
                viewport.offset = CGPoint(x: 0, y: 0)
            }
        }
        onShowToast("Returned to Origin")
    }

    func clampedViewport(_ vp: CanvasViewportTransform, containerWidth: CGFloat, containerHeight: CGFloat? = nil) -> CanvasViewportTransform {
        guard document.layoutMode != .whiteboard, containerWidth > 60 else { return vp }
        let baseW = CGFloat(document.pages.first?.width ?? document.paperSize.pointSize.width)
        let scaledW = max(100, baseW) * vp.zoom
        var out = vp
        if scaledW <= containerWidth - 12.0 {
            out.offset.x = (containerWidth - scaledW) * 0.5
        } else {
            let minX = containerWidth - scaledW - 24.0
            let maxX: CGFloat = 24.0
            out.offset.x = min(max(out.offset.x, minX), maxX)
        }
        let viewH = containerHeight ?? containerSize.height
        if viewH > 60 {
            let contentH = VeritasPageLayout.contentHeight(pages: document.pages)
            if contentH > 0 {
                let clampedY = VeritasPageLayout.clampedVerticalOffset(
                    Double(out.offset.y),
                    contentHeight: contentH,
                    zoom: Double(vp.zoom),
                    viewportHeight: Double(viewH)
                )
                out.offset.y = CGFloat(clampedY)
            }
        }
        return out
    }

    func centeredOffsetX(for containerWidth: CGFloat, zoom: CGFloat? = nil) -> CGFloat {
        let z = zoom ?? viewport.zoom
        if document.layoutMode == .whiteboard {
            if let firstStroke = document.strokes.first {
                let minX = document.strokes.prefix(200).map(\.bounds.minX).min() ?? firstStroke.bounds.minX
                return max(-CGFloat(minX) * z + 40, (containerWidth - 800 * z) * 0.5)
            }
            return 0
        }
        let pageW = CGFloat(document.pages.first?.width ?? 612.0) * z
        return (containerWidth - pageW) * 0.5
    }

    func centerDocumentInViewport(size: CGSize) {
        guard size.width > 120, size.height > 120 else { return }
        if document.layoutMode == .whiteboard {
            if let first = document.strokes.first {
                let targetX = CGFloat(first.bounds.minX) * viewport.zoom
                let targetY = CGFloat(first.bounds.minY) * viewport.zoom
                viewport.offset = CGPoint(x: 60 - targetX, y: 84 - targetY)
            } else {
                viewport.offset = CGPoint(x: 0, y: 0)
            }
            return
        }
        let baseW = CGFloat(document.pages.first?.width ?? 612.0)
        if !zoomLocked && !userHasManuallyNavigated && size.width < baseW + 44 {
            viewport.zoom = max(0.55, (size.width - 40.0) / baseW)
        }
        let cx = centeredOffsetX(for: size.width, zoom: viewport.zoom)
        viewport = clampedViewport(CanvasViewportTransform(offset: CGPoint(x: cx, y: 76), zoom: viewport.zoom), containerWidth: size.width, containerHeight: size.height)
    }

    /// Returns exact paper sheet bounds for non-whiteboard documents (`nil` for whiteboard or outside paper).
    func pageBounds(at canvasPoint: Vec2) -> RectD? {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return nil }
        var cumulativeY = 0.0
        for page in document.pages {
            let rect = RectD(x: 0, y: cumulativeY, width: page.width, height: page.height)
            if rect.contains(canvasPoint) {
                return rect
            }
            cumulativeY += page.height + VeritasPageLayout.gap
        }
        return nil
    }

    /// Automatically appends a fresh page when writing/inserting onto the last page of a paged note.
    func appendPageIfTouchedLastPage(pageIndex: Int) {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              pageIndex >= document.pages.count - 1 else { return }
        let last = document.pages[document.pages.count - 1]
        let sz = document.paperSize.pointSize
        document.pages.append(
            VeritasPage(
                index: document.pages.count,
                width: last.width > 0 ? last.width : sz.width,
                height: last.height > 0 ? last.height : sz.height
            )
        )
    }

    func handleTapTextCanvas(at canvasPt: Vec2) {
        selectedShapeID = nil
        if let hitBox = document.textBoxes.last(where: { $0.rect.insetBy(dx: -8, dy: -8).contains(canvasPt) }) {
            if !document.audioTracks.isEmpty, let offsetSec = hitBox.audioOffsetSeconds,
               selectedTextBoxID != hitBox.id && editingTextBoxID != hitBox.id {
                playFirstAudioTrack(seekTo: offsetSec)
            }
            if selectedTextBoxID == hitBox.id || editingTextBoxID == hitBox.id {
                selectedTextBoxID = hitBox.id
                editingTextBoxID = hitBox.id
            } else {
                selectedTextBoxID = hitBox.id
                editingTextBoxID = nil
            }
            return
        }
        if editingTextBoxID != nil {
            editingTextBoxID = nil
            selectedTextBoxID = nil
            onSaveDocument(document)
            return
        }
        if selectedTextBoxID != nil {
            selectedTextBoxID = nil
            return
        }
        let sheet = pageBounds(at: canvasPt)
        let targetPage = pageIndex(at: canvasPt)
        let ownerSticker = owningPaperSticker(for: canvasPt, pageIndex: targetPage)
        if document.layoutMode != .whiteboard && sheet == nil && ownerSticker == nil {
            return
        }
        let leftMargin = document.narrowMargins ? 24.0 : 48.0
        let rightMargin = document.narrowMargins ? 24.0 : 42.0
        let startX: Double
        let flowWidth: Double
        let startY: Double
        let resolvedTextColor: ColorRGBA
        let resolvedZOrder: Double
        if let ownerSticker {
            startX = max(ownerSticker.rect.x + 12.0, min(canvasPt.x, ownerSticker.rect.maxX - 80.0))
            flowWidth = max(72.0, ownerSticker.rect.maxX - startX - 10.0)
            startY = max(ownerSticker.rect.y + 8.0, min(canvasPt.y - 12.0, ownerSticker.rect.maxY - 30.0))
            resolvedTextColor = .black
            resolvedZOrder = max(10.0, ownerSticker.zOrder + 0.5)
        } else if document.layoutMode == .whiteboard {
            // Infinite canvas: fixed wide readable column unaffected by current screen zoom
            startX = canvasPt.x
            flowWidth = 720.0
            startY = max(24.0, canvasPt.y - 12.0)
            resolvedTextColor = contrastingTextColorForStorage(atPageIndex: targetPage)
            resolvedZOrder = 10.0
        } else {
            let pageWidth = sheet?.width ?? (document.pages.indices.contains(targetPage) ? document.pages[targetPage].width : 612.0)
            startX = max(leftMargin, min(canvasPt.x, pageWidth - 160.0))
            flowWidth = max(120.0, pageWidth - startX - rightMargin)
            startY = max(24.0, canvasPt.y - 12.0)
            resolvedTextColor = contrastingTextColorForStorage(atPageIndex: targetPage)
            resolvedZOrder = 10.0
        }

        var newBox = NoteTextBox(
            rect: RectD(x: startX, y: startY, width: flowWidth, height: 42.0),
            text: "",
            fontFamily: document.defaultFontFamily,
            fontSize: document.defaultFontSize,
            color: resolvedTextColor,
            isRTL: false,
            narrowMargins: document.narrowMargins,
            isDocumentFlow: true,
            pageIndex: targetPage,
            audioOffsetSeconds: audioManager.records(in: assetDirectory) ? audioManager.currentTimeSeconds : nil,
            zOrder: resolvedZOrder,
            parentStickerID: nil
        )
        newBox.authoredPaperDark = isPageBackgroundDark(atPageIndex: newBox.pageIndex)
        // Sticker rule: any part of the new box that lands on a Notes/Tape sticker attaches it
        // (the sticker is behind it by construction via `resolvedZOrder`).
        if let ownerSticker,
           StickerMiniCanvasAttachmentHelper.stickerOverlapsBounds(newBox.rect, rotation: 0, sticker: ownerSticker) {
            newBox.parentStickerID = ownerSticker.id
        }
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        document.textBoxes.append(newBox)
        appendPageIfTouchedLastPage(pageIndex: targetPage)
        selectedTextBoxID = newBox.id
        editingTextBoxID = newBox.id
    }

    func pageIndex(at canvasPoint: Vec2) -> Int {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return 0 }
        var cumulativeY = 0.0
        for (idx, page) in document.pages.enumerated() {
            let nextY = cumulativeY + page.height + VeritasPageLayout.gap
            if canvasPoint.y < nextY || idx == document.pages.count - 1 {
                return idx
            }
            cumulativeY = nextY
        }
        return 0
    }

    func pageBoundsRect(forPageIndex idx: Int) -> RectD {
        guard !document.pages.isEmpty else { return RectD(x: 0, y: 0, width: 612, height: 792) }
        let safeIdx = max(0, min(idx, document.pages.count - 1))
        var cumulativeY = 0.0
        for i in 0..<safeIdx {
            cumulativeY += document.pages[i].height + VeritasPageLayout.gap
        }
        let page = document.pages[safeIdx]
        return RectD(x: 0, y: cumulativeY, width: page.width, height: page.height)
    }

    /// Cross-page drawing column for a page: the page width on X, but the full
    /// page stack on Y. Used to clamp draggable content (ink, shapes, tapes,
    /// images, stickers, embeds, tables, arrows, text boxes) so it may vertically
    /// cross a page seam while never spilling past the left/right page edges.
    func pageColumnBounds(forPageIndex idx: Int) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else {
            return pageBoundsRect(forPageIndex: idx)
        }
        let page = pageBoundsRect(forPageIndex: idx)
        let first = pageBoundsRect(forPageIndex: 0)
        let last = pageBoundsRect(forPageIndex: document.pages.count - 1)
        return RectD(x: page.x, y: first.y, width: page.width, height: last.maxY - first.y)
    }

    /// Constrains a live lasso drag offset in Pages mode: keeps X inside the
    /// page width margins while letting Y travel freely across pages so users
    /// can drag selections between pages (auto-appending pages past the bottom).
    func clampedLassoDragTranslation(_ translation: Vec2, allowAutoExtend: Bool = true) -> Vec2 {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              lassoSelectionRect.width > 0,
              lassoSelectionRect.height > 0 else { return translation }
        let base = lassoSelectionRect
        if allowAutoExtend {
            ensureAutoPagesForMovedBottomY(base.maxY + translation.y)
        }
        let pIdx = pageIndex(at: Vec2(base.midX, base.midY))
        let bounds = pageBoundsRect(forPageIndex: pIdx)
        let firstBounds = pageBoundsRect(forPageIndex: 0)
        let lastBounds = pageBoundsRect(forPageIndex: document.pages.count - 1)
        let margin = 8.0
        var d = translation
        if base.width <= bounds.width - margin * 2.0 {
            let minDX = (bounds.x + margin) - base.x
            let maxDX = (bounds.maxX - margin) - base.maxX
            d.x = min(max(d.x, minDX), maxDX)
        }
        let minDY = (firstBounds.y + margin) - base.y
        let maxDY = (lastBounds.maxY - margin) - base.maxY
        if minDY <= maxDY {
            d.y = min(max(d.y, minDY), maxDY)
        }
        return d
    }

    /// Final drop clamp for a lasso translation in Pages mode. Elements may
    /// cross the top/bottom page seams but never leave the page column's
    /// left/right edges, so this matches the live drag clamp without extending pages.
    func clampedLassoDropTranslation(_ translation: Vec2) -> Vec2 {
        clampedLassoDragTranslation(translation, allowAutoExtend: false)
    }

    /// Live cross-page drag clamp (Pages mode): clamps X within page left/right
    /// margins while letting Y travel downward past the last page (auto-adding pages).
    func clampedLiveCrossPageRect(_ rect: RectD, margin: Double = 8.0) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return rect }
        ensureAutoPagesForMovedBottomY(rect.maxY)
        let pIdx = pageIndex(at: Vec2(rect.midX, rect.midY))
        let bounds = pageBoundsRect(forPageIndex: pIdx)
        let firstBounds = pageBoundsRect(forPageIndex: 0)
        let lastBounds = pageBoundsRect(forPageIndex: document.pages.count - 1)
        let minX = bounds.x + margin
        let maxX = max(minX, bounds.maxX - margin - rect.width)
        let minY = firstBounds.y + margin
        let maxY = max(minY, lastBounds.maxY - margin - rect.height)
        return RectD(
            x: min(max(minX, rect.x), maxX),
            y: min(max(minY, rect.y), maxY),
            width: rect.width,
            height: rect.height
        )
    }

    /// Grows trailing blank pages in Pages modes whenever an active Move or Lasso drag
    /// reaches onto or below the current last page, keeping a blank page beneath it.
    func ensureAutoPagesForMovedBottomY(_ targetMaxY: Double) {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return }
        if dragBaselinePageCount == nil {
            dragBaselinePageCount = document.pages.count
        }
        var appended = 0
        while appended < 50 {
            let lastIdx = document.pages.count - 1
            let lastBounds = pageBoundsRect(forPageIndex: lastIdx)
            if targetMaxY >= lastBounds.y + 4.0 {
                appendPageIfTouchedLastPage(pageIndex: lastIdx)
                appended += 1
            } else {
                break
            }
        }
        if appended > 0 {
            canvasStructureNonce += 1
        }
    }

    /// Highest 0-based page index containing any annotation, foreground element, pin, or PDF page.
    func highestOccupiedPageIndex(in doc: VeritasDocument) -> Int {
        guard !doc.pages.isEmpty else { return 0 }
        let placedPages = Set(doc.collectionReferences.compactMap { link -> UUID? in
            if case .page(let id, _) = link.position(in: doc).anchor { return id }
            return nil
        })
        for idx in doc.pages.indices.reversed() {
            if placedPages.contains(doc.pages[idx].id) || doc.pages[idx].pdfAssetFilename != nil {
                return idx
            }
            if PDFAndExportManager.pageHasForegroundAnnotations(idx, in: doc) {
                return idx
            }
            let band = canvasRect(forPageAt: idx)
            if doc.pins.contains(where: { $0.position.y >= band.y - 24 && $0.position.y <= band.maxY + 24 }) {
                return idx
            }
        }
        return 0
    }

    func richestPinOrMindMapOrTableBottomY(in doc: VeritasDocument) -> Double? {
        var maxY: Double? = nil
        func include(_ y: Double) {
            maxY = maxY.map { max($0, y) } ?? y
        }
        for tbl in doc.tables { include(tbl.rect.maxY) }
        for map in doc.mindMaps {
            for node in map.nodes { include(node.position.y + 30.0) }
        }
        for pin in doc.pins { include(pin.position.y + 24.0) }
        return maxY
    }

    /// Keeps up to `highestOccupiedPage + 1 extra blank page` (never trimming pre-drag pages)
    /// and deletes any extra empty pages that were auto-added during a longer downward drag.
    func finalizeAutoPagesAfterMove(touchedMaxY: Double? = nil) {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else {
            dragBaselinePageCount = nil
            return
        }
        if let maxY = touchedMaxY {
            ensureAutoPagesForMovedBottomY(maxY)
        }
        let baseline = dragBaselinePageCount
        dragBaselinePageCount = nil
        let highest = highestOccupiedPageIndex(in: document)
        if highest >= document.pages.count - 1 {
            appendPageIfTouchedLastPage(pageIndex: highest)
            canvasStructureNonce += 1
        }
        if let baseline {
            let desiredCount = max(baseline, highest + 2)
            if document.pages.count > desiredCount {
                let removeCount = document.pages.count - desiredCount
                document.pages.removeLast(removeCount)
                if currentPageIndex >= document.pages.count {
                    currentPageIndex = max(0, document.pages.count - 1)
                }
                canvasStructureNonce += 1
            }
        }
    }

    func clampedEmbedRect(
        _ rect: RectD,
        preferredPageIndex: Int? = nil,
        margin: Double = 8.0
    ) -> (rect: RectD, pageIndex: Int) {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else {
            return (rect, 0)
        }
        let pIdx: Int
        if let preferredPageIndex, document.pages.indices.contains(preferredPageIndex) {
            pIdx = preferredPageIndex
        } else {
            pIdx = pageIndex(at: Vec2(rect.midX, rect.midY))
        }
        // Column bounds: page width on X, full page stack on Y, so embeds may
        // cross top/bottom page seams but never the left/right page edges.
        let bounds = pageColumnBounds(forPageIndex: pIdx)
        let maxW = max(36.0, bounds.width - margin * 2.0)
        let maxH = max(36.0, bounds.height - margin * 2.0)
        var w = min(rect.width, maxW)
        var h = min(rect.height, maxH)
        if rect.width > maxW || rect.height > maxH {
            let aspect = rect.height / max(rect.width, 1.0)
            if w * aspect <= maxH {
                h = max(36.0, w * aspect)
            } else {
                w = max(36.0, h / max(aspect, 0.01))
            }
        }
        let minX = bounds.x + margin
        let maxX = max(minX, bounds.maxX - margin - w)
        let minY = bounds.y + margin
        let maxY = max(minY, bounds.maxY - margin - h)
        let cx = min(max(minX, rect.x), maxX)
        let cy = min(max(minY, rect.y), maxY)
        return (RectD(x: cx, y: cy, width: w, height: h), pIdx)
    }

    func clampedEmbedResizeRect(
        _ rect: RectD,
        pageIndex pIdx: Int,
        minWidth: Double = 28.0,
        minHeight: Double = 28.0,
        margin: Double = 8.0
    ) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return rect }
        // Column bounds: horizontal stays inside the page columns, vertical can
        // span the whole page stack so a resize may cross top/bottom seams.
        let bounds = pageColumnBounds(forPageIndex: pIdx)
        let left = max(bounds.x + margin, rect.x)
        let top = max(bounds.y + margin, rect.y)
        let right = min(bounds.maxX - margin, rect.maxX)
        let bottom = min(bounds.maxY - margin, rect.maxY)
        let clampedW = max(minWidth, right - left)
        let clampedH = max(minHeight, bottom - top)
        let finalX = min(left, max(bounds.x + margin, bounds.maxX - margin - clampedW))
        let finalY = min(top, max(bounds.y + margin, bounds.maxY - margin - clampedH))
        return RectD(x: finalX, y: finalY, width: clampedW, height: clampedH)
    }

    func clampedAspectResizeRect(
        _ rect: RectD,
        base: RectD,
        movesMinX: Bool,
        movesMinY: Bool,
        pageIndex pIdx: Int,
        minWidth: Double = 28.0,
        minHeight: Double = 28.0,
        margin: Double = 8.0,
        boundsOverride: RectD? = nil
    ) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return rect }
        let bounds = boundsOverride ?? pageColumnBounds(forPageIndex: pIdx)
        let minAllowedX = bounds.x + margin
        let maxAllowedX = bounds.maxX - margin
        let minAllowedY = bounds.y + margin
        let maxAllowedY = bounds.maxY - margin

        let anchorX = movesMinX ? base.maxX : base.x
        let anchorY = movesMinY ? base.maxY : base.y
        let maxW = max(minWidth, movesMinX ? (anchorX - minAllowedX) : (maxAllowedX - anchorX))
        let maxH = max(minHeight, movesMinY ? (anchorY - minAllowedY) : (maxAllowedY - anchorY))

        let scale = min(1.0, min(maxW / max(rect.width, 1.0), maxH / max(rect.height, 1.0)))
        let finalW = max(minWidth, rect.width * scale)
        let finalH = max(minHeight, rect.height * scale)
        let finalX = movesMinX ? max(minAllowedX, anchorX - finalW) : anchorX
        let finalY = movesMinY ? max(minAllowedY, anchorY - finalH) : anchorY
        return RectD(x: finalX, y: finalY, width: finalW, height: finalH)
    }

    func jumpToPage(index: Int, animated: Bool = true) {
        guard index >= 0, index < document.pages.count else { return }
        currentPageIndex = index
        var yOffset = 0.0
        for i in 0..<index {
            yOffset += document.pages[i].height + VeritasPageLayout.gap
        }
        let cx = centeredOffsetX(for: containerSize.width)
        let target = CGPoint(x: cx, y: 76 - CGFloat(yOffset) * viewport.zoom)
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                viewport.offset = target
            }
        } else {
            viewport.offset = target
        }
    }

    func scheduleOCRAndSave(pageIndex: Int) {
        onSaveDocument(document)
        ocrIndexer.scheduleIncrementalIndex(document: document, pageIndex: pageIndex)
    }

    /// Paged page indices whose vertical band intersects `bounds`. Empty for
    /// whiteboard / text-document layouts (single logical page).
    func pagesIntersecting(bounds: RectD) -> [Int] {
        guard document.layoutMode == .seamless || document.layoutMode == .singlePage,
              !document.pages.isEmpty else { return [] }
        var result: [Int] = []
        var top = 0.0
        for (idx, page) in document.pages.enumerated() {
            if top >= bounds.maxY { break }
            let bottom = top + page.height
            if bounds.maxY > top && bounds.minY < bottom {
                result.append(idx)
            }
            top = bottom + VeritasPageLayout.gap
        }
        return result
    }

    /// Saves once and re-indexes every page a freshly drawn item touches, so ink
    /// that crosses a page seam is searchable on both pages.
    func scheduleOCRAndSave(pageIndices: [Int]) {
        let unique = Set(pageIndices).sorted()
        guard !unique.isEmpty else { return }
        onSaveDocument(document)
        for idx in unique {
            ocrIndexer.scheduleIncrementalIndex(document: document, pageIndex: idx)
        }
    }

    // MARK: - Erase Shapes/Tapes & Clear All Tapes

    func eraseShapesAndTapes(from a: Vec2, to b: Vec2, radius: Double, mode: EraserMode) {
        // Swift writes an inout Binding back even when a sweep misses.
        // Keep probes local and publish only actual shape/tape changes.
        var candidate = document
        var masks = activePartialEraseMaskIndexByShape
        var touchedShapeIDs: Set<UUID> = []
        let mutated = CanvasShapeEraserHelper.eraseShapesAndTapes(
            in: &candidate,
            from: a,
            to: b,
            radius: radius,
            mode: mode,
            activeMasks: &masks,
            modifiedShapeIDs: &touchedShapeIDs,
            beforeFirstMutation: {
                if !hasPushedUndoInEraseGesture {
                    pushUndoSnapshot()
                    hasPushedUndoInEraseGesture = true
                }
            }
        )
        // A miss can end a contiguous mask. Preserve that transition even
        // though the document itself did not change.
        if masks != activePartialEraseMaskIndexByShape { activePartialEraseMaskIndexByShape = masks }
        guard mutated else { return }
        if mode == .partial, !touchedShapeIDs.isEmpty {
            for shape in document.shapes where touchedShapeIDs.contains(shape.id) &&
                eraseGestureInitialMaskCountByShape[shape.id] == nil {
                eraseGestureInitialMaskCountByShape[shape.id] = shape.erasedPaths.count
            }
            // A move/resize may still have a short-lived presentation copy.
            // Once a new cut exists, only the document owns this shape.
            for id in touchedShapeIDs where lassoCommittedShapeOverrides[id] != nil {
                lassoCommittedShapeOverrides.removeValue(forKey: id)
            }
            eraseGesturePartialShapeIDs.formUnion(touchedShapeIDs)
        }
        // Partial sweeps only add masks. Their targets disappear at split
        // time, where the finalizer already reconciles connectors.
        if candidate.shapes.count != document.shapes.count {
            UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &candidate)
            if let selID = selectedShapeID, !candidate.shapes.contains(where: { $0.id == selID }) {
                selectedShapeID = nil
                editingShapeLabelID = nil
            }
        }
        document = candidate
        didEraseMutateDocument = true
    }

    /// Turns every shape that a partial-erase gesture cut across into separate selectable
    /// pieces (or removes it completely when 100% erased so no ghost shape remains).
    /// Called once, when the eraser gesture ends.
    func finalizeEraseGestureShapeSplit() {
        let shapeIDs = eraseGesturePartialShapeIDs
        let initialMasks = eraseGestureInitialMaskCountByShape
        eraseGesturePartialShapeIDs.removeAll(keepingCapacity: true)
        eraseGestureInitialMaskCountByShape.removeAll(keepingCapacity: true)
        guard !shapeIDs.isEmpty else { return }

        var didSplit = false
        var unresolvedMaskFallbacks = 0
        var result = document
        for id in shapeIDs {
            guard let idx = result.shapes.firstIndex(where: { $0.id == id }) else { continue }
            let shape = result.shapes[idx]
            // Commit inside the existing undo step and invalidate the old shape.
            if let fragments = CanvasInkGeometry.fragments(shape) {
                result.shapes.remove(at: idx)
                result.strokes.append(contentsOf: fragments)
                for stroke in fragments { spatialIndex.insert(stroke) }
                didSplit = true
            } else if let count = initialMasks[id] {
                // The broad eraser test includes a hit tolerance. A miss must
                // not change the original shape or leave a phantom mask.
                result.shapes[idx].erasedPaths = Array(shape.erasedPaths.prefix(count))
                unresolvedMaskFallbacks += 1
            }
        }
        if didSplit {
            UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &result)
            if let selID = selectedShapeID, !result.shapes.contains(where: { $0.id == selID }) {
                selectedShapeID = nil
                editingShapeLabelID = nil
            }
            result.modifiedAt = Date()
            didEraseMutateDocument = true
            if result.strokes.count != document.strokes.count { coordinateShapeInkChange() }
        }
        if didSplit || unresolvedMaskFallbacks > 0 { document = result }
        AppLogManager.shared.log(
            .info,
            category: "ERASE",
            "Shape erase finalized: cut=\(shapeIDs.count) split=\(didSplit) unconverted=\(unresolvedMaskFallbacks) shapes=\(document.shapes.count) masks=\(document.shapes.reduce(0) { $0 + $1.erasedPaths.count })"
        )
    }

    func clearAllTapes() {
        guard !document.tapes.isEmpty else {
            onShowToast("No tapes to remove")
            return
        }
        pushUndoSnapshot()
        let count = document.tapes.count
        document.tapes.removeAll()
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Removed all \(count) tape\(count == 1 ? "" : "s")")
    }

    func clearHandwritingOnly() {
        guard !document.strokes.isEmpty else {
            onShowToast("No handwriting to clear")
            return
        }
        pushUndoSnapshot()
        let count = document.strokes.count
        document.strokes.removeAll()
        spatialIndex.rebuild(from: document.strokes)
        canvasStructureNonce += 1
        lassoSelectedStrokeIDs.removeAll()
        if lassoSelectionElementCount == 0 {
            clearLassoSelection()
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        ocrIndexer.indexEntireDocument(document)
        onShowToast("Cleared \(count) handwriting stroke\(count == 1 ? "" : "s")")
    }

    func clearAllCanvas() {
        let hasWhiteboardPDFs = document.layoutMode == .whiteboard
            && document.pages.contains(where: { $0.pdfAssetFilename != nil })
        let hasAnyContent = !document.strokes.isEmpty
            || !document.shapes.isEmpty
            || !document.tapes.isEmpty
            || !document.textBoxes.isEmpty
            || !document.images.isEmpty
            || !document.stickers.isEmpty
            || !document.mediaEmbeds.isEmpty
            || !document.tables.isEmpty
            || !document.collectionReferences.isEmpty
            || !document.mindMaps.isEmpty
            || !document.pins.isEmpty
            || hasWhiteboardPDFs
        guard hasAnyContent else {
            onShowToast("Canvas is already empty")
            return
        }
        pushUndoSnapshot()
        if !document.mediaEmbeds.isEmpty {
            let mediaIDs = Set(document.mediaEmbeds.map(\.id))
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: mediaIDs)
        }
        document.strokes.removeAll()
        document.shapes.removeAll()
        document.tapes.removeAll()
        document.textBoxes.removeAll()
        document.images.removeAll()
        document.stickers.removeAll()
        document.mediaEmbeds.removeAll()
        document.tables.removeAll()
        document.removeAllCollectionReferences()
        document.mindMaps.removeAll()
        document.pins.removeAll()
        if hasWhiteboardPDFs {
            document.pages.removeAll { $0.pdfAssetFilename != nil }
            if document.pages.isEmpty {
                let sz = document.paperSize.pointSize
                document.pages = [VeritasPage(index: 0, width: sz.width, height: sz.height)]
            } else {
                for i in document.pages.indices { document.pages[i].index = i }
            }
            ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: document.pages.count)
        }
        spatialIndex.rebuild(from: document.strokes)
        canvasStructureNonce += 1
        clearLassoSelection()
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        selectedWhiteboardPDFPageID = nil
        selectedShapeID = nil
        editingShapeLabelID = nil
        selectedTextBoxID = nil
        editingTextBoxID = nil
        pendingTextBoxWordSelect = nil
        selectedTableID = nil
        editingTableCell = nil
        editingPinID = nil
        selectedMindMapNodeRef = nil
        highlightedHitRect = nil
        pdfWordSelection = nil
        document.modifiedAt = Date()
        onSaveDocument(document)
        ocrIndexer.indexEntireDocument(document)
        onShowToast("Cleared canvas")
    }

    /// Tight actual text bounding box (avoids falsely selecting invisible trailing blank margins of flow textboxes).
    /// Fully rotation-aware: the tight rect is rotated about the box center and returned as its AABB,
    /// so a rotated (e.g. sticker-attached) text box stays selectable and draggable.
    func effectiveTextHitRect(for box: NoteTextBox) -> RectD {
        let lines = box.text.components(separatedBy: .newlines)
        let longestChars = max(4, lines.map(\.count).max() ?? 4)
        let approxWidth = min(box.rect.width, max(54.0, Double(longestChars) * box.fontSize * 0.56 + 16.0))
        let tight = RectD(x: box.rect.x, y: box.rect.y, width: approxWidth, height: max(24.0, box.rect.height))
        guard abs(box.rotation) > 1e-4 else { return tight }
        return tight.rotatedBounds(by: box.rotation, around: Vec2(box.rect.midX, box.rect.midY))
    }

    // MARK: - Lasso Completion, Move, Recolor, Duplicate, Cut/Copy/Paste, Mirror, Rotate, Convert

    // MARK: - Finger-Only Hit Selection, Release Anti-Flicker & Tape Bounds Helpers

    func handleFingerSingleTapOnCanvas(at canvasPt: Vec2) {
        // Tapping anywhere outside the Insert Space rail dismisses the tool and returns to the
        // previous ink tool. This callback only fires outside the rail's narrow hit band, so
        // pinch-zoom, two-finger pan and two-/three-finger undo/redo are unaffected.
        if activeTool == .insertSpace {
            exitInsertSpaceTool()
            return
        }
        // Guardrail: never unify-select during an in-flight element drag/resize. Active ink drawing
        // and shape creation use pan gestures that never reach this single-finger tap callback, so
        // both Split View panes keep their existing drawing behavior intact.
        guard !VeritasFingerModifierTracker.shared.isActivelyResizingElement,
              directDraggedStickerID == nil else { return }

        highlightedHitRect = nil
        pdfWordSelection = nil
        pdfWordExpandedToLine = false
        if editingShapeLabelID != nil || editingTextBoxID != nil {
            editingShapeLabelID = nil
            editingTextBoxID = nil
            pendingTextBoxWordSelect = nil
            onSaveDocument(document)
        }

        // In "Align to Key Object" mode with multiple objects/units selected, tapping
        // any selected element locks it (or its group) as the Key Object instead of clearing lasso.
        let activeSel = currentLassoSelectionSets
        if isKeyObjectAlignmentMode, CanvasSelectionTransforms.alignmentUnitCount(in: document, selection: activeSel) >= 2 {
            let tol = 14.0 / max(Double(viewport.zoom), 0.25)
            if let hitKeyID = CanvasSelectionTransforms.hitTestSelectedElement(at: canvasPt, in: document, selection: activeSel, tolerance: tol) {
                alignmentKeyObjectID = hitKeyID
                pendingPasteCanvasPoint = nil
                onShowToast("Key Object locked — choose an Align option")
                return
            }
        }

        func rotatedHit(_ rect: RectD, rotation: Double, padding: Double) -> Bool {
            let expanded = rect.insetBy(dx: -padding, dy: -padding)
            guard abs(rotation) > 1e-4 else { return expanded.contains(canvasPt) }
            let dx = canvasPt.x - rect.midX
            let dy = canvasPt.y - rect.midY
            let c = cos(-rotation)
            let s = sin(-rotation)
            let local = Vec2(rect.midX + dx * c - dy * s, rect.midY + dx * s + dy * c)
            return expanded.contains(local)
        }

        // Priority: Images -> TextBoxes -> Shapes (outline/label/filled) -> Stickers -> Media Embeds -> Whiteboard PDFs.
        // Every hit routes through `selectElementAsLasso` so tap-to-select yields the exact same
        // selection state (and lasso action pill + direct-drag movement) as the Lasso tool.
        if let hitImg = document.images.last(where: { !$0.isLocked && rotatedHit($0.rect, rotation: $0.rotation, padding: 4) }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitImg.groupID {
                selectGroupAsLasso(gid)
                return
            }
            selectElementAsLasso(imageID: hitImg.id)
            return
        }

        if let hitBox = document.textBoxes.last(where: { effectiveTextHitRect(for: $0).insetBy(dx: -6, dy: -6).contains(canvasPt) }) {
            if !document.audioTracks.isEmpty, let ts = hitBox.audioOffsetSeconds,
               !lassoSelectedTextBoxIDs.contains(hitBox.id) {
                playFirstAudioTrack(seekTo: ts)
            }
            pendingPasteCanvasPoint = nil
            if let gid = hitBox.groupID {
                selectGroupAsLasso(gid)
                return
            }
            selectElementAsLasso(textBoxID: hitBox.id)
            return
        }

        if let hitShapeID = hitTestShape(at: canvasPt) {
            pendingPasteCanvasPoint = nil
            if let gid = document.shapes.first(where: { $0.id == hitShapeID })?.groupID {
                selectGroupAsLasso(gid)
                return
            }
            selectElementAsLasso(shapeID: hitShapeID)
            return
        }

        let contact = CanvasInkGeometry.band([canvasPt], radius: 4 / Double(viewport.zoom))
        if let hit = document.strokes.last(where: { ink in
            guard ink.nativeInk?.snapID != nil, ink.bounds.insetBy(dx: -4 / Double(viewport.zoom),
                dy: -4 / Double(viewport.zoom)).contains(canvasPt) else { return false }
            if CanvasInkGeometry.hits(ink, region: contact) { return true }
            return CanvasInkGeometry.snapNode(ink) != nil &&
                CanvasInkGeometry.inkPath(ink).contains(CanvasInkGeometry.point(canvasPt))
        }), let snapID = hit.nativeInk?.snapID {
            pendingPasteCanvasPoint = nil
            if let group = hit.groupID { selectGroupAsLasso(group); return }
            selectElementAsLasso(strokeID: hit.id)
            if let count = hit.nativeInk?.snapCount, count > 1 {
                let paths = document.strokes.filter { $0.nativeInk?.snapID == snapID }
                if paths.count == count {
                    lassoSelectedStrokeIDs = paths.map(\.id)
                    recomputeLassoSelectionBounds()
                }
            }
            return
        }

        if let hitSticker = document.stickers.last(where: { rotatedHit($0.rect, rotation: $0.rotation, padding: 6) }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitSticker.groupID {
                selectGroupAsLasso(gid)
                return
            }
            selectElementAsLasso(stickerID: hitSticker.id)
            return
        }

        if let hitMedia = document.mediaEmbeds.last(where: { !$0.isLocked && rotatedHit($0.rect, rotation: $0.rotation, padding: 4) }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitMedia.groupID {
                selectGroupAsLasso(gid)
                return
            }
            selectElementAsLasso(mediaID: hitMedia.id)
            return
        }

        if handlePDFAnnotationTapIfNeeded(at: canvasPt) {
            pendingPasteCanvasPoint = nil
            return
        }

        if document.layoutMode == .whiteboard,
           let hitPDF = document.pages.last(where: { page in
               guard page.pdfAssetFilename != nil else { return false }
               let pad = 12.0 / max(Double(viewport.zoom), 0.25)
               return rotatedHit(whiteboardPDFRect(for: page), rotation: page.rotation, padding: pad)
           }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitPDF.groupID {
                selectGroupAsLasso(gid)
                return
            }
            selectElementAsLasso(pdfPageID: hitPDF.id)
            return
        }

        // Blank canvas tap: deselect everything, and ONLY toggle Paste pill when nothing was selected
        selectedShapeID = nil
        editingShapeLabelID = nil
        selectedTextBoxID = nil
        editingTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        selectedWhiteboardPDFPageID = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        longPressCanvasMenuPoint = nil
        liveWhiteboardPDFRect = nil
        pdfRotateStartAngle = nil
        liveMediaTransform = nil
        mediaRotateStartAngle = nil
        liveImageTransform = nil
        imageRotateStartAngle = nil
        liveTextBoxTransform = nil
        liveShapeTransform = nil
        liveArrowTransform = nil
        liveOrthogonalRoute = nil
        clearLassoSelection()

        // Single tap only clears: the Paste pill is long-press-only (the
        // long-press action bar offers Paste when the clipboard has content).
        pendingPasteCanvasPoint = nil
    }

    func handleFingerDoubleTapOnCanvas(at canvasPt: Vec2) {
        longPressCanvasMenuPoint = nil
        pendingPasteCanvasPoint = nil

        // 1. Text Box word selection on double-tap
        if let hitBox = document.textBoxes.last(where: { effectiveTextHitRect(for: $0).insetBy(dx: -6, dy: -6).contains(canvasPt) }) {
            clearLassoSelection()
            pdfWordSelection = nil
            selectedShapeID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            let localPt = CGPoint(
                x: max(0.0, min(CGFloat(hitBox.rect.width), CGFloat(canvasPt.x - hitBox.rect.x))),
                y: max(0.0, min(CGFloat(hitBox.rect.height), CGFloat(canvasPt.y - hitBox.rect.y)))
            )
            pendingTextBoxWordSelect = (hitBox.id, RichTextWordSelectionTrigger(localPoint: localPt))
            selectedTextBoxID = hitBox.id
            editingTextBoxID = hitBox.id
            return
        }

        // Skip PDF lookup if double-tapping higher-priority objects
        if document.images.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) ||
           document.stickers.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) ||
           document.mediaEmbeds.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) {
            return
        }

        // 2. PDF word selection on double-tap
        if let match = PDFAndExportManager.selectPDFWord(in: document, assetDirectory: assetDirectory, at: canvasPt) {
            clearLassoSelection()
            selectedShapeID = nil
            selectedTextBoxID = nil
            editingTextBoxID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            pdfWordExpandedToLine = false
            pdfWordSelection = match
            pdfSelectionStartAnchor = match.startAnchorCanvas
            pdfSelectionEndAnchor = match.endAnchorCanvas
        }
    }

    @ViewBuilder
    func pdfWordHighlightOverlay(
        selection: PDFAndExportManager.PDFWordSelectionMatch,
        expandedToLine: Bool
    ) -> some View {
        let rects: [RectD] = {
            if expandedToLine, let lr = selection.lineCanvasRect {
                return [lr]
            }
            return selection.lineRects.isEmpty ? [selection.canvasRect] : selection.lineRects
        }()
        let firstRect = rects.first ?? selection.canvasRect
        let lastRect = rects.last ?? selection.canvasRect
        let startTL = viewport.canvasToView(Vec2(firstRect.x, firstRect.y))
        let firstH = max(12.0, CGFloat(firstRect.height) * viewport.zoom)
        let endBR = viewport.canvasToView(Vec2(lastRect.maxX, lastRect.maxY))
        let lastH = max(12.0, CGFloat(lastRect.height) * viewport.zoom)

        ZStack(alignment: .topLeading) {
            ForEach(Array(rects.enumerated()), id: \.offset) { _, activeRect in
                let tl = viewport.canvasToView(Vec2(activeRect.x, activeRect.y))
                let w = max(10.0, CGFloat(activeRect.width) * viewport.zoom)
                let h = max(12.0, CGFloat(activeRect.height) * viewport.zoom)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(palette.accentBlue.opacity(0.24))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(palette.accentBlue.opacity(0.85), lineWidth: 1.5)
                    )
                    .frame(width: w + 2, height: h + 2)
                    .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
                    .allowsHitTesting(false)
            }

            // Start selection lollipop handle (vertical bar + circle on top)
            pdfSelectionLollipopHandle(barHeight: firstH, dotOnTop: true)
                .position(x: startTL.x, y: startTL.y + firstH * 0.5 - 6)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isPDFAnchorGestureActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            isDraggingSelectionAnchor = true
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            if pdfHandleDragBaseAnchor == nil {
                                pdfHandleDragBaseAnchor = pdfSelectionStartAnchor ?? selection.startAnchorCanvas
                            }
                            if document.layoutMode != .whiteboard {
                                autoScrollViewportIfNeededForSelectionAnchor(locationY: val.location.y)
                            }
                            guard let base = pdfHandleDragBaseAnchor else { return }
                            let endAnchor = pdfSelectionEndAnchor ?? selection.endAnchorCanvas
                            let nextStart = Vec2(
                                base.x + Double(val.translation.width / viewport.zoom),
                                base.y + Double(val.translation.height / viewport.zoom)
                            )
                            if let updated = PDFAndExportManager.selectPDFRange(
                                in: document,
                                assetDirectory: assetDirectory,
                                pageIndex: selection.pageIndex,
                                startCanvasPt: nextStart,
                                endCanvasPt: endAnchor
                            ) {
                                pdfWordExpandedToLine = false
                                pdfWordSelection = updated
                                pdfSelectionStartAnchor = nextStart
                                pdfSelectionEndAnchor = endAnchor
                            }
                        }
                        .onEnded { _ in
                            pdfHandleDragBaseAnchor = nil
                            isDraggingSelectionAnchor = false
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                            if let cur = pdfWordSelection {
                                let curRects = cur.lineRects.isEmpty ? [cur.canvasRect] : cur.lineRects
                                if let f = curRects.first, let l = curRects.last {
                                    pdfSelectionStartAnchor = Vec2(f.x + min(3.0, f.width * 0.2), f.midY)
                                    pdfSelectionEndAnchor = Vec2(l.maxX - min(3.0, l.width * 0.2), l.midY)
                                }
                            }
                        }
                )

            // End selection lollipop handle (vertical bar + circle on bottom)
            pdfSelectionLollipopHandle(barHeight: lastH, dotOnTop: false)
                .position(x: endBR.x, y: endBR.y - lastH * 0.5 + 6)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isPDFAnchorGestureActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            isDraggingSelectionAnchor = true
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            if pdfHandleDragBaseAnchor == nil {
                                pdfHandleDragBaseAnchor = pdfSelectionEndAnchor ?? selection.endAnchorCanvas
                            }
                            if document.layoutMode != .whiteboard {
                                autoScrollViewportIfNeededForSelectionAnchor(locationY: val.location.y)
                            }
                            guard let base = pdfHandleDragBaseAnchor else { return }
                            let startAnchor = pdfSelectionStartAnchor ?? selection.startAnchorCanvas
                            let nextEnd = Vec2(
                                base.x + Double(val.translation.width / viewport.zoom),
                                base.y + Double(val.translation.height / viewport.zoom)
                            )
                            if let updated = PDFAndExportManager.selectPDFRange(
                                in: document,
                                assetDirectory: assetDirectory,
                                pageIndex: selection.pageIndex,
                                startCanvasPt: startAnchor,
                                endCanvasPt: nextEnd
                            ) {
                                pdfWordExpandedToLine = false
                                pdfWordSelection = updated
                                pdfSelectionStartAnchor = startAnchor
                                pdfSelectionEndAnchor = nextEnd
                            }
                        }
                        .onEnded { _ in
                            pdfHandleDragBaseAnchor = nil
                            isDraggingSelectionAnchor = false
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                            if let cur = pdfWordSelection {
                                let curRects = cur.lineRects.isEmpty ? [cur.canvasRect] : cur.lineRects
                                if let f = curRects.first, let l = curRects.last {
                                    pdfSelectionStartAnchor = Vec2(f.x + min(3.0, f.width * 0.2), f.midY)
                                    pdfSelectionEndAnchor = Vec2(l.maxX - min(3.0, l.width * 0.2), l.midY)
                                }
                            }
                        }
                )
        }
        .onChange(of: isPDFAnchorGestureActive) { _, active in
            if !active {
                isDraggingSelectionAnchor = false
                pdfHandleDragBaseAnchor = nil
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
            }
        }
        .onDisappear {
            isDraggingSelectionAnchor = false
            pdfHandleDragBaseAnchor = nil
            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        }
    }

    private func autoScrollViewportIfNeededForSelectionAnchor(locationY: CGFloat) {
        let edgeMargin: CGFloat = 56
        let step: CGFloat
        if locationY >= containerSize.height - edgeMargin {
            step = -14
        } else if locationY <= edgeMargin {
            step = 14
        } else {
            return
        }
        let prevOffsetY = viewport.offset.y
        let nextVP = clampedViewport(
            CanvasViewportTransform(offset: CGPoint(x: viewport.offset.x, y: prevOffsetY + step), zoom: viewport.zoom),
            containerWidth: containerSize.width,
            containerHeight: containerSize.height
        )
        let appliedDelta = nextVP.offset.y - prevOffsetY
        guard abs(appliedDelta) > 0.25 else { return }
        viewport = nextVP
        if let base = pdfHandleDragBaseAnchor {
            pdfHandleDragBaseAnchor = Vec2(base.x, base.y - Double(appliedDelta / viewport.zoom))
        }
    }

    @ViewBuilder
    private func pdfSelectionLollipopHandle(barHeight: CGFloat, dotOnTop: Bool) -> some View {
        let stalkH = max(12, barHeight)
        VStack(spacing: 0) {
            if dotOnTop {
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 11, height: 11)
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
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            }
        }
        .frame(minWidth: 44, minHeight: max(44, stalkH + 24))
        .contentShape(Rectangle())
    }

    func highlightSelectedPDFText(_ selection: PDFAndExportManager.PDFWordSelectionMatch) {
        let rects: [RectD] = {
            if pdfWordExpandedToLine, let lr = selection.lineCanvasRect { return [lr] }
            return selection.lineRects.isEmpty ? [selection.canvasRect] : selection.lineRects
        }()
        guard !rects.isEmpty else { return }
        pushUndoSnapshot()
        let baseHL = styleState.highlighterColor
        let hlColor = ColorRGBA(
            r: baseHL.r,
            g: baseHL.g,
            b: baseHL.b,
            a: max(0.28, min(0.65, baseHL.a > 0.05 ? baseHL.a : 0.42))
        )
        for r in rects {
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
            let strokePage = pageIndex(at: Vec2(r.midX, r.midY))
            let stroke = InkStroke(
                tool: .highlighter,
                dashPattern: .solid,
                color: hlColor,
                baseWidth: width,
                nibAngle: 0,
                pageIndex: strokePage,
                segments: [seg]
            )
            document.strokes.append(stroke)
            spatialIndex.insert(stroke)
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        pdfWordSelection = nil
        pdfWordExpandedToLine = false
        pdfSelectionStartAnchor = nil
        pdfSelectionEndAnchor = nil
        onShowToast("Highlighted PDF text")
    }

    func pdfWordSelectionActionPill(selection: PDFAndExportManager.PDFWordSelectionMatch) -> some View {
        let activeText = (pdfWordExpandedToLine ? (selection.lineText ?? selection.text) : selection.text)
        let activeRect = (pdfWordExpandedToLine ? (selection.lineCanvasRect ?? selection.canvasRect) : selection.canvasRect)
        let singleWordLookupTerm = activeText
            .components(separatedBy: .whitespacesAndNewlines)
            .first?
            .trimmingCharacters(in: .punctuationCharacters) ?? ""
        let canLookUp = !singleWordLookupTerm.isEmpty
            && activeText.split(whereSeparator: { $0.isWhitespace }).count <= 3
            && UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: singleWordLookupTerm)

        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Text(activeText)
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .frame(maxWidth: 140)

            Button {
                VeritasEditorClipboard.shared.copyPlainText(activeText)
                onShowToast("Copied text")
                pdfWordSelection = nil
                pdfSelectionStartAnchor = nil
                pdfSelectionEndAnchor = nil
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            }
            .buttonStyle(.plain)

            Button {
                highlightSelectedPDFText(selection)
            } label: {
                Label("Highlight", systemImage: "highlighter")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(Color.yellow)
            }
            .buttonStyle(.plain)

            if selection.lineText != nil {
                Button {
                    pdfWordExpandedToLine.toggle()
                    if pdfWordExpandedToLine, let lr = selection.lineCanvasRect {
                        pdfSelectionStartAnchor = Vec2(lr.x + 3, lr.midY)
                        pdfSelectionEndAnchor = Vec2(lr.maxX - 3, lr.midY)
                    } else {
                        pdfSelectionStartAnchor = selection.startAnchorCanvas
                        pdfSelectionEndAnchor = selection.endAnchorCanvas
                    }
                } label: {
                    Text(pdfWordExpandedToLine ? "Word" : "Line")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                }
                .buttonStyle(.plain)
            }

            if canLookUp {
                Button {
                    lookupDictionaryItem = PDFDictionaryLookupItem(term: singleWordLookupTerm)
                } label: {
                    Label("Look Up", systemImage: "book")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                }
                .buttonStyle(.plain)
            }

            Menu {
                if isSplitOpen {
                    Button {
                        pullExcerptToOppositePane(
                            kind: .extractedText,
                            explicitRect: activeRect,
                            explicitPageIndex: selection.pageIndex,
                            explicitText: activeText
                        )
                        pdfWordSelection = nil
                        pdfSelectionStartAnchor = nil
                        pdfSelectionEndAnchor = nil
                    } label: {
                        Label("Send Excerpt to Split →", systemImage: "text.quote")
                    }
                    Divider()
                }
                if document.layoutMode != .whiteboard && document.pages.count > 1 {
                    Button {
                        openSendExcerptToPageSheet(
                            kind: .extractedText,
                            explicitRect: activeRect,
                            explicitPageIndex: selection.pageIndex,
                            explicitText: activeText
                        )
                        pdfWordSelection = nil
                        pdfSelectionStartAnchor = nil
                        pdfSelectionEndAnchor = nil
                    } label: {
                        Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                    }
                }
                Button {
                    copyExcerptToClipboard(
                        kind: .extractedText,
                        explicitRect: activeRect,
                        explicitPageIndex: selection.pageIndex,
                        explicitText: activeText
                    )
                    pdfWordSelection = nil
                    pdfSelectionStartAnchor = nil
                    pdfSelectionEndAnchor = nil
                } label: {
                    Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                }
                Button {
                    searchQuery = activeText
                    showInNoteSearch = true
                    pdfWordSelection = nil
                    pdfSelectionStartAnchor = nil
                    pdfSelectionEndAnchor = nil
                } label: {
                    Label("Search in Note", systemImage: "magnifyingglass")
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
                pdfWordSelection = nil
                pdfWordExpandedToLine = false
                pdfSelectionStartAnchor = nil
                pdfSelectionEndAnchor = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    /// Hit-tests all shape kinds (including circles, ovals, polygons, stars, connectors, and curved/straight arrows) in reverse z-order.
    func hitTestShape(at pt: Vec2) -> UUID? {
        CanvasShapeEraserHelper.hitTestShape(in: document, at: pt, zoom: viewport.zoom)
    }

    /// Keeps a shape frame inside the paper in paged layouts. Content may never
    /// hang off the page into the empty area, so oversized frames are scaled to
    /// fit and the position is clamped to the page bounds. The infinite
    /// whiteboard has no page boundary and is exempt.
    func clampedShapeRect(_ r: RectD, within bounds: RectD) -> RectD {
        var rect = r
        let maxW = max(bounds.width, 12.0)
        let maxH = max(bounds.height, 12.0)
        if rect.width > maxW || rect.height > maxH {
            let scale = min(maxW / max(rect.width, 1.0), maxH / max(rect.height, 1.0))
            rect.width *= scale
            rect.height *= scale
        }
        rect.x = max(bounds.x, min(rect.x, bounds.maxX - rect.width))
        rect.y = max(bounds.y, min(rect.y, bounds.maxY - rect.height))
        return rect
    }

    func clampedShapePoint(_ p: Vec2, within bounds: RectD) -> Vec2 {
        Vec2(
            max(bounds.x, min(p.x, bounds.maxX)),
            max(bounds.y, min(p.y, bounds.maxY))
        )
    }

    func commitDirectShapeTransform(shapeID: UUID) {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        // A Shift-locked resize/rotation just committed: mark it so the
        // modifier fingers' lift can't fire a two-finger-tap Undo over it.
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        if let fin = liveShapeTransform, fin.id == shapeID,
           let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                let oldRect = document.shapes[idx].rect
                let oldRot = document.shapes[idx].rotation
                var targetRect = fin.rect
                if document.layoutMode != .whiteboard {
                    let targetPage = pageIndex(at: Vec2(fin.rect.midX, fin.rect.midY))
                    let bounds = pageColumnBounds(forPageIndex: targetPage)
                    targetRect = clampedShapeRect(fin.rect, within: bounds)
                    document.shapes[idx].pageIndex = targetPage
                }
                if !document.shapes[idx].erasedPaths.isEmpty {
                    document.shapes[idx].erasedPaths = PaperCanvasUnderlayView.transformErasedPaths(
                        document.shapes[idx].erasedPaths,
                        fromRect: oldRect,
                        fromRotation: oldRot,
                        toRect: targetRect,
                        toRotation: fin.rotation
                    )
                }
                document.shapes[idx].rect = targetRect
                document.shapes[idx].rotation = fin.rotation
                if let liveVerts = liveShapeCustomVertices, liveVerts.id == shapeID {
                    document.shapes[idx].customVertices = liveVerts.vertices
                }
                liveShapeCustomVertices = nil
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &document.shapes[idx],
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                lassoCommittedShapeOverrides[shapeID] = document.shapes[idx]
                liveShapeTransform = nil
                finalizeAutoPagesAfterMove(touchedMaxY: document.shapes[idx].rect.maxY)
                document.modifiedAt = Date()
            }
            onSaveDocument(document)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if let ov = lassoCommittedShapeOverrides[shapeID],
                   let cur = document.shapes.first(where: { $0.id == shapeID }),
                   abs(cur.rect.x - ov.rect.x) < 1e-4 &&
                   abs(cur.rect.y - ov.rect.y) < 1e-4 &&
                   abs(cur.rotation - ov.rotation) < 1e-4 {
                    lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                }
            }
        }
        shapeDragStartRect = nil
        shapeDragStartVertices = nil
        liveShapeCustomVertices = nil
        shapeRotateStartAngle = nil
        if liveShapeTransform?.id == shapeID {
            liveShapeTransform = nil
        }
    }

    func commitDirectArrowTransform(shapeID: UUID) {
        if let fin = liveArrowTransform, fin.id == shapeID,
           let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
            var committedShape: ShapeObject?
            var updatedDoc: VeritasDocument?
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                var updated = document
                let previous = updated.shapes[idx]
                if let pending = arrowPendingAttachments, pending.shapeID == shapeID {
                    updated.shapes[idx].startAttachment = pending.start
                    updated.shapes[idx].endAttachment = pending.end
                }
                var newStart = fin.start
                var newEnd = fin.end
                var newControl: Vec2? = fin.control
                if updated.shapes[idx].startAttachment == nil && updated.shapes[idx].endAttachment == nil,
                   updated.layoutMode != .whiteboard {
                    let bounds = pageColumnBounds(forPageIndex: updated.shapes[idx].pageIndex)
                    newStart = clampedShapePoint(fin.start, within: bounds)
                    newEnd = clampedShapePoint(fin.end, within: bounds)
                    newControl = fin.control.map {
                        ConnectorBend.constrained($0, start: newStart, end: newEnd, bounds: bounds)
                    }
                }
                let oldOrthoRoute = updated.shapes[idx].kind == .orthogonalArrow
                    ? UniversalConnectorHelper.orthogonalRoute(for: updated.shapes[idx])
                    : []
                updated.shapes[idx].lineStart = newStart
                updated.shapes[idx].lineEnd = newEnd
                updated.shapes[idx].controlPoint = newControl
                if updated.shapes[idx].startAttachment != nil || updated.shapes[idx].endAttachment != nil {
                    let resolved = UniversalConnectorHelper.resolvedEndpoints(for: updated.shapes[idx], in: updated)
                    updated.shapes[idx].lineStart = resolved.start
                    updated.shapes[idx].lineEnd = resolved.end
                    updated.shapes[idx].controlPoint = resolved.control
                }
                let finalStart = updated.shapes[idx].lineStart ?? newStart
                let finalEnd = updated.shapes[idx].lineEnd ?? newEnd
                let finalControl = updated.shapes[idx].controlPoint
                updated.shapes[idx].erasedPaths = ConnectorBend.masks(
                    of: previous, start: finalStart, end: finalEnd, control: finalControl)
                if updated.shapes[idx].kind == .orthogonalArrow {
                    if let live = liveOrthogonalRoute, live.id == shapeID, live.points.count >= 2 {
                        updated.shapes[idx].orthogonalWaypoints = OrthogonalConnectorRouter.interiorPoints(from: live.points)
                    } else if updated.shapes[idx].orthogonalWaypoints?.isEmpty == false,
                              let reortho = OrthogonalConnectorRouter.reorthogonalizedRoute(
                                  oldRoute: oldOrthoRoute,
                                  newStart: finalStart,
                                  newEnd: finalEnd
                              ) {
                        updated.shapes[idx].orthogonalWaypoints = OrthogonalConnectorRouter.interiorPoints(from: reortho)
                    } else {
                        updated.shapes[idx].orthogonalWaypoints = nil
                    }
                    let route = UniversalConnectorHelper.orthogonalRoute(for: updated.shapes[idx])
                    updated.shapes[idx].rect = UniversalConnectorHelper.arrowBoundingRect(points: route)
                } else {
                    updated.shapes[idx].rect = arrowBoundingRect(start: finalStart, end: finalEnd, control: updated.shapes[idx].controlPoint)
                }
                updated.shapes[idx].pageIndex = pageIndex(at: (finalStart + finalEnd) * 0.5)
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &updated.shapes[idx],
                    in: updated.stickers,
                    layoutMode: updated.layoutMode
                )
                updated.modifiedAt = Date()
                // Hold the committed arrow in local @State while @Binding round-trips
                // from NoteEditorView, preventing a 1-frame snap back to the old pose.
                lassoCommittedShapeOverrides[shapeID] = updated.shapes[idx]
                committedShape = updated.shapes[idx]
                document = updated
                updatedDoc = updated
                if liveArrowTransform?.id == shapeID { liveArrowTransform = nil }
                if liveOrthogonalRoute?.id == shapeID { liveOrthogonalRoute = nil }
            }
            if let updatedDoc { onSaveDocument(updatedDoc) }
            if let ov = committedShape {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if let cur = document.shapes.first(where: { $0.id == shapeID }),
                       cur.lineStart == ov.lineStart && cur.lineEnd == ov.lineEnd &&
                       cur.controlPoint == ov.controlPoint && cur.orthogonalWaypoints == ov.orthogonalWaypoints &&
                       abs(cur.rect.x - ov.rect.x) < 1e-4 && abs(cur.rect.y - ov.rect.y) < 1e-4 {
                        lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                    }
                }
            }
        }
        arrowDragStart = nil
        arrowPendingAttachments = nil
        arrowSnapIndicator = nil
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        // Also discard a preview whose target was removed mid-gesture.
        if liveArrowTransform?.id == shapeID { liveArrowTransform = nil }
        if liveOrthogonalRoute?.id == shapeID { liveOrthogonalRoute = nil }
    }

    /// Commits a live orthogonal segment slide (orange midpoint handle) as one undo step.
    func commitOrthogonalSegmentSlide(shapeID: UUID) {
        if let live = liveOrthogonalRoute, live.id == shapeID, live.points.count >= 2,
           let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
            var committedShape: ShapeObject?
            var updatedDoc: VeritasDocument?
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                var updated = document
                updated.shapes[idx].lineStart = live.points.first
                updated.shapes[idx].lineEnd = live.points.last
                updated.shapes[idx].orthogonalWaypoints = OrthogonalConnectorRouter.interiorPoints(from: live.points)
                updated.shapes[idx].rect = UniversalConnectorHelper.arrowBoundingRect(points: live.points)
                if let s = live.points.first, let e = live.points.last {
                    updated.shapes[idx].pageIndex = pageIndex(at: (s + e) * 0.5)
                }
                updated.modifiedAt = Date()
                lassoCommittedShapeOverrides[shapeID] = updated.shapes[idx]
                committedShape = updated.shapes[idx]
                document = updated
                updatedDoc = updated
                liveOrthogonalRoute = nil
            }
            if let updatedDoc { onSaveDocument(updatedDoc) }
            if let ov = committedShape {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    if let cur = document.shapes.first(where: { $0.id == shapeID }),
                       cur.lineStart == ov.lineStart && cur.lineEnd == ov.lineEnd &&
                       cur.orthogonalWaypoints == ov.orthogonalWaypoints {
                        lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                    }
                }
            }
        }
        orthogonalSegmentDragStart = nil
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
    }

    func tapeBoundingRect(_ tape: TapeStrip) -> RectD {
        CanvasShapeEraserHelper.tapeBoundingRect(tape)
    }

    func tapeIntersectsPolygon(_ tape: TapeStrip, polygon: [Vec2]) -> Bool {
        CanvasShapeEraserHelper.tapeIntersectsPolygon(tape, polygon: polygon, spatialIndex: spatialIndex)
    }

    func mindMapBoundingRect(_ map: VeritasMindMapObject) -> RectD {
        guard !map.nodes.isEmpty else { return .zero }
        var rects = map.nodes.map { RectD(x: $0.position.x - 62, y: $0.position.y - 22, width: 124, height: 44) }
        var u = rects.removeFirst()
        for r in rects { u = u.union(r) }
        return u
    }

    func pinBoundingRect(_ pin: VeritasPinObject) -> RectD {
        RectD(x: pin.position.x - 20, y: pin.position.y - 20, width: 40, height: 40)
    }

    func handleLassoCompleted(polygon: [Vec2], strokeIDs: [UUID]) {
        guard polygon.count >= 3 else { return }
        committedLassoBoundsOverride = nil
        let region = CanvasInkGeometry.lassoRegion(polygon)
        let polyBounds = RectD.bounding(points: polygon)
        let previousContour = lassoSelectionPolygon
        let candidates = Set(strokeIDs)
        let visibleIDs = document.strokes.filter {
            candidates.contains($0.id) && CanvasInkGeometry.hits($0, region: region)
        }.map(\.id)
        func overlaps(_ rect: RectD, _ rotation: Double) -> Bool {
            rect.rotatedBounds(by: rotation).intersects(polyBounds) &&
                !CanvasInkGeometry.rotated(rect, angle: rotation).intersection(region, using: .winding).isEmpty
        }
        selectedShapeID = nil
        selectedTextBoxID = nil
        editingTextBoxID = nil
        let newShapeIDs = document.shapes.filter {
            !$0.isLocked
            && CanvasSelectionTransforms.tightBoundingRect(for: $0)
                .insetBy(dx: -$0.strokeWidth*2, dy: -$0.strokeWidth*2).intersects(polyBounds)
            && CanvasInkGeometry.hits($0, region: region)
        }.map(\.id)
        let newBoxIDs = document.textBoxes.filter { box in
            guard !box.isLocked, !box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            var flat = box
            flat.rotation = 0
            let tight = effectiveTextHitRect(for: flat)
            let dx = tight.midX - box.rect.midX
            let dy = tight.midY - box.rect.midY
            let cx = box.rect.midX + dx*cos(box.rotation) - dy*sin(box.rotation)
            let cy = box.rect.midY + dx*sin(box.rotation) + dy*cos(box.rotation)
            return overlaps(RectD(x: cx-tight.width/2, y: cy-tight.height/2,
                                  width: tight.width, height: tight.height), box.rotation)
        }.map(\.id)
        let newImageIDs = document.images.filter { !$0.isLocked && overlaps($0.rect, $0.rotation) }.map(\.id)
        let newStickerIDs = document.stickers.filter { !$0.isLocked && overlaps($0.rect, $0.rotation) }.map(\.id)
        let paperStickerIDs = Set(newStickerIDs.filter { sid in
            document.stickers.first(where: { $0.id == sid }).map { isPaperCanvasSticker($0) } ?? false
        })
        let mergedStrokeIDs: [UUID] = paperStickerIDs.isEmpty
            ? visibleIDs
            : Array(Set(visibleIDs).union(attachedStrokeIDs(for: paperStickerIDs)))
        let mergedShapeIDs: [UUID] = paperStickerIDs.isEmpty
            ? newShapeIDs
            : Array(Set(newShapeIDs).union(attachedShapeIDs(for: paperStickerIDs)))
        let mergedBoxIDs: [UUID] = paperStickerIDs.isEmpty
            ? newBoxIDs
            : Array(Set(newBoxIDs).union(attachedTextBoxIDs(for: paperStickerIDs)))
        let newMediaIDs = document.mediaEmbeds.filter { !$0.isLocked && overlaps($0.rect, $0.rotation) }.map(\.id)
        let newTapeIDs = document.tapes.filter {
            !CanvasInkGeometry.band($0.pathPoints, radius: $0.thickness / 2).intersection(region, using: .winding).isEmpty
        }.map(\.id)
        let newMindMapIDs = document.mindMaps.filter { map in
            guard !map.isLocked else { return false }
            return map.nodes.contains { node in
                let nodeRect = RectD(x: node.position.x - 62, y: node.position.y - 22, width: 124, height: 44)
                return spatialIndex.rectIntersectsPolygon(nodeRect, polygon: polygon)
            }
        }.map(\.id)
        let newPinIDs: [UUID] = [] // Pins are page landmarks, edited by double-tap.
        let newTableIDs = document.tables.filter { table in
            !table.isLocked && spatialIndex.rectIntersectsPolygon(table.rect, polygon: polygon)
        }.map(\.id)
        let newPDFIDs: [UUID] = document.layoutMode == .whiteboard
            ? document.pages.filter { page in
                guard page.pdfAssetFilename != nil else { return false }
                let r = whiteboardPDFRect(for: page)
                // Only crossing or enclosing a real page edge selects the sheet.
                let border = CanvasInkGeometry.rotated(r, angle: 0)
                return !border.lineIntersection(region, using: .winding).isEmpty
            }.map(\.id)
            : []

        switch lassoCombineMode {
        case .replace:
            lassoSelectedStrokeIDs = mergedStrokeIDs
            lassoSelectedShapeIDs = mergedShapeIDs
            lassoSelectedTextBoxIDs = mergedBoxIDs
            lassoSelectedImageIDs = newImageIDs
            lassoSelectedStickerIDs = newStickerIDs
            lassoSelectedMediaIDs = newMediaIDs
            lassoSelectedTapeIDs = newTapeIDs
            lassoSelectedPDFPageIDs = newPDFIDs
            lassoSelectedMindMapIDs = newMindMapIDs
            lassoSelectedPinIDs = newPinIDs
            lassoSelectedTableIDs = newTableIDs
            lassoSelectionPolygon = styleState.lassoBoxMode ? [] : polygon
        case .add:
            let sMerged = Set(lassoSelectedStrokeIDs).union(mergedStrokeIDs)
            let shMerged = Set(lassoSelectedShapeIDs).union(mergedShapeIDs)
            let tbMerged = Set(lassoSelectedTextBoxIDs).union(mergedBoxIDs)
            let imMerged = Set(lassoSelectedImageIDs).union(newImageIDs)
            let stMerged = Set(lassoSelectedStickerIDs).union(newStickerIDs)
            let mMerged = Set(lassoSelectedMediaIDs).union(newMediaIDs)
            let tpMerged = Set(lassoSelectedTapeIDs).union(newTapeIDs)
            let pdfMerged = Set(lassoSelectedPDFPageIDs).union(newPDFIDs)
            let mmMerged = Set(lassoSelectedMindMapIDs).union(newMindMapIDs)
            let pinMerged = Set(lassoSelectedPinIDs).union(newPinIDs)
            let tableMerged = Set(lassoSelectedTableIDs).union(newTableIDs)
            lassoSelectedStrokeIDs = Array(sMerged)
            lassoSelectedShapeIDs = Array(shMerged)
            lassoSelectedTextBoxIDs = Array(tbMerged)
            lassoSelectedImageIDs = Array(imMerged)
            lassoSelectedStickerIDs = Array(stMerged)
            lassoSelectedMediaIDs = Array(mMerged)
            lassoSelectedTapeIDs = Array(tpMerged)
            lassoSelectedPDFPageIDs = Array(pdfMerged)
            lassoSelectedMindMapIDs = Array(mmMerged)
            lassoSelectedPinIDs = Array(pinMerged)
            lassoSelectedTableIDs = Array(tableMerged)
            lassoSelectionPolygon = []
        case .subtract:
            let touched = CanvasSelectionSets(
                strokes: Set(mergedStrokeIDs),
                shapes: Set(mergedShapeIDs),
                textBoxes: Set(mergedBoxIDs),
                images: Set(newImageIDs),
                stickers: Set(newStickerIDs),
                mediaEmbeds: Set(newMediaIDs),
                tapes: Set(newTapeIDs),
                mindMaps: Set(newMindMapIDs),
                pins: Set(newPinIDs),
                tables: Set(newTableIDs),
                whiteboardPDFPages: Set(newPDFIDs)
            )
            let expandedTouched = CanvasSelectionTransforms.expandedSelectionByGroups(in: document, selection: touched)
            lassoSelectedStrokeIDs = Array(Set(lassoSelectedStrokeIDs).subtracting(expandedTouched.strokes))
            lassoSelectedShapeIDs = Array(Set(lassoSelectedShapeIDs).subtracting(expandedTouched.shapes))
            lassoSelectedTextBoxIDs = Array(Set(lassoSelectedTextBoxIDs).subtracting(expandedTouched.textBoxes))
            lassoSelectedImageIDs = Array(Set(lassoSelectedImageIDs).subtracting(expandedTouched.images))
            lassoSelectedStickerIDs = Array(Set(lassoSelectedStickerIDs).subtracting(expandedTouched.stickers))
            lassoSelectedMediaIDs = Array(Set(lassoSelectedMediaIDs).subtracting(expandedTouched.mediaEmbeds))
            lassoSelectedTapeIDs = Array(Set(lassoSelectedTapeIDs).subtracting(expandedTouched.tapes))
            lassoSelectedPDFPageIDs = Array(Set(lassoSelectedPDFPageIDs).subtracting(expandedTouched.whiteboardPDFPages))
            lassoSelectedMindMapIDs = Array(Set(lassoSelectedMindMapIDs).subtracting(expandedTouched.mindMaps))
            lassoSelectedPinIDs = Array(Set(lassoSelectedPinIDs).subtracting(expandedTouched.pins))
            lassoSelectedTableIDs = Array(Set(lassoSelectedTableIDs).subtracting(expandedTouched.tables))
            lassoSelectionPolygon = []
        }
        if lassoCombineMode != .subtract {
            let expanded = CanvasSelectionTransforms.expandedSelectionByGroups(in: document, selection: currentLassoSelectionSets)
            lassoSelectedStrokeIDs = Array(expanded.strokes)
            lassoSelectedShapeIDs = Array(expanded.shapes)
            lassoSelectedTextBoxIDs = Array(expanded.textBoxes)
            lassoSelectedImageIDs = Array(expanded.images)
            lassoSelectedStickerIDs = Array(expanded.stickers)
            lassoSelectedMediaIDs = Array(expanded.mediaEmbeds)
            lassoSelectedTapeIDs = Array(expanded.tapes)
            lassoSelectedPDFPageIDs = Array(expanded.whiteboardPDFPages)
            lassoSelectedMindMapIDs = Array(expanded.mindMaps)
            lassoSelectedPinIDs = Array(expanded.pins)
            lassoSelectedTableIDs = Array(expanded.tables)
        }
        lassoDragTranslationCanvas = .zero

        let previousPDFRegion = lassoPDFRegion
        let activeStrokeSet = Set(lassoSelectedStrokeIDs)
        let activeShapeSet = Set(lassoSelectedShapeIDs)
        let activeBoxSet = Set(lassoSelectedTextBoxIDs)
        let activeImgSet = Set(lassoSelectedImageIDs)
        let activeStickerSet = Set(lassoSelectedStickerIDs)
        let activeMediaSet = Set(lassoSelectedMediaIDs)
        let activeTapeSet = Set(lassoSelectedTapeIDs)
        let activePDFSet = Set(lassoSelectedPDFPageIDs)
        let activeMMSet = Set(lassoSelectedMindMapIDs)
        let activePinSet = Set(lassoSelectedPinIDs)
        let activeTableSet = Set(lassoSelectedTableIDs)
        var rects: [RectD] = []
        rects.append(contentsOf: document.strokes.filter { activeStrokeSet.contains($0.id) }.map(CanvasInkGeometry.visibleBounds))
        rects.append(contentsOf: document.shapes.filter { activeShapeSet.contains($0.id) }.map { CanvasSelectionTransforms.tightBoundingRect(for: $0) })
        rects.append(contentsOf: document.textBoxes.filter { activeBoxSet.contains($0.id) }.map { effectiveTextHitRect(for: $0) })
        rects.append(contentsOf: document.images.filter { activeImgSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        rects.append(contentsOf: document.stickers.filter { activeStickerSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        rects.append(contentsOf: document.mediaEmbeds.filter { activeMediaSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        rects.append(contentsOf: document.tapes.filter { activeTapeSet.contains($0.id) }.map { tapeBoundingRect($0) })
        rects.append(contentsOf: document.mindMaps.filter { activeMMSet.contains($0.id) }.map { mindMapBoundingRect($0) })
        rects.append(contentsOf: document.pins.filter { activePinSet.contains($0.id) }.map { pinBoundingRect($0) })
        rects.append(contentsOf: document.tables.filter { activeTableSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        if document.layoutMode == .whiteboard {
            rects.append(contentsOf: document.pages.filter { activePDFSet.contains($0.id) }.map { whiteboardPDFRect(for: $0).rotatedBounds(by: $0.rotation) })
        }
        let minPDFW: Double = (previousPDFRegion != nil && lassoCombineMode != .replace) ? 6.0 : 14.0
        let minPDFH: Double = (previousPDFRegion != nil && lassoCombineMode != .replace) ? 6.0 : 10.0

        func detectPDFRegion(in bounds: RectD) -> (pageIndex: Int, canvasRect: RectD)? {
            guard bounds.width >= minPDFW, bounds.height >= minPDFH else { return nil }
            for idx in document.pages.indices where document.pages[idx].pdfAssetFilename != nil {
                let page = PDFAndExportManager.pageCanvasRect(in: document, pageIndex: idx)
                guard bounds.intersects(page) else { continue }
                let clip = region.intersection(CanvasInkGeometry.rotated(page, angle: 0), using: .winding)
                guard !clip.isEmpty else { continue }
                let box = CanvasInkGeometry.rect(clip.boundingBoxOfPath)
                guard box.width >= minPDFW, box.height >= minPDFH else { continue }
                if PDFAndExportManager.hasPDFContent(document: document, pageIndex: idx,
                        assetDirectory: assetDirectory, clip: clip) {
                    return (idx, box)
                }
            }
            return nil
        }

        if !rects.isEmpty {
            lassoPDFRegion = nil
        } else if let previous = previousPDFRegion, lassoCombineMode != .replace {
            let page = PDFAndExportManager.pageCanvasRect(in: document, pageIndex: previous.pageIndex)
            let sheet = CanvasInkGeometry.rotated(page, angle: 0)
            let prior = previousContour.count >= 3
                ? CanvasInkGeometry.line(previousContour, closed: true).normalized(using: .evenOdd)
                : CanvasInkGeometry.rotated(previous.canvasRect, angle: 0)
            let current = region.intersection(sheet, using: .winding)
            let combined: CGPath
            if lassoCombineMode == .subtract {
                combined = prior.subtracting(current, using: .winding)
            } else if !current.isEmpty, PDFAndExportManager.hasPDFContent(document: document,
                        pageIndex: previous.pageIndex, assetDirectory: assetDirectory, clip: current) {
                combined = prior.union(current, using: .winding)
            } else {
                combined = prior
            }
            if !combined.isEmpty, PDFAndExportManager.hasPDFContent(document: document,
                    pageIndex: previous.pageIndex, assetDirectory: assetDirectory, clip: combined) {
                lassoPDFRegion = (previous.pageIndex, CanvasInkGeometry.rect(combined.boundingBoxOfPath))
                lassoSelectionPolygon = CanvasInkGeometry.polygon(combined)
            } else {
                lassoPDFRegion = nil
            }
        } else if lassoCombineMode != .subtract {
            lassoPDFRegion = detectPDFRegion(in: polyBounds)
            if let selected = lassoPDFRegion, !styleState.lassoBoxMode {
                let crop = CanvasInkGeometry.rotated(selected.canvasRect, angle: 0)
                lassoSelectionPolygon = CanvasInkGeometry.polygon(region.intersection(crop, using: .winding))
            }
        } else {
            lassoPDFRegion = nil
        }

        var combinedRects = rects
        if let pdfRegion = lassoPDFRegion {
            combinedRects.append(pdfRegion.canvasRect)
        }
        if let first = combinedRects.first {
            var union = first
            for r in combinedRects.dropFirst() { union = union.union(r) }
            lassoSelectionRect = union
            if lassoPDFRegion == nil || !rects.isEmpty { lassoSelectionPolygon.removeAll() }
        } else {
            lassoCombineMode = .replace
            lassoSelectionRect = .zero
            lassoSelectionPolygon.removeAll()
        }
        AppLogManager.shared.logSync(.info, category: "LASSO", "Selected strokes=\(lassoSelectedStrokeIDs.count), shapes=\(lassoSelectedShapeIDs.count), textBoxes=\(lassoSelectedTextBoxIDs.count), images=\(lassoSelectedImageIDs.count), tapes=\(lassoSelectedTapeIDs.count)")
    }

    func commitLassoTranslation() {
        var d = lassoDragTranslationCanvas
        if document.layoutMode != .whiteboard {
            d = clampedLassoDropTranslation(d)
        }
        guard abs(d.x) > 0.5 || abs(d.y) > 0.5 else {
            lassoDragTranslationCanvas = .zero
            if dragBaselinePageCount != nil {
                finalizeAutoPagesAfterMove()
                onSaveDocument(document)
            }
            return
        }
        pushUndoSnapshot()

        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            var updatedDoc = document
            let movedStickerIDs = Set(lassoSelectedStickerIDs)
            let sSet = Set(lassoSelectedStrokeIDs)
            for i in updatedDoc.strokes.indices where sSet.contains(updatedDoc.strokes[i].id) {
                for j in updatedDoc.strokes[i].segments.indices {
                    updatedDoc.strokes[i].segments[j].p0 = updatedDoc.strokes[i].segments[j].p0 + d
                    updatedDoc.strokes[i].segments[j].cp1 = updatedDoc.strokes[i].segments[j].cp1 + d
                    updatedDoc.strokes[i].segments[j].cp2 = updatedDoc.strokes[i].segments[j].cp2 + d
                    updatedDoc.strokes[i].segments[j].p1 = updatedDoc.strokes[i].segments[j].p1 + d
                }
                updatedDoc.strokes[i].recomputeBounds()
                let b = updatedDoc.strokes[i].bounds
                updatedDoc.strokes[i].pageIndex = pageIndex(at: Vec2(b.midX, b.midY))
                StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                    &updatedDoc.strokes[i],
                    in: updatedDoc.stickers,
                    inkZOrder: updatedDoc.inkZOrder,
                    layoutMode: updatedDoc.layoutMode,
                    excluding: movedStickerIDs
                )
            }

            var committedOverrides: [UUID: ShapeObject] = [:]
            let shSet = Set(lassoSelectedShapeIDs)
            for i in updatedDoc.shapes.indices where shSet.contains(updatedDoc.shapes[i].id) && !updatedDoc.shapes[i].isLocked {
                updatedDoc.shapes[i].rect.x += d.x
                updatedDoc.shapes[i].rect.y += d.y
                if let ls = updatedDoc.shapes[i].lineStart, let le = updatedDoc.shapes[i].lineEnd {
                    updatedDoc.shapes[i].lineStart = ls + d
                    updatedDoc.shapes[i].lineEnd = le + d
                }
                if let cp = updatedDoc.shapes[i].controlPoint {
                    updatedDoc.shapes[i].controlPoint = cp + d
                }
                if let way = updatedDoc.shapes[i].orthogonalWaypoints {
                    updatedDoc.shapes[i].orthogonalWaypoints = way.map { $0 + d }
                }
                for eIdx in updatedDoc.shapes[i].erasedPaths.indices {
                    updatedDoc.shapes[i].erasedPaths[eIdx].points = updatedDoc.shapes[i].erasedPaths[eIdx].points.map { $0 + d }
                }
                let shRect = updatedDoc.shapes[i].rect
                updatedDoc.shapes[i].pageIndex = pageIndex(at: Vec2(shRect.midX, shRect.midY))
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &updatedDoc.shapes[i],
                    in: updatedDoc.stickers,
                    layoutMode: updatedDoc.layoutMode,
                    excluding: movedStickerIDs
                )
                committedOverrides[updatedDoc.shapes[i].id] = updatedDoc.shapes[i]
            }

            var committedBoxes: [UUID: RectD] = [:]
            let tbSet = Set(lassoSelectedTextBoxIDs)
            for i in updatedDoc.textBoxes.indices where tbSet.contains(updatedDoc.textBoxes[i].id) && !updatedDoc.textBoxes[i].isLocked {
                updatedDoc.textBoxes[i].rect.x += d.x
                updatedDoc.textBoxes[i].rect.y += d.y
                let tbRect = updatedDoc.textBoxes[i].rect
                updatedDoc.textBoxes[i].pageIndex = pageIndex(at: Vec2(tbRect.midX, tbRect.midY))
                StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                    &updatedDoc.textBoxes[i],
                    in: updatedDoc.stickers,
                    inkZOrder: updatedDoc.inkZOrder,
                    layoutMode: updatedDoc.layoutMode,
                    excluding: movedStickerIDs
                )
                committedBoxes[updatedDoc.textBoxes[i].id] = updatedDoc.textBoxes[i].rect
            }

            var committedImages: [UUID: RectD] = [:]
            let imSet = Set(lassoSelectedImageIDs)
            for i in updatedDoc.images.indices where !updatedDoc.images[i].isLocked && imSet.contains(updatedDoc.images[i].id) {
                var moved = updatedDoc.images[i].rect
                moved.x += d.x
                moved.y += d.y
                let bounded = clampedEmbedRect(moved)
                updatedDoc.images[i].rect = bounded.rect
                updatedDoc.images[i].pageIndex = bounded.pageIndex
                committedImages[updatedDoc.images[i].id] = bounded.rect
            }

            var committedStickers: [UUID: RectD] = [:]
            let stSet = Set(lassoSelectedStickerIDs)
            for i in updatedDoc.stickers.indices where stSet.contains(updatedDoc.stickers[i].id) && !updatedDoc.stickers[i].isLocked {
                var moved = updatedDoc.stickers[i].rect
                moved.x += d.x
                moved.y += d.y
                let bounded = clampedEmbedRect(moved)
                updatedDoc.stickers[i].rect = bounded.rect
                updatedDoc.stickers[i].pageIndex = bounded.pageIndex
                committedStickers[updatedDoc.stickers[i].id] = bounded.rect
            }

            var committedMedia: [UUID: RectD] = [:]
            let mSet = Set(lassoSelectedMediaIDs)
            for i in updatedDoc.mediaEmbeds.indices where mSet.contains(updatedDoc.mediaEmbeds[i].id) && !updatedDoc.mediaEmbeds[i].isLocked {
                var moved = updatedDoc.mediaEmbeds[i].rect
                moved.x += d.x
                moved.y += d.y
                let bounded = clampedEmbedRect(moved)
                updatedDoc.mediaEmbeds[i].rect = bounded.rect
                updatedDoc.mediaEmbeds[i].pageIndex = bounded.pageIndex
                committedMedia[updatedDoc.mediaEmbeds[i].id] = bounded.rect
            }

            let tpSet = Set(lassoSelectedTapeIDs)
            for i in updatedDoc.tapes.indices where tpSet.contains(updatedDoc.tapes[i].id) {
                updatedDoc.tapes[i].start = updatedDoc.tapes[i].start + d
                updatedDoc.tapes[i].end = updatedDoc.tapes[i].end + d
                updatedDoc.tapes[i].points = updatedDoc.tapes[i].points.map { $0 + d }
                let tpMid = (updatedDoc.tapes[i].start + updatedDoc.tapes[i].end) * 0.5
                updatedDoc.tapes[i].pageIndex = pageIndex(at: tpMid)
            }

            let mmSet = Set(lassoSelectedMindMapIDs)
            for i in updatedDoc.mindMaps.indices where mmSet.contains(updatedDoc.mindMaps[i].id) && !updatedDoc.mindMaps[i].isLocked {
                for nIdx in updatedDoc.mindMaps[i].nodes.indices {
                    updatedDoc.mindMaps[i].nodes[nIdx].position = updatedDoc.mindMaps[i].nodes[nIdx].position + d
                }
                if let firstNode = updatedDoc.mindMaps[i].nodes.first {
                    updatedDoc.mindMaps[i].pageIndex = pageIndex(at: firstNode.position)
                }
            }

            let pinSet = Set(lassoSelectedPinIDs)
            for i in updatedDoc.pins.indices where pinSet.contains(updatedDoc.pins[i].id) {
                let nextPos = updatedDoc.pins[i].position + d
                updatedDoc.pins[i].position = nextPos
                updatedDoc.pins[i].pageIndex = pageIndex(at: nextPos)
            }

            var committedTables: [UUID: RectD] = [:]
            let tableSet = Set(lassoSelectedTableIDs)
            for i in updatedDoc.tables.indices where tableSet.contains(updatedDoc.tables[i].id) && !updatedDoc.tables[i].isLocked {
                updatedDoc.tables[i].rect.x += d.x
                updatedDoc.tables[i].rect.y += d.y
                let tableRect = updatedDoc.tables[i].rect
                updatedDoc.tables[i].pageIndex = pageIndex(at: Vec2(tableRect.midX, tableRect.midY))
                committedTables[updatedDoc.tables[i].id] = updatedDoc.tables[i].rect
            }

            var committedPDFs: [UUID: RectD] = [:]
            if updatedDoc.layoutMode == .whiteboard, !lassoSelectedPDFPageIDs.isEmpty {
                let pdfSet = Set(lassoSelectedPDFPageIDs)
                for i in updatedDoc.pages.indices where pdfSet.contains(updatedDoc.pages[i].id) {
                    updatedDoc.pages[i].originX = (updatedDoc.pages[i].originX ?? 0.0) + d.x
                    updatedDoc.pages[i].originY = (updatedDoc.pages[i].originY ?? 0.0) + d.y
                    committedPDFs[updatedDoc.pages[i].id] = whiteboardPDFRect(for: updatedDoc.pages[i])
                }
            }

            lassoCommittedShapeOverrides = committedOverrides
            committedStickerOverrides = committedStickers
            committedTextBoxOverrides = committedBoxes
            committedImageOverrides = committedImages
            committedTableOverrides = committedTables
            committedMediaOverrides = committedMedia
            committedWhiteboardPDFOverrides = committedPDFs
            UniversalConnectorHelper.syncAttachedArrows(in: &updatedDoc, pageIndexForPoint: { pageIndex(at: $0) })
            updatedDoc.modifiedAt = Date()
            document = updatedDoc
            lassoSelectionRect.x += d.x
            lassoSelectionRect.y += d.y
            if var pose = lassoSelectionPose, pose.selection == currentLassoSelectionSets {
                pose.rect.x += d.x
                pose.rect.y += d.y
                lassoSelectionPose = pose
            }
            if !lassoSelectionPolygon.isEmpty {
                lassoSelectionPolygon = lassoSelectionPolygon.map { $0 + d }
            }
            if lassoSelectionRect.width > 0, lassoSelectionRect.height > 0 {
                finalizeAutoPagesAfterMove(touchedMaxY: lassoSelectionRect.maxY)
                committedLassoBoundsOverride = (
                    rect: lassoSelectionRect,
                    selection: currentLassoSelectionSets,
                    expectedModifiedAt: document.modifiedAt
                )
            } else {
                finalizeAutoPagesAfterMove()
                committedLassoBoundsOverride = nil
            }
            lassoDragTranslationCanvas = .zero
            onSaveDocument(document)
        }
        spatialIndex.rebuild(from: document.strokes)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if !committedImageOverrides.isEmpty {
                let byID = Dictionary(document.images.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedImageOverrides {
                    if let cur = byID[id], abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                        committedImageOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedTableOverrides.isEmpty {
                let byID = Dictionary(document.tables.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedTableOverrides {
                    if let cur = byID[id], abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                        committedTableOverrides.removeValue(forKey: id)
                    }
                }
            }
            if let ov = committedLassoBoundsOverride, document.modifiedAt >= ov.expectedModifiedAt {
                committedLassoBoundsOverride = nil
            }
            if !lassoCommittedShapeOverrides.isEmpty {
                let shapeByID = Dictionary(document.shapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in lassoCommittedShapeOverrides {
                    if let cur = shapeByID[id], abs(cur.rect.x - ov.rect.x) < 1e-4 && abs(cur.rect.y - ov.rect.y) < 1e-4 {
                        lassoCommittedShapeOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedStickerOverrides.isEmpty {
                let byID = Dictionary(document.stickers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedStickerOverrides {
                    if let cur = byID[id], abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                        committedStickerOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedTextBoxOverrides.isEmpty {
                let byID = Dictionary(document.textBoxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedTextBoxOverrides {
                    if let cur = byID[id], abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                        committedTextBoxOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedWhiteboardPDFOverrides.isEmpty {
                let byID = Dictionary(document.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedWhiteboardPDFOverrides {
                    if let cur = byID[id], abs((cur.originX ?? 0.0) - ov.x) < 1e-4 && abs((cur.originY ?? 0.0) - ov.y) < 1e-4 {
                        committedWhiteboardPDFOverrides.removeValue(forKey: id)
                    }
                }
            }
        }
    }

    func recomputeLassoSelectionBounds(in sourceDoc: VeritasDocument? = nil) {
        let doc = sourceDoc ?? document
        var rects: [RectD] = []
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        rects.append(contentsOf: doc.strokes.filter { sSet.contains($0.id) }.map(CanvasInkGeometry.visibleBounds))
        rects.append(contentsOf: doc.shapes.filter { shSet.contains($0.id) }.map { CanvasSelectionTransforms.tightBoundingRect(for: $0) })
        rects.append(contentsOf: doc.textBoxes.filter { tbSet.contains($0.id) }.map { effectiveTextHitRect(for: $0) })
        rects.append(contentsOf: doc.images.filter { imSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let pdfSet = Set(lassoSelectedPDFPageIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        let tableSet = Set(lassoSelectedTableIDs)
        rects.append(contentsOf: doc.stickers.filter { stSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        rects.append(contentsOf: doc.mediaEmbeds.filter { mSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        rects.append(contentsOf: doc.tapes.filter { tpSet.contains($0.id) }.map { tapeBoundingRect($0) })
        rects.append(contentsOf: doc.mindMaps.filter { mmSet.contains($0.id) }.map { mindMapBoundingRect($0) })
        rects.append(contentsOf: doc.pins.filter { pinSet.contains($0.id) }.map { pinBoundingRect($0) })
        rects.append(contentsOf: doc.tables.filter { tableSet.contains($0.id) }.map { $0.rect.rotatedBounds(by: $0.rotation) })
        if doc.layoutMode == .whiteboard {
            rects.append(contentsOf: doc.pages.filter { pdfSet.contains($0.id) }.map { whiteboardPDFRect(for: $0).rotatedBounds(by: $0.rotation) })
        }
        if let pdfReg = lassoPDFRegion {
            rects.append(pdfReg.canvasRect)
        }
        if let first = rects.first {
            var u = first
            for r in rects.dropFirst() { u = u.union(r) }
            lassoSelectionRect = u
        } else {
            lassoSelectionRect = .zero
        }
        if lassoSelectionPose?.selection != currentLassoSelectionSets {
            lassoSelectionPose = nil
        }
        lassoSelectionPolygon.removeAll()
    }

    func mirrorLassoSelection(horizontal: Bool) {
        guard lassoSelectionRect.width > 0 else { return }
        pushUndoSnapshot()
        let cx = lassoSelectionRect.midX
        let cy = lassoSelectionRect.midY
        func reflect(_ p: Vec2) -> Vec2 {
            horizontal ? Vec2(2 * cx - p.x, p.y) : Vec2(p.x, 2 * cy - p.y)
        }
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].p0 = reflect(document.strokes[i].segments[j].p0)
                document.strokes[i].segments[j].cp1 = reflect(document.strokes[i].segments[j].cp1)
                document.strokes[i].segments[j].cp2 = reflect(document.strokes[i].segments[j].cp2)
                document.strokes[i].segments[j].p1 = reflect(document.strokes[i].segments[j].p1)
            }
            document.strokes[i].recomputeBounds()
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            let old = document.shapes[i].rect
            if horizontal {
                document.shapes[i].rect.x = 2 * cx - old.maxX
            } else {
                document.shapes[i].rect.y = 2 * cy - old.maxY
            }
            if let ls = document.shapes[i].lineStart, let le = document.shapes[i].lineEnd {
                document.shapes[i].lineStart = reflect(ls)
                document.shapes[i].lineEnd = reflect(le)
            }
            if let cp = document.shapes[i].controlPoint {
                document.shapes[i].controlPoint = reflect(cp)
            }
            if let way = document.shapes[i].orthogonalWaypoints {
                document.shapes[i].orthogonalWaypoints = way.map { reflect($0) }
            }
            for eIdx in document.shapes[i].erasedPaths.indices {
                document.shapes[i].erasedPaths[eIdx].points = document.shapes[i].erasedPaths[eIdx].points.map { reflect($0) }
            }
            if let verts = document.shapes[i].customVertices {
                document.shapes[i].customVertices = verts.map { horizontal ? Vec2(1.0 - $0.x, $0.y) : Vec2($0.x, 1.0 - $0.y) }
            }
            if let holes = document.shapes[i].customHoles {
                document.shapes[i].customHoles = holes.map { $0.map { horizontal ? Vec2(1.0 - $0.x, $0.y) : Vec2($0.x, 1.0 - $0.y) } }
            }
            document.shapes[i].rotation = horizontal ? -document.shapes[i].rotation : (.pi - document.shapes[i].rotation)
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].start = reflect(document.tapes[i].start)
            document.tapes[i].end = reflect(document.tapes[i].end)
            document.tapes[i].points = document.tapes[i].points.map { reflect($0) }
        }
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { reflect($0) }
        }
        if var pose = lassoSelectionPose, pose.selection == currentLassoSelectionSets {
            let old = pose.rect
            if horizontal {
                pose.rect.x = 2 * cx - old.maxX
            } else {
                pose.rect.y = 2 * cy - old.maxY
            }
            pose.angle = horizontal ? -pose.angle : (.pi - pose.angle)
            lassoSelectionPose = pose
        }
        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func rotateLassoSelection(by radians: Double) {
        guard lassoSelectionRect.width > 0 else { return }
        pushUndoSnapshot()
        let cx = lassoSelectionRect.midX
        let cy = lassoSelectionRect.midY
        let c = cos(radians)
        let s = sin(radians)
        func rotPt(_ p: Vec2) -> Vec2 {
            let dx = p.x - cx, dy = p.y - cy
            return Vec2(cx + dx * c - dy * s, cy + dx * s + dy * c)
        }
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].p0 = rotPt(document.strokes[i].segments[j].p0)
                document.strokes[i].segments[j].cp1 = rotPt(document.strokes[i].segments[j].cp1)
                document.strokes[i].segments[j].cp2 = rotPt(document.strokes[i].segments[j].cp2)
                document.strokes[i].segments[j].p1 = rotPt(document.strokes[i].segments[j].p1)
            }
            document.strokes[i].recomputeBounds()
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            let center = Vec2(document.shapes[i].rect.midX, document.shapes[i].rect.midY)
            let movedCenter = rotPt(center)
            document.shapes[i].rect.x = movedCenter.x - document.shapes[i].rect.width * 0.5
            document.shapes[i].rect.y = movedCenter.y - document.shapes[i].rect.height * 0.5
            if let ls = document.shapes[i].lineStart, let le = document.shapes[i].lineEnd {
                document.shapes[i].lineStart = rotPt(ls)
                document.shapes[i].lineEnd = rotPt(le)
            }
            if let cp = document.shapes[i].controlPoint {
                document.shapes[i].controlPoint = rotPt(cp)
            }
            if document.shapes[i].kind == .orthogonalArrow {
                // Rotated elbows are no longer axis-aligned; let the router regenerate cleanly.
                document.shapes[i].orthogonalWaypoints = nil
            }
            for eIdx in document.shapes[i].erasedPaths.indices {
                document.shapes[i].erasedPaths[eIdx].points = document.shapes[i].erasedPaths[eIdx].points.map { rotPt($0) }
            }
            document.shapes[i].rotation += radians
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].start = rotPt(document.tapes[i].start)
            document.tapes[i].end = rotPt(document.tapes[i].end)
            document.tapes[i].points = document.tapes[i].points.map { rotPt($0) }
        }
        let tbSet = Set(lassoSelectedTextBoxIDs)
        for i in document.textBoxes.indices where tbSet.contains(document.textBoxes[i].id) && !document.textBoxes[i].isLocked {
            let center = Vec2(document.textBoxes[i].rect.midX, document.textBoxes[i].rect.midY)
            let movedCenter = rotPt(center)
            document.textBoxes[i].rect.x = movedCenter.x - document.textBoxes[i].rect.width * 0.5
            document.textBoxes[i].rect.y = movedCenter.y - document.textBoxes[i].rect.height * 0.5
            document.textBoxes[i].rotation += radians
        }
        let imSet = Set(lassoSelectedImageIDs)
        for i in document.images.indices where !document.images[i].isLocked && imSet.contains(document.images[i].id) {
            let center = Vec2(document.images[i].rect.midX, document.images[i].rect.midY)
            let movedCenter = rotPt(center)
            document.images[i].rect.x = movedCenter.x - document.images[i].rect.width * 0.5
            document.images[i].rect.y = movedCenter.y - document.images[i].rect.height * 0.5
            document.images[i].rotation += radians
        }
        // Stickers rotate about their own rect center; attached ink/text/shapes that are
        // NOT part of the selection follow the sticker so nothing is left behind.
        let stSet = Set(lassoSelectedStickerIDs)
        for i in document.stickers.indices where stSet.contains(document.stickers[i].id) && !document.stickers[i].isLocked {
            let center = Vec2(document.stickers[i].rect.midX, document.stickers[i].rect.midY)
            let movedCenter = rotPt(center)
            document.stickers[i].rect.x = movedCenter.x - document.stickers[i].rect.width * 0.5
            document.stickers[i].rect.y = movedCenter.y - document.stickers[i].rect.height * 0.5
            document.stickers[i].rotation += radians
            if isPaperCanvasSticker(document.stickers[i]) {
                // Rotate attached children about the same lasso pivot the sticker uses,
                // so a rigid sticker + its attached ink/text rotate together.
                _ = rotateStickerAttachedChildren(
                    in: &document,
                    stickerID: document.stickers[i].id,
                    deltaAngle: radians,
                    center: Vec2(cx, cy),
                    skipStrokeIDs: sSet,
                    skipShapeIDs: shSet,
                    skipTextBoxIDs: tbSet
                )
            }
        }
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { rotPt($0) }
        }
        if var pose = lassoSelectionPose, pose.selection == currentLassoSelectionSets {
            let center = Vec2(pose.rect.midX, pose.rect.midY)
            let moved = rotPt(center)
            pose.rect.x = moved.x - pose.rect.width * 0.5
            pose.rect.y = moved.y - pose.rect.height * 0.5
            pose.angle += radians
            lassoSelectionPose = pose
        }
        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func copyLassoSelection() {
        if lassoPDFRegion != nil, currentLassoSelectionSets.isEmpty {
            copyExcerptToClipboard(kind: .visualSnapshot)
            return
        }
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        copiedLassoPayload = VeritasEditorClipboard.LassoBundle(
            strokes: document.strokes.filter { sSet.contains($0.id) },
            shapes: document.shapes.filter { shSet.contains($0.id) },
            textBoxes: document.textBoxes.filter { tbSet.contains($0.id) },
            images: document.images.filter { imSet.contains($0.id) },
            stickers: document.stickers.filter { stSet.contains($0.id) },
            mediaEmbeds: document.mediaEmbeds.filter { mSet.contains($0.id) },
            tapes: document.tapes.filter { tpSet.contains($0.id) },
            mindMaps: document.mindMaps.filter { mmSet.contains($0.id) },
            pins: document.pins.filter { pinSet.contains($0.id) }
        )
        onShowToast("Copied")
    }

    func cutLassoSelection() {
        copyLassoSelection()
        // Tables are not part of the Codable lasso clipboard payload, so a Cut
        // must never remove them (they would disappear without being pastable).
        // Keep them selected and only delete the clipboard-capable elements.
        let retainedTableIDs = lassoSelectedTableIDs
        lassoSelectedTableIDs = []
        deleteLassoSelection()
        if !retainedTableIDs.isEmpty {
            lassoSelectedTableIDs = retainedTableIDs
            recomputeLassoSelectionBounds()
        }
        onShowToast("Cut (1-finger tap anywhere to Paste)")
    }

    func pasteLassoSelection() {
        pasteLassoPayload(offset: Vec2(32, 32))
    }

    var canPasteClipboardContent: Bool {
        if copiedLassoPayload != nil || copiedTextBoxPayload != nil { return true }
        if UIPasteboard.general.hasImages { return true }
        if let str = UIPasteboard.general.string,
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    func pasteClipboardAtCanvasPoint(_ targetPt: Vec2) {
        pendingPasteCanvasPoint = nil
        let clipboard = VeritasEditorClipboard.shared
        let systemClipboardNewer = (UIPasteboard.general.changeCount != clipboard.lastCopiedChangeCount)

        func pasteLassoBundleIfPresent() -> Bool {
            guard let payload = copiedLassoPayload else { return false }
            var rects: [RectD] = payload.strokes.map(\.bounds)
            rects.append(contentsOf: payload.shapes.map(\.rect))
            rects.append(contentsOf: payload.textBoxes.map(\.rect))
            rects.append(contentsOf: payload.images.map(\.rect))
            rects.append(contentsOf: payload.stickers.map(\.rect))
            rects.append(contentsOf: payload.mediaEmbeds.map(\.rect))
            rects.append(contentsOf: payload.tapes.map { tapeBoundingRect($0) })
            rects.append(contentsOf: payload.mindMaps.map { mindMapBoundingRect($0) })
            rects.append(contentsOf: payload.pins.map { pinBoundingRect($0) })
            guard let first = rects.first else { return false }
            let u = rects.dropFirst().reduce(first) { $0.union($1) }
            let delta = Vec2(targetPt.x - u.midX, targetPt.y - u.midY)
            pasteLassoPayload(offset: delta)
            return true
        }

        func pasteCopiedBoxIfPresent() -> Bool {
            guard var pastedBox = copiedTextBoxPayload else { return false }
            pushUndoSnapshot()
            pastedBox.id = UUID()
            let pIdx = pageIndex(at: targetPt)
            let rawRect = RectD(
                x: targetPt.x - pastedBox.rect.width * 0.25,
                y: targetPt.y - pastedBox.rect.height * 0.5,
                width: pastedBox.rect.width,
                height: pastedBox.rect.height
            )
            let clamped = clampedEmbedRect(rawRect, preferredPageIndex: pIdx)
            pastedBox.rect = clamped.rect
            pastedBox.pageIndex = clamped.pageIndex
            pastedBox.isLocked = false
            pastedBox.parentStickerID = nil
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &pastedBox,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode
            )
            document.textBoxes.append(pastedBox)
            appendPageIfTouchedLastPage(pageIndex: pastedBox.pageIndex)
            selectedTextBoxID = pastedBox.id
            document.modifiedAt = Date()
            onSaveDocument(document)
            onShowToast("Pasted text box")
            return true
        }

        if !systemClipboardNewer {
            if clipboard.lastInternalCopyKind == .lasso, pasteLassoBundleIfPresent() { return }
            if clipboard.lastInternalCopyKind == .textBox, pasteCopiedBoxIfPresent() { return }
        }

        if let text = UIPasteboard.general.string,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let pIdx = pageIndex(at: targetPt)
            let pageW = document.layoutMode == .whiteboard
                ? 560.0
                : (document.pages.indices.contains(pIdx) ? document.pages[pIdx].width : 612.0)
            let fontSize = max(12.0, document.defaultFontSize)
            let boxW = min(360.0, max(180.0, pageW * 0.6))
            let measured = (text as NSString).boundingRect(
                with: CGSize(width: max(80, boxW - 20), height: 1800),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: CGFloat(fontSize))],
                context: nil
            )
            let boxH = min(560.0, max(44.0, ceil(Double(measured.height)) + 24.0))
            let rawRect = RectD(
                x: targetPt.x - boxW * 0.5,
                y: targetPt.y - boxH * 0.5,
                width: boxW,
                height: boxH
            )
            let clamped = clampedEmbedRect(rawRect, preferredPageIndex: pIdx)
            pushUndoSnapshot()
            var newBox = NoteTextBox(
                rect: clamped.rect,
                text: text,
                fontSize: fontSize,
                color: contrastingTextColorForStorage(atPageIndex: clamped.pageIndex),
                isRTL: false,
                narrowMargins: document.narrowMargins,
                pageIndex: clamped.pageIndex
            )
            newBox.authoredPaperDark = isPageBackgroundDark(atPageIndex: clamped.pageIndex)
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &newBox,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode
            )
            document.textBoxes.append(newBox)
            appendPageIfTouchedLastPage(pageIndex: clamped.pageIndex)
            selectedTextBoxID = newBox.id
            document.modifiedAt = Date()
            scheduleOCRAndSave(pageIndex: clamped.pageIndex)
            onShowToast("Pasted text")
            return
        }

        if let img = UIPasteboard.general.image {
            insertImageIntoCurrentNote(img, at: targetPt)
            return
        }

        if pasteLassoBundleIfPresent() { return }
        _ = pasteCopiedBoxIfPresent()
    }

    func pasteLassoPayload(offset off: Vec2) {
        guard let payload = copiedLassoPayload else { return }
        pushUndoSnapshot()
        var newStrokeIDs: [UUID] = []
        var newShapeIDs: [UUID] = []
        var newBoxIDs: [UUID] = []
        var newImageIDs: [UUID] = []
        var newStickerIDs: [UUID] = []
        var newMediaIDs: [UUID] = []
        var newTapeIDs: [UUID] = []

        var stickerIDMap: [UUID: UUID] = [:]
        var groupIDMap: [UUID: UUID] = [:]
        func remappedGroup(_ gid: UUID?) -> UUID? {
            guard let gid else { return nil }
            if let existing = groupIDMap[gid] { return existing }
            let fresh = UUID()
            groupIDMap[gid] = fresh
            return fresh
        }
        for var st in payload.stickers {
            let oldID = st.id
            st.id = UUID()
            st.groupID = remappedGroup(st.groupID)
            stickerIDMap[oldID] = st.id
            st.rect.x += off.x; st.rect.y += off.y
            st.pageIndex = pageIndex(at: Vec2(st.rect.midX, st.rect.midY))
            document.stickers.append(st)
            newStickerIDs.append(st.id)
        }
        for var s in payload.strokes {
            s.id = UUID()
            s.groupID = remappedGroup(s.groupID)
            s.parentStickerID = s.parentStickerID.flatMap { stickerIDMap[$0] }
            for j in s.segments.indices {
                s.segments[j].p0 = s.segments[j].p0 + off
                s.segments[j].cp1 = s.segments[j].cp1 + off
                s.segments[j].cp2 = s.segments[j].cp2 + off
                s.segments[j].p1 = s.segments[j].p1 + off
            }
            s.recomputeBounds()
            s.pageIndex = pageIndex(at: Vec2(s.bounds.midX, s.bounds.midY))
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &s,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.strokes.append(s)
            newStrokeIDs.append(s.id)
        }
        for var sh in payload.shapes {
            sh.id = UUID()
            sh.startAttachment = nil
            sh.endAttachment = nil
            sh.groupID = remappedGroup(sh.groupID)
            sh.parentStickerID = sh.parentStickerID.flatMap { stickerIDMap[$0] }
            sh.rect.x += off.x; sh.rect.y += off.y
            if let ls = sh.lineStart, let le = sh.lineEnd {
                sh.lineStart = ls + off; sh.lineEnd = le + off
            }
            if let cp = sh.controlPoint {
                sh.controlPoint = cp + off
            }
            if let way = sh.orthogonalWaypoints {
                sh.orthogonalWaypoints = way.map { $0 + off }
            }
            for idx in sh.erasedPaths.indices {
                sh.erasedPaths[idx].points = sh.erasedPaths[idx].points.map { $0 + off }
            }
            sh.pageIndex = pageIndex(at: Vec2(sh.rect.midX, sh.rect.midY))
            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                &sh,
                in: document.stickers,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.shapes.append(sh)
            newShapeIDs.append(sh.id)
        }
        for var tb in payload.textBoxes {
            tb.id = UUID()
            tb.groupID = remappedGroup(tb.groupID)
            tb.parentStickerID = tb.parentStickerID.flatMap { stickerIDMap[$0] }
            tb.rect.x += off.x; tb.rect.y += off.y
            tb.pageIndex = pageIndex(at: Vec2(tb.rect.midX, tb.rect.midY))
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &tb,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.textBoxes.append(tb)
            newBoxIDs.append(tb.id)
        }
        for var im in payload.images {
            im.id = UUID()
            im.groupID = remappedGroup(im.groupID)
            im.rect.x += off.x; im.rect.y += off.y
            im.pageIndex = pageIndex(at: Vec2(im.rect.midX, im.rect.midY))
            document.images.append(im)
            newImageIDs.append(im.id)
        }
        for var m in payload.mediaEmbeds {
            m.id = UUID()
            m.groupID = remappedGroup(m.groupID)
            m.rect.x += off.x; m.rect.y += off.y
            m.pageIndex = pageIndex(at: Vec2(m.rect.midX, m.rect.midY))
            document.mediaEmbeds.append(m)
            newMediaIDs.append(m.id)
        }
        for var tp in payload.tapes {
            tp.id = UUID()
            tp.groupID = remappedGroup(tp.groupID)
            tp.start = tp.start + off
            tp.end = tp.end + off
            tp.points = tp.points.map { $0 + off }
            let tpMid = (tp.start + tp.end) * 0.5
            tp.pageIndex = pageIndex(at: tpMid)
            document.tapes.append(tp)
            newTapeIDs.append(tp.id)
        }
        var newMindMapIDs: [UUID] = []
        for var mm in payload.mindMaps {
            mm.id = UUID()
            mm.groupID = remappedGroup(mm.groupID)
            var nodeIDMap: [UUID: UUID] = [:]
            for n in mm.nodes { nodeIDMap[n.id] = UUID() }
            for i in mm.nodes.indices {
                mm.nodes[i].id = nodeIDMap[mm.nodes[i].id] ?? UUID()
                mm.nodes[i].parentId = mm.nodes[i].parentId.flatMap { nodeIDMap[$0] }
                mm.nodes[i].position = mm.nodes[i].position + off
            }
            mm.isLocked = false
            document.mindMaps.append(mm)
            newMindMapIDs.append(mm.id)
        }
        for var pin in payload.pins {
            pin.id = UUID()
            pin.groupID = remappedGroup(pin.groupID)
            pin.position = pin.position + off
            pin.pageIndex = pageIndex(at: pin.position)
            document.pins.append(pin)
        }
        lassoSelectedStrokeIDs = newStrokeIDs
        lassoSelectedShapeIDs = newShapeIDs
        lassoSelectedTextBoxIDs = newBoxIDs
        lassoSelectedImageIDs = newImageIDs
        lassoSelectedStickerIDs = newStickerIDs
        lassoSelectedMediaIDs = newMediaIDs
        lassoSelectedTapeIDs = newTapeIDs
        lassoSelectedMindMapIDs = newMindMapIDs
        lassoSelectedPinIDs = []
        lassoSelectionPolygon = []
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Pasted")
    }

    func recolorLassoSelection(_ newColor: ColorRGBA) {
        pushUndoSnapshot()
        let canonical = canonicalColorForStorage(newColor)
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            document.strokes[i].color = canonical
            document.strokes[i].colorMode = nil
            document.strokes[i].authoredPaperDark = document.paperColor.isDarkPaper
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].strokeColor = canonical
            document.shapes[i].authoredPaperDark = document.paperColor.isDarkPaper
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].color = newColor
        }
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func updateLassoStrokeOpacity(_ opacity: Double, commitSave: Bool) {
        let clamped = max(0.05, min(1.0, opacity))
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            document.strokes[i].color = document.strokes[i].color.withAlpha(clamped)
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].strokeColor = document.shapes[i].strokeColor.withAlpha(clamped)
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].color = document.tapes[i].color.withAlpha(clamped)
        }
        document.modifiedAt = Date()
        if commitSave {
            spatialIndex.rebuild(from: document.strokes)
            onSaveDocument(document)
        } else if !sSet.isEmpty {
            for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
                spatialIndex.remove(id: document.strokes[i].id)
                spatialIndex.insert(document.strokes[i])
            }
            canvasStructureNonce += 1
        }
    }

    func resizeLassoSelectionWidth(_ newWidth: Double, commitSave: Bool = true) {
        let clampedW = max(0.75, min(40.0, newWidth))
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            let oldBase = max(document.strokes[i].baseWidth, 0.5)
            let ratio = clampedW / oldBase
            document.strokes[i].baseWidth = clampedW
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].width0 *= ratio
                document.strokes[i].segments[j].width1 *= ratio
            }
            document.strokes[i].recomputeBounds()
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].strokeWidth = clampedW
        }
        document.modifiedAt = Date()
        if commitSave {
            spatialIndex.rebuild(from: document.strokes)
            onSaveDocument(document)
        } else if !sSet.isEmpty {
            for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
                spatialIndex.remove(id: document.strokes[i].id)
                spatialIndex.insert(document.strokes[i])
            }
            canvasStructureNonce += 1
        }
    }

    func recolorLassoShapeFill(_ fillColor: ColorRGBA?) {
        guard !lassoSelectedShapeIDs.isEmpty else { return }
        pushUndoSnapshot()
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].fillColor = fillColor
            document.shapes[i].authoredPaperDark = document.paperColor.isDarkPaper
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func updateLassoShapeFillOpacity(_ opacity: Double, commitSave: Bool) {
        guard !lassoSelectedShapeIDs.isEmpty else { return }
        let clamped = max(0.05, min(1.0, opacity))
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            let base = document.shapes[i].fillColor ?? document.shapes[i].strokeColor
            document.shapes[i].fillColor = ColorRGBA(r: base.r, g: base.g, b: base.b, a: clamped)
        }
        document.modifiedAt = Date()
        if commitSave {
            onSaveDocument(document)
        }
    }

    func tapePatternTitle(_ pattern: TapePatternStyle) -> String {
        switch pattern {
        case .solid: return "Solid"
        case .diagonalStripes: return "Diagonal Stripes"
        case .checkerboard: return "Checkerboard"
        case .dots: return "Dots"
        case .crosshatch: return "Crosshatch"
        }
    }

    func setLassoTapePattern(_ pattern: TapePatternStyle) {
        guard !lassoSelectedTapeIDs.isEmpty else { return }
        pushUndoSnapshot()
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].pattern = pattern
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func resizeLassoTapeWidth(_ thickness: Double, commitSave: Bool) {
        guard !lassoSelectedTapeIDs.isEmpty else { return }
        let clamped = max(4.0, min(64.0, thickness))
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].thickness = clamped
        }
        document.modifiedAt = Date()
        if commitSave {
            onSaveDocument(document)
        }
    }

    func duplicateLassoSelection() {
        pushUndoSnapshot()
        let offset = Vec2(28, 28)
        var newStrokes: [UUID] = []
        var newShapes: [UUID] = []
        var newBoxes: [UUID] = []
        var newImages: [UUID] = []
        var newStickers: [UUID] = []
        var newMedia: [UUID] = []
        var newTapes: [UUID] = []
        var newMindMaps: [UUID] = []

        var stickerIDMap: [UUID: UUID] = [:]
        var groupIDMap: [UUID: UUID] = [:]
        func remappedGroup(_ gid: UUID?) -> UUID? {
            guard let gid else { return nil }
            if let existing = groupIDMap[gid] { return existing }
            let fresh = UUID()
            groupIDMap[gid] = fresh
            return fresh
        }
        let stSet = Set(lassoSelectedStickerIDs)
        for st in document.stickers where stSet.contains(st.id) {
            var copy = st
            copy.id = UUID()
            copy.groupID = remappedGroup(st.groupID)
            stickerIDMap[st.id] = copy.id
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            document.stickers.append(copy)
            newStickers.append(copy.id)
        }

        let sSet = Set(lassoSelectedStrokeIDs)
        for stroke in document.strokes where sSet.contains(stroke.id) {
            var copy = stroke
            copy.id = UUID()
            copy.groupID = remappedGroup(stroke.groupID)
            copy.parentStickerID = stroke.parentStickerID.flatMap { stickerIDMap[$0] }
            for j in copy.segments.indices {
                copy.segments[j].p0 = copy.segments[j].p0 + offset
                copy.segments[j].cp1 = copy.segments[j].cp1 + offset
                copy.segments[j].cp2 = copy.segments[j].cp2 + offset
                copy.segments[j].p1 = copy.segments[j].p1 + offset
            }
            copy.recomputeBounds()
            document.strokes.append(copy)
            newStrokes.append(copy.id)
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for shape in document.shapes where shSet.contains(shape.id) {
            var copy = shape
            copy.id = UUID()
            copy.startAttachment = nil
            copy.endAttachment = nil
            copy.groupID = remappedGroup(shape.groupID)
            copy.parentStickerID = shape.parentStickerID.flatMap { stickerIDMap[$0] }
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            if let ls = copy.lineStart, let le = copy.lineEnd {
                copy.lineStart = ls + offset; copy.lineEnd = le + offset
            }
            if let cp = copy.controlPoint {
                copy.controlPoint = cp + offset
            }
            if let way = copy.orthogonalWaypoints {
                copy.orthogonalWaypoints = way.map { $0 + offset }
            }
            for eIdx in copy.erasedPaths.indices {
                copy.erasedPaths[eIdx].points = copy.erasedPaths[eIdx].points.map { $0 + offset }
            }
            document.shapes.append(copy)
            newShapes.append(copy.id)
        }
        let tbSet = Set(lassoSelectedTextBoxIDs)
        for box in document.textBoxes where tbSet.contains(box.id) {
            var copy = box
            copy.id = UUID()
            copy.groupID = remappedGroup(box.groupID)
            copy.parentStickerID = box.parentStickerID.flatMap { stickerIDMap[$0] }
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            document.textBoxes.append(copy)
            newBoxes.append(copy.id)
        }
        let imSet = Set(lassoSelectedImageIDs)
        for im in document.images where imSet.contains(im.id) {
            var copy = im
            copy.id = UUID()
            copy.groupID = remappedGroup(im.groupID)
            copy.rect.x += offset.x; copy.rect.y += offset.y
            document.images.append(copy)
            newImages.append(copy.id)
        }
        let mSet = Set(lassoSelectedMediaIDs)
        for m in document.mediaEmbeds where mSet.contains(m.id) {
            var copy = m
            copy.id = UUID()
            copy.groupID = remappedGroup(m.groupID)
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            document.mediaEmbeds.append(copy)
            newMedia.append(copy.id)
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for tp in document.tapes where tpSet.contains(tp.id) {
            var copy = tp
            copy.id = UUID()
            copy.groupID = remappedGroup(tp.groupID)
            copy.start = copy.start + offset
            copy.end = copy.end + offset
            copy.points = copy.points.map { $0 + offset }
            document.tapes.append(copy)
            newTapes.append(copy.id)
        }
        let mmSet = Set(lassoSelectedMindMapIDs)
        for mm in document.mindMaps where mmSet.contains(mm.id) {
            var copy = mm
            copy.id = UUID()
            copy.groupID = remappedGroup(mm.groupID)
            var nodeMap: [UUID: UUID] = [:]
            for n in copy.nodes { nodeMap[n.id] = UUID() }
            for i in copy.nodes.indices {
                copy.nodes[i].id = nodeMap[copy.nodes[i].id] ?? UUID()
                copy.nodes[i].parentId = copy.nodes[i].parentId.flatMap { nodeMap[$0] }
                copy.nodes[i].position = copy.nodes[i].position + offset
            }
            copy.isLocked = false
            document.mindMaps.append(copy)
            newMindMaps.append(copy.id)
        }
        let pinSet = Set(lassoSelectedPinIDs)
        for p in document.pins where pinSet.contains(p.id) {
            var copy = p
            copy.id = UUID()
            copy.groupID = remappedGroup(p.groupID)
            copy.position = copy.position + offset
            copy.pageIndex = pageIndex(at: copy.position)
            document.pins.append(copy)
        }

        lassoSelectedStrokeIDs = newStrokes
        lassoSelectedShapeIDs = newShapes
        lassoSelectedTextBoxIDs = newBoxes
        lassoSelectedImageIDs = newImages
        lassoSelectedStickerIDs = newStickers
        lassoSelectedMediaIDs = newMedia
        lassoSelectedTapeIDs = newTapes
        lassoSelectedMindMapIDs = newMindMaps
        lassoSelectedPinIDs = []
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { $0 + offset }
        }
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Duplicated")
    }

    func selectGroupAsLasso(_ groupID: UUID) {
        let sel = CanvasSelectionTransforms.selectionForGroupIDs([groupID], in: document)
        guard !sel.isEmpty else { return }
        clearLassoSelection()
        selectedShapeID = nil
        selectedTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        selectedWhiteboardPDFPageID = nil
        editingTextBoxID = nil
        editingShapeLabelID = nil
        lassoSelectedStrokeIDs = Array(sel.strokes)
        lassoSelectedShapeIDs = Array(sel.shapes)
        lassoSelectedTextBoxIDs = Array(sel.textBoxes)
        lassoSelectedImageIDs = Array(sel.images)
        lassoSelectedStickerIDs = Array(sel.stickers)
        lassoSelectedMediaIDs = Array(sel.mediaEmbeds)
        lassoSelectedTapeIDs = Array(sel.tapes)
        lassoSelectedMindMapIDs = Array(sel.mindMaps)
        lassoSelectedPinIDs = []
        lassoSelectedTableIDs = Array(sel.tables)
        lassoSelectedPDFPageIDs = Array(sel.whiteboardPDFPages)
        lassoSelectionPolygon = []
        recomputeLassoSelectionBounds()
    }

    /// Unifies tap-to-select with the Lasso tool: selecting a single object populates the SAME lasso
    /// selection sets, so the identical lasso action pill and direct-drag movement appear instead of a
    /// separate per-type pill. Callers pass exactly one non-nil element. Only invoked on a finger
    /// single-tap, i.e. never while actively drawing ink / creating shapes.
    func selectElementAsLasso(
        strokeID: UUID? = nil,
        shapeID: UUID? = nil,
        textBoxID: UUID? = nil,
        imageID: UUID? = nil,
        stickerID: UUID? = nil,
        mediaID: UUID? = nil,
        pdfPageID: UUID? = nil,
        tapeID: UUID? = nil,
        tableID: UUID? = nil,
        mindMapID: UUID? = nil,
        pinID: UUID? = nil
    ) {
        if let imageID, document.images.contains(where: { $0.id == imageID && $0.isLocked }) { return }
        if let mediaID, document.mediaEmbeds.contains(where: { $0.id == mediaID && $0.isLocked }) { return }
        clearLassoSelection()
        selectedShapeID = nil
        editingShapeLabelID = nil
        selectedTextBoxID = nil
        editingTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        selectedWhiteboardPDFPageID = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        editingPinID = nil
        lassoSelectedStrokeIDs = strokeID.map { [$0] } ?? []
        lassoSelectedShapeIDs = shapeID.map { [$0] } ?? []
        lassoSelectedTextBoxIDs = textBoxID.map { [$0] } ?? []
        lassoSelectedImageIDs = imageID.map { [$0] } ?? []
        lassoSelectedStickerIDs = stickerID.map { [$0] } ?? []
        lassoSelectedMediaIDs = mediaID.map { [$0] } ?? []
        lassoSelectedPDFPageIDs = pdfPageID.map { [$0] } ?? []
        lassoSelectedTapeIDs = tapeID.map { [$0] } ?? []
        lassoSelectedTableIDs = tableID.map { [$0] } ?? []
        lassoSelectedMindMapIDs = mindMapID.map { [$0] } ?? []
        lassoSelectedPinIDs = []
        lassoSelectionPolygon = []
        recomputeLassoSelectionBounds()
    }

    /// Identifies a lone selected element so the unified lasso pill can surface the few type-specific
    /// actions (Edit Text / Edit Label / Open / PDF page / Lock) that used to live in per-type pills.
    enum LassoSingleKind { case stroke, shape, textBox, image, sticker, media, tape, table, pdfPage, mindMap, pin }

    var singleSelectedElement: (kind: LassoSingleKind, id: UUID)? {
        let sel = currentLassoSelectionSets
        guard sel.count == 1 else { return nil }
        if let id = sel.strokes.first { return (.stroke, id) }
        if let id = sel.shapes.first { return (.shape, id) }
        if let id = sel.textBoxes.first { return (.textBox, id) }
        if let id = sel.images.first { return (.image, id) }
        if let id = sel.stickers.first { return (.sticker, id) }
        if let id = sel.mediaEmbeds.first { return (.media, id) }
        if let id = sel.tapes.first { return (.tape, id) }
        if let id = sel.tables.first { return (.table, id) }
        if let id = sel.whiteboardPDFPages.first { return (.pdfPage, id) }
        if let id = sel.mindMaps.first { return (.mindMap, id) }
        if let id = sel.pins.first { return (.pin, id) }
        return nil
    }

    func groupPrimaryLassoSelection() {
        let sel = currentLassoSelectionSets
        guard sel.count >= 2 else { return }
        pushUndoSnapshot()
        let newGroupID = UUID()
        CanvasSelectionTransforms.assignGroupID(newGroupID, to: sel, in: &document)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Grouped objects")
    }

    func ungroupPrimaryLassoSelection() {
        let sel = currentLassoSelectionSets
        let gIDs = CanvasSelectionTransforms.distinctGroupIDs(in: document, selection: sel)
        guard !gIDs.isEmpty else { return }
        let fullGroupSel = CanvasSelectionTransforms.selectionForGroupIDs(gIDs, in: document)
        pushUndoSnapshot()
        CanvasSelectionTransforms.assignGroupID(nil, to: fullGroupSel, in: &document)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Ungrouped")
    }

    func deleteLassoSelection() {
        pushUndoSnapshot()
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let pdfSet = Set(lassoSelectedPDFPageIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        let tableSet = Set(lassoSelectedTableIDs)
        document.strokes.removeAll { stroke in
            sSet.contains(stroke.id) || (stroke.parentStickerID.map { stSet.contains($0) } ?? false)
        }
        document.shapes.removeAll { shape in
            shSet.contains(shape.id) || (shape.parentStickerID.map { stSet.contains($0) } ?? false)
        }
        document.textBoxes.removeAll { box in
            tbSet.contains(box.id) || (box.parentStickerID.map { stSet.contains($0) } ?? false)
        }
        document.images.removeAll { imSet.contains($0.id) }
        document.stickers.removeAll { stSet.contains($0.id) }
        if !mSet.isEmpty {
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: mSet)
        }
        document.mediaEmbeds.removeAll { mSet.contains($0.id) }
        document.tapes.removeAll { tpSet.contains($0.id) }
        document.mindMaps.removeAll { mmSet.contains($0.id) }
        document.pins.removeAll { pinSet.contains($0.id) }
        document.tables.removeAll { tableSet.contains($0.id) }
        if !pinSet.isEmpty, let eid = editingPinID, pinSet.contains(eid) {
            editingPinID = nil
        }
        if let tid = selectedTableID, tableSet.contains(tid) {
            selectedTableID = nil
            editingTableCell = nil
        }
        if document.layoutMode == .whiteboard && !pdfSet.isEmpty {
            document.pages.removeAll { pdfSet.contains($0.id) && $0.pdfAssetFilename != nil }
            for i in document.pages.indices { document.pages[i].index = i }
            ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: document.pages.count)
        }
        spatialIndex.rebuild(from: document.strokes)
        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
        clearLassoSelection()
        highlightedHitRect = nil
        pdfWordSelection = nil
        document.modifiedAt = Date()
        onSaveDocument(document)
        ocrIndexer.syncImagesImmediately(document: document)
    }

    func clearLassoSelection() {
        lassoCombineMode = .replace
        lassoPDFRegion = nil
        lassoSelectedStrokeIDs.removeAll()
        lassoSelectedShapeIDs.removeAll()
        lassoSelectedTextBoxIDs.removeAll()
        lassoSelectedImageIDs.removeAll()
        lassoSelectedStickerIDs.removeAll()
        lassoSelectedMediaIDs.removeAll()
        lassoSelectedTapeIDs.removeAll()
        lassoSelectedPDFPageIDs.removeAll()
        lassoSelectedMindMapIDs.removeAll()
        lassoSelectedPinIDs.removeAll()
        lassoSelectedTableIDs.removeAll()
        lassoSelectionPolygon.removeAll()
        lassoSelectionRect = .zero
        lassoSelectionPose = nil
        lassoDragTranslationCanvas = .zero
        committedLassoBoundsOverride = nil
        alignmentKeyObjectID = nil
    }

    func handleHoldShapeSnap(rawStroke: InkStroke) {
        if let recognized = HoldToSnapRecognizer.recognize(stroke: rawStroke) {
            pushUndoSnapshot()
            hideNewNoteQuickBar = true
            let shape: ShapeObject?
            switch recognized {
            case .line(let start, let end):
                let rect = arrowBoundingRect(start: start, end: end, control: nil)
                shape = ShapeObject(
                    kind: .connector,
                    rect: rect,
                    strokeColor: rawStroke.color,
                    fillColor: nil,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    lineStart: start,
                    lineEnd: end,
                    toolKind: rawStroke.tool
                )

            case .arrow(let start, let end, let controlPoint):
                let rect = arrowBoundingRect(start: start, end: end, control: controlPoint)
                shape = ShapeObject(
                    kind: .arrow,
                    rect: rect,
                    strokeColor: rawStroke.color,
                    fillColor: nil,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    lineStart: start,
                    lineEnd: end,
                    controlPoint: controlPoint,
                    toolKind: rawStroke.tool
                )

            case .circle(let center, let radius):
                shape = ShapeObject(
                    kind: .circle,
                    rect: RectD(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    toolKind: rawStroke.tool
                )

            case .ellipse(let rect, let rotation):
                shape = ShapeObject(
                    kind: .circle,
                    rect: rect,
                    rotation: rotation,
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    toolKind: rawStroke.tool
                )

            case .rectangle(let rect, let rotation):
                shape = ShapeObject(
                    kind: .rectangle,
                    rect: rect,
                    rotation: rotation,
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    toolKind: rawStroke.tool
                )

            case .triangle(let vertices):
                let triBounds = RectD.bounding(points: vertices)
                let normVerts: [Vec2]? = (triBounds.width > 1 && triBounds.height > 1)
                    ? vertices.map { Vec2(($0.x - triBounds.x) / triBounds.width, ($0.y - triBounds.y) / triBounds.height) }
                    : nil
                shape = ShapeObject(
                    kind: .triangle,
                    rect: triBounds,
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    customVertices: normVerts,
                    toolKind: rawStroke.tool
                )
            }
            if var shape {
                var nib = inkHistoryLink.canvas?.snappedInk ?? ShapeObject.SnappedInk()
                // The shape layer applies its rotation after rendering the nib.
                if nib.literalNib == true { nib.azimuth -= shape.rotation }
                shape.snappedInk = nib
                shape.authoredPaperDark = document.paperColor.isDarkPaper
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &shape,
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                if inkHistoryLink.canvas?.snappedTool == .pencil { coordinateShapeInkChange() }
                document.shapes.append(shape)
                selectedTextBoxID = nil
                selectedImageID = nil
                selectedStickerID = nil
                selectedMediaEmbedID = nil
                clearLassoSelection()
                showShapeActionFillPopover = false
                showShapeActionStrokePopover = false
                shapeDragStartRect = nil
                shapeRotateStartAngle = nil
                arrowDragStart = nil
                selectedShapeID = shape.id
                AppLogManager.shared.log(.info, category: "SHAPE", "Hold-to-Snap created \(shape.kind.rawValue) on page \(shape.pageIndex + 1) strokes=\(document.strokes.count) shapes=\(document.shapes.count)")
            }
            appendPageIfTouchedLastPage(pageIndex: rawStroke.pageIndex)
            document.modifiedAt = Date()
            onSaveDocument(document)
            onShowToast("Snapped Shape")
        } else {
            var keptStroke = rawStroke
            keptStroke.colorMode = nil
            keptStroke.authoredPaperDark = document.paperColor.isDarkPaper
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &keptStroke,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode
            )
            pushUndoSnapshot()
            document.strokes.append(keptStroke)
            appendPageIfTouchedLastPage(pageIndex: keptStroke.pageIndex)
            spatialIndex.insert(keptStroke)
            onSaveDocument(document)
        }
    }

    func commitHoldSnappedLine(
        start: Vec2,
        end: Vec2,
        color: ColorRGBA,
        width: Double,
        dashPattern: InkDashPattern,
        pageIndex: Int
    ) {
        pendingPasteCanvasPoint = nil
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let rect = arrowBoundingRect(start: start, end: end, control: nil)
        let currentToolKind: InkToolKind = {
            // Publication can follow a tool change. A nib profile alone
            // no longer identifies graphite.
            if let tool = inkHistoryLink.canvas?.snappedTool { return tool }
            if let style = inkHistoryLink.canvas?.snappedInk, style.literalNib == true,
               style.profile != nil { return .pencil }
            switch activeTool {
            case .pencil: return .pencil
            case .highlighter: return .highlighter
            case .applePen: return .applePen
            case .pen: return .pen
            default: return .fountain
            }
        }()
        let ownerSticker = StickerMiniCanvasAttachmentHelper.owningPaperSticker(
            forRect: rect,
            rotation: 0,
            elementZOrder: -10.0,
            pageIndex: pageIndex,
            in: document.stickers,
            layoutMode: document.layoutMode
        )
        var shape = ShapeObject(
            kind: .connector,
            rect: rect,
            strokeColor: color,
            fillColor: nil,
            strokeWidth: width,
            dashPattern: dashPattern,
            pageIndex: pageIndex,
            lineStart: start,
            lineEnd: end,
            toolKind: currentToolKind,
            zOrder: ownerSticker.map { max(-10.0, $0.zOrder + 0.25) } ?? -10.0,
            parentStickerID: ownerSticker?.id,
            authoredPaperDark: document.paperColor.isDarkPaper
        )
        shape.snappedInk = inkHistoryLink.canvas?.snappedInk ?? ShapeObject.SnappedInk()
        if inkHistoryLink.canvas?.snappedTool == .pencil { coordinateShapeInkChange() }
        document.shapes.append(shape)
        selectedTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        clearLassoSelection()
        showShapeActionFillPopover = false
        showShapeActionStrokePopover = false
        shapeDragStartRect = nil
        shapeDragStartVertices = nil
        liveShapeCustomVertices = nil
        shapeRotateStartAngle = nil
        arrowDragStart = nil
        selectedShapeID = shape.id
        AppLogManager.shared.log(.info, category: "SHAPE", "Hold-to-Snap committed line on page \(pageIndex + 1)")
        appendPageIfTouchedLastPage(pageIndex: pageIndex)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Snapped Line")
    }


    func fillClosedShapeOrStroke(at point: Vec2) {
        if let idx = document.shapes.lastIndex(where: { $0.rect.contains(point) }) {
            pushUndoSnapshot()
            let fill = ColorRGBA(r: activeInkColor.r, g: activeInkColor.g, b: activeInkColor.b, a: 1.0)
            document.shapes[idx].fillColor = fill
            document.shapes[idx].authoredPaperDark = document.paperColor.isDarkPaper
            document.modifiedAt = Date()
            onSaveDocument(document)
            onShowToast("Shape Filled")
        }
    }

    func convertSelectedStrokesToText() {
        let selected = document.strokes.filter { lassoSelectedStrokeIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        isConvertingHandwriting = true

        let box = lassoSelectionRect
        let targetPage = selected.first?.pageIndex ?? 0
        let lang = document.handwritingLanguage.replacingOccurrences(of: "_", with: "-")
        let originalDocID = document.id
        let strokeIDsToRemove = Set(selected.map(\.id))

        DispatchQueue.global(qos: .userInitiated).async {
            let pad = 36.0
            let scaleFactor = 3.0
            let w = min(2800.0, max(280.0, (box.width + pad * 2) * scaleFactor))
            let h = min(2800.0, max(160.0, (box.height + pad * 2) * scaleFactor))
            let actualScale = min(w / max(box.width + pad * 2, 1), h / max(box.height + pad * 2, 1))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let imgRenderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
            let image = imgRenderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                let cg = ctx.cgContext
                cg.scaleBy(x: actualScale, y: actualScale)
                cg.translateBy(x: -box.x + pad, y: -box.y + pad)
                cg.setStrokeColor(UIColor.black.cgColor)
                cg.setFillColor(UIColor.black.cgColor)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                for s in selected {
                    for seg in s.segments {
                        let lineW = CGFloat(max(2.4, (seg.width0 + seg.width1) * 0.65))
                        if seg.p0.distance(to: seg.p1) < 1.2 {
                            let r = lineW * 0.5
                            cg.fillEllipse(in: CGRect(x: seg.p0.x - r, y: seg.p0.y - r, width: lineW, height: lineW))
                        } else {
                            cg.setLineWidth(lineW)
                            cg.move(to: CGPoint(x: seg.p0.x, y: seg.p0.y))
                            cg.addCurve(
                                to: CGPoint(x: seg.p1.x, y: seg.p1.y),
                                control1: CGPoint(x: seg.cp1.x, y: seg.cp1.y),
                                control2: CGPoint(x: seg.cp2.x, y: seg.cp2.y)
                            )
                            cg.strokePath()
                        }
                    }
                }
            }

            var recognizedLines: [String] = []
            if let cgImg = image.cgImage {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                req.automaticallyDetectsLanguage = true
                req.recognitionLanguages = lang == "en-US" ? ["en-US"] : [lang, "en-US"]
                let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
                if (try? handler.perform([req])) != nil, let res = req.results {
                    recognizedLines = res.compactMap { $0.topCandidates(1).first?.string }
                }
            }

            let joinedText = recognizedLines.joined(separator: "\n")
            DispatchQueue.main.async {
                self.isConvertingHandwriting = false
                guard self.document.id == originalDocID else { return }
                if !joinedText.isEmpty {
                    self.pushUndoSnapshot()
                    self.document.strokes.removeAll { strokeIDsToRemove.contains($0.id) }
                    for id in strokeIDsToRemove { self.spatialIndex.remove(id: id) }
                    var newBox = NoteTextBox(
                        rect: RectD(
                            x: box.x,
                            y: box.y,
                            width: self.document.layoutMode == .whiteboard ? max(360, box.width) : max(220, box.width),
                            height: max(60, box.height)
                        ),
                        text: joinedText,
                        fontSize: self.document.defaultFontSize,
                        color: self.contrastingTextColorForStorage(atPageIndex: targetPage),
                        isRTL: false,
                        narrowMargins: self.document.narrowMargins,
                        pageIndex: targetPage,
                        audioOffsetSeconds: selected.compactMap(\.audioOffsetSeconds).first,
                        parentStickerID: selected.compactMap(\.parentStickerID).first
                    )
                    newBox.authoredPaperDark = self.isPageBackgroundDark(atPageIndex: targetPage)
                    if let pid = newBox.parentStickerID,
                       let st = self.document.stickers.first(where: { $0.id == pid }) {
                        newBox.zOrder = max(newBox.zOrder, max(self.document.inkZOrder + 0.5, st.zOrder + 0.5))
                    } else {
                        StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                            &newBox,
                            in: self.document.stickers,
                            inkZOrder: self.document.inkZOrder,
                            layoutMode: self.document.layoutMode
                        )
                    }
                    self.document.textBoxes.append(newBox)
                    self.clearLassoSelection()
                    self.scheduleOCRAndSave(pageIndex: targetPage)
                    self.onShowToast("Converted to Text")
                } else {
                    self.onShowToast("No handwriting recognized")
                }
            }
        }
    }

    func convertShapesToMindMap(rootShapeID: UUID?, explicitShapeIDs: Set<UUID>?) {
        let closedShapes = document.shapes.filter { !$0.isConnectorLike }
        let connectors = document.shapes.filter { $0.isConnectorLike }
        guard !closedShapes.isEmpty else { return }

        func pointToRectDistance(_ p: Vec2, _ r: RectD) -> Double {
            let cx = min(max(p.x, r.x), r.x + r.width)
            let cy = min(max(p.y, r.y), r.y + r.height)
            return hypot(p.x - cx, p.y - cy)
        }

        func nearestShape(to p: Vec2, within maxDist: Double, from candidates: [ShapeObject]) -> ShapeObject? {
            var best: ShapeObject?
            var bestD = maxDist
            for s in candidates {
                let d = pointToRectDistance(p, s.rect)
                if d <= bestD {
                    bestD = d
                    best = s
                }
            }
            return best
        }

        // Build adjacency across connectors/arrows
        var directedEdges: [(from: UUID, to: UUID, connectorID: UUID)] = []
        var undirectedAdj: [UUID: [UUID]] = [:]
        let connectThreshold = 52.0
        for conn in connectors {
            guard let ls = conn.lineStart, let le = conn.lineEnd else { continue }
            guard let src = nearestShape(to: ls, within: connectThreshold, from: closedShapes),
                  let dst = nearestShape(to: le, within: connectThreshold, from: closedShapes),
                  src.id != dst.id else { continue }
            directedEdges.append((src.id, dst.id, conn.id))
            undirectedAdj[src.id, default: []].append(dst.id)
            undirectedAdj[dst.id, default: []].append(src.id)
        }

        var targetShapeIDs: Set<UUID> = []
        if let explicit = explicitShapeIDs, !explicit.isEmpty {
            targetShapeIDs = Set(closedShapes.filter { explicit.contains($0.id) }.map(\.id))
        } else if let rid = rootShapeID {
            var queue: [UUID] = [rid]
            var seen: Set<UUID> = [rid]
            while !queue.isEmpty {
                let cur = queue.removeFirst()
                for nxt in undirectedAdj[cur, default: []] where !seen.contains(nxt) {
                    seen.insert(nxt)
                    queue.append(nxt)
                }
            }
            targetShapeIDs = seen
        }

        let chosenShapes = closedShapes.filter { targetShapeIDs.contains($0.id) }
        guard !chosenShapes.isEmpty else { return }

        // Choose root shape
        let chosenByID = Dictionary(chosenShapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let incomingCounts: [UUID: Int] = directedEdges.reduce(into: [:]) { counts, edge in
            if targetShapeIDs.contains(edge.from) && targetShapeIDs.contains(edge.to) {
                counts[edge.to, default: 0] += 1
            }
        }
        let chosenRootShape: ShapeObject = {
            if let rid = rootShapeID, let direct = chosenByID[rid] {
                return direct
            }
            let rootsWithNoIncoming = chosenShapes.filter { incomingCounts[$0.id, default: 0] == 0 }
            let pool = rootsWithNoIncoming.isEmpty ? chosenShapes : rootsWithNoIncoming
            return pool.min {
                let ay = $0.rect.y + $0.rect.height * 0.5
                let by = $1.rect.y + $1.rect.height * 0.5
                if abs(ay - by) > 24 { return ay < by }
                return $0.rect.x < $1.rect.x
            } ?? chosenShapes[0]
        }()

        // Traverse BFS from chosenRootShape outward to assign parent-child links
        var parentByShapeID: [UUID: UUID?] = [chosenRootShape.id: nil]
        var order: [UUID] = [chosenRootShape.id]
        var bfsQueue: [UUID] = [chosenRootShape.id]
        while !bfsQueue.isEmpty {
            let cur = bfsQueue.removeFirst()
            var neighbors: [UUID] = directedEdges
                .filter { $0.from == cur && targetShapeIDs.contains($0.to) }
                .map(\.to)
            for nb in undirectedAdj[cur, default: []] where targetShapeIDs.contains(nb) && !neighbors.contains(nb) {
                neighbors.append(nb)
            }
            for nb in neighbors where parentByShapeID[nb] == nil && nb != chosenRootShape.id {
                parentByShapeID[nb] = cur
                order.append(nb)
                bfsQueue.append(nb)
            }
        }
        // Attach any disconnected selected shapes directly to root
        for sh in chosenShapes where parentByShapeID[sh.id] == nil && sh.id != chosenRootShape.id {
            parentByShapeID[sh.id] = chosenRootShape.id
            order.append(sh.id)
        }

        // Collect all connector IDs linking chosen shapes + explicitly selected connectors
        var removeIDs = targetShapeIDs
        for edge in directedEdges where targetShapeIDs.contains(edge.from) && targetShapeIDs.contains(edge.to) {
            removeIDs.insert(edge.connectorID)
        }
        if let explicit = explicitShapeIDs {
            for c in connectors where explicit.contains(c.id) {
                removeIDs.insert(c.id)
            }
        }

        var consumedTextBoxIDs: Set<UUID> = []
        var nodeIDByShapeID: [UUID: UUID] = [:]
        for sid in order { nodeIDByShapeID[sid] = UUID() }

        var nodes: [VeritasMindMapNode] = []
        for (idx, sid) in order.enumerated() {
            guard let sh = chosenByID[sid], let nodeID = nodeIDByShapeID[sid] else { continue }
            let trimmedLabel = (sh.labelText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var title = trimmedLabel
            if title.isEmpty {
                if let tb = document.textBoxes.first(where: { tb in
                    !consumedTextBoxIDs.contains(tb.id) &&
                    sh.rect.contains(Vec2(tb.rect.x + tb.rect.width * 0.5, tb.rect.y + tb.rect.height * 0.5))
                }) {
                    let tbText = tb.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tbText.isEmpty {
                        title = tbText
                        consumedTextBoxIDs.insert(tb.id)
                    }
                }
            }
            if title.isEmpty {
                title = (sid == chosenRootShape.id) ? "Central Idea" : "Topic \(idx)"
            }
            let style: Int = {
                switch sh.kind {
                case .circle: return 2
                case .rectangle where sh.cornerRadius > 8: return 0
                default: return 1
                }
            }()
            let baseColor: ColorRGBA = {
                if let fill = sh.fillColor, fill.a > 0.08 {
                    return ColorRGBA(r: fill.r, g: fill.g, b: fill.b, a: 1.0)
                }
                if sh.strokeWidth > 0 && sh.strokeColor.a > 0.08 {
                    return ColorRGBA(r: sh.strokeColor.r, g: sh.strokeColor.g, b: sh.strokeColor.b, a: 1.0)
                }
                return ColorRGBA(hex: "#006FFF")
            }()
            let parentShapeID = parentByShapeID[sid] ?? nil
            let parentNodeID = parentShapeID.flatMap { nodeIDByShapeID[$0] }
            nodes.append(
                VeritasMindMapNode(
                    id: nodeID,
                    parentId: parentNodeID,
                    text: title,
                    position: Vec2(sh.rect.x + sh.rect.width * 0.5, sh.rect.y + sh.rect.height * 0.5),
                    color: baseColor,
                    shapeStyle: style,
                    isCollapsed: false
                )
            )
        }

        guard !nodes.isEmpty, let rootNodeID = nodeIDByShapeID[chosenRootShape.id] else { return }

        pushUndoSnapshot()
        document.shapes.removeAll { removeIDs.contains($0.id) }
        if !consumedTextBoxIDs.isEmpty {
            document.textBoxes.removeAll { consumedTextBoxIDs.contains($0.id) }
        }
        let newMap = VeritasMindMapObject(
            nodes: nodes,
            pageIndex: chosenRootShape.pageIndex,
            zOrder: max(document.inkZOrder + 2.0, 14.0)
        )
        document.mindMaps.append(newMap)
        selectedShapeID = nil
        editingShapeLabelID = nil
        clearLassoSelection()
        selectedMindMapNodeRef = VeritasMindMapNodeSelection(mapID: newMap.id, nodeID: rootNodeID)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Converted \(nodes.count) shapes into Mind Map")
    }

    func playFirstAudioTrack(seekTo: Double?) {
        guard !audioManager.isRecording || audioManager.records(in: assetDirectory) else {
            onShowToast("Stop recording in the original pane.")
            return
        }
        if audioManager.isRecording, let track = audioManager.stopRecording() {
            document.audioTracks.append(track)
            document.modifiedAt = Date()
            onSaveDocument(document)
        }
        guard let track = document.audioTracks.first else { return }
        let url = PDFAndExportManager.resolveAssetURL(filename: track.filename, assetDirectory: assetDirectory)
        // Resume the selected track when the inspector started a later take.
        let selected = seekTo == nil && audioManager.ownsPlayback(document.id)
            ? (audioManager.activeTrackURL ?? url) : url
        audioManager.playOrPause(url: selected, owner: document.id, seekTo: seekTo)
        if let seekTo, audioManager.ownsPlayback(document.id), audioManager.activeTrackURL == selected, audioManager.isPlaying {
            onShowToast("Audio synced -> \(formatSeconds(seekTo))")
        }
    }

    private func setMediaLocked(_ id: UUID, _ locked: Bool) {
        focusPane()
        if let index = document.images.firstIndex(where: { $0.id == id && $0.isLocked != locked }) {
            pushUndoSnapshot()
            document.images[index].isLocked = locked
        } else if let index = document.mediaEmbeds.firstIndex(where: { $0.id == id && $0.isLocked != locked }) {
            pushUndoSnapshot()
            if locked { NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([id])) }
            document.mediaEmbeds[index].isLocked = locked
        } else { return }
        if locked {
            selectedMediaEmbedID = nil
            selectedImageID = nil
            clearLassoSelection()
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func mediaLockAction(_ id: UUID) -> some View {
        Button { setMediaLocked(id, true) } label: {
            Label("Lock Media", systemImage: "lock")
        }
    }

    var mediaLockBadges: some View {
        let visible = visibleElementCanvasRect
        return ZStack(alignment: .topLeading) {
            ForEach(document.images.filter { $0.isLocked && visible.intersects($0.rect.rotatedBounds(by: $0.rotation)) }) { image in
                lockBadge(image.id, image.rect, image.rotation)
            }
            ForEach(document.mediaEmbeds.filter { $0.isLocked && visible.intersects($0.rect.rotatedBounds(by: $0.rotation)) }) { card in
                lockBadge(card.id, card.rect, card.rotation)
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
    }

    private func lockBadge(_ id: UUID, _ rect: RectD, _ rotation: Double) -> some View {
        let dx = max(0, rect.width / 2 - 20 / Double(viewport.zoom))
        let dy = min(0, 20 / Double(viewport.zoom) - rect.height / 2)
        let center = viewport.canvasToView(Vec2(rect.midX + dx*cos(rotation) - dy*sin(rotation),
                                                rect.midY + dx*sin(rotation) + dy*cos(rotation)))
        return Image(systemName: "lock.fill")
            .foregroundStyle(palette.accentBadgeForeground)
            .frame(width: 30, height: 30)
            .background(palette.accentBadgeBackground, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .accessibilityLabel("Locked media")
            .accessibilityAction { setMediaLocked(id, false) }
            .gesture(TapGesture(count: 2).onEnded { setMediaLocked(id, false) }
                .exclusively(before: TapGesture().onEnded { onShowToast("Double tap to unlock") }))
            .position(center)
    }

    func imageSelectedActionPill(imageID: UUID) -> some View {
        HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Text("Image")
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .fixedSize()

            if let imgObj = document.images.first(where: { $0.id == imageID }) {
                Menu {
                    if isSplitOpen {
                        Button {
                            pullExcerptToOppositePane(
                                kind: .visualSnapshot,
                                explicitRect: imgObj.rect,
                                explicitPageIndex: imgObj.pageIndex,
                                explicitImageFilename: imgObj.assetFilename
                            )
                        } label: {
                            Label("Send Image Excerpt to Split →", systemImage: "photo.badge.arrow.down")
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheet(
                                kind: .visualSnapshot,
                                explicitRect: imgObj.rect,
                                explicitPageIndex: imgObj.pageIndex,
                                explicitImageFilename: imgObj.assetFilename
                            )
                        } label: {
                            Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        copyExcerptToClipboard(
                            kind: .visualSnapshot,
                            explicitRect: imgObj.rect,
                            explicitPageIndex: imgObj.pageIndex,
                            explicitImageFilename: imgObj.assetFilename
                        )
                    } label: {
                        Label("Copy Image Excerpt", systemImage: "camera.viewfinder")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }

            Menu {
                mediaLockAction(imageID)
                Divider()
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedImageIDs: [imageID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
            }

            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                document.images.removeAll { $0.id == imageID }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                selectedImageID = nil
                highlightedHitRect = nil
                pdfWordSelection = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
                ocrIndexer.syncImagesImmediately(document: document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))

            Button("Done") {
                selectedImageID = nil
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    func insertImageIntoCurrentNote(_ uiImage: UIImage, at explicitCanvasPoint: Vec2? = nil) {
        guard let prepared = PDFAndExportManager.preparedImageAssetData(from: uiImage) else { return }
        let filename = store.importDeduplicatedAssetData(prepared.data, fileExtension: prepared.fileExtension)

        let aspect = max(0.2, min(4.0, Double(uiImage.size.height / max(uiImage.size.width, 1))))
        let visibleCenter = explicitCanvasPoint ?? viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        let targetPage: Int
        let targetW: Double
        let targetH: Double
        let imgX: Double
        let imgY: Double

        if document.layoutMode == .textDocument {
            targetPage = 0
            targetW = 280.0
            targetH = min(360.0, targetW * aspect)
            imgX = 0.0
            imgY = 60.0 + Double(document.images.count) * 44.0
        } else if document.layoutMode == .whiteboard {
            targetPage = 0
            targetW = 360.0
            targetH = targetW * aspect
            imgX = visibleCenter.x - targetW * 0.5
            imgY = visibleCenter.y - targetH * 0.5
        } else {
            targetPage = explicitCanvasPoint != nil
                ? pageIndex(at: visibleCenter)
                : max(0, min(currentPageIndex, max(0, document.pages.count - 1)))
            var cumulativeY = 0.0
            for i in 0..<targetPage {
                cumulativeY += document.pages[i].height + VeritasPageLayout.gap
            }
            let pageW = document.pages.indices.contains(targetPage) ? document.pages[targetPage].width : 612.0
            let pageH = document.pages.indices.contains(targetPage) ? document.pages[targetPage].height : 792.0
            var cw = min(360.0, pageW * 0.65)
            var ch = cw * aspect
            if ch > pageH * 0.72 {
                ch = pageH * 0.72
                cw = ch / aspect
            }
            targetW = cw
            targetH = ch
            imgX = min(max(16.0, visibleCenter.x - targetW * 0.5), max(16.0, pageW - targetW - 16.0))
            let rawY = visibleCenter.y - targetH * 0.5
            let minPageY = cumulativeY + 16.0
            let maxPageY = cumulativeY + max(16.0, pageH - targetH - 16.0)
            imgY = min(max(minPageY, rawY), maxPageY)
        }

        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let obj = VeritasImageObject(
            assetFilename: filename,
            rect: RectD(x: imgX, y: imgY, width: targetW, height: targetH),
            pageIndex: targetPage,
            textWrapMode: .wrapSquare
        )
        document.images.append(obj)
        appendPageIfTouchedLastPage(pageIndex: targetPage)
        selectedImageID = obj.id
        document.modifiedAt = Date()
        onSaveDocument(document)
        ocrIndexer.syncImagesImmediately(document: document)
        onShowToast("Inserted Image (Drag or resize corners, then tap Done)")
        AppLogManager.shared.log(.info, category: "MEDIA", "Inserted image \(filename) on page \(targetPage + 1)")
    }

    func importPDFIntoCurrentNote(url: URL) {
        let targetDocID = document.id
        let preferredPage = currentPageIndex
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        let workingDoc = document
        let assetDir = assetDirectory
        let libraryStore = store
        let cancelFlag = VeritasCancellationFlag()
        inNoteImportCancelFlag = cancelFlag
        inNoteImportProgress = (url.lastPathComponent, 0.25)

        activeInNoteImportTask?.cancel()
        activeInNoteImportTask = Task {
            do {
                let result: (doc: VeritasDocument, insertedIdx: Int) = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    var copy = workingDoc
                    let idx = try PDFAndExportManager.appendPDFPages(
                        pdfURL: url,
                        to: &copy,
                        assetDirectory: assetDir,
                        preferredInsertionPage: preferredPage,
                        whiteboardVisibleCenter: visibleCenter,
                        deduplicationStore: libraryStore,
                        shouldCancel: { cancelFlag.isCancelled }
                    )
                    if cancelFlag.isCancelled { return (copy, idx) }
                    PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
                    return (copy, idx)
                }.value

                inNoteImportCancelFlag = nil
                activeInNoteImportTask = nil
                inNoteImportProgress = nil
                guard !cancelFlag.isCancelled, !Task.isCancelled, document.id == targetDocID else { return }
                pushUndoSnapshot()
                document = result.doc
                let insertedIdx = result.insertedIdx
                hideNewNoteQuickBar = true
                document.modifiedAt = Date()
                if document.layoutMode != .whiteboard, document.pages.indices.contains(insertedIdx) {
                    currentPageIndex = insertedIdx
                    jumpToPage(index: insertedIdx)
                } else if document.layoutMode == .whiteboard,
                          document.pages.indices.contains(insertedIdx) {
                    let p = document.pages[insertedIdx]
                    let ox = p.originX ?? 0
                    let oy = p.originY ?? 0
                    jumpToCanvasRect(RectD(x: ox, y: oy, width: p.width, height: p.height))
                }
                onSaveDocument(document)
                ocrIndexer.indexEntireDocument(document)
                onShowToast("Imported \(url.lastPathComponent)")
            } catch {
                inNoteImportCancelFlag = nil
                activeInNoteImportTask = nil
                inNoteImportProgress = nil
                if cancelFlag.isCancelled || Task.isCancelled { return }
                AppLogManager.shared.log(.error, category: "PDF", "Failed in-note PDF import: \(error.localizedDescription)")
                onShowToast("PDF import failed: \(error.localizedDescription)")
            }
        }
    }

    func importBookIntoCurrentNote(url: URL) {
        guard document.layoutMode != .textDocument else {
            onShowToast("Open a page or canvas note to import a book")
            return
        }
        let targetDocID = document.id
        let preferredPage = currentPageIndex
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        let cancelFlag = VeritasCancellationFlag()
        inNoteImportCancelFlag = cancelFlag
        inNoteImportProgress = (url.lastPathComponent, 0.25)
        activeInNoteImportTask?.cancel()
        activeInNoteImportTask = Task {
            do {
                // Priority 4: parse ZIP/OPF/spine and paginate PDF off the main thread.
                let prepared = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    let result = try TextAndEbookImportManager.prepareBookPDF(
                        fileURL: url,
                        shouldCancel: { cancelFlag.isCancelled }
                    )
                    if cancelFlag.isCancelled { return result }
                    PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
                    return result
                }.value

                if cancelFlag.isCancelled || Task.isCancelled {
                    inNoteImportCancelFlag = nil
                    activeInNoteImportTask = nil
                    inNoteImportProgress = nil
                    return
                }
                inNoteImportProgress = (url.lastPathComponent, 0.8)
                guard document.id == targetDocID else {
                    inNoteImportCancelFlag = nil
                    activeInNoteImportTask = nil
                    inNoteImportProgress = nil
                    return
                }
                pushUndoSnapshot()
                let insertedIdx = try TextAndEbookImportManager.appendPreparedBook(
                    prepared,
                    to: &document,
                    assetDirectory: assetDirectory,
                    preferredInsertionPage: preferredPage,
                    whiteboardVisibleCenter: visibleCenter,
                    store: store
                )
                inNoteImportCancelFlag = nil
                activeInNoteImportTask = nil
                inNoteImportProgress = nil
                hideNewNoteQuickBar = true
                document.modifiedAt = Date()
                if document.layoutMode != .whiteboard, document.pages.indices.contains(insertedIdx) {
                    currentPageIndex = insertedIdx
                    jumpToPage(index: insertedIdx)
                } else if document.layoutMode == .whiteboard,
                          document.pages.indices.contains(insertedIdx) {
                    let p = document.pages[insertedIdx]
                    let ox = p.originX ?? 0
                    let oy = p.originY ?? 0
                    jumpToCanvasRect(RectD(x: ox, y: oy, width: p.width, height: p.height))
                }
                onSaveDocument(document)
                ocrIndexer.indexEntireDocument(document)
                onShowToast("Imported \(url.lastPathComponent)")
                AppLogManager.shared.log(.info, category: "IMPORT", "Imported book \(url.lastPathComponent) at page \(insertedIdx + 1)")
            } catch {
                inNoteImportCancelFlag = nil
                activeInNoteImportTask = nil
                inNoteImportProgress = nil
                if cancelFlag.isCancelled || Task.isCancelled { return }
                AppLogManager.shared.log(.error, category: "IMPORT", "Failed in-note book import: \(error.localizedDescription)")
                onShowToast("Book import failed: \(error.localizedDescription)")
            }
        }
    }

    func insertBuiltInSticker(_ sticker: VeritasBuiltInSticker) {
        let sz = sticker.defaultSize
        let pt = defaultCenterInsertionPoint(width: Double(sz.width), height: Double(sz.height))
        let bounded = clampedEmbedRect(
            RectD(x: pt.x, y: pt.y, width: Double(sz.width), height: Double(sz.height)),
            preferredPageIndex: pageIndex(at: Vec2(pt.x + Double(sz.width) * 0.5, pt.y + Double(sz.height) * 0.5))
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let obj = StickerObject(
            stickerKind: sticker.rawValue,
            customAssetFilename: nil,
            rect: bounded.rect,
            pageIndex: bounded.pageIndex
        )
        document.stickers.append(obj)
        appendPageIfTouchedLastPage(pageIndex: obj.pageIndex)
        selectElementAsLasso(stickerID: obj.id)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Inserted Sticker")
    }

    func insertCustomSticker(_ custom: VeritasCustomSticker) {
        guard let pngData = try? Data(contentsOf: custom.url),
              let uiImg = UIImage(data: pngData) else { return }
        let assetName = store.importDeduplicatedAssetData(pngData, fileExtension: "png")
        let aspect = Double(uiImg.size.height / max(uiImg.size.width, 1))
        let w = 140.0
        let h = max(48.0, w * aspect)
        let pt = defaultCenterInsertionPoint(width: w, height: h)
        let bounded = clampedEmbedRect(
            RectD(x: pt.x, y: pt.y, width: w, height: h),
            preferredPageIndex: pageIndex(at: Vec2(pt.x + w * 0.5, pt.y + h * 0.5))
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let obj = StickerObject(
            stickerKind: "custom",
            customAssetFilename: assetName,
            rect: bounded.rect,
            pageIndex: bounded.pageIndex
        )
        document.stickers.append(obj)
        appendPageIfTouchedLastPage(pageIndex: obj.pageIndex)
        selectElementAsLasso(stickerID: obj.id)
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Inserted Custom Sticker")
    }

    func insertMediaEmbed(
        kind: MediaEmbedKind,
        title: String,
        urlString: String?,
        assetFilename: String?,
        thumbFilename: String?
    ) {
        let w = kind == .webArticle ? 360.0 : 360.0
        let h = kind == .webArticle ? 270.0 : 220.0
        let pt = defaultCenterInsertionPoint(width: w, height: h)
        let targetPage = document.layoutMode == .whiteboard
            ? 0
            : pageIndex(at: Vec2(pt.x + w * 0.5, pt.y + h * 0.5))
        let bounded = clampedEmbedRect(
            RectD(x: pt.x, y: pt.y, width: w, height: h),
            preferredPageIndex: targetPage
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let emb = MediaEmbedObject(
            kind: kind,
            title: title,
            urlString: urlString,
            assetFilename: assetFilename,
            thumbnailFilename: thumbFilename,
            rect: bounded.rect,
            pageIndex: bounded.pageIndex
        )
        document.mediaEmbeds.append(emb)
        appendPageIfTouchedLastPage(pageIndex: emb.pageIndex)
        selectedMediaEmbedID = emb.id
        document.modifiedAt = Date()
        onSaveDocument(document)
        ocrIndexer.syncTypedContentImmediately(document: document)
        onShowToast(kind == .webArticle ? "Embedded Article" : "Embedded Video")
    }

    func importLocalVideoIntoCurrentNote(url: URL, customTitle: String) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let filename = try store.importDeduplicatedAsset(from: url, fileExtension: ext)
            let dest = store.globalAssetURL(for: filename)
            PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)

            var thumbName: String? = nil
            if let jpg = VeritasVideoThumbnailHelper.generateThumbnailJPEG(for: dest) {
                thumbName = store.importDeduplicatedAssetData(jpg, fileExtension: "jpg")
            }
            let defaultTitle = url.deletingPathExtension().lastPathComponent
            insertMediaEmbed(
                kind: .videoFile,
                title: customTitle.isEmpty ? (defaultTitle.isEmpty ? filename : defaultTitle) : customTitle,
                urlString: nil,
                assetFilename: filename,
                thumbFilename: thumbName
            )
        } catch {
            onShowToast("Video import failed")
        }
    }

    func openMediaEmbed(_ embed: MediaEmbedObject) {
        guard !embed.isLocked, !document.mediaEmbeds.contains(where: { $0.id == embed.id && $0.isLocked }) else { return }
        if embed.kind == .webArticle {
            onOpenWebArticle(embed)
        } else {
            onOpenVideoEmbed(embed, assetDirectory)
        }
    }

    func defaultCenterInsertionPoint(width: Double, height: Double) -> Vec2 {
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        if document.layoutMode == .whiteboard {
            return Vec2(visibleCenter.x - width * 0.5, visibleCenter.y - height * 0.5)
        }
        let targetPage = max(0, min(currentPageIndex, max(0, document.pages.count - 1)))
        let bounds = pageBoundsRect(forPageIndex: targetPage)
        let raw = RectD(
            x: visibleCenter.x - width * 0.5,
            y: visibleCenter.y - height * 0.5,
            width: width,
            height: height
        )
        let bounded = clampedEmbedRect(raw, preferredPageIndex: targetPage, margin: 16.0).rect
        return Vec2(
            min(max(bounds.x + 16.0, bounded.x), max(bounds.x + 16.0, bounds.maxX - 16.0 - bounded.width)),
            min(max(bounds.y + 16.0, bounded.y), max(bounds.y + 16.0, bounds.maxY - 16.0 - bounded.height))
        )
    }

    func jumpToCanvasRect(
        _ rect: RectD,
        containerSize overrideSize: CGSize? = nil,
        minimumZoom: CGFloat? = nil,
        animated: Bool = true
    ) {
        let size = overrideSize ?? containerSize
        let targetZoom = zoomLocked ? viewport.zoom : (minimumZoom.map { min(10.0, max(viewport.zoom, $0)) } ?? viewport.zoom)
        let cx = size.width * 0.5 - CGFloat(rect.midX) * targetZoom
        let cy = size.height * 0.45 - CGFloat(rect.midY) * targetZoom
        let targetVP = clampedViewport(
            CanvasViewportTransform(offset: CGPoint(x: cx, y: cy), zoom: targetZoom),
            containerWidth: size.width,
            containerHeight: size.height
        )
        if animated {
            withAnimation(.easeOut(duration: 0.25)) {
                viewport = targetVP
            }
        } else {
            viewport = targetVP
        }
    }

    func whiteboardPDFRect(for page: VeritasPage) -> RectD {
        RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
    }

    func canvasRect(forPageAt index: Int) -> RectD {
        guard document.pages.indices.contains(index) else { return .zero }
        let page = document.pages[index]
        if document.layoutMode == .whiteboard {
            return whiteboardPDFRect(for: page)
        }
        var cumY = 0.0
        for i in 0..<index {
            cumY += document.pages[i].height + VeritasPageLayout.gap
        }
        return RectD(x: 0.0, y: cumY, width: page.width, height: page.height)
    }

    func handlePDFAnnotationTapIfNeeded(at canvasPt: Vec2) -> Bool {
        for index in document.pages.indices.reversed() {
            let page = document.pages[index]
            guard let filename = page.pdfAssetFilename,
                  let pdfPageIdx = page.pdfPageIndex else { continue }
            let pageRect = canvasRect(forPageAt: index)
            guard pageRect.width > 1, pageRect.height > 1, pageRect.contains(canvasPt) else { continue }

            let pdfURL = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
            guard let pdfDoc = PDFDocument(url: pdfURL),
                  let pdfPage = pdfDoc.page(at: pdfPageIdx) else { continue }

            let crop = pdfPage.bounds(for: .cropBox)
            let isRotated = (pdfPage.rotation % 180 != 0)
            let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
            let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))

            let relX = (canvasPt.x - pageRect.x) / pageRect.width
            let relY = (canvasPt.y - pageRect.y) / pageRect.height
            let uprightPt = CGPoint(x: relX * uprightW, y: (1.0 - relY) * uprightH)
            let displayTransform = pdfPage.transform(for: .cropBox)
            let pdfPt = uprightPt.applying(displayTransform.inverted())

            let annotations = pdfPage.annotations
            for ann in annotations.reversed() {
                let annType = (ann.type ?? "").lowercased()
                let isLink = (annType == "link") || (ann.action != nil) || (ann.url != nil) || (ann.destination != nil)
                guard isLink else { continue }
                guard ann.bounds.insetBy(dx: -8, dy: -8).contains(pdfPt) else { continue }

                if let dest = (ann.action as? PDFActionGoTo)?.destination ?? ann.destination,
                   let targetPDFPage = dest.page {
                    let targetPDFIdx = pdfDoc.index(for: targetPDFPage)
                    if targetPDFIdx != NSNotFound,
                       let targetVeritasIdx = document.pages.firstIndex(where: {
                           $0.pdfAssetFilename == filename && $0.pdfPageIndex == targetPDFIdx
                       }) {
                        let destRect = canvasRect(forPageAt: targetVeritasIdx)
                        var targetY = destRect.y
                        let destPt = dest.point
                        if destPt.x.isFinite && destPt.y.isFinite && abs(destPt.y) < 50_000 {
                            let dCrop = targetPDFPage.bounds(for: .cropBox)
                            let dRot = (targetPDFPage.rotation % 180 != 0)
                            let dUprightH = max(1.0, Double(dRot ? dCrop.width : dCrop.height))
                            let dTransformed = destPt.applying(targetPDFPage.transform(for: .cropBox))
                            let relDestY = min(0.92, max(0.0, 1.0 - Double(dTransformed.y) / dUprightH))
                            targetY = destRect.y + relDestY * destRect.height
                        }

                        if document.layoutMode == .whiteboard {
                            let targetFocusRect = RectD(x: destRect.x, y: targetY, width: destRect.width, height: min(destRect.height, 260))
                            jumpToCanvasRect(targetFocusRect)
                        } else {
                            currentPageIndex = targetVeritasIdx
                            let cx = centeredOffsetX(for: containerSize.width)
                            let targetOffsetY = max(76.0, containerSize.height * 0.16) - CGFloat(targetY) * viewport.zoom
                            let targetVP = clampedViewport(
                                CanvasViewportTransform(offset: CGPoint(x: cx, y: targetOffsetY), zoom: viewport.zoom),
                                containerWidth: containerSize.width
                            )
                            withAnimation(.easeOut(duration: 0.26)) {
                                viewport = targetVP
                            }
                        }
                        onShowToast("Jumped to Page \(targetVeritasIdx + 1)")
                        return true
                    }
                }

                if let url = (ann.action as? PDFActionURL)?.url ?? ann.url {
                    UIApplication.shared.open(url)
                    return true
                }
            }
        }
        return false
    }

    @ViewBuilder
    var whiteboardPDFOverlaysLayer: some View {
        let renderDoc = displayDocument
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if renderDoc.layoutMode == .whiteboard {
            ForEach(renderDoc.pages.filter { $0.pdfAssetFilename != nil }, id: \.id) { page in
                let isSel = (selectedWhiteboardPDFPageID == page.id)
                let committed = committedWhiteboardPDFOverrides[page.id]
                let liveOv = (liveWhiteboardPDFRect?.id == page.id) ? liveWhiteboardPDFRect : nil
                let isLassoMoving = committed == nil && liveOv == nil && Set(lassoSelectedPDFPageIDs).contains(page.id)
                if isSel || isLassoMoving {
                    let committedRect = committed ?? whiteboardPDFRect(for: page)
                    let isPureLiveMove = liveOv != nil
                        && abs((liveOv?.rect.width ?? 0) - committedRect.width) < 1e-4
                        && abs((liveOv?.rect.height ?? 0) - committedRect.height) < 1e-4
                        && abs((liveOv?.rotation ?? 0) - page.rotation) < 1e-4
                    let baseRect = (!isPureLiveMove ? liveOv?.rect : nil) ?? committedRect
                    let activeRot = liveOv?.rotation ?? page.rotation
                    let gpuDelta: Vec2 = {
                        if isPureLiveMove, let ov = liveOv {
                            return Vec2(ov.rect.x - committedRect.x, ov.rect.y - committedRect.y)
                        }
                        if isLassoMoving { return lassoDragTranslationCanvas }
                        return .zero
                    }()
                    let tl = viewport.canvasToView(Vec2(baseRect.x, baseRect.y))
                    let w = max(60, CGFloat(baseRect.width) * viewport.zoom)
                    let h = max(60, CGFloat(baseRect.height) * viewport.zoom)
                    let offsetPt = CGSize(
                        width: CGFloat(gpuDelta.x) * viewport.zoom,
                        height: CGFloat(gpuDelta.y) * viewport.zoom
                    )
                    let centerScreen = CGPoint(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
                    let liveCenterScreen = CGPoint(x: centerScreen.x + offsetPt.width, y: centerScreen.y + offsetPt.height)

                    ZStack {
                        if isSel {
                            Color.white.opacity(0.001)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2, coordinateSpace: .named(paneRole.coordinateSpaceName)) { point in
                                    focusPane()
                                    handleFingerDoubleTapOnCanvas(at: viewport.viewToCanvas(point))
                                }
                                .onTapGesture {
                                    focusPane()
                                    selectedWhiteboardPDFPageID = nil
                                }
                                .simultaneousGesture(
                                    LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                                        .onEnded { _ in
                                            guard !VeritasFingerModifierTracker.shared.isShiftHeld else { return }
                                            focusPane()
                                            selectedWhiteboardPDFPageID = page.id
                                            longPressCanvasMenuPoint = Vec2(
                                                baseRect.midX,
                                                max(baseRect.y + 32, baseRect.midY - min(baseRect.height * 0.2, 60))
                                            )
                                        }
                                )
                                .gesture(
                                    DragGesture(minimumDistance: 4, coordinateSpace: .named(paneRole.coordinateSpaceName))
                                        .onChanged { val in
                                            focusPane()
                                            if pdfDragStartRect == nil {
                                                pushUndoSnapshot()
                                                pdfDragStartRect = whiteboardPDFRect(for: page)
                                            }
                                            guard let startR = pdfDragStartRect else { return }
                                            let latestRot = document.pages.first(where: { $0.id == page.id })?.rotation ?? page.rotation
                                            liveWhiteboardPDFRect = (
                                                id: page.id,
                                                rect: RectD(
                                                    x: startR.x + Double(val.translation.width / viewport.zoom),
                                                    y: startR.y + Double(val.translation.height / viewport.zoom),
                                                    width: startR.width,
                                                    height: startR.height
                                                ),
                                                rotation: latestRot
                                            )
                                        }
                                        .onEnded { _ in
                                            var tx = Transaction()
                                            tx.disablesAnimations = true
                                            withTransaction(tx) {
                                                if let fin = liveWhiteboardPDFRect, fin.id == page.id,
                                                   let idx = document.pages.firstIndex(where: { $0.id == page.id }) {
                                                    committedWhiteboardPDFOverrides[page.id] = fin.rect
                                                    document.pages[idx].originX = fin.rect.x
                                                    document.pages[idx].originY = fin.rect.y
                                                    document.modifiedAt = Date()
                                                }
                                                pdfDragStartRect = nil
                                                liveWhiteboardPDFRect = nil
                                            }
                                            UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                                            onSaveDocument(document)
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                                committedWhiteboardPDFOverrides.removeValue(forKey: page.id)
                                            }
                                        }
                                )
                        }

                        if isSel {
                            Rectangle()
                                .stroke(palette.accentBlue, lineWidth: 1.6)
                                .allowsHitTesting(false)
                            whiteboardPDFResizeHandles(page: page, width: w, height: h)
                            whiteboardPDFRotateKnob(page: page, width: w, height: h, centerScreen: liveCenterScreen)
                        }
                    }
                    .frame(width: w, height: h)
                    .rotationEffect(.radians(activeRot))
                    .allowsHitTesting(isSel)
                    .offset(x: tl.x + offsetPt.width, y: tl.y + offsetPt.height)
                    .transaction { $0.animation = nil }
                }
            }
        }
        }
    }

    @ViewBuilder
    func whiteboardPDFRotateKnob(page: VeritasPage, width: CGFloat, height: CGFloat, centerScreen: CGPoint) -> some View {
        let pageID = page.id
        ZStack {
            Rectangle()
                .fill(palette.accentBlue.opacity(0.65))
                .frame(width: 1.5, height: 14)
                .position(x: width * 0.5, y: height + 36)
                .allowsHitTesting(false)

            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.accentBlue)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 1.8))
                .shadow(radius: 3)
                .contentShape(Circle().inset(by: -10))
                .position(x: width * 0.5, y: height + 49)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let current = document.pages.first(where: { $0.id == pageID }) ?? page
                            if pdfRotateStartAngle == nil {
                                pushUndoSnapshot()
                                pdfRotateStartAngle = current.rotation
                            }
                            let dx = Double(val.location.x - centerScreen.x)
                            let dy = Double(val.location.y - centerScreen.y)
                            var rawAngle = atan2(dy, dx) - (.pi * 0.5)
                            let step = Double.pi / 4.0
                            let snapped = (rawAngle / step).rounded() * step
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) || abs(rawAngle - snapped) < 0.055 {
                                rawAngle = snapped
                            }
                            let baseRect = (liveWhiteboardPDFRect?.id == pageID) ? liveWhiteboardPDFRect!.rect : whiteboardPDFRect(for: current)
                            liveWhiteboardPDFRect = (id: pageID, rect: baseRect, rotation: rawAngle)
                        }
                        .onEnded { _ in
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
                                VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                            }
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                if let fin = liveWhiteboardPDFRect, fin.id == pageID,
                                   let idx = document.pages.firstIndex(where: { $0.id == pageID }) {
                                    document.pages[idx].rotation = fin.rotation
                                    document.modifiedAt = Date()
                                }
                                pdfRotateStartAngle = nil
                                liveWhiteboardPDFRect = nil
                            }
                            UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                            onSaveDocument(document)
                        }
                )
        }
    }

    @ViewBuilder
    func whiteboardPDFResizeHandles(page: VeritasPage, width: CGFloat, height: CGFloat) -> some View {
        ForEach(Self.resizeSpecs.indices, id: \.self) { i in
            let corner = Self.resizeSpecs[i]
            resizeGrip
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                    .updating($isElementResizeDragActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        focusPane()
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        let latestPage = document.pages.first(where: { $0.id == page.id }) ?? page
                        if pdfDragStartRect == nil {
                            pushUndoSnapshot()
                            pdfDragStartRect = whiteboardPDFRect(for: latestPage)
                        }
                        guard let base = pdfDragStartRect else { return }
                        let worldDx = Double(val.translation.width / viewport.zoom)
                        let worldDy = Double(val.translation.height / viewport.zoom)
                        let rot = latestPage.rotation
                        let candidate = resizedSelection(base, grip: (corner.0, corner.1),
                            dx: worldDx*cos(rot) + worldDy*sin(rot), dy: worldDy*cos(rot) - worldDx*sin(rot),
                            angle: rot, lockAspect: true, minimum: CGSize(width: 120, height: 120))
                        liveWhiteboardPDFRect = (id: page.id, rect: candidate, rotation: rot)
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if let fin = liveWhiteboardPDFRect, fin.id == page.id,
                               let idx = document.pages.firstIndex(where: { $0.id == page.id }) {
                                committedWhiteboardPDFOverrides[page.id] = fin.rect
                                document.pages[idx].originX = fin.rect.x
                                document.pages[idx].originY = fin.rect.y
                                document.pages[idx].width = fin.rect.width
                                document.pages[idx].height = fin.rect.height
                                document.modifiedAt = Date()
                            }
                            pdfDragStartRect = nil
                            liveWhiteboardPDFRect = nil
                        }
                        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                        onSaveDocument(document)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            committedWhiteboardPDFOverrides.removeValue(forKey: page.id)
                        }
                    }
            )
            .position(x: corner.0 * width, y: corner.1 * height)
        }
    }

    func whiteboardPDFSelectedActionPill(pageID: UUID) -> some View {
        let current = document.pages.first(where: { $0.id == pageID })
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Text("PDF Page \((current?.pdfPageIndex ?? 0) + 1)")
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                .foregroundStyle(palette.primaryText)

            Button {
                guard let current else { return }
                pushUndoSnapshot()
                var copy = current
                copy.id = UUID()
                copy.index = document.pages.count
                copy.originX = (current.originX ?? 0.0) + 28.0
                copy.originY = (current.originY ?? 0.0) + 28.0
                document.pages.append(copy)
                selectedWhiteboardPDFPageID = copy.id
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)

            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                document.pages.removeAll { $0.id == pageID }
                for i in document.pages.indices { document.pages[i].index = i }
                selectedWhiteboardPDFPageID = nil
                ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: document.pages.count)
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))

            Button("Done") {
                selectedWhiteboardPDFPageID = nil
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    func isPaperCanvasSticker(_ sticker: StickerObject) -> Bool {
        StickerMiniCanvasAttachmentHelper.isPaperCanvasSticker(sticker)
    }

    func owningPaperSticker(for point: Vec2, pageIndex: Int) -> StickerObject? {
        StickerMiniCanvasAttachmentHelper.owningPaperSticker(
            for: point,
            pageIndex: pageIndex,
            in: document.stickers,
            layoutMode: document.layoutMode
        )
    }

    func attachedStrokeIDs(for stickerIDs: Set<UUID>) -> Set<UUID> {
        guard !stickerIDs.isEmpty else { return [] }
        return Set(document.strokes.compactMap { st in
            guard let pid = st.parentStickerID, stickerIDs.contains(pid) else { return nil }
            return st.id
        })
    }

    func attachedShapeIDs(for stickerIDs: Set<UUID>) -> Set<UUID> {
        guard !stickerIDs.isEmpty else { return [] }
        return Set(document.shapes.compactMap { sh in
            guard let pid = sh.parentStickerID, stickerIDs.contains(pid) else { return nil }
            return sh.id
        })
    }

    func attachedTextBoxIDs(for stickerIDs: Set<UUID>) -> Set<UUID> {
        guard !stickerIDs.isEmpty else { return [] }
        return Set(document.textBoxes.compactMap { tb in
            guard let pid = tb.parentStickerID, stickerIDs.contains(pid) else { return nil }
            return tb.id
        })
    }

    func hasAttachedMiniCanvasItems(stickerID: UUID) -> Bool {
        document.strokes.contains { $0.parentStickerID == stickerID } ||
        document.shapes.contains { $0.parentStickerID == stickerID } ||
        document.textBoxes.contains { $0.parentStickerID == stickerID }
    }

    var lassoHasDetachableMiniCanvasItems: Bool {
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        return document.strokes.contains { $0.parentStickerID != nil && (sSet.contains($0.id) || $0.parentStickerID.map { stSet.contains($0) } == true) } ||
               document.shapes.contains { $0.parentStickerID != nil && (shSet.contains($0.id) || $0.parentStickerID.map { stSet.contains($0) } == true) } ||
               document.textBoxes.contains { $0.parentStickerID != nil && (tbSet.contains($0.id) || $0.parentStickerID.map { stSet.contains($0) } == true) }
    }

    func detachMiniCanvasItems(fromStickerID stickerID: UUID) {
        pushUndoSnapshot()
        for i in document.strokes.indices where document.strokes[i].parentStickerID == stickerID {
            document.strokes[i].parentStickerID = nil
        }
        for i in document.shapes.indices where document.shapes[i].parentStickerID == stickerID {
            document.shapes[i].parentStickerID = nil
        }
        for i in document.textBoxes.indices where document.textBoxes[i].parentStickerID == stickerID {
            document.textBoxes[i].parentStickerID = nil
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Detached items from sticker — now independent")
    }

    func detachLassoMiniCanvasItems() {
        pushUndoSnapshot()
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        for i in document.strokes.indices {
            guard let pid = document.strokes[i].parentStickerID else { continue }
            if sSet.contains(document.strokes[i].id) || stSet.contains(pid) {
                document.strokes[i].parentStickerID = nil
            }
        }
        for i in document.shapes.indices {
            guard let pid = document.shapes[i].parentStickerID else { continue }
            if shSet.contains(document.shapes[i].id) || stSet.contains(pid) {
                document.shapes[i].parentStickerID = nil
            }
        }
        for i in document.textBoxes.indices {
            guard let pid = document.textBoxes[i].parentStickerID else { continue }
            if tbSet.contains(document.textBoxes[i].id) || stSet.contains(pid) {
                document.textBoxes[i].parentStickerID = nil
            }
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        onShowToast("Detached from sticker")
    }

    /// Rotates one stroke's cubic segments around `center` by `deltaAngle` and refreshes its
    /// bounds. Used by the sticker's live rotation to mirror attached ink into the spatial index
    /// without copying or re-rendering the whole document every frame.
    func rotatedCopy(of stroke: InkStroke, deltaAngle: Double, center: Vec2) -> InkStroke {
        guard abs(deltaAngle) > 1e-6 else { return stroke }
        var s = stroke
        let cosA = cos(deltaAngle)
        let sinA = sin(deltaAngle)
        @inline(__always) func rot(_ p: Vec2) -> Vec2 {
            let dx = p.x - center.x
            let dy = p.y - center.y
            return Vec2(center.x + dx * cosA - dy * sinA, center.y + dx * sinA + dy * cosA)
        }
        for k in s.segments.indices {
            s.segments[k].p0 = rot(s.segments[k].p0)
            s.segments[k].cp1 = rot(s.segments[k].cp1)
            s.segments[k].cp2 = rot(s.segments[k].cp2)
            s.segments[k].p1 = rot(s.segments[k].p1)
        }
        s.recomputeBounds()
        return s
    }

    /// Detaches every element whose `parentStickerID` is `stickerID` but which no longer overlaps
    /// the sticker (it was resized/moved away, or the element drifted off). Keeps a sticker's
    /// attachments honest: something with no part left on the sticker must not travel with it.
    /// Returns whether anything changed.
    @discardableResult
    func detachElementsNoLongerOnSticker(stickerID: UUID) -> Bool {
        guard let sticker = document.stickers.first(where: { $0.id == stickerID }),
              isPaperCanvasSticker(sticker) else { return false }
        var changed = false
        for i in document.strokes.indices where document.strokes[i].parentStickerID == stickerID {
            if !StickerMiniCanvasAttachmentHelper.stickerOverlapsBounds(document.strokes[i].bounds, rotation: 0, sticker: sticker) {
                document.strokes[i].parentStickerID = nil
                changed = true
            }
        }
        for i in document.shapes.indices where document.shapes[i].parentStickerID == stickerID {
            let shape = document.shapes[i]
            let bounds = shape.isConnectorLike
                ? CanvasSelectionTransforms.tightBoundingRect(for: shape)
                : shape.rect
            let rotation = shape.isConnectorLike ? 0 : shape.rotation
            if !StickerMiniCanvasAttachmentHelper.stickerOverlapsBounds(bounds, rotation: rotation, sticker: sticker) {
                document.shapes[i].parentStickerID = nil
                changed = true
            }
        }
        for i in document.textBoxes.indices where document.textBoxes[i].parentStickerID == stickerID {
            if !StickerMiniCanvasAttachmentHelper.stickerOverlapsBounds(document.textBoxes[i].rect, rotation: 0, sticker: sticker) {
                document.textBoxes[i].parentStickerID = nil
                changed = true
            }
        }
        return changed
    }

    /// Re-syncs a paper sticker's "mini-canvas" attachments after its geometry changed (drag or
    /// resize): elements now fully resting on the sticker attach, and elements whose center has
    /// left the sticker detach.
    func reconcileStickerAttachments(stickerID: UUID) {
        attachElementsUnderDraggedSticker(stickerID: stickerID)
        _ = detachElementsNoLongerOnSticker(stickerID: stickerID)
    }

    /// Rotates every element attached (via `parentStickerID`) to `stickerID` by `deltaAngle`
    /// around `center`, in place. Shared by the live preview and the final commit so the committed
    /// geometry exactly matches what the user saw (no post-rotation snap). Returns whether any
    /// stroke geometry changed (caller decides when to rebuild the spatial index).
    @discardableResult
    func rotateStickerAttachedChildren(
        in doc: inout VeritasDocument,
        stickerID: UUID,
        deltaAngle: Double,
        center: Vec2,
        skipStrokeIDs: Set<UUID> = [],
        skipShapeIDs: Set<UUID> = [],
        skipTextBoxIDs: Set<UUID> = []
    ) -> Bool {
        guard abs(deltaAngle) > 1e-5 else { return false }
        let cosA = cos(deltaAngle)
        let sinA = sin(deltaAngle)
        @inline(__always)
        func rotatePt(_ pt: Vec2) -> Vec2 {
            let dx = pt.x - center.x
            let dy = pt.y - center.y
            return Vec2(center.x + dx * cosA - dy * sinA, center.y + dx * sinA + dy * cosA)
        }

        var strokesChanged = false
        for sIdx in doc.strokes.indices
        where doc.strokes[sIdx].parentStickerID == stickerID && !skipStrokeIDs.contains(doc.strokes[sIdx].id) {
            strokesChanged = true
            for segIdx in doc.strokes[sIdx].segments.indices {
                doc.strokes[sIdx].segments[segIdx].p0 = rotatePt(doc.strokes[sIdx].segments[segIdx].p0)
                doc.strokes[sIdx].segments[segIdx].cp1 = rotatePt(doc.strokes[sIdx].segments[segIdx].cp1)
                doc.strokes[sIdx].segments[segIdx].cp2 = rotatePt(doc.strokes[sIdx].segments[segIdx].cp2)
                doc.strokes[sIdx].segments[segIdx].p1 = rotatePt(doc.strokes[sIdx].segments[segIdx].p1)
            }
            doc.strokes[sIdx].recomputeBounds()
        }

        for shIdx in doc.shapes.indices
        where doc.shapes[shIdx].parentStickerID == stickerID
            && !doc.shapes[shIdx].isLocked
            && !skipShapeIDs.contains(doc.shapes[shIdx].id) {
            let shCenter = Vec2(doc.shapes[shIdx].rect.midX, doc.shapes[shIdx].rect.midY)
            let newCenter = rotatePt(shCenter)
            doc.shapes[shIdx].rect.x = newCenter.x - doc.shapes[shIdx].rect.width * 0.5
            doc.shapes[shIdx].rect.y = newCenter.y - doc.shapes[shIdx].rect.height * 0.5
            doc.shapes[shIdx].rotation += deltaAngle
            if let ls = doc.shapes[shIdx].lineStart { doc.shapes[shIdx].lineStart = rotatePt(ls) }
            if let le = doc.shapes[shIdx].lineEnd { doc.shapes[shIdx].lineEnd = rotatePt(le) }
            if let cp = doc.shapes[shIdx].controlPoint { doc.shapes[shIdx].controlPoint = rotatePt(cp) }
            if doc.shapes[shIdx].kind == .orthogonalArrow {
                doc.shapes[shIdx].orthogonalWaypoints = nil
            }
            for eIdx in doc.shapes[shIdx].erasedPaths.indices {
                doc.shapes[shIdx].erasedPaths[eIdx].points = doc.shapes[shIdx].erasedPaths[eIdx].points.map(rotatePt)
            }
        }

        for tbIdx in doc.textBoxes.indices
        where doc.textBoxes[tbIdx].parentStickerID == stickerID
            && !doc.textBoxes[tbIdx].isLocked
            && !skipTextBoxIDs.contains(doc.textBoxes[tbIdx].id) {
            let tbCenter = Vec2(doc.textBoxes[tbIdx].rect.midX, doc.textBoxes[tbIdx].rect.midY)
            let newCenter = rotatePt(tbCenter)
            doc.textBoxes[tbIdx].rect.x = newCenter.x - doc.textBoxes[tbIdx].rect.width * 0.5
            doc.textBoxes[tbIdx].rect.y = newCenter.y - doc.textBoxes[tbIdx].rect.height * 0.5
            // Orbit + spin the attached text so it rotates in lockstep with the sticker.
            doc.textBoxes[tbIdx].rotation += deltaAngle
        }

        return strokesChanged
    }

    func commitDirectStickerRotate(stickerID: UUID) {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        // Use the tracked live angle so the rotation is persisted even if
        // `liveStickerTransform` was cleared before this commit ran. A pure tap
        // (no onChanged) never set a start angle, so it is a no-op.
        let finalAngle: Double? = {
            guard stickerRotateStartAngle != nil else { return nil }
            if let live = stickerRotateLiveAngle { return live }
            if let live = liveStickerTransform?.rotation { return live }
            return document.stickers.first(where: { $0.id == stickerID })?.rotation
        }()
        if let finalAngle,
           let idx = document.stickers.firstIndex(where: { $0.id == stickerID }) {
            let startRot = stickerRotateStartAngle ?? document.stickers[idx].rotation
            let deltaAngle = finalAngle - startRot
            let center = Vec2(document.stickers[idx].rect.midX, document.stickers[idx].rect.midY)

            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                document.stickers[idx].rotation = finalAngle
                if isPaperCanvasSticker(document.stickers[idx]),
                   abs(deltaAngle) > 1e-4 {
                    if rotateStickerAttachedChildren(
                        in: &document,
                        stickerID: stickerID,
                        deltaAngle: deltaAngle,
                        center: center
                    ) {
                        spatialIndex.rebuild(from: document.strokes)
                    }
                }
                for sh in stickerRotateBaseShapes {
                    if let cur = document.shapes.first(where: { $0.id == sh.id }) {
                        lassoCommittedShapeOverrides[sh.id] = cur
                    }
                }
                liveChildTextBoxTransforms.removeAll()
                UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                document.modifiedAt = Date()
            }
            if Set(lassoSelectedStickerIDs).contains(stickerID) {
                recomputeLassoSelectionBounds()
            }
            onSaveDocument(document)
        }
        stickerRotateStartAngle = nil
        stickerRotateBaseShapes = []
        stickerRotateBaseTextBoxes = []
        stickerRotateAttachedStrokes = []
        stickerRotateLiveAngle = nil
        DispatchQueue.main.async {
            if stickerRotateStartAngle == nil && liveStickerTransform?.id == stickerID {
                liveStickerTransform = nil
            }
        }
    }

    func commitDirectStickerChildDrag(stickerID: UUID, delta d: Vec2) {
        guard abs(d.x) > 0.05 || abs(d.y) > 0.05 else { return }
        var strokesChanged = false
        for i in document.strokes.indices where document.strokes[i].parentStickerID == stickerID {
            strokesChanged = true
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].p0 = document.strokes[i].segments[j].p0 + d
                document.strokes[i].segments[j].cp1 = document.strokes[i].segments[j].cp1 + d
                document.strokes[i].segments[j].cp2 = document.strokes[i].segments[j].cp2 + d
                document.strokes[i].segments[j].p1 = document.strokes[i].segments[j].p1 + d
            }
            document.strokes[i].recomputeBounds()
        }
        var shapeOv: [UUID: ShapeObject] = lassoCommittedShapeOverrides
        var writtenShapeRects: [UUID: RectD] = [:]
        for i in document.shapes.indices where document.shapes[i].parentStickerID == stickerID && !document.shapes[i].isLocked {
            document.shapes[i].rect.x += d.x
            document.shapes[i].rect.y += d.y
            if let ls = document.shapes[i].lineStart, let le = document.shapes[i].lineEnd {
                document.shapes[i].lineStart = ls + d
                document.shapes[i].lineEnd = le + d
            }
            if let cp = document.shapes[i].controlPoint {
                document.shapes[i].controlPoint = cp + d
            }
            if let way = document.shapes[i].orthogonalWaypoints {
                document.shapes[i].orthogonalWaypoints = way.map { $0 + d }
            }
            for eIdx in document.shapes[i].erasedPaths.indices {
                document.shapes[i].erasedPaths[eIdx].points = document.shapes[i].erasedPaths[eIdx].points.map { $0 + d }
            }
            shapeOv[document.shapes[i].id] = document.shapes[i]
            writtenShapeRects[document.shapes[i].id] = document.shapes[i].rect
        }
        lassoCommittedShapeOverrides = shapeOv

        var boxOv: [UUID: RectD] = committedTextBoxOverrides
        var writtenBoxRects: [UUID: RectD] = [:]
        for i in document.textBoxes.indices where document.textBoxes[i].parentStickerID == stickerID && !document.textBoxes[i].isLocked {
            document.textBoxes[i].rect.x += d.x
            document.textBoxes[i].rect.y += d.y
            boxOv[document.textBoxes[i].id] = document.textBoxes[i].rect
            writtenBoxRects[document.textBoxes[i].id] = document.textBoxes[i].rect
        }
        committedTextBoxOverrides = boxOv
        if strokesChanged {
            spatialIndex.rebuild(from: document.strokes)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            for (id, rect) in writtenShapeRects where lassoCommittedShapeOverrides[id]?.rect == rect {
                lassoCommittedShapeOverrides.removeValue(forKey: id)
            }
            for (id, rect) in writtenBoxRects where committedTextBoxOverrides[id] == rect {
                committedTextBoxOverrides.removeValue(forKey: id)
            }
        }
    }

    /// When a Notes/Tape sticker is dragged and released on top of existing elements, attach those
    /// elements to it (mini-canvas behaviour) so they travel with the sticker afterwards.
    func attachElementsUnderDraggedSticker(stickerID: UUID) {
        guard let sticker = document.stickers.first(where: { $0.id == stickerID }),
              isPaperCanvasSticker(sticker) else { return }
        let pageIndex = sticker.pageIndex
        var updated = document
        var changed = false

        for i in updated.strokes.indices
        where updated.strokes[i].pageIndex == pageIndex && updated.strokes[i].parentStickerID != stickerID {
            let before = updated.strokes[i].parentStickerID
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &updated.strokes[i],
                in: updated.stickers,
                inkZOrder: updated.inkZOrder,
                layoutMode: updated.layoutMode
            )
            if updated.strokes[i].parentStickerID != before { changed = true }
        }
        for i in updated.shapes.indices
        where updated.shapes[i].pageIndex == pageIndex
            && !updated.shapes[i].isLocked
            && updated.shapes[i].parentStickerID != stickerID {
            let before = updated.shapes[i].parentStickerID
            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                &updated.shapes[i],
                in: updated.stickers,
                layoutMode: updated.layoutMode
            )
            if updated.shapes[i].parentStickerID != before { changed = true }
        }
        for i in updated.textBoxes.indices
        where updated.textBoxes[i].pageIndex == pageIndex
            && !updated.textBoxes[i].isLocked
            && updated.textBoxes[i].parentStickerID != stickerID {
            let before = updated.textBoxes[i].parentStickerID
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &updated.textBoxes[i],
                in: updated.stickers,
                inkZOrder: updated.inkZOrder,
                layoutMode: updated.layoutMode
            )
            if updated.textBoxes[i].parentStickerID != before { changed = true }
        }

        guard changed else { return }
        document = updated
    }

    func stickerSelectedActionPill(stickerID: UUID) -> some View {
        let currentSticker = document.stickers.first(where: { $0.id == stickerID })
        let hasAttached = hasAttachedMiniCanvasItems(stickerID: stickerID)
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Text(currentSticker.map { isPaperCanvasSticker($0) } == true ? "Paper Sticker" : "Sticker")
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                .foregroundStyle(palette.primaryText)

            if hasAttached {
                Button {
                    detachMiniCanvasItems(fromStickerID: stickerID)
                } label: {
                    Label("Detach Text", systemImage: "rectangle.on.rectangle.slash")
                        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Menu {
                if hasAttached {
                    Button("Ungroup / Detach Text") {
                        detachMiniCanvasItems(fromStickerID: stickerID)
                    }
                    Divider()
                }
                Button((currentSticker?.isLocked ?? false) ? "Unlock Sticker" : "Lock Sticker") {
                    guard let i = document.stickers.firstIndex(where: { $0.id == stickerID }) else { return }
                    pushUndoSnapshot()
                    document.stickers[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedStickerIDs: [stickerID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
            }
            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                document.stickers.removeAll { $0.id == stickerID }
                document.strokes.removeAll { $0.parentStickerID == stickerID }
                document.shapes.removeAll { $0.parentStickerID == stickerID }
                document.textBoxes.removeAll { $0.parentStickerID == stickerID }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                spatialIndex.rebuild(from: document.strokes)
                selectedStickerID = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            Button("Done") {
                selectedStickerID = nil
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    func mediaEmbedSelectedActionPill(embedID: UUID) -> some View {
        let current = document.mediaEmbeds.first(where: { $0.id == embedID })
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            Text(current?.kind == .webArticle ? "Web Article" : "Video")
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                .foregroundStyle(palette.primaryText)
            if let current {
                Button("Open") {
                    openMediaEmbed(current)
                }
                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            }
            Menu {
                mediaLockAction(embedID)
                Divider()
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedMediaIDs: [embedID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
            }
            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([embedID]))
                document.mediaEmbeds.removeAll { $0.id == embedID }
                UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                selectedMediaEmbedID = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            Button("Done") {
                selectedMediaEmbedID = nil
                onSaveDocument(document)
            }
            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }


    func insertMindMapAtViewportCenter(at optionalCanvasPoint: Vec2? = nil) {
        let center = optionalCanvasPoint ?? viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
        let pIdx = pageIndex(at: center)
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let map = VeritasMindMapObject.starterMap(centeredAt: center, pageIndex: pIdx)
        document.mindMaps.append(map)
        if let root = map.nodes.first(where: { $0.parentId == nil }) {
            selectedMindMapNodeRef = VeritasMindMapNodeSelection(mapID: map.id, nodeID: root.id)
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func createAndEditPin(at canvasPoint: Vec2) {
        let pIdx = pageIndex(at: canvasPoint)
        pushUndoSnapshot()
        let nextNum = document.pins.count + 1
        let pin = VeritasPinObject(
            title: "Pin \(nextNum)",
            showTitle: false,
            iconName: "pin.fill",
            color: ColorRGBA(hex: "#F59E0B"),
            position: canvasPoint,
            zoomLock: false,
            savedZoom: Double(viewport.zoom),
            pageIndex: pIdx
        )
        document.pins.append(pin)
        editingPinID = pin.id
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func jumpToCanvasPin(_ pin: VeritasPinObject, containerSize: CGSize) {
        let targetZoom = pin.zoomLock && !zoomLocked ? CGFloat(min(max(pin.savedZoom, 0.25), 5.0)) : viewport.zoom
        let anchorXFrac: CGFloat
        let anchorYFrac: CGFloat
        switch pin.jumpAnchorRaw {
        case 0: // Top Left
            anchorXFrac = 0.20
            anchorYFrac = 0.22
        case 2: // Top Center
            anchorXFrac = 0.50
            anchorYFrac = 0.22
        default: // Center
            anchorXFrac = 0.50
            anchorYFrac = 0.45
        }
        let ox = containerSize.width * anchorXFrac - CGFloat(pin.position.x) * targetZoom
        let oy = containerSize.height * anchorYFrac - CGFloat(pin.position.y) * targetZoom
        withAnimation(.easeInOut(duration: 0.28)) {
            viewport = clampedViewport(
                CanvasViewportTransform(offset: CGPoint(x: ox, y: oy), zoom: targetZoom),
                containerWidth: containerSize.width,
                containerHeight: containerSize.height
            )
        }
        if document.layoutMode != .whiteboard {
            currentPageIndex = pageIndex(at: pin.position)
        }
    }

    func longPressTagTargetForPoint(at canvasPt: Vec2) -> LongPressTagTarget? {
        if let id = selectedImageID, document.images.contains(where: { $0.id == id }) {
            return .image(id)
        }
        if let id = selectedStickerID, document.stickers.contains(where: { $0.id == id }) {
            return .sticker(id)
        }
        if let id = selectedMediaEmbedID, document.mediaEmbeds.contains(where: { $0.id == id }) {
            return .media(id)
        }
        if let id = selectedWhiteboardPDFPageID, document.pages.contains(where: { $0.id == id && $0.pdfAssetFilename != nil }) {
            return .page(id)
        }
        if document.layoutMode != .whiteboard {
            let pIdx = pageIndex(at: canvasPt)
            if document.pages.indices.contains(pIdx) {
                return .page(document.pages[pIdx].id)
            }
        }
        return nil
    }

    func longPressTagsForTarget(_ target: LongPressTagTarget) -> [String] {
        switch target {
        case .page(let id): return document.pages.first(where: { $0.id == id })?.tags ?? []
        case .image(let id): return document.images.first(where: { $0.id == id })?.tags ?? []
        case .sticker(let id): return document.stickers.first(where: { $0.id == id })?.tags ?? []
        case .media(let id): return document.mediaEmbeds.first(where: { $0.id == id })?.tags ?? []
        }
    }

    func toggleLongPressTag(_ raw: String, target: LongPressTagTarget) {
        guard let normalized = VeritasLibraryStore.normalizePageTag(raw) else { return }
        pushUndoSnapshot()
        var changed = false
        switch target {
        case .page(let id):
            if let i = document.pages.firstIndex(where: { $0.id == id }) {
                if let e = document.pages[i].tags.firstIndex(of: normalized) { document.pages[i].tags.remove(at: e) }
                else { document.pages[i].tags.append(normalized) }
                changed = true
            }
        case .image(let id):
            if let i = document.images.firstIndex(where: { $0.id == id }) {
                if let e = document.images[i].tags.firstIndex(of: normalized) { document.images[i].tags.remove(at: e) }
                else { document.images[i].tags.append(normalized) }
                changed = true
            }
        case .sticker(let id):
            if let i = document.stickers.firstIndex(where: { $0.id == id }) {
                if let e = document.stickers[i].tags.firstIndex(of: normalized) { document.stickers[i].tags.remove(at: e) }
                else { document.stickers[i].tags.append(normalized) }
                changed = true
            }
        case .media(let id):
            if let i = document.mediaEmbeds.firstIndex(where: { $0.id == id }) {
                if let e = document.mediaEmbeds[i].tags.firstIndex(of: normalized) { document.mediaEmbeds[i].tags.remove(at: e) }
                else { document.mediaEmbeds[i].tags.append(normalized) }
                changed = true
            }
        }
        guard changed else { return }
        document.modifiedAt = Date()
        onSaveDocument(document)
        NotificationCenter.default.post(name: .veritasPageTagsDidChange, object: document.id)
    }

    @ViewBuilder
    func longPressTagPopoverView(for target: LongPressTagTarget) -> some View {
        let currentTags = longPressTagsForTarget(target)
        let presets = ["#formula", "#exam", "#doubt", "#important", "#definition", "#review"]
        let heading: String = {
            switch target {
            case .page: return "Page Tags"
            case .image: return "Image Tags"
            case .sticker: return "Sticker Tags"
            case .media: return "Media Tags"
            }
        }()
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            HStack(spacing: 6) {
                TextField("#custom_tag", text: $longPressCustomTagDraft)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit {
                        if let norm = VeritasLibraryStore.normalizePageTag(longPressCustomTagDraft),
                           !currentTags.contains(norm) {
                            toggleLongPressTag(norm, target: target)
                        }
                        longPressCustomTagDraft = ""
                    }
                Button("Add") {
                    if let norm = VeritasLibraryStore.normalizePageTag(longPressCustomTagDraft),
                       !currentTags.contains(norm) {
                        toggleLongPressTag(norm, target: target)
                    }
                    longPressCustomTagDraft = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(VeritasLibraryStore.normalizePageTag(longPressCustomTagDraft) == nil)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(presets, id: \.self) { tag in
                    let active = currentTags.contains(tag)
                    Button {
                        toggleLongPressTag(tag, target: target)
                    } label: {
                        Text(tag)
                            .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                            .foregroundStyle(active ? palette.accentBadgeForeground : palette.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? palette.accentBadgeBackground : palette.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            let customCurrent = currentTags.filter { !presets.contains($0) }
            if !customCurrent.isEmpty {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(customCurrent, id: \.self) { tag in
                            Button {
                                toggleLongPressTag(tag, target: target)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tag)
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(palette.accentBadgeBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    func longPressCanvasActionBar(at canvasPt: Vec2, containerSize: CGSize) -> some View {
        let pt = viewport.canvasToView(canvasPt)
        let tagTarget = longPressTagTargetForPoint(at: canvasPt)
        // Clamp against the bar's measured size: it can carry up to ten labelled actions, so the
        // old fixed 130pt half-width let it hang past the pane edge (clipped in Split View).
        let edge: CGFloat = 12
        let maxHalfW = max(0, (containerSize.width - 2 * edge) * 0.5)
        let maxHalfH = max(0, (containerSize.height - 2 * edge) * 0.5)
        let halfW = min(maxHalfW, longPressMenuBarSize.width > 0 ? longPressMenuBarSize.width * 0.5 : 130)
        let halfH = min(maxHalfH, longPressMenuBarSize.height > 0 ? longPressMenuBarSize.height * 0.5 : 24)
        let minCenterX = edge + halfW
        let maxCenterX = max(minCenterX, containerSize.width - edge - halfW)
        let minCenterY = edge + halfH
        let maxCenterY = max(minCenterY, containerSize.height - edge - halfH)
        let clampedX = min(max(minCenterX, pt.x), maxCenterX)
        let aboveY = pt.y - 46
        let clampedY = aboveY >= minCenterY
            ? min(aboveY, maxCenterY)
            : min(max(minCenterY, pt.y + 24 + halfH), maxCenterY)
        return HStack(spacing: VeritasFloatingPillMetrics.spacing) {
            if canPasteClipboardContent {
                Button {
                    longPressCanvasMenuPoint = nil
                    pasteClipboardAtCanvasPoint(canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "doc.on.clipboard")
                        Text("Paste").font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
            }

            if VeritasEditorClipboard.shared.linkedExcerptPayload != nil {
                Button {
                    longPressCanvasMenuPoint = nil
                    pasteLinkedExcerpt(at: canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.down.doc.fill")
                        Text("Excerpt").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.backlinkTint)
                }
                .buttonStyle(.plain)
            }

            if let tagTarget {
                let tagCount = longPressTagsForTarget(tagTarget).count
                Button {
                    longPressCustomTagDraft = ""
                    longPressTagTarget = (longPressTagTarget == tagTarget) ? nil : tagTarget
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tagCount > 0 ? "number.circle.fill" : "number")
                        Text("Tag").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tagCount > 0 ? palette.backlinkTint : palette.primaryText)
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { longPressTagTarget == tagTarget },
                    set: { if !$0 && longPressTagTarget == tagTarget { longPressTagTarget = nil } }
                )) {
                    longPressTagPopoverView(for: tagTarget)
                }
            }

            Button {
                longPressCanvasMenuPoint = nil
                createAndEditPin(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "pin.fill")
                    Text("Pin").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            // Insert Space is a toolbar tool on the Infinite Canvas, so the capsule entry is
            // Pages-notes-only — one place to find the tool, never two.
            if document.layoutMode != .whiteboard {
                Button {
                    longPressCanvasMenuPoint = nil
                    beginInsertSpace(at: canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.up.and.down")
                        Text("Space").font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
            }

            Button {
                longPressCanvasMenuPoint = nil
                insertTableAtViewportCenter(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "tablecells")
                    Text("Table").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Custom Table…") {
                    longPressCanvasMenuPoint = nil
                    chooseTableSize(at: canvasPt)
                }
                Button("Insert Collection…") {
                    longPressCanvasMenuPoint = nil
                    presentCollection(.insert, at: canvasPt)
                }
            }

            Button {
                longPressCanvasMenuPoint = nil
                insertMindMapAtViewportCenter(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                    Text("Mind Map").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                handleTapTextCanvas(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "textformat")
                    Text("Text").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                // This menu lives on the primary pane: never let a stale
                // secondary-targeting flag route these inserts to the other pane.
                onOpenInsertDialog()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "photo.on.rectangle")
                    Text("Media").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: VeritasFloatingPillMetrics.labelSize, weight: .semibold))
        .foregroundStyle(palette.primaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        // Keep the whole row on screen even when every action is available in a narrow Split pane
        // (fits naturally, otherwise scrolls), then clamp it fully inside the pane.
        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: VeritasFloatingMenuSizeKey.self, value: proxy.size)
            }
        )
        .position(x: clampedX, y: clampedY)
        .onPreferenceChange(VeritasFloatingMenuSizeKey.self) { size in
            if abs(size.width - longPressMenuBarSize.width) > 0.5 || abs(size.height - longPressMenuBarSize.height) > 0.5 {
                longPressMenuBarSize = size
            }
        }
    }


    func applyUnifiedLayerOrder(
        selectedStrokeIDs: Set<UUID> = [],
        selectedShapeIDs: Set<UUID> = [],
        selectedTextBoxIDs: Set<UUID> = [],
        selectedImageIDs: Set<UUID> = [],
        selectedStickerIDs: Set<UUID> = [],
        selectedMediaIDs: Set<UUID> = [],
        action: LayerOrderAction
    ) {
        if !selectedStrokeIDs.isEmpty {
            reorderItems(&document.strokes, selectedIDs: selectedStrokeIDs, action: action)
        }
        if !selectedShapeIDs.isEmpty {
            reorderItems(&document.shapes, selectedIDs: selectedShapeIDs, action: action)
        }
        if !selectedTextBoxIDs.isEmpty {
            reorderItems(&document.textBoxes, selectedIDs: selectedTextBoxIDs, action: action)
        }
        if !selectedImageIDs.isEmpty {
            reorderItems(&document.images, selectedIDs: selectedImageIDs, action: action)
        }
        if !selectedStickerIDs.isEmpty {
            reorderItems(&document.stickers, selectedIDs: selectedStickerIDs, action: action)
        }
        if !selectedMediaIDs.isEmpty {
            reorderItems(&document.mediaEmbeds, selectedIDs: selectedMediaIDs, action: action)
        }

        struct LayerNode {
            let kind: UnifiedLayerSlotKind
            let zOrder: Double
            let tieGroup: Int
            let arrayIndex: Int
            let isSelected: Bool
        }

        var nodes: [LayerNode] = []
        nodes.reserveCapacity(
            document.shapes.count + document.images.count + document.stickers.count +
            document.mediaEmbeds.count + document.textBoxes.count + 1
        )
        for i in document.images.indices {
            nodes.append(LayerNode(
                kind: .image(i),
                zOrder: document.images[i].zOrder,
                tieGroup: 0,
                arrayIndex: i,
                isSelected: selectedImageIDs.contains(document.images[i].id)
            ))
        }
        for i in document.stickers.indices {
            nodes.append(LayerNode(
                kind: .sticker(i),
                zOrder: document.stickers[i].zOrder,
                tieGroup: 1,
                arrayIndex: i,
                isSelected: selectedStickerIDs.contains(document.stickers[i].id)
            ))
        }
        for i in document.shapes.indices {
            nodes.append(LayerNode(
                kind: .shape(i),
                zOrder: document.shapes[i].zOrder,
                tieGroup: 2,
                arrayIndex: i,
                isSelected: selectedShapeIDs.contains(document.shapes[i].id)
            ))
        }
        nodes.append(LayerNode(
            kind: .ink,
            zOrder: document.inkZOrder,
            tieGroup: 3,
            arrayIndex: 0,
            isSelected: !selectedStrokeIDs.isEmpty
        ))
        for i in document.mediaEmbeds.indices {
            nodes.append(LayerNode(
                kind: .media(i),
                zOrder: document.mediaEmbeds[i].zOrder,
                tieGroup: 4,
                arrayIndex: i,
                isSelected: selectedMediaIDs.contains(document.mediaEmbeds[i].id)
            ))
        }
        for i in document.textBoxes.indices {
            nodes.append(LayerNode(
                kind: .textBox(i),
                zOrder: document.textBoxes[i].zOrder,
                tieGroup: 5,
                arrayIndex: i,
                isSelected: selectedTextBoxIDs.contains(document.textBoxes[i].id)
            ))
        }

        guard nodes.contains(where: { $0.isSelected }), nodes.count > 1 else { return }

        nodes.sort { lhs, rhs in
            if abs(lhs.zOrder - rhs.zOrder) > 0.0001 { return lhs.zOrder < rhs.zOrder }
            if lhs.tieGroup != rhs.tieGroup { return lhs.tieGroup < rhs.tieGroup }
            return lhs.arrayIndex < rhs.arrayIndex
        }

        switch action {
        case .bringToFront:
            let nonSel = nodes.filter { !$0.isSelected }
            let sel = nodes.filter { $0.isSelected }
            nodes = nonSel + sel
        case .sendToBack:
            let sel = nodes.filter { $0.isSelected }
            let nonSel = nodes.filter { !$0.isSelected }
            nodes = sel + nonSel
        case .bringForward:
            for i in stride(from: nodes.count - 2, through: 0, by: -1) {
                if nodes[i].isSelected && !nodes[i + 1].isSelected {
                    nodes.swapAt(i, i + 1)
                }
            }
        case .sendBackward:
            for i in 1..<nodes.count {
                if nodes[i].isSelected && !nodes[i - 1].isSelected {
                    nodes.swapAt(i, i - 1)
                }
            }
        }

        for (idx, node) in nodes.enumerated() {
            let z = Double(idx)
            switch node.kind {
            case .shape(let i): document.shapes[i].zOrder = z
            case .image(let i): document.images[i].zOrder = z
            case .sticker(let i): document.stickers[i].zOrder = z
            case .ink: document.inkZOrder = z
            case .media(let i): document.mediaEmbeds[i].zOrder = z
            case .textBox(let i): document.textBoxes[i].zOrder = z
            }
        }
    }

    func reorderItems<T: Identifiable>(_ array: inout [T], selectedIDs: Set<UUID>, action: LayerOrderAction) where T.ID == UUID {
        guard !selectedIDs.isEmpty, array.count > 1 else { return }
        switch action {
        case .bringToFront:
            let nonSel = array.filter { !selectedIDs.contains($0.id) }
            let sel = array.filter { selectedIDs.contains($0.id) }
            array = nonSel + sel
        case .sendToBack:
            let sel = array.filter { selectedIDs.contains($0.id) }
            let nonSel = array.filter { !selectedIDs.contains($0.id) }
            array = sel + nonSel
        case .bringForward:
            for i in stride(from: array.count - 2, through: 0, by: -1) {
                if selectedIDs.contains(array[i].id) && !selectedIDs.contains(array[i + 1].id) {
                    array.swapAt(i, i + 1)
                }
            }
        case .sendBackward:
            for i in 1..<array.count {
                if selectedIDs.contains(array[i].id) && !selectedIDs.contains(array[i - 1].id) {
                    array.swapAt(i, i - 1)
                }
            }
        }
    }

    @ViewBuilder
    func layerOrderingMenuContent(onOrder: @escaping (LayerOrderAction) -> Void) -> some View {
        Button {
            onOrder(.bringForward)
        } label: {
            Label("Bring Forward", systemImage: "square.2.layers.3d.top.filled")
        }
        Button {
            onOrder(.bringToFront)
        } label: {
            Label("Bring to Front", systemImage: "square.3.layers.3d.top.filled")
        }
        Button {
            onOrder(.sendBackward)
        } label: {
            Label("Send Backward", systemImage: "square.2.layers.3d.bottom.filled")
        }
        Button {
            onOrder(.sendToBack)
        } label: {
            Label("Send to Back", systemImage: "square.3.layers.3d.bottom.filled")
        }
    }

    func fontPickerPopover(boxID: UUID, currentFontFamily: String) -> some View {
        let trimmed = fontSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty
            ? Self.allSystemFontFamilies
            : Self.allSystemFontFamilies.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        return NavigationStack {
            List(filtered, id: \.self) { fam in
                Button {
                    if let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        document.textBoxes[i].fontFamily = fam
                        onSaveDocument(document)
                    }
                    showTextFontPopover = false
                } label: {
                    HStack {
                        Text(fam)
                            .font(fam == "Inter" ? .body : .custom(fam, size: 15))
                            .foregroundStyle(.primary)
                        Spacer()
                        if fam == currentFontFamily {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $fontSearchQuery, prompt: "Search fonts (\(Self.allSystemFontFamilies.count))")
            .navigationTitle("Fonts")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(width: 280, height: 380)
    }

    func isPageBackgroundDark(atPageIndex pageIndex: Int) -> Bool {
        let isPDFPage = document.pages.indices.contains(pageIndex) && document.pages[pageIndex].pdfAssetFilename != nil
        if isPDFPage { return false }
        return document.paperColor.isDarkPaper
    }

    func displayTextColor(for box: NoteTextBox) -> ColorRGBA {
        let isDarkBG = isPageBackgroundDark(atPageIndex: box.pageIndex)
        if box.deepLinkSource != nil {
            return isDarkBG ? .white : ColorRGBA(r: 0.08, g: 0.09, b: 0.11, a: 1.0)
        }
        return box.color.resolvedForPaper(
            isDarkPaper: isDarkBG,
            contentMatchesTheme: settings.contentMatchesTheme,
            authoredPaperDark: box.authoredPaperDark
        )
    }

    func contrastingTextColorForStorage(atPageIndex pageIndex: Int) -> ColorRGBA {
        // Text now renders literally, so return the readable colour for this page directly.
        isPageBackgroundDark(atPageIndex: pageIndex) ? .white : .black
    }

    func canonicalDefaultInkForCurrentTheme() -> ColorRGBA {
        contrastingTextColorForStorage(atPageIndex: currentPageIndex)
    }

    func canonicalColorForStorage(_ rawColor: ColorRGBA) -> ColorRGBA {
        // Keep colors stored in canonical light-paper coordinates when contentMatchesTheme is enabled
        rawColor
    }

    func syncDefaultColorsToThemeIfNeeded() {
        // Single source of truth (shared with NoteEditorView). Never clobbers an explicit literal
        // Black/White choice, and treats pen & pencil independently.
        styleState = VeritasInkThemeDefaultSync.synced(
            styleState,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme
        )
    }

    /// Auto-switches the selected Black ⇄ White (pen, pencil, shape stroke/fill, pinned quick
    /// swatches) when the paper polarity actually changes, so the active chip and pinned palette
    /// follow the canvas. The mirror is reversible, so flipping the paper back restores everything.
    func flipSelectionColorsForPaperChange() {
        styleState = VeritasInkThemeDefaultSync.synced(
            styleState,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme
        )
    }

    func refreshBacklinks() {
        let targetNoteID = document.id
        let storeRef = store
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = storeRef.loadBacklinks(forNoteID: targetNoteID)
            DispatchQueue.main.async {
                if self.document.id == targetNoteID {
                    self.backlinksByPage = loaded
                }
            }
        }
    }


    func copyExcerptToClipboard(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil
    ) {
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? pageIndex(at: Vec2(r.midX, r.midY))
        } else if let pdfReg = lassoPDFRegion {
            srcPageIdx = pdfReg.pageIndex
            srcRect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = pageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }
        guard let payload = VeritasDeepLinkExcerptHelper.makePayload(
            kind: kind,
            from: document,
            sourceAssetDir: assetDirectory,
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            contentMatchesTheme: settings.contentMatchesTheme,
            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            clipPolygon: explicitRect == nil && lassoPDFRegion != nil ? lassoSelectionPolygon : [],
            store: store
        ) else {
            onShowToast("Could not capture excerpt")
            return
        }
        VeritasEditorClipboard.shared.linkedExcerptPayload = payload
        if case .visualSnapshot = kind, let data = payload.imageData, let image = UIImage(data: data) {
            UIPasteboard.general.image = image
        } else if let txt = payload.text, !txt.isEmpty {
            UIPasteboard.general.string = txt
        }
        onShowToast("Copied linked excerpt")
    }

    func pasteLinkedExcerpt(at canvasPt: Vec2) {
        guard let payload = VeritasEditorClipboard.shared.linkedExcerptPayload else { return }
        pushUndoSnapshot()
        var updated = document
        let ok = VeritasDeepLinkExcerptHelper.insertPayload(
            payload,
            into: &updated,
            targetStore: store,
            preferredCanvasDropPoint: canvasPt,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
        )
        if ok {
            document = updated
            onSaveDocument(updated)
            refreshBacklinks()
            ocrIndexer.syncImagesImmediately(document: updated)
            onShowToast("Pasted linked excerpt")
        }
    }


}

private struct VeritasRecordingLiveBadge: View {
    @ObservedObject var clock: AudioSyncClock
    let formatSeconds: (Double) -> String

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 8 + CGFloat(clock.recordingMeterLevel) * 5, height: 8 + CGFloat(clock.recordingMeterLevel) * 5)
                .animation(.easeOut(duration: 0.1), value: clock.recordingMeterLevel)
            Text("REC \(formatSeconds(clock.currentTimeSeconds))")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.red)
        }
    }
}

private struct VeritasPlaybackLiveLabel: View {
    @ObservedObject var clock: AudioSyncClock
    let isPlaying: Bool
    let ownsPlayer: Bool
    let fallbackDuration: Double
    let trackCount: Int
    let primaryText: Color
    let formatSeconds: (Double) -> String

    var body: some View {
        Text(ownsPlayer && (isPlaying || clock.currentTimeSeconds > 0)
             ? "\(formatSeconds(clock.currentTimeSeconds)) / \(formatSeconds(max(clock.durationSeconds, fallbackDuration)))"
             : "\(trackCount) Audio")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(primaryText)
    }
}
