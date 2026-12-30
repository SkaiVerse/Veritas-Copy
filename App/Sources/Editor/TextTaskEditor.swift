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
            let insertion = NSAttributedString(string: marker + indent + replacementTitle, attributes: attrs)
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
        var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5)]
        if location < rich.length {
            let source = rich.attributes(at: location, effectiveRange: nil)
            for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle] { attrs[key] = source[key] }
        }
        let insertion = NSAttributedString(string: marker + indent + appended, attributes: attrs)
        rich.replaceCharacters(in: replaced, with: insertion)
        let count = originalLine.utf16.count - replaced.length + indent.utf16.count + appended.utf16.count
        let text = NSRange(location: location + marker.utf16.count, length: count)
        if !remove && completed {
            rich.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: text)
        } else if wasCompleted {
            rich.removeAttribute(.strikethroughStyle, range: text)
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
