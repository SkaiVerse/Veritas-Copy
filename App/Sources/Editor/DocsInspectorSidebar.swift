import SwiftUI
import DocumentModel

/// Craft V08/V09/V11/V14/V35 1:1 tabbed Document Inspector Sidebar for modern Docs (`!classicToolbars`).
struct DocsInspectorSidebar: View {
    let document: VeritasDocument
    let snapshot: TextBlockSnapshot?
    let headings: [TextDocHeadingItem]
    let cellPages: [DocsCellPages.Entry]
    let palette: VeritasThemePalette
    let readOnly: Bool
    @Binding var activeTab: DocsInspectorTab
    @Binding var searchQuery: String
    @Binding var options: DocsFindOptions
    let page: UUID?
    let store: VeritasLibraryStore
    let libraryAvailable: Bool
    let librarySearch: () -> Void
    let backlinkSearch: () -> Void
    let activateMatch: (UUID, NSRange) -> Void
    let showTitle: () -> Void
    let openRecord: (UUID, DocsRecordDestination) -> Void
    @Binding var replaceQuery: String
    @Binding var activeSearchMatch: Int
    let searchMatchCount: Int
    let tablePatternProblem: String?
    let searchStep: (Int) -> Void
    let replaceCurrent: () -> Void
    let replaceAll: () -> Void
    let jumpToHeading: (DocsInspectorOutlineItem) -> Void
    let jumpToBlock: (UUID, Bool) -> Void
    var toggleTask: ((UUID) -> Void)? = nil
    var addTask: (() -> Void)? = nil
    let resolveAttachment: (DocsInspectorAttachmentItem) -> DocsInspectorAttachmentItem?
    let openLink: (URL) -> Void
    let openAudio: () -> Void
    let enableFocus: () -> Void
    let openPageInfo: () -> Void
    let close: () -> Void
    var activePath: [UUID] = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Binding var memory: DocsRailMemory
    @FocusState private var findFocused: Bool

    private var surfaceBG: Color {
        palette.sidebarBackground
    }

    private var outlineItems: [DocsInspectorOutlineItem] {
        DocsInspectorProjection.outline(snapshot: snapshot, headings: headings, cellPages: cellPages)
    }

    private var taskItems: [DocsInspectorTaskItem] {
        DocsInspectorProjection.tasks(document: document, snapshot: snapshot)
    }

    private var attachmentItems: [DocsInspectorAttachmentItem] {
        DocsInspectorProjection.attachments(document: document, snapshot: snapshot)
    }

    private var findResult: DocsInspectorProjection.FindResult {
        guard !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .init(hits: [], isTruncated: false, limit: memory.findBodyLimit)
        }
        return DocsInspectorProjection.findWithLimit(query: searchQuery, document: document,
                                                     snapshot: snapshot, attachments: attachmentItems,
                                                     limit: memory.findBodyLimit, options: options, page: page)
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sidebarHeader
            tabBar
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            Divider().opacity(0.25)

            Group {
                switch activeTab {
                case .contents: contentsTab
                case .tasks: tasksTab
                case .attachments: attachmentsTab
                case .find: findTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(surfaceBG)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 1)
        }
        .onChange(of: activeTab) { _, next in
            if next == .find { findFocused = true }
        }
        .onAppear {
            if activeTab == .find { findFocused = true }
        }
    }

    // MARK: - Header (V35 0:03)

    private var sidebarHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(0.10))
                .frame(width: 24, height: 30)
                .overlay(
                    Image(systemName: "doc.text")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(document.title.isEmpty ? "Untitled Document" : document.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Text(document.modifiedAt.formatted(.relative(presentation: .named)))
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Menu {
                if !readOnly {
                    Button("Enable Focus Mode", systemImage: "arrow.up.left.and.arrow.down.right", action: enableFocus)
                }
                Button("Page Info & Stats", systemImage: "info.circle", action: openPageInfo)
                Divider()
                Button("Hide Sidebar", systemImage: "sidebar.left", action: close)
            } label: {
                    Image(systemName: "chevron.down.circle")
                        .font(.body)
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sidebar options")

            Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Sidebar")
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    // MARK: - 4-Icon Segmented Pill Bar (V08 1:06, V11 0:16, V14 0:11)

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(DocsInspectorTab.allCases) { tab in
                let selected = activeTab == tab
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        activeTab = tab
                    }
                } label: {
                    Image(systemName: tab.systemImage)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                        .background(
                            selected
                                ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                                : .clear,
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05),
            in: Capsule()
        )
    }

    // MARK: - Table of Contents (V09 0:51)

    private var visibleOutlineItems: [DocsInspectorOutlineItem] {
        var result: [DocsInspectorOutlineItem] = []
        var hiddenDepth: Int? = nil
        for item in outlineItems {
            if let hd = hiddenDepth {
                if item.depth > hd { continue }
                hiddenDepth = nil
            }
            result.append(item)
            if (item.isPage || item.isToggle) && memory.foldedIDs.contains(item.id) {
                hiddenDepth = item.depth
            }
        }
        return result
    }

    private var contentsTab: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                sectionLabel("TABLE OF CONTENTS")
                if outlineItems.isEmpty {
                    emptyCopy("Headings and nested pages inside this document will appear here.")
                } else {
                    ForEach(visibleOutlineItems) { item in
                        outlineRow(item).id(item.id)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .scrollPosition(id: $memory.outlineRow)
    }

    private func outlineRow(_ item: DocsInspectorOutlineItem) -> some View {
        let isFolded = memory.foldedIDs.contains(item.id)
        let isActiveCurrent = activePath.last == item.id
        let isInActivePath = activePath.contains(item.id)
        return HStack(spacing: 4) {
            if item.isPage || item.isToggle {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        if !memory.foldedIDs.insert(item.id).inserted { memory.foldedIDs.remove(item.id) }
                    }
                } label: {
                    Image(systemName: isFolded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFolded ? "Expand \(item.title)" : "Collapse \(item.title)")
                .accessibilityValue(isFolded ? "Collapsed" : "Expanded")
            } else {
                Spacer().frame(width: 20)
            }
            Button {
                jumpToHeading(item)
            } label: {
                HStack(spacing: 6) {
                    if item.isPage {
                        Image(systemName: item.isCellPage ? "tablecells" : "doc.text")
                            .font(.caption)
                            .foregroundStyle(palette.accentBlue)
                    }
                    Text(item.title)
                        .font(.system(size: item.isPage || (item.level ?? 4) <= 2 ? 13 : 12.5,
                                      weight: isActiveCurrent || item.isPage || (item.level ?? 4) <= 2 ? .semibold : .regular))
                        .foregroundStyle(isActiveCurrent ? palette.accentBlue : palette.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isActiveCurrent ? palette.accentBlue.opacity(0.14) : (isInActivePath ? palette.accentBlue.opacity(0.06) : .clear),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActiveCurrent ? .isSelected : [])
        }
        .padding(.leading, CGFloat(2 + item.depth * 12))
        .padding(.trailing, 8)
    }

    // MARK: - Tasks (V11 0:16, 0:38; Phase 08 D03.3 Completed destination)

    private var tasksTab: some View {
        let openItems = taskItems.filter { !$0.isCompleted }
        let completedItems = taskItems.filter(\.isCompleted)
        let visibleItems = memory.showCompletedTasks ? completedItems : openItems
        let grouped = Dictionary(grouping: visibleItems, by: \.ancestorLabel)
        let keys = grouped.keys.sorted()
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionLabel("TASKS")
                    Spacer()
                    if !readOnly, let addTask {
                        Button(action: addTask) {
                            Image(systemName: "plus.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(palette.secondaryText)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add task")
                    }
                }
                Picker("Task list", selection: $memory.showCompletedTasks) {
                    Text("Open (\(openItems.count))").tag(false)
                    Text("Completed (\(completedItems.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 4)
                .padding(.bottom, 2)

                if visibleItems.isEmpty {
                    emptyCopy(memory.showCompletedTasks
                              ? "No completed tasks in this document yet."
                              : "No open tasks in this document.")
                } else {
                    ForEach(keys, id: \.self) { group in
                        Text(group)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                        Divider().opacity(0.25).padding(.horizontal, 8)
                        ForEach(grouped[group] ?? []) { task in
                            taskRow(task).id(task.id)
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .scrollPosition(id: $memory.taskRow)
    }

    private func taskRow(_ task: DocsInspectorTaskItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                if !readOnly, let toggleTask {
                    toggleTask(task.id)
                } else {
                    jumpToBlock(task.id, !readOnly)
                }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.square.fill" : "square")
                    .font(.subheadline)
                    .foregroundStyle(task.isCompleted ? palette.accentBlue : palette.secondaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted ? "Mark incomplete" : "Mark complete")
            .accessibilityValue(task.isCompleted ? "Completed" : "Open")
            .accessibilityHint(task.title)

            Button {
                jumpToBlock(task.id, false)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if task.priority == .high && !task.isCompleted {
                            Circle().fill(Color.orange).frame(width: 6, height: 6)
                        }
                        Text(task.title)
                            .font(.subheadline)
                            .strikethrough(task.isCompleted)
                            .foregroundStyle(task.isCompleted ? palette.secondaryText : palette.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    if task.scheduledLabel != nil || task.dueLabel != nil || task.hasReminder {
                        HStack(spacing: 6) {
                            if let scheduled = task.scheduledLabel {
                                Label(scheduled, systemImage: "calendar")
                                    .foregroundStyle(palette.secondaryText)
                            }
                            if let due = task.dueLabel {
                                Label(due, systemImage: "flag")
                                    .foregroundStyle(task.isOverdue ? Color.red : palette.accentBlue)
                            }
                            if task.hasReminder {
                                Image(systemName: "bell.fill")
                                    .foregroundStyle(Color.orange)
                            }
                        }
                        .font(.caption2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !readOnly {
                Button {
                    jumpToBlock(task.id, true)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Task details for \(task.title)")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    // MARK: - Attachments (V08 1:06)

    private var attachmentsTab: some View {
        let grouped = Dictionary(grouping: attachmentItems, by: \.kind)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                sectionLabel("ATTACHMENTS")
                if attachmentItems.isEmpty {
                    emptyCopy("Images, Links and Files added to this document will appear here.")
                } else {
                    ForEach(DocsInspectorAttachmentItem.Kind.allCases, id: \.self) { kind in
                        if let rows = grouped[kind], !rows.isEmpty {
                            Text(kind.rawValue.uppercased())
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.secondaryText)
                                .padding(.horizontal, 8)
                                .padding(.top, 4)
                            ForEach(rows) { item in
                                attachmentRow(item).id(item.id)
                            }
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .scrollPosition(id: $memory.attachmentRow)
    }

    private func activateAttachment(_ displayed: DocsInspectorAttachmentItem) {
        guard let item = resolveAttachment(displayed) else { return }
        if let url = item.url { openLink(url) }
        else if item.kind == .audio { openAudio() }
        else if let blockID = item.blockID { jumpToBlock(blockID, false) }
    }

    private func attachmentRow(_ item: DocsInspectorAttachmentItem) -> some View {
        Button { activateAttachment(item) } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: item.kind.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accentBlue)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.subheadline)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Find in Page (V14 0:11, 0:25, 0:42)

    private var findTab: some View {
        let result = findResult
        let grouped = Dictionary(grouping: result.hits, by: \.ancestorLabel)
        let keys = grouped.keys.sorted()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Find")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Menu {
                    Picker("Search mode", selection: $options.regularExpression) {
                        Text("Text").tag(false)
                        Text("Regular Expression").tag(true)
                    }
                    Divider()
                    Toggle("Match Case", isOn: $options.matchCase)
                    Toggle("Match Accents", isOn: $options.matchAccents)
                        .disabled(options.regularExpression)
                    Toggle("Whole Words", isOn: $options.wholeWords)
                    Divider()
                    Button("Search Backlinks", systemImage: "link", action: backlinkSearch)
                    Button("Library Quick Open", systemImage: "books.vertical", action: librarySearch)
                        .disabled(!libraryAvailable)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .foregroundStyle(options.regularExpression || options.matchCase || options.matchAccents || options.wholeWords
                                         ? palette.accentBlue : palette.secondaryText)
                }
                .accessibilityLabel("Match options, Backlinks and Library Quick Open")
                if !readOnly {
                    Button {
                        memory.showReplace.toggle()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(memory.showReplace ? palette.accentBlue : palette.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle Replace")
                    .accessibilityValue(memory.showReplace ? "Shown" : "Hidden")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            Picker("Find scope", selection: $options.pageOnly) {
                Text("This Page").tag(true)
                Text("Whole Doc").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .onChange(of: options) { _, _ in memory.findBodyLimit = DocsInspectorProjection.defaultBodyFindLimit }
            .onChange(of: searchQuery) { _, _ in memory.findBodyLimit = DocsInspectorProjection.defaultBodyFindLimit }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                TextField(options.pageOnly ? "Find on this page" : "Find in doc", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($findFocused)
                    .onKeyPress(.escape) {
                        findFocused = false
                        return .handled
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        replaceQuery = ""
                        activeSearchMatch = 0
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.horizontal, 12)

            if options.regularExpression, let tablePatternProblem, result.patternProblem == nil {
                Text("Table search stopped. " + tablePatternProblem)
                    .font(.caption).foregroundStyle(palette.secondaryText).padding(.horizontal, 12)
            }
            if result.incompleteSources {
                Text("Some titles, block sources or attachments exceeded the pattern limit. Switch to Text for a full search.")
                    .font(.caption).foregroundStyle(palette.secondaryText).padding(.horizontal, 12)
            }
            if options.regularExpression {
                Text(result.patternProblem ?? "Regular Expression · Matches accents · Try task-[0-9]+")
                    .font(.caption)
                    .foregroundStyle(result.patternProblem == nil ? palette.secondaryText : palette.accentBlue)
                    .padding(.horizontal, 12)
            }

            if memory.showReplace && !readOnly && result.patternProblem == nil && tablePatternProblem == nil {
                VStack(spacing: 6) {
                    if options.regularExpression {
                        Text("Replacement is literal. A protected source match cancels the whole edit.")
                            .font(.caption2).foregroundStyle(palette.secondaryText)
                    }
                    TextField("Replace with…", text: $replaceQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    HStack(spacing: 8) {
                        Button("Replace", action: replaceCurrent)
                            .font(.caption.weight(.semibold))
                            .disabled(searchMatchCount == 0)
                        Button("Replace All", action: replaceAll)
                            .font(.caption.weight(.semibold))
                            .disabled(searchMatchCount == 0)
                        Spacer()
                    }
                }
                .padding(.horizontal, 12)
            }

            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 6) {
                    Text(tablePatternProblem == nil ? "\(searchMatchCount) in body & tables" : "Combined results unavailable")
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                    Spacer()
                    Button { searchStep(-1) } label: {
                        Image(systemName: "arrow.up")
                            .font(.caption.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(searchMatchCount == 0)
                    .accessibilityLabel("Previous match")
                    Button { searchStep(1) } label: {
                        Image(systemName: "arrow.down")
                            .font(.caption.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(searchMatchCount == 0)
                    .accessibilityLabel("Next match")
                }
                .padding(.horizontal, 12)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        emptyCopy("Whole Doc includes child pages. Search text, code, math, attachments and records. Use the filter menu for backlinks or Library Quick Open.")
                    } else if result.patternProblem != nil {
                        emptyCopy("Edit the pattern or choose Text in match options.")
                    } else if result.hits.isEmpty {
                        emptyCopy(result.incompleteSources ? "No matches in the checked sources." : "No matching paragraphs or attachments.")
                    } else {
                        sectionLabel("BODY & ATTACHMENTS")
                        ForEach(keys, id: \.self) { group in
                            Text(group)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.secondaryText)
                                .padding(.horizontal, 8)
                                .padding(.top, 6)
                            ForEach(grouped[group] ?? []) { hit in
                                findRow(hit).id(hit.id)
                            }
                        }
                        if result.isTruncated {
                            HStack(spacing: 8) {
                                Text("Showing first \(result.limit) body matches.")
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                                Spacer()
                                Button("Show more") { memory.findBodyLimit += 250 }
                                    .font(.caption2.weight(.semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                        }
                    }
                    if result.patternProblem == nil, !document.collectionReferences.isEmpty, !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sectionLabel("COLLECTION RECORDS")
                            .padding(.top, 8)
                        DocsFindRecords(store: store, document: document, snapshot: snapshot, page: page,
                                        query: searchQuery, options: options, open: openRecord)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollPosition(id: $memory.findRow)
        }
    }

    private func highlighted(_ text: String) -> Text {
        Text(DocsInspectorProjection.highlighted(text, query: searchQuery, options: options, tint: palette.accentBlue))
    }

    private func findRow(_ hit: DocsInspectorFindHit) -> some View {
        Button {
            switch hit.source {
            case .text(let offset, let length):
                if hit.id == "doc-title" { showTitle() }
                else if let id = hit.blockID { activateMatch(id, NSRange(location: offset, length: length)) }
            case .attachment:
                // Inline URLs have no object UUID. Resolve the exact same row as Attachments.
                if let item = attachmentItems.first(where: { "att-" + $0.id == hit.id }) {
                    activateAttachment(item)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    highlighted(hit.title.isEmpty ? hit.snippet : hit.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if let occ = hit.occurrenceLabel {
                        Text(occ)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accentBlue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(palette.accentBlue.opacity(0.14), in: Capsule())
                    }
                }
                if !hit.snippet.isEmpty {
                    highlighted(hit.snippet).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
    }

    private func emptyCopy(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(palette.secondaryText)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
    }
}

/// Verified local Page Info & Document Stats sheet (replaces Craft's paywalled stats modal V08 1:56).
struct DocsPageInfoSheet: View {
    let title: String
    let stats: DocsDocumentStats
    let openBacklinks: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Document") {
                    LabeledContent("Title", value: title.isEmpty ? "Untitled Document" : title)
                    LabeledContent("Created", value: stats.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Modified", value: stats.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                }
                Section("Writing") {
                    LabeledContent("Words", value: "\(stats.words)")
                    LabeledContent("Characters", value: "\(stats.characters)")
                    LabeledContent("Reading Time", value: stats.readingMinutes == 0 ? "< 1 min" : "\(stats.readingMinutes) min")
                    LabeledContent("Blocks", value: "\(stats.blocks)")
                    LabeledContent("Nested Pages", value: "\(stats.pages)")
                }
                Section("Content") {
                    LabeledContent("Tasks", value: "\(stats.tasksCompleted) / \(stats.tasksTotal) done")
                    LabeledContent("Images", value: "\(stats.images)")
                    LabeledContent("Tables", value: "\(stats.tables)")
                    LabeledContent("Collections", value: "\(stats.collections)")
                    LabeledContent("Links", value: "\(stats.links)")
                    LabeledContent("Audio Recordings", value: "\(stats.audioTracks)")
                }
                if let openBacklinks {
                    Section {
                        Button("Show Block Backlinks", systemImage: "arrow.up.left") {
                            dismiss()
                            openBacklinks()
                        }
                    }
                }
            }
            .navigationTitle("Page Info & Stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
