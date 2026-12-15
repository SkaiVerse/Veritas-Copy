import Foundation
import DocumentModel
import InkEngineMath

// MARK: - Space Insertion Divider Mode & Preferences

enum SpaceDividerMode: String, CaseIterable, Identifiable {
    case pushAll = "Push All"
    case smartPush = "Smart Push"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .pushAll: return "All"
        case .smartPush: return "Smart"
        }
    }

    var systemImage: String {
        switch self {
        case .pushAll: return "arrow.down.to.line"
        case .smartPush: return "arrow.down.right.and.arrow.up.left"
        }
    }
}

enum SpaceDividerPreferences {
    private static let defaultsKey = "veritas.spaceDividerMode"

    static func loadMode() -> SpaceDividerMode {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let mode = SpaceDividerMode(rawValue: raw) else {
            return .pushAll
        }
        return mode
    }

    static func saveMode(_ mode: SpaceDividerMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: defaultsKey)
    }
}

struct SpaceDividerResult {
    let didMutate: Bool
    let appliedDividerDelta: Double
    let toastMessage: String
}

// MARK: - Deterministic Space Divider Solver (Push All & Smart Push)

enum SpaceDividerLayoutEngine {
    static let minBreathingGap: Double = 16.0
    static let pageMargin: Double = 8.0
    static let nextPageTopPad: Double = 18.0
    static let interPageGap: Double = 16.0

    private enum MemberRef: Hashable {
        case stroke(Int)
        case shape(Int)
        case textBox(Int)
        case image(Int)
        case sticker(Int)
        case mediaEmbed(Int)
        case table(Int)
        case tape(Int)
        case mindMap(Int)
        case pin(Int)
        case whiteboardPDF(Int)
    }

    private struct ElementEntry {
        let member: MemberRef
        let rect: RectD
        let pageIndex: Int
        let groupID: UUID?
        let parentStickerID: UUID?
        let stickerID: UUID?
    }

    private struct IndivisibleUnit {
        var bounds: RectD
        var members: [MemberRef]
        var pageIndices: Set<Int>

        var leading: Double = 0
        var trailing: Double = 0
    }

    private struct AxisBand {
        var leading: Double
        var trailing: Double
        var unitIndices: [Int]
    }

    // MARK: - Public Entry

    static func applySpaceDividerPush(
        to doc: inout VeritasDocument,
        direction: SpaceDividerDirection,
        mode: SpaceDividerMode,
        dividerCoord: Double,
        rawDelta: Double,
        currentPageIndex: Int
    ) -> SpaceDividerResult {
        switch direction {
        case .down, .right:
            guard rawDelta >= 2.0 else {
                return SpaceDividerResult(didMutate: false, appliedDividerDelta: 0, toastMessage: "")
            }
        case .up, .left:
            guard rawDelta <= -2.0 else {
                return SpaceDividerResult(didMutate: false, appliedDividerDelta: 0, toastMessage: "")
            }
        }

        let isWhiteboard = (doc.layoutMode == .whiteboard)
        let targetPage: Int? = isWhiteboard ? nil : max(0, min(currentPageIndex, max(0, doc.pages.count - 1)))
        let sign: Double = (direction == .down || direction == .right) ? 1.0 : -1.0
        var dragAmount = abs(rawDelta)
        let horizontalAxis = direction.isHorizontal // vertical push (Down/Up)

        let units = buildUnits(in: doc, scopedToPage: targetPage, direction: direction)
        let activeIndices = units.indices.filter { idx in
            isOnActiveSide(unit: units[idx], direction: direction, dividerCoord: dividerCoord)
        }

        guard !activeIndices.isEmpty else {
            return SpaceDividerResult(
                didMutate: false,
                appliedDividerDelta: 0,
                toastMessage: "Nothing in \(direction.rawValue.lowercased()) direction"
            )
        }

        var unitShifts: [Int: Double] = [:]

        switch mode {
        case .pushAll:
            if !isWhiteboard, !doc.pages.isEmpty, let page = targetPage, direction == .up {
                let pRect = pageBounds(in: doc, pageIndex: page)
                let minY = activeIndices.map { units[$0].bounds.minY }.min() ?? pRect.y
                let maxAllowed = max(0.0, minY - (pRect.y + pageMargin))
                dragAmount = min(dragAmount, maxAllowed)
            }
            guard dragAmount >= 1.0 else {
                return SpaceDividerResult(didMutate: false, appliedDividerDelta: 0, toastMessage: "Space limit reached")
            }
            let signedDelta = dragAmount * sign
            for idx in activeIndices {
                unitShifts[idx] = signedDelta
            }

        case .smartPush:
            var bands = buildOverlappingBands(units: units, activeIndices: activeIndices)
            guard !bands.isEmpty else {
                return SpaceDividerResult(didMutate: false, appliedDividerDelta: 0, toastMessage: "")
            }

            if !isWhiteboard, !doc.pages.isEmpty, let page = targetPage, direction == .up, page == 0 {
                // Page 0 is the top of the page stack, so Smart Push Up doubles as its own
                // overflow sink: clamp so page-0 content absorbs gaps down to the 16pt breathing
                // space and stops cleanly at the page-0 top margin. For `targetPage > 0` the push
                // is left uncapped here and `cascadePagesOverflowUpward` re-homes overflow onto
                // the page above (with page 0 as the terminal, margin-clamped page).
                let pRect = pageBounds(in: doc, pageIndex: page)
                let orientedTopLimit = -(pRect.y + pageMargin)
                dragAmount = clampedUpwardSmartDragAmount(
                    bands: bands,
                    requestedDrag: dragAmount,
                    orientedLimit: orientedTopLimit
                )
            }
            guard dragAmount >= 1.0 else {
                return SpaceDividerResult(didMutate: false, appliedDividerDelta: 0, toastMessage: "Space limit reached")
            }

            let bandShifts = computeSmartBandShifts(bands: &bands, dragAmount: dragAmount)
            for (bIdx, band) in bands.enumerated() {
                let signedShift = bandShifts[bIdx] * sign
                guard abs(signedShift) > 1e-4 else { continue }
                for uIdx in band.unitIndices {
                    unitShifts[uIdx] = signedShift
                }
            }
        }

        guard !unitShifts.isEmpty else {
            return SpaceDividerResult(didMutate: false, appliedDividerDelta: 0, toastMessage: "Space limit reached")
        }

        // Apply shifts uniformly to every member inside each shifted indivisible unit
        for (uIdx, signedShift) in unitShifts {
            let dx = horizontalAxis ? 0.0 : signedShift
            let dy = horizontalAxis ? signedShift : 0.0
            translateUnitMembers(units[uIdx].members, dx: dx, dy: dy, in: &doc)
        }

        if !isWhiteboard, !doc.pages.isEmpty, let page = targetPage {
            if direction == .right || direction == .left {
                wrapHorizontalOverflowUnits(
                    in: &doc,
                    pageIndex: page,
                    direction: direction,
                    mode: mode
                )
            }
            if direction == .down || direction == .right || direction == .left {
                cascadePagesOverflow(in: &doc, startPage: page)
            }
            if mode == .smartPush, direction == .up {
                cascadePagesOverflowUpward(in: &doc, startPage: page)
            }
        }

        let pagesSnapshot = doc.pages
        let layoutMode = doc.layoutMode
        UniversalConnectorHelper.syncAttachedArrows(in: &doc) { pt in
            pageIndex(forPoint: pt, pages: pagesSnapshot, layoutMode: layoutMode)
        }

        let appliedDelta = dragAmount * sign
        let toast = mode == .smartPush
            ? "Smart push \(direction.rawValue.lowercased())"
            : "Added \(direction.rawValue.lowercased()) space"
        return SpaceDividerResult(
            didMutate: true,
            appliedDividerDelta: appliedDelta,
            toastMessage: toast
        )
    }

    // MARK: - Build Indivisible Units (GroupID + Sticker Mini-Canvas Union-Find)

    private static func buildUnits(
        in doc: VeritasDocument,
        scopedToPage targetPage: Int?,
        direction: SpaceDividerDirection
    ) -> [IndivisibleUnit] {
        var entries: [ElementEntry] = []

        func tapeBounds(_ tape: TapeStrip) -> RectD {
            let pts = tape.pathPoints
            let xs = pts.map(\.x)
            let ys = pts.map(\.y)
            let minX = xs.min() ?? tape.start.x
            let maxX = xs.max() ?? tape.end.x
            let minY = ys.min() ?? tape.start.y
            let maxY = ys.max() ?? tape.end.y
            return RectD(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        }

        func mindMapBounds(_ map: VeritasMindMapObject) -> RectD? {
            let xs = map.nodes.map(\.position.x)
            let ys = map.nodes.map(\.position.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return nil }
            return RectD(x: minX - 58, y: minY - 18, width: max(1, maxX - minX + 116), height: max(1, maxY - minY + 36))
        }

        for i in doc.strokes.indices {
            let s = doc.strokes[i]
            entries.append(ElementEntry(
                member: .stroke(i),
                rect: s.bounds,
                pageIndex: s.pageIndex,
                groupID: s.groupID,
                parentStickerID: s.parentStickerID,
                stickerID: nil
            ))
        }
        for i in doc.shapes.indices {
            let sh = doc.shapes[i]
            // Loose attached arrows follow their attached target elements automatically via syncAttachedArrows.
            // If an attached arrow is explicitly grouped/sticker-attached, keep it inside its unit so group bounds match.
            let isAttachedConnector = (sh.startAttachment != nil || sh.endAttachment != nil)
            if isAttachedConnector && sh.groupID == nil && sh.parentStickerID == nil {
                continue
            }
            entries.append(ElementEntry(
                member: .shape(i),
                rect: CanvasSelectionTransforms.tightBoundingRect(for: sh),
                pageIndex: sh.pageIndex,
                groupID: sh.groupID,
                parentStickerID: sh.parentStickerID,
                stickerID: nil
            ))
        }
        for i in doc.textBoxes.indices {
            let tb = doc.textBoxes[i]
            entries.append(ElementEntry(
                member: .textBox(i),
                rect: tb.rect,
                pageIndex: tb.pageIndex,
                groupID: tb.groupID,
                parentStickerID: tb.parentStickerID,
                stickerID: nil
            ))
        }
        for i in doc.images.indices {
            let im = doc.images[i]
            entries.append(ElementEntry(
                member: .image(i),
                rect: im.rect,
                pageIndex: im.pageIndex,
                groupID: im.groupID,
                parentStickerID: nil,
                stickerID: nil
            ))
        }
        for i in doc.stickers.indices {
            let st = doc.stickers[i]
            entries.append(ElementEntry(
                member: .sticker(i),
                rect: st.rect,
                pageIndex: st.pageIndex,
                groupID: st.groupID,
                parentStickerID: nil,
                stickerID: st.id
            ))
        }
        for i in doc.mediaEmbeds.indices {
            let me = doc.mediaEmbeds[i]
            entries.append(ElementEntry(
                member: .mediaEmbed(i),
                rect: me.rect,
                pageIndex: me.pageIndex,
                groupID: me.groupID,
                parentStickerID: nil,
                stickerID: nil
            ))
        }
        for i in doc.tables.indices {
            let tbl = doc.tables[i]
            entries.append(ElementEntry(
                member: .table(i),
                rect: tbl.rect,
                pageIndex: tbl.pageIndex,
                groupID: tbl.groupID,
                parentStickerID: nil,
                stickerID: nil
            ))
        }
        for i in doc.tapes.indices {
            let tp = doc.tapes[i]
            entries.append(ElementEntry(
                member: .tape(i),
                rect: tapeBounds(tp),
                pageIndex: tp.pageIndex,
                groupID: tp.groupID,
                parentStickerID: nil,
                stickerID: nil
            ))
        }
        for i in doc.mindMaps.indices {
            let mm = doc.mindMaps[i]
            guard let r = mindMapBounds(mm) else { continue }
            entries.append(ElementEntry(
                member: .mindMap(i),
                rect: r,
                pageIndex: mm.pageIndex,
                groupID: mm.groupID,
                parentStickerID: nil,
                stickerID: nil
            ))
        }
        for i in doc.pins.indices {
            let pn = doc.pins[i]
            let r = RectD(x: pn.position.x - 10, y: pn.position.y - 10, width: 20, height: 20)
            entries.append(ElementEntry(
                member: .pin(i),
                rect: r,
                pageIndex: pn.pageIndex,
                groupID: pn.groupID,
                parentStickerID: nil,
                stickerID: nil
            ))
        }
        if doc.layoutMode == .whiteboard {
            for i in doc.pages.indices where doc.pages[i].pdfAssetFilename != nil {
                let pg = doc.pages[i]
                let r = RectD(x: pg.originX ?? 0, y: pg.originY ?? 0, width: pg.width, height: pg.height)
                entries.append(ElementEntry(
                    member: .whiteboardPDF(i),
                    rect: r,
                    pageIndex: pg.index,
                    groupID: pg.groupID,
                    parentStickerID: nil,
                    stickerID: nil
                ))
            }
        }

        guard !entries.isEmpty else { return [] }

        // Union-find across entries: unify any entries sharing non-nil `groupID` OR linked via `parentStickerID`.
        var parent = Array(0..<entries.count)
        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }
        func unite(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        var stickerEntryIndexByID: [UUID: Int] = [:]
        var firstEntryForGroupID: [UUID: Int] = [:]
        for (idx, e) in entries.enumerated() {
            if let sid = e.stickerID {
                stickerEntryIndexByID[sid] = idx
            }
            if let gid = e.groupID {
                if let first = firstEntryForGroupID[gid] {
                    unite(first, idx)
                } else {
                    firstEntryForGroupID[gid] = idx
                }
            }
        }
        for (idx, e) in entries.enumerated() {
            if let parentSID = e.parentStickerID, let stickerIdx = stickerEntryIndexByID[parentSID] {
                unite(stickerIdx, idx)
            }
        }

        var bucketOrder: [Int] = []
        var bucketEntries: [Int: [ElementEntry]] = [:]
        for (idx, e) in entries.enumerated() {
            let root = find(idx)
            if bucketEntries[root] == nil {
                bucketOrder.append(root)
            }
            bucketEntries[root, default: []].append(e)
        }

        var result: [IndivisibleUnit] = []
        result.reserveCapacity(bucketOrder.count)
        for root in bucketOrder {
            guard let group = bucketEntries[root], let first = group.first else { continue }
            var pageSet = Set<Int>()
            var bounds = first.rect
            var members: [MemberRef] = []
            members.reserveCapacity(group.count)
            for item in group {
                pageSet.insert(item.pageIndex)
                bounds = bounds.union(item.rect)
                members.append(item.member)
            }
            if let targetPage, !pageSet.contains(targetPage) {
                continue
            }
            var unit = IndivisibleUnit(bounds: bounds, members: members, pageIndices: pageSet)
            let (lead, trail) = orientedInterval(for: bounds, direction: direction)
            unit.leading = lead
            unit.trailing = trail
            result.append(unit)
        }
        return result
    }

    private static func orientedInterval(for rect: RectD, direction: SpaceDividerDirection) -> (leading: Double, trailing: Double) {
        switch direction {
        case .down: return (rect.minY, rect.maxY)
        case .up: return (-rect.maxY, -rect.minY)
        case .right: return (rect.minX, rect.maxX)
        case .left: return (-rect.maxX, -rect.minX)
        }
    }

    private static func isOnActiveSide(unit: IndivisibleUnit, direction: SpaceDividerDirection, dividerCoord: Double) -> Bool {
        switch direction {
        case .down: return unit.bounds.minY >= dividerCoord
        case .up: return unit.bounds.maxY <= dividerCoord
        case .right: return unit.bounds.minX >= dividerCoord
        case .left: return unit.bounds.maxX <= dividerCoord
        }
    }

    // MARK: - Smart Push Axis Bands & Domino Absorption

    private static func buildOverlappingBands(units: [IndivisibleUnit], activeIndices: [Int]) -> [AxisBand] {
        let sorted = activeIndices.sorted { lhs, rhs in
            let a = units[lhs]
            let b = units[rhs]
            if abs(a.leading - b.leading) > 0.01 { return a.leading < b.leading }
            return a.trailing < b.trailing
        }
        var bands: [AxisBand] = []
        for uIdx in sorted {
            let u = units[uIdx]
            if var last = bands.popLast() {
                // Merge units whose intervals overlap on the push axis (side-by-side / same-line alignment)
                if u.leading < last.trailing - 0.01 {
                    last.trailing = max(last.trailing, u.trailing)
                    last.unitIndices.append(uIdx)
                    bands.append(last)
                } else {
                    bands.append(last)
                    bands.append(AxisBand(leading: u.leading, trailing: u.trailing, unitIndices: [uIdx]))
                }
            } else {
                bands.append(AxisBand(leading: u.leading, trailing: u.trailing, unitIndices: [uIdx]))
            }
        }
        return bands
    }

    private static func computeSmartBandShifts(bands: inout [AxisBand], dragAmount: Double) -> [Double] {
        guard !bands.isEmpty else { return [] }
        var shifts = Array(repeating: 0.0, count: bands.count)
        shifts[0] = dragAmount
        for i in 1..<bands.count {
            let originalGap = max(0.0, bands[i].leading - bands[i - 1].trailing)
            let preservedGap = min(minBreathingGap, originalGap)
            let newTrailingOfPrev = bands[i - 1].trailing + shifts[i - 1]
            shifts[i] = max(0.0, (newTrailingOfPrev + preservedGap) - bands[i].leading)
        }
        return shifts
    }

    private static func clampedUpwardSmartDragAmount(
        bands: [AxisBand],
        requestedDrag: Double,
        orientedLimit: Double
    ) -> Double {
        var lo = 0.0
        var hi = requestedDrag
        func maxEnd(for drag: Double) -> Double {
            var tmp = bands
            let shifts = computeSmartBandShifts(bands: &tmp, dragAmount: drag)
            var peak = -Double.infinity
            for i in bands.indices {
                peak = max(peak, bands[i].trailing + shifts[i])
            }
            return peak
        }
        if maxEnd(for: hi) <= orientedLimit { return hi }
        if maxEnd(for: 0.0) >= orientedLimit { return 0.0 }
        for _ in 0..<24 {
            let mid = (lo + hi) * 0.5
            if maxEnd(for: mid) <= orientedLimit {
                lo = mid
            } else {
                hi = mid
            }
        }
        return lo
    }

    // MARK: - Horizontal Overflow Row-Wrap & Cascade (Pages Mode)

    private static func wrapHorizontalOverflowUnits(
        in doc: inout VeritasDocument,
        pageIndex p: Int,
        direction: SpaceDividerDirection,
        mode: SpaceDividerMode
    ) {
        guard doc.layoutMode != .whiteboard, doc.pages.indices.contains(p) else { return }
        let pBounds = pageBounds(in: doc, pageIndex: p)
        let leftEdge = pBounds.x + pageMargin
        let rightEdge = pBounds.maxX - pageMargin
        let usableWidth = max(40.0, rightEdge - leftEdge)

        let units = buildUnits(in: doc, scopedToPage: p, direction: direction)
        guard !units.isEmpty else { return }

        var wrappedIndices: [Int] = []
        var nonWrappedIndices: [Int] = []
        for idx in units.indices {
            let r = units[idx].bounds
            let overflows: Bool
            if direction == .right {
                overflows = r.maxX > rightEdge + 0.5 && !(r.width >= usableWidth - 1.0 && r.minX <= leftEdge + 1.0)
            } else {
                overflows = r.minX < leftEdge - 0.5 && !(r.width >= usableWidth - 1.0 && r.maxX >= rightEdge - 1.0)
            }
            if overflows {
                wrappedIndices.append(idx)
            } else {
                nonWrappedIndices.append(idx)
            }
        }
        guard !wrappedIndices.isEmpty else { return }

        let sortedWrapped = wrappedIndices.sorted { a, b in
            let ra = units[a].bounds
            let rb = units[b].bounds
            if abs(ra.minY - rb.minY) > 1.0 { return ra.minY < rb.minY }
            return ra.minX < rb.minX
        }

        // Start wrapped rows just beneath any non-wrapped items sharing the original vertical band
        let origWrappedMinY = sortedWrapped.map { units[$0].bounds.minY }.min() ?? pBounds.y
        let origWrappedMaxY = sortedWrapped.map { units[$0].bounds.maxY }.max() ?? pBounds.y
        let sameRowMaxY = nonWrappedIndices
            .map { units[$0].bounds }
            .filter { $0.maxY > origWrappedMinY && $0.minY < origWrappedMaxY }
            .map(\.maxY)
            .max()
        let firstWrappedY = max(origWrappedMinY, (sameRowMaxY ?? origWrappedMinY) + 12.0)

        var rowY = firstWrappedY
        var rowHeight = 0.0
        var cursorX = (direction == .right) ? (leftEdge + 6.0) : (rightEdge - 6.0)
        var wrappedBottom = firstWrappedY

        for uIdx in sortedWrapped {
            let b = units[uIdx].bounds
            let targetX: Double
            if direction == .right {
                if cursorX > leftEdge + 6.0 && cursorX + b.width > rightEdge {
                    rowY += rowHeight + 12.0
                    rowHeight = 0.0
                    cursorX = leftEdge + 6.0
                }
                let clampedW = min(b.width, usableWidth)
                targetX = min(cursorX, max(leftEdge, rightEdge - clampedW))
                cursorX = targetX + b.width + 12.0
            } else {
                if cursorX < rightEdge - 6.0 && cursorX - b.width < leftEdge {
                    rowY += rowHeight + 12.0
                    rowHeight = 0.0
                    cursorX = rightEdge - 6.0
                }
                let clampedW = min(b.width, usableWidth)
                targetX = max(leftEdge, min(cursorX - b.width, rightEdge - clampedW))
                cursorX = targetX - 12.0
            }

            let dx = targetX - b.minX
            let dy = rowY - b.minY
            translateUnitMembers(units[uIdx].members, dx: dx, dy: dy, in: &doc)
            rowHeight = max(rowHeight, b.height)
            wrappedBottom = max(wrappedBottom, rowY + b.height)
        }

        // Push non-wrapped downstream units underneath the row cleanly so wrapped content never overlaps them
        let downstreamIndices = nonWrappedIndices.filter { idx in
            let r = units[idx].bounds
            return r.minY >= origWrappedMaxY - 0.5
        }
        if !downstreamIndices.isEmpty {
            let minDownstreamY = downstreamIndices.map { units[$0].bounds.minY }.min() ?? wrappedBottom
            let neededPush = (wrappedBottom + 12.0) - minDownstreamY
            if neededPush > 0.5 {
                if mode == .smartPush {
                    let downUnits = buildUnits(in: doc, scopedToPage: p, direction: .down)
                    let wrappedMembers = Set(sortedWrapped.flatMap { units[$0].members })
                    let eligibleDownIndices = downUnits.indices.filter { dIdx in
                        !downUnits[dIdx].members.contains(where: { wrappedMembers.contains($0) }) &&
                        downUnits[dIdx].bounds.minY >= minDownstreamY - 0.5
                    }
                    var bands = buildOverlappingBands(units: downUnits, activeIndices: eligibleDownIndices)
                    let shifts = computeSmartBandShifts(bands: &bands, dragAmount: neededPush)
                    for (bIdx, band) in bands.enumerated() where shifts[bIdx] > 0.5 {
                        for dIdx in band.unitIndices {
                            translateUnitMembers(downUnits[dIdx].members, dx: 0, dy: shifts[bIdx], in: &doc)
                        }
                    }
                } else {
                    for idx in downstreamIndices {
                        translateUnitMembers(units[idx].members, dx: 0, dy: neededPush, in: &doc)
                    }
                }
            }
        }
    }

    // MARK: - Strict Unit-Safe Downward Page Overflow & Inter-Page Cascade

    static func cascadePagesOverflow(in doc: inout VeritasDocument, startPage: Int) {
        guard doc.layoutMode != .whiteboard, !doc.pages.isEmpty else { return }
        var p = max(0, startPage)
        var safetyPasses = 0

        while p < doc.pages.count && safetyPasses < 64 {
            safetyPasses += 1
            let pBounds = pageBounds(in: doc, pageIndex: p)
            let limitY = pBounds.maxY - pageMargin
            let pageUnits = buildUnits(in: doc, scopedToPage: p, direction: .down)

            var anchorMinY: Double? = nil
            for u in pageUnits {
                let r = u.bounds
                if r.height > pBounds.height * 0.65 && r.minY < pBounds.midY { continue }
                if r.maxY > limitY {
                    anchorMinY = anchorMinY.map { min($0, r.minY) } ?? r.minY
                }
            }
            guard let anchorMinY else { break }

            let lineGroupMinY = anchorMinY - 12.0
            let overflowingUnits = pageUnits.filter { u in
                let r = u.bounds
                if r.height > pBounds.height * 0.65 && r.minY < pBounds.midY { return false }
                return r.maxY > limitY || (r.minY >= lineGroupMinY && r.maxY > limitY - 16.0)
            }
            guard !overflowingUnits.isEmpty else { break }

            let moveTop = overflowingUnits.map { $0.bounds.minY }.min() ?? anchorMinY
            let moveBottom = overflowingUnits.map { $0.bounds.maxY }.max() ?? limitY
            let blockHeight = max(0, moveBottom - moveTop)

            let nextPage = p + 1
            if nextPage >= doc.pages.count {
                let basePage = doc.pages[p]
                doc.pages.append(VeritasPage(index: doc.pages.count, width: basePage.width, height: basePage.height))
            } else if doc.pages[nextPage].pdfAssetFilename != nil {
                // Insert a blank overflow sheet before any PDF page so annotations never shift onto PDF text
                let basePage = doc.pages[p]
                let shiftDown = basePage.height + interPageGap
                doc.pages.insert(VeritasPage(index: nextPage, width: basePage.width, height: basePage.height), at: nextPage)
                for idx in doc.pages.indices { doc.pages[idx].index = idx }
                shiftAllElements(fromPageIndex: nextPage, dy: shiftDown, deltaPageIndex: 1, in: &doc)
            }

            let nextBounds = pageBounds(in: doc, pageIndex: nextPage)
            let nextStartY = nextBounds.y + nextPageTopPad
            let requiredClearY = nextStartY + blockHeight + 12.0

            let nextUnits = buildUnits(in: doc, scopedToPage: nextPage, direction: .down)
            if let existingMinY = nextUnits.map({ $0.bounds.minY }).min(), existingMinY < requiredClearY {
                let pushDY = requiredClearY - existingMinY
                for u in nextUnits {
                    translateUnitMembers(u.members, dx: 0, dy: pushDY, newPage: nextPage, in: &doc)
                }
            }

            let moveDY = nextStartY - moveTop
            for u in overflowingUnits {
                translateUnitMembers(u.members, dx: 0, dy: moveDY, newPage: nextPage, in: &doc)
            }

            p = nextPage
        }
    }

    // MARK: - Strict Unit-Safe Upward Page Overflow & Inter-Page Cascade

    /// Mirrors `cascadePagesOverflow` for the upward direction: any indivisible unit whose top
    /// has crossed above its page's top margin is re-homed onto the page above, pushing that
    /// page's existing content up as needed. When the page above is an imported PDF page, a
    /// blank sheet is inserted after it so annotations never shift onto the PDF text.
    static func cascadePagesOverflowUpward(in doc: inout VeritasDocument, startPage: Int) {
        guard doc.layoutMode != .whiteboard, !doc.pages.isEmpty else { return }
        var p = min(max(0, startPage), doc.pages.count - 1)
        var safetyPasses = 0

        while p > 0 && safetyPasses < 64 {
            safetyPasses += 1
            let pBounds = pageBounds(in: doc, pageIndex: p)
            let topLimit = pBounds.y + pageMargin
            let pageUnits = buildUnits(in: doc, scopedToPage: p, direction: .up)

            var anchorMaxY: Double? = nil
            for u in pageUnits {
                let r = u.bounds
                if r.height > pBounds.height * 0.65 && r.maxY > pBounds.midY { continue }
                if r.minY < topLimit {
                    anchorMaxY = anchorMaxY.map { max($0, r.maxY) } ?? r.maxY
                }
            }
            guard let anchorMaxY else { break }

            let lineGroupMaxY = anchorMaxY + 12.0
            let overflowingUnits = pageUnits.filter { u in
                let r = u.bounds
                if r.height > pBounds.height * 0.65 && r.maxY > pBounds.midY { return false }
                return r.minY < topLimit || (r.maxY <= lineGroupMaxY && r.minY < topLimit + 16.0)
            }
            guard !overflowingUnits.isEmpty else { break }

            let moveTop = overflowingUnits.map { $0.bounds.minY }.min() ?? topLimit
            let moveBottom = overflowingUnits.map { $0.bounds.maxY }.max() ?? topLimit
            let blockHeight = max(0, moveBottom - moveTop)
            let overflowMemberSet = Set(overflowingUnits.flatMap { $0.members })

            var prevPage = p - 1
            if doc.pages[prevPage].pdfAssetFilename != nil {
                // Insert a blank overflow sheet AFTER the PDF page (shifting that page's slot) so
                // annotations never shift onto PDF text; then move the overflow onto that sheet.
                let basePage = doc.pages[prevPage]
                let shiftDown = basePage.height + interPageGap
                doc.pages.insert(VeritasPage(index: p, width: basePage.width, height: basePage.height), at: p)
                for idx in doc.pages.indices { doc.pages[idx].index = idx }
                shiftAllElements(fromPageIndex: p, dy: shiftDown, deltaPageIndex: 1, in: &doc)
                for u in overflowingUnits {
                    translateUnitMembers(u.members, dx: 0, dy: -shiftDown, newPage: p, in: &doc)
                }
                prevPage = p
            }

            let prevBounds = pageBounds(in: doc, pageIndex: prevPage)
            let prevBottomLimitY = prevBounds.maxY - pageMargin
            let requiredClearTopY = prevBottomLimitY - blockHeight - 12.0

            // Push the previous page's existing content up out of the target band (excluding the
            // block we are about to place). Any content that then crosses its own top margin is
            // handled by the next loop iteration.
            let prevUnits = buildUnits(in: doc, scopedToPage: prevPage, direction: .up)
                .filter { u in !u.members.contains(where: { overflowMemberSet.contains($0) }) }
            if let existingMaxY = prevUnits.map({ $0.bounds.maxY }).max(), existingMaxY > requiredClearTopY {
                let pushDY = requiredClearTopY - existingMaxY
                for u in prevUnits {
                    translateUnitMembers(u.members, dx: 0, dy: pushDY, newPage: prevPage, in: &doc)
                }
            }

            // Place the block flush against the previous page's bottom margin.
            let moveDY = prevBottomLimitY - moveBottom
            for u in overflowingUnits {
                translateUnitMembers(u.members, dx: 0, dy: moveDY, newPage: prevPage, in: &doc)
            }

            p = prevPage
        }

        // Terminal strict-margin clamp: page 0 has no page above it, so any content pushed past
        // its top margin is nudged back inside. The `targetPage > 0` path relies on this because
        // its push is intentionally left uncapped before the cascade runs.
        let page0TopLimit = pageBounds(in: doc, pageIndex: 0).y + pageMargin
        let page0Units = buildUnits(in: doc, scopedToPage: 0, direction: .up)
        if let minY = page0Units.map({ $0.bounds.minY }).min(), minY < page0TopLimit {
            let dy = page0TopLimit - minY
            for u in page0Units {
                translateUnitMembers(u.members, dx: 0, dy: dy, newPage: 0, in: &doc)
            }
        }
    }

    // MARK: - Helpers (Bounds, Page Index, Member Translation)

    private static func pageBounds(in doc: VeritasDocument, pageIndex idx: Int) -> RectD {
        guard !doc.pages.isEmpty else { return RectD(x: 0, y: 0, width: 612, height: 792) }
        let safeIdx = max(0, min(idx, doc.pages.count - 1))
        var y = 0.0
        for i in 0..<safeIdx {
            y += doc.pages[i].height + interPageGap
        }
        let p = doc.pages[safeIdx]
        return RectD(x: 0, y: y, width: p.width, height: p.height)
    }

    private static func pageIndex(forPoint pt: Vec2, in doc: VeritasDocument) -> Int {
        pageIndex(forPoint: pt, pages: doc.pages, layoutMode: doc.layoutMode)
    }

    private static func pageIndex(forPoint pt: Vec2, pages: [VeritasPage], layoutMode: CanvasLayoutMode) -> Int {
        guard layoutMode != .whiteboard, !pages.isEmpty else { return 0 }
        var y = 0.0
        for (idx, pg) in pages.enumerated() {
            if pt.y <= y + pg.height + (interPageGap * 0.5) || idx == pages.count - 1 {
                return idx
            }
            y += pg.height + interPageGap
        }
        return 0
    }

    private static func translateUnitMembers(
        _ members: [MemberRef],
        dx: Double,
        dy: Double,
        newPage: Int? = nil,
        in doc: inout VeritasDocument
    ) {
        let seen = Set(members)
        for member in seen {
            switch member {
            case .stroke(let idx):
                guard doc.strokes.indices.contains(idx) else { continue }
                if dx != 0 || dy != 0 {
                    for s in doc.strokes[idx].segments.indices {
                        doc.strokes[idx].segments[s].p0.x += dx
                        doc.strokes[idx].segments[s].p0.y += dy
                        doc.strokes[idx].segments[s].cp1.x += dx
                        doc.strokes[idx].segments[s].cp1.y += dy
                        doc.strokes[idx].segments[s].cp2.x += dx
                        doc.strokes[idx].segments[s].cp2.y += dy
                        doc.strokes[idx].segments[s].p1.x += dx
                        doc.strokes[idx].segments[s].p1.y += dy
                    }
                    doc.strokes[idx].recomputeBounds()
                }
                if let newPage { doc.strokes[idx].pageIndex = newPage }

            case .shape(let idx):
                guard doc.shapes.indices.contains(idx) else { continue }
                if dx != 0 || dy != 0 {
                    doc.shapes[idx].rect.x += dx
                    doc.shapes[idx].rect.y += dy
                    if let p = doc.shapes[idx].lineStart { doc.shapes[idx].lineStart = Vec2(p.x + dx, p.y + dy) }
                    if let p = doc.shapes[idx].lineEnd { doc.shapes[idx].lineEnd = Vec2(p.x + dx, p.y + dy) }
                    if let p = doc.shapes[idx].controlPoint { doc.shapes[idx].controlPoint = Vec2(p.x + dx, p.y + dy) }
                    for e in doc.shapes[idx].erasedPaths.indices {
                        doc.shapes[idx].erasedPaths[e].points = doc.shapes[idx].erasedPaths[e].points.map {
                            Vec2($0.x + dx, $0.y + dy)
                        }
                    }
                }
                if let newPage { doc.shapes[idx].pageIndex = newPage }

            case .textBox(let idx):
                guard doc.textBoxes.indices.contains(idx) else { continue }
                doc.textBoxes[idx].rect.x += dx
                doc.textBoxes[idx].rect.y += dy
                if let newPage { doc.textBoxes[idx].pageIndex = newPage }

            case .image(let idx):
                guard doc.images.indices.contains(idx) else { continue }
                doc.images[idx].rect.x += dx
                doc.images[idx].rect.y += dy
                if let newPage { doc.images[idx].pageIndex = newPage }

            case .sticker(let idx):
                guard doc.stickers.indices.contains(idx) else { continue }
                doc.stickers[idx].rect.x += dx
                doc.stickers[idx].rect.y += dy
                if let newPage { doc.stickers[idx].pageIndex = newPage }

            case .mediaEmbed(let idx):
                guard doc.mediaEmbeds.indices.contains(idx) else { continue }
                doc.mediaEmbeds[idx].rect.x += dx
                doc.mediaEmbeds[idx].rect.y += dy
                if let newPage { doc.mediaEmbeds[idx].pageIndex = newPage }

            case .table(let idx):
                guard doc.tables.indices.contains(idx) else { continue }
                doc.tables[idx].rect.x += dx
                doc.tables[idx].rect.y += dy
                if let newPage { doc.tables[idx].pageIndex = newPage }

            case .tape(let idx):
                guard doc.tapes.indices.contains(idx) else { continue }
                if dx != 0 || dy != 0 {
                    doc.tapes[idx].start.x += dx
                    doc.tapes[idx].start.y += dy
                    doc.tapes[idx].end.x += dx
                    doc.tapes[idx].end.y += dy
                    doc.tapes[idx].points = doc.tapes[idx].points.map { Vec2($0.x + dx, $0.y + dy) }
                }
                if let newPage { doc.tapes[idx].pageIndex = newPage }

            case .mindMap(let idx):
                guard doc.mindMaps.indices.contains(idx) else { continue }
                if dx != 0 || dy != 0 {
                    for n in doc.mindMaps[idx].nodes.indices {
                        doc.mindMaps[idx].nodes[n].position.x += dx
                        doc.mindMaps[idx].nodes[n].position.y += dy
                    }
                }
                if let newPage { doc.mindMaps[idx].pageIndex = newPage }

            case .pin(let idx):
                guard doc.pins.indices.contains(idx) else { continue }
                doc.pins[idx].position.x += dx
                doc.pins[idx].position.y += dy
                if let newPage { doc.pins[idx].pageIndex = newPage }

            case .whiteboardPDF(let idx):
                guard doc.pages.indices.contains(idx) else { continue }
                doc.pages[idx].originX = (doc.pages[idx].originX ?? 0) + dx
                doc.pages[idx].originY = (doc.pages[idx].originY ?? 0) + dy
            }
        }
    }

    private static func shiftAllElements(
        fromPageIndex minPageIndex: Int,
        dy: Double,
        deltaPageIndex: Int,
        in doc: inout VeritasDocument
    ) {
        for i in doc.strokes.indices where doc.strokes[i].pageIndex >= minPageIndex {
            translateUnitMembers([.stroke(i)], dx: 0, dy: dy, newPage: doc.strokes[i].pageIndex + deltaPageIndex, in: &doc)
        }
        for i in doc.shapes.indices where doc.shapes[i].pageIndex >= minPageIndex {
            translateUnitMembers([.shape(i)], dx: 0, dy: dy, newPage: doc.shapes[i].pageIndex + deltaPageIndex, in: &doc)
        }
        for i in doc.textBoxes.indices where doc.textBoxes[i].pageIndex >= minPageIndex {
            doc.textBoxes[i].rect.y += dy
            doc.textBoxes[i].pageIndex += deltaPageIndex
        }
        for i in doc.images.indices where doc.images[i].pageIndex >= minPageIndex {
            doc.images[i].rect.y += dy
            doc.images[i].pageIndex += deltaPageIndex
        }
        for i in doc.stickers.indices where doc.stickers[i].pageIndex >= minPageIndex {
            doc.stickers[i].rect.y += dy
            doc.stickers[i].pageIndex += deltaPageIndex
        }
        for i in doc.mediaEmbeds.indices where doc.mediaEmbeds[i].pageIndex >= minPageIndex {
            doc.mediaEmbeds[i].rect.y += dy
            doc.mediaEmbeds[i].pageIndex += deltaPageIndex
        }
        for i in doc.tables.indices where doc.tables[i].pageIndex >= minPageIndex {
            doc.tables[i].rect.y += dy
            doc.tables[i].pageIndex += deltaPageIndex
        }
        for i in doc.tapes.indices where doc.tapes[i].pageIndex >= minPageIndex {
            translateUnitMembers([.tape(i)], dx: 0, dy: dy, newPage: doc.tapes[i].pageIndex + deltaPageIndex, in: &doc)
        }
        for i in doc.mindMaps.indices where doc.mindMaps[i].pageIndex >= minPageIndex {
            for n in doc.mindMaps[i].nodes.indices { doc.mindMaps[i].nodes[n].position.y += dy }
            doc.mindMaps[i].pageIndex += deltaPageIndex
        }
        for i in doc.pins.indices where doc.pins[i].pageIndex >= minPageIndex {
            doc.pins[i].position.y += dy
            doc.pins[i].pageIndex += deltaPageIndex
        }
    }
}
