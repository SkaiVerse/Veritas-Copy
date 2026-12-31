import SwiftUI
import UIKit
import DocumentModel

public struct TextBlockJump: Identifiable {
    public let id = UUID()
    let address: TextBlockAddress
    var editTask = false
    var highlightRange: NSRange? = nil
    var contentOccurrence: DocsContentSearch.Occurrence? = nil
}

/// One immutable presentation of the live TextKit content, scoped to the owning note.
struct TextBlockSnapshot: Identifiable {
    let id = UUID()
    let noteID: UUID
    let index: TextBlockIndex
    let rich: NSAttributedString
    let caret: Int
    let offset: Int
    let titles: [String]
    let levels: [Int?]

    init(noteID: UUID, index: TextBlockIndex, rich: NSAttributedString, caret: Int) {
        self.noteID = noteID
        self.index = index
        self.rich = NSAttributedString(attributedString: rich)
        offset = min(max(0, caret), rich.length)
        self.caret = index.index(at: caret)
        let string = rich.string as NSString
        let lines = index.blocks.indices.map {
            string.substring(with: index.range($0)).trimmingCharacters(in: .newlines)
                .replacingOccurrences(of: "\u{FFFC}", with: "———")
        }
        titles = lines
        levels = index.starts.enumerated().map { i, start in
            guard start < rich.length, !lines[i].isEmpty else { return nil }
            return Self.headingLevel(in: rich, range: index.range(i))
        }
    }

    // A soft separator is part of its block. Only strip the stored paragraph terminator.
    static func headingContent(_ range: NSRange, in text: NSString) -> NSRange {
        let start = min(range.location, text.length)
        var body = NSRange(location: start, length: min(range.length, text.length - start))
        while body.length > 0, [10, 13, 0x2029].contains(Int(text.character(at: NSMaxRange(body) - 1))) {
            body.length -= 1
        }
        return body
    }

    static func headingLevel(in rich: NSAttributedString, range: NSRange, fallback: UIFont? = nil) -> Int? {
        func level(_ font: UIFont?) -> Int? {
            guard let font, font.fontDescriptor.symbolicTraits.contains(.traitBold) else { return nil }
            switch TextDocBlockStyle.resolved(font) {
            case .heading1: return 1
            case .heading2: return 2
            case .heading3: return 3
            case .heading4: return 4
            default: return nil
            }
        }
        guard range.location != NSNotFound, NSMaxRange(range) <= rich.length else { return nil }
        let body = headingContent(range, in: rich.string as NSString)
        guard body.length > 0 else { return level(fallback) }
        var counts = [Int](repeating: 0, count: 5)
        rich.enumerateAttribute(.font, in: body) { value, run, _ in
            counts[level(value as? UIFont) ?? 0] += run.length
        }
        guard body.length - counts[0] > body.length / 2 else { return nil }
        return (1...4).max { counts[$0] < counts[$1] }
    }

    func label(at i: Int) -> String {
        let title = titles[i]
        guard let content = index.blocks[i].content else { return title.isEmpty ? "Empty paragraph" : title }
        let kind = content == .pageBreak ? "Page break" : content.title
        return title.isEmpty || title == kind ? kind : "\(title) · \(kind)"
    }

    func rows(page: Int?, folded: Set<UUID>) -> [Int] {
        var result = [Int]()
        let end = page.map { index.end(of: $0) } ?? index.blocks.count
        var i = page.map { $0 + 1 } ?? 0
        while i < end {
            let block = index.blocks[i]
            result.append(i)
            if block.kind == .page || (block.kind == .section && folded.contains(block.id)) {
                i = index.end(of: i)
            } else if folded.contains(block.id), let level = levels[i] {
                i += 1
                while i < end {
                    let next = index.blocks[i]
                    if next.depth < block.depth || (next.depth == block.depth &&
                        (next.kind != .paragraph || (levels[i] ?? Int.max) <= level)) { break }
                    i += 1
                }
            } else {
                i += 1
            }
        }
        return result
    }
}

struct TextBlockBrowser: View {
    let snapshot: TextBlockSnapshot
    let readOnly: Bool
    let canCopy: Bool
    let jump: (UUID) -> Void
    let copyLink: (UUID) throws -> Void
    let apply: (TextBlockPlan) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Int] = []
    @State private var visited: [Int: Int] = [:]
    @State private var folded: Set<UUID> = []
    @State private var start: Int?
    @State private var showingPrompt = false
    @State private var prompt = TextBlock.Kind.section
    @State private var newChild = false
    @State private var target = 0
    @State private var title = ""
    @State private var errorMessage: String?
    @State private var copied: UUID?

    var body: some View {
        NavigationStack(path: $path) {
            contents(nil)
                .navigationDestination(for: Int.self) { page in contents(page) }
        }
        .onChange(of: path) { _, _ in start = nil }
        .alert(newChild ? "New Child Page" : (prompt == .page ? "Group as Page" : "Group as Section"),
               isPresented: $showingPrompt) {
            TextField("Title", text: $title)
            Button("Create") {
                perform(target, newChild ? .childPage(title) : .wrap(prompt, title))
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Pages & Blocks", isPresented: Binding(get: { errorMessage != nil },
                                                     set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private func contents(_ page: Int?) -> some View {
        let rows = snapshot.rows(page: page, folded: folded)
        let base = page.map { snapshot.index.blocks[$0].depth + 1 } ?? 0
        return ScrollViewReader { proxy in
            List {
                if let page {
                    Button("Go to page title") { jump(snapshot.index.blocks[page].id) }
                }
                ForEach(rows, id: \.self) { i in
                    row(i, base: base)
                }
            }
            .onAppear {
                if let current = visited[page ?? -1] ?? rows.last(where: { $0 <= snapshot.caret }) {
                    proxy.scrollTo(current, anchor: .center)
                }
            }
        }
        .navigationTitle(page.map { snapshot.titles[$0].isEmpty ? "Page" : snapshot.titles[$0] } ?? "Pages & Blocks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .safeAreaInset(edge: .bottom) {
            if let start {
                Button("From paragraph \(start + 1) through the next action’s row · Cancel") { self.start = nil }
                    .font(.footnote).padding().frame(maxWidth: .infinity).background(.bar)
            }
        }
    }

    private func row(_ i: Int, base: Int) -> some View {
        let block = snapshot.index.blocks[i]
        let heading = block.kind != .paragraph || snapshot.levels[i] != nil
        let label = snapshot.label(at: i)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            if block.kind == .page {
                Image(systemName: "doc.text").foregroundStyle(.tint).accessibilityHidden(true)
            } else if heading {
                Button {
                    if !folded.insert(block.id).inserted { folded.remove(block.id) }
                } label: {
                    Image(systemName: folded.contains(block.id) ? "chevron.right" : "chevron.down")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(folded.contains(block.id) ? "Expand \(label)" : "Collapse \(label)")
            }
            Button {
                if block.kind == .page {
                    visited[path.last ?? -1] = i
                    path.append(i)
                } else { jump(block.id) }
            } label: {
                Text(label).font(heading ? .headline : .body).foregroundStyle(.primary)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityHint(block.kind == .page ? "Open child page" : "Go to paragraph")
            Menu {
                Button("Go to Text", systemImage: "arrow.up.right") { jump(block.id) }
                if canCopy {
                    Button("Copy Block Link", systemImage: "link") {
                        do { try copyLink(block.id); copied = block.id }
                        catch { errorMessage = error.localizedDescription }
                    }
                }
                if !readOnly { actions(i, block) }
            } label: {
                Image(systemName: copied == block.id ? "checkmark" : "ellipsis.circle")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Paragraph \(i + 1) actions")
        }
        .padding(.leading, CGFloat(min(block.depth - base, 6)) * 14)
        .buttonStyle(.borderless)
        .listRowBackground(start == i ? Color.accentColor.opacity(0.16) : Color.clear)
    }

    @ViewBuilder private func actions(_ i: Int, _ block: TextBlock) -> some View {
        Divider()
        Button("Select From Here", systemImage: "selection.pin.in.out") { start = i }
        Button("Move Up", systemImage: "arrow.up") { perform(i, .up) }
        Button("Move Down", systemImage: "arrow.down") { perform(i, .down) }
        Button("Duplicate", systemImage: "plus.square.on.square") { perform(i, .duplicate) }
        Button("Group as Section") { ask(i, .section) }
        Button("Group as Page") { ask(i, .page) }
        Button("Move Into Previous Page or Section") { perform(i, .indent) }
        if block.depth > 0 { Button("Move Out to Parent") { perform(i, .lift) } }
        if start == nil {
            Button(block.kind == .paragraph ? "New Page After" : "New Child Page") { ask(i, .page, child: true) }
            if block.kind != .paragraph { Button("Ungroup") { perform(i, .ungroup) } }
        }
    }

    private func ask(_ i: Int, _ kind: TextBlock.Kind, child: Bool = false) {
        target = i
        title = ""
        newChild = child
        prompt = kind
        showingPrompt = true
    }

    private func perform(_ i: Int, _ action: TextBlockPlan.Action) {
        let index = snapshot.index
        do {
            try apply(TextBlockPlan(index, first: index.blocks[start ?? i].id, through: index.blocks[i].id, action: action))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
