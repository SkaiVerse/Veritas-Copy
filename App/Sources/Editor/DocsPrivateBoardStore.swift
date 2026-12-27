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

    /// Stages a brand-new Doc-owned private whiteboard as an immutable SHA-256 asset
    /// without writing anything to `Notes/` or `manifest.json`. The caller attaches
    /// the returned `DocsPrivateBoard` entry and `.whiteboard(entry.id)` block into
    /// a single parent Doc save.
    static func stageNew(title: String, store: VeritasLibraryStore) throws -> DocsPrivateBoard {
        let board = DocsPrivateBoardRules.makeInitialBoard(title: title)
        let data = try makeEncoder().encode(board)
        let payloadFilename = try store.importDeduplicatedAssetDataOrThrow(data, fileExtension: "json")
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

    /// Commits a revised private board draft into the parent Doc manifest using immutable
    /// SHA-256 asset staging. Rejects stale revisions, wrong owners, or removed entries
    /// without creating any standalone Library note.
    static func commit(
        _ draft: VeritasDocument,
        entry: DocsPrivateBoard,
        expectedRevision: Int,
        into parent: VeritasDocument,
        store: VeritasLibraryStore,
        previewData: Data? = nil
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
        guard boards[index].revision == expectedRevision else {
            throw DocsPrivateBoardError.staleRevision
        }
        var isolated = draft
        isolated.isPrivateDocBoard = true
        isolated.subjectId = nil
        isolated.modifiedAt = Date()
        let encoded = try makeEncoder().encode(isolated)
        let payloadFilename = try store.importDeduplicatedAssetDataOrThrow(encoded, fileExtension: "json")
        var previewFilename = boards[index].previewFilename
        if let previewData, !previewData.isEmpty {
            previewFilename = try store.importDeduplicatedAssetDataOrThrow(previewData, fileExtension: "png")
        }
        let refs = PDFAndExportManager.referencedAssetNames(in: isolated)
            .sorted()
            .map(DocsPrivateBoard.AssetRef.init)
        var next = boards[index]
        next.title = isolated.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? next.title : isolated.title
        next.revision += 1
        next.payloadFilename = payloadFilename
        next.previewFilename = previewFilename
        next.assetRefs = refs
        next.modifiedAt = isolated.modifiedAt
        boards[index] = next

        var updatedParent = parent
        updatedParent.docsPrivateBoards = boards
        updatedParent.modifiedAt = isolated.modifiedAt
        return (updatedParent, next)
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
}

/// Compact inline card for a Doc-owned private Whiteboard. Never queries Library summaries
/// and never falls back to a standalone Library board when payload data is unavailable.
struct DocsPrivateBoardCard: View {
    let entry: DocsPrivateBoard
    let parentID: UUID
    let store: VeritasLibraryStore
    let readOnly: Bool
    let open: () -> Void
    let manage: () -> Void

    private var payloadAvailable: Bool {
        entry.isSupportedSchema &&
            DocsPrivateBoardStore.resolveAssetURL(filename: entry.payloadFilename, parentID: parentID, store: store) != nil
    }

    private var preview: UIImage? {
        DocsPrivateBoardStore.previewImage(for: entry, parentID: parentID, store: store)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Label(entry.title, systemImage: "scribble.variable")
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text("Private")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                Spacer(minLength: 4)
                if !readOnly {
                    Button(payloadAvailable ? "Manage" : "Recover", action: manage)
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                }
            }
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
                            .fill(Color(uiColor: .secondarySystemBackground))
                        if let preview {
                            Image(uiImage: preview)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        } else {
                            VStack(spacing: 6) {
                                Image(systemName: "scribble.variable")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text("Tap to open private whiteboard")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Label("Open board", systemImage: "arrow.up.right")
                            .font(.caption.bold())
                            .padding(7)
                            .background(.regularMaterial, in: Capsule())
                            .padding(6)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open private whiteboard \(entry.title)")
                .accessibilityHint("Stored privately inside this Doc")
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
