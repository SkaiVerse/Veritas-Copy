import SwiftUI
import UIKit
import PDFKit
import ImageIO
import DocumentModel

extension Notification.Name {
    static let veritasPageTagsDidChange = Notification.Name("VeritasPageTagsDidChange")
}

/// Slide-out Page & Embedded Media Manager drawer on the right edge.
/// Automatically locks page creation on Infinite Canvas whiteboards and surfaces Images, Stickers, and Article/Video embeds.
public struct PageManagerDrawer: View {
    @Binding public var document: VeritasDocument
    @Binding public var currentPageIndex: Int
    @Binding public var isPresented: Bool
    public let palette: VeritasThemePalette
    public let assetDirectory: URL?
    public let stickersDirectory: URL?
    public let onSelectPage: (Int) -> Void
    public let onJumpToCanvasRect: ((RectD) -> Void)?
    public let onSelectItemID: ((UUID, String) -> Void)?
    public let onSelectMediaItems: (([UUID], [UUID], [UUID], [UUID]) -> Void)?
    public let onClearItemSelection: (() -> Void)?
    public let selectedCanvasItemKey: String?
    public let selectedCanvasMediaKeys: Set<String>
    public let onSaveDocument: ((VeritasDocument) -> Void)?
    /// Called with the first page index that fell away whenever pages were
    /// removed, so the host can purge stale OCR/search rows for those pages.
    public let onPagesRemovedFrom: ((Int) -> Void)?
    public let onPushUndo: (() -> Void)?
    /// Called after any structural edit (reorder/delete/clear/paste) so the host
    /// can rebuild its stroke spatial index. Without this the canvas keeps
    /// rendering ink from stale index copies at pre-edit positions.
    public let onStructureChanged: ((VeritasDocument, Int?) -> Void)?
    public let backlinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]]
    public let onJumpToBacklink: ((VeritasLibraryStore.VeritasBacklinkReference) -> Void)?
    public let onOpenDeepLink: ((VeritasDeepLinkSource) -> Void)?
    public let onSelectExcerptTextBoxes: (([UUID]) -> Void)?
    public var drawerWidth: CGFloat = 260
    public var showTopHairline: Bool = false
    public var showBottomHairline: Bool = false
    public var onInteraction: (() -> Void)? = nil

    @State private var showBookmarksOnly = false
    @State private var isSelecting = false
    @State private var selectedPageIDs: Set<UUID> = []
    @State private var selectedMediaKeys: Set<String> = []
    @State private var pendingPDFAction: PendingPDFAction?
    @State private var showPDFScopeDialog = false
    @State private var editingTagPageID: UUID? = nil
    @State private var editingTagTarget: TagEditTarget? = nil
    @State private var customTagDraft = ""
    @State private var showBatchTagSheet = false
    @State private var batchTagDraft = ""
    @State private var isHandlingDrawerTap = false
    @State private var expandedPDFFolderIDs: Set<String> = []

    private enum FlattenedPageRow: Identifiable {
        case singlePage(VeritasPage, isInsideFolder: Bool)
        case pdfFolderHeader(folderID: String, displayName: String, assetFilename: String, pages: [VeritasPage], isExpanded: Bool)

        var id: String {
            switch self {
            case .singlePage(let page, _):
                return "page:\(page.id.uuidString)"
            case .pdfFolderHeader(let folderID, _, _, _, _):
                return "folder:\(folderID)"
            }
        }
    }

    private enum WhiteboardPDFEntry: Identifiable {
        case single(index: Int, page: VeritasPage, isInsideFolder: Bool)
        case folder(folderID: String, displayName: String, assetFilename: String, items: [(index: Int, page: VeritasPage)], isExpanded: Bool)

        var id: String {
            switch self {
            case .single(_, let page, _):
                return "wbpdf:\(page.id.uuidString)"
            case .folder(let folderID, _, _, _, _):
                return "wbfolder:\(folderID)"
            }
        }
    }

    private enum TagEditTarget: Equatable {
        case page(UUID)
        case image(UUID)
        case sticker(UUID)
        case media(UUID)
    }

    private enum PendingPDFAction {
        case copyPages([VeritasPage])
        case cutPages([VeritasPage], clearSelectionAfter: Bool)
        case deletePages([VeritasPage], clearSelectionAfter: Bool)
        case duplicatePages([VeritasPage])
        case clearPages([VeritasPage], clearSelectionAfter: Bool)
        case copyMedia(String)
        case cutMedia(String)
        case movePages(from: IndexSet, to: Int)
        case selectPages(pages: [VeritasPage], replaceExisting: Bool)
        case selectWhiteboardPDF(pages: [VeritasPage], clickedKey: String, replaceExisting: Bool)
        /// Infinite Canvas variants: pages of a shared imported PDF plus any
        /// other media keys from the same gesture (executed after the user
        /// picks This Page Only vs. Whole PDF Document).
        case copyWhiteboardPDF([VeritasPage], Set<String>)
        case cutWhiteboardPDF([VeritasPage], Set<String>, clearSelectionAfter: Bool)
        case deleteWhiteboardPDF([VeritasPage], Set<String>, clearSelectionAfter: Bool)
        case duplicateWhiteboardPDF([VeritasPage], Set<String>)
    }

    public init(
        document: Binding<VeritasDocument>,
        currentPageIndex: Binding<Int>,
        isPresented: Binding<Bool>,
        palette: VeritasThemePalette,
        assetDirectory: URL? = nil,
        stickersDirectory: URL? = nil,
        onSelectPage: @escaping (Int) -> Void,
        onJumpToCanvasRect: ((RectD) -> Void)? = nil,
        onSelectItemID: ((UUID, String) -> Void)? = nil,
        onSelectMediaItems: (([UUID], [UUID], [UUID], [UUID]) -> Void)? = nil,
        onClearItemSelection: (() -> Void)? = nil,
        selectedCanvasItemKey: String? = nil,
        selectedCanvasMediaKeys: Set<String> = [],
        onSaveDocument: ((VeritasDocument) -> Void)? = nil,
        onPushUndo: (() -> Void)? = nil,
        onPagesRemovedFrom: ((Int) -> Void)? = nil,
        onStructureChanged: ((VeritasDocument, Int?) -> Void)? = nil,
        backlinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]] = [:],
        onJumpToBacklink: ((VeritasLibraryStore.VeritasBacklinkReference) -> Void)? = nil,
        onOpenDeepLink: ((VeritasDeepLinkSource) -> Void)? = nil,
        onSelectExcerptTextBoxes: (([UUID]) -> Void)? = nil,
        drawerWidth: CGFloat = 260,
        showTopHairline: Bool = false,
        showBottomHairline: Bool = false,
        onInteraction: (() -> Void)? = nil
    ) {
        self._document = document
        self._currentPageIndex = currentPageIndex
        self._isPresented = isPresented
        self.palette = palette
        self.assetDirectory = assetDirectory
        self.stickersDirectory = stickersDirectory
        self.onSelectPage = onSelectPage
        self.onJumpToCanvasRect = onJumpToCanvasRect
        self.onSelectItemID = onSelectItemID
        self.onSelectMediaItems = onSelectMediaItems
        self.onClearItemSelection = onClearItemSelection
        self.selectedCanvasItemKey = selectedCanvasItemKey
        self.selectedCanvasMediaKeys = selectedCanvasMediaKeys
        self.onSaveDocument = onSaveDocument
        self.onPushUndo = onPushUndo
        self.onPagesRemovedFrom = onPagesRemovedFrom
        self.onStructureChanged = onStructureChanged
        self.backlinksByPage = backlinksByPage
        self.onJumpToBacklink = onJumpToBacklink
        self.onOpenDeepLink = onOpenDeepLink
        self.onSelectExcerptTextBoxes = onSelectExcerptTextBoxes
        self.drawerWidth = drawerWidth
        self.showTopHairline = showTopHairline
        self.showBottomHairline = showBottomHairline
        self.onInteraction = onInteraction
    }

    private var effectiveCanvasMediaKeys: Set<String> {
        var keys = selectedCanvasMediaKeys
        if let single = selectedCanvasItemKey {
            keys.insert(single)
        }
        return keys
    }

    private var isWhiteboard: Bool { document.layoutMode == .whiteboard }

    private var displayedPages: [VeritasPage] {
        let enumerated = document.pages
        if showBookmarksOnly {
            return enumerated.filter { $0.isBookmarked }
        }
        return enumerated
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                if isSelecting {
                    Button("Done") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isSelecting = false
                            selectedPageIDs.removeAll()
                            selectedMediaKeys.removeAll()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accentBlue)
                }
                Text(isWhiteboard ? "Canvas Media" : "Pages (\(document.pages.count))")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Spacer()
                if !isWhiteboard && !isSelecting {
                    Button {
                        showBookmarksOnly.toggle()
                    } label: {
                        Image(systemName: showBookmarksOnly ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(showBookmarksOnly ? palette.accentBlue : palette.secondaryText)
                    }
                    Button {
                        onPushUndo?()
                        let sz = document.paperSize.pointSize
                        let newPage = VeritasPage(index: document.pages.count, width: sz.width, height: sz.height)
                        document.pages.append(newPage)
                        onSaveDocument?(document)
                    } label: {
                        Image(systemName: "plus.rectangle.on.rectangle")
                            .foregroundStyle(palette.accentBlue)
                    }
                }
                Menu {
                    if !isSelecting {
                        Button {
                            isSelecting = true
                        } label: {
                            Label("Select", systemImage: "checkmark.circle")
                        }
                        Button {
                            isSelecting = true
                            selectAllItems()
                        } label: {
                            Label("Select All", systemImage: "checkmark.circle.fill")
                        }
                        Button {
                            pasteClipboard()
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                        }
                        .disabled(!PageManagerClipboard.shared.hasContent)
                    } else {
                        Button {
                            selectAllItems()
                        } label: {
                            Label("Select All", systemImage: "checkmark.circle.fill")
                        }
                        Button {
                            copySelection()
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        Button {
                            cutSelection()
                        } label: {
                            Label("Cut", systemImage: "scissors")
                        }
                        Button {
                            pasteClipboard()
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                        }
                        .disabled(!PageManagerClipboard.shared.hasContent)
                        Button {
                            duplicateSelection()
                        } label: {
                            Label("Duplicate", systemImage: "plus.square.on.square")
                        }
                        if !selectedPageIDs.isEmpty {
                            Button {
                                batchTagDraft = ""
                                showBatchTagSheet = true
                            } label: {
                                Label("Tag Selected Pages...", systemImage: "number")
                            }
                        }
                        Button(role: .destructive) {
                            clearSelection()
                        } label: {
                            Label("Clear", systemImage: "eraser")
                        }
                        Button(role: .destructive) {
                            deleteSelection()
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: isSelecting ? "ellipsis.circle.fill" : "ellipsis.circle")
                        .foregroundStyle(palette.secondaryText)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isPresented = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().overlay(palette.cardBorder)

            ScrollViewReader { scrollProxy in
            List {
                if !isWhiteboard {
                    Section("Pages") {
                        let pageYOffsets = computePageYOffsets()
                        // One pass over the document builds per-page content for
                        // every row. Previously each row re-scanned all strokes
                        // (and each thumbnail re-scanned again), which made the
                        // drawer scale with pages × strokes.
                        let pageContent = computePageContent()
                        let rows = buildFlattenedPageRows()
                        ForEach(rows) { row in
                            switch row {
                            case .pdfFolderHeader(let folderID, let displayName, _, let folderPages, let isExpanded):
                                pdfFolderHeaderRow(
                                    folderID: folderID,
                                    displayName: displayName,
                                    pages: folderPages,
                                    isExpanded: isExpanded
                                )
                            case .singlePage(let page, let isInsideFolder):
                                pageRowView(
                                    page: page,
                                    yOffsets: pageYOffsets,
                                    pageContent: pageContent,
                                    isInsideFolder: isInsideFolder
                                )
                            }
                        }
                        .onMove { from, to in
                            requestMovePagesFromFlattened(from: from, to: to, rows: rows)
                        }
                        .onAppear {
                            prewarmVisiblePageThumbnails(pageContent: pageContent, yOffsets: pageYOffsets)
                        }
                    }
                } else {
                    Section {
                        Label("Infinite Whiteboard Canvas", systemImage: "scribble.variable")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .listRowBackground(palette.cardBackground)
                }

                let linkedImageExcerpts = document.images.filter { $0.deepLinkSource != nil }
                let linkedTextExcerpts = document.textBoxes.filter { $0.deepLinkSource != nil }
                let linkedExcerptCount = linkedImageExcerpts.count + linkedTextExcerpts.count

                if linkedExcerptCount > 0 {
                    Section("Linked Excerpts (\(linkedExcerptCount))") {
                        ForEach(linkedImageExcerpts) { img in
                            if let link = img.deepLinkSource {
                                let imgURL = assetDirectory.map { PDFAndExportManager.resolveAssetURL(filename: img.assetFilename, assetDirectory: $0) }
                                let locLabel = isWhiteboard ? "Canvas" : "Page \(img.pageIndex + 1)"
                                let baseSub = "From \(link.sourceNoteTitle) • p.\(link.sourcePageIndex + 1) • \(locLabel)"
                                let sub = img.tags.isEmpty ? baseSub : "\(img.tags.joined(separator: " ")) • \(baseSub)"
                                mediaRow(
                                    icon: "photo.badge.arrow.down",
                                    thumbnail: nil,
                                    asyncThumbKey: imgURL.map { "img|\($0.path)" },
                                    asyncThumbURL: imgURL,
                                    deepLinkSource: link,
                                    title: "Visual Excerpt",
                                    subtitle: sub,
                                    tags: img.tags,
                                    rect: img.rect,
                                    selectionKey: "image:\(img.id.uuidString)",
                                    onTap: {
                                        isHandlingDrawerTap = true
                                        onSelectItemID?(img.id, "image")
                                        onJumpToCanvasRect?(img.rect)
                                        DispatchQueue.main.async { isHandlingDrawerTap = false }
                                    },
                                    onDelete: {
                                        let key = "image:\(img.id.uuidString)"
                                        onPushUndo?()
                                        document.images.removeAll { $0.id == img.id }
                                        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                                        selectedMediaKeys.remove(key)
                                        finishMutation()
                                    },
                                    onEditTag: {
                                        customTagDraft = ""
                                        editingTagTarget = .image(img.id)
                                    }
                                )
                                .popover(isPresented: Binding(
                                    get: { editingTagTarget == .image(img.id) },
                                    set: { if !$0 && editingTagTarget == .image(img.id) { editingTagTarget = nil } }
                                )) {
                                    tagPopoverView(for: .image(img.id))
                                }
                            }
                        }
                        ForEach(linkedTextExcerpts) { box in
                            if let link = box.deepLinkSource {
                                let cleaned = box.text
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                    .replacingOccurrences(of: "\n", with: " ")
                                let previewTitle = cleaned.isEmpty ? "Text Excerpt" : cleaned
                                let locLabel = isWhiteboard ? "Canvas" : "Page \(box.pageIndex + 1)"
                                mediaRow(
                                    icon: "text.quote",
                                    deepLinkSource: link,
                                    title: previewTitle,
                                    subtitle: "From \(link.sourceNoteTitle) • p.\(link.sourcePageIndex + 1) • \(locLabel)",
                                    rect: box.rect,
                                    selectionKey: "textbox:\(box.id.uuidString)",
                                    onTap: {
                                        isHandlingDrawerTap = true
                                        onSelectItemID?(box.id, "textbox")
                                        onJumpToCanvasRect?(box.rect)
                                        DispatchQueue.main.async { isHandlingDrawerTap = false }
                                    },
                                    onDelete: {
                                        let key = "textbox:\(box.id.uuidString)"
                                        onPushUndo?()
                                        document.textBoxes.removeAll { $0.id == box.id }
                                        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                                        selectedMediaKeys.remove(key)
                                        finishMutation()
                                    }
                                )
                            }
                        }
                    }
                }

                let regularImages = document.images.filter { $0.deepLinkSource == nil }
                let whiteboardPDFPages = isWhiteboard
                    ? document.pages.enumerated().filter { $0.element.pdfAssetFilename != nil }
                    : []
                let mediaCount = whiteboardPDFPages.count + regularImages.count + document.stickers.count + document.mediaEmbeds.count

                Section("Embedded Media (\(mediaCount))") {
                    if mediaCount == 0 {
                        Text("No embedded PDFs, photos, stickers, articles, or videos yet.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .listRowBackground(palette.cardBackground)
                    } else {
                        let wbEntries = buildWhiteboardPDFEntries(whiteboardPDFPages)
                        ForEach(wbEntries) { entry in
                            switch entry {
                            case .folder(let folderID, let displayName, _, let items, let isExpanded):
                                whiteboardPDFFolderHeaderRow(
                                    folderID: folderID,
                                    displayName: displayName,
                                    items: items,
                                    isExpanded: isExpanded
                                )
                            case .single(let idx, let pdfPage, let isInsideFolder):
                                let pdfRect = whiteboardPDFRect(for: pdfPage)
                                let pdfURL: URL? = {
                                    guard let assetDirectory, let filename = pdfPage.pdfAssetFilename else { return nil }
                                    return PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
                                }()
                                let pdfPageIdx = pdfPage.pdfPageIndex ?? idx
                                let titlePrefix = isInsideFolder ? "Page \(pdfPageIdx + 1)" : "PDF Page \(pdfPageIdx + 1)"
                                let tagSubtitle = pdfPage.tags.isEmpty
                                    ? "\(Int(pdfPage.width.rounded()))×\(Int(pdfPage.height.rounded())) • Tap to select"
                                    : "\(pdfPage.tags.joined(separator: " ")) • \(Int(pdfPage.width.rounded()))×\(Int(pdfPage.height.rounded()))"
                                mediaRow(
                                    icon: "doc.richtext",
                                    asyncThumbKey: pdfURL.map { "wbpdf|\($0.path)#\(pdfPageIdx)" },
                                    asyncPDFURL: pdfURL,
                                    asyncPDFPageIndex: pdfPageIdx,
                                    title: titlePrefix,
                                    subtitle: tagSubtitle,
                                    tags: pdfPage.tags,
                                    rect: pdfRect,
                                    selectionKey: "pdf:\(pdfPage.id.uuidString)",
                                    onTap: {
                                        isHandlingDrawerTap = true
                                        onSelectItemID?(pdfPage.id, "pdf")
                                        onJumpToCanvasRect?(pdfRect)
                                        DispatchQueue.main.async { isHandlingDrawerTap = false }
                                    },
                                    onDelete: {
                                        deleteMediaWithPDFScope(keys: ["pdf:\(pdfPage.id.uuidString)"])
                                    },
                                    onEditTag: {
                                        customTagDraft = ""
                                        editingTagPageID = pdfPage.id
                                    }
                                )
                                .padding(.leading, isInsideFolder ? 14 : 0)
                                .popover(isPresented: Binding(
                                    get: { isWhiteboard && editingTagPageID == pdfPage.id },
                                    set: { if !$0 && editingTagPageID == pdfPage.id { editingTagPageID = nil } }
                                )) {
                                    pageTagPopoverView(for: pdfPage.id)
                                }
                            }
                        }
                        ForEach(Array(regularImages.enumerated()), id: \.element.id) { idx, img in
                            let imgURL = assetDirectory.map { PDFAndExportManager.resolveAssetURL(filename: img.assetFilename, assetDirectory: $0) }
                            let imgBaseSub = isWhiteboard ? "Canvas Image • Tap to jump" : "Page \(img.pageIndex + 1) • Tap to jump"
                            let imgSub = img.tags.isEmpty ? imgBaseSub : "\(img.tags.joined(separator: " ")) • \(imgBaseSub)"
                            mediaRow(
                                icon: "photo",
                                thumbnail: nil,
                                asyncThumbKey: imgURL.map { "img|\($0.path)" },
                                asyncThumbURL: imgURL,
                                title: "Image \(idx + 1)",
                                subtitle: imgSub,
                                tags: img.tags,
                                rect: img.rect,
                                selectionKey: "image:\(img.id.uuidString)",
                                onTap: {
                                    isHandlingDrawerTap = true
                                    onSelectItemID?(img.id, "image")
                                    onJumpToCanvasRect?(img.rect)
                                    DispatchQueue.main.async { isHandlingDrawerTap = false }
                                },
                                onDelete: {
                                    let key = "image:\(img.id.uuidString)"
                                    onPushUndo?()
                                    document.images.removeAll { $0.id == img.id }
                                    UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                                    selectedMediaKeys.remove(key)
                                    finishMutation()
                                },
                                onEditTag: {
                                    customTagDraft = ""
                                    editingTagTarget = .image(img.id)
                                }
                            )
                            .popover(isPresented: Binding(
                                get: { editingTagTarget == .image(img.id) },
                                set: { if !$0 && editingTagTarget == .image(img.id) { editingTagTarget = nil } }
                            )) {
                                tagPopoverView(for: .image(img.id))
                            }
                        }
                        ForEach(document.stickers) { st in
                            let stURL: URL? = st.customAssetFilename.flatMap { fn in
                                let a = assetDirectory.map { PDFAndExportManager.resolveAssetURL(filename: fn, assetDirectory: $0) }
                                if let a, FileManager.default.fileExists(atPath: a.path) { return a }
                                return stickersDirectory?.appendingPathComponent(fn)
                            }
                            let stBaseSub = isWhiteboard ? "Sticker on Canvas" : "Sticker • Page \(st.pageIndex + 1)"
                            let stSub = st.tags.isEmpty ? stBaseSub : "\(st.tags.joined(separator: " ")) • \(stBaseSub)"
                            mediaRow(
                                icon: "sparkles",
                                thumbnail: nil,
                                asyncThumbKey: stURL.map { "st|\($0.path)" },
                                asyncThumbURL: stURL,
                                title: st.stickerKind.replacingOccurrences(of: "_", with: " ").capitalized,
                                subtitle: stSub,
                                tags: st.tags,
                                rect: st.rect,
                                selectionKey: "sticker:\(st.id.uuidString)",
                                onTap: {
                                    isHandlingDrawerTap = true
                                    onSelectItemID?(st.id, "sticker")
                                    onJumpToCanvasRect?(st.rect)
                                    DispatchQueue.main.async { isHandlingDrawerTap = false }
                                },
                                onDelete: {
                                    onPushUndo?()
                                    document.stickers.removeAll { $0.id == st.id }
                                    UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                                    finishMutation()
                                },
                                onEditTag: {
                                    customTagDraft = ""
                                    editingTagTarget = .sticker(st.id)
                                }
                            )
                            .popover(isPresented: Binding(
                                get: { editingTagTarget == .sticker(st.id) },
                                set: { if !$0 && editingTagTarget == .sticker(st.id) { editingTagTarget = nil } }
                            )) {
                                tagPopoverView(for: .sticker(st.id))
                            }
                        }
                        ForEach(document.mediaEmbeds) { emb in
                            let embURL = emb.thumbnailFilename.flatMap { fn in
                                assetDirectory.map { PDFAndExportManager.resolveAssetURL(filename: fn, assetDirectory: $0) }
                            }
                            let embBaseSub = emb.kind == .webArticle ? (emb.urlString ?? "Web Article") : "Video"
                            let embSub = emb.tags.isEmpty ? embBaseSub : "\(emb.tags.joined(separator: " ")) • \(embBaseSub)"
                            mediaRow(
                                icon: emb.kind == .webArticle ? "globe" : "play.rectangle.fill",
                                thumbnail: nil,
                                asyncThumbKey: embURL.map { "emb|\($0.path)" },
                                asyncThumbURL: embURL,
                                title: emb.title,
                                subtitle: embSub,
                                tags: emb.tags,
                                rect: emb.rect,
                                selectionKey: "media:\(emb.id.uuidString)",
                                onTap: {
                                    isHandlingDrawerTap = true
                                    onSelectItemID?(emb.id, "media")
                                    onJumpToCanvasRect?(emb.rect)
                                    DispatchQueue.main.async { isHandlingDrawerTap = false }
                                },
                                onDelete: {
                                    NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([emb.id]))
                                    onPushUndo?()
                                    document.mediaEmbeds.removeAll { $0.id == emb.id }
                                    UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
                                    finishMutation()
                                },
                                onEditTag: {
                                    customTagDraft = ""
                                    editingTagTarget = .media(emb.id)
                                }
                            )
                            .popover(isPresented: Binding(
                                get: { editingTagTarget == .media(emb.id) },
                                set: { if !$0 && editingTagTarget == .media(emb.id) { editingTagTarget = nil } }
                            )) {
                                tagPopoverView(for: .media(emb.id))
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onChange(of: effectiveCanvasMediaKeys) { oldKeys, newKeys in
                guard isPresented, !isHandlingDrawerTap, !newKeys.isEmpty else { return }
                if isSelecting {
                    selectedMediaKeys = newKeys
                }
                let focusKey = newKeys.subtracting(oldKeys).sorted().first ?? newKeys.sorted().first
                if let focusKey {
                    if let pdfID = uuid(from: focusKey, prefix: "pdf:"),
                       let pdfPage = document.pages.first(where: { $0.id == pdfID }),
                       let assetName = pdfPage.pdfAssetFilename {
                        let wbFolderID = "wb:\(assetName)"
                        if !expandedPDFFolderIDs.contains(wbFolderID) {
                            expandedPDFFolderIDs.insert(wbFolderID)
                        }
                    }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            scrollProxy.scrollTo(focusKey, anchor: .center)
                        }
                    }
                }
            }
            }
        }
        .frame(width: drawerWidth)
        .background(palette.sidebarBackground)
        .overlay(Rectangle().fill(palette.cardBorder).frame(width: 1), alignment: .leading)
        .overlay(
            showTopHairline ? Rectangle().fill(palette.cardBorder).frame(height: 1) : nil,
            alignment: .top
        )
        .overlay(
            showBottomHairline ? Rectangle().fill(palette.cardBorder).frame(height: 1) : nil,
            alignment: .bottom
        )
        .shadow(color: .black.opacity(0.28), radius: 14, x: -6)
        .simultaneousGesture(
            TapGesture().onEnded {
                onInteraction?()
            }
        )
        .confirmationDialog(
            pendingPDFDialogTitle,
            isPresented: $showPDFScopeDialog,
            titleVisibility: .visible
        ) {
            Button(pendingPDFSingleScopeLabel) {
                executePendingPDFAction(entirePDF: false)
            }
            Button("Whole PDF Document (\(pendingPDFPageCount) Pages)") {
                executePendingPDFAction(entirePDF: true)
            }
            Button("Cancel", role: .cancel) {
                pendingPDFAction = nil
            }
        } message: {
            Text(pendingPDFDialogMessage)
        }
        .alert("Tag Selected Pages", isPresented: $showBatchTagSheet) {
            TextField("#formula, #exam, #doubt", text: $batchTagDraft)
            Button("Add Tag") {
                addTag(batchTagDraft, toPageIDs: selectedPageIDs)
                batchTagDraft = ""
            }
            Button("Cancel", role: .cancel) {
                batchTagDraft = ""
            }
        } message: {
            Text("Apply a page tag to \(selectedPageIDs.count) selected page\(selectedPageIDs.count == 1 ? "" : "s").")
        }
    }

    @ViewBuilder
    private func pageTagPopoverView(for pageID: UUID) -> some View {
        tagPopoverView(for: .page(pageID))
    }

    @ViewBuilder
    private func tagPopoverView(for target: TagEditTarget) -> some View {
        let currentTags = tagsForTarget(target)
        let presets = ["#formula", "#exam", "#doubt", "#important", "#definition", "#review"]
        let heading: String = {
            switch target {
            case .page: return "Page Tags"
            case .image: return "Image Tags"
            case .sticker: return "Sticker Tags"
            case .media: return "Media Tags"
            }
        }()
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.headline)
                .foregroundStyle(palette.primaryText)

            HStack(spacing: 6) {
                TextField("#custom_tag", text: $customTagDraft)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit {
                        addTag(customTagDraft, toTarget: target)
                        customTagDraft = ""
                    }
                Button("Add") {
                    addTag(customTagDraft, toTarget: target)
                    customTagDraft = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(VeritasLibraryStore.normalizePageTag(customTagDraft) == nil)
            }

            Text("Quick Tags")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondaryText)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(presets, id: \.self) { tag in
                    let active = currentTags.contains(tag)
                    Button {
                        toggleTag(tag, target: target)
                    } label: {
                        Text(tag)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? palette.accentBadgeForeground : palette.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? palette.accentBadgeBackground : palette.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            let customCurrent = currentTags.filter { !presets.contains($0) }
            if !customCurrent.isEmpty {
                Divider()
                Text("Custom Tags")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(customCurrent, id: \.self) { tag in
                            Button {
                                toggleTag(tag, target: target)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tag)
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(palette.accentBadgeBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func tagsForTarget(_ target: TagEditTarget) -> [String] {
        switch target {
        case .page(let id):
            return document.pages.first(where: { $0.id == id })?.tags ?? []
        case .image(let id):
            return document.images.first(where: { $0.id == id })?.tags ?? []
        case .sticker(let id):
            return document.stickers.first(where: { $0.id == id })?.tags ?? []
        case .media(let id):
            return document.mediaEmbeds.first(where: { $0.id == id })?.tags ?? []
        }
    }

    private func toggleTag(_ raw: String, target: TagEditTarget) {
        guard let normalized = VeritasLibraryStore.normalizePageTag(raw) else { return }
        onPushUndo?()
        var changed = false
        switch target {
        case .page(let id):
            if let idx = document.pages.firstIndex(where: { $0.id == id }) {
                if let existing = document.pages[idx].tags.firstIndex(of: normalized) {
                    document.pages[idx].tags.remove(at: existing)
                } else {
                    document.pages[idx].tags.append(normalized)
                }
                changed = true
            }
        case .image(let id):
            if let idx = document.images.firstIndex(where: { $0.id == id }) {
                if let existing = document.images[idx].tags.firstIndex(of: normalized) {
                    document.images[idx].tags.remove(at: existing)
                } else {
                    document.images[idx].tags.append(normalized)
                }
                changed = true
            }
        case .sticker(let id):
            if let idx = document.stickers.firstIndex(where: { $0.id == id }) {
                if let existing = document.stickers[idx].tags.firstIndex(of: normalized) {
                    document.stickers[idx].tags.remove(at: existing)
                } else {
                    document.stickers[idx].tags.append(normalized)
                }
                changed = true
            }
        case .media(let id):
            if let idx = document.mediaEmbeds.firstIndex(where: { $0.id == id }) {
                if let existing = document.mediaEmbeds[idx].tags.firstIndex(of: normalized) {
                    document.mediaEmbeds[idx].tags.remove(at: existing)
                } else {
                    document.mediaEmbeds[idx].tags.append(normalized)
                }
                changed = true
            }
        }
        guard changed else { return }
        document.modifiedAt = Date()
        onSaveDocument?(document)
        NotificationCenter.default.post(name: .veritasPageTagsDidChange, object: document.id)
    }

    private func addTag(_ raw: String, toTarget target: TagEditTarget) {
        guard let normalized = VeritasLibraryStore.normalizePageTag(raw) else { return }
        if !tagsForTarget(target).contains(normalized) {
            toggleTag(normalized, target: target)
        }
    }

    private func addTag(_ raw: String, toPageIDs pageIDs: Set<UUID>) {
        guard let normalized = VeritasLibraryStore.normalizePageTag(raw), !pageIDs.isEmpty else { return }
        onPushUndo?()
        var changed = false
        for idx in document.pages.indices where pageIDs.contains(document.pages[idx].id) {
            if !document.pages[idx].tags.contains(normalized) {
                document.pages[idx].tags.append(normalized)
                changed = true
            }
        }
        if changed {
            document.modifiedAt = Date()
            onSaveDocument?(document)
            NotificationCenter.default.post(name: .veritasPageTagsDidChange, object: document.id)
        }
    }

    private func mediaRow(
        icon: String,
        thumbnail: UIImage? = nil,
        asyncThumbKey: String? = nil,
        asyncThumbURL: URL? = nil,
        asyncPDFURL: URL? = nil,
        asyncPDFPageIndex: Int? = nil,
        deepLinkSource: VeritasDeepLinkSource? = nil,
        title: String,
        subtitle: String,
        tags: [String] = [],
        rect: RectD,
        selectionKey: String,
        onTap: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onEditTag: (() -> Void)? = nil
    ) -> some View {
        let isSelected = selectedMediaKeys.contains(selectionKey)
        let isHighlighted = isSelected || (!isSelecting && effectiveCanvasMediaKeys.contains(selectionKey))
        return HStack(spacing: 8) {
            Button {
                if isSelecting {
                    handleSelectingTapMedia(selectionKey)
                } else {
                    onTap()
                }
            } label: {
                HStack(spacing: 8) {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 28, height: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white, palette.accentBlue)
                                }
                            }
                    } else if let asyncThumbKey, let asyncPDFURL, let asyncPDFPageIndex {
                        AsyncDrawerPDFThumb(
                            cacheKey: asyncThumbKey,
                            pdfURL: asyncPDFURL,
                            pageIndex: asyncPDFPageIndex,
                            fallbackIcon: icon,
                            accentColor: palette.accentBlue,
                            isSelected: isSelected
                        )
                    } else if let asyncThumbKey, let asyncThumbURL {
                        AsyncDrawerFileThumb(
                            cacheKey: asyncThumbKey,
                            fileURL: asyncThumbURL,
                            fallbackIcon: icon,
                            accentColor: palette.accentBlue,
                            isSelected: isSelected
                        )
                    } else {
                        Image(systemName: icon)
                            .foregroundStyle(palette.accentBlue)
                            .frame(width: 28, height: 28)
                            .background(palette.accentBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white, palette.accentBlue)
                                }
                            }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                        if !tags.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(tags.prefix(3), id: \.self) { tag in
                                    Text(tag)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(palette.accentBadgeForeground)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.accentBadgeBackground, in: Capsule())
                                }
                                if tags.count > 3 {
                                    Text("+\(tags.count - 3)")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(palette.secondaryText)
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isSelecting {
                if let deepLinkSource, let onOpenDeepLink {
                    Button {
                        onInteraction?()
                        onOpenDeepLink(deepLinkSource)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accentBlue)
                    }
                    .buttonStyle(.plain)
                    .help("Jump to source p.\(deepLinkSource.sourcePageIndex + 1)")
                }
                if let onEditTag {
                    Button {
                        onEditTag()
                    } label: {
                        Image(systemName: tags.isEmpty ? "number.circle" : "number.circle.fill")
                            .font(.caption)
                            .foregroundStyle(tags.isEmpty ? palette.secondaryText : palette.accentBlue)
                    }
                    .buttonStyle(.plain)
                }
                Button(role: .destructive) {
                    // Undo is owned by the row's onDelete handler (which also
                    // defers it until a PDF scope choice is made).
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .id(selectionKey)
        .listRowBackground(isHighlighted ? palette.sidebarSelectedRow : palette.cardBackground)
        .contextMenu {
            if let onEditTag {
                Button {
                    onEditTag()
                } label: {
                    Label("Tag Page...", systemImage: "number")
                }
            }
            Button {
                selectMediaWithPDFScope(key: selectionKey, replaceExisting: true, fromContextMenu: true)
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            if let deepLinkSource, let onOpenDeepLink {
                Button {
                    onInteraction?()
                    onOpenDeepLink(deepLinkSource)
                } label: {
                    Label("Jump to Source", systemImage: "arrow.up.right.square")
                }
            }
            Button {
                copyMediaWithPDFScope(keys: [selectionKey], fromContextMenu: true)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            Button {
                cutMediaWithPDFScope(keys: [selectionKey], fromContextMenu: true)
            } label: {
                Label("Cut", systemImage: "scissors")
            }
            Button {
                pasteClipboard()
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
            }
            .disabled(!PageManagerClipboard.shared.hasContent)
            Button {
                duplicateMediaWithPDFScope(keys: [selectionKey], fromContextMenu: true)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                if selectionKey.hasPrefix("pdf:") {
                    deleteMediaWithPDFScope(keys: [selectionKey], fromContextMenu: true)
                } else {
                    onDelete()
                    selectedMediaKeys.remove(selectionKey)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Page & Media Actions

    private func finishMutation(newCurrentPage: Int? = nil) {
        reindexPages()
        if let newCurrentPage {
            currentPageIndex = max(0, min(newCurrentPage, max(0, document.pages.count - 1)))
        }
        document.modifiedAt = Date()
        onSaveDocument?(document)
        // Structural edits invalidate the host's stroke spatial index; let it
        // rebuild so the canvas never paints ink at pre-edit positions.
        onStructureChanged?(document, nil)
    }

    private func sharedPDFPageCount(_ page: VeritasPage) -> Int {
        guard let filename = page.pdfAssetFilename else { return 0 }
        return document.pages.filter { $0.pdfAssetFilename == filename }.count
    }

    private func expandedPDFPages(_ pages: [VeritasPage]) -> [VeritasPage] {
        let names = Set(pages.compactMap { $0.pdfAssetFilename })
        guard !names.isEmpty else { return pages }
        return document.pages.filter { page in
            guard let name = page.pdfAssetFilename else { return false }
            return names.contains(name)
        }
    }

    // MARK: Infinite Canvas PDF scope-aware media actions

    private func presentPDFScopeDialog(_ action: PendingPDFAction, fromContextMenu: Bool = false) {
        pendingPDFAction = action
        if fromContextMenu {
            // Allow UIContextMenuInteraction dismissal to finish so iOS never
            // drops the confirmation dialog presentation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                guard pendingPDFAction != nil else { return }
                showPDFScopeDialog = true
            }
        } else {
            showPDFScopeDialog = true
        }
    }

    private func areAllSharedPDFPagesIncluded(_ pages: [VeritasPage]) -> Bool {
        let includedIDs = Set(pages.map(\.id))
        let sharedNames = Set(pages.compactMap { page -> String? in
            guard sharedPDFPageCount(page) > 1 else { return nil }
            return page.pdfAssetFilename
        })
        guard !sharedNames.isEmpty else { return false }
        for page in document.pages {
            if let name = page.pdfAssetFilename, sharedNames.contains(name), !includedIDs.contains(page.id) {
                return false
            }
        }
        return true
    }

    /// PDF pages referenced by `pdf:` media keys (Infinite Canvas media rows).
    private func whiteboardPDFPages(forMediaKeys keys: Set<String>) -> [VeritasPage] {
        let ids = Set(keys.compactMap { uuid(from: $0, prefix: "pdf:") })
        guard !ids.isEmpty else { return [] }
        return document.pages.filter { ids.contains($0.id) }
    }

    /// Copy media keys, raising the This-Page-Only / Whole-PDF prompt when the
    /// selection includes pages of a shared multi-page imported PDF. Non-PDF
    /// media keys fall straight through to the regular media copy.
    private func copyMediaWithPDFScope(keys: Set<String>, fromContextMenu: Bool = false) {
        let pdfPages = whiteboardPDFPages(forMediaKeys: keys)
        guard !pdfPages.isEmpty else {
            copyMedia(keys: keys)
            return
        }
        reindexPages()
        if pdfPages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pdfPages) {
            presentPDFScopeDialog(.copyWhiteboardPDF(pdfPages, keys), fromContextMenu: fromContextMenu)
            return
        }
        performWhiteboardPDFMediaCopy(
            expandedPages: pdfPages,
            nonPDFKeys: keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
        )
    }

    private func cutMediaWithPDFScope(keys: Set<String>, fromContextMenu: Bool = false, clearSelectionAfter: Bool = false) {
        let pdfPages = whiteboardPDFPages(forMediaKeys: keys)
        guard !pdfPages.isEmpty else {
            cutMedia(keys: keys)
            if clearSelectionAfter { selectedMediaKeys.subtract(keys) }
            return
        }
        reindexPages()
        if pdfPages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pdfPages) {
            presentPDFScopeDialog(.cutWhiteboardPDF(pdfPages, keys, clearSelectionAfter: clearSelectionAfter), fromContextMenu: fromContextMenu)
            return
        }
        let nonPDFKeys = keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
        onPushUndo?()
        performWhiteboardPDFMediaCopy(expandedPages: pdfPages, nonPDFKeys: nonPDFKeys)
        if !nonPDFKeys.isEmpty {
            deleteMedia(keys: nonPDFKeys)
        }
        deleteWhiteboardPDFPages(ids: Set(pdfPages.map(\.id)))
        if clearSelectionAfter { selectedMediaKeys.subtract(keys) }
    }

    private func duplicateMediaWithPDFScope(keys: Set<String>, fromContextMenu: Bool = false) {
        let pdfPages = whiteboardPDFPages(forMediaKeys: keys)
        guard !pdfPages.isEmpty else {
            duplicateMedia(keys: keys)
            return
        }
        reindexPages()
        if pdfPages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pdfPages) {
            presentPDFScopeDialog(.duplicateWhiteboardPDF(pdfPages, keys), fromContextMenu: fromContextMenu)
            return
        }
        let nonPDFKeys = keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
        onPushUndo?()
        performWhiteboardPDFMediaCopy(expandedPages: pdfPages, nonPDFKeys: nonPDFKeys)
        pasteClipboard(pushUndo: false)
    }

    private func deleteMediaWithPDFScope(keys: Set<String>, fromContextMenu: Bool = false, clearSelectionAfter: Bool = false) {
        let pdfPages = whiteboardPDFPages(forMediaKeys: keys)
        guard !pdfPages.isEmpty else {
            onPushUndo?()
            deleteMedia(keys: keys)
            if clearSelectionAfter {
                selectedMediaKeys.subtract(keys)
                syncSelectedMediaToCanvas()
            }
            return
        }
        reindexPages()
        if pdfPages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pdfPages) {
            presentPDFScopeDialog(.deleteWhiteboardPDF(pdfPages, keys, clearSelectionAfter: clearSelectionAfter), fromContextMenu: fromContextMenu)
            return
        }
        onPushUndo?()
        deleteMedia(keys: keys)
        if clearSelectionAfter {
            selectedMediaKeys.subtract(keys)
            syncSelectedMediaToCanvas()
        }
    }

    /// Clips whiteboard media for Copy/Cut/Duplicate: every page of the
    /// (scope-expanded) PDF plus any non-PDF media from the same gesture.
    /// Uses the MEDIA snapshot clipboard so "Paste" keeps working on the
    /// Infinite Canvas (the page-snapshot clipboard is paged-mode only).
    private func performWhiteboardPDFMediaCopy(expandedPages: [VeritasPage], nonPDFKeys: Set<String>) {
        var snap = PageManagerMediaSnapshot()
        let offsets = computePageYOffsets()
        snap.pageYOffsets = offsets
        for key in nonPDFKeys {
            if let id = uuid(from: key, prefix: "image:"), let obj = document.images.first(where: { $0.id == id }) {
                snap.images.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "sticker:"), let obj = document.stickers.first(where: { $0.id == id }) {
                snap.stickers.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "media:"), let obj = document.mediaEmbeds.first(where: { $0.id == id }) {
                snap.mediaEmbeds.append(obj); snap.sourcePageIndex = obj.pageIndex
            }
        }
        for page in expandedPages {
            // In Infinite Canvas mode, all canvas strokes/items share pageIndex == 0,
            // so snapshot only the PDF page itself without cloning unrelated canvas content.
            snap.pdfSnapshots.append(
                PageManagerPageSnapshot(
                    page: page,
                    yOffset: offsets[page.index] ?? (Double(page.index) * (page.height + VeritasPageLayout.gap)),
                    strokes: [],
                    shapes: [],
                    textBoxes: [],
                    images: [],
                    stickers: [],
                    mediaEmbeds: [],
                    tapes: [],
                    tables: [],
                    mindMaps: [],
                    pins: []
                )
            )
        }
        if let first = expandedPages.first {
            snap.sourcePageIndex = first.index
        }
        PageManagerClipboard.shared.mediaSnapshot = snap
        PageManagerClipboard.shared.pageSnapshots.removeAll()
    }

    private func snapshot(for page: VeritasPage, yOffsets: [Int: Double]) -> PageManagerPageSnapshot {
        PageManagerPageSnapshot(
            page: page,
            yOffset: yOffsets[page.index] ?? (Double(page.index) * (page.height + VeritasPageLayout.gap)),
            strokes: document.strokes.filter { $0.pageIndex == page.index },
            shapes: document.shapes.filter { $0.pageIndex == page.index },
            textBoxes: document.textBoxes.filter { $0.pageIndex == page.index },
            images: document.images.filter { $0.pageIndex == page.index },
            stickers: document.stickers.filter { $0.pageIndex == page.index },
            mediaEmbeds: document.mediaEmbeds.filter { $0.pageIndex == page.index },
            tapes: document.tapes.filter { $0.pageIndex == page.index },
            tables: document.tables.filter { $0.pageIndex == page.index },
            mindMaps: document.mindMaps.filter { $0.pageIndex == page.index },
            pins: document.pins.filter { $0.pageIndex == page.index }
        )
    }

    private func copyPages(_ pages: [VeritasPage], fromContextMenu: Bool = false) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pages) {
            presentPDFScopeDialog(.copyPages(pages), fromContextMenu: fromContextMenu)
            return
        }
        performCopyPages(pages)
    }

    private func cutPages(_ pages: [VeritasPage], fromContextMenu: Bool = false, clearSelectionAfter: Bool = false) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pages) {
            presentPDFScopeDialog(.cutPages(pages, clearSelectionAfter: clearSelectionAfter), fromContextMenu: fromContextMenu)
            return
        }
        onPushUndo?()
        performCopyPages(pages)
        performDeletePages(pages)
        if clearSelectionAfter { selectedPageIDs.removeAll() }
    }

    private func deletePages(_ pages: [VeritasPage], fromContextMenu: Bool = false, clearSelectionAfter: Bool = false) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pages) {
            presentPDFScopeDialog(.deletePages(pages, clearSelectionAfter: clearSelectionAfter), fromContextMenu: fromContextMenu)
            return
        }
        onPushUndo?()
        performDeletePages(pages)
        if clearSelectionAfter { selectedPageIDs.removeAll() }
    }

    private func performCopyPages(_ pages: [VeritasPage]) {
        let offsets = computePageYOffsets()
        PageManagerClipboard.shared.pageSnapshots = pages.map { snapshot(for: $0, yOffsets: offsets) }
        PageManagerClipboard.shared.mediaSnapshot = nil
    }

    private func performDeletePages(_ pages: [VeritasPage]) {
        let ids = Set(pages.map { $0.id })
        guard !ids.isEmpty else { return }
        // Mutate one local copy and write the document back once. Routing every
        // element change through the binding performs a full-document get/set
        // round trip per stroke/shape, which freezes the drawer on large notes.
        var doc = document
        let oldPages = doc.pages
        let removedIndices = Set(oldPages.filter { ids.contains($0.id) }.map { $0.index })
        let oldOffsets = computePageYOffsets()

        doc.strokes.removeAll { removedIndices.contains($0.pageIndex) }
        doc.shapes.removeAll { removedIndices.contains($0.pageIndex) }
        doc.textBoxes.removeAll { removedIndices.contains($0.pageIndex) }
        doc.images.removeAll { removedIndices.contains($0.pageIndex) }
        doc.stickers.removeAll { removedIndices.contains($0.pageIndex) }
        doc.mediaEmbeds.removeAll { removedIndices.contains($0.pageIndex) }
        doc.tapes.removeAll { removedIndices.contains($0.pageIndex) }
        doc.tables.removeAll { removedIndices.contains($0.pageIndex) }
        doc.mindMaps.removeAll { removedIndices.contains($0.pageIndex) }
        doc.pins.removeAll { removedIndices.contains($0.pageIndex) }
        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &doc)

        var oldToNew: [Int: Int] = [:]
        var newYOffsets: [Int: Double] = [:]
        var newIndex = 0
        var removedHeightBefore = 0.0
        var cleanPages: [VeritasPage] = []
        for (oldIndex, page) in oldPages.enumerated() {
            if ids.contains(page.id) {
                removedHeightBefore += page.height + VeritasPageLayout.gap
                continue
            }
            oldToNew[oldIndex] = newIndex
            newYOffsets[newIndex] = (oldOffsets[oldIndex] ?? 0) - removedHeightBefore
            cleanPages.append(page)
            newIndex += 1
        }
        remapContent(oldToNewPageIndex: oldToNew, oldYOffsets: oldOffsets, newYOffsets: newYOffsets, into: &doc)

        if cleanPages.isEmpty {
            let sz = doc.paperSize.pointSize
            cleanPages = [VeritasPage(index: 0, width: sz.width, height: sz.height)]
        }
        let earliestRemovedIdx = oldPages.enumerated().first(where: { ids.contains($0.element.id) })?.offset ?? cleanPages.count
        for i in cleanPages.indices { cleanPages[i].index = i }
        doc.pages = cleanPages
        document = doc
        onPagesRemovedFrom?(min(earliestRemovedIdx, cleanPages.count))
        if !selectedPageIDs.isDisjoint(with: ids) {
            selectedPageIDs.subtract(ids)
        }
        currentPageIndex = min(currentPageIndex, max(0, document.pages.count - 1))
        finishMutation(newCurrentPage: currentPageIndex)
    }

    private func clearPages(_ pages: [VeritasPage], fromContextMenu: Bool = false, clearSelectionAfter: Bool = false) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pages) {
            presentPDFScopeDialog(.clearPages(pages, clearSelectionAfter: clearSelectionAfter), fromContextMenu: fromContextMenu)
            return
        }
        onPushUndo?()
        performClearPages(pages)
        if clearSelectionAfter { selectedPageIDs.removeAll() }
    }

    private func performClearPages(_ pages: [VeritasPage]) {
        guard !pages.isEmpty else { return }
        let indices = Set(pages.map { $0.index })
        var doc = document
        doc.strokes.removeAll { indices.contains($0.pageIndex) }
        doc.shapes.removeAll { indices.contains($0.pageIndex) }
        doc.textBoxes.removeAll { indices.contains($0.pageIndex) }
        doc.images.removeAll { indices.contains($0.pageIndex) }
        doc.stickers.removeAll { indices.contains($0.pageIndex) }
        doc.mediaEmbeds.removeAll { indices.contains($0.pageIndex) }
        doc.tapes.removeAll { indices.contains($0.pageIndex) }
        doc.tables.removeAll { indices.contains($0.pageIndex) }
        doc.mindMaps.removeAll { indices.contains($0.pageIndex) }
        doc.pins.removeAll { indices.contains($0.pageIndex) }
        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &doc)
        document = doc
        finishMutation()
    }

    private func duplicatePages(_ pages: [VeritasPage], fromContextMenu: Bool = false) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(pages) {
            presentPDFScopeDialog(.duplicatePages(pages), fromContextMenu: fromContextMenu)
            return
        }
        onPushUndo?()
        performDuplicatePages(pages)
    }

    private func performDuplicatePages(_ pages: [VeritasPage]) {
        let offsets = computePageYOffsets()
        let snaps = pages.map { snapshot(for: $0, yOffsets: offsets) }
        let insertion = (pages.map { $0.index }.max() ?? currentPageIndex) + 1
        insertPageSnapshots(snaps, at: insertion)
    }

    private func requestMovePages(from: IndexSet, to: Int) {
        guard !isWhiteboard, !from.isEmpty else { return }
        // Let List finish its drag/move transaction before the document changes.
        // Applying the reorder synchronously inside the gesture re-renders the
        // whole editor (and every drawer row) mid-session, which wedges the
        // drawer on large notes. Deferring one tick keeps the drag responsive;
        // the reorder itself is applied before the next frame settles.
        DispatchQueue.main.async { [from, to] in
            self.applyMovePages(from: from, to: to)
        }
    }

    private func applyMovePages(from: IndexSet, to: Int) {
        guard !isWhiteboard, !from.isEmpty else { return }
        // `.onMove` reports positions in the *displayed* array. With the
        // bookmarks filter active those indices don't map onto `document.pages`,
        // so applying them would scramble the page order.
        guard !showBookmarksOnly else { return }
        reindexPages()
        let movingPages = from.compactMap { document.pages.indices.contains($0) ? document.pages[$0] : nil }
        guard !movingPages.isEmpty else { return }
        if movingPages.contains(where: { sharedPDFPageCount($0) > 1 }) && !areAllSharedPDFPagesIncluded(movingPages) {
            presentPDFScopeDialog(.movePages(from: from, to: to))
            return
        }
        onPushUndo?()
        performMovePages(from: from, to: to, expandSharedPDF: false)
    }

    private func resolvedPDFDisplayName(for pages: [VeritasPage], assetFilename: String) -> String {
        if let named = pages.compactMap(\.pdfDisplayName).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return named
        }
        let stem = (assetFilename as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLikelyHash = stem.count >= 32 && stem.allSatisfy { $0.isHexDigit }
        return (stem.isEmpty || isLikelyHash) ? "Imported PDF" : stem
    }

    private func buildFlattenedPageRows() -> [FlattenedPageRow] {
        let pages = displayedPages
        var rows: [FlattenedPageRow] = []
        var idx = 0
        while idx < pages.count {
            let p = pages[idx]
            if let assetName = p.pdfAssetFilename {
                var end = idx + 1
                while end < pages.count, pages[end].pdfAssetFilename == assetName {
                    end += 1
                }
                let run = Array(pages[idx..<end])
                if run.count >= 2 {
                    let folderID = "pages:\(assetName):\(p.id.uuidString)"
                    let isExpanded = expandedPDFFolderIDs.contains(folderID)
                    let displayName = resolvedPDFDisplayName(for: run, assetFilename: assetName)
                    rows.append(.pdfFolderHeader(
                        folderID: folderID,
                        displayName: displayName,
                        assetFilename: assetName,
                        pages: run,
                        isExpanded: isExpanded
                    ))
                    if isExpanded {
                        for child in run {
                            rows.append(.singlePage(child, isInsideFolder: true))
                        }
                    }
                    idx = end
                    continue
                }
            }
            rows.append(.singlePage(p, isInsideFolder: false))
            idx += 1
        }
        return rows
    }

    private func buildWhiteboardPDFEntries(_ items: [(offset: Int, element: VeritasPage)]) -> [WhiteboardPDFEntry] {
        var entries: [WhiteboardPDFEntry] = []
        var idx = 0
        while idx < items.count {
            let cur = items[idx]
            if let assetName = cur.element.pdfAssetFilename {
                var end = idx + 1
                while end < items.count, items[end].element.pdfAssetFilename == assetName {
                    end += 1
                }
                let run: [(index: Int, page: VeritasPage)] = items[idx..<end].map { ($0.offset, $0.element) }
                if run.count >= 2 {
                    let folderID = "wb:\(assetName):\(cur.element.id.uuidString)"
                    let isExpanded = expandedPDFFolderIDs.contains(folderID)
                        || expandedPDFFolderIDs.contains("wb:\(assetName)")
                        || run.contains { effectiveCanvasMediaKeys.contains("pdf:\($0.page.id.uuidString)") }
                    let displayName = resolvedPDFDisplayName(for: run.map(\.page), assetFilename: assetName)
                    entries.append(.folder(
                        folderID: folderID,
                        displayName: displayName,
                        assetFilename: assetName,
                        items: run,
                        isExpanded: isExpanded
                    ))
                    if isExpanded {
                        for pair in run {
                            entries.append(.single(index: pair.index, page: pair.page, isInsideFolder: true))
                        }
                    }
                    idx = end
                    continue
                }
            }
            entries.append(.single(index: cur.offset, page: cur.element, isInsideFolder: false))
            idx += 1
        }
        return entries
    }

    private func requestMovePagesFromFlattened(from: IndexSet, to: Int, rows: [FlattenedPageRow]) {
        guard !isWhiteboard, !showBookmarksOnly, !from.isEmpty else { return }
        var docIndices = IndexSet()
        for rowIdx in from where rows.indices.contains(rowIdx) {
            switch rows[rowIdx] {
            case .singlePage(let p, _):
                docIndices.insert(p.index)
            case .pdfFolderHeader(_, _, _, let folderPages, _):
                for p in folderPages {
                    docIndices.insert(p.index)
                }
            }
        }
        guard !docIndices.isEmpty else { return }
        let targetDocIndex: Int = {
            if to < rows.count {
                switch rows[to] {
                case .singlePage(let p, _):
                    return p.index
                case .pdfFolderHeader(_, _, _, let folderPages, _):
                    return folderPages.first?.index ?? document.pages.count
                }
            }
            return document.pages.count
        }()
        requestMovePages(from: docIndices, to: targetDocIndex)
    }

    @ViewBuilder
    private func pdfFolderHeaderRow(
        folderID: String,
        displayName: String,
        pages: [VeritasPage],
        isExpanded: Bool
    ) -> some View {
        let allSelected = !pages.isEmpty && pages.allSatisfy { selectedPageIDs.contains($0.id) }
        let someSelected = !allSelected && pages.contains { selectedPageIDs.contains($0.id) }
        let containsCurrent = pages.contains { $0.index == currentPageIndex }
        let totalTags = Set(pages.flatMap(\.tags)).count
        let totalBacklinks = pages.reduce(0) { $0 + (backlinksByPage[$1.index]?.count ?? 0) }
        let pageRangeText: String = {
            guard let first = pages.first, let last = pages.last else { return "" }
            return "pp. \(first.index + 1)–\(last.index + 1)"
        }()

        HStack(spacing: 10) {
            Button {
                if isSelecting {
                    if allSelected {
                        for p in pages { selectedPageIDs.remove(p.id) }
                    } else {
                        for p in pages { selectedPageIDs.insert(p.id) }
                    }
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if isExpanded {
                            expandedPDFFolderIDs.remove(folderID)
                        } else {
                            expandedPDFFolderIDs.insert(folderID)
                        }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(containsCurrent ? palette.accentBlue.opacity(0.18) : palette.accentBadgeBackground.opacity(0.14))
                            .frame(width: 40, height: 48)
                        VStack(spacing: 2) {
                            Image(systemName: isExpanded ? "folder.fill" : "folder")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.accentBlue)
                            Text("PDF")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(containsCurrent ? palette.accentBlue : palette.cardBorder, lineWidth: containsCurrent ? 1.5 : 1)
                    )
                    .overlay(alignment: .topTrailing) {
                        if allSelected || someSelected {
                            Image(systemName: allSelected ? "checkmark.circle.fill" : "minus.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white, palette.accentBlue)
                                .offset(x: 4, y: -4)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text("\(pages.count) pages")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accentBadgeBackground, in: Capsule())
                            if !pageRangeText.isEmpty {
                                Text(pageRangeText)
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                            }
                        }
                        if totalTags > 0 || totalBacklinks > 0 {
                            HStack(spacing: 6) {
                                if totalTags > 0 {
                                    Label("\(totalTags)", systemImage: "number")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(palette.accentBlue)
                                }
                                if totalBacklinks > 0 {
                                    Text("↙ \(totalBacklinks)")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(palette.backlinkTint)
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if isExpanded {
                        expandedPDFFolderIDs.remove(folderID)
                    } else {
                        expandedPDFFolderIDs.insert(folderID)
                    }
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listRowBackground((allSelected || containsCurrent) ? palette.sidebarSelectedRow.opacity(allSelected ? 1.0 : 0.45) : palette.cardBackground)
        .contextMenu {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if isExpanded { expandedPDFFolderIDs.remove(folderID) }
                    else { expandedPDFFolderIDs.insert(folderID) }
                }
            } label: {
                Label(isExpanded ? "Collapse PDF Folder" : "Expand PDF Folder", systemImage: isExpanded ? "chevron.up.circle" : "chevron.down.circle")
            }
            Button {
                isSelecting = true
                for p in pages { selectedPageIDs.insert(p.id) }
            } label: {
                Label("Select All \(pages.count) Pages", systemImage: "checkmark.circle")
            }
            Button {
                copyPages(pages, fromContextMenu: true)
            } label: {
                Label("Copy PDF (\(pages.count) Pages)", systemImage: "doc.on.doc")
            }
            Button {
                cutPages(pages, fromContextMenu: true)
            } label: {
                Label("Cut PDF", systemImage: "scissors")
            }
            Button {
                duplicatePages(pages, fromContextMenu: true)
            } label: {
                Label("Duplicate PDF", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                clearPages(pages, fromContextMenu: true)
            } label: {
                Label("Clear PDF Annotations", systemImage: "eraser")
            }
            if document.pages.count > 1 {
                Button(role: .destructive) {
                    deletePages(pages, fromContextMenu: true)
                } label: {
                    Label("Delete PDF (\(pages.count) Pages)", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func whiteboardPDFFolderHeaderRow(
        folderID: String,
        displayName: String,
        items: [(index: Int, page: VeritasPage)],
        isExpanded: Bool
    ) -> some View {
        let pages = items.map(\.page)
        let folderKeys = Set(pages.map { "pdf:\($0.id.uuidString)" })
        let allSelected = !folderKeys.isEmpty && folderKeys.isSubset(of: selectedMediaKeys)
        let someSelected = !allSelected && !folderKeys.isDisjoint(with: selectedMediaKeys)
        let assetName = pages.first?.pdfAssetFilename ?? ""

        HStack(spacing: 10) {
            Button {
                if isSelecting {
                    if allSelected {
                        selectedMediaKeys.subtract(folderKeys)
                    } else {
                        selectedMediaKeys.formUnion(folderKeys)
                    }
                    syncSelectedMediaToCanvas()
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        let wbKey = "wb:\(assetName)"
                        if isExpanded {
                            expandedPDFFolderIDs.remove(folderID)
                            expandedPDFFolderIDs.remove(wbKey)
                        } else {
                            expandedPDFFolderIDs.insert(folderID)
                        }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(palette.accentBadgeBackground.opacity(0.14))
                            .frame(width: 34, height: 34)
                        Image(systemName: isExpanded ? "folder.fill" : "folder")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.accentBlue)
                    }
                    .overlay(alignment: .topTrailing) {
                        if allSelected || someSelected {
                            Image(systemName: allSelected ? "checkmark.circle.fill" : "minus.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white, palette.accentBlue)
                                .offset(x: 3, y: -3)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text("\(pages.count) pages")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(palette.accentBadgeBackground, in: Capsule())
                            Text("Tap to \(isExpanded ? "collapse" : "expand")")
                                .font(.caption2)
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    let wbKey = "wb:\(assetName)"
                    if isExpanded {
                        expandedPDFFolderIDs.remove(folderID)
                        expandedPDFFolderIDs.remove(wbKey)
                    } else {
                        expandedPDFFolderIDs.insert(folderID)
                    }
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listRowBackground(allSelected ? palette.sidebarSelectedRow : palette.cardBackground)
        .contextMenu {
            Button {
                isSelecting = true
                selectedMediaKeys.formUnion(folderKeys)
                syncSelectedMediaToCanvas()
            } label: {
                Label("Select All \(pages.count) Pages", systemImage: "checkmark.circle")
            }
            Button {
                copyMediaWithPDFScope(keys: folderKeys, fromContextMenu: true)
            } label: {
                Label("Copy PDF (\(pages.count) Pages)", systemImage: "doc.on.doc")
            }
            Button {
                cutMediaWithPDFScope(keys: folderKeys, fromContextMenu: true)
            } label: {
                Label("Cut PDF", systemImage: "scissors")
            }
            Button {
                duplicateMediaWithPDFScope(keys: folderKeys, fromContextMenu: true)
            } label: {
                Label("Duplicate PDF", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                deleteMediaWithPDFScope(keys: folderKeys, fromContextMenu: true)
            } label: {
                Label("Delete PDF", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func pageRowView(
        page: VeritasPage,
        yOffsets: [Int: Double],
        pageContent: [Int: PageDrawerPageContent],
        isInsideFolder: Bool
    ) -> some View {
        let yOff = yOffsets[page.index] ?? (Double(page.index) * (page.height + VeritasPageLayout.gap))
        let content = pageContent[page.index] ?? PageDrawerPageContent()
        let isSelected = selectedPageIDs.contains(page.id)
        let titleText: String = {
            if page.pdfAssetFilename != nil {
                let pdfNum = (page.pdfPageIndex ?? page.index) + 1
                return isInsideFolder ? "PDF Page \(pdfNum) (p.\(page.index + 1))" : "PDF Page \(page.index + 1)"
            }
            return "Page \(page.index + 1)"
        }()

        HStack(spacing: 10) {
            Button {
                if isSelecting {
                    handleSelectingTapPage(page)
                } else {
                    currentPageIndex = page.index
                    onSelectPage(page.index)
                }
            } label: {
                HStack(spacing: 10) {
                    PageDrawerThumbnailView(
                        document: document,
                        page: page,
                        pageYOffset: yOff,
                        assetDirectory: assetDirectory,
                        isCurrentPage: currentPageIndex == page.index,
                        palette: palette,
                        content: content
                    )
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white, palette.accentBlue)
                                .padding(3)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(titleText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        let count = content.strokes.count
                        Text("\(count) strokes")
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                        if !page.tags.isEmpty || !(backlinksByPage[page.index] ?? []).isEmpty {
                            HStack(spacing: 4) {
                                ForEach(page.tags.prefix(3), id: \.self) { tag in
                                    Text(tag)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(palette.accentBadgeForeground)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.accentBadgeBackground, in: Capsule())
                                }
                                if page.tags.count > 3 {
                                    Text("+\(page.tags.count - 3)")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(palette.secondaryText)
                                }
                                if let links = backlinksByPage[page.index], !links.isEmpty {
                                    Text("↙ \(links.count)")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(palette.accentBadgeForeground)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(palette.accentBadgeBackground, in: Capsule())
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isSelecting {
                if let links = backlinksByPage[page.index], !links.isEmpty {
                    Menu {
                        Section("Cited by \(links.count) note\(links.count == 1 ? "" : "s")") {
                            ForEach(links) { ref in
                                Button {
                                    onJumpToBacklink?(ref)
                                } label: {
                                    Label("\(ref.citingNoteTitle) (p.\(ref.citingPageIndex + 1))", systemImage: "arrow.up.right.square")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.backlinkTint)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    customTagDraft = ""
                    editingTagPageID = (editingTagPageID == page.id) ? nil : page.id
                } label: {
                    Image(systemName: page.tags.isEmpty ? "number.circle" : "number.circle.fill")
                        .foregroundStyle(page.tags.isEmpty ? palette.secondaryText : palette.accentBlue)
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { editingTagPageID == page.id },
                    set: { if !$0 && editingTagPageID == page.id { editingTagPageID = nil } }
                )) {
                    pageTagPopoverView(for: page.id)
                }

                Button {
                    onPushUndo?()
                    if let idx = document.pages.firstIndex(where: { $0.id == page.id }) {
                        document.pages[idx].isBookmarked.toggle()
                    }
                    onSaveDocument?(document)
                } label: {
                    Image(systemName: page.isBookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(page.isBookmarked ? .orange : palette.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, isInsideFolder ? 14 : 0)
        .listRowBackground(isSelected ? palette.sidebarSelectedRow : palette.cardBackground)
        .contextMenu {
            Button {
                customTagDraft = ""
                editingTagPageID = page.id
            } label: {
                Label("Tag Page...", systemImage: "number")
            }
            Button {
                selectPageWithPDFScope(page, replaceExisting: true, fromContextMenu: true)
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Button {
                copyPages([page], fromContextMenu: true)
            } label: {
                Label("Copy Page", systemImage: "doc.on.doc")
            }
            Button {
                cutPages([page], fromContextMenu: true)
            } label: {
                Label("Cut Page", systemImage: "scissors")
            }
            Button {
                pasteClipboard()
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
            }
            .disabled(!PageManagerClipboard.shared.hasContent)
            Button {
                duplicatePages([page], fromContextMenu: true)
            } label: {
                Label("Duplicate Page", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                clearPages([page], fromContextMenu: true)
            } label: {
                Label("Clear Page", systemImage: "eraser")
            }
            if document.pages.count > 1 {
                Button(role: .destructive) {
                    deletePages([page], fromContextMenu: true)
                } label: {
                    Label("Delete Page", systemImage: "trash")
                }
            }
        }
    }

    private func insertPageSnapshots(_ snapshots: [PageManagerPageSnapshot], at index: Int) {
        guard !snapshots.isEmpty else { return }
        var doc = document
        let insertIdx = max(0, min(index, doc.pages.count))
        let offsets = computePageYOffsets()
        var insertY = insertIdx < doc.pages.count
            ? (offsets[insertIdx] ?? 0)
            : doc.pages.reduce(0.0) { $0 + $1.height + VeritasPageLayout.gap }
        let deltaY = snapshots.reduce(0.0) { $0 + $1.page.height + VeritasPageLayout.gap }
        shiftContent(fromPageIndex: insertIdx, deltaPages: snapshots.count, deltaY: deltaY, into: &doc)

        for (offset, snap) in snapshots.enumerated() {
            var newPage = snap.page
            newPage.id = UUID()
            newPage.index = insertIdx + offset
            doc.pages.insert(newPage, at: insertIdx + offset)
            appendPageContent(snap, pageIndex: newPage.index, offset: Vec2(0, insertY - snap.yOffset), into: &doc)
            insertY += newPage.height + VeritasPageLayout.gap
        }
        document = doc
        finishMutation(newCurrentPage: insertIdx)
    }

    private func appendPageContent(_ snap: PageManagerPageSnapshot, pageIndex: Int, offset: Vec2, into doc: inout VeritasDocument) {
        var stickerIDMap: [UUID: UUID] = [:]
        for var sticker in snap.stickers {
            let oldID = sticker.id
            sticker.id = UUID()
            stickerIDMap[oldID] = sticker.id
            sticker.pageIndex = pageIndex
            sticker.rect.x += offset.x
            sticker.rect.y += offset.y
            doc.stickers.append(sticker)
        }
        for var stroke in snap.strokes {
            stroke.id = UUID()
            stroke.parentStickerID = stroke.parentStickerID.flatMap { stickerIDMap[$0] }
            stroke.pageIndex = pageIndex
            for i in stroke.segments.indices {
                stroke.segments[i].p0 = stroke.segments[i].p0 + offset
                stroke.segments[i].cp1 = stroke.segments[i].cp1 + offset
                stroke.segments[i].cp2 = stroke.segments[i].cp2 + offset
                stroke.segments[i].p1 = stroke.segments[i].p1 + offset
            }
            stroke.recomputeBounds()
            doc.strokes.append(stroke)
        }
        for var shape in snap.shapes {
            shape.id = UUID()
            shape.parentStickerID = shape.parentStickerID.flatMap { stickerIDMap[$0] }
            shape.pageIndex = pageIndex
            // Connectors cloned onto a new page must not snap back to the source page's targets.
            shape.startAttachment = nil
            shape.endAttachment = nil
            shape.rect.x += offset.x
            shape.rect.y += offset.y
            if let p = shape.lineStart { shape.lineStart = p + offset }
            if let p = shape.lineEnd { shape.lineEnd = p + offset }
            if let p = shape.controlPoint { shape.controlPoint = p + offset }
            if let way = shape.orthogonalWaypoints { shape.orthogonalWaypoints = way.map { $0 + offset } }
            for eIdx in shape.erasedPaths.indices {
                shape.erasedPaths[eIdx].points = shape.erasedPaths[eIdx].points.map { $0 + offset }
            }
            doc.shapes.append(shape)
        }
        for var box in snap.textBoxes {
            box.id = UUID()
            box.parentStickerID = box.parentStickerID.flatMap { stickerIDMap[$0] }
            box.pageIndex = pageIndex
            box.rect.x += offset.x
            box.rect.y += offset.y
            doc.textBoxes.append(box)
        }
        for var image in snap.images {
            image.id = UUID()
            image.pageIndex = pageIndex
            image.rect.x += offset.x
            image.rect.y += offset.y
            doc.images.append(image)
        }
        for var embed in snap.mediaEmbeds {
            embed.id = UUID()
            embed.pageIndex = pageIndex
            embed.rect.x += offset.x
            embed.rect.y += offset.y
            doc.mediaEmbeds.append(embed)
        }
        for var tape in snap.tapes {
            tape.id = UUID()
            tape.pageIndex = pageIndex
            tape.start = tape.start + offset
            tape.end = tape.end + offset
            tape.points = tape.points.map { $0 + offset }
            doc.tapes.append(tape)
        }
        for var table in snap.tables {
            table.id = UUID()
            table.pageIndex = pageIndex
            table.rect.x += offset.x
            table.rect.y += offset.y
            doc.tables.append(table)
        }
        for var map in snap.mindMaps {
            map.id = UUID()
            map.pageIndex = pageIndex
            var nodeIDMap: [UUID: UUID] = [:]
            for node in map.nodes { nodeIDMap[node.id] = UUID() }
            for i in map.nodes.indices {
                map.nodes[i].id = nodeIDMap[map.nodes[i].id] ?? UUID()
                map.nodes[i].parentId = map.nodes[i].parentId.flatMap { nodeIDMap[$0] }
                map.nodes[i].position = map.nodes[i].position + offset
            }
            doc.mindMaps.append(map)
        }
        for var pin in snap.pins {
            pin.id = UUID()
            pin.pageIndex = pageIndex
            pin.position = pin.position + offset
            doc.pins.append(pin)
        }
    }

    /// Shifts every element at or below a page insertion point so global canvas
    /// coordinates stay aligned with the new paper stack.
    private func shiftContent(fromPageIndex start: Int, deltaPages: Int, deltaY: Double, into doc: inout VeritasDocument) {
        for i in doc.strokes.indices where doc.strokes[i].pageIndex >= start {
            doc.strokes[i].pageIndex += deltaPages
            if deltaY != 0 {
                for s in doc.strokes[i].segments.indices {
                    doc.strokes[i].segments[s].p0.y += deltaY
                    doc.strokes[i].segments[s].cp1.y += deltaY
                    doc.strokes[i].segments[s].cp2.y += deltaY
                    doc.strokes[i].segments[s].p1.y += deltaY
                }
                // Exact vertical translation — see `remapContent`.
                doc.strokes[i].bounds.y += deltaY
            }
        }
        for i in doc.shapes.indices where doc.shapes[i].pageIndex >= start {
            doc.shapes[i].pageIndex += deltaPages
            doc.shapes[i].rect.y += deltaY
            if let p = doc.shapes[i].lineStart { doc.shapes[i].lineStart = Vec2(p.x, p.y + deltaY) }
            if let p = doc.shapes[i].lineEnd { doc.shapes[i].lineEnd = Vec2(p.x, p.y + deltaY) }
            if let p = doc.shapes[i].controlPoint { doc.shapes[i].controlPoint = Vec2(p.x, p.y + deltaY) }
            if let way = doc.shapes[i].orthogonalWaypoints { doc.shapes[i].orthogonalWaypoints = way.map { Vec2($0.x, $0.y + deltaY) } }
            for eIdx in doc.shapes[i].erasedPaths.indices {
                doc.shapes[i].erasedPaths[eIdx].points = doc.shapes[i].erasedPaths[eIdx].points.map { Vec2($0.x, $0.y + deltaY) }
            }
        }
        for i in doc.textBoxes.indices where doc.textBoxes[i].pageIndex >= start {
            doc.textBoxes[i].pageIndex += deltaPages
            doc.textBoxes[i].rect.y += deltaY
        }
        for i in doc.images.indices where doc.images[i].pageIndex >= start {
            doc.images[i].pageIndex += deltaPages
            doc.images[i].rect.y += deltaY
        }
        for i in doc.stickers.indices where doc.stickers[i].pageIndex >= start {
            doc.stickers[i].pageIndex += deltaPages
            doc.stickers[i].rect.y += deltaY
        }
        for i in doc.mediaEmbeds.indices where doc.mediaEmbeds[i].pageIndex >= start {
            doc.mediaEmbeds[i].pageIndex += deltaPages
            doc.mediaEmbeds[i].rect.y += deltaY
        }
        for i in doc.tapes.indices where doc.tapes[i].pageIndex >= start {
            doc.tapes[i].pageIndex += deltaPages
            doc.tapes[i].start.y += deltaY
            doc.tapes[i].end.y += deltaY
            doc.tapes[i].points = doc.tapes[i].points.map { Vec2($0.x, $0.y + deltaY) }
        }
        for i in doc.tables.indices where doc.tables[i].pageIndex >= start {
            doc.tables[i].pageIndex += deltaPages
            doc.tables[i].rect.y += deltaY
        }
        for i in doc.mindMaps.indices where doc.mindMaps[i].pageIndex >= start {
            doc.mindMaps[i].pageIndex += deltaPages
            for n in doc.mindMaps[i].nodes.indices { doc.mindMaps[i].nodes[n].position.y += deltaY }
        }
        for i in doc.pins.indices where doc.pins[i].pageIndex >= start {
            doc.pins[i].pageIndex += deltaPages
            doc.pins[i].position.y += deltaY
        }
    }

    static func destinationOffset(pages: [VeritasPage], index: Int, zoom: Double, height: Double) -> Double? {
        guard pages.indices.contains(index), zoom > 0, height > 0 else { return nil }
        let top = pages.prefix(index).reduce(0.0) { $0 + $1.height + VeritasPageLayout.gap }
        return VeritasPageLayout.clampedVerticalOffset(76 - top * zoom,
            contentHeight: VeritasPageLayout.contentHeight(pages: pages), zoom: zoom, viewportHeight: height)
    }

    private func performMovePages(from: IndexSet, to: Int, expandSharedPDF: Bool) {
        var doc = document
        let pages = doc.pages
        var movingIndices = Array(from).sorted()
        if expandSharedPDF {
            let names = Set(movingIndices.compactMap { pages.indices.contains($0) ? pages[$0].pdfAssetFilename : nil })
            movingIndices = pages.indices.filter { idx in
                guard let name = pages[idx].pdfAssetFilename else { return false }
                return names.contains(name)
            }
        }
        guard !movingIndices.isEmpty, movingIndices.allSatisfy({ pages.indices.contains($0) }) else { return }
        let movingSet = Set(movingIndices)
        let moving = movingIndices.map { pages[$0] }
        var remaining = pages.enumerated().filter { !movingSet.contains($0.offset) }.map { $0.element }
        let removedBefore = movingIndices.filter { $0 < to }.count
        let insertion = max(0, min(remaining.count, to - removedBefore))
        remaining.insert(contentsOf: moving, at: insertion)
        guard remaining.map(\.id) != pages.map(\.id) else { return }

        let oldOffsets = computePageYOffsets()
        var newOffsets: [Int: Double] = [:]
        var runY = 0.0
        for (idx, page) in remaining.enumerated() {
            newOffsets[idx] = runY
            runY += page.height + VeritasPageLayout.gap
        }
        var newIndexByOldIndex: [Int: Int] = [:]
        var oldIndexByID: [UUID: Int] = [:]
        for (idx, page) in pages.enumerated() { oldIndexByID[page.id] = idx }
        for (newIdx, page) in remaining.enumerated() {
            if let oldIdx = oldIndexByID[page.id] { newIndexByOldIndex[oldIdx] = newIdx }
        }
        remapContent(oldToNewPageIndex: newIndexByOldIndex, oldYOffsets: oldOffsets, newYOffsets: newOffsets, into: &doc)

        let movingIDs = Set(moving.map { $0.id })
        let earliestAffectedIdx = min(movingIndices.min() ?? 0, insertion)
        for i in remaining.indices { remaining[i].index = i }
        doc.pages = remaining
        doc.modifiedAt = Date()
        // Binding reads inside a List move can still refer to the old order.
        // Publish the same remapped snapshot to the editor, index and store.
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            document = doc
            let destination = doc.pages.firstIndex(where: { movingIDs.contains($0.id) }) ?? currentPageIndex
            currentPageIndex = destination
            onPagesRemovedFrom?(earliestAffectedIdx)
            onStructureChanged?(doc, destination)
            onSaveDocument?(doc)
        }
    }

    static func remapInk(_ strokes: inout [InkStroke],
                         using remap: (Int) -> (index: Int, delta: Double)?) {
        for i in strokes.indices {
            guard let m = remap(strokes[i].pageIndex) else { continue }
            strokes[i].pageIndex = m.index
            if m.delta != 0 {
                for s in strokes[i].segments.indices {
                    strokes[i].segments[s].p0.y += m.delta
                    strokes[i].segments[s].cp1.y += m.delta
                    strokes[i].segments[s].cp2.y += m.delta
                    strokes[i].segments[s].p1.y += m.delta
                }
                // Pure vertical translation: shifting every segment by `delta`
                // shifts the computed bounds by exactly `delta`, so updating
                // bounds.y directly is exact and avoids re-walking every segment.
                strokes[i].bounds.y += m.delta
            }
        }
    }

    private func remapContent(oldToNewPageIndex: [Int: Int], oldYOffsets: [Int: Double], newYOffsets: [Int: Double], into doc: inout VeritasDocument) {
        func remap(_ pageIndex: Int) -> (index: Int, delta: Double)? {
            guard let newIdx = oldToNewPageIndex[pageIndex] else { return nil }
            let delta = (newYOffsets[newIdx] ?? 0) - (oldYOffsets[pageIndex] ?? 0)
            if delta == 0, newIdx == pageIndex { return nil }
            return (newIdx, delta)
        }
        Self.remapInk(&doc.strokes, using: remap)
        for i in doc.shapes.indices {
            guard let m = remap(doc.shapes[i].pageIndex) else { continue }
            doc.shapes[i].pageIndex = m.index
            doc.shapes[i].rect.y += m.delta
            if let p = doc.shapes[i].lineStart { doc.shapes[i].lineStart = Vec2(p.x, p.y + m.delta) }
            if let p = doc.shapes[i].lineEnd { doc.shapes[i].lineEnd = Vec2(p.x, p.y + m.delta) }
            if let p = doc.shapes[i].controlPoint { doc.shapes[i].controlPoint = Vec2(p.x, p.y + m.delta) }
            if let way = doc.shapes[i].orthogonalWaypoints { doc.shapes[i].orthogonalWaypoints = way.map { Vec2($0.x, $0.y + m.delta) } }
            for eIdx in doc.shapes[i].erasedPaths.indices {
                doc.shapes[i].erasedPaths[eIdx].points = doc.shapes[i].erasedPaths[eIdx].points.map { Vec2($0.x, $0.y + m.delta) }
            }
        }
        for i in doc.textBoxes.indices {
            guard let m = remap(doc.textBoxes[i].pageIndex) else { continue }
            doc.textBoxes[i].pageIndex = m.index
            doc.textBoxes[i].rect.y += m.delta
        }
        for i in doc.images.indices {
            guard let m = remap(doc.images[i].pageIndex) else { continue }
            doc.images[i].pageIndex = m.index
            doc.images[i].rect.y += m.delta
        }
        for i in doc.stickers.indices {
            guard let m = remap(doc.stickers[i].pageIndex) else { continue }
            doc.stickers[i].pageIndex = m.index
            doc.stickers[i].rect.y += m.delta
        }
        for i in doc.mediaEmbeds.indices {
            guard let m = remap(doc.mediaEmbeds[i].pageIndex) else { continue }
            doc.mediaEmbeds[i].pageIndex = m.index
            doc.mediaEmbeds[i].rect.y += m.delta
        }
        for i in doc.tapes.indices {
            guard let m = remap(doc.tapes[i].pageIndex) else { continue }
            doc.tapes[i].pageIndex = m.index
            doc.tapes[i].start.y += m.delta
            doc.tapes[i].end.y += m.delta
            doc.tapes[i].points = doc.tapes[i].points.map { Vec2($0.x, $0.y + m.delta) }
        }
        for i in doc.tables.indices {
            guard let m = remap(doc.tables[i].pageIndex) else { continue }
            doc.tables[i].pageIndex = m.index
            doc.tables[i].rect.y += m.delta
        }
        for i in doc.mindMaps.indices {
            guard let m = remap(doc.mindMaps[i].pageIndex) else { continue }
            doc.mindMaps[i].pageIndex = m.index
            for n in doc.mindMaps[i].nodes.indices { doc.mindMaps[i].nodes[n].position.y += m.delta }
        }
        for i in doc.pins.indices {
            guard let m = remap(doc.pins[i].pageIndex) else { continue }
            doc.pins[i].pageIndex = m.index
            doc.pins[i].position.y += m.delta
        }
    }

    private func togglePageSelection(_ id: UUID) {
        if selectedPageIDs.contains(id) { selectedPageIDs.remove(id) } else { selectedPageIDs.insert(id) }
    }

    private func handleSelectingTapPage(_ page: VeritasPage) {
        if selectedPageIDs.contains(page.id) {
            selectedPageIDs.remove(page.id)
            return
        }
        if sharedPDFPageCount(page) > 1 {
            presentPDFScopeDialog(.selectPages(pages: [page], replaceExisting: false))
            return
        }
        selectedPageIDs.insert(page.id)
    }

    private func selectPageWithPDFScope(_ page: VeritasPage, replaceExisting: Bool, fromContextMenu: Bool) {
        if sharedPDFPageCount(page) > 1 {
            presentPDFScopeDialog(.selectPages(pages: [page], replaceExisting: replaceExisting), fromContextMenu: fromContextMenu)
            return
        }
        isSelecting = true
        if replaceExisting {
            selectedPageIDs = [page.id]
            selectedMediaKeys.removeAll()
        } else {
            selectedPageIDs.insert(page.id)
        }
    }

    private func toggleMediaSelection(_ key: String) {
        if selectedMediaKeys.contains(key) { selectedMediaKeys.remove(key) } else { selectedMediaKeys.insert(key) }
    }

    private func handleSelectingTapMedia(_ key: String) {
        if selectedMediaKeys.contains(key) {
            selectedMediaKeys.remove(key)
            syncSelectedMediaToCanvas()
            return
        }
        if let pdfID = uuid(from: key, prefix: "pdf:"),
           let pdfPage = document.pages.first(where: { $0.id == pdfID }),
           sharedPDFPageCount(pdfPage) > 1 {
            presentPDFScopeDialog(.selectWhiteboardPDF(pages: [pdfPage], clickedKey: key, replaceExisting: false))
            return
        }
        selectedMediaKeys.insert(key)
        syncSelectedMediaToCanvas(preferredFocusKey: key)
    }

    private func selectMediaWithPDFScope(key: String, replaceExisting: Bool, fromContextMenu: Bool) {
        if let pdfID = uuid(from: key, prefix: "pdf:"),
           let pdfPage = document.pages.first(where: { $0.id == pdfID }),
           sharedPDFPageCount(pdfPage) > 1 {
            presentPDFScopeDialog(
                .selectWhiteboardPDF(pages: [pdfPage], clickedKey: key, replaceExisting: replaceExisting),
                fromContextMenu: fromContextMenu
            )
            return
        }
        isSelecting = true
        if replaceExisting {
            selectedMediaKeys = [key]
            selectedPageIDs.removeAll()
        } else {
            selectedMediaKeys.insert(key)
        }
        syncSelectedMediaToCanvas(preferredFocusKey: key)
    }

    private func resolveMediaItem(forKey key: String) -> (id: UUID, kind: String, rect: RectD)? {
        if let id = uuid(from: key, prefix: "image:"), let obj = document.images.first(where: { $0.id == id }) {
            return (id, "image", obj.rect)
        }
        if let id = uuid(from: key, prefix: "textbox:"), let obj = document.textBoxes.first(where: { $0.id == id }) {
            return (id, "textbox", obj.rect)
        }
        if let id = uuid(from: key, prefix: "sticker:"), let obj = document.stickers.first(where: { $0.id == id }) {
            return (id, "sticker", obj.rect)
        }
        if let id = uuid(from: key, prefix: "media:"), let obj = document.mediaEmbeds.first(where: { $0.id == id }) {
            return (id, "media", obj.rect)
        }
        if let id = uuid(from: key, prefix: "pdf:"), let page = document.pages.first(where: { $0.id == id }) {
            return (id, "pdf", whiteboardPDFRect(for: page))
        }
        return nil
    }

    private func syncSelectedMediaToCanvas(preferredFocusKey: String? = nil) {
        isHandlingDrawerTap = true
        defer { DispatchQueue.main.async { isHandlingDrawerTap = false } }
        var imageIDs: [UUID] = []
        var textBoxIDs: [UUID] = []
        var stickerIDs: [UUID] = []
        var mediaEmbedIDs: [UUID] = []
        var pdfPageIDs: [UUID] = []
        var rects: [RectD] = []

        for key in selectedMediaKeys {
            guard let item = resolveMediaItem(forKey: key) else { continue }
            rects.append(item.rect)
            switch item.kind {
            case "image": imageIDs.append(item.id)
            case "textbox": textBoxIDs.append(item.id)
            case "sticker": stickerIDs.append(item.id)
            case "media": mediaEmbedIDs.append(item.id)
            case "pdf": pdfPageIDs.append(item.id)
            default: break
            }
        }

        let totalCount = imageIDs.count + textBoxIDs.count + stickerIDs.count + mediaEmbedIDs.count + pdfPageIDs.count
        guard totalCount > 0 else {
            onClearItemSelection?()
            return
        }

        if totalCount == 1 {
            let singleKey = selectedMediaKeys.first(where: { resolveMediaItem(forKey: $0) != nil })
            if let singleKey, let item = resolveMediaItem(forKey: singleKey) {
                onSelectItemID?(item.id, item.kind)
                onJumpToCanvasRect?(item.rect)
            }
            return
        }

        if let onSelectMediaItems {
            onSelectMediaItems(imageIDs, stickerIDs, mediaEmbedIDs, pdfPageIDs)
            if !textBoxIDs.isEmpty {
                onSelectExcerptTextBoxes?(textBoxIDs)
            }
        } else if let focusKey = preferredFocusKey ?? selectedMediaKeys.first,
                  let item = resolveMediaItem(forKey: focusKey) {
            onSelectItemID?(item.id, item.kind)
        }

        if let focusKey = preferredFocusKey, let item = resolveMediaItem(forKey: focusKey) {
            onJumpToCanvasRect?(item.rect)
        } else if let firstRect = rects.first {
            let unionRect = rects.dropFirst().reduce(firstRect) { $0.union($1) }
            onJumpToCanvasRect?(unionRect)
        }
    }

    private func selectAllItems() {
        if !isWhiteboard {
            selectedPageIDs = Set(document.pages.map { $0.id })
            selectedMediaKeys = []
            return
        }
        selectedPageIDs = []
        var keys = Set<String>()
        keys.formUnion(document.images.map { "image:\($0.id.uuidString)" })
        keys.formUnion(document.stickers.map { "sticker:\($0.id.uuidString)" })
        keys.formUnion(document.mediaEmbeds.map { "media:\($0.id.uuidString)" })
        keys.formUnion(document.pages.filter { $0.pdfAssetFilename != nil }.map { "pdf:\($0.id.uuidString)" })
        selectedMediaKeys = keys
        syncSelectedMediaToCanvas()
    }

    private func copySelection() {
        if !selectedPageIDs.isEmpty {
            let pages = document.pages.filter { selectedPageIDs.contains($0.id) }
            copyPages(pages)
        } else if !selectedMediaKeys.isEmpty {
            copyMediaWithPDFScope(keys: selectedMediaKeys)
        }
    }

    private func cutSelection() {
        if !selectedPageIDs.isEmpty {
            let pages = document.pages.filter { selectedPageIDs.contains($0.id) }
            cutPages(pages, clearSelectionAfter: true)
        } else if !selectedMediaKeys.isEmpty {
            cutMediaWithPDFScope(keys: selectedMediaKeys, clearSelectionAfter: true)
        }
    }

    private func duplicateSelection() {
        if !selectedPageIDs.isEmpty {
            let pages = document.pages.filter { selectedPageIDs.contains($0.id) }
            duplicatePages(pages)
        } else if !selectedMediaKeys.isEmpty {
            duplicateMediaWithPDFScope(keys: selectedMediaKeys)
        }
    }

    private func clearSelection() {
        if !selectedPageIDs.isEmpty {
            clearPages(document.pages.filter { selectedPageIDs.contains($0.id) }, clearSelectionAfter: true)
        } else if !selectedMediaKeys.isEmpty {
            deleteMediaWithPDFScope(keys: selectedMediaKeys, clearSelectionAfter: true)
        }
    }

    private func deleteSelection() {
        if !selectedPageIDs.isEmpty {
            deletePages(document.pages.filter { selectedPageIDs.contains($0.id) }, clearSelectionAfter: true)
        } else if !selectedMediaKeys.isEmpty {
            deleteMediaWithPDFScope(keys: selectedMediaKeys, clearSelectionAfter: true)
        }
    }

    @discardableResult
    private func copyMedia(keys: Set<String>) -> Bool {
        var snap = PageManagerMediaSnapshot()
        snap.pageYOffsets = computePageYOffsets()
        for key in keys {
            if let id = uuid(from: key, prefix: "image:"), let obj = document.images.first(where: { $0.id == id }) {
                snap.images.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "textbox:"), let obj = document.textBoxes.first(where: { $0.id == id }) {
                snap.textBoxes.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "sticker:"), let obj = document.stickers.first(where: { $0.id == id }) {
                snap.stickers.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "media:"), let obj = document.mediaEmbeds.first(where: { $0.id == id }) {
                snap.mediaEmbeds.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "pdf:"), let page = document.pages.first(where: { $0.id == id }) {
                if isWhiteboard {
                    snap.pdfSnapshots.append(
                        PageManagerPageSnapshot(
                            page: page,
                            yOffset: snap.pageYOffsets[page.index] ?? (Double(page.index) * (page.height + VeritasPageLayout.gap)),
                            strokes: [], shapes: [], textBoxes: [], images: [], stickers: [],
                            mediaEmbeds: [], tapes: [], tables: [], mindMaps: [], pins: []
                        )
                    )
                } else {
                    snap.pdfSnapshots.append(snapshot(for: page, yOffsets: snap.pageYOffsets))
                }
                snap.sourcePageIndex = page.index
            }
        }
        guard !(snap.images.isEmpty && snap.textBoxes.isEmpty && snap.stickers.isEmpty && snap.mediaEmbeds.isEmpty && snap.pdfSnapshots.isEmpty) else { return false }
        PageManagerClipboard.shared.mediaSnapshot = snap
        PageManagerClipboard.shared.pageSnapshots.removeAll()
        return true
    }

    private func cutMedia(keys: Set<String>) {
        guard copyMedia(keys: keys) else { return }
        onPushUndo?()
        deleteMedia(keys: keys)
    }

    private func duplicateMedia(keys: Set<String>) {
        guard copyMedia(keys: keys) else { return }
        onPushUndo?()
        pasteClipboard(pushUndo: false)
    }

    private func deleteMedia(keys: Set<String>) {
        let imageIDs = Set(keys.compactMap { uuid(from: $0, prefix: "image:") })
        let textBoxIDs = Set(keys.compactMap { uuid(from: $0, prefix: "textbox:") })
        let stickerIDs = Set(keys.compactMap { uuid(from: $0, prefix: "sticker:") })
        let mediaIDs = Set(keys.compactMap { uuid(from: $0, prefix: "media:") })
        let pdfIDs = Set(keys.compactMap { uuid(from: $0, prefix: "pdf:") })
        for id in mediaIDs {
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([id]))
        }
        document.images.removeAll { imageIDs.contains($0.id) }
        document.textBoxes.removeAll { textBoxIDs.contains($0.id) }
        document.stickers.removeAll { stickerIDs.contains($0.id) }
        document.mediaEmbeds.removeAll { mediaIDs.contains($0.id) }
        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
        if !pdfIDs.isEmpty {
            deleteWhiteboardPDFPages(ids: pdfIDs)
        } else {
            finishMutation()
        }
    }

    /// Removes whiteboard PDF pages without wiping unrelated `pageIndex == 0`
    /// Infinite Canvas strokes or items, then renumbers remaining pages.
    private func deleteWhiteboardPDFPages(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        reindexPages()
        var doc = document
        let beforeCount = doc.pages.count
        doc.pages.removeAll { ids.contains($0.id) && $0.pdfAssetFilename != nil }
        guard doc.pages.count != beforeCount else {
            finishMutation()
            return
        }
        UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &doc)
        for i in doc.pages.indices { doc.pages[i].index = i }
        document = doc
        onPagesRemovedFrom?(doc.pages.count)
        finishMutation()
    }

    private func uuid(from key: String, prefix: String) -> UUID? {
        guard key.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(key.dropFirst(prefix.count)))
    }

    private func pasteClipboard(pushUndo: Bool = true) {
        let canPastePages = !PageManagerClipboard.shared.pageSnapshots.isEmpty && !isWhiteboard
        let canPasteMedia = PageManagerClipboard.shared.mediaSnapshot != nil
        guard canPastePages || canPasteMedia else { return }
        reindexPages()
        if pushUndo { onPushUndo?() }
        if canPastePages, !PageManagerClipboard.shared.pageSnapshots.isEmpty {
            let insertion = min(document.pages.count, currentPageIndex + 1)
            insertPageSnapshots(PageManagerClipboard.shared.pageSnapshots, at: insertion)
            return
        }
        if let media = PageManagerClipboard.shared.mediaSnapshot {
            let targetPage = isWhiteboard ? 0 : max(0, min(currentPageIndex, max(0, document.pages.count - 1)))
            let offsets = computePageYOffsets()
            let targetY = offsets[targetPage] ?? 0
            let sourceY = media.pageYOffsets[media.sourcePageIndex] ?? 0
            let delta = targetY - sourceY
            var doc = document
            for var image in media.images {
                image.id = UUID()
                image.pageIndex = targetPage
                image.rect.y += delta
                doc.images.append(image)
            }
            for var box in media.textBoxes {
                box.id = UUID()
                box.pageIndex = targetPage
                box.rect.y += delta
                doc.textBoxes.append(box)
            }
            for var sticker in media.stickers {
                sticker.id = UUID()
                sticker.pageIndex = targetPage
                sticker.rect.y += delta
                doc.stickers.append(sticker)
            }
            for var embed in media.mediaEmbeds {
                embed.id = UUID()
                embed.pageIndex = targetPage
                embed.rect.y += delta
                doc.mediaEmbeds.append(embed)
            }
            if isWhiteboard {
                for snap in media.pdfSnapshots {
                    var newPage = snap.page
                    newPage.id = UUID()
                    newPage.index = doc.pages.count
                    newPage.originX = (newPage.originX ?? 0) + 24
                    newPage.originY = (newPage.originY ?? 0) + 24
                    doc.pages.append(newPage)
                    appendPageContent(snap, pageIndex: newPage.index, offset: Vec2(24, 24), into: &doc)
                }
            }
            document = doc
            finishMutation()
        }
    }

    private var pendingPDFPageCount: Int {
        switch pendingPDFAction {
        case .copyPages(let pages), .cutPages(let pages, _), .deletePages(let pages, _),
             .duplicatePages(let pages), .clearPages(let pages, _), .selectPages(let pages, _):
            return pages.compactMap { $0.pdfAssetFilename }.first.map { name in
                document.pages.filter { $0.pdfAssetFilename == name }.count
            } ?? 1
        case .movePages(let from, _):
            guard let name = from.compactMap({ idx in
                document.pages.indices.contains(idx) ? document.pages[idx].pdfAssetFilename : nil
            }).first else { return 1 }
            return document.pages.filter { $0.pdfAssetFilename == name }.count
        case .copyWhiteboardPDF(let pages, _), .cutWhiteboardPDF(let pages, _, _),
             .deleteWhiteboardPDF(let pages, _, _), .duplicateWhiteboardPDF(let pages, _),
             .selectWhiteboardPDF(let pages, _, _):
            return pages.compactMap { $0.pdfAssetFilename }.first.map { name in
                document.pages.filter { $0.pdfAssetFilename == name }.count
            } ?? 1
        case .copyMedia, .cutMedia, .none:
            return 1
        }
    }

    private var pendingPDFDialogTitle: String {
        switch pendingPDFAction {
        case .selectPages, .selectWhiteboardPDF:
            return "Select just this page or the whole PDF document (\(pendingPDFPageCount) pages)?"
        default:
            return "This page is part of a PDF with \(pendingPDFPageCount) pages."
        }
    }

    private var pendingPDFSingleScopeLabel: String {
        let count: Int
        switch pendingPDFAction {
        case .copyPages(let pages), .cutPages(let pages, _), .deletePages(let pages, _),
             .duplicatePages(let pages), .clearPages(let pages, _):
            count = pages.count
        case .copyWhiteboardPDF(let pages, _), .cutWhiteboardPDF(let pages, _, _),
             .deleteWhiteboardPDF(let pages, _, _), .duplicateWhiteboardPDF(let pages, _):
            count = pages.count
        default:
            count = 1
        }
        return count > 1 ? "Selected Pages Only (\(count))" : "This Page Only"
    }

    private var pendingPDFDialogMessage: String {
        switch pendingPDFAction {
        case .selectPages, .selectWhiteboardPDF:
            return "Choose whether to select only this page or every page sharing the same PDF file."
        default:
            return "Choose whether to affect only this page or every page sharing the same PDF file."
        }
    }

    private func executePendingPDFAction(entirePDF: Bool) {
        guard let action = pendingPDFAction else { return }
        pendingPDFAction = nil
        switch action {
        case .copyPages(let pages):
            performCopyPages(entirePDF ? expandedPDFPages(pages) : pages)
        case .cutPages(let pages, let clearSelectionAfter):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            onPushUndo?()
            performCopyPages(targets)
            performDeletePages(targets)
            if clearSelectionAfter { selectedPageIDs.removeAll() }
        case .deletePages(let pages, let clearSelectionAfter):
            onPushUndo?()
            performDeletePages(entirePDF ? expandedPDFPages(pages) : pages)
            if clearSelectionAfter { selectedPageIDs.removeAll() }
        case .duplicatePages(let pages):
            onPushUndo?()
            performDuplicatePages(entirePDF ? expandedPDFPages(pages) : pages)
        case .clearPages(let pages, let clearSelectionAfter):
            onPushUndo?()
            performClearPages(entirePDF ? expandedPDFPages(pages) : pages)
            if clearSelectionAfter { selectedPageIDs.removeAll() }
        case .movePages(let from, let to):
            onPushUndo?()
            performMovePages(from: from, to: to, expandSharedPDF: entirePDF)
        case .selectPages(let pages, let replaceExisting):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            isSelecting = true
            if replaceExisting {
                selectedPageIDs = Set(targets.map(\.id))
                selectedMediaKeys.removeAll()
            } else {
                selectedPageIDs.formUnion(targets.map(\.id))
            }
        case .selectWhiteboardPDF(let pages, let clickedKey, let replaceExisting):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            let targetKeys = Set(targets.map { "pdf:\($0.id.uuidString)" })
            isSelecting = true
            if replaceExisting {
                selectedMediaKeys = targetKeys
                selectedPageIDs.removeAll()
            } else {
                selectedMediaKeys.formUnion(targetKeys)
            }
            syncSelectedMediaToCanvas(preferredFocusKey: clickedKey)
        case .copyMedia(let key):
            copyMedia(keys: [key])
        case .cutMedia(let key):
            cutMedia(keys: [key])
        case .copyWhiteboardPDF(let pages, let keys):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            performWhiteboardPDFMediaCopy(
                expandedPages: targets,
                nonPDFKeys: keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
            )
        case .cutWhiteboardPDF(let pages, let keys, let clearSelectionAfter):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            let nonPDFKeys = keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
            onPushUndo?()
            performWhiteboardPDFMediaCopy(expandedPages: targets, nonPDFKeys: nonPDFKeys)
            if !nonPDFKeys.isEmpty {
                deleteMedia(keys: nonPDFKeys)
            }
            deleteWhiteboardPDFPages(ids: Set(targets.map(\.id)))
            if clearSelectionAfter {
                selectedMediaKeys.subtract(keys)
                selectedMediaKeys.subtract(targets.map { "pdf:\($0.id.uuidString)" })
                syncSelectedMediaToCanvas()
            }
        case .deleteWhiteboardPDF(let pages, let keys, let clearSelectionAfter):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            let nonPDFKeys = keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
            onPushUndo?()
            if !nonPDFKeys.isEmpty {
                deleteMedia(keys: nonPDFKeys)
            }
            deleteWhiteboardPDFPages(ids: Set(targets.map(\.id)))
            if clearSelectionAfter {
                selectedMediaKeys.subtract(keys)
                selectedMediaKeys.subtract(targets.map { "pdf:\($0.id.uuidString)" })
                syncSelectedMediaToCanvas()
            } else {
                selectedMediaKeys.subtract(targets.map { "pdf:\($0.id.uuidString)" })
                if !selectedMediaKeys.isEmpty {
                    syncSelectedMediaToCanvas()
                }
            }
        case .duplicateWhiteboardPDF(let pages, let keys):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            let nonPDFKeys = keys.filter { uuid(from: $0, prefix: "pdf:") == nil }
            onPushUndo?()
            performWhiteboardPDFMediaCopy(
                expandedPages: targets,
                nonPDFKeys: nonPDFKeys
            )
            pasteClipboard(pushUndo: false)
        }
    }

    private func reindexPages() {
        // One batched binding write instead of one full-document get/set round
        // trip per page, and zero writes when indices are already consistent.
        var doc = document
        var didChange = false
        for i in doc.pages.indices where doc.pages[i].index != i {
            doc.pages[i].index = i
            didChange = true
        }
        if didChange { document = doc }
    }

    private func whiteboardPDFRect(for page: VeritasPage) -> RectD {
        RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
    }

    private func computePageYOffsets() -> [Int: Double] {
        var map: [Int: Double] = [:]
        map.reserveCapacity(document.pages.count)
        var runY = 0.0
        // Key by ARRAY position: content `pageIndex` is defined against the
        // page array order (see `pageIndex(at:)`), never against a possibly
        // stale `page.index` stored on old or imported documents.
        for (pos, p) in document.pages.enumerated() {
            map[pos] = runY
            runY += p.height + VeritasPageLayout.gap
        }
        return map
    }

    /// Single pass over ink/shapes/images so the drawer never does O(pages ×
    /// content) scanning while it is opening.
    private func computePageContent() -> [Int: PageDrawerPageContent] {
        var map: [Int: PageDrawerPageContent] = [:]
        map.reserveCapacity(document.pages.count)
        for st in document.strokes {
            map[st.pageIndex, default: PageDrawerPageContent()].strokes.append(st)
        }
        for sh in document.shapes {
            map[sh.pageIndex, default: PageDrawerPageContent()].shapes.append(sh)
        }
        for im in document.images {
            map[im.pageIndex, default: PageDrawerPageContent()].images.append(im)
        }
        for (idx, var content) in map {
            content.signature = PageDrawerPageContent.signature(for: content)
            map[idx] = content
        }
        return map
    }

    private static func cachedThumbnail(for key: String) -> UIImage? {
        PageDrawerThumbnailCache.shared.thumbnail(for: key)
    }

    nonisolated fileprivate static func downsampledImage(at url: URL, maxPixelSize: CGFloat = 120) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImg)
    }

    private func pdfThumbnail(for page: VeritasPage) -> UIImage? {
        guard let assetDirectory,
              let filename = page.pdfAssetFilename,
              let pageIdx = page.pdfPageIndex else { return nil }
        let resolvedPath = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory).path
        let key = "wbpdf|\(resolvedPath)#\(pageIdx)"
        return Self.cachedThumbnail(for: key)
    }

    private func prewarmVisiblePageThumbnails(pageContent: [Int: PageDrawerPageContent], yOffsets: [Int: Double]) {
        guard !document.pages.isEmpty else { return }
        let center = max(0, min(currentPageIndex, document.pages.count - 1))
        let lo = max(0, center - 4)
        let hi = min(document.pages.count - 1, center + 14)
        let docSnapshot = document
        let assetDirSnapshot = assetDirectory
        let pagesSlice = Array(document.pages[lo...hi])
        Task.detached(priority: .utility) {
            for p in pagesSlice {
                if Task.isCancelled { break }
                let content = pageContent[p.index] ?? PageDrawerPageContent()
                let yOff = yOffsets[p.index] ?? 0.0
                let pdfTag = p.pdfAssetFilename ?? "none"
                let pdfIdx = p.pdfPageIndex ?? -1
                let key = "\(docSnapshot.id.uuidString)|\(p.id.uuidString)|\(pdfTag)|\(pdfIdx)|\(docSnapshot.paperColor.rawValue)|\(docSnapshot.paperPattern.rawValue)|\(content.signature)"
                if PageDrawerThumbnailCache.shared.thumbnail(for: key) != nil { continue }
                _ = await VeritasThumbnailPipeline.shared.enqueueRender(key: "page|\(key)") {
                    if let mem = PageDrawerThumbnailCache.shared.thumbnail(for: key) { return mem }
                    if let disk = PageDrawerThumbnailCache.shared.loadThumbnailFromDisk(for: key) {
                        PageDrawerThumbnailCache.shared.storeThumbnail(disk, for: key)
                        return disk
                    }
                    let rendered = PageDrawerThumbnailView.renderThumbnailImage(
                        document: docSnapshot,
                        page: p,
                        pageYOffset: yOff,
                        assetDirectory: assetDirSnapshot,
                        content: content,
                        pixelSize: CGSize(width: 104, height: 136)
                    )
                    if let rendered {
                        PageDrawerThumbnailCache.shared.storeThumbnail(rendered, for: key)
                    }
                    return rendered
                }
            }
        }
    }
}

// MARK: - Page & Media Clipboard

struct PageManagerPageSnapshot {
    var page: VeritasPage
    var yOffset: Double
    var strokes: [InkStroke]
    var shapes: [ShapeObject]
    var textBoxes: [NoteTextBox]
    var images: [VeritasImageObject]
    var stickers: [StickerObject]
    var mediaEmbeds: [MediaEmbedObject]
    var tapes: [TapeStrip]
    var tables: [VeritasTableObject]
    var mindMaps: [VeritasMindMapObject]
    var pins: [VeritasPinObject]
}

struct PageManagerMediaSnapshot {
    var images: [VeritasImageObject] = []
    var textBoxes: [NoteTextBox] = []
    var stickers: [StickerObject] = []
    var mediaEmbeds: [MediaEmbedObject] = []
    var pdfSnapshots: [PageManagerPageSnapshot] = []
    var pageYOffsets: [Int: Double] = [:]
    var sourcePageIndex: Int = 0
}

@MainActor
final class PageManagerClipboard {
    static let shared = PageManagerClipboard()
    var pageSnapshots: [PageManagerPageSnapshot] = []
    var mediaSnapshot: PageManagerMediaSnapshot?

    var hasContent: Bool { !pageSnapshots.isEmpty || mediaSnapshot != nil }

    func clear() {
        pageSnapshots.removeAll()
        mediaSnapshot = nil
    }
}


// MARK: - Async Cached Page Preview Thumbnail (Fast even on 300+ Page PDFs)

private final class PageDrawerThumbnailCache: @unchecked Sendable {
    static let shared = PageDrawerThumbnailCache()
    private let thumbCache = NSCache<NSString, UIImage>()
    private let diskQueue = DispatchQueue(label: "veritas.pageDrawerThumbnails", qos: .utility)

    private static let diskFolderName = "VeritasPageDrawerThumbs"
    private static let diskFileLimit = 600

    private init() {
        thumbCache.countLimit = 220
        DispatchQueue.global(qos: .utility).async {
            PageDrawerThumbnailCache.pruneDiskCacheIfNeeded()
        }
    }

    func thumbnail(for key: String) -> UIImage? {
        thumbCache.object(forKey: key as NSString)
    }

    func storeThumbnail(_ img: UIImage, for key: String) {
        // Memory hit for the current session…
        thumbCache.setObject(img, forKey: key as NSString)
        // …and a durable JPEG copy so reopening the drawer after a relaunch is instant.
        guard let data = img.jpegData(compressionQuality: 0.78) else { return }
        let url = Self.diskURL(for: key, ext: "jpg")
        diskQueue.async {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Called from the thumbnail's detached task, never from `body`.
    func loadThumbnailFromDisk(for key: String) -> UIImage? {
        UIImage(contentsOfFile: Self.diskURL(for: key, ext: "jpg").path)
            ?? UIImage(contentsOfFile: Self.diskURL(for: key, ext: "png").path)
    }

    private static func diskDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(diskFolderName, isDirectory: true)
    }

    private static func diskURL(for key: String, ext: String = "jpg") -> URL {
        diskDirectory().appendingPathComponent(stableHash(key) + ".\(ext)")
    }

    /// FNV-1a: deterministic across launches (Swift's `hashValue` is not).
    private static func stableHash(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    private static func pruneDiskCacheIfNeeded() {
        let fm = FileManager.default
        let dir = Self.diskDirectory()
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return }
        guard files.count > Self.diskFileLimit else { return }
        let sorted = files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return da < db
        }
        for url in sorted.prefix(files.count - Self.diskFileLimit) {
            try? fm.removeItem(at: url)
        }
    }

    func pdfDocument(at url: URL) -> PDFDocument? {
        VeritasThumbnailPipeline.shared.pdfDocument(at: url)
    }

    func drawLockedPDFPage(url: URL, pageIndex: Int, in cg: CGContext, pixelSize: CGSize) -> Bool {
        VeritasThumbnailPipeline.shared.drawPDFPage(
            at: url,
            pageIndex: pageIndex,
            in: cg,
            targetRect: CGRect(origin: .zero, size: pixelSize),
            fillWhiteBackground: false
        )
    }
}

private struct PageDrawerPageContent: Sendable {
    var strokes: [InkStroke] = []
    var shapes: [ShapeObject] = []
    var images: [VeritasImageObject] = []
    var signature: String = "empty"

    /// Cheap content fingerprint used to key the thumbnail cache. It must stay
    /// stable when a page is merely reordered (its strokes/shapes move with
    /// it) and change when its visible content is edited.
    static func signature(for content: PageDrawerPageContent) -> String {
        var parts: [String] = []
        parts.append("s\(content.strokes.count)")
        if let last = content.strokes.last { parts.append(last.id.uuidString) }
        var shapeAcc = 0.0
        for sh in content.shapes {
            shapeAcc += sh.rect.x + sh.rect.y + sh.rect.width + sh.rect.height
        }
        parts.append("sh\(content.shapes.count):\(Int(shapeAcc))")
        parts.append("i\(content.images.count)")
        if let last = content.images.last { parts.append(last.id.uuidString) }
        return parts.joined(separator: "|")
    }
}

private struct PageDrawerThumbnailView: View {
    let document: VeritasDocument
    let page: VeritasPage
    let pageYOffset: Double
    let assetDirectory: URL?
    let isCurrentPage: Bool
    let palette: VeritasThemePalette
    let content: PageDrawerPageContent

    @State private var renderedThumb: UIImage?
    @State private var renderedThumbKey: String = ""
    @State private var isLoadingThumb = false

    private var cacheKey: String {
        let pdfTag = page.pdfAssetFilename ?? "none"
        let pdfIdx = page.pdfPageIndex ?? -1
        // No page offset here: content travels with its page, so a reorder must
        // not invalidate every thumbnail in the drawer.
        return "\(document.id.uuidString)|\(page.id.uuidString)|\(pdfTag)|\(pdfIdx)|\(document.paperColor.rawValue)|\(document.paperPattern.rawValue)|\(content.signature)"
    }

    private var resolvedThumbnail: UIImage? {
        if let renderedThumb, renderedThumbKey == cacheKey {
            return renderedThumb
        }
        return PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey)
    }

    var body: some View {
        let thumbSize = CGSize(width: 52, height: 68)
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let img = resolvedThumbnail {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(rgba: document.paperColor.lightColor))
                        if isLoadingThumb {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }
            }
            .frame(width: thumbSize.width, height: thumbSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isCurrentPage ? palette.accentBlue : palette.cardBorder,
                        lineWidth: isCurrentPage ? 2.5 : 1
                    )
            )
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)

            Text("\(page.index + 1)")
                .font(.system(size: 9, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    isCurrentPage ? palette.accentBlue : Color.black.opacity(0.62),
                    in: Capsule()
                )
                .padding(3)
        }
        .task(id: cacheKey) {
            let keySnapshot = cacheKey
            if let hit = PageDrawerThumbnailCache.shared.thumbnail(for: keySnapshot) {
                renderedThumbKey = keySnapshot
                renderedThumb = hit
                isLoadingThumb = false
                return
            }
            isLoadingThumb = true
            let docSnapshot = document
            let pageSnapshot = page
            let yOffSnapshot = pageYOffset
            let assetDirSnapshot = assetDirectory
            let contentSnapshot = content
            let img: UIImage? = await VeritasThumbnailPipeline.shared.enqueueRender(key: "page|\(keySnapshot)") {
                if let mem = PageDrawerThumbnailCache.shared.thumbnail(for: keySnapshot) {
                    return mem
                }
                if let diskHit = PageDrawerThumbnailCache.shared.loadThumbnailFromDisk(for: keySnapshot) {
                    PageDrawerThumbnailCache.shared.storeThumbnail(diskHit, for: keySnapshot)
                    return diskHit
                }
                let rendered = Self.renderThumbnailImage(
                    document: docSnapshot,
                    page: pageSnapshot,
                    pageYOffset: yOffSnapshot,
                    assetDirectory: assetDirSnapshot,
                    content: contentSnapshot,
                    pixelSize: CGSize(width: 104, height: 136)
                )
                if let rendered {
                    PageDrawerThumbnailCache.shared.storeThumbnail(rendered, for: keySnapshot)
                }
                return rendered
            }
            isLoadingThumb = false
            if let img {
                renderedThumbKey = keySnapshot
                renderedThumb = img
            }
        }
    }

    nonisolated static func renderThumbnailImage(
        document: VeritasDocument,
        page: VeritasPage,
        pageYOffset: Double,
        assetDirectory: URL?,
        content: PageDrawerPageContent,
        pixelSize: CGSize
    ) -> UIImage? {
        let pageW = max(1.0, page.width)
        let pageH = max(1.0, page.height)
        let isDarkPaper = document.paperColor.isDarkPaper
        let bgRGBA = document.paperColor.lightColor
        let hasPDF = (page.pdfAssetFilename != nil && page.pdfPageIndex != nil)

        let pageStrokes = content.strokes
        let pageShapes = content.shapes
        let pageImages = content.images

        // Fast path: blank annotated PDF page uses PDFKit's direct thumbnail renderer
        // without allocating a separate UIGraphicsImageRenderer context.
        if hasPDF,
           pageStrokes.isEmpty,
           pageShapes.isEmpty,
           pageImages.isEmpty,
           let assetDirectory,
           let pdfName = page.pdfAssetFilename,
           let pdfIdx = page.pdfPageIndex {
            let url = PDFAndExportManager.resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory)
            if let fastThumb = VeritasThumbnailPipeline.shared.pdfThumbnailImage(at: url, pageIndex: pdfIdx, size: pixelSize) {
                return fastThumb
            }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: pixelSize)

            // 1. Paper Background or PDF Page Background
            var drewPDF = false
            if hasPDF,
               let assetDirectory,
               let pdfName = page.pdfAssetFilename,
               let pdfIdx = page.pdfPageIndex {
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(rect)
                drewPDF = PageDrawerThumbnailCache.shared.drawLockedPDFPage(
                    url: PDFAndExportManager.resolveAssetURL(filename: pdfName, assetDirectory: assetDirectory),
                    pageIndex: pdfIdx,
                    in: cg,
                    pixelSize: pixelSize
                )
            }
            if !drewPDF {
                cg.setFillColor(UIColor(rgba: bgRGBA).cgColor)
                cg.fill(rect)

                if document.paperPattern != .blank {
                    let patCol = UIColor(rgba: document.paperColor.patternColor)
                    cg.saveGState()
                    cg.setStrokeColor(patCol.cgColor)
                    cg.setFillColor(patCol.cgColor)
                    cg.setLineWidth(0.6)

                    switch document.paperPattern {
                    case .blank:
                        break
                    case .dotsSmall, .dotsMedium:
                        let step: CGFloat = (document.paperPattern == .dotsSmall) ? 8.0 : 11.0
                        var y: CGFloat = 8.0
                        while y < pixelSize.height - 4 {
                            var x: CGFloat = 8.0
                            while x < pixelSize.width - 4 {
                                cg.fillEllipse(in: CGRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3))
                                x += step
                            }
                            y += step
                        }
                    case .gridSmall, .gridEngineering, .isometric:
                        let step: CGFloat = 10.0
                        var x: CGFloat = step
                        while x < pixelSize.width {
                            cg.move(to: CGPoint(x: x, y: 0))
                            cg.addLine(to: CGPoint(x: x, y: pixelSize.height))
                            x += step
                        }
                        var y: CGFloat = step
                        while y < pixelSize.height {
                            cg.move(to: CGPoint(x: 0, y: y))
                            cg.addLine(to: CGPoint(x: pixelSize.width, y: y))
                            y += step
                        }
                        cg.strokePath()
                    default:
                        let step: CGFloat = 10.0
                        var y: CGFloat = 14.0
                        while y < pixelSize.height - 4 {
                            cg.move(to: CGPoint(x: 0, y: y))
                            cg.addLine(to: CGPoint(x: pixelSize.width, y: y))
                            y += step
                        }
                        cg.strokePath()
                    }
                    cg.restoreGState()
                }
            }

            let sx = Double(pixelSize.width) / pageW
            let sy = Double(pixelSize.height) / pageH
            let scale = min(sx, sy)

            // 2. Embedded Images on this page
            if let assetDirectory {
                for im in pageImages {
                    let url = PDFAndExportManager.resolveAssetURL(filename: im.assetFilename, assetDirectory: assetDirectory)
                    if let uiImg = PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 900.0) {
                        let r = CGRect(
                            x: im.rect.x * scale,
                            y: (im.rect.y - pageYOffset) * scale,
                            width: im.rect.width * scale,
                            height: im.rect.height * scale
                        )
                        uiImg.draw(in: r)
                    }
                }
            }

            // 3. Shapes & connectors on this page
            for sh in pageShapes {
                let strokeCol = hasPDF ? sh.strokeColor : sh.displayStrokeColor(isDarkPaper: isDarkPaper, contentMatchesTheme: true)
                if sh.isConnectorLike {
                    let route: [Vec2]
                    if sh.kind == .orthogonalArrow {
                        route = UniversalConnectorHelper.orthogonalRoute(for: sh)
                    } else {
                        let s = sh.lineStart ?? Vec2(sh.rect.x, sh.rect.y)
                        let e = sh.lineEnd ?? Vec2(sh.rect.maxX, sh.rect.maxY)
                        route = [s, e]
                    }
                    guard route.count >= 2 else { continue }
                    let pts = route.map { CGPoint(x: $0.x * scale, y: ($0.y - pageYOffset) * scale) }
                    cg.setStrokeColor(UIColor(rgba: strokeCol).cgColor)
                    cg.setLineWidth(max(0.75, CGFloat(sh.strokeWidth * scale)))
                    cg.setLineCap(.round)
                    cg.setLineJoin(.round)
                    cg.beginPath()
                    cg.move(to: pts[0])
                    for p in pts.dropFirst() { cg.addLine(to: p) }
                    if (sh.kind == .arrow || sh.kind == .orthogonalArrow), pts.count >= 2 {
                        let a = pts[pts.count - 2]
                        let b = pts[pts.count - 1]
                        let dx = b.x - a.x
                        let dy = b.y - a.y
                        let len = hypot(dx, dy)
                        if len > 1 {
                            let ang = atan2(dy, dx)
                            let head = min(max(2.5, CGFloat(sh.strokeWidth * scale) * 3.4), len * 0.45)
                            cg.move(to: CGPoint(x: b.x - head * cos(ang - 0.52), y: b.y - head * sin(ang - 0.52)))
                            cg.addLine(to: b)
                            cg.addLine(to: CGPoint(x: b.x - head * cos(ang + 0.52), y: b.y - head * sin(ang + 0.52)))
                        }
                    }
                    cg.strokePath()
                    continue
                }
                let r = CGRect(
                    x: sh.rect.x * scale,
                    y: (sh.rect.y - pageYOffset) * scale,
                    width: sh.rect.width * scale,
                    height: sh.rect.height * scale
                )
                if let fill = sh.fillColor {
                    let col = hasPDF ? fill : (sh.displayFillColor(isDarkPaper: isDarkPaper, contentMatchesTheme: true) ?? fill)
                    cg.setFillColor(UIColor(rgba: col).cgColor)
                    if sh.kind == .circle { cg.fillEllipse(in: r) } else { cg.fill(r) }
                }
                cg.setStrokeColor(UIColor(rgba: strokeCol).cgColor)
                cg.setLineWidth(max(0.75, CGFloat(sh.strokeWidth * scale)))
                if sh.kind == .circle { cg.strokeEllipse(in: r) } else { cg.stroke(r) }
            }

            // 4. Ink Strokes on this page
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for st in pageStrokes.prefix(250) {
                let col = st.displayColor(
                    isDarkPaper: isDarkPaper,
                    contentMatchesTheme: true,
                    isNativeDarkPaper: isDarkPaper,
                    isPDFPage: hasPDF
                )
                cg.setStrokeColor(UIColor(rgba: col).cgColor)
                cg.setLineWidth(max(0.8, CGFloat(st.baseWidth * scale)))
                cg.beginPath()
                for seg in st.segments {
                    cg.move(to: CGPoint(x: seg.p0.x * scale, y: (seg.p0.y - pageYOffset) * scale))
                    cg.addCurve(
                        to: CGPoint(x: seg.p1.x * scale, y: (seg.p1.y - pageYOffset) * scale),
                        control1: CGPoint(x: seg.cp1.x * scale, y: (seg.cp1.y - pageYOffset) * scale),
                        control2: CGPoint(x: seg.cp2.x * scale, y: (seg.cp2.y - pageYOffset) * scale)
                    )
                }
                cg.strokePath()
            }
        }
    }
}

private struct AsyncDrawerFileThumb: View {
    let cacheKey: String
    let fileURL: URL
    let fallbackIcon: String
    let accentColor: Color
    let isSelected: Bool

    @State private var loaded: UIImage?

    var body: some View {
        let img = loaded ?? PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey)
        Group {
            if let img {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: fallbackIcon)
                    .foregroundStyle(accentColor)
                    .frame(width: 28, height: 28)
                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white, accentColor)
            }
        }
        .task(id: cacheKey) {
            if let cached = PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey) {
                loaded = cached
                return
            }
            let urlSnapshot = fileURL
            let keySnapshot = cacheKey
            let decoded = await VeritasThumbnailPipeline.shared.enqueueRender(key: "media|\(keySnapshot)") {
                if let mem = PageDrawerThumbnailCache.shared.thumbnail(for: keySnapshot) { return mem }
                if let disk = PageDrawerThumbnailCache.shared.loadThumbnailFromDisk(for: keySnapshot) {
                    PageDrawerThumbnailCache.shared.storeThumbnail(disk, for: keySnapshot)
                    return disk
                }
                let thumb = PageManagerDrawer.downsampledImage(at: urlSnapshot, maxPixelSize: 120)
                if let thumb {
                    PageDrawerThumbnailCache.shared.storeThumbnail(thumb, for: keySnapshot)
                }
                return thumb
            }
            if !Task.isCancelled, let decoded {
                loaded = decoded
            }
        }
    }
}

private struct AsyncDrawerPDFThumb: View {
    let cacheKey: String
    let pdfURL: URL
    let pageIndex: Int
    let fallbackIcon: String
    let accentColor: Color
    let isSelected: Bool

    @State private var loaded: UIImage?

    var body: some View {
        let img = loaded ?? PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey)
        Group {
            if let img {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: fallbackIcon)
                    .foregroundStyle(accentColor)
                    .frame(width: 28, height: 28)
                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white, accentColor)
            }
        }
        .task(id: cacheKey) {
            if let cached = PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey) {
                loaded = cached
                return
            }
            let urlSnapshot = pdfURL
            let pageIdxSnapshot = pageIndex
            let keySnapshot = cacheKey
            let rendered = await VeritasThumbnailPipeline.shared.enqueueRender(key: "wbpdf|\(keySnapshot)") {
                if let mem = PageDrawerThumbnailCache.shared.thumbnail(for: keySnapshot) { return mem }
                if let disk = PageDrawerThumbnailCache.shared.loadThumbnailFromDisk(for: keySnapshot) {
                    PageDrawerThumbnailCache.shared.storeThumbnail(disk, for: keySnapshot)
                    return disk
                }
                let thumb = VeritasThumbnailPipeline.shared.pdfThumbnailImage(
                    at: urlSnapshot,
                    pageIndex: pageIdxSnapshot,
                    size: CGSize(width: 96, height: 124)
                )
                if let thumb {
                    PageDrawerThumbnailCache.shared.storeThumbnail(thumb, for: keySnapshot)
                }
                return thumb
            }
            if !Task.isCancelled, let rendered {
                loaded = rendered
            }
        }
    }
}
