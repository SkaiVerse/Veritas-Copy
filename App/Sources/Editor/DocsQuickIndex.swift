import UIKit
import DocumentModel

enum DocsQuickView: String, CaseIterable {
    case home = "Docs Home", all = "All Docs", starred = "Starred", closed = "Recently Closed", newTab = "New Tab"
    case folders = "Folders", contents = "Table of Contents", tasks = "Tasks"
    case attachments = "Attachments", find = "Find in Document", split = "Split", calendar = "Calendar"
}

struct DocsTagLocation: Hashable, Sendable {
    let note: UUID
    let block: UUID?
    let legacyRow: Int?
    let key: String
    let ordinal: Int

    var legacyLine: String? = nil

    func resolve(_ tokens: [DocsTagToken], text: String? = nil) -> DocsTagToken? {
        if block == nil {
            guard let text, let legacyLine, let legacyRow else { return nil }
            let index = TextBlockIndex(text)
            guard index.blocks.indices.contains(legacyRow),
                  (text as NSString).substring(with: index.range(legacyRow)) == legacyLine else { return nil }
        }
        return tokens.first { token in
            token.key == key && token.ordinal == ordinal &&
                (block.map { $0 == token.block } ?? (token.row == legacyRow))
        }
    }
}

enum DocsQuickTarget: Hashable {
    case root(UUID)
    case page(TextBlockAddress)
    case folder(UUID)
    case view(DocsQuickView)
    case tag(DocsTagLocation)
}

/// Parsed once per filter. Do not pass Docs syntax into the shared handwriting index.
struct DocsSearchQuery: Sendable {
    private(set) var terms = [String]()
    private var excluded = Set<Int>()
    private var patterns = [Int: DocsSearchPattern]()
    var usesPatterns: Bool { !patterns.isEmpty }
    private(set) var problem: String?

    init(_ input: String) {
        guard input.utf16.prefix(513).count <= 512 else {
            problem = "Use 512 or fewer characters in your search."
            return
        }
        var rest = input[...]
        while let first = rest.first {
            if first.isWhitespace { rest = rest.dropFirst(); continue }
            guard terms.count < 32 else {
                problem = "Use 32 or fewer search terms."
                return
            }
            // Only an unquoted, leading hyphen attached to a term is an operator.
            let negative = first == "-" && rest.dropFirst().first?.isWhitespace == false
            let original = rest
            if negative { rest = rest.dropFirst() }
            if rest.first == "\"" || rest.first == "“" {
                let close: Character = rest.first == "“" ? "”" : "\""
                let body = rest.dropFirst()
                if let end = body.firstIndex(of: close), end != body.startIndex {
                    let next = body[body.index(after: end)...]
                    if next.first?.isWhitespace != false {
                        if negative { excluded.insert(terms.count) }
                        terms.append(String(body[..<end]))
                        rest = next
                        continue
                    }
                }
                // While typing an incomplete quote, preserve the original literal.
                rest = original
            } else if negative {
                excluded.insert(terms.count)
            }
            let end = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
            let term = String(rest[..<end])
            if term.hasPrefix("regex:") {
                do {
                    patterns[terms.count] = try DocsSearchPattern(String(term.dropFirst(6)))
                } catch {
                    problem = error.localizedDescription
                    return
                }
            }
            terms.append(term)
            rest = rest[end...]
        }
    }

    var included: Set<Int> { Set(terms.indices).subtracting(excluded) }
    func firstMatch(_ index: Int, in text: String) throws -> NSRange? {
        if let pattern = patterns[index] { return try pattern.ranges(in: text, limit: 1).first }
        guard let range = text.range(of: terms[index], options: .caseInsensitive, locale: .current) else { return nil }
        return NSRange(range, in: text)
    }

    func matches(_ row: DocsQuickRow) -> Bool {
        (try? checkedMatch(row)) == true
    }

    func matchingDestinations(_ rows: [DocsQuickRow],
                              now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) throws -> [DocsQuickRow] {
        guard problem == nil else { throw DocsSearchPattern.Failure.invalid }
        let started = now()
        var matches = [DocsQuickRow]()
        for row in rows {
            if try matchingDestination(row, started: started, now: now) {
                matches.append(row)
            }
        }
        // A final or single expensive row must not deliver past the budget.
        // Check once more after the last row, including cancellation that
        // arrived while that row was running.
        try Task.checkCancellation()
        guard now() - started <= 0.1 else {
            throw DocsSearchPattern.Failure.tooMuchWork
        }
        try Task.checkCancellation()
        return matches
    }

    private func matchingDestination(_ row: DocsQuickRow, started: TimeInterval,
                                     now: () -> TimeInterval) throws -> Bool {
        try Task.checkCancellation()
        guard now() - started <= 0.1 else {
            throw DocsSearchPattern.Failure.tooMuchWork
        }
        return try checkedMatch(row)
    }

    private func checkedMatch(_ row: DocsQuickRow) throws -> Bool {
        guard problem == nil else { return false }
        var matched = true
        for index in terms.indices {
            let term = terms[index]
            let found: Bool
            if let pattern = patterns[index] {
                var hit = false
                // Check every destination field so a short positive match cannot
                // hide an active limit (or a negative match mask one) in a later field.
                for field in [row.title, row.path, row.aliases] {
                    if try !pattern.ranges(in: field, limit: 1).isEmpty { hit = true }
                }
                found = hit
            } else {
                found = row.title.localizedCaseInsensitiveContains(term) ||
                    row.path.localizedCaseInsensitiveContains(term) ||
                    row.aliases.localizedCaseInsensitiveContains(term)
            }
            if found != excluded.contains(index) { continue }
            // Keep visiting later terms so pattern work limits still reach
            // matchingDestinations instead of returning a partial clean list.
            matched = false
        }
        return matched
    }
}

struct DocsQuickRow: Identifiable {
    var id: DocsQuickTarget { target }
    let target: DocsQuickTarget
    let title: String
    var path: String
    let kind: String
    var aliases = ""
    var root: UUID? {
        switch target {
        case .root(let id): return id
        case .page(let address): return address.noteID
        case .tag(let location): return location.note
        default: return nil
        }
    }

    func matches(_ query: String) -> Bool {
        DocsSearchQuery(query).matches(self)
    }
}

/// A slash marks a hierarchy boundary. Preserve each original occurrence as the target.
struct DocsTagBranch {
    struct Child: Identifiable {
        let id: String
        let name: String
        var count: Int
    }

    let matches: [DocsQuickRow]
    let children: [Child]

    init(_ name: String, rows: [DocsQuickRow], query: String, includeChildren: Bool) {
        let search = DocsSearchQuery(query)
        let parent = DocsTagToken.normalize(name)
        let prefix = parent + "/"
        let depth = parent.split(separator: "/").count
        var hits: [DocsQuickRow] = []
        var branches: [String: Child] = [:]
        for row in rows {
            guard case .tag(let location) = row.target,
                  location.key == parent || location.key.hasPrefix(prefix),
                  search.matches(row) else { continue }
            if location.key == parent {
                hits.append(row)
            } else {
                let path = row.title.dropFirst().split(separator: "/").prefix(depth + 1).joined(separator: "/")
                let key = DocsTagToken.normalize(path)
                branches[key, default: Child(id: key, name: path, count: 0)].count += 1
                if includeChildren { hits.append(row) }
            }
        }
        matches = hits
        children = branches.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Derived solely from active Docs. No global search rows, ink tags or writes.
struct DocsQuickIndex {
    var rows: [DocsQuickRow] = []
    var names = Set<String>()
    var skipped = 0

    static func richBody(_ note: VeritasDocument) -> NSAttributedString? {
        guard let data = note.richBodyRTFData,
              let rich = try? NSMutableAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                 documentAttributes: nil),
              DocsRule.plain(rich.string) == note.richBodyPlainText else { return nil }
        if rich.string != note.richBodyPlainText {
            for rule in DocsRule.allCases {
                rich.mutableString.replaceOccurrences(of: rule.token, with: "---", options: [],
                                                      range: NSRange(location: 0, length: rich.length))
            }
        }
        return rich
    }

    mutating func add(_ note: VeritasDocument, folder: String, rich: NSAttributedString? = nil) {
        guard note.layoutMode == .textDocument, note.deletedAt == nil else { return }
        let plain = note.richBodyPlainText
        let formatted = rich ?? (plain.contains("#") ? Self.richBody(note) : nil)
        let text = formatted?.string ?? plain
        let index = TextBlockIndex(text, saved: note.textBlocks)
        let saved = note.textBlocks == index.blocks
        let ns = text as NSString
        let root = note.title.isEmpty ? "Untitled" : note.title
        func title(_ row: Int) -> String {
            ns.substring(with: index.range(row)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func path(_ row: Int) -> String {
            let parents = DocsPageRoute.ancestors(of: row, in: index).compactMap { i in
                index.blocks[i].kind == .page ? title(i) : nil
            }
            return ([folder, root] + parents).joined(separator: " › ")
        }
        if saved {
            for i in index.blocks.indices where index.blocks[i].kind == .page {
                let block = index.blocks[i]
                let name = title(i)
                rows.append(.init(target: .page(.init(noteID: note.id, blockID: block.id)),
                                  title: name.isEmpty ? "Untitled Page" : name,
                                  path: path(i), kind: block.isCellPage == true ? "Cell page" : "Page"))
            }
        }
        guard text.contains("#") else { return }
        let tokens = DocsInlineTags.scan(text, index: index, rich: formatted)
        for token in tokens {
            names.insert(token.name)
            let location = DocsTagLocation(note: note.id, block: saved ? token.block : nil,
                                           legacyRow: saved ? nil : token.row, key: token.key, ordinal: token.ordinal,
                                           legacyLine: saved ? nil : ns.substring(with: index.range(token.row)))
            rows.append(.init(target: .tag(location), title: "#" + token.name, path: path(token.row),
                              kind: "Tag · ¶\(token.row + 1) · \(token.ordinal + 1)"))
        }
    }

    static func contentLocations(_ hits: [DocsContentSearch.Hit], folders: DocsFolders) -> [UUID: String] {
        let rows = hits.compactMap { hit -> DocsQuickRow? in
            guard let card = folders.byID[hit.id] else { return nil }
            return DocsQuickRow(target: .root(hit.id), title: hit.title.isEmpty ? "Untitled" : hit.title,
                                path: folders.path(card), kind: "Doc")
        }
        var labels = [UUID: String]()
        for row in distinguish(rows) {
            if let id = row.root { labels[id] = row.path }
        }
        return labels
    }

    static func distinguish(_ rows: [DocsQuickRow]) -> [DocsQuickRow] {
        let groups = Dictionary(grouping: rows.indices) { i in [rows[i].kind, rows[i].path, rows[i].title] }
        var result = rows
        for indices in groups.values where indices.count > 1 {
            var used = Set<String>()
            for i in indices {
                let id: UUID
                switch rows[i].target {
                case .root(let root), .folder(let root): id = root
                case .page(let page): id = page.blockID
                case .tag(let tag): id = tag.note
                case .view: continue
                }
                let short = String(id.uuidString.prefix(6))
                result[i].path += " / " + (used.insert(short).inserted ? short : id.uuidString)
            }
        }
        return result
    }

    static func destinations(_ folders: DocsFolders, today: TextNoteDay) -> [DocsQuickRow] {
        var list = folders.docs.map { note -> DocsQuickRow in
            var alias = ""
            if let day = note.dailyDate {
                alias = day.key
                if day == today { alias += " Today" }
                if day == today.adding(days: -1) { alias += " Yesterday" }
                if day == today.adding(days: 1) { alias += " Tomorrow" }
            }
            return .init(target: .root(note.id), title: note.title.isEmpty ? "Untitled" : note.title,
                         path: folders.path(note), kind: note.dailyDate == nil ? "Doc" : "Daily Note", aliases: alias)
        }
        for folder in folders.rows {
            if case .subject(let id) = folder.id {
                list.append(.init(target: .folder(id), title: folder.name, path: folder.path, kind: "Subject"))
            }
        }
        for view in DocsQuickView.allCases {
            let aliases: String
            switch view {
            case .home: aliases = "home sidebar tabs"
            case .starred: aliases = "favorites favourites"
            case .all: aliases = "all documents"
            case .closed: aliases = "reopen tabs"
            case .newTab: aliases = "choose document"
            default: aliases = ""
            }
            list.append(.init(target: .view(view), title: view.rawValue, path: "Docs", kind: "View", aliases: aliases))
        }
        return list
    }

    /// During a pane handoff the Doc can be mounted before its editor registers.
    /// Keep those IDs in the exclusion set so Retry never exposes older saved tags.
    static func mounted(_ live: [UUID: Self], panes: [UUID?], docs: [NoteCardSummary]) -> [UUID: Self] {
        var result = live
        let mounted = Set(panes.compactMap { $0 })
        for card in docs where card.isTextDocument && card.deletedAt == nil &&
            mounted.contains(card.id) && result[card.id] == nil {
            result[card.id] = Self(skipped: 1)
        }
        return result
    }

    static func build(cards: [NoteCardSummary], paths: [UUID: String], store: VeritasLibraryStore,
                      excluding live: Set<UUID>) async -> Self {
        let worker = Task.detached(priority: .userInitiated) {
            var index = Self()
            for card in cards where card.isTextDocument && card.deletedAt == nil && !live.contains(card.id) {
                if Task.isCancelled { break }
                autoreleasepool {
                    guard let note = try? store.loadDocument(id: card.id), note.id == card.id,
                          note.layoutMode == .textDocument, note.deletedAt == nil else {
                        index.skipped += 1
                        return
                    }
                    index.add(note, folder: paths[card.id] ?? "")
                }
            }
            return index
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }
}
