import SwiftUI
import DocumentModel

/// Both relation and placement pickers load the selected Collection on demand.
struct CollectionChooser<Destination: View>: View {
    let store: CollectionStore
    let title: String
    @ViewBuilder let destination: (VeritasCollection) -> Destination
    @State private var listings: [CollectionListing]?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let listings {
                    let available = listings.compactMap { entry -> (id: UUID, name: String, count: Int)? in
                        guard case let .collection(id, name, _, _, nil, count) = entry else { return nil }
                        return (id, name, count)
                    }
                    if available.isEmpty {
                        Text("No active Collections. Create or restore one in Library → Collections.")
                    }
                    ForEach(available, id: \.id) { entry in
                        NavigationLink(value: entry.id) {
                            LabeledContent(entry.name, value: "\(entry.count) records")
                        }
                    }
                } else if let failure {
                    Text(failure)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(title)
            .navigationDestination(for: UUID.self) { id in
                ChosenCollection(store: store, id: id, content: destination).id(id)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .task {
                do { listings = try await store.list() }
                catch { failure = collectionErrorMessage(error) }
            }
        }
    }
}

private struct ChosenCollection<Content: View>: View {
    let store: CollectionStore
    let id: UUID
    @ViewBuilder let content: (VeritasCollection) -> Content
    @State private var item: VeritasCollection?
    @State private var failure: String?

    var body: some View {
        Group {
            if let item {
                content(item).navigationTitle(item.name)
            } else if let failure {
                ContentUnavailableView(failure, systemImage: "exclamationmark.triangle")
            } else {
                ProgressView()
            }
        }
        .task(id: id) {
            do {
                let loaded = try await store.load(id: id)
                guard loaded.deletedAt == nil else { throw CollectionStoreError.invalidTrashTransition(id) }
                item = loaded
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

struct CollectionRelationField: View {
    let field: CollectionField
    let store: CollectionStore
    @Binding var record: CollectionRecord
    let labels: [CollectionRelation: CollectionLinkLabel]
    @State private var picking = false
    @State private var reading: CollectionLinkPath?

    private var links: [CollectionRelation] {
        if case .relation(let targets) = record.values[field.id] { return targets }
        return []
    }

    var body: some View {
        ForEach(links, id: \.self) { link in
            HStack {
                Button { reading = CollectionLinkPath(link) } label: {
                    Label(labels[link]?.title ?? "Loading record…", systemImage: "link")
                }
                Spacer()
                Button(role: .destructive) {
                    let remaining = links.filter { $0 != link }
                    record.values[field.id] = remaining.isEmpty ? nil : .relation(remaining)
                } label: { Image(systemName: "minus.circle").frame(width: 44, height: 44) }
                    .accessibilityLabel("Remove link to \(labels[link]?.title ?? "record")")
            }.buttonStyle(.borderless)
        }
        Button("Link Record", systemImage: "plus") { picking = true }
            .sheet(isPresented: $picking) {
                CollectionChooser(store: store, title: "Link Record") { item in
                    List {
                        if item.records.isEmpty { Text("No records in this Collection.") }
                        ForEach(item.records) { row in
                            let target = CollectionRelation(collectionID: item.id, recordID: row.id)
                            Button {
                                if !links.contains(target) { record.values[field.id] = .relation(links + [target]) }
                                picking = false
                            } label: {
                                LabeledContent(row.relationTitle(in: item.fields),
                                               value: links.contains(target) ? "Linked" : String(row.id.uuidString.prefix(8)))
                            }.disabled(links.contains(target))
                        }
                    }
                }
            }
            .sheet(isPresented: Binding(get: { reading != nil }, set: { if !$0 { reading = nil } })) {
                if let reading { RelatedPage(store: store, path: reading) }
            }
    }
}

private extension CollectionLinkLabel {
    var title: String {
        switch self {
        case .available(let collection, let title): return "\(collection) · \(title)"
        case .missingCollection: return "Missing Collection"
        case .missingRecord: return "Missing record"
        case .trashed: return "Collection in Trash"
        case .unreadable: return "Unreadable Collection"
        }
    }
}

/// Read without abandoning the source draft or creating a second writer.
private struct RelatedPage: View {
    let store: CollectionStore
    @State var path: CollectionLinkPath
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChosenCollection(store: store, id: path.current.collectionID) { item in
                if let row = item.records.first(where: { $0.id == path.current.recordID }) {
                    RelatedProperties(store: store, item: item, row: row) { path.open($0) }
                } else {
                    ContentUnavailableView("Missing record", systemImage: "link",
                                           description: Text("The link will reconnect if the original record is restored."))
                }
            }
            .id(path.current)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if path.targets.count > 1 { Button("Back") { path.back() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct RelatedProperties: View {
    let store: CollectionStore
    let item: VeritasCollection
    let row: CollectionRecord
    let open: (CollectionRelation) -> Void
    @State private var labels = [CollectionRelation: CollectionLinkLabel]()

    var body: some View {
        List {
            Section("Related record · Read only") {
                Text(row.relationTitle(in: item.fields)).font(.headline)
                if let text = row.pageText { Text(text).textSelection(.enabled) }
            }
            ForEach(item.fields) { field in
                if case .relation(let targets) = row.values[field.id] {
                    Section(field.name) {
                        ForEach(targets, id: \.self) { target in
                            Button(labels[target]?.title ?? "Loading record…") { open(target) }
                        }
                    }
                } else {
                    LabeledContent(field.name, value: field.display(row.values[field.id]) ?? "—")
                }
            }
        }.task(id: row.id) {
            if let next = try? await store.labels(for: row.relationTargets), !Task.isCancelled { labels = next }
        }
    }
}
