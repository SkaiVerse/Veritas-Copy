import Foundation
import DocumentModel

struct DocsRecordContext {
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]
    var openBlock: ((TextBlockAddress) -> Void)?
}

struct DocsRecordDraft {
    let page: CollectionRecordPage
    var position: Int
    var record: CollectionRecord
    var fields: [CollectionField]
    var numbers = [UUID: String]()

    init(_ page: CollectionRecordPage) {
        self.page = page
        position = page.initialPosition
        record = page.initial
        fields = page.item.fields
    }

    var title: CollectionField? { Self.titleField(in: fields) }

    // Visibility and display order change between views, but not the record's title.
    static func titleField(in fields: [CollectionField]) -> CollectionField? {
        guard let first = fields.first, first.kind == .text, first.docsFormat == nil else { return nil }
        return first
    }

    var dirty: Bool {
        fields != page.item.fields || page.hasEdits(record, at: position, numberText: numbers)
    }

    mutating func move(to index: Int) {
        guard let next = page.record(at: index) else { return }
        position = index
        record = next
        fields = page.item.fields
        numbers.removeAll()
    }

    mutating func update(_ field: CollectionField) {
        if let index = fields.firstIndex(where: { $0.id == field.id }) { fields[index] = field }
        else { fields.append(field) }
    }

    mutating func remove(_ id: UUID) {
        fields.removeAll { $0.id == id }
        clear(id)
    }

    mutating func clear(_ id: UUID) {
        record.values[id] = nil
        numbers[id] = nil
    }

    mutating func select(_ option: UUID, in field: CollectionField) {
        if field.kind == .singleChoice {
            record.values[field.id] = .singleChoice(option)
        } else {
            var selected = [UUID]()
            if case .multipleChoice(let ids) = record.values[field.id] { selected = ids }
            if selected.contains(option) { selected.removeAll { $0 == option } } else { selected.append(option) }
            record.values[field.id] = selected.isEmpty ? nil : .multipleChoice(selected)
        }
    }

    /// The source row is authoritative. The reverse label has no stored edges.
    func incoming(_ field: UUID) -> [CollectionRecord] {
        let target = CollectionRelation(collectionID: page.item.id, recordID: record.id)
        var result = [CollectionRecord]()
        for saved in page.item.records {
            let row = saved.id == record.id ? record : saved
            if case .relation(let links) = row.values[field], links.contains(target) { result.append(row) }
        }
        return result
    }

    func edit() throws -> CollectionEdit {
        var result = record
        for (key, raw) in numbers { result.values[key] = try CollectionValue.numberInput(raw) }
        for field in fields where field.kind == .url && field.docsFormat == nil {
            guard case .url(let raw) = result.values[field.id] else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.contains(":"), trimmed.contains("."),
               trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                result.values[field.id] = .url("https://" + trimmed)
            }
        }
        return .docsPage(result, isNew: page.isNew, fields: fields)
    }

    // Keep the original body and every unrelated value, even an unnormalised legacy URL.
    func cellEdit(fieldID: UUID) throws -> CollectionEdit {
        guard !page.isNew, record.id == page.initial.id,
              let index = page.item.fields.firstIndex(where: { $0.id == fieldID }),
              fields.indices.contains(index), fields[index].id == fieldID else {
            throw CollectionEditError.missing
        }
        var scoped = DocsRecordDraft(page)
        scoped.record.values[fieldID] = record.values[fieldID]
        scoped.numbers[fieldID] = numbers[fieldID]
        guard case .docsPage(let normalized, _, _) = try scoped.edit() else { throw CollectionEditError.missing }
        var row = page.initial
        row.values[fieldID] = normalized.values[fieldID]
        var schema = page.item.fields
        if schema[index] != fields[index] {
            // The only schema operation available in a cell is explicit Add Option.
            var updated = schema[index]
            updated.choices = fields[index].choices
            guard updated == fields[index], updated.choices.starts(with: schema[index].choices) else {
                throw CollectionEditError.missing
            }
            schema[index] = updated
            return .docsPage(row, isNew: false, fields: schema)
        }
        return .changeRecord(row)
    }

    static func duplicate(_ row: CollectionRecord, in item: VeritasCollection) -> CollectionRecord {
        var copy = CollectionRecord(values: row.values, pageText: row.pageText)
        let copyID = copy.id
        copy.docsCoverJPEG = row.docsCoverJPEG
        copy.docsBody = row.docsBody?.duplicate(owner: copyID)
        for (key, value) in row.values {
            if case .relation(let links) = value {
                copy.values[key] = .relation(links.map { link in
                    link.collectionID == item.id && link.recordID == row.id
                        ? CollectionRelation(collectionID: item.id, recordID: copyID) : link
                })
            }
        }
        return copy
    }
}

struct DocsRecordBlock: Identifiable, Sendable {
    let id: TextBlockAddress
    let title: String
    let note: String

    static func matches(_ doc: VeritasDocument, query: String, only: UUID? = nil) -> [Self] {
        guard doc.layoutMode == .textDocument, doc.deletedAt == nil, let blocks = doc.textBlocks else { return [] }
        let index = TextBlockIndex(doc.richBodyPlainText, saved: blocks)
        guard index.blocks == blocks else { return [] }
        let text = doc.richBodyPlainText as NSString
        var result = [Self]()
        for (i, block) in blocks.enumerated() where only == nil || block.id == only {
            let title = text.substring(with: index.range(i)).trimmingCharacters(in: .whitespacesAndNewlines)
            if only != nil || (!title.isEmpty && title.localizedCaseInsensitiveContains(query)) {
                result.append(Self(id: TextBlockAddress(noteID: doc.id, blockID: block.id),
                                   title: title.isEmpty ? "Untitled" : String(title.prefix(100)), note: doc.title))
                if result.count == 20 { break }
            }
        }
        return result
    }

    static func resolve(_ address: TextBlockAddress, store: VeritasLibraryStore) async -> Self? {
        await Task.detached(priority: .userInitiated) { () -> Self? in
            guard let note = try? store.loadDocument(id: address.noteID), note.id == address.noteID else { return nil }
            return matches(note, query: "", only: address.blockID).first
        }.value
    }
}
