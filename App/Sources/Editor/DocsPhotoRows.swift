import UIKit
import DocumentModel

/// D01.1: Ordered multi-photo picker outcome retaining selection order and 1-based failed slots.
struct DocsPhotoBatchResult {
    let prepared: [DocsPreparedPhoto]
    var orderedImages: [UIImage] { prepared.compactMap { UIImage(data: $0.data, scale: $0.scale) } }
    let failedPositions: [Int]
    let totalCount: Int

    var hasFailures: Bool { !failedPositions.isEmpty }
    var isEmpty: Bool { prepared.isEmpty }
    var failureSummary: String {
        guard !failedPositions.isEmpty else { return "" }
        let labels = failedPositions.map(String.init).joined(separator: ", ")
        return failedPositions.count == 1
            ? "Photo \(labels) could not be loaded."
            : "Photos \(labels) could not be loaded."
    }
}

/// Prepare once within the concurrency limit. The temporary file is unlinked
/// after mapping. Dropping the batch releases the mapping even on cancel.
struct DocsPreparedPhoto {
    let data: Data
    let fileExtension: String
    let size: CGSize
    let scale: CGFloat

    init?(_ image: UIImage, mapped: Bool) {
        guard let asset = PDFAndExportManager.preparedImageAssetData(from: image) else { return nil }
        if mapped {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            do {
                try asset.data.write(to: file, options: .completeFileProtection)
                data = try Data(contentsOf: file, options: .alwaysMapped)
            } catch { return nil }
        } else {
            data = asset.data
        }
        fileExtension = asset.fileExtension
        size = image.size
        scale = image.scale
    }
}

final class DocsPhotoBatchCancellation {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// D01.1: Bounded concurrent loader that keeps picker selection order independent of
/// completion timing and releases temporary encoded buffers immediately after downsampling.
enum DocsPhotoBatchLoader {
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var nextIndex = 0
        var inFlight = 0
        var results: [Int: DocsPreparedPhoto] = [:]
        var completedIndices = Set<Int>()
        var finished = false
    }

    static func loadOrdered(
        count: Int,
        maxConcurrency: Int = DocsPhotoBatchOrdering.maxConcurrentLoads,
        isCancelled: (() -> Bool)? = nil,
        loadItem: @escaping (Int, @escaping (UIImage?) -> Void) -> Void,
        completion: @escaping (DocsPhotoBatchResult) -> Void
    ) {
        let total = max(0, count)
        guard total > 0 else {
            DispatchQueue.main.async {
                guard isCancelled?() != true else { return }
                completion(DocsPhotoBatchResult(prepared: [], failedPositions: [], totalCount: 0))
            }
            return
        }
        let limit = max(1, min(maxConcurrency, total))
        let state = State()

        func pump() {
            if isCancelled?() == true {
                state.lock.lock()
                state.finished = true
                state.results.removeAll(keepingCapacity: false)
                state.lock.unlock()
                return
            }

            var toLaunch: [Int] = []
            var finishedResult: DocsPhotoBatchResult?

            state.lock.lock()
            if !state.finished {
                while state.inFlight < limit && state.nextIndex < total {
                    toLaunch.append(state.nextIndex)
                    state.nextIndex += 1
                    state.inFlight += 1
                }
                if state.inFlight == 0 && state.nextIndex >= total {
                    state.finished = true
                    let assembled = DocsPhotoBatchOrdering.assemble(totalCount: total, resultsByIndex: state.results)
                    state.results.removeAll(keepingCapacity: false)
                    finishedResult = DocsPhotoBatchResult(
                        prepared: assembled.items,
                        failedPositions: assembled.failedPositions,
                        totalCount: assembled.totalCount
                    )
                }
            }
            state.lock.unlock()

            for index in toLaunch {
                loadItem(index) { image in
                    // Claim the slot before preparing bytes. A repeated callback must
                    // never beat the first one just because its image is smaller.
                    state.lock.lock()
                    guard state.completedIndices.insert(index).inserted else {
                        state.lock.unlock()
                        return
                    }
                    state.lock.unlock()
                    let cancelled = isCancelled?() == true
                    let photo: DocsPreparedPhoto? = cancelled ? nil : autoreleasepool {
                        image.flatMap { DocsPreparedPhoto($0, mapped: true) }
                    }
                    let cancelledNow = cancelled || isCancelled?() == true
                    state.lock.lock()
                    if cancelledNow {
                        state.finished = true
                        state.results.removeAll(keepingCapacity: false)
                    } else if !state.finished, let photo {
                        state.results[index] = photo
                    }
                    state.inFlight -= 1
                    state.lock.unlock()
                    if !cancelledNow {
                        DispatchQueue.global(qos: .userInitiated).async { pump() }
                    }
                }
            }

            if let finishedResult, isCancelled?() != true {
                DispatchQueue.main.async {
                    guard isCancelled?() != true else { return }
                    completion(finishedResult)
                }
            }
        }

        pump()
    }
}

struct DocsPhotoFollowup {
    enum Action { case markup, caption }
    let action: Action
    let owner: UUID
    let origin: DocsInsertionOrigin
    let photo: VeritasImageObject

    func resolve(in document: VeritasDocument, current: DocsInsertionOrigin) -> VeritasImageObject? {
        guard document.id == owner, current == origin, document.deletedAt == nil,
              document.layoutMode == .textDocument else { return nil }
        let matches = document.images.filter { $0.id == photo.id }
        guard matches.count == 1, let match = matches.first, !match.isLocked,
              match.assetFilename == photo.assetFilename, match.markupFilename == photo.markupFilename,
              match.caption == photo.caption else { return nil }
        return match
    }
}

/// A group on two or three anchored photos is a presentation hint. Older readers still
/// get ordinary assets at the same paragraph. Never infer groups on open.
struct DocsPhotoRows {
    static let maxItemsPerRow = 3

    static func editableIndex(of target: VeritasImageObject, in photos: [VeritasImageObject]) -> Int? {
        guard !target.isLocked, let index = photos.firstIndex(of: target),
              photos.filter({ $0.id == target.id }).count == 1 else { return nil }
        return index
    }

    struct Landing: Equatable {
        let target: UUID
        let trailing: Bool
        let frame: CGRect

        static func edge(at point: CGPoint, target: UUID, frame: CGRect, width: CGFloat) -> Self? {
            guard width >= 300, frame.width > 0, frame.height > 0, frame.contains(point) else { return nil }
            let fraction = (point.x - frame.minX) / frame.width
            guard fraction <= 0.22 || fraction >= 0.78 else { return nil }
            return Self(target: target, trailing: fraction >= 0.78, frame: frame)
        }
    }

    /// Single-photo lift dimensions in screen points. Do not expand a small
    /// portrait to fill the writing column or truncate a tall image.
    static func liftSize(_ source: CGSize) -> CGSize {
        guard source.width.isFinite, source.height.isFinite,
              source.width > 0, source.height > 0 else { return .zero }
        let ratio = min(0.62, 212 / max(source.width, source.height))
        return CGSize(width: source.width * ratio, height: source.height * ratio)
    }

    struct Slot {
        let frame: CGRect
        let leader: UUID?
        let height: CGFloat
    }

    static let sheetGap: CGFloat = 14

    /// Use live bounds during a resize and saved bounds in print. Slot frames are
    /// already column-relative and may be narrower than the source photo.
    static func frame(rect: RectD, large: Bool, slot: Slot?, width: CGFloat,
                      limit: CGFloat, caption: CGFloat) -> CGRect {
        let w = slot?.frame.width ?? (large ? max(90, width) : max(90, min(width, CGFloat(rect.width))))
        let height = slot?.frame.height ?? max(70, CGFloat(rect.height))
        let h = min(height, max(70, limit - caption))
        return CGRect(x: (slot?.frame.midX ?? width / 2) - w / 2, y: 0, width: w, height: h)
    }

    let slots: [UUID: Slot]

    init(_ images: [VeritasImageObject], width: CGFloat, captions: [UUID: CGFloat]) {
        var result = [UUID: Slot]()
        guard width >= 300 else { slots = result; return }
        let groups = Dictionary(grouping: images.filter { $0.groupID != nil }, by: \.groupID)
        let gap: CGFloat = 12
        for row in groups.values where row.count == 2 || row.count == 3 {
            guard row.allSatisfy({ $0.isAnchored && $0.displaySize != .large }),
                  Set(row.map(\.id)).count == row.count,
                  let anchor = row[0].anchorCharIndex,
                  row.allSatisfy({ $0.anchorCharIndex == anchor }) else { continue }
            func caption(_ image: VeritasImageObject) -> CGFloat {
                guard image.caption?.isEmpty == false else { return 0 }
                return captions[image.id] ?? 28
            }
            // Clip 11: pairs and trios share both edges and one baseline.
            // Retain the minimum interactive width for very narrow photos.
            let usableWidth = max(180, width - gap * CGFloat(row.count - 1))
            let aspects = row.map { max(0.35, min(3.5, CGFloat($0.rect.width) / max(1, CGFloat($0.rect.height)))) }
            let aspectSum = max(0.5, aspects.reduce(0, +))
            // Reserve every undersized lane before distributing the rest.
            var remaining = usableWidth
            var weight = aspectSum
            var widths = Array(repeating: CGFloat(44), count: aspects.count)
            for i in aspects.indices.sorted(by: { aspects[$0] < aspects[$1] }) {
                widths[i] = max(44, remaining * aspects[i] / weight)
                remaining -= widths[i]
                weight -= aspects[i]
            }
            // Keep an existing pair's saved height ceiling when expanding its lanes.
            let limit = row.count == 2 ? CGFloat(max(row[0].rect.height, row[1].rect.height)) : 260
            let commonHeight = max(70, min(limit, usableWidth / aspectSum))
            var cursorX: CGFloat = 0
            let frames: [CGRect] = widths.map { w in
                let f = CGRect(x: cursorX, y: 0, width: w, height: commonHeight)
                cursorX += w + gap
                return f
            }
            let rowHeight = zip(row, frames).map { $0.1.height + caption($0.0) }.max() ?? commonHeight
            let leaderID = row[0].id
            for idx in row.indices {
                result[row[idx].id] = Slot(
                    frame: frames[idx],
                    leader: idx == 0 ? nil : leaderID,
                    height: rowHeight
                )
            }
        }
        slots = result
    }

    /// Automatic pairing is confined to a single explicit multi-photo insert.
    static func pairBatch(_ images: inout [VeritasImageObject], startingAt start: Int) {
        guard images.indices.contains(start) else { return }
        let batch = images[start...]
        // Clip 11: keep selection order. Five become a pair and a trio,
        // and longer batches use full rows without a final orphan.
        if batch.count >= 5, let anchor = batch.first?.anchorCharIndex,
           batch.allSatisfy({ $0.isAnchored && !$0.isLocked && $0.groupID == nil &&
               $0.displaySize != .large && $0.anchorCharIndex == anchor &&
               $0.rect.width > 0 && $0.rect.height > 0 }) {
            var cursor = start
            while cursor < images.count {
                let remaining = images.count - cursor
                let size = (remaining == 5 || remaining == 4 || remaining == 2) ? 2 : maxItemsPerRow
                let group = UUID()
                for index in cursor..<(cursor + size) { images[index].groupID = group }
                cursor += size
            }
            return
        }
        var i = start
        while i + 1 < images.count {
            let a = images[i], b = images[i + 1]
            let h = min(a.rect.height, b.rect.height)
            guard a.isAnchored, b.isAnchored, !a.isLocked, !b.isLocked,
                  a.displaySize != .large, b.displaySize != .large,
                  a.groupID == nil, b.groupID == nil, a.anchorCharIndex != nil, a.anchorCharIndex == b.anchorCharIndex,
                  h > 0, max(a.rect.height, b.rect.height) <= 1.25 * h else { i += 1; continue }
            let id = UUID()
            images[i].groupID = id
            images[i + 1].groupID = id
            i += 2
        }
    }

    /// A wide photo owns its own line. Detach only this placement, using the
    /// same peer protections as Separate and keeping a surviving pair intact.
    static func sizing(_ size: DocsImageSize, id: UUID, images: [VeritasImageObject],
                       visible: Set<UUID>) -> [VeritasImageObject]? {
        guard let i = images.firstIndex(where: { $0.id == id }),
              !images[i].isLocked, (images[i].displaySize ?? .auto) != size,
              !images[i].isAnchored || visible.contains(id) else { return nil }
        var updated = images
        if size == .large, images[i].isAnchored, images[i].groupID != nil {
            guard let separated = edit(.separate, id: id, images: images, visible: visible) else { return nil }
            updated = separated
        }
        updated[i].displaySize = size
        return updated
    }

    enum Action { case join, swap, separate }

    static func edit(_ action: Action, id: UUID, images: [VeritasImageObject],
                     visible: Set<UUID>) -> [VeritasImageObject]? {
        guard visible.contains(id), let i = images.firstIndex(where: { $0.id == id }),
              images[i].isAnchored, !images[i].isLocked else { return nil }
        var updated = images
        let selected = images[i]
        switch action {
        case .join:
            guard selected.groupID == nil, let offset = selected.anchorCharIndex else { return nil }
            let previous = images.indices.filter { j in
                let image = images[j]
                guard image.isAnchored, let start = image.anchorCharIndex, visible.contains(image.id) else { return false }
                return start < offset || (start == offset && j < i)
            }.max { lhs, rhs in
                let a = images[lhs].anchorCharIndex ?? 0, b = images[rhs].anchorCharIndex ?? 0
                return a == b ? lhs < rhs : a < b
            }
            guard let j = previous, !images[j].isLocked else { return nil }
            let existingGroup = images[j].groupID
            if let existingGroup {
                let members = images.filter { $0.groupID == existingGroup }
                guard members.count < maxItemsPerRow,
                      members.allSatisfy({ $0.isAnchored && !$0.isLocked && $0.displaySize != .large && visible.contains($0.id) }) else { return nil }
                updated[i].anchorCharIndex = images[j].anchorCharIndex
                updated[i].groupID = existingGroup
                updated[i].displaySize = .auto
                let moved = updated.remove(at: i)
                guard let dest = updated.firstIndex(where: { $0.id == images[j].id }) else { return nil }
                updated.insert(moved, at: dest + 1)
            } else {
                let group = UUID()
                updated[i].anchorCharIndex = images[j].anchorCharIndex
                for index in [i, j] {
                    updated[index].groupID = group
                    updated[index].displaySize = .auto
                }
                if i < j { updated.swapAt(i, j) }
            }
        case .separate, .swap:
            guard let group = selected.groupID else { return nil }
            let memberIndices = images.indices.filter { images[$0].groupID == group }
            guard memberIndices.count <= maxItemsPerRow else { return nil }
            let others = memberIndices.filter { $0 != i }
            if action == .separate {
                if memberIndices.count >= 3 {
                    // D01.2: Separating one photo from a 3-photo row leaves the other 2 paired cleanly.
                    updated[i].groupID = nil
                    return updated
                }
                if let j = others.first {
                    if !visible.contains(images[j].id) || !images[j].isAnchored || images[j].isLocked {
                        updated[i].groupID = nil
                        return updated
                    }
                    updated[j].groupID = nil
                }
                updated[i].groupID = nil
                return updated
            }
            // .swap
            guard let pos = memberIndices.firstIndex(of: i), others.count >= 1 else { return nil }
            let peerIndex = pos + 1 < memberIndices.count ? memberIndices[pos + 1] : memberIndices[pos - 1]
            let peer = images[peerIndex]
            guard visible.contains(peer.id), peer.isAnchored, !peer.isLocked,
                  selected.anchorCharIndex == peer.anchorCharIndex else { return nil }
            updated.swapAt(i, peerIndex)
            return updated
        }
        return updated
    }

    /// Shared by the drag indicator and commit. Validate both rows without
    /// mutating the document or manufacturing group IDs during tracking.
    static func canPair(_ a: VeritasImageObject, beside b: VeritasImageObject,
                        images: [VeritasImageObject], visible: Set<UUID>) -> Bool {
        func eligible(_ photo: VeritasImageObject) -> Bool {
            photo.isAnchored && photo.anchorCharIndex != nil && !photo.isLocked && visible.contains(photo.id)
        }
        guard a.id != b.id, eligible(a), eligible(b) else { return false }
        func permits(_ photo: VeritasImageObject, adding: Bool) -> Bool {
            guard let group = photo.groupID else { return true }
            let members = images.filter { $0.groupID == group }
            return members.count + (adding ? 1 : 0) <= maxItemsPerRow && members.allSatisfy {
                eligible($0) && $0.anchorCharIndex == photo.anchorCharIndex && $0.displaySize != .large
            }
        }
        return permits(a, adding: false) && (a.groupID == b.groupID || permits(b, adding: true))
    }

    static func pair(dragged: UUID, beside target: UUID, trailing: Bool,
                     images: [VeritasImageObject], visible: Set<UUID>) -> [VeritasImageObject]? {
        guard let d = images.firstIndex(where: { $0.id == dragged }),
              let t = images.firstIndex(where: { $0.id == target }) else { return nil }
        let a = images[d], b = images[t]
        guard canPair(a, beside: b, images: images, visible: visible) else { return nil }
        var updated = images
        if let source = a.groupID {
            if source == b.groupID {
                let members = images.indices.filter { images[$0].groupID == source }
                guard let from = members.firstIndex(of: d), let to = members.firstIndex(of: t) else { return nil }
                let destination = to + (trailing ? 1 : 0) - (from < to ? 1 : 0)
                guard destination != from else { return nil }
                // Only exchange the member slots. Preserve intervening independent photos.
                var ordered = members.map { images[$0] }
                let moved = ordered.remove(at: from)
                ordered.insert(moved, at: destination)
                for (index, item) in zip(members, ordered) { updated[index] = item }
                return updated
            }
            guard let separated = edit(.separate, id: dragged, images: images, visible: visible) else { return nil }
            updated = separated
        }
        let group = b.groupID ?? UUID()
        updated[d].anchorCharIndex = b.anchorCharIndex
        updated[d].groupID = group
        updated[d].displaySize = .auto
        updated[t].groupID = group
        updated[t].displaySize = .auto
        let moved = updated.remove(at: d)
        guard let dest = updated.firstIndex(where: { $0.id == target }) else { return nil }
        updated.insert(moved, at: trailing ? dest + 1 : dest)
        return updated
    }
}
