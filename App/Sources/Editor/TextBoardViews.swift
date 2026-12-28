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
                    Text("Create and Embed creates a private whiteboard stored only inside this Doc. Choose an Existing Whiteboard links a standalone Library whiteboard.")
                }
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
struct TextBreakCard: View {
    let readOnly: Bool
    let dark: Bool
    let onSheet: Bool
    let animate: Bool
    let showPages: () -> Void
    let remove: () -> Void
    let settled: () -> Void
    @State private var opened = false

    var body: some View {
        ZStack(alignment: .trailing) {
            if !onSheet {
                LinearGradient(colors: dark
                               ? [Color.black, Color(white: 0.09), Color(white: 0.09), Color.black]
                               : [Color(white: 0.76), Color(white: 0.91), Color(white: 0.91), Color(white: 0.80)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: animate && !opened ? 0 : 32)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Page break")
            }
            if !readOnly {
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
        .onAppear {
            guard animate else { return }
            withAnimation(.easeOut(duration: DocsPageBreakLayout.duration)) {
                opened = true
            } completion: {
                settled()
            }
        }
    }
}
