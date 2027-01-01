import SwiftUI
import UIKit
import DocumentModel

/// R4: App-layer storage and preview adapter for Doc-owned private Whiteboards.
/// Never writes a board into `Notes/` or `manifest.json` and never falls through
/// to a standalone Library whiteboard when a private payload is missing.
enum DocsPrivateBoardStore {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func resolveAssetURL(filename: String, parentID: UUID, store: VeritasLibraryStore) -> URL? {
        let fm = FileManager.default
        let globalURL = store.assetsDirectory.appendingPathComponent(filename)
        if fm.fileExists(atPath: globalURL.path) { return globalURL }
        let noteURL = store.resolveAssetURL(filename: filename, noteID: parentID)
        if fm.fileExists(atPath: noteURL.path) { return noteURL }
        return nil
    }

    /// Never publish a filename that only exists with different bytes. The shared
    /// store reuses an existing content-addressed destination without reading it,
    /// so a corrupted or replaced file must fail before the parent or entry changes.
    static func verifyAssetData(_ data: Data, filename: String,
                                store: VeritasLibraryStore) throws -> String {
        let url = store.globalAssetURL(for: filename)
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              try Data(contentsOf: url, options: .mappedIfSafe) == data else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return filename
    }

    static func importVerifiedAssetData(_ data: Data, fileExtension: String,
                                        store: VeritasLibraryStore) throws -> String {
        let filename = try store.importDeduplicatedAssetDataOrThrow(data, fileExtension: fileExtension)
        return try verifyAssetData(data, filename: filename, store: store)
    }

    /// Stages a brand-new Doc-owned private whiteboard as an immutable SHA-256 asset
    /// without writing anything to `Notes/` or `manifest.json`. The caller attaches
    /// the returned `DocsPrivateBoard` entry and `.whiteboard(entry.id)` block into
    /// a single parent Doc save.
    static func stageNew(title: String, store: VeritasLibraryStore) throws -> DocsPrivateBoard {
        let board = DocsPrivateBoardRules.makeInitialBoard(title: title)
        let data = try makeEncoder().encode(board)
        let payloadFilename = try importVerifiedAssetData(data, fileExtension: "json", store: store)
        guard let url = resolveAssetURL(filename: payloadFilename, parentID: board.id, store: store),
              FileManager.default.isReadableFile(atPath: url.path) else {
            throw DocsPrivateBoardError.missingPayload
        }
        let refs = PDFAndExportManager.referencedAssetNames(in: board)
            .sorted()
            .map(DocsPrivateBoard.AssetRef.init)
        let now = Date()
        return DocsPrivateBoard(
            id: board.id,
            title: board.title,
            schemaVersion: DocsPrivateBoard.currentSchemaVersion,
            revision: 1,
            payloadFilename: payloadFilename,
            previewFilename: nil,
            assetRefs: refs,
            createdAt: now,
            modifiedAt: now
        )
    }

    /// Loads ONLY the private payload referenced by `entry`. Never falls through to
    /// `store.loadDocument(id:)` in the Library even if a same-UUID note existed.
    static func loadPayload(
        _ entry: DocsPrivateBoard,
        parentID: UUID,
        store: VeritasLibraryStore
    ) throws -> VeritasDocument {
        guard entry.isSupportedSchema else {
            throw DocsPrivateBoardError.unsupportedSchema(entry.schemaVersion)
        }
        guard let url = resolveAssetURL(filename: entry.payloadFilename, parentID: parentID, store: store) else {
            throw DocsPrivateBoardError.missingPayload
        }
        let data = try Data(contentsOf: url)
        try PDFAndExportManager.validateAsset(entry.payloadFilename, bytes: data)
        let decoded: VeritasDocument
        do {
            decoded = try makeDecoder().decode(VeritasDocument.self, from: data)
        } catch {
            throw DocsPrivateBoardError.corruptPayload
        }
        guard decoded.layoutMode == .whiteboard else {
            throw DocsPrivateBoardError.notWhiteboard
        }
        var isolated = decoded
        isolated.isPrivateDocBoard = true
        return isolated
    }

    /// Several blocks can refer to the same board. Only one can own this return address.
    static func hasPlacement(_ id: UUID, at source: TextBlockAddress, in parent: VeritasDocument) -> Bool {
        guard parent.id == source.noteID, parent.layoutMode == .textDocument, parent.deletedAt == nil,
              let blocks = parent.textBlocks?.filter({ $0.id == source.blockID }), blocks.count == 1,
              blocks[0].content == .whiteboard(id) else { return false }
        return (parent.docsPrivateBoards?.filter { $0.id == id }.count ?? 0) <= 1
    }

    /// A duplicated Doc has a fresh manifest ID but reuses immutable bytes until the first edit.
    /// Bind only the live draft to the new owner. Record bodies still use strict payload IDs.
    static func editorDraft(for entry: DocsPrivateBoard, parent: VeritasDocument,
                            store: VeritasLibraryStore) throws -> VeritasDocument {
        guard parent.layoutMode == .textDocument, parent.deletedAt == nil,
              let matches = parent.docsPrivateBoards?.filter({ $0.id == entry.id }),
              matches.count == 1, matches.first == entry else { throw DocsPrivateBoardError.wrongOwner }
        var draft = try loadPayload(entry, parentID: parent.id, store: store)
        guard draft.deletedAt == nil else { throw DocsPrivateBoardError.wrongOwner }
        draft.id = entry.id
        draft.subjectId = nil
        return draft
    }

    /// Commits a revised private board draft into the parent Doc manifest using immutable
    /// SHA-256 asset staging. Rejects stale revisions, wrong owners, or removed entries
    /// without creating any standalone Library note.
    /// - Parameters:
    ///   - previewData: Newly rendered PNG bytes when available.
    ///   - clearPreviewWhenEmpty: When `true` and `previewData == nil`, explicitly clears
    ///     `previewFilename` (used only when the board truly has no visible content).
    ///     When `false` and `previewData == nil`, retains the previous good preview.
    static func commit(
        _ draft: VeritasDocument,
        entry: DocsPrivateBoard,
        expectedRevision: Int,
        into parent: VeritasDocument,
        store: VeritasLibraryStore,
        previewData: Data? = nil,
        clearPreviewWhenEmpty: Bool = false
    ) throws -> (updatedParent: VeritasDocument, updatedEntry: DocsPrivateBoard) {
        guard entry.isSupportedSchema else {
            throw DocsPrivateBoardError.unsupportedSchema(entry.schemaVersion)
        }
        guard draft.layoutMode == .whiteboard else {
            throw DocsPrivateBoardError.notWhiteboard
        }
        guard var boards = parent.docsPrivateBoards,
              let index = boards.firstIndex(where: { $0.id == entry.id }) else {
            throw DocsPrivateBoardError.missingManifestEntry
        }
        guard draft.id == entry.id, draft.isPrivateDocBoard == true,
              draft.deletedAt == nil, parent.deletedAt == nil,
              parent.layoutMode == .textDocument else { throw DocsPrivateBoardError.wrongOwner }
        guard boards.filter({ $0.id == entry.id }).count == 1 else {
            throw DocsPrivateBoardError.duplicateBoardID
        }
        guard boards[index] == entry, entry.revision == expectedRevision,
              expectedRevision < Int.max else {
            throw DocsPrivateBoardError.staleRevision
        }
        var isolated = draft
        isolated.isPrivateDocBoard = true
        isolated.subjectId = nil
        isolated.modifiedAt = Date()
        let encoded = try makeEncoder().encode(isolated)
        let payloadFilename = try store.importDeduplicatedAssetDataOrThrow(encoded, fileExtension: "json")
        _ = try verifyAssetData(encoded, filename: payloadFilename, store: store)
        var nextPreviewFilename = boards[index].previewFilename
        if let previewData, !previewData.isEmpty {
            let previewFilename = try store.importDeduplicatedAssetDataOrThrow(previewData, fileExtension: "png")
            nextPreviewFilename = try verifyAssetData(previewData, filename: previewFilename, store: store)
        } else if clearPreviewWhenEmpty {
            nextPreviewFilename = nil
        }
        let refs = PDFAndExportManager.referencedAssetNames(in: isolated)
            .sorted()
            .map(DocsPrivateBoard.AssetRef.init)
        let extractedText = DocsPrivateBoardRules.extractSearchableText(from: isolated)
        var next = boards[index]
        next.title = isolated.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? next.title : isolated.title
        next.revision += 1
        next.payloadFilename = payloadFilename
        next.previewFilename = nextPreviewFilename
        next.assetRefs = refs
        next.searchableText = extractedText.isEmpty ? nil : extractedText
        next.modifiedAt = isolated.modifiedAt
        boards[index] = next

        var updatedParent = parent
        updatedParent.docsPrivateBoards = boards
        updatedParent.modifiedAt = isolated.modifiedAt
        return (updatedParent, next)
    }

    /// D02.2: Renders a bounded PNG preview of `board` fitted to its exact saved content
    /// bounds (including off-center ink, rotated shapes, tables, and mind maps).
    /// Returns `(nil, isEmpty: true)` when the board genuinely has zero visible content.
    static func renderPreviewPNG(
        for board: VeritasDocument,
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool = false,
        maxEdge: CGFloat = 560.0,
        parentID: UUID? = nil
    ) -> (png: Data?, isEmpty: Bool) {
        guard let image = renderPreviewUIImage(
            for: board,
            store: store,
            contentMatchesTheme: contentMatchesTheme,
            maxEdge: maxEdge, parentID: parentID
        ) else {
            return (nil, !DocsPrivateBoardRules.hasVisibleContent(in: board))
        }
        return (image.pngData(), false)
    }

    static func renderPreviewUIImage(
        for board: VeritasDocument,
        store: VeritasLibraryStore,
        contentMatchesTheme: Bool = false,
        maxEdge: CGFloat = 560.0,
        parentID: UUID? = nil,
        inlineDark: Bool? = nil
    ) -> UIImage? {
        guard let bounds = DocsPrivateBoardRules.contentBounds(in: board, padding: 32.0),
              bounds.width > 0, bounds.height > 0 else {
            return nil
        }
        let directory = store.assetDirectory(for: parentID ?? board.id)
        let photos = Set(board.images.map(\.assetFilename))
        for name in PDFAndExportManager.referencedAssetNames(in: board).subtracting(photos) {
            guard let file = DocsExportFiles.localAsset(name, directory: directory),
                  FileManager.default.isReadableFile(atPath: file.path) else { return nil }
        }
        let aspect = max(0.35, min(2.8, CGFloat(bounds.width / bounds.height)))
        let size: CGSize = inlineDark != nil ? CGSize(width: maxEdge, height: maxEdge * 9 / 16) : aspect >= 1.0
            ? CGSize(width: maxEdge, height: max(120, (maxEdge / aspect).rounded()))
            : CGSize(width: max(120, (maxEdge * aspect).rounded()), height: maxEdge)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        // Only the inline view gets a themed canvas. Stored assets keep their own paper.
        let isPaperDark = inlineDark ?? board.paperColor.isDarkPaper
        let bg = inlineDark.map { UIColor(white: $0 ? 0.07 : 0.99, alpha: 1) }
            ?? UIColor(rgba: board.paperColor.lightColor)
        var complete = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            bg.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            complete = CachedNoteThumbnailView.drawWhiteboardOverview(
                doc: board,
                cg: ctx.cgContext,
                size: size,
                store: store,
                isPaperDark: isPaperDark,
                contentMatchesTheme: contentMatchesTheme,
                privateOwner: parentID ?? board.id
            )
        }
        return complete ? image : nil
    }

    enum PreviewState {
        case available(UIImage)
        case empty
        case unavailable
        case unsupportedSchema(Int)
    }

    static func previewImage(
        for entry: DocsPrivateBoard,
        parentID: UUID,
        store: VeritasLibraryStore
    ) -> UIImage? {
        guard let name = entry.previewFilename, !name.isEmpty,
              let url = resolveAssetURL(filename: name, parentID: parentID, store: store),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return UIImage(data: data)
    }

    /// The current schema has no revision tag for a retained PNG. Only a
    /// bounded render of this immutable payload establishes current artwork.
    static func currentPreview(for entry: DocsPrivateBoard, parentID: UUID, store: VeritasLibraryStore,
                               contentMatchesTheme: Bool, inlineDark: Bool? = nil) -> PreviewState {
        guard let board = try? loadPayload(entry, parentID: parentID, store: store) else { return .unavailable }
        guard DocsPrivateBoardRules.hasVisibleContent(in: board) else { return .empty }
        guard PDFAndExportManager.referencedAssetNames(in: board) == Set(entry.assetRefs.map(\.assetFilename)),
              let image = renderPreviewUIImage(for: board, store: store, contentMatchesTheme: contentMatchesTheme,
                                               parentID: parentID, inlineDark: inlineDark)
        else { return .unavailable }
        return .available(image)
    }

    static func previewState(
        for entry: DocsPrivateBoard,
        parentID: UUID,
        store: VeritasLibraryStore
    ) -> PreviewState {
        guard entry.isSupportedSchema else {
            return .unsupportedSchema(entry.schemaVersion)
        }
        return currentPreview(for: entry, parentID: parentID, store: store, contentMatchesTheme: false)
    }
}

/// Compact inline card for a Doc-owned private Whiteboard. Never queries Library summaries
/// and never falls back to a standalone Library board when payload data is unavailable.
struct DocsPrivateBoardCard: View {
    private struct PreviewKey: Equatable {
        let id: UUID
        let revision: Int
        let payloadFilename: String
        let previewFilename: String?
        let owner: UUID
        let matchesTheme: Bool
        let inlineDark: Bool?
        let retry: Int
    }

    let entry: DocsPrivateBoard
    let parentID: UUID
    let store: VeritasLibraryStore
    var contentMatchesTheme: Bool = false
    var inlineDark: Bool? = nil
    let readOnly: Bool
    let open: () -> Void
    let manage: () -> Void

    @State private var retry = 0
    @State private var renderedPreview: (key: PreviewKey, state: DocsPrivateBoardStore.PreviewState)?

    private var previewKey: PreviewKey {
        PreviewKey(
            id: entry.id,
            revision: entry.revision,
            payloadFilename: entry.payloadFilename,
            previewFilename: entry.previewFilename, owner: parentID, matchesTheme: contentMatchesTheme, inlineDark: inlineDark, retry: retry
        )
    }

    private var payloadAvailable: Bool {
        entry.isSupportedSchema &&
            DocsPrivateBoardStore.resolveAssetURL(filename: entry.payloadFilename, parentID: parentID, store: store) != nil
    }

    private var currentRender: DocsPrivateBoardStore.PreviewState? {
        guard let renderedPreview, renderedPreview.key == previewKey else { return nil }
        return renderedPreview.state
    }

    private var preview: UIImage? {
        switch currentRender {
        case .available(let image)?: return image
        case .empty?: return nil
        default: return DocsPrivateBoardStore.previewImage(for: entry, parentID: parentID, store: store)
        }
    }

    static func startPrompt(for state: DocsPrivateBoardStore.PreviewState?, readOnly: Bool) -> String? {
        guard case .empty? = state else { return nil }
        return readOnly ? "Open empty whiteboard" : "Tap to start whiteboard"
    }

    private var startPrompt: String? {
        Self.startPrompt(for: currentRender, readOnly: readOnly)
    }

    private var previewStatus: String? {
        switch currentRender {
        case .available?: return nil
        case .empty?: return nil
        case nil: return "Updating preview"
        default: return preview == nil ? "Preview unavailable" : "Last saved preview"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            if inlineDark == nil || !payloadAvailable || currentRenderFailed || entry.title != "Whiteboard" {
                header
            }
            board
        }
        .padding(inlineDark == nil ? 10 : 0)
        .background {
            if inlineDark == nil {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial)
            }
        }
        .task(id: previewKey) {
            let key = previewKey
            guard payloadAvailable else { renderedPreview = (key, .unavailable); return }
            let captured = entry, owner = parentID, library = store, matches = contentMatchesTheme
            let result = await Task.detached(priority: .utility) {
                DocsPrivateBoardStore.currentPreview(for: captured, parentID: owner, store: library,
                                                     contentMatchesTheme: matches || key.inlineDark != nil,
                                                     inlineDark: key.inlineDark)
            }.value
            guard !Task.isCancelled, previewKey == key else { return }
            renderedPreview = (key, result)
        }
    }

    private var currentRenderFailed: Bool {
        if case .unavailable? = currentRender { return true }
        return false
    }

    private var header: some View {
            HStack(spacing: 6) {
                if entry.title != "Whiteboard" {
                    Label(entry.title, systemImage: "scribble.variable")
                        .font(.subheadline.bold())
                        .lineLimit(1)
                }
                Text("Private")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                Spacer(minLength: 4)
                if case .unavailable? = currentRender {
                    Button("Retry preview") { retry &+= 1 }.font(.caption)
                }
                if !readOnly {
                    Button(payloadAvailable ? "Manage" : "Recover", action: manage)
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                }
            }
    }

    @ViewBuilder private var board: some View {
            if !entry.isSupportedSchema {
                ContentUnavailableView(
                    "Update Required",
                    systemImage: "exclamationmark.triangle",
                    description: Text("Schema \(entry.schemaVersion) requires a newer version of Veritas.")
                )
                .frame(maxHeight: .infinity)
            } else if !payloadAvailable {
                ContentUnavailableView(
                    "Private board unavailable",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("This board belongs only to this Doc and its local payload could not be found.")
                )
                .frame(maxHeight: .infinity)
            } else {
                Button(action: open) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(inlineDark == nil ? Color(uiColor: .secondarySystemBackground) :
                                  Color.primary.opacity(0.04))
                        if let startPrompt {
                            Text(startPrompt)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding()
                        } else if let preview {
                            Image(uiImage: preview)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        } else {
                            Image(systemName: "scribble.variable")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if let previewStatus {
                            Text(previewStatus).font(.caption).padding(6).background(.regularMaterial, in: Capsule())
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if startPrompt == nil && inlineDark == nil {
                            Label("Open board", systemImage: "arrow.up.right")
                                .font(.caption.bold())
                                .padding(7)
                                .background(.regularMaterial, in: Capsule())
                                .padding(6)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open private whiteboard \(entry.title)")
                .accessibilityHint(Text(previewStatus ?? startPrompt ?? "Stored privately inside this Doc"))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.09))
                    .allowsHitTesting(false))
                .contextMenu {
                    Label("Private", systemImage: "lock")
                    if !readOnly { Button("Manage", action: manage) }
                }
            }
    }
}
