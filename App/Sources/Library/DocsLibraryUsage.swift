import SwiftUI
import Foundation
import DocumentModel

/// Aggregate saved content only. This is a usage report, never a reachability
/// decision for cleanup. Embedded Collection media is already in the JSON size.
struct DocsLibraryUsage: Sendable {
    struct Bucket: Sendable {
        var count = 0
        var bytes: Int64 = 0
        mutating func add(_ size: Int64) {
            count += 1
            bytes += size
        }
    }

    private(set) var notes = Bucket()
    private(set) var collections = Bucket()
    private(set) var shared = Bucket()
    private(set) var otherAssets = Bucket()
    private(set) var stickers = Bucket()
    private(set) var docs = 0
    private(set) var otherNotes = 0
    private(set) var trash = 0
    private(set) var skipped = 0
    private(set) var docReferences = 0
    private(set) var referenced = Bucket()
    var total: Int64 { notes.bytes + collections.bytes + shared.bytes + otherAssets.bytes + stickers.bytes }

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "The saved Library is unavailable. Check the Library and try again." }
    }

    static func measure(store: VeritasLibraryStore, cards: [NoteCardSummary]) async throws -> Self {
        guard !store.isRecordDraft, !store.requiresRestoreRecovery else { throw Failure.unavailable }
        var usage = Self()
        var active = Set<UUID>()
        for card in NoteCardSummary.latestByID(cards).values {
            if card.deletedAt != nil { usage.trash += 1 }
            else if card.isTextDocument { usage.docs += 1; active.insert(card.id) }
            else { usage.otherNotes += 1 }
        }

        let manager = FileManager.default
        let root = store.rootDirectory
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let children = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))
        let areas = ["Notes", "Collections", "Assets", "Stickers"]
        var pending = children.filter { areas.contains($0.lastPathComponent) }.map { ($0, $0.lastPathComponent, 0) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var names = [String: Int]()
        var sharedSizes = [String: Int64]()
        while let (item, area, depth) = pending.popLast() {
            try Task.checkCancellation()
            do {
                let flags = try item.resourceValues(forKeys: keys)
                guard flags.isSymbolicLink != true else { usage.skipped += 1; continue }
                if flags.isDirectory == true {
                    guard depth < 32 else { usage.skipped += 1; continue }
                    let files = try manager.contentsOfDirectory(at: item, includingPropertiesForKeys: Array(keys))
                    pending.append(contentsOf: files.map { ($0, area, depth + 1) })
                    continue
                }
                guard depth > 0, flags.isRegularFile == true, let count = flags.fileSize, count >= 0 else {
                    usage.skipped += 1
                    continue
                }
                let size = Int64(count)
                let name = item.lastPathComponent
                switch area {
                case "Notes":
                    guard depth == 1, name.hasSuffix(".veritas.json") else { continue }
                    usage.notes.add(size)
                    guard let id = UUID(uuidString: String(name.dropLast(".veritas.json".count))),
                          active.contains(id), count <= 32 * 1024 * 1024 else { continue }
                    let links: [String]? = try autoreleasepool {
                        let bytes = try Data(contentsOf: item, options: .mappedIfSafe)
                        guard bytes.count == count else { return nil }
                        let doc = try decoder.decode(VeritasDocument.self, from: bytes)
                        guard doc.id == id, doc.deletedAt == nil, doc.layoutMode == .textDocument,
                              doc.isPrivateDocBoard != true else { return nil }
                        return Self.assetReferences(doc)
                    }
                    guard let links else { continue }
                    active.remove(id)
                    for link in links where VeritasLibraryStore.isContentAddressedAssetName(link) {
                        names[link, default: 0] += 1
                    }
                case "Collections":
                    if depth == 1, name.hasSuffix(".collection.json") { usage.collections.add(size) }
                case "Assets":
                    if depth == 1, VeritasLibraryStore.isContentAddressedAssetName(name) {
                        usage.shared.add(size)
                        sharedSizes[name] = size
                    } else { usage.otherAssets.add(size) }
                case "Stickers": usage.stickers.add(size)
                default: break
                }
            } catch {
                usage.skipped += 1
            }
        }
        usage.unscannedDocs = active.count
        for (name, references) in names {
            usage.docReferences += references
            if let size = sharedSizes[name] { usage.referenced.add(size) }
            else { usage.unmatched += 1 }
        }
        try Task.checkCancellation()
        guard !store.requiresRestoreRecovery else { throw Failure.unavailable }
        return usage
    }

    private(set) var unscannedDocs = 0
    private(set) var unmatched = 0

    private static func assetReferences(_ doc: VeritasDocument) -> [String] {
        var links = doc.images.map(\.assetFilename)
        links += doc.images.compactMap(\.markupFilename)
        links += doc.audioTracks.map(\.filename)
        links += (doc.docsPrivateBoards ?? []).flatMap(\.allAssetFilenames)
        links += (doc.docsFiles ?? []).map(\.assetFilename)
        links += (doc.docsSketches ?? []).map(\.drawingFilename)
        links += (doc.docsLinkCards ?? []).compactMap(\.thumbnailFilename)
        links += (doc.textBlocks ?? []).compactMap { $0.card?.backgroundFilename }
        links += [doc.textPageStyle?.coverFilename, doc.textPageStyle?.backdropFilename,
                  doc.coverSpec?.customImageFilename].compactMap { $0 }
        links += doc.pages.compactMap(\.pdfAssetFilename)
        links += doc.stickers.compactMap(\.customAssetFilename)
        links += doc.mediaEmbeds.compactMap(\.assetFilename)
        links += doc.mediaEmbeds.compactMap(\.thumbnailFilename)
        return links
    }
}

struct DocsLibraryUsageSheet: View {
    let store: VeritasLibraryStore
    let cards: [NoteCardSummary]
    @Environment(\.dismiss) private var dismiss
    @State private var ticket = UUID()
    @State private var report: DocsLibraryUsage?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if let report {
                    Section {
                        LabeledContent("Active Docs", value: report.docs.formatted())
                        LabeledContent("Other active notes", value: report.otherNotes.formatted())
                        LabeledContent("Notes in Trash", value: report.trash.formatted())
                    } header: { Text("Library") }
                    Section {
                        LabeledContent("Saved content", value: bytes(report.total)).font(.headline)
                        row("Note files", report.notes)
                        row("Collections", report.collections)
                        row("Shared assets", report.shared)
                        row("Other assets", report.otherAssets)
                        row("Stickers", report.stickers)
                    } header: { Text("On This iPad") } footer: {
                        Text("File sizes include Trash and media embedded in Collections. Indexes, caches, settings and external backups are excluded. These are saved file sizes, not provider quotas or free space.")
                    }
                    Section {
                        LabeledContent("References", value: report.docReferences.formatted())
                        row("Distinct shared files", report.referenced)
                        if report.unmatched > 0 {
                            LabeledContent("Names without a shared file", value: report.unmatched.formatted())
                        }
                    } header: { Text("Shared media in active Docs") } footer: {
                        Text("Repeated links count separately. Each matching file is already included once in Shared assets. Older per-note copies can also supply a link.")
                    }
                    if report.unscannedDocs > 0 || report.skipped > 0 {
                        Section {
                            LabeledContent("Docs without a reference scan", value: report.unscannedDocs.formatted())
                            LabeledContent("Skipped items", value: report.skipped.formatted())
                        } header: { Text("Partial results") } footer: {
                            Text("Some items were unavailable or could not be read safely. Docs over 32 MiB count toward saved sizes only.")
                        }
                    }
                } else if failed {
                    Text("Usage is unavailable. Try again when the Library is ready.")
                } else {
                    ProgressView("Measuring saved content…")
                }
            }
            .navigationTitle("Library Usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        report = nil
                        failed = false
                        ticket = UUID()
                    }
                    .disabled(report == nil && !failed)
                }
            }
            .task(id: ticket) {
                let token = ticket
                do {
                    let result = try await DocsLibraryUsage.measure(store: store, cards: cards)
                    guard ticket == token, !Task.isCancelled else { return }
                    report = result
                    failed = false
                } catch {
                    if token == ticket && !Task.isCancelled { failed = true }
                }
            }
        }
    }

    private func row(_ title: String, _ value: DocsLibraryUsage.Bucket) -> some View {
        LabeledContent(title, value: "\(value.count.formatted()) · \(bytes(value.bytes))")
            .monospacedDigit()
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
