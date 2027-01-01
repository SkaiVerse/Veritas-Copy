import SwiftUI
import DocumentModel

/// Keep selection independent of opening the record or dragging a board card.
struct DocsRecordSelectionButton: View {
    let selected: Bool
    var title: String = ""
    let action: () -> Void

    static func accessibilityLabel(selected: Bool, title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = trimmed.isEmpty ? "record" : trimmed
        return selected ? "Deselect \(target)" : "Select \(target)"
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .background(.regularMaterial, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.accessibilityLabel(selected: selected, title: title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DocsRecordDestination {
    let link: CollectionReference
    let route: DocsCollectionRoute
    var origin: DocsRecordOrigin? = nil
}

struct DocsCollectionRoute: Identifiable {
    enum Action {
        case record(UUID), add(UUID?), duplicate(UUID), field(UUID?), configure, rename, search
    }
    let id = UUID()
    let action: Action
    let revision: UUID
}

/// The placement stays the sole source of selection, including after Undo.
struct DocsViewTabs: View {
    let options: [DocsCollectionViewOption]
    let selected: UUID
    let choose: (UUID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    static func fits(count: Int, width: CGFloat, accessibility: Bool) -> Bool {
        count > 1 && width >= 500 && !accessibility
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(options) { option in
                        let current = selected == option.id
                        Button {
                            if !current { choose(option.id) }
                        } label: {
                            Label(option.isFavorite ? "\(option.name) \u{2605}" : option.name,
                                  systemImage: option.layout.symbol)
                                .labelStyle(.titleAndIcon)
                                .font(.subheadline.weight(current ? .semibold : .regular))
                                .lineLimit(1).padding(.horizontal, 9).frame(minHeight: 44)
                                .background(current ? Color.accentColor.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(current ? .isSelected : [])
                        .id(option.id)
                    }
                }
            }
            .onAppear { reader.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, id in
                withAnimation(reduce ? nil : .easeOut(duration: 0.18)) {
                    reader.scrollTo(id, anchor: .center)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Modern Docs inline Collection surface (8L.3a–d, V21, V23, V25, V26, V27, V35).
/// Renders real browsable Table, Gallery and Kanban layouts directly over
/// `DocsCollectionInlineProjection` (never the truncated `CollectionPreview.Sample`).
struct DocsCollectionCard: View {
    let link: CollectionReference
    let preview: CollectionPreview?
    let palette: VeritasThemePalette
    let store: VeritasLibraryStore
    @Binding var history: CollectionEditingSession?
    let readOnly: Bool
    let present: (CollectionPlacementRequest.Action) -> Void
    let retry: () -> Void
    let change: (CollectionPlacementChange) throws -> Void
    let noteID: UUID
    let writeBelow: () -> Void
    let context: DocsRecordContext
    let presentPage: (DocsRecordDestination) -> Void
    var recordReturn: DocsRecordReturn? = nil
    var consumeReturn: ((UUID) -> Void)? = nil
    @ScaledMetric(relativeTo: .title3) private var titleLineHeight: CGFloat = 24
    @State private var measuredBody: CGFloat = 0
    var isSecondaryPane: Bool = false
    var onSelectPlacement: (() -> Void)? = nil
    var onMeasuredHeight: ((CGFloat) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var backup: FilesFolderBackupManager

    @State private var cache = DocsCollectionInlineCache()
    @State private var uiState = DocsCollectionUIState()
    @State private var route: DocsCollectionRoute?
    @State private var popover: DocsCollectionPopover?
    @State private var options: DocsCollectionPopover?
    @State private var pendingPopover: DocsCollectionPopover?
    @State private var expanded = false
    @State private var showsViewTabs = false
    @State private var measuredCardWidth: CGFloat?
    @State private var exporting = false
    @State private var failure: String?
    @State private var working = false
    @State private var removal: (id: UUID, revision: UUID)?
    @State private var pendingDeleteView: (id: UUID, name: String, revision: UUID, placements: Int, notes: Int, unreadable: Int)?

    private var previewKey: CollectionPreview.Key { .init(link) }
    private var placementStyle: DocsPlacementStyle? { link.placement?.docsStyle }

    private struct LoadKey: Equatable {
        let collectionID: UUID
        let viewID: UUID
        let generation: Int
    }

    private var loadKey: LoadKey {
        LoadKey(collectionID: link.collectionID, viewID: link.viewID, generation: cache.generation)
    }

    private var activeState: DocsCollectionInlineProjection.State? {
        cache.states[previewKey]
    }

    private var activeMeasuredHeight: CGFloat? {
        guard case let .available(projection) = activeState else { return nil }
        let layout = projection.view.layout
        let grouped = projection.view.configuration.grouping != nil && projection.groupedField != nil
        let rowCount: Int
        var allGroupsCollapsed = false
        switch layout {
        case .table:
            // Match the row filtering used by DocsRowOrder without rebuilding
            // its sort order. A row in two groups occupies space in both.
            var matched = 0
            var visible = 0
            for group in projection.result.groups {
                let count = projection.matchingRows(in: group, query: uiState.searchQuery).count
                matched += count
                if !grouped || !uiState.collapsedGroups.contains(group.id) { visible += count }
            }
            allGroupsCollapsed = matched > 0 && visible == 0
            rowCount = visible
        case .kanban:
            rowCount = projection.visibleGroups.map(\.rows.count).max() ?? 0
        default:
            rowCount = projection.matchingCount
        }
        let height = DocsCollectionSizing.height(
            for: link.placement?.size ?? .large,
            layout: layout,
            rowCount: rowCount,
            groupCount: projection.result.groups.count,
            isGrouped: grouped,
            isSearching: uiState.isSearching,
            columnWidth: measuredCardWidth,
            cardSize: projection.view.configuration.docsCardSize ?? .medium,
            showFooter: DocsCollectionViewNaming.showsCalculationRow(placementStyle),
            accessibilitySize: typeSize.isAccessibilitySize,
            previewMode: projection.view.configuration.docsPreviewMode ?? .immersive,
            includeAddTile: !readOnly && layout == .gallery,
            hasHiddenLanes: projection.hiddenLaneCount > 0,
            hasBanner: uiState.returnBanner != nil,
            measuredContent: measuredBody,
            allGroupsCollapsed: allGroupsCollapsed
        )
        if layout == .table {
            // Both the selector and the tabs now occupy 44 points below
            // the title. The common estimate already budgets 24 for padding.
            let header = titleLineHeight + 2 + 44 + 20
            let extra = max(0, header - DocsCollectionSizing.cardHeaderHeight - DocsCollectionSizing.cardPadding)
            return min(DocsCollectionSizing.maxHeight(for: link.placement?.size ?? .large, classic: false),
                       height + extra)
        }
        return height + (showsViewTabs ? 10 : 0)
    }

    var body: some View {
        let state = activeState
        Group {
            if case let .available(projection) = state {
                LazyTypeErasedNode { cardShell(projection) }
            } else if case .missingCollection = state {
                fallbackCard(.missingCollection)
            } else if case .missingView = state {
                fallbackCard(.missingView)
            } else if case .trashed = state {
                fallbackCard(.trashed)
            } else if case .unreadable = state {
                fallbackCard(.unreadable)
            } else if let preview, !isAvailable(preview) {
                fallbackCard(preview)
            } else {
                loadingShell
            }
        }
        .task(id: loadKey) {
            await reloadProjection()
        }
        .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
            if let id = event.object as? UUID, id == link.collectionID {
                cache.invalidate(id)
            }
        }
        .onPreferenceChange(DocsCollectionContentHeight.self) { value in
            if value.isFinite, abs(value - measuredBody) > 1 { measuredBody = value }
        }
        .onChange(of: activeState == nil ? nil : recordReturn?.id, initial: true) { _, token in
            guard let request = recordReturn, token == request.id else { return }
            defer { consumeReturn?(request.id) }
            guard !readOnly, case let .available(projection) = activeState,
                  projection.item.id == link.collectionID, projection.view.id == link.viewID,
                  uiState.canReturn(request, to: projection) else { return }
            uiState.restore(request, placement: link.id, view: link.viewID, secondary: isSecondaryPane)
        }
        .onChange(of: activeMeasuredHeight, initial: true) { _, next in
            if let next { onMeasuredHeight?(next) }
        }
        .onChange(of: link.viewID) { _, _ in
            uiState.clearRecordSelection()
            if let request = recordReturn { consumeReturn?(request.id) }
            measuredBody = 0
            uiState.collapsedGroups.removeAll()
        }
        .onChange(of: readOnly) { _, value in
            if value {
                route = nil
                popover = nil
                options = nil
                expanded = false
                exporting = false
                uiState.clearRecordSelection()
                uiState.isSearching = false
                uiState.searchQuery = ""
            }
        }
        .animation(reduce ? nil : .easeOut(duration: 0.18), value: link.viewID)
        .sheet(item: $route) { target in
            DocsCollectionTool(link: link, route: target, context: context, history: $history,
                               origin: uiState.lastRecordOrigin,
                               saved: { id, message, destination in
                                   uiState.applySavedOutcome(id, message: message, destination: destination)
                               })
                .tint(palette.accentBlue).preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: $popover, onDismiss: {
            if let next = pendingPopover {
                pendingPopover = nil
                popover = next
            }
        }) { sheet in
            if case let .available(projection) = activeState {
                popoverContent(sheet, projection: projection)
            }
        }
        .sheet(isPresented: $exporting) {
            if case let .available(projection) = activeState {
                CollectionExportSheet(source: .collection(projection.item, projection.view, store.collections))
            }
        }
        .fullScreenCover(isPresented: $expanded, onDismiss: {
            cache.invalidate(link.collectionID)
        }) {
            DocsCollectionExpanded(
                link: link,
                readOnly: readOnly,
                store: store,
                palette: palette,
                context: context,
                history: $history,
                uiState: $uiState,
                noteID: noteID,
                isSecondaryPane: isSecondaryPane,
                changePlacement: change,
                onWriteBelow: writeBelow,
                onManagePlacement: { present(.manage(link)) },
                onRefresh: { cache.invalidate(link.collectionID) }
            )
        }
        .collectionError($failure)
        .confirmationDialog("Delete this item from every view?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { target in
            Button("Delete Item", role: .destructive) { deleteRecord(target.id, revision: target.revision) }
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        } message: { _ in
            Text("This removes the page, cover and values. Links to it become unavailable.")
        }
        .confirmationDialog(
            "Delete “\(pendingDeleteView?.name ?? "View")”?",
            isPresented: Binding(get: { pendingDeleteView != nil }, set: { if !$0 { pendingDeleteView = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeleteView
        ) { target in
            Button("Delete View", role: .destructive) {
                deleteView(target.id, revision: target.revision)
            }
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        } message: { target in
            let refNote = target.placements > 0
                ? "This view is linked \(target.placements) time(s) across \(target.notes) note(s). Those links will show a missing-view recovery state until restored or relinked. "
                : ""
            let unreadableNote = target.unreadable > 0
                ? "Warning: \(target.unreadable) note(s) could not be read, so link counts may be incomplete. "
                : ""
            Text("\(refNote)\(unreadableNote)Records stay in this Collection. Undo restores the original view ID and reconnects links.")
        }
    }

    private func isAvailable(_ preview: CollectionPreview) -> Bool {
        if case .available = preview { return true }
        return false
    }

    private var loadingShell: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(preview?.title ?? "Loading Collection…")
                .font(.subheadline).foregroundStyle(palette.secondaryText)
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DocsPlacementPalette.backgroundColor(for: placementStyle, palette: palette),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(DocsPlacementPalette.borderColor(for: placementStyle, palette: palette),
                          lineWidth: DocsPlacementPalette.borderWidth(for: placementStyle))
            .allowsHitTesting(false))
    }

    private func fallbackCard(_ preview: CollectionPreview) -> some View {
        CollectionPreviewCard(link: link, preview: preview, palette: palette, movable: false,
                              readOnly: readOnly, present: present, retry: {
            cache.invalidate(link.collectionID)
            retry()
        }, docs: true)
    }

    private func cardShell(_ projection: DocsCollectionInlineProjection) -> some View {
        let style = placementStyle
        let framed = DocsPlacementPalette.hasContainer(style)
        return GeometryReader { proxy in
            let compact = proxy.size.width < 360 || typeSize.isAccessibilitySize
            let bodyWidth = max(1, proxy.size.width - (framed ? 24 : 0))
            let tabs = DocsCollectionViewNaming.showsViewTabs(style) &&
                DocsViewTabs.fits(count: projection.allViews.count, width: proxy.size.width,
                                  accessibility: typeSize.isAccessibilitySize)
            VStack(alignment: .leading, spacing: 8) {
                LazyTypeErasedNode { header(projection, compact: compact, tabs: tabs) }
                    .onChange(of: tabs, initial: true) { _, visible in showsViewTabs = visible }
                    .onChange(of: bodyWidth, initial: true) { _, width in
                        if width.isFinite, width > 0, measuredCardWidth != width {
                            measuredCardWidth = width
                        }
                    }
                if uiState.isSearching {
                    searchBar(projection)
                }
                if let banner = uiState.returnBanner {
                    returnBannerView(banner)
                }
                if proxy.size.height >= 165 && !typeSize.isAccessibilitySize {
                    LazyTypeErasedNode { contentArea(projection) }
                } else {
                    Button { expanded = true } label: {
                        Label("Open \(DocsCollectionGallery.recordCountLabel(projection.searchCount(uiState.searchQuery)))", systemImage: projection.view.layout.symbol)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, framed ? 12 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(palette.primaryText)
            .background(framed ? DocsPlacementPalette.backgroundColor(for: style, palette: palette) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(DocsPlacementPalette.borderColor(for: style, palette: palette),
                              lineWidth: framed ? DocsPlacementPalette.borderWidth(for: style) : 0)
                .allowsHitTesting(false))
            .disabled(working)
        }
    }

    /// Craft V21 12s header: Title + view selector on left; standalone Search + grouped (+, sliders, expand) pill on right.
    private func header(_ projection: DocsCollectionInlineProjection, compact: Bool, tabs: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    if !readOnly { popover = .renameCollection }
                } label: {
                    Text(projection.item.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                        .foregroundStyle(palette.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collection \(projection.item.name). Tap to rename")

                if tabs {
                    HStack(spacing: 2) {
                        DocsViewTabs(options: DocsCollectionViewNaming.ordered(projection.allViews, placementOrder: placementStyle?.viewOrder),
                                     selected: link.viewID) { id in
                            switchView(id, revision: projection.item.revision)
                        }
                        .disabled(readOnly)
                        viewSelectorMenu(projection, iconOnly: true)
                    }
                } else {
                    viewSelectorMenu(projection)
                }
            }

            Spacer(minLength: 4)

            if compact {
                compactActionsMenu(projection)
                    .popover(item: $options) { anchoredSettings($0, projection: projection) }
            } else {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(reduce ? nil : .easeOut(duration: 0.16)) {
                            uiState.isSearching.toggle()
                            if !uiState.isSearching { uiState.searchQuery = "" }
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(uiState.isSearching ? palette.accentBlue.opacity(0.18) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Search Collection")

                    HStack(spacing: 0) {
                        Button {
                            open(.add(nil), revision: projection.item.revision)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(readOnly)
                        .accessibilityLabel("Add record")

                        DocsCollectionSlidersMenu(
                            item: projection.item,
                            view: projection.view,
                            readOnly: readOnly,
                            canUndo: canUndoHistory(projection.item),
                            canRedo: canRedoHistory(projection.item),
                            onSelect: {
                                if let onSelectPlacement { onSelectPlacement() }
                                else { present(.manage(link)) }
                            },
                            onOpen: { if $0.anchored { options = $0 } else { popover = $0 } },
                            onToggleFavorite: { toggleFavorite(projection) },
                            onRequestDeleteView: { requestDeleteView(projection) },
                            onExport: { exporting = true },
                            onManagePlacement: { present(.manage(link)) },
                            onWriteBelow: writeBelow,
                            onUndo: { replay(.undo, item: projection.item) },
                            onRedo: { replay(.redo, item: projection.item) },
                            showCalculationRow: DocsCollectionViewNaming.showsCalculationRow(placementStyle),
                            showViewTabs: DocsCollectionViewNaming.showsViewTabs(placementStyle),
                            onToggleCalculationRow: { toggleCalculationRow() },
                            onToggleViewTabs: { toggleViewTabs() }
                        )
                        .popover(item: $options) { anchoredSettings($0, projection: projection) }

                        Button { expanded = true } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Expand Collection")
                    }
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private func viewSelectorMenu(_ projection: DocsCollectionInlineProjection, iconOnly: Bool = false) -> some View {
        let ordered = DocsCollectionViewNaming.ordered(projection.allViews, placementOrder: placementStyle?.viewOrder)
        return Menu {
            ForEach(ordered) { option in
                Button {
                    switchView(option.id, revision: projection.item.revision)
                } label: {
                    Label(option.isFavorite ? "\(option.name) ★" : option.name,
                          systemImage: option.id == link.viewID ? "checkmark" : option.layout.symbol)
                }
            }
            if !readOnly {
                Divider()
                Button("New View", systemImage: "plus") { popover = .newView }
                Button("Rename View", systemImage: "pencil") { popover = .renameView }
                Button("Duplicate View", systemImage: "doc.on.doc") { popover = .duplicateView }
                if ordered.count > 1 {
                    Button("Reorder Views…", systemImage: "arrow.up.arrow.down.circle") { popover = .reorderViews }
                }
                if projection.view.layout == .table {
                    Button {
                        toggleCalculationRow()
                    } label: {
                        Label("Show Calculation Row", systemImage: DocsCollectionViewNaming.showsCalculationRow(placementStyle) ? "checkmark" : "")
                    }
                }
                if ordered.count > 1 {
                    Button {
                        toggleViewTabs()
                    } label: {
                        Label("Show View Tabs", systemImage: DocsCollectionViewNaming.showsViewTabs(placementStyle) ? "checkmark" : "")
                    }
                }
                Button("Manage Placement", systemImage: "ellipsis.circle") { present(.manage(link)) }
                Button("Write Below", systemImage: "return", action: writeBelow)
            }
        } label: {
            HStack(spacing: 4) {
                if !iconOnly {
                    if projection.view.docsFavorite == true {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                    }
                    Text(projection.view.name).font(.subheadline).lineLimit(1)
                }
                Image(systemName: "chevron.down").font(.caption2)
                    .frame(minWidth: iconOnly ? 44 : 12, minHeight: 44)
            }
            .foregroundStyle(palette.secondaryText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View \(projection.view.name), \(DocsCollectionGallery.recordCountLabel(projection.searchCount(uiState.searchQuery)))")
    }

    private func compactActionsMenu(_ projection: DocsCollectionInlineProjection) -> some View {
        Menu {
            if !readOnly, let onSelectPlacement {
                Button("Select Collection", systemImage: "checkmark.circle", action: onSelectPlacement)
            }
            Button("Search", systemImage: "magnifyingglass") {
                uiState.isSearching.toggle()
                if !uiState.isSearching { uiState.searchQuery = "" }
            }
            if !readOnly {
                Button("Add Record", systemImage: "plus.circle.fill") {
                    open(.add(nil), revision: projection.item.revision)
                }
                Button("Layout & Visibility", systemImage: "rectangle.grid.1x2") { options = .layout }
                Button("Filter", systemImage: "line.3.horizontal.decrease") { options = .filter }
                Button("Sort", systemImage: "arrow.up.arrow.down") { options = .sort }
                Button("Group", systemImage: "square.stack.3d.down.right") { options = .group }
                Button("Configure Collection", systemImage: "circle.grid.2x1") { popover = .configure }
                Button("Style Container…", systemImage: "paintpalette") { popover = .placementStyle }
                Button("New View", systemImage: "plus") { popover = .newView }
                Button("Rename View", systemImage: "pencil") { popover = .renameView }
                Button("Duplicate View", systemImage: "doc.on.doc") { popover = .duplicateView }
                if projection.item.views.count > 1 {
                    Button("Reorder Views…", systemImage: "arrow.up.arrow.down.circle") { popover = .reorderViews }
                }
                if projection.view.layout == .table {
                    Button {
                        toggleCalculationRow()
                    } label: {
                        Label("Show Calculation Row", systemImage: DocsCollectionViewNaming.showsCalculationRow(placementStyle) ? "checkmark" : "")
                    }
                }
                if projection.item.views.count > 1 {
                    Button {
                        toggleViewTabs()
                    } label: {
                        Label("Show View Tabs", systemImage: DocsCollectionViewNaming.showsViewTabs(placementStyle) ? "checkmark" : "")
                    }
                }
                Button(projection.view.docsFavorite == true ? "Unstar View" : "Star View",
                       systemImage: projection.view.docsFavorite == true ? "star.fill" : "star") {
                    toggleFavorite(projection)
                }
                Button(role: .destructive) { requestDeleteView(projection) } label: {
                    Label("Delete View", systemImage: "trash")
                }
                .disabled(projection.item.views.count <= 1)
                Button("Export…", systemImage: "square.and.arrow.up") { exporting = true }
            }
            Divider()
            Button("Expand Collection", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
            if !readOnly {
                Button("Manage Placement", systemImage: "ellipsis.circle") { present(.manage(link)) }
                Button("Write Below", systemImage: "return", action: writeBelow)
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Collection actions")
    }

    private func searchBar(_ projection: DocsCollectionInlineProjection) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(palette.secondaryText)
            TextField("Search visible fields", text: $uiState.searchQuery)
                .font(.subheadline)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !uiState.searchQuery.isEmpty {
                let count = projection.searchCount(uiState.searchQuery)
                Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondaryText)
                    .accessibilityLabel("\(count) matching records")
                Button { uiState.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            Button(DocsStrings.label("Done")) {
                uiState.isSearching = false
                uiState.searchQuery = ""
            }
            .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func contentArea(_ projection: DocsCollectionInlineProjection) -> some View {
        switch projection.view.layout {
        case .table:
            DocsCollectionTable(
                context: context,
                tableWidths: $uiState.tableWidths,
                rowOrder: $uiState.rowOrder,
                commitEdit: { edit, revision in try await commit(edit, revision: revision) },
                projection: projection,
                palette: palette,
                searchQuery: uiState.searchQuery,
                collapsedGroups: $uiState.collapsedGroups,
                selectedRecord: uiState.activeRecordID,
                readOnly: readOnly,
                isExpanded: false,
                showFooter: DocsCollectionViewNaming.showsCalculationRow(placementStyle),
                onClearSearch: { uiState.searchQuery = "" },
                onHorizontalOffsetChange: { uiState.horizontalOffset = $0 },
                recordReturn: uiState.restored,
                onSelectRecord: { uiState.toggleRecord($0) },
                onOpenRecordWithOrigin: { id, groupKey, rowIndex in
                    open(.record(id), revision: projection.item.revision, groupOccurrence: groupKey, rowIndex: rowIndex)
                },
                rowOrder: $uiState.rowOrder,
                saveLayout: { replay(.changeView($0), item: projection.item) },
                onOpenRecord: { open(.record($0), revision: projection.item.revision) },
                onDuplicateRecord: { open(.duplicate($0), revision: projection.item.revision) },
                onDeleteRecord: { removal = ($0, projection.item.revision) },
                onAddRecord: { open(.add($0), revision: projection.item.revision) },
                onEditField: { open(.field($0?.id), revision: projection.item.revision) },
                onSetSummary: { fieldID, op, scope in setSummary(projection, fieldID: fieldID, operation: op, scope: scope) }
            )
        case .gallery:
            DocsCollectionGallery(
                projection: projection,
                palette: palette,
                searchQuery: uiState.searchQuery,
                collapsedGroups: $uiState.collapsedGroups,
                selectedRecord: uiState.activeRecordID,
                readOnly: readOnly,
                onClearSearch: { uiState.searchQuery = "" },
                recordReturn: uiState.restored,
                onSelectRecord: { uiState.toggleRecord($0) },
                onOpenRecordWithOrigin: { id, groupKey, rowIndex in
                    open(.record(id), revision: projection.item.revision, groupOccurrence: groupKey, rowIndex: rowIndex)
                },
                onOpenRecord: { open(.record($0), revision: projection.item.revision) },
                onDuplicateRecord: { open(.duplicate($0), revision: projection.item.revision) },
                onDeleteRecord: { removal = ($0, projection.item.revision) },
                onAddRecord: { open(.add($0), revision: projection.item.revision) }
            )
        case .kanban:
            DocsCollectionBoard(
                rowOrder: $uiState.rowOrder,
                projection: projection,
                palette: palette,
                searchQuery: uiState.searchQuery,
                selectedRecord: uiState.activeRecordID,
                readOnly: readOnly,
                onClearSearch: { uiState.searchQuery = "" },
                recordReturn: uiState.restored,
                onSelectRecord: { uiState.toggleRecord($0) },
                onOpenRecordWithOrigin: { id, groupKey, rowIndex in
                    open(.record(id), revision: projection.item.revision, groupOccurrence: groupKey, rowIndex: rowIndex)
                },
                onOpenRecord: { open(.record($0), revision: projection.item.revision) },
                onDuplicateRecord: { open(.duplicate($0), revision: projection.item.revision) },
                onDeleteRecord: { removal = ($0, projection.item.revision) },
                onAddRecord: { open(.add($0), revision: projection.item.revision) },
                saveLayout: { replay(.changeView($0), item: projection.item) },
                onMoveCard: { source, dest, confirm in moveCard(source, to: dest, confirmClear: confirm) },
                onHideLane: { hideLane(projection, choiceID: $0) },
                onMoveLane: { choiceID, offset in moveLane(projection, choiceID: choiceID, offset: offset) },
                onOpenGroupSettings: { options = .group }
            )
        }
    }

    private func anchoredSettings(_ sheet: DocsCollectionPopover, projection: DocsCollectionInlineProjection) -> some View {
        popoverContent(sheet, projection: projection)
            .presentationCompactAdaptation(.popover)
            .onDisappear {
                if let next = pendingPopover {
                    pendingPopover = nil
                    popover = next
                }
            }
    }

    @ViewBuilder
    private func popoverContent(_ sheet: DocsCollectionPopover, projection: DocsCollectionInlineProjection) -> some View {
        switch sheet {
        case .layout:
            DocsLayoutVisibilityPopover(item: projection.item, view: projection.view, palette: palette, onCommit: { edit in
                try await commit(edit, revision: projection.item.revision)
            }, onAddChoiceField: {
                pendingPopover = .field(nil)
            })
        case .filter:
            DocsFilterPopover(item: projection.item, view: projection.view, palette: palette) { edit in
                try await commit(edit, revision: projection.item.revision)
            }
        case .sort:
            DocsSortPopover(item: projection.item, view: projection.view, palette: palette) { edit in
                try await commit(edit, revision: projection.item.revision)
            }
        case .group:
            DocsGroupByPopover(item: projection.item, view: projection.view, palette: palette) { edit in
                try await commit(edit, revision: projection.item.revision)
            }
        case .configure:
            DocsConfigureCollectionSheet(item: projection.item, palette: palette, onCommit: { edit in
                try await commit(edit, revision: projection.item.revision)
            }, onEditField: { field in
                pendingPopover = .field(field?.id)
            })
        case .newView:
            DocsNewViewPanel(item: projection.item, currentView: projection.view, palette: palette) { edit in
                try await commit(edit, revision: projection.item.revision, switchToNewView: true)
            }
        case .renameView:
            CollectionViewOptionsSheet(draft: CollectionViewDraft(.rename, current: projection.view, item: projection.item),
                                       fields: projection.item.fields) { edit in
                try await commit(edit, revision: projection.item.revision)
            }
        case .duplicateView:
            CollectionViewOptionsSheet(draft: CollectionViewDraft(.duplicate, current: projection.view, item: projection.item),
                                       fields: projection.item.fields) { edit in
                try await commit(edit, revision: projection.item.revision, switchToNewView: true)
            }
        case .reorderViews:
            DocsReorderViewsSheet(
                options: DocsCollectionViewNaming.ordered(projection.allViews, placementOrder: placementStyle?.viewOrder),
                defaultOrder: projection.allViews.map(\.id),
                palette: palette
            ) { nextOrder in
                var updatedStyle = placementStyle ?? DocsPlacementStyle()
                updatedStyle.viewOrder = nextOrder
                applyPlacementStyle(updatedStyle)
            }
        case .renameCollection:
            CollectionDraftView(draft: .rename, item: projection.item, store: store.collections) { edit in
                try await commit(edit, revision: projection.item.revision)
            }
        case .field(let id):
            DocsFieldRouteEditor(item: projection.item, fieldID: id) { edit in
                try await commit(edit, revision: projection.item.revision)
            }
        case .placementStyle:
            DocsPlacementStylePopover(style: placementStyle, palette: palette) { nextStyle in
                applyPlacementStyle(nextStyle)
            }
        }
    }

    // MARK: - Data & Actions

    private func reloadProjection() async {
        let key = previewKey
        let gen = cache.generation
        do {
            let state = try await DocsCollectionInlineProjection.load(link, from: store.collections)
            try Task.checkCancellation()
            cache.publish(key, state: state, generation: gen)
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled {
                cache.publish(key, state: .unreadable, generation: gen)
            }
        }
    }

    private func returnBannerView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").font(.caption).foregroundStyle(palette.accentBlue)
            Text(message).font(.caption).foregroundStyle(palette.primaryText).lineLimit(2)
            Spacer(minLength: 4)
            Button { uiState.returnBanner = nil } label: {
                Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(palette.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(palette.accentBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }

    private func open(_ action: DocsCollectionRoute.Action, revision: UUID,
                      groupOccurrence: String? = nil, rowIndex: Int? = nil) {
        guard !readOnly, !working else { return }
        let request = DocsCollectionRoute(action: action, revision: revision)
        switch action {
        case .record(let id):
            let origin = DocsRecordOrigin(
                placementID: link.id,
                viewID: link.viewID,
                recordID: id,
                groupOccurrence: groupOccurrence,
                rowIndex: rowIndex,
                horizontalOffset: uiState.horizontalOffset,
                searchQuery: uiState.searchQuery,
                isSearching: uiState.isSearching,
                collapsedGroups: uiState.collapsedGroups,
                isSecondaryPane: isSecondaryPane,
                rowOrder: uiState.rowOrder
            )
            uiState.lastRecordOrigin = origin
            uiState.activeRecordID = id
            uiState.returnBanner = nil
            presentPage(.init(link: link, route: request, origin: origin))
        case .add, .duplicate:
            presentPage(.init(link: link, route: request))
        default:
            route = request
        }
    }

    private func canUndoHistory(_ item: VeritasCollection) -> Bool {
        history?.item.id == item.id && history?.item.revision == item.revision && history?.canUndo == true
    }

    private func canRedoHistory(_ item: VeritasCollection) -> Bool {
        history?.item.id == item.id && history?.item.revision == item.revision && history?.canRedo == true
    }

    @MainActor
    private func commit(_ edit: CollectionEdit, revision: UUID, switchToNewView: Bool = false) async throws {
        guard !readOnly else { throw CollectionPlacementError.stale }
        let outcome = try await DocsCollectionEditRunner.commit(
            edit,
            collectionID: link.collectionID,
            expectedRevision: revision,
            store: store,
            currentHistory: history,
            verifyNewRelations: true
        )
        history = outcome.history
        backup.scheduleAutoSync(store: store)
        cache.invalidate(link.collectionID)
        if switchToNewView, case .addView(let added) = edit, outcome.item.views.contains(where: { $0.id == added.id }) {
            var replacement = link
            replacement.viewID = added.id
            do {
                try change(.init(noteID: noteID, original: link, replacement: replacement))
            } catch {
                // Keep the sheet dismissible so retrying never duplicates an already-saved view (C01.2).
                uiState.returnBanner = "Saved view “\(added.name)”, but could not switch this placement. Choose it from the view menu instead of creating another view."
            }
        }
    }

    private func applyPlacementStyle(_ nextStyle: DocsPlacementStyle?) {
        guard !readOnly else { return }
        let current = link.position(in: VeritasDocument(layoutMode: .textDocument))
        let anchor = link.placement?.anchor ?? current.anchor
        let size = link.placement?.size ?? current.size
        var replacement = link
        replacement.placement = CollectionPlacement(anchor, size: size, docsStyle: nextStyle)
        do {
            try change(.init(noteID: noteID, original: link, replacement: replacement))
        } catch {
            failure = error.localizedDescription
        }
    }

    private func toggleCalculationRow() {
        var next = placementStyle ?? DocsPlacementStyle()
        let currentlyShown = DocsCollectionViewNaming.showsCalculationRow(placementStyle)
        next.showCalculationRow = currentlyShown ? false : nil
        applyPlacementStyle(next)
    }

    private func toggleViewTabs() {
        var next = placementStyle ?? DocsPlacementStyle()
        let currentlyShown = DocsCollectionViewNaming.showsViewTabs(placementStyle)
        next.showViewTabs = currentlyShown ? nil : true
        applyPlacementStyle(next)
    }

    private func toggleFavorite(_ projection: DocsCollectionInlineProjection) {
        guard !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                var next = projection.view
                next.docsFavorite = (next.docsFavorite == true) ? nil : true
                try await commit(.changeView(next), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func requestDeleteView(_ projection: DocsCollectionInlineProjection) {
        guard projection.item.views.count > 1 else {
            failure = CollectionViewError.lastView.localizedDescription
            return
        }
        let colID = link.collectionID
        let viewID = projection.view.id
        let viewName = projection.view.name
        let revision = projection.item.revision
        let storeRef = store
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                DocsViewReferenceInspector.inspect(collectionID: colID, viewID: viewID, in: storeRef)
            }.value
            await MainActor.run {
                pendingDeleteView = (viewID, viewName, revision, report.placements, report.notes, report.unreadableNotes)
            }
        }
    }

    private func deleteView(_ id: UUID, revision: UUID) {
        guard !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                try await commit(.deleteView(id), revision: revision)
                // Do NOT silently retarget this note link; leave recovery state explicit (CL-23, CL-94).
            } catch {
                failure = collectionErrorMessage(error)
                cache.invalidate(link.collectionID)
            }
        }
    }

    private func setSummary(_ projection: DocsCollectionInlineProjection, fieldID: UUID,
                            operation: CollectionSummary.Operation?, scope: CollectionSummary.Scope) {
        guard !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                var next = projection.view
                next.configuration.summaries.removeAll { $0.fieldID == fieldID }
                if let operation {
                    next.configuration.summaries.append(CollectionSummary(fieldID, operation, scope: scope))
                }
                try await commit(.changeView(next), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func moveCard(_ source: CollectionCardSource, to destination: UUID?, confirmClear: Bool) {
        guard !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let outcome = try await DocsCollectionEditRunner.commit(
                    .moveCard(source, to: destination, confirmClear: confirmClear),
                    collectionID: source.collectionID,
                    expectedRevision: source.revision,
                    store: store,
                    currentHistory: history
                )
                history = outcome.history
                uiState.activeRecordID = source.recordID
                backup.scheduleAutoSync(store: store)
                cache.invalidate(link.collectionID)
            } catch {
                failure = collectionErrorMessage(error)
                cache.invalidate(link.collectionID)
            }
        }
    }

    private func hideLane(_ projection: DocsCollectionInlineProjection, choiceID: UUID?) {
        guard !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                var draft = CollectionViewDraft(.options, current: projection.view, item: projection.item)
                if let choiceID { draft.setLaneHidden(choiceID, hidden: true) }
                else { draft.setUnassignedHidden(true) }
                try await commit(draft.edit(), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func moveLane(_ projection: DocsCollectionInlineProjection, choiceID: UUID, offset: Int) {
        guard !readOnly, !working, let field = projection.boardField else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                var draft = CollectionViewDraft(.options, current: projection.view, item: projection.item)
                draft.moveLane(choiceID, by: offset, field: field)
                try await commit(draft.edit(), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func deleteRecord(_ id: UUID, revision: UUID) {
        guard !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                try await commit(.deleteRecord(id), revision: revision)
                if uiState.activeRecordID == id { uiState.activeRecordID = nil }
            } catch {
                failure = collectionErrorMessage(error)
                cache.invalidate(link.collectionID)
            }
        }
    }

    private func switchView(_ id: UUID, revision: UUID) {
        guard id != link.viewID, !readOnly, !working else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let item = try await store.collections.load(id: link.collectionID)
                guard item.revision == revision, item.deletedAt == nil,
                      item.views.contains(where: { $0.id == id }) else { throw CollectionPlacementError.stale }
                var replacement = link
                replacement.viewID = id
                try change(.init(noteID: noteID, original: link, replacement: replacement))
            } catch {
                failure = collectionErrorMessage(error)
                cache.invalidate(link.collectionID)
            }
        }
    }

    private func replay(_ edit: CollectionEdit, item: VeritasCollection) {
        guard !working, !readOnly else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                try await commit(edit, revision: item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }
}

/// Full-screen expanded Collection surface (V35).
/// Preserves view, search, selected record, collapsed groups, and returns without toggling Focus mode.
struct DocsCollectionExpanded: View {
    let link: CollectionReference
    let readOnly: Bool
    let store: VeritasLibraryStore
    let palette: VeritasThemePalette
    let context: DocsRecordContext
    @Binding var history: CollectionEditingSession?
    @Binding var uiState: DocsCollectionUIState
    let noteID: UUID
    var isSecondaryPane: Bool = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    let changePlacement: (CollectionPlacementChange) throws -> Void
    let onWriteBelow: () -> Void
    let onManagePlacement: () -> Void
    let onRefresh: () -> Void

    @EnvironmentObject private var backup: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss
    @State private var cache = DocsCollectionInlineCache()
    @State private var popover: DocsCollectionPopover?
    @State private var options: DocsCollectionPopover?
    @State private var pendingPopover: DocsCollectionPopover?
    @State private var route: DocsCollectionRoute?
    @State private var exporting = false
    @State private var failure: String?
    @State private var working = false
    @State private var removal: (id: UUID, revision: UUID)?
    @State private var pendingDeleteView: (id: UUID, name: String, revision: UUID, placements: Int, notes: Int, unreadable: Int)?

    private var previewKey: CollectionPreview.Key { .init(link) }

    var body: some View {
        NavigationStack {
            Group {
                if case let .available(projection) = cache.states[previewKey] {
                    let orderedViews = DocsCollectionViewNaming.ordered(
                        projection.allViews, placementOrder: link.placement?.docsStyle?.viewOrder
                    )
                    VStack(spacing: 10) {
                        if orderedViews.count > 1 && sizeClass == .regular && !typeSize.isAccessibilitySize {
                            DocsViewTabs(options: orderedViews, selected: link.viewID) { id in
                                switchView(id, revision: projection.item.revision)
                            }.disabled(working || readOnly)
                        }
                        if uiState.isSearching {
                            searchBar(projection)
                        }
                        if let banner = uiState.returnBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "info.circle").foregroundStyle(palette.accentBlue)
                                Text(banner).font(.caption).foregroundStyle(palette.primaryText)
                                Spacer()
                                Button { uiState.returnBanner = nil } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondaryText)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Dismiss message")
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(palette.accentBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        expandedContent(projection)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .navigationTitle(projection.item.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                onRefresh()
                                dismiss()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left")
                                    Text(DocsStrings.label("Back"))
                                }
                            }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel("Return to document")
                        }
                        ToolbarItem(placement: .principal) {
                            Menu {
                                ForEach(orderedViews) { option in
                                    Button {
                                        switchView(option.id, revision: projection.item.revision)
                                    } label: {
                                        Label(option.isFavorite ? "\(option.name) ★" : option.name,
                                              systemImage: option.id == link.viewID ? "checkmark" : option.layout.symbol)
                                    }
                                }
                                Divider()
                                Button("New View", systemImage: "plus") { popover = .newView }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(projection.item.name).font(.headline)
                                    Text("· \(projection.view.name)").font(.subheadline).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.down").font(.caption2)
                                }
                            }
                            .disabled(readOnly || working)
                        }
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button {
                                uiState.isSearching.toggle()
                                if !uiState.isSearching { uiState.searchQuery = "" }
                            } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .accessibilityLabel("Search Collection")

                            Button {
                                open(.add(nil), revision: projection.item.revision)
                            } label: {
                                Image(systemName: "plus.circle.fill")
                            }
                            .disabled(readOnly || working)
                            .accessibilityLabel("Add record")

                            DocsCollectionSlidersMenu(
                                item: projection.item,
                                view: projection.view,
                                readOnly: readOnly,
                                canUndo: history?.item.id == projection.item.id && history?.canUndo == true,
                                canRedo: history?.item.id == projection.item.id && history?.canRedo == true,
                                onSelect: onManagePlacement,
                                onOpen: { if $0.anchored { options = $0 } else { popover = $0 } },
                                onToggleFavorite: { toggleFavorite(projection) },
                                onRequestDeleteView: { requestDeleteView(projection) },
                                onExport: { exporting = true },
                                onManagePlacement: onManagePlacement,
                                onWriteBelow: onWriteBelow,
                                onUndo: { replay(.undo, item: projection.item) },
                                onRedo: { replay(.redo, item: projection.item) }
                            )
                            .popover(item: $options) { anchoredSettings($0, projection: projection) }
                        }
                    }
                    .sheet(item: $popover, onDismiss: {
                        if let next = pendingPopover {
                            pendingPopover = nil
                            popover = next
                        }
                    }) { sheet in
                        popoverView(sheet, projection: projection)
                    }
                    .sheet(isPresented: $exporting) {
                        CollectionExportSheet(source: .collection(projection.item, projection.view, store.collections))
                    }
                } else if let state = cache.states[previewKey] {
                    ContentUnavailableView {
                        Label("Collection unavailable", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(stateDescription(state))
                    } actions: {
                        Button("Return to document") { onRefresh(); dismiss() }
                        Button(DocsStrings.label("Retry")) { cache.invalidate(link.collectionID) }
                    }
                } else {
                    ProgressView("Opening Collection…")
                }
            }
            .background(palette.libraryBackground)
        }
        .task(id: "\(link.collectionID)-\(link.viewID)-\(cache.generation)") {
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: CollectionStore.didChange)) { event in
            if let id = event.object as? UUID, id == link.collectionID {
                cache.invalidate(id)
            }
        }
        .fullScreenCover(item: $route, onDismiss: {
            if let origin = uiState.lastRecordOrigin, origin.recordID == uiState.activeRecordID {
                uiState.restore(DocsRecordReturn(origin: origin), placement: link.id,
                                view: link.viewID, secondary: isSecondaryPane)
                uiState.lastRecordOrigin = nil
            }
        }) { target in
            DocsCollectionTool(link: link, route: target, context: context, history: $history,
                               origin: uiState.lastRecordOrigin,
                               saved: { id, message, destination in
                                   uiState.applySavedOutcome(id, message: message, destination: destination)
                               })
                .tint(palette.accentBlue).preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .confirmationDialog("Delete this item from every view?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { target in
            Button("Delete Item", role: .destructive) { deleteRecord(target.id, revision: target.revision) }
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        }
        .confirmationDialog("Delete “\(pendingDeleteView?.name ?? "View")”?",
                            isPresented: Binding(get: { pendingDeleteView != nil }, set: { if !$0 { pendingDeleteView = nil } }),
                            titleVisibility: .visible, presenting: pendingDeleteView) { target in
            Button("Delete View", role: .destructive) { deleteView(target.id, revision: target.revision) }
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
        } message: { target in
            let refNote = target.placements > 0
                ? "This view is linked \(target.placements) time(s) across \(target.notes) note(s). Those links will show a missing-view recovery state until restored or relinked. "
                : ""
            let unreadableNote = target.unreadable > 0
                ? "Warning: \(target.unreadable) note(s) could not be read, so link counts may be incomplete. "
                : ""
            Text("\(refNote)\(unreadableNote)Records stay in this Collection. Undo restores the original view ID and reconnects links.")
        }
        .collectionError($failure)
        .tint(palette.accentBlue)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func stateDescription(_ state: DocsCollectionInlineProjection.State) -> String {
        switch state {
        case .missingCollection: return "This Collection could not be found."
        case .missingView: return "This saved view was deleted. Return to relink or restore."
        case .trashed: return "Restore this Collection in Library → Collections."
        case .unreadable: return "This Collection file is unreadable or needs a newer version."
        case .available: return ""
        }
    }

    private func searchBar(_ projection: DocsCollectionInlineProjection) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondaryText)
            TextField("Search visible fields", text: $uiState.searchQuery)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !uiState.searchQuery.isEmpty {
                let count = projection.searchCount(uiState.searchQuery)
                Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(palette.secondaryText)
                    .accessibilityLabel("\(count) matching records")
                Button { uiState.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func expandedContent(_ projection: DocsCollectionInlineProjection) -> some View {
        switch projection.view.layout {
        case .table:
            DocsCollectionTable(
                context: context,
                tableWidths: $uiState.tableWidths,
                rowOrder: $uiState.rowOrder,
                commitEdit: { edit, revision in try await commit(edit, revision: revision) },
                projection: projection, palette: palette, searchQuery: uiState.searchQuery,
                collapsedGroups: $uiState.collapsedGroups, selectedRecord: uiState.activeRecordID,
                readOnly: readOnly, isExpanded: true,
                onClearSearch: { uiState.searchQuery = "" },
                onHorizontalOffsetChange: { uiState.horizontalOffset = $0 },
                recordReturn: uiState.restored,
                onSelectRecord: { uiState.toggleRecord($0) },
                onOpenRecordWithOrigin: { id, groupKey, rowIndex in
                    open(.record(id), revision: projection.item.revision, groupOccurrence: groupKey, rowIndex: rowIndex)
                },
                rowOrder: $uiState.rowOrder,
                saveLayout: { replay(.changeView($0), item: projection.item) },
                onOpenRecord: { open(.record($0), revision: projection.item.revision) },
                onDuplicateRecord: { open(.duplicate($0), revision: projection.item.revision) },
                onDeleteRecord: { removal = ($0, projection.item.revision) },
                onAddRecord: { open(.add($0), revision: projection.item.revision) },
                onEditField: { open(.field($0?.id), revision: projection.item.revision) },
                onSetSummary: { f, op, scope in setSummary(projection, fieldID: f, operation: op, scope: scope) }
            )
        case .gallery:
            DocsCollectionGallery(
                projection: projection, palette: palette, searchQuery: uiState.searchQuery,
                collapsedGroups: $uiState.collapsedGroups, selectedRecord: uiState.activeRecordID,
                readOnly: readOnly,
                onClearSearch: { uiState.searchQuery = "" },
                recordReturn: uiState.restored,
                onSelectRecord: { uiState.toggleRecord($0) },
                onOpenRecordWithOrigin: { id, groupKey, rowIndex in
                    open(.record(id), revision: projection.item.revision, groupOccurrence: groupKey, rowIndex: rowIndex)
                },
                onOpenRecord: { open(.record($0), revision: projection.item.revision) },
                onDuplicateRecord: { open(.duplicate($0), revision: projection.item.revision) },
                onDeleteRecord: { removal = ($0, projection.item.revision) },
                onAddRecord: { open(.add($0), revision: projection.item.revision) }
            )
        case .kanban:
            DocsCollectionBoard(
                rowOrder: $uiState.rowOrder,
                projection: projection, palette: palette, searchQuery: uiState.searchQuery,
                selectedRecord: uiState.activeRecordID, readOnly: readOnly,
                onClearSearch: { uiState.searchQuery = "" },
                recordReturn: uiState.restored,
                onSelectRecord: { uiState.toggleRecord($0) },
                onOpenRecordWithOrigin: { id, groupKey, rowIndex in
                    open(.record(id), revision: projection.item.revision, groupOccurrence: groupKey, rowIndex: rowIndex)
                },
                onOpenRecord: { open(.record($0), revision: projection.item.revision) },
                onDuplicateRecord: { open(.duplicate($0), revision: projection.item.revision) },
                onDeleteRecord: { removal = ($0, projection.item.revision) },
                onAddRecord: { open(.add($0), revision: projection.item.revision) },
                saveLayout: { replay(.changeView($0), item: projection.item) },
                onMoveCard: { src, dst, confirm in moveCard(src, to: dst, confirmClear: confirm) },
                onHideLane: { hideLane(projection, choiceID: $0) },
                onMoveLane: { id, offset in moveLane(projection, choiceID: id, offset: offset) },
                onOpenGroupSettings: { options = .group }
            )
        }
    }

    private func anchoredSettings(_ sheet: DocsCollectionPopover, projection: DocsCollectionInlineProjection) -> some View {
        popoverView(sheet, projection: projection)
            .presentationCompactAdaptation(.popover)
            .onDisappear {
                if let next = pendingPopover {
                    pendingPopover = nil
                    popover = next
                }
            }
    }

    @ViewBuilder
    private func popoverView(_ sheet: DocsCollectionPopover, projection: DocsCollectionInlineProjection) -> some View {
        switch sheet {
        case .layout:
            DocsLayoutVisibilityPopover(item: projection.item, view: projection.view, palette: palette, onCommit: {
                try await commit($0, revision: projection.item.revision)
            }, onAddChoiceField: { pendingPopover = .field(nil) })
        case .filter:
            DocsFilterPopover(item: projection.item, view: projection.view, palette: palette) {
                try await commit($0, revision: projection.item.revision)
            }
        case .sort:
            DocsSortPopover(item: projection.item, view: projection.view, palette: palette) {
                try await commit($0, revision: projection.item.revision)
            }
        case .group:
            DocsGroupByPopover(item: projection.item, view: projection.view, palette: palette) {
                try await commit($0, revision: projection.item.revision)
            }
        case .configure:
            DocsConfigureCollectionSheet(item: projection.item, palette: palette, onCommit: {
                try await commit($0, revision: projection.item.revision)
            }, onEditField: { field in pendingPopover = .field(field?.id) })
        case .newView:
            DocsNewViewPanel(item: projection.item, currentView: projection.view, palette: palette) {
                try await commit($0, revision: projection.item.revision, switchToNewView: true)
            }
        case .renameView:
            CollectionViewOptionsSheet(draft: CollectionViewDraft(.rename, current: projection.view, item: projection.item),
                                       fields: projection.item.fields) {
                try await commit($0, revision: projection.item.revision)
            }
        case .duplicateView:
            CollectionViewOptionsSheet(draft: CollectionViewDraft(.duplicate, current: projection.view, item: projection.item),
                                       fields: projection.item.fields) {
                try await commit($0, revision: projection.item.revision, switchToNewView: true)
            }
        case .reorderViews:
            DocsReorderViewsSheet(
                options: DocsCollectionViewNaming.ordered(projection.allViews, placementOrder: link.placement?.docsStyle?.viewOrder),
                defaultOrder: projection.allViews.map(\.id),
                palette: palette
            ) { nextOrder in
                var updatedStyle = link.placement?.docsStyle ?? DocsPlacementStyle()
                updatedStyle.viewOrder = nextOrder
                let current = link.position(in: VeritasDocument(layoutMode: .textDocument))
                var replacement = link
                replacement.placement = CollectionPlacement(link.placement?.anchor ?? current.anchor,
                                                            size: link.placement?.size ?? current.size, docsStyle: updatedStyle)
                try? changePlacement(.init(noteID: noteID, original: link, replacement: replacement))
            }
        case .renameCollection:
            CollectionDraftView(draft: .rename, item: projection.item, store: store.collections) {
                try await commit($0, revision: projection.item.revision)
            }
        case .field(let id):
            DocsFieldRouteEditor(item: projection.item, fieldID: id) {
                try await commit($0, revision: projection.item.revision)
            }
        case .placementStyle:
            DocsPlacementStylePopover(style: link.placement?.docsStyle, palette: palette) { next in
                let current = link.position(in: VeritasDocument(layoutMode: .textDocument))
                var replacement = link
                replacement.placement = CollectionPlacement(link.placement?.anchor ?? current.anchor,
                                                            size: link.placement?.size ?? current.size, docsStyle: next)
                try? changePlacement(.init(noteID: noteID, original: link, replacement: replacement))
            }
        }
    }

    private func load() async {
        let gen = cache.generation
        do {
            let state = try await DocsCollectionInlineProjection.load(link, from: store.collections)
            try Task.checkCancellation()
            cache.publish(previewKey, state: state, generation: gen)
        } catch is CancellationError { return }
        catch { if !Task.isCancelled { cache.publish(previewKey, state: .unreadable, generation: gen) } }
    }

    private func open(_ action: DocsCollectionRoute.Action, revision: UUID,
                      groupOccurrence: String? = nil, rowIndex: Int? = nil) {
        guard !readOnly else { return }
        if case .record(let id) = action {
            uiState.lastRecordOrigin = DocsRecordOrigin(
                placementID: link.id,
                viewID: link.viewID,
                recordID: id,
                groupOccurrence: groupOccurrence,
                rowIndex: rowIndex,
                horizontalOffset: uiState.horizontalOffset,
                searchQuery: uiState.searchQuery,
                isSearching: uiState.isSearching,
                collapsedGroups: uiState.collapsedGroups,
                isSecondaryPane: isSecondaryPane,
                rowOrder: uiState.rowOrder
            )
            uiState.activeRecordID = id
            uiState.returnBanner = nil
        }
        route = DocsCollectionRoute(action: action, revision: revision)
    }

    @MainActor
    private func commit(_ edit: CollectionEdit, revision: UUID, switchToNewView: Bool = false) async throws {
        guard !readOnly else { throw CollectionPlacementError.stale }
        let outcome = try await DocsCollectionEditRunner.commit(
            edit, collectionID: link.collectionID, expectedRevision: revision,
            store: store, currentHistory: history, verifyNewRelations: true)
        history = outcome.history
        backup.scheduleAutoSync(store: store)
        cache.invalidate(link.collectionID)
        if switchToNewView, case .addView(let added) = edit, outcome.item.views.contains(where: { $0.id == added.id }) {
            var replacement = link
            replacement.viewID = added.id
            do {
                try changePlacement(.init(noteID: noteID, original: link, replacement: replacement))
            } catch {
                uiState.returnBanner = "Saved view “\(added.name)”, but could not switch this placement. Choose it from the view menu instead of creating another view."
            }
        }
    }

    private func toggleFavorite(_ projection: DocsCollectionInlineProjection) {
        Task { @MainActor in
            do {
                var next = projection.view
                next.docsFavorite = (next.docsFavorite == true) ? nil : true
                try await commit(.changeView(next), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func requestDeleteView(_ projection: DocsCollectionInlineProjection) {
        guard projection.item.views.count > 1 else {
            failure = CollectionViewError.lastView.localizedDescription
            return
        }
        let colID = link.collectionID
        let viewID = projection.view.id
        let viewName = projection.view.name
        let revision = projection.item.revision
        let storeRef = store
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                DocsViewReferenceInspector.inspect(collectionID: colID, viewID: viewID, in: storeRef)
            }.value
            await MainActor.run {
                pendingDeleteView = (viewID, viewName, revision, report.placements, report.notes, report.unreadableNotes)
            }
        }
    }

    private func deleteView(_ id: UUID, revision: UUID) {
        Task { @MainActor in
            do {
                try await commit(.deleteView(id), revision: revision)
            } catch { failure = collectionErrorMessage(error); cache.invalidate(link.collectionID) }
        }
    }

    private func setSummary(_ projection: DocsCollectionInlineProjection, fieldID: UUID,
                            operation: CollectionSummary.Operation?, scope: CollectionSummary.Scope) {
        Task { @MainActor in
            do {
                var next = projection.view
                next.configuration.summaries.removeAll { $0.fieldID == fieldID }
                if let operation { next.configuration.summaries.append(CollectionSummary(fieldID, operation, scope: scope)) }
                try await commit(.changeView(next), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func moveCard(_ source: CollectionCardSource, to destination: UUID?, confirmClear: Bool) {
        guard !readOnly else { return }
        Task { @MainActor in
            do {
                let outcome = try await DocsCollectionEditRunner.commit(
                    .moveCard(source, to: destination, confirmClear: confirmClear),
                    collectionID: source.collectionID, expectedRevision: source.revision,
                    store: store, currentHistory: history)
                history = outcome.history
                uiState.activeRecordID = source.recordID
                backup.scheduleAutoSync(store: store)
                cache.invalidate(link.collectionID)
            } catch { failure = collectionErrorMessage(error); cache.invalidate(link.collectionID) }
        }
    }

    private func hideLane(_ projection: DocsCollectionInlineProjection, choiceID: UUID?) {
        Task { @MainActor in
            do {
                var draft = CollectionViewDraft(.options, current: projection.view, item: projection.item)
                if let choiceID { draft.setLaneHidden(choiceID, hidden: true) }
                else { draft.setUnassignedHidden(true) }
                try await commit(draft.edit(), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func moveLane(_ projection: DocsCollectionInlineProjection, choiceID: UUID, offset: Int) {
        guard let field = projection.boardField else { return }
        Task { @MainActor in
            do {
                var draft = CollectionViewDraft(.options, current: projection.view, item: projection.item)
                draft.moveLane(choiceID, by: offset, field: field)
                try await commit(draft.edit(), revision: projection.item.revision)
            } catch { failure = collectionErrorMessage(error) }
        }
    }

    private func deleteRecord(_ id: UUID, revision: UUID) {
        Task { @MainActor in
            do {
                try await commit(.deleteRecord(id), revision: revision)
                if uiState.activeRecordID == id { uiState.activeRecordID = nil }
            } catch { failure = collectionErrorMessage(error); cache.invalidate(link.collectionID) }
        }
    }

    private func switchView(_ id: UUID, revision: UUID) {
        guard !readOnly, !working, id != link.viewID else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let item = try await store.collections.load(id: link.collectionID)
                guard item.revision == revision, item.deletedAt == nil,
                      item.views.contains(where: { $0.id == id }) else { throw CollectionPlacementError.stale }
                var replacement = link
                replacement.viewID = id
                try changePlacement(.init(noteID: noteID, original: link, replacement: replacement))
            } catch { failure = collectionErrorMessage(error); cache.invalidate(link.collectionID) }
        }
    }

    private func replay(_ edit: CollectionEdit, item: VeritasCollection) {
        Task { @MainActor in
            do { try await commit(edit, revision: item.revision) }
            catch { failure = collectionErrorMessage(error) }
        }
    }
}

struct DocsRecordOpening {
    let page: CollectionRecordPage
    let outsideView: Bool

    static func visibleSnapshot(_ saved: CollectionTablePresentation, in view: CollectionSavedView) -> CollectionTablePresentation {
        guard view.layout == .kanban else { return saved }
        let groups = saved.result.visibleGroups(in: view)
        var seen = Set<UUID>()
        let order = groups.flatMap { $0.rows }.filter { seen.insert($0.id).inserted }
        return CollectionTablePresentation(key: saved.key, result: saved.result,
                                           filteredOut: saved.filteredOut, pageOrder: order)
    }

    init(_ id: UUID, item: VeritasCollection, viewID: UUID, revision: UUID,
         snapshot: CollectionTablePresentation, allowHiddenHit: Bool) throws {
        guard item.deletedAt == nil, item.revision == revision,
              let view = item.views.first(where: { $0.id == viewID }),
              snapshot.key == CollectionTablePresentation.Key(item, view) else {
            throw CollectionPlacementError.stale
        }
        if let row = snapshot.pageOrder.first(where: { $0.id == id }) {
            guard item.records.indices.contains(row.index), item.records[row.index].id == id,
                  let target = CollectionRecordPage(item: item, record: item.records[row.index], snapshot: snapshot)
            else { throw CollectionPlacementError.stale }
            page = target
            outsideView = false
        } else {
            guard allowHiddenHit, let target = CollectionRecordPage(item: item, searchID: id)
            else { throw CollectionPlacementError.stale }
            page = target
            outsideView = true
        }
    }
}

struct DocsCollectionTool: View {
    let link: CollectionReference
    let route: DocsCollectionRoute
    let context: DocsRecordContext
    private var store: VeritasLibraryStore { context.store }
    @Binding var history: CollectionEditingSession?
    var origin: DocsRecordOrigin? = nil
    var close: ((TextBlockAddress?) -> Void)? = nil
    var saved: ((UUID, String?, DocsRecordOrigin?) -> Void)? = nil
    var openedVisible: ((UUID) -> Void)? = nil
    @State private var outsideView = false
    var canSave: () -> Bool = { true }
    @EnvironmentObject private var backup: FilesFolderBackupManager
    @Environment(\.dismiss) private var dismiss
    @State private var item: VeritasCollection?
    @State private var snapshot: CollectionTablePresentation?
    @State private var page: CollectionRecordPage?
    @State private var failure: String?
    @State private var query = ""
    @State private var changed = false

    var body: some View {
        Group {
            if let failure {
                ContentUnavailableView {
                    Label("Reopen this Collection", systemImage: "arrow.clockwise")
                } description: { Text(failure) } actions: { Button("Close") { if let close { close(nil) } else { dismiss() } } }
            } else if let item, let view = item.views.first(where: { $0.id == link.viewID }) {
                content(item, view)
            } else {
                ProgressView("Opening Collection…")
            }
        }.task(id: route.id) { await load() }
    }

    @MainActor private func load() async {
        do {
            let current = try await store.collections.load(id: link.collectionID)
            guard current.id == link.collectionID, current.deletedAt == nil, current.revision == route.revision,
                  let view = current.views.first(where: { $0.id == link.viewID }) else {
                throw CollectionPlacementError.stale
            }
            switch route.action {
            case .record(let id):
                let result: CollectionTablePresentation
                if let origin {
                    guard origin.placementID == link.id, origin.viewID == view.id,
                          origin.recordID == id else { throw CollectionPlacementError.stale }
                    let projection = try await DocsCollectionInlineProjection.make(current, viewID: view.id)
                    result = origin.navigationSnapshot(in: projection)
                } else {
                    let savedView = try await CollectionTablePresentation.make(current, view: view, savedRecord: nil)
                    result = DocsRecordOpening.visibleSnapshot(savedView, in: view)
                }
                try Task.checkCancellation()
                let opening = try DocsRecordOpening(id, item: current, viewID: view.id, revision: route.revision,
                                                    snapshot: result, allowHiddenHit: origin == nil)
                page = opening.page
                outsideView = opening.outsideView
                if !opening.outsideView { openedVisible?(id) }
            case .search:
                snapshot = try await CollectionTablePresentation.make(current, view: view, savedRecord: nil)
            case .duplicate(let id):
                guard let row = current.records.first(where: { $0.id == id }) else { throw CollectionPlacementError.stale }
                page = CollectionRecordPage(item: current, new: DocsRecordDraft.duplicate(row, in: current))
            case .add(let column):
                let row = view.layout == .kanban
                    ? try view.newCard(in: current.fields, column: column) : CollectionRecord()
                page = CollectionRecordPage(item: current, new: row)
            case .field(let id?):
                guard current.fields.contains(where: { $0.id == id }) else { throw CollectionPlacementError.stale }
            default: break
            }
            try Task.checkCancellation()
            item = current
        } catch { failure = collectionErrorMessage(error) }
    }

    @ViewBuilder private func content(_ item: VeritasCollection, _ view: CollectionSavedView) -> some View {
        switch route.action {
        case .configure:
            CollectionViewOptionsSheet(draft: CollectionViewDraft(.options, current: view, item: item),
                                       fields: item.fields) { try await save($0, in: item) }
        case .rename:
            CollectionDraftView(draft: .rename, item: item, store: store.collections) { try await save($0, in: item) }
        case .field(let id):
            DocsFieldRouteEditor(item: item, fieldID: id) {
                try await save($0, in: item)
            }.presentationDetents([.medium, .large])
        case .record, .add, .duplicate:
            if let page { record(page) }
        case .search:
            if let snapshot { search(item, snapshot) }
        }
    }

    private func record(_ target: CollectionRecordPage) -> some View {
        DocsRecordPage(target, context: context, origin: origin, close: close) { try await save($0, in: target.item) }
            .safeAreaInset(edge: .top, spacing: 0) {
                if outsideView {
                    Label("This record is hidden by the saved view.", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.footnote).padding(8).frame(maxWidth: .infinity).background(.regularMaterial)
                }
            }
    }

    private func search(_ item: VeritasCollection, _ snapshot: CollectionTablePresentation) -> some View {
        NavigationStack {
            List(snapshot.pageOrder) { row in
                let entry = item.records[row.index]
                let label = snapshot.result.fields.compactMap { $0.display(entry.values[$0.id]) }.joined(separator: " · ")
                if query.isEmpty || label.localizedCaseInsensitiveContains(query) {
                    Button(label.isEmpty ? "Untitled" : label) {
                        page = CollectionRecordPage(item: item, record: entry, snapshot: snapshot)
                    }
                }
            }
            .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search visible fields")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .fullScreenCover(item: $page, onDismiss: { if changed { dismiss() } }) { record($0) }
        }
    }

    @MainActor private func save(_ edit: CollectionEdit, in item: VeritasCollection) async throws {
        guard canSave() else { throw CollectionPlacementError.stale }
        let outcome = try await DocsCollectionEditRunner.commit(
            edit, collectionID: item.id, expectedRevision: item.revision,
            store: store, currentHistory: history, verifyNewRelations: true)
        history = outcome.history
        changed = true
        backup.scheduleAutoSync(store: store)
        guard let saved else { return }
        if case .deleteRecord(let id) = edit {
            saved(id, "Record deleted.", nil)
            return
        }
        guard case .docsPage(let row, _, _) = edit else { return }
        // The write already succeeded. A presentation failure must never invite a second write.
        guard let projection = try? await DocsCollectionInlineProjection.make(
            outcome.item, viewID: link.viewID, savedRecord: row.id
        ) else {
            saved(row.id, "Saved. Reopen this Collection to refresh the view.", nil)
            return
        }
        if projection.filteredOut {
            saved(row.id, "Saved. This view’s filters hide the record.", nil)
        } else if case .record = route.action, let origin {
            if let destination = origin.destination(for: row.id, in: projection) {
                saved(row.id, nil, destination)
            } else {
                saved(row.id, "Saved outside the visible rows. Check search and hidden groups.", nil)
            }
        } else {
            saved(row.id, nil, nil)
        }
    }
}
