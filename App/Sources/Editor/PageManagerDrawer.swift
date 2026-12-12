import SwiftUI
import UIKit
import PDFKit
import DocumentModel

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
    public let onSaveDocument: (() -> Void)?
    /// Called with the first page index that fell away whenever pages were
    /// removed, so the host can purge stale OCR/search rows for those pages.
    public let onPagesRemovedFrom: ((Int) -> Void)?
    public let onPushUndo: (() -> Void)?

    @State private var showBookmarksOnly = false
    @State private var isSelecting = false
    @State private var selectedPageIDs: Set<UUID> = []
    @State private var selectedMediaKeys: Set<String> = []
    @State private var pendingPDFAction: PendingPDFAction?
    @State private var showPDFScopeDialog = false

    private enum PendingPDFAction {
        case copyPages([VeritasPage])
        case cutPages([VeritasPage])
        case deletePages([VeritasPage])
        case copyMedia(String)
        case cutMedia(String)
        case movePages(from: IndexSet, to: Int)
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
        onSaveDocument: (() -> Void)? = nil,
        onPushUndo: (() -> Void)? = nil,
        onPagesRemovedFrom: ((Int) -> Void)? = nil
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
        self.onSaveDocument = onSaveDocument
        self.onPushUndo = onPushUndo
        self.onPagesRemovedFrom = onPagesRemovedFrom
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
                        onSaveDocument?()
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

            List {
                if !isWhiteboard {
                    Section("Pages") {
                        let pageYOffsets = computePageYOffsets()
                        // One pass over the document builds per-page content for
                        // every row. Previously each row re-scanned all strokes
                        // (and each thumbnail re-scanned again), which made the
                        // drawer scale with pages × strokes.
                        let pageContent = computePageContent()
                        ForEach(displayedPages) { page in
                            let yOff = pageYOffsets[page.index] ?? (Double(page.index) * (page.height + 16.0))
                            let content = pageContent[page.index] ?? PageDrawerPageContent()
                            let isSelected = selectedPageIDs.contains(page.id)
                            HStack(spacing: 10) {
                                Button {
                                    if isSelecting {
                                        togglePageSelection(page.id)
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

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(page.pdfAssetFilename != nil ? "PDF Page \(page.index + 1)" : "Page \(page.index + 1)")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(palette.primaryText)
                                            let count = content.strokes.count
                                            Text("\(count) strokes")
                                                .font(.caption2)
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if !isSelecting {
                                    Button {
                                        onPushUndo?()
                                        if let idx = document.pages.firstIndex(where: { $0.id == page.id }) {
                                            document.pages[idx].isBookmarked.toggle()
                                        }
                                        onSaveDocument?()
                                    } label: {
                                        Image(systemName: page.isBookmarked ? "bookmark.fill" : "bookmark")
                                            .foregroundStyle(page.isBookmarked ? .orange : palette.secondaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(isSelected ? palette.sidebarSelectedRow : palette.cardBackground)
                            .contextMenu {
                                Button {
                                    isSelecting = true
                                    togglePageSelection(page.id)
                                } label: {
                                    Label("Select", systemImage: "checkmark.circle")
                                }
                                Button {
                                    copyPages([page])
                                } label: {
                                    Label("Copy Page", systemImage: "doc.on.doc")
                                }
                                Button {
                                    cutPages([page])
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
                                    duplicatePages([page])
                                } label: {
                                    Label("Duplicate Page", systemImage: "plus.square.on.square")
                                }
                                Button(role: .destructive) {
                                    clearPages([page])
                                } label: {
                                    Label("Clear Page", systemImage: "eraser")
                                }
                                if document.pages.count > 1 {
                                    Button(role: .destructive) {
                                        deletePages([page])
                                    } label: {
                                        Label("Delete Page", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .onMove { from, to in
                            requestMovePages(from: from, to: to)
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

                let whiteboardPDFPages = isWhiteboard
                    ? document.pages.enumerated().filter { $0.element.pdfAssetFilename != nil }
                    : []
                let mediaCount = whiteboardPDFPages.count + document.images.count + document.stickers.count + document.mediaEmbeds.count

                Section("Embedded Media (\(mediaCount))") {
                    if mediaCount == 0 {
                        Text("No embedded PDFs, photos, stickers, articles, or videos yet.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .listRowBackground(palette.cardBackground)
                    } else {
                        ForEach(whiteboardPDFPages, id: \.element.id) { idx, pdfPage in
                            let pdfRect = whiteboardPDFRect(for: pdfPage)
                            let pdfThumb = pdfThumbnail(for: pdfPage)
                            mediaRow(
                                icon: "doc.richtext",
                                thumbnail: pdfThumb,
                                title: "PDF Page \((pdfPage.pdfPageIndex ?? idx) + 1)",
                                subtitle: "\(Int(pdfPage.width.rounded()))×\(Int(pdfPage.height.rounded())) • Tap to select",
                                rect: pdfRect,
                                selectionKey: "pdf:\(pdfPage.id.uuidString)",
                                onTap: {
                                    onSelectItemID?(pdfPage.id, "pdf")
                                    onJumpToCanvasRect?(pdfRect)
                                },
                                onDelete: {
                                    deleteWhiteboardPDFPages(ids: [pdfPage.id])
                                }
                            )
                        }
                        ForEach(Array(document.images.enumerated()), id: \.element.id) { idx, img in
                            let thumb = assetDirectory.flatMap {
                                UIImage(contentsOfFile: $0.appendingPathComponent(img.assetFilename).path)
                            }
                            mediaRow(
                                icon: "photo",
                                thumbnail: thumb,
                                title: "Image \(idx + 1)",
                                subtitle: isWhiteboard ? "Canvas Image • Tap to jump" : "Page \(img.pageIndex + 1) • Tap to jump",
                                rect: img.rect,
                                selectionKey: "image:\(img.id.uuidString)",
                                onTap: {
                                    onSelectItemID?(img.id, "image")
                                    onJumpToCanvasRect?(img.rect)
                                },
                                onDelete: {
                                    document.images.removeAll { $0.id == img.id }
                                    document.modifiedAt = Date()
                                    onSaveDocument?()
                                }
                            )
                        }
                        ForEach(document.stickers) { st in
                            let thumb: UIImage? = st.customAssetFilename.flatMap { fn in
                                assetDirectory.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent(fn).path) }
                                    ?? stickersDirectory.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent(fn).path) }
                            }
                            mediaRow(
                                icon: "sparkles",
                                thumbnail: thumb,
                                title: st.stickerKind.replacingOccurrences(of: "_", with: " ").capitalized,
                                subtitle: isWhiteboard ? "Sticker on Canvas" : "Sticker • Page \(st.pageIndex + 1)",
                                rect: st.rect,
                                selectionKey: "sticker:\(st.id.uuidString)",
                                onTap: {
                                    onSelectItemID?(st.id, "sticker")
                                    onJumpToCanvasRect?(st.rect)
                                },
                                onDelete: {
                                    document.stickers.removeAll { $0.id == st.id }
                                    document.modifiedAt = Date()
                                    onSaveDocument?()
                                }
                            )
                        }
                        ForEach(document.mediaEmbeds) { emb in
                            let thumb: UIImage? = emb.thumbnailFilename.flatMap { fn in
                                assetDirectory.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent(fn).path) }
                            }
                            mediaRow(
                                icon: emb.kind == .webArticle ? "globe" : "play.rectangle.fill",
                                thumbnail: thumb,
                                title: emb.title,
                                subtitle: emb.kind == .webArticle ? (emb.urlString ?? "Web Article") : "Video",
                                rect: emb.rect,
                                selectionKey: "media:\(emb.id.uuidString)",
                                onTap: {
                                    onSelectItemID?(emb.id, "media")
                                    onJumpToCanvasRect?(emb.rect)
                                },
                                onDelete: {
                                    NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([emb.id]))
                                    document.mediaEmbeds.removeAll { $0.id == emb.id }
                                    document.modifiedAt = Date()
                                    onSaveDocument?()
                                }
                            )
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 260)
        .background(palette.sidebarBackground)
        .overlay(Rectangle().fill(palette.cardBorder).frame(width: 1), alignment: .leading)
        .shadow(color: .black.opacity(0.28), radius: 14, x: -6)
        .confirmationDialog(
            "This page is part of a PDF with \(pendingPDFPageCount) pages.",
            isPresented: $showPDFScopeDialog,
            titleVisibility: .visible
        ) {
            Button("This Page Only") {
                executePendingPDFAction(entirePDF: false)
            }
            Button("Entire PDF (\(pendingPDFPageCount) Pages)") {
                executePendingPDFAction(entirePDF: true)
            }
            Button("Cancel", role: .cancel) {
                pendingPDFAction = nil
            }
        } message: {
            Text("Choose whether to affect only this page or every page sharing the same PDF file.")
        }
    }

    private func mediaRow(
        icon: String,
        thumbnail: UIImage? = nil,
        title: String,
        subtitle: String,
        rect: RectD,
        selectionKey: String,
        onTap: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        let isSelected = selectedMediaKeys.contains(selectionKey)
        return HStack(spacing: 8) {
            Button {
                if isSelecting {
                    toggleMediaSelection(selectionKey)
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
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isSelecting {
                Button(role: .destructive) {
                    onPushUndo?()
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .listRowBackground(isSelected ? palette.sidebarSelectedRow : palette.cardBackground)
        .contextMenu {
            Button {
                isSelecting = true
                selectedMediaKeys.insert(selectionKey)
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Button {
                copyMedia(keys: [selectionKey])
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            Button {
                cutMedia(keys: [selectionKey])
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
                duplicateMedia(keys: [selectionKey])
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                onPushUndo?()
                onDelete()
                selectedMediaKeys.remove(selectionKey)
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
        onSaveDocument?()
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

    private func snapshot(for page: VeritasPage, yOffsets: [Int: Double]) -> PageManagerPageSnapshot {
        PageManagerPageSnapshot(
            page: page,
            yOffset: yOffsets[page.index] ?? (Double(page.index) * (page.height + 16.0)),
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

    private func copyPages(_ pages: [VeritasPage]) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) {
            pendingPDFAction = .copyPages(pages)
            showPDFScopeDialog = true
            return
        }
        performCopyPages(pages)
    }

    private func cutPages(_ pages: [VeritasPage]) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) {
            pendingPDFAction = .cutPages(pages)
            showPDFScopeDialog = true
            return
        }
        onPushUndo?()
        performCopyPages(pages)
        performDeletePages(pages)
    }

    private func deletePages(_ pages: [VeritasPage]) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        if pages.contains(where: { sharedPDFPageCount($0) > 1 }) {
            pendingPDFAction = .deletePages(pages)
            showPDFScopeDialog = true
            return
        }
        onPushUndo?()
        performDeletePages(pages)
    }

    private func performCopyPages(_ pages: [VeritasPage]) {
        let offsets = computePageYOffsets()
        PageManagerClipboard.shared.pageSnapshots = pages.map { snapshot(for: $0, yOffsets: offsets) }
        PageManagerClipboard.shared.mediaSnapshot = nil
    }

    private func performDeletePages(_ pages: [VeritasPage]) {
        let ids = Set(pages.map { $0.id })
        guard !ids.isEmpty else { return }
        let oldPages = document.pages
        let removedIndices = Set(oldPages.filter { ids.contains($0.id) }.map { $0.index })
        let oldOffsets = computePageYOffsets()

        document.strokes.removeAll { removedIndices.contains($0.pageIndex) }
        document.shapes.removeAll { removedIndices.contains($0.pageIndex) }
        document.textBoxes.removeAll { removedIndices.contains($0.pageIndex) }
        document.images.removeAll { removedIndices.contains($0.pageIndex) }
        document.stickers.removeAll { removedIndices.contains($0.pageIndex) }
        document.mediaEmbeds.removeAll { removedIndices.contains($0.pageIndex) }
        document.tapes.removeAll { removedIndices.contains($0.pageIndex) }
        document.tables.removeAll { removedIndices.contains($0.pageIndex) }
        document.mindMaps.removeAll { removedIndices.contains($0.pageIndex) }
        document.pins.removeAll { removedIndices.contains($0.pageIndex) }

        var oldToNew: [Int: Int] = [:]
        var newYOffsets: [Int: Double] = [:]
        var newIndex = 0
        var removedHeightBefore = 0.0
        var cleanPages: [VeritasPage] = []
        for (oldIndex, page) in oldPages.enumerated() {
            if ids.contains(page.id) {
                removedHeightBefore += page.height + 16.0
                continue
            }
            oldToNew[oldIndex] = newIndex
            newYOffsets[newIndex] = (oldOffsets[oldIndex] ?? 0) - removedHeightBefore
            cleanPages.append(page)
            newIndex += 1
        }
        remapContent(oldToNewPageIndex: oldToNew, oldYOffsets: oldOffsets, newYOffsets: newYOffsets)

        document.pages = cleanPages
        reindexPages()
        onPagesRemovedFrom?(cleanPages.count)
        if !selectedPageIDs.isDisjoint(with: ids) {
            selectedPageIDs.subtract(ids)
        }
        currentPageIndex = min(currentPageIndex, max(0, document.pages.count - 1))
        finishMutation(newCurrentPage: currentPageIndex)
    }

    private func clearPages(_ pages: [VeritasPage]) {
        guard !pages.isEmpty else { return }
        reindexPages()
        onPushUndo?()
        let indices = Set(pages.map { $0.index })
        document.strokes.removeAll { indices.contains($0.pageIndex) }
        document.shapes.removeAll { indices.contains($0.pageIndex) }
        document.textBoxes.removeAll { indices.contains($0.pageIndex) }
        document.images.removeAll { indices.contains($0.pageIndex) }
        document.stickers.removeAll { indices.contains($0.pageIndex) }
        document.mediaEmbeds.removeAll { indices.contains($0.pageIndex) }
        document.tapes.removeAll { indices.contains($0.pageIndex) }
        document.tables.removeAll { indices.contains($0.pageIndex) }
        document.mindMaps.removeAll { indices.contains($0.pageIndex) }
        document.pins.removeAll { indices.contains($0.pageIndex) }
        finishMutation()
    }

    private func duplicatePages(_ pages: [VeritasPage]) {
        guard !isWhiteboard, !pages.isEmpty else { return }
        reindexPages()
        onPushUndo?()
        let offsets = computePageYOffsets()
        let snaps = pages.map { snapshot(for: $0, yOffsets: offsets) }
        let insertion = (pages.map { $0.index }.max() ?? currentPageIndex) + 1
        insertPageSnapshots(snaps, at: insertion)
    }

    private func requestMovePages(from: IndexSet, to: Int) {
        guard !isWhiteboard else { return }
        reindexPages()
        let movingPages = from.compactMap { document.pages.indices.contains($0) ? document.pages[$0] : nil }
        if movingPages.contains(where: { sharedPDFPageCount($0) > 1 }) {
            pendingPDFAction = .movePages(from: from, to: to)
            showPDFScopeDialog = true
            return
        }
        onPushUndo?()
        performMovePages(from: from, to: to, expandSharedPDF: false)
    }

    private func insertPageSnapshots(_ snapshots: [PageManagerPageSnapshot], at index: Int) {
        guard !snapshots.isEmpty else { return }
        let insertIdx = max(0, min(index, document.pages.count))
        let offsets = computePageYOffsets()
        var insertY = insertIdx < document.pages.count
            ? (offsets[insertIdx] ?? 0)
            : document.pages.reduce(0.0) { $0 + $1.height + 16.0 }
        let deltaY = snapshots.reduce(0.0) { $0 + $1.page.height + 16.0 }
        shiftContent(fromPageIndex: insertIdx, deltaPages: snapshots.count, deltaY: deltaY)

        for (offset, snap) in snapshots.enumerated() {
            var newPage = snap.page
            newPage.id = UUID()
            newPage.index = insertIdx + offset
            document.pages.insert(newPage, at: insertIdx + offset)
            appendPageContent(snap, pageIndex: newPage.index, offset: Vec2(0, insertY - snap.yOffset))
            insertY += newPage.height + 16.0
        }
        finishMutation(newCurrentPage: insertIdx)
    }

    private func appendPageContent(_ snap: PageManagerPageSnapshot, pageIndex: Int, offset: Vec2) {
        var stickerIDMap: [UUID: UUID] = [:]
        for var sticker in snap.stickers {
            let oldID = sticker.id
            sticker.id = UUID()
            stickerIDMap[oldID] = sticker.id
            sticker.pageIndex = pageIndex
            sticker.rect.x += offset.x
            sticker.rect.y += offset.y
            document.stickers.append(sticker)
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
            document.strokes.append(stroke)
        }
        for var shape in snap.shapes {
            shape.id = UUID()
            shape.parentStickerID = shape.parentStickerID.flatMap { stickerIDMap[$0] }
            shape.pageIndex = pageIndex
            shape.rect.x += offset.x
            shape.rect.y += offset.y
            if let p = shape.lineStart { shape.lineStart = p + offset }
            if let p = shape.lineEnd { shape.lineEnd = p + offset }
            if let p = shape.controlPoint { shape.controlPoint = p + offset }
            for eIdx in shape.erasedPaths.indices {
                shape.erasedPaths[eIdx].points = shape.erasedPaths[eIdx].points.map { $0 + offset }
            }
            document.shapes.append(shape)
        }
        for var box in snap.textBoxes {
            box.id = UUID()
            box.parentStickerID = box.parentStickerID.flatMap { stickerIDMap[$0] }
            box.pageIndex = pageIndex
            box.rect.x += offset.x
            box.rect.y += offset.y
            document.textBoxes.append(box)
        }
        for var image in snap.images {
            image.id = UUID()
            image.pageIndex = pageIndex
            image.rect.x += offset.x
            image.rect.y += offset.y
            document.images.append(image)
        }
        for var embed in snap.mediaEmbeds {
            embed.id = UUID()
            embed.pageIndex = pageIndex
            embed.rect.x += offset.x
            embed.rect.y += offset.y
            document.mediaEmbeds.append(embed)
        }
        for var tape in snap.tapes {
            tape.id = UUID()
            tape.pageIndex = pageIndex
            tape.start = tape.start + offset
            tape.end = tape.end + offset
            tape.points = tape.points.map { $0 + offset }
            document.tapes.append(tape)
        }
        for var table in snap.tables {
            table.id = UUID()
            table.pageIndex = pageIndex
            table.rect.x += offset.x
            table.rect.y += offset.y
            document.tables.append(table)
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
            document.mindMaps.append(map)
        }
        for var pin in snap.pins {
            pin.id = UUID()
            pin.pageIndex = pageIndex
            pin.position = pin.position + offset
            document.pins.append(pin)
        }
    }

    /// Shifts every element at or below a page insertion point so global canvas
    /// coordinates stay aligned with the new paper stack.
    private func shiftContent(fromPageIndex start: Int, deltaPages: Int, deltaY: Double) {
        for i in document.strokes.indices where document.strokes[i].pageIndex >= start {
            document.strokes[i].pageIndex += deltaPages
            for s in document.strokes[i].segments.indices {
                document.strokes[i].segments[s].p0.y += deltaY
                document.strokes[i].segments[s].cp1.y += deltaY
                document.strokes[i].segments[s].cp2.y += deltaY
                document.strokes[i].segments[s].p1.y += deltaY
            }
            document.strokes[i].recomputeBounds()
        }
        for i in document.shapes.indices where document.shapes[i].pageIndex >= start {
            document.shapes[i].pageIndex += deltaPages
            document.shapes[i].rect.y += deltaY
            if let p = document.shapes[i].lineStart { document.shapes[i].lineStart = Vec2(p.x, p.y + deltaY) }
            if let p = document.shapes[i].lineEnd { document.shapes[i].lineEnd = Vec2(p.x, p.y + deltaY) }
            if let p = document.shapes[i].controlPoint { document.shapes[i].controlPoint = Vec2(p.x, p.y + deltaY) }
        }
        for i in document.textBoxes.indices where document.textBoxes[i].pageIndex >= start {
            document.textBoxes[i].pageIndex += deltaPages
            document.textBoxes[i].rect.y += deltaY
        }
        for i in document.images.indices where document.images[i].pageIndex >= start {
            document.images[i].pageIndex += deltaPages
            document.images[i].rect.y += deltaY
        }
        for i in document.stickers.indices where document.stickers[i].pageIndex >= start {
            document.stickers[i].pageIndex += deltaPages
            document.stickers[i].rect.y += deltaY
        }
        for i in document.mediaEmbeds.indices where document.mediaEmbeds[i].pageIndex >= start {
            document.mediaEmbeds[i].pageIndex += deltaPages
            document.mediaEmbeds[i].rect.y += deltaY
        }
        for i in document.tapes.indices where document.tapes[i].pageIndex >= start {
            document.tapes[i].pageIndex += deltaPages
            document.tapes[i].start.y += deltaY
            document.tapes[i].end.y += deltaY
            document.tapes[i].points = document.tapes[i].points.map { Vec2($0.x, $0.y + deltaY) }
        }
        for i in document.tables.indices where document.tables[i].pageIndex >= start {
            document.tables[i].pageIndex += deltaPages
            document.tables[i].rect.y += deltaY
        }
        for i in document.mindMaps.indices where document.mindMaps[i].pageIndex >= start {
            document.mindMaps[i].pageIndex += deltaPages
            for n in document.mindMaps[i].nodes.indices { document.mindMaps[i].nodes[n].position.y += deltaY }
        }
        for i in document.pins.indices where document.pins[i].pageIndex >= start {
            document.pins[i].pageIndex += deltaPages
            document.pins[i].position.y += deltaY
        }
    }

    private func performMovePages(from: IndexSet, to: Int, expandSharedPDF: Bool) {
        let pages = document.pages
        var movingIndices = Array(from).sorted()
        if expandSharedPDF {
            let names = Set(movingIndices.compactMap { pages.indices.contains($0) ? pages[$0].pdfAssetFilename : nil })
            movingIndices = pages.indices.filter { idx in
                guard let name = pages[idx].pdfAssetFilename else { return false }
                return names.contains(name)
            }
        }
        guard !movingIndices.isEmpty else { return }
        let movingSet = Set(movingIndices)
        let moving = movingIndices.map { pages[$0] }
        var remaining = pages.enumerated().filter { !movingSet.contains($0.offset) }.map { $0.element }
        let removedBefore = movingIndices.filter { $0 < to }.count
        let insertion = max(0, min(remaining.count, to - removedBefore))
        remaining.insert(contentsOf: moving, at: insertion)

        let oldOffsets = computePageYOffsets()
        var newOffsets: [Int: Double] = [:]
        var runY = 0.0
        for (idx, page) in remaining.enumerated() {
            newOffsets[idx] = runY
            runY += page.height + 16.0
        }
        var newIndexByOldIndex: [Int: Int] = [:]
        var oldIndexByID: [UUID: Int] = [:]
        for (idx, page) in pages.enumerated() { oldIndexByID[page.id] = idx }
        for (newIdx, page) in remaining.enumerated() {
            if let oldIdx = oldIndexByID[page.id] { newIndexByOldIndex[oldIdx] = newIdx }
        }
        remapContent(oldToNewPageIndex: newIndexByOldIndex, oldYOffsets: oldOffsets, newYOffsets: newOffsets)

        let movingIDs = Set(moving.map { $0.id })
        document.pages = remaining
        for i in document.pages.indices { document.pages[i].index = i }
        finishMutation(newCurrentPage: document.pages.firstIndex(where: { movingIDs.contains($0.id) }) ?? currentPageIndex)
    }

    private func remapContent(oldToNewPageIndex: [Int: Int], oldYOffsets: [Int: Double], newYOffsets: [Int: Double]) {
        func remap(_ pageIndex: Int) -> (index: Int, delta: Double)? {
            guard let newIdx = oldToNewPageIndex[pageIndex] else { return nil }
            let delta = (newYOffsets[newIdx] ?? 0) - (oldYOffsets[pageIndex] ?? 0)
            return (newIdx, delta)
        }
        for i in document.strokes.indices {
            guard let m = remap(document.strokes[i].pageIndex) else { continue }
            document.strokes[i].pageIndex = m.index
            for s in document.strokes[i].segments.indices {
                document.strokes[i].segments[s].p0.y += m.delta
                document.strokes[i].segments[s].cp1.y += m.delta
                document.strokes[i].segments[s].cp2.y += m.delta
                document.strokes[i].segments[s].p1.y += m.delta
            }
            document.strokes[i].recomputeBounds()
        }
        for i in document.shapes.indices {
            guard let m = remap(document.shapes[i].pageIndex) else { continue }
            document.shapes[i].pageIndex = m.index
            document.shapes[i].rect.y += m.delta
            if let p = document.shapes[i].lineStart { document.shapes[i].lineStart = Vec2(p.x, p.y + m.delta) }
            if let p = document.shapes[i].lineEnd { document.shapes[i].lineEnd = Vec2(p.x, p.y + m.delta) }
            if let p = document.shapes[i].controlPoint { document.shapes[i].controlPoint = Vec2(p.x, p.y + m.delta) }
        }
        for i in document.textBoxes.indices {
            guard let m = remap(document.textBoxes[i].pageIndex) else { continue }
            document.textBoxes[i].pageIndex = m.index
            document.textBoxes[i].rect.y += m.delta
        }
        for i in document.images.indices {
            guard let m = remap(document.images[i].pageIndex) else { continue }
            document.images[i].pageIndex = m.index
            document.images[i].rect.y += m.delta
        }
        for i in document.stickers.indices {
            guard let m = remap(document.stickers[i].pageIndex) else { continue }
            document.stickers[i].pageIndex = m.index
            document.stickers[i].rect.y += m.delta
        }
        for i in document.mediaEmbeds.indices {
            guard let m = remap(document.mediaEmbeds[i].pageIndex) else { continue }
            document.mediaEmbeds[i].pageIndex = m.index
            document.mediaEmbeds[i].rect.y += m.delta
        }
        for i in document.tapes.indices {
            guard let m = remap(document.tapes[i].pageIndex) else { continue }
            document.tapes[i].pageIndex = m.index
            document.tapes[i].start.y += m.delta
            document.tapes[i].end.y += m.delta
            document.tapes[i].points = document.tapes[i].points.map { Vec2($0.x, $0.y + m.delta) }
        }
        for i in document.tables.indices {
            guard let m = remap(document.tables[i].pageIndex) else { continue }
            document.tables[i].pageIndex = m.index
            document.tables[i].rect.y += m.delta
        }
        for i in document.mindMaps.indices {
            guard let m = remap(document.mindMaps[i].pageIndex) else { continue }
            document.mindMaps[i].pageIndex = m.index
            for n in document.mindMaps[i].nodes.indices { document.mindMaps[i].nodes[n].position.y += m.delta }
        }
        for i in document.pins.indices {
            guard let m = remap(document.pins[i].pageIndex) else { continue }
            document.pins[i].pageIndex = m.index
            document.pins[i].position.y += m.delta
        }
    }

    private func togglePageSelection(_ id: UUID) {
        if selectedPageIDs.contains(id) { selectedPageIDs.remove(id) } else { selectedPageIDs.insert(id) }
    }

    private func toggleMediaSelection(_ key: String) {
        if selectedMediaKeys.contains(key) { selectedMediaKeys.remove(key) } else { selectedMediaKeys.insert(key) }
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
    }

    private func copySelection() {
        if !selectedPageIDs.isEmpty {
            let pages = document.pages.filter { selectedPageIDs.contains($0.id) }
            copyPages(pages)
        } else if !selectedMediaKeys.isEmpty {
            copyMedia(keys: selectedMediaKeys)
        }
    }

    private func cutSelection() {
        if !selectedPageIDs.isEmpty {
            let pages = document.pages.filter { selectedPageIDs.contains($0.id) }
            cutPages(pages)
        } else if !selectedMediaKeys.isEmpty {
            cutMedia(keys: selectedMediaKeys)
        }
    }

    private func duplicateSelection() {
        if !selectedPageIDs.isEmpty {
            let pages = document.pages.filter { selectedPageIDs.contains($0.id) }
            duplicatePages(pages)
        } else if !selectedMediaKeys.isEmpty {
            duplicateMedia(keys: selectedMediaKeys)
        }
    }

    private func clearSelection() {
        if !selectedPageIDs.isEmpty {
            clearPages(document.pages.filter { selectedPageIDs.contains($0.id) })
        } else if !selectedMediaKeys.isEmpty {
            onPushUndo?()
            deleteMedia(keys: selectedMediaKeys)
        }
        selectedPageIDs.removeAll()
        selectedMediaKeys.removeAll()
    }

    private func deleteSelection() {
        if !selectedPageIDs.isEmpty {
            deletePages(document.pages.filter { selectedPageIDs.contains($0.id) })
            selectedPageIDs.removeAll()
            selectedMediaKeys.removeAll()
        } else if !selectedMediaKeys.isEmpty {
            onPushUndo?()
            deleteMedia(keys: selectedMediaKeys)
            selectedMediaKeys.removeAll()
        }
    }

    @discardableResult
    private func copyMedia(keys: Set<String>) -> Bool {
        var snap = PageManagerMediaSnapshot()
        snap.pageYOffsets = computePageYOffsets()
        for key in keys {
            if let id = uuid(from: key, prefix: "image:"), let obj = document.images.first(where: { $0.id == id }) {
                snap.images.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "sticker:"), let obj = document.stickers.first(where: { $0.id == id }) {
                snap.stickers.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "media:"), let obj = document.mediaEmbeds.first(where: { $0.id == id }) {
                snap.mediaEmbeds.append(obj); snap.sourcePageIndex = obj.pageIndex
            } else if let id = uuid(from: key, prefix: "pdf:"), let page = document.pages.first(where: { $0.id == id }) {
                snap.pdfSnapshots.append(snapshot(for: page, yOffsets: snap.pageYOffsets))
                snap.sourcePageIndex = page.index
            }
        }
        guard !(snap.images.isEmpty && snap.stickers.isEmpty && snap.mediaEmbeds.isEmpty && snap.pdfSnapshots.isEmpty) else { return false }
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
        let stickerIDs = Set(keys.compactMap { uuid(from: $0, prefix: "sticker:") })
        let mediaIDs = Set(keys.compactMap { uuid(from: $0, prefix: "media:") })
        let pdfIDs = Set(keys.compactMap { uuid(from: $0, prefix: "pdf:") })
        for id in mediaIDs {
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([id]))
        }
        document.images.removeAll { imageIDs.contains($0.id) }
        document.stickers.removeAll { stickerIDs.contains($0.id) }
        document.mediaEmbeds.removeAll { mediaIDs.contains($0.id) }
        if !pdfIDs.isEmpty {
            deleteWhiteboardPDFPages(ids: pdfIDs)
        } else {
            finishMutation()
        }
    }

    /// Removes whiteboard PDF pages and their annotations, then renumbers the
    /// remaining pages and content so `pageIndex` stays contiguous.
    private func deleteWhiteboardPDFPages(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        reindexPages()
        let removedIndices = Set(document.pages.filter { ids.contains($0.id) }.map { $0.index })
        guard !removedIndices.isEmpty else {
            finishMutation()
            return
        }
        func remappedIndex(_ index: Int) -> Int {
            let removedBefore = removedIndices.reduce(0) { $0 + ($1 < index ? 1 : 0) }
            return index - removedBefore
        }
        document.strokes.removeAll { removedIndices.contains($0.pageIndex) }
        document.shapes.removeAll { removedIndices.contains($0.pageIndex) }
        document.textBoxes.removeAll { removedIndices.contains($0.pageIndex) }
        document.images.removeAll { removedIndices.contains($0.pageIndex) }
        document.stickers.removeAll { removedIndices.contains($0.pageIndex) }
        document.mediaEmbeds.removeAll { removedIndices.contains($0.pageIndex) }
        document.tapes.removeAll { removedIndices.contains($0.pageIndex) }
        document.tables.removeAll { removedIndices.contains($0.pageIndex) }
        document.mindMaps.removeAll { removedIndices.contains($0.pageIndex) }
        document.pins.removeAll { removedIndices.contains($0.pageIndex) }

        document.pages.removeAll { ids.contains($0.id) }
        reindexPages()

        for i in document.strokes.indices { document.strokes[i].pageIndex = remappedIndex(document.strokes[i].pageIndex) }
        for i in document.shapes.indices { document.shapes[i].pageIndex = remappedIndex(document.shapes[i].pageIndex) }
        for i in document.textBoxes.indices { document.textBoxes[i].pageIndex = remappedIndex(document.textBoxes[i].pageIndex) }
        for i in document.images.indices { document.images[i].pageIndex = remappedIndex(document.images[i].pageIndex) }
        for i in document.stickers.indices { document.stickers[i].pageIndex = remappedIndex(document.stickers[i].pageIndex) }
        for i in document.mediaEmbeds.indices { document.mediaEmbeds[i].pageIndex = remappedIndex(document.mediaEmbeds[i].pageIndex) }
        for i in document.tapes.indices { document.tapes[i].pageIndex = remappedIndex(document.tapes[i].pageIndex) }
        for i in document.tables.indices { document.tables[i].pageIndex = remappedIndex(document.tables[i].pageIndex) }
        for i in document.mindMaps.indices { document.mindMaps[i].pageIndex = remappedIndex(document.mindMaps[i].pageIndex) }
        for i in document.pins.indices { document.pins[i].pageIndex = remappedIndex(document.pins[i].pageIndex) }

        onPagesRemovedFrom?(document.pages.count)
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
            for var image in media.images {
                image.id = UUID()
                image.pageIndex = targetPage
                image.rect.y += delta
                document.images.append(image)
            }
            for var sticker in media.stickers {
                sticker.id = UUID()
                sticker.pageIndex = targetPage
                sticker.rect.y += delta
                document.stickers.append(sticker)
            }
            for var embed in media.mediaEmbeds {
                embed.id = UUID()
                embed.pageIndex = targetPage
                embed.rect.y += delta
                document.mediaEmbeds.append(embed)
            }
            if isWhiteboard {
                for snap in media.pdfSnapshots {
                    var newPage = snap.page
                    newPage.id = UUID()
                    newPage.index = document.pages.count
                    newPage.originX = (newPage.originX ?? 0) + 24
                    newPage.originY = (newPage.originY ?? 0) + 24
                    document.pages.append(newPage)
                    appendPageContent(snap, pageIndex: newPage.index, offset: Vec2(24, 24))
                }
            }
            finishMutation()
        }
    }

    private var pendingPDFPageCount: Int {
        switch pendingPDFAction {
        case .copyPages(let pages), .cutPages(let pages), .deletePages(let pages):
            return pages.compactMap { $0.pdfAssetFilename }.first.map { name in
                document.pages.filter { $0.pdfAssetFilename == name }.count
            } ?? 1
        case .movePages(let from, _):
            guard let name = from.compactMap({ idx in
                document.pages.indices.contains(idx) ? document.pages[idx].pdfAssetFilename : nil
            }).first else { return 1 }
            return document.pages.filter { $0.pdfAssetFilename == name }.count
        case .copyMedia, .cutMedia, .none:
            return 1
        }
    }

    private func executePendingPDFAction(entirePDF: Bool) {
        guard let action = pendingPDFAction else { return }
        pendingPDFAction = nil
        switch action {
        case .copyPages(let pages):
            performCopyPages(entirePDF ? expandedPDFPages(pages) : pages)
        case .cutPages(let pages):
            let targets = entirePDF ? expandedPDFPages(pages) : pages
            onPushUndo?()
            performCopyPages(targets)
            performDeletePages(targets)
        case .deletePages(let pages):
            onPushUndo?()
            performDeletePages(entirePDF ? expandedPDFPages(pages) : pages)
        case .movePages(let from, let to):
            onPushUndo?()
            performMovePages(from: from, to: to, expandSharedPDF: entirePDF)
        case .copyMedia(let key):
            copyMedia(keys: [key])
        case .cutMedia(let key):
            cutMedia(keys: [key])
        }
    }

    private func reindexPages() {
        for i in document.pages.indices {
            document.pages[i].index = i
        }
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
            runY += p.height + 16.0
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

    private static let pdfThumbCache = NSCache<NSString, UIImage>()

    private func pdfThumbnail(for page: VeritasPage) -> UIImage? {
        guard let assetDirectory,
              let filename = page.pdfAssetFilename,
              let pageIdx = page.pdfPageIndex else { return nil }
        let key = "\(assetDirectory.path)/\(filename)#\(pageIdx)" as NSString
        if let cached = Self.pdfThumbCache.object(forKey: key) {
            return cached
        }
        guard let pdfDoc = PageDrawerThumbnailCache.shared.pdfDocument(at: PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)),
              let pdfPage = pdfDoc.page(at: pageIdx) else { return nil }
        let img = pdfPage.thumbnail(of: CGSize(width: 56, height: 72), for: .cropBox)
        Self.pdfThumbCache.setObject(img, forKey: key)
        return img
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
    private let pdfCache = NSCache<NSString, PDFDocument>()
    private let pdfLock = NSLock()
    private let diskQueue = DispatchQueue(label: "veritas.pageDrawerThumbnails", qos: .utility)

    private static let diskFolderName = "VeritasPageDrawerThumbs"
    private static let diskFileLimit = 600

    private init() {
        thumbCache.countLimit = 220
        pdfCache.countLimit = 8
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
        // …and a durable copy so reopening the drawer after a relaunch is instant.
        guard let data = img.pngData() else { return }
        let url = Self.diskURL(for: key)
        diskQueue.async {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Called from the thumbnail's detached task, never from `body`.
    func loadThumbnailFromDisk(for key: String) -> UIImage? {
        UIImage(contentsOfFile: Self.diskURL(for: key).path)
    }

    private static func diskDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(diskFolderName, isDirectory: true)
    }

    private static func diskURL(for key: String) -> URL {
        diskDirectory().appendingPathComponent(stableHash(key) + ".png")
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
        pdfLock.lock()
        defer { pdfLock.unlock() }
        let k = url.path as NSString
        if let cached = pdfCache.object(forKey: k) {
            return cached
        }
        guard let doc = PDFDocument(url: url) else { return nil }
        pdfCache.setObject(doc, forKey: k)
        return doc
    }

    func drawLockedPDFPage(url: URL, pageIndex: Int, in cg: CGContext, pixelSize: CGSize) -> Bool {
        pdfLock.lock()
        defer { pdfLock.unlock() }
        let k = url.path as NSString
        let pdfDoc: PDFDocument?
        if let cached = pdfCache.object(forKey: k) {
            pdfDoc = cached
        } else if let loaded = PDFDocument(url: url) {
            pdfCache.setObject(loaded, forKey: k)
            pdfDoc = loaded
        } else {
            pdfDoc = nil
        }
        guard let pdfPage = pdfDoc?.page(at: pageIndex) else { return false }
        let crop = pdfPage.bounds(for: .cropBox)
        let isRotated = (pdfPage.rotation % 180 != 0)
        let uW = max(1.0, isRotated ? crop.height : crop.width)
        let uH = max(1.0, isRotated ? crop.width : crop.height)
        let sx = pixelSize.width / uW
        let sy = pixelSize.height / uH
        let fitScale = min(sx, sy)
        let dx = (pixelSize.width - uW * fitScale) * 0.5
        let dy = (pixelSize.height - uH * fitScale) * 0.5
        cg.saveGState()
        cg.translateBy(x: dx, y: pixelSize.height - dy)
        cg.scaleBy(x: fitScale, y: -fitScale)
        pdfPage.draw(with: .cropBox, to: cg)
        cg.restoreGState()
        return true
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

    private var cacheKey: String {
        let pdfTag = page.pdfAssetFilename ?? "none"
        let pdfIdx = page.pdfPageIndex ?? -1
        // No page offset here: content travels with its page, so a reorder must
        // not invalidate every thumbnail in the drawer.
        return "\(document.id.uuidString)|\(page.id.uuidString)|\(pdfTag)|\(pdfIdx)|\(document.paperColor.rawValue)|\(document.paperPattern.rawValue)|\(content.signature)"
    }

    var body: some View {
        let thumbSize = CGSize(width: 52, height: 68)
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let img = renderedThumb ?? PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey) {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(rgba: document.paperColor.lightColor))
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
            if let hit = PageDrawerThumbnailCache.shared.thumbnail(for: cacheKey) {
                if renderedThumb == nil { renderedThumb = hit }
                return
            }
            let keySnapshot = cacheKey
            let docSnapshot = document
            let pageSnapshot = page
            let yOffSnapshot = pageYOffset
            let assetDirSnapshot = assetDirectory
            let contentSnapshot = content
            let img: UIImage? = await Task.detached(priority: .utility) { () -> UIImage? in
                // Disk cache survives relaunches; only render on a true miss.
                if let diskHit = PageDrawerThumbnailCache.shared.loadThumbnailFromDisk(for: keySnapshot) {
                    return diskHit
                }
                return Self.renderThumbnailImage(
                    document: docSnapshot,
                    page: pageSnapshot,
                    pageYOffset: yOffSnapshot,
                    assetDirectory: assetDirSnapshot,
                    content: contentSnapshot,
                    pixelSize: CGSize(width: 104, height: 136)
                )
            }.value
            if !Task.isCancelled, let img {
                PageDrawerThumbnailCache.shared.storeThumbnail(img, for: keySnapshot)
                renderedThumb = img
            }
        }
    }

    nonisolated private static func renderThumbnailImage(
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
                    let url = assetDirectory.appendingPathComponent(im.assetFilename)
                    if let uiImg = UIImage(contentsOfFile: url.path) {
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

            // 3. Shapes on this page
            for sh in pageShapes {
                let r = CGRect(
                    x: sh.rect.x * scale,
                    y: (sh.rect.y - pageYOffset) * scale,
                    width: sh.rect.width * scale,
                    height: sh.rect.height * scale
                )
                if let fill = sh.fillColor {
                    let col = (!hasPDF && isDarkPaper) ? fill.invertedForDarkPaper() : fill
                    cg.setFillColor(UIColor(rgba: col).cgColor)
                    if sh.kind == .circle { cg.fillEllipse(in: r) } else { cg.fill(r) }
                }
                let col = (!hasPDF && isDarkPaper) ? sh.strokeColor.invertedForDarkPaper() : sh.strokeColor
                cg.setStrokeColor(UIColor(rgba: col).cgColor)
                cg.setLineWidth(max(0.75, CGFloat(sh.strokeWidth * scale)))
                if sh.kind == .circle { cg.strokeEllipse(in: r) } else { cg.stroke(r) }
            }

            // 4. Ink Strokes on this page
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for st in pageStrokes.prefix(250) {
                let col = (!hasPDF && isDarkPaper && st.tool != .highlighter) ? st.color.invertedForDarkPaper() : st.color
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
