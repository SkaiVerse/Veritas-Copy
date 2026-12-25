import SwiftUI
import DocumentModel

/// The captured request stays with this pane until the Doc write succeeds.
struct DocsCollectionStart: View {
    typealias Layout = CollectionSavedView.Layout
    typealias Ticket = DocsCollectionPlacement

    let picker: DocsInsertPicker
    private var store: VeritasLibraryStore { picker.store }
    private var owner: UUID { picker.request.target.noteID }
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var layout: Layout
    @State private var existing = false
    @State private var name = "Collection"
    @State private var title = "Title"
    @State private var items = "Items"
    @State private var query = ""
    @State private var loading = true
    @State private var busy = false
    @State private var loadError: String?
    @State private var problem: String?
    @State private var damaged = 0
    @State private var damagedReceipt = false
    @State private var choices = [Choice]()
    @State private var pending = [Ticket]()
    @State private var chosen: VeritasCollection?
    @State private var recoveryNames = [UUID: String]()
    @State private var generation = UUID()

    private struct Choice: Identifiable {
        let id: UUID
        let name: String
        let count: Int
    }

    init(picker: DocsInsertPicker) {
        self.picker = picker
        _layout = State(initialValue: picker.request.option.layout ?? .table)
    }

    private var motion: Animation? { reduce ? nil : .easeInOut(duration: 0.2) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let problem { warning(problem) }
                    if loading { ProgressView("Loading Collections…").frame(maxWidth: .infinity) }
                    else if let loadError { warning(loadError) }
                    else {
                        if damagedReceipt { warning(Ticket.SetupError.damaged.localizedDescription) }
                        if damaged > 0 {
                            warning("Unreadable Collections (\(damaged)). Check Library or restore a backup. Available Collections are listed separately.")
                        }
                        if !pending.isEmpty { recovery }
                        else if let chosen { views(chosen) }
                        else {
                            Picker("Source", selection: $existing) {
                                Text("Create new").tag(false)
                                Text("Use existing").tag(true)
                            }.pickerStyle(.segmented)
                            if existing { library } else { setup }
                        }
                    }
                }
                .padding(20).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                .animation(motion, value: existing).animation(motion, value: chosen?.id)
                .disabled(busy)
            }
            .navigationTitle(chosen?.name ?? "Insert Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if chosen != nil {
                        Button("Back") { chosen = nil; problem = nil }.disabled(busy)
                    } else {
                        Button("Cancel", action: picker.cancel).disabled(busy)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() }
                    else if !existing && chosen == nil && !loading && loadError == nil && pending.isEmpty {
                        Button("Create") { perform { try await create() } }
                            .keyboardShortcut(.defaultAction)
                            .disabled(!validNames)
                    }
                }
            }
        }
        .task(id: generation) { await reload() }
        .interactiveDismissDisabled(busy)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var validNames: Bool {
        let fields = [name, title, items].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return !fields.contains("") && fields[1].localizedCaseInsensitiveCompare(fields[2]) != .orderedSame
    }

    private func warning(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle").font(.callout)
            Button("Reload Collections", systemImage: "arrow.clockwise") { refresh() }
        }.padding().background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var setup: some View {
        TextField("Collection name", text: $name).font(.title2.bold()).accessibilityLabel("Collection name")
        VStack(spacing: 0) {
            ForEach([Layout.table, .gallery, .kanban], id: \.self) { kind in
                Button { withAnimation(motion) { layout = kind } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: kind.symbol).frame(width: 24)
                        Text("Insert \(kind.rawValue.capitalized) Collection")
                        Spacer()
                        if kind == layout { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 46)
                    .background(Color.secondary.opacity(layout == kind ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(kind == layout ? .isSelected : [])
            }
        }.padding(5).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 15))
        VStack(alignment: .leading, spacing: 12) {
            Text("Fields").font(.headline)
            HStack {
                Image(systemName: "textformat").frame(width: 28)
                TextField("Title", text: $title).accessibilityLabel("Title field name")
                Text("Text").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Image(systemName: "list.bullet").frame(width: 28)
                TextField("Items", text: $items).accessibilityLabel("Choice field name")
                Text("Select").foregroundStyle(.secondary)
            }
            if !validNames { Text(Ticket.SetupError.names.localizedDescription).font(.caption).foregroundStyle(.orange) }
            else if layout == .kanban {
                Text("To do  ·  In progress  ·  Done").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Start with three blank entries. Tap a title to open its page.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding().background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 15))
    }

    @ViewBuilder private var library: some View {
        if choices.isEmpty {
            ContentUnavailableView {
                Label(damaged > 0 ? "No readable Collections" : "No saved Collections", systemImage: "rectangle.stack")
            } description: {
                Text("Start here or refresh after restoring a saved Collection.")
            } actions: {
                Button("Create new") { existing = false }
                Button("Retry") { refresh() }
            }
        } else {
            TextField("Find a Collection", text: $query).textFieldStyle(.roundedBorder)
            let results = choices.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            if results.isEmpty { Text("No matching Collections").foregroundStyle(.secondary) }
            ForEach(results) { row in
                Button {
                    perform {
                        let item = try await store.collections.load(id: row.id)
                        guard item.deletedAt == nil else { throw Ticket.SetupError.changed }
                        chosen = item
                    }
                } label: {
                    HStack {
                        Label(row.name, systemImage: "rectangle.stack")
                        Spacer()
                        Text("\(row.count)").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Button("Refresh", systemImage: "arrow.clockwise") { refresh() }
        }
    }

    @ViewBuilder private func views(_ item: VeritasCollection) -> some View {
        let options = picker.compatibleViews(in: item)
        if options.isEmpty {
            Text("No matching saved views. Choose another Collection or add a view in Library.")
            Button("Choose another Collection") { chosen = nil }
        } else {
            Text("Link a view to share edits, or make an independent copy of all records and views.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(options) { view in
                VStack(alignment: .leading, spacing: 10) {
                    Label(view.name, systemImage: view.layout.symbol).font(.headline)
                    HStack {
                        Button("Link view", systemImage: "link") {
                            perform { try await picker.insertView(view, from: item.id, revision: item.revision) }
                        }.buttonStyle(.borderedProminent)
                        Button("Make a copy", systemImage: "doc.on.doc") {
                            perform {
                                let source = try await store.collections.load(id: item.id)
                                guard source.deletedAt == nil, source.revision == item.revision,
                                      let index = source.views.firstIndex(of: view) else { throw Ticket.SetupError.changed }
                                let copy = try source.duplicate(named: source.name + " Copy")
                                try await stage(copy, view: copy.views[index])
                            }
                        }.buttonStyle(.bordered)
                    }
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    @ViewBuilder private var recovery: some View {
        Label("Finish placing a Collection", systemImage: "link").font(.headline)
        Text("Retry at the current insertion point or dismiss this reminder. Existing Library data stays intact.")
        ForEach(pending) { ticket in
            VStack(alignment: .leading, spacing: 10) {
                Text(recoveryNames[ticket.id] ?? "Missing or unavailable Collection").bold()
                Text(ticket.layout.rawValue.capitalized + " · " + String(ticket.collectionID.uuidString.prefix(6)))
                    .font(.caption).foregroundStyle(.secondary)
                if recoveryNames[ticket.id] != nil {
                    Button("Retry placement") {
                        perform {
                            let current = try await store.collections.load(id: ticket.collectionID)
                            try await publish(ticket, revision: current.revision)
                        }
                    }.buttonStyle(.borderedProminent)
                } else {
                    Text("Restore it in Library or dismiss and choose a different saved view.").font(.caption)
                    Button("Retry lookup") { refresh() }
                }
                Button("Dismiss reminder") { perform { try ticket.forget(in: store); refresh() } }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func refresh() {
        loading = true
        chosen = nil
        problem = nil
        generation = UUID()
    }

    @MainActor private func reload() async {
        do {
            var unreadable = false
            let receipts = try Ticket.pending(in: store, note: owner) { unreadable = true }
            var remaining = [Ticket]()
            var names = [UUID: String]()
            for receipt in receipts {
                if picker.placed.contains(receipt.id) { try receipt.forget(in: store); continue }
                remaining.append(receipt)
                if let item = try? await store.collections.load(id: receipt.collectionID),
                   (try? receipt.validate(item)) != nil { names[receipt.id] = item.name }
            }
            let entries = try await store.collections.list()
            try Task.checkCancellation()
            var rows = [Choice]()
            var errors = 0
            for entry in entries {
                switch entry {
                case let .collection(id, name, _, _, deleted, count):
                    if deleted == nil { rows.append(Choice(id: id, name: name, count: count)) }
                case .unavailable: errors += 1
                }
            }
            damagedReceipt = unreadable
            damaged = errors
            choices = rows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            pending = remaining
            recoveryNames = names
            loadError = nil
        } catch {
            guard !Task.isCancelled else { return }
            loadError = "Couldn’t read the Collection library. Check storage and backup. " + collectionErrorMessage(error)
        }
        loading = false
    }

    @MainActor private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy, !loading else { return }
        busy = true
        problem = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch {
                problem = collectionErrorMessage(error)
                chosen = nil
                await reload()
            }
        }
    }

    @MainActor private func create() async throws {
        let item = try Ticket.starter(name, layout: layout, title: title, items: items)
        guard let view = item.views.first else { throw Ticket.SetupError.changed }
        try await stage(item, view: view)
    }

    @MainActor private func stage(_ item: VeritasCollection, view: CollectionSavedView) async throws {
        let ticket = Ticket(note: owner, item: item, view: view)
        let saved = try await ticket.stage(item, in: store, check: picker.checkCollection)
        try await publish(ticket, revision: saved.revision)
    }

    @MainActor private func publish(_ ticket: Ticket, revision: UUID) async throws {
        try await ticket.publish(in: store, revision: revision, note: owner) { receipt in
            try picker.commit(.collection(receipt))
        }
    }
}
