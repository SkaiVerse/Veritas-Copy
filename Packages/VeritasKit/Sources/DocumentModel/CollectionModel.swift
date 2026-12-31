import Foundation

/// A note owns the placement only. Shared records never enter document undo snapshots.
public struct CollectionReference: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let collectionID: UUID
    public var viewID: UUID
    public var placement: CollectionPlacement?

    public init(id: UUID = UUID(), collectionID: UUID, viewID: UUID, placement: CollectionPlacement? = nil) {
        self.id = id
        self.collectionID = collectionID
        self.viewID = viewID
        self.placement = placement
    }
}

public struct CollectionRelation: Codable, Hashable, Sendable {
    public let collectionID: UUID
    public let recordID: UUID

    public init(collectionID: UUID, recordID: UUID) {
        self.collectionID = collectionID
        self.recordID = recordID
    }
}

/// Presentation only. Library and canvas continue to use the ordinary typed values.
public enum DocsPropertyFormat: String, Codable, Sendable { case email, phone, block }

public struct CollectionChoice: Identifiable, Codable, Hashable, Sendable {
    public var docsColor: Int?
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public struct CollectionField: Identifiable, Codable, Hashable, Sendable {
    public var docsIcon: String?
    public var docsFormat: DocsPropertyFormat?
    /// Optional name for the reverse projection of this field inside the same Collection.
    public var docsIncomingName: String?
    public enum Kind: String, Codable, Sendable {
        case text, number, date, checkbox, url, singleChoice, multipleChoice, relation
    }

    public let id: UUID
    public var name: String
    public var kind: Kind
    public var choices: [CollectionChoice]

    public init(id: UUID = UUID(), name: String, kind: Kind, choices: [CollectionChoice] = []) {
        self.id = id
        self.name = name
        self.kind = kind
        self.choices = choices
    }
}

/// Days have no time zone. An absent field key is blank, distinct from every value below.
public enum CollectionValue: Codable, Hashable, Sendable {
    case text(String)
    case number(Double)
    case date(year: Int, month: Int, day: Int)
    case checkbox(Bool)
    case url(String)
    case singleChoice(UUID)
    case multipleChoice([UUID])
    case relation([CollectionRelation])

    func matches(_ kind: CollectionField.Kind, choices: Set<UUID>) -> Bool {
        switch (kind, self) {
        case (.text, .text), (.checkbox, .checkbox):
            return true
        case (.number, .number(let number)):
            return number.isFinite
        case (.date, .date(let year, let month, let day)):
            guard (1...9999).contains(year), (1...12).contains(month) else { return false }
            let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            return (1...days[month - 1]).contains(day)
        case (.url, .url(let raw)):
            guard let parts = URLComponents(string: raw, encodingInvalidCharacters: false),
                  let scheme = parts.scheme?.lowercased(), parts.url != nil else { return false }
            if let port = parts.port, !(0...65535).contains(port) { return false }
            let hasHost = parts.host?.isEmpty == false
            if scheme == "https" || scheme == "http" { return hasHost }
            return hasHost || !parts.path.isEmpty
        case (.singleChoice, .singleChoice(let id)):
            return choices.contains(id)
        case (.multipleChoice, .multipleChoice(let ids)):
            return Set(ids).count == ids.count && ids.allSatisfy(choices.contains)
        case (.relation, .relation(let targets)):
            // A target can be trashed or restored later, including in a different file.
            return Set(targets).count == targets.count
        default:
            return false
        }
    }
}

/// Versioned, record-owned editor value. Immutable indirection keeps the large
/// document off SwiftUI's record-row stack. The Collection file is the unit of
/// replacement and backup, including the exact bytes of every embedded asset.
public final class CollectionRecordBody: Codable, Hashable, Sendable {
    public let version: Int
    public let document: VeritasDocument
    public let assets: [String: Data]

    /// The enclosing record is the namespace. No reference resolves via the Library.
    public let collections: [VeritasCollection]
    public static let maximumDepth = 8
    private let depth: Int

    private static func depth(of items: [VeritasCollection]) -> Int {
        var result = items.isEmpty ? 1 : 2
        for item in items {
            for row in item.records {
                if let body = row.docsBody { result = max(result, body.depth + 1) }
            }
        }
        return result
    }

    private static func bodyVersion(_ note: VeritasDocument, _ items: [VeritasCollection]) -> Int {
        items.isEmpty && note.collectionReferences.isEmpty && note.docsPrivateBoards?.isEmpty != false && note.audioTracks.isEmpty ? 1 : 2
    }

    public init(document: VeritasDocument, assets: [String: Data], collections: [VeritasCollection] = []) throws {
        self.collections = collections
        depth = Self.depth(of: collections)
        version = Self.bodyVersion(document, collections)
        self.document = document
        self.assets = assets
        try validateContents()
    }

    private enum CodingKeys: String, CodingKey { case version, document, assets, collections }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(document, forKey: .document)
        try c.encode(assets, forKey: .assets)
        if !collections.isEmpty { try c.encode(collections, forKey: .collections) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard (1...2).contains(version),
              decoder.codingPath.filter({ $0.stringValue == "collections" }).count < Self.maximumDepth
        else { throw CollectionValidationError.invalidMetadata }
        collections = try container.decodeIfPresent([VeritasCollection].self, forKey: .collections) ?? []
        depth = Self.depth(of: collections)
        document = try container.decode(VeritasDocument.self, forKey: .document)
        assets = try container.decode([String: Data].self, forKey: .assets)
        try validateContents()
    }

    public static func == (lhs: CollectionRecordBody, rhs: CollectionRecordBody) -> Bool {
        lhs === rhs || (lhs.version == rhs.version && lhs.document == rhs.document && lhs.assets == rhs.assets && lhs.collections == rhs.collections)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(version)
        hasher.combine(document.id)
        hasher.combine(document.modifiedAt)
    }

    public static func filenames(_ note: VeritasDocument) -> Set<String> {
        var names = Set(note.images.map(\.assetFilename))
        names.formUnion(note.images.compactMap(\.markupFilename))
        names.formUnion(note.audioTracks.map(\.filename))
        for board in note.docsPrivateBoards ?? [] { names.formUnion(board.allAssetFilenames) }
        names.formUnion((note.docsFiles ?? []).map(\.assetFilename))
        names.formUnion((note.docsSketches ?? []).map(\.drawingFilename))
        names.formUnion((note.docsLinkCards ?? []).compactMap(\.thumbnailFilename))
        names.formUnion((note.textBlocks ?? []).compactMap { $0.card?.backgroundFilename })
        names.formUnion([note.textPageStyle?.coverFilename, note.textPageStyle?.backdropFilename].compactMap { $0 })
        return names
    }

    func validate(owner: UUID, projection: String?) throws {
        guard document.id == owner, document.richBodyPlainText == projection else {
            throw CollectionValidationError.invalidMetadata
        }
    }

    // Only on initial creation and decode. Repeated view evaluation must not
    // rehash the immutable media for every sort, group or field edit.
    private func validateContents() throws {
        var children = [UUID: VeritasCollection]()
        for child in collections {
            try child.validate()
            guard children.updateValue(child, forKey: child.id) == nil else {
                throw CollectionValidationError.duplicateID(child.id)
            }
        }
        for ref in document.collectionReferences {
            guard let child = children[ref.collectionID],
                  child.views.contains(where: { $0.id == ref.viewID }) else {
                throw CollectionValidationError.missingView
            }
        }
        guard depth <= Self.maximumDepth, version == Self.bodyVersion(document, collections),
              document.layoutMode == .textDocument,
              document.deletedAt == nil, document.subjectId == nil,
              Set(document.audioTracks.map(\.id)).count == document.audioTracks.count,
              document.audioTracks.allSatisfy({ $0.durationSeconds.isFinite && $0.durationSeconds >= 0 &&
                  $0.durationSeconds < Double(Int.max) && $0.filename.hasSuffix(".m4a") }),
              document.mediaEmbeds.isEmpty,
              document.stickers.isEmpty, document.pages.allSatisfy({ $0.pdfAssetFilename == nil }),
              document.coverSpec == nil,
              let blocks = document.textBlocks, TextBlockIndex.valid(blocks),
              TextBlockIndex(document.richBodyPlainText, saved: blocks).blocks == blocks,
              Set(assets.keys) == Self.filenames(document) else {
            throw CollectionValidationError.invalidMetadata
        }
        try DocsPrivateBoardRules.validateManifest(in: document)
        for block in blocks {
            if case .whiteboard(let id) = block.content,
               !DocsPrivateBoardRules.isPrivate(id: id, in: document) {
                throw DocsPrivateBoardError.missingManifestEntry
            }
        }
        for board in document.docsPrivateBoards ?? [] {
            guard board.schemaVersion == DocsPrivateBoard.currentSchemaVersion, board.revision < Int.max,
                  let data = assets[board.payloadFilename] else { throw DocsPrivateBoardError.missingPayload }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(VeritasDocument.self, from: data)
            guard payload.id == board.id, payload.layoutMode == .whiteboard, payload.isPrivateDocBoard == true,
                  payload.subjectId == nil, payload.deletedAt == nil, payload.docsPrivateBoards?.isEmpty != false
            else { throw DocsPrivateBoardError.wrongOwner }
            var referenced = Self.filenames(payload)
            referenced.formUnion(payload.pages.compactMap(\.pdfAssetFilename))
            referenced.formUnion(payload.stickers.compactMap(\.customAssetFilename))
            referenced.formUnion(payload.mediaEmbeds.compactMap(\.assetFilename))
            referenced.formUnion(payload.mediaEmbeds.compactMap(\.thumbnailFilename))
            if let cover = payload.coverSpec?.customImageFilename { referenced.insert(cover) }
            referenced.remove("")
            guard Set(board.assetRefs.map(\.assetFilename)) == referenced else {
                throw DocsPrivateBoardError.corruptPayload
            }
        }
        for (name, data) in assets {
            let ext = (name as NSString).pathExtension
            guard !data.isEmpty, !ext.isEmpty, name == (name as NSString).lastPathComponent,
                  !name.contains("\\"), name == VeritasLibraryStore.deduplicatedAssetFilename(for: data, fileExtension: ext)
            else { throw CollectionValidationError.invalidMetadata }
        }
    }

    private init(copy: VeritasDocument, assets: [String: Data], version: Int, children: [VeritasCollection]) {
        collections = children
        depth = Self.depth(of: children)
        document = copy
        self.assets = assets
        self.version = version
    }

    public func duplicate(owner: UUID) -> CollectionRecordBody {
        var note = document
        note.id = owner
        var replacements = [UUID: UUID]()
        note.textBlocks = document.textBlocks?.map { old in
            var new = TextBlock(kind: old.kind, depth: old.depth, content: old.content)
            replacements[old.id] = new.id
            new.focusRule = old.focusRule
            new.card = old.card
            new.isCellPage = old.isCellPage
            new.task = old.task
            new.codeLanguageID = old.codeLanguageID
            new.codeThemeID = old.codeThemeID
            return new
        }
        func remap(_ id: UUID?) -> UUID? { id.flatMap { replacements[$0] ?? $0 } }
        note.docsFiles = note.docsFiles?.map { var file = $0; file.blockID = remap(file.blockID); return file }
        note.docsSketches = note.docsSketches?.map { var sketch = $0; sketch.blockID = remap(sketch.blockID); return sketch }
        note.docsLinkCards = note.docsLinkCards?.map { source in
            var card = source
            card.blockID = remap(source.blockID)
            if let url = URL(string: source.urlString), let address = TextBlockAddress(url: url),
               address.noteID == document.id, let block = replacements[address.blockID] {
                card.urlString = TextBlockAddress(noteID: owner, blockID: block).url.absoluteString
            }
            return card
        }
        for table in note.tables.indices {
            for cell in note.tables[table].cells.indices {
                let page = note.tables[table].cells[cell].docsPageID
                note.tables[table].cells[cell].docsPageID = remap(page)
            }
        }
        // RTF field instructions use ASCII URLs. Only replace the link
        // destination, never the user's visible text or an external target.
        if var data = note.richBodyRTFData {
            let prefix = Data("HYPERLINK \"veritas://block/".utf8)
            var cursor = data.startIndex
            while cursor < data.endIndex, let match = data.range(of: prefix, in: cursor..<data.endIndex) {
                cursor = match.upperBound
                let end = cursor + 73 // two canonical UUIDs and the intervening slash
                guard end < data.endIndex, data[end] == 34,
                      let path = String(data: data[cursor..<end], encoding: .ascii),
                      let url = URL(string: "veritas://block/" + path),
                      let address = TextBlockAddress(url: url), address.noteID == document.id,
                      let block = replacements[address.blockID] else { continue }
                let target = owner.uuidString + "/" + block.uuidString
                data.replaceSubrange(cursor..<end, with: target.utf8)
                cursor = end
            }
            note.richBodyRTFData = data
        }
        return CollectionRecordBody(copy: note, assets: assets, version: version, children: collections)
    }
}

public struct CollectionRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var values: [UUID: CollectionValue]
    /// Search and legacy preview projection. Must match the rich body when present.
    public var docsBody: CollectionRecordBody?
    public var pageText: String?
    /// Portable, bounded rendition. Restores do not require the originating note or cache.
    public static let coverLimit = 384 * 1024
    public var docsCoverJPEG: Data?

    public init(id: UUID = UUID(), values: [UUID: CollectionValue] = [:], pageText: String? = nil) {
        self.id = id
        self.values = values
        self.pageText = pageText
    }

    // Keep duplicate field keys observable on disk. A Dictionary decoder can silently
    // overwrite one value with another before schema validation sees the record.
    private enum CodingKeys: CodingKey { case id, values, pageText, docsCoverJPEG, docsBody }
    private struct Entry: Codable {
        let fieldID: UUID
        let value: CollectionValue
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        pageText = try c.decodeIfPresent(String.self, forKey: .pageText)
        docsBody = try c.decodeIfPresent(CollectionRecordBody.self, forKey: .docsBody)
        docsCoverJPEG = try c.decodeIfPresent(Data.self, forKey: .docsCoverJPEG)
        var entries = try c.nestedUnkeyedContainer(forKey: .values)
        values = [:]
        while !entries.isAtEnd {
            let entry = try entries.decode(Entry.self)
            guard values[entry.fieldID] == nil else { throw CollectionValidationError.duplicateID(entry.fieldID) }
            values[entry.fieldID] = entry.value
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(pageText, forKey: .pageText)
        try c.encodeIfPresent(docsBody, forKey: .docsBody)
        try c.encodeIfPresent(docsCoverJPEG, forKey: .docsCoverJPEG)
        var entries = c.nestedUnkeyedContainer(forKey: .values)
        for (key, value) in values {
            try entries.encode(Entry(fieldID: key, value: value))
        }
    }
}

public struct CollectionSavedView: Identifiable, Codable, Hashable, Sendable {
    public enum Layout: String, Codable, Sendable { case table, gallery, kanban }

    public let id: UUID
    public var name: String
    public var layout: Layout
    /// Optional Docs-only favorite flag; nil/false omitted so schema 1–4 files stay unchanged.
    public var docsFavorite: Bool?

    // Omit default settings so an untouched schema 1 file stays compatible.
    private var settings: CollectionViewConfiguration?
    public var configuration: CollectionViewConfiguration {
        get { settings ?? .init() }
        set { settings = newValue == .init() ? nil : newValue }
    }

    public init(id: UUID = UUID(), name: String = "Table", layout: Layout = .table,
                configuration: CollectionViewConfiguration = .init(), docsFavorite: Bool? = nil) {
        self.id = id
        self.name = name
        self.layout = layout
        self.docsFavorite = docsFavorite == true ? true : nil
        self.configuration = configuration
    }
}

public enum CollectionValidationError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case duplicateID(UUID)
    case missingView
    case unexpectedChoices(field: UUID)
    case invalidValue(record: UUID, field: UUID)
    case invalidMetadata
}

public struct VeritasCollection: Identifiable, Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 7
    // Derive at serialization boundaries. A per-record observer would turn field
    // deletion into repeated scans of a potentially large collection.
    public var schemaVersion: Int {
        if views.contains(where: { $0.configuration.hasSavedLayout }) { return 7 }
        if records.contains(where: { $0.docsBody != nil }) { return 6 }
        if fields.contains(where: { $0.docsIcon != nil || $0.docsFormat != nil || $0.docsIncomingName != nil || $0.choices.contains { $0.docsColor != nil } })
            || records.contains(where: { $0.docsCoverJPEG != nil })
            || views.contains(where: { $0.docsFavorite == true || $0.configuration.hasDocsMetadata }) { return 5 }
        if views.contains(where: { !$0.configuration.summaries.isEmpty }) { return 4 }
        if views.contains(where: { $0.layout != .table }) || records.contains(where: { $0.pageText != nil }) {
            return 3
        }
        return views.contains { $0.configuration != .init() } ? 2 : 1
    }
    public let id: UUID
    public internal(set) var revision: UUID
    public let createdAt: Date
    public internal(set) var modifiedAt: Date
    public internal(set) var deletedAt: Date?
    public var name: String
    public var fields: [CollectionField]
    public var records: [CollectionRecord]
    public var views: [CollectionSavedView]

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, revision, createdAt, modifiedAt, deletedAt, name, fields, records, views
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(id, forKey: .id)
        try c.encode(revision, forKey: .revision)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(modifiedAt, forKey: .modifiedAt)
        try c.encodeIfPresent(deletedAt, forKey: .deletedAt)
        try c.encode(name, forKey: .name)
        try c.encode(fields, forKey: .fields)
        try c.encode(records, forKey: .records)
        try c.encode(views, forKey: .views)
    }

    public init(id: UUID = UUID(), name: String, fields: [CollectionField] = [],
                records: [CollectionRecord] = [], views: [CollectionSavedView] = [CollectionSavedView()]) {
        self.id = id
        revision = UUID()
        createdAt = Date()
        modifiedAt = createdAt
        self.name = name
        self.fields = fields
        self.records = records
        self.views = views
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .schemaVersion)
        guard (1...Self.currentSchemaVersion).contains(version) else {
            throw CollectionValidationError.unsupportedSchema(version)
        }
        id = try c.decode(UUID.self, forKey: .id)
        revision = try c.decode(UUID.self, forKey: .revision)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        name = try c.decode(String.self, forKey: .name)
        fields = try c.decode([CollectionField].self, forKey: .fields)
        records = try c.decode([CollectionRecord].self, forKey: .records)
        views = try c.decode([CollectionSavedView].self, forKey: .views)
        guard schemaVersion == version else { throw CollectionValidationError.invalidMetadata }
        try validate()
    }

    public func validate() throws {
        guard !views.isEmpty else { throw CollectionValidationError.missingView }
        guard createdAt <= modifiedAt, deletedAt.map({ $0 >= createdAt && $0 <= modifiedAt }) ?? true else {
            throw CollectionValidationError.invalidMetadata
        }
        var ids: Set<UUID> = [id]
        func register(_ id: UUID) throws {
            guard ids.insert(id).inserted else { throw CollectionValidationError.duplicateID(id) }
        }
        for view in views { try register(view.id) }
        var schema = [UUID: (CollectionField.Kind, Set<UUID>)]()
        for field in fields {
            try register(field.id)
            if !field.choices.isEmpty && field.kind != .singleChoice && field.kind != .multipleChoice {
                throw CollectionValidationError.unexpectedChoices(field: field.id)
            }
            if let icon = field.docsIcon, icon.isEmpty || icon.utf8.count > 80 {
                throw CollectionValidationError.invalidMetadata
            }
            if let name = field.docsIncomingName, field.kind != .relation || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw CollectionValidationError.invalidMetadata
            }
            if let format = field.docsFormat, field.kind != (format == .block ? .url : .text) {
                throw CollectionValidationError.invalidMetadata
            }
            for choice in field.choices {
                if let color = choice.docsColor, !(0...8).contains(color) { throw CollectionValidationError.invalidMetadata }
                try register(choice.id)
            }
            schema[field.id] = (field.kind, Set(field.choices.map(\.id)))
        }
        let orderedIDs: Set<UUID>? = views.contains(where: { $0.configuration.hasRowPositions }) ? Set(records.map(\.id)) : nil
        for view in views {
            try view.configuration.validate(fields: fields)
            if let orderedIDs { try view.configuration.validateRows(orderedIDs) }
            if view.layout == .kanban { _ = try view.boardField(in: fields) }
        }
        for record in records {
            try register(record.id)
            try record.docsBody?.validate(owner: record.id, projection: record.pageText)
            if let cover = record.docsCoverJPEG {
                guard cover.count <= CollectionRecord.coverLimit, cover.starts(with: [0xff, 0xd8]),
                      cover.suffix(2).elementsEqual([0xff, 0xd9]) else { throw CollectionValidationError.invalidMetadata }
            }
            for (key, value) in record.values {
                guard let (kind, choices) = schema[key], value.matches(kind, choices: choices) else {
                    throw CollectionValidationError.invalidValue(record: record.id, field: key)
                }
            }
        }
    }

    /// Reuse each new ID for all occurrences, including forward links, cycles and self-links.
    public func duplicate(named name: String) throws -> Self {
        try validate()
        var copy = Self(name: name)
        var replacements = [UUID: UUID]()
        func freshID(_ original: UUID) -> UUID {
            if let existing = replacements[original] { return existing }
            let new = UUID()
            replacements[original] = new
            return new
        }
        let ownedRecords = Set(records.map(\.id))
        copy.views = views.map {
            CollectionSavedView(name: $0.name, layout: $0.layout, configuration: $0.configuration.remapped(freshID),
                                docsFavorite: $0.docsFavorite)
        }
        copy.fields = fields.map { field in
            var result = CollectionField(id: freshID(field.id), name: field.name, kind: field.kind)
            result.docsFormat = field.docsFormat
            result.docsIncomingName = field.docsIncomingName
            result.docsIcon = field.docsIcon
            result.choices = field.choices.map { choice in
                var option = CollectionChoice(id: freshID(choice.id), name: choice.name)
                option.docsColor = choice.docsColor
                return option
            }
            return result
        }
        let copyID = copy.id
        copy.records = records.map { record in
            var new = CollectionRecord(id: freshID(record.id), pageText: record.pageText)
            new.docsCoverJPEG = record.docsCoverJPEG
            new.docsBody = record.docsBody?.duplicate(owner: new.id)
            for (fieldID, value) in record.values {
                let key = freshID(fieldID)
                switch value {
                case .singleChoice(let choice):
                    new.values[key] = .singleChoice(freshID(choice))
                case .multipleChoice(let choices):
                    new.values[key] = .multipleChoice(choices.map(freshID))
                case .relation(let targets):
                    new.values[key] = .relation(targets.map { target in
                        guard target.collectionID == id else { return target }
                        let row = target.recordID
                        return CollectionRelation(collectionID: copyID,
                                                  recordID: ownedRecords.contains(row) ? freshID(row) : row)
                    })
                default:
                    new.values[key] = value
                }
            }
            return new
        }
        return copy
    }
}
