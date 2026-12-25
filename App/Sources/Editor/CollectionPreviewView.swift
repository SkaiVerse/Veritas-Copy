import SwiftUI
import DocumentModel

struct CollectionPreviewProvider<Content: View>: View {
    typealias Key = CollectionPreview.Key
    let store: CollectionStore
    let references: [CollectionReference]
    var docs = false
    @ViewBuilder let content: ([Key: CollectionPreview], @escaping (UUID) -> Void) -> Content
    @State private var cache = CollectionPreviewCache()

    private struct Request: Equatable {
        let keys: Set<Key>
        let generation: Int
    }

    var body: some View {
        let request = Request(keys: Set(references.map(Key.init)), generation: cache.generation)
        content(cache.values, { cache.invalidate($0) })
            .onDisappear {
                // A full-screen editor can suspend this listener during a save.
                cache = CollectionPreviewCache()
            }
            .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
                if let id = event.object as? UUID, request.keys.contains(where: { $0.collectionID == id }) {
                    cache.invalidate(id)
                }
            }
            .task(id: request) {
                guard !Task.isCancelled, cache.generation == request.generation else { return }
                let missing = cache.prepare(request.keys)
                guard !missing.isEmpty else { return }
                do {
                    // Nonisolated async evaluation inherits this keyed task's cancellation.
                    let results = try await CollectionPreview.load(missing, from: store, docs: docs)
                    try Task.checkCancellation()
                    cache.publish(results, generation: request.generation)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    cache.publish(Dictionary(uniqueKeysWithValues: missing.map { ($0, .unreadable) }),
                                  generation: request.generation)
                }
            }
    }
}

struct CollectionPlacementCommands: View {
    let count: Int
    let present: (CollectionPlacementRequest.Action) -> Void

    var body: some View {
        Button { present(.insert) } label: {
            Label("Insert Collection…", systemImage: "rectangle.stack.badge.plus")
        }
        if count > 0 {
            Button { present(.manage(nil)) } label: {
                Label("Manage Collections (\(count))", systemImage: "rectangle.stack")
            }
        }
    }
}

struct CollectionPreviewCard: View {
    let link: CollectionReference
    let preview: CollectionPreview?
    let palette: VeritasThemePalette
    let movable: Bool
    let readOnly: Bool
    let present: (CollectionPlacementRequest.Action) -> Void
    let retry: () -> Void
    var docs = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if case let .available(sample) = preview, !readOnly {
                Button { present(.open(link)) } label: {
                    cardContent.contentShape(Rectangle())
                }
                .accessibilityLabel((docs ? "Shared. " : "") + "Open \(sample.name), \(sample.viewName), \(sample.count) matching records")
            } else {
                cardContent
            }
            if !readOnly {
                Button { present(.manage(link)) } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Manage placement, \(preview?.title ?? "Loading Collection")")
                .accessibilityHint("Change the view, size or position, export a preview or remove this link.")
            }
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(palette.primaryText)
        .lineLimit(1)
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.cardBorder).allowsHitTesting(false))
        .allowsHitTesting(!readOnly)
    }

    @ViewBuilder private var cardContent: some View {
        if docs { docsCard } else { standardCard }
    }

    private var docsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Shared", systemImage: "link")
                    .font(.caption.bold())
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(palette.accentBadgeBackground, in: Capsule())
                if case let .available(sample) = preview {
                    Label("\(sample.count) records", systemImage: sample.layout.symbol)
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .padding(.trailing, readOnly ? 0 : 36)
            Text(preview?.title ?? "Loading Collection…")
                .font(.subheadline.bold()).lineLimit(1)
            Divider()
            if case let .available(sample) = preview {
                if sample.count == 0 {
                    Text("No matching records").foregroundStyle(palette.secondaryText)
                } else { sampleBody(sample) }
            } else if let preview {
                if preview == .trashed { Text("Restore in Library → Collections") }
                if !readOnly {
                    HStack {
                        Button("Retry", action: retry)
                        Button("Relink") { present(.manage(link)) }
                    }.buttonStyle(.bordered).tint(palette.accentBlue)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    private var standardCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(preview?.title ?? "Loading Collection...")
                .font(.subheadline.bold())
                .padding(.leading, movable ? 40 : 0)
                .padding(.trailing, readOnly ? 0 : 36)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .layoutPriority(1)
            if case let .available(sample) = preview {
                Label("\(sample.count) matching records", systemImage: sample.layout.symbol)
                    .foregroundStyle(palette.secondaryText)
                sampleBody(sample)
            } else if preview != nil && !readOnly {
                Button("Retry", action: retry).foregroundStyle(palette.accentBlue)
                    .frame(minHeight: 44).accessibilityLabel("Retry loading this Collection")
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder private func sampleBody(_ sample: CollectionPreview.Sample) -> some View {
        switch sample.layout {
        case .table:
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    ForEach(sample.headings.indices, id: \.self) { i in Text(sample.headings[i]).bold() }
                }
                ForEach(sample.rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(sample.rows[row].indices, id: \.self) { i in
                            Text(sample.rows[row][i])
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        case .gallery, .kanban:
            HStack(alignment: .top, spacing: 6) {
                ForEach(sample.rows.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        if sample.columns.indices.contains(i) {
                            Text(sample.columns[i]).bold()
                        }
                        ForEach(sample.rows[i].indices, id: \.self) { field in
                            Text(sample.rows[i][field])
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.sidebarBackground, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .allowsHitTesting(false)
        }
    }
}
