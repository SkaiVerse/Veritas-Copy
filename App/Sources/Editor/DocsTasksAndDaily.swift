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
        let line = snapshot.titles[row]
        guard let isDone = TextBlockTask.completion(line) else {
            // Support legacy `☐ ` / `- [ ] ` markers gracefully by normalizing to Veritas native markers.
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let normalizedDone: Bool
            if trimmed.hasPrefix("☐ ") || trimmed.hasPrefix("- [ ] ") {
                normalizedDone = false
            } else if trimmed.hasPrefix("✓ ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                normalizedDone = true
            } else {
                throw TextBlockError.invalidSelection
            }
            let cleaned = DocsInspectorProjection.stripTaskPrefix(trimmed)
            let rowSnap = TextBlockSnapshot(
                noteID: snapshot.noteID,
                index: snapshot.index,
                rich: snapshot.rich,
                caret: snapshot.index.starts[row]
            )
            var draft = TextTaskDraft(rowSnap)
            draft.completed = !normalizedDone
            draft.editedTitle = cleaned
            return try draft.applying(to: note, snapshot: rowSnap, remove: false)
        }
        let rowSnap = TextBlockSnapshot(
            noteID: snapshot.noteID,
            index: snapshot.index,
            rich: snapshot.rich,
            caret: snapshot.index.starts[row]
        )
        var draft = TextTaskDraft(rowSnap)
        draft.completed = !isDone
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
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.rangeOfCharacter(from: .newlines) == nil else {
            throw TextBlockError.invalidSelection
        }
        guard snapshot.noteID == note.id, note.deletedAt == nil, note.layoutMode == .textDocument,
              note.textBlocks == nil || note.textBlocks == snapshot.index.blocks else {
            throw TextBlockError.stale
        }
        var updated = note
        var blocks = snapshot.index.blocks
        let rich = NSMutableAttributedString(attributedString: snapshot.rich)

        let existingText = rich.string
        let baseAttrs: [NSAttributedString.Key: Any] = {
            if rich.length > 0 {
                let source = rich.attributes(at: rich.length - 1, effectiveRange: nil)
                var out: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
                for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle] {
                    if let val = source[key] { out[key] = val }
                }
                return out
            }
            return [.font: UIFont.systemFont(ofSize: 15.5)]
        }()

        // Child-page scoped insertion: keeps task owned by the active subpage and shifts downstream anchors.
        if let parentPageID,
           let parentRow = blocks.firstIndex(where: { $0.id == parentPageID && $0.kind == .page }) {
            let endRow = snapshot.index.end(of: parentRow)
            let targetDepth = blocks[parentRow].depth + 1
            var newBlock = TextBlock(kind: .paragraph, depth: targetDepth)
            newBlock.task = details == TextBlockTask() ? nil : details

            let insertOffset: Int
            let insertString: String
            if endRow < blocks.count {
                insertOffset = snapshot.index.starts[endRow]
                insertString = "○ " + cleaned + "\n"
            } else {
                insertOffset = rich.length
                let needsLeadingNewline = !existingText.isEmpty && !existingText.hasSuffix("\n")
                insertString = (needsLeadingNewline ? "\n" : "") + "○ " + cleaned
            }
            rich.insert(NSAttributedString(string: insertString, attributes: baseAttrs), at: insertOffset)
            blocks.insert(newBlock, at: endRow)

            let delta = insertString.utf16.count
            let replaced = NSRange(location: insertOffset, length: 0)
            func shift(_ n: Int) -> Int {
                CollectionPlacement.shiftedTextIndex(n, replacing: replaced, withLength: delta)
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
            updated.textBlocks = blocks
            guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else {
                throw TextBlockError.cannotSave
            }
            updated = try TextBlockRTF.saving(rich, into: updated)
            return (updated, newBlock.id)
        }

        let needsLeadingNewline = !existingText.isEmpty && !existingText.hasSuffix("\n")
        let prefix = needsLeadingNewline ? "\n" : ""
        let lineString = prefix + "○ " + cleaned
        rich.append(NSAttributedString(string: lineString, attributes: baseAttrs))

        var newBlock = TextBlock(kind: .paragraph, depth: 0)
        newBlock.task = details == TextBlockTask() ? nil : details
        if existingText.isEmpty {
            blocks = [newBlock]
        } else {
            blocks.append(newBlock)
        }
        updated.textBlocks = blocks
        guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else {
            throw TextBlockError.cannotSave
        }
        updated = try TextBlockRTF.saving(rich, into: updated)
        return (updated, newBlock.id)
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
        let rawLine = snapshot.titles[row]
        let completed = TextBlockTask.completion(rawLine) ?? false
        let plainTitle = DocsInspectorProjection.stripTaskPrefix(rawLine)
        let details = block.task ?? .init()

        let rich = NSMutableAttributedString(attributedString: snapshot.rich)
        let range = snapshot.index.range(row)
        guard range.location != NSNotFound, NSMaxRange(range) <= rich.length else {
            throw TextBlockError.stale
        }
        // 8O.6 / G12: Preserve original attributed runs (bold/italic/colors/links) for move destination.
        let extractedRich = rich.attributedSubstring(from: range)

        // Include trailing newline if present, otherwise leading newline if not the first block.
        var deleteRange = range
        let ns = rich.string as NSString
        if NSMaxRange(range) < ns.length && ns.character(at: NSMaxRange(range)) == 0x0A {
            deleteRange.length += 1
        } else if range.location > 0 && ns.character(at: range.location - 1) == 0x0A {
            deleteRange.location -= 1
            deleteRange.length += 1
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

    /// Appends a rich paragraph or task line directly to a destination Daily Note (saved independently on disk).
    @MainActor
    static func appendingMovedItem(
        title: String,
        taskDetails: TextBlockTask?,
        completed: Bool,
        isTask: Bool,
        richContent: NSAttributedString? = nil,
        to destination: VeritasDocument
    ) throws -> VeritasDocument {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.rangeOfCharacter(from: .newlines) == nil else {
            throw TextBlockError.invalidSelection
        }
        var updated = destination
        let existingPlain = destination.richBodyPlainText
        let existingBlocks = TextBlockIndex(existingPlain, saved: destination.textBlocks).blocks
        let rich = NSMutableAttributedString()
        if let rtf = destination.richBodyRTFData,
           let decoded = try? NSAttributedString(
               data: rtf,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ) {
            rich.append(decoded)
        } else if !existingPlain.isEmpty {
            rich.append(NSAttributedString(string: existingPlain, attributes: [.font: UIFont.systemFont(ofSize: 15.5)]))
        }
        let needsNewline = !rich.string.isEmpty && !rich.string.hasSuffix("\n")
        if needsNewline {
            rich.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: 15.5)]))
        }
        if let richContent, richContent.length > 0 {
            let trimmedRich = NSMutableAttributedString(attributedString: richContent)
            while trimmedRich.string.hasSuffix("\n") {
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
        var newBlock = TextBlock(kind: .paragraph, depth: 0)
        newBlock.task = (isTask && taskDetails != nil && taskDetails != TextBlockTask()) ? taskDetails : nil
        if existingPlain.isEmpty {
            nextBlocks = [newBlock]
        } else {
            nextBlocks.append(newBlock)
        }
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
                        openDay(prev, index.entries[prev]?.first)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(prev == nil ? palette.secondaryText.opacity(0.4) : palette.primaryText)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(prev == nil)
                .accessibilityLabel("Previous daily note")

                Menu {
                    if let prevCivil = day.adding(days: -1) {
                        Button("Previous Day (\(prevCivil.key))", systemImage: "chevron.left") {
                            openDay(prevCivil, index.entries[prevCivil]?.first)
                        }
                    }
                    if let nextCivil = day.adding(days: 1) {
                        Button("Next Day (\(nextCivil.key))", systemImage: "chevron.right") {
                            openDay(nextCivil, index.entries[nextCivil]?.first)
                        }
                    }
                    let today = TextNoteDay(Date())
                    if day != today {
                        Button("Today (\(today.key))", systemImage: "calendar") {
                            openDay(today, index.entries[today]?.first)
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
                        .frame(height: 30)
                }
                .accessibilityLabel("Daily note date options for \(day.key)")

                Button {
                    if let next {
                        openDay(next, index.entries[next]?.first)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(next == nil ? palette.secondaryText.opacity(0.4) : palette.primaryText)
                        .frame(width: 30, height: 30)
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

// MARK: - Craft V50 Inline Daily Tasks Summary Card

struct DocsDailyTasksCard: View {
    let tasks: [DocsInspectorTaskItem]
    let palette: VeritasThemePalette
    let readOnly: Bool
    let addTask: () -> Void
    let toggleTask: (UUID) -> Void
    let revealTask: (UUID) -> Void
    let editTask: (UUID) -> Void

    @State private var showCompleted = false

    private var openTasks: [DocsInspectorTaskItem] { tasks.filter { !$0.isCompleted } }
    private var completedTasks: [DocsInspectorTaskItem] { tasks.filter(\.isCompleted) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Tasks")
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
                            .frame(width: 28, height: 28)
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

            if !completedTasks.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showCompleted.toggle() }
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
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showCompleted {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(completedTasks) { item in
                            compactTaskRow(item)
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
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isCompleted ? "Mark incomplete" : "Mark complete")

            Button { revealTask(item.id) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.subheadline)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? palette.secondaryText : palette.primaryText)
                        .lineLimit(1)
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
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Task details for \(item.title)")
            }
        }
    }
}

// MARK: - Craft V49 Task Details Sheet (Modern Docs)

struct DocsTaskDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var alerts = TextTaskAlerts.shared
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    let ancestorPath: String
    let canMoveToDaily: Bool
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
        commit: @escaping (TextTaskDraft, Bool) throws -> Void
    ) {
        let initial = TextTaskDraft(snapshot)
        _draft = State(initialValue: initial)
        _titleText = State(initialValue: initial.title)
        self.store = store
        self.summaries = summaries
        self.ancestorPath = ancestorPath
        self.canMoveToDaily = canMoveToDaily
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
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(draft.completed ? "Completed" : "Not completed")

                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Task title", text: $titleText, axis: .vertical)
                                .font(.headline)
                                .lineLimit(1...4)
                            Text(ancestorPath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker("Priority", selection: $draft.details.priority) {
                        ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Dates & Alerts") {
                    dateRow(title: "Schedule", icon: "calendar", tint: .secondary,
                            components: .date, value: $draft.details.scheduled)
                    dateRow(title: "Deadline", icon: "flag", tint: .accentColor,
                            components: .date, value: $draft.details.due)
                    dateRow(title: "Remind Me", icon: "bell", tint: .orange,
                            components: [.date, .hourAndMinute], value: $draft.details.reminder)

                    if draft.details.reminder != nil && !alerts.enabled && !dismissAlertBanner {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "bell.badge")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Reminder saved locally")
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

                if draft.existing {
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(remove: false) } }
            }
        }
    }

    @ViewBuilder
    private func dateRow(
        title: String,
        icon: String,
        tint: Color,
        components: DatePickerComponents,
        value: Binding<Date?>
    ) -> some View {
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
                    value.wrappedValue = components.contains(.hourAndMinute)
                        ? Date().addingTimeInterval(3600)
                        : Date()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderless)
            }
        }
        if let current = value.wrappedValue {
            DatePicker(
                title,
                selection: Binding(get: { value.wrappedValue ?? current }, set: { value.wrappedValue = $0 }),
                displayedComponents: components
            )
            .labelsHidden()
            .accessibilityLabel(title)
        }
    }

    private func save(remove: Bool) {
        let cleaned = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remove && draft.title.isEmpty && cleaned.isEmpty {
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

struct DocsQuickTaskComposer: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var title = ""
    @State private var details = TextBlockTask()
    @State private var useAlternate = false
    @State private var failure: String?
    var destinationLabel: String? = nil
    var alternateDestinationLabel: String? = nil
    var commitWithTarget: ((String, TextBlockTask, Bool) throws -> Void)? = nil
    let commit: (String, TextBlockTask) throws -> Void

    init(
        destinationLabel: String? = nil,
        alternateDestinationLabel: String? = nil,
        commitWithTarget: ((String, TextBlockTask, Bool) throws -> Void)? = nil,
        commit: @escaping (String, TextBlockTask) throws -> Void
    ) {
        self.destinationLabel = destinationLabel
        self.alternateDestinationLabel = alternateDestinationLabel
        self.commitWithTarget = commitWithTarget
        self.commit = commit
    }

    var body: some View {
        NavigationStack {
            Form {
                if let destinationLabel {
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
                    Picker("Priority", selection: $details.priority) {
                        ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Optional Dates") {
                    quickDate("Schedule", icon: "calendar", components: .date, value: $details.scheduled)
                    quickDate("Deadline", icon: "flag", components: .date, value: $details.due)
                    quickDate("Remind Me", icon: "bell", components: [.date, .hourAndMinute], value: $details.reminder)
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).font(.caption) }
                }
            }
            .navigationTitle("Add Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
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
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { titleFocused = true }
        }
    }

    @ViewBuilder
    private func quickDate(_ label: String, icon: String, components: DatePickerComponents, value: Binding<Date?>) -> some View {
        Toggle(isOn: Binding(
            get: { value.wrappedValue != nil },
            set: { value.wrappedValue = $0 ? (components.contains(.hourAndMinute) ? Date().addingTimeInterval(3600) : Date()) : nil }
        )) {
            Label(label, systemImage: icon)
        }
        if let date = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { value.wrappedValue ?? date }, set: { value.wrappedValue = $0 }),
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
    let move: (TextNoteDay) throws -> Void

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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func performMove(_ day: TextNoteDay) {
        do {
            try move(day)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
