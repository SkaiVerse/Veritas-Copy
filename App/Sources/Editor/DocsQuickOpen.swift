import SwiftUI
import DocumentModel

struct DocsQuickOpen: View {
    let folders: DocsFolders
    let store: VeritasLibraryStore
    let primary: UUID?
    let secondary: UUID?
    let recent: [DocsQuickTarget]
    let tag: String?
    let seed: String
    let live: () -> [UUID: DocsQuickIndex]
    let choose: (DocsQuickTarget) throws -> Void
    @Environment(\.dismiss) private var dismiss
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
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            if let currentTag { tagControls(currentTag) }
            if let failure { Text(failure).font(.callout).foregroundStyle(.red).padding(8) }
            if skipped > 0 { Button("Couldn’t read \(skipped) Docs. Retry") { attempt += 1 }.padding(8) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        Text(currentTag.map { "#\($0) · \(results.count)" } ?? (query.isEmpty ? "Recent" : "Destinations"))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                        if let queryProblem {
                            Text(queryProblem).foregroundStyle(.secondary).padding()
                        } else if results.isEmpty && !loading {
                            Text("No matching destinations").foregroundStyle(.secondary).padding()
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
        .presentationDetents([.medium, .large])
        .onAppear { if !seed.isEmpty && query.isEmpty { query = seed }; focused = true }
        .task(id: attempt) { await rebuild() }
    }

    @ViewBuilder private func tagControls(_ current: String) -> some View {
        if !branches.isEmpty || !tagPath.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !tagPath.isEmpty {
                        Button("Back", systemImage: "chevron.left") { tagPath.removeLast() }
                    }
                    if !branches.isEmpty {
                        Toggle("Include subtags", isOn: $includeChildren).toggleStyle(.button)
                        ForEach(branches) { branch in
                            Button("#\(branch.name) · \(branch.count)") { tagPath.append(branch.name) }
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
                Text(row.title).lineLimit(1)
                Text(row.path).lineLimit(2).font(.caption).foregroundStyle(.secondary)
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
