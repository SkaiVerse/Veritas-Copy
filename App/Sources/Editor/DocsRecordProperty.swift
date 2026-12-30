import SwiftUI
import UIKit
import DocumentModel

struct DocsRecordProperty: View {
    let field: CollectionField
    @Binding var draft: DocsRecordDraft
    let context: DocsRecordContext
    let labels: [CollectionRelation: CollectionLinkLabel]
    let follow: (TextBlockAddress) -> Void
    var cellMode = false

    @State private var editing = false
    @State private var incoming: CollectionLinkPath?
    @State private var incomingRows = [CollectionRecord]()
    @State private var configuring = false
    @State private var linked: DocsRecordBlock?
    @State private var query = ""
    @State private var matches = [DocsRecordBlock]()
    @State private var searching = false
    @State private var failures = 0
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduce
    @FocusState private var focused: Bool

    private var value: CollectionValue? { draft.record.values[field.id] }
    private var address: TextBlockAddress? {
        guard case let .url(raw) = value, let url = URL(string: raw) else { return nil }
        return TextBlockAddress(url: url)
    }

    var body: some View {
        if cellMode { popover } else { propertyRow }
    }

    @ViewBuilder private var propertyRow: some View {
        if let name = field.docsIncomingName {
            inbound(name)
        }
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            Button { configuring = true } label: {
                HStack {
                    Image(systemName: field.docsSymbol).frame(width: 20)
                    Text(field.name).multilineTextAlignment(.leading)
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("Edit field")
            .popover(isPresented: $configuring) {
                DocsFieldEditor(item: draft.page.item, field: field) { edit in
                    switch edit {
                    case .changeField(let updated): draft.update(updated)
                    case .deleteField(let id): draft.remove(id)
                    default: throw CollectionEditError.missing
                    }
                }.presentationCompactAdaptation(.popover)
            }
            HStack(spacing: 4) {
                Button { activate() } label: {
                    display.frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .padding(.horizontal, 6)
                        .background(Color.secondary.opacity(editing ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(field.name + ", " + (field.display(value) ?? "Empty"))
                .popover(isPresented: $editing) { popover }
                if let address, linked?.id == address, context.openBlock != nil {
                    Button { follow(address) } label: { arrow }.accessibilityLabel("Open linked block")
                } else if let url = external {
                    Link(destination: url) { arrow }.accessibilityLabel("Open \(field.name)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contextMenu {
                if value != nil || draft.numbers[field.id] != nil {
                    Button("Clear Value", systemImage: "xmark") { draft.clear(field.id) }
                }
                Button("Edit Field", systemImage: "slider.horizontal.3") { configuring = true }
            }
        }
        .buttonStyle(.plain)
        .animation(reduce ? nil : .easeOut(duration: 0.16), value: value)
        .task(id: address) {
            linked = nil
            if let address {
                let result = await DocsRecordBlock.resolve(address, store: context.store)
                if !Task.isCancelled { linked = result }
            }
        }
    }

    private func inbound(_ name: String) -> some View {
        HStack(alignment: .top) {
            Label(name, systemImage: "arrow.down.left").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading) {
                if incomingRows.isEmpty { Text("Empty").foregroundStyle(.tertiary) }
                ForEach(incomingRows) { row in
                    Button(row.relationTitle(in: draft.fields)) {
                        incoming = CollectionLinkPath(.init(collectionID: draft.page.item.id, recordID: row.id))
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .task(id: value) {
            let snapshot = draft, id = field.id
            let result = await Task.detached(priority: .userInitiated) { snapshot.incoming(id) }.value
            if !Task.isCancelled { incomingRows = result }
        }
        .sheet(isPresented: Binding(get: { incoming != nil }, set: { if !$0 { incoming = nil } })) {
            if let incoming { RelatedPage(store: context.store.collections, path: incoming) }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.up.right").foregroundStyle(.secondary).frame(width: 36, height: 40)
    }

    private var external: URL? {
        switch value {
        case .url(let raw):
            guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        case .text(let text) where !text.isEmpty && (field.docsFormat == .email || field.docsFormat == .phone):
            var components = URLComponents()
            components.scheme = field.docsFormat == .phone ? "tel" : "mailto"
            components.path = text
            return components.url
        default: return nil
        }
    }

    private func activate() {
        if field.kind == .checkbox {
            draft.record.values[field.id] = .checkbox(value != .checkbox(true))
        } else {
            query = ""
            editing = true
        }
    }

    private func selected(_ id: UUID) -> Bool {
        switch value {
        case .singleChoice(let choice): return id == choice
        case .multipleChoice(let choices): return choices.contains(id)
        default: return false
        }
    }

    @ViewBuilder private var display: some View {
        if field.kind == .checkbox {
            Image(systemName: value == .checkbox(true) ? "checkmark.square.fill" : "square")
        } else if let raw = draft.numbers[field.id] {
            Text(raw.isEmpty ? "Empty" : raw)
        } else if value == nil {
            Text("Empty").foregroundStyle(.tertiary)
        } else if address != nil {
            Text(linked?.title ?? "Missing block").foregroundStyle(.tint)
        } else if field.kind == .singleChoice || field.kind == .multipleChoice {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 65))], alignment: .leading) {
                ForEach(field.choices.filter { selected($0.id) }) { choice in
                    DocsChip.label(choice, fallback: field.choices.firstIndex(of: choice) ?? 0)
                }
            }
        } else if field.kind == .date, let day {
            Text(day.formatted(date: .abbreviated, time: .omitted))
        } else {
            Text(field.display(value) ?? "Empty").multilineTextAlignment(.leading).lineLimit(3)
        }
    }

    var relationField: CollectionRelationField {
        CollectionRelationField(field: field, store: context.store.collections, record: $draft.record, labels: labels)
    }

    private var popover: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch field.kind {
            case .checkbox:
                Toggle(field.name, isOn: Binding(get: { value == .checkbox(true) }, set: {
                    draft.record.values[field.id] = .checkbox($0)
                }))
            case .singleChoice, .multipleChoice: choices
            case .date: calendar
            case .relation:
                ScrollView {
                    VStack(alignment: .leading) {
                        relationField
                    }
                }.frame(height: 255)
            case .url where field.docsFormat == .block: blocks
            default:
                TextField("Set \(field.name)", text: input, axis: .vertical)
                    .focused($focused).lineLimit(1...6)
                    .keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onAppear { focused = true }
            }
            HStack {
                if value != nil || draft.numbers[field.id] != nil {
                    Button(field.kind == .date ? "Clear Date" : "Clear Value") { draft.clear(field.id); editing = false }
                }
                Spacer()
                if !cellMode { Button("Done") { editing = false }.keyboardShortcut(.defaultAction) }
            }.font(.callout)
        }.padding().frame(width: field.kind == .date ? 345 : 298)
            .buttonStyle(.borderless).presentationCompactAdaptation(.popover)
    }

    private var keyboard: UIKeyboardType {
        if field.docsFormat == .email { return .emailAddress }
        if field.docsFormat == .phone { return .phonePad }
        if field.kind == .url { return .URL }
        return field.kind == .number ? .numbersAndPunctuation : .default
    }

    private var input: Binding<String> {
        Binding(get: {
            if let raw = draft.numbers[field.id] { return raw }
            switch value {
            case .number(let n): return String(n)
            case .url(let text), .text(let text): return text
            default: return ""
            }
        }, set: { text in
            if field.kind == .number { draft.numbers[field.id] = text }
            else if field.kind == .url { draft.record.values[field.id] = text.isEmpty ? nil : .url(text) }
            else { draft.record.values[field.id] = .text(text) }
        })
    }

    private var choices: some View {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading) {
            TextField("Set \(field.name)", text: $query)
            Divider()
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(field.choices.filter { name.isEmpty || $0.name.localizedCaseInsensitiveContains(name) }) { choice in
                        Button {
                            draft.select(choice.id, in: field)
                            if field.kind == .singleChoice { editing = false }
                        } label: {
                            HStack {
                                if field.kind == .multipleChoice {
                                    Image(systemName: selected(choice.id) ? "checkmark.square.fill" : "square")
                                }
                                DocsChip.label(choice, fallback: field.choices.firstIndex(of: choice) ?? 0)
                                Spacer()
                                if selected(choice.id) { Image(systemName: "checkmark") }
                            }.frame(minHeight: 36).contentShape(Rectangle())
                        }
                    }
                    if !name.isEmpty && !field.choices.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                        Button("Add Option \(name)") {
                            var option = CollectionChoice(name: name)
                            option.docsColor = field.choices.count % DocsChip.colors.count
                            var updated = field
                            updated.choices.append(option)
                            draft.update(updated)
                            draft.select(option.id, in: updated)
                            query = ""
                            if field.kind == .singleChoice { editing = false }
                        }
                    }
                }
            }.frame(height: min(245, CGFloat(field.choices.count + 1) * 44))
        }
    }

    private var day: Date? {
        guard case let .date(y, m, d) = value else { return nil }
        return Calendar(identifier: .gregorian).date(from: .init(year: y, month: m, day: d))
    }

    private var calendar: some View {
        let cal = Calendar(identifier: .gregorian)
        let selection = Binding<Date>(get: { day ?? Date() }, set: { setDate($0) })
        return VStack {
            DatePicker(field.name, selection: selection, displayedComponents: .date)
                .datePickerStyle(.graphical).environment(\.calendar, cal)
            Button("Today") { setDate(Date()) }
        }
    }

    private func setDate(_ date: Date) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        if let year = parts.year, let month = parts.month, let day = parts.day {
            draft.record.values[field.id] = .date(year: year, month: month, day: day)
            editing = false
        }
    }

    private var blocks: some View {
        VStack(alignment: .leading) {
            TextField("Add Block Link", text: $query).focused($focused).onAppear { focused = true }
            if searching { ProgressView() }
            else if matches.isEmpty { Text("No link found").foregroundStyle(.secondary) }
            if failures > 0 { Text("Some Docs could not be read.").font(.caption) }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(matches) { match in
                        Button {
                            draft.record.values[field.id] = .url(match.id.url.absoluteString)
                            editing = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(match.title).lineLimit(2)
                                Text(match.note).font(.caption).foregroundStyle(.secondary)
                            }.frame(minHeight: 42)
                        }
                    }
                }
            }.frame(height: matches.isEmpty ? 0 : 180)
        }
        .task(id: query) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            matches = []
            failures = 0
            searching = !term.isEmpty
            guard !term.isEmpty else { return }
            let result = await TextNoteLibrary.scan(context.store, summaries: context.summaries) {
                DocsRecordBlock.matches($0, query: term)
            }
            guard !Task.isCancelled else { return }
            matches = Array(result.0.prefix(50))
            failures = result.1
            searching = false
        }
    }
}
