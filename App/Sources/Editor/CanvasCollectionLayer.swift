import SwiftUI
import DocumentModel

struct CanvasCollectionLayer: View {
    let note: VeritasDocument
    let viewport: CanvasViewportTransform
    let size: CGSize
    let space: String
    let store: CollectionStore
    let palette: VeritasThemePalette
    let focus: () -> Void
    let present: (CollectionPlacementRequest.Action) -> Void
    let commit: (CollectionPlacementChange) -> Void

    static func visible(in note: VeritasDocument, bounds: RectD) -> [CollectionReference] {
        note.collectionReferences.filter {
            guard let rect = $0.position(in: note).rect(in: note) else { return false }
            return rect.intersects(bounds)
        }
    }

    var body: some View {
        let links = Self.visible(in: note, bounds: viewport.visibleCanvasRect(viewSize: size))
        CollectionPreviewProvider(store: store, references: links) { previews, retry in
            ZStack(alignment: .topLeading) {
                ForEach(links) { link in
                    CanvasCollectionPlacement(note: note, link: link, viewport: viewport,
                                              space: space, handleColor: palette.primaryText, focus: focus, commit: commit) {
                        CollectionPreviewCard(link: link, preview: previews[.init(link)], palette: palette,
                                              movable: true, readOnly: false, present: present,
                                              retry: { retry(link.collectionID) })
                    }
                    .id(link)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }
}

private struct CanvasCollectionPlacement<Content: View>: View {
    let note: VeritasDocument
    let link: CollectionReference
    let viewport: CanvasViewportTransform
    let space: String
    let handleColor: Color
    let focus: () -> Void
    let commit: (CollectionPlacementChange) -> Void
    @ViewBuilder let content: () -> Content
    @GestureState private var translation: CGSize?
    @State private var moving = false

    var body: some View {
        let placement = link.position(in: note)
        if let original = placement.rect(in: note) {
            let preview = translation.flatMap { moved($0, from: original) }
            let rect = preview?.rect(in: note) ?? original
            let center = viewport.canvasToView(Vec2(rect.midX, rect.midY))
            content()
                .frame(width: CGFloat(rect.width), height: CGFloat(rect.height))
                .overlay(alignment: .topLeading) {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .foregroundStyle(handleColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityLabel("Move Collection")
                        .accessibilityHint("Drag or use Manage to move to the viewport center.")
                        .gesture(moveGesture(from: original))
                }
                .clipped()
                .scaleEffect(viewport.zoom)
                .position(center)
                .onChange(of: translation == nil) { _, ended in
                    if ended { finishMove() }
                }
                .onDisappear { finishMove() }
        }
    }

    private func moved(_ delta: CGSize, from original: RectD) -> CollectionPlacement? {
        guard viewport.zoom > 0 else { return nil }
        let center = Vec2(original.midX + Double(delta.width / viewport.zoom),
                          original.midY + Double(delta.height / viewport.zoom))
        return .at(center, in: note, size: link.position(in: note).size)
    }

    private func moveGesture(from original: RectD) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
            .updating($translation) { value, offset, _ in offset = value.translation }
            .onChanged { _ in
                guard !moving else { return }
                focus()
                moving = true
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
            }
            .onEnded { value in
                defer { finishMove() }
                guard moving, let position = moved(value.translation, from: original),
                      position.rect(in: note) != original else { return }
                var next = link
                next.placement = position
                commit(.init(noteID: note.id, original: link, replacement: next))
            }
    }

    private func finishMove() {
        guard moving else { return }
        moving = false
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
    }
}
