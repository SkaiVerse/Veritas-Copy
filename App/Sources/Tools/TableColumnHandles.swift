import SwiftUI
import DocumentModel

/// The handles and range dot use the same local coordinate space, inside the
/// table's rotation. Only a guide moves until lift. No document writes on drag.
struct TableColumnHandles: View {
    let table: VeritasTableObject
    let width: CGFloat
    let height: CGFloat
    let tint: Color
    let begin: () -> Void
    let commit: (VeritasTableObject, VeritasTableObject) -> Void

    @GestureState private var dragging = false
    @State private var original: VeritasTableObject?
    @State private var guide: CGFloat?

    var body: some View {
        let layout = table.columnLayout(width: width)
        ZStack(alignment: .topLeading) {
            if let guide {
                Rectangle().fill(tint).frame(width: 2, height: height)
                    .position(x: guide, y: height / 2)
                    .allowsHitTesting(false)
            }
            ForEach(1..<table.columns, id: \.self) { index in
                let hitWidth = min(28, layout.width(index - 1), layout.width(index))
                Capsule()
                    .fill(tint)
                    .frame(width: 5, height: 15)
                    .overlay(Capsule().stroke(.white, lineWidth: 1))
                    .frame(width: hitWidth, height: 26)
                    .contentShape(Rectangle())
                    .highPriorityGesture(drag(index))
                    .accessibilityLabel("Divider after column \(index)")
                    .accessibilityValue("\(Int((layout.width(index - 1) / max(1, width) * 100).rounded())) percent of table width")
                    .accessibilityHint("Adjust the width of the preceding column")
                    .accessibilityAdjustableAction { direction in
                        var next = table
                        next.resizeDivider(index, by: direction == .increment ? 8 : -8)
                        if next != table {
                            begin()
                            commit(table, next)
                        }
                    }
                    .position(x: layout.edge(index), y: 0)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .onChange(of: dragging) { _, active in
            if !active { finish() }
        }
        .onDisappear { finish() }
    }

    private func drag(_ index: Int) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(table.id))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                if original == nil {
                    begin()
                    original = table
                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                }
                guard let original else { return }
                let next = resized(original, index, value.translation.width)
                guide = next.columnLayout(width: width).edge(index)
            }
            .onEnded { value in
                defer { finish() }
                guard let original else { return }
                let next = resized(original, index, value.translation.width)
                if original.columnWidths != next.columnWidths { commit(original, next) }
            }
    }

    private func resized(_ base: VeritasTableObject, _ index: Int, _ dx: CGFloat) -> VeritasTableObject {
        var next = base
        if width > 0 { next.resizeDivider(index, by: Double(dx / width) * base.rect.width) }
        return next
    }

    private func finish() {
        if original != nil { VeritasFingerModifierTracker.shared.isActivelyResizingElement = false }
        original = nil
        guide = nil
    }
}
