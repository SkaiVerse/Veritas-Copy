import SwiftUI
import DocumentModel

/// Global tag manager for the Library.
///
/// Surfaces every `#tag` found across the whole library (page tags plus tagged images, stickers and
/// media embeds) and lets the user **Rename**, **Merge** (combine one tag into another) or
/// **Bulk-Delete** tags in a single action. All mutations run through
/// `VeritasLibraryStore.renameLibraryTag(from:to:)` / `deleteLibraryTags(_:)` so every note on disk
/// is updated consistently and the Links & Tags index is refreshed.
public struct LibraryTagManagerView: View {
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var taggedPages: [VeritasLibraryStore.VeritasTaggedPageRef] = []
    @State private var selectedTags: Set<String> = []
    @State private var isSelecting = false
    @State private var isLoading = true

    @State private var renameTarget: String?
    @State private var renameDraft = ""

    @State private var lastReport: String?

    public init(
        store: VeritasLibraryStore,
        palette: VeritasThemePalette,
        onChanged: @escaping () -> Void
    ) {
        self.store = store
        self.palette = palette
        self.onChanged = onChanged
    }

    private struct TagSummary: Identifiable, Hashable {
        let tag: String
        let itemCount: Int
        let noteCount: Int
        var id: String { tag }
    }

    private var summaries: [TagSummary] {
        var itemCounts: [String: Int] = [:]
        var noteSets: [String: Set<UUID>] = [:]
        for ref in taggedPages {
            for tag in ref.tags {
                itemCounts[tag, default: 0] += 1
                noteSets[tag, default: []].insert(ref.noteID)
            }
        }
        return itemCounts
            .map { TagSummary(tag: $0.key, itemCount: $0.value, noteCount: noteSets[$0.key]?.count ?? 0) }
            .sorted { lhs, rhs in
                if lhs.itemCount != rhs.itemCount { return lhs.itemCount > rhs.itemCount }
                return lhs.tag < rhs.tag
            }
    }

    public var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Scanning library tags…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if summaries.isEmpty {
                    ContentUnavailableView(
                        "No Tags",
                        systemImage: "number.circle",
                        description: Text("Tag pages and media from a note's Page Drawer to see them here.")
                    )
                } else {
                    tagList
                }
            }
            .navigationTitle("Global Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if !summaries.isEmpty {
                        Button(isSelecting ? "Cancel" : "Select") {
                            isSelecting.toggle()
                            if !isSelecting { selectedTags.removeAll() }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting && !selectedTags.isEmpty {
                    HStack(spacing: 12) {
                        Text("\(selectedTags.count) selected")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Button(role: .destructive) {
                            deleteSelected()
                        } label: {
                            Label("Delete Tags", systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial)
                }
            }
        }
        .alert(
            "Rename Tag",
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )
        ) {
            TextField("#tag", text: $renameDraft)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Rename") { commitRename() }
        } message: {
            if let target = renameTarget {
                Text("Rename \(target) everywhere it appears. Merging into an existing tag combines them.")
            }
        }
        .overlay(alignment: .bottom) {
            if let lastReport {
                Text(lastReport)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(palette.cardBackground, in: Capsule())
                    .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    .padding(.bottom, isSelecting && !selectedTags.isEmpty ? 64 : 20)
                    .transition(.opacity)
            }
        }
        .onAppear(perform: reload)
    }

    private var tagList: some View {
        List {
            ForEach(summaries) { summary in
                HStack(spacing: 12) {
                    if isSelecting {
                        Image(systemName: selectedTags.contains(summary.tag) ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(selectedTags.contains(summary.tag) ? palette.accentBlue : palette.secondaryText)
                    } else {
                        Text("#")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(palette.accentBlue)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.tag)
                            .font(.body.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("\(summary.itemCount) item\(summary.itemCount == 1 ? "" : "s") · \(summary.noteCount) notebook\(summary.noteCount == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }

                    Spacer()

                    if isSelecting {
                        EmptyView()
                    } else {
                        Menu {
                            Button {
                                renameTarget = summary.tag
                                renameDraft = summary.tag
                            } label: {
                                Label("Rename…", systemImage: "pencil")
                            }
                            Menu {
                                ForEach(summaries.filter { $0.tag != summary.tag }) { other in
                                    Button(other.tag) { merge(from: summary.tag, into: other.tag) }
                                }
                            } label: {
                                Label("Merge Into…", systemImage: "arrow.triangle.merge")
                            }
                            Divider()
                            Button(role: .destructive) {
                                delete(tags: [summary.tag])
                            } label: {
                                Label("Delete Tag", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 18))
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard isSelecting else { return }
                    if selectedTags.contains(summary.tag) {
                        selectedTags.remove(summary.tag)
                    } else {
                        selectedTags.insert(summary.tag)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        delete(tags: [summary.tag])
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        renameTarget = summary.tag
                        renameDraft = summary.tag
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    .tint(palette.accentBlue)
                }
            }
        }
        .listStyle(.plain)
    }

    // MARK: - Actions

    private func reload() {
        let storeRef = store
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = storeRef.loadAllTaggedPages()
            DispatchQueue.main.async {
                taggedPages = loaded
                isLoading = false
            }
        }
    }

    private func commitRename() {
        guard let target = renameTarget else { return }
        renameTarget = nil
        let newTag = renameDraft
        rename(from: target, to: newTag)
    }

    private func rename(from oldTag: String, to newTag: String) {
        let changed = store.renameLibraryTag(from: oldTag, to: newTag)
        announce("Renamed \(oldTag) → \(newTag) in \(changed) notebook\(changed == 1 ? "" : "s")")
        finishMutation()
    }

    private func merge(from source: String, into target: String) {
        let changed = store.renameLibraryTag(from: source, to: target)
        announce("Merged \(source) into \(target) across \(changed) notebook\(changed == 1 ? "" : "s")")
        finishMutation()
    }

    private func deleteSelected() {
        let tags = Array(selectedTags)
        guard !tags.isEmpty else { return }
        delete(tags: tags)
        selectedTags.removeAll()
        isSelecting = false
    }

    private func delete(tags: [String]) {
        let changed = store.deleteLibraryTags(tags)
        let label = tags.count == 1 ? tags[0] : "\(tags.count) tags"
        announce("Deleted \(label) from \(changed) notebook\(changed == 1 ? "" : "s")")
        finishMutation()
    }

    private func finishMutation() {
        onChanged()
        reload()
    }

    private func announce(_ message: String) {
        lastReport = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if lastReport == message { lastReport = nil }
        }
    }
}
