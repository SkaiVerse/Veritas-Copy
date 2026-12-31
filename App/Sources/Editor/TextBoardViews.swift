import SwiftUI
import DocumentModel

struct TextBoardPicker: View {
    @Environment(\.dismiss) private var dismiss
    let summaries: [NoteCardSummary]
    let store: VeritasLibraryStore
    let existing: UUID?
    let commit: (UUID?, String?) throws -> Void
    @State private var title = ""
    @State private var errorMessage: String?
    @State private var confirming = false

    private var boards: [NoteCardSummary] {
        NoteCardSummary.latestByID(summaries).values.filter { $0.isWhiteboard && $0.deletedAt == nil }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Whiteboard title", text: $title)
                    Button("Create and Embed") { save(nil, title: title) }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    if store.isRecordDraft {
                        Text("This private whiteboard stays inside the Collection page. Save the page to keep it.")
                    } else {
                        Text("Create a private whiteboard in this Doc or link a standalone Library whiteboard.")
                    }
                }
                if !store.isRecordDraft {
                    Section("Choose an Existing Whiteboard") {
                        ForEach(boards) { card in
                            Button { save(card.id) } label: {
                                HStack {
                                    CachedNoteThumbnailView(card: card, store: store, contentMatchesTheme: true)
                                        .frame(width: 76, height: 54).clipped()
                                    Text(card.title)
                                    if existing == card.id { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                }
                if existing != nil {
                    Button("Remove Reference", role: .destructive) { confirming = true }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            }
            .navigationTitle("Embed Whiteboard")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog("Keep the paragraph and remove its whiteboard reference?", isPresented: $confirming) {
                Button("Remove Reference", role: .destructive) { save(nil) }
            }
        }
    }

    private func save(_ id: UUID?, title: String? = nil) {
        guard id == nil || !store.isRecordDraft else {
            errorMessage = "Collection pages can only contain private whiteboards."
            return
        }
        do { try commit(id, title) }
        catch { errorMessage = error.localizedDescription }
    }
}

struct TextBoardCard: View {
    let summary: NoteCardSummary?
    let store: VeritasLibraryStore
    let matchTheme: Bool
    let readOnly: Bool
    let open: () -> Void
    let manage: () -> Void

    var body: some View {
        VStack {
            HStack {
                Label(summary?.title ?? "Unavailable whiteboard", systemImage: "scribble.variable")
                    .font(.subheadline.bold()).lineLimit(1)
                Spacer()
                if !readOnly {
                    Button(summary == nil ? "Relink" : "Manage", action: manage)
                        .font(.caption.bold()).buttonStyle(.bordered)
                }
            }
            if let summary {
                Button(action: open) {
                    CachedNoteThumbnailView(card: summary, store: store, contentMatchesTheme: matchTheme)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .overlay(alignment: .bottomTrailing) {
                            Label("Open board", systemImage: "arrow.up.right").font(.caption.bold())
                                .padding(7).background(.regularMaterial, in: Capsule()).padding(6)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open whiteboard \(summary.title)")
            } else {
                Text("Restore the drawing in the Library or choose another board.")
                    .font(.footnote).frame(maxHeight: .infinity)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The sheet backdrop already supplies the physical gap in Pages. In
/// continuous layouts the cut opens inside its own TextKit exclusion.
struct DocsStageBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// The header and trailing content share the same paper as the body. Only the
/// paper is segmented. TextKit, anchors and selection retain one coordinate space.
struct DocsFlowPaper: Shape {
    let boundaries: [(id: UUID, center: CGFloat)]
    let opening: UUID?
    let gap: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var start = rect.minY
        var topRadius: CGFloat = 14
        func addSection(to end: CGFloat, bottomRadius: CGFloat) {
            guard end > start else { return }
            let frame = CGRect(x: rect.minX, y: start, width: rect.width, height: end - start)
            let corners = RectangleCornerRadii(topLeading: topRadius, bottomLeading: bottomRadius,
                                               bottomTrailing: bottomRadius, topTrailing: topRadius)
            path.addPath(UnevenRoundedRectangle(cornerRadii: corners, style: .continuous).path(in: frame))
        }
        for boundary in boundaries where boundary.center > start && boundary.center < rect.maxY {
            let fraction = boundary.id == opening ? min(1, max(0, progress)) : 1
            guard fraction > 0, gap > 0 else { continue }
            let half = gap * fraction / 2
            let cutRadius = 14 * fraction
            addSection(to: boundary.center - half, bottomRadius: cutRadius)
            start = boundary.center + half
            topRadius = cutRadius
        }
        addSection(to: rect.maxY, bottomRadius: 14)
        return path
    }
}

struct TextBreakCard: View {
    let readOnly: Bool
    let dark: Bool
    let onSheet: Bool
    let showPages: () -> Void
    let remove: () -> Void

    var body: some View {
        ZStack(alignment: .trailing) {
            if readOnly {
                Color.clear.frame(height: 44)
                    .accessibilityElement().accessibilityLabel("Page break")
                    .allowsHitTesting(false)
            } else {
                Menu {
                    if !onSheet {
                        Button("Show in Pages", systemImage: "doc.on.doc", action: showPages)
                    }
                    Button("Remove Page Break", systemImage: "scissors", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "scissors")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(dark ? Color.white : Color(white: 0.22))
                        .frame(width: 36, height: 28)
                        .background(.regularMaterial, in: Capsule())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Page break actions")
                .accessibilityAction(named: Text("Remove page break")) { remove() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
