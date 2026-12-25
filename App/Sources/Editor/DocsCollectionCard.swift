import SwiftUI
import DocumentModel

private struct DocsCollectionRoute: Identifiable {
    enum Action {
        case record(UUID), add(UUID?), field(UUID?), configure, rename, search
    }
    let id = UUID()
    let action: Action
    let revision: UUID
}

struct DocsCollectionCard: View {
    typealias Sample = CollectionPreview.Sample
    let link: CollectionReference
    let preview: CollectionPreview?
    let palette: VeritasThemePalette
    let store: VeritasLibraryStore
    @Binding var history: CollectionEditingSession?
    let readOnly: Bool
    let present: (CollectionPlacementRequest.Action) -> Void
    let retry: () -> Void
    let change: (CollectionPlacementChange) throws -> Void
    let noteID: UUID
    let writeBelow: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var route: DocsCollectionRoute?
    @State private var expanded = false
    @State private var failure: String?
    @State private var working = false
    @EnvironmentObject private var backup: FilesFolderBackupManager

    var body: some View {
        Group {
            if case let .available(sample) = preview, let targets = sample.docs {
                GeometryReader { proxy in
                    let compact = proxy.size.width < 355 || typeSize.isAccessibilitySize
                    VStack(alignment: .leading, spacing: 5) {
                        header(sample, targets, compact: compact)
                        if proxy.size.height >= 160 && !typeSize.isAccessibilitySize {
                            switch sample.layout {
                            case .table: table(sample, targets, height: proxy.size.height)
                            case .gallery: cards(sample, targets, board: false)
                            case .kanban: cards(sample, targets, board: true)
                            }
                        } else {
                            Button { expanded = true } label: {
                                Label("Open \(sample.count) records", systemImage: sample.layout.symbol)
                                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            }
                        }
                    }
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .font(.subheadline).lineLimit(1).buttonStyle(.plain)
                    .foregroundStyle(palette.primaryText)
                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                    .disabled(readOnly || working)
                }
            } else {
                CollectionPreviewCard(link: link, preview: preview, palette: palette, movable: false,
                                      readOnly: readOnly, present: present, retry: retry, docs: true)
            }
        }
        .animation(reduce ? nil : .easeOut(duration: 0.18), value: link.viewID)
        .sheet(item: $route) { target in
            DocsCollectionTool(link: link, route: target, store: store, history: $history)
                .tint(palette.accentBlue).preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .fullScreenCover(isPresented: $expanded) {
            DocsCollectionExpanded(link: link, store: store, palette: palette)
        }
        .onChange(of: readOnly) { _, value in if value { route = nil; expanded = false } }
        .collectionError($failure)
    }

    private func open(_ action: DocsCollectionRoute.Action, _ targets: DocsCollectionTargets) {
        guard !readOnly, !working else { return }
        route = .init(action: action, revision: targets.revision)
    }

    private func header(_ sample: Sample, _ targets: DocsCollectionTargets, compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 5) {
            VStack(alignment: .leading, spacing: 1) {
                Button(sample.name) { open(.rename, targets) }
                    .font(.headline).accessibilityLabel("Rename \(sample.name)")
                Menu {
                    ForEach(targets.views) { view in
                        Button { switchView(view.id, targets) } label: {
                            Label(view.name, systemImage: view.id == link.viewID ? "checkmark" : view.layout.symbol)
                        }
                    }
                    Divider()
                    Button("Manage placement", systemImage: "ellipsis.circle") { present(.manage(link)) }
                    Button("Write below", systemImage: "return", action: writeBelow)
                    if history?.item.id == link.collectionID && history?.item.revision == targets.revision {
                        if history?.canUndo == true { Button("Undo Collection edit") { replay(.undo) } }
                        if history?.canRedo == true { Button("Redo Collection edit") { replay(.redo) } }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(sample.viewName)
                        Image(systemName: "chevron.down").font(.caption2)
                    }.frame(minHeight: 28)
                }.accessibilityLabel("Shared view, \(sample.viewName), \(sample.count) records")
            }
            Spacer(minLength: 0)
            if compact {
                Menu {
                    Button("Search", systemImage: "magnifyingglass") { open(.search, targets) }
                    Button("Add record", systemImage: "plus.circle.fill") { open(.add(nil), targets) }
                    Button("Configure", systemImage: "slider.horizontal.3") { open(.configure, targets) }
                    Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
                    Button("Manage placement") { present(.manage(link)) }
                    Button("Write below", action: writeBelow)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }.accessibilityLabel("Collection actions")
            } else {
                icon("Search Collection", "magnifyingglass") { open(.search, targets) }
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 9))
                HStack(spacing: 0) {
                    icon("Add record", "plus.circle.fill") { open(.add(nil), targets) }
                    icon("Configure", "slider.horizontal.3") { open(.configure, targets) }
                    icon("Full Screen", "arrow.up.left.and.arrow.down.right") { expanded = true }
                }.background(.thinMaterial, in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    private func icon(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 42, height: 42).contentShape(Rectangle()) }
            .accessibilityLabel(label)
    }

    private func table(_ sample: Sample, _ targets: DocsCollectionTargets, height: CGFloat) -> some View {
        let count = min(height < 220 ? 1 : 3, sample.rows.count)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("#").frame(width: 26)
                ForEach(sample.headings.indices, id: \.self) { i in
                    Button { open(.field(targets.fields[i]), targets) } label: {
                        Label(sample.headings[i], systemImage: i == 0 ? "textformat" : "list.bullet")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button { open(.field(nil), targets) } label: { Image(systemName: "plus").frame(width: 28, height: 30) }
                    .accessibilityLabel("Add field")
            }.font(.caption).foregroundStyle(palette.secondaryText).background(Color.secondary.opacity(0.08))
            ForEach(0..<count, id: \.self) { i in
                Divider()
                if let id = targets.recordIDs[i] {
                    Button { open(.record(id), targets) } label: {
                        HStack(spacing: 6) {
                            Text("\(i + 1)").monospacedDigit().foregroundStyle(palette.secondaryText).frame(width: 26)
                            ForEach(sample.rows[i].indices, id: \.self) { j in
                                let text = sample.rows[i][j]
                                Text(text == "—" ? " " : text).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear.frame(width: 28)
                        }
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                    }.accessibilityLabel("Open record \(i + 1), " + sample.rows[i].joined(separator: ", "))
                }
            }
            Divider()
            HStack {
                Button { open(.add(nil), targets) } label: { Image(systemName: "plus").frame(width: 34, height: 34) }
                    .accessibilityLabel("Add row")
                Spacer()
                Button { expanded = true } label: { Text("\(sample.count) records").font(.caption) }
                Spacer()
                Button { open(.configure, targets) } label: { Text("#").frame(width: 34, height: 34) }
                    .accessibilityLabel("Configure summaries")
            }.foregroundStyle(palette.secondaryText)
        }
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.cardBorder).allowsHitTesting(false))
    }

    private func cards(_ sample: Sample, _ targets: DocsCollectionTargets, board: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(sample.rows.indices, id: \.self) { i in
                    let tint = [Color.red, .yellow, .green][i % 3]
                    VStack(alignment: .leading, spacing: 6) {
                        if board {
                            HStack {
                                Text(sample.columns[i]).font(.caption.weight(.medium))
                                Spacer()
                                Button { open(.add(targets.columns[i]), targets) } label: {
                                    Image(systemName: "plus").frame(width: 28, height: 28)
                                }.accessibilityLabel("Add to \(sample.columns[i])")
                            }
                        }
                        if let id = targets.recordIDs[i] {
                            Button { open(.record(id), targets) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    if !board {
                                        RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.08))
                                            .frame(maxHeight: 90)
                                    }
                                    let title = sample.rows[i].first ?? "—"
                                    Text(title == "—" ? "Title" : title).font(.subheadline.weight(.medium))
                                    if let detail = sample.rows[i].dropFirst().first, detail != "—" {
                                        Text(detail).font(.caption).padding(.horizontal, 5)
                                            .background(tint.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                                    }
                                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(palette.cardBorder))
                            }.accessibilityHint("Open record page")
                        }
                        Spacer(minLength: 0)
                    }.padding(board ? 7 : 1).frame(width: board ? 176 : 148)
                        .background(board ? tint.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                }
                Button { open(.add(nil), targets) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                    .accessibilityLabel("Add record")
            }
        }
    }

    private func switchView(_ id: UUID, _ targets: DocsCollectionTargets) {
        guard id != link.viewID, !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let item = try await store.collections.load(id: link.collectionID)
                guard item.revision == targets.revision, item.deletedAt == nil,
                      item.views.contains(where: { $0.id == id }) else { throw CollectionPlacementError.stale }
                var replacement = link
                replacement.viewID = id
                try change(.init(noteID: noteID, original: link, replacement: replacement))
            } catch { failure = collectionErrorMessage(error); retry() }
        }
    }

    private func replay(_ edit: CollectionEdit) {
        guard let current = history, current.item.id == link.collectionID, !working, !readOnly else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                history = try await current.committing(edit, to: store.collections)
                backup.scheduleAutoSync(store: store)
            }
            catch { failure = collectionErrorMessage(error) }
        }
    }
}

private struct DocsCollectionExpanded: View {
    let link: CollectionReference
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    @EnvironmentObject private var backup: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CollectionEditor(id: link.collectionID, store: store.collections, palette: palette,
                             didSave: { backup.scheduleAutoSync(store: store) }, initialViewID: link.viewID)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    }
                }
        }.tint(palette.accentBlue).preferredColorScheme(palette.isDark ? .dark : .light)
    }
}

private struct DocsCollectionTool: View {
    let link: CollectionReference
    let route: DocsCollectionRoute
    let store: VeritasLibraryStore
    @Binding var history: CollectionEditingSession?
    @EnvironmentObject private var backup: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss
    @State private var item: VeritasCollection?
    @State private var snapshot: CollectionTablePresentation?
    @State private var page: CollectionRecordPage?
    @State private var failure: String?
    @State private var query = ""
    @State private var changed = false

    var body: some View {
        Group {
            if let failure {
                ContentUnavailableView {
                    Label("Reopen this Collection", systemImage: "arrow.clockwise")
                } description: { Text(failure) } actions: { Button("Close") { dismiss() } }
            } else if let item, let view = item.views.first(where: { $0.id == link.viewID }) {
                content(item, view)
            } else {
                ProgressView("Opening Collection…")
            }
        }.task(id: route.id) { await load() }
    }

    @MainActor private func load() async {
        do {
            let current = try await store.collections.load(id: link.collectionID)
            guard current.deletedAt == nil, current.revision == route.revision,
                  let view = current.views.first(where: { $0.id == link.viewID }) else {
                throw CollectionPlacementError.stale
            }
            switch route.action {
            case .record, .search:
                let result = try await CollectionTablePresentation.make(current, view: view, savedRecord: nil)
                if case let .record(id) = route.action {
                    guard let row = result.pageOrder.first(where: { $0.id == id }),
                          let target = CollectionRecordPage(item: current, record: current.records[row.index], snapshot: result)
                    else { throw CollectionPlacementError.stale }
                    page = target
                } else { snapshot = result }
            case .add(let column):
                let row = view.layout == .kanban
                    ? try view.newCard(in: current.fields, column: column) : CollectionRecord()
                page = CollectionRecordPage(item: current, new: row)
            case .field(let id?):
                guard current.fields.contains(where: { $0.id == id }) else { throw CollectionPlacementError.stale }
            default: break
            }
            try Task.checkCancellation()
            item = current
        } catch { failure = collectionErrorMessage(error) }
    }

    @ViewBuilder private func content(_ item: VeritasCollection, _ view: CollectionSavedView) -> some View {
        switch route.action {
        case .configure:
            CollectionViewOptionsSheet(draft: CollectionViewDraft(.options, current: view, item: item),
                                       fields: item.fields) { try await save($0, in: item) }
        case .rename:
            CollectionDraftView(draft: .rename, item: item, store: store.collections) { try await save($0, in: item) }
        case .field(let id):
            let field = item.fields.first { $0.id == id } ?? CollectionField(name: "", kind: .text)
            CollectionDraftView(draft: .field(field, isNew: id == nil), item: item, store: store.collections) {
                try await save($0, in: item)
            }
        case .record, .add:
            if let page { record(page) }
        case .search:
            if let snapshot { search(item, snapshot) }
        }
    }

    private func record(_ target: CollectionRecordPage) -> some View {
        CollectionDraftView(draft: .record(target.initial, isNew: target.isNew), item: target.item,
                            store: store.collections, page: target) { try await save($0, in: target.item) }
    }

    private func search(_ item: VeritasCollection, _ snapshot: CollectionTablePresentation) -> some View {
        NavigationStack {
            List(snapshot.pageOrder) { row in
                let entry = item.records[row.index]
                let label = snapshot.result.fields.compactMap { $0.display(entry.values[$0.id]) }.joined(separator: " · ")
                if query.isEmpty || label.localizedCaseInsensitiveContains(query) {
                    Button(label.isEmpty ? "Untitled" : label) {
                        page = CollectionRecordPage(item: item, record: entry, snapshot: snapshot)
                    }
                }
            }
            .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search visible fields")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(item: $page, onDismiss: { if changed { dismiss() } }) { record($0) }
        }
    }

    @MainActor private func save(_ edit: CollectionEdit, in item: VeritasCollection) async throws {
        let session: CollectionEditingSession
        if let history, history.item.id == item.id, history.item.revision == item.revision {
            session = history
        } else {
            session = CollectionEditingSession(item, limit: veritasUndoHistoryLimit, budget: veritasUndoMemoryBudgetBytes)
        }
        history = try await session.committing(edit, to: store.collections, verifyNewRelations: true)
        changed = true
        backup.scheduleAutoSync(store: store)
    }
}
