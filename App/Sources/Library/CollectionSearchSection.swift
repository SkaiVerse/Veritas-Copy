import SwiftUI
import DocumentModel

struct CollectionSearchSection: View {
    let query: String
    let store: CollectionStore
    let palette: VeritasThemePalette
    let didSave: () -> Void

    private struct Request: Hashable {
        let query: String
        let limit: Int
        let generation: Int
    }
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var index: CollectionSearchIndex?
    @State private var generation = 0
    @State private var limit = 50
    @State private var completed: Request?
    @State private var result: CollectionSearchResult?
    @State private var selected: CollectionSearchHit?
    private var request: Request { Request(query: query, limit: limit, generation: generation) }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("Collections").font(.headline).accessibilityAddTraits(.isHeader)
            if completed != request {
                ProgressView("Searching Collections…")
            } else if let result {
                if result.unavailable > 0 {
                    Label("\(result.unavailable) unavailable Collections", systemImage: "exclamationmark.triangle")
                }
                if result.hits.isEmpty { Text("No matching Collections or records.").foregroundStyle(palette.secondaryText) }
                ForEach(result.hits) { hit in
                    Button { selected = hit } label: {
                        HStack {
                            Image(systemName: hit.recordID == nil ? "tablecells" : "doc.text")
                            VStack(alignment: .leading) {
                                if hit.recordID != nil { Text(hit.collection).font(.caption) }
                                Text(hit.title).font(.body.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                Text(hit.snippet).foregroundStyle(palette.secondaryText).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(12).background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                    .accessibilityHint(hit.recordID == nil ? "Open Collection" : "Open record page")
                }
                if result.hasMore { Button("Show more Collection matches") { limit += 50 } }
            } else {
                Button("Could not search Collections. Retry") { generation += 1 }
            }
        }
        .onChange(of: query) { _, _ in limit = 50 }
        .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { _ in
            generation += 1
        }
        .task(id: request) {
            let key = request
            let active = index ?? CollectionSearchIndex(store: store)
            index = active
            let matches = try? await active.search(key.query, limit: key.limit)
            guard !Task.isCancelled, key == request else { return }
            result = matches
            completed = key
        }
        .sheet(item: $selected) { hit in
            NavigationStack {
                CollectionEditor(id: hit.collectionID, store: store, palette: palette,
                                 didSave: didSave, initialRecordID: hit.recordID)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { selected = nil }
                        }
                    }
            }
            .tint(palette.accentBlue)
            .preferredColorScheme(palette.isDark ? .dark : .light)
        }
    }
}
