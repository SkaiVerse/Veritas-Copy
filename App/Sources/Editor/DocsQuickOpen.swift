import SwiftUI
import DocumentModel

struct DocsQuickOpen: View {
    static func skippedDocsLabel(_ count: Int, verb: String = "read") -> String {
        count == 1 ? "Couldn’t \(verb) 1 Doc. Retry" : "Couldn’t \(verb) \(count) Docs. Retry"
    }

    static func matchingSourcesLabel(_ count: Int) -> String {
        count == 1 ? "1 matching source" : "\(count) matching sources"
    }

    static func emptyResultsLabel(skipped: Int) -> String {
        skipped == 0 ? "No matching destinations" : "No matches in the read destinations"
    }

    let folders: DocsFolders
    let store: VeritasLibraryStore
    let primary: UUID?
    let secondary: UUID?
    let recent: [DocsQuickTarget]
    let tag: String?
    let seed: String
    let live: () -> [UUID: DocsQuickIndex]
    let choose: (DocsQuickTarget) throws -> Void
    let contentOwners: () -> [UUID: VeritasDocument]
    let chooseContent: (DocsContentSearch.Hit, DocsSearchQuery, [DocsContentSearch.ViewFields]) throws -> Void
    @State private var contentActive = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var queryProblem: String?
    @State private var showSearchHelp = false
    @State private var rows = [DocsQuickRow]()
    @State private var results = [DocsQuickRow]()
    @State private var selected = 0
    @State private var loading = true
    @State private var skipped = 0
    @State private var attempt = 0
    @State private var branches = [DocsTagBranch.Child]()
    @State private var tagPath = [String]()
    @State private var includeChildren = true
    private var currentTag: String? { tagPath.last ?? tag }
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            if tag == nil {
                Picker("Search", selection: $contentActive) {
                    Text("Quick Open").tag(false)
                    Text("Search Docs").tag(true)
                }
                .pickerStyle(.segmented)
                .padding([.horizontal, .top])
            }
            if contentActive && tag == nil {
                DocsContentBrowser(query: $query, folders: folders, store: store,
                                   mounted: Set([primary, secondary].compactMap { $0 }),
                                   live: contentOwners, choose: chooseContent)
            } else {
                destinations
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { if !seed.isEmpty && query.isEmpty { query = seed } }
    }

    private var destinations: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(currentTag.map { "Search #\($0)" } ?? "Quick Open", text: $query)
                    .focused($focused).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityHint("Use quotes for a phrase and a minus sign to exclude a word.")
                    .submitLabel(.go).onSubmit { confirmCurrent() }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                Button { showSearchHelp.toggle() } label: {
                    Image(systemName: "questionmark.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Search examples")
                .popover(isPresented: $showSearchHelp) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Search destinations").font(.headline)
                        Text("Combine names, paths and aliases. Use quotes to keep words together or search for a literal operator.")
                        Text(verbatim: "\"project plan\" -draft regex:202[0-9]").font(.system(.callout, design: .monospaced))
                        Text("Patterns support alternatives, character classes and one repetition. Use Text in Find for literal body text.")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout).padding().frame(idealWidth: 320)
                }
                if loading { ProgressView().controlSize(.small) }
                Button(DocsStrings.label("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .padding()
            Divider()
            if let currentTag { tagControls(currentTag) }
            if let failure { Text(failure).font(.callout).foregroundStyle(.red).padding(8) }
            if skipped > 0 {
                Button(Self.skippedDocsLabel(skipped)) { attempt += 1 }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        Text(currentTag.map { "#\($0) · \(results.count)" } ?? (query.isEmpty ? "Recent" : "Destinations"))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                        if let queryProblem {
                            Text(queryProblem).foregroundStyle(.secondary).padding()
                        } else if results.isEmpty && !loading {
                            Text(Self.emptyResultsLabel(skipped: skipped)).foregroundStyle(.secondary).padding()
                        }
                        ForEach(results.indices, id: \.self) { index in
                            let row = results[index]
                            Button { activate(row) } label: { label(row, active: selected == index) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected == index ? .isSelected : [])
                                .id(index)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: selected) { _, index in proxy.scrollTo(index) }
                .onChange(of: query) { _, _ in filter(); proxy.scrollTo(0) }
                .onChange(of: tagPath) { _, _ in filter(); proxy.scrollTo(0) }
                .onChange(of: includeChildren) { _, _ in filter(); proxy.scrollTo(0) }
            }
        }
        .onAppear { focused = true }
        .task(id: attempt) { await rebuild() }
    }

    @ViewBuilder private func tagControls(_ current: String) -> some View {
        if !branches.isEmpty || !tagPath.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !tagPath.isEmpty {
                        Button(DocsStrings.label("Back"), systemImage: "chevron.left") { tagPath.removeLast() }
                            .frame(minHeight: 44)
                    }
                    if !branches.isEmpty {
                        Toggle("Include subtags", isOn: $includeChildren).toggleStyle(.button)
                            .frame(minHeight: 44)
                        ForEach(branches) { branch in
                            Button("#\(branch.name) · \(branch.count)") { tagPath.append(branch.name) }
                                .frame(minHeight: 44)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .font(.subheadline)
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            .accessibilityLabel("Subtags of #\(current)")
        }
    }

    private func label(_ row: DocsQuickRow, active: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(row.target)).frame(width: 24).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                Text(row.path)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .truncationMode(.middle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing) {
                Text(row.kind).font(.caption)
                if let root = row.root, root == primary || root == secondary {
                    Text(root == primary ? "Left" : "Right").font(.caption2.bold())
                }
            }
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(minHeight: 48)
        .background(active ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    private func icon(_ target: DocsQuickTarget) -> String {
        switch target {
        case .root: return "doc.text"
        case .page: return "doc"
        case .folder: return "folder"
        case .view: return "sidebar.left"
        case .tag: return "number"
        }
    }

    private func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selected = (selected + delta + results.count) % results.count
    }

    private func confirmCurrent() {
        if results.indices.contains(selected) { activate(results[selected]) }
    }

    private func activate(_ row: DocsQuickRow) {
        // Return can arrive before onChange refreshes the selection.
        guard DocsSearchQuery(query.trimmingCharacters(in: .whitespacesAndNewlines)).matches(row) else {
            filter()
            return
        }
        do { try choose(row.target); dismiss() }
        catch { failure = error.localizedDescription }
    }

    private func filter(keepingSelection: Bool = false) {
        let previous = keepingSelection && results.indices.contains(selected) ? results[selected].target : nil
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let search = DocsSearchQuery(term)
        queryProblem = search.problem
        if queryProblem != nil {
            branches = []
            results = []
        } else if term.isEmpty && tag == nil {
            let roots = rows.filter { if case .root = $0.target { return true }; return false }
            let known = Set(recent)
            var lookup = [DocsQuickTarget: DocsQuickRow]()
            for row in rows where known.contains(row.target) { lookup[row.target] = row }
            let hits = recent.compactMap { lookup[$0] }
            results = Array((hits + roots.filter { !known.contains($0.target) }).prefix(12))
        } else if search.usesPatterns {
            do {
                let matches = try search.matchingDestinations(rows)
                if let currentTag {
                    let branch = DocsTagBranch(currentTag, rows: matches, query: "", includeChildren: includeChildren)
                    branches = branch.children
                    results = branch.matches
                } else {
                    results = matches
                }
            } catch {
                queryProblem = error.localizedDescription
                branches = []
                results = []
            }
        } else if let currentTag {
            let branch = DocsTagBranch(currentTag, rows: rows, query: term, includeChildren: includeChildren)
            branches = branch.children
            results = branch.matches
        } else {
            results = rows.filter(search.matches)
        }
        selected = previous.flatMap { target in results.firstIndex { $0.target == target } } ?? 0
    }

    private func rebuild() async {
        loading = true
        skipped = 0
        failure = nil
        var initial = DocsQuickIndex.destinations(folders, today: TextNoteDay(Date()))
        let active = DocsQuickIndex.mounted(live(), panes: [primary, secondary], docs: folders.docs)
        for note in folders.docs {
            if let index = active[note.id] { initial.append(contentsOf: index.rows) }
        }
        rows = DocsQuickIndex.distinguish(initial)
        filter()
        let paths = Dictionary(uniqueKeysWithValues: folders.docs.map { ($0.id, folders.path($0)) })
        let saved = await DocsQuickIndex.build(cards: folders.docs, paths: paths, store: store,
                                               excluding: Set(active.keys))
        guard !Task.isCancelled else { return }
        rows = DocsQuickIndex.distinguish(initial + saved.rows)
        skipped = saved.skipped + active.values.reduce(0) { $0 + $1.skipped }
        loading = false
        filter(keepingSelection: true)
    }
}

private struct DocsContentBrowser: View {
    struct Request: Hashable {
        let term: String
        let retry: Int
        let mounted: Set<UUID>
        let cards: [NoteCardSummary]
    }

    @Binding var query: String
    let folders: DocsFolders
    let store: VeritasLibraryStore
    let mounted: Set<UUID>
    let live: () -> [UUID: VeritasDocument]
    let choose: (DocsContentSearch.Hit, DocsSearchQuery, [DocsContentSearch.ViewFields]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    private struct Opening: Equatable {
        let key: Request
        let index: Int
        let hit: DocsContentSearch.Hit
    }
    @State private var opening: Opening?
    @State private var completed: Request?
    @State private var result = DocsContentSearch.Results()
    @State private var locations = [UUID: String]()
    @State private var selected = 0
    @State private var retry = 0
    @State private var problem: String?

    private var request: Request {
        Request(term: query.trimmingCharacters(in: .whitespacesAndNewlines),
                retry: retry, mounted: mounted, cards: folders.docs)
    }

    var body: some View {
        let key = request
        let pending = opening
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search document contents", text: $query)
                    .focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .submitLabel(.go).onSubmit { open(selected) }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                Button(DocsStrings.label("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .padding()
            Divider()
            if key.term.isEmpty {
                Text("Search titles, blocks, tables, attachments and visible Collection fields. Use Find in the Doc for record bodies.")
                    .foregroundStyle(.secondary).padding()
                Text(verbatim: "\"project plan\" -draft regex:202[0-9]").font(.callout.monospaced())
            } else if completed != key {
                ProgressView("Searching Docs").padding()
            } else {
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary).padding(.horizontal)
                }
                if result.skipped > 0 || problem != nil {
                    Button(result.skipped > 0 ? DocsQuickOpen.skippedDocsLabel(result.skipped, verb: "check") : "Retry") { retry += 1 }
                        .frame(minHeight: 44)
                        .padding(.horizontal, 8)
                }
                if result.hits.isEmpty && problem == nil {
                    Text(result.skipped == 0 ? "No matching Docs" : "No matches in the checked Docs")
                        .foregroundStyle(.secondary).padding()
                }
                hitList
            }
            Spacer(minLength: 0)
        }
        .onAppear { focused = true }
        .task(id: key) { await search(key) }
        .task(id: pending) { if let pending { await deliver(pending) } }
        .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { _ in
            opening = nil
            retry += 1
        }
    }

    private var hitList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(result.hits.indices, id: \.self) { i in
                        let hit = result.hits[i]
                        Button { open(i, displayed: hit) } label: {
                            HStack {
                                Image(systemName: "doc.text").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(hit.title.isEmpty ? "Untitled" : hit.title)
                                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                    if !hit.titleMatch && !hit.preview.isEmpty {
                                        Text(hit.preview).font(.callout).foregroundStyle(.secondary)
                                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                    }
                                    if let path = locations[hit.id] {
                                        Text(path).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1).truncationMode(.middle)
                                    }
                                }
                                Spacer()
                                if hit.count > 0 {
                                    Text("\(hit.count)").monospacedDigit().foregroundStyle(.secondary)
                                        .accessibilityLabel(DocsQuickOpen.matchingSourcesLabel(hit.count))
                                }
                            }
                            .multilineTextAlignment(.leading).padding(10).contentShape(Rectangle())
                            .background(selected == i ? Color.accentColor.opacity(0.13) : .clear,
                                        in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected == i ? .isSelected : [])
                        .id(i)
                    }
                }
                .padding(10)
            }
            .onChange(of: selected) { _, index in proxy.scrollTo(index) }
        }
    }

    @MainActor private func search(_ key: Request) async {
        guard !Task.isCancelled, key == request else { return }
        opening = nil
        selected = 0
        completed = nil
        result = .init()
        problem = nil
        guard !key.term.isEmpty else { return }
        let search = DocsSearchQuery(key.term)
        if let error = search.problem { problem = error; completed = key; return }
        do {
            let next = try await DocsContentSearch.read(key.cards, live: live(), mounted: key.mounted,
                                                        query: search, store: store)
            guard !Task.isCancelled, key == request else { return }
            locations = DocsQuickIndex.contentLocations(next.hits, folders: folders)
            result = next
        } catch {
            guard !Task.isCancelled, key == request else { return }
            problem = error.localizedDescription
        }
        completed = key
    }

    private func move(_ delta: Int) {
        guard completed == request, !result.hits.isEmpty else { return }
        selected = (selected + delta + result.hits.count) % result.hits.count
    }

    private func open(_ index: Int, displayed: DocsContentSearch.Hit? = nil) {
        guard completed == request, result.hits.indices.contains(index),
              displayed == nil || displayed == result.hits[index] else { return }
        opening = Opening(key: request, index: index, hit: result.hits[index])
    }

    @MainActor private func deliver(_ pending: Opening) async {
        let index = pending.index
        defer { if opening == pending { opening = nil } }
        do {
            let views = try await DocsContentSearch.project(pending.hit.links, store: store.collections)
            guard !Task.isCancelled, opening == pending, completed == request, request == pending.key,
                  result.hits.indices.contains(index), result.hits[index] == pending.hit else { return }
            try choose(result.hits[index], DocsSearchQuery(request.term), views)
            dismiss()
        } catch {
            guard !Task.isCancelled, opening == pending, request == pending.key else { return }
            result = .init()
            problem = error.localizedDescription
        }
    }
}

struct DocsTagBar: View {
    let edit: DocsTagEdit
    let suggestions: [String]
    let readOnly: Bool
    let go: () -> Void
    let swap: () -> Void
    let apply: (String) -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if edit.tapped {
                        Button("Go to #\(edit.token.name)", systemImage: "number", action: go)
                        if !readOnly { Button("Swap Tag", systemImage: "arrow.triangle.2.circlepath", action: swap) }
                    } else {
                        Text("Tags").font(.caption).foregroundStyle(.secondary)
                        ForEach(suggestions, id: \.self) { name in
                            Button("#" + name) { apply(name) }
                                .buttonStyle(.bordered).clipShape(Capsule())
                        }
                        if suggestions.isEmpty { Text("Type a tag name").foregroundStyle(.secondary) }
                    }
                }.padding(.horizontal, 10).frame(minHeight: 44)
            }
            Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel("Dismiss tags")
        }
        .font(.subheadline)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 10).padding(.vertical, 4)
    }
}
