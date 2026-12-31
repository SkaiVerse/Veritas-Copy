import SwiftUI
import UIKit
import DocumentModel

struct TextTaskDraft {
    let existing: Bool
    let title: String
    var newTitle = ""
    /// Optional updated title for existing tasks (modern Docs only; Classic keeps `nil`).
    var editedTitle: String? = nil
    var completed: Bool
    var details: TextBlockTask

    private let prefix: String
    private let indent: String
    private let wasCompleted: Bool

    init(_ snapshot: TextBlockSnapshot, recognizeLegacy: Bool = false) {
        let line = snapshot.titles[snapshot.caret]
        let parsed = recognizeLegacy ? TextBlockTask.checklist(line) : nil
        let checked = parsed?.completed ?? TextBlockTask.completion(line)
        let original = parsed?.prefix ?? (checked == nil ? "" : String(line.prefix(2)))
        prefix = original
        indent = parsed?.indent ?? ""
        existing = checked != nil
        let body = String(line.dropFirst(original.count))
        title = recognizeLegacy ? body.trimmingCharacters(in: .whitespaces) : body
        wasCompleted = checked ?? false
        completed = checked ?? false
        details = snapshot.index.blocks[snapshot.caret].task ?? .init()
    }

    @MainActor
    func applying(to note: VeritasDocument, snapshot: TextBlockSnapshot, remove: Bool = false) throws -> VeritasDocument {
        let i = snapshot.caret
        let index = snapshot.index
        guard snapshot.noteID == note.id, note.deletedAt == nil, note.layoutMode == .textDocument,
              note.textBlocks == nil || note.textBlocks == index.blocks,
              !remove || existing else { throw TextBlockError.stale }
        var updated = note
        var blocks = index.blocks
        blocks[i].task = remove || details == TextBlockTask() ? nil : details
        if remove || !completed {
            blocks[i].taskCompletion = nil
        } else if !wasCompleted {
            blocks[i].taskCompletion = TextTaskCompletion(at: Date())
        }
        updated.textBlocks = blocks
        let rich = NSMutableAttributedString(attributedString: snapshot.rich)
        let location = index.starts[i]
        let originalLine = (snapshot.rich.string as NSString).substring(with: index.range(i)).trimmingCharacters(in: .newlines)
        let marker = remove ? "" : (completed ? "☑ " : "○ ")
        // Keep indentation after a native marker, and restore it when removing the task.
        let replacementTitle: String? = {
            if remove { return nil }
            if let editedTitle {
                let cleaned = editedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned
            }
            return nil
        }()
        if let replacementTitle {
            guard replacementTitle.rangeOfCharacter(from: .newlines) == nil else { throw TextBlockError.invalidSelection }
            let replaced = NSRange(location: location, length: originalLine.utf16.count)
            var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
            if location < rich.length {
                let source = rich.attributes(at: location, effectiveRange: nil)
                for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle] { attrs[key] = source[key] }
            }
            let prefixLength = prefix.utf16.count
            let oldTitleLength = max(0, originalLine.utf16.count - prefixLength)
            let oldTitleRange = NSRange(location: location + prefixLength, length: oldTitleLength)
            let oldTitle: NSAttributedString?
            if oldTitleLength > 0 && NSMaxRange(oldTitleRange) <= rich.length {
                oldTitle = rich.attributedSubstring(from: oldTitleRange)
            } else {
                oldTitle = nil
            }
            let insertion = NSMutableAttributedString(string: marker + indent, attributes: attrs)
            let copiedKeys: [NSAttributedString.Key] = [.font, .foregroundColor, .paragraphStyle,
                                                        .link, .backgroundColor, .underlineStyle]
            // Preserve the unchanged ends by grapheme. Scaling offsets by the new
            // length would move links onto unrelated words after a simple insertion.
            let before = oldTitle?.string ?? ""
            let leading = zip(before, replacementTitle).prefix { pair in
                String(pair.0).utf8.elementsEqual(String(pair.1).utf8)
            }.count
            let trailing = zip(before.dropFirst(leading).reversed(),
                               replacementTitle.dropFirst(leading).reversed()).prefix { pair in
                String(pair.0).utf8.elementsEqual(String(pair.1).utf8)
            }.count
            let left = String(before.prefix(leading)).utf16.count
            let right = String(before.suffix(trailing)).utf16.count
            let middle = String(replacementTitle.dropFirst(leading).dropLast(trailing))
            func appendOriginal(_ range: NSRange) {
                guard let oldTitle, range.length > 0 else { return }
                oldTitle.enumerateAttributes(in: range) { source, part, _ in
                    var charAttrs = attrs
                    for key in copiedKeys { if let value = source[key] { charAttrs[key] = value } }
                    let text = (before as NSString).substring(with: part)
                    insertion.append(NSAttributedString(string: text, attributes: charAttrs))
                }
            }
            appendOriginal(NSRange(location: 0, length: left))
            if !middle.isEmpty {
                var middleAttrs = attrs
                if let oldTitle, oldTitle.length > 0 {
                    let end = oldTitle.length - right
                    // Insertions inherit only attributes shared by both neighbours.
                    // Replacements inherit attributes uniform across the removed run.
                    let start = left == end ? left - 1 : left
                    let limit = left == end ? end + 1 : end
                    if start >= 0 && limit <= oldTitle.length {
                        let scope = NSRange(location: start, length: limit - start)
                        for key in copiedKeys {
                            var span = NSRange()
                            if let value = oldTitle.attribute(key, at: start, longestEffectiveRange: &span, in: scope),
                               span == scope { middleAttrs[key] = value }
                        }
                    }
                }
                insertion.append(NSAttributedString(string: middle, attributes: middleAttrs))
            }
            appendOriginal(NSRange(location: before.utf16.count - right, length: right))
            rich.replaceCharacters(in: replaced, with: insertion)
            let textRange = NSRange(location: location + marker.utf16.count + indent.utf16.count, length: replacementTitle.utf16.count)
            if completed {
                rich.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: textRange)
            } else {
                rich.removeAttribute(.strikethroughStyle, range: textRange)
            }
            guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else { throw TextBlockError.cannotSave }
            if replaced.length != insertion.length {
                func shift(_ n: Int) -> Int {
                    CollectionPlacement.shiftedTextIndex(n, replacing: replaced, withLength: insertion.length)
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
            }
            return try TextBlockRTF.saving(rich, into: updated)
        }
        guard snapshot.titles[i].hasPrefix(prefix), originalLine.utf16.count >= prefix.utf16.count else {
            throw TextBlockError.stale
        }
        let replaced = NSRange(location: location, length: prefix.utf16.count)
        let appended = title.isEmpty && !remove ? newTitle.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard appended.rangeOfCharacter(from: .newlines) == nil else { throw TextBlockError.invalidSelection }
        Self.replaceMarker(in: rich, note: &updated, replaced: replaced, lineLength: originalLine.utf16.count,
                           marker: marker, indent: indent, appended: appended,
                           completed: !remove && completed, wasCompleted: wasCompleted)
        guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else { throw TextBlockError.cannotSave }
        return try TextBlockRTF.saving(rich, into: updated)
    }

    @MainActor
    private static func replaceMarker(in rich: NSMutableAttributedString, note updated: inout VeritasDocument,
                                      replaced: NSRange, lineLength: Int, marker: String, indent: String,
                                      appended: String, completed: Bool, wasCompleted: Bool) {
        let location = replaced.location
        var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
        if location < rich.length {
            let source = rich.attributes(at: location, effectiveRange: nil)
            for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle] { attrs[key] = source[key] }
        }
        let insertion = NSAttributedString(string: marker + indent + appended, attributes: attrs)
        rich.replaceCharacters(in: replaced, with: insertion)
        let count = lineLength - replaced.length + indent.utf16.count + appended.utf16.count
        let text = NSRange(location: location + marker.utf16.count, length: count)
        if completed {
            rich.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: text)
        } else if wasCompleted {
            rich.removeAttribute(.strikethroughStyle, range: text)
        }
        if replaced.length != insertion.length {
            let note = updated
            func shift(_ n: Int) -> Int {
                CollectionPlacement.shiftedTextIndex(n, replacing: replaced, withLength: insertion.length)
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
        }
    }

    /// Check all displayed identities before allocating legacy IDs or changing a single marker.
    /// Work from the end so every earlier UTF-16 range remains valid. Encode RTF once per owner.
    @MainActor
    static func setting(_ completed: Bool, rows: [TextTaskRow], in source: VeritasDocument,
                        now: Date = Date()) throws -> VeritasDocument {
        let current = try TextTaskRow.checkedRows(in: source)
        let byOrdinal = Dictionary(uniqueKeysWithValues: current.map { ($0.ordinal, $0) })
        guard !rows.isEmpty, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ $0.completed != completed && byOrdinal[$0.ordinal] == $0 }) else {
            throw TextBlockError.stale
        }
        let snapshot = try DocsCapture.snapshot(source)
        let rich = NSMutableAttributedString(attributedString: snapshot.rich)
        let original = snapshot.rich.string as NSString
        var updated = source
        var blocks = snapshot.index.blocks
        for row in rows.sorted(by: { $0.ordinal > $1.ordinal }) {
            guard snapshot.index.blocks.indices.contains(row.ordinal) else { throw TextBlockError.stale }
            let range = TextBlockSnapshot.headingContent(snapshot.index.range(row.ordinal), in: original)
            guard let prefix = TextBlockTask.checklist(original.substring(with: range)),
                  prefix.completed == row.completed else { throw TextBlockError.stale }
            blocks[row.ordinal].taskCompletion = completed ? TextTaskCompletion(at: now) : nil
            let replaced = NSRange(location: range.location, length: prefix.prefix.utf16.count)
            replaceMarker(in: rich, note: &updated, replaced: replaced, lineLength: range.length,
                          marker: completed ? "☑ " : "○ ", indent: prefix.indent, appended: "",
                          completed: completed, wasCompleted: row.completed)
        }
        updated.textBlocks = blocks
        guard TextBlockIndex(rich.string, saved: blocks).blocks == blocks else {
            throw TextBlockError.cannotSave
        }
        return try TextBlockRTF.saving(rich, into: updated)
    }
}

struct TextTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: TextTaskDraft
    let commit: (TextTaskDraft, Bool) throws -> Void
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if draft.title.isEmpty { TextField("Task", text: $draft.newTitle) }
                    else { Text(draft.title) }
                    Toggle("Completed", isOn: $draft.completed)
                    Picker("Priority", selection: $draft.details.priority) {
                        ForEach(TextBlockTask.Priority.allCases, id: \.rawValue) { p in
                            Text(p.rawValue.capitalized).tag(p)
                        }
                    }
                } footer: { Text("Edit the paragraph in your note to change its wording.") }
                Section {
                    dateControl("Scheduled", value: $draft.details.scheduled)
                    dateControl("Due", value: $draft.details.due)
                    dateControl("Remind Me", value: $draft.details.reminder)
                } footer: { Text("Review reminder times and enable optional local alerts in Library → Tasks. Completed tasks keep their dates and stop alerting.") }
                if draft.existing {
                    Button("Convert to Text", role: .destructive) { save(remove: true) }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle(draft.existing ? "Task Details" : "Create Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(remove: false) } }
            }
        }
    }

    @ViewBuilder private func dateControl(_ label: String, value: Binding<Date?>) -> some View {
        Toggle(label, isOn: Binding(get: { value.wrappedValue != nil },
                                    set: { value.wrappedValue = $0 ? Date().addingTimeInterval(3600) : nil }))
        if let date = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { value.wrappedValue ?? date }, set: { value.wrappedValue = $0 }))
                .labelsHidden().accessibilityLabel(label)
        }
    }

    private func save(remove: Bool) {
        do { try commit(draft, remove) }
        catch { failure = error.localizedDescription }
    }
}
