import SwiftUI
import UIKit
import DocumentModel

/// Pure helpers for Phase 8M.3 — Tasks, reminders, and Daily Notes inside modern Docs (`!classicToolbars`).
enum DocsTaskMutation {
    struct RelativeDayHeader: Equatable, Sendable {
        let prefix: String?
        let remainder: String
        let pillDate: String
    }

    /// Formats a civil `TextNoteDay` for Craft's Daily Note header (V49 0:25, V50 0:05).
    static func formatRelativeDayHeader(
        _ day: TextNoteDay,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> RelativeDayHeader {
        let zone = calendar.timeZone
        let date = day.date(in: zone) ?? now
        let today = TextNoteDay(now, zone: zone)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today.date(in: zone) ?? now).map { TextNoteDay($0, zone: zone) }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today.date(in: zone) ?? now).map { TextNoteDay($0, zone: zone) }

        let dayFmt = DateFormatter()
        dayFmt.calendar = calendar
        dayFmt.timeZone = zone
        dayFmt.dateFormat = "EEE, d MMM"

        let pillFmt = DateFormatter()
        pillFmt.calendar = calendar
        pillFmt.timeZone = zone
        pillFmt.dateFormat = "d MMM yyyy"

        let prefix: String?
        if day == today { prefix = "Today" }
        else if day == tomorrow { prefix = "Tomorrow" }
        else if day == yesterday { prefix = "Yesterday" }
        else { prefix = nil }

        let remainder = prefix == nil ? dayFmt.string(from: date) : ", " + dayFmt.string(from: date)
        return RelativeDayHeader(prefix: prefix, remainder: remainder, pillDate: pillFmt.string(from: date))
    }

    /// Returns a contiguous list of civil dates around `anchor` for quick Move-to-Daily-Note selection (V32 0:55).
    static func civilDateWindow(around anchor: Date = Date(), pastDays: Int = 2, futureDays: Int = 10,
                                calendar: Calendar = .current) -> [TextNoteDay] {
        let zone = calendar.timeZone
        let base = TextNoteDay(anchor, zone: zone).date(in: zone) ?? anchor
        var result: [TextNoteDay] = []
        for offset in (-pastDays)...futureDays {
            if let d = calendar.date(byAdding: .day, value: offset, to: base) {
                result.append(TextNoteDay(d, zone: zone))
            }
        }
        return result
    }

    /// Toggles the completion marker (`○ ` <-> `☑ `) of the block identified by `blockID` in one structured edit.
    @MainActor
    static func toggleTaskCompletion(
        blockID: UUID,
        in note: VeritasDocument,
        snapshot: TextBlockSnapshot
    ) throws -> VeritasDocument {
        guard snapshot.noteID == note.id, note.deletedAt == nil, note.layoutMode == .textDocument,
              note.textBlocks == nil || note.textBlocks == snapshot.index.blocks,
              let row = snapshot.index.blocks.firstIndex(where: { $0.id == blockID }) else {
            throw TextBlockError.stale
        }
        guard let marker = TextBlockTask.checklist(snapshot.titles[row]) else {
            throw TextBlockError.invalidSelection
        }
        let rowSnap = TextBlockSnapshot(
            noteID: snapshot.noteID,
            index: snapshot.index,
            rich: snapshot.rich,
            caret: snapshot.index.starts[row]
        )
        var draft = TextTaskDraft(rowSnap, recognizeLegacy: true)
        draft.completed = !marker.completed
        return try draft.applying(to: note, snapshot: rowSnap, remove: false)
    }

    /// Appends a new real `○ <title>` task block with optional metadata in one mutation.
    /// When `parentPageID` resolves to a `.page` block, inserts at the end of that page's subtree
    /// with `depth = parent.depth + 1` instead of silently appending at depth 0 of Root (8P.7 / R13 / A04).
    @MainActor
    static func appendTask(
        title: String,
        details: TextBlockTask,
        to note: VeritasDocument,
        snapshot: TextBlockSnapshot,
        parentPageID: UUID? = nil
    ) throws -> (note: VeritasDocument, blockID: UUID) {
        try DocsCapture(kind: .task, text: title, details: details)
            .append(to: note, snapshot: snapshot, page: parentPageID)
    }

    /// Removes a single task/paragraph block from the source note while preserving anchors and block identity integrity.
    @MainActor
    static func extractBlock(
        blockID: UUID,
        from note: VeritasDocument,
        snapshot: TextBlockSnapshot
    ) throws -> (sourceAfterRemoval: VeritasDocument, plainTitle: String, taskDetails: TextBlockTask, completed: Bool, richContent: NSAttributedString) {
        guard snapshot.noteID == note.id, note.deletedAt == nil, note.layoutMode == .textDocument,
              note.textBlocks == nil || note.textBlocks == snapshot.index.blocks,
              let row = snapshot.index.blocks.firstIndex(where: { $0.id == blockID }) else {
            throw TextBlockError.stale
        }
        let block = snapshot.index.blocks[row]
        guard block.content == nil, block.kind == .paragraph else {
            throw TextBlockError.invalidSelection
        }
        func owns(_ offset: Int?) -> Bool {
            guard let offset else { return false }
            return snapshot.index.index(at: max(0, min(snapshot.index.length, offset))) == row
        }
        guard note.docsFiles?.contains(where: { $0.blockID == blockID }) != true,
              note.docsSketches?.contains(where: { $0.blockID == blockID }) != true,
              note.docsLinkCards?.contains(where: { $0.blockID == blockID }) != true,
              !note.images.contains(where: { $0.isAnchored && owns($0.anchorCharIndex) }),
              !note.tables.contains(where: { $0.isAnchored && owns($0.anchorCharIndex) }),
              !note.collectionReferences.contains(where: { owns($0.position(in: note).textIndex) })
        else { throw DocsPlanningError.attachedMove }
        let rawLine = snapshot.titles[row]
        let completed = TextBlockTask.checklist(rawLine)?.completed ?? false
        let plainTitle = DocsInspectorProjection.stripTaskPrefix(rawLine)
        let details = block.task ?? .init()

        let rich = NSMutableAttributedString(attributedString: snapshot.rich)
        let range = snapshot.index.range(row)
        guard range.location != NSNotFound, NSMaxRange(range) <= rich.length else {
            throw TextBlockError.stale
        }
        // 8O.6 / G12: Preserve original attributed runs (bold/italic/colors/links) for move destination.
        let extractedRich = rich.attributedSubstring(from: range)

        // TextBlockIndex ranges already include their trailing separator.
        // Only a final paragraph needs the preceding separator removed.
        var deleteRange = range
        if row == snapshot.index.blocks.count - 1, row > 0 {
            let ns = rich.string as NSString
            let previous = range.location - 1
            let width = previous > 0 && ns.character(at: previous) == 10 &&
                ns.character(at: previous - 1) == 13 ? 2 : 1
            deleteRange = NSRange(location: range.location - width, length: range.length + width)
        }
        rich.deleteCharacters(in: deleteRange)

        var blocks = snapshot.index.blocks
        var updated = note
        if blocks.count > 1 {
            blocks.remove(at: row)
        } else {
            blocks = [TextBlock(kind: .paragraph, depth: 0)]
        }
        updated.textBlocks = blocks

        func shift(_ n: Int) -> Int {
            CollectionPlacement.shiftedTextIndex(n, replacing: deleteRange, withLength: 0)
        }
        for (j, image) in note.images.enumerated() where image.isAnchored {
            updated.images[j].anchorCharIndex = image.anchorCharIndex.map(shift)
        }
        for (j, table) in note.tables.enumerated() where table.isAnchored {
            updated.tables[j].anchorCharIndex = table.anchorCharIndex.map(shift)
        }
        updated.updateCollectionTextOffsets(Dictionary(uniqueKeysWithValues: note.collectionReferences.map {
            ($0.id, shift($0.position(in: note).textIndex))
        }))
        guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else {
            throw TextBlockError.cannotSave
        }
        updated = try TextBlockRTF.saving(rich, into: updated)
        return (updated, plainTitle, details, completed, extractedRich)
    }

    enum MovePlacement { case first, last, inbox }

    /// Keep ordinary moves at the end. A task filed from Inbox starts its destination Doc.
    @MainActor
    static func appendingMovedItem(
        title: String,
        taskDetails: TextBlockTask?,
        completed: Bool,
        isTask: Bool,
        richContent: NSAttributedString? = nil,
        moving: TextBlock? = nil,
        placement: MovePlacement = .last,
        to destination: VeritasDocument
    ) throws -> VeritasDocument {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.rangeOfCharacter(from: .newlines) == nil else {
            throw TextBlockError.invalidSelection
        }
        var updated = destination
        let snapshot = try DocsCapture.snapshot(destination)
        let existingBlocks = snapshot.index.blocks
        if let event = moving?.taskCompletion, existingBlocks.contains(where: { $0.taskCompletion?.id == event.id }) {
            throw DocsPlanningError.inspectMove
        }
        // Removing the last Inbox task leaves an indexed empty paragraph. Reuse that slot
        // without consuming a user-authored empty paragraph or a document anchor.
        let emptyInbox = placement == .inbox && existingBlocks.count == 1 &&
            existingBlocks[0].kind == .paragraph && existingBlocks[0].content == nil &&
            existingBlocks[0].task == nil && existingBlocks[0].taskCompletion == nil &&
            destination.docsFiles?.isEmpty != false && destination.docsLinkCards?.isEmpty != false &&
            destination.docsSketches?.isEmpty != false
        let reusePlaceholder = destination.richBodyPlainText.isEmpty &&
            (destination.textBlocks?.isEmpty != false || emptyInbox) &&
            !destination.images.contains(where: { $0.isAnchored }) && !destination.tables.contains(where: { $0.isAnchored }) &&
            destination.collectionReferences.isEmpty
        let prepend = placement == .first && !reusePlaceholder
        let rich = NSMutableAttributedString()
        if !prepend { rich.append(snapshot.rich) }
        if !reusePlaceholder && !prepend {
            rich.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 15.5)]))
        }
        if let richContent, richContent.length > 0 {
            let trimmedRich = NSMutableAttributedString(attributedString: richContent)
            while trimmedRich.length > 0,
                  [10, 13, 0x2029].contains(Int((trimmedRich.string as NSString).character(at: trimmedRich.length - 1))) {
                trimmedRich.deleteCharacters(in: NSRange(location: trimmedRich.length - 1, length: 1))
            }
            if trimmedRich.length > 0 {
                rich.append(trimmedRich)
            } else {
                let marker = isTask ? (completed ? "☑ " : "○ ") : ""
                var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
                if isTask && completed { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                rich.append(NSAttributedString(string: marker + cleaned, attributes: attrs))
            }
        } else {
            let marker = isTask ? (completed ? "☑ " : "○ ") : ""
            var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
            if isTask && completed {
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            rich.append(NSAttributedString(string: marker + cleaned, attributes: attrs))
        }

        var nextBlocks = existingBlocks
        var newBlock = moving?.movedToDocumentRoot() ?? TextBlock(kind: .paragraph, depth: 0)
        guard newBlock.kind == .paragraph, newBlock.content == nil else { throw TextBlockError.invalidSelection }
        guard !existingBlocks.contains(where: { $0.id == newBlock.id }) else { throw DocsPlanningError.inspectMove }
        newBlock.task = (isTask && taskDetails != nil && taskDetails != TextBlockTask()) ? taskDetails : nil
        if reusePlaceholder {
            nextBlocks = [newBlock]
        } else if prepend {
            rich.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 15.5)]))
            let length = rich.length
            rich.append(snapshot.rich)
            nextBlocks.insert(newBlock, at: 0)
            func shifted(_ n: Int) -> Int {
                CollectionPlacement.shiftedTextIndex(n, replacing: NSRange(location: 0, length: 0), withLength: length)
            }
            for (i, image) in destination.images.enumerated() where image.isAnchored {
                updated.images[i].anchorCharIndex = image.anchorCharIndex.map(shifted)
            }
            for (i, table) in destination.tables.enumerated() where table.isAnchored {
                updated.tables[i].anchorCharIndex = table.anchorCharIndex.map(shifted)
            }
            updated.updateCollectionTextOffsets(Dictionary(uniqueKeysWithValues: destination.collectionReferences.map {
                ($0.id, shifted($0.position(in: destination).textIndex))
            }))
        } else {
            nextBlocks.append(newBlock)
        }
        guard TextBlockIndex(rich.string, saved: nextBlocks).blocks == nextBlocks else { throw TextBlockError.cannotSave }
        updated.textBlocks = nextBlocks
        updated.modifiedAt = Date()
        return try TextBlockRTF.saving(rich, into: updated)
    }
}

// MARK: - Craft V49/V50 Daily Note Header Pill

struct DocsDailyNoteHeaderBar: View {
    let day: TextNoteDay
    let summaries: [NoteCardSummary]
    let palette: VeritasThemePalette
    let openDay: (TextNoteDay, NoteCardSummary?) -> Void
    let openPicker: () -> Void

    private var index: DailyNoteIndex { DailyNoteIndex(summaries) }
    private func onlyNote(on date: TextNoteDay) -> NoteCardSummary? {
        guard let matches = index.entries[date], matches.count == 1 else { return nil }
        return matches[0]
    }

    private var header: DocsTaskMutation.RelativeDayHeader {
        DocsTaskMutation.formatRelativeDayHeader(day)
    }

    var body: some View {
        let prev = index.previous(day)
        let next = index.next(day)
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 0) {
                if let prefix = header.prefix {
                    Text(prefix)
                        .foregroundStyle(palette.accentBlue)
                }
                Text(header.remainder)
                    .foregroundStyle(palette.primaryText)
            }
            .font(.headline.weight(.semibold))
            .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 0) {
                Button {
                    if let prev {
                        openDay(prev, onlyNote(on: prev))
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(prev == nil ? palette.secondaryText.opacity(0.4) : palette.primaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(prev == nil)
                .accessibilityLabel("Previous daily note")

                Menu {
                    if let prevCivil = day.adding(days: -1) {
                        Button("Previous Day (\(prevCivil.key))", systemImage: "chevron.left") {
                            openDay(prevCivil, onlyNote(on: prevCivil))
                        }
                    }
                    if let nextCivil = day.adding(days: 1) {
                        Button("Next Day (\(nextCivil.key))", systemImage: "chevron.right") {
                            openDay(nextCivil, onlyNote(on: nextCivil))
                        }
                    }
                    let today = TextNoteDay(Date())
                    if day != today {
                        Button("Today (\(today.key))", systemImage: "calendar") {
                            openDay(today, onlyNote(on: today))
                        }
                    }
                    Divider()
                    Button("Open Date Picker…", systemImage: "calendar.badge.clock", action: openPicker)
                } label: {
                    Text(header.pillDate)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Daily note date options for \(day.key)")

                Button {
                    if let next {
                        openDay(next, onlyNote(on: next))
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(next == nil ? palette.secondaryText.opacity(0.4) : palette.primaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(next == nil)
                .accessibilityLabel("Next daily note")
            }
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
        }
        .padding(.bottom, 6)
    }
}

/// Mounted editor views have no Library mutation callback. Never open the
/// managed owner as a Doc or write around a live pane.
struct InboxTaskPreview: View {
    let row: TextTaskRow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(row.title, systemImage: row.completed ? "checkmark.square" : "square")
                    if let date = row.details.scheduled { LabeledContent("Scheduled", value: date.formatted(date: .abbreviated, time: .omitted)) }
                    if let date = row.details.due { LabeledContent("Deadline", value: date.formatted(date: .abbreviated, time: .shortened)) }
                    if let date = row.details.reminder { LabeledContent("Reminder", value: date.formatted(date: .abbreviated, time: .shortened)) }
                } footer: {
                    Text("Open Tasks from the Library to edit this Inbox task.")
                }
            }
            .navigationTitle(DocsStrings.label("Inbox"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(DocsStrings.label("Done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Other owners remain navigation targets. Only the existing local card edits this Doc.
struct DocsDailyLinkedTasks: View {
    let day: TextNoteDay
    let owner: UUID
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let mounted: [NoteCardSummary]
    let snapshots: @MainActor () -> [UUID: VeritasDocument]
    let reveal: @MainActor (TextTaskRow) throws -> Void
    @State private var scan = DocsTaskScan()
    @State private var inboxPreview: TextTaskRow?
    @State private var refresh = 0
    @State private var loading = true
    @State private var failure: String?
    @State private var unavailable = 0
    @State private var planned = [DocsPlannedTask]()
    @State private var earlier = [DocsPlannedTask]()
    @State private var done = [DocsPlannedTask]()

    private struct Revision: Equatable {
        let day: TextNoteDay
        let owner: UUID
        let cards: [NoteCardSummary]
        let mounted: [NoteCardSummary]
        let refresh: Int
    }

    private var revision: Revision {
        Revision(day: day, owner: owner, cards: summaries.filter { $0.id != owner && $0.isTextDocument },
                 mounted: mounted.filter { $0.id != owner && $0.isTextDocument }, refresh: refresh)
    }

    var body: some View {
        let request = revision
        return VStack(alignment: .leading, spacing: 6) {
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
            if !loading && (scan.failed + unavailable > 0 || failure != nil) {
                Button("Some tasks unavailable · Retry") { scan = DocsTaskScan(); refresh += 1 }
                    .font(.footnote)
            }
            if !loading {
                if !planned.isEmpty { group("From other documents", items: planned) }
                if !earlier.isEmpty { group("Earlier unfinished tasks", items: earlier) }
                if !done.isEmpty { group("Completed in other documents", items: done) }
            }
        }
        .task(id: request) { await reload(request) }
        .sheet(item: $inboxPreview) { InboxTaskPreview(row: $0) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refresh += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            scan = DocsTaskScan()
            refresh += 1
        }
    }

    private func group(_ title: String, items: [DocsPlannedTask]) -> some View {
        DisclosureGroup {
            ForEach(items) { item in
                Button {
                    if item.row.noteID == scan.inboxID { inboxPreview = item.row; return }
                    do { try reveal(item.row) }
                    catch { failure = error.localizedDescription }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.row.title).strikethrough(item.row.completed).lineLimit(2)
                            Text(item.row.origin + " · " + item.badges.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: item.row.noteID == scan.inboxID ? "tray" : "arrow.up.right.square")
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(item.row.noteID == scan.inboxID ? "Preview Inbox task" : "Show in Document")
            }
        } label: {
            Text("\(title) (\(items.count))").font(.subheadline.weight(.semibold))
        }
    }

    @MainActor private func reload(_ request: Revision) async {
        loading = true
        failure = nil
        let live = request.mounted.isEmpty ? [:] : snapshots()
        var cards = NoteCardSummary.latestByID(request.cards)
        var missing = 0
        for card in request.mounted where cards[card.id]?.deletedAt == nil {
            guard let source = live[card.id] else {
                cards.removeValue(forKey: card.id)
                missing += 1
                continue
            }
            cards[card.id] = NoteCardSummary(from: source)
        }
        do {
            let result = try await DocsTaskScan.read(Array(cards.values), store: store, previous: scan, live: live)
            guard !Task.isCancelled else { return }
            scan = result
            unavailable = missing
            let rows = result.rows.filter { $0.noteID != owner }
            planned = DocsPlannedTask.ordered(on: day, rows: rows)
            earlier = DocsPlannedTask.carried(to: day, rows: rows)
            done = DocsPlannedTask.completed(on: day, rows: rows)
        } catch {
            guard !Task.isCancelled else { return }
            scan = DocsTaskScan()
            planned = []
            earlier = []
            done = []
            failure = error.localizedDescription
        }
        loading = false
    }
}

// MARK: - Craft V50 Inline Daily Tasks Summary Card

struct DocsDailyTasksCard: View {
    let tasks: [DocsInspectorTaskItem]
    let palette: VeritasThemePalette
    let readOnly: Bool
    let addTask: () -> Void
    let toggleTask: (UUID) -> Void
    let revealTask: (UUID) -> Void
    let editTask: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showCompleted = false

    private var openTasks: [DocsInspectorTaskItem] { tasks.filter { !$0.isCompleted } }
    private var completedTasks: [DocsInspectorTaskItem] { tasks.filter(\.isCompleted) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(DocsStrings.label("Tasks"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                if !openTasks.isEmpty {
                    Text("\(openTasks.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                Spacer()
                if !readOnly {
                    Button(action: addTask) {
                        Image(systemName: "plus.circle.fill")
                            .font(.body)
                            .foregroundStyle(palette.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add task to daily note")
                }
            }

            if !openTasks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(openTasks) { item in
                        compactTaskRow(item)
                    }
                }
            }

            if !tasks.isEmpty || !completedTasks.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { showCompleted.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("\(completedTasks.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.primaryText)
                            .monospacedDigit()
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Text("Completed Tasks")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Image(systemName: showCompleted ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(.vertical, 3)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showCompleted ? "Expanded" : "Collapsed")

                if showCompleted {
                    if completedTasks.isEmpty {
                        Text("No completed tasks in this daily note yet.")
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                            .padding(.vertical, 2)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(completedTasks) { item in
                                compactTaskRow(item)
                            }
                        }
                    }
                }
            }

            if openTasks.isEmpty && completedTasks.isEmpty {
                Text(readOnly ? "No tasks in this daily note." : "Tap + to add a task with schedule, deadline, or reminder.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 0.75)
        )
        .padding(.bottom, 10)
    }

    private func compactTaskRow(_ item: DocsInspectorTaskItem) -> some View {
        HStack(spacing: 8) {
            Button {
                if !readOnly { toggleTask(item.id) } else { revealTask(item.id) }
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square")
                    .font(.subheadline)
                    .foregroundStyle(item.isCompleted ? palette.accentBlue : palette.secondaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isCompleted ? "Mark incomplete" : "Mark complete")
            .accessibilityValue(item.isCompleted ? "Completed" : "Open")
            .accessibilityHint(item.title)

            Button { revealTask(item.id) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.subheadline)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? palette.secondaryText : palette.primaryText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if item.scheduledLabel != nil || item.dueLabel != nil || item.hasReminder {
                        HStack(spacing: 8) {
                            if let sched = item.scheduledLabel {
                                Label(sched, systemImage: "calendar")
                                    .foregroundStyle(palette.secondaryText)
                            }
                            if let due = item.dueLabel {
                                Label(due, systemImage: "flag")
                                    .foregroundStyle(item.isOverdue ? .red : palette.accentBlue)
                            }
                            if item.hasReminder {
                                Image(systemName: "bell.fill")
                                    .foregroundStyle(palette.accentBlue)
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
                Button { editTask(item.id) } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Task details for \(item.title)")
            }
        }
    }
}

/// Date changes stay local until a shortcut or the explicit Set action is chosen.
struct DocsTaskTimingPicker: View {
    typealias Field = DocsTaskTiming.Field
    @Environment(\.calendar) private var calendar
    let details: TextBlockTask
    let commit: (TextBlockTask) throws -> Void
    @State private var field = Field.schedule
    @State private var initialDate = Date()
    @State private var selected: Date?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    private var current: Date? {
        switch field {
        case .schedule: return details.scheduled
        case .deadline: return details.due
        case .reminder: return details.reminder
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Change date", selection: $field) {
                    ForEach(Field.allCases, id: \.rawValue) { item in Text(item.rawValue).tag(item) }
                }
                .pickerStyle(.segmented)
                .onChange(of: field) { _, _ in selected = nil; failure = nil }
                if let failure { Text(failure).foregroundStyle(.red).font(.footnote) }
                if let current {
                    Text(current.formatted(date: .abbreviated, time: field == .schedule ? .omitted : .shortened))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if field == .reminder {
                    shortcuts([("In 10 min", 10), ("In 1 hour", 60), ("In 3 hours", 180)])
                } else {
                    shortcuts([("Today", 0), ("Tomorrow", 1), ("Next Week", 7)])
                }
                DatePicker(field.rawValue, selection: Binding(
                    get: { selected ?? current ?? (field == .reminder ? initialDate.addingTimeInterval(3600) : initialDate) },
                    set: { selected = $0 }
                ), displayedComponents: field == .reminder ? [.date, .hourAndMinute] : [.date])
                .datePickerStyle(.graphical)
                .labelsHidden()
                HStack {
                    Button("Clear", role: .destructive) { save(nil) }.disabled(current == nil)
                    Spacer()
                    Button(DocsStrings.label("Cancel")) { dismiss() }
                    Button("Set") {
                        if selected == nil, current != nil { dismiss(); return }
                        choose(selected ?? current ?? (field == .reminder ? initialDate.addingTimeInterval(3600) : initialDate))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .frame(idealWidth: 380, idealHeight: field == .reminder ? 580 : 520)
        .buttonStyle(.borderless)
    }

    private func shortcuts(_ items: [(String, Int)]) -> some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(items.indices, id: \.self) { index in
                    Button(items[index].0) {
                        let now = Date()
                        let offset = items[index].1
                        if field == .reminder {
                            choose(Calendar.current.date(byAdding: .minute, value: offset, to: now))
                        } else if offset == 7 {
                            choose(DocsTaskTiming.nextWeek(from: now, calendar: calendar))
                        } else {
                            choose(Calendar.current.date(byAdding: .day, value: offset, to: now))
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func choose(_ date: Date?) {
        guard let date, let value = DocsTaskTiming.date(date, for: field, calendar: calendar) else {
            failure = "This date is unavailable."
            return
        }
        save(value)
    }

    private func save(_ date: Date?) {
        do {
            let next = DocsTaskTiming.assigning(date, to: field, in: details)
            if next != details { try commit(next) }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

// MARK: - Craft V49 Task Details Sheet (Modern Docs)

struct DocsTaskDetailsSheet: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var alerts = TextTaskAlerts.shared
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let ancestorPath: String
    let canMoveToDaily: Bool
    let canConvertToText: Bool
    let moveToDaily: (() -> Void)?
    let commit: (TextTaskDraft, Bool) throws -> Void

    @State private var draft: TextTaskDraft
    @State private var titleText: String
    @State private var dismissAlertBanner = false
    @State private var failure: String?

    init(
        snapshot: TextBlockSnapshot,
        store: VeritasLibraryStore,
        summaries: [NoteCardSummary],
        ancestorPath: String,
        canMoveToDaily: Bool,
        moveToDaily: (() -> Void)?,
        canConvertToText: Bool = true,
        commit: @escaping (TextTaskDraft, Bool) throws -> Void
    ) {
        let initial = TextTaskDraft(snapshot, recognizeLegacy: true)
        _draft = State(initialValue: initial)
        _titleText = State(initialValue: initial.title)
        self.store = store
        self.summaries = summaries
        self.ancestorPath = ancestorPath
        self.canMoveToDaily = canMoveToDaily
        self.canConvertToText = canConvertToText
        self.moveToDaily = moveToDaily
        self.commit = commit
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Button {
                            draft.completed.toggle()
                        } label: {
                            Image(systemName: draft.completed ? "checkmark.square.fill" : "square")
                                .font(.title3)
                                .foregroundStyle(draft.completed ? Color.accentColor : Color.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(draft.completed ? "Completed" : "Not completed")

                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Task title", text: $titleText, axis: .vertical)
                                .font(.headline)
                                .lineLimit(1...4)
                            Label("Owner: \(ancestorPath)", systemImage: "folder")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker(DocsStrings.label("Priority"), selection: $draft.details.priority) {
                        ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Dates & Alerts") {
                    dateRow(title: "Schedule", icon: "calendar", tint: .secondary,
                            field: .schedule, value: $draft.details.scheduled)
                    dateRow(title: "Deadline", icon: "flag", tint: .accentColor,
                            field: .deadline, value: $draft.details.due)
                    dateRow(title: "Remind Me", icon: "bell", tint: .orange,
                            field: .reminder, value: $draft.details.reminder)

                    if draft.details.reminder != nil && !alerts.enabled && !dismissAlertBanner {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "bell.badge")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Device alerts are off")
                                        .font(.caption.weight(.semibold))
                                    Text("Device alerts are optional and off. Enable local alerts to receive notifications when supported by iPadOS or LiveContainer.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    dismissAlertBanner = true
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Dismiss alert notice")
                            }
                            Button("Enable Local Alerts") {
                                Task { await alerts.setEnabled(true, store: store, summaries: summaries) }
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(alerts.asking)
                            if !alerts.status.isEmpty {
                                Text(alerts.status)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if canMoveToDaily, let moveToDaily {
                    Section {
                        Button("Move to Daily Note…", systemImage: "calendar.badge.plus") {
                            dismiss()
                            moveToDaily()
                        }
                    }
                }

                if draft.existing && canConvertToText {
                    Section {
                        Button("Convert to Text", role: .destructive) { save(remove: true) }
                    }
                }

                if let failure {
                    Section {
                        Text(failure).foregroundStyle(.red).font(.caption)
                    }
                }
            }
            .navigationTitle(draft.existing ? "Task Details" : "New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(remove: false) } }
            }
        }
    }

    @ViewBuilder
    private func dateRow(
        title: String,
        icon: String,
        tint: Color,
        field: DocsTaskTiming.Field,
        value: Binding<Date?>
    ) -> some View {
        let components: DatePickerComponents = field == .reminder ? [.date, .hourAndMinute] : .date
        HStack {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            Spacer()
            if value.wrappedValue != nil {
                Button("Clear") { value.wrappedValue = nil }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
            } else {
                Button("Set") {
                    value.wrappedValue = DocsTaskTiming.initialDate(for: field, calendar: calendar)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
            }
        }
        if let current = value.wrappedValue {
            DatePicker(
                title,
                selection: Binding(get: { value.wrappedValue ?? current }, set: { picked in
                    if let resolved = DocsTaskTiming.date(picked, for: field, calendar: calendar) {
                        value.wrappedValue = resolved
                    }
                }),
                displayedComponents: components
            )
            .labelsHidden()
            .accessibilityLabel(title)
        }
    }

    private func save(remove: Bool) {
        let cleaned = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remove && cleaned.isEmpty {
            failure = "Enter a task title."
            return
        }
        var next = draft
        if draft.title.isEmpty {
            next.newTitle = cleaned
        } else if cleaned != draft.title {
            next.editedTitle = cleaned
        }
        do { try commit(next, remove) }
        catch { failure = error.localizedDescription }
    }
}

// MARK: - Craft V49 Quick Task Composer (Modern Docs)

struct DocsTaskDestinationSearch: View {
    let destinations: [DocsTaskGroup]
    @Binding var owner: DocsTaskGroup?
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = destinations.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.day?.key.contains(query) == true
        }
        let duplicates = Dictionary(grouping: destinations, by: \.title)
        List(matches) { group in
            Button {
                owner = group
                dismiss()
            } label: {
                HStack {
                    Label(group.title, systemImage: group.icon)
                    Spacer()
                    if let day = group.day { Text(day.key).foregroundStyle(.secondary) }
                    if (duplicates[group.title]?.count ?? 0) > 1 {
                        Text(String(group.id.uuidString.prefix(6))).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if owner?.id == group.id { Image(systemName: "checkmark") }
                }
            }
        }
        .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, prompt: "Document or daily date")
        .navigationTitle("Save in")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DocsQuickTaskComposer: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var title = ""
    @State private var details = TextBlockTask()
    @State private var useAlternate = false
    @State private var failure: String?
    var destinationLabel: String? = nil
    var alternateDestinationLabel: String? = nil
    var commitWithTarget: ((String, TextBlockTask, Bool) throws -> Void)? = nil
    let destinations: [DocsTaskGroup]
    @Binding var owner: DocsTaskGroup?
    let createAndOpen: ((String, TextBlockTask) throws -> Void)?
    let commit: (String, TextBlockTask) throws -> Void

    init(
        destinationLabel: String? = nil,
        alternateDestinationLabel: String? = nil,
        commitWithTarget: ((String, TextBlockTask, Bool) throws -> Void)? = nil,
        destinations: [DocsTaskGroup] = [],
        owner: Binding<DocsTaskGroup?> = .constant(nil),
        createAndOpen: ((String, TextBlockTask) throws -> Void)? = nil,
        commit: @escaping (String, TextBlockTask) throws -> Void
    ) {
        self.destinationLabel = destinationLabel
        self.alternateDestinationLabel = alternateDestinationLabel
        self.commitWithTarget = commitWithTarget
        self.destinations = destinations
        self._owner = owner
        self.createAndOpen = createAndOpen
        self.commit = commit
    }

    var body: some View {
        NavigationStack {
            Form {
                if createAndOpen != nil {
                    Section("Destination") {
                        NavigationLink {
                            DocsTaskDestinationSearch(destinations: destinations, owner: $owner)
                        } label: {
                            if let owner {
                                Label(owner.title, systemImage: owner.icon)
                                if let day = owner.day { Text(day.key).foregroundStyle(.secondary) }
                            } else {
                                Label("Choose a document", systemImage: "folder")
                            }
                        }
                    }
                } else if let destinationLabel {
                    Section("Destination") {
                        if let alternateDestinationLabel {
                            Picker("Save In", selection: $useAlternate) {
                                Text(destinationLabel).tag(false)
                                Text(alternateDestinationLabel).tag(true)
                            }
                            .pickerStyle(.segmented)
                        } else {
                            Label(destinationLabel, systemImage: "folder")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "square")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        TextField("What needs to be done?", text: $title, axis: .vertical)
                            .focused($titleFocused)
                            .lineLimit(1...3)
                    }
                    Picker(DocsStrings.label("Priority"), selection: $details.priority) {
                        ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Optional Dates") {
                    quickDate(.schedule, icon: "calendar", value: $details.scheduled)
                    quickDate(.deadline, icon: "flag", value: $details.due)
                    quickDate(.reminder, icon: "bell", value: $details.reminder)
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .navigationTitle(DocsStrings.label("Add Task"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if let createAndOpen {
                        Button("Create & Open") {
                            do {
                                try createAndOpen(title, details)
                                dismiss()
                            } catch {
                                failure = error.localizedDescription
                            }
                        }
                        .disabled(owner == nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Button(createAndOpen == nil ? "Add" : "Create") {
                        do {
                            if let commitWithTarget {
                                try commitWithTarget(title, details, useAlternate)
                            } else {
                                try commit(title, details)
                            }
                            dismiss()
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                    .disabled((createAndOpen != nil && owner == nil) || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { titleFocused = true }
        }
    }

    @ViewBuilder
    private func quickDate(_ field: DocsTaskTiming.Field, icon: String, value: Binding<Date?>) -> some View {
        let label = field.rawValue
        let components: DatePickerComponents = field == .reminder ? [.date, .hourAndMinute] : .date
        Toggle(isOn: Binding(
            get: { value.wrappedValue != nil },
            set: { value.wrappedValue = $0 ? DocsTaskTiming.initialDate(for: field, calendar: calendar) : nil }
        )) {
            Label(label, systemImage: icon)
        }
        if let date = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { value.wrappedValue ?? date }, set: { picked in
                    if let resolved = DocsTaskTiming.date(picked, for: field, calendar: calendar) {
                        value.wrappedValue = resolved
                    }
                }),
                       displayedComponents: components)
                .labelsHidden()
                .accessibilityLabel(label)
        }
    }
}

// MARK: - Craft V32 Move to Daily Note Sheet

struct DocsMoveToDailyNoteSheet: View {
    let summaries: [NoteCardSummary]
    let currentDay: TextNoteDay?
    let itemTitle: String
    let store: VeritasLibraryStore
    let move: (TextNoteDay, UUID?, VeritasDocument?) throws -> Void
    @Environment(\.docsFolderSource) private var folderSource
    @AppStorage(DocsDailyPlan.preference) private var template = ""
    @State private var resolving: TextNoteDay?
    @State private var pending: TextNoteDay?
    @State private var blank = false

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var pickedDate = Date()
    @State private var failure: String?

    private var index: DailyNoteIndex { DailyNoteIndex(summaries) }

    private var candidates: [TextNoteDay] {
        let base = DocsTaskMutation.civilDateWindow(around: Date(), pastDays: 3, futureDays: 14)
        let merged = Array(Set(base + index.days)).sorted()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return merged }
        return merged.filter { day in
            let header = DocsTaskMutation.formatRelativeDayHeader(day)
            let label = ((header.prefix ?? "") + header.remainder + " " + header.pillDate + " " + day.key).lowercased()
            return label.contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.right.doc")
                            .foregroundStyle(.secondary)
                        Text(itemTitle.isEmpty ? "Selected block" : itemTitle)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                    }
                } header: {
                    Text("Moving")
                }

                Section("Dates") {
                    ForEach(candidates, id: \.self) { day in
                        let header = DocsTaskMutation.formatRelativeDayHeader(day)
                        let exists = index.entries[day] != nil
                        Button {
                            performMove(day)
                        } label: {
                            HStack {
                                Image(systemName: exists ? "calendar.badge.checkmark" : "calendar")
                                    .foregroundStyle(exists ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((header.prefix ?? "") + header.remainder)
                                        .foregroundStyle(.primary)
                                        .font(.subheadline)
                                    Text(header.pillDate + (exists ? " • Existing note" : " • New daily note"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if day == currentDay {
                                    Text("Current")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(day == currentDay)
                    }
                }

                if !template.isEmpty {
                    Toggle("Use blank for a new Daily Note", isOn: $blank)
                }
                Section("Other Date") {
                    DatePicker("Choose date", selection: $pickedDate, displayedComponents: .date)
                    Button("Move to Selected Date") {
                        performMove(TextNoteDay(pickedDate))
                    }
                    .disabled(TextNoteDay(pickedDate) == currentDay)
                }

                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .searchable(text: $query, prompt: "Search daily notes…")
            .navigationTitle("Move to Daily Note")
            .disabled(pending != nil)
            .confirmationDialog("Choose Daily Note", isPresented: Binding(
                get: { resolving != nil }, set: { if !$0 { resolving = nil } }), presenting: resolving) { day in
                ForEach(index.entries[day] ?? []) { card in
                    Button(DocsDailyPlan.label(card, folders: DocsFolders(folderSource, notes: summaries))) {
                        commit(day, id: card.id, source: nil)
                    }
                }
                Button(DocsStrings.label("Cancel"), role: .cancel) {}
            }
            .task(id: pending) {
                guard let day = pending else { return }
                defer { pending = nil }
                do {
                    let source = try await DocsDailyPlan.template(blank ? "" : template, store: store)
                    try Task.checkCancellation()
                    commit(day, id: nil, source: source)
                } catch { failure = error.localizedDescription }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(DocsStrings.label("Cancel")) { dismiss() } }
            }
        }
    }

    private func performMove(_ day: TextNoteDay) {
        let matches = index.entries[day] ?? []
        if matches.count > 1 { resolving = day }
        else if matches.isEmpty { pending = day }
        else { commit(day, id: matches[0].id, source: nil) }
    }

    private func commit(_ day: TextNoteDay, id: UUID?, source: VeritasDocument?) {
        do {
            try move(day, id, source)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

/// Pure presentation helpers shared by standalone and embedded Daily Notes views.
struct DocsDailyNotesPresentation {
    static func showsDismissButton(embedded: Bool) -> Bool { !embedded }

    static func previewExcerpt(_ preview: DocsDailyPreview?) -> String? {
        guard let raw = preview?.excerpt.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    static func noteRowTitle(_ card: NoteCardSummary, day: TextNoteDay, duplicateCount: Int, folders: DocsFolders) -> String {
        if duplicateCount > 1 {
            return DocsDailyPlan.label(card, folders: folders)
        }
        let trimmed = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Daily Note · \(day.key)" : card.title
    }
}

/// Reusable Daily Notes library destination (embedded detail or standalone sheet).
/// Browsing dates never creates a note; only explicit create buttons persist one.
struct DocsDailyNotesDestination: View {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let subject: UUID?
    let paper: PaperThemeColor
    let narrow: Bool
    let canCreate: Bool
    var embedded: Bool = false
    var exportOwners: (@MainActor () throws -> DocsDailyExport.Owners)? = nil
    let open: (VeritasDocument, Bool) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.docsFolderSource) private var source
    @AppStorage(DocsDailyPlan.preference) private var defaultTemplate = ""
    @SceneStorage("docs.daily.return") private var returnDayData = Data()
    @State private var day: TextNoteDay
    @State private var didRestore = false
    @State private var scan = DocsTaskScan()
    @State private var templates: [NoteCardSummary]?
    @State private var skippedTemplates = 0
    @State private var choosing = false
    @State private var showingExport = false
    @State private var request: Request?
    @State private var failure: String?

    private enum Request: Equatable {
        case existing(UUID), blank, preferred(String), preset(TextTemplatePreset), custom(UUID)
    }

    init(
        store: VeritasLibraryStore,
        summaries: [NoteCardSummary],
        subject: UUID?,
        paper: PaperThemeColor,
        narrow: Bool,
        current: TextNoteDay?,
        canCreate: Bool,
        embedded: Bool = false,
        exportOwners: (@MainActor () throws -> DocsDailyExport.Owners)? = nil,
        open: @escaping (VeritasDocument, Bool) throws -> Void
    ) {
        self.store = store
        self.summaries = summaries
        self.subject = subject
        self.paper = paper
        self.narrow = narrow
        self.canCreate = canCreate
        self.embedded = embedded
        self.exportOwners = exportOwners
        self.open = open
        _day = State(initialValue: current ?? TextNoteDay(Date()))
    }

    private var dailyCards: [NoteCardSummary] {
        summaries.filter { $0.dailyDate != nil && $0.deletedAt == nil }
    }

    var body: some View {
        Group {
            if embedded { destinationContent }
            else { NavigationStack { destinationContent } }
        }
    }

    private var destinationContent: some View {
        let index = DailyNoteIndex(summaries)
        let folders = DocsFolders(source, notes: summaries)
        let matches = index.entries[day] ?? []
        return List {
            Section {
                DatePicker(
                    "Date",
                    selection: Binding(get: { day.date() ?? Date() }, set: { day = TextNoteDay($0) }),
                    displayedComponents: .date
                )
                HStack {
                    Button("Previous", systemImage: "chevron.left") {
                        if let previous = index.previous(day) { day = previous }
                    }
                    .disabled(index.previous(day) == nil)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Previous daily note")
                    Spacer()
                    Button("Today") { day = TextNoteDay(Date()) }
                        .frame(minWidth: 44, minHeight: 44)
                    Spacer()
                    Button("Next", systemImage: "chevron.right") {
                        if let next = index.next(day) { day = next }
                    }
                    .disabled(index.next(day) == nil)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Next daily note")
                }
                .buttonStyle(.borderless)
            }

            Section(day.key) {
                if !matches.isEmpty {
                    if matches.count > 1 {
                        Text("Multiple notes for this day. Choose one.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches) { card in
                        dailyNoteRow(card, date: day, duplicateCount: matches.count, folders: folders)
                    }
                } else if canCreate {
                    if !defaultTemplate.isEmpty {
                        Button("Create with Default Template", systemImage: "doc.badge.plus") {
                            request = .preferred(defaultTemplate)
                        }
                        .frame(minHeight: 44)
                    }
                    Button("Create Blank Note", systemImage: "plus") { request = .blank }
                        .frame(minHeight: 44)
                    DisclosureGroup("Create from Template", isExpanded: $choosing) {
                        ForEach(TextTemplatePreset.allCases, id: \.rawValue) { preset in
                            Button(preset.rawValue) { request = .preset(preset) }
                                .frame(minHeight: 44)
                        }
                        if let templates {
                            ForEach(templates) { card in
                                Button(card.title) { request = .custom(card.id) }
                                    .frame(minHeight: 44)
                            }
                            if skippedTemplates > 0 {
                                Text("Some templates could not be read.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            ProgressView()
                        }
                    }
                } else {
                    Text("No daily note. Leave Reading to create one.")
                        .foregroundStyle(.secondary)
                }
            }

            if canCreate {
                DocsDailyDefaults(templates: templates)
                if templates == nil {
                    Button("Load Saved Templates") { choosing = true }
                        .frame(minHeight: 44)
                }
            }

            if let failure {
                Section { Text(failure).foregroundStyle(.red).font(.caption) }
            }

            if !index.days.isEmpty {
                Section("All Daily Notes") {
                    ForEach(index.days.reversed(), id: \.self) { date in
                        let dayMatches = index.entries[date] ?? []
                        ForEach(dayMatches) { card in
                            dailyNoteRow(card, date: date, duplicateCount: dayMatches.count, folders: folders, showDate: true)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(request != nil)
        .overlay { if request != nil { ProgressView() } }
        .navigationTitle(DocsStrings.label("Daily Notes"))
        .navigationBarTitleDisplayMode(embedded ? .large : .inline)
        .toolbar {
            if DocsDailyNotesPresentation.showsDismissButton(embedded: embedded) {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Export Daily Notes…", systemImage: "square.and.arrow.up") {
                    showingExport = true
                }
                .accessibilityLabel("Export Daily Notes")
            }
        }
        .sheet(isPresented: $showingExport) {
            DocsDailyExportSheet(store: store, cards: summaries, day: day.date() ?? Date()) {
                if let exportOwners { return try exportOwners() }
                return DocsDailyExport.Owners(mounted: []) { _ in throw DocsDailyExport.Failure.changed }
            }
        }
        .onAppear { restoreDay() }
        .onChange(of: day) { _, next in
            failure = nil
            returnDayData = (try? JSONEncoder().encode(next)) ?? Data()
        }
        .task(id: dailyCards) { await loadPreviews() }
        .task(id: choosing) {
            guard choosing, templates == nil else { return }
            let result = await TextNoteLibrary.scan(store, summaries: summaries) { doc -> [NoteCardSummary] in
                doc.isContentTemplate == true ? [NoteCardSummary(from: doc)] : []
            }
            guard !Task.isCancelled else { return }
            templates = result.0.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            skippedTemplates = result.1
        }
        .task(id: request) {
            guard let request else { return }
            defer { self.request = nil }
            do { try await resolve(request, date: day) }
            catch is CancellationError {}
            catch { failure = error.localizedDescription }
        }
    }

    private func dailyNoteRow(
        _ card: NoteCardSummary,
        date: TextNoteDay,
        duplicateCount: Int,
        folders: DocsFolders,
        showDate: Bool = false
    ) -> some View {
        let excerpt = DocsDailyNotesPresentation.previewExcerpt(scan.entries[card.id]?.preview)
        let title = DocsDailyNotesPresentation.noteRowTitle(card, day: date, duplicateCount: duplicateCount, folders: folders)
        return Button {
            day = date
            request = .existing(card.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.text")
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    if showDate {
                        Text(date.key).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    if let excerpt {
                        Text(excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    } else if duplicateCount <= 1 && showDate {
                        Text(DocsDailyPlan.label(card, folders: folders))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if date == day { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    private func restoreDay() {
        guard !didRestore else { return }
        didRestore = true
        guard !returnDayData.isEmpty,
              let saved = try? JSONDecoder().decode(TextNoteDay.self, from: returnDayData) else { return }
        day = saved
    }

    @MainActor
    private func loadPreviews() async {
        let cards = dailyCards
        guard !cards.isEmpty else { scan = DocsTaskScan(); return }
        do {
            let next = try await DocsTaskScan.read(cards, store: store, previous: scan)
            guard !Task.isCancelled else { return }
            scan = next
        } catch {}
    }

    @MainActor
    private func resolve(_ action: Request, date: TextNoteDay) async throws {
        let note: VeritasDocument
        let creating: Bool
        if case .existing(let id) = action {
            creating = false
            note = try await DailyNoteWorkflow.load(id, day: date, store: store)
        } else {
            guard canCreate else { throw TextBlockError.stale }
            creating = true
            let source: VeritasDocument?
            switch action {
            case .blank: source = nil
            case .preferred(let key): source = try await DocsDailyPlan.template(key, store: store)
            case .preset(let preset): source = preset.document
            case .custom(let id): source = try await TextNoteLibrary.template(id, store: store)
            case .existing: throw TextBlockError.stale
            }
            try Task.checkCancellation()
            note = try DailyNoteWorkflow.make(day: date, subject: subject, paper: paper, narrow: narrow, template: source)
        }
        try Task.checkCancellation()
        guard request == action, day == date else { throw TextBlockError.stale }
        guard DailyNoteIndex(summaries).accepts(note, creating: creating) else { throw DocsPlanningError.changed }
        returnDayData = (try? JSONEncoder().encode(date)) ?? Data()
        try open(note, creating)
        if !embedded { dismiss() }
    }
}
