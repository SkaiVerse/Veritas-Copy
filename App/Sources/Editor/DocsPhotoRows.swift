import UIKit
import DocumentModel

/// A group on two anchored photos is a presentation hint. Older readers still
/// get two ordinary assets at the same paragraph. Never infer pairs on open.
struct DocsPhotoRows {
    struct Slot {
        let frame: CGRect
        let leader: UUID?
        let height: CGFloat
    }

    let slots: [UUID: Slot]

    init(_ images: [VeritasImageObject], width: CGFloat, captions: [UUID: CGFloat]) {
        var result = [UUID: Slot]()
        guard width >= 300 else { slots = result; return }
        let groups = Dictionary(grouping: images.filter { $0.groupID != nil }, by: \.groupID)
        let gap: CGFloat = 12
        let lane = (width - gap) / 2
        for pair in groups.values where pair.count == 2 {
            let first = pair[0], second = pair[1]
            guard first.isAnchored, second.isAnchored, first.id != second.id,
                  first.anchorCharIndex == second.anchorCharIndex,
                  first.displaySize != .large, second.displaySize != .large else { continue }
            func frame(_ image: VeritasImageObject, center: CGFloat) -> CGRect {
                let original = max(90, CGFloat(image.rect.width))
                let w = min(lane, original)
                let h = max(70, CGFloat(image.rect.height) * w / original)
                return CGRect(x: center - w / 2, y: 0, width: w, height: h)
            }
            let a = frame(first, center: lane / 2)
            let b = frame(second, center: width - lane / 2)
            func caption(_ image: VeritasImageObject) -> CGFloat {
                guard image.caption?.isEmpty == false else { return 0 }
                return captions[image.id] ?? 28
            }
            let height = max(a.height + caption(first), b.height + caption(second))
            result[first.id] = Slot(frame: a, leader: nil, height: height)
            result[second.id] = Slot(frame: b, leader: first.id, height: height)
        }
        slots = result
    }

    /// Automatic pairing is confined to a single explicit multi-photo insert.
    static func pairBatch(_ images: inout [VeritasImageObject], startingAt start: Int) {
        var i = start
        while i >= 0 && i + 1 < images.count {
            let a = images[i], b = images[i + 1]
            let h = min(a.rect.height, b.rect.height)
            guard a.isAnchored, b.isAnchored, !a.isLocked, !b.isLocked,
                  a.groupID == nil, b.groupID == nil, a.anchorCharIndex == b.anchorCharIndex,
                  h > 0, max(a.rect.height, b.rect.height) <= 1.25 * h else { i += 1; continue }
            let id = UUID()
            images[i].groupID = id
            images[i + 1].groupID = id
            i += 2
        }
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
            guard let j = previous, !images[j].isLocked, images[j].groupID == nil else { return nil }
            let group = UUID()
            updated[i].anchorCharIndex = images[j].anchorCharIndex
            for index in [i, j] {
                updated[index].groupID = group
                updated[index].displaySize = .auto
            }
            if i < j { updated.swapAt(i, j) }
        case .separate, .swap:
            guard let group = selected.groupID else { return nil }
            let others = images.indices.filter { $0 != i && images[$0].groupID == group }
            guard others.count <= 1 else { return nil }
            if let j = others.first {
                if !visible.contains(images[j].id) || !images[j].isAnchored || images[j].isLocked {
                    // A peer moved to another page or was locked. Leave that asset alone.
                    guard action == .separate else { return nil }
                    updated[i].groupID = nil
                    return updated
                }
                if action == .swap {
                    guard selected.anchorCharIndex == images[j].anchorCharIndex else { return nil }
                    updated.swapAt(i, j)
                    return updated
                }
                updated[j].groupID = nil
            } else if action == .swap { return nil }
            updated[i].groupID = nil
        }
        return updated
    }

    /// Pair an unlocked, ungrouped anchored image directly onto the leading or
    /// trailing side of another unlocked, ungrouped anchored image in one edit.
    static func pair(dragged: UUID, beside target: UUID, trailing: Bool,
                     images: [VeritasImageObject], visible: Set<UUID>) -> [VeritasImageObject]? {
        guard dragged != target, visible.contains(dragged), visible.contains(target),
              let d = images.firstIndex(where: { $0.id == dragged }),
              let t = images.firstIndex(where: { $0.id == target }) else { return nil }
        let a = images[d], b = images[t]
        guard a.isAnchored, b.isAnchored, !a.isLocked, !b.isLocked,
              a.groupID == nil, b.groupID == nil,
              b.anchorCharIndex != nil else { return nil }
        var updated = images
        let group = UUID()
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
