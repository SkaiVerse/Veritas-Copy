import SwiftUI
import UIKit
import PencilKit
import AVFAudio
import Combine
import UniformTypeIdentifiers
import DocumentModel

/// Apple Notes + Notion-inspired pure rich-text document editor (`CanvasLayoutMode.textDocument`).
/// Features: live Title heading synced to note name, RTF persistence, typing + gesture Undo/Redo,
/// crisp cursor placement on empty/existing lines, `/` Slash Command menu, Heading 1-4 right-edge tick minimap & outline,
/// clickable Links, Word/Notion-style movable & text-wrapping Photos and Tables, Document (.rtf / .md / .pdf) export, and Calculator.
private enum TextDocSearchCommand: Equatable {
    case replaceBody(Int, NSRange?, String)
    case replaceAllBody(String)
}

/// A single match inside the rich-text body, with its flowing Y for document-order sorting.
private struct TextDocBodyMatch: Equatable {
    let range: NSRange
    let y: CGFloat
}

/// A unified Find & Replace match across the rich-text body **and** interactive table cells.
private struct TextDocSearchMatch: Equatable {
    enum Kind: Equatable { case body, tableCell }
    let kind: Kind
    let y: CGFloat
    /// Index into the body match list (only meaningful for `.body`).
    let bodyIndex: Int
    let bodyRange: NSRange?
    let tableID: UUID?
    let row: Int
    let col: Int
    /// Range of the match within the owning table cell's text (only for `.tableCell`).
    let cellRange: NSRange?
}

/// The table cell currently highlighted as the active Find & Replace match.
private struct TextDocSearchCellHighlight: Hashable {
    let tableID: UUID
    let row: Int
    let col: Int
}

/// Request to convert a screen Y into a text character index (used when a floating object is switched
/// to follow-text mode so it keeps its on-screen position).
private struct TextDocAnchorRequest: Equatable {
    let objectID: UUID
    let y: CGFloat
}

/// An image, table or Collection positioned below a line in the rich-text view.
struct TextDocAnchoredObject: Equatable {
    let id: UUID
    let charIndex: Int
    let height: CGFloat
    /// Vertical breathing room above and below the object, matching the floating object's text gap.
    let gap: CGFloat
    var sheetStride: CGFloat = 0
    var isPageBreak: Bool = false
    var mediaOwner: UUID? = nil
    var rowLeader: UUID? = nil
    var horizontalFrame: CGRect? = nil

    /// The Pages exclusion starts at the owner line, but the visible cut
    /// sits in the sheet gutter. Use the same rectangle before and after pickup.
    func selectionFrame(top: CGFloat, columnWidth: CGFloat) -> CGRect {
        if let horizontalFrame { return horizontalFrame.offsetBy(dx: 0, dy: top) }
        let y = sheetStride > 0
            ? DocsPageBreakLayout.cutCenter(anchor: top, padding: gap,
                                            sheets: DocsSheetGeometry(width: columnWidth)) - height / 2
            : top
        return CGRect(x: 0, y: y, width: columnWidth, height: height)
    }

    /// Look up each placed object once. Other entries in the layout map
    /// (including content cards and Collections) are presentation only.
    static func applying(_ map: [UUID: CGFloat], to note: VeritasDocument) -> VeritasDocument? {
        guard !map.isEmpty else { return nil }
        var updated = note
        var changed = false
        for (i, image) in note.images.enumerated() where image.isAnchored {
            if let y = map[image.id], y.isFinite, abs(image.rect.y - Double(y)) > 0.5 {
                updated.images[i].rect.y = Double(y)
                changed = true
            }
        }
        for (i, table) in note.tables.enumerated() where table.isAnchored {
            if let y = map[table.id], y.isFinite, abs(table.rect.y - Double(y)) > 0.5 {
                updated.tables[i].rect.y = Double(y)
                changed = true
            }
        }
        return changed ? updated : nil
    }

    static func visible(_ objects: [Self], blockIndex: TextBlockIndex, flow: DocsPageFlow,
                        pendingOffsets: [UUID: Int]?) -> [Self] {
        var positions = [UUID: Int]()
        let owners = Set(objects.compactMap { $0.mediaOwner })
        if objects.contains(where: { $0.charIndex < 0 }) {
            for (i, block) in blockIndex.blocks.enumerated() where block.content != nil || owners.contains(block.id) {
                let range = blockIndex.range(i)
                positions[block.id] = max(range.location, NSMaxRange(range) - 1)
            }
        }
        return objects.compactMap { object -> TextDocAnchoredObject? in
            let offset = object.charIndex < 0 ? positions[object.mediaOwner ?? object.id] : (pendingOffsets?[object.id] ?? object.charIndex)
            guard let offset else { return nil }
            let row = blockIndex.index(at: offset)
            guard !flow.hidden.contains(row), !flow.previews.contains(row) else { return nil }
            guard offset != object.charIndex else { return object }
            return TextDocAnchoredObject(id: object.id, charIndex: offset, height: object.height,
                                         gap: object.gap, sheetStride: object.sheetStride, isPageBreak: object.isPageBreak,
                                         mediaOwner: object.mediaOwner, rowLeader: object.rowLeader,
                                         horizontalFrame: object.horizontalFrame)
        }
    }

    static func resolve(_ objects: [Self], width: CGFloat, sheets: DocsSheetGeometry? = nil,
                        reserveBreak: (Int, CGFloat) -> Void = { _, _ in },
                        lineBottom: (Int) -> CGFloat,
                        lineTop: (Int) -> CGFloat? = { _ in nil },
                        coalescesWithPreviousBreak: (Self) -> Bool = { _ in false },
                        exclude: (CGRect) -> Void) -> [UUID: CGFloat] {
        var bottom: CGFloat = 0
        var resolved = [UUID: CGFloat]()
        var leaderOffsets = [UUID: Int]()
        var previousBreak: CGFloat?
        for object in objects.sorted(by: { $0.charIndex < $1.charIndex }) {
            if let leader = object.rowLeader, leaderOffsets[leader] == object.charIndex,
               let y = resolved[leader] {
                resolved[object.id] = y
                continue
            }
            leaderOffsets[object.id] = object.charIndex
            if object.sheetStride > 0, object.isPageBreak, let previousBreak,
               coalescesWithPreviousBreak(object) {
                resolved[object.id] = previousBreak
                continue
            }
            // Intervening media owns its own exclusion even on the same text line.
            previousBreak = nil
            let top = max(bottom, lineBottom(object.charIndex))
            let gap = max(0, object.gap)
            var height = max(0, object.height) + 2 * gap
            if object.sheetStride > 0 {
                // Snap to the next sheet's top margin without skipping over an empty sheet.
                height = DocsPageBreakLayout.resolvedHeight(top: top, baseHeight: height,
                                                            sheetStride: object.sheetStride,
                                                            lineTop: lineTop(object.charIndex))
            }
            let start = object.sheetStride > 0 ? top : sheets?.start(top, height: height) ?? top
            if let sheets, object.sheetStride == 0 { height = min(height, sheets.content) }
            let rect = CGRect(x: 0, y: top, width: width, height: start - top + height)
            let y = start + gap
            resolved[object.id] = y
            if object.isPageBreak {
                if object.sheetStride > 0 { previousBreak = y }
                reserveBreak(object.charIndex, rect.maxY)
            }
            exclude(rect)
            bottom = rect.maxY
        }
        return resolved
    }
}

/// R6: Pure sheet-snapping geometry for explicit `.pageBreak` blocks in Pages (print layout) mode.
/// Prevents phantom blank sheets when a break lands near or exactly at a sheet boundary.
enum DocsPageBreakLayout {
    static let sheetGap: CGFloat = 18
    static let cutHeight: CGFloat = 72

    /// A glyph can end above the bottom of its padded line. Starting an exclusion
    /// inside the same line makes TextKit push that line past its own object.
    static func anchorBottom(ink: CGRect, fragment: CGRect, inset: CGFloat) -> CGFloat {
        let glyphEnd = ink.isNull || !ink.maxY.isFinite ? 0 : ink.maxY
        let lineEnd = fragment.isNull || !fragment.maxY.isFinite ? 0 : fragment.maxY
        // The next proposed line can start at a fractional point. Rounding up
        // leaves its origin outside the exclusion, letting text enter the gap.
        return max(0, max(glyphEnd, lineEnd) + inset)
    }

    // Anchored objects report the exclusion top plus its padding. A Pages
    // gutter is one top margin and half the gap above the next text origin.
    static func cutCenter(anchor: CGFloat, padding: CGFloat, sheets: DocsSheetGeometry?) -> CGFloat {
        guard let sheets else { return anchor + cutHeight / 2 }
        let top = max(0, anchor - padding)
        let page = floor(top / sheets.stride)
        let atOrigin = page >= 1 && top - page * sheets.stride <= 1
        let next = (atOrigin ? page : page + 1) * sheets.stride
        return next - sheets.margin - sheetGap / 2
    }
    static let duration: TimeInterval = 0.24

    static func landing(_ id: UUID, in blocks: [TextBlock]) -> UUID? {
        guard let row = blocks.firstIndex(where: { $0.id == id }), blocks[row].content == .pageBreak,
              blocks.indices.contains(row + 1), blocks[row + 1].content == nil else { return nil }
        return blocks[row + 1].id
    }

    static func sheetStride(columnWidth: CGFloat) -> CGFloat {
        guard columnWidth.isFinite, columnWidth > 0 else { return 0 }
        return columnWidth * TextDocPageMetrics.pageHeight / TextDocPageMetrics.textWidth + sheetGap
    }

    static func resolvedHeight(top: CGFloat, baseHeight: CGFloat, sheetStride: CGFloat,
                               lineTop: CGFloat? = nil) -> CGFloat {
        guard sheetStride.isFinite, sheetStride > 0, top.isFinite else { return max(0, baseHeight) }
        let clampedTop = max(0, top)
        let probe = lineTop.flatMap { $0.isFinite ? max(0, $0) : nil } ?? clampedTop
        let currentSheet = floor(probe / sheetStride)
        let sheetStart = currentSheet * sheetStride
        // Coalesce breaks already sitting at a fresh sheet origin (within 1 pt) to avoid a phantom blank sheet.
        if probe - sheetStart <= 1.0 && currentSheet >= 1 {
            return max(0, baseHeight)
        }
        let nextSheetTop = (currentSheet + 1) * sheetStride
        return max(0, nextSheetTop - clampedTop)
    }

    static func isAdjacentEmptyBreak(_ object: TextDocAnchoredObject, in index: TextBlockIndex,
                                     text: NSString) -> Bool {
        guard object.isPageBreak, object.sheetStride > 0, index.length == text.length,
              object.charIndex >= 0, object.charIndex <= index.length else { return false }
        let current = index.index(at: object.charIndex)
        guard current > 0, index.blocks.indices.contains(current),
              index.blocks[current].id == object.id,
              index.blocks[current].depth == index.blocks[current - 1].depth,
              index.blocks[current].content == .pageBreak,
              index.blocks[current - 1].content == .pageBreak else { return false }
        return isEmptyBreakRange(index.range(current), text: text) &&
            isEmptyBreakRange(index.range(current - 1), text: text)
    }

    private static func isEmptyBreakRange(_ range: NSRange, text: NSString) -> Bool {
        guard range.location >= 0, NSMaxRange(range) <= text.length else { return false }
        for i in range.location..<NSMaxRange(range) {
            let unit = text.character(at: i)
            if unit != 10 && unit != 13 && unit != 0x2029 { return false }
        }
        return true
    }
}

/// Presentation modes for the rich-text document editor, mirroring the
/// Pageless ↔ Pages (print layout) ↔ Reading choices in Word / Google Docs.
/// Presentation-only: nothing here is persisted on the document or in `.veritasbackup`.
enum TextDocViewMode: String, CaseIterable, Identifiable {
    case pageless
    case pages
    case reading

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pageless: return "Pageless"
        case .pages: return "Pages"
        case .reading: return "Reading"
        }
    }

    var symbol: String {
        switch self {
        case .pageless: return "scroll"
        case .pages: return "doc.text"
        case .reading: return "book"
        }
    }

    /// Reading hides the caret, keyboard and formatting bars but keeps text selection.
    var isReadOnly: Bool { self == .reading }

    func showsFocus(_ requested: Bool) -> Bool { requested && !isReadOnly }

    static var persisted: TextDocViewMode {
        guard let raw = UserDefaults.standard.string(forKey: "veritas.textDocViewMode"),
              let mode = TextDocViewMode(rawValue: raw) else { return .pageless }
        return mode
    }

    func persist() {
        UserDefaults.standard.set(rawValue, forKey: "veritas.textDocViewMode")
    }
}

/// App-global zoom for the text-document stage (persisted like the split ratio).
private enum TextDocZoom {
    static let minZoom: CGFloat = 0.5
    static let maxZoom: CGFloat = 2.0
    static let step: CGFloat = 0.1
    static let actualSize: CGFloat = 1.0

    static func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoom), maxZoom)
    }

    static var persisted: CGFloat {
        let saved = UserDefaults.standard.double(forKey: "veritas.textDocZoom")
        guard saved > 0 else { return actualSize }
        return clamped(CGFloat(saved))
    }

    static func persist(_ value: CGFloat) {
        UserDefaults.standard.set(Double(clamped(value)), forKey: "veritas.textDocZoom")
    }
}

/// All coordinates are in the unscaled editor, relative to the first top margin.
struct DocsSheetGeometry: Equatable {
    let stride: CGFloat
    let margin: CGFloat
    let content: CGFloat

    init(width: CGFloat) {
        stride = max(1, DocsPageBreakLayout.sheetStride(columnWidth: width))
        margin = width * 72 / TextDocPageMetrics.textWidth
        content = max(1, stride - DocsPageBreakLayout.sheetGap - 2 * margin)
    }

    /// Print coordinates keep the chosen paper size. Editor coordinates
    /// include a gutter, but both fit content against the same usable height.
    init(printHeight: CGFloat, margin: CGFloat) {
        self.margin = margin
        stride = max(1, printHeight)
        content = max(1, stride - 2 * margin)
    }

    func requiresNextPage(offset: CGFloat, height: CGFloat) -> Bool {
        // An oversized item starts on a fresh page and is split or scrolled
        // by its renderer. Never advance an already fresh page again.
        offset + min(content, max(0, height)) > content
    }

    func start(_ y: CGFloat, height: CGFloat) -> CGFloat {
        let origin = floor(max(0, y) / stride) * stride
        return requiresNextPage(offset: y - origin, height: height) ? origin + stride : y
    }

    func accepts(_ y: CGFloat) -> Bool {
        y >= 0 && y.truncatingRemainder(dividingBy: stride) < content
    }

    func count(_ extent: CGFloat) -> Int {
        max(1, Int(ceil(max(0, extent) / stride)))
    }

    func bodyHeight(_ extent: CGFloat) -> CGFloat {
        CGFloat(count(extent)) * stride - DocsPageBreakLayout.sheetGap - margin
    }
}

/// Ask TextKit for a real line at its new origin, including any object exclusions there.
final class DocsSheetContainer: NSTextContainer {
    // TextKit can accept a proposed line exactly on the edge of a full-width
    // exclusion. Keep the minimum Y keyed to the break's UTF-16 anchor so the
    // break's own line and every preceding line retain their original position.
    private var breaks: [(anchor: Int, bottom: CGFloat)] = []

    private func invalidateFollowingLine(after anchor: Int) {
        guard let manager = layoutManager, let length = manager.textStorage?.length,
              anchor >= 0, anchor < length - 1 else { return }
        // The earlier layout pass already measured the unbroken text. Invalidate
        // the first affected character and let TextKit propagate the new origin.
        manager.invalidateLayout(forCharacterRange: NSRange(location: anchor + 1, length: 1),
                                 actualCharacterRange: nil)
    }

    func resetBreaks() {
        guard let first = breaks.first else { return }
        breaks.removeAll(keepingCapacity: true)
        invalidateFollowingLine(after: first.anchor)
    }

    // Called in document order, before the corresponding exclusion invalidates layout.
    func reserveBreak(after anchor: Int, through bottom: CGFloat) {
        guard anchor >= 0, bottom.isFinite, bottom > 0 else { return }
        breaks.append((anchor, bottom))
        invalidateFollowingLine(after: anchor)
    }

    private func precedingBreakBottom(at index: Int) -> CGFloat? {
        var lower = 0, upper = breaks.count
        while lower < upper {
            let mid = lower + (upper - lower) / 2
            if breaks[mid].anchor < index { lower = mid + 1 } else { upper = mid }
        }
        return lower == 0 ? nil : breaks[lower - 1].bottom
    }

    var sheets: DocsSheetGeometry?
    override var isSimpleRectangularTextContainer: Bool {
        sheets == nil && breaks.isEmpty && super.isSimpleRectangularTextContainer
    }
    var insetTop: CGFloat = 0

    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int,
                                   writingDirection baseWritingDirection: NSWritingDirection,
                                   remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        var proposal = proposedRect
        if !breaks.isEmpty, let bottom = precedingBreakBottom(at: characterIndex), proposal.minY < bottom {
            proposal.origin.y = bottom
        }
        if let sheets, proposal.height > 0, proposal.minY.isFinite {
            proposal.origin.y = sheets.start(proposal.minY + insetTop, height: proposal.height) - insetTop
        }
        return super.lineFragmentRect(forProposedRect: proposal, at: characterIndex,
                                      writingDirection: baseWritingDirection, remaining: remainingRect)
    }
}

private struct DocsSheetWindow: ViewModifier {
    let height: CGFloat
    let limit: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if height > limit {
            ScrollView(.vertical) { content }.frame(height: limit)
        } else { content }
    }
}

enum TextDocPageMetrics {
    static let pageWidth: CGFloat = 612
    static let pageHeight: CGFloat = 792
    static let sideMargin: CGFloat = 54
    static var textWidth: CGFloat { pageWidth - sideMargin * 2 }
}

/// Keep bulky, infrequently presented editor values off the main stack.
/// Each assignment replaces the whole value so SwiftUI observes the same
/// state changes as an optional @State, including mutations via a Binding.
@propertyWrapper
struct DocsPresentationState<Value>: DynamicProperty {
    private final class Stored {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    @State private var stored: Stored? = nil

    init() {}

    var wrappedValue: Value? {
        get { stored?.value }
        nonmutating set { stored = newValue.map { Stored($0) } }
    }

    var projectedValue: Binding<Value?> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

public struct TextDocumentEditorView: View {
    @Binding public var document: VeritasDocument
    @Binding public var settings: VeritasSettings
    public let store: VeritasLibraryStore
    public let ocrIndexer: VisionOCRIndexer?
    @Environment(\.recordDepth) private var recordDepth
    private var recordSession: DocsRecordSession?
    private var recordProperties: (() -> AnyView)?
    private var recordHeader: ((AnyView) -> AnyView)?
    private var chooseRecordCover: (() -> Void)?

    func recordEditor(_ session: DocsRecordSession, properties: @escaping () -> AnyView,
                      cover: @escaping () -> Void, header: ((AnyView) -> AnyView)? = nil) -> Self {
        var copy = self
        copy.recordSession = session
        copy.recordHeader = header
        copy.recordProperties = properties
        copy.chooseRecordCover = cover
        copy._docViewMode = State(initialValue: .pageless)
        return copy
    }

    @ObservedObject public var audioManager: AudioSyncManager
    public let palette: VeritasThemePalette
    public let assetDirectory: URL
    public let hasNoteSwitcherTarget: Bool
    public let onBack: () -> Void
    public let onToggleSwitcher: () -> Void
    public let onSaveDocument: (VeritasDocument) -> Void
    public let onOpenSettings: () -> Void
    public let onOpenTemplates: () -> Void
    public let onOpenAudioSheet: () -> Void
    public let onInsertPhotoLibrary: () -> Void
    public let onInsertImageFile: () -> Void
    public let onScanDocument: (() -> Void)?
    public let onExportPDF: () -> Void
    public let onExportVeritas: () -> Void
    public let isSplitSecondary: Bool
    public let onSwapSplit: (() -> Void)?
    public let onCloseSplit: (() -> Void)?
    public let commandBus: SplitPaneCommandBus?
    private let openBoard: ((UUID, TextBlockAddress) -> Void)?
    private let publishBoard: ((VeritasDocument) -> Void)?
    private let openDaily: ((VeritasDocument, Bool) throws -> Void)?
    @State private var showDailyNotes = false
    @State private var selectedDailyDay: TextNoteDay?
    @DocsPresentationState private var calculatorInsertion: DocsInsertion?
    @State private var showQuickTaskComposer = false
    @DocsPresentationState private var moveToDailyTarget: TextBlockSnapshot?
    @State private var showBlockBacklinks = false
    @State private var findLinks: DocsFindState?
    @State private var quickSeed = ""
    @State private var focusRequested = false
    @State private var showFocusBanner = false
    private var writingFocus: Bool { docViewMode.showsFocus(focusRequested) }
    @AppStorage(DocsSavedStyles.key) private var localStyles = Data()

    private func setPageLayout(_ id: UUID?, page: UUID) {
        guard page == openedPage, !docViewMode.isReadOnly, document.id == textDocSessionID,
              var styles = DocsSavedStyles.read(localStyles) else { return }
        styles.set(id, document: document.id, page: page)
        do { localStyles = try JSONEncoder().encode(styles) }
        catch { showToast("Could not save this page layout.") }
    }

    @ViewBuilder private var childLayoutMenu: some View {
        if let page = openedPage, !docViewMode.isReadOnly,
           let styles = DocsSavedStyles.read(localStyles), !styles.items.isEmpty {
            Menu("Page Width & Backdrop") {
                let current = styles.selected(document: document.id, path: [page])
                Button("Inherit Parent", systemImage: current == nil ? "checkmark" : "arrow.turn.up.left") {
                    setPageLayout(nil, page: page)
                }
                ForEach(styles.items) { item in
                    Button(item.name, systemImage: item.id == current?.id ? "checkmark" : "paintpalette") {
                        setPageLayout(item.id, page: page)
                    }
                }
            }
        }
    }

    /// Live visual preview style when the modern Docs Bento Dock is open; never mutates document until Apply.
    @Environment(\.docsInheritedInk) private var inheritedRecordInk
    private var activePageStyle: TextPageStyle? {
        let local = resolvedPageStyle
        guard !classicToolbars, recordSession != nil, pageDraft == nil, local?.textColorHex == nil,
              let inheritedRecordInk, let color = DocsPageLayout.uiColor(hex: inheritedRecordInk),
              DocsFormat.contrast(color, DocsPageLayout.effectivePaperUIColor(paper: activePaperColor, style: local)) >= 4.5
        else { return local }
        var style = local ?? TextPageStyle()
        style.textColorHex = inheritedRecordInk
        return style
    }

    private var resolvedPageStyle: TextPageStyle? {
        guard !classicToolbars else { return document.textPageStyle }
        if let draft = pageDraft { return draft.style }
        guard openedPage != nil, !localStyles.isEmpty,
              let item = DocsSavedStyles.read(localStyles)?.selected(document: document.id, path: route.path)
        else { return document.textPageStyle }
        // The same TextKit store backs every page. Never recolor or restyle
        // hidden siblings when navigating through a local layout preference.
        return item.layout(over: document.textPageStyle)
    }
    private var activePaperColor: PaperThemeColor {
        (!classicToolbars ? pageDraft?.paper : nil) ?? document.paperColor
    }
    private var activeBackdropImage: UIImage? {
        !classicToolbars ? pageDraft?.backdropPhoto : nil
    }
    private var activeCoverImage: UIImage? {
        !classicToolbars ? pageDraft?.coverPhoto : nil
    }
    private let textSummaries: [NoteCardSummary]
    @DocsPresentationState private var advancedTarget: AdvancedTextRequest?
    @DocsPresentationState private var taskTarget: TextBlockSnapshot?
    @DocsPresentationState private var templateTarget: TextBlockSnapshot?
    @Binding private var blockJump: TextBlockJump?
    var insertionObserver: DocsInsertionObserver?
    private let onOrganizeBlocks: () -> Void
    private let openBlock: ((TextBlockAddress) -> Void)?
    @DocsPresentationState private var blockBrowser: TextBlockSnapshot?
    @DocsPresentationState private var directLayout: DocsDirectLayout?
    @State private var directSelection = Set<UUID>()
    @State private var directLift = false
    @State private var collectionPull = DocsCollectionPull()
    @Environment(\.accessibilityReduceMotion) private var reduceSelectionMotion
    @DocsPresentationState private var blockSession: DocsBlockSession?
    @State private var editWarning: DocsEditWarning?
    @State private var foldedBlocks: Set<UUID> = []
    @State private var route = DocsPageRoute()
    @State private var pageRows = [DocsPageRow]()
    @State private var parentNames = [UUID: String]()
    @State private var hiddenObjects = Set<UUID>()
    @State private var sectionGuides = [DocsSectionGuide]()
    @State private var cellPages: DocsCellPages?
    @State private var cellOrigins = [UUID: DocsCellOrigin]()
    @State private var gridPositions = DocsGridPositions()
    @State private var parentPositions = [UUID: DocsPagePosition]()
    @DocsPresentationState private var cardRequest: DocsCardRequest?
    @State private var pageReturn: DocsPagePosition?
    @State private var pageAdvance: UUID?
    @State private var openingGap: CGFloat = 1
    @State private var enteringBreak: UUID?
    @State private var breakMotionKey = UUID()
    @State private var pageLanding: UUID?
    @State private var editingPageJump: UUID?
    private var projectsPages: Bool { !classicToolbars }
    private var openedPage: UUID? { projectsPages ? route.current : nil }
    @State private var bodyFocused = false
    @State private var blockScrollY: CGFloat = 0
    @State private var blockScrollToken = UUID()
    @State private var gapJump: UUID?
    public var onOpenDeepLink: ((VeritasDeepLinkSource) -> Void)? = nil
    public var onSendLinkedExcerptToOtherPane: ((VeritasEditorClipboard.LinkedExcerptPayload) -> Void)? = nil

    @State private var showCalculator = false
    @State private var showSearchBar = false
    @State private var findOptions = DocsFindOptions()
    @State private var searchQuery = ""
    @State private var replaceQuery = ""
    @State private var searchMatchCount = 0
    @State private var tablePatternProblem: String?
    @State private var activeSearchMatch = 0
    @State private var searchActiveY: CGFloat = 0
    @State private var bodySearchMatches: [TextDocBodyMatch] = []
    @State private var activeBodyMatchIndex: Int = -1
    @State private var activeSearchCell: TextDocSearchCellHighlight?
    @State private var searchMatchedCells: [TextDocSearchCellHighlight] = []
    @State private var pendingSearchCommand: TextDocSearchCommand?
    @State private var searchCommandNonce: Int = 0
    @State private var activeCaretLocation: Int = 0
    @State private var mediaHeights = [UUID: CGFloat]()
    @DocsPresentationState private var replacementPhoto: VeritasImageObject?
    @State private var captionHeights = [UUID: CGFloat]()
    @State private var anchoredYById: [UUID: CGFloat] = [:]
    @State private var anchorResolutionRequests: [TextDocAnchorRequest] = []
    @State private var resolvedAnchorIndices: [UUID: Int] = [:]
    @State private var docUndoStack: [VeritasDocument] = []
    @State private var docRedoStack: [VeritasDocument] = []
    @State private var docUndoTimeline: [TextDocUndoSource] = []
    @State private var docRedoTimeline: [TextDocUndoSource] = []
    @State private var canTextUndo = false
    @State private var canTextRedo = false
    @State private var externalDocumentUndoNonce: Int = 0
    @State private var textFlushBox = TextDocCoordinatorFlushBox()
    @State private var textCommandNonce: Int = 0
    @State private var commandRevision: Int = 0
    @State private var commandOwner: UUID?
    @State private var insertionJumpID: UUID?
    @State private var blockMenuTarget: (id: UUID, blank: Bool)?
    @State private var textDocSessionID: UUID? = nil
    @State private var pendingTextCommand: TextDocFormatCommand?
    @State private var activeStyleSnapshot = TextDocStyleSnapshot()
    @AppStorage("veritas.docs.classicToolbars") private var prefersClassicToolbars = false
    private var classicToolbars: Bool { recordSession == nil && prefersClassicToolbars }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @DocsPresentationState private var pageDraft: DocsPageDraft?
    @State private var docsKeyboardInset: CGFloat = 0
    @State private var floatingKeyboard: CGRect?
    @Namespace private var docsPaneSpace
    @State private var showDocsFormatting = false
    @DocsPresentationState private var styleTarget: DocsInsertion?
    @State private var copiedFormat: DocsFormat?
    @DocsPresentationState private var inlineRequest: DocsInlineRequest?
    @State private var showFontPicker = false
    // View mode / zoom / outline. Presentation-only and persisted app-globally (UserDefaults),
    // never written onto the document, so `.veritas` notes and backups are unaffected.
    @State private var docViewMode: TextDocViewMode = TextDocViewMode.persisted
    @State private var lastEditingViewMode: TextDocViewMode = {
        let stored = TextDocViewMode.persisted
        return stored == .reading ? .pageless : stored
    }()
    @State private var docZoom: CGFloat = TextDocZoom.persisted
    @State private var showOutlinePanel = false
    private var railBridge: DocsSplitBridge?
    @State private var railMode: DocsRailMode = .folders
    @State private var railMemory = DocsRailMemory()
    @State private var railNotes: [NoteCardSummary] = []
    @Environment(\.docsFolderSource) private var folderSource
    @Environment(\.docsFolderPublisher) private var folderPublisher
    @State private var railFolders = DocsFolders(DocsFolderSource(), notes: [])
    @State private var folderState = DocsFolderState()
    @State private var folderSheet: DocsFolderSheet?
    @State private var quickReturn: (selection: NSRange, keyboard: Bool)?
    @State private var quickView: DocsQuickView?
    @State private var emojiEdit: DocsEmojiMenu?
    @State private var mentionEdit: DocsMentionQuery?
    @State private var tagEdit: DocsTagEdit?
    @State private var swapTag: DocsTagEdit?
    @State private var swapName = ""
    @State private var tagNames = Set<String>()
    @State private var loadedTagNames = false
    @State private var restoredTab: UUID?
    @State private var inspectorHistory: [DocsInspectorReturn] = []
    @State private var restoredFind: DocsFindState?
    @State private var folderOrigin: DocsNavigationOrigin?
    @State private var folderOperation = UUID()
    @AppStorage("veritas.docs.navigation.preferences.v1") private var folderPreferenceData: Data?
    @AppStorage("veritas.docs.navigation.showStarred") private var showRailFavorites = true
    @State private var inspectorTab: DocsInspectorTab = .contents
    @State private var showPageInfo = false
    @State private var showDocsImageStyleID: UUID?
    @DocsPresentationState private var viewerImageTarget: VeritasImageObject?
    @DocsPresentationState private var viewerFollowup: DocsPhotoFollowup?
    @DocsPresentationState private var markupImageTarget: VeritasImageObject?
    @DocsPresentationState private var captionImageTarget: VeritasImageObject?
    @State private var captionDraft = ""
    @State private var fileTicket: DocsMediaTicket?
    @State private var presentedFile: DocsFilePresentation?
    @DocsPresentationState private var quickLookTarget: DocsFileAttachment?
    @DocsPresentationState private var renameFileTarget: DocsFileAttachment?
    @State private var renameFileDraft = ""
    @State private var fileAvailabilityRetryNonce = 0
    @State private var fileLayouts = [UUID: DocsFileLayout]()
    @State private var audioSnapshotBeforeQuickLook: DocsPreviewAudio?
    @State private var linkReloads: [UUID: (ticket: DocsMediaTicket, card: DocsRichLinkCard, task: Task<Void, Never>)] = [:]
    @DocsPresentationState private var exportSource: DocsExportSource?
    @State private var sketchTicket: DocsMediaTicket?
    @DocsPresentationState private var editingSketch: DocsSketchObject?
    @State private var fontSearchQuery = ""
    @State private var customQuickColors: [ColorRGBA]? = Self.loadPersistedQuickColors()
    @State private var editingQuickSwatchIndex: Int?
    @State private var swatchDraftColor: Color = .blue
    @DocsPresentationState private var collectionRequest: CollectionPlacementRequest?
    @State private var insertionReveal: DocsInsertionReveal?
    @State private var failedInstallation: UUID?
    @State private var retryInstallation = 0
    @DocsPresentationState private var markdownPicker: DocsInsertion?
    @DocsPresentationState private var pickedMarkdown: DocsMarkdownRequest?
    @DocsPresentationState private var readingMarkdown: DocsMarkdownRequest?
    @DocsPresentationState private var pendingMarkdownReview: DocsMarkdownReview?
    @DocsPresentationState private var stagedMarkdownImport: DocsMarkdownReview?
    @State private var collectionHistory: CollectionEditingSession?
    @DocsPresentationState private var recordDestination: DocsRecordDestination?
    @State private var lastRecord: (placement: UUID, record: UUID, origin: DocsRecordOrigin?, message: String?)?
    @State private var recordReturn: DocsRecordReturn?
    @State private var selectedTableID: UUID?
    @DocsPresentationState private var formulaDraft: TableFormulaDraft?
    @State private var docsFormula: DocsFormulaSession?
    @DocsPresentationState private var cellSlashSession: DocsCellSlashSession?
    @DocsPresentationState private var cellTitleRequest: DocsCellTitleRequest?
    @State private var formulaResults: [UUID: TableCalculation] = [:]
    @State private var cellUndoGroup = 0
    @State private var editingTableCell: VeritasTableCellSelection?
    @State private var selectedTableRange: VeritasTableCellRange?
    @State private var isMultiSelectCellMode = false
    @State private var textDocRangeAnchorCell: (row: Int, col: Int)?
    @GestureState private var classicRangeDrag = false
    @State private var gridDragActive = false
    @State private var isPickingRange = false
    private var isTextDocRangeDragActive: Bool { classicRangeDrag || gridDragActive }
    @GestureState private var tableTransformActive = false
    @DocsPresentationState private var tablePreview: TableTransformDraft?
    @State private var tableStartFrame: CGRect?
    @State private var showMultiCellFillPopover = false
    @State private var selectedImageID: UUID?
    @State private var toastMessage: String?
    @State private var toastAtTop = false
    @State private var toastID = UUID()
    private struct TaskCompletionNotice: Equatable {
        let id = UUID()
        let noteID: UUID
        let timelineDepth: Int
        let plainText: String
        let title: String
    }
    @State private var taskCompletionNotice: TaskCompletionNotice?
    @State private var measuredTextHeight: CGFloat = 480
    @State private var documentAreaWidth: CGFloat = 700
    @State private var activeScrollY: CGFloat = 0

    // Notion-style Heading Navigation & Slash Command Menu
    @State private var detectedHeadings: [TextDocHeadingItem] = []
    @State private var showHeadingOutlineCard = false
    @State private var slashMenuState: TextDocSlashState?
    @State private var insertNavigation = DocsInsertNavigation()
    @State private var menuCaret: CGRect = .zero
    @DocsPresentationState private var insertMenu: DocsInsertion?
    @State private var insertQuery = ""
    @State private var insertExpanded = false
    @DocsPresentationState private var insertRequest: DocsInsertRequest?
    @DocsPresentationState private var pendingMediaRequest: DocsInsertRequest?
    @State private var presentedInsertionID: UUID?
    @State private var showingInsertPicker = false
    @DocsPresentationState private var insertLinkTarget: DocsInsertion?
    @State private var collectionMeasuredHeights: [UUID: CGFloat] = [:]
    @State private var activeCursorY: CGFloat = 120
    @State private var activeRowRect: CGRect = .zero

    // Add Link & Document Export
    @State private var showAddLinkSheet = false
    @State private var linkTitleInput = ""
    @State private var linkURLInput = ""
    @State private var selectedTextForLink = ""
    @State private var linkClearSelectionForSlash = false
    @State private var linkEditingExisting = false
    @State private var activeTappedLinkURL: URL?
    @State private var activeTappedLinkCharIndex: Int?
    @State private var exportedDocShareURL: URL?
    @State private var exportProgressMessage: String? = nil
    @State private var activeExportTask: Task<Void, Never>? = nil
    @State private var mergeTicket: UUID?
    @State private var transferTicket: UUID?

    // Drag tracking for free-moving images & tables inside document space
    @DocsPresentationState private var imagePreview: DocsImageDraft?
    @GestureState private var imageTransformActive = false

    @FocusState private var isTitleFocused: Bool
    @StateObject private var titleEmoji = DocsTitleEmojiSession()

    private var isPaperDark: Bool {
        if !classicToolbars, let customPaper = activePageStyle?.documentColorHex.flatMap({ DocsPageLayout.uiColor(hex: $0) }) {
            return DocsPageLayout.isDarkColor(customPaper)
        }
        return activePaperColor.isDarkPaper
    }

    private var paperBackgroundColor: Color {
        if !classicToolbars, let customPaper = activePageStyle?.documentColorHex.flatMap({ DocsPageLayout.color(hex: $0) }) {
            return customPaper
        }
        return Color(rgba: activePaperColor.lightColor)
    }

    private var paperForegroundColor: Color {
        if !classicToolbars, let customText = activePageStyle?.textColorHex.flatMap({ DocsPageLayout.color(hex: $0) }) {
            return customText
        }
        return isPaperDark ? Color(white: 0.94) : Color(red: 0.10, green: 0.11, blue: 0.14)
    }

    private var collectionPalette: VeritasThemePalette {
        let base = palette.isDark == isPaperDark ? palette :
            VeritasThemePalette.palette(for: isPaperDark ? .coreDark : .coreLight)
        guard !classicToolbars else { return palette }
        return base.documentInk(paperForegroundColor, paper: paperBackgroundColor)
    }

    private var paperSecondaryText: Color {
        if !classicToolbars, activePageStyle?.textColorHex != nil { return paperForegroundColor.opacity(0.72) }
        return isPaperDark ? Color(white: 0.62) : Color(white: 0.45)
    }

    private var writingAreaWidth: CGFloat {
        documentAreaWidth - railInset(documentAreaWidth)
    }

    /// Document-space width of the text column. Stays in unzoomed units so every element
    /// clamp, placeholder and anchor computation below is unaffected by the View menu zoom.
    private var effectiveColumnWidth: CGFloat {
        switch docViewMode {
        case .pageless:
            return DocsPageLayout.columnWidth(pane: writingAreaWidth, wide: activePageStyle?.wide == true)
        case .pages:
            // Print layout: the text block is ~82% of the page width (54 pt side margins on a
            // 612 pt page), so size the column to keep the whole page sheet inside the pane.
            let maxText = (writingAreaWidth - 8) * (TextDocPageMetrics.textWidth / TextDocPageMetrics.pageWidth)
            return max(240, min(660, maxText))
        case .reading:
            return max(280, min(880, writingAreaWidth - 56))
        }
    }

    /// Horizontal padding around the scroll content (Pages needs less room for the page sheet).
    private var scrollContentPadding: CGFloat {
        docViewMode == .pages ? 4 : (docViewMode == .pageless ? (writingAreaWidth < 560 ? 16 : 32) : 28)
    }

    /// Ratio of the stage's on-screen footprint to its text column, including the page sheet
    /// margins in Pages mode.
    private var stageFootprintRatio: CGFloat {
        docViewMode == .pages ? (TextDocPageMetrics.pageWidth / TextDocPageMetrics.textWidth) : 1.0
    }

    /// Word-style top margin *inside* the page sheet in Pages mode (proportional to a 1" margin
    /// on US Letter), so the first line never sits flush against the paper edge.
    private var sheets: DocsSheetGeometry? {
        docViewMode == .pages ? DocsSheetGeometry(width: effectiveColumnWidth) : nil
    }

    private var pagesTopMargin: CGFloat { sheets?.margin ?? 0 }

    @State private var measuredCoverHeader: CGFloat = 0
    private var showsCover: Bool { activePageStyle?.coverFilename != nil || activeCoverImage != nil }
    private var embedsSheetHeader: Bool {
        sheets != nil && !classicToolbars && openedPage == nil && recordProperties == nil &&
            (showsCover || activePageStyle?.showTitle != false)
    }
    private var firstSheetHeader: CGFloat {
        guard embedsSheetHeader, let sheets else { return 0 }
        let estimate = DocsSheetHeader.estimate(columnWidth: effectiveColumnWidth, hasCover: showsCover,
                                                hasTitle: activePageStyle?.showTitle != false)
        return min(sheets.content * 0.8, measuredCoverHeader > 0 ? measuredCoverHeader : estimate)
    }

    private func sheetLimit(_ gap: CGFloat, anchored: Bool = true) -> CGFloat {
        guard anchored, let sheets else { return .greatestFiniteMagnitude }
        return max(1, sheets.content - 2 * gap)
    }

    /// The largest zoom that still fits the pane. The stage has no horizontal scrolling, so
    /// zooming in past this would clip the page instead of panning it.
    private var maxFittingZoom: CGFloat {
        let available = max(240, writingAreaWidth - 16)
        let base = max(1, effectiveColumnWidth * stageFootprintRatio)
        return min(TextDocZoom.maxZoom, max(TextDocZoom.minZoom, available / base))
    }

    /// The zoom actually applied. `docZoom` is the persisted user preference; zooming **in** is
    /// further clamped to what the pane can show (the stage has no horizontal scrolling), while
    /// zooming **out** is always honoured — so the default 100% view is never silently shrunk.
    private var resolvedZoom: CGFloat {
        let requested = TextDocZoom.clamped(docZoom)
        guard requested > TextDocZoom.actualSize else { return requested }
        return min(requested, max(TextDocZoom.actualSize, maxFittingZoom))
    }

    /// Layout width of the scroll content, including the zoomed stage.
    private func scrollContentWidth(areaWidth: CGFloat) -> CGFloat {
        let zoomed = max(280, (effectiveColumnWidth * stageFootprintRatio) * resolvedZoom)
        return min(zoomed, max(280, areaWidth - scrollContentPadding * 2))
    }

    private func adjustZoom(by delta: CGFloat) {
        let next = TextDocZoom.clamped(resolvedZoom + delta)
        docZoom = next
        TextDocZoom.persist(next)
    }

    private func resetZoom() {
        docZoom = TextDocZoom.actualSize
        TextDocZoom.persist(TextDocZoom.actualSize)
    }

    private func setViewMode(_ mode: TextDocViewMode) {
        if mode.isReadOnly {
            textFlushBox.flush?()
            editingTableCell = nil
            selectedTableID = nil
            selectedTableRange = nil
            closeFormula()
            collectionRequest = nil
            pageDraft = nil
            showDocsFormatting = false
            showCalculator = false
            resetInsert()
            focusRequested = false
        }
        if docViewMode != .reading {
            lastEditingViewMode = docViewMode
        }
        docViewMode = mode
        if recordSession == nil { mode.persist() }
    }

    public init(
        document: Binding<VeritasDocument>,
        settings: Binding<VeritasSettings>,
        store: VeritasLibraryStore,
        ocrIndexer: VisionOCRIndexer?,
        audioManager: AudioSyncManager,
        palette: VeritasThemePalette,
        assetDirectory: URL,
        hasNoteSwitcherTarget: Bool,
        onBack: @escaping () -> Void,
        onToggleSwitcher: @escaping () -> Void,
        onSaveDocument: @escaping (VeritasDocument) -> Void,
        onOpenSettings: @escaping () -> Void,
        onOpenTemplates: @escaping () -> Void,
        onOpenAudioSheet: @escaping () -> Void,
        onInsertPhotoLibrary: @escaping () -> Void,
        onInsertImageFile: @escaping () -> Void,
        onScanDocument: (() -> Void)?,
        onExportPDF: @escaping () -> Void,
        onExportVeritas: @escaping () -> Void,
        isSplitSecondary: Bool = false,
        onSwapSplit: (() -> Void)? = nil,
        onCloseSplit: (() -> Void)? = nil,
        commandBus: SplitPaneCommandBus? = nil,
        openBoard: ((UUID, TextBlockAddress) -> Void)? = nil,
        publishBoard: ((VeritasDocument) -> Void)? = nil,
        openDaily: ((VeritasDocument, Bool) throws -> Void)? = nil,
        textSummaries: [NoteCardSummary] = [],
        blockJump: Binding<TextBlockJump?> = .constant(nil),
        onOrganizeBlocks: @escaping () -> Void = {},
        openBlock: ((TextBlockAddress) -> Void)? = nil,
        onOpenDeepLink: ((VeritasDeepLinkSource) -> Void)? = nil,
        onSendLinkedExcerptToOtherPane: ((VeritasEditorClipboard.LinkedExcerptPayload) -> Void)? = nil
    ) {
        self._document = document
        self._settings = settings
        self.store = store
        self.ocrIndexer = ocrIndexer
        self.audioManager = audioManager
        self.palette = palette
        self.assetDirectory = assetDirectory
        self.hasNoteSwitcherTarget = hasNoteSwitcherTarget
        self.onBack = onBack
        self.onToggleSwitcher = onToggleSwitcher
        self.onSaveDocument = onSaveDocument
        self.onOpenSettings = onOpenSettings
        self.onOpenTemplates = onOpenTemplates
        self.onOpenAudioSheet = onOpenAudioSheet
        self.onInsertPhotoLibrary = onInsertPhotoLibrary
        self.onInsertImageFile = onInsertImageFile
        self.onScanDocument = onScanDocument
        self.onExportPDF = onExportPDF
        self.onExportVeritas = onExportVeritas
        self.isSplitSecondary = isSplitSecondary
        self.onSwapSplit = onSwapSplit
        self.onCloseSplit = onCloseSplit
        self.commandBus = commandBus
        self.openBoard = openBoard
        self.publishBoard = publishBoard
        self.openDaily = openDaily
        self.textSummaries = textSummaries
        self._blockJump = blockJump
        self.onOrganizeBlocks = onOrganizeBlocks
        self.openBlock = openBlock
        self.onOpenDeepLink = onOpenDeepLink
        self.onSendLinkedExcerptToOtherPane = onSendLinkedExcerptToOtherPane
    }

    private var focusBar: some View {
        HStack {
            Button("Exit Focus", systemImage: "arrow.down.right.and.arrow.up.left") { focusRequested = false }
            Spacer()
            Button(DocsStrings.label("Undo"), systemImage: "arrow.uturn.backward", action: performUndo)
                .labelStyle(.iconOnly)
                .disabled(!undoAvailable)
                .frame(width: 44, height: 44)
            Button(DocsStrings.label("Redo"), systemImage: "arrow.uturn.forward", action: performRedo)
                .labelStyle(.iconOnly)
                .disabled(!redoAvailable)
                .frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
        .tint(palette.accentBlue)
    }

    private var modernFocusBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(selectionMotion) { focusRequested = false }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(paperForegroundColor)
                    .frame(width: 36, height: 36)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Exit Focus")
            .help("Exit Focus")

            Spacer()

            HStack(spacing: 2) {
                Button(DocsStrings.label("Undo"), systemImage: "arrow.uturn.backward", action: performUndo)
                    .labelStyle(.iconOnly)
                    .disabled(!undoAvailable)
                    .frame(width: 36, height: 36)
                Button(DocsStrings.label("Redo"), systemImage: "arrow.uturn.forward", action: performRedo)
                    .labelStyle(.iconOnly)
                    .disabled(!redoAvailable)
                    .frame(width: 36, height: 36)
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(paperForegroundColor)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var flowCuts: [(id: UUID, center: CGFloat)] {
        guard sheets == nil else { return [] }
        return (document.textBlocks ?? []).compactMap { block -> (id: UUID, center: CGFloat)? in
            guard block.content == .pageBreak, let y = anchoredYById[block.id] else { return nil }
            return (block.id, previewCenter(.pageBreak, at: y) * resolvedZoom)
        }.sorted { $0.center < $1.center }
    }

    private var hasLiveBackdrop: Bool {
        !classicToolbars && docViewMode == .pageless && DocsPageLayout.hasBackdrop(activePageStyle)
    }

    // PF-30: computed "some View" properties still compose one nested generic type.
    // Keep fixed boundaries between independently changing subtrees and sheet groups.
    // Never key these nodes by selection or revision. TextKit must stay mounted.
    private var editorStage: some View {
        ZStack {
            if hasLiveBackdrop, let style = activePageStyle {
                DocsBackdropView(style: style, paperColor: paperBackgroundColor,
                                 directory: assetDirectory, previewImage: activeBackdropImage)
            } else if docViewMode == .pages || !flowCuts.isEmpty {
                (isPaperDark ? Color(white: 0.075) : Color(white: 0.92)).ignoresSafeArea()
            } else {
                paperBackgroundColor
                    .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                if let recordHeader {
                    recordHeader(AnyView(Group {
                        if !writingFocus, !classicToolbars, openedPage == nil, blockSession == nil, directLayout == nil {
                            LazyTypeErasedNode { recordTools }.disabled(docsFormula != nil)
                        }
                    }))
                }
                if directLayout != nil && !directLift {
                    LazyTypeErasedNode { directHeader }
                } else if blockSession == nil {
                    if writingFocus {
                        if classicToolbars { focusBar } else { modernFocusBar }
                    }
                    else if classicToolbars { LazyTypeErasedNode { topChromeBar }.zIndex(42) }
                    else if recordHeader == nil || openedPage != nil {
                        LazyTypeErasedNode { docsHeader }.disabled(docsFormula != nil).zIndex(42)
                    }
                }

                if blockSession == nil && showSearchBar && !writingFocus && classicToolbars {
                    LazyTypeErasedNode { inNoteSearchStrip }
                }

                if ownsRecording || (!document.audioTracks.isEmpty && (!writingFocus || (audioManager.ownsPlayback(document.id) && audioManager.isPlaying))) {
                    LazyTypeErasedNode { audioSyncBanner }
                }

                if blockSession == nil && classicToolbars && !docViewMode.isReadOnly && !writingFocus {
                    LazyTypeErasedNode { formattingToolbarStrip }
                }

                Divider()
                    .opacity(0.28)

                GeometryReader { areaGeo in
                    ZStack(alignment: .topTrailing) {
                        ScrollViewReader { scrollProxy in
                            ScrollView(.vertical, showsIndicators: true) {
                                VStack(alignment: .leading, spacing: 14) {
                                    if openedPage == nil && !embedsSheetHeader {
                                        Group {
                                            if let recordProperties { recordProperties().foregroundStyle(paperForegroundColor) }
                                            else { titleHeadingSection }
                                        }
                                            .allowsHitTesting(directLayout == nil && docsFormula == nil)
                                            .id("TextDocTopAnchor")
                                    }

                                    LazyTypeErasedNode { documentCanvasStage(scrollProxy: scrollProxy, viewportHeight: areaGeo.size.height) }
                                        .anchorPreference(key: DocsStageBounds.self, value: .bounds) { $0 }

                                    let linkedExcerpts = document.textBoxes.filter { $0.deepLinkSource != nil }
                                    if !linkedExcerpts.isEmpty {
                                        let cardSurface = isPaperDark ? Color(hex: "#192233").opacity(0.95) : Color(hex: "#F4F7FB").opacity(0.97)
                                        let cardBorder = isPaperDark ? Color.white.opacity(0.20) : palette.accentBlue.opacity(0.28)
                                        let cardTextCol = isPaperDark ? Color.white : Color(hex: "#14161A")
                                        VStack(alignment: .leading, spacing: 10) {
                                            Text("Linked Excerpts")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(paperSecondaryText)
                                            ForEach(linkedExcerpts) { box in
                                                if let link = box.deepLinkSource {
                                                    HStack(alignment: .top, spacing: 10) {
                                                        RoundedRectangle(cornerRadius: 2)
                                                            .fill(palette.accentBadgeBackground)
                                                            .frame(width: 3)
                                                        VStack(alignment: .leading, spacing: 6) {
                                                            Text(box.text)
                                                                .font(.system(size: 13.5))
                                                                .foregroundStyle(cardTextCol)
                                                                .textSelection(.enabled)
                                                            HStack(spacing: 8) {
                                                                Button {
                                                                    onOpenDeepLink?(link)
                                                                } label: {
                                                                    HStack(spacing: 4) {
                                                                        Image(systemName: "arrow.up.right.square.fill")
                                                                        Text("\(link.sourceNoteTitle) • p.\(link.sourcePageIndex + 1)")
                                                                            .lineLimit(1)
                                                                    }
                                                                    .font(.caption2.weight(.semibold))
                                                                    .foregroundStyle(palette.accentBadgeForeground)
                                                                    .padding(.horizontal, 8)
                                                                    .padding(.vertical, 4)
                                                                    .background(palette.accentBadgeBackground, in: Capsule())
                                                                }
                                                                .buttonStyle(.plain)
                                                                Spacer()
                                                                Button(role: .destructive) {
                                                                    pushDocUndo()
                                                                    document.textBoxes.removeAll { $0.id == box.id }
                                                                    document.modifiedAt = Date()
                                                                    onSaveDocument(document)
                                                                } label: {
                                                                    Image(systemName: "trash")
                                                                        .font(.caption2)
                                                                        .foregroundStyle(.red.opacity(0.85))
                                                                }
                                                                .buttonStyle(.plain)
                                                                .disabled(docViewMode.isReadOnly)
                                                            }
                                                        }
                                                    }
                                                    .padding(10)
                                                    .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                            .stroke(cardBorder, lineWidth: 1)
                                                    )
                                                }
                                            }
                                        }
                                        .padding(.top, 8)
                                    }

                                    if !classicToolbars {
                                        docsMediaSection
                                    }

                                    if let page = openedPage, openBlock != nil {
                                        LazyVStack(alignment: .leading) { backlinkFooter(page) }
                                    }
                                    Spacer(minLength: 180)
                                }
                                .frame(width: scrollContentWidth(areaWidth: areaGeo.size.width - railInset(areaGeo.size.width)), alignment: .leading)
                                .padding(.horizontal, hasLiveBackdrop ? 26 : scrollContentPadding)
                                .padding(.vertical, hasLiveBackdrop ? 20 : 0)
                                .backgroundPreferenceValue(DocsStageBounds.self) { stage in
                                    LazyTypeErasedNode { flowingPaper(stage) }.allowsHitTesting(false)
                                }
                                .padding(.horizontal, hasLiveBackdrop ? 14 : 0)
                                .padding(.top, 18)
                                .frame(maxWidth: .infinity, alignment: .center)
                            }
                            .coordinateSpace(name: "TextDocScrollSpace")
                            .onAppear {
                                documentAreaWidth = areaGeo.size.width
                                VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[document.id] = Double(activeCursorY)
                            }
                    .onChange(of: areaGeo.size.height) { oldHeight, height in
                        if height < oldHeight && docsKeyboardInset > 0 { textFlushBox.revealTyping?() }
                    }
                    .onChange(of: floatingKeyboard) { _, frame in
                        if frame != nil { textFlushBox.revealTyping?() }
                    }
                            .onChange(of: areaGeo.size.width) { _, w in
                                closeDirect()
                                documentAreaWidth = w
                            }
                            .onChange(of: activeCursorY) { _, newY in
                                VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[document.id] = Double(newY)
                            }
                            .padding(.leading, railInset(areaGeo.size.width))
                            .overlay(alignment: .topLeading) {
                                if classicToolbars {
                                    if showOutlinePanel && !writingFocus && !insertVisible {
                                        outlineDockPanel(scrollProxy: scrollProxy)
                                            .padding(.top, 8)
                                    }
                                } else if DocsRailLayout(paneWidth: areaGeo.size.width)
                                    .visible(open: showOutlinePanel, focus: writingFocus, inserting: insertVisible) {
                                    modernInspectorOverlay(areaWidth: areaGeo.size.width)
                                }
                            }
                            .overlay(alignment: .trailing) {
                                if !detectedHeadings.isEmpty && !writingFocus && !insertVisible {
                                    TextDocHeadingOutlineOverlay(
                                        headings: detectedHeadings,
                                        isExpanded: $showHeadingOutlineCard,
                                        palette: palette,
                                        isPaperDark: isPaperDark,
                                        onSelectHeading: { item in
                                            showHeadingOutlineCard = false
                                            showHeading(item)
                                        }
                                    )
                                    .padding(.trailing, 8)
                                    .padding(.top, 24)
                                }
                            }
                            .overlayPreferenceValue(DocsCaretAnchor.self) { anchor in
                                if let request = insertRequest, request.inlineTitle, let anchor {
                                    GeometryReader { pane in
                                        LazyTypeErasedNode {
                                            inlineTitle(request, caret: pane[anchor], pane: pane.size)
                                        }
                                    }
                                } else if insertVisible, let anchor {
                                    GeometryReader { pane in
                                        let origin = pane.frame(in: .named(docsPaneSpace)).origin
                                        let inset = pane.safeAreaInsets
                                        let rect = pane[anchor].offsetBy(dx: -inset.leading, dy: -inset.top)
                                        let size = CGSize(width: max(0, pane.size.width - inset.leading - inset.trailing),
                                                          height: max(0, pane.size.height - inset.top - inset.bottom))
                                        LazyTypeErasedNode {
                                            insertPanel(caret: rect, pane: size,
                                                keyboard: floatingKeyboard?.offsetBy(dx: -origin.x - inset.leading,
                                                                                    dy: -origin.y - inset.top))
                                        }
                                        .offset(x: inset.leading, y: inset.top)
                                    }
                                }
                            }
                        }
                    }
                }
                .disabled(blockSession != nil)
                .accessibilityHidden(blockSession != nil)
                .overlay { blockOrganizer }
                .overlay(alignment: .bottom) {
                    if let layout = directLayout, !directLift, !directSelection.isEmpty {
                        LazyTypeErasedNode { directBar(layout) }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(selectionMotion, value: directLift)
                .animation(selectionMotion, value: directLayout?.id)
                .overlayPreferenceValue(DocsFormulaAnchor.self) { anchors in
                    if let session = docsFormula, directLayout == nil, !classicToolbars, !docViewMode.isReadOnly {
                        LazyTypeErasedNode { formulaPanel(session, source: anchors[session.draft.id]) }
                            .id(session.draft.id)
                            .transition(reduceSelectionMotion ? .identity : .scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .bottom) {
                    if directLayout != nil || (docsFormula != nil && !classicToolbars && !docViewMode.isReadOnly) {
                        EmptyView()
                    } else if let slash = cellSlashSession, !classicToolbars, !docViewMode.isReadOnly,
                              let liveTable = document.tables.first(where: { $0.id == slash.tableID }),
                              formulaDraft == nil, editingTableCell == VeritasTableCellSelection(tableID: slash.tableID, row: slash.row, col: slash.col),
                              slash.documentID == document.id, slash.revision == externalDocumentUndoNonce {
                        let entries = cellSlashEntries(for: slash, in: liveTable)
                        LazyTypeErasedNode {
                            DocsCellSlashBar(
                                entries: entries,
                                query: slash.state.query,
                                highlight: slash.highlight,
                                choose: { entry in
                                    switch entry.target {
                                    case .command(let cmd): applyCellSlash(cmd, session: slash)
                                    case .createPage: applyCellPageSlash(session: slash)
                                    }
                                },
                                close: { if cellSlashSession == slash { cellSlashSession = nil } }
                            )
                        }
                    } else if !insertVisible, blockSession == nil, !docViewMode.isReadOnly,
                              let id = selectedTableID, let table = document.tables.first(where: { $0.id == id }) {
                        LazyTypeErasedNode { tableControls(table) }
                    } else if !insertVisible, blockSession == nil, !docViewMode.isReadOnly,
                              let id = selectedImageID, let image = document.images.first(where: { $0.id == id }) {
                        LazyTypeErasedNode { photoControls(image) }
                    } else if !classicToolbars, let presentation = pageDraft?.presentationID, !docViewMode.isReadOnly, blockSession == nil, !insertVisible {
                        LazyTypeErasedNode {
                            DocsPageStyleDock(
                                draft: Binding(
                                    get: { pageDraft ?? DocsPageDraft(document) },
                                    set: { updated in
                                        guard updated.presentationID == presentation,
                                              updated.belongs(to: pageDraft, document: document.id) else { return }
                                        pageDraft = updated
                                    }
                                ),
                                directory: assetDirectory,
                                apply: { draft, coverPhoto, backdropPhoto in
                                    guard draft.presentationID == presentation,
                                          draft.belongs(to: pageDraft, document: document.id) else { throw TextBlockError.stale }
                                    try applyPageStyle(draft, photo: coverPhoto, backdropPhoto: backdropPhoto)
                                },
                                cancel: {
                                    guard pageDraft?.presentationID == presentation else { return }
                                    withAnimation(selectionMotion) { pageDraft = nil }
                                }
                            )
                        }
                        .id(presentation)
                        .transition(reduceSelectionMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                        .zIndex(62)
                    } else if let menu = titleEmoji.menu, titleEmojiEnabled,
                              menu.owner == document.id, menu.route == route,
                              menu.revision == externalDocumentUndoNonce {
                        LazyTypeErasedNode {
                            DocsEmojiStrip(menu: menu) { glyph in
                                guard titleEmojiEnabled else { return }
                                titleEmoji.choose(menu.id, glyph: glyph, title: document.title, owner: document.id,
                                                  revision: externalDocumentUndoNonce, route: route)
                            }
                        }
                    } else if let mention = mentionEdit, mention.owner == document.id,
                              mention.revision == externalDocumentUndoNonce, mention.route == route,
                              ownsActivePane, canInsert, !classicToolbars, !insertVisible,
                              selectedTableID == nil, selectedImageID == nil, bodyFocused {
                        LazyTypeErasedNode {
                            DocsMentionStrip(menu: mention, choose: { destination in
                                guard ownsActivePane, mentionEdit?.id == mention.id,
                                      let body = textFlushBox.activeView as? WordUndoTextView else { return }
                                _ = body.finishMention?(mention.id, destination)
                            }, close: {
                                guard mentionEdit?.id == mention.id else { return }
                                _ = (textFlushBox.activeView as? WordUndoTextView)?.finishMention?(mention.id, nil)
                                mentionEdit = nil
                            })
                        }
                    } else if let emoji = emojiEdit, emoji.owner == document.id,
                              emoji.revision == externalDocumentUndoNonce, emoji.route == route,
                              ownsActivePane, canInsert, !classicToolbars, !insertVisible,
                              selectedTableID == nil, selectedImageID == nil, bodyFocused {
                        LazyTypeErasedNode {
                            DocsEmojiStrip(menu: emoji) { glyph in
                                guard ownsActivePane, emojiEdit?.id == emoji.id,
                                      let body = textFlushBox.activeView as? WordUndoTextView else { return }
                                body.finishEmoji?(emoji.id, glyph)
                            }
                        }
                    } else if let edit = tagEdit, !classicToolbars, !insertVisible, directLayout == nil,
                              blockSession == nil, selectedTableID == nil, editingTableCell == nil,
                              selectedImageID == nil, edit.owner == document.id {
                        LazyTypeErasedNode { inlineTagBar(edit) }
                    } else if directLayout == nil && !insertVisible && blockSession == nil && !classicToolbars && !docViewMode.isReadOnly && !writingFocus &&
                                selectedTableID == nil && editingTableCell == nil && selectedImageID == nil {
                        LazyTypeErasedNode { docsContextBar }
                    }
                }
            }
            .allowsHitTesting(cellTitleRequest == nil)
            .accessibilityHidden(cellTitleRequest != nil)
            .overlayPreferenceValue(DocsCellTitleAnchor.self) { anchor in
                if let request = cellTitleRequest {
                    LazyTypeErasedNode { cellTitleEditor(request, anchor: anchor) }
                        .id(request.id)
                }
            }
            .animation(selectionMotion, value: docsFormula?.draft.id)
            .padding(.bottom, classicToolbars && selectedTableID == nil && selectedImageID == nil && blockSession == nil && !insertVisible ? 0 : docsKeyboardInset)
            .background { DocsKeyboardGuide(inset: $docsKeyboardInset, floatingFrame: $floatingKeyboard).allowsHitTesting(false) }
            .coordinateSpace(name: docsPaneSpace)

            if blockSession == nil && showCalculator && !insertVisible {
                FloatingCalculatorView(
                    isPresented: $showCalculator,
                    palette: palette,
                    onInsertResult: { result in
                        if let pending = calculatorInsertion {
                            do {
                                try validateInsertion(pending)
                                try performInline(.insertText(result), insertion: pending)
                                calculatorInsertion = nil
                            } catch {
                                showToast("The calculator destination changed. Reopen it to insert.")
                                return
                            }
                        } else {
                            dispatchCommand(.insertText(result))
                        }
                        showToast("Inserted \(result)")
                    }
                )
                .zIndex(65)
            }

            if blockSession == nil, let linkURL = activeTappedLinkURL {
                tappedLinkBanner(linkURL)
                    .zIndex(66)
            }

            if writingFocus && showFocusBanner && !classicToolbars {
                VStack {
                    Text("Focus Mode On")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(paperForegroundColor)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
                        .padding(.top, 14)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(reduceSelectionMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
                .zIndex(70)
            }

            if docViewMode == .reading && blockSession == nil {
                VStack {
                    Spacer()
                    Button {
                        setViewMode(lastEditingViewMode)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(palette.accentBlue, in: Capsule())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 26)
                }
                .zIndex(64)
            }

            if let exportProgressMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text(exportProgressMessage)
                            .font(.caption.weight(.semibold))
                        Button(DocsStrings.label("Cancel")) {
                            activeExportTask?.cancel()
                            activeExportTask = nil
                            self.exportProgressMessage = nil
                            showToast("Export cancelled")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentBlue)
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    .shadow(radius: 6)
                    .padding(.bottom, toastMessage != nil ? 66 : 28)
                }
                .zIndex(69)
            }

            if let notice = taskCompletionNotice, !writingFocus {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accentBlue)
                        Text(notice.title.isEmpty ? "Completed" : "Completed · \(notice.title)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Button("View completed") {
                            taskCompletionNotice = nil
                            inspectorTab = .tasks
                            railMemory.showCompletedTasks = true
                            selectRail(.documents)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentBlue)
                        .buttonStyle(.plain)
                        Button(DocsStrings.label("Undo")) {
                            guard document.id == notice.noteID,
                                  docUndoTimeline.count == notice.timelineDepth,
                                  document.richBodyPlainText == notice.plainText,
                                  !docViewMode.isReadOnly,
                                  undoAvailable else {
                                taskCompletionNotice = nil
                                showToast("Document changed. Use Undo to step back.")
                                return
                            }
                            taskCompletionNotice = nil
                            performUndo()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                        .buttonStyle(.plain)
                        Button {
                            taskCompletionNotice = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss completed task notice")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThickMaterial, in: Capsule())
                    .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    .shadow(radius: 6)
                    .padding(.bottom, toastMessage != nil ? 66 : 28)
                }
                .zIndex(68)
            }

            if let toastMessage {
                VStack {
                    if !toastAtTop { Spacer() }
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(toastAtTop ? .top : .bottom, 28)
                    if toastAtTop { Spacer() }
                }
                .allowsHitTesting(false)
                .zIndex(70)
            }
        }
    }

    private func closeFormula() {
        docsFormula = nil
        formulaDraft = nil
    }

    private func openFormula() {
        guard let draft = formulaDraft, !classicToolbars, !docViewMode.isReadOnly,
              draft.documentID == document.id else { docsFormula = nil; return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        editingTableCell = nil
        selectedImageID = nil
        setGridMode(.normal)
        selectedTableID = draft.table.id
        selectedTableRange = .init(tableID: draft.table.id, anchorRow: draft.address.row, anchorCol: draft.address.col)
        docsFormula = DocsFormulaSession(draft, revision: externalDocumentUndoNonce)
    }

    private func formulaPanel(_ session: DocsFormulaSession, source: Anchor<CGRect>?) -> some View {
        DocsFormulaBar(session: session, document: $document, sourceCell: source, revision: externalDocumentUndoNonce,
                       cancel: { if docsFormula === session { closeFormula() } }) { updated in
            let draft = session.draft
            guard docsFormula === session, formulaDraft?.id == draft.id, !classicToolbars, !docViewMode.isReadOnly,
                  session.accepts(document, revision: externalDocumentUndoNonce),
                  updated.id == draft.cell.id, updated.row == draft.address.row, updated.col == draft.address.col,
                  updated.isFormula == true else { return false }
            closeFormula()
            if updated != draft.cell { modifyTable(id: draft.table.id) { $0.updateCell(updated) } }
            return true
        }
    }

    private var editorWithTables: some View {
        LazyTypeErasedNode { editorStage }
        .modifier(TableFormulaHost(document: $document, editing: $editingTableCell,
                                   draft: $formulaDraft, calculations: $formulaResults,
                                   accent: palette.accentBlue, docs: true, inlineDocs: !classicToolbars, onCalculated: {
            if !searchQuery.isEmpty { refreshSearchMatches() }
        }) { id, updated in
            editingTableCell = nil
            modifyTable(id: id) { $0.updateCell(updated) }
        })
        .onChange(of: formulaDraft?.id) { _, _ in openFormula() }
        .modifier(TableCollectionHost(document: $document, store: store, palette: palette,
                                      readOnly: docViewMode.isReadOnly, prepare: {
            textFlushBox.flush?()
            textFlushBox.endEditGroup?()
        }, replace: replaceWithCollection))
    }

    private func advancedPresentation(fullScreen: Bool) -> Binding<AdvancedTextRequest?> {
        let expected = advancedTarget?.id
        return Binding(get: {
            guard let request = advancedTarget, request.id == expected,
                  DocsSourcePresentation.fullScreen(content: request.content, classic: classicToolbars) == fullScreen
            else { return nil }
            return request
        }, set: { value in
            guard value == nil, let request = advancedTarget, request.id == expected,
                  DocsSourcePresentation.fullScreen(content: request.content, classic: classicToolbars) == fullScreen
            else { return }
            advancedTarget = nil
        })
    }

    @ViewBuilder private func advancedEditor(_ request: AdvancedTextRequest) -> some View {
        if case .whiteboard(let id) = request.content {
            TextBoardPicker(summaries: textSummaries, store: store, existing: request.existing == nil ? nil : id) { board, title in
                try embedBoard(board, title: title, request: request)
            }
            .tint(palette.accentBlue)
        } else if classicToolbars {
            AdvancedTextSheet(request: request, readOnly: docViewMode.isReadOnly) { content in
                try commitAdvancedContent(content, request: request)
            }
            .tint(palette.accentBlue)
        } else if case .code = request.content {
            DocsCodeEditorSheet(
                request: request,
                readOnly: docViewMode.isReadOnly,
                commit: { content in
                    try commitAdvancedContent(content, request: request)
                },
                onSaveWithMetadata: { content, langID, themeID in
                    try commitAdvancedContent(
                        content,
                        request: request,
                        codeLanguageID: langID,
                        codeThemeID: themeID,
                        updateCodeMetadata: true
                    )
                }
            )
            .tint(palette.accentBlue)
        } else {
            DocsEquationEditorSheet(request: request, readOnly: docViewMode.isReadOnly) { content in
                try commitAdvancedContent(content, request: request)
            }
            .tint(palette.accentBlue)
        }
    }

    private func pickerPresentation(fullScreen: Bool) -> Binding<Bool> {
        let expected = insertRequest?.id
        return Binding(get: {
            guard showingInsertPicker, let request = insertRequest, request.id == expected else { return false }
            return DocsSourcePresentation.fullScreen(request.option.kind, classic: classicToolbars) == fullScreen
        }, set: { visible in
            guard !visible, let request = insertRequest, request.id == expected,
                  DocsSourcePresentation.fullScreen(request.option.kind, classic: classicToolbars) == fullScreen
            else { return }
            showingInsertPicker = false
        })
    }

    private func dismissedInsertPicker() {
        let dismissed = presentedInsertionID
        presentedInsertionID = nil
        if let request = insertRequest, request.id == dismissed {
            insertRequest = nil
            restoreCancelledSlash(request.insertion)
        }
        insertionObserver?.dismissed()
    }

    @ViewBuilder private var insertPickerContent: some View {
        if let request = insertRequest {
            let picker = DocsInsertPicker(request: request, store: store, summaries: textSummaries,
                                          designated: document.isContentTemplate == true, timedDates: !classicToolbars,
                                          placed: Set(document.collectionReferences.map(\.id)),
                                          checkCollection: {
                                              guard insertRequest?.id == request.id, showingInsertPicker else {
                                                  throw TextBlockError.stale
                                              }
                                              try validateInsertion(request.insertion)
                                          },
                                          commit: { try finishInsertion($0, request: request) },
                                          report: showToast, cancel: {
                                              guard insertRequest?.id == request.id else { return }
                                              showingInsertPicker = false
                                          })
            picker.onAppear { insertionObserver?.presented(picker) }
                .tint(palette.accentBlue)
        }
    }

    private var editorWithBlocks: some View {
        LazyTypeErasedNode { editorWithTables }
            .sheet(item: advancedPresentation(fullScreen: false)) { request in
                advancedEditor(request)
            }
            .fullScreenCover(item: advancedPresentation(fullScreen: true)) { request in
                advancedEditor(request)
            }
        .sheet(item: $inlineRequest) { request in
            DocsInlineSheet(request: request, dark: isPaperDark) { command in
                guard inlineRequest?.id == request.id, ownsActivePane, !classicToolbars,
                      let body = textFlushBox.activeView as? WordUndoTextView,
                      body.window != nil, body.isEditable, body.markedTextRange == nil,
                      let apply = body.onStyle else { throw TextBlockError.stale }
                try validateInsertion(request.target)
                let range = request.target.selection
                if request.mode == .formula {
                    let boundaries = DocsTextBoundaries(request.target.source.index)
                    guard boundaries.impact(range, in: request.target.source.rich, anchors: request.target.anchors,
                                            folded: foldedBlocks) == nil else { throw TextBlockError.invalidSelection }
                    let rows = DocsLists.rows(request.target.source.index, range)
                    guard rows.lowerBound == rows.upperBound,
                          request.target.source.index.blocks[rows.lowerBound].content == nil,
                          !request.text.contains("\u{FFFC}"), DocsTextBoundaries.complete(range, in: body.textStorage.string as NSString)
                    else { throw TextBlockError.invalidSelection }
                }
                apply(command, nil)
                if request.mode == .mention {
                    guard case .insertLink(_, let url) = command, range.length > 0,
                          NSMaxRange(range) <= body.textStorage.length,
                          body.textStorage.attribute(.link, at: range.location, effectiveRange: nil) as? URL == url
                    else { throw TextBlockError.stale }
                    body.selectedRange = range
                }
            }
        }
        .sheet(item: $taskTarget) { snapshot in
            Group {
                if classicToolbars {
                    TextTaskSheet(draft: TextTaskDraft(snapshot)) { draft, remove in
                        guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
                        try checkSnapshot(snapshot)
                        let updated = try draft.applying(to: document, snapshot: snapshot, remove: remove)
                        commitStructuredEdit(updated, focus: snapshot.index.blocks[snapshot.caret].id)
                    }
                } else {
                    let ancestors = DocsPageRoute.ancestors(of: snapshot.caret, in: snapshot.index).compactMap { idx -> String? in
                        let t = snapshot.titles[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                        return t.isEmpty ? nil : t
                    }
                    let path = ancestors.isEmpty ? (document.title.isEmpty ? "Document" : document.title) : ancestors.joined(separator: " › ")
                    DocsTaskDetailsSheet(
                        snapshot: snapshot,
                        store: store,
                        summaries: textSummaries,
                        ancestorPath: path,
                        canMoveToDaily: openDaily != nil && !docViewMode.isReadOnly &&
                            snapshot.index.blocks[snapshot.caret].kind == .paragraph &&
                            snapshot.index.blocks[snapshot.caret].content == nil,
                        moveToDaily: { moveToDailyTarget = snapshot }
                    ) { draft, remove in
                        guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
                        try checkSnapshot(snapshot)
                        let updated = try draft.applying(to: document, snapshot: snapshot, remove: remove)
                        commitStructuredEdit(updated, focus: snapshot.index.blocks[snapshot.caret].id)
                    }
                }
            }
            .tint(palette.accentBlue)
        }
        .sheet(isPresented: $showQuickTaskComposer) {
            let activePageTitle: String? = {
                guard let pid = openedPage, let snap = textFlushBox.snapshot?(),
                      let row = snap.index.blocks.firstIndex(where: { $0.id == pid }) else { return nil }
                let raw = snap.titles[row].trimmingCharacters(in: .whitespacesAndNewlines)
                return raw.isEmpty ? "Untitled Page" : raw
            }()
            DocsQuickTaskComposer(
                destinationLabel: activePageTitle.map { "Page: \($0)" } ?? "Doc: \(document.title.isEmpty ? "Untitled" : document.title)",
                alternateDestinationLabel: activePageTitle != nil ? "Root of Doc" : nil,
                commitWithTarget: { title, details, toRoot in
                    try appendQuickTask(title: title, details: details, targetParentPageID: toRoot ? nil : openedPage)
                }
            ) { title, details in
                try appendQuickTask(title: title, details: details, targetParentPageID: openedPage)
            }
            .tint(palette.accentBlue)
        }
        .sheet(item: $moveToDailyTarget) { snapshot in
            let row = snapshot.caret
            let itemTitle = DocsInspectorProjection.stripTaskPrefix(snapshot.titles[row])
            DocsMoveToDailyNoteSheet(
                summaries: textSummaries,
                currentDay: document.dailyDate,
                itemTitle: itemTitle, store: store
            ) { targetDay, id, source in
                try moveBlockToDaily(snapshot: snapshot, day: targetDay, selected: id, template: source)
            }
            .tint(palette.accentBlue)
        }
        .sheet(item: $templateTarget) { target in
            if classicToolbars {
                TextTemplateSheet(store: store, summaries: textSummaries, currentID: target.noteID,
                                  designated: document.isContentTemplate == true, toggle: {
                    try checkSnapshot(target)
                    guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
                    pushDocUndo()
                    document.isContentTemplate = document.isContentTemplate == true ? nil : true
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                    templateTarget = nil
                }, insert: { source in try insertTemplate(source, at: target) })
                .tint(palette.accentBlue)
            } else {
                DocsTemplateGallerySheet(store: store, summaries: textSummaries, currentID: target.noteID,
                                         designated: document.isContentTemplate == true, toggle: {
                    try checkSnapshot(target)
                    guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
                    pushDocUndo()
                    document.isContentTemplate = document.isContentTemplate == true ? nil : true
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                    templateTarget = nil
                }, insert: { source in try insertTemplate(source, at: target) })
                .tint(palette.accentBlue)
            }
        }
        .sheet(item: $blockBrowser) { snapshot in
            TextBlockBrowser(snapshot: snapshot, readOnly: docViewMode.isReadOnly,
                             canCopy: !docViewMode.isReadOnly || document.textBlocks == snapshot.index.blocks,
                             jump: { id in
                blockBrowser = nil
                blockJump = TextBlockJump(address: .init(noteID: snapshot.noteID, blockID: id))
            }, copyLink: { id in
                try copyBlockLink(id, from: snapshot)
            }, apply: { plan in
                try applyBlockPlan(plan, from: snapshot)
            })
            .tint(palette.accentBlue)
        }
    }

    private var editorWithCalendar: some View {
        LazyTypeErasedNode { editorWithBlocks }
            .sheet(item: $cardRequest) { request in
                DocsCardEditor(row: request.row, directory: assetDirectory) { style, photo in
                    try applyCard(request, style, photo: photo)
                }
            }
            .sheet(isPresented: $showBlockBacklinks, onDismiss: { findLinks = nil }) {
                let page = findLinks?.options.pageOnly == false ? nil : openedPage
                TextBlockBacklinks(store: store, summaries: textSummaries, destination: document.id,
                                   targets: Set((document.textBlocks ?? []).map(\.id)), page: page, seed: findLinks,
                                   live: { backlinkOwners(page: page) }) { address in
                    guard textDocSessionID == document.id else { return }
                    textFlushBox.flush?()
                    textFlushBox.endEditGroup?()
                    if address.noteID == document.id { revealBlock(address.blockID, fromInspector: true) }
                    else { openBlock?(address) }
                }
                .tint(palette.accentBlue)
            }
            .sheet(isPresented: $showPageInfo) {
                let snap = textFlushBox.snapshot?()
                let tItems = DocsInspectorProjection.tasks(document: document, snapshot: snap)
                let aItems = DocsInspectorProjection.attachments(document: document, snapshot: snap)
                let stats = DocsInspectorProjection.stats(document: document, snapshot: snap, tasks: tItems, attachments: aItems)
                DocsPageInfoSheet(title: document.title, stats: stats,
                                  openBacklinks: openBlock == nil ? nil : { handleShortcut(.backlinks) })
                    .tint(palette.accentBlue)
            }
            .sheet(item: $folderSheet, onDismiss: finishFolder) { sheet in
                folderPresentation(sheet, operation: folderOperation).tint(palette.accentBlue)
            }
            .alert("Swap Tag", isPresented: Binding(get: { swapTag != nil }, set: { if !$0 { swapTag = nil } }),
                   presenting: swapTag) { edit in
                TextField("Tag name", text: $swapName).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Swap") { applyTag(edit, name: cleanSwapName) }
                    .disabled(!DocsInlineTags.valid(cleanSwapName))
                Button(DocsStrings.label("Cancel"), role: .cancel) {}
            } message: { _ in
                Text("Change this occurrence only.")
            }
            .sheet(isPresented: $showDailyNotes, onDismiss: { selectedDailyDay = nil }) {
                DailyNoteSheet(store: store, summaries: textSummaries, subject: document.subjectId,
                               paper: document.paperColor, narrow: settings.narrowMargins,
                               current: selectedDailyDay ?? document.dailyDate, canCreate: !docViewMode.isReadOnly) { note, creating in
                    guard let openDaily, showDailyNotes, document.id == textDocSessionID,
                          !creating || !docViewMode.isReadOnly else { throw TextBlockError.stale }
                    textFlushBox.flush?()
                    textFlushBox.endEditGroup?()
                    try openDaily(note, creating)
                }
                .tint(palette.accentBlue)
            }
            .sheet(item: $replacementPhoto) { target in
                let owner = document.id
                let path = route.path
                let revision = externalDocumentUndoNonce
                ImageFileDocumentPicker { url in
                    replacePhoto(target, url: url, owner: owner, path: path, revision: revision)
                }
            }
            .sheet(item: $markupImageTarget) { target in
                let imgURL = PDFAndExportManager.resolveAssetURL(filename: target.assetFilename, assetDirectory: assetDirectory)
                let existingData: Data? = target.markupFilename.flatMap { name in
                    let mURL = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: assetDirectory)
                    return try? Data(contentsOf: mURL)
                }
                if !target.isLocked,
                   let initial = DocsImageMarkupSheet.initialDrawing(reference: target.markupFilename, data: existingData),
                   let uiImage = PDFAndExportManager.cachedDownsampledImage(at: imgURL, maxPixelEdge: 2048.0) {
                    DocsImageMarkupSheet(baseImage: uiImage, initial: initial,
                        authored: CGSize(width: target.markupCanvasWidth ?? 0,
                                         height: target.markupCanvasHeight ?? 0)) { newData, canvasSize in
                        try saveImageMarkup(target, data: newData, canvasSize: canvasSize)
                    }
                } else {
                    NavigationStack {
                        ContentUnavailableView("Photo or Markup Unavailable", systemImage: "photo.badge.exclamationmark",
                            description: Text("The photo may be locked or an asset could not be read. Nothing was changed."))
                            .toolbar { ToolbarItem(placement: .cancellationAction) {
                                Button(DocsStrings.label("Done")) { markupImageTarget = nil }
                            } }
                    }
                }
            }
            .sheet(item: $quickLookTarget, onDismiss: finishQuickLookDismissal) { file in
                DocsFileProbe(check: DocsFileCheck(filename: file.assetFilename, directory: assetDirectory,
                    ext: file.fileExtension, media: true, retry: fileAvailabilityRetryNonce)) { url, availability in
                    DocsQuickLookSheet(
                        url: url,
                        title: file.displayName,
                        availability: availability,
                        onRetry: { fileAvailabilityRetryNonce &+= 1 }
                    )
                }
                .id(file.id)
            }
            .fullScreenCover(item: $viewerImageTarget, onDismiss: finishPhotoViewer) { target in
                let liveTarget = document.images.first { $0.id == target.id && $0.assetFilename == target.assetFilename }
                let imgURL = PDFAndExportManager.resolveAssetURL(filename: target.assetFilename, assetDirectory: assetDirectory)
                let markupURL: URL? = liveTarget?.markupFilename.map {
                    PDFAndExportManager.resolveAssetURL(filename: $0, assetDirectory: assetDirectory)
                }
                let markupCanvasSize: CGSize? = {
                    if let cw = liveTarget?.markupCanvasWidth, let ch = liveTarget?.markupCanvasHeight, cw > 1, ch > 1 {
                        return CGSize(width: cw, height: ch)
                    }
                    return nil
                }()
                if let liveTarget, let uiImage = PDFAndExportManager.cachedDownsampledImage(at: imgURL, maxPixelEdge: 2048.0) {
                    DocsImageViewerSheet(
                        image: uiImage,
                        markupURL: markupURL,
                        markupCanvasSize: markupCanvasSize,
                        fit: liveTarget.displayFit ?? .fill,
                        size: liveTarget.displaySize ?? .auto,
                        caption: liveTarget.caption ?? "",
                        readOnly: docViewMode.isReadOnly || liveTarget.isLocked,
                        setFit: { setImageDisplayFit(id: liveTarget.id, fit: $0) },
                        setSize: { setImageDisplaySize(id: liveTarget.id, size: $0) },
                        openMarkup: { queuePhotoFollowup(.markup, photo: liveTarget) },
                        editCaption: { queuePhotoFollowup(.caption, photo: liveTarget) }
                    )
                } else {
                    NavigationStack {
                        ContentUnavailableView("Image Unavailable", systemImage: "photo.badge.exclamationmark")
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(DocsStrings.label("Done")) { viewerImageTarget = nil }
                                }
                            }
                    }
                }
            }
            .alert("Rename File", isPresented: Binding(
                get: { renameFileTarget != nil },
                set: { if !$0 { renameFileTarget = nil } }
            ), presenting: renameFileTarget) { target in
                TextField("Display name", text: $renameFileDraft)
                Button("Save") {
                    renameAttachedFile(target, proposedName: renameFileDraft)
                    renameFileTarget = nil
                }
                Button(DocsStrings.label("Cancel"), role: .cancel) { renameFileTarget = nil }
            } message: { _ in
                Text("Updates the display label in this Doc while preserving the original file extension and stored asset.")
            }
            .sheet(item: $exportSource) { source in
                exportReview(source)
            }
            .fullScreenCover(item: $sketchTicket, onDismiss: {
                if sketchTicket == nil, let pending = pendingMediaRequest, pending.option.kind == .sketch {
                    pendingMediaRequest = nil
                    restoreCancelledSlash(pending.insertion)
                    insertionObserver?.dismissed()
                }
            }) { ticket in
                DocsSketchSheet { title, background, data in
                    guard acceptsMedia(ticket, current: sketchTicket) else { return false }
                    return saveSketch(existingID: nil, title: title, background: background, data: data)
                }
            }
            .fullScreenCover(item: $editingSketch) { sketch in
                if let url = DocsExportFiles.localAsset(sketch.drawingFilename, directory: assetDirectory),
                   let existing = try? Data(contentsOf: url),
               (try? PDFAndExportManager.validateAsset(sketch.drawingFilename, bytes: existing)) != nil,
               let original = try? PKDrawing(data: existing) {
                    DocsSketchSheet(title: sketch.title, background: sketch.background, drawing: original,
                        canvasSize: CGSize(width: sketch.canvasWidth, height: sketch.canvasHeight)) { title, background, data in
                        guard ownsActivePane, editingSketch == sketch, document.id == textDocSessionID,
                              !docViewMode.isReadOnly, document.docsSketches?.filter({ $0.id == sketch.id }) == [sketch],
                              DocsExportFiles.localAsset(sketch.drawingFilename, directory: assetDirectory) == url,
                              (try? Data(contentsOf: url)) == existing else { return false }
                        let unchanged = original.dataRepresentation() == data
                        if unchanged, sketch.title == title, sketch.background == background { return true }
                        return saveSketch(existingID: sketch.id, title: title, background: background, data: data,
                                          preserveFilename: unchanged)
                    }
                } else {
                    ContentUnavailableView {
                        Label("Sketch unavailable", systemImage: "pencil.slash")
                    } description: {
                        Text("The original drawing could not be read. Restore the file before editing.")
                    } actions: {
                        Button("Close") { editingSketch = nil }
                    }
                }
            }
            .sheet(item: $fileTicket, onDismiss: finishFileDismissal) { ticket in
                DocsAttachFilePicker(
                    onPick: { receiveFile($0, ticket: ticket) },
                    onCancel: { receiveFile(nil, ticket: ticket) }
                )
            }
            .sheet(item: $markdownPicker, onDismiss: {
                guard let request = pickedMarkdown else { return }
                pickedMarkdown = nil
                guard markdownPicker == nil, ownsActivePane,
                      (try? validateInsertion(request.insertion)) != nil else {
                    showToast(TextBlockError.stale.localizedDescription)
                    return
                }
                readingMarkdown = request
            }) { insertion in
                DocsMarkdownDocumentPicker(
                    onPick: { url in
                        guard markdownPicker?.id == insertion.id else { return }
                        pickedMarkdown = DocsMarkdownRequest(insertion: insertion, url: url)
                        markdownPicker = nil
                    },
                    onCancel: { if markdownPicker?.id == insertion.id { markdownPicker = nil } }
                )
            }
            .sheet(item: $readingMarkdown, onDismiss: {
                guard let review = pendingMarkdownReview else { return }
                pendingMarkdownReview = nil
                guard readingMarkdown == nil, ownsActivePane,
                      (try? validateInsertion(review.insertion)) != nil else {
                    showToast(TextBlockError.stale.localizedDescription)
                    return
                }
                stagedMarkdownImport = review
            }) { request in
                VStack(spacing: 16) {
                    ProgressView("Reading Markdown…")
                    Button(DocsStrings.label("Cancel"), role: .cancel) {
                        if readingMarkdown?.id == request.id { readingMarkdown = nil }
                    }
                }
                .task(id: request.id) { await stageMarkdown(request) }
            }
            .sheet(item: $stagedMarkdownImport) { review in
                DocsMarkdownImportSheet(staged: review.staged) {
                    guard stagedMarkdownImport?.id == review.id, ownsActivePane else { throw TextBlockError.stale }
                    try validateInsertion(review.insertion)
                    let target = review.insertion.source
                    let width = max(220, effectiveColumnWidth - 4)
                    let inserted = try TextBlockRTF.insert(review.staged.document, at: target, into: document,
                                                           dark: isPaperDark, width: width)
                    let body = try DocsInsertionBody(inserted.note, focus: inserted.first, caret: target.offset,
                                                     dark: isPaperDark, width: width)
                    try validateInsertion(review.insertion)
                    try persistInsertion(inserted.note)
                    commitStructuredEdit(inserted.note, focus: inserted.first, prepared: body, operation: review.id)
                    stagedMarkdownImport = nil
                }
                .tint(palette.accentBlue)
            }
            .alert("Image Caption", isPresented: Binding(
                get: { captionImageTarget != nil },
                set: { if !$0 { captionImageTarget = nil } }
            ), presenting: captionImageTarget) { target in
                TextField("Caption", text: $captionDraft)
                Button("Save") {
                    updateImageCaption(target, caption: captionDraft)
                    captionImageTarget = nil
                }
                Button(DocsStrings.label("Cancel"), role: .cancel) { captionImageTarget = nil }
            } message: { _ in
                Text("Shown below the photo in Docs.")
            }
    }

    private var presentedEditor: some View {
        LazyTypeErasedNode { editorWithCalendar }
        .popover(item: Binding(
            get: { classicToolbars ? pageDraft : nil },
            set: { if classicToolbars { pageDraft = $0 } }
        ), attachmentAnchor: .point(.topTrailing)) { draft in
            DocsPageInspector(draft: draft, title: document.title, directory: assetDirectory, apply: { d, img in
                try applyPageStyle(d, photo: img)
            })
                .frame(idealWidth: 366, idealHeight: 630)
                .preferredColorScheme(palette.isDark ? .dark : .light)
                .presentationCompactAdaptation(.sheet)
        }
        .sheet(item: $collectionRequest) { request in
            CollectionPlacementSheet(request: request, note: $document, store: store,
                                     palette: palette, matchTheme: settings.contentMatchesTheme, commit: commitCollection)
        }
        .sheet(isPresented: pickerPresentation(fullScreen: false), onDismiss: dismissedInsertPicker) {
            insertPickerContent
        }
        .fullScreenCover(isPresented: pickerPresentation(fullScreen: true), onDismiss: dismissedInsertPicker) {
            insertPickerContent
        }
        .sheet(isPresented: $showAddLinkSheet, onDismiss: {
            if let target = insertLinkTarget {
                insertLinkTarget = nil
                restoreCancelledSlash(target)
            }
        }) {
            addLinkSheetView
        }
        .sheet(item: Binding(
            get: { exportedDocShareURL.map { TextDocShareURLItem(url: $0) } },
            set: { item in
                if item == nil {
                    if let stale = exportedDocShareURL {
                        try? FileManager.default.removeItem(at: stale)
                    }
                    exportedDocShareURL = nil
                }
            }
        )) { item in
            TextDocActivityShareSheet(activityItems: [item.url])
        }
    }

    // Separate opaque return types keep the modifier chain tractable without adding view layers.
    private var editorWithFocus: some View {
        LazyTypeErasedNode { presentedEditor }
        .disabled(recordDestination != nil)
        .accessibilityHidden(recordDestination != nil)
        .overlay { LazyTypeErasedNode { docsRecordOverlay } }
        .overlay(alignment: .top) {
            if let failedInstallation, textFlushBox.pendingBody?.operation == failedInstallation {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(.orange)
                    Text("Saved to document — Retry showing the insertion")
                        .font(.caption.weight(.semibold))
                    Button(DocsStrings.label("Retry")) {
                        guard textFlushBox.pendingBody?.operation == failedInstallation else { return }
                        self.failedInstallation = nil
                        retryInstallation &+= 1
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThickMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.orange.opacity(0.45), lineWidth: 1))
                .padding(.top, 8)
                .accessibilityIdentifier("DocsPendingInstallationRetryBanner")
            }
        }
        .alert(item: $editWarning) { warning in
            Alert(title: Text("Change selected content?"), message: Text(warning.message),
                  primaryButton: .destructive(Text("Continue"), action: warning.apply),
                  secondaryButton: .cancel())
        }
        .onChange(of: resolvedZoom) { _, _ in closeDirect(); stopBreakMotion() }
        .onChange(of: effectiveColumnWidth) { _, _ in stopBreakMotion() }
        .onChange(of: reduceSelectionMotion) { _, reduced in if reduced { stopBreakMotion() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            stopBreakMotion()
        }
        .onChange(of: writingFocus) { _, active in
            closeDirect()
            if active && !classicToolbars {
                withAnimation(selectionMotion) { showFocusBanner = true }
            } else {
                showFocusBanner = false
            }
        }
        .task(id: writingFocus && showFocusBanner) {
            guard writingFocus && showFocusBanner else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(selectionMotion) { showFocusBanner = false }
        }
        .onChange(of: findVisible) { _, visible in
            if !visible { returnFromPanel(.find) }
        }
        .onChange(of: showCalculator) { _, visible in
            if !visible { calculatorInsertion = nil }
        }
        .onChange(of: classicToolbars) { _, _ in
            cellTitleRequest = nil
            showCalculator = false
            calculatorInsertion = nil
            mentionEdit = nil
            emojiEdit = nil
            tagEdit = nil
            registerRailEditor()
            closeFormula()
            closeDirect()
            pageDraft = nil
            route = DocsPageRoute()
            restoredTab = nil
            restoreRailTab()
            setGridMode(.normal)
        }
    }

    private var editorWithSession: some View {
        LazyTypeErasedNode { editorWithFocus }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            closeDirect()
            editWarning = nil
            clearImagePreview()
            clearTablePreview()
            endRangeDrag()
        }
        .onAppear {
            editorDidAppear()
        }
        .onChange(of: railBridge?.focus()) { _, focus in
            if let origin = folderOrigin, origin.focus != focus { folderOrigin = nil }
            if focus != railBridge?.role {
                if directLayout != nil { closeDirect() }
                cellTitleRequest = nil
                mentionEdit = nil
                emojiEdit = nil
                tagEdit = nil
                textFlushBox.keyboardReturn = nil
                textFlushBox.literalSlash = nil
                stopBreakMotion()
                closeStyle()
                closeInsert()
                cellSlashSession = nil
                invalidateFile()
                exportSource = nil
            }
        }
        .onChange(of: document.docsLinkCards) { _, cards in
            for (id, request) in linkReloads where cards?.contains(request.card) != true {
                request.task.cancel()
                linkReloads.removeValue(forKey: id)
            }
        }
        .onChange(of: route.path) { _, path in
            cancelLinkReloads()
            cellTitleRequest = nil
            closeDirect()
            closeInsert()
            cellSlashSession = nil
            closeStyle()
            invalidateFile()
            exportSource = nil
            textFlushBox.keyboardReturn = nil
            textFlushBox.literalSlash = nil
            if let reveal = insertionReveal, reveal.origin.route.path != path { cancelReveal(reveal) }
            if let origin = folderOrigin, origin.path != path { folderOrigin = nil }
            mentionEdit = nil
            emojiEdit = nil
            tagEdit = nil
            guard !classicToolbars, let owner = textDocSessionID, owner == document.id else { return }
            updateTabs { $0.remember(owner, path: path) }
        }
        .onChange(of: railHasDraft) { _, pending in
            recordSession?.hasEditorDraft = pending
            if let bridge = railBridge, bridge.session.editors[bridge.role]?.lease === bridge.lease {
                bridge.session.editors[bridge.role]?.hasDraft = pending
            }
        }
        .onDisappear {
            stopBreakMotion()
            editorDidDisappear()
        }
    }

    private var editorWithDocumentChanges: some View {
        LazyTypeErasedNode { editorWithSession }
        .onChange(of: document.id) { _, _ in
            resetForDocumentChange()
        }
        .onChange(of: blockJump?.id) { _, token in
            if let token, let jump = blockJump, jump.address.noteID == document.id {
                if projectsPages, token != pageLanding, token != gapJump, let blocks = document.textBlocks {
                    let index = TextBlockIndex(document.richBodyPlainText, saved: blocks)
                    route.reveal(jump.address.blockID, in: index, enter: true)
                }
                closeDirect()
                blockSession = nil
            }
        }
        .onChange(of: externalDocumentUndoNonce) { _, _ in
            cellTitleRequest = nil
            if let id = enteringBreak, document.textBlocks?.contains(where: { $0.id == id }) != true {
                stopBreakMotion()
            }
            mentionEdit = nil
            emojiEdit = nil
            tagEdit = nil
            swapTag = nil
            setGridMode(.normal)
            closeDirect()
            editWarning = nil
            styleTarget = nil
            showDocsFormatting = false
            inlineRequest = nil
            clearImagePreview()
            clearTablePreview()
            blockSession = nil
            if insertRequest?.insertion.revision != externalDocumentUndoNonce,
               pendingMediaRequest?.insertion.revision != externalDocumentUndoNonce,
               insertMenu?.revision != externalDocumentUndoNonce,
               insertLinkTarget?.revision != externalDocumentUndoNonce {
                resetInsert()
            }
        }
        .onChange(of: docViewMode) { _, mode in
            cellTitleRequest = nil
            stopBreakMotion()
            if mode.isReadOnly { invalidateFile(); closeFormula(); dismissTableSelection() }
            closeDirect()
            editWarning = nil
            styleTarget = nil
            showDocsFormatting = false
            inlineRequest = nil
            clearImagePreview()
            clearTablePreview()
            blockSession = nil
            if mode.isReadOnly {
                if let reveal = insertionReveal { cancelReveal(reveal) }
                resetInsert()
            }
        }
    }

    private var editorWithContentChanges: some View {
        LazyTypeErasedNode { editorWithDocumentChanges }
        .onChange(of: pageRows) { _, rows in
            for row in rows where row.block.kind == .page && parentNames[row.id] != row.title {
                parentNames[row.id] = row.title
            }
        }
        .onChange(of: document.textBlocks) { _, blocks in
            cellPages = DocsCellPages(document)
            if recordSession == nil { TextTaskAlerts.shared.changed(document) }
            if route.current != nil, route.reconcile(TextBlockIndex(document.richBodyPlainText, saved: blocks)) {
                showToast("Page unavailable. Returned to its parent.")
            }
        }
        .onChange(of: document.richBodyPlainText, initial: true) { old, new in
            cellPages = DocsCellPages(document)
            if old != new, recordSession == nil { TextTaskAlerts.shared.changed(document) }
        }
        .onChange(of: document.isContentTemplate) { _, _ in if recordSession == nil { TextTaskAlerts.shared.changed(document) } }
    }

    public var body: some View {
        LazyTypeErasedNode { editorWithContentChanges }
        .onChange(of: selectedTableID) { _, newID in
            if newID == nil || selectedTableRange?.tableID != newID {
                selectedTableRange = nil
                setGridMode(.normal)
            }
        }
        .onChange(of: editingTableCell) { _, newCell in
            if let session = cellSlashSession,
               newCell != VeritasTableCellSelection(tableID: session.tableID, row: session.row, col: session.col) {
                cellSlashSession = nil
            }
            if let cell = newCell {
                if document.tables.first(where: { $0.id == cell.tableID })?.cell(row: cell.row, col: cell.col).docsPageID != nil {
                    editingTableCell = nil
                }
                selectedTableRange = VeritasTableCellRange(tableID: cell.tableID, anchorRow: cell.row, anchorCol: cell.col)
            }
        }
        .onChange(of: isTextDocRangeDragActive) { _, active in
            if !active { endRangeDrag() }
        }
        .onChange(of: imageTransformActive) { _, active in
            if !active { clearImagePreview() }
        }
        .onChange(of: tableTransformActive) { _, active in
            if !active { clearTablePreview() }
        }
    }

    private func editorDidAppear() {
        if let session = recordSession {
            session.hasEditorDraft = railHasDraft
            session.flush = { [weak box = textFlushBox] in
                guard let box, box.endBodyEditing?() == true else { return false }
                return box.flushForNavigation?() == true
            }
        }
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        textDocSessionID = document.id
        registerRailEditor()
        restoreSessionUndoFromCommandBus(for: document.id)
        restoreRailTab()
        if !classicToolbars, let session = railBridge?.session {
            session.visited(.root(document.id))
            if let task = session.pendingTask, task.noteID == document.id {
                session.pendingTask = nil
                do { try preparePlannedTask(task)() } catch { showToast(error.localizedDescription) }
            }
            if let tag = session.pendingTag, tag.note == document.id {
                session.pendingTag = nil
                do { try prepareTag(tag)() } catch { showToast(error.localizedDescription) }
            }
        }
    }

    private func editorDidDisappear() {
        transferTicket = nil
        mergeTicket = nil
        cancelLinkReloads()
        cellTitleRequest = nil
        recordSession?.cancelCaptureRequest()
        recordSession?.flush = nil
        let retired = railBridge?.lease.retired == true
        if let bridge = railBridge, bridge.session.editors[bridge.role]?.lease === bridge.lease {
            if !retired { checkpointNavigation() }
            bridge.session.editors[bridge.role] = nil
        }
        closeDirect()
        editWarning = nil
        clearImagePreview()
        if !retired {
            textFlushBox.flush?()
            finishCellHistory()
            persistSessionUndoToCommandBus(for: textDocSessionID ?? document.id)
        }
        endRangeDrag()
        clearTablePreview()
        // A direct lift is released by its Surface. The peer pane may
        // still have an active sweep, table range or image adjustment.
        textFlushBox.imageDrag.end()
        textFlushBox.tableDrag.end()
        textFlushBox.rangeDrag.end()
        isMultiSelectCellMode = false
        if !settings.keepScreenAwake {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        if !retired && (textDocSessionID == nil || textDocSessionID == document.id) {
            if recordSession == nil { TextTaskAlerts.shared.changed(document) }
            onSaveDocument(document)
            ocrIndexer?.indexEntireDocument(document)
        }
    }

    private func resetForDocumentChange() {
        transferTicket = nil
        mergeTicket = nil
        cancelLinkReloads()
        cellTitleRequest = nil
        invalidateFile()
        taskCompletionNotice = nil
        viewerFollowup = nil
        viewerImageTarget = nil
        markupImageTarget = nil
        captionImageTarget = nil
        renameFileTarget = nil
        renameFileDraft = ""
        quickLookTarget = nil
        audioSnapshotBeforeQuickLook = nil
        sketchTicket = nil
        exportSource = nil
        mentionEdit = nil
        emojiEdit = nil
        tagEdit = nil
        swapTag = nil
        tagNames.removeAll()
        loadedTagNames = false
        cellPages = DocsCellPages(document)
        cellOrigins.removeAll()
        insertionReveal = nil
        failedInstallation = nil
        markdownPicker = nil
        pickedMarkdown = nil
        readingMarkdown = nil
        pendingMarkdownReview = nil
        stagedMarkdownImport = nil
        if let pending = textFlushBox.pendingBody, pending.owner != document.id {
            textFlushBox.pendingBody = nil
            textFlushBox.insertedCaret = nil
            retryInstallation &+= 1
        }
        collectionHistory = nil
        recordDestination = nil
        lastRecord = nil
        recordReturn = nil
        collectionMeasuredHeights.removeAll()
        cellSlashSession = nil
        gridPositions = DocsGridPositions()
        closeDirect()
        editWarning = nil
        styleTarget = nil
        showDocsFormatting = false
        inlineRequest = nil
        clearImagePreview()
        clearTablePreview()
        resetInsert()
        blockMenuTarget = nil
        blockSession = nil
        foldedBlocks.removeAll()
        route = DocsPageRoute()
        pageRows = []
        hiddenObjects = []
        sectionGuides = []
        mediaHeights = [:]
        fileLayouts = [:]
        captionHeights = [:]
        replacementPhoto = nil
        parentPositions = [:]
        parentNames = [:]
        pageAdvance = nil
        pageReturn = nil
        pageLanding = nil
        cardRequest = nil
        pageDraft = nil
        textFlushBox.pinnedJump = nil
    }

    // MARK: - View Modes (Pageless / Pages / Reading), Zoom & Outline

    func docsNavigationBridge(_ bridge: DocsSplitBridge) -> Self {
        var copy = self
        copy.railBridge = bridge
        return copy
    }

    private var railHasDraft: Bool {
        pageDraft != nil || formulaDraft != nil || editingTableCell != nil ||
        recordDestination != nil || insertRequest != nil || pendingMediaRequest != nil ||
        imagePreview != nil || tablePreview != nil || blockSession != nil ||
        advancedTarget != nil || cardRequest != nil || inlineRequest != nil ||
        collectionRequest != nil || showQuickTaskComposer || isTextDocRangeDragActive ||
        captionImageTarget != nil || showAddLinkSheet || insertVisible || docsFormula != nil ||
        blockJump?.address.noteID == document.id
    }

    private func registerRailEditor() {
        guard let bridge = railBridge else { return }
        let box = textFlushBox
        if let previous = bridge.session.editors[bridge.role], previous.lease !== bridge.lease {
            bridge.session.retire(bridge.role)
        }
        let root = document.id
        let page = $route
        let revision = $externalDocumentUndoNonce
        let visible = $showOutlinePanel
        let selection = $railMode
        let sidebar = Binding<DocsRailMode?>(
            get: { visible.wrappedValue ? selection.wrappedValue : nil },
            set: { mode in
                if let mode { selection.wrappedValue = mode }
                visible.wrappedValue = mode != nil
            }
        )
        bridge.session.editors[bridge.role] = .init(
            id: root, hasDraft: railHasDraft, sidebar: classicToolbars ? nil : sidebar, lease: bridge.lease,
            location: { [weak box] in
                (page.wrappedValue.path, revision.wrappedValue, box?.navigationEdit?() ?? 0)
            },
            prepareTask: { task in try preparePlannedTask(task) },
            planningNote: {
                guard let snap = box.snapshot?(), snap.noteID == root else { return nil }
                var note = document
                note.richBodyPlainText = snap.rich.string
                note.textBlocks = snap.index.blocks
                return note
            },
            dailyExport: { [weak box] in
                guard let box, !box.submitting, box.pendingBody == nil,
                      !railHasDraft, recordSession == nil, document.id == root, textDocSessionID == root,
                      let snapshot = box.snapshot?(), snapshot.noteID == root,
                      TextBlockRTF.prepare(snapshot.rich).1.utf16.elementsEqual(document.richBodyPlainText.utf16),
                      document.textBlocks == nil || document.textBlocks == snapshot.index.blocks,
                      let source = DocsExportSource(document: document, snapshot: snapshot, route: DocsPageRoute())
                else { throw DocsDailyExport.Failure.changed }
                return source
            },
            quickIndex: { folder in liveQuickIndex(folder: folder) },
            backlinks: { [weak box] destination, page in
                guard let snap = box?.snapshot?(), snap.noteID == root, document.id == root,
                      document.deletedAt == nil else { return nil }
                return TextBlockBacklink.rows(owner: root, title: document.title, rich: snap.rich,
                    index: snap.index, to: destination, page: page)
            },
            prepareTag: { location in try prepareTag(location) },
            checkpoint: {
                finishCellHistory()
                checkpointNavigation()
                persistSessionUndoToCommandBus(for: root)
            },
            flush: { [weak box] in
                guard let box, !box.submitting, box.pendingBody == nil else { return false }
                return box.flushForNavigation?() == true
            }
        )
        railMode = bridge.session.modes[bridge.role] ?? .folders
    }

    private func refreshRailNotes(preparingQuick: Bool = false) {
        var indexed = NoteCardSummary.latestByID(textSummaries)
        for item in railBridge?.currentNotes ?? [] where indexed[item.id]?.deletedAt == nil {
            indexed[item.id] = item
        }
        if indexed[document.id]?.deletedAt == nil { indexed[document.id] = NoteCardSummary(from: document) }
        railNotes = indexed.values.filter { $0.deletedAt == nil }.sorted {
            $0.modifiedAt == $1.modifiedAt ? $0.id.uuidString < $1.id.uuidString : $0.modifiedAt > $1.modifiedAt
        }
        if railMode == .folders || folderSheet != nil || preparingQuick {
            railFolders = DocsFolders(folderSource, notes: railNotes)
            let valid = Set(railFolders.byID.keys)
            let removed = tabs.open.contains { !valid.contains($0) }
            if !textSummaries.isEmpty {
                updateTabs { $0.prune(valid: valid) }
                if removed { showToast("Unavailable tabs were removed") }
            }
        }
    }

    private var tabs: DocsTabHistory {
        guard let data = railBridge?.tabData.wrappedValue,
              let list = try? JSONDecoder().decode(DocsTabHistory.self, from: data) else { return DocsTabHistory() }
        return list
    }

    private func updateTabs(_ update: (inout DocsTabHistory) -> Void) {
        guard let bridge = railBridge, !classicToolbars else { return }
        let original = tabs
        var list = original
        update(&list)
        if list != original, let encoded = try? JSONEncoder().encode(list) { bridge.tabData.wrappedValue = encoded }
    }

    private var currentFind: DocsFindState {
        DocsFindState(query: searchQuery, replacement: replaceQuery, match: activeSearchMatch, options: findOptions)
    }

    private func reinstateFind(_ state: DocsFindState) {
        restoredFind = state.query.isEmpty ? nil : state
        findOptions = state.options
        searchQuery = state.query
        replaceQuery = state.replacement
        activeSearchMatch = state.match
    }

    private func checkpointNavigation() {
        guard let bridge = railBridge, !classicToolbars, !bridge.lease.retired,
              let owner = textDocSessionID, owner == document.id else { return }
        var state = DocsNavigationState(memory: railMemory, tab: inspectorTab, find: currentFind,
                                        route: route, parents: parentPositions, cells: cellOrigins,
                                        history: inspectorHistory)
        if let body = textFlushBox.activeView {
            state.position = DocsPagePosition(note: owner, block: route.current ?? owner,
                                              body: body, index: textFlushBox.snapshot?()?.index)
        }
        bridge.session.cache[owner] = state
        updateTabs { $0.remember(owner, path: route.path) }
    }

    private func restoreRailTab() {
        guard !classicToolbars, railBridge != nil, document.deletedAt == nil,
              document.id != restoredTab else { return }
        restoredTab = document.id
        let id = document.id
        let history = tabs
        updateTabs { $0.visit(id) }
        // An explicit incoming task or deep link takes precedence over a remembered child.
        if var saved = railBridge?.session.cache[id] {
            let index = TextBlockIndex(document.richBodyPlainText, saved: document.textBlocks)
            let missing = saved.reconcile(with: index)
            railMemory = saved.memory
            inspectorTab = saved.tab
            reinstateFind(saved.find)
            parentPositions = saved.parents
            cellOrigins = saved.cells
            inspectorHistory = saved.history
            route = saved.route
            if let jump = blockJump, jump.address.noteID == id {
                route.reveal(jump.address.blockID, in: index, enter: true)
            } else if missing {
                showToast("Saved page unavailable. Opened its nearest available parent.")
                updateTabs { $0.remember(id, path: route.path) }
            } else if let position = saved.position {
                textFlushBox.restorePosition = (position, route)
            }
            return
        }
        if let jump = blockJump, jump.address.noteID == id {
            route.reveal(jump.address.blockID, in: TextBlockIndex(document.richBodyPlainText, saved: document.textBlocks),
                         enter: true)
            return
        }
        guard let saved = history.paths[id]?.last else { return }
        route = history.restoredRoute(for: document)
        if route.current != saved {
            updateTabs { $0.remember(id, path: route.path) }
            showToast("Saved page unavailable. Opened its nearest available parent.")
        }
    }

    private var folderPreferences: Binding<DocsFolderPreferences> {
        Binding(get: {
            if let data = folderPreferenceData,
               let saved = try? JSONDecoder().decode(DocsFolderPreferences.self, from: data) { return saved }
            var initial = DocsFolderPreferences()
            if !showRailFavorites { initial.hidden.insert(.starred) }
            return initial
        }, set: { preferences in
            if let data = try? JSONEncoder().encode(preferences) { folderPreferenceData = data }
        })
    }

    private var folderBrowser: some View {
        let peer = railBridge.flatMap { $0.role == .primary ? $0.secondary : $0.primary }
        return DocsFolderBrowser(
            folders: railFolders, palette: palette, tabs: tabs, current: document.id, peer: peer,
            child: route.current.map(pageName), preferences: folderPreferences.wrappedValue,
            writable: !docViewMode.isReadOnly && railBridge != nil,
            state: $folderState, position: $railMemory.folderRow, present: presentFolder,
            tasks: { add in
                if add {
                    guard !railHasDraft else { showToast(DocsNavigationError.pending.localizedDescription); return }
                    closeRail()
                    showQuickTaskComposer = true
                } else {
                    inspectorTab = .tasks
                    selectRail(.documents)
                }
            },
            open: { id in
                do { try openRailDocument(id) } catch { showToast(error.localizedDescription) }
            }, close: closeRailTab, change: folderPublisher == nil ? nil : changeFolderDoc,
            share: reviewFolderDoc,
            canExport: canExportFolders
        )
    }

    private func backlinkFooter(_ page: UUID) -> some View {
        DocsBacklinkFooter(store: store, summaries: textSummaries, destination: document.id, page: page,
            live: { backlinkOwners(page: page) },
            showAll: {
                guard openedPage == page, ownsActivePane else { return }
                findLinks = nil
                showBlockBacklinks = true
            }, open: { address in
                guard ownsActivePane, openedPage == page, textDocSessionID == document.id,
                      !railHasDraft, textFlushBox.flushForNavigation?() == true else {
                    showToast(DocsNavigationError.pending.localizedDescription)
                    return
                }
                textFlushBox.endEditGroup?()
                if address.noteID == document.id { revealBlock(address.blockID, fromInspector: true) }
                else { openBlock?(address) }
            })
            .id(TextBlockAddress(noteID: document.id, blockID: page))
    }

    private func backlinkOwners(page: UUID?) -> DocsBacklinkOwners {
        guard let bridge = railBridge else { return DocsBacklinkOwners() }
        var result = DocsBacklinkOwners(mounted: folderMounts(bridge))
        for editor in bridge.session.editors.values where !editor.lease.retired {
            result.rows[editor.id] = editor.backlinks?(document.id, page)
        }
        return result
    }

    private func folderMounts(_ bridge: DocsSplitBridge) -> Set<UUID> {
        var ids = Set([bridge.primary, bridge.secondary].compactMap { $0 })
        for editor in bridge.session.editors.values where !editor.lease.retired { ids.insert(editor.id) }
        return ids
    }

    private func reviewFolderDoc(_ note: NoteCardSummary) {
        guard ownsActivePane, !railHasDraft, exportSource == nil, document.id == textDocSessionID,
              let bridge = railBridge, bridge.session.active == nil, railFolders.byID[note.id] == note else {
            showToast(DocsNavigationError.changed.localizedDescription)
            return
        }
        if note.id == document.id { reviewDocsExport(); return }
        do {
            exportSource = try DocsExportSource.folder(note, mounted: folderMounts(bridge), store: store)
        } catch {
            showToast("Couldn’t review this Doc. Check pending saves or open it in its own pane.")
        }
    }

    private func exportReview(_ source: DocsExportSource) -> some View {
        let directory = source.folderCard.map { store.assetDirectory(for: $0.id) } ?? assetDirectory
        return DocsExportSheet(source: source, store: store.collections, assetDirectory: directory,
            validateDelivery: {
                guard source.folderCard != nil else { return }
                guard let bridge = railBridge else { throw DocsNavigationError.changed }
                try source.validateFolderDelivery(mounted: folderMounts(bridge), store: store)
            }, isCurrent: {
                guard ownsActivePane, exportSource?.id == source.id, document.id == textDocSessionID else { return false }
                if let card = source.folderCard {
                    guard let bridge = railBridge, bridge.session.active == nil else { return false }
                    return !folderMounts(bridge).contains(card.id) && railFolders.byID[card.id] == card
                }
                return source.matches(document, origin: insertionOrigin, revision: externalDocumentUndoNonce)
            })
    }

    private func changeFolderDoc(_ note: NoteCardSummary, change: DocsFolderChange) {
        guard ownsActivePane, !docViewMode.isReadOnly, !railHasDraft,
              let bridge = railBridge, bridge.session.active == nil, let folderPublisher,
              document.id == textDocSessionID, railFolders.byID[note.id] == note else {
            showToast(DocsNavigationError.changed.localizedDescription)
            return
        }
        if note.id == document.id {
            // Publish through the same host used by Quick Entry. The secondary
            // pane's normal typing save updates its file but not the Library card.
            guard case .favorite(let enabled) = change, let publish = publishBoard,
                  bridge.session.editors[bridge.role]?.lease === bridge.lease,
                  document.layoutMode == .textDocument, document.deletedAt == nil,
                  document.isPrivateDocBoard != true, document.isFavorite == note.isFavorite,
                  enabled != note.isFavorite, textFlushBox.pendingBody == nil,
                  textFlushBox.flushForNavigation?() == true,
                  document.id == note.id, document.isFavorite == note.isFavorite else {
                showToast(DocsNavigationError.pending.localizedDescription)
                return
            }
            document.isFavorite = enabled
            publish(document)
            refreshRailNotes()
            return
        }
        var mounted = Set([bridge.primary, bridge.secondary].compactMap { $0 })
        for editor in bridge.session.editors.values where !editor.lease.retired { mounted.insert(editor.id) }
        do {
            try folderPublisher(note, change, mounted)
            if case .trash = change {
                updateTabs { $0.forget(note.id) }
                showToast("Moved to Library Trash")
            }
        } catch {
            showToast("Couldn’t update this Doc. Check for pending saves and reopen the sidebar.")
        }
    }

    private func openRailDocument(_ id: UUID) throws {
        guard let bridge = railBridge, document.id == textDocSessionID,
              railFolders.byID[id] != nil else { throw DocsNavigationError.unavailable }
        let action = DocsNavigationAction.browse(id, from: bridge.role, primary: bridge.primary, secondary: bridge.secondary)
        if case .replace(let role, _) = action {
            do {
                try bridge.perform(.openDoc(role, id))
            } catch DocsNavigationError.unavailable {
                railNotes.removeAll { $0.id == id }
                railFolders = DocsFolders(folderSource, notes: railNotes)
                updateTabs { $0.forget(id) }
                throw DocsNavigationError.unavailable
            }
        } else {
            guard bridge.currentNotes.contains(where: { $0.id == id && $0.isTextDocument && $0.deletedAt == nil })
            else { throw DocsNavigationError.unavailable }
            try bridge.perform(action)
        }
        updateTabs { $0.visit(id) }
        closeRail()
    }

    private func closeRailTab(_ id: UUID) {
        guard let bridge = railBridge, document.id == textDocSessionID else { return }
        if id == document.id {
            let occupied = Set([bridge.primary, bridge.secondary].compactMap { $0 })
            guard let replacement = tabs.replacement(excluding: occupied) else {
                showToast("Open another Doc first, or use Back or Close Split.")
                return
            }
            do { try openRailDocument(replacement) }
            catch { showToast(error.localizedDescription); return }
        } else if id == bridge.primary || id == bridge.secondary {
            return
        }
        updateTabs { $0.close(id) }
    }

    private var quickEligible: Bool {
        !classicToolbars && railBridge != nil && railBridge?.lease.retired != true &&
        document.id == textDocSessionID && !railHasDraft && directLayout == nil &&
        !isTitleFocused && !showCalculator && !showDocsFormatting && !showPageInfo &&
        !showDailyNotes && !showBlockBacklinks && sketchTicket == nil && fileTicket == nil &&
        folderSheet == nil && swapTag == nil && styleTarget == nil && taskTarget == nil &&
        blockMenuTarget == nil && !showHeadingOutlineCard && activeTappedLinkURL == nil && !showFontPicker && !showMultiCellFillPopover &&
        exportSource == nil && !showingInsertPicker && !imageTransformActive &&
        !tableTransformActive && textFlushBox.activeView?.markedTextRange == nil
    }

    private func liveQuickIndex(folder: String) -> DocsQuickIndex {
        var result = DocsQuickIndex()
        guard let snap = textFlushBox.snapshot?(), snap.noteID == document.id else {
            result.skipped = 1
            return result
        }
        var current = document
        current.richBodyPlainText = snap.rich.string
        current.textBlocks = snap.index.blocks
        result.add(current, folder: folder, rich: snap.rich)
        return result
    }

    private func quickPalette(tag: String?, operation: UUID) -> some View {
        let session = railBridge?.session
        return DocsQuickOpen(folders: railFolders, store: store, primary: railBridge?.primary,
                             secondary: railBridge?.secondary, recent: session?.recentTargets ?? [], tag: tag, seed: quickSeed,
                             live: {
            var result = [UUID: DocsQuickIndex]()
            guard let session else { return result }
            for editor in session.editors.values where !editor.lease.retired {
                guard let note = railFolders.byID[editor.id] else { continue }
                result[editor.id] = editor.quickIndex?(railFolders.path(note))
            }
            return result
        }, choose: { target in
            try checkFolderOperation(operation)
            try chooseQuickTarget(target)
            quickReturn = nil
        }, contentOwners: { planningOwners }, chooseContent: { hit, query, views in
            try checkFolderOperation(operation)
            try openContentHit(hit, query: query, views: views)
            quickReturn = nil
        })
    }

    private func openContentHit(_ hit: DocsContentSearch.Hit, query: DocsSearchQuery,
                                views: [DocsContentSearch.ViewFields]) throws {
        guard let bridge = railBridge, blockJump == nil, railFolders.byID[hit.id] != nil,
              let card = NoteCardSummary.latestByID(bridge.currentNotes)[hit.id],
              card.isTextDocument, card.deletedAt == nil else { throw DocsNavigationError.changed }
        let current: VeritasDocument
        if let editor = bridge.session.editors.values.first(where: { $0.id == hit.id && !$0.lease.retired }) {
            guard !editor.hasDraft, let live = editor.planningNote?() else { throw DocsNavigationError.pending }
            current = live
        } else {
            guard hit.id != bridge.primary && hit.id != bridge.secondary else { throw DocsNavigationError.pending }
            current = try store.loadDocument(id: hit.id)
        }
        try DocsContentSearch.validate(hit, query: query, current: current, views: views)
        guard let block = hit.block else { try chooseQuickTarget(.root(hit.id)); return }
        let address = TextBlockAddress(noteID: hit.id, blockID: block)
        if hit.id == document.id, hit.relative != nil {
            let occurrence = try DocsContentSearch.Occurrence(hit: hit, note: current)
            guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == hit.id,
                  let highlight = occurrence.resolve(hit.id, index: snapshot.index, text: snapshot.rich.string as NSString)
            else { throw DocsNavigationError.changed }
            revealBlock(block, fromInspector: true, highlightRange: highlight)
            if blockJump?.address == address { blockJump?.contentOccurrence = occurrence }
            closeRail()
            bridge.session.visited(.page(address))
        } else {
            guard bridge.session.contentOccurrence == nil else { throw DocsNavigationError.pending }
            if hit.relative != nil {
                bridge.session.contentOccurrence = try DocsContentSearch.Occurrence(hit: hit, note: current)
            }
            defer { bridge.session.contentOccurrence = nil }
            try chooseQuickTarget(.page(address))
        }
    }

    private func chooseQuickTarget(_ target: DocsQuickTarget) throws {
        guard let bridge = railBridge else { throw DocsNavigationError.changed }
        switch target {
        case .root(let id):
            try openRailDocument(id)
        case .page(let address):
            guard railFolders.byID[address.noteID] != nil else { throw DocsNavigationError.unavailable }
            if address.noteID == document.id {
                guard textFlushBox.snapshot?()?.index.location(of: address.blockID) != nil else {
                    throw DocsNavigationError.missingBlock
                }
                revealBlock(address.blockID, fromInspector: true)
            } else {
                try bridge.perform(.block(bridge.role, address))
            }
            closeRail()
        case .tag(let location):
            guard railFolders.byID[location.note] != nil else { throw DocsNavigationError.unavailable }
            if let (side, editor) = bridge.session.editors.first(where: { $0.value.id == location.note }) {
                guard !editor.hasDraft, let prepare = editor.prepareTag else { throw DocsNavigationError.pending }
                let reveal = try prepare(location)
                try bridge.perform(.focus(side))
                reveal()
            } else {
                try bridge.perform(.tag(bridge.role, location))
            }
            closeRail()
        case .folder(let id):
            let key = DocsFolders.Location.subject(id)
            guard let row = railFolders.row(key) else { throw DocsNavigationError.unavailable }
            folderState.selected = key
            var next: DocsFolders.Row? = row
            while let item = next {
                folderState.expanded.insert(item.id)
                next = item.parent.flatMap { railFolders.row($0) }
            }
            railMemory.folderRow = "folder-\(key)"
            quickView = .folders
        case .view(let view):
            quickView = view
        }
        bridge.session.visited(target)
    }

    private func finishFolder() {
        quickSeed = ""
        let origin = folderOrigin
        folderOrigin = nil
        let pending = quickView
        quickView = nil
        let restore = quickReturn
        quickReturn = nil
        guard let bridge = railBridge, let origin,
              origin == bridge.session.origin(bridge.role, focus: bridge.focus()) else { return }
        if let pending {
            if pending != .calendar { focusRequested = false }
            switch pending {
            case .home:
                folderState.selected = nil
                railMemory.folderRow = "quick"
                selectRail(.folders)
            case .all: presentFolder(.all)
            case .starred: presentFolder(.starred)
            case .closed: presentFolder(.recentlyClosed)
            case .newTab: presentFolder(.chooser)
            case .folders: selectRail(.folders)
            case .split: selectRail(.split)
            case .calendar: presentFolder(.calendar)
            case .contents, .tasks, .attachments, .find:
                switch pending {
                case .tasks: inspectorTab = .tasks
                case .attachments: inspectorTab = .attachments
                case .find: inspectorTab = .find
                default: inspectorTab = .contents
                }
                selectRail(.documents)
            }
        } else if let restore, let body = textFlushBox.activeView,
                  restore.selection.location != NSNotFound, NSMaxRange(restore.selection) <= body.textStorage.length {
            if restore.keyboard { _ = resumeBody(body, at: restore.selection) }
            else { body.selectedRange = restore.selection }
        }
    }

    private func prepareTag(_ location: DocsTagLocation) throws -> () -> Void {
        guard !railHasDraft, blockJump == nil, railBridge?.lease.retired != true,
              let snap = textFlushBox.snapshot?(), snap.noteID == location.note,
              let token = location.resolve(DocsInlineTags.scan(snap.rich.string, index: snap.index, rich: snap.rich),
                                           text: snap.rich.string)
        else { throw DocsNavigationError.missingBlock }
        return {
            textFlushBox.restorePosition = nil
            textFlushBox.restoreTag = location
            revealBlock(token.block, fromInspector: true)
        }
    }

    private var cleanSwapName: String {
        String(swapName.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" }))
    }

    private func inlineTagBar(_ edit: DocsTagEdit) -> some View {
        let names = tagNames.union(folderPreferences.wrappedValue.pins.filter(DocsInlineTags.valid))
        let matches = names
            .filter { DocsTagToken.normalize($0).hasPrefix(edit.token.key) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return DocsTagBar(edit: edit, suggestions: Array(matches.prefix(12)), readOnly: docViewMode.isReadOnly,
                          go: { presentFolder(.tag(edit.token.name)) },
                          swap: { swapName = edit.token.name; swapTag = edit; tagEdit = nil },
                          apply: { name in applyTag(edit, name: name) },
                          close: { tagEdit = nil })
            .task(id: edit.tapped) {
                guard !edit.tapped else { return }
                let existing = liveQuickIndex(folder: "").names
                tagNames.formUnion(existing.filter { $0 != edit.token.name })
                guard !loadedTagNames else { return }
                let cards = Array(NoteCardSummary.latestByID(textSummaries).values)
                let index = await DocsQuickIndex.build(cards: cards, paths: [:], store: store, excluding: [document.id])
                guard !Task.isCancelled, document.id == edit.owner else { return }
                tagNames.formUnion(index.names)
                loadedTagNames = true
            }
    }

    private func applyTag(_ edit: DocsTagEdit, name: String) {
        tagEdit = nil
        guard !docViewMode.isReadOnly, !classicToolbars, document.id == edit.owner,
              let body = textFlushBox.activeView as? WordUndoTextView,
              body.replaceTag?(edit, name) == true else {
            showToast("This tag changed. Select it again.")
            return
        }
        tagNames.insert(name)
    }

    private func presentFolder(_ sheet: DocsFolderSheet) {
        guard folderSheet == nil, !classicToolbars else { return }
        switch sheet {
        case .quick, .tag, .entry:
            guard quickEligible else { return }
            if case .entry = sheet {
                guard !docViewMode.isReadOnly, textFlushBox.flushForNavigation?() == true else { return }
            }
            if let body = textFlushBox.activeView {
                quickReturn = (body.selectedRange, body.isFirstResponder)
            }
            mentionEdit = nil
            emojiEdit = nil
            tagEdit = nil
            refreshRailNotes(preparingQuick: true)
        case .calendar, .export:
            refreshRailNotes(preparingQuick: true)
        default: break
        }
        if let bridge = railBridge {
            onOrganizeBlocks()
            folderOrigin = bridge.session.origin(bridge.role, focus: bridge.focus())
        }
        folderOperation = UUID()
        folderSheet = sheet
    }

    private func checkFolderOperation(_ operation: UUID) throws {
        guard folderSheet != nil, operation == folderOperation, let bridge = railBridge,
              let origin = folderOrigin, !bridge.lease.retired,
              origin == bridge.session.origin(bridge.role, focus: bridge.focus()) else {
            throw DocsNavigationError.changed
        }
    }

    private var canExportFolders: Bool {
        railBridge != nil && !store.isRecordDraft && recordSession == nil
    }

    private func batchExportOwners(_ operation: UUID) throws -> DocsDailyExport.Owners {
        try checkFolderOperation(operation)
        guard let bridge = railBridge else { throw DocsDailyExport.Failure.changed }
        return DocsDailyExport.Owners(mounted: folderMounts(bridge)) { id in
            try checkFolderOperation(operation)
            let editors = bridge.session.editors.values.filter { !$0.lease.retired && $0.id == id }
            guard editors.count == 1, let editor = editors.first, !editor.hasDraft,
                  let read = editor.dailyExport else { throw DocsDailyExport.Failure.changed }
            return try read()
        }
    }

    @ViewBuilder private func folderPresentation(_ sheet: DocsFolderSheet, operation: UUID) -> some View {
        switch sheet {
        case .customize:
            DocsFolderCustomize(preferences: folderPreferences)
        case .create(let destination):
            DocsNewDocumentSheet(destination: destination, folders: railFolders) { request in
                guard let bridge = railBridge, document.id == textDocSessionID, !docViewMode.isReadOnly else {
                    throw DocsNavigationError.changed
                }
                try checkFolderOperation(operation)
                try bridge.perform(.create(bridge.role, request))
                closeRail()
            }
        case .entry:
            DocsQuickEntry(folders: railFolders, store: store, current: document.id, startPage: openedPage,
                           currentPages: { liveQuickIndex(folder: "").rows }) { target, payload, template in
                try captureEntry(target, payload, template, operation: operation)
            }
        case .calendar:
            DocsCalendarView(store: store, summaries: railFolders.docs, subject: document.subjectId,
                             paper: document.paperColor, narrow: settings.narrowMargins,
                             openDaily: { note, creating in
                                 try checkFolderOperation(operation)
                                 if creating {
                                     guard !docViewMode.isReadOnly, let openDaily,
                                           textFlushBox.flushForNavigation?() == true else { throw DocsNavigationError.changed }
                                     try openDaily(note, true)
                                 } else { try openRailDocument(note.id) }
                             }, openTaskSource: { _, _ in }, browseTask: { row in
                                 guard blockJump == nil else { throw DocsNavigationError.pending }
                                 try checkFolderOperation(operation)
                                 try openPlannedTask(row)
                             }, capture: calendarCapture(operation), live: planningOwners, pane: railBridge?.role,
               exportOwners: { try batchExportOwners(operation) })
        case .export(let root):
            DocsFolderExportSheet(store: store, selection: {
                try checkFolderOperation(operation)
                guard canExportFolders else { throw DocsFolderExport.Failure.changed }
                return try DocsFolderExport(railFolders, root: root)
            }, owners: { try batchExportOwners(operation) })
        case .quick:
            quickPalette(tag: nil, operation: operation)
        case .tag(let name) where DocsInlineTags.valid(name):
            quickPalette(tag: name, operation: operation)
        case .tag, .chooser, .all, .starred, .recentlyClosed:
            DocsFolderPicker(sheet: sheet, folders: railFolders, recent: tabs.closed, store: store,
                             open: { id in
                                 try checkFolderOperation(operation)
                                 try openRailDocument(id)
                             })
        }
    }

    private func selectRail(_ mode: DocsRailMode) {
        if let bridge = railBridge, let editor = bridge.session.editors[bridge.role],
           editor.lease === bridge.lease, editor.id == document.id, let sidebar = editor.sidebar {
            bridge.session.modes[bridge.role] = mode
            withAnimation(showOutlinePanel ? nil : selectionMotion) { sidebar.wrappedValue = mode }
        } else {
            railMode = mode
            withAnimation(selectionMotion) { showOutlinePanel = true }
        }
    }

    private func closeRail() {
        textFlushBox.capturePin?()
        withAnimation(selectionMotion) { showOutlinePanel = false }
    }

    private func navigateRail(_ action: DocsNavigationAction) {
        guard let bridge = railBridge, document.id == textDocSessionID else { return }
        do {
            try bridge.perform(action)
            closeRail()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private var railMenu: some View {
        DocsRailMenu(mode: railMode, select: selectRail,
                     enableFocus: docViewMode.isReadOnly ? nil : { handleShortcut(.focus) },
                     pages: { presentBlocks() }, customize: { presentFolder(.customize) })
    }

    private var railButton: some View {
        HStack(spacing: 0) {
            docsButton(showOutlinePanel ? "Hide sidebar" : "Show sidebar", "sidebar.left") {
                if showOutlinePanel { closeRail() } else { selectRail(railMode) }
            }
            .foregroundStyle(showOutlinePanel ? palette.accentBlue : palette.primaryText)
            .contextMenu { railMenu }
            .accessibilityIdentifier("docs.sidebar.toggle")
            .accessibilityAction(named: "Folders") { selectRail(.folders) }
            .accessibilityAction(named: "Documents") { selectRail(.documents) }
            .accessibilityAction(named: "Split") { selectRail(.split) }
            if showOutlinePanel {
                Menu { railMenu } label: {
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        .frame(width: 30, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Sidebar modes")
                .accessibilityValue(railMode.title)
            }
        }
    }

    private var outlineBinding: Binding<Bool> {
        Binding(get: { showOutlinePanel && (classicToolbars || (railMode == .documents && inspectorTab == .contents)) },
                set: { visible in
                    if classicToolbars { showOutlinePanel = visible }
                    else if visible { inspectorTab = .contents; selectRail(.documents) }
                    else { closeRail() }
                })
    }

    private func railInset(_ width: CGFloat) -> CGFloat {
        guard !classicToolbars, showOutlinePanel, !writingFocus else { return 0 }
        return DocsRailLayout(paneWidth: width).inset
    }

    private func modernInspectorOverlay(areaWidth: CGFloat) -> some View {
        let layout = DocsRailLayout(paneWidth: areaWidth)
        return ZStack(alignment: .leading) {
            if !layout.docked {
                Color.black.opacity(0.28)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: closeRail)
            }
            DocsNavigationRail(mode: railMode, select: selectRail, palette: palette,
                               notes: railNotes, bridge: railBridge, navigate: navigateRail, close: closeRail,
                               memory: $railMemory, folders: { folderBrowser }) {
                railInspector(docked: layout.docked)
            }
            .frame(width: layout.width)
            .frame(maxHeight: .infinity)
            .shadow(color: .black.opacity(layout.docked ? 0 : 0.24), radius: 18, x: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear { refreshRailNotes() }
        .onChange(of: textSummaries) { _, _ in refreshRailNotes() }
        .onChange(of: folderSource) { _, _ in refreshRailNotes() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshRailNotes()
        }
        .onChange(of: railBridge?.secondary) { _, _ in refreshRailNotes() }
        .onChange(of: railBridge?.primary) { _, _ in refreshRailNotes() }
        .onChange(of: railMode) { _, new in
            if new != .documents { refreshRailNotes() }
        }
        .transition(reduceSelectionMotion ? .identity : .move(edge: .leading).combined(with: .opacity))
        .zIndex(52)
    }

    private func railInspector(docked: Bool) -> some View {
        let cellList: [DocsCellPages.Entry] = cellPages?.entries ?? []
        let displayed = textFlushBox.snapshot?()
        let displayedBoards = document.docsPrivateBoards ?? []
        return DocsInspectorSidebar(
            document: document,
            snapshot: displayed,
            headings: detectedHeadings,
            cellPages: cellList,
            palette: palette,
            readOnly: docViewMode.isReadOnly,
            activeTab: $inspectorTab,
            searchQuery: $searchQuery,
            options: $findOptions, page: openedPage, store: store,
            libraryAvailable: quickEligible,
            librarySearch: {
                guard quickEligible else { return }
                quickSeed = searchQuery
                presentFolder(.quick)
            },
            backlinkSearch: {
                findLinks = currentFind
                showBlockBacklinks = true
            },
            activateMatch: { id, requested in
                guard blockJump == nil, let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
                      snapshot.index.location(of: id) != nil else {
                    showToast("This block is no longer available.")
                    return
                }
                var highlight: NSRange?
                if requested.length > 0 {
                    guard let displayed,
                          let range = findOptions.relocated(requested, block: id, from: displayed, to: snapshot,
                                                           query: searchQuery, page: openedPage) else {
                        showToast("This match changed. Choose a current result.")
                        return
                    }
                    highlight = range
                    let matches = combinedSearchMatches
                    if let index = matches.firstIndex(where: { $0.bodyRange == range }) {
                        restoredFind = nil
                        activeSearchMatch = index
                        applyActiveSearchMatch(matches, navigate: false)
                    }
                } else {
                    guard let displayed,
                          findOptions.acceptsSource(id, from: displayed, boards: displayedBoards,
                                                    current: snapshot, document: document, query: searchQuery,
                                                    page: openedPage) else {
                        showToast("The source changed. Choose a current result.")
                        return
                    }
                }
                if !docked { closeRail() }
                revealBlock(id, fromInspector: true, highlightRange: highlight)
            },
            showTitle: {
                if !docked { showOutlinePanel = false }
                if let snapshot = textFlushBox.snapshot?(), let body = textFlushBox.activeView,
                   snapshot.noteID == document.id, route.current != nil {
                    let point = DocsPagePosition(note: document.id, block: snapshot.index.blocks[snapshot.caret].id,
                                                 body: body, index: snapshot.index)
                    inspectorHistory.append(.init(destination: [], route: route, position: point, find: currentFind))
                    if inspectorHistory.count > 32 { inspectorHistory.removeFirst() }
                    route.path = []
                }
                dispatchCommand(.scrollToCharLocation(0))
            },
            openRecord: { block, destination in
                guard blockJump == nil, DocsFindRecords.accepts(destination.link, at: block, in: document,
                      snapshot: textFlushBox.snapshot?(), options: findOptions, page: openedPage) else {
                    showToast("Collection moved. Refresh Find.")
                    return
                }
                if !docked { showOutlinePanel = false }
                revealBlock(block, fromInspector: true)
                if !docViewMode.isReadOnly { presentRecord(destination) }
            },
            replaceQuery: $replaceQuery,
            activeSearchMatch: $activeSearchMatch,
            searchMatchCount: searchMatchCount,
            tablePatternProblem: tablePatternProblem,
            searchStep: searchStep,
            replaceCurrent: searchReplaceCurrent,
            replaceAll: searchReplaceAll,
            jumpToHeading: { item in
                guard blockJump == nil, let snapshot = textFlushBox.snapshot?(),
                      snapshot.noteID == document.id,
                      let target = DocsInspectorProjection.outlineTarget(item.id, in: snapshot) else {
                    showToast("This heading changed. Choose a current result.")
                    return
                }
                if !docked { textFlushBox.capturePin?() }
                if target.kind == .page {
                    enterPage(target.id, fromInspector: true)
                } else {
                    revealBlock(target.id, fromInspector: true)
                }
                if !docked, blockJump?.address.blockID == target.id {
                    withAnimation(selectionMotion) { showOutlinePanel = false }
                }
            },
            jumpToBlock: { id, editTask in
                guard textFlushBox.snapshot?()?.index.location(of: id) != nil else {
                    showToast("This block is no longer available.")
                    return
                }
                if !docked {
                    textFlushBox.capturePin?()
                    withAnimation(selectionMotion) { showOutlinePanel = false }
                }
                revealBlock(id, fromInspector: true)
                if editTask && !docViewMode.isReadOnly {
                    presentTask(for: id)
                }
            },
            toggleTask: { id in
                toggleTaskInline(id)
            },
            addTask: {
                guard !docViewMode.isReadOnly else { return }
                if !docked {
                    withAnimation(selectionMotion) { showOutlinePanel = false }
                }
                showQuickTaskComposer = true
            },
            resolveAttachment: { item in
                guard blockJump == nil, let live = textFlushBox.snapshot?(),
                      let fresh = DocsInspectorProjection.currentAttachment(item, document: document, snapshot: live),
                      fresh.url != nil || fresh.kind == .audio || fresh.blockID != nil else {
                    showToast("Attachment changed or has no current destination.")
                    return nil
                }
                return fresh
            },
            openLink: { url in
                if !docked {
                    withAnimation(selectionMotion) { showOutlinePanel = false }
                }
                if let day = DocsDayLink.day(url) {
                    selectedDailyDay = day
                    showDailyNotes = true
                } else if let address = TextBlockAddress(url: url) {
                    if address.noteID == document.id { revealBlock(address.blockID, fromInspector: true) }
                    else { openBlock?(address) }
                } else {
                    activeTappedLinkURL = url
                }
            },
            openAudio: {
                if !docked { closeRail() }
                onOpenAudioSheet()
            },
            enableFocus: {
                withAnimation(selectionMotion) { focusRequested = true }
            },
            openPageInfo: { showPageInfo = true },
            close: closeRail,
            activePath: route.path,
            memory: $railMemory
        )
    }

    /// Docked heading outline (Google-Docs style) built from the same heading data the
    /// right-edge tick minimap uses, kept open instead of expanding on hover.
    private func outlineDockPanel(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.indent")
                    .foregroundStyle(palette.accentBlue)
                Text("Outline")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showOutlinePanel = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
            }
            .padding(12)

            Divider().overlay(palette.cardBorder)

            let pages: [DocsCellPages.Entry] = classicToolbars ? [] : (cellPages?.entries ?? [])
            if detectedHeadings.isEmpty && pages.isEmpty {
                Text("No headings yet. Use Heading 1–4 to build an outline.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.leading)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(pages) { page in
                            Button { enterPage(page.id) } label: {
                                Label(page.title, systemImage: "doc.text")
                                    .font(.subheadline).lineLimit(2)
                                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                    .padding(.horizontal, 12)
                            }.buttonStyle(.plain)
                        }
                        ForEach(detectedHeadings) { item in
                            Button {
                                showHeading(item)
                            } label: {
                                Text(item.title)
                                    .font(.system(
                                        size: item.level <= 2 ? 12.5 : 11.5,
                                        weight: item.level <= 2 ? .semibold : .regular
                                    ))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .padding(.leading, CGFloat(max(0, item.level - 1) * 10))
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(width: 240)
        .frame(maxHeight: 420)
        .background(palette.sidebarBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 10, x: 4, y: 3)
    }

    /// Page backgrounds share the content stride used by TextKit and object placement.
    @ViewBuilder
    private func flowingPaper(_ stage: Anchor<CGRect>?) -> some View {
        GeometryReader { geometry in
            if let stage, !flowCuts.isEmpty {
                let top = geometry[stage].minY
                let cuts = flowCuts.map { (id: $0.id, center: top + $0.center) }
                let ready = enteringBreak.flatMap { id in cuts.contains { $0.id == id } ? id : nil }
                DocsFlowPaper(boundaries: cuts, opening: enteringBreak,
                              gap: 32 * resolvedZoom, progress: openingGap)
                    .fill(paperBackgroundColor)
                    .shadow(color: .black.opacity(isPaperDark ? 0.38 : 0.13), radius: 6, y: 2)
                    // Wait for the stage anchor and the cut in this paper, including
                    // when a second break is inserted into already segmented paper.
                    .onChange(of: ready, initial: true) { _, id in
                        if let id { openBreakIfReady(id) }
                    }
            } else if hasLiveBackdrop {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(paperBackgroundColor)
                    .shadow(color: .black.opacity(isPaperDark ? 0.42 : 0.14), radius: 20, y: 6)
            }
        }
    }

    private func sheetOpeningOffset(_ index: Int) -> CGFloat {
        guard let id = enteringBreak, let anchor = anchoredYById[id], let sheets else { return 0 }
        let cut = previewCenter(.pageBreak, at: anchor) + sheets.margin
        guard CGFloat(index) * sheets.stride > cut else { return 0 }
        return -DocsPageBreakLayout.sheetGap * (1 - openingGap)
    }

    private func printLayoutBackdrop(columnWidth: CGFloat, stageHeight: CGFloat) -> some View {
        let pageWidth = columnWidth / (TextDocPageMetrics.textWidth / TextDocPageMetrics.pageWidth)
        let pageHeight = pageWidth * (TextDocPageMetrics.pageHeight / TextDocPageMetrics.pageWidth)
        let count = DocsSheetGeometry(width: columnWidth).count(stageHeight)
        return VStack(spacing: DocsPageBreakLayout.sheetGap) {
            ForEach(0..<count, id: \.self) { index in
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(isPaperDark ? Color(white: 0.17) : Color.white)
                        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                    Text("\(index + 1)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(paperSecondaryText.opacity(0.85))
                        .padding(8)
                }
                .frame(width: pageWidth, height: pageHeight)
                .offset(y: sheetOpeningOffset(index))
                .id("\(index)-\(breakMotionKey)")
            }
        }
        .frame(width: pageWidth, alignment: .top)
        .offset(x: -(pageWidth - columnWidth) * 0.5)
    }

    // MARK: - Unified Document Stage (Text + Floating/Wrapping Photos & Tables + Slash Menu)

    @ViewBuilder
    private func documentCanvasStage(scrollProxy: ScrollViewProxy, viewportHeight: CGFloat) -> some View {
        let slots = photoSlots
        let media = docsMediaProjection
        let mediaBottom = media.owned.reduce(CGFloat.zero) { bottom, item in
            guard let y = anchoredYById[item.placementID] else { return bottom }
            return max(bottom, y + mediaHeight(item))
        }
        let collectionBottom = document.collectionReferences.filter { !hiddenObjects.contains($0.id) }.map { link in
            (anchoredYById[link.id] ?? 0) + collectionDisplayHeight(for: link)
        }.max() ?? 0
        let advancedBottom = (document.textBlocks ?? []).reduce(CGFloat.zero) { bottom, block in
            guard let content = block.content, let y = anchoredYById[block.id] else { return bottom }
            return max(bottom, y + previewHeight(content))
        }
        let maxObjBottom = max(
            max(mediaBottom, max(collectionBottom, advancedBottom)),
            document.images.filter { showsObject($0.id, anchored: $0.isAnchored) }.map {
                (anchoredYById[$0.id] ?? CGFloat($0.rect.y)) + photoHeight($0, slot: slots[$0.id])
            }.max() ?? 0,
            document.tables.filter { showsObject($0.id, anchored: $0.isAnchored) }.map {
                (anchoredYById[$0.id] ?? CGFloat($0.rect.y)) + gridHeight($0)
            }.max() ?? 0
        )
        let stageHeight = sheets?.bodyHeight(max(measuredTextHeight, maxObjBottom))
            ?? max(max(460, measuredTextHeight + 80), maxObjBottom + 120)

        ZStack(alignment: .topLeading) {
            if bodyFocused && !classicToolbars && canSelectBlock && !docViewMode.isReadOnly &&
                !writingFocus && directLayout == nil && selectedTextForLink.isEmpty &&
                activeRowRect.height > 0,
               let activeBand = DocsActiveRowGeometry.band(
                   for: activeRowRect,
                   paneWidth: documentAreaWidth,
                   columnWidth: effectiveColumnWidth,
                   zoom: resolvedZoom,
                   sidebarInset: railInset(documentAreaWidth)
               ) {
                RoundedRectangle(cornerRadius: activeBand.cornerRadius, style: .continuous)
                    .fill(isPaperDark ? Color.white.opacity(0.055) : Color.black.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: activeBand.cornerRadius, style: .continuous)
                            .stroke(isPaperDark ? Color.white.opacity(0.07) : Color.black.opacity(0.06),
                                    lineWidth: 0.5 / max(0.25, resolvedZoom))
                    )
                    .frame(width: activeBand.rect.width, height: activeBand.rect.height)
                    .position(x: activeBand.rect.midX, y: activeBand.rect.midY)
                    .allowsHitTesting(false)
                    .animation(reduceSelectionMotion ? nil : .easeInOut(duration: 0.14), value: activeBand.rect)
            }

            ForEach(detectedHeadings) { h in
                Color.clear
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .position(x: 1, y: max(1, h.yOffset))
                    .id(h.id)
            }

            Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
                .position(x: 1, y: max(1, blockScrollY)).id("TextDocBlockAnchor")

            let caret = insertRequest?.insertion.slash?.caretRect ?? (insertMenu == nil ? (slashMenuState?.caretRect ?? .zero) : menuCaret)
            Color.clear.frame(width: 1, height: max(1, caret.height)).allowsHitTesting(false)
                .anchorPreference(key: DocsCaretAnchor.self, value: .bounds) { $0 }
                .position(x: max(1, caret.minX), y: caret == .zero ? max(1, activeCursorY) : caret.midY)
                .id("TextDocCaret")

            TextDocRichTextView(
                noteID: document.id,
                insertionObserver: insertionObserver,
                swipeZoom: resolvedZoom,
                isCurrent: { id, version in
                    railBridge?.lease.retired != true && document.id == id && externalDocumentUndoNonce == version
                },
                currentRoute: { route },
                retryInstallation: retryInstallation,
                reportFailure: { if failedInstallation != $0 { failedInstallation = $0 } },
                publishedBody: { data, plain, blocks in
                    document.richBodyRTFData == data && document.richBodyPlainText == plain && document.textBlocks == blocks
                },
                textBlocks: document.textBlocks,
                // Let the form relinquish its responder before revealing an insertion.
                jump: presentedInsertionID != nil && insertionJumpID == blockJump?.id ? nil : blockJump,
                currentJump: { id in
                    guard blockJump?.id == id else { return false }
                    if let delivery = insertionReveal, delivery.jump == id, !canDeliver(delivery) {
                        cancelReveal(delivery)
                        return false
                    }
                    return true
                },
                didJump: completeBlockJump,
                editingPageJump: editingPageJump,
                returningPageJump: pageReturn == nil ? nil : pageLanding,
                supersededEntry: { id in
                    guard blockJump?.id == id else { return }
                    if editingPageJump == id {
                        editingPageJump = nil
                        blockJump = nil
                    } else if pageLanding == id {
                        pageLanding = nil
                        pageReturn = nil
                        blockJump = nil
                    }
                },
                supersededBreak: { token in
                    if let reveal = insertionReveal, reveal.jump == token {
                        cancelReveal(reveal)
                    } else {
                        completeBlockJump(token, nil)
                    }
                },
                rtfData: document.richBodyRTFData,
                plainText: document.richBodyPlainText,
                isPaperDark: isPaperDark,
                pageStyle: activePageStyle,
                searchQuery: searchQuery,
                findOptions: findOptions,
                columnWidth: effectiveColumnWidth,
                sheets: sheets, firstSheetHeader: firstSheetHeader, viewportKeyboard: floatingKeyboard,
                paperInkBackground: DocsPageLayout.effectivePaperUIColor(paper: activePaperColor, style: activePageStyle),
                styleSelectionChanged: { selection in
                    if let target = styleTarget, target.selection != selection, !showDocsFormatting { closeStyle() }
                },
                mayRevealTyping: { ownsActivePane && blockJump == nil && insertionReveal == nil &&
                    !findVisible && directLayout == nil && editingTableCell == nil },
                isReadOnly: docViewMode.isReadOnly,
                spaceParagraphs: docViewMode == .pageless && !classicToolbars,
                folded: foldedBlocks.union(route.folded),
                route: route, projectsPages: projectsPages, pageRows: $pageRows, hiddenObjects: $hiddenObjects,
                sectionGuides: $sectionGuides,
                pageImages: Dictionary(uniqueKeysWithValues: document.images.filter(\.isAnchored).map { ($0.id, $0.assetFilename) }),
                pageTableIDs: Set(document.tables.filter(\.isAnchored).map(\.id)),
                pageMediaOwners: DocsPageFlow.mediaOwners(document),
                revealBlock: revealBlock,
                insertAfterSection: insertAfterSection,
                liftEmptyChild: liftEmptyChild,
                warn: { if editWarning == nil { editWarning = $0 } },
                insertBlank: insertBlank,
                exclusionRects: computeTextExclusionRects(),
                anchoredObjects: anchoredObjectSpecs,
                collectionOffsets: collectionOffsets,
                anchoredYById: $anchoredYById,
                anchorRequests: $anchorResolutionRequests,
                resolvedAnchorIndices: $resolvedAnchorIndices,
                pendingSearchCommand: $pendingSearchCommand,
                searchCommandNonce: searchCommandNonce,
                bodySearchMatches: $bodySearchMatches,
                activeBodyMatchIndex: $activeBodyMatchIndex,
                caretCharLocation: $activeCaretLocation,
                commandNonce: textCommandNonce,
                commandIsCurrent: commandOwner == document.id && commandRevision == externalDocumentUndoNonce,
                externalDocumentUndoNonce: externalDocumentUndoNonce,
                flushBox: textFlushBox,
                pendingCommand: $pendingTextCommand,
                styleSnapshot: $activeStyleSnapshot,
                measuredHeight: $measuredTextHeight,
                canUndo: $canTextUndo,
                canRedo: $canTextRedo,
                headings: $detectedHeadings,
                slashState: $slashMenuState,
                cursorY: $activeCursorY,
                activeRowRect: $activeRowRect,
                selectedTextForLink: $selectedTextForLink,
                twoFingerUndoEnabled: settings.twoFingerTapUndoEnabled,
                threeFingerRedoEnabled: settings.threeFingerTapRedoEnabled,
                isSlashMenuOpen: insertVisible,
                slashEnabled: canInsert && calculatorInsertion == nil && insertMenu == nil && insertRequest == nil && pendingMediaRequest == nil && !showAddLinkSheet,
                writingFocus: writingFocus,
                closeFloatingRail: !classicToolbars && showOutlinePanel && !writingFocus &&
                    !DocsRailLayout(paneWidth: documentAreaWidth).docked ? closeRail : nil,
                allowBlockSwipe: canSelectBlock && !classicToolbars && !docViewMode.isReadOnly,
                directSelectionID: { directLayout?.id },
                reflowSelection: reflowDirectSelection,
                bodyFocused: $bodyFocused,
                selectBlock: { offset in selectInline(at: offset) },
                nativeMerge: nativeMerge,
                beginDirectSwipe: { offset in
                    guard ownsActivePane, let layout = selectInlineReturning(at: offset) else { return nil }
                    textFlushBox.reflowGate.begin(layout.id, .entry)
                    return layout
                },
                updateDirectSelection: { ids in if directSelection != ids { directSelection = ids } },
                finishDirectSwipe: { ids, keep in
                    if keep && !ids.isEmpty, let token = directLayout?.id {
                        directSelection = ids
                        finishDirectInteraction(token, .entry)
                    }
                    else { closeDirect() }
                },
                onShortcut: handleShortcut,
                quickEligible: quickEligible,
                activeQuickPane: { ownsActivePane },
                onQuickOpen: { presentFolder(.quick) },
                onQuickEntry: { presentFolder(.entry) },
                onEmoji: { menu in
                    if menu == nil || (ownsActivePane && !classicToolbars && !insertVisible) { emojiEdit = menu }
                },
                onMention: { edit in
                    if edit == nil || (ownsActivePane && !classicToolbars && !insertVisible) { mentionEdit = edit }
                },
                onTag: { edit in
                    guard !classicToolbars, railBridge?.lease.retired != true else { return }
                    tagEdit = edit
                },
                hasOppositeSplitPane: onSendLinkedExcerptToOtherPane != nil,
                finishCellHistory: finishCellHistory,
                onTextUndoPushed: {
                    canTextUndo = true
                    canTextRedo = false
                    docUndoTimeline.append(.text)
                    boundHistory(redo: false)
                    discardAbandonedRedo()
                    persistSessionUndoToCommandBus(for: textDocSessionID ?? document.id)
                },
                onTextUndoTrimmed: { droppedCount in
                    var remaining = droppedCount
                    docUndoTimeline.removeAll { kind in
                        guard kind == .text && remaining > 0 else { return false }
                        remaining -= 1
                        return true
                    }
                    persistSessionUndoToCommandBus(for: textDocSessionID ?? document.id)
                },
                onTriggerTwoFingerUndo: { performUndo() },
                onTriggerThreeFingerRedo: { performRedo() },
                onTypedBlock: { shortcut in
                    guard ownsActivePane, canInsert, insertMenu == nil, slashMenuState == nil,
                          insertRequest == nil, presentedInsertionID == nil, pendingMediaRequest == nil,
                          insertLinkTarget == nil, fileTicket == nil, sketchTicket == nil,
                          let action = TextDocSlashOption.allOptions.first(where: { $0.kind == shortcut.kind }) else { return }
                    runInsert(action, typedBlock: shortcut)
                },
                onSlashMoveSelection: { delta in
                    moveSlashSelection(delta: delta)
                },
                onSlashConfirmSelection: {
                    confirmSlashSelection()
                },
                onSlashDismiss: {
                    if insertNavigation.category != nil { insertNavigation.back() } else { cancelInsert() }
                },
                onCopyTextExcerpt: { text in
                    let payload = makeTextExcerptPayload(snippet: text)
                    VeritasEditorClipboard.shared.linkedExcerptPayload = payload
                    UIPasteboard.general.string = payload.text
                    showToast("Copied linked excerpt")
                },
                onSendTextExcerptToSplit: { text in
                    let payload = makeTextExcerptPayload(snippet: text)
                    onSendLinkedExcerptToOtherPane?(payload)
                },
                onRequestAddLinkFromMenu: { pickedText in
                    linkTitleInput = pickedText
                    linkURLInput = activeStyleSnapshot.activeLinkURLString ?? ""
                    linkClearSelectionForSlash = false
                    linkEditingExisting = activeStyleSnapshot.isLink
                    showAddLinkSheet = true
                },
                onTapLinkURL: { url, charIdx in
                    if !classicToolbars, let day = DocsDayLink.day(url) {
                        selectedDailyDay = day
                        showDailyNotes = true
                        return
                    }
                    activeTappedLinkURL = url
                    activeTappedLinkCharIndex = charIdx
                },
                onTapBackground: {
                    styleTarget = nil
                    if let original = insertMenu, original.reservedBlock != nil {
                        // A background tap dismisses this chooser. Native focus may
                        // already have moved, so verify the slot before restoring it.
                        if original.source.noteID == document.id, original.revision == externalDocumentUndoNonce,
                           let body = textFlushBox.activeView, body.markedTextRange == nil,
                           original.source.rich.isEqual(to: body.textStorage),
                           original.source.index.blocks == textFlushBox.blocks?() {
                            body.selectedRange = original.selection
                        }
                        cancelInsert()
                        return true
                    }
                    if insertMenu != nil { closeInsert() }
                    selectedImageID = nil
                    selectedTableID = nil
                    editingTableCell = nil
                    selectedTableRange = nil
                    isMultiSelectCellMode = false
                    activeTappedLinkURL = nil
                    activeTappedLinkCharIndex = nil
                    showHeadingOutlineCard = false
                    return false
                },
                onCommitEdit: commitBody
            )
            .frame(width: effectiveColumnWidth, height: stageHeight, alignment: .topLeading)

            // Disabling the original hit view mid-pan cancels the initiating swipe.
            // DocsDirectSurface sits above it and owns new touches during selection.
            .allowsHitTesting(docsFormula == nil && insertRequest?.inlineTitle != true)
            .accessibilityHidden(directLayout != nil)

            let sidebarInset: CGFloat = railInset(documentAreaWidth)
            if bodyFocused && !classicToolbars && canSelectBlock && !docViewMode.isReadOnly &&
                !writingFocus && directLayout == nil && selectedTextForLink.isEmpty &&
                activeRowRect.height > 0,
               let activeBand = DocsActiveRowGeometry.band(
                   for: activeRowRect,
                   paneWidth: documentAreaWidth,
                   columnWidth: effectiveColumnWidth,
                   zoom: resolvedZoom,
                   sidebarInset: sidebarInset
               ) {
                DocsActiveRowGripButton(
                    band: activeBand,
                    zoom: resolvedZoom,
                    gripColor: paperSecondaryText,
                    reduceMotion: reduceSelectionMotion,
                    onSelect: { selectInline() }
                )
                .allowsHitTesting(directLayout == nil && docsFormula == nil)
            }

            if !media.owned.isEmpty {
                LazyTypeErasedNode { inlineMedia(media.owned) }
                    .allowsHitTesting(directLayout == nil && docsFormula == nil)
            }

            // Word / Notion-style movable & text-wrapping Photos
            ForEach(document.images.filter { showsObject($0.id, anchored: $0.isAnchored) }, id: \.id) { imgObj in
                LazyTypeErasedNode { movableImageObjectView(imgObj, slot: slots[imgObj.id]) }
            }
            // Reading mode is read-only: photos/tables stay visible but stop taking drags.
            .allowsHitTesting(!docViewMode.isReadOnly && docsFormula == nil)

            if let draft = imagePreview, let point = draft.photoPoint, let preview = draft.liftedPhoto {
                Image(uiImage: preview).resizable()
                    .frame(width: preview.size.width / resolvedZoom, height: preview.size.height / resolvedZoom)
                    .clipShape(RoundedRectangle(cornerRadius: 6 / resolvedZoom))
                    .shadow(color: .black.opacity(0.3), radius: 8 / resolvedZoom, y: 3 / resolvedZoom)
                    .position(point)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(31)
            }

            if let edge = imagePreview?.landing {
                Capsule()
                    .fill(palette.accentBlue)
                    .frame(width: 3 / resolvedZoom, height: max(12, edge.frame.height - 8 / resolvedZoom))
                    .position(x: edge.trailing ? edge.frame.maxX : edge.frame.minX, y: edge.frame.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(32)
            }

            // Movable & text-wrapping Interactive Tables
            ForEach(document.tables.filter { showsObject($0.id, anchored: $0.isAnchored) }, id: \.id) { table in
                LazyTypeErasedNode { movableTableObjectView(table, viewportHeight: viewportHeight) }
                    .allowsHitTesting(docsFormula == nil || docsFormula?.draft.table.id == table.id)
                    .accessibilityHidden(docsFormula != nil && docsFormula?.draft.table.id != table.id)
            }
            .allowsHitTesting(directLayout == nil)
            .animation(selectionMotion, value: document.tables.map(\.id))

            if !document.collectionReferences.isEmpty {
                LazyTypeErasedNode { collectionPreviews }
                    .allowsHitTesting(directLayout == nil && docsFormula == nil && !docViewMode.isReadOnly)
                    .accessibilityHidden(docsFormula != nil)
            }

            LazyTypeErasedNode { advancedPreviews }
            if embedsSheetHeader, let sheets {
                LazyTypeErasedNode {
                    titleHeadingSection
                        .frame(width: effectiveColumnWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { proxy in
                                Color.clear.onChange(of: proxy.size.height, initial: true) { _, h in
                                    if h.isFinite && h > 0 && ceil(h) != measuredCoverHeader {
                                        measuredCoverHeader = ceil(h)
                                    }
                                }
                            }
                        }
                        .modifier(DocsSheetWindow(height: measuredCoverHeader, limit: sheets.content * 0.8))
                }
                .allowsHitTesting(directLayout == nil && docsFormula == nil)
                .id("TextDocTopAnchor")
            }
            if projectsPages {
                LazyTypeErasedNode { pageControls }
                    .animation(selectionMotion, value: pageRows.map(\.id))
            }

            if !classicToolbars && !docViewMode.isReadOnly && !writingFocus {
                DocsDirectSurface(layout: directLayout, selection: $directSelection, lifting: $directLift,
                                  target: pickupTarget, pickup: { id in
                    if let offset = collectionOffsets[id] {
                        return selectInlineReturning(at: offset, object: id)
                    }
                    guard let pageOffset = textFlushBox.snapshot?()?.index.location(of: id) else { return nil }
                    return selectInlineReturning(at: pageOffset, object: nil)
                }, move: { layout, ids, target in
                    runDirect(layout, ids: ids, action: .move(target))
                }, cancelPickup: closeDirect,
                   paperBackground: DocsPageLayout.effectivePaperUIColor(paper: activePaperColor, style: activePageStyle),
                   selectionInk: UIColor(paperForegroundColor), collectionPull: collectionPull,
                   isCollection: { id in document.collectionReferences.contains { $0.id == id } },
                   pairPhoto: { layout, dragged, target, trailing in
                    pairDirectPhoto(layout, draggedID: dragged, targetID: target, trailing: trailing)
                }, mergeAction: { layout, ids in
                                      directMerge(layout, ids: ids, selection: directRange(layout, pick: layout.pick(ids)))
                                  }, onInteraction: { token, began in
                                      if began { textFlushBox.reflowGate.begin(token, .surface) }
                                      else { finishDirectInteraction(token, .surface) }
                                  })
                .frame(width: effectiveColumnWidth, height: stageHeight)
                // Host.point(inside:) passes ordinary taps through until selection starts.
                .zIndex(100)
            }

            // Scroll target used when stepping through Find & Replace matches.
            Color.clear
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .position(x: 1, y: max(1, searchActiveY))
                .id("TextDocSearchMatchAnchor")
        }
        .frame(width: effectiveColumnWidth, height: stageHeight, alignment: .topLeading)
        .coordinateSpace(name: "TextDocStageSpace")
        // Word-style top margin inside the page sheet (Pages mode). Applied after the named
        // coordinate space so element drags/taps keep reporting margin-free stage coordinates.
        .padding(.top, pagesTopMargin)
        .frame(
            width: effectiveColumnWidth,
            height: stageHeight + pagesTopMargin,
            alignment: .topLeading
        )
        .background(alignment: .topLeading) {
            if docViewMode == .pages {
                printLayoutBackdrop(
                    columnWidth: effectiveColumnWidth,
                    stageHeight: stageHeight + pagesTopMargin
                )
                .allowsHitTesting(false)
            }
        }
        // View-menu zoom. Applied outside the named coordinate space so every element drag,
        // tap and slash-menu position keeps reporting unzoomed stage coordinates.
        .scaleEffect(resolvedZoom, anchor: .topLeading)
        .frame(
            width: effectiveColumnWidth * resolvedZoom,
            height: (stageHeight + pagesTopMargin) * resolvedZoom,
            alignment: .topLeading
        )
        // The backdrop extends half a margin span on either side of the text.
        // Reserve the whole sheet in the leading-aligned stack, outside stage coordinates.
        .frame(width: effectiveColumnWidth * stageFootprintRatio * resolvedZoom, alignment: .top)
        .onChange(of: slashMenuState?.query) { _, query in
            if insertMenu == nil { insertNavigation.queryChanged(query ?? "") }
        }
        .onChange(of: slashMenuState == nil) { _, isNil in
            if isNil && insertMenu == nil { insertNavigation = DocsInsertNavigation() }
        }
        .onChange(of: blockScrollToken) { _, _ in
            textFlushBox.viewportEpoch &+= 1
            scrollProxy.scrollTo("TextDocBlockAnchor", anchor: .center)
        }
        .onChange(of: searchActiveY) { _, _ in
            textFlushBox.viewportEpoch &+= 1
            withAnimation(.easeInOut(duration: 0.16)) {
                scrollProxy.scrollTo("TextDocSearchMatchAnchor", anchor: .center)
            }
        }
        .onChange(of: findOptions) { _, options in
            if restoredFind?.options != options {
                restoredFind = nil
                activeSearchMatch = 0
            }
            refreshSearchMatches()
        }
        .onChange(of: openedPage) { _, _ in
            if findOptions.pageOnly { refreshSearchMatches() }
        }
        .onChange(of: searchQuery) { _, _ in
            if restoredFind?.query != searchQuery {
                restoredFind = nil
                activeSearchMatch = 0
            }
            refreshSearchMatches()
        }
        .onChange(of: bodySearchMatches) { _, _ in
            refreshSearchMatches()
        }
        .onChange(of: document.tables) { _, tables in
            if let selectedTableID {
                let live = tables.first { $0.id == selectedTableID }
                if live == nil || live?.isLocked == true ||
                    (selectedTableRange.map { range in live.map { range.fits($0) } != true } ?? false) {
                    dismissTableSelection()
                }
            }
            guard !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            refreshSearchMatches()
        }
        .onChange(of: resolvedAnchorIndices) { _, indices in
            guard !indices.isEmpty else { return }
            var changed = false
            for (id, charIndex) in indices {
                if let i = document.images.firstIndex(where: { $0.id == id }) {
                    document.images[i].placement = .anchored
                    document.images[i].anchorCharIndex = charIndex
                    changed = true
                } else if let t = document.tables.firstIndex(where: { $0.id == id }) {
                    document.tables[t].placement = .anchored
                    document.tables[t].anchorCharIndex = charIndex
                    changed = true
                }
            }
            resolvedAnchorIndices = [:]
            anchorResolutionRequests.removeAll()
            if changed {
                document.modifiedAt = Date()
                if recordSession == nil { store.scheduleSaveDocument(document, debounce: 0.4) }
            }
        }
        .onChange(of: presentedInsertionID) { _, _ in revealInsertionIfReady() }
        .onChange(of: insertionReveal) { _, _ in revealInsertionIfReady() }
        .onChange(of: anchoredYById) { _, map in
            observeInsertionLayout(map)
            revealInsertionIfReady()
            guard recordSession == nil, sheets == nil, textFlushBox.pendingBody == nil, openedPage == nil, route.folded.isEmpty,
                  document.textBlocks?.contains(where: { $0.kind == .page }) != true,
                  document.id == textDocSessionID, classicToolbars || imagePreview == nil,
                  let updated = TextDocAnchoredObject.applying(map, to: document) else { return }
            document = updated
            if recordSession == nil { store.scheduleSaveDocument(updated, debounce: 0.5) }
        }
    }

    /// Text gap around images/tables, shared by floating exclusion rects and anchored spacing so an
    /// anchored object has exactly the same breathing room as a floating one.
    private static let imageTextGap: Double = 8
    private static let tableTextGap: Double = 10

    private func collectionWidth(_ size: CollectionPlacement.Size) -> CGFloat {
        if !classicToolbars && size == .large { return effectiveColumnWidth }
        return min(effectiveColumnWidth, CGFloat(size.width))
    }

    private func completeBlockJump(_ token: UUID, _ y: CGFloat?) {
        guard blockJump?.id == token else { return }
        let openForWriting = editingPageJump == token
        if openForWriting { editingPageJump = nil }
        let edit = blockJump?.editTask == true
        let menu = blockMenuTarget
        let target = blockJump?.address.blockID
        blockMenuTarget = nil
        let inserted = token == insertionJumpID
        let delivery = insertionReveal.flatMap { $0.jump == token ? $0 : nil }
        let isBreak = inserted && target.flatMap { id in
            document.textBlocks?.first(where: { $0.id == id })?.content
        } == .pageBreak
        insertionJumpID = nil
        blockJump = nil
        guard let y else {
            if pageLanding == token { pageLanding = nil; pageReturn = nil }
            pageAdvance = nil
            if let delivery { cancelReveal(delivery) }
            showToast(inserted ? "Saved, but the target changed. Undo is available." : "This paragraph is no longer available")
            return
        }
        if openForWriting, let target, target == route.current,
           let body = textFlushBox.activeView, let snapshot = textFlushBox.snapshot?(),
           snapshot.noteID == document.id {
            let focused: Bool
            if let offset = DocsPageFlow(snapshot.index, route: route).entryOffset(in: snapshot.index, page: target) {
                focused = resumeBody(body, at: NSRange(location: offset, length: 0))
            } else {
                focused = canResumeBody(body) && textFlushBox.focusPageEnd?(target) == true
            }
            if focused, let start = body.selectedTextRange?.start {
                revealInPane(body.caretRect(for: start), body: body)
                return
            }
        }
        if inserted, let body = textFlushBox.activeView {
            var caret = body.selectedRange
            if let child = pageAdvance, let offset = textFlushBox.snapshot?()?.index.location(of: child) {
                caret = NSRange(location: offset, length: 0)
                body.selectedRange = caret
            }
            _ = resumeBody(body, at: caret)
            if delivery != nil {
                if let target, document.textBlocks?.first(where: { $0.id == target })?.content != nil,
                   pageAdvance == nil {
                    revealInsertionIfReady()
                } else {
                    insertionReveal = nil
                    if let position = body.selectedTextRange?.start {
                        revealInPane(body.caretRect(for: position), body: body, manualBreak: isBreak)
                    }
                }
            }
        }
        pageAdvance = nil
        if pageLanding == token, let position = pageReturn, let body = textFlushBox.activeView,
           position.note == document.id && position.block == target {
            let restored = position.restore(body, index: textFlushBox.snapshot?()?.index, route: route)
            if position.resumeTyping, let restored, selectedTableID == nil, selectedImageID == nil,
               position.entry?.returningPath() == route.path, body.selectedRange == restored {
                _ = resumeBody(body, at: restored)
            }
        } else if token != gapJump && delivery == nil {
            blockScrollY = y
            blockScrollToken = token
        }
        gapJump = nil
        pageLanding = nil
        pageReturn = nil
        if let menu, menu.id == target {
            openBlockCommands(id: menu.id, blank: menu.blank)
        }
        if edit && !docViewMode.isReadOnly { presentBlocks(task: true) }
    }

    private func cancelReveal(_ reveal: DocsInsertionReveal) {
        guard insertionReveal?.operation == reveal.operation else { return }
        insertionReveal = nil
        if let jump = reveal.jump, jump == insertionJumpID {
            stopBreakMotion()
            if blockJump?.id == jump { blockJump = nil }
            insertionJumpID = nil
            pageAdvance = nil
        }
    }

    private func revealInPane(_ rect: CGRect, body: UITextView, manualBreak: Bool = false) {
        guard let pane = DocsPagePosition.pane(body), let window = body.window else { return }
        guard !pane.isTracking, !pane.isDragging, !pane.isDecelerating else { return }
        textFlushBox.viewportEpoch &+= 1
        pane.layoutIfNeeded()
        let viewport = pane.bounds.inset(by: pane.adjustedContentInset)
            .intersection(pane.convert(window.safeAreaLayoutGuide.layoutFrame, from: window))
        let keyboard = pane.convert(floatingKeyboard ?? window.keyboardLayoutGuide.layoutFrame, from: window)
        let target = body.convert(rect, to: pane)
        let delta = DocsInsertionReveal.displacement(target: target, visible: viewport, keyboard: keyboard)
        guard delta.isFinite, abs(delta) > 0.5 else { return }
        let end = pane.contentSize.height - pane.bounds.height + pane.adjustedContentInset.bottom
        let y = max(-pane.adjustedContentInset.top, min(end, pane.contentOffset.y + delta))
        let destination = CGPoint(x: pane.contentOffset.x, y: y)
        if manualBreak && !reduceSelectionMotion {
            let animator = UIViewPropertyAnimator(duration: DocsPageBreakLayout.duration, curve: .easeOut) {
                pane.contentOffset = destination
            }
            let box = textFlushBox
            box.breakAnimator = animator
            animator.addCompletion { [weak box, weak animator] _ in
                if box?.breakAnimator === animator { box?.breakAnimator = nil }
            }
            animator.startAnimation()
        } else {
            pane.setContentOffset(destination, animated: !reduceSelectionMotion)
        }
    }

    private func canDeliver(_ reveal: DocsInsertionReveal) -> Bool {
        reveal.matches(owner: document.id, revision: externalDocumentUndoNonce, origin: insertionOrigin) &&
            railBridge?.lease.retired != true && !docViewMode.isReadOnly && !isTitleFocused &&
            (railBridge == nil || railBridge?.focus() == railBridge?.role) &&
            textFlushBox.activeView?.markedTextRange == nil && textFlushBox.activeView?.window != nil
    }

    private func revealInsertionIfReady() {
        guard let reveal = insertionReveal, presentedInsertionID == nil, textFlushBox.pendingBody == nil,
              reveal.jump == nil || blockJump?.id == nil else { return }
        guard canDeliver(reveal), let body = textFlushBox.activeView, editingTableCell == nil
        else { cancelReveal(reveal); return }
        guard let top = anchoredYById[reveal.target],
              let spec = anchoredObjectSpecs.first(where: { $0.id == reveal.target }) else { return }
        guard textFlushBox.snapshot?()?.noteID == reveal.owner else { cancelReveal(reveal); return }
        insertionReveal = nil
        if let table = document.tables.first(where: { $0.id == reveal.target }) {
            guard let window = body.window, body.isFirstResponder || !hasResponder(window),
                  textFlushBox.endBodyEditing?() == true else { return }
            activateTable(table)
        }
        let height = selectedTableID == reveal.target ? min(88, spec.height) : spec.height
        revealInPane(CGRect(x: 0, y: top, width: effectiveColumnWidth, height: height), body: body)
    }

    /// Stage coordinates on the accepted layout pass, before any reveal scroll.
    /// The observer distinguishes these targets from actual visible pixels.
    private func observeInsertionLayout(_ tops: [UUID: CGFloat]) {
        guard let observer = insertionObserver, let body = textFlushBox.activeView else { return }
        var frames = [UUID: CGRect]()
        for table in document.tables {
            guard let y = tops[table.id] else { continue }
            if classicToolbars {
                let rect = displayedRect(table)
                frames[table.id] = CGRect(x: CGFloat(rect.x), y: y, width: CGFloat(rect.width), height: gridHeight(table))
            } else {
                frames[table.id] = selectionGridFrame(table, top: y)
            }
        }
        for link in document.collectionReferences {
            guard let y = tops[link.id] else { continue }
            let width = collectionWidth(link.position(in: document).size)
            frames[link.id] = CGRect(x: (effectiveColumnWidth - width) / 2, y: y,
                                     width: width, height: collectionDisplayHeight(for: link))
        }
        for block in document.textBlocks ?? [] {
            guard let y = tops[block.id], let content = block.content else { continue }
            let height = previewHeight(content)
            frames[block.id] = CGRect(x: 0, y: previewCenter(content, at: y) - height / 2,
                                      width: effectiveColumnWidth, height: height)
        }
        observer.layout(owner: document.id, revision: externalDocumentUndoNonce, route: route.path,
                        frames: frames, view: body)
    }

    private func writeAfterCollection(_ link: CollectionReference) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              document.collectionReferences.contains(link) else { return }
        if projectsPages {
            focusAfterObject(link.id)
            return
        }
        textFlushBox.flush?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return }
        let index = snapshot.index
        let row = index.index(at: link.position(in: document).textIndex)
        let next = row + 1
        if index.blocks.indices.contains(next), index.blocks[next].kind == .paragraph,
           index.blocks[next].depth == index.blocks[row].depth, index.blocks[next].content == nil,
           (snapshot.rich.string as NSString).substring(with: index.range(next))
               .trimmingCharacters(in: .newlines).isEmpty {
            revealBlock(index.blocks[next].id)
            return
        }
        do {
            let plan = try TextBlockPlan(index, first: index.blocks[row].id, action: .emptySibling)
            try applyBlockPlan(plan, from: snapshot, immediate: true)
        } catch { showToast(error.localizedDescription) }
    }

    private var recordMotion: Animation? {
        reduceSelectionMotion ? nil : .easeInOut(duration: 0.28)
    }

    private func presentRecord(_ target: DocsRecordDestination) {
        guard recordDestination == nil, !docViewMode.isReadOnly, document.id == textDocSessionID,
              document.collectionReferences.contains(target.link), docsFormula == nil,
              (target.origin == nil || target.origin?.isSecondaryPane == isSplitSecondary) else { return }
        textFlushBox.flush?()
        if textFlushBox.activeView?.isFirstResponder == true && textFlushBox.endBodyEditing?() != true { return }
        store.flushPendingSaves(for: document.id)
        onOrganizeBlocks()
        recordReturn = nil
        lastRecord = nil
        recordSession?.cancelCaptureRequest()
        withAnimation(recordMotion) { recordDestination = target }
    }

    @ViewBuilder private var docsRecordOverlay: some View {
        ZStack {
            if let target = recordDestination {
                DocsCollectionTool(link: target.link, route: target.route,
                                   context: DocsRecordContext(store: store, summaries: textSummaries, openBlock: openBlock),
                                   history: $collectionHistory, origin: target.origin, close: { address in
                    guard recordDestination?.route.id == target.route.id else { return }
                    if let origin = lastRecord?.origin, address == nil,
                       origin.placementID == target.link.id, origin.viewID == target.link.viewID,
                       lastRecord?.record == origin.recordID, document.collectionReferences.contains(target.link),
                       origin.isSecondaryPane == isSplitSecondary {
                        recordReturn = DocsRecordReturn(origin: origin)
                    } else if address == nil, let saved = lastRecord, target.origin == nil || saved.message != nil,
                              saved.placement == target.link.id, document.collectionReferences.contains(target.link) {
                        // A saved notice clears selection without replaying view or scroll state.
                        let origin = DocsRecordOrigin(placementID: target.link.id, viewID: target.link.viewID,
                                                      recordID: saved.record, groupOccurrence: nil, rowIndex: nil,
                                                      horizontalOffset: 0, searchQuery: "", isSearching: false,
                                                      collapsedGroups: [], isSecondaryPane: isSplitSecondary)
                        recordReturn = DocsRecordReturn(origin: origin, selectionOnly: true, message: saved.message)
                    } else { recordReturn = nil }
                    lastRecord = nil
                    withAnimation(recordMotion) { recordDestination = nil }
                    if let address { openBlock?(address) }
                }, saved: { id, message, destination in
                    guard recordDestination?.route.id == target.route.id else { return }
                    lastRecord = (target.link.id, id, message == nil ? destination : nil, message)
                    if let message { showToast(message) }
                }, openedVisible: { id in
                    guard recordDestination?.route.id == target.route.id else { return }
                    lastRecord = (target.link.id, id, target.origin, nil)
                }, canSave: {
                    recordDestination?.route.id == target.route.id && !docViewMode.isReadOnly &&
                        document.id == textDocSessionID && document.collectionReferences.contains(target.link) &&
                        (target.origin == nil || target.origin?.isSecondaryPane == isSplitSecondary)
                })
                .environment(\.docsInheritedInk, activePageStyle?.textColorHex)
                .id(target.route.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
                .environment(\.colorScheme, palette.isDark ? .dark : .light)
                .transition(reduceSelectionMotion ? .identity : .move(edge: .trailing))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(recordDestination != nil)
    }

    private var collectionPreviews: some View {
        // The modern card owns its projection and its retry cache. Only Classic
        // needs a separate preview fetch.
        CollectionPreviewProvider(store: store.collections, references: classicToolbars ? document.collectionReferences : [], docs: false) { previews, retry in
            ZStack(alignment: .topLeading) {
                ForEach(document.collectionReferences) { link in
                    if !hiddenObjects.contains(link.id), let y = anchoredYById[link.id] {
                        let size = link.position(in: document).size
                        let width = collectionWidth(size)
                        let cardHeight = collectionDisplayHeight(for: link)
                        Group {
                            if classicToolbars {
                                CollectionPreviewCard(link: link, preview: previews[.init(link)], palette: palette,
                                                      movable: false, readOnly: docViewMode.isReadOnly,
                                                      present: presentCollection, retry: { retry(link.collectionID) }, docs: true)
                            } else {
                                LazyTypeErasedNode {
                                    DocsCollectionCard(link: link, preview: previews[.init(link)],
                                                       palette: collectionPalette,
                                                       store: store, history: $collectionHistory,
                                                       readOnly: docViewMode.isReadOnly, present: presentCollection,
                                                       retry: { retry(link.collectionID) }, change: commitCollection,
                                                       noteID: document.id, writeBelow: { writeAfterCollection(link) },
                                                       context: DocsRecordContext(store: store, summaries: textSummaries),
                                                       presentPage: presentRecord,
                                                       recordReturn: recordReturn?.origin.placementID == link.id ? recordReturn : nil,
                                                       consumeReturn: { token in
                                                           if recordReturn?.id == token { recordReturn = nil }
                                                       },
                                                       isSecondaryPane: isSplitSecondary,
                                                       onSelectPlacement: {
                                                           guard document.collectionReferences.contains(link) else { return }
                                                           selectInline(at: link.position(in: document).textIndex, object: link.id)
                                                       },
                                                       onMeasuredHeight: { height in
                                                           if abs((collectionMeasuredHeights[link.id] ?? -1) - height) > 0.5 {
                                                               collectionMeasuredHeights[link.id] = height
                                                           }
                                                       })
                                    .foregroundStyle(collectionPalette.primaryText)
                                }
                            }
                        }
                        .frame(width: width, height: cardHeight)
                        .modifier(DocsCollectionOffset(pull: collectionPull, id: link.id))
                        .id(link.id)
                        .position(x: effectiveColumnWidth / 2, y: y + cardHeight / 2)
                        .transition(reduceSelectionMotion ? .identity : .offset(y: 18).combined(with: .opacity))
                    }
                }
            }
        }
        .id("\(document.id)-\(classicToolbars)")
        // The first layout arrives after the note binding. Animate when the card actually enters.
        .animation(selectionMotion, value: document.collectionReferences.compactMap { link in
            anchoredYById[link.id] == nil || hiddenObjects.contains(link.id) ? nil : link.id
        })
    }

    private func previewHeight(_ content: TextBlockContent) -> CGFloat {
        if !classicToolbars, case .whiteboard = content {
            return min(effectiveColumnWidth * 9 / 16, sheetLimit(16))
        }
        return content == .pageBreak && sheets == nil ? DocsPageBreakLayout.cutHeight : content.previewHeight
    }

    private func previewCenter(_ content: TextBlockContent, at y: CGFloat) -> CGFloat {
        content == .pageBreak
            ? DocsPageBreakLayout.cutCenter(anchor: y, padding: 8, sheets: sheets)
            : y + previewHeight(content) / 2
    }

    private var advancedPreviews: some View {
        ForEach((document.textBlocks ?? []).filter { $0.content != nil }) { block in
            if let content = block.content, let y = anchoredYById[block.id] {
                advancedCard(content, id: block.id, codeLanguageID: block.codeLanguageID, codeThemeID: block.codeThemeID)
                .frame(width: effectiveColumnWidth, height: previewHeight(content))
                .position(x: effectiveColumnWidth / 2, y: previewCenter(content, at: y))
            }
        }
    }

    @ViewBuilder private func advancedCard(_ content: TextBlockContent, id: UUID, codeLanguageID: String? = nil, codeThemeID: String? = nil) -> some View {
        switch content {
        case .whiteboard(let target):
            if let privateEntry = DocsPrivateBoardRules.entry(for: target, in: document) {
                DocsPrivateBoardCard(
                    entry: privateEntry,
                    parentID: document.id,
                    store: store,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    inlineDark: classicToolbars ? nil : isPaperDark,
                    readOnly: docViewMode.isReadOnly,
                    open: {
                        openBoardPlacement(target, block: id)
                    },
                    manage: { presentAdvancedContent(content, existing: id) }
                )
            } else {
                let card = textSummaries.first { $0.id == target && $0.isWhiteboard && $0.deletedAt == nil }
                TextBoardCard(summary: card, store: store, matchTheme: settings.contentMatchesTheme, readOnly: docViewMode.isReadOnly,
                              open: {
                    openBoardPlacement(target, block: id)
                }, manage: { presentAdvancedContent(content, existing: id) })
            }
        case .pageBreak:
            TextBreakCard(readOnly: docViewMode.isReadOnly,
                          showPages: sheets == nil ? { setViewMode(.pages) } : nil,
                          select: { _ = selectInlineReturning(blockID: id) },
                          remove: { changePageBreak(existing: id) })
                .onAppear { if sheets != nil { openBreakIfReady(id) } }
                .id(breakMotionKey)
        default:
            AdvancedTextPreview(
                content: content,
                dark: isPaperDark,
                readOnly: docViewMode.isReadOnly,
                codeLanguageID: codeLanguageID,
                codeThemeID: codeThemeID
            ) {
                presentAdvancedContent(content, existing: id, codeLanguageID: codeLanguageID, codeThemeID: codeThemeID)
            }
        }
    }

    private func openBoardPlacement(_ target: UUID, block: UUID) {
        let source = TextBlockAddress(noteID: document.id, blockID: block)
        guard document.id == textDocSessionID, !textFlushBox.submitting, let openBoard,
              textFlushBox.flushForNavigation?() == true,
              DocsPrivateBoardStore.hasPlacement(target, at: source, in: document) else {
            showToast("Finish editing or reopen the whiteboard from its current block.")
            return
        }
        textFlushBox.endEditGroup?()
        openBoard(target, source)
    }

    private func embedBoard(_ id: UUID?, title: String?, request: AdvancedTextRequest) throws {
        guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
        try checkSnapshot(request.snapshot)
        if let title {
            // R4: Create in Docs always stages a private Doc-owned whiteboard payload.
            // Never saves a standalone Library note or calls `publishBoard`.
            let entry = try DocsPrivateBoardStore.stageNew(title: title, store: store)
            try commitAdvancedContent(.whiteboard(entry.id), request: request, newPrivateBoard: entry)
        } else if let id {
            guard recordSession == nil, !store.isRecordDraft, let board = try? store.loadDocument(id: id), board.id == id,
                  board.deletedAt == nil, board.layoutMode == .whiteboard,
                  board.isPrivateDocBoard != true else { throw TextBlockError.stale }
            try commitAdvancedContent(.whiteboard(id), request: request)
        } else if title == nil {
            try commitAdvancedContent(nil, request: request)
        } else { throw TextBlockError.stale }
    }

    private func openBreakIfReady(_ id: UUID) {
        guard enteringBreak == id, openingGap == 0, anchoredYById[id] != nil else { return }
        withAnimation(reduceSelectionMotion ? nil : .easeOut(duration: DocsPageBreakLayout.duration)) {
            openingGap = 1
        } completion: {
            if enteringBreak == id { enteringBreak = nil }
        }
    }

    private func stopBreakMotion() {
        guard enteringBreak != nil || textFlushBox.breakAnimator != nil else { return }
        enteringBreak = nil
        textFlushBox.breakAnimator?.stopAnimation(true)
        textFlushBox.breakAnimator = nil
        openingGap = 1
        breakMotionKey = UUID()
    }

    private func changePageBreak(existing: UUID? = nil) {
        guard !docViewMode.isReadOnly else { return }
        stopBreakMotion()
        if existing == nil {
            guard let action = TextDocSlashOption.allOptions.first(where: { $0.kind == .pageBreak }) else { return }
            runInsert(action)
            return
        }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == textDocSessionID else { return }
        let request = AdvancedTextRequest(snapshot: snapshot, existing: existing, content: .pageBreak)
        do {
            try commitAdvancedContent(nil, request: request)
        } catch { showToast(error.localizedDescription) }
    }

    private func presentAdvancedContent(_ content: TextBlockContent, existing: UUID? = nil,
                                        codeLanguageID: String? = nil, codeThemeID: String? = nil) {
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard document.id == textDocSessionID, let snapshot = textFlushBox.snapshot?(),
              snapshot.noteID == document.id else { showToast("Finish typing first"); return }
        advancedTarget = AdvancedTextRequest(
            snapshot: snapshot,
            existing: existing,
            content: content,
            codeLanguageID: codeLanguageID,
            codeThemeID: codeThemeID
        )
    }

    private func commitAdvancedContent(_ content: TextBlockContent?, request: AdvancedTextRequest,
                                       newPrivateBoard: DocsPrivateBoard? = nil,
                                       codeLanguageID: String? = nil,
                                       codeThemeID: String? = nil,
                                       updateCodeMetadata: Bool = false) throws {
        guard !docViewMode.isReadOnly, request.content == .pageBreak || advancedTarget?.id == request.id else {
            throw TextBlockError.stale
        }
        try checkSnapshot(request.snapshot, immediate: request.content == .pageBreak)
        if let id = request.existing {
            var blocks = request.snapshot.index.blocks
            guard let i = blocks.firstIndex(where: { $0.id == id }), blocks[i].content == request.content else {
                throw TextBlockError.stale
            }
            let checkedSource = DocsSourcePresentation.fullScreen(content: request.content, classic: classicToolbars)
            if checkedSource {
                guard ownsActivePane, blocks[i].codeLanguageID == request.codeLanguageID,
                      blocks[i].codeThemeID == request.codeThemeID,
                      DocsSourcePresentation.matches(blocks[i].content, request.content) else { throw TextBlockError.stale }
            }
            let nextLang = updateCodeMetadata ? codeLanguageID : blocks[i].codeLanguageID
            let nextTheme = updateCodeMetadata ? codeThemeID : blocks[i].codeThemeID
            if DocsSourcePresentation.matches(blocks[i].content, content) && blocks[i].codeLanguageID == nextLang &&
               blocks[i].codeThemeID == nextTheme && newPrivateBoard == nil {
                advancedTarget = nil
                return
            }
            blocks[i].content = content
            if content == nil {
                blocks[i].codeLanguageID = nil
                blocks[i].codeThemeID = nil
            } else if updateCodeMetadata {
                blocks[i].codeLanguageID = codeLanguageID
                blocks[i].codeThemeID = codeThemeID
            }
            var updated = document
            updated.textBlocks = blocks
            if let newPrivateBoard {
                updated.docsPrivateBoards = (updated.docsPrivateBoards ?? []) + [newPrivateBoard]
            }
            updated.modifiedAt = Date()
            if checkedSource {
                if updated.richBodyRTFData == nil {
                    let rich = request.snapshot.rich
                    updated.richBodyRTFData = try rich.data(from: NSRange(location: 0, length: rich.length),
                                                           documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
                }
                let body = try DocsInsertionBody(updated, focus: id, caret: 0, dark: isPaperDark,
                                                 width: max(220, effectiveColumnWidth - 4))
                try persistInsertion(updated)
                commitStructuredEdit(updated, focus: id, prepared: body, operation: request.id)
            } else {
                commitStructuredEdit(updated, focus: id)
            }
        } else if let content {
            var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: DocsWritingBoundary.anchorText(content))
            var block = TextBlock(content: content)
            if updateCodeMetadata {
                block.codeLanguageID = codeLanguageID
                block.codeThemeID = codeThemeID
            }
            source.textBlocks = [block]
            try insertTemplate(source, at: request.snapshot, immediate: request.content == .pageBreak,
                               newPrivateBoard: newPrivateBoard)
        }
    }

    private func handleShortcut(_ item: TextNoteShortcut) {
        guard document.id == textDocSessionID, item.allowed(readOnly: docViewMode.isReadOnly),
              slashMenuState == nil else { return }
        if directLayout != nil { closeDirect() }
        switch item {
        case .blocks: presentBlocks()
        case .organize: organizeBlocks()
        case .insert: openInsert(expanded: true)
        case .task: presentBlocks(task: true)
        case .focus: focusRequested.toggle()
        case .dates:
            guard openDaily != nil else { return }
            textFlushBox.flush?()
            textFlushBox.endEditGroup?()
            showDailyNotes = true
        case .backlinks:
            guard openBlock != nil else { return }
            textFlushBox.flush?()
            showBlockBacklinks = true
        }
    }

    private func inlineTitle(_ request: DocsInsertRequest, caret: CGRect, pane: CGSize) -> some View {
        let picker = DocsInsertPicker(request: request, store: store, summaries: textSummaries,
                                      designated: document.isContentTemplate == true,
                                      commit: { try finishInsertion($0, request: request) }, report: showToast, cancel: {
            guard insertRequest?.id == request.id else { return }
            request.titleFocus.releaseField()
            insertRequest = nil
            restoreCancelledSlash(request.insertion)
        })
        let width = max(1, min(effectiveColumnWidth * resolvedZoom, pane.width - 16))
        return picker.frame(width: width)
            .position(x: pane.width / 2, y: max(36, min(caret.midY, pane.height - 36)))
            .id(request.id)
            .onAppear { insertionObserver?.presented(picker) }
            .onDisappear {
                guard presentedInsertionID == request.id else { return }
                presentedInsertionID = nil
                insertionObserver?.dismissed()
            }
    }

    private func parentPosition(_ id: UUID, resumeTyping: Bool) -> DocsPagePosition? {
        guard let body = textFlushBox.activeView, body.markedTextRange == nil else { return nil }
        let entry = DocsPageEntryRoute.childPage(parentID: route.current, destinationID: id, routePath: route.path)
        return DocsPagePosition(note: document.id, block: id, body: body,
                                index: textFlushBox.snapshot?()?.index, entry: entry, resumeTyping: resumeTyping)
    }

    private func rememberParent(_ id: UUID, captured: DocsPagePosition? = nil) {
        parentNames[id] = pageName(id)
        parentPositions[id] = captured ?? parentPosition(id, resumeTyping: false)
    }

    @MainActor
    private func stageMarkdown(_ request: DocsMarkdownRequest) async {
        defer {
            if readingMarkdown?.id == request.id { readingMarkdown = nil }
        }
        do {
            let parsed = try await DocsMarkdownImportBridge.readSource(from: request.url)
            try Task.checkCancellation()
            guard readingMarkdown?.id == request.id else { return }
            guard ownsActivePane else { throw TextBlockError.stale }
            try validateInsertion(request.insertion)
            let staged = try await DocsMarkdownImportBridge.stage(parsed, from: request.url,
                dark: isPaperDark, width: max(220, effectiveColumnWidth - 4))
            try Task.checkCancellation()
            guard readingMarkdown?.id == request.id, ownsActivePane else { throw TextBlockError.stale }
            try validateInsertion(request.insertion)
            pendingMarkdownReview = DocsMarkdownReview(insertion: request.insertion, staged: staged)
        } catch {
            if !Task.isCancelled, readingMarkdown?.id == request.id { showToast(error.localizedDescription) }
        }
    }

    private func revealBlock(_ id: UUID) { revealBlock(id, fromInspector: false, highlightRange: nil) }

    private func revealBlock(_ id: UUID, fromInspector: Bool) {
        revealBlock(id, fromInspector: fromInspector, highlightRange: nil)
    }

    private func revealBlock(_ id: UUID, fromInspector: Bool, highlightRange: NSRange?,
                             capturedParent: DocsPagePosition? = nil) {
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              let row = snapshot.index.blocks.firstIndex(where: { $0.id == id }),
              let blockStart = snapshot.index.location(of: id), blockJump == nil else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        if snapshot.index.blocks[row].kind == .page, id != route.current {
            rememberParent(id, captured: capturedParent)
        }
        var next = route
        next.reveal(id, in: snapshot.index, enter: true)
        if fromInspector, next.path != route.path, let body = textFlushBox.activeView {
            let point = DocsPagePosition(note: document.id, block: snapshot.index.blocks[snapshot.caret].id,
                                         body: body, index: snapshot.index)
            inspectorHistory.append(.init(destination: next.path, route: route, position: point, find: currentFind))
            if inspectorHistory.count > 32 { inspectorHistory.removeFirst() }
        }
        if fromInspector {
            let relOffset: Int
            let relLength: Int
            if let hr = highlightRange, hr.location >= blockStart, NSMaxRange(hr) <= snapshot.rich.length {
                relOffset = hr.location - blockStart
                relLength = hr.length
            } else {
                relOffset = 0
                relLength = 0
            }
            let currentScreenY: CGFloat = {
                guard let body = textFlushBox.activeView, let pane = DocsPagePosition.pane(body) else { return 84 }
                let visible = pane.bounds.inset(by: pane.adjustedContentInset)
                return max(24, min(max(24, visible.height * 0.32), visible.height - 64))
            }()
            textFlushBox.pinnedJump = DocsPinnedJump(
                block: id, offset: relOffset, length: relLength,
                screenY: currentScreenY, owner: document.id,
                revision: externalDocumentUndoNonce, route: next
            )
        }
        withAnimation(selectionMotion) { route = next }
        blockJump = TextBlockJump(address: .init(noteID: document.id, blockID: id), highlightRange: highlightRange)
    }

    private func enterPage(_ id: UUID) { enterPage(id, fromInspector: false) }

    private func enterPage(_ id: UUID, fromInspector: Bool, fromCell: Bool = false) {
        guard directLayout == nil, insertRequest == nil, !insertVisible, blockJump == nil else { return }
        // Resigning can change both the visible viewport and the selected range.
        let saved = fromInspector ? nil : parentPosition(id, resumeTyping: !fromCell && ownsActivePane && !docViewMode.isReadOnly)
        guard textFlushBox.endBodyEditing?() == true else { return }
        onOrganizeBlocks()
        dismissTableSelection()
        selectedImageID = nil
        guard blockJump == nil, textFlushBox.flushForNavigation?() == true else { return }
        revealBlock(id, fromInspector: fromInspector, highlightRange: nil, capturedParent: saved)
        if !fromInspector, !docViewMode.isReadOnly, route.current == id {
            editingPageJump = blockJump?.id
        }
    }

    private var hasInspectorReturn: Bool {
        inspectorHistory.last?.destination == route.path
    }

    private func navigateBack() {
        guard let point = inspectorHistory.last, hasInspectorReturn else {
            returnToPage(route.path.dropLast().last)
            return
        }
        guard blockJump == nil, insertRequest == nil, textFlushBox.endBodyEditing?() == true,
              let snapshot = textFlushBox.snapshot?(), snapshot.noteID == point.position.note else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        inspectorHistory.removeLast()
        textFlushBox.pinnedJump = nil
        var previous = point.route
        let missing = previous.reconcile(snapshot.index)
        reinstateFind(point.find)
        dismissTableSelection()
        selectedImageID = nil
        if !missing && snapshot.index.location(of: point.position.block) != nil {
            textFlushBox.restorePosition = (point.position, previous)
        } else {
            showToast("Previous location unavailable. Returned to its nearest page.")
        }
        withAnimation(selectionMotion) { route = previous }
    }

    private func returnToPage(_ id: UUID?) {
        guard route.current != nil, textFlushBox.endBodyEditing?() == true,
              blockJump == nil, insertRequest == nil else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        textFlushBox.pinnedJump = nil
        if hasInspectorReturn { inspectorHistory.removeLast() }
        if let page = route.current, id == route.path.dropLast().last,
           let origin = cellOrigins.removeValue(forKey: page) {
            pageReturn = parentPositions.removeValue(forKey: page)
            let returnRoute = origin.entryRoute(destination: page).returningPath()
            withAnimation(selectionMotion) { route.path = returnRoute }
            dismissTableSelection()
            if let selection = origin.selection(in: document, page: page), !docViewMode.isReadOnly,
               document.tables.first(where: { $0.id == origin.table })?.isLocked == false {
                selectedTableID = origin.table
                selectedTableRange = selection
                setGridMode(.normal)
            }
            let jump = TextBlockJump(address: .init(noteID: document.id, blockID: page))
            pageLanding = jump.id
            blockJump = jump
            return
        }
        let count = id.flatMap { route.path.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        guard count < route.path.count else { return }
        let row = route.path[count]
        let saved = parentPositions[row]
        let destination = saved?.entry?.validatedParent(of: row, current: route.path)
        pageReturn = destination == nil ? nil : saved
        for old in route.path.dropFirst(count) { parentPositions[old] = nil }
        withAnimation(selectionMotion) { route.path = destination ?? Array(route.path.prefix(count)) }
        let jump = TextBlockJump(address: .init(noteID: document.id, blockID: row))
        pageLanding = jump.id
        blockJump = jump
    }

    private func toggleSection(_ row: DocsPageRow) {
        guard directLayout == nil, insertRequest == nil, let body = textFlushBox.activeView,
              let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              let i = snapshot.index.blocks.firstIndex(where: { $0.id == row.id && $0.kind == .section }),
              DocsPageFlow(snapshot.index, route: route).visible.contains(i),
              let branch = DocsPageFlow.branchRange(for: row.id, in: snapshot.index) else { return }
        let wasFolded = route.folded.contains(row.id)
        let hidesSelection = !wasFolded && DocsPageFlow.intersects(branch, selection: body.selectedRange, in: snapshot.index)
        if hidesSelection {
            guard textFlushBox.endBodyEditing?() == true else { return }
            body.selectedRange = NSRange(location: snapshot.index.starts[i], length: 0)
        }
        textFlushBox.flush?()
        if !wasFolded {
            let offsets = collectionOffsets
            func ownedByBranch(_ id: UUID?) -> Bool {
                guard let id, let offset = offsets[id] else { return false }
                return branch.contains(snapshot.index.index(at: offset))
            }
            if ownedByBranch(selectedTableID) || ownedByBranch(editingTableCell?.tableID) {
                dismissTableSelection()
            }
            if ownedByBranch(selectedImageID) {
                selectedImageID = nil
            }
            if let target = styleTarget,
               DocsPageFlow.intersects(branch, selection: target.selection, in: snapshot.index) {
                styleTarget = nil
            }
            if hidesSelection { closeInsert() }
        }
        withAnimation(selectionMotion) {
            route.folded = DocsPageFlow.togglingFold(route.folded, id: row.id)
        }
    }

    private var pageNavigation: some View {
        HStack(spacing: 4) {
            railButton
            docsButton("Back", "chevron.left", navigateBack)
            Menu {
                Button(document.title.isEmpty ? "Untitled" : document.title) { returnToPage(nil) }
                ForEach(route.path.dropLast().map { $0 }, id: \.self) { id in
                    Button(pageName(id)) { returnToPage(id) }
                }
                Button("Pages & Blocks") { presentBlocks() }
                Button("Links to This Page") { showBlockBacklinks = true }
                childLayoutMenu
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.current.map(pageName) ?? "Page").font(.subheadline.weight(.medium))
                    Text(([document.title] + route.path.dropLast().map(pageName)).joined(separator: "  ›  "))
                        .font(.caption2).foregroundStyle(.secondary).truncationMode(.head)
                }.lineLimit(1).frame(minHeight: 44)
            }
            .accessibilityLabel("Page path")
            .accessibilityValue(([document.title.isEmpty ? "Untitled" : document.title] +
                                 route.path.map(pageName)).joined(separator: " / "))
            Spacer(minLength: 0)
        }
    }

    private func pageName(_ id: UUID) -> String {
        let name = cellPages?[id]?.title ?? pageRows.first(where: { $0.id == id })?.title ?? parentNames[id]
        return name?.isEmpty == false ? (name ?? "Page") : "Page Title"
    }

    private func insertAfterSection(_ id: UUID) {
        guard !docViewMode.isReadOnly, directLayout == nil, insertRequest == nil else { return }
        textFlushBox.flush?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              snapshot.index.blocks.contains(where: { $0.id == id && $0.kind == .section }) else { return }
        do {
            let plan = try TextBlockPlan(snapshot.index, first: id, action: .emptySibling)
            try applyBlockPlan(plan, from: snapshot, immediate: true)
        } catch { showToast(error.localizedDescription) }
    }

    private func liftEmptyChild(_ id: UUID) {
        guard !docViewMode.isReadOnly, directLayout == nil, insertRequest == nil else { return }
        textFlushBox.flush?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              let row = snapshot.index.blocks.firstIndex(where: { $0.id == id }),
              snapshot.index.parent(of: row) != nil else { return }
        do {
            let plan = try TextBlockPlan(snapshot.index, first: id, action: .lift)
            try applyBlockPlan(plan, from: snapshot, immediate: true)
        } catch { showToast(error.localizedDescription) }
    }

    private var pageControls: some View {
        Group {
            ForEach(sectionGuides) { guide in
                Rectangle()
                    .fill(paperSecondaryText.opacity(0.28))
                    .frame(width: 1, height: max(4, guide.bottom - guide.top))
                    .position(x: guide.x, y: (guide.top + guide.bottom) / 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            ForEach(pageRows) { row in
                if row.block.kind == .page && row.id != openedPage {
                    Button { enterPage(row.id) } label: {
                        DocsPageTile(row: row, card: row.block.card, directory: assetDirectory)
                            .frame(width: row.rect.width, height: row.rect.height)
                    }
                    .buttonStyle(.plain)
                        .accessibilityLabel("Open \(row.title.isEmpty ? DocsStrings.label("Untitled") : row.title)")
                    .contextMenu {
                        Button("Open Page") { enterPage(row.id) }
                        if !docViewMode.isReadOnly {
                            Button("Style", systemImage: "textformat") { configureCard(row) }
                            Button(DocsStrings.label("Select Block"), systemImage: "checkmark.circle") {
                                if let offset = textFlushBox.snapshot?()?.index.location(of: row.id) { selectInline(at: offset) }
                            }
                        }
                    }
                    .position(x: row.rect.midX, y: row.rect.midY)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                } else if row.block.kind == .section {
                    let state = row.toggleState ?? (route.folded.contains(row.id) ? .collapsed(hiddenCount: 0) : .expanded(childCount: 0))
                    let closed = state.isCollapsed
                    let labelTitle = row.title.isEmpty ? "Empty Toggle" : row.title
                    let valueText: String = {
                        switch state {
                        case .empty(let isCollapsed): return isCollapsed ? "Empty, collapsed" : "Empty, expanded"
                        case .collapsed(let count): return count > 0 ? "Collapsed, \(count) hidden" : "Collapsed"
                        case .expanded(let count): return count > 0 ? "Expanded, \(count) items" : "Expanded"
                        }
                    }()
                    let hitWidth = min(28, max(20, row.rect.minX - 1))
                    let hitHeight = max(28, min(44, row.firstLineHeight + 10))
                    let hitX = max(hitWidth / 2, row.rect.minX - hitWidth / 2 - 1)
                    let hitY = min(max(row.rect.minY + row.firstLineHeight / 2, row.rect.minY + 11),
                                   max(row.rect.minY + 11, row.rect.maxY - 6))
                    if let prompt = row.emptyChildPrompt, !route.folded.contains(row.id) {
                        Text("Empty Toggle")
                            .font(.body)
                            .foregroundStyle(paperSecondaryText.opacity(0.65))
                            .lineLimit(1)
                            .frame(width: prompt.width, height: prompt.height, alignment: .leading)
                            .position(x: prompt.midX, y: prompt.midY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    Button { toggleSection(row) } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: state.isEmpty ? 10 : 11, weight: .bold))
                            .rotationEffect(.degrees(closed ? 0 : 90))
                            .foregroundStyle(state.isEmpty ? paperSecondaryText.opacity(0.45) : paperSecondaryText)
                            .frame(width: hitWidth, height: hitHeight)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel((closed ? "Expand " : "Collapse ") + labelTitle)
                        .accessibilityValue(valueText)
                        .position(x: hitX, y: hitY)
                }
            }
        }
    }

    private var selectionMotion: Animation? {
        reduceSelectionMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)
    }

    private func finishDirectInteraction(_ token: UUID, _ source: DocsDirectReflowGate.Source) {
        guard textFlushBox.reflowGate.end(token, source) else { return }
        // Surface.stop precedes the final drop or selection write. Re-measure
        // once after that transaction, using only the still-current layout.
        DispatchQueue.main.async {
            guard directLayout?.id == token, ownsActivePane, let body = textFlushBox.activeView else { return }
            reflowDirectSelection(body, token, effectiveColumnWidth, anchoredYById, true)
        }
    }

    private func reflowDirectSelection(_ body: UITextView, _ token: UUID, _ width: CGFloat,
                                       _ tops: [UUID: CGFloat], _ anchorsChanged: Bool) {
        guard let old = directLayout, old.id == token, textFlushBox.activeView === body,
              effectiveColumnWidth == width, anchorsChanged || old.columnWidth != width else { return }
        if textFlushBox.reflowGate.deferIfBusy(token) { return }
        guard !directLift, old.zoom == resolvedZoom, old.route == route,
              old.accepts(document, revision: externalDocumentUndoNonce),
              body.textStorage.string == old.session.snapshot.rich.string else {
            closeDirect()
            return
        }
        do {
            let frames = try DocsDirectLayout.measure(body, index: old.index, width: width, flow: old.flow)
            let updated = try DocsDirectLayout(session: old.session, note: document, text: frames,
                                               placements: anchoredSpecs(forSelection: true), tops: tops, zoom: old.zoom,
                                               requested: old.initial, flow: old.flow, route: old.route,
                                               columnWidth: width)
            guard updated.preserves(directSelection, from: old) else { closeDirect(); return }
            directLayout = updated
        } catch {
            closeDirect()
        }
    }

    private func closeDirect() {
        textFlushBox.reflowGate = DocsDirectReflowGate()
        directLayout = nil
        directSelection = []
        directLift = false
        activeRowRect = .zero
    }

    private func pickupTarget(_ point: CGPoint, allowText: Bool) -> DocsStageHit? {
        guard ownsActivePane, canSelectBlock, !UIAccessibility.isVoiceOverRunning,
              !showHeadingOutlineCard, !showCalculator, docsFormula == nil, styleTarget == nil,
              let body = textFlushBox.activeView, body.markedTextRange == nil,
              body.selectedRange.length == 0 else { return nil }
        func hit(_ id: UUID, _ rect: CGRect) -> DocsStageHit {
            insertionObserver?.interaction(.pickupHit, point: point, view: body, touched: id,
                                            caret: capturedActiveBlockID(), inBand: nil)
            return DocsStageHit(id: id, frame: rect, zoom: resolvedZoom)
        }
        // TextKit exclusion paths are not hit views. Use the same visible placements
        // as the selection overlay and resolve media to the owning text block.
        for item in anchoredSpecs(forSelection: true).reversed() {
            guard let top = anchoredYById[item.id], !hiddenObjects.contains(item.id) else { continue }
            let rect = item.selectionFrame(top: top, columnWidth: effectiveColumnWidth)
            guard rect.contains(point) else { continue }
            guard !document.tables.contains(where: { $0.id == item.id && $0.isLocked }),
                  !document.images.contains(where: { $0.id == item.id && $0.isLocked }) else { return nil }
            return hit(item.mediaOwner ?? item.id, rect)
        }
        for row in pageRows.reversed() where row.block.kind == .page && row.id != openedPage {
            if row.rect.contains(point) { return hit(row.id, row.rect) }
        }
        guard allowText, let index = textFlushBox.snapshot?()?.index,
              let position = body.closestPosition(to: point) else { return nil }
        let offset = body.offset(from: body.beginningOfDocument, to: position)
        guard offset >= 0, offset <= index.length else { return nil }
        let row = index.index(at: offset)
        // Leave native selection and magnification on the actual editing row.
        guard !body.isFirstResponder || index.index(at: min(body.selectedRange.location, index.length)) != row,
              let frame = try? DocsDirectLayout.contentFrame(body, index: index, row: row,
                  width: effectiveColumnWidth, flow: DocsPageFlow(index, route: route)),
              frame.contains(point) else { return nil }
        return hit(index.blocks[row].id, frame)
    }

    private func selectInline(at offset: Int? = nil, object: UUID? = nil) {
        _ = selectInlineReturning(at: offset, object: object)
    }

    private func selectInlineReturning(at offset: Int? = nil, object: UUID? = nil,
                                       blockID: UUID? = nil) -> DocsDirectLayout? {
        if classicToolbars || docViewMode.isReadOnly || UIAccessibility.isVoiceOverRunning {
            organizeBlocks(at: offset, blockID: blockID)
            return nil
        }
        guard canSelectBlock, document.id == textDocSessionID, blockJump?.address.noteID != document.id,
              let body = textFlushBox.activeView, body.markedTextRange == nil,
              textFlushBox.endBodyEditing?() == true else {
            showToast("Finish editing before selecting a block")
            return nil
        }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return nil }
        let location = blockID.flatMap { snapshot.index.location(of: $0) }
        guard blockID == nil || location != nil else { return nil }
        do {
            let session = DocsBlockSession(snapshot, note: document, revision: externalDocumentUndoNonce,
                                           offset: location ?? offset)
            let flow = DocsPageFlow(snapshot.index, route: route)
            let frames = try DocsDirectLayout.measure(body, index: snapshot.index, width: effectiveColumnWidth, flow: flow)
            let layout = try DocsDirectLayout(session: session, note: document, text: frames,
                                              placements: anchoredSpecs(forSelection: true), tops: anchoredYById,
                                              zoom: resolvedZoom, requested: object, flow: flow, route: route,
                                              columnWidth: effectiveColumnWidth)
            if object != nil && layout.blocked(layout.pick([layout.initial])) {
                throw TextBlockError.lockedAttachment
            }
            onOrganizeBlocks()
            styleTarget = nil
            activeTappedLinkURL = nil
            activeRowRect = .zero
            directSelection = [layout.initial]
            directLayout = layout
            return layout
        } catch {
            showToast(error.localizedDescription)
            return nil
        }
    }

    private func runDirect(_ layout: DocsDirectLayout, ids: Set<UUID>, action: TextBlockPlan.Action) {
        do {
            guard ownsActivePane, document.id == textDocSessionID, layout.id == directLayout?.id,
                  layout.route == route, layout.accepts(document, revision: externalDocumentUndoNonce),
                  layout.zoom == resolvedZoom, !writingFocus, !classicToolbars, !docViewMode.isReadOnly,
                  blockJump == nil, !insertVisible, !ids.isEmpty,
                  textFlushBox.activeView?.markedTextRange == nil
            else { throw TextBlockError.stale }
            let pick = layout.pick(ids)
            guard pick.count > 0 else {
                closeDirect()
                return
            }
            if case .emptySibling = action {
                guard let last = layout.rows.last(where: { ids.contains($0.id) }) else { return }
                if last.object {
                    try insertAfterObject(last.id, from: layout.session.snapshot, chooser: true)
                } else {
                    let plan = try DocsWritingBoundary.blank(in: layout.index, after: layout.index.blocks[last.owner].id)
                    try applyBlockPlan(plan, from: layout.session.snapshot, openChooser: true, immediate: true)
                }
            } else {
                guard !layout.blocked(pick) else { throw TextBlockError.lockedAttachment }
                let plan: TextBlockPlan
                var revealFocus = true
                var focusOverride: UUID? = nil
                switch action {
                case .presentation, .ungroup:
                    guard pick.count == 1, let root = pick.roots.first else { throw TextBlockError.invalidSelection }
                    plan = try TextBlockPlan(layout.index, first: root, action: action)
                case .move(let destination):
                    plan = try TextBlockPlan(layout.index, selected: pick.roots, objects: pick.objects, action: action)
                    if case .inside(let targetID) = destination,
                       let targetBlock = layout.index.blocks.first(where: { $0.id == targetID }),
                       targetBlock.kind == .page || (targetBlock.kind == .section && route.folded.contains(targetID)) {
                        // Moving into a page tile or folded toggle keeps the parent
                        // active without auto-opening or unfolding the destination.
                        revealFocus = false
                        focusOverride = targetID
                    }
                default:
                    plan = try TextBlockPlan(layout.index, selected: pick.roots, objects: pick.objects, action: action)
                }
                try applyBlockPlan(plan, from: layout.session.snapshot, immediate: true,
                                   revealFocus: revealFocus, focusOverride: focusOverride)
                insertionJumpID = nil
                if case .move = action { gapJump = blockJump?.id }
                if case .presentation = action {
                    pageLanding = blockJump?.id
                    gapJump = blockJump?.id
                }
            }
            closeDirect()
        } catch TextBlockError.invalidDestination {
            // No-op drop back to original slot or illegal self/descendant drop leaves
            // the document and undo history untouched without noisy feedback.
            closeDirect()
        } catch { showToast(error.localizedDescription) }
    }

    private func pairDirectPhoto(_ layout: DocsDirectLayout, draggedID: UUID, targetID: UUID, trailing: Bool) {
        guard ownsActivePane, document.id == textDocSessionID, layout.id == directLayout?.id,
              layout.route == route, layout.accepts(document, revision: externalDocumentUndoNonce),
              layout.zoom == resolvedZoom, !writingFocus, !classicToolbars, !docViewMode.isReadOnly,
              blockJump == nil, !insertVisible, textFlushBox.activeView?.markedTextRange == nil else {
            closeDirect()
            return
        }
        guard let paired = DocsPhotoRows.pair(dragged: draggedID, beside: targetID, trailing: trailing,
                                              images: document.images, visible: visiblePhotoIDs) else {
            closeDirect()
            return
        }
        textFlushBox.endEditGroup?()
        pushDocUndo(alreadyFlushed: false)
        var updated = document
        updated.images = paired
        updated.modifiedAt = Date()
        document = updated
        onSaveDocument(updated)
        ocrIndexer?.syncImagesImmediately(document: updated)
        closeDirect()
    }

    /// The selection remains live during the off-main saved-Doc scan. A pane
    /// change, new selection, undo, route change or second request invalidates it.
    @MainActor
    private func mergeBlocks(_ merge: DocsMerge, current: () -> Bool) async throws {
        let ticket = UUID()
        let origin = insertionOrigin
        let owner = merge.session.snapshot.noteID
        func validate() throws {
            guard current(), ownsActivePane, document.id == owner, textDocSessionID == owner,
                  !classicToolbars, !docViewMode.isReadOnly, !writingFocus, !insertVisible, blockJump == nil,
                  !textFlushBox.submitting, textFlushBox.pendingBody == nil,
                  let body = textFlushBox.activeView, body.window != nil, body.isEditable,
                  body.markedTextRange == nil, insertionOrigin == origin,
                  merge.session.accepts(document, revision: externalDocumentUndoNonce)
            else { throw TextBlockError.stale }
            try checkSnapshot(merge.session.snapshot, immediate: true)
        }
        try validate()
        guard mergeTicket == nil else { throw TextBlockError.stale }
        mergeTicket = ticket
        defer { if mergeTicket == ticket { mergeTicket = nil } }
        let peers = backlinkOwners(page: nil)
        let cards = textSummaries + (railBridge?.currentNotes ?? [])
        let (rows, failures) = await peers.scan(store, cards: cards, destination: owner, page: nil)
        try Task.checkCancellation()
        guard mergeTicket == ticket else { throw TextBlockError.stale }
        try validate()
        try merge.checkReferences(rows, failures: failures)
        let live = backlinkOwners(page: nil)
        guard live.mounted == peers.mounted else { throw TextBlockError.stale }
        for id in live.mounted where id != owner {
            guard let links = live.rows[id] else {
                if cards.contains(where: { $0.id == id && $0.isTextDocument && $0.deletedAt == nil }) {
                    throw DocsMerge.Failure.incomplete
                }
                continue
            }
            try merge.checkReferences(links, failures: 0)
        }
        let result = try merge.prepared(in: document, revision: externalDocumentUndoNonce,
                                        dark: isPaperDark, width: max(220, effectiveColumnWidth - 4))
        try persistInsertion(result.note)
        closeDirect()
        commitStructuredEdit(result.note, focus: merge.survivor, prepared: result.body)
    }

    private func nativeMerge(_ range: NSRange) -> (() -> Void)? {
        guard canSelectBlock, ownsActivePane, !docViewMode.isReadOnly, !classicToolbars,
              let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return nil }
        let session = DocsBlockSession(snapshot, note: document, revision: externalDocumentUndoNonce, offset: nil)
        let flow = DocsPageFlow(snapshot.index, route: route, enabled: projectsPages)
        guard let merge = DocsMerge(session, native: range, flow: flow) else { return nil }
        let origin = insertionOrigin
        return {
            Task { @MainActor in
                do {
                    try await mergeBlocks(merge) {
                        canSelectBlock && insertionOrigin == origin && textFlushBox.currentSelection?() == range
                    }
                } catch { showToast(error.localizedDescription) }
            }
        }
    }

    private func directMerge(_ layout: DocsDirectLayout, ids: Set<UUID>, selection: TextBlockSelection?) -> (() -> Void)? {
        guard ownsActivePane, let selection, let merge = DocsMerge(layout.session, selection: selection) else { return nil }
        return {
            Task { @MainActor in
                do {
                    try await mergeBlocks(merge) {
                        directLayout?.id == layout.id && directSelection == ids && layout.route == route &&
                        layout.zoom == resolvedZoom && !layout.blocked(layout.pick(ids)) &&
                        layout.accepts(document, revision: externalDocumentUndoNonce)
                    }
                } catch { showToast(error.localizedDescription) }
            }
        }
    }

    private func directTransfer(_ layout: DocsDirectLayout, ids: Set<UUID>, selection: TextBlockSelection?)
        -> (() -> (DocsBlockTransfer, DocsTransferRoute))? {
        guard canTransferBlocks, let selection,
              let move = DocsBlockTransfer(layout.session, selection: selection) else { return nil }
        return {
            let route = transferRoute { candidate in
                guard candidate.id == move.id, candidate.selection == selection,
                      directSelection == ids, directLayout?.id == layout.id, !directLift,
                      layout.route == self.route, layout.zoom == resolvedZoom,
                      layout.accepts(document, revision: externalDocumentUndoNonce) else { return false }
                let live = layout.pick(ids)
                return !layout.blocked(live) && directRange(layout, pick: live) == selection
            }
            return (move, route)
        }
    }

    private func directBar(_ layout: DocsDirectLayout) -> some View {
        let ids = directSelection
        let pick = layout.pick(ids)
        let selection = directRange(layout, pick: pick)
        let grouped = selection.map { $0.count == 1 && layout.index.blocks[$0.first].kind != .paragraph } ?? false
        let pageCard = selection.flatMap { range -> Bool? in
            let block = layout.index.blocks[range.first]
            guard range.count == 1, block.kind == .page else { return nil }
            return block.card != nil
        }
        return DocsDirectBar(count: pick.count, canStyle: selection != nil, canUngroup: grouped,
                             pageCard: pageCard, locked: layout.blocked(pick),
                             apply: { runDirect(layout, ids: ids, action: $0) }, style: {
            do {
                guard let selection, let body = textFlushBox.activeView, directLayout?.id == layout.id,
                      directSelection == ids, ownsActivePane,
                      layout.accepts(document, revision: externalDocumentUndoNonce) else { throw TextBlockError.stale }
                try checkSnapshot(layout.session.snapshot, immediate: true)
                if selection.count == 1, let row = pageRows.first(where: {
                    $0.id == layout.index.blocks[selection.first].id && $0.block.kind == .page
                }) {
                    configureCard(row)
                    return
                }
                closeDirect()
                body.selectedRange = DocsLists.contentRange(selection, in: layout.session.snapshot)
                openStyle()
            } catch { showToast(error.localizedDescription) }
        }, organize: {
            guard directLayout?.id == layout.id else { return }
            let offset = layout.rows.first(where: { ids.contains($0.id) }).map { layout.index.starts[$0.owner] }
            closeDirect()
            organizeBlocks(at: offset)
        }, copyAs: { mode in
            let rich = selectedDirectAttributedString(layout: layout, pick: pick)
            do {
                UIPasteboard.general.items = [try mode.payload(rich)]
                showToast("Copied as " + mode.rawValue)
            } catch {
                showToast(error.localizedDescription)
            }
        }, exportSelection: {
            guard ids == directSelection, directLayout?.id == layout.id else {
                showToast("Select the blocks again before exporting.")
                return
            }
            reviewDocsExport()
        }, merge: directMerge(layout, ids: ids, selection: selection), commandSelection: ids,
           transfer: directTransfer(layout, ids: ids, selection: selection))
    }

    private func selectedDirectBlockLines(layout: DocsDirectLayout, pick: DocsDirectLayout.Pick) -> [String] {
        var lines = [String]()
        let covered = pick.covered
        let snapshot = layout.session.snapshot
        for idx in covered where snapshot.titles.indices.contains(idx) {
            let text = snapshot.titles[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { lines.append(text) }
        }
        for obj in pick.objects {
            if let img = document.images.first(where: { $0.id == obj.id }) {
                let cap = img.caption?.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append(cap?.isEmpty == false ? "[Image: \(cap!)]" : "[Image]")
            } else if let tbl = document.tables.first(where: { $0.id == obj.id }) {
                let header = (0..<tbl.columns).map { tbl.cell(row: 0, col: $0).text }.joined(separator: " | ")
                lines.append("[Table (\(tbl.rows)×\(tbl.columns)): \(header)]")
            } else if document.collectionReferences.contains(where: { $0.id == obj.id }) {
                lines.append("[Collection]")
            }
        }
        return lines
    }

    private func selectedDirectAttributedString(layout: DocsDirectLayout, pick: DocsDirectLayout.Pick) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let snapshot = layout.session.snapshot
        let indices = Array(pick.covered).sorted()
        for (offset, idx) in indices.enumerated() where snapshot.index.blocks.indices.contains(idx) {
            if offset > 0 { out.append(NSAttributedString(string: "\n")) }
            let range = snapshot.index.range(idx)
            if NSMaxRange(range) <= snapshot.rich.length {
                out.append(snapshot.rich.attributedSubstring(from: range))
            }
        }
        if out.length == 0 {
            let fallback = selectedDirectBlockLines(layout: layout, pick: pick).joined(separator: "\n")
            return NSAttributedString(string: fallback)
        }
        return out
    }

    private func directRange(_ layout: DocsDirectLayout, pick: DocsDirectLayout.Pick) -> TextBlockSelection? {
        let index = layout.index
        let rows = index.blocks.indices.filter { pick.roots.contains(index.blocks[$0].id) }
        guard pick.objects.isEmpty, let first = rows.first, let last = rows.last,
              let range = try? TextBlockSelection(index, from: first, to: last),
              range.range.count == pick.covered.count else { return nil }
        return range
    }

    private var directHeader: some View {
        HStack {
            docsButton("Organize Blocks", "sidebar.left") {
                closeDirect()
                organizeBlocks()
            }
            if ownsRecording { docsButton("Stop recording", "stop.circle.fill", toggleAudioRecording) }
            Spacer()
            Text("\(directLayout?.pick(directSelection).count ?? 0) selected")
                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.primaryText)
            Button(action: closeDirect) {
                Image(systemName: "checkmark").font(.title3.weight(.medium)).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color(red: 0.16, green: 0.75, blue: 1), in: Circle())
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("Done selecting blocks")
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
    }

    private var canSelectBlock: Bool {
        directLayout == nil && editWarning == nil && blockSession == nil && !writingFocus && !isTitleFocused && !insertVisible &&
            selectedTableID == nil && selectedImageID == nil && editingTableCell == nil &&
            !isTextDocRangeDragActive && !tableTransformActive && imagePreview == nil &&
            anchorResolutionRequests.isEmpty && resolvedAnchorIndices.isEmpty
    }

    private func organizeBlocks(at offset: Int? = nil, blockID: UUID? = nil) {
        guard canSelectBlock, document.id == textDocSessionID, blockJump?.address.noteID != document.id,
              textFlushBox.endBodyEditing?() == true else {
            showToast("Finish editing before selecting a block")
            return
        }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return }
        let location = blockID.flatMap { snapshot.index.location(of: $0) }
        guard blockID == nil || location != nil else { return }
        onOrganizeBlocks()
        styleTarget = nil
        blockSession = DocsBlockSession(snapshot, note: document, revision: externalDocumentUndoNonce, offset: location ?? offset)
    }

    private func validateOrganizer(_ session: DocsBlockSession) throws {
        guard blockSession?.id == session.id, blockJump?.address.noteID != document.id,
              session.accepts(document, revision: externalDocumentUndoNonce) else { throw TextBlockError.stale }
    }

    private var canTransferBlocks: Bool {
        ownsActivePane && publishBoard != nil && recordSession == nil && !store.isRecordDraft &&
        !classicToolbars && !docViewMode.isReadOnly && !writingFocus && document.isContentTemplate != true &&
        document.isPrivateDocBoard != true && document.deletedAt == nil
    }

    private func transferRoute(current: @escaping (DocsBlockTransfer) -> Bool) -> DocsTransferRoute {
        let cards = textSummaries + (railBridge?.currentNotes ?? [])
        let folders = DocsFolders(folderSource, notes: cards)
        let mounted = railBridge.map { folderMounts($0) } ?? [document.id]
        let origin = insertionOrigin
        return DocsTransferRoute(folders: folders, mounted: mounted) { move, card in
            func validate() throws {
                guard current(move), canTransferBlocks, textDocSessionID == document.id,
                      insertionOrigin == origin, blockJump == nil, !insertVisible,
                      !textFlushBox.submitting, textFlushBox.pendingBody == nil,
                      let body = textFlushBox.activeView, body.window != nil, body.isEditable,
                      body.markedTextRange == nil, move.session.accepts(document, revision: externalDocumentUndoNonce)
                else { throw DocsBlockTransfer.Failure.changed }
                try checkSnapshot(move.session.snapshot, immediate: true)
            }
            try validate()
            guard transferTicket == nil, mergeTicket == nil, let publish = publishBoard else {
                throw DocsBlockTransfer.Failure.changed
            }
            let ticket = UUID()
            transferTicket = ticket
            defer { if transferTicket == ticket { transferTicket = nil } }
            let publication = try move.stage(source: document, to: card, store: store, mounted: mounted,
                                             revision: externalDocumentUndoNonce, dark: isPaperDark,
                                             width: max(220, effectiveColumnWidth - 4))
            let peers = backlinkOwners(page: nil)
            let summaries = publication.baseline.manifest.summaries
            let (links, failures) = await peers.scan(store, cards: summaries, destination: document.id, page: nil)
            try Task.checkCancellation()
            guard transferTicket == ticket else { throw DocsBlockTransfer.Failure.changed }
            try validate()
            try move.verifyReferences(links, failures: failures)
            let live = backlinkOwners(page: nil)
            guard live.mounted == peers.mounted else { throw DocsBlockTransfer.Failure.changed }
            for card in summaries where card.isTextDocument && card.deletedAt == nil &&
                card.id != document.id && live.mounted.contains(card.id) {
                guard let rows = live.rows[card.id] else { throw DocsBlockTransfer.Failure.incomplete }
                try move.verifyReferences(rows, failures: 0)
            }
            try publication.commit(store: store, current: document, mounted: live.mounted)
            let pair = publication.candidate
            publish(pair.destination)
            ocrIndexer?.syncTypedContentImmediately(document: pair.destination)
            closeDirect()
            commitStructuredEdit(pair.source, focus: pair.focus, prepared: pair.body)
            ocrIndexer?.syncTypedContentImmediately(document: pair.source)
        }
    }

    @ViewBuilder private var blockOrganizer: some View {
        if let session = blockSession {
            DocsBlockOrganizer(session: session, title: document.title, readOnly: docViewMode.isReadOnly,
                               canCopy: !docViewMode.isReadOnly || document.textBlocks == session.snapshot.index.blocks,
                               folded: $foldedBlocks, close: { blockSession = nil }, jump: { id in
                try validateOrganizer(session)
                try checkSnapshot(session.snapshot)
                blockSession = nil
                blockJump = TextBlockJump(address: .init(noteID: session.snapshot.noteID, blockID: id))
            }, copy: { id in
                try validateOrganizer(session)
                try copyBlockLink(id, from: session.snapshot)
            }, apply: { plan in
                try validateOrganizer(session)
                try applyBlockPlan(plan, from: session.snapshot)
            }, commands: { selection, blank in
                try validateOrganizer(session)
                try checkSnapshot(session.snapshot)
                guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
                let index = session.snapshot.index
                let first = index.blocks[selection.first].id
                if blank {
                    let plan = try TextBlockPlan(index, first: first, through: index.blocks[selection.last].id,
                                                 action: .emptySibling)
                    try applyBlockPlan(plan, from: session.snapshot, openChooser: true)
                } else {
                    blockSession = nil
                    blockMenuTarget = (first, false)
                    blockJump = TextBlockJump(address: .init(noteID: document.id, blockID: first))
                }
            }, edit: { selection, reminder in
                try validateOrganizer(session)
                try checkSnapshot(session.snapshot)
                guard let body = textFlushBox.activeView, body.isEditable, body.markedTextRange == nil else {
                    throw TextBlockError.stale
                }
                let range = DocsLists.contentRange(selection, in: session.snapshot)
                blockSession = nil
                body.selectedRange = range
                if reminder { presentBlocks(task: true) }
                else { openStyle() }
            }, merge: classicToolbars ? nil : { merge, stillSelected in
                try validateOrganizer(session)
                try await mergeBlocks(merge) {
                    blockSession?.id == session.id && stillSelected()
                }
            }, transfer: canTransferBlocks ? {
                transferRoute { move in blockSession?.id == session.id && move.session.id == session.id }
            } : nil)
            .id(session.id)
            .tint(palette.accentBlue)
            .environment(\.colorScheme, isPaperDark ? .dark : .light)
        }
    }

    private func presentTask(for blockID: UUID) {
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard document.id == textDocSessionID, let snapshot = textFlushBox.snapshot?(),
              snapshot.noteID == document.id,
              let row = snapshot.index.blocks.firstIndex(where: { $0.id == blockID }) else {
            presentBlocks(task: true)
            return
        }
        taskTarget = TextBlockSnapshot(
            noteID: snapshot.noteID,
            index: snapshot.index,
            rich: snapshot.rich,
            caret: snapshot.index.starts[row]
        )
    }

    private func toggleTaskInline(_ blockID: UUID) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return }
        let rowInfo: (wasCompleted: Bool, title: String)? = snapshot.index.blocks
            .firstIndex(where: { $0.id == blockID })
            .map { row in
                let raw = snapshot.titles[row].trimmingCharacters(in: .whitespaces)
                let wasDone = TextBlockTask.checklist(raw)?.completed ?? false
                return (wasDone, DocsInspectorProjection.stripTaskPrefix(raw))
            }
        do {
            let updated = try DocsTaskMutation.toggleTaskCompletion(blockID: blockID, in: document, snapshot: snapshot)
            commitStructuredEdit(updated, focus: blockID)
            if let rowInfo {
                if !rowInfo.wasCompleted {
                    let notice = TaskCompletionNotice(
                        noteID: updated.id,
                        timelineDepth: docUndoTimeline.count,
                        plainText: updated.richBodyPlainText,
                        title: rowInfo.title
                    )
                    taskCompletionNotice = notice
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                        if taskCompletionNotice?.id == notice.id { taskCompletionNotice = nil }
                    }
                } else {
                    taskCompletionNotice = nil
                    showToast("Task reopened")
                }
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func appendQuickTask(title: String, details: TextBlockTask, targetParentPageID: UUID? = nil) throws {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              textFlushBox.flushForNavigation?() == true else { throw TextBlockError.stale }
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { throw TextBlockError.stale }
        let result = try DocsTaskMutation.appendTask(
            title: title,
            details: details,
            to: document,
            snapshot: snapshot,
            parentPageID: targetParentPageID
        )
        try persistInsertion(result.note)
        commitStructuredEdit(result.note, focus: result.blockID)
        TextTaskAlerts.shared.changed(result.note)
    }

    private func preparePlannedTask(_ row: TextTaskRow) throws -> () -> Void {
        guard !railHasDraft, document.id == row.noteID, let snapshot = textFlushBox.snapshot?(),
              snapshot.noteID == row.noteID else { throw DocsPlanningError.changed }
        var current = document
        if row.blockID != nil {
            current.richBodyPlainText = snapshot.rich.string
            current.textBlocks = snapshot.index.blocks
        }
        let address = try row.resolve(in: &current)
        guard row.blockID != nil || snapshot.index.blocks.indices.contains(row.ordinal) else {
            throw DocsPlanningError.changed
        }
        let block = row.blockID == nil ? snapshot.index.blocks[row.ordinal].id : address.blockID
        return {
            textFlushBox.restorePosition = nil
            revealBlock(block, fromInspector: true)
        }
    }

    private func openPlannedTask(_ row: TextTaskRow) throws {
        guard let bridge = railBridge else { throw DocsPlanningError.changed }
        if let (side, editor) = bridge.session.editors.first(where: { $0.value.id == row.noteID }) {
            guard let prepare = editor.prepareTask, !editor.hasDraft else { throw DocsNavigationError.pending }
            let reveal = try prepare(row)
            try bridge.perform(.focus(side))
            reveal()
            closeRail()
        } else {
            var saved = try store.loadDocument(id: row.noteID)
            _ = try row.resolve(in: &saved)
            // Legacy rows get a transient block in TextKit after mounting.
            // Do not persist metadata just to browse a Calendar result.
            bridge.session.pendingTask = row
            do { try openRailDocument(row.noteID) }
            catch { bridge.session.pendingTask = nil; throw error }
        }
    }

    private var planningOwners: [UUID: VeritasDocument] {
        guard let session = railBridge?.session else { return [:] }
        var owners = [UUID: VeritasDocument]()
        for editor in session.editors.values where !editor.lease.retired {
            owners[editor.id] = editor.planningNote?()
        }
        return owners
    }

    private func calendarCapture(_ operation: UUID) -> ((DocsCaptureTarget, DocsCapture, VeritasDocument?) throws -> Void)? {
        guard !docViewMode.isReadOnly else { return nil }
        return { target, payload, template in
            try captureEntry(target, payload, template, operation: operation)
        }
    }

    private func captureEntry(_ target: DocsCaptureTarget, _ payload: DocsCapture, _ template: VeritasDocument?,
                              operation: UUID) throws {
        try checkFolderOperation(operation)
        guard !docViewMode.isReadOnly, !classicToolbars, !railHasDraft,
              document.id == textDocSessionID, let bridge = railBridge else { throw TextBlockError.stale }
        let days = DailyNoteIndex(railFolders.docs)
        if case .daily(let day, let id) = target {
            _ = try DocsDailyPlan.choice(day, id: id, in: days)
        }
        if let id = target.owner {
            guard railFolders.byID[id] != nil else { throw DocsPlanningError.changed }
            if id == document.id {
                guard textFlushBox.flushForNavigation?() == true,
                      let snapshot = textFlushBox.snapshot?() else { throw TextBlockError.stale }
                if case .daily(let day, _) = target, document.dailyDate != day { throw DocsPlanningError.changed }
                let result = try payload.append(to: document, snapshot: snapshot, page: target.page, store: store)
                try checkFolderOperation(operation)
                try persistInsertion(result.note)
                route.reveal(result.blockID, in: TextBlockIndex(result.note.richBodyPlainText,
                                                               saved: result.note.textBlocks), enter: false)
                commitStructuredEdit(result.note, focus: result.blockID)
                TextTaskAlerts.shared.changed(result.note)
            } else {
                guard id != bridge.primary, id != bridge.secondary else { throw DocsPlanningError.peer }
                let note = try store.loadDocument(id: id)
                guard note.id == id, note.isContentTemplate != true else { throw DocsPlanningError.changed }
                if case .daily(let day, _) = target, note.dailyDate != day { throw DocsPlanningError.changed }
                let result = try payload.append(to: note, snapshot: DocsCapture.snapshot(note), page: target.page, store: store)
                try checkFolderOperation(operation)
                try saveExternalCapture(result.note, expected: note)
            }
        } else if case .daily(let day, nil) = target {
            let note = try DailyNoteWorkflow.make(day: day, subject: document.subjectId, paper: document.paperColor,
                                                 narrow: settings.narrowMargins, template: template)
            let result = try payload.append(to: note, snapshot: DocsCapture.snapshot(note), page: nil, store: store)
            try checkFolderOperation(operation)
            try saveExternalCapture(result.note, expected: nil)
        } else { throw DocsPlanningError.changed }
        quickReturn = nil
        closeRail()
        showToast("Entry saved")
    }

    private func saveExternalCapture(_ note: VeritasDocument, expected: VeritasDocument?) throws {
        // The host's existing publication callback forwards to saveUpdatedDocument
        // for an external owner. The pane-local save closure refuses other IDs.
        guard let publish = publishBoard, note.layoutMode == .textDocument, note.deletedAt == nil,
              note.id != document.id, note.id != railBridge?.primary, note.id != railBridge?.secondary,
              railBridge?.lease.retired != true else { throw DocsPlanningError.changed }
        if let expected {
            guard note.id == expected.id, try store.loadDocument(id: note.id) == expected else {
                throw DocsPlanningError.changed
            }
        } else {
            guard DailyNoteIndex(textSummaries).accepts(note, creating: true) else { throw DocsPlanningError.changed }
        }
        try store.saveDocument(note)
        publish(note)
        TextTaskAlerts.shared.changed(note)
        ocrIndexer?.syncTypedContentImmediately(document: note)
        ocrIndexer?.syncImagesImmediately(document: note)
    }

    private func openExistingDailyDay(_ day: TextNoteDay, summary: NoteCardSummary?) {
        guard let openDaily, document.id == textDocSessionID else { return }
        guard let summary else {
            selectedDailyDay = day
            showDailyNotes = true
            return
        }
        guard textFlushBox.flushForNavigation?() == true else { showToast("Finish editing first"); return }
        let owner = document.id
        let version = externalDocumentUndoNonce
        let edit = textFlushBox.navigationEdit?()
        Task { @MainActor in
            do {
                let target = try await DailyNoteWorkflow.load(summary.id, day: day, store: store)
                guard document.id == owner, textDocSessionID == owner, railBridge?.lease.retired != true,
                      version == externalDocumentUndoNonce, edit == textFlushBox.navigationEdit?(),
                      !railHasDraft else { throw DocsPlanningError.changed }
                try openDaily(target, false)
            } catch { showToast(error.localizedDescription) }
        }
    }

    private func moveBlockToDaily(snapshot: TextBlockSnapshot, day: TextNoteDay,
                                  selected: UUID?, template: VeritasDocument?) throws {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              snapshot.noteID == document.id, openDaily != nil else { throw TextBlockError.stale }
        try checkSnapshot(snapshot, immediate: true)
        // 8O.6 / G12: Reject same-day move onto the active Daily Note.
        guard document.dailyDate != day else {
            showToast("Already on \(day.key)")
            return
        }
        let index = DailyNoteIndex(textSummaries)
        let row = snapshot.caret
        let rawLine = snapshot.titles[row]
        let isTask = TextBlockTask.checklist(rawLine) != nil || snapshot.index.blocks[row].task != nil
        let extracted = try DocsTaskMutation.extractBlock(blockID: snapshot.index.blocks[row].id,
                                                          from: document, snapshot: snapshot)

        // Resolve or create destination Daily Note FIRST so source is never removed on write failure.
        var destination: VeritasDocument
        let expectedDestination: VeritasDocument?
        if let existing = try DocsDailyPlan.choice(day, id: selected, in: index) {
            guard existing.id != railBridge?.primary, existing.id != railBridge?.secondary else {
                throw DocsPlanningError.peer
            }
            destination = try store.loadDocument(id: existing.id)
            guard destination.id == existing.id, destination.deletedAt == nil, destination.layoutMode == .textDocument,
                  destination.isContentTemplate != true, destination.dailyDate == day else { throw TextBlockError.stale }
            expectedDestination = destination
        } else {
            destination = try DailyNoteWorkflow.make(day: day, subject: document.subjectId,
                                                     paper: document.paperColor, narrow: settings.narrowMargins,
                                                     template: template)
            expectedDestination = nil
        }
        destination = try DocsTaskMutation.appendingMovedItem(
            title: extracted.plainTitle,
            taskDetails: isTask ? extracted.taskDetails : nil,
            completed: extracted.completed,
            isTask: isTask,
            richContent: extracted.richContent,
            moving: snapshot.index.blocks[row],
            to: destination
        )
        // Materialize legacy IDs before either owner can be reopened after a crash.
        guard ownsActivePane, !docViewMode.isReadOnly else { throw TextBlockError.stale }
        try checkSnapshot(snapshot, immediate: true)
        if document.textBlocks == nil {
            var original = document
            original.textBlocks = snapshot.index.blocks
            try persistInsertion(original)
            document = original
            onSaveDocument(original)
        }
        let original = document
        let movingID = snapshot.index.blocks[row].id
        try saveExternalCapture(destination, expected: expectedDestination)
        do {
            let saved = try store.loadDocument(id: destination.id)
            guard saved.deletedAt == nil, saved.dailyDate == day, saved.richBodyPlainText == destination.richBodyPlainText,
                  saved.textBlocks?.last?.id == movingID, ownsActivePane, document == original,
                  !docViewMode.isReadOnly else { throw DocsPlanningError.inspectMove }
            try checkSnapshot(snapshot, immediate: true)
            guard document == original else { throw DocsPlanningError.inspectMove }
            try persistInsertion(extracted.sourceAfterRemoval)
        } catch {
            // Never delete a persisted copy or automatically append another on retry.
            throw DocsPlanningError.inspectMove
        }

        let focusID = extracted.sourceAfterRemoval.textBlocks?.first?.id ?? UUID()
        commitStructuredEdit(extracted.sourceAfterRemoval, focus: focusID)
        TextTaskAlerts.shared.changed(extracted.sourceAfterRemoval)
        showToast("Moved to \(day.key)")
    }

    private func presentBlocks(template: Bool = false, task: Bool = false) {
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard document.id == textDocSessionID, let snapshot = textFlushBox.snapshot?(),
              snapshot.noteID == document.id else {
            showToast("Finish typing before opening Pages & Blocks")
            return
        }
        if task { taskTarget = snapshot }
        else if template { templateTarget = snapshot }
        else { blockBrowser = snapshot }
    }

    private func checkSnapshot(_ snapshot: TextBlockSnapshot, immediate: Bool = false) throws {
        textFlushBox.flush?()
        guard immediate || snapshot.id == blockSession?.id || snapshot.id == advancedTarget?.snapshot.id || snapshot.id == blockBrowser?.id || snapshot.id == templateTarget?.id || snapshot.id == taskTarget?.id,
              snapshot.noteID == document.id, document.id == textDocSessionID,
              let live = textFlushBox.snapshot?(), live.noteID == snapshot.noteID,
              (templateTarget == nil && advancedTarget == nil) || live.offset == snapshot.offset,
              live.index.blocks == snapshot.index.blocks, live.rich.isEqual(to: snapshot.rich) else {
            throw TextBlockError.stale
        }
    }

    private func copyBlockLink(_ id: UUID, from snapshot: TextBlockSnapshot) throws {
        try checkSnapshot(snapshot)
        if document.textBlocks != snapshot.index.blocks {
            guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
            var saved = document
            saved.textBlocks = snapshot.index.blocks
            saved.modifiedAt = Date()
            try store.saveDocument(saved)
            document = saved
            onSaveDocument(saved)
        }
        store.flushPendingSaves(for: document.id)
        UIPasteboard.general.string = TextBlockAddress(noteID: document.id, blockID: id).url.absoluteString
    }

    private func insertAfterObject(_ id: UUID, from snapshot: TextBlockSnapshot, chooser: Bool,
                                   pair: DocsTextBoundaries.Gap? = nil) throws {
        try checkSnapshot(snapshot, immediate: true)
        let index = snapshot.index
        let flow = DocsPageFlow(index, route: route)
        let live = TextDocAnchoredObject.visible(anchoredObjectSpecs, blockIndex: index, flow: flow, pendingOffsets: nil)
        guard let boundary = DocsWritingBoundary.after(id, in: index, text: snapshot.rich.string as NSString,
                                                        flow: flow, visible: live, offsets: collectionOffsets,
                                                        expectBlank: false) else { throw TextBlockError.stale }
        if let pair {
            guard pair.objectPair, boundary.left == pair.left, boundary.right == pair.right,
                  boundary.offsets[id] == pair.offset else { throw TextBlockError.stale }
        }
        try insertBlank(at: boundary, from: snapshot, chooser: chooser)
    }

    private func insertBlank(at boundary: DocsWritingBoundary, from snapshot: TextBlockSnapshot, chooser: Bool) throws {
        let request = DocsInsertion(source: snapshot, selection: boundary.selection, slash: nil,
                                    revision: externalDocumentUndoNonce, y: 0, anchors: collectionOffsets,
                                    boundary: boundary)
        let (base, target) = try request.prepared(document)
        let updated = try TextBlockRTF.saving(target.rich, into: base)
        let focus = boundary.reserved.id
        let body = try DocsInsertionBody(updated, focus: focus, caret: target.offset, dark: isPaperDark,
                                         width: max(220, effectiveColumnWidth - 4))
        try persistInsertion(updated)
        commitStructuredEdit(updated, focus: focus, prepared: body)
        if chooser { blockMenuTarget = (focus, true) }
    }

    private func insertBlank(_ gap: DocsTextBoundaries.Gap?, chooser: Bool) -> Bool {
        guard canInsert, canSelectBlock, insertRequest == nil, presentedInsertionID == nil, pendingMediaRequest == nil,
              let body = textFlushBox.activeView, body.window != nil, body.markedTextRange == nil else { return false }
        textFlushBox.flush?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return false }
        let index = snapshot.index
        let plan: TextBlockPlan
        do {
            if let gap, gap.objectPair {
                onOrganizeBlocks()
                try insertAfterObject(gap.left, from: snapshot, chooser: chooser, pair: gap)
                gapJump = blockJump?.id
                return true
            } else if let gap {
                plan = try DocsWritingBoundary.blank(in: index, after: gap.left, gap: gap)
            } else if let boundary = textFlushBox.boundary?() {
                onOrganizeBlocks()
                if boundary.isPageEnd {
                    try checkSnapshot(snapshot, immediate: true)
                    guard boundary.owner == route.current, boundary.offsets == collectionOffsets else {
                        throw TextBlockError.stale
                    }
                    try insertBlank(at: boundary, from: snapshot, chooser: chooser)
                } else {
                    try insertAfterObject(boundary.left, from: snapshot, chooser: chooser)
                }
                return true
            } else {
                let range = body.selectedRange
                guard DocsTextBoundaries.complete(range, in: snapshot.rich.string as NSString) else { return false }
                let row = index.index(at: range.location + max(0, range.length - 1))
                plan = try DocsWritingBoundary.blank(in: index, after: index.blocks[row].id)
            }
            onOrganizeBlocks()
            try applyBlockPlan(plan, from: snapshot, openChooser: chooser, immediate: true)
            if gap != nil { gapJump = blockJump?.id }
            return true
        } catch {
            showToast("Couldn’t insert a block. Check the document and try again.")
            return false
        }
    }

    private func applyBlockPlan(_ plan: TextBlockPlan, from snapshot: TextBlockSnapshot,
                                openChooser: Bool = false, immediate: Bool = false,
                                revealFocus: Bool = true, focusOverride: UUID? = nil) throws {
        guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
        try checkSnapshot(snapshot, immediate: immediate)
        var before = document
        if before.textBlocks?.count != snapshot.index.blocks.count { before.textBlocks = snapshot.index.blocks }
        let color = isPaperDark ? UIColor(white: 0.93, alpha: 1) : UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)
        let updated = try TextBlockRTF.applying(plan, rich: snapshot.rich, to: before, foreground: color)
        let targetID = focusOverride ?? plan.destinationID
        if openChooser || immediate {
            let body = try DocsInsertionBody(updated, focus: targetID, caret: 0, dark: isPaperDark,
                                             width: max(220, effectiveColumnWidth - 4))
            try persistInsertion(updated)
            commitStructuredEdit(updated, focus: targetID, prepared: body, revealFocus: revealFocus)
            if openChooser { blockMenuTarget = (targetID, true) }
        } else {
            commitStructuredEdit(updated, focus: targetID, revealFocus: revealFocus)
        }
    }

    private func insertTemplate(_ source: VeritasDocument, at target: TextBlockSnapshot,
                                immediate: Bool = false, newPrivateBoard: DocsPrivateBoard? = nil) throws {
        guard !docViewMode.isReadOnly else { throw TextBlockError.stale }
        try checkSnapshot(target, immediate: immediate)
        let insertion = try TextBlockRTF.insert(source, at: target, into: document, dark: isPaperDark,
                                                width: max(220, effectiveColumnWidth - 4))
        var nextNote = insertion.note
        if let newPrivateBoard {
            nextNote.docsPrivateBoards = (nextNote.docsPrivateBoards ?? []) + [newPrivateBoard]
        }
        commitStructuredEdit(nextNote, focus: insertion.first)
    }

    private func commitStructuredEdit(_ updated: VeritasDocument, focus: UUID?,
                                      prepared: DocsInsertionBody? = nil, operation: UUID = UUID(),
                                      revealFocus: Bool = true) {
        textFlushBox.endEditGroup?()
        pushDocUndo(alreadyFlushed: prepared != nil)
        selectedImageID = nil
        selectedTableID = nil
        selectedTableRange = nil
        editingTableCell = nil
        activeTappedLinkURL = nil
        document = updated
        let landing = focus == nil ? nil : pageAdvance.flatMap { prepared?.index.location(of: $0) }
        reloadStructuredText(at: landing, prepared: prepared, operation: operation)
        onSaveDocument(updated)
        ocrIndexer?.syncImagesImmediately(document: updated)
        blockBrowser = nil
        blockSession = nil
        advancedTarget = nil
        taskTarget = nil
        templateTarget = nil
        // A new cell page is hidden until Open. There is no body destination
        // to scroll to, resume typing in, or register as a return route yet.
        guard let focus else { return }
        let jump = TextBlockJump(address: .init(noteID: updated.id, blockID: focus))
        insertionJumpID = prepared == nil ? nil : jump.id
        if !revealFocus {
            pageLanding = jump.id
            gapJump = jump.id
        }
        if let prepared {
            if projectsPages && revealFocus { route.reveal(focus, in: prepared.index, enter: true) }
            insertionReveal = DocsInsertionReveal(operation: operation, owner: updated.id,
                revision: externalDocumentUndoNonce, origin: insertionOrigin, target: focus, jump: jump.id)
        }
        blockJump = jump
    }

    // All three object types use live UTF-16 offsets and share the same edit and undo path.
    private var collectionOffsets: [UUID: Int] {
        var offsets = Dictionary(uniqueKeysWithValues: document.collectionReferences.map {
            ($0.id, $0.position(in: document).textIndex)
        })
        for image in document.images where image.isAnchored { offsets[image.id] = image.anchorCharIndex }
        for table in document.tables where table.isAnchored { offsets[table.id] = table.anchorCharIndex }
        return offsets
    }

    private func commitBody(_ plain: String, _ data: Data?, _ blocks: [TextBlock], _ offsets: [UUID: Int]?) {
        guard railBridge?.lease.retired != true else { return }
        var updated = document
        updated.richBodyPlainText = plain
        if let data { updated.richBodyRTFData = data }
        updated.textBlocks = blocks
        DocsCellPages.sync(&updated)
        if let offsets {
            updated.updateCollectionTextOffsets(offsets)
            for (i, image) in document.images.enumerated() where image.isAnchored {
                if let offset = offsets[image.id] { updated.images[i].anchorCharIndex = offset }
            }
            for (i, table) in document.tables.enumerated() where table.isAnchored {
                if let offset = offsets[table.id] { updated.tables[i].anchorCharIndex = offset }
            }
        }
        updated.modifiedAt = Date()
        document = updated
        if recordSession == nil { store.scheduleSaveDocument(updated, debounce: 0.35) }
    }

    private func presentCollection(_ action: CollectionPlacementRequest.Action) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { return }
        let before = document.collectionReferences
        textFlushBox.flush?()
        // A pending text save can advance the tapped placement's UTF-16 offset.
        let route: CollectionPlacementRequest.Action
        switch action {
        case .open(let link), .manage(.some(let link)):
            guard before.contains(link), let current = document.collectionReferences.first(where: { $0.id == link.id })
            else { return }
            if case .open = action { route = .open(current) } else { route = .manage(current) }
        default: route = action
        }
        collectionRequest = .init(noteID: document.id, anchor: .text(activeCaretLocation), action: route)
        textFlushBox.endEditGroup?()
    }

    private func replaceWithCollection(_ source: TableCollectionSource, item: VeritasCollection) throws {
        guard recordSession == nil || recordDepth < CollectionRecordBody.maximumDepth else { throw CollectionPlacementError.stale }
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { throw CollectionPlacementError.stale }
        textFlushBox.flush?()
        let updated = try source.replacingTable(in: document, with: item)
        pushDocUndo(alreadyFlushed: true)
        document = updated
        selectedTableID = nil
        editingTableCell = nil
        selectedTableRange = nil
        isMultiSelectCellMode = false
        onSaveDocument(document)
        ocrIndexer?.syncTypedContentImmediately(document: document)
    }

    private func commitCollection(_ change: CollectionPlacementChange) throws {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              railBridge?.lease.retired != true else { throw CollectionPlacementError.stale }
        guard textFlushBox.flushForNavigation?() == true else { throw TextBlockError.cannotSave }
        guard let links = try change.updatedReferences(in: document), links != document.collectionReferences else { return }
        var updated = document
        try updated.setCollectionReferences(links)
        updated.modifiedAt = Date()
        pushDocUndo(alreadyFlushed: true)
        document = updated
        onSaveDocument(updated)
    }

    private var collectionCommands: some View {
        CollectionPlacementCommands(count: document.collectionReferences.count) { action in
            if case .insert = action, let option = TextDocSlashOption.allOptions.first(where: { $0.kind == .collection }) {
                runInsert(option)
            } else { presentCollection(action) }
        }
            .disabled(docViewMode.isReadOnly)
    }

    private func collectionDisplayHeight(_ size: CollectionPlacement.Size) -> CGFloat {
        DocsCollectionSizing.maxHeight(for: size, classic: classicToolbars)
    }

    private func collectionDisplayHeight(for link: CollectionReference) -> CGFloat {
        let size = link.position(in: document).size
        let cap = min(collectionDisplayHeight(size), sheetLimit(CGFloat(Self.tableTextGap)))
        guard !classicToolbars, let measured = collectionMeasuredHeights[link.id] else { return cap }
        return min(cap, max(DocsCollectionSizing.minimumCardHeight, measured))
    }

    /// Full-width text exclusions are shared by images, tables and Collections.
    private var anchoredObjectSpecs: [TextDocAnchoredObject] { anchoredSpecs(forSelection: false) }

    // TextKit wraps around an entire row. Direct selection must use only the
    // rendered object, without turning a horizontal resize into a text reflow.
    private func anchoredSpecs(forSelection: Bool) -> [TextDocAnchoredObject] {
        var specs: [TextDocAnchoredObject] = []
        let slots = photoSlots
        for img in document.images where img.isAnchored {
            let slot = slots[img.id]
            let frame = forSelection ? photoFrame(img, slot: slot) : slot?.frame
            specs.append(TextDocAnchoredObject(
                id: img.id,
                charIndex: img.anchorCharIndex ?? 0,
                height: photoHeight(img, slot: slot),
                gap: photoGap, rowLeader: slot?.leader, horizontalFrame: frame
            ))
        }
        for tbl in document.tables where tbl.isAnchored {
            let frame: CGRect? = forSelection ? selectionGridFrame(tbl, top: 0) : nil
            specs.append(TextDocAnchoredObject(
                id: tbl.id,
                charIndex: tbl.anchorCharIndex ?? 0,
                height: frame?.height ?? gridHeight(tbl),
                gap: CGFloat(Self.tableTextGap), horizontalFrame: frame
            ))
        }
        for link in document.collectionReferences {
            let placement = link.position(in: document)
            let height = collectionDisplayHeight(for: link)
            let width = collectionWidth(placement.size)
            let frame = CGRect(x: (effectiveColumnWidth - width) / 2, y: 0, width: width, height: height)
            specs.append(.init(id: link.id, charIndex: placement.textIndex,
                               height: height, gap: CGFloat(Self.tableTextGap),
                               horizontalFrame: forSelection ? frame : nil))
        }
        for item in docsMediaProjection.owned {
            guard let owner = item.blockID else { continue }
            specs.append(.init(id: item.placementID, charIndex: -1,
                               height: mediaHeight(item), gap: 8, mediaOwner: owner))
        }
        for block in document.textBlocks ?? [] {
            if let content = block.content {
                // Resolve against the live index, including unsaved typing and divider attachments.
                let stride = docViewMode == .pages && content == .pageBreak
                    ? DocsPageBreakLayout.sheetStride(columnWidth: effectiveColumnWidth) : 0
                let gap: CGFloat
                if !classicToolbars, case .whiteboard = content { gap = 16 } else { gap = 8 }
                specs.append(.init(id: block.id, charIndex: -1, height: previewHeight(content), gap: gap,
                                   sheetStride: stride, isPageBreak: content == .pageBreak))
            }
        }
        return specs
    }

    /// On-screen top Y for an object: live rect while dragging, resolved flowing Y when anchored.
    private func displayTopY(id: UUID, modelY: Double, isAnchored: Bool) -> CGFloat {
        if let draft = imagePreview, draft.original.id == id, !draft.resize, draft.liftedPhoto == nil {
            return CGFloat(draft.rect.y)
        }
        if isAnchored { return anchoredYById[id] ?? CGFloat(modelY) }
        return CGFloat(modelY)
    }

    private func showsObject(_ id: UUID, anchored: Bool) -> Bool {
        anchored ? !hiddenObjects.contains(id) : openedPage == nil
    }

    private func computeTextExclusionRects() -> [CGRect] {
        guard openedPage == nil else { return [] }
        var rects: [CGRect] = []
        let colW = effectiveColumnWidth

        for original in document.images where !original.isAnchored {
            var img = original
            img.rect = displayedRect(original)
            switch img.textWrapMode {
            case .wrapSquare:
                rects.append(CGRect(x: max(0, img.rect.x - 8), y: max(0, img.rect.y - 6), width: img.rect.width + 16, height: img.rect.height + 12))
            case .breakText:
                rects.append(CGRect(x: 0, y: max(0, img.rect.y - Self.imageTextGap), width: colW, height: img.rect.height + Self.imageTextGap * 2))
            case .inFront:
                break
            }
        }

        for tbl in document.tables where !tbl.isAnchored {
            var rect = displayedRect(tbl)
            rect.height = Double(gridHeight(tbl))
            switch tbl.textWrapMode {
            case .wrapSquare:
                rects.append(CGRect(x: max(0, rect.x - 8), y: max(0, rect.y - 6), width: rect.width + 16, height: rect.height + 14))
            case .breakText:
                rects.append(CGRect(x: 0, y: max(0, rect.y - Self.tableTextGap), width: colW, height: rect.height + Self.tableTextGap * 2))
            case .inFront:
                break
            }
        }
        return rects
    }

    // MARK: - Top Navigation & Menu Chrome

    private func reviewDocsExport(_ format: DocsExportFormat = .pdf, backup: Bool = false) {
        guard ownsActivePane, !railHasDraft, textFlushBox.pendingBody == nil, document.id == textDocSessionID,
              exportSource == nil, !directLift else {
            showToast("Finish editing before opening Export.")
            return
        }
        if directLayout != nil || !directSelection.isEmpty {
            guard let layout = directLayout, let live = textFlushBox.snapshot?(),
                  let source = DocsExportSource.selectedBlocks(directSelection, layout: layout, document: document,
                                                              live: live, origin: insertionOrigin,
                                                              revision: externalDocumentUndoNonce,
                                                              format: format, reviewBackup: backup) else {
                showToast("Select the blocks again before exporting.")
                return
            }
            closeDirect()
            exportSource = source
            return
        }
        guard let selected = textFlushBox.currentSelection?(), textFlushBox.flushForNavigation?() == true,
              selected == textFlushBox.currentSelection?(), let snapshot = textFlushBox.snapshot?(),
              let source = DocsExportSource(document: document, snapshot: snapshot, route: route,
                                            range: selected, origin: insertionOrigin,
                                            revision: externalDocumentUndoNonce,
                                            initialFormat: format, reviewBackup: backup) else {
            showToast("Finish editing and reopen Export from the intended page or selection.")
            return
        }
        exportSource = source
    }

    @ViewBuilder private var exportItems: some View {
        if !classicToolbars {
            Button { reviewDocsExport() } label: {
                Label("Export & Preview…", systemImage: "square.and.arrow.up.on.square")
            }
            Divider()
        }
        Button { if classicToolbars { exportDocumentRTF() } else { reviewDocsExport(.rtf) } } label: {
            Label("Export as Document (.rtf)", systemImage: "doc.text")
        }
        Button { if classicToolbars { exportDocumentMarkdown() } else { reviewDocsExport(.markdown) } } label: {
            Label("Export as Markdown (.md)", systemImage: "doc.plaintext")
        }
        Divider()
        Button { if classicToolbars { onExportPDF() } else { reviewDocsExport(.pdf) } } label: {
            Label("Export as PDF", systemImage: "doc.richtext")
        }
        Button { if classicToolbars { onExportVeritas() } else { reviewDocsExport(backup: true) } } label: {
            Label("Export Full Veritas Note (.veritas)", systemImage: "archivebox")
        }
    }

    @ViewBuilder private var viewItems: some View {
        if !docViewMode.isReadOnly {
            Button("Focus Mode", systemImage: "arrow.up.left.and.arrow.down.right") { handleShortcut(.focus) }
        }
        if openDaily != nil {
            Button(DocsStrings.label("Daily Notes"), systemImage: "calendar") { handleShortcut(.dates) }
        }
        Picker("View Mode", selection: Binding(
            get: { docViewMode },
            set: { setViewMode($0) }
        )) {
            ForEach(TextDocViewMode.allCases) { mode in
                Label(mode.title, systemImage: mode.symbol).tag(mode)
            }
        }
        .pickerStyle(.inline)

        Divider()

        Button {
            adjustZoom(by: -TextDocZoom.step)
        } label: {
            Label("Zoom Out", systemImage: "minus.magnifyingglass")
        }
        .disabled(resolvedZoom <= TextDocZoom.minZoom + 0.001)

        Button {
            resetZoom()
        } label: {
            Label("Actual Size — \(Int((resolvedZoom * 100).rounded()))%", systemImage: "1.magnifyingglass")
        }

        Button {
            adjustZoom(by: TextDocZoom.step)
        } label: {
            Label("Zoom In", systemImage: "plus.magnifyingglass")
        }
        .disabled(resolvedZoom >= maxFittingZoom - 0.001)

        Divider()

        Button("Pages & Blocks", systemImage: "rectangle.3.group") { presentBlocks() }
        if openBlock != nil {
            Button("Block Backlinks", systemImage: "link") { handleShortcut(.backlinks) }
        }
        if !docViewMode.isReadOnly {
            Button("Paste Block Link", systemImage: "link") {
                guard let raw = UIPasteboard.general.string, let url = URL(string: raw),
                      let address = TextBlockAddress(url: url) else {
                    showToast("Copy a link from Pages & Blocks first")
                    return
                }
                let label = selectedTextForLink.isEmpty ? "Linked paragraph" : selectedTextForLink
                dispatchCommand(.insertLink(text: label, url: address.url))
            }
        }
        Toggle(isOn: outlineBinding) {
            Label("Outline", systemImage: "list.bullet.indent")
        }

    }

    @ViewBuilder private var moreItems: some View {
        Button(docViewMode.isReadOnly ? "Browse Blocks" : "Select Block",
               systemImage: "checkmark.circle") { selectInline() }
            .disabled(!canSelectBlock)
        if !classicToolbars && !docViewMode.isReadOnly {
            Button(DocsStrings.label("Organize Blocks"), systemImage: "list.bullet.indent") { organizeBlocks() }
                .disabled(!canSelectBlock)
        }
        if !docViewMode.isReadOnly {
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    showCalculator.toggle()
                }
            } label: {
                Label(showCalculator ? "Hide Calculator" : "Calculator", systemImage: "plus.forwardslash.minus")
            }

            Button {
                runTableCommand()
            } label: {
                Label("Insert Table", systemImage: "tablecells")
            }
            customTableButton
            collectionCommands

            Button {
                openAddLinkPrompt()
            } label: {
                Label("Add Link", systemImage: "link")
            }
        }

        if !detectedHeadings.isEmpty {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showHeadingOutlineCard.toggle() }
            } label: {
                Label("Headings Outline (\(detectedHeadings.count))", systemImage: "list.bullet.indent")
            }
        }

        Divider()

        Button("Search in Document", systemImage: "magnifyingglass", action: toggleFind)
        if classicToolbars && !docViewMode.isReadOnly {
            Button(DocsStrings.label("Page Style"), systemImage: "paintbrush", action: openPageStyle)
        }
        if recordSession == nil {
            Toggle("Classic toolbars", isOn: $prefersClassicToolbars)

            Button {
                onOpenTemplates()
            } label: {
                Label("Paper Background & Theme", systemImage: "doc.text.image")
            }
            .disabled(docViewMode.isReadOnly)

            Button {
                onOpenAudioSheet()
            } label: {
                Label("Audio Recordings & Sync", systemImage: "waveform")
            }

            Divider()

            Button {
                onOpenSettings()
            } label: {
                Label("App Settings", systemImage: "gearshape")
            }
        }

    }

    private var docsHistory: some View {
        Group {
            docsButton("Undo", "arrow.uturn.backward", performUndo)
                .disabled(!undoAvailable)
            docsButton("Redo", "arrow.uturn.forward", performRedo)
                .disabled(!redoAvailable)
        }
    }

    private func docsGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.body.weight(.medium))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func docsButton(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        let localized = DocsStrings.label(title)
        return Button(action: action) { docsGlyph(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(localized)
            .help(localized)
    }

    private var findVisible: Bool {
        classicToolbars ? showSearchBar : (showOutlinePanel && railMode == .documents && inspectorTab == .find)
    }

    private func rememberKeyboard(_ panel: TextDocCoordinatorFlushBox.Panel) {
        textFlushBox.keyboardReturn = nil
        guard ownsActivePane, textFlushBox.hasCaret?() == true,
              let range = textFlushBox.currentSelection?() else { return }
        textFlushBox.keyboardReturn = (panel, document.id, insertionOrigin, externalDocumentUndoNonce, range)
    }

    private func returnFromPanel(_ panel: TextDocCoordinatorFlushBox.Panel) {
        guard let saved = textFlushBox.keyboardReturn, saved.panel == panel else { return }
        textFlushBox.keyboardReturn = nil
        DispatchQueue.main.async {
            guard textFlushBox.keyboardReturn == nil, saved.owner == document.id,
                  saved.origin == insertionOrigin, saved.revision == externalDocumentUndoNonce,
                  !findVisible, quickLookTarget == nil, !showDocsFormatting, !insertVisible,
                  !showingInsertPicker, presentedFile == nil, canInsert,
                  let body = textFlushBox.activeView, body.selectedRange == saved.range,
                  !body.isFirstResponder else { return }
            _ = resumeBody(body, at: saved.range)
        }
    }

    private func toggleFind() {
        if !findVisible { rememberKeyboard(.find) }
        if classicToolbars {
            showSearchBar.toggle()
            if !showSearchBar {
                searchQuery = ""
                replaceQuery = ""
                searchMatchCount = 0
                activeSearchMatch = 0
            }
        } else {
            if showOutlinePanel && railMode == .documents && inspectorTab == .find {
                withAnimation(selectionMotion) { showOutlinePanel = false }
                searchQuery = ""
                replaceQuery = ""
                searchMatchCount = 0
                activeSearchMatch = 0
            } else {
                inspectorTab = .find
                selectRail(.documents)
            }
        }
    }

    private var docsNavigation: some View {
        HStack(spacing: 0) {
            railButton
            if hasInspectorReturn {
                docsButton("Back to previous page", "chevron.left", navigateBack)
            }
            if isSplitSecondary {
                if let onSwapSplit {
                    docsButton("Swap panes", "arrow.left.arrow.right") {
                        if railBridge != nil { navigateRail(.swap) } else { onSwapSplit() }
                    }
                }
                if let onCloseSplit {
                    docsButton("Close pane", "xmark") {
                        if railBridge != nil { navigateRail(.close) } else { onCloseSplit() }
                    }
                }
            } else {
                docsButton("Back", "chevron.left", onBack)
            }
            if documentAreaWidth >= 740 {
                Button("Pages & Blocks") { presentBlocks() }
                    .buttonStyle(.plain)
                    .foregroundStyle(palette.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 8)
            }
            Button { presentBlocks() } label: {
                Text(document.title.isEmpty ? "Untitled" : document.title)
                    .lineLimit(1)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open Pages and Blocks")
            Spacer(minLength: 0)
        }
    }

    private var docsMore: some View {
        Menu {
            Button("Quick Open", systemImage: "magnifyingglass") { presentFolder(.quick) }
                .disabled(!quickEligible)
            if !docViewMode.isReadOnly {
                Button("Quick Entry", systemImage: "square.and.pencil") { presentFolder(.entry) }
                    .disabled(!quickEligible)
            }
            if !hasWideDocActions {
                ControlGroup {
                    Button(DocsStrings.label("Undo"), systemImage: "arrow.uturn.backward", action: performUndo)
                        .disabled(!undoAvailable)
                    Button(DocsStrings.label("Redo"), systemImage: "arrow.uturn.forward", action: performRedo)
                        .disabled(!redoAvailable)
                }
                Menu("Export", systemImage: "square.and.arrow.up") { exportItems }
            }
            if !docViewMode.isReadOnly {
                Button(DocsStrings.label("Page Style"), systemImage: "paintbrush", action: openPageStyle)
                Button("Attach File", systemImage: "paperclip") {
                    do { try presentFile(nil) } catch { showToast(error.localizedDescription) }
                }
                if !classicToolbars {
                    Button("Import Markdown…", systemImage: "doc.badge.plus") {
                        do {
                            guard ownsActivePane, markdownPicker == nil, pickedMarkdown == nil,
                              readingMarkdown == nil, pendingMarkdownReview == nil,
                                  stagedMarkdownImport == nil else { throw TextBlockError.stale }
                            markdownPicker = try captureInsertion(nil)
                        } catch { showToast(error.localizedDescription) }
                    }
                }
                Button("New Sketch", systemImage: "scribble.variable") { sketchTicket = mediaTicket(nil) }
                Menu("Text Size", systemImage: "textformat.size") {
                    Button("Zoom Out", systemImage: "minus.magnifyingglass") { adjustZoom(by: -TextDocZoom.step) }
                        .disabled(resolvedZoom <= TextDocZoom.minZoom + 0.001)
                    Button("Actual Size — \(Int((resolvedZoom * 100).rounded()))%", systemImage: "1.magnifyingglass", action: resetZoom)
                    Button("Zoom In", systemImage: "plus.magnifyingglass") { adjustZoom(by: TextDocZoom.step) }
                        .disabled(resolvedZoom >= maxFittingZoom - 0.001)
                }
                Toggle(isOn: Binding(
                    get: { document.textPageStyle?.wide == true },
                    set: { newWide in
                        var draft = DocsPageDraft(document)
                        draft.style.wide = newWide
                        try? applyPageStyle(draft, photo: nil)
                    }
                )) {
                    Label("Wide Page", systemImage: "rectangle.arrowtriangle.2.outward")
                }
            }
            Divider()
            Button("Find in Page", systemImage: "magnifyingglass", action: toggleFind)
            Toggle(isOn: outlineBinding) {
                Label("Table of Contents", systemImage: "list.bullet.indent")
            }
            Menu("View", systemImage: "rectangle.grid.1x2") {
                Button("Page Info & Stats", systemImage: "info.circle") { showPageInfo = true }
                Button(DocsStrings.label("Tasks"), systemImage: "checkmark.circle") {
                    inspectorTab = .tasks
                    selectRail(.documents)
                }
                Button("Attachments", systemImage: "paperclip") {
                    inspectorTab = .attachments
                    selectRail(.documents)
                }
                Divider()
                viewItems
            }
            Divider()
            moreItems
        } label: { docsGlyph("ellipsis") }
        .accessibilityLabel("Document options")
    }

    /// Record-mode tools that used to sit in the duplicate child `docsHeader`.
    /// The record page threads this single group into its one breadcrumb/action bar.
    private var hasWideDocActions: Bool {
        documentAreaWidth >= (recordSession == nil ? 620 : 840)
    }

    @ViewBuilder private var docsHeaderActions: some View {
        if hasWideDocActions {
            HStack(spacing: 0) { docsHistory }
                .background(palette.primaryText.opacity(0.055), in: Capsule())
                .padding(.trailing, 10)
        }
        HStack(spacing: 0) {
            if hasWideDocActions {
                docsButton("Find in document", "magnifyingglass", toggleFind)
                if !docViewMode.isReadOnly { docsButton("Page Style", "paintbrush", openPageStyle) }
                Menu { exportItems } label: { docsGlyph("square.and.arrow.up") }
                    .accessibilityLabel("Export")
            }
            docsMore
        }
        .background(palette.primaryText.opacity(0.055), in: Capsule())
    }

    private var recordTools: some View {
        HStack(spacing: 0) {
            docsButton("Blocks", "list.bullet.indent") { presentBlocks() }
            docsHeaderActions
        }
        .foregroundStyle(palette.primaryText)
        .tint(palette.primaryText)
    }

    private var docsHeader: some View {
        HStack(spacing: 0) {
            if openedPage != nil { pageNavigation }
            else if recordSession != nil {
                Button("Blocks", systemImage: "list.bullet.indent") { presentBlocks() }
                Spacer(minLength: 0)
            } else { docsNavigation }
            docsHeaderActions
        }
        .foregroundStyle(palette.primaryText)
        .tint(palette.primaryText)
        .padding(.horizontal, documentAreaWidth < 500 ? 4 : 12)
        .padding(.vertical, 7)
        .background(.regularMaterial)
    }

    @ViewBuilder private var docsContextBar: some View {
        if let target = styleTarget {
            let block = target.source.index.blocks[target.source.caret]
            DocsStylePanel(state: activeStyleSnapshot,
                           wholeRows: DocsStyleScope.wholeRows(target.selection, target.source.rich.string as NSString),
                           dark: isPaperDark, copied: copiedFormat != nil,
                           command: { if styleTarget?.id == target.id { styleCommand($0) } },
                           convert: { kind in
                               guard styleTarget?.id == target.id else { return }
                               if kind == .page && block.kind == .paragraph { makeStylePage(target, kind: .page) }
                               else { convertParagraph(kind) }
                           },
                           card: { if styleTarget?.id == target.id { makeStylePage(target, kind: .card) } },
                           pageSelected: block.kind == .page && block.card == nil,
                           cardSelected: block.kind == .page && block.card != nil,
                           copy: { if styleTarget?.id == target.id { copyFormat() } },
                           more: {
                               guard styleTarget?.id == target.id, ownsActivePane,
                                     (try? validateInsertion(target)) != nil else { return }
                               rememberKeyboard(.formatting)
                               showDocsFormatting = true
                           }, close: { if styleTarget?.id == target.id { closeStyle() } })
                .popover(isPresented: $showDocsFormatting) {
                    docsFormatting.presentationCompactAdaptation(.sheet)
                            .onDisappear { returnFromPanel(.formatting) }
                }
        } else {
            HStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    editingStrip.fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal, showsIndicators: false) { editingStrip }
                }
                Divider().frame(height: 26)
                docsButton(bodyFocused ? "Hide Keyboard" : "Show Keyboard",
                           bodyFocused ? "keyboard.chevron.compact.down" : "keyboard") {
                    guard let body = textFlushBox.activeView, body.markedTextRange == nil else { return }
                    if body.isFirstResponder { textFlushBox.keyboardReturn = nil; body.resignFirstResponder() }
                    else { onOrganizeBlocks(); body.becomeFirstResponder() }
                }
            }
            .frame(maxWidth: 760)
            .buttonStyle(.plain)
            .foregroundStyle(palette.primaryText)
            .tint(palette.primaryText)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.6).allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var editingStrip: some View {
        if activeStyleSnapshot.hasSelection {
            HStack(spacing: documentAreaWidth > 720 ? 28 : 8) {
                DocsHighlightButton(state: activeStyleSnapshot, dark: isPaperDark,
                                    capture: { try? captureInsertion(nil) }, apply: { target, command in
                    guard (try? validateInsertion(target)) != nil else { showToast("Selection changed"); return }
                    styleCommand(command)
                })
                inlineKey("Bold", "bold", activeStyleSnapshot.isBold, .toggleBold)
                inlineKey("Italic", "italic", activeStyleSnapshot.isItalic, .toggleItalic)
                inlineKey("Strikethrough", "strikethrough", activeStyleSnapshot.isStrikethrough, .toggleStrikethrough)
                inlineKey("Code", "chevron.left.forwardslash.chevron.right", activeStyleSnapshot.blockStyle == .monospaced, .toggleInlineCode)
                docsButton("Add or edit link", "link") {
                    guard let target = try? captureInsertion(nil) else { return }
                    insertLinkTarget = target
                    openAddLinkPrompt()
                }
                Button { openInline(.formula) } label: {
                    Text("√x").font(.system(size: 19, weight: .medium)).frame(width: 44, height: 44)
                }.accessibilityLabel("Formula")
                docsButton("Mention block", "at") { openInline(.mention) }
                Menu {
                    Button("Style", action: openStyle)
                    Button("Underline") { styleCommand(.toggleUnderline) }
                    Button(DocsStrings.label("Select Block")) { selectInline() }
                    Button("Insert") { openInsert() }
                    copyMenu
                    Button("Copy Format", action: copyFormat)
                    Button("Paste Format") { styleCommand(.pasteFormat) }.disabled(copiedFormat == nil)
                } label: { docsGlyph("ellipsis.circle") }.accessibilityLabel("Selection actions")
                if ownsRecording { docsButton("Stop recording", "stop.circle.fill", toggleAudioRecording) }
            }
        } else {
            HStack(spacing: 7) {
                DocsListMenu(state: activeStyleSnapshot, command: styleCommand,
                             toggle: { convertParagraph(.section) })
                Button(action: openStyle) { Text("Aa").font(.headline).frame(width: 44, height: 44) }
                    .accessibilityLabel("Text style")
                Menu {
                    Button(DocsStrings.label("Select Block"), systemImage: "checkmark.circle") { selectInline() }.disabled(!canSelectBlock)
                    Button("Create or edit task", systemImage: "checklist") { presentBlocks(task: true) }
                    Button("Insert table", systemImage: "tablecells") { runTableCommand() }
                    Button("Photo Library", systemImage: "photo") {
                        if recordSession != nil, let action = TextDocSlashOption.allOptions.first(where: { $0.kind == .image }) {
                            runInsert(action)
                        } else { onInsertPhotoLibrary() }
                    }
                    Button("Add Link", systemImage: "link") { openAddLinkPrompt() }
                    Button(ownsRecording ? "Stop recording" : "Record audio", action: toggleAudioRecording)
                    Menu("View") { viewItems }
                } label: { docsGlyph("ellipsis").rotationEffect(.degrees(90)) }.accessibilityLabel("More")
                docsButton("Select Block", "checkmark.circle") { selectInline() }
                    .disabled(!canSelectBlock)
                let room = max(0, min(150, (documentAreaWidth - 460) / 2))
                Spacer().frame(width: room)
                if insertVisible {
                    Button(action: cancelInsert) { docsGlyph("xmark.circle.fill") }
                        .accessibilityLabel("Close Insert")
                } else {
                    DocsPlusButton(tint: UIColor(palette.accentBlue), capture: {
                        guard ownsActivePane, !insertVisible else { return nil }
                        return try? captureInsertion(nil)
                    }, choices: { availableCommands }, select: choosePlus,
                    canCaptureText: { liveTextBody(for: $0) != nil })
                    .frame(width: 44, height: 44)
                    .help("Insert")
                }
                Spacer().frame(width: room)
                Menu {
                    ForEach(DocsRule.allCases, id: \.self) { rule in
                        Button(rule.preview + "  " + rule.rawValue) { styleCommand(.separator(rule)) }
                    }
                    Divider()
                    Button("Page Break", systemImage: "doc.badge.plus") { changePageBreak() }
                } label: {
                    docsGlyph("rectangle.split.1x2")
                }.accessibilityLabel("Separator").help("Separator or Page Break")
                Menu {
                    Button("Paste") { textFlushBox.activeView?.paste(nil) }
                    Button("Paste and Match Style") { (textFlushBox.activeView as? WordUndoTextView)?.pasteMatchingStyle() }
                    Button("Copy Format", action: copyFormat)
                    Button("Paste Format") { styleCommand(.pasteFormat) }.disabled(copiedFormat == nil)
                } label: { docsGlyph("doc.on.clipboard") }.accessibilityLabel("Clipboard")
                if ownsRecording { docsButton("Stop recording", "stop.circle.fill", toggleAudioRecording) }
            }
        }
    }

    private func inlineKey(_ title: String, _ symbol: String, _ active: Bool, _ command: TextDocFormatCommand) -> some View {
        docsButton(title, symbol) { styleCommand(command) }
            .background(active && !activeStyleSnapshot.mixed ? palette.accentBlue.opacity(0.18) : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .accessibilityAddTraits(active && !activeStyleSnapshot.mixed ? .isSelected : [])
    }

    private var copyMenu: some View {
        Menu("Copy As") {
            ForEach(DocsCopy.allCases, id: \.self) { mode in
                Button(mode.rawValue) {
                    guard let body = textFlushBox.activeView, body.markedTextRange == nil,
                          body.selectedRange.length > 0 else { return }
                    do {
                        let rich = body.textStorage.attributedSubstring(from: body.selectedRange)
                        UIPasteboard.general.items = [try mode.payload(rich)]
                        showToast("Copied as " + mode.rawValue)
                    } catch { showToast(error.localizedDescription) }
                }
            }
        }
    }

    private func closeStyle() {
        styleTarget = nil
        showDocsFormatting = false
    }

    private func openStyle() {
        do { styleTarget = try captureInsertion(nil) }
        catch { showToast("Finish editing before changing Style") }
    }

    private func styleCommand(_ command: TextDocFormatCommand) {
        guard ownsActivePane, selectedImageID == nil, selectedTableID == nil,
              canInsert, let body = textFlushBox.activeView as? WordUndoTextView, let apply = body.onStyle,
              body.window != nil, body.markedTextRange == nil, body.isEditable,
              DocsTextBoundaries.complete(body.selectedRange, in: body.textStorage.string as NSString) else { return }
        do {
            if let target = styleTarget { try validateInsertion(target) }
            onOrganizeBlocks()
            apply(command, copiedFormat)
            if styleTarget != nil { styleTarget = try captureInsertion(nil) }
            if case .pasteFormat = command { showToast("Format pasted") }
        } catch {
            styleTarget = nil
            showToast("Selection changed. Choose Style again.")
        }
    }

    private func copyFormat() {
        guard let body = textFlushBox.activeView, let snapshot = textFlushBox.snapshot?(),
              snapshot.noteID == document.id else { return }
        if let target = styleTarget, (try? validateInsertion(target)) == nil { styleTarget = nil; return }
        let attributes = snapshot.offset < snapshot.rich.length
            ? snapshot.rich.attributes(at: snapshot.offset, effectiveRange: nil) : body.typingAttributes
        copiedFormat = DocsFormat(attributes, line: snapshot.titles[snapshot.caret],
                                  focus: snapshot.index.blocks[snapshot.caret].focusRule == true)
        styleTarget = nil
        showToast("Format copied")
    }

    private func makeStylePage(_ target: DocsInsertion, kind: TextDocSlashOption.Kind) {
        guard ownsActivePane, (try? validateInsertion(target)) != nil,
              let option = TextDocSlashOption.allOptions.first(where: { $0.kind == kind }) else { return }
        let index = target.source.index
        let rows = DocsLists.rows(index, target.selection)
        guard rows.lowerBound == rows.upperBound, index.blocks[rows.lowerBound].kind == .paragraph,
              DocsStyleScope.wholeRows(target.selection, target.source.rich.string as NSString) else {
            showToast("Choose a single paragraph for the new page")
            return
        }
        var insertion = target
        insertion.stayInParent = true
        if insertion.boundary == nil {
            let block = index.blocks[target.source.caret]
            if target.source.titles[target.source.caret].isEmpty {
                insertion.reservedBlock = block.id
            } else {
                insertion.selectedBlock = block.id
            }
        }
        closeStyle()
        insertMenu = insertion
        runInsert(option)
    }

    private func convertParagraph(_ kind: TextBlock.Kind) {
        do {
            if let target = styleTarget { try validateInsertion(target) }
            let target = try captureInsertion(nil)
            let index = target.source.index
            let rows = DocsLists.rows(index, target.selection)
            guard rows.lowerBound == rows.upperBound, DocsStyleScope.wholeRows(target.selection, target.source.rich.string as NSString) else { throw TextBlockError.invalidSelection }
            let row = rows.lowerBound
            let block = index.blocks[row]
            let isDoubleToggleOff = block.kind == .section && kind == .section
            if isDoubleToggleOff {
                let anchoredRows = DocsPageFlow.occupiedRows(in: index, offsets: collectionOffsets,
                                                              owners: DocsPageFlow.mediaOwners(document))
                if DocsPageFlow.hasSingleEmptyPlaceholderChild(
                    at: row, in: index, text: target.source.rich.string as NSString, anchoredRows: anchoredRows
                ) {
                    let placeholderID = index.blocks[row + 1].id
                    let color = isPaperDark ? UIColor(white: 0.93, alpha: 1) : UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)
                    let width = max(220, effectiveColumnWidth - 4)
                    var before = document
                    if before.textBlocks?.count != index.blocks.count { before.textBlocks = index.blocks }
                    let ungroup = try TextBlockPlan(index, first: block.id, action: .ungroup)
                    let ungrouped = try TextBlockRTF.applying(ungroup, rich: target.source.rich, to: before, foreground: color)
                    let intermediate = try DocsInsertionBody(ungrouped, focus: block.id, caret: 0, dark: isPaperDark, width: width)
                    let dropPlaceholder = try TextBlockPlan(intermediate.index, first: placeholderID, action: .delete)
                    let cleaned = try TextBlockRTF.applying(dropPlaceholder, rich: intermediate.rich, to: ungrouped, foreground: color)
                    let finalBody = try DocsInsertionBody(cleaned, focus: block.id, caret: 0, dark: isPaperDark, width: width)
                    styleTarget = nil
                    try persistInsertion(cleaned)
                    commitStructuredEdit(cleaned, focus: block.id, prepared: finalBody)
                    return
                }
            }
            let action: TextBlockPlan.Action = block.kind == kind ? .ungroup : .convert(kind)
            let plan = try TextBlockPlan(index, first: block.id, action: action)
            styleTarget = nil
            try applyBlockPlan(plan, from: target.source, immediate: true)
        } catch { showToast("Choose a single text block to change its type") }
    }

    private func openInline(_ mode: DocsInlineRequest.Mode) {
        guard let target = try? captureInsertion(nil), target.selection.length > 0 else { return }
        inlineRequest = DocsInlineRequest(target: target, mode: mode)
    }

    private func configureCard(_ row: DocsPageRow) {
        guard !docViewMode.isReadOnly, textFlushBox.endBodyEditing?() == true else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              snapshot.index.blocks.contains(row.block) else { return }
        closeDirect()
        styleTarget = nil
        cardRequest = DocsCardRequest(row: row, session: DocsBlockSession(snapshot, note: document,
                                      revision: externalDocumentUndoNonce, offset: snapshot.index.location(of: row.id)))
    }

    private func applyCard(_ request: DocsCardRequest, _ card: TextPageCard?, photo: UIImage?) throws {
        let snapshot = request.session.snapshot
        guard cardRequest?.id == request.id, !docViewMode.isReadOnly, blockJump == nil,
              request.session.accepts(document, revision: externalDocumentUndoNonce) else { throw TextBlockError.stale }
        try checkSnapshot(snapshot, immediate: true)
        var style = card
        if let photo, style != nil {
            guard let asset = PDFAndExportManager.preparedImageAssetData(from: photo) else { throw TextBlockError.cannotSave }
            style?.backgroundFilename = try DocsPrivateBoardStore.importVerifiedAssetData(asset.data, fileExtension: asset.fileExtension, store: store)
        }
        guard request.row.block.card != style else { return }
        let plan = try TextBlockPlan(snapshot.index, first: request.row.id, action: .presentation(style))
        try applyBlockPlan(plan, from: snapshot, immediate: true)
        insertionJumpID = nil
        pageLanding = blockJump?.id
        gapJump = blockJump?.id
    }

    private func showHeading(_ item: TextDocHeadingItem) {
        if let id = UUID(uuidString: item.id),
           textFlushBox.snapshot?()?.index.location(of: id) != nil {
            if projectsPages && pageRows.contains(where: { $0.id == id && $0.block.kind == .page }) {
                enterPage(id, fromInspector: true)
            } else {
                revealBlock(id, fromInspector: true)
            }
        } else {
            // An obsolete character offset may now address an unrelated paragraph.
            showToast("Heading changed. Choose it again in Outline.")
        }
    }

    private func stageCover(_ choice: DocsCoverMenu.Choice, original: TextPageStyle) {
        guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
              openedPage == nil, pageDraft == nil, activePageStyle == original else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        var draft = DocsPageDraft(document)
        draft.opensCover = true
        switch choice {
        case .position: break
        case .image(let image):
            draft.coverPhoto = image
            draft.style.coverDescription = ""
            draft.style.coverPosition = 0.5
        case .illustration(let design): design.stage(in: &draft)
        case .remove:
            draft.style.coverFilename = nil
            draft.style.coverDescription = ""
            draft.style.coverPosition = 0.5
        }
        pageDraft = draft
    }

    private func openPageStyle() {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        pageDraft = DocsPageDraft(document)
    }

    private func applyPageStyle(_ draft: DocsPageDraft, photo: UIImage?, backdropPhoto: UIImage? = nil) throws {
        guard draft.accepts(document, reading: docViewMode.isReadOnly), textDocSessionID == draft.id else {
            throw TextBlockError.stale
        }
        guard draft.hasChanges || photo != nil || backdropPhoto != nil else { return }
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        var updated = document
        let updateText = draft.typographyChanged && draft.updateBody
        if updateText {
            guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == draft.id else { throw TextBlockError.stale }
            let body = DocsPageLayout.restyle(snapshot.rich, from: draft.original, to: draft.style)
            if !body.isEqual(to: snapshot.rich) {
                updated = try TextBlockRTF.saving(body, into: updated)
            }
        }
        var style = draft.resolvedStyle
        if let photo {
            guard let asset = PDFAndExportManager.preparedImageAssetData(from: photo) else { throw CocoaError(.fileWriteUnknown) }
            style.coverFilename = try DocsPrivateBoardStore.importVerifiedAssetData(asset.data, fileExtension: asset.fileExtension, store: store)
        }
        if let backdropPhoto {
            guard let asset = PDFAndExportManager.preparedImageAssetData(from: backdropPhoto) else { throw CocoaError(.fileWriteUnknown) }
            style.backdropFilename = try DocsPrivateBoardStore.importVerifiedAssetData(asset.data, fileExtension: asset.fileExtension, store: store)
            style.backdropKind = .image
        }
        updated.textPageStyle = style
        updated.paperColor = draft.paper
        updated.modifiedAt = Date()
        let reload = textChanged(in: updated)
        pushDocUndo()
        document = updated
        if reload { reloadStructuredText() }
        onSaveDocument(updated)
    }

    private var topChromeBar: some View {


        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                if isSplitSecondary {
                    if let onSwapSplit {
                        Button(action: onSwapSplit) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.accentBlue)
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Swap split panes")
                    }
                    if let onCloseSplit {
                        Button(action: onCloseSplit) {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Close split pane")
                    }
                } else {
                    Button(action: { onBack() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    if hasNoteSwitcherTarget {
                        Button(action: onToggleSwitcher) {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 4)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))

            Spacer()

            HStack(spacing: 4) {
                Button(action: performUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DocsStrings.label("Undo"))
                .disabled(!undoAvailable)
                .opacity(undoAvailable ? 1 : 0.35)

                Button(action: performRedo) {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DocsStrings.label("Redo"))
                .disabled(!redoAvailable)
                .opacity(redoAvailable ? 1 : 0.35)

                Divider().frame(height: 18)

                // Insert menu (Photos, Files, Scans, Table, Link, Checklist, Audio)
                Button { openInsert() } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }

                .accessibilityLabel("Insert")
                .disabled(docViewMode.isReadOnly)

                // Mic button for quick lecture/voice recording
                Button {
                    toggleAudioRecording()
                } label: {
                    Image(systemName: ownsRecording ? "mic.fill" : "mic")
                        .foregroundStyle(ownsRecording ? Color.red : palette.primaryText)
                        .frame(width: 36, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ownsRecording ? "Stop recording" : "Record audio")
                .disabled(docViewMode.isReadOnly && !ownsRecording)

                Menu {
                    exportItems
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }

                .accessibilityLabel("Export")

                // View menu: Pageless / Pages / Reading, zoom, and the docked Outline.
                Menu {
                    viewItems
                } label: {
                    Image(systemName: "textformat.size")
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }

                .accessibilityLabel("View")

                // Hamburger "..." menu (Calculator +/-, Table, Link, Heading Outline, Search, Templates, Audio Sync, Settings)
                Menu {
                    moreItems
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More options")
            }
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 6)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    // MARK: - Search & Audio Banners

    private var inNoteSearchStrip: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.secondaryText)
                TextField("Search text in document...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !searchQuery.isEmpty {
                    Text(searchMatchCount == 0 ? "No matches" : "\(min(activeSearchMatch + 1, searchMatchCount))/\(searchMatchCount)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(searchMatchCount == 0 ? palette.secondaryText : palette.accentBlue)
                        .monospacedDigit()
                        .fixedSize()
                }
                Button {
                    searchStep(-1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(searchMatchCount == 0)

                Button {
                    searchStep(1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(searchMatchCount == 0)

                Button {
                    searchQuery = ""
                    replaceQuery = ""
                    searchMatchCount = 0
                    activeSearchMatch = 0
                    showSearchBar = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Image(systemName: "arrow.2.squarepath")
                    .foregroundStyle(palette.secondaryText)
                TextField("Replace with...", text: $replaceQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                Button("Replace") {
                    searchReplaceCurrent()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accentBlue)
                .disabled(searchMatchCount == 0)

                Button("Replace All") {
                    searchReplaceAll()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accentBlue)
                .disabled(searchMatchCount == 0)
            }
            .disabled(docViewMode.isReadOnly)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }

    private func dispatchSearch(_ cmd: TextDocSearchCommand) {
        pendingSearchCommand = cmd
        searchCommandNonce &+= 1
    }

    // MARK: - Unified Find & Replace (rich-text body + table cells)

    private func searchableTables() -> Set<UUID>? {
        guard !classicToolbars, findOptions.pageOnly else { return nil }
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              let rows = findOptions.rows(in: snapshot.index, page: openedPage) else { return [] }
        return Set(document.tables.compactMap { table -> UUID? in
            guard let offset = table.anchorCharIndex else {
                return openedPage == nil ? table.id : nil
            }
            return rows.contains(snapshot.index.index(at: offset)) ? table.id : nil
        })
    }

    /// Every table-cell match for the current query, with a flowing Y for document-order sorting.
    private func tableSearchMatches() throws -> [TextDocSearchMatch] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var matches: [TextDocSearchMatch] = []
        var budget = DocsFindTableScan()
        func ranges(_ value: String) throws -> [NSRange] {
            if !classicToolbars && findOptions.regularExpression {
                return try budget.scan(value, query: q, options: findOptions)
            }
            return searchRanges(in: value, query: q)
        }
        let allowed = searchableTables()
        for table in document.tables where allowed?.contains(table.id) != false {
            let layout = classicToolbars ? nil : gridLayout(table)
            let headerHeight: CGFloat = 22
            let gridHeight = max(50, CGFloat(table.rect.height) - headerHeight)
            let cellHeight = gridHeight / CGFloat(max(1, table.rows))
            let topY = displayTopY(id: table.id, modelY: table.rect.y, isAnchored: table.isAnchored)
            for cell in table.cells {
                let sourceHits = try ranges(cell.text)
                var hits: [NSRange?] = sourceHits.map { cell.docsPageID == nil ? $0 : nil }
                // A derived match is a navigation target, never a source offset.
                if cell.isFormula == true || cell.numberFormat != nil, sourceHits.isEmpty,
                   let result = formulaResults[table.id]?.display(cell),
                   try !ranges(result).isEmpty { hits.append(nil) }
                for range in hits {
                    guard (0..<table.rows).contains(cell.row) else { continue }
                    let y = topY + (layout.map { DocsGridLayout.rail + $0.edges[cell.row] + $0.rowHeight(cell.row) / 2 }
                                    ?? (headerHeight + (CGFloat(cell.row) + 0.5) * cellHeight))
                    matches.append(TextDocSearchMatch(
                        kind: .tableCell,
                        y: y,
                        bodyIndex: -1,
                        bodyRange: nil,
                        tableID: table.id,
                        row: cell.row,
                        col: cell.col,
                        cellRange: range
                    ))
                }
            }
        }
        return matches
    }

    /// All matches (body + tables) ordered by their position down the document.
    private var combinedSearchMatches: [TextDocSearchMatch] { searchProjection.matches }

    private var searchProjection: (matches: [TextDocSearchMatch], problem: String?) {
        var matches: [TextDocSearchMatch] = bodySearchMatches.enumerated().map { index, match in
            TextDocSearchMatch(
                kind: .body,
                y: match.y,
                bodyIndex: index,
                bodyRange: match.range,
                tableID: nil,
                row: 0,
                col: 0,
                cellRange: nil
            )
        }
        do {
            matches.append(contentsOf: try tableSearchMatches())
            return (matches.sorted { $0.y < $1.y }, nil)
        } catch {
            // Never let a partial grid change the selected index or replacement target.
            return ([], error.localizedDescription)
        }
    }

    private func searchRanges(in text: String, query: String) -> [NSRange] {
        if !classicToolbars { return findOptions.ranges(in: text, query: query) }
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: query), options: .caseInsensitive) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
    }

    /// Re-derives the flat match list, clamps the active index and republishes count/scroll target.
    private func refreshSearchMatches() {
        let projection = searchProjection
        tablePatternProblem = projection.problem
        let matches = projection.matches
        searchMatchCount = matches.count
        var seenCells = Set<TextDocSearchCellHighlight>()
        var cells: [TextDocSearchCellHighlight] = []
        for match in matches where match.kind == .tableCell {
            guard let tableID = match.tableID else { continue }
            let highlight = TextDocSearchCellHighlight(tableID: tableID, row: match.row, col: match.col)
            if seenCells.insert(highlight).inserted { cells.append(highlight) }
        }
        searchMatchedCells = cells
        guard !matches.isEmpty else {
            activeSearchMatch = 0
            activeBodyMatchIndex = -1
            activeSearchCell = nil
            return
        }
        activeSearchMatch = max(0, min(restoredFind?.match ?? activeSearchMatch, matches.count - 1))
        applyActiveSearchMatch(matches, navigate: classicToolbars)
    }

    private func applyActiveSearchMatch(_ matches: [TextDocSearchMatch], navigate: Bool = true) {
        guard !matches.isEmpty else { return }
        let match = matches[max(0, min(activeSearchMatch, matches.count - 1))]
        if match.kind == .body {
            activeBodyMatchIndex = match.bodyIndex
            activeSearchCell = nil
            guard navigate, restoredFind == nil else { return }
            if bodySearchMatches.indices.contains(match.bodyIndex) {
                let hit = bodySearchMatches[match.bodyIndex]
                revealSearchLocation(hit.range.location)
                searchActiveY = hit.y
            } else {
                searchActiveY = match.y
            }
        } else {
            activeBodyMatchIndex = -1
            if let tableID = match.tableID {
                if navigate, restoredFind == nil, let offset = collectionOffsets[tableID] { revealSearchLocation(offset) }
                activeSearchCell = TextDocSearchCellHighlight(tableID: tableID, row: match.row, col: match.col)
            }
            if navigate, restoredFind == nil { searchActiveY = match.y }
        }
    }

    private func revealSearchLocation(_ offset: Int) {
        guard projectsPages, let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              !DocsPageFlow(snapshot.index, route: route).allows(NSRange(location: offset, length: 0), in: snapshot.index)
        else { return }
        revealBlock(snapshot.index.blocks[snapshot.index.index(at: offset)].id, fromInspector: true)
    }

    private func searchStep(_ delta: Int) {
        restoredFind = nil
        let matches = combinedSearchMatches
        let count = matches.count
        guard count > 0 else {
            refreshSearchMatches()
            return
        }
        activeSearchMatch = ((activeSearchMatch + delta) % count + count) % count
        applyActiveSearchMatch(matches)
    }

    private func replacePattern(_ target: DocsPatternChange.Target) {
        guard ownsActivePane, !docViewMode.isReadOnly, editingTableCell == nil,
              textFlushBox.activeView?.markedTextRange == nil,
              let snapshot = textFlushBox.snapshot?() else { return }
        do {
            try checkSnapshot(snapshot, immediate: true)
            let change = try DocsPatternChange.prepare(target, note: document, snapshot: snapshot,
                                                        options: findOptions, page: openedPage, query: searchQuery,
                                                        replacement: replaceQuery, anchors: collectionOffsets)
            let body = try DocsInsertionBody(change.note, focus: nil, caret: 0, dark: isPaperDark,
                                             width: max(220, effectiveColumnWidth - 4))
            guard body.rich.string.utf16.elementsEqual(change.text.utf16) else { throw TextBlockError.cannotSave }
            try persistInsertion(change.note)
            commitStructuredEdit(change.note, focus: nil, prepared: body)
        } catch { showToast(error.localizedDescription) }
    }

    private func searchReplaceCurrent() {
        guard !docViewMode.isReadOnly, textFlushBox.activeView?.markedTextRange == nil else { return }
        let projection = searchProjection
        if let problem = projection.problem { tablePatternProblem = problem; return }
        let matches = projection.matches
        guard !matches.isEmpty else { return }
        let match = matches[max(0, min(activeSearchMatch, matches.count - 1))]
        if !classicToolbars && findOptions.regularExpression {
            if let range = match.bodyRange {
                replacePattern(.body(range))
            } else if let id = match.tableID, let range = match.cellRange {
                replacePattern(.cell(id, match.row, match.col, range))
            } else {
                showToast("Edit the cell source to change this result")
            }
            return
        }
        if match.kind == .body {
            dispatchSearch(.replaceBody(match.bodyIndex, match.bodyRange, replaceQuery))
        } else if let tableID = match.tableID, let cellRange = match.cellRange {
            replaceTableOccurrence(tableID: tableID, row: match.row, col: match.col, range: cellRange, replacement: replaceQuery)
        } else {
            showToast("Edit the cell source to change this result")
        }
    }

    private func searchReplaceAll() {
        guard !docViewMode.isReadOnly, textFlushBox.activeView?.markedTextRange == nil else { return }
        let projection = searchProjection
        if let problem = projection.problem { tablePatternProblem = problem; return }
        guard !projection.matches.isEmpty else { return }
        if !classicToolbars && findOptions.regularExpression {
            replacePattern(.all(bodySearchMatches.map(\.range)))
            return
        }
        // Body replacement runs through the rich-text coordinator (single text-undo step).
        dispatchSearch(.replaceAllBody(replaceQuery))
        // Table cells are separate model objects, so replace them here in one document-undo step.
        replaceAllInTables()
        activeSearchMatch = 0
        refreshSearchMatches()
    }

    private func replaceTableOccurrence(tableID: UUID, row: Int, col: Int, range: NSRange, replacement: String) {
        guard let tableIndex = document.tables.firstIndex(where: { $0.id == tableID }),
              let cellIndex = document.tables[tableIndex].cells.firstIndex(where: { $0.row == row && $0.col == col }) else { return }
        guard !document.tables[tableIndex].isLocked,
              document.tables[tableIndex].cells[cellIndex].docsPageID == nil,
              document.tables[tableIndex].cells[cellIndex].isFormula != true else {
            showToast("Locked cells and formulas are protected from Replace")
            return
        }
        let ns = document.tables[tableIndex].cells[cellIndex].text as NSString
        let location = max(0, min(range.location, ns.length))
        let length = max(0, min(range.length, ns.length - location))
        guard location + length <= ns.length else { return }
        pushDocUndo()
        document.tables[tableIndex].cells[cellIndex].text = ns.replacingCharacters(in: NSRange(location: location, length: length), with: replacement)
        document.modifiedAt = Date()
        onSaveDocument(document)
        refreshSearchMatches()
    }

    private func replaceAllInTables() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        let allowed = searchableTables()
        var updates: [(table: Int, cell: Int, text: String)] = []
        for tableIndex in document.tables.indices where !document.tables[tableIndex].isLocked {
            guard allowed?.contains(document.tables[tableIndex].id) != false else { continue }
            for cellIndex in document.tables[tableIndex].cells.indices {
                guard document.tables[tableIndex].cells[cellIndex].docsPageID == nil,
                      document.tables[tableIndex].cells[cellIndex].isFormula != true else { continue }
                let text = document.tables[tableIndex].cells[cellIndex].text
                guard !text.isEmpty else { continue }
                let output = NSMutableString(string: text)
                for range in searchRanges(in: text, query: q).reversed() {
                    output.replaceCharacters(in: range, with: replaceQuery)
                }
                let replaced = output as String
                if replaced != text {
                    updates.append((tableIndex, cellIndex, replaced))
                }
            }
        }
        guard !updates.isEmpty else { return }
        pushDocUndo()
        for update in updates {
            document.tables[update.table].cells[update.cell].text = update.text
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        refreshSearchMatches()
    }

    private var ownsRecording: Bool {
        if let recordSession { return recordSession.hasCapture }
        return audioManager.records(in: assetDirectory)
    }

    private var audioSyncBanner: some View {
        HStack(spacing: 10) {
            if recordSession?.pendingRecording != nil {
                Label("Recording not saved", systemImage: "exclamationmark.triangle")
                Spacer()
                Button(DocsStrings.label("Retry"), action: toggleAudioRecording)
            } else if ownsRecording {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                TextDocRecordingClockLabel(clock: audioManager.clock, formatClock: formatClock)
                Spacer()
                Button("Stop") {
                    toggleAudioRecording()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(.red)
            } else {
                Image(systemName: "waveform")
                    .foregroundStyle(palette.accentBlue)
                Text("\(document.audioTracks.count) Audio Recording\(document.audioTracks.count == 1 ? "" : "s")")
                    .font(.caption.weight(.semibold))
                Spacer()
                if let last = document.audioTracks.last {
                    let trackURL = PDFAndExportManager.resolveAssetURL(filename: last.filename, assetDirectory: assetDirectory)
                    Button {
                        audioManager.playOrPause(url: trackURL, owner: document.id)
                    } label: {
                        Image(systemName: audioManager.ownsPlayback(document.id) && audioManager.activeTrackURL == trackURL && audioManager.isPlaying
                            ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(palette.accentBlue)
                    }
                    .buttonStyle(.plain)
                }
                Button(DocsStrings.label("Open")) {
                    onOpenAudioSheet()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accentBlue)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }

    // MARK: - Rich Text Formatting Bar

    @ViewBuilder private var styleMenu: some View {
        Menu {
            Button("Heading 1") { dispatchCommand(.applyBlockStyle(.heading1)) }
            Button("Heading 2") { dispatchCommand(.applyBlockStyle(.heading2)) }
            Button("Heading 3") { dispatchCommand(.applyBlockStyle(.heading3)) }
            Button("Heading 4") { dispatchCommand(.applyBlockStyle(.heading4)) }
            Divider()
            Button("Body") { dispatchCommand(.applyBlockStyle(.body)) }
            Button("Monospaced") { dispatchCommand(.applyBlockStyle(.monospaced)) }
        } label: {
            HStack(spacing: 4) {
                Text(activeStyleSnapshot.blockStyle.rawValue)
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        }
    }

    @ViewBuilder private var traitButtons: some View {
        formatToggle(icon: "bold", active: activeStyleSnapshot.isBold) {
            dispatchCommand(.toggleBold)
        }
        formatToggle(icon: "italic", active: activeStyleSnapshot.isItalic) {
            dispatchCommand(.toggleItalic)
        }
        formatToggle(icon: "underline", active: activeStyleSnapshot.isUnderline) {
            dispatchCommand(.toggleUnderline)
        }
        formatToggle(icon: "strikethrough", active: activeStyleSnapshot.isStrikethrough) {
            dispatchCommand(.toggleStrikethrough)
        }
        if activeStyleSnapshot.isLink {
            Menu {
                Button {
                    startFormattingLink()
                } label: {
                    Label("Edit Link...", systemImage: "link")
                }
                Button(role: .destructive) {
                    dispatchCommand(.removeLink(charLocation: nil))
                    activeTappedLinkURL = nil
                    activeTappedLinkCharIndex = nil
                } label: {
                    Label("Remove Link", systemImage: "link.badge.minus")
                }
            } label: {
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 30, height: 28)
                    .background(palette.accentBlue, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            }
        } else {
            formatToggle(icon: "link", active: false) {
                startFormattingLink()
            }
        }
    }

    @ViewBuilder private var listButtons: some View {
        formatToggle(icon: "checklist", active: false) {
            dispatchCommand(.toggleChecklist)
        }
        formatToggle(icon: "list.bullet", active: false) {
            dispatchCommand(.toggleBulletList)
        }
        formatToggle(icon: "list.number", active: false) {
            dispatchCommand(.toggleNumberedList)
        }
    }

    @ViewBuilder private var alignmentButtons: some View {
        formatToggle(icon: "text.alignleft", active: activeStyleSnapshot.alignmentRaw == 0) {
            dispatchCommand(.setAlignment(0))
        }
        formatToggle(icon: "text.aligncenter", active: activeStyleSnapshot.alignmentRaw == 1) {
            dispatchCommand(.setAlignment(1))
        }
        formatToggle(icon: "text.alignright", active: activeStyleSnapshot.alignmentRaw == 2) {
            dispatchCommand(.setAlignment(2))
        }
    }

    @ViewBuilder private var fontButtons: some View {
        Button { dispatchCommand(.adjustFontSize(-2)) } label: {
            Text("A-").font(.caption.weight(.bold)).frame(width: classicToolbars ? 28 : 44, height: classicToolbars ? 28 : 44)
        }
        .buttonStyle(.plain)

        Text("\(Int(activeStyleSnapshot.fontSize))")
            .font(.caption2.monospacedDigit().weight(.semibold))
            .foregroundStyle(palette.secondaryText)

        Button { dispatchCommand(.adjustFontSize(2)) } label: {
            Text("A+").font(.caption.weight(.bold)).frame(width: classicToolbars ? 28 : 44, height: classicToolbars ? 28 : 44)
        }
        .buttonStyle(.plain)

        Button {
            showFontPicker.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(activeStyleSnapshot.fontFamily)
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: 88, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showFontPicker) {
            fontFamilyPopover
        }
    }

    @ViewBuilder private var swatchButtons: some View {
        ForEach(Array(quickColors.enumerated()), id: \.offset) { idx, c in
            let isEditing = editingQuickSwatchIndex == idx
            Button {
                dispatchCommand(.setTextColor(c))
            } label: {
                Circle()
                    .fill(Color(rgba: c))
                    .frame(width: classicToolbars ? 18 : 26, height: classicToolbars ? 18 : 26)
                    .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                    .frame(width: classicToolbars ? 20 : 44, height: classicToolbars ? 20 : 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Text color \(idx + 1)")
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    swatchDraftColor = Color(rgba: c)
                    editingQuickSwatchIndex = idx
                } label: {
                    Label("Customize Swatch Color...", systemImage: "paintpalette")
                }
                Button(role: .destructive) {
                    customQuickColors = nil
                    UserDefaults.standard.removeObject(forKey: Self.quickColorsDefaultsKey)
                } label: {
                    Label("Reset Swatches to Defaults", systemImage: "arrow.counterclockwise")
                }
            }
            .popover(isPresented: Binding(
                get: { isEditing },
                set: { if !$0 && isEditing { editingQuickSwatchIndex = nil } }
            )) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Customize Color")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(DocsStrings.label("Done")) { editingQuickSwatchIndex = nil }
                            .font(.caption.weight(.semibold))
                    }
                    ColorPicker("Color", selection: $swatchDraftColor, supportsOpacity: false)
                        .font(.caption)
                        .onChange(of: swatchDraftColor) { _, picked in
                            let ui = UIColor(picked)
                            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                            let rgba = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: 1.0)
                            var base = customQuickColors ?? Self.defaultQuickColors(isPaperDark: isPaperDark)
                            if base.indices.contains(idx) {
                                base[idx] = rgba
                                customQuickColors = base
                                Self.persistQuickColors(base)
                                dispatchCommand(.setTextColor(rgba))
                            }
                        }
                    Button("Reset All to Defaults", role: .destructive) {
                        customQuickColors = nil
                        UserDefaults.standard.removeObject(forKey: Self.quickColorsDefaultsKey)
                        editingQuickSwatchIndex = nil
                    }
                    .font(.caption)
                }
                .padding(14)
                .frame(width: 220)
            }
        }
    }

    private func startFormattingLink() {
        showDocsFormatting = false
        insertLinkTarget = styleTarget
        styleTarget = nil
        openAddLinkPrompt()
    }

    private var docsFormatting: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        styleMenu
                        Spacer()
                        if activeStyleSnapshot.mixed {
                            Text("Mixed").font(.caption).foregroundStyle(palette.secondaryText)
                        }
                    }
                    HStack(spacing: 8) { fontButtons }
                    Divider()
                    HStack(spacing: 6) {
                        traitButtons
                        Menu {
                            Button("Yellow") { dispatchCommand(.highlight(.yellow)) }
                            Button("Mint") { dispatchCommand(.highlight(.mint)) }
                            Button("Blue") { dispatchCommand(.highlight(.blue)) }
                            Button("Remove highlight") { dispatchCommand(.highlight(nil)) }
                        } label: { docsGlyph("highlighter") }
                        .accessibilityLabel("Highlight")
                    }
                    Text("Text color").font(.subheadline.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 2)], spacing: 2) {
                        swatchButtons
                    }
                    Divider()
                    Text("Paragraph").font(.subheadline.weight(.semibold))
                    HStack(spacing: 2) {
                        listButtons
                        Spacer(minLength: 2)
                        alignmentButtons
                    }
                    Button("Clear text formatting", systemImage: "textformat") {
                        dispatchCommand(.clearTextFormatting)
                    }
                    .frame(minHeight: 44)
                }
                .foregroundStyle(palette.primaryText)
                .padding(16)
            }
            .navigationTitle(selectedTextForLink.isEmpty ? "Text style" : "Selected text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(DocsStrings.label("Done")) { showDocsFormatting = false }
                }
            }
        }
        .frame(idealWidth: 360, idealHeight: 540)
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private var formattingToolbarStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                styleMenu
                Divider().frame(height: 18)
                traitButtons
                Divider().frame(height: 18)
                listButtons
                Divider().frame(height: 18)
                alignmentButtons
                Divider().frame(height: 18)
                fontButtons
                swatchButtons
            }
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
        }
    }

    private func formatToggle(icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.white : palette.primaryText)
                .frame(width: classicToolbars ? 30 : 44, height: classicToolbars ? 28 : 44)
                .background(active ? palette.accentBlue : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(["list.bullet": "Bulleted list", "list.number": "Numbered list",
                             "text.alignleft": "Align left", "text.alignright": "Align right",
                             "text.aligncenter": "Center"][icon] ?? icon.capitalized)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var fontFamilyPopover: some View {
        let allFamilies = ["System", "Inter"] + UIFont.familyNames.sorted()
        let filtered = allFamilies.filter {
            fontSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty ||
                $0.localizedCaseInsensitiveContains(fontSearchQuery)
        }
        return VStack(spacing: 8) {
            TextField("Search Fonts...", text: $fontSearchQuery)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 12)
                .padding(.top, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filtered, id: \.self) { family in
                        Button {
                            dispatchCommand(.setFontFamily(family))
                            showFontPicker = false
                        } label: {
                            HStack {
                                Text(family)
                                    .font(.custom(family, size: 15))
                                Spacer()
                                if family == activeStyleSnapshot.fontFamily {
                                    Image(systemName: "checkmark").foregroundStyle(palette.accentBlue)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(width: 270, height: 340)
    }

    // MARK: - Title Heading

    private var titleHeadingSection: some View {
        VStack(alignment: .leading, spacing: DocsSheetHeader.sectionSpacing) {
            if let style = activePageStyle, showsCover {
                if !classicToolbars && !docViewMode.isReadOnly && pageDraft == nil {
                    DocsCoverMenu(style: style, directory: assetDirectory) { choice in
                        stageCover(choice, original: style)
                    }
                    .id(document.id)
                    .padding(.bottom, embeddedHeaderGap(afterCover: true))
                } else {
                    DocsCover(style: style, directory: assetDirectory, preview: activeCoverImage)
                        .padding(.bottom, embeddedHeaderGap(afterCover: true))
                }
            }
            if !classicToolbars, let day = document.dailyDate {
                DocsDailyNoteHeaderBar(
                    day: day,
                    summaries: textSummaries,
                    palette: palette,
                    openDay: { nextDay, summary in openExistingDailyDay(nextDay, summary: summary) },
                    openPicker: { handleShortcut(.dates) }
                )
            }
            if activePageStyle?.showTitle != false {
                if classicToolbars { titleField }
                else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        titleField
                        Button { showPageInfo = true } label: {
                            Image(systemName: "info.circle")
                                .font(.body).foregroundStyle(paperSecondaryText)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Page Info & Stats")
                    }
                    .padding(.top, embedsSheetHeader ? 0 : (documentAreaWidth < 560 ? 4 : 16))
                    .padding(.bottom, embedsSheetHeader
                        ? DocsSheetHeader.titleGap - DocsSheetHeader.bodyHeadroom : 6)
                }
            }
            if classicToolbars { titleMetadata }
            if !classicToolbars, document.dailyDate != nil {
                DocsDailyTasksCard(
                    tasks: DocsInspectorProjection.tasks(document: document, snapshot: textFlushBox.snapshot?()),
                    palette: palette,
                    readOnly: docViewMode.isReadOnly,
                    addTask: { showQuickTaskComposer = true },
                    toggleTask: { id in toggleTaskInline(id) },
                    revealTask: { id in revealBlock(id) },
                    editTask: { id in presentTask(for: id) }
                )
                .padding(.top, 6)
                if let day = document.dailyDate, let bridge = railBridge, recordSession == nil,
                   !store.isRecordDraft && document.isContentTemplate != true {
                    DocsDailyLinkedTasks(day: day, owner: document.id, store: store, summaries: textSummaries,
                                         mounted: bridge.currentNotes, snapshots: { planningOwners }) { row in
                        guard !bridge.lease.retired, !railHasDraft, document.id == textDocSessionID,
                              document.dailyDate == day, row.noteID != document.id else {
                            throw DocsNavigationError.pending
                        }
                        refreshRailNotes(preparingQuick: true)
                        try openPlannedTask(row)
                    }
                }
            }
        }
    }

    private func embeddedHeaderGap(afterCover: Bool) -> CGFloat {
        guard embedsSheetHeader else { return 12 }
        let titleShown = activePageStyle?.showTitle != false
        if afterCover {
            return DocsSheetHeader.coverGap - (titleShown ? DocsSheetHeader.sectionSpacing : DocsSheetHeader.bodyHeadroom)
        }
        return DocsSheetHeader.titleGap - DocsSheetHeader.bodyHeadroom
    }

    private var titleEmojiEnabled: Bool {
        isTitleFocused && ownsActivePane && document.id == textDocSessionID && !classicToolbars &&
            !docViewMode.isReadOnly && folderSheet == nil && !showPageInfo
    }

    private var titleField: some View {
        TextField(
            classicToolbars ? "Note Heading" : "Untitled",
            text: Binding(
                get: { document.title },
                set: { newTitle in
                    document.title = newTitle
                    document.modifiedAt = Date()
                    if recordSession == nil { store.scheduleSaveDocument(document, debounce: 0.35) }
                }
            ),
            axis: .vertical
        )
        .focused($isTitleFocused)
        .background {
            if titleEmojiEnabled {
                DocsTitleEmojiObserver(session: titleEmoji, owner: document.id,
                                       revision: externalDocumentUndoNonce, route: route)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: titleEmojiEnabled) { _, enabled in if !enabled { titleEmoji.clear() } }
        .onDisappear { titleEmoji.clear() }
        .onKeyPress(keys: [.upArrow, .downArrow, .escape, .return]) { press in
            guard titleEmojiEnabled, let menu = titleEmoji.menu, press.modifiers.isEmpty,
                  menu.owner == document.id, menu.revision == externalDocumentUndoNonce, menu.route == route
            else { return .ignored }
            if press.key == .escape { titleEmoji.clear(); return .handled }
            if press.key == .return {
                guard let glyph = menu.highlighted else { return .ignored }
                return titleEmoji.choose(menu.id, glyph: glyph, title: document.title, owner: document.id,
                                         revision: externalDocumentUndoNonce, route: route) ? .handled : .ignored
            }
            titleEmoji.move(press.key == .downArrow ? 1 : -1)
            return .handled
        }
        .font(embedsSheetHeader
            ? Font.system(size: DocsSheetHeader.titlePointSize, weight: .bold)
            : Font(DocsPageLayout.font(
                activePageStyle?.face ?? .system,
                size: classicToolbars
                    ? (documentAreaWidth < 560 ? 32 : 40)
                    : DocsPageLayout.dynamicTitleFontSize(for: document.title, compact: documentAreaWidth < 560),
                bold: classicToolbars
            )))
        .fontWeight((embedsSheetHeader || classicToolbars)
            ? .bold : DocsPageLayout.dynamicTitleWeight(for: document.title))
        .foregroundStyle(paperForegroundColor)
        .lineLimit(1...4)
        .submitLabel(.next)
        .disabled(docViewMode.isReadOnly)

    }

    private var titleMetadata: some View {
        HStack(spacing: 10) {
            Text(document.modifiedAt.formatted(date: .abbreviated, time: .shortened))
            Text("•")
            Text("\(wordCount) words")
            if !document.tables.isEmpty {
                Text("•")
                Text("\(document.tables.count) table\(document.tables.count == 1 ? "" : "s")")
            }
            if !document.images.isEmpty {
                Text("•")
                Text("\(document.images.count) photo\(document.images.count == 1 ? "" : "s")")
            }
        }
        .font(.caption)
        .foregroundStyle(paperSecondaryText)
        .lineLimit(1)
    }

    // MARK: - Movable & Text-Wrapping Photos

    private var photoSlots: [UUID: DocsPhotoRows.Slot] {
        guard !classicToolbars, document.images.count > 1 else { return [:] }
        var images = document.images
        if let draft = imagePreview, draft.resize,
           let i = images.firstIndex(where: { $0.id == draft.original.id }) {
            images[i].rect = draft.rect
        }
        return DocsPhotoRows(images, width: effectiveColumnWidth, captions: captionHeights).slots
    }

    private var photoGap: CGFloat { sheets == nil ? CGFloat(Self.imageTextGap) : DocsPhotoRows.sheetGap }

    private func photoFrame(_ image: VeritasImageObject, slot: DocsPhotoRows.Slot?) -> CGRect {
        let rect = displayedRect(image)
        let large = !classicToolbars && image.displaySize == .large
        let caption: CGFloat = !classicToolbars && image.caption?.isEmpty == false ? captionHeights[image.id] ?? 28 : 0
        var frame = DocsPhotoRows.frame(rect: rect, large: large, slot: slot, width: effectiveColumnWidth,
                                        limit: sheetLimit(photoGap, anchored: image.isAnchored), caption: caption)
        if classicToolbars { frame.origin.x = CGFloat(rect.x) }
        return frame
    }

    private func photoHeight(_ image: VeritasImageObject, slot: DocsPhotoRows.Slot?) -> CGFloat {
        let limit = sheetLimit(photoGap, anchored: image.isAnchored)
        if let slot { return min(slot.height, limit) }
        let height = CGFloat(displayedRect(image).height)
        if classicToolbars && sheets == nil { return max(40, height) }
        let caption: CGFloat = !classicToolbars && image.caption?.isEmpty == false ? captionHeights[image.id] ?? 28 : 0
        return min(max(70, height) + caption, limit)
    }

    private func displayedRect(_ image: VeritasImageObject) -> RectD {
        if let draft = imagePreview, draft.original.id == image.id { return draft.rect }
        return image.rect
    }

    private func clearImagePreview() {
        guard imagePreview != nil else { return }
        imagePreview = nil
        textFlushBox.imageDrag.end()
    }

    /// Render a bounded drag image once. Subsequent events only move the
    /// preview, leaving the original in its source lane until commit.
    @MainActor private func liftedPhoto(_ photo: VeritasImageObject) -> UIImage? {
        let frame = photoFrame(photo, slot: photoSlots[photo.id])
        let size = DocsPhotoRows.liftSize(CGSize(width: frame.width * resolvedZoom,
                                                height: frame.height * resolvedZoom))
        guard size.width > 0, size.height > 0 else { return nil }
        let url = PDFAndExportManager.resolveAssetURL(filename: photo.assetFilename, assetDirectory: assetDirectory)
        guard let image = PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 1800) else { return nil }
        let fit = photo.displayFit == .fit
        let content = ZStack {
            Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            if let name = photo.markupFilename {
                let drawing = PDFAndExportManager.resolveAssetURL(filename: name, assetDirectory: assetDirectory)
                let canvas = photo.markupCanvasWidth.flatMap { width in
                    photo.markupCanvasHeight.map { CGSize(width: width, height: $0) }
                }
                DocsImageMarkupOverlay(drawingURL: drawing, size: size, canvasSize: canvas, isFill: !fit)
            }
        }.frame(width: size.width, height: size.height).clipped()
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.uiImage
    }

    private func photoLanding(_ point: CGPoint, dragging source: VeritasImageObject) -> DocsPhotoRows.Landing? {
        guard effectiveColumnWidth >= 300 else { return nil }
        let slots = photoSlots
        for photo in document.images.reversed() where photo.id != source.id && photo.isAnchored &&
            !photo.isLocked && !hiddenObjects.contains(photo.id) {
            guard let top = anchoredYById[photo.id] else { continue }
            let frame = photoFrame(photo, slot: slots[photo.id]).offsetBy(dx: 0, dy: top)
            guard let edge = DocsPhotoRows.Landing.edge(at: point, target: photo.id,
                                                        frame: frame, width: effectiveColumnWidth) else { continue }
            return DocsPhotoRows.canPair(source, beside: photo, images: document.images,
                                         visible: visiblePhotoIDs) ? edge : nil
        }
        return nil
    }

    private func imageGesture(_ image: VeritasImageObject, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: resize ? 2 : 3, coordinateSpace: .named("TextDocStageSpace"))
            .updating($imageTransformActive) { _, active, _ in active = true }
            .onChanged { value in
                guard directLayout == nil, !image.isLocked, !docViewMode.isReadOnly, !tableTransformActive, !isTextDocRangeDragActive,
                      blockSession == nil, !insertVisible else { return }
                // 8P.3 / P08 / R04: Modern Docs requires prior selection before moving an image.
                if !classicToolbars && imagePreview == nil && selectedImageID != image.id { return }
                if imagePreview == nil {
                    guard textFlushBox.endBodyEditing?() == true else { return }
                    selectedTableID = nil
                    editingTableCell = nil
                    if classicToolbars { selectedImageID = image.id }
                }
                var draft = imagePreview ?? DocsImageDraft(note: document.id, image: image, resize: resize,
                    startY: Double(displayTopY(id: image.id, modelY: image.rect.y, isAnchored: image.isAnchored)),
                    marginBound: !classicToolbars)
                guard draft.original.id == image.id, draft.resize == resize else { return }
                textFlushBox.imageDrag.begin()
                draft.update(value.translation, width: Double(effectiveColumnWidth))
                if !classicToolbars, !resize, image.isAnchored {
                    if draft.photoPoint == nil { draft.liftedPhoto = liftedPhoto(image) }
                    draft.photoPoint = value.location
                    draft.landing = photoLanding(value.location, dragging: image)
                }
                imagePreview = draft
            }
            .onEnded { value in
                guard let draft = imagePreview, draft.original.id == image.id, draft.resize == resize else { return }
                defer { clearImagePreview() }
                if draft.photoPoint != nil {
                    guard ownsActivePane, document.id == textDocSessionID, draft.note == document.id,
                          selectedImageID == image.id, !docViewMode.isReadOnly, directLayout == nil,
                          document.images.contains(draft.original),
                          (0...effectiveColumnWidth).contains(value.location.x) else { return }
                    let landing = photoLanding(value.location, dragging: draft.original)
                    if let edge = draft.landing {
                        guard landing == edge, let next = DocsPhotoRows.pair(dragged: image.id, beside: edge.target,
                           trailing: edge.trailing, images: document.images, visible: visiblePhotoIDs) else { return }
                        pushDocUndo()
                        document.images = next
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        ocrIndexer?.syncImagesImmediately(document: document)
                        return
                    }
                    // Cancel an unadvertised horizontal drop instead of detaching the source.
                    guard landing == nil, abs(value.translation.height) > abs(value.translation.width) else { return }
                }
                guard !docViewMode.isReadOnly, let i = draft.destination(in: document) else { return }
                pushDocUndo()
                document.images[i].rect = draft.rect
                if !resize && image.isAnchored {
                    if !classicToolbars { detachPhotoPair(image.id) }
                    anchorResolutionRequests.append(TextDocAnchorRequest(objectID: image.id, y: CGFloat(draft.rect.y)))
                }
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
    }

    @ViewBuilder
    private func movableImageObjectView(_ imgObj: VeritasImageObject, slot: DocsPhotoRows.Slot?) -> some View {
        let url = PDFAndExportManager.resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
        let isSel = (selectedImageID == imgObj.id)
        let rect = displayedRect(imgObj)
        let frame = photoFrame(imgObj, slot: slot)
        let isDocsFit = (!classicToolbars && imgObj.displayFit == .fit) ||
            frame.height < (slot?.frame.height ?? CGFloat(rect.height))
        let w = frame.width, h = frame.height, cx = frame.midX
        let cy = displayTopY(id: imgObj.id, modelY: imgObj.rect.y, isAnchored: imgObj.isAnchored) + h * 0.5

        let isDraggingProxy = (imagePreview?.original.id == imgObj.id && imagePreview?.resize == false)
        ZStack(alignment: .topLeading) {
            Group {
                if let uiImage = PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 1800.0) {
                    ZStack {
                        if isDocsFit {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                        } else {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                        }
                        if !classicToolbars, let markupName = imgObj.markupFilename {
                            let mURL = PDFAndExportManager.resolveAssetURL(filename: markupName, assetDirectory: assetDirectory)
                            let canvasSize: CGSize? = {
                                if let cw = imgObj.markupCanvasWidth, let ch = imgObj.markupCanvasHeight, cw > 1, ch > 1 {
                                    return CGSize(width: cw, height: ch)
                                }
                                return nil
                            }()
                            DocsImageMarkupOverlay(drawingURL: mURL, size: CGSize(width: w, height: h),
                                                   canvasSize: canvasSize, isFill: !isDocsFit)
                        }
                    }
                } else {
                    Label("Image unavailable", systemImage: "photo.badge.exclamationmark")
                        .font(.caption).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.thinMaterial)
                }
            }
            .frame(width: w, height: h)
            .background(isDocsFit ? Color.primary.opacity(0.05) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSel ? palette.accentBlue : palette.pillBorder.opacity(0.55), lineWidth: isSel ? 2.2 : 1)
            )
            .shadow(color: .black.opacity(isSel ? 0.20 : 0.08), radius: 6, y: 2)
            .contentShape(Rectangle())
            .accessibilityLabel(imgObj.caption?.isEmpty == false ? (imgObj.caption ?? "Photo") : "Photo")
            .onTapGesture(count: 2) {
                if !classicToolbars {
                    selectedImageID = imgObj.id
                    viewerImageTarget = imgObj
                }
            }
            .onTapGesture {
                selectedTableID = nil
                editingTableCell = nil
                selectedTableRange = nil
                selectedImageID = isSel ? nil : imgObj.id
            }
            .gesture(imageGesture(imgObj, resize: false),
                     including: (classicToolbars || (isSel && !imgObj.isLocked)) ? .all : .none)

            if !classicToolbars, let cap = imgObj.caption, !cap.isEmpty {
                Text(cap)
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(width: w, alignment: .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                                let reserved = ceil(height) + 3
                                if height.isFinite, height > 0, captionHeights[imgObj.id] != reserved {
                                    captionHeights[imgObj.id] = reserved
                                }
                            }
                        }
                    }
                    .modifier(DocsSheetWindow(height: captionHeights[imgObj.id] ?? 28,
                        limit: max(1, sheetLimit(photoGap, anchored: imgObj.isAnchored) - h - 3)))
                    .accessibilityHidden(true)
                    .offset(y: h + 3)
            }

            if let link = imgObj.deepLinkSource, let onOpenDeepLink {
                Button {
                    onOpenDeepLink(link)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("p.\(link.sourcePageIndex + 1)")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .padding(6)
                .frame(width: w, height: h, alignment: .topTrailing)
            }

            if isSel && !imgObj.isLocked {
                // Bottom-right Resize Handle
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .shadow(radius: 3)
                    .position(x: w, y: h)
                    .gesture(imageGesture(imgObj, resize: true))
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .scaleEffect(isDraggingProxy ? 0.985 : 1.0)
        .opacity(isDraggingProxy ? (imagePreview?.liftedPhoto == nil ? 0.88 : 0.4) : 1.0)
        .position(x: cx, y: cy)
        .animation(nil, value: imgObj.rect)
        .zIndex(isSel ? 30 : 12)
    }

    private func photoControls(_ imgObj: VeritasImageObject) -> some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                photoActions(imgObj)
            }
            Button { selectedImageID = nil } label: {
                Image(systemName: "checkmark").bold().frame(width: 44, height: 44)
            }.accessibilityLabel("Finish image editing")
        }
        .padding(.horizontal, 8)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private var visiblePhotoIDs: Set<UUID> {
        let context = activeMediaBlockContext
        return Set(document.images.compactMap { photo -> UUID? in
            guard photo.isAnchored, let offset = photo.anchorCharIndex,
                  !hiddenObjects.contains(photo.id), anchoredYById[photo.id] != nil else { return nil }
            let row = context.index.index(at: offset)
            return context.flow.hidden.contains(row) || context.flow.previews.contains(row) ? nil : photo.id
        })
    }

    private func detachPhotoPair(_ id: UUID) {
        if let images = DocsPhotoRows.edit(.separate, id: id, images: document.images, visible: visiblePhotoIDs) {
            document.images = images
        }
    }

    private func editPhotoRow(_ action: DocsPhotoRows.Action, photo: VeritasImageObject) {
        guard !classicToolbars, document.id == textDocSessionID, !docViewMode.isReadOnly,
              selectedImageID == photo.id, textFlushBox.endBodyEditing?() == true,
              document.images.contains(photo),
              let updated = DocsPhotoRows.edit(action, id: photo.id, images: document.images,
                                              visible: visiblePhotoIDs) else {
            showToast("Photo layout changed. Select the photo again.")
            return
        }
        pushDocUndo()
        document.images = updated
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func photoLayoutActions(_ photo: VeritasImageObject) -> some View {
        Menu {
            if photo.groupID == nil {
                Button("Pair with Previous Photo", systemImage: "rectangle.split.2x1") {
                    editPhotoRow(.join, photo: photo)
                }.disabled(DocsPhotoRows.edit(.join, id: photo.id, images: document.images, visible: visiblePhotoIDs) == nil)
            } else {
                Button("Swap Photos", systemImage: "arrow.left.arrow.right") {
                    editPhotoRow(.swap, photo: photo)
                }.disabled(DocsPhotoRows.edit(.swap, id: photo.id, images: document.images, visible: visiblePhotoIDs) == nil)
                Button("Separate Photos", systemImage: "rectangle.split.1x2") {
                    editPhotoRow(.separate, photo: photo)
                }
            }
            if photo.markupFilename == nil && photo.deepLinkSource == nil {
                Button("Replace from Files", systemImage: "photo.on.rectangle") { replacementPhoto = photo }
            }
        } label: {
            Label("Photo Layout", systemImage: "rectangle.split.2x1")
        }
    }

    private func replacePhoto(_ target: VeritasImageObject, url: URL, owner: UUID, path: [UUID], revision: Int) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
            PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
            replacementPhoto = nil
        }
        guard !classicToolbars, !docViewMode.isReadOnly, owner == textDocSessionID, owner == document.id,
              revision == externalDocumentUndoNonce, path == route.path, selectedImageID == target.id,
              !target.isLocked, target.markupFilename == nil, target.deepLinkSource == nil,
              visiblePhotoIDs.contains(target.id), let i = document.images.firstIndex(of: target) else {
            showToast("The photo changed. Select it again.")
            return
        }
        do {
            guard let image = PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 2048),
                  let asset = PDFAndExportManager.preparedImageAssetData(from: image) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let filename = try DocsPrivateBoardStore.importVerifiedAssetData(asset.data, fileExtension: asset.fileExtension, store: store)
            guard filename != target.assetFilename else { return }
            pushDocUndo()
            document.images[i].assetFilename = filename
            document.modifiedAt = Date()
            onSaveDocument(document)
            ocrIndexer?.syncImagesImmediately(document: document)
        } catch { showToast(error.localizedDescription) }
    }

    private func photoActions(_ imgObj: VeritasImageObject) -> some View {
        HStack(spacing: 12) {
            if imgObj.isAnchored && !classicToolbars && !imgObj.isLocked {
                Button(DocsStrings.label("Select Block"), systemImage: "checkmark.circle") {
                    selectedImageID = nil
                    selectInline(at: imgObj.anchorCharIndex, object: imgObj.id)
                }
            }
            if !classicToolbars {
                Button {
                    viewerImageTarget = imgObj
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                        Text("View")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .accessibilityLabel("View photo full screen")

                if imgObj.isAnchored && !imgObj.isLocked {
                    photoLayoutActions(imgObj)
                }
                if !imgObj.isLocked {
                    Button {
                        showDocsImageStyleID = imgObj.id
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "aspectratio")
                            Text("Display")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .popover(isPresented: Binding(
                        get: { showDocsImageStyleID == imgObj.id },
                        set: { if !$0 && showDocsImageStyleID == imgObj.id { showDocsImageStyleID = nil } }
                    )) {
                        DocsImageStylePopover(
                            fit: imgObj.displayFit ?? .fill,
                            size: imgObj.displaySize ?? .auto,
                            hasMarkup: imgObj.markupFilename != nil,
                            caption: imgObj.caption ?? "",
                            setFit: { setImageDisplayFit(id: imgObj.id, fit: $0) },
                            setSize: { setImageDisplaySize(id: imgObj.id, size: $0) },
                            openMarkup: { markupImageTarget = imgObj },
                            editCaption: {
                                captionDraft = imgObj.caption ?? ""
                                captionImageTarget = imgObj
                            },
                            close: { showDocsImageStyleID = nil }
                        )
                        .presentationCompactAdaptation(.popover)
                    }

                    Button {
                        markupImageTarget = imgObj
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: imgObj.markupFilename != nil ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                            Text("Markup")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .accessibilityLabel(imgObj.markupFilename != nil ? "Edit photo markup" : "Markup photo")

                    Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)
                }
            }
            // 8O.2 / G5: Modern Docs images are margin-bound blocks — free placement,
            // Wrap Text, In Front of Text, and free X alignment live strictly in Classic.
            if classicToolbars {
                Button {
                    setImagePlacement(id: imgObj.id, placement: imgObj.isAnchored ? .floating : .anchored)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: imgObj.isAnchored ? "text.alignleft" : "square.on.square")
                        Text(imgObj.isAnchored ? "Anchored" : "Floating")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .help(imgObj.isAnchored ? "Switch to Floating (free position)" : "Follow Text (anchored)")

                Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)

                Menu {
                    Button {
                        setImageWrapMode(id: imgObj.id, mode: .wrapSquare)
                    } label: {
                        Label("Wrap Text", systemImage: imgObj.textWrapMode == .wrapSquare ? "checkmark" : "text.alignleft")
                    }
                    Button {
                        setImageWrapMode(id: imgObj.id, mode: .breakText)
                    } label: {
                        Label("Break Text (Above & Below)", systemImage: imgObj.textWrapMode == .breakText ? "checkmark" : "rectangle.split.1x2")
                    }
                    Button {
                        setImageWrapMode(id: imgObj.id, mode: .inFront)
                    } label: {
                        Label("In Front of Text", systemImage: imgObj.textWrapMode == .inFront ? "checkmark" : "square.on.square")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "text.word.spacing")
                        Text(wrapModeLabel(imgObj.textWrapMode))
                            .font(.caption2.weight(.semibold))
                    }
                }

                Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)

                Button { alignImage(id: imgObj.id, alignment: 0) } label: {
                    Image(systemName: "arrow.left.to.line").frame(width: 44, height: 44).accessibilityLabel("Align left")
                }
                Button { alignImage(id: imgObj.id, alignment: 1) } label: {
                    Image(systemName: "arrow.left.and.right").frame(width: 44, height: 44).accessibilityLabel("Center image")
                }
                Button { alignImage(id: imgObj.id, alignment: 2) } label: {
                    Image(systemName: "arrow.right.to.line").frame(width: 44, height: 44).accessibilityLabel("Align right")
                }

                Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)
            }

            Button {
                let payload = makeImageExcerptPayload(imgObj)
                VeritasEditorClipboard.shared.linkedExcerptPayload = payload
                showToast("Copied linked image excerpt")
            } label: {
                Image(systemName: "link.badge.plus")
            }
            .help("Copy Linked Excerpt")

            if let onSendLinkedExcerptToOtherPane {
                Button {
                    let payload = makeImageExcerptPayload(imgObj)
                    onSendLinkedExcerptToOtherPane(payload)
                } label: {
                    Image(systemName: "arrow.right.doc.on.clipboard")
                        .foregroundStyle(palette.accentBlue)
                }
                .help("Send Excerpt to Split Pane")
            }

            Divider().frame(height: VeritasFloatingPillMetrics.dividerHeight)

            Button(role: .destructive) {
                guard !docViewMode.isReadOnly, document.id == textDocSessionID,
                      document.images.contains(where: { $0.id == imgObj.id }),
                      classicToolbars || (ownsActivePane && DocsPhotoRows.editableIndex(of: imgObj, in: document.images) != nil)
                else { return }
                pushDocUndo()
                if !classicToolbars { detachPhotoPair(imgObj.id) }
                document.images.removeAll { $0.id == imgObj.id }
                selectedImageID = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
                ocrIndexer?.syncImagesImmediately(document: document)
            } label: {
                Image(systemName: "trash").frame(width: 44, height: 44).accessibilityLabel("Delete image").foregroundStyle(.red)
            }
            .disabled(!classicToolbars && imgObj.isLocked)
        }
        .buttonStyle(.plain)
        .font(VeritasFloatingPillMetrics.labelFont)
        .foregroundStyle(palette.primaryText)
        .frame(minHeight: VeritasFloatingPillMetrics.minHeight)
        .padding(.horizontal, VeritasFloatingPillMetrics.horizontalPadding)
        .padding(.vertical, VeritasFloatingPillMetrics.verticalPadding)
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Movable & Text-Wrapping Interactive Tables

    private func tableColor(_ color: ColorRGBA) -> Color {
        Color(rgba: isPaperDark && settings.contentMatchesTheme ? color.invertedForDarkPaper() : color)
    }

    private func displayedRect(_ table: VeritasTableObject) -> RectD {
        if let preview = tablePreview, preview.id == table.id { return preview.rect }
        return table.rect
    }

    private func endRangeDrag() {
        if textDocRangeAnchorCell != nil {
            textDocRangeAnchorCell = nil
            textFlushBox.rangeDrag.end()
        }
    }

    private func clearTablePreview() {
        guard tablePreview != nil else { return }
        tablePreview = nil
        tableStartFrame = nil
        textFlushBox.tableDrag.end()
    }

    private func tableGesture(_ table: VeritasTableObject, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: resize || classicToolbars ? 2 : 10, coordinateSpace: .named("TextDocStageSpace"))
            .updating($tableTransformActive) { _, active, _ in active = true }
            .onChanged { value in
                guard directLayout == nil, !table.isLocked, imagePreview == nil, !isTextDocRangeDragActive,
                      !docViewMode.isReadOnly, !insertVisible, blockSession == nil else { return }
                // R3.7: Modern Docs requires deliberate table selection before dragging it.
                if !classicToolbars && !resize && tablePreview == nil && selectedTableID != table.id { return }
                if tablePreview == nil && textFlushBox.endBodyEditing?() != true { return }
                var draft = tablePreview ?? TableTransformDraft(documentID: document.id, table: table)
                guard draft.id == table.id else { return }
                if tablePreview == nil {
                    selectedTableID = table.id
                    selectedImageID = nil
                    let top = displayTopY(id: table.id, modelY: table.rect.y, isAnchored: table.isAnchored)
                    if classicToolbars {
                        tableStartFrame = CGRect(x: 0, y: top, width: 0, height: 0)
                    } else {
                        let limit = sheetLimit(CGFloat(Self.tableTextGap), anchored: table.isAnchored)
                        tableStartFrame = gridLayout(table).startingFrame(top: top, heightLimit: limit)
                    }
                }
                textFlushBox.tableDrag.begin()
                let base = draft.original.rect
                let dx = Double(value.translation.width)
                let dy = Double(value.translation.height)
                if resize {
                    let maxW = classicToolbars ? (Double(effectiveColumnWidth) - base.x) : Double(effectiveColumnWidth)
                    draft.rect.width = max(160, min(maxW, base.width + dx))
                    draft.rect.height = max(72, base.height + dy)
                    if !classicToolbars { draft.rect.x = 0 }
                } else {
                    // 8O.2 / G5: Modern Docs tables stay aligned to the writing column (no free X offset).
                    draft.rect.x = classicToolbars ? max(0, min(Double(effectiveColumnWidth) - base.width, base.x + dx)) : 0
                    draft.rect.y = max(4, (tableStartFrame.map { Double($0.minY) } ?? base.y) + dy)
                }
                tablePreview = draft
            }
            .onEnded { _ in
                defer { clearTablePreview() }
                guard let draft = tablePreview, draft.id == table.id, draft.canCommit(in: document) else { return }
                modifyTable(id: draft.id) { $0.rect = draft.rect }
                if !resize && draft.original.isAnchored {
                    anchorResolutionRequests.append(TextDocAnchorRequest(objectID: draft.id, y: CGFloat(draft.rect.y)))
                }
            }
    }

    private func gridLayout(_ table: VeritasTableObject) -> DocsGridLayout {
        let rect = displayedRect(table)
        let available = classicToolbars ? (effectiveColumnWidth - max(0, CGFloat(rect.x))) : effectiveColumnWidth
        return DocsGridLayout(table, rect: rect, available: available)
    }

    private func selectionGridFrame(_ table: VeritasTableObject, top: CGFloat) -> CGRect {
        gridLayout(table).startingFrame(top: top, heightLimit: sheetLimit(CGFloat(Self.tableTextGap), anchored: table.isAnchored))
    }

    private func gridHeight(_ table: VeritasTableObject) -> CGFloat {
        let height = classicToolbars ? CGFloat(max(sheets == nil ? 40 : 72, displayedRect(table).height)) : gridLayout(table).totalHeight
        return min(height, sheetLimit(CGFloat(Self.tableTextGap), anchored: table.isAnchored))
    }

    private var gridMode: DocsPickMode {
        isPickingRange ? .range : (isMultiSelectCellMode ? .cells : .normal)
    }

    private func setGridMode(_ mode: DocsPickMode) {
        isPickingRange = mode == .range
        isMultiSelectCellMode = mode == .cells
    }

    private func selectGridCell(_ table: VeritasTableObject, row: Int, col: Int, shift: Bool, toggle: Bool) {
        guard !table.isLocked, !docViewMode.isReadOnly, directLayout == nil, document.id == textDocSessionID,
              document.tables.first(where: { $0.id == table.id }) == table,
              textFlushBox.endBodyEditing?() == true else { return }
        let same = selectedTableID == table.id
        let mode = same ? gridMode : .normal
        let prior = same ? selectedTableRange : nil
        let point = VeritasTableCellCoord(row: row, col: col)
        selectedImageID = nil
        selectedTableID = table.id
        if !same { setGridMode(.normal) }
        editingTableCell = nil
        cellSlashSession = nil
        selectedTableRange = mode.pick(table.id, at: point, previous: prior, shift: shift, toggle: toggle)
        if selectedTableRange == nil {
            dismissTableSelection()
        } else if mode.beginsEditing(table.cell(row: row, col: col), previous: prior,
                                      tableID: table.id, shift: shift, toggle: toggle) {
            editGridCell(table, row: row, col: col)
        }
    }

    private func editGridCell(_ table: VeritasTableObject, row: Int, col: Int) {
        guard !docViewMode.isReadOnly, !table.isLocked else { return }
        setGridMode(.normal)
        let cell = table.cell(row: row, col: col)
        if cell.docsPageID != nil {
            if !classicToolbars { openCellPage(table, cell) }
            return
        }
        if cell.isFormula == true {
            formulaDraft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
        } else {
            editingTableCell = .init(tableID: table.id, row: row, col: col)
        }
    }

    private func gridGrip(_ table: VeritasTableObject) -> some View {
        Image(systemName: table.isLocked ? "lock.fill" : "circle.grid.2x2.fill")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            .frame(width: DocsGridLayout.rail, height: DocsGridLayout.rail).contentShape(Rectangle())
            .gesture(tableGesture(table, resize: false),
                     including: selectedTableID == table.id && !table.isLocked ? .all : .subviews)
            .simultaneousGesture(TapGesture().onEnded {
                guard textFlushBox.endBodyEditing?() == true else { return }
                selectWholeTable(table.id)
            })
            .accessibilityLabel("Select table, \(table.rows) rows, \(table.columns) columns")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selectWholeTable(table.id) }
            .allowsHitTesting(!docViewMode.isReadOnly)
    }

    private func gridCell(_ table: VeritasTableObject, row: Int, col: Int) -> AnyView {
        if let request = cellTitleRequest, request.table.id == table.id,
           request.cell.row == row, request.cell.col == col {
            return AnyView(Color.clear.anchorPreference(key: DocsCellTitleAnchor.self, value: .bounds) { $0 })
        }
        let hit = TextDocSearchCellHighlight(tableID: table.id, row: row, col: col)
        let cell = table.cell(row: row, col: col)
        if cell.docsPageID != nil && (docViewMode.isReadOnly || table.isLocked) {
            return AnyView(Button { openCellPage(table, cell) } label: {
                DocsCellPreview(entry: cell.docsPageID.flatMap { cellPages?[$0] }, fallback: cell.text)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .foregroundStyle(cell.textColor.map(tableColor) ?? paperForegroundColor)
                    .background(table.fillColor(for: cell).map(tableColor) ??
                                (table.isHeader(row: row, col: col) ? paperForegroundColor.opacity(0.055) : Color.clear))
                    .overlay {
                        if table.hasCustomBorder {
                            Rectangle().stroke(tableColor(table.borderColor), lineWidth: CGFloat(table.borderWidth) * 0.7)
                        }
                    }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Open page"))
        }
        let color = table.hasCustomBorder ? tableColor(table.borderColor) : DocsGridLayout.ruleColor(darkPaper: isPaperDark)
        return AnyView(inlineTableCell(table: table, row: row, col: col, borderColor: color)
            .allowsHitTesting(!docViewMode.isReadOnly && !table.isLocked)
            .overlay {
                if searchMatchedCells.contains(hit) {
                    (activeSearchCell == hit ? Color.orange : Color.yellow).opacity(0.28).allowsHitTesting(false)
                }
            })
    }

    @ViewBuilder private func movableTableObjectView(_ table: VeritasTableObject, viewportHeight: CGFloat) -> some View {
        if classicToolbars {
            classicTableObjectView(table).allowsHitTesting(!docViewMode.isReadOnly)
        } else {
            modernTableObjectView(table, viewportHeight: viewportHeight)
        }
    }

    private func modernTableObjectView(_ table: VeritasTableObject, viewportHeight: CGFloat) -> some View {
        let rect = displayedRect(table)
        let grid = gridLayout(table)
        let moving = tablePreview?.id == table.id && rect.y != table.rect.y
        let top = displayTopY(id: table.id, modelY: rect.y, isAnchored: table.isAnchored && !moving)
        let selected = selectedTableID == table.id && !docViewMode.isReadOnly
        let target = activeSearchCell.flatMap { hit -> VeritasTableCellCoord? in
            hit.tableID == table.id ? .init(row: hit.row, col: hit.col) : nil
        }
        let formula = docsFormula.flatMap { session in
            session.draft.table.id == table.id && session.accepts(document, revision: externalDocumentUndoNonce) ? session : nil
        }
        return DocsTableGrid(table: table, layout: grid, selected: selected,
                             selection: selected ? selectedTableRange : nil, mode: selected ? gridMode : .normal,
                             editing: selected ? editingTableCell : nil, search: target, zoom: resolvedZoom,
                             viewportHeight: viewportHeight, pane: docsPaneSpace, keyboard: floatingKeyboard, inset: docsKeyboardInset, reading: docViewMode.isReadOnly,
                             makeCell: { gridCell(table, row: $0, col: $1) },
                             menu: { AnyView(tableControls(table, popup: true)) },
                             grip: { AnyView(gridGrip(table)) },
                             resize: {
            AnyView(Image(systemName: "arrow.down.right").foregroundStyle(.white).font(.caption.bold())
                .frame(width: 22, height: 22).background(Color.cyan, in: Circle())
                .frame(width: 36, height: 36).contentShape(Rectangle())
                .gesture(tableGesture(table, resize: true)).accessibilityLabel("Resize table"))
        }, pick: { range in
            guard textFlushBox.endBodyEditing?() == true, range.fits(table), directLayout == nil,
                  !docViewMode.isReadOnly, !table.isLocked,
                  document.tables.first(where: { $0.id == table.id }) == table else { return }
            if selectedTableID != table.id || gridMode != .range { setGridMode(.normal) }
            selectedImageID = nil
            editingTableCell = nil
            selectedTableID = table.id
            selectedTableRange = range
        }, beginResize: {
            _ = textFlushBox.endBodyEditing?()
            editingTableCell = nil
        }, commitResize: { original, updated in
            guard !docViewMode.isReadOnly, document.id == textDocSessionID,
                  imagePreview == nil, tablePreview == nil, !isTextDocRangeDragActive,
                  document.tables.first(where: { $0.id == original.id }) == original else { return }
            modifyTable(id: original.id) { $0.applyGrid(from: updated) }
        }, dragging: { gridDragActive = $0 }, formula: formula, positions: gridPositions, darkPaper: isPaperDark,
           paper: paperBackgroundColor)
        .allowsHitTesting(docsFormula == nil || formula != nil)
        .accessibilityHidden(docsFormula != nil && formula == nil)
        .background(paperBackgroundColor, in: RoundedRectangle(cornerRadius: 6))
        // 8O.2 / G5: Left-align modern Docs tables to the writing column margin; keep horizontal grid scroll.
        .modifier(DocsSheetWindow(height: grid.totalHeight, limit: sheetLimit(CGFloat(Self.tableTextGap), anchored: table.isAnchored)))
        .frame(width: grid.totalWidth)
        .overlay(alignment: .topLeading) {
            if let preview = tablePreview, preview.id == table.id,
               let origin = tableStartFrame, !origin.isEmpty, preview.rect != preview.original.rect {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(DocsGridLayout.selectionTint(darkPaper: isPaperDark),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .frame(width: origin.width, height: origin.height)
                    .offset(y: origin.minY - top)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .position(x: grid.totalWidth / 2, y: top + gridHeight(table) / 2)
        .transition(.scale(scale: 0.975).combined(with: .opacity))
        .zIndex(selected ? 31 : 14)
    }

    private func classicTableObjectView(_ table: VeritasTableObject) -> some View {
        let isSel = (selectedTableID == table.id || editingTableCell?.tableID == table.id || selectedTableRange?.tableID == table.id)
        let rect = displayedRect(table)
        let w = max(160, min(effectiveColumnWidth, CGFloat(rect.width)))
        let h = max(72, CGFloat(rect.height))
        let layout = table.columnLayout(width: w)
        let gridTopY: CGFloat = 22
        let gridH = max(50, h - gridTopY)
        let rowHeight = gridH / CGFloat(max(1, table.rows))
        let borderCol = table.hasCustomBorder
            ? tableColor(table.borderColor)
            : (isPaperDark ? Color.white.opacity(0.35) : Color.black.opacity(0.28))
        let bgFill = isPaperDark ? Color(white: 0.14).opacity(0.95) : Color.white.opacity(0.96)
        let cx = CGFloat(rect.x) + w * 0.5
        let moving = tablePreview?.id == table.id && rect.y != table.rect.y
        let cy = displayTopY(id: table.id, modelY: rect.y, isAnchored: table.isAnchored && !moving) + min(h, sheetLimit(CGFloat(Self.tableTextGap), anchored: table.isAnchored)) * 0.5

        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                let header = HStack(spacing: 6) {
                    Image(systemName: docViewMode.isReadOnly ? "tablecells" : "line.3.horizontal")
                        .font(.system(size: 11, weight: .bold))
                    Text(table.isLocked ? "Locked Table" : (docViewMode.isReadOnly ? "Table" : "Move Table"))
                        .font(.system(size: 10, weight: .semibold))
                    Spacer()
                    Text("\(table.rows)×\(table.columns)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(isSel ? .white : paperSecondaryText)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(isSel ? palette.accentBlue : (isPaperDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)))
                .contentShape(Rectangle())
                if docViewMode.isReadOnly {
                    header.accessibilityElement(children: .combine)
                } else {
                    header
                        .gesture(tableGesture(table, resize: false))
                        .simultaneousGesture(TapGesture().onEnded { selectWholeTable(table.id) })
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Select table for placement and lock controls")
                        .accessibilityAction { selectWholeTable(table.id) }
                }

                ForEach(0..<max(1, table.rows), id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<max(1, table.columns), id: \.self) { c in
                            inlineTableCell(table: table, row: r, col: c, borderColor: borderCol)
                                .frame(width: layout.width(c), height: rowHeight)
                                .clipped()
                        }
                    }
                }
            }
            .frame(width: w, height: h)
            .background(bgFill)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSel ? palette.accentBlue : borderCol, lineWidth: isSel ? 1.8 : (table.hasCustomBorder ? CGFloat(table.borderWidth) : 1.0))
            )
            .shadow(color: .black.opacity(isSel ? 0.16 : 0.06), radius: 5, y: 2)

            // Find & Replace matches inside this table (the active one is drawn stronger).
            ForEach(searchMatchedCells.filter { $0.tableID == table.id }, id: \.self) { searchCell in
                let isActiveSearchCell = (activeSearchCell == searchCell)
                let column = min(max(0, searchCell.col), max(0, table.columns - 1))
                Rectangle()
                    .fill(isActiveSearchCell ? Color.orange.opacity(0.28) : Color.yellow.opacity(0.20))
                    .overlay(
                        Rectangle().stroke(Color.orange.opacity(isActiveSearchCell ? 1.0 : 0.55), lineWidth: isActiveSearchCell ? 2 : 1)
                    )
                    .frame(width: layout.width(column), height: rowHeight)
                    .position(
                        x: layout.center(column),
                        y: gridTopY + (CGFloat(min(max(0, searchCell.row), max(0, table.rows - 1))) + 0.5) * rowHeight
                    )
                    .allowsHitTesting(false)
            }

            if isSel && !table.isLocked {
                let activeRange: VeritasTableCellRange? = {
                    if let r = selectedTableRange, r.tableID == table.id {
                        return r.clamped(rows: table.rows, columns: table.columns)
                    }
                    if let ec = editingTableCell, ec.tableID == table.id {
                        return VeritasTableCellRange(tableID: table.id, anchorRow: ec.row, anchorCol: ec.col)
                            .clamped(rows: table.rows, columns: table.columns)
                    }
                    return nil
                }()

                if table.columns > 1 {
                    TableColumnHandles(table: table, width: w, height: gridH, tint: palette.accentBlue,
                                       begin: {
                        _ = textFlushBox.endBodyEditing?()
                        editingTableCell = nil
                    }) { original, updated in
                        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
                              imagePreview == nil, tablePreview == nil, !isTextDocRangeDragActive,
                              document.tables.first(where: { $0.id == original.id }) == original else { return }
                        modifyTable(id: original.id) { $0.applyGrid(from: updated) }
                    }
                    .offset(y: gridTopY)
                }

                if let activeRange {
                    let cellH = rowHeight

                    if activeRange.isArbitrarySet {
                        ForEach(Array(activeRange.resolvedCells), id: \.self) { coord in
                            let cx = layout.center(coord.col)
                            let cy = gridTopY + (CGFloat(coord.row) + 0.5) * cellH
                            Rectangle()
                                .fill(palette.accentBlue.opacity(0.18))
                                .overlay(Rectangle().stroke(palette.accentBlue, lineWidth: 1.8))
                                .frame(width: layout.width(coord.col), height: cellH)
                                .position(x: cx, y: cy)
                                .allowsHitTesting(false)
                        }
                    } else {
                        let rx = layout.edge(activeRange.colRange.lowerBound)
                        let ry = gridTopY + CGFloat(activeRange.rowRange.lowerBound) * cellH
                        let rw = layout.span(activeRange.colRange)
                        let rh = CGFloat(activeRange.rowRange.count) * cellH
                        let isAtBottomRightCorner = (activeRange.rowRange.upperBound == table.rows - 1 && activeRange.colRange.upperBound == table.columns - 1)
                        let dotX = rx + rw - (isAtBottomRightCorner ? 9 : 0)
                        let dotY = ry + rh - (isAtBottomRightCorner ? 9 : 0)

                        if activeRange.isMultiCell {
                            Rectangle()
                                .fill(palette.accentBlue.opacity(0.18))
                                .frame(width: rw, height: rh)
                                .position(x: rx + rw * 0.5, y: ry + rh * 0.5)
                                .allowsHitTesting(false)
                        }
                        Rectangle()
                            .stroke(palette.accentBlue, lineWidth: activeRange.isMultiCell ? 2.0 : 1.5)
                            .frame(width: rw, height: rh)
                            .position(x: rx + rw * 0.5, y: ry + rh * 0.5)
                            .allowsHitTesting(false)

                        // Corner selection drag dot (Apple Numbers / Sheets style)
                        ZStack {
                            Color.clear.frame(width: 36, height: 36).contentShape(Rectangle())
                            Circle()
                                .fill(palette.accentBlue)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .frame(width: 11, height: 11)
                                .shadow(radius: 2)
                        }
                        .position(x: dotX, y: dotY)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named(table.id))
                                .updating($classicRangeDrag) { _, state, _ in
                                    state = true
                                }
                                .onChanged { val in
                                    guard imagePreview == nil, tablePreview == nil else { return }
                                    textFlushBox.rangeDrag.begin()
                                    if textDocRangeAnchorCell == nil {
                                        textDocRangeAnchorCell = (activeRange.anchorRow, activeRange.anchorCol)
                                    }
                                    guard let anchor = textDocRangeAnchorCell else { return }
                                    let targetCol = layout.column(at: val.location.x)
                                    let targetRow = max(0, min(table.rows - 1, Int(floor((val.location.y - gridTopY) / max(1, cellH)))))
                                    let nextRange = VeritasTableCellRange(
                                        tableID: table.id,
                                        anchorRow: anchor.row,
                                        anchorCol: anchor.col,
                                        extentRow: targetRow,
                                        extentCol: targetCol
                                    )
                                    selectedTableRange = nextRange
                                    if nextRange.isMultiCell {
                                        editingTableCell = nil
                                    }
                                }
                                .onEnded { _ in
                                    endRangeDrag()
                                }
                        )
                    }
                }

                LazyTypeErasedNode {
                    DocsTableGutters(table: table, width: w, height: gridH, tint: palette.accentBlue) { scope in
                        editingTableCell = nil
                        selectedTableID = table.id
                        isMultiSelectCellMode = false
                        selectedTableRange = scope
                    }
                }
                .offset(y: gridTopY)

                // Quick Notion-style "+" Column button on right edge
                Button {
                    modifyTable(id: table.id) {
                        $0.addColumn()
                        $0.rect.width = min(Double(effectiveColumnWidth) - $0.rect.x, $0.rect.width)
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.accentBlue, Color.white)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add column")
                .position(x: w + 16, y: h * 0.5)

                // Quick Notion-style "+" Row button on bottom edge
                Button {
                    modifyTable(id: table.id) { $0.addRow() }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.accentBlue, Color.white)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add row")
                .position(x: w * 0.5, y: h + 16)

                // Bottom-right Resize Handle
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .shadow(radius: 3)
                    .position(x: w, y: h)
                    .gesture(tableGesture(table, resize: true))
            }
        }
        .frame(width: w, height: h)
        .coordinateSpace(name: table.id)
        .modifier(DocsSheetWindow(height: h, limit: sheetLimit(CGFloat(Self.tableTextGap), anchored: table.isAnchored)))
        .position(x: cx, y: cy)
        .animation(nil, value: table.rect)
        .zIndex(isSel ? 31 : 14)
    }

    private func openCellPage(_ table: VeritasTableObject, _ cell: VeritasTableCell) {
        guard let id = cell.docsPageID, id != route.current, blockJump == nil,
              document.tables.first(where: { $0.id == table.id }) == table,
              cellPages?[id] != nil else { showToast("Page unavailable. Check Outline or Undo."); return }
        let origin = DocsCellOrigin(table: table.id, cell: cell.id, path: route.path)
        gridPositions.capture(table.id)
        enterPage(id, fromInspector: false, fromCell: true)
        if route.current == id { cellOrigins[id] = origin }
    }

    private func pageEdit(_ table: VeritasTableObject) throws -> DocsCellPageEdit {
        guard !docViewMode.isReadOnly, !table.isLocked, docsFormula == nil, blockJump == nil,
              textFlushBox.endBodyEditing?() == true else { throw TextBlockError.stale }
        textFlushBox.flush?()
        guard let snapshot = textFlushBox.snapshot?() else { throw TextBlockError.stale }
        try checkSnapshot(snapshot, immediate: true)
        guard document.tables.first(where: { $0.id == table.id }) == table,
              document.textBlocks == nil || document.textBlocks == snapshot.index.blocks else { throw TextBlockError.stale }
        var base = document
        base.textBlocks = snapshot.index.blocks
        return DocsCellPageEdit(note: base, rich: snapshot.rich)
    }

    private func requestCellPage(_ table: VeritasTableObject, cell: VeritasTableCell) {
        guard ownsActivePane, !classicToolbars, !docViewMode.isReadOnly, !table.isLocked,
              cellTitleRequest == nil, selectedTableID == table.id, docsFormula == nil,
              selectedTableRange?.cellCount == 1, selectedTableRange?.contains(row: cell.row, col: cell.col) == true,
              cell.docsPageID == nil, cell.isFormula != true, cell.spreadsheetFormula == nil else { return }
        if !cell.text.isEmpty {
            do { try createCellPage(table, cell: cell) }
            catch { showToast(error.localizedDescription) }
            return
        }
        editingTableCell = nil
        cellTitleRequest = DocsCellTitleRequest(owner: document.id, revision: externalDocumentUndoNonce,
                                               table: table, cell: cell)
    }

    private func cellTitleEditor(_ request: DocsCellTitleRequest, anchor: Anchor<CGRect>?) -> some View {
        DocsCellTitleEditor(anchor: anchor, cancel: {
            if cellTitleRequest?.id == request.id { cellTitleRequest = nil }
        }) { title in
            guard cellTitleRequest?.id == request.id, ownsActivePane, !classicToolbars,
                  textDocSessionID == request.owner, selectedTableID == request.table.id else {
                throw TextBlockError.stale
            }
            let cell = try request.candidate(title, document: document, revision: externalDocumentUndoNonce,
                                             selection: selectedTableRange)
            try createCellPage(request.table, cell: cell)
            cellTitleRequest = nil
        }
    }

    private func createCellPage(_ table: VeritasTableObject, cell: VeritasTableCell) throws {
        guard cell.docsPageID == nil else { throw TextBlockError.stale }
        var edit = try pageEdit(table)
        guard let i = edit.note.tables.firstIndex(where: { $0.id == table.id }) else { throw TextBlockError.stale }
        let target = try edit.create(from: cell)
        var linked = cell
        linked.docsPageID = target.page
        linked.isFormula = nil
        edit.note.tables[i].updateCell(linked)
        let updated = try edit.finish()
        let body = try DocsInsertionBody(updated, focus: nil, caret: 0, dark: isPaperDark,
                                         width: max(220, effectiveColumnWidth - 4))
        try persistInsertion(updated)
        gridPositions.capture(table.id)
        // Owner explicit-open decision (DT-20 / N03.1): stay on the table cell
        // showing the new page preview until the user explicitly taps to open it.
        editingTableCell = nil
        commitStructuredEdit(updated, focus: nil, prepared: body)
        selectedTableID = table.id
        selectedTableRange = .init(tableID: table.id, anchorRow: linked.row, anchorCol: linked.col)
        setGridMode(.normal)
    }

    private func copyPageCells(_ table: VeritasTableObject, into grid: VeritasTableObject,
                               targets: [TableAddress: UUID], duplicate: Bool = false) -> Bool {
        do {
            var edit = try pageEdit(table)
            var result = grid
            for address in targets.keys.sorted(by: { ($0.row, $0.col) < ($1.row, $1.col) }) {
                guard let source = targets[address] else { continue }
                var cell = result.cell(row: address.row, col: address.col)
                cell.docsPageID = try edit.clone(source)
                cell.isFormula = nil
                result.updateCell(cell)
            }
            if duplicate {
                edit.note.tables.append(result)
            } else {
                guard let i = edit.note.tables.firstIndex(where: { $0.id == table.id }) else { throw TextBlockError.stale }
                edit.note.tables[i].cells = result.cells
            }
            let updated = try edit.finish()
            let body = try DocsInsertionBody(updated, focus: nil, caret: 0, dark: isPaperDark,
                                             width: max(220, effectiveColumnWidth - 4))
            try persistInsertion(updated)
            pushDocUndo(alreadyFlushed: true)
            editingTableCell = nil
            document = updated
            reloadStructuredText(prepared: body)
            if duplicate { selectWholeTable(result.id) }
            onSaveDocument(updated)
            ocrIndexer?.syncImagesImmediately(document: updated)
            return true
        } catch { showToast(error.localizedDescription); return false }
    }

    private func replaceCells(_ table: VeritasTableObject, with grid: VeritasTableObject,
                              pages: [TableAddress: UUID] = [:], payload: DocsPageClipboard.Payload? = nil) {
        guard table != grid || !pages.isEmpty, !table.isLocked, !docViewMode.isReadOnly else { return }
        let owner = document.id
        let revision = externalDocumentUndoNonce
        let selection = selectedTableRange
        let generation = UIPasteboard.general.changeCount
        let apply: () -> Void = {
            textFlushBox.flush?()
            guard document.id == owner, textDocSessionID == owner, externalDocumentUndoNonce == revision,
                  !docViewMode.isReadOnly, docsFormula == nil, selectedTableID == table.id,
                  selectedTableRange == selection, document.tables.first(where: { $0.id == table.id }) == table,
                  payload == nil || generation == UIPasteboard.general.changeCount else {
                showToast("Table or clipboard changed. Select the cell again.")
                return
            }
            if let payload, DocsPageClipboard.current(owner)?.move != payload.move {
                showToast("Clipboard changed. Paste again.")
                return
            }
            let catalog = DocsCellPages(document)
            guard pages.values.allSatisfy({ catalog[$0] != nil }) else { showToast("Page unavailable"); return }
            if let payload, !pages.isEmpty, !payload.canMove(in: document.tables) {
                guard copyPageCells(table, into: grid, targets: pages) else { return }
            } else {
                var result = grid
                for (address, id) in pages {
                    var cell = result.cell(row: address.row, col: address.col)
                    cell.docsPageID = id
                    cell.text = catalog[id]?.title ?? cell.text
                    cell.isFormula = nil
                    result.updateCell(cell)
                }
                editingTableCell = nil
                modifyTable(id: table.id) { $0.cells = result.cells }
            }
            if let payload, !pages.isEmpty { DocsPageClipboard.consumed(payload) }
        }
        if DocsCellPages.replacesContent(table, with: grid, pages: pages) {
            editWarning = DocsEditWarning(message: "Replace existing cell contents? Pages stay in Outline. You can undo this change.", apply: apply)
        } else { apply() }
    }

    private func reportCellCopy(_ range: VeritasTableCellRange, operation: String) {
        let message = operation + " · " + range.docsLabel
        showToast(message, atTop: true)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func pasteCells(_ table: VeritasTableObject, range: VeritasTableCellRange) {
        guard range.isRectangle, range.fits(table), !table.isLocked,
              document.tables.first(where: { $0.id == table.id }) == table else { return }
        let payload = DocsPageClipboard.current(document.id)
        var targets = [TableAddress: UUID]()
        if let payload {
            guard let all = payload.completeTargets(in: table, at: range) else {
                showToast("These cells need more room. Choose another cell or enlarge the table.")
                return
            }
            targets = all
        }
        var updated = table
        VeritasTableRangeHelper.pasteClipboard(into: &updated, startingAt: range)
        replaceCells(table, with: updated, pages: targets, payload: payload)
    }

    private func selectWholeTable(_ id: UUID) {
        guard !docViewMode.isReadOnly, document.tables.contains(where: { $0.id == id }) else { return }
        selectedImageID = nil
        editingTableCell = nil
        selectedTableID = id
        selectedTableRange = nil
        setGridMode(.normal)
    }

    private func dismissTableSelection() {
        editingTableCell = nil
        cellSlashSession = nil
        selectedTableID = nil
        selectedTableRange = nil
        setGridMode(.normal)
    }

    private func writeBelow(_ table: VeritasTableObject) {
        guard let anchor = table.anchorCharIndex, table.isAnchored, !table.isLocked else { return }
        if projectsPages {
            dismissTableSelection()
            focusAfterObject(table.id)
            return
        }
        textFlushBox.flush?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id else { return }
        let index = snapshot.index
        let row = index.index(at: anchor)
        let next = row + 1
        dismissTableSelection()
        if next < index.blocks.count, index.blocks[next].kind == .paragraph, index.blocks[next].content == nil,
           index.blocks[next].depth == index.blocks[row].depth,
           snapshot.titles[next].isEmpty, !collectionOffsets.values.contains(where: { index.index(at: $0) == next }) {
            let jump = TextBlockJump(address: .init(noteID: document.id, blockID: index.blocks[next].id))
            insertionJumpID = jump.id
            blockJump = jump
            return
        }
        do {
            let plan = try TextBlockPlan(index, first: index.blocks[row].id, action: .emptySibling)
            try applyBlockPlan(plan, from: snapshot, immediate: true)
        } catch { showToast(error.localizedDescription) }
    }

    private func focusAfterObject(_ id: UUID) {
        guard document.id == textDocSessionID, !docViewMode.isReadOnly,
              textFlushBox.focusAfter?(id) == true else {
            showToast("The writing position changed. Select the block again.")
            return
        }
    }

    private func tableControls(_ table: VeritasTableObject, popup: Bool = false) -> some View {
        let owner = document.id
        let scope = selectedTableRange.flatMap { $0.tableID == table.id ? $0 : nil }
        let revision = externalDocumentUndoNonce
        let valid: (VeritasTableObject, VeritasTableCellRange?) -> Bool = { original, selection in
            ownsActivePane && document.id == owner && textDocSessionID == owner && !docViewMode.isReadOnly &&
                docsFormula == nil && externalDocumentUndoNonce == revision &&
                selectedTableID == original.id && selectedTableRange == selection &&
                selection?.fits(original) != false &&
                document.tables.first(where: { $0.id == original.id }) == original
        }
        return DocsTableBar(table: table, selection: scope, modifying: isMultiSelectCellMode,
                            canSelectBlock: !classicToolbars && editingTableCell == nil, modern: !classicToolbars,
                            pickingRange: isPickingRange, popup: popup, paneWidth: documentAreaWidth,
                            darkPaper: isPaperDark, invert: isPaperDark && settings.contentMatchesTheme,
                            pages: cellPages?.entries ?? [], valid: valid) { action in
            guard valid(table, scope) else { showToast("Table changed. Select it again."); return }
            switch action {
            case .copyValues:
                let range = scope ?? .axis(table)
                _ = VeritasTableRangeHelper.copyTSV(from: table, range: range)
                reportCellCopy(range, operation: "Copied values")
            case .copyCells(let cut):
                guard !table.isLocked || !cut else { return }
                let range = scope ?? .axis(table)
                DocsPageClipboard.copy(table, range: range, owner: owner, cut: cut)
                if cut {
                    editingTableCell = nil
                    modifyTable(id: table.id) { VeritasTableRangeHelper.clearCells(in: &$0, range: range) }
                }
                if !classicToolbars { reportCellCopy(range, operation: cut ? "Cut" : "Copied") }
            case .paste:
                pasteCells(table, range: scope ?? .axis(table))
            case .createPage, .linkPage:
                guard !classicToolbars, !table.isLocked, let scope, scope.cellCount == 1 else { return }
                let cell = table.cell(row: scope.rowRange.lowerBound, col: scope.colRange.lowerBound)
                if case .linkPage(let id) = action {
                    replaceCells(table, with: table, pages: [TableAddress(cell.row, cell.col): id])
                } else { requestCellPage(table, cell: cell) }
            case .writeBelow:
                writeBelow(table)
            case .edit:
                if let scope, scope.cellCount == 1 {
                    editGridCell(table, row: scope.rowRange.lowerBound, col: scope.colRange.lowerBound)
                }
            case .mode(let mode):
                guard !table.isLocked else { return }
                editingTableCell = nil
                if mode == .normal && scope == nil { dismissTableSelection() }
                else { setGridMode(mode) }
            case .clearPick:
                editingTableCell = nil
                selectedTableRange = nil
            case .block:
                dismissTableSelection()
                selectInline(at: table.anchorCharIndex, object: table.id)
            case .close:
                if !classicToolbars && editingTableCell != nil { editingTableCell = nil }
                else if projectsPages && table.isAnchored && !table.isLocked { writeBelow(table) }
                else { dismissTableSelection() }
            case .select(let range, let modify):
                editingTableCell = nil
                setGridMode(modify ? .cells : .normal)
                selectedTableRange = range
            case .formula(let cell):
                guard !table.isLocked, cell.docsPageID == nil else { return }
                formulaDraft = TableFormulaDraft(documentID: owner, table: table, cell: cell)
            case .placement:
                guard classicToolbars else { return }
                setTablePlacement(id: table.id, placement: table.isAnchored ? .floating : .anchored)
            case .structure(let edit):
                guard !table.isLocked, edit.table.id == table.id, edit.selection.fits(edit.table) else { return }
                editingTableCell = nil
                setGridMode(.normal)
                selectedTableRange = edit.selection
                modifyTable(id: table.id) { $0 = edit.table }
            case .update(var result, let keep):
                guard !table.isLocked, result.id == table.id else { return }
                if !keep {
                    editingTableCell = nil
                    selectedTableRange = nil
                    setGridMode(.normal)
                }
                if result.columns > table.columns {
                    result.rect.width = max(1, min(Double(effectiveColumnWidth) - result.rect.x, result.rect.width))
                }
                modifyTable(id: table.id) { live in
                    if keep {
                        live.applyGrid(from: result)
                        live.textWrapMode = result.textWrapMode
                    } else {
                        live = result
                    }
                }
            case .lock, .duplicate, .remove:
                guard let i = document.tables.firstIndex(where: { $0.id == table.id }) else { return }
                if table.isLocked { guard case .lock = action else { return } }
                if case .duplicate = action, table.cells.contains(where: { $0.docsPageID != nil }) {
                    let top = Double(anchoredYById[table.id] ?? CGFloat(table.rect.y))
                    let copy = table.docsCopy(below: top + table.rect.height + 16)
                    var targets = [TableAddress: UUID]()
                    for cell in copy.cells { targets[TableAddress(cell.row, cell.col)] = cell.docsPageID }
                    _ = copyPageCells(table, into: copy, targets: targets, duplicate: true)
                    return
                }
                editingTableCell = nil
                selectedTableRange = nil
                setGridMode(.normal)
                pushDocUndo()
                switch action {
                case .lock:
                    document.tables[i].isLocked.toggle()
                case .duplicate:
                    let top = Double(anchoredYById[table.id] ?? CGFloat(table.rect.y))
                    let copy = table.docsCopy(below: top + table.rect.height + 16)
                    document.tables.append(copy)
                    selectedTableID = copy.id
                case .remove:
                    document.tables.remove(at: i)
                    selectedTableID = nil
                default: return
                }
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
        }
        .id(table.id)
        .environment(\.docsTablePaper, DocsTablePaper(background: paperBackgroundColor, foreground: paperForegroundColor))
        .tint(palette.accentBlue)
    }

    private func inlineTableCell(
        table: VeritasTableObject,
        row: Int,
        col: Int,
        borderColor: Color
    ) -> some View {
        let documentID = document.id
        let cell = table.cell(row: row, col: col)
        let isHeader = table.isHeader(row: row, col: col)
        let displayed = cell.isFormula == true || cell.numberFormat != nil
            ? (formulaResults[table.id]?.display(cell) ?? (cell.isFormula == true ? "…" : cell.text)) : cell.text
        let isEditing = (editingTableCell?.tableID == table.id && editingTableCell?.row == row && editingTableCell?.col == col)
        let textColor = cell.textColor.map(tableColor) ?? paperForegroundColor
        let headerFill = classicToolbars ? palette.accentBlue.opacity(0.14) : paperForegroundColor.opacity(0.055)
        let cellFill: Color = table.fillColor(for: cell).map(tableColor) ?? (isHeader ? headerFill : Color.clear)
        let nsAlign: NSTextAlignment = cell.alignmentRaw == 3 ? .justified : cell.alignmentRaw == 1 ? .center : (cell.alignmentRaw == 2 ? .right : .left)
        let cellAlignment: Alignment = cell.alignmentRaw == 1 ? .center : (cell.alignmentRaw == 2 ? .trailing : .leading)
        let cellTextAlignment: TextAlignment = cell.alignmentRaw == 1 ? .center : (cell.alignmentRaw == 2 ? .trailing : .leading)

        return Group {
            if isEditing && cell.docsPageID == nil && cell.isFormula != true && !table.isLocked && !docViewMode.isReadOnly {
                TableCellTextEditorView(
                    text: Binding(
                        get: {
                            // A departing editor must not overwrite the new occupant after a row move.
                            guard let live = document.tables.first(where: { $0.id == table.id })?.cells.first(where: {
                                $0.row == row && $0.col == col
                            }), live.id == cell.id, live.isFormula != true else { return cell.text }
                            return live.text
                        },
                        set: { newVal in
                            guard let idx = document.tables.firstIndex(where: { $0.id == table.id }) else { return }
                            var updated = document.tables[idx].cells.first {
                                $0.row == row && $0.col == col
                            } ?? cell
                            guard !docViewMode.isReadOnly, document.id == documentID,
                                  editingTableCell == VeritasTableCellSelection(tableID: table.id, row: row, col: col),
                                  updated.id == cell.id, updated.docsPageID == nil, updated.isFormula != true, !document.tables[idx].isLocked else { return }
                            updated.text = newVal
                            document.tables[idx].updateCell(updated)
                            document.modifiedAt = Date()
                            if recordSession == nil { store.scheduleSaveDocument(document, debounce: 0.35) }
                        }
                    ),
                    fontSize: CGFloat(cell.fontSize),
                    isBold: cell.isBold || isHeader,
                    isItalic: cell.isItalic,
                    isUnderline: cell.isUnderline,
                    isStrikethrough: cell.isStrikethrough,
                    textColor: UIColor(textColor),
                    textAlignment: nsAlign,
                    horizontalInset: 6,
                    verticalInset: 5,
                    cellLabel: table.accessibleCellLabel(cell, calculation: formulaResults[table.id]),
                    undoGroup: cellUndoGroup, docsInput: true,
                    docsTypeface: cell.docsFont != nil || cell.docsCode == true ? cell.docsTypeface(header: isHeader) : nil,
                    isCurrent: {
                        guard !docViewMode.isReadOnly, document.id == documentID,
                              editingTableCell == VeritasTableCellSelection(tableID: table.id, row: row, col: col),
                              let live = document.tables.first(where: { $0.id == table.id }) else { return false }
                        return live.canEditCell(cell)
                    },
                    onPasteFormula: {
                        pasteCells(table, range: VeritasTableCellRange(tableID: table.id, anchorRow: row, anchorCol: col))
                    },
                    onStartFormula: {
                        formulaDraft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
                    },
                    onBeginFirstEdit: {
                        pushDocUndoDeferringRender(table: table.id, cell: cell)
                    },
                    onCommit: {
                        guard document.id == documentID, railBridge?.lease.retired != true,
                              document.tables.contains(where: { $0.id == table.id }) else { return }
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    },
                    cellSlashVisible: classicToolbars ? nil : cellSlashSession?.cellID == cell.id,
                    onCellSlashState: classicToolbars ? nil : { state in
                        guard let state, !docViewMode.isReadOnly, document.id == documentID, formulaDraft == nil,
                              editingTableCell == VeritasTableCellSelection(tableID: table.id, row: row, col: col),
                              let liveTable = document.tables.first(where: { $0.id == table.id }),
                              liveTable.canEditCell(cell) else {
                            if cellSlashSession?.cellID == cell.id { cellSlashSession = nil }
                            return
                        }
                        if var existing = cellSlashSession, existing.cellID == cell.id {
                            if existing.state.query != state.query { existing.highlight = 0 }
                            existing.state = state
                            cellSlashSession = existing
                        } else {
                            cellSlashSession = DocsCellSlashSession(
                                documentID: documentID,
                                tableID: table.id,
                                cellID: cell.id,
                                row: row,
                                col: col,
                                revision: externalDocumentUndoNonce,
                                state: state
                            )
                        }
                    },
                    onCellSlashMove: classicToolbars ? nil : { delta in
                        guard var session = cellSlashSession, session.cellID == cell.id,
                              let liveTable = document.tables.first(where: { $0.id == session.tableID }) else { return }
                        let count = cellSlashEntries(for: session, in: liveTable).count
                        session.highlight = TextDocSlashOption.moved(session.highlight, by: delta, count: count)
                        cellSlashSession = session
                    },
                    onCellSlashConfirm: classicToolbars ? nil : {
                        guard let session = cellSlashSession, session.cellID == cell.id,
                              let liveTable = document.tables.first(where: { $0.id == session.tableID }) else { return }
                        let entries = cellSlashEntries(for: session, in: liveTable)
                        if entries.indices.contains(session.highlight), entries[session.highlight].isEnabled {
                            switch entries[session.highlight].target {
                            case .command(let cmd): applyCellSlash(cmd, session: session)
                            case .createPage: applyCellPageSlash(session: session)
                            }
                        } else {
                            cellSlashSession = nil
                        }
                    },
                    onCellSlashDismiss: classicToolbars ? nil : {
                        if cellSlashSession?.cellID == cell.id { cellSlashSession = nil }
                    },
                    onNavigate: { action in
                        guard !docViewMode.isReadOnly, document.id == documentID,
                              let liveTable = document.tables.first(where: { $0.id == table.id }), liveTable.canEditCell(cell) else { return }
                        if !classicToolbars, let addition = DocsGridStep.edge(action, table: liveTable, row: row, col: col) {
                            modifyTable(id: table.id) { addition.apply(to: &$0) }
                            editingTableCell = addition.destination
                            return
                        }
                        VeritasTableNavigationHelper.navigate(
                            action: action,
                            tableID: table.id,
                            row: row,
                            col: col,
                            rows: liveTable.rows,
                            columns: liveTable.columns,
                            appendRow: {
                                modifyTable(id: table.id) { $0.addRow() }
                            },
                            updateSelection: { nextCell in
                                editingTableCell = nextCell
                                if let next = nextCell {
                                    selectedTableRange = VeritasTableCellRange(tableID: next.tableID, anchorRow: next.row, anchorCol: next.col)
                                } else {
                                    if classicToolbars { selectedTableRange = nil }
                                }
                            }
                        )
                    }
                )
                .id("\(table.id.uuidString)-\(row)-\(col)")
                .padding(.trailing, classicToolbars ? 0 : 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(cellFill)
                .overlay {
                    if classicToolbars { Rectangle().stroke(palette.accentBlue, lineWidth: 1.5) }
                }
            } else {
                Group {
                    if !classicToolbars, let page = cell.docsPageID {
                        DocsCellPreview(entry: cellPages?[page], fallback: cell.text).foregroundStyle(textColor)
                    } else if cell.alignmentRaw == 3 {
                        DocsJustifiedCell(text: displayed, cell: cell, header: isHeader, color: UIColor(textColor))
                    } else {
                        Text(displayed.isEmpty ? " " : displayed)
                            .font(Font(cell.docsTypeface(header: isHeader)))
                            .underline(cell.isUnderline)
                            .strikethrough(cell.isStrikethrough)
                            .foregroundStyle(textColor)
                            .multilineTextAlignment(cellTextAlignment)
                    }
                }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cellAlignment)
                    .background(cellFill)
                    .overlay {
                        if classicToolbars || table.hasCustomBorder {
                            Rectangle().stroke(table.hasCustomBorder ? borderColor : borderColor.opacity(0.65),
                                               lineWidth: table.hasCustomBorder ? CGFloat(table.borderWidth) * 0.7 : 0.6)
                        }
                    }
                    .contentShape(Rectangle())
                    .overlay {
                        VeritasTableShiftTapOverlay { isShiftClick, isToggleCellClick in
                            guard !table.isLocked else { return }
                            if !classicToolbars {
                                selectGridCell(table, row: row, col: col, shift: isShiftClick, toggle: isToggleCellClick)
                                return
                            }
                            selectedImageID = nil
                            selectedTableID = table.id
                            if isToggleCellClick || (isMultiSelectCellMode && selectedTableID == table.id) {
                                editingTableCell = nil
                                if let existing = selectedTableRange, existing.tableID == table.id {
                                    selectedTableRange = existing.togglingCell(row: row, col: col)?.clamped(rows: table.rows, columns: table.columns)
                                    if selectedTableRange == nil { dismissTableSelection() }
                                } else {
                                    selectedTableRange = VeritasTableCellRange(
                                        tableID: table.id,
                                        anchorRow: row,
                                        anchorCol: col,
                                        customCells: [VeritasTableCellCoord(row: row, col: col)]
                                    )
                                }
                            } else if isShiftClick {
                                let anchor: (Int, Int) = {
                                    if let cur = selectedTableRange, cur.tableID == table.id {
                                        return (cur.anchorRow, cur.anchorCol)
                                    }
                                    if let ed = editingTableCell, ed.tableID == table.id {
                                        return (ed.row, ed.col)
                                    }
                                    return (0, 0)
                                }()
                                editingTableCell = nil
                                selectedTableRange = VeritasTableCellRange(
                                    tableID: table.id,
                                    anchorRow: anchor.0,
                                    anchorCol: anchor.1,
                                    extentRow: row,
                                    extentCol: col
                                ).clamped(rows: table.rows, columns: table.columns)
                            } else {
                                isMultiSelectCellMode = false
                                if isEditing, cell.isFormula == true, !table.isLocked {
                                    formulaDraft = TableFormulaDraft(documentID: document.id, table: table, cell: cell)
                                }
                                editingTableCell = VeritasTableCellSelection(tableID: table.id, row: row, col: col)
                                selectedTableRange = VeritasTableCellRange(tableID: table.id, anchorRow: row, anchorCol: col)
                            }
                        }
                    }
            }
        }
        .modifier(TableCellAccessibility(
            table: table, cell: cell, displayed: displayed, calculation: formulaResults[table.id],
            editing: Binding(get: { editingTableCell }, set: { target in
                if target != nil, !classicToolbars, cell.docsPageID != nil {
                    openCellPage(table, cell)
                } else { editingTableCell = target }
            }), selection: Binding(get: { selectedTableRange }, set: { selection in
                if let selection { selectedTableRange = selection }
                else { dismissTableSelection() }
            }), multiSelect: Binding(get: { isMultiSelectCellMode }, set: { setGridMode($0 ? .cells : .normal) }),
            focus: {
                guard !docViewMode.isReadOnly else { return }
                selectedImageID = nil
                selectedTableID = table.id
            }, reopenFormula: {
                guard !docViewMode.isReadOnly && !table.isLocked && cell.docsPageID == nil else { return }
                formulaDraft = TableFormulaDraft(documentID: documentID, table: table, cell: cell)
            }))
        .disabled(docViewMode.isReadOnly)
    }

    // MARK: - Link Sheet & Banner

    private var addLinkSheetView: some View {
        NavigationStack {
            Form {
                Section("Link Details") {
                    TextField("Display text (optional)", text: $linkTitleInput)
                    TextField("https://example.com", text: $linkURLInput)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
                if linkEditingExisting {
                    Section {
                        Button(role: .destructive) {
                            applyLinkCommand(.removeLink(charLocation: nil))
                            activeTappedLinkURL = nil
                            activeTappedLinkCharIndex = nil
                            showAddLinkSheet = false
                        } label: {
                            Label("Remove Link", systemImage: "link.badge.minus")
                        }
                    }
                }
            }
            .navigationTitle(linkEditingExisting ? "Edit Link" : "Add Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(DocsStrings.label("Cancel")) { showAddLinkSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(linkEditingExisting ? "Save" : "Add") {
                        commitInsertedLink()
                        showAddLinkSheet = false
                    }
                    .disabled(linkURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.height(linkEditingExisting ? 320 : 260)])
    }

    private func tappedLinkBanner(_ url: URL) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "link")
                    .foregroundStyle(palette.accentBlue)
                Text(url.host ?? url.absoluteString)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Button("Open Link") {
                    if let address = TextBlockAddress(url: url) {
                        textFlushBox.flush?()
                        textFlushBox.endEditGroup?()
                        openBlock?(address)
                    } else if url.scheme == "veritas" {
                        showToast("Invalid block link")
                    } else {
                        UIApplication.shared.open(url)
                    }
                    activeTappedLinkURL = nil
                    activeTappedLinkCharIndex = nil
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.accentBlue)
                Button("Remove Link", role: .destructive) {
                    dispatchCommand(.removeLink(charLocation: activeTappedLinkCharIndex))
                    activeTappedLinkURL = nil
                    activeTappedLinkCharIndex = nil
                }
                .font(.caption.weight(.bold))
                .disabled(docViewMode.isReadOnly)
                if !classicToolbars && !docViewMode.isReadOnly && (url.scheme == "http" || url.scheme == "https") {
                    Button("Card") {
                        addRichLinkCard(from: url)
                        activeTappedLinkURL = nil
                        activeTappedLinkCharIndex = nil
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.accentBlue)
                    .accessibilityLabel("Convert link to rich card")
                }
                Button {
                    activeTappedLinkURL = nil
                    activeTappedLinkCharIndex = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
            .shadow(radius: 8)
            .padding(.bottom, 30)
        }
    }

    // MARK: - Actions & Helpers

    private static let quickColorsDefaultsKey = "com.veritas.textEditorQuickColors.v1"

    private static func defaultQuickColors(isPaperDark: Bool) -> [ColorRGBA] {
        [
            isPaperDark ? ColorRGBA(r: 0.94, g: 0.94, b: 0.95, a: 1) : ColorRGBA(r: 0.10, g: 0.11, b: 0.13, a: 1),
            ColorRGBA(hex: "#2563EB"),
            ColorRGBA(hex: "#DC2626"),
            ColorRGBA(hex: "#16A34A"),
            ColorRGBA(hex: "#CA8A04"),
            ColorRGBA(hex: "#9333EA")
        ]
    }

    private static func loadPersistedQuickColors() -> [ColorRGBA]? {
        if let data = UserDefaults.standard.data(forKey: quickColorsDefaultsKey),
           let decoded = try? JSONDecoder().decode([ColorRGBA].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        return nil
    }

    private static func persistQuickColors(_ colors: [ColorRGBA]) {
        if let data = try? JSONEncoder().encode(colors) {
            UserDefaults.standard.set(data, forKey: quickColorsDefaultsKey)
        }
    }

    private var quickColors: [ColorRGBA] {
        customQuickColors ?? Self.defaultQuickColors(isPaperDark: isPaperDark)
    }

    private var wordCount: Int {
        document.richBodyPlainText
            .split { $0.isWhitespace || $0.isNewline }
            .count
    }

    private func wrapModeLabel(_ mode: TextFlowWrapMode) -> String {
        switch mode {
        case .wrapSquare: return "Wrap"
        case .breakText: return "Break"
        case .inFront: return "Float"
        }
    }

    private func restoreSessionUndoFromCommandBus(for docID: UUID) {
        guard let saved = commandBus?.restoreTextDocUndo(for: docID) else { return }
        if docUndoStack.isEmpty && docRedoStack.isEmpty && docUndoTimeline.isEmpty && docRedoTimeline.isEmpty {
            docUndoStack = saved.docUndoStack
            docRedoStack = saved.docRedoStack
            docUndoTimeline = saved.docUndoTimeline
            docRedoTimeline = saved.docRedoTimeline
        }
        textFlushBox.initialTextUndoStack = saved.textUndoStack
        textFlushBox.initialTextRedoStack = saved.textRedoStack
        textFlushBox.restoreTextUndoStacks?(saved.textUndoStack, saved.textRedoStack)
    }

    private func persistSessionUndoToCommandBus(for docID: UUID) {
        guard let commandBus, railBridge?.lease.retired != true else { return }
        let exported = textFlushBox.exportTextUndoStacks?()
            ?? (textFlushBox.initialTextUndoStack, textFlushBox.initialTextRedoStack)
        commandBus.saveTextDocUndo(
            for: docID,
            history: TextDocSessionUndoHistory(
                docUndoStack: docUndoStack,
                docRedoStack: docRedoStack,
                docUndoTimeline: docUndoTimeline,
                docRedoTimeline: docRedoTimeline,
                textUndoStack: exported.0,
                textRedoStack: exported.1
            )
        )
    }

    // A link copied after the first object edit must also resolve after
    // undoing that edit in a legacy document.
    private func documentUndoSnapshot() -> VeritasDocument {
        var snapshot = document
        if snapshot.textBlocks == nil { snapshot.textBlocks = textFlushBox.blocks?() }
        return snapshot
    }

    private func discardAbandonedRedo() {
        TextDocSessionUndoHistory.discardRedo(documents: &docRedoStack, timeline: &docRedoTimeline) {
            textFlushBox.initialTextRedoStack.removeAll()
            textFlushBox.discardTextRedo?()
        }
        textFlushBox.redoCosts.removeAll()
        canTextRedo = false
    }

    private func boundHistory(redo: Bool) {
        let docs = redo ? docRedoStack : docUndoStack
        let timeline = redo ? docRedoTimeline : docUndoTimeline
        let stacks = textFlushBox.exportTextUndoStacks?()
        let runs = redo ? (stacks?.1 ?? textFlushBox.initialTextRedoStack) : (stacks?.0 ?? textFlushBox.initialTextUndoStack)
        // Estimate a document once, not on every subsequent word boundary.
        var costs = redo ? textFlushBox.redoCosts : textFlushBox.undoCosts
        if costs.count > docs.count { costs.removeLast(costs.count - docs.count) }
        for doc in docs.dropFirst(costs.count) { costs.append(veritasEstimatedUndoBytes(doc)) }
        let window = DocsHistoryWindow(timeline, documents: costs, text: runs.map(\.estimatedBytes))
        if window.text < runs.count { textFlushBox.limitHistory?(redo, window.text) }
        if redo {
            textFlushBox.redoCosts = Array(costs.suffix(window.documents))
            if docs.count > window.documents { docRedoStack.removeFirst(docs.count - window.documents) }
            if window.timeline != timeline { docRedoTimeline = window.timeline }
        } else {
            textFlushBox.undoCosts = Array(costs.suffix(window.documents))
            if docs.count > window.documents { docUndoStack.removeFirst(docs.count - window.documents) }
            if window.timeline != timeline { docUndoTimeline = window.timeline }
        }
    }

    private func pushDocUndo(alreadyFlushed: Bool = false) {
        finishCellHistory()
        textFlushBox.endEditGroup?()
        cellUndoGroup &+= 1
        // Insertion already flushed at capture. Re-encoding an old view after the
        // throwing save could enqueue the pre-insertion draft behind that save.
        if !alreadyFlushed { textFlushBox.flush?() }
        recordDocumentHistory(documentUndoSnapshot())
    }

    private func recordDocumentHistory(_ snapshot: VeritasDocument) {
        docUndoStack.append(snapshot)
        docUndoTimeline.append(.document)
        boundHistory(redo: false)
        discardAbandonedRedo()
        persistSessionUndoToCommandBus(for: textDocSessionID ?? document.id)
    }

    /// First-keystroke table-cell undo capture. Snapshots the pre-edit document *synchronously* so
    /// Undo restores the empty cell, but publishes the stack/timeline append on the next runloop so
    /// the `@State` write can never pump SwiftUI mid-keystroke and move the cell caret (the
    /// `"Formula"` → `"OrmulaF"` bug). Paired with `TableCellTextEditorView`'s
    /// `isCommittingLocalChange` guard, `updateUIView` therefore never resets the caret while typing.
    private func pushDocUndoDeferringRender(table: UUID, cell: VeritasTableCell) {
        finishCellHistory()
        textFlushBox.flush?()
        textFlushBox.endEditGroup?()
        let token = UUID()
        textFlushBox.pendingCell = (token, documentUndoSnapshot(), table, cell)
        DispatchQueue.main.async {
            guard textFlushBox.pendingCell?.token == token else { return }
            finishCellHistory()
        }
    }

    private func finishCellHistory() {
        guard let pending = textFlushBox.pendingCell else { return }
        textFlushBox.pendingCell = nil
        guard document.id == pending.note.id, textDocSessionID == pending.note.id,
              railBridge?.lease.retired != true,
              let table = document.tables.first(where: { $0.id == pending.table }),
              table.cell(row: pending.cell.row, col: pending.cell.col).text != pending.cell.text else { return }
        recordDocumentHistory(pending.note)
    }

    private func textChanged(in other: VeritasDocument) -> Bool {
        textFlushBox.pendingBody != nil || other.richBodyRTFData != document.richBodyRTFData ||
            other.richBodyPlainText != document.richBodyPlainText ||
            other.textBlocks != document.textBlocks
    }

    private func reloadStructuredText(at caret: Int? = nil, prepared: DocsInsertionBody? = nil,
                                      operation: UUID = UUID()) {
        if let insertionJumpID, blockJump?.id == insertionJumpID {
            blockJump = nil
            self.insertionJumpID = nil
        }
        externalDocumentUndoNonce &+= 1
        insertionReveal = nil
        failedInstallation = nil
        textFlushBox.pendingBody = prepared.map {
            DocsBodyInstallation(operation: operation, owner: document.id, revision: externalDocumentUndoNonce,
                                 body: $0, anchors: collectionOffsets)
        }
        textFlushBox.insertedCaret = caret.map { (document.id, externalDocumentUndoNonce, $0) }
        ocrIndexer?.syncTypedContentImmediately(document: document)
    }

    // The bindings invalidate SwiftUI. Mounted stacks are authoritative even
    // when a second command arrives before the next view update.
    private func historySource(redo: Bool) -> TextDocUndoSource? {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              railBridge?.lease.retired != true else { return nil }
        let timeline = redo ? docRedoTimeline : docUndoTimeline
        let objects = redo ? !docRedoStack.isEmpty : !docUndoStack.isEmpty
        let published = redo ? canTextRedo : canTextUndo
        let stacks = textFlushBox.exportTextUndoStacks?()
        let text = stacks.map { redo ? !$0.1.isEmpty : !$0.0.isEmpty } ?? published
        if let last = timeline.last(where: { $0 == .document ? objects : text }) { return last }
        if objects { return .document }
        return text ? .text : nil
    }

    private var undoAvailable: Bool { historySource(redo: false) != nil }
    private var redoAvailable: Bool { historySource(redo: true) != nil }
    private func performUndo() { moveHistory(redo: false) }
    private func performRedo() { moveHistory(redo: true) }

    private func moveHistory(redo: Bool) {
        stopBreakMotion()
        finishCellHistory()
        guard let source = historySource(redo: redo), textFlushBox.activeView?.markedTextRange == nil,
              !textFlushBox.submitting else { return }
        if let reveal = insertionReveal { cancelReveal(reveal) }
        styleTarget = nil
        showDocsFormatting = false
        textFlushBox.flush?()
        switch source {
        case .text:
            // Only advance the timeline after the same coordinator has restored its snapshot.
            guard textFlushBox.moveTextHistory?(redo, document.id, externalDocumentUndoNonce) == true else { return }
        case .document:
            let restored: VeritasDocument
            if redo {
                guard let next = docRedoStack.popLast() else { return }
                restored = next
                docUndoStack.append(documentUndoSnapshot())
                if !textFlushBox.redoCosts.isEmpty { textFlushBox.redoCosts.removeLast() }
            } else {
                guard let previous = docUndoStack.popLast() else { return }
                restored = previous
                docRedoStack.append(documentUndoSnapshot())
                if !textFlushBox.undoCosts.isEmpty { textFlushBox.undoCosts.removeLast() }
            }
            let reload = textChanged(in: restored)
            document = restored
            if reload { reloadStructuredText() }
            onSaveDocument(restored)
            ocrIndexer?.syncImagesImmediately(document: restored)
        }
        cellUndoGroup &+= 1
        if redo {
            if let i = docRedoTimeline.lastIndex(of: source) { docRedoTimeline.remove(at: i) }
            docUndoTimeline.append(source)
        } else {
            if let i = docUndoTimeline.lastIndex(of: source) { docUndoTimeline.remove(at: i) }
            docRedoTimeline.append(source)
        }
        boundHistory(redo: !redo)
        persistSessionUndoToCommandBus(for: document.id)
    }

    private func dispatchCommand(_ cmd: TextDocFormatCommand) {
        if styleTarget != nil && showDocsFormatting {
            styleCommand(cmd)
            return
        }
        commandRevision = externalDocumentUndoNonce
        commandOwner = document.id
        pendingTextCommand = cmd
        textCommandNonce &+= 1
        textFlushBox.latestCommand = textCommandNonce
    }

    // MARK: - Docs insertion

    private var canInsert: Bool {
        document.layoutMode == .textDocument && document.id == textDocSessionID && !docViewMode.isReadOnly &&
            directLayout == nil && blockSession == nil && !isTitleFocused && editingTableCell == nil && !tableTransformActive &&
            !isTextDocRangeDragActive && imagePreview == nil && blockJump?.address.noteID != document.id
    }

    private var insertVisible: Bool { canInsert && (insertMenu != nil || slashMenuState != nil) }
    private var currentInsertQuery: String { insertMenu != nil ? insertQuery : (slashMenuState?.query ?? "") }

    private var availableCommands: [TextDocSlashOption] {
        var options = TextDocSlashOption.filtered(query: currentInsertQuery, scan: onScanDocument != nil && DocsInsertPicker.canScan,
                                    excerpt: VeritasEditorClipboard.shared.linkedExcerptPayload != nil,
                                    manage: insertMenu != nil && !document.collectionReferences.isEmpty,
                                    recording: ownsRecording, timedDates: !classicToolbars,
            camera: !classicToolbars && !audioManager.isRecording && UIImagePickerController.isSourceTypeAvailable(.camera),
            directBoards: !classicToolbars, privateBoardsOnly: recordSession != nil)
        if recordSession != nil {
            options.removeAll { $0.kind == .excerpt }
            let query = currentInsertQuery.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if "cover".hasPrefix(query) {
                options.append(TextDocSlashOption(id: "record-cover", kind: .image, title: "Cover",
                    subtitle: "Change the record cover", badge: "photo", section: "Insert & Tools", keywords: "cover"))
            }
        }
        return classicToolbars ? options : options.map(\.modernSourceLabel)
    }

    private var insertOptions: [TextDocSlashOption] { insertNavigation.results(in: availableCommands, query: currentInsertQuery) }

    private var unavailableCommand: String? {
        guard let kind = TextDocSlashOption.filtered(query: currentInsertQuery).first?.kind else { return nil }
        switch kind {
        case .scan: return "Scanning requires a supported camera and an enabled scanner."
        case .excerpt: return "Copy a linked excerpt in Veritas first."
        case .manage: return "Use + in a Doc with an existing Collection placement."
        default: return nil
        }
    }

    @ViewBuilder private func insertPanel(caret: CGRect, pane: CGSize, keyboard: CGRect?) -> some View {
        let all = availableCommands
        let options = insertNavigation.results(in: all, query: currentInsertQuery)
        let compact = insertMenu != nil && !insertExpanded
        let suggestions = !classicToolbars && insertMenu == nil && !currentInsertQuery.isEmpty &&
            !options.isEmpty && !dynamicTypeSize.isAccessibilitySize && insertNavigation.category == nil
        let height: CGFloat = suggestions ? DocsInsertLayout.suggestionHeight(count: options.count) :
            (compact ? 74 : min(390, 124 + CGFloat(max(1, options.count)) * 68))
        let frame = DocsInsertLayout.frame(caret: caret, pane: pane, height: height, compact: compact,
                                           keyboard: keyboard, suggestions: suggestions)
        let categories = all.map(\.category).reduce(into: [String]()) { result, category in
            if !result.contains(category) { result.append(category) }
        }
        DocsInsertPanel(options: options, navigation: $insertNavigation, categories: categories,
                        unavailable: options.isEmpty ? unavailableCommand : nil, slash: insertMenu == nil,
                        availableHeight: frame.height, query: Binding(get: { currentInsertQuery }, set: {
                            insertQuery = $0
                            insertNavigation.queryChanged($0)
                        }), move: moveSlashSelection, accept: confirmSlashSelection, choose: chooseInsert, clear: clearInsertQuery,
                        close: cancelInsert, expanded: Binding(get: { insertExpanded }, set: { expanded in
                            if !expanded || textFlushBox.endBodyEditing?() == true { insertExpanded = expanded }
                        }), suggestions: suggestions)
            .tint(palette.accentBlue)
            .environment(\.colorScheme, palette.isDark ? .dark : .light)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
    }

    private func closeInsert() {
        insertMenu = nil
        insertQuery = ""
        insertExpanded = false
        slashMenuState = nil
        insertNavigation = DocsInsertNavigation()
    }

    private func resetInsert() {
        cellSlashSession = nil
        closeInsert()
        if insertLinkTarget != nil { showAddLinkSheet = false }
        insertLinkTarget = nil
        showingInsertPicker = false
        insertRequest = nil
        if pendingMediaRequest != nil {
            pendingMediaRequest = nil
            fileTicket = nil
            sketchTicket = nil
        }
    }

    private func captureInsertion(_ slash: TextDocSlashState?) throws -> DocsInsertion {
        guard canInsert, insertRequest == nil, presentedInsertionID == nil, pendingMediaRequest == nil, insertLinkTarget == nil,
              fileTicket == nil, sketchTicket == nil, textFlushBox.pendingBody == nil,
              textFlushBox.currentSelection?() != nil else { throw TextBlockError.stale }
        guard textFlushBox.flushForNavigation?() == true else { throw TextBlockError.cannotSave }
        textFlushBox.endEditGroup?()
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              let selection = textFlushBox.currentSelection?() else { throw TextBlockError.stale }
        if projectsPages {
            let visible = DocsPageFlow(snapshot.index, route: route)
            guard visible.allows(selection, in: snapshot.index) else { throw TextBlockError.invalidSelection }
        }
        if let reveal = insertionReveal { cancelReveal(reveal) }
        stopBreakMotion()
        var insertion = DocsInsertion(source: snapshot, selection: selection, slash: slash,
                                      revision: externalDocumentUndoNonce, y: Double(activeCursorY + 24), anchors: collectionOffsets,
                                      originalBody: (document.richBodyPlainText, document.richBodyRTFData),
                                      origin: insertionOrigin, boundary: slash == nil ? textFlushBox.boundary?() : nil)
        insertion.returnKeyboard = textFlushBox.hasCaret?() == true
        insertionObserver?.captured(insertion, secondary: isSplitSecondary, undoDepth: docUndoTimeline.count)
        return insertion
    }

    private var insertionOrigin: DocsInsertionOrigin {
        DocsInsertionOrigin(mount: textFlushBox.mount, route: route, edit: textFlushBox.navigationEdit?() ?? 0,
                            secondary: isSplitSecondary)
    }

    private func validateInsertion(_ insertion: DocsInsertion) throws {
        if let boundary = insertion.boundary, boundary != textFlushBox.boundary?() { throw TextBlockError.stale }
        guard canInsert, insertion.origin == insertionOrigin, insertion.source.noteID == document.id,
              let live = textFlushBox.snapshot?(),
              let selection = textFlushBox.currentSelection?() else { throw TextBlockError.stale }
        try insertion.checkBody(document)
        try insertion.check(live: live, selection: selection, revision: externalDocumentUndoNonce,
                            anchors: collectionOffsets, reading: docViewMode.isReadOnly)
    }

    private func restoreCancelledSlash(_ insertion: DocsInsertion) {
        guard let body = textFlushBox.activeView, body.window != nil,
              (try? validateInsertion(insertion)) != nil else { return }
        guard insertion.returnKeyboard || insertion.reservedBlock != nil else { return }
        if resumeBody(body, at: insertion.selection) { slashMenuState = insertion.slash }
    }

    private func hasResponder(_ view: UIView) -> Bool {
        view.isFirstResponder || view.subviews.contains(where: hasResponder)
    }

    private func canResumeBody(_ body: UITextView) -> Bool {
        guard ownsActivePane, textFlushBox.activeView === body, let window = body.window,
              body.isEditable, body.markedTextRange == nil, !docViewMode.isReadOnly,
              document.id == textDocSessionID, !isTitleFocused, editingTableCell == nil else { return false }
        return body.isFirstResponder || !hasResponder(window)
    }

    private func resumeBody(_ body: UITextView, at selection: NSRange) -> Bool {
        guard canResumeBody(body), selection.location != NSNotFound,
              NSMaxRange(selection) <= body.textStorage.length,
              body.isFirstResponder || body.becomeFirstResponder() else { return false }
        body.selectedRange = selection
        return true
    }

    private func openBlockCommands(id: UUID, blank: Bool) {
        guard canInsert, let body = textFlushBox.activeView, let snapshot = textFlushBox.snapshot?(),
              let location = snapshot.index.location(of: id), location == snapshot.offset else { return }
        let line = snapshot.index.range(snapshot.caret)
        var length = line.length
        let text = snapshot.rich.string as NSString
        while length > 0 && [10, 13, 0x2029].contains(Int(text.character(at: location + length - 1))) {
            length -= 1
        }
        guard !blank || length == 0 else { return }
        body.selectedRange = NSRange(location: location, length: length)
        openInsert(expanded: true, reservedBlock: blank ? id : nil, selectedBlock: blank ? nil : id)
    }

    private func cancelInsert() {
        if insertMenu == nil, let slash = slashMenuState {
            textFlushBox.literalSlash = (document.id, externalDocumentUndoNonce, route, slash.slashLocation)
        }
        let original = insertMenu
        closeInsert()
        guard let original, original.returnKeyboard || original.reservedBlock != nil, let body = textFlushBox.activeView,
              (try? validateInsertion(original)) != nil, body.window != nil else { return }
        _ = resumeBody(body, at: original.selection)
    }

    private func liveTextBody(for target: DocsInsertion) -> UITextView? {
        guard !classicToolbars, !audioManager.isRecording, canInsert, target.boundary == nil,
              target.selection.length == 0, let body = textFlushBox.activeView, canResumeBody(body),
              body.canPerformAction(#selector(UIResponder.captureTextFromCamera(_:)), withSender: nil)
        else { return nil }
        return body
    }

    private func choosePlus(_ target: DocsInsertion, _ selection: DocsPlusButton.Selection) {
        guard ownsActivePane, !insertVisible, insertRequest == nil, presentedInsertionID == nil,
              pendingMediaRequest == nil, insertLinkTarget == nil, styleTarget == nil,
              fileTicket == nil, sketchTicket == nil, textFlushBox.pendingBody == nil,
              (try? validateInsertion(target)) != nil else {
            showToast("Selection changed. Open Insert again.")
            return
        }
        switch selection {
        case .liveText:
            // UIKit owns composition and commits to the existing body through UITextInput.
            guard let body = liveTextBody(for: target), resumeBody(body, at: target.selection),
                  (try? validateInsertion(target)) != nil, liveTextBody(for: target) === body else {
                showToast("Place the cursor in editable text and try again.")
                return
            }
            body.captureTextFromCamera(nil)
        case .browse(let expanded):
            openInsert(expanded: expanded, captured: target)
        case .separator(let rule):
            do { try performInline(.separator(rule), insertion: target) }
            catch { showToast(error.localizedDescription) }
        case .command(let option):
            guard let current = availableCommands.first(where: { $0.id == option.id }) else {
                showToast("This command is no longer available.")
                return
            }
            runInsert(current, captured: target)
        }
    }

    private func openInsert(expanded: Bool = false, reservedBlock: UUID? = nil, selectedBlock: UUID? = nil,
                            captured: DocsInsertion? = nil) {
        if insertVisible { cancelInsert(); return }
        styleTarget = nil
        do {
            var insertion = try captured ?? captureInsertion(nil)
            insertion.reservedBlock = reservedBlock
            insertion.selectedBlock = selectedBlock
            if let body = textFlushBox.activeView, let selection = body.selectedTextRange {
                let rect = body.caretRect(for: selection.start)
                menuCaret = rect.isNull || rect.isInfinite ? .zero : rect
            } else { menuCaret = .zero }
            // End body editing before mounting the search field so its responder
            // change cannot publish back into an in-progress SwiftUI update.
            if expanded && textFlushBox.endBodyEditing?() != true { throw TextBlockError.stale }
            onOrganizeBlocks()
            insertExpanded = expanded
            insertMenu = insertion
        } catch { showToast("Finish editing the body before inserting") }
    }

    private func clearInsertQuery() {
        if insertMenu != nil {
            insertQuery = ""
            insertNavigation.queryChanged("")
            return
        }
        guard let slash = slashMenuState, slash.matchLength > 1 else { return }
        do {
            let insertion = try captureInsertion(slash)
            try validateInsertion(insertion)
            try textFlushBox.performInsert?(.insertText("/"), slash)
        } catch { closeInsert(); showToast(error.localizedDescription) }
    }

    private func moveSlashSelection(delta: Int) {
        guard insertVisible else { return }
        if insertMenu != nil && !insertExpanded {
            guard textFlushBox.endBodyEditing?() == true else { return }
            insertExpanded = true
        }
        let options = insertOptions
        let next = TextDocSlashOption.moved(insertNavigation.highlight, by: delta, count: options.count)
        insertNavigation.highlight = next
        if options.indices.contains(next) { insertNavigation.scrollID = options[next].id }
    }

    private func confirmSlashSelection() {
        guard insertVisible else { return }
        if insertMenu != nil && !insertExpanded {
            if textFlushBox.endBodyEditing?() == true { insertExpanded = true }
            return
        }
        let options = insertOptions
        guard options.indices.contains(insertNavigation.highlight) else { cancelInsert(); return }
        chooseInsert(options[insertNavigation.highlight])
    }

    private func performInline(_ command: TextDocFormatCommand, insertion: DocsInsertion) throws {
        guard let perform = textFlushBox.performInsert else { throw TextBlockError.stale }
        try perform(command, insertion.slash)
    }

    private func chooseInsert(_ option: TextDocSlashOption) {
        guard insertVisible, insertOptions.contains(where: { $0.id == option.id }) else { return }
        runInsert(option)
    }

    private func runInsert(_ option: TextDocSlashOption, typedBlock: DocsTypedBlock? = nil,
                           captured: DocsInsertion? = nil) {
        if recordSession != nil, recordDepth >= CollectionRecordBody.maximumDepth,
           [.collection, .gallery, .kanban].contains(option.kind) {
            showToast("This page has reached the Collection nesting limit.")
            return
        }
        if recordSession != nil, option.kind == .excerpt {
            showToast("This action needs a Library Doc.")
            return
        }
        var retry: DocsInsertion?
        do {
            var insertion = try captured ?? insertMenu ?? captureInsertion(slashMenuState)
            insertion.typedBlock = typedBlock
            try validateInsertion(insertion)
            // Document-level actions do not consume a pending writing position.
            if [.widePage, .audio].contains(option.kind) { insertion.boundary = nil }
            retry = insertion
            insertionObserver?.validated(insertion.id, choice: option.id, results: insertOptions.map(\.id))
            if let session = recordSession, option.id == "record-cover" {
                let slash = insertion.slash
                session.finishCover = { [weak box = textFlushBox] in
                    guard let slash else { return }
                    guard let perform = box?.performInsert else { throw TextBlockError.stale }
                    try perform(.insertText(""), slash)
                }
                closeInsert()
                chooseRecordCover?()
                return
            }
            let route = option.editorRoute(modern: !classicToolbars)
            closeInsert()
            onOrganizeBlocks()
            switch route {
            case .format(let command):
                let useDay = !classicToolbars && option.kind == .today
                try performInline(useDay ? DocsDayLink.command(Date()) : command, insertion: insertion)
            case .focus:
                if insertion.slash != nil { try performInline(.insertText(""), insertion: insertion) }
                focusRequested.toggle()
            case .link:
                insertLinkTarget = insertion
                openAddLinkPrompt(clearPrefillForSlash: insertion.slash != nil)
            case .manage:
                presentCollection(.manage(nil))
            case .widePage, .picker, .insert:
                let (clean, target) = try insertion.prepared(document)
                if insertion.reservedBlock == nil {
                    insertion.reservedBlock = insertion.blankBelowTable(in: clean, target: target)
                }
                if [.group, .card].contains(option.kind), insertion.selection.length > 0,
                   DocsStyleScope.wholeRows(insertion.selection, target.rich.string as NSString),
                   target.index.index(at: NSMaxRange(insertion.selection) - 1) == target.caret {
                    insertion.selectedBlock = target.index.blocks[target.caret].id
                }
                let inline = !classicToolbars && [.page, .card, .toggle].contains(option.kind)
                let directCollection = !classicToolbars && [.collection, .gallery, .kanban].contains(option.kind)
                if inline && textFlushBox.endBodyEditing?() != true { throw TextBlockError.stale }
                let request = DocsInsertRequest(insertion: insertion, option: option, target: target, inlineTitle: inline,
                                                blockID: insertion.boundary?.reserved.id ?? capturedActiveBlockID(),
                                                routePath: self.route.path)
                insertionObserver?.prepared(request)
                insertRequest = request
                if case .widePage = route {
                    try finishInsertion(.widePage, request: request)
                    showToast(document.textPageStyle?.wide == true ? "Wide Page On" : "Standard Page Width")
                } else if case .insert(let result) = route {
                    if case .audio = result, let session = recordSession, !session.hasCapture,
                       AVAudioApplication.shared.recordPermission != .granted {
                        let token = session.beginCaptureRequest()
                        AVAudioApplication.requestRecordPermission { allowed in
                            Task { @MainActor in
                                guard insertRequest?.id == request.id else { return }
                                do {
                                    guard session.takeCaptureRequest(token), allowed, recordDestination == nil,
                                          session.initial.id == document.id, ownsActivePane else { throw TextBlockError.stale }
                                    try finishInsertion(.audio, request: request)
                                } catch {
                                    resetInsert()
                                    if request.insertion.slash != nil { restoreCancelledSlash(request.insertion) }
                                    showToast(allowed ? error.localizedDescription : "Allow microphone access in Settings to record.")
                                }
                            }
                        }
                        return
                    }
                    try finishInsertion(result, request: request)
                    if let size = option.dimensions {
                        showToast("Inserted \(size.rows)×\(size.columns) table (follows text)")
                    }
                } else if directCollection {
                    startDirectCollection(request, layout: option.layout ?? .table)
                } else {
                    presentedInsertionID = request.id
                    showingInsertPicker = !request.inlineTitle
                }
            }
        } catch {
            resetInsert()
            if let retry, retry.slash != nil || retry.typedBlock != nil { restoreCancelledSlash(retry) }
            showToast(error.localizedDescription)
        }
    }

    @MainActor
    private func startDirectCollection(_ request: DocsInsertRequest, layout: CollectionSavedView.Layout) {
        let owner = request.target.noteID
        let placed = Set(document.collectionReferences.map(\.id))
        AppLogManager.shared.log(.info, category: "TEXTDOC",
                                 "Direct collection requested. Editor value bytes \(MemoryLayout<TextDocumentEditorView>.size)")
        let storeRef = store
        Task { @MainActor in
            // Resigning can synchronously lay out the whole editor through
            // TextInputUI. Unwind the SwiftUI tap and preparation frames first.
            // An abandoned request must never dismiss a newer responder.
            guard insertRequest?.id == request.id, request.routePath == route.path,
                  owner == document.id, ownsActivePane,
                  presentedInsertionID == nil, !showingInsertPicker,
                  (try? validateInsertion(request.insertion)) != nil,
                  textFlushBox.endBodyEditing?() == true else {
                if insertRequest?.id == request.id {
                    insertRequest = nil
                    showToast("Selection changed. Insert the Collection again.")
                }
                return
            }
            AppLogManager.shared.log(.info, category: "TEXTDOC", "Direct collection ended body editing")
            let inspection = DocsCollectionPlacement.inspectPending(in: storeRef, note: owner, placed: placed)
            guard insertRequest?.id == request.id, request.routePath == route.path,
                  presentedInsertionID == nil, !showingInsertPicker else { return }
            if !inspection.pending.isEmpty || inspection.damagedCount > 0 || inspection.loadFailed {
                presentedInsertionID = request.id
                showingInsertPicker = true
                return
            }
            do {
                _ = try await DocsCollectionPlacement.createDirect(
                    note: owner,
                    layout: layout,
                    in: storeRef,
                    check: {
                        guard ownsActivePane, insertRequest?.id == request.id, request.routePath == route.path,
                              presentedInsertionID == nil, !showingInsertPicker else {
                            throw TextBlockError.stale
                        }
                        try validateInsertion(request.insertion)
                    },
                    commit: { receipt in
                        try finishInsertion(.collection(receipt), request: request)
                        AppLogManager.shared.log(.info, category: "TEXTDOC", "Direct collection published")
                    }
                )
            } catch {
                guard insertRequest?.id == request.id else { return }
                guard ownsActivePane, owner == document.id, request.routePath == route.path else {
                    // Let Manage Collections offer recovery when the owner returns.
                    insertRequest = nil
                    return
                }
                let after = DocsCollectionPlacement.inspectPending(
                    in: storeRef, note: owner,
                    placed: Set(document.collectionReferences.map(\.id))
                )
                if !after.pending.isEmpty || after.damagedCount > 0 || after.loadFailed {
                    // Collection may already exist on disk; route to recovery so Retry never duplicates it.
                    presentedInsertionID = request.id
                    showingInsertPicker = true
                } else {
                    insertRequest = nil
                    restoreCancelledSlash(request.insertion)
                }
                showToast(collectionErrorMessage(error))
            }
        }
    }

    private func persistInsertion(_ updated: VeritasDocument) throws {
        if let session = recordSession {
            // The enclosing record owns durability, cancellation and revision checks.
            guard updated.id == session.initial.id else { throw TextBlockError.cannotSave }
            return
        }
        do { try store.saveDocument(updated) }
        catch {
            // The throwing writer cancels any queued save for the previous body.
            store.scheduleSaveDocument(document)
            throw TextBlockError.cannotSave
        }
    }

    private func finishInsertion(_ result: DocsInsertResult, request: DocsInsertRequest) throws {
        guard insertRequest?.id == request.id, request.routePath == route.path, !textFlushBox.submitting,
              presentedInsertionID == nil || (presentedInsertionID == request.id && (showingInsertPicker || request.inlineTitle))
        else { throw TextBlockError.stale }
        textFlushBox.submitting = true
        defer { textFlushBox.submitting = false }
        let insertion = request.insertion
        try validateInsertion(insertion)
        // 8P.1 / P03 / R02: Keep /file and /sketch pending through the secondary picker.
        // Never delete the slash query or write to disk until the user actually commits.
        if case .attachFile = result {
            pendingMediaRequest = request
            insertRequest = nil
            try presentFile(request.id)
            return
        }
        if case .sketch = result {
            pendingMediaRequest = request
            insertRequest = nil
            sketchTicket = mediaTicket(request.id)
            return
        }
        if case .calculator = result, !classicToolbars {
            calculatorInsertion = insertion.changesBody ? insertion : nil
            showCalculator = true
            insertRequest = nil
            return
        }
        if case .date(let date, let includeTime) = result {
            let command: TextDocFormatCommand = classicToolbars
                ? .insertText(date.formatted(date: .abbreviated, time: .omitted)) : DocsDayLink.command(date, includeTime: includeTime)
            try performInline(command, insertion: insertion)
            insertRequest = nil
            showingInsertPicker = false
            return
        }
        let (base, target) = try insertion.prepared(document)
        var updated = base
        let caret = target.offset
        var focus: UUID?
        var placedID: UUID?
        var stoppedTrack: VeritasAudioTrack?
        func addSource(_ source: VeritasDocument) throws {
            let inserted = try TextBlockRTF.insert(source, at: target, into: updated, dark: isPaperDark,
                                                   width: max(220, effectiveColumnWidth - 4),
                                                   replacingBlank: insertion.reservedBlock ?? insertion.boundary?.reserved.id)
            updated = inserted.note
            focus = inserted.first
        }
        func addCard(_ content: TextBlockContent) throws {
            var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: DocsWritingBoundary.anchorText(content))
            source.textBlocks = [TextBlock(content: content)]
            if content == .pageBreak {
                let row = target.index.blocks[target.caret]
                let atStart = target.index.starts[target.caret] == caret
                let reusable = atStart && insertion.reservedBlock == nil && insertion.boundary == nil && row.kind == .paragraph &&
                    row.content == nil && row.task == nil
                let split = !atStart && caret < target.rich.length &&
                    ![10, 13, 0x2029].contains(Int((target.rich.string as NSString).character(at: caret)))
                if !reusable && !split {
                    source.richBodyPlainText = "\n"
                    source.textBlocks?.append(TextBlock())
                }
            }
            try addSource(source)
        }
        switch result {
        case .source(let source):
            if let selected = insertion.selectedBlock,
               insertion.stayInParent || [.group, .card].contains(request.option.kind) {
                guard selected == target.index.blocks[target.caret].id else { throw TextBlockError.stale }
                let kind: TextBlock.Kind = request.option.kind == .group ? .section : .page
                let plan = try TextBlockPlan(target.index, first: selected, action: .wrap(kind, source.richBodyPlainText))
                updated = try TextBlockRTF.applying(plan, rich: target.rich, to: updated,
                                                     foreground: isPaperDark ? .white : .black)
                focus = plan.destinationID
                if request.option.kind == .card, let i = updated.textBlocks?.firstIndex(where: { $0.id == plan.destinationID }) {
                    updated.textBlocks?[i].card = TextPageCard()
                }
            } else {
                try addSource(source)
            }
        case .content(let content): try addCard(content)
        case .styledCode(let content, let langID, let themeID):
            let title: String
            if case .code(let lang, _) = content {
                let resolved = DocsCodeLanguage.resolved(id: langID, fallback: lang)
                title = resolved.id == "plain" ? "Code" : "\(resolved.displayName) code"
            } else {
                title = content.title
            }
            var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: title)
            var block = TextBlock(content: content)
            block.codeLanguageID = langID
            block.codeThemeID = themeID
            source.textBlocks = [block]
            try addSource(source)
        case .board(let id, let title):
            if let title {
                // R4: Stage a private Doc-owned whiteboard inside Assets/ and attach both
                // manifest entry and placement block in the single parent Doc save below.
                // Never writes a standalone Library note or calls `publishBoard`.
                let entry = try DocsPrivateBoardStore.stageNew(title: title, store: store)
                try addCard(.whiteboard(entry.id))
                updated.docsPrivateBoards = (updated.docsPrivateBoards ?? []) + [entry]
            } else if let id, recordSession == nil, !store.isRecordDraft,
                      let board = try? store.loadDocument(id: id), board.id == id,
                      board.deletedAt == nil, board.layoutMode == .whiteboard,
                      board.isPrivateDocBoard != true {
                try addCard(.whiteboard(id))
            } else { throw TextBlockError.stale }
        case .task(let draft, let remove):
            updated = try draft.applying(to: updated, snapshot: target, remove: remove)
            focus = target.index.blocks[target.caret].id
        default:
            if insertion.changesBody { updated = try TextBlockRTF.saving(target.rich, into: updated) }
            switch result {
            case .widePage:
                var style = DocsPageDraft(updated).style
                style.wide.toggle()
                updated.textPageStyle = style
            case .designation: updated.isContentTemplate = updated.isContentTemplate == true ? nil : true
            case .collection(let ticket):
                var links = updated.collectionReferences
                guard ticket.noteID == updated.id, !links.contains(where: { $0.id == ticket.id }),
                      [.collection, .gallery, .kanban].contains(request.option.kind) else { throw CollectionPlacementError.stale }
                links.append(ticket.reference(at: caret))
                try updated.setCollectionReferences(links)
                placedID = ticket.id
            case .table(let template):
                let object = newTextTable(atY: insertion.y, rows: template.rows, columns: template.columns,
                                          anchor: caret, cells: template.cells)
                updated.tables.append(object)
                placedID = object.id
            case .images, .preparedPhotos:
                let count: Int
                switch result {
                case .images(let images): count = images.count
                case .preparedPhotos(let batch): count = batch.count
                default: throw TextBlockError.stale
                }
                guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
                for index in 0..<count {
                    let asset: DocsPreparedPhoto
                    switch result {
                    case .images(let images):
                        guard let photo = DocsPreparedPhoto(images[index], mapped: false) else { throw CocoaError(.fileReadCorruptFile) }
                        asset = photo
                    case .preparedPhotos(let batch): asset = batch[index]
                    default: throw TextBlockError.stale
                    }
                    let filename = try DocsPrivateBoardStore.importVerifiedAssetData(asset.data, fileExtension: asset.fileExtension, store: store)
                    let width = min(280, Double(effectiveColumnWidth))
                    let height = min(360, width * Double(asset.size.height / max(1, asset.size.width)))
                    updated.images.append(.init(assetFilename: filename,
                                                rect: RectD(x: 0, y: insertion.y, width: width, height: height),
                                                pageIndex: 0, textWrapMode: .wrapSquare, placement: .anchored, anchorCharIndex: caret))
                }
                placedID = updated.images[updated.images.count - count].id
                if !classicToolbars, request.option.kind == .image, count > 1 {
                    let start = updated.images.count - count
                    DocsPhotoRows.pairBatch(&updated.images, startingAt: start)
                }
            case .excerpt:
                try appendExcerpt(to: &updated, caret: caret)
                if updated.images.count > base.images.count { placedID = updated.images.last?.id }
            case .audio, .calculator: break
            default: throw TextBlockError.stale
            }
        }

        let stayInParent = insertion.stayInParent || (request.inlineTitle && [.page, .card].contains(request.option.kind))
        if stayInParent, let page = focus {
            let body = try DocsInsertionBody(updated, focus: page, caret: 0, dark: isPaperDark,
                                             width: max(220, effectiveColumnWidth - 4))
            focus = try body.continuation(after: page, in: &updated, foreground: isPaperDark ? .white : .black)
        }
        updated.modifiedAt = Date()
        let prepared: DocsInsertionBody?
        if focus != nil || insertion.changesBody {
            prepared = try DocsInsertionBody(updated, focus: focus, caret: caret, dark: isPaperDark,
                                             width: max(220, effectiveColumnWidth - 4))
        } else {
            prepared = nil
        }
        try validateInsertion(insertion)
        if case .audio = result, let session = recordSession {
            if session.hasCapture {
                let track = try session.stopCapture()
                stoppedTrack = track
                updated.audioTracks.append(track)
            } else {
                try session.startCapture()
                if insertion.slash == nil { insertRequest = nil; return }
            }
        } else if case .audio = result, audioManager.isRecording {
            guard ownsRecording, let track = audioManager.stopRecording() else { throw TextBlockError.cannotSave }
            stoppedTrack = track
            updated.audioTracks.append(track)
        } else if case .audio = result {
            audioManager.startRecording(in: assetDirectory)
            guard audioManager.isRecording else {
                showToast("Recording could not start")
                insertRequest = nil
                return
            }
            if insertion.slash == nil { insertRequest = nil; return }
        }
        if case .calculator = result, insertion.slash == nil {
            showCalculator = true
            insertRequest = nil
            return
        }
        var landing: UUID?
        if case .content(.pageBreak) = result {
            guard let focus, let blocks = updated.textBlocks,
                  let destination = DocsPageBreakLayout.landing(focus, in: blocks) else { throw TextBlockError.stale }
            landing = destination
        }
        insertionObserver?.candidate(updated, focus: focus)
        // The debounced writer cannot report disk failures. Make this explicit
        // user action durable before consuming its request or recording history.
        do {
            try persistInsertion(updated)
            insertionObserver?.persisted(updated, operation: insertion.id)
        } catch {
            if let stoppedTrack {
                // Stopping the recorder is irreversible. Keep the track accessible
                // even when the Doc cannot be written, without consuming the query.
                document.audioTracks.append(stoppedTrack)
                document.modifiedAt = Date()
                onSaveDocument(document)
                insertRequest = nil
                showToast("Recording kept in this Doc. Free space and save before closing.")
                return
            }
            if case .audio = result {
                insertRequest = nil
                showToast("Recording started. The command could not be saved.")
                return
            }
            throw TextBlockError.cannotSave
        }
        if case .calculator = result { showCalculator = true }
        request.titleFocus.releaseField()
        insertRequest = nil
        showingInsertPicker = false
        if let focus {
            pageAdvance = stayInParent ? focus : landing
            if landing != nil {
                stopBreakMotion()
                if !reduceSelectionMotion {
                    openingGap = 0
                    enteringBreak = focus
                }
            }
            var keepRouteClosed = stayInParent
            if request.inlineTitle, !stayInParent, let blocks = updated.textBlocks, let i = blocks.firstIndex(where: { $0.id == focus }) {
                let index = TextBlockIndex(prepared?.rich.string ?? updated.richBodyPlainText, saved: blocks)
                // Toggles stay inline in the parent and focus their first child line.
                if blocks[i].kind == .section {
                    keepRouteClosed = true
                    if i + 1 < index.end(of: i), blocks[i + 1].kind == .paragraph {
                        pageAdvance = blocks[i + 1].id
                    }
                }
            }
            commitStructuredEdit(updated, focus: focus, prepared: prepared, operation: insertion.id,
                                 revealFocus: !keepRouteClosed)
        } else {
            publishInsertion(updated, operation: insertion.id, prepared: prepared, caret: caret, placedID: placedID)
            if [.image, .file, .scan, .excerpt].contains(request.option.kind) {
                ocrIndexer?.syncImagesImmediately(document: updated)
            }
        }
        insertionObserver?.published(document, revision: externalDocumentUndoNonce, undoDepth: docUndoTimeline.count)
    }

    private func publishInsertion(_ updated: VeritasDocument, operation: UUID, prepared: DocsInsertionBody?,
                                  caret: Int, placedID: UUID?) {
        pushDocUndo(alreadyFlushed: true)
        document = updated
        if let prepared { reloadStructuredText(at: caret, prepared: prepared, operation: operation) }
        if let placedID {
            insertionReveal = DocsInsertionReveal(operation: operation, owner: updated.id,
                revision: externalDocumentUndoNonce, origin: insertionOrigin, target: placedID, jump: nil)
        }
        onSaveDocument(updated)
    }

    private func makeTextExcerptPayload(snippet: String) -> VeritasEditorClipboard.LinkedExcerptPayload {
        let cleaned = PDFAndExportManager.cleanExtractedExcerptText(snippet)
        let pageH = max(792.0, Double(measuredTextHeight))
        let ratioY = max(0.0, min(0.92, Double(activeCursorY) / pageH))
        let src = VeritasDeepLinkSource(
            sourceNoteID: document.id,
            sourceNoteTitle: document.title,
            sourcePageID: document.pages.first?.id,
            sourcePageIndex: 0,
            normalizedRect: RectD(x: 0.05, y: ratioY, width: 0.90, height: 0.12),
            sourceCanvasRect: RectD(x: 24, y: Double(activeCursorY), width: Double(effectiveColumnWidth - 48), height: 80),
            excerptPreviewText: String(cleaned.prefix(100))
        )
        return VeritasEditorClipboard.LinkedExcerptPayload(
            kind: .extractedText,
            source: src,
            text: cleaned,
            imageAssetFilename: nil,
            imageData: nil,
            preferredSize: Vec2(320, 120)
        )
    }

    private func makeImageExcerptPayload(_ imgObj: VeritasImageObject) -> VeritasEditorClipboard.LinkedExcerptPayload {
        let url = PDFAndExportManager.resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
        let bytes = try? Data(contentsOf: url)
        let normY = max(0.0, min(0.95, imgObj.rect.y / max(792.0, Double(measuredTextHeight))))
        let src = VeritasDeepLinkSource(
            sourceNoteID: document.id,
            sourceNoteTitle: document.title,
            sourcePageID: document.pages.first?.id,
            sourcePageIndex: 0,
            normalizedRect: RectD(x: 0.05, y: normY, width: 0.90, height: 0.18),
            sourceCanvasRect: imgObj.rect,
            excerptPreviewText: "Image Excerpt"
        )
        return VeritasEditorClipboard.LinkedExcerptPayload(
            kind: .image,
            source: src,
            text: nil,
            imageAssetFilename: imgObj.assetFilename,
            imageData: bytes,
            preferredSize: Vec2(imgObj.rect.width, imgObj.rect.height)
        )
    }

    private func appendExcerpt(to updated: inout VeritasDocument, caret: Int) throws {
        guard let payload = VeritasEditorClipboard.shared.linkedExcerptPayload else { throw TextBlockError.stale }
        if payload.kind == .extractedText, let text = payload.text, !text.isEmpty {
            let box = NoteTextBox(
                rect: RectD(x: 24, y: Double(activeCursorY + 12), width: Double(effectiveColumnWidth - 48), height: 96),
                text: text,
                fontSize: 13.5,
                color: isPaperDark ? .white : .black,
                pageIndex: 0,
                cornerRadius: 8,
                deepLinkSource: payload.source
            )
            updated.textBoxes.append(box)
        } else if let imgBytes = payload.imageData ?? payload.imageAssetFilename.flatMap({
            let u = PDFAndExportManager.resolveAssetURL(filename: $0, assetDirectory: assetDirectory)
            return try? Data(contentsOf: u)
        }) {
            let ext = (payload.imageAssetFilename as NSString?)?.pathExtension ?? "jpg"
            let saved = try DocsPrivateBoardStore.importVerifiedAssetData(imgBytes, fileExtension: ext.isEmpty ? "jpg" : ext, store: store)
            let w = max(140.0, min(Double(effectiveColumnWidth - 48), payload.preferredSize.x))
            let aspect = payload.preferredSize.y / max(payload.preferredSize.x, 1.0)
            let h = max(60.0, min(360.0, w * aspect))
            let imgObj = VeritasImageObject(
                assetFilename: saved,
                rect: RectD(x: 0, y: max(24.0, Double(activeCursorY + 16)), width: w, height: h),
                pageIndex: 0,
                textWrapMode: .breakText,
                placement: .anchored,
                anchorCharIndex: caret,
                deepLinkSource: payload.source
            )
            updated.images.append(imgObj)
        } else { throw CocoaError(.fileReadNoSuchFile) }
    }

    private func openAddLinkPrompt(clearPrefillForSlash: Bool = false) {
        linkClearSelectionForSlash = clearPrefillForSlash
        linkTitleInput = clearPrefillForSlash ? "" : selectedTextForLink
        linkEditingExisting = !clearPrefillForSlash && activeStyleSnapshot.isLink
        linkURLInput = linkEditingExisting ? (activeStyleSnapshot.activeLinkURLString ?? "") : ""
        showAddLinkSheet = true
    }

    private func applyLinkCommand(_ command: TextDocFormatCommand) {
        guard !docViewMode.isReadOnly else { return }
        guard let target = insertLinkTarget else { dispatchCommand(command); return }
        do {
            try validateInsertion(target)
            try textFlushBox.performInsert?(command, target.slash)
            insertLinkTarget = nil
        } catch { showToast(error.localizedDescription) }
    }

    private func commitInsertedLink() {
        var raw = linkURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if !raw.contains("://") {
            raw = "https://\(raw)"
        }
        let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw
        guard let url = URL(string: raw) ?? URL(string: encoded) else {
            showToast("Enter a valid web address")
            return
        }
        let label = linkTitleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        applyLinkCommand(.insertLink(text: label.isEmpty ? raw : label, url: url))
        linkClearSelectionForSlash = false
    }

    private var customTableButton: some View {
        Button {
            runTableCommand(custom: true)
        } label: {
            Label("Custom Table…", systemImage: "tablecells.badge.ellipsis")
        }
    }

    private func runTableCommand(custom: Bool = false) {
        let query = custom ? "customTable" : "3x3"
        guard let option = TextDocSlashOption.filtered(query: query).first else { return }
        runInsert(option)
    }

    private func newTextTable(atY targetY: Double, rows: Int, columns: Int, anchor: Int,
                              cells: [VeritasTableCell]?) -> VeritasTableObject {
        let w = classicToolbars ? min(440.0, Double(effectiveColumnWidth)) : Double(effectiveColumnWidth)
        return VeritasTableObject(
            rect: RectD(x: 0, y: max(20, targetY), width: w,
                        height: DocsGridLayout.insertionHeight(rows: rows, classic: classicToolbars)),
            rows: rows,
            columns: columns,
            cells: cells,
            pageIndex: 0,
            textWrapMode: .breakText,
            placement: .anchored,
            anchorCharIndex: anchor
        )
    }

    private func activateTable(_ tbl: VeritasTableObject) {
        selectedTableID = tbl.id
        selectedImageID = nil
        setGridMode(.normal)
        selectedTableRange = VeritasTableCellRange(tableID: tbl.id, anchorRow: 0, anchorCol: 0)
        editingTableCell = tbl.cell(row: 0, col: 0).isFormula == true ? nil : VeritasTableCellSelection(tableID: tbl.id, row: 0, col: 0)
    }

    private func cellSlashEntries(for session: DocsCellSlashSession, in table: VeritasTableObject) -> [DocsCellSlashEntry] {
        let cell = table.cell(row: session.row, col: session.col)
        let reason: String?
        if cell.docsPageID != nil { reason = "Already a page" }
        else if cell.isFormula == true || cell.spreadsheetFormula != nil { reason = "Clear formula first" }
        else { reason = nil }
        return DocsCellSlashState.filteredEntries(
            query: session.state.query,
            row: session.row,
            col: session.col,
            rows: table.rows,
            columns: table.columns,
            canCreatePage: !table.isLocked && reason == nil,
            pageDisabledReason: reason
        )
    }

    private func applyCellPageSlash(session: DocsCellSlashSession) {
        guard cellSlashSession == session else { return }
        cellSlashSession = nil
        guard !classicToolbars, !docViewMode.isReadOnly,
              editingTableCell == VeritasTableCellSelection(tableID: session.tableID, row: session.row, col: session.col),
              document.id == session.documentID,
              externalDocumentUndoNonce == session.revision,
              let liveTable = document.tables.first(where: { $0.id == session.tableID }),
              session.acceptsPage(in: liveTable) else { return }
        var cleaned = liveTable.cell(row: session.row, col: session.col)
        cleaned.text = DocsCellSlashState.strippedText(cleaned.text, state: session.state)
            .trimmingCharacters(in: .whitespaces)
        // Strip the live slash token cleanly inside the private copy (leaving the
        // original table untouched if page conversion throws or fails validation).
        requestCellPage(liveTable, cell: cleaned)
    }

    private func applyCellSlash(_ command: DocsCellSlashCommand, session: DocsCellSlashSession) {
        guard cellSlashSession == session else { return }
        cellSlashSession = nil
        guard !classicToolbars, !docViewMode.isReadOnly,
              editingTableCell == VeritasTableCellSelection(tableID: session.tableID, row: session.row, col: session.col),
              document.id == session.documentID,
              externalDocumentUndoNonce == session.revision,
              let liveTable = document.tables.first(where: { $0.id == session.tableID }),
              session.accepts(command, in: liveTable) else { return }
        if command == .insertFormula {
            formulaDraft = session.formulaDraft(in: liveTable)
            return
        }
        var nextSelection: VeritasTableCellSelection?
        modifyTable(id: session.tableID) { table in
            var cleaned = table.cell(row: session.row, col: session.col)
            cleaned.text = DocsCellSlashState.strippedText(cleaned.text, state: session.state)
            table.updateCell(cleaned)
            nextSelection = DocsCellSlashState.apply(command, to: &table, row: session.row, col: session.col)
        }
        editingTableCell = nil
        if let nextSelection {
            selectedTableRange = VeritasTableCellRange(tableID: nextSelection.tableID, anchorRow: nextSelection.row, anchorCol: nextSelection.col)
        }
    }

    private func modifyTable(id: UUID, _ mutate: (inout VeritasTableObject) -> Void) {
        guard let idx = document.tables.firstIndex(where: { $0.id == id && !$0.isLocked }) else { return }
        textFlushBox.flush?()
        var updated = document.tables[idx]
        mutate(&updated)
        guard updated != document.tables[idx] else { return }
        pushDocUndo(alreadyFlushed: true)
        document.tables[idx] = updated
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func setImageWrapMode(id: UUID, mode: TextFlowWrapMode) {
        guard let idx = document.images.firstIndex(where: { $0.id == id }) else { return }
        guard document.images[idx].textWrapMode != mode else { return }
        pushDocUndo()
        document.images[idx].textWrapMode = mode
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    /// Switches an image between floating (free) and text-anchored (follows text) placement.
    // MARK: - Modern Docs Media, Attachments & Rich Link Cards (8M.4)

    private func capturedActiveBlockID() -> UUID? {
        guard let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id,
              snapshot.index.blocks.indices.contains(snapshot.caret) else { return nil }
        return snapshot.index.blocks[snapshot.caret].id
    }

    private var activeMediaBlockContext: (index: TextBlockIndex, flow: DocsPageFlow) {
        let index: TextBlockIndex
        if let snapshot = textFlushBox.snapshot?(), snapshot.noteID == document.id {
            index = snapshot.index
        } else {
            index = TextBlockIndex(document.richBodyPlainText, saved: document.textBlocks)
        }
        let enabled = projectsPages && index.blocks.contains { $0.kind != .paragraph }
        let flow = DocsPageFlow(index, route: route, enabled: enabled)
        return (index, flow)
    }

    private var docsMediaProjection: DocsMediaProjection {
        guard !classicToolbars,
              document.docsFiles?.isEmpty == false || document.docsLinkCards?.isEmpty == false ||
              document.docsSketches?.isEmpty == false else {
            return DocsMediaProjection(owned: [], unassigned: [])
        }
        let ctx = activeMediaBlockContext
        return DocsMediaFlowOrder.project(
            files: document.docsFiles ?? [],
            links: document.docsLinkCards ?? [],
            sketches: document.docsSketches ?? [],
            index: ctx.index,
            flow: ctx.flow,
            isRoot: openedPage == nil
        )
    }

    private struct DocsMediaTarget: Identifiable {
        let id: UUID
        let label: String
    }

    private func visibleMediaTargetBlocks() -> [DocsMediaTarget] {
        let ctx = activeMediaBlockContext
        let plain = (textFlushBox.snapshot?()?.rich.string ?? document.richBodyPlainText) as NSString
        var targets = [DocsMediaTarget]()
        for row in ctx.index.blocks.indices where !ctx.flow.hidden.contains(row) && !ctx.flow.previews.contains(row) {
            let block = ctx.index.blocks[row]
            let range = ctx.index.range(row)
            let raw: String
            if range.location != NSNotFound && NSMaxRange(range) <= plain.length {
                raw = plain.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                raw = ""
            }
            let summary = raw.isEmpty ? "Empty paragraph" : String(raw.prefix(40))
            targets.append(DocsMediaTarget(id: block.id, label: summary))
        }
        return targets
    }

    @ViewBuilder
    private func docsMediaItemRow(_ item: DocsMediaFlowItem, index: Int, siblingItems: [DocsMediaFlowItem], targets: [DocsMediaTarget], isUnassigned: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            switch item {
            case .sketch(let sketch):
                DocsSketchCardView(
                    sketch: sketch,
                    assetDirectory: assetDirectory,
                    palette: palette,
                    readOnly: docViewMode.isReadOnly,
                    edit: { editingSketch = sketch },
                    remove: { removeSketch(sketch) }
                )
            case .file(let file):
                DocsFileProbe(check: DocsFileCheck(filename: file.assetFilename, directory: assetDirectory,
                    ext: file.fileExtension, media: false, retry: fileAvailabilityRetryNonce)) { url, availability in
                    DocsFileAttachmentCard(
                        layout: Binding(get: { fileLayouts[file.id] ?? .compact }, set: { fileLayouts[file.id] = $0 }),
                        attachment: file,
                        fileURL: url,
                        availability: availability,
                        palette: palette,
                        readOnly: docViewMode.isReadOnly,
                        openPreview: { openFileQuickLook(file) },
                        onRetry: { fileAvailabilityRetryNonce &+= 1 },
                        onRename: {
                            renameFileDraft = file.displayName
                            renameFileTarget = file
                        },
                        remove: { editAttachedFile(file, edit: .remove) }
                    )
                }
                .id(file.id)
            case .link(let card):
                DocsRichLinkCardView(
                    card: card,
                    assetDirectory: assetDirectory,
                    palette: palette,
                    readOnly: docViewMode.isReadOnly,
                    isReloading: linkReloads[card.id] != nil,
                    openURL: { url in UIApplication.shared.open(url) },
                    setStyle: { style in setLinkCardStyle(id: card.id, style: style) },
                    reloadInfo: { reloadLinkCardMetadata(id: card.id) },
                    turnIntoText: { turnLinkCardIntoText(id: card.id) },
                    remove: { removeLinkCard(id: card.id) }
                )
            }
            if !docViewMode.isReadOnly {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        if !isUnassigned, let blockID = item.blockID {
                            Button {
                                revealBlock(blockID)
                            } label: {
                                Label("Reveal Block", systemImage: "arrow.up.left.square")
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.secondaryText)
                        }
                        if !targets.isEmpty {
                            Menu {
                                ForEach(targets) { target in
                                    Button {
                                        moveDocsMediaItem(item, toBlockID: target.id)
                                    } label: {
                                        if item.blockID == target.id {
                                            Label(target.label, systemImage: "checkmark")
                                        } else {
                                            Text(target.label)
                                        }
                                    }
                                }
                            } label: {
                                Label(isUnassigned ? "Attach to Block" : "Move to Block",
                                      systemImage: isUnassigned ? "link.badge.plus" : "arrow.up.arrow.down")
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.secondaryText)
                            .accessibilityLabel("\(isUnassigned ? "Attach" : "Move") \(item.accessibilityKind) to block")
                        }
                        if !isUnassigned && index > 0 {
                            Button {
                                swapDocsMediaOrder(siblingItems[index], siblingItems[index - 1])
                            } label: {
                                Label("Move Up", systemImage: "arrow.up")
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.secondaryText)
                            .accessibilityLabel("Move \(item.accessibilityKind) up")
                        }
                        if !isUnassigned && index < siblingItems.count - 1 {
                            Button {
                                swapDocsMediaOrder(siblingItems[index], siblingItems[index + 1])
                            } label: {
                                Label("Move Down", systemImage: "arrow.down")
                                    .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.secondaryText)
                            .accessibilityLabel("Move \(item.accessibilityKind) down")
                        }
                    }
                }
                .padding(.trailing, 4)
            }
        }
    }

    private func mediaHeight(_ item: DocsMediaFlowItem) -> CGFloat {
        let natural: CGFloat
        if let measured = mediaHeights[item.placementID] { natural = measured }
        else if case .sketch = item { natural = 320 }
        else { natural = 128 }
        return min(natural, sheetLimit(8))
    }

    private func inlineMedia(_ items: [DocsMediaFlowItem]) -> some View {
        let targets = visibleMediaTargetBlocks()
        return ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if let y = anchoredYById[item.placementID] {
                docsMediaItemRow(item, index: index, siblingItems: items, targets: targets, isUnassigned: false)
                    .frame(width: effectiveColumnWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                                if height.isFinite, height > 0, mediaHeights[item.placementID] != ceil(height) {
                                    mediaHeights[item.placementID] = ceil(height)
                                }
                            }
                        }
                    }
                    .modifier(DocsSheetWindow(height: mediaHeights[item.placementID] ?? mediaHeight(item), limit: sheetLimit(8)))
                    .offset(y: y)
            }
        }
    }

    @ViewBuilder
    private var docsMediaSection: some View {
        let items = docsMediaProjection.unassigned
        if !items.isEmpty {
            let targets = visibleMediaTargetBlocks()
            VStack(alignment: .leading, spacing: 10) {
                Divider().opacity(0.45)
                Text("Unassigned Media")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    docsMediaItemRow(item, index: index, siblingItems: items, targets: targets, isUnassigned: true)
                }
            }
            .padding(.top, 8)
        }
    }

    /// 8P.2 / P07 / R03: Move a sketch/file/link to any visible paragraph by updating `blockID` ONLY
    /// (preserving creation timestamp, object identity, and deduplicated drawing/file bytes).
    private func moveDocsMediaItem(_ item: DocsMediaFlowItem, toBlockID targetBlockID: UUID) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID, item.blockID != targetBlockID else { return }
        let ctx = activeMediaBlockContext
        guard let targetRow = ctx.index.blocks.firstIndex(where: { $0.id == targetBlockID }),
              !ctx.flow.hidden.contains(targetRow), !ctx.flow.previews.contains(targetRow) else {
            showToast("Target block is unavailable")
            return
        }
        pushDocUndo()
        applyDocsMediaAnchor(for: item, blockID: targetBlockID, timestamp: item.anchor.timestamp)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func swapDocsMediaOrder(_ first: DocsMediaFlowItem, _ second: DocsMediaFlowItem) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { return }
        let firstAnchor = first.anchor
        let secondAnchor = second.anchor
        pushDocUndo()
        if firstAnchor.blockID != secondAnchor.blockID {
            // 8P.2 / P07: Across blocks, swap ownership only (never rewrite timestamps or bytes).
            applyDocsMediaAnchor(for: first, blockID: secondAnchor.blockID, timestamp: firstAnchor.timestamp)
            applyDocsMediaAnchor(for: second, blockID: firstAnchor.blockID, timestamp: secondAnchor.timestamp)
        } else {
            let bumpedFirstDate = secondAnchor.timestamp == firstAnchor.timestamp
                ? firstAnchor.timestamp.addingTimeInterval(0.001)
                : secondAnchor.timestamp
            applyDocsMediaAnchor(for: first, blockID: secondAnchor.blockID, timestamp: bumpedFirstDate)
            applyDocsMediaAnchor(for: second, blockID: firstAnchor.blockID, timestamp: firstAnchor.timestamp)
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func applyDocsMediaAnchor(for item: DocsMediaFlowItem, blockID: UUID?, timestamp: Date) {
        switch item {
        case .file(let f):
            guard var list = document.docsFiles, let idx = list.firstIndex(where: { $0.id == f.id }) else { return }
            list[idx].blockID = blockID
            list[idx].addedAt = timestamp
            document.docsFiles = list
        case .link(let l):
            guard var list = document.docsLinkCards, let idx = list.firstIndex(where: { $0.id == l.id }) else { return }
            list[idx].blockID = blockID
            list[idx].addedAt = timestamp
            document.docsLinkCards = list
        case .sketch(let s):
            guard var list = document.docsSketches, let idx = list.firstIndex(where: { $0.id == s.id }) else { return }
            list[idx].blockID = blockID
            list[idx].createdAt = timestamp
            document.docsSketches = list
        }
    }

    private func queuePhotoFollowup(_ action: DocsPhotoFollowup.Action, photo: VeritasImageObject) {
        guard viewerImageTarget?.id == photo.id, viewerFollowup == nil,
              !docViewMode.isReadOnly, ownsActivePane, document.id == textDocSessionID else { return }
        viewerFollowup = DocsPhotoFollowup(action: action, owner: document.id, origin: insertionOrigin, photo: photo)
    }

    private func finishPhotoViewer() {
        guard let pending = viewerFollowup else { return }
        viewerFollowup = nil
        guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
              let photo = pending.resolve(in: document, current: insertionOrigin) else {
            showToast("Photo changed. Open it again to edit.")
            return
        }
        switch pending.action {
        case .markup: markupImageTarget = photo
        case .caption:
            captionDraft = photo.caption ?? ""
            captionImageTarget = photo
        }
    }

    private func setImageDisplayFit(id: UUID, fit: DocsImageFit) {
        guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
              let idx = document.images.firstIndex(where: { $0.id == id }),
              !document.images[idx].isLocked, (document.images[idx].displayFit ?? .fill) != fit else { return }
        pushDocUndo()
        document.images[idx].displayFit = fit
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func setImageDisplaySize(id: UUID, size: DocsImageSize) {
        guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
              let images = DocsPhotoRows.sizing(size, id: id, images: document.images,
                                                 visible: visiblePhotoIDs) else { return }
        pushDocUndo()
        document.images = images
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func saveImageMarkup(_ target: VeritasImageObject, data: Data?, canvasSize: CGSize?) throws {
        guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
              markupImageTarget == target, !classicToolbars, !textFlushBox.submitting,
              textFlushBox.flushForNavigation?() == true, !hiddenObjects.contains(target.id),
              let idx = DocsPhotoRows.editableIndex(of: target, in: document.images),
              !document.images[idx].isLocked, document.images[idx].assetFilename == target.assetFilename,
              document.images[idx].markupFilename == target.markupFilename else { throw TextBlockError.stale }
        let filename: String?
        if let data {
            guard !data.isEmpty, let canvasSize, canvasSize.width.isFinite, canvasSize.height.isFinite,
                  canvasSize.width > 1, canvasSize.height > 1 else { throw TextBlockError.cannotSave }
            let stored = try store.importDeduplicatedAssetDataOrThrow(data, fileExtension: "pkdrawing")
            filename = try DocsPrivateBoardStore.verifyAssetData(data, filename: stored, store: store)
        } else {
            filename = nil
        }
        guard filename != target.markupFilename else { return }
        var updated = document
        updated.images[idx].markupFilename = filename
        if filename != nil, let canvasSize, canvasSize.width > 1, canvasSize.height > 1 {
            updated.images[idx].markupCanvasWidth = Double(canvasSize.width)
            updated.images[idx].markupCanvasHeight = Double(canvasSize.height)
        } else {
            updated.images[idx].markupCanvasWidth = nil
            updated.images[idx].markupCanvasHeight = nil
        }
        updated.modifiedAt = Date()
        try persistInsertion(updated)
        pushDocUndo(alreadyFlushed: true)
        document = updated
        onSaveDocument(updated)
        showToast(filename == nil ? "Markup cleared" : "Markup saved")
    }

    private func updateImageCaption(_ target: VeritasImageObject, caption: String) {
        let cleaned = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = cleaned.isEmpty ? nil : cleaned
        guard target.caption != next else { return }
        do {
            guard ownsActivePane, !classicToolbars, !docViewMode.isReadOnly, document.id == textDocSessionID,
                  !textFlushBox.submitting, textFlushBox.flushForNavigation?() == true,
                  !hiddenObjects.contains(target.id),
                  let idx = DocsPhotoRows.editableIndex(of: target, in: document.images)
            else { throw TextBlockError.stale }
            var updated = document
            updated.images[idx].caption = next
            updated.modifiedAt = Date()
            try persistInsertion(updated)
            pushDocUndo(alreadyFlushed: true)
            document = updated
            onSaveDocument(updated)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func mediaTicket(_ operation: UUID?) -> DocsMediaTicket {
        DocsMediaTicket(operation: operation, owner: document.id, origin: insertionOrigin,
                        revision: externalDocumentUndoNonce)
    }

    private func acceptsMedia(_ ticket: DocsMediaTicket, current: DocsMediaTicket?) -> Bool {
        ticket.accepts(presentation: current?.id, operation: pendingMediaRequest?.id, owner: document.id,
                       origin: insertionOrigin, revision: externalDocumentUndoNonce) &&
            railBridge?.lease.retired != true && !textFlushBox.submitting
    }

    private func validatePendingMediaInsertion(_ pending: DocsInsertRequest) throws {
        guard pendingMediaRequest?.id == pending.id, route.path == pending.routePath else { throw TextBlockError.stale }
        try validateInsertion(pending.insertion)
    }

    private func commitMedia(_ item: DocsMediaFlowItem, request: DocsInsertRequest) throws {
        try validatePendingMediaInsertion(request)
        textFlushBox.submitting = true
        defer { textFlushBox.submitting = false }
        let (base, target) = try request.insertion.prepared(document)
        var updated = base
        if request.insertion.changesBody { updated = try TextBlockRTF.saving(target.rich, into: updated) }
        switch item {
        case .sketch(let sketch): updated.docsSketches = (updated.docsSketches ?? []) + [sketch]
        case .file(let file): updated.docsFiles = (updated.docsFiles ?? []) + [file]
        case .link: throw TextBlockError.stale
        }
        updated.modifiedAt = Date()
        let prepared: DocsInsertionBody? = request.insertion.changesBody
            ? try DocsInsertionBody(updated, focus: nil, caret: target.offset, dark: isPaperDark,
                                    width: max(220, effectiveColumnWidth - 4))
            : nil
        try validatePendingMediaInsertion(request)
        insertionObserver?.candidate(updated, focus: nil)
        try persistInsertion(updated)
        insertionObserver?.persisted(updated, operation: request.id)
        pendingMediaRequest = nil
        publishInsertion(updated, operation: request.id, prepared: prepared, caret: target.offset,
                         placedID: item.blockID != nil && !classicToolbars ? item.placementID : nil)
        if case .file = item { ocrIndexer?.syncImagesImmediately(document: updated) }
        insertionObserver?.published(document, revision: externalDocumentUndoNonce, undoDepth: docUndoTimeline.count)
    }

    private func traceFile(_ ticket: DocsMediaTicket, _ stage: DocsFileTrace.Stage) {
        insertionObserver?.fileStage(DocsFileTrace(ticket: ticket.id, operation: ticket.operation,
            owner: ticket.owner, secondary: ticket.origin.secondary, revision: ticket.revision,
            stage: stage, bodyFocused: textFlushBox.activeView?.isFirstResponder == true))
    }

    private func invalidateFile() {
        guard let session = presentedFile else { return }
        session.invalidate()
        traceFile(session.ticket, .stale)
        fileTicket = nil
    }

    private func presentFile(_ operation: UUID?) throws {
        guard presentedFile == nil, fileTicket == nil, document.id == textDocSessionID,
              !docViewMode.isReadOnly, railBridge?.lease.retired != true,
              pendingMediaRequest?.id == operation else { throw TextBlockError.stale }
        if operation == nil {
            guard textFlushBox.flushForNavigation?() == true else { throw TextBlockError.cannotSave }
            textFlushBox.endEditGroup?()
        }
        guard let range = textFlushBox.currentSelection?() else { throw TextBlockError.stale }
        let ticket = mediaTicket(operation)
        let insertion = pendingMediaRequest?.insertion
        let keyboard = insertion?.returnKeyboard ?? (textFlushBox.hasCaret?() == true)
        let block = pendingMediaRequest?.blockID ?? capturedActiveBlockID()
        guard textFlushBox.endBodyEditing?() == true else { throw TextBlockError.stale }
        if operation == nil { onOrganizeBlocks() }
        presentedFile = DocsFilePresentation(ticket: ticket, selection: range, block: block, keyboard: keyboard,
                                              modifiedAt: document.modifiedAt)
        traceFile(ticket, .present)
        fileTicket = ticket
    }

    private var ownsActivePane: Bool {
        railBridge?.lease.retired != true && (railBridge == nil || railBridge?.focus() == railBridge?.role)
    }

    private func fileStillCurrent(_ session: DocsFilePresentation) -> Bool {
        presentedFile === session && !session.invalidated && session.modifiedAt == document.modifiedAt &&
            ownsActivePane && !docViewMode.isReadOnly &&
        textDocSessionID == document.id && textFlushBox.currentSelection?() == session.selection &&
        acceptsMedia(session.ticket, current: fileTicket)
    }

    private func receiveFile(_ url: URL?, ticket: DocsMediaTicket) {
        guard let session = presentedFile, session.claim(ticket.id) else {
            traceFile(ticket, .stale)
            return
        }
        defer { if fileTicket?.id == ticket.id { fileTicket = nil } }
        guard fileStillCurrent(session) else { traceFile(ticket, .stale); return }
        guard let url else { traceFile(ticket, .cancel); return }
        traceFile(ticket, .pick)
        attachFile(url, session: session)
    }

    private func finishFileDismissal() {
        guard fileTicket == nil, let session = presentedFile, session.dismiss() else { return }
        let ticket = session.ticket
        let pending = pendingMediaRequest
        if let operation = ticket.operation, pending?.id == operation { pendingMediaRequest = nil }
        presentedFile = nil
        traceFile(ticket, .dismiss)
        insertionObserver?.dismissed()
        guard session.keyboard, !session.invalidated else { return }
        // The delegate never becomes first responder. Recheck the view after sheet teardown.
        DispatchQueue.main.async {
            guard presentedFile == nil, fileTicket == nil, pendingMediaRequest == nil,
                  insertRequest == nil, insertMenu == nil, ownsActivePane,
                  ticket.owner == document.id, ticket.origin == insertionOrigin,
                  session.committedRevision != nil || session.modifiedAt == document.modifiedAt,
                  (session.committedRevision ?? ticket.revision) == externalDocumentUndoNonce,
                  let body = textFlushBox.activeView, textFlushBox.pendingBody == nil else { return }
            if session.committedRevision == nil, let operation = ticket.operation {
                guard let pending, pending.id == operation,
                      (try? validateInsertion(pending.insertion)) != nil else { return }
            }
            let range = session.committedCaret.map { NSRange(location: $0, length: 0) } ?? session.selection
            guard body.selectedRange == range else { return }
            if session.committedRevision == nil, let slash = pending?.insertion.slash {
                textFlushBox.literalSlash = (document.id, externalDocumentUndoNonce, route, slash.slashLocation)
            }
            if resumeBody(body, at: range) { traceFile(ticket, .resumed) }
        }
    }

    private func attachFile(_ url: URL, session: DocsFilePresentation) {
        let ticket = session.ticket
        var committed = false
        defer { traceFile(ticket, committed ? .committed : .failed) }
        let pending = pendingMediaRequest
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              pending == nil || pending?.option.kind == .file else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            if let pending { try validatePendingMediaInsertion(pending) }
            traceFile(ticket, .metadata)
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .nameKey])
            let byteCount = Int64(values.fileSize ?? 0)
            if let sizeError = DocsMediaValidation.validateAttachmentSize(bytes: byteCount) {
                showToast(sizeError)
                return
            }
            traceFile(ticket, .read)
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            if let dataSizeError = DocsMediaValidation.validateAttachmentSize(bytes: Int64(data.count)) {
                showToast(dataSizeError)
                return
            }
            if let pending { try validatePendingMediaInsertion(pending) }
            guard fileStillCurrent(session) else { throw TextBlockError.stale }
            let ext = url.pathExtension.isEmpty ? "bin" : url.pathExtension.lowercased()
            traceFile(ticket, .store)
            let assetName = try store.importDeduplicatedAssetDataOrThrow(data, fileExtension: ext)
            let attachment = DocsFileAttachment(
                assetFilename: assetName,
                displayName: values.name ?? url.lastPathComponent,
                fileExtension: ext,
                byteCount: Int64(data.count),
                blockID: session.block
            )
            guard fileStillCurrent(session) else { throw TextBlockError.stale }
            traceFile(ticket, .persist)
            if let pending {
                try commitMedia(.file(attachment), request: pending)
                if pending.insertion.changesBody { session.committedCaret = pending.target.offset }
            } else {
                var updated = document
                updated.docsFiles = (updated.docsFiles ?? []) + [attachment]
                updated.modifiedAt = Date()
                try persistInsertion(updated)
                pushDocUndo(alreadyFlushed: true)
                document = updated
                onSaveDocument(updated)
            }
            session.committedRevision = externalDocumentUndoNonce
            committed = true
            showToast("Attached \(attachment.displayName)")
        } catch {
            showToast("Could not attach file: \(error.localizedDescription)")
        }
    }

    private func openFileQuickLook(_ file: DocsFileAttachment) {
        guard ownsActivePane, document.id == textDocSessionID, quickLookTarget == nil,
              document.docsFiles?.contains(file) == true else { return }
        rememberKeyboard(.preview)
        audioSnapshotBeforeQuickLook = nil
        if audioManager.ownsPlayback(document.id), audioManager.isPlaying, !audioManager.isRecording, let url = audioManager.activeTrackURL {
            audioManager.playOrPause(url: url, owner: document.id)
            if !audioManager.isPlaying {
                audioSnapshotBeforeQuickLook = DocsPreviewAudio(owner: document.id, origin: insertionOrigin,
                    url: url, time: audioManager.clock.currentTimeSeconds)
            }
        }
        quickLookTarget = file
    }

    private func finishQuickLookDismissal() {
        let audioSnapshot = audioSnapshotBeforeQuickLook
        audioSnapshotBeforeQuickLook = nil
        if let audioSnapshot, ownsActivePane, document.id == textDocSessionID, audioManager.ownsPlayback(document.id),
           audioSnapshot.accepts(owner: document.id, origin: insertionOrigin, active: audioManager.activeTrackURL,
                                 time: audioManager.clock.currentTimeSeconds, playing: audioManager.isPlaying,
                                 recording: audioManager.isRecording),
           FileManager.default.fileExists(atPath: audioSnapshot.url.path) {
            // The player is still paused. Resume it without seeking back to a timer sample.
            audioManager.playOrPause(url: audioSnapshot.url, owner: document.id)
        }
        returnFromPanel(.preview)
    }

    private func renameAttachedFile(_ target: DocsFileAttachment, proposedName: String) {
        guard DocsMediaValidation.displayRenamePreservingExtension(
            current: target.displayName, proposed: proposedName, fileExtension: target.fileExtension
        ) != nil else {
            showToast("File name cannot be blank.")
            return
        }
        editAttachedFile(target, edit: .rename(proposedName))
    }

    private func editAttachedFile(_ target: DocsFileAttachment, edit: DocsFileEdit) {
        do {
            guard ownsActivePane, !classicToolbars, !docViewMode.isReadOnly, document.id == textDocSessionID,
                  !textFlushBox.submitting, textFlushBox.flushForNavigation?() == true,
                  let files = document.docsFiles else { throw TextBlockError.stale }
            let projection = docsMediaProjection
            guard (projection.owned + projection.unassigned).contains(where: { item in
                if case .file(let file) = item { return file == target }
                return false
            }) else { throw TextBlockError.stale }
            let revised = try edit.applying(to: target, in: files)
            guard revised != files else { return }
            var updated = document
            updated.docsFiles = revised.isEmpty ? nil : revised
            updated.modifiedAt = Date()
            try persistInsertion(updated)
            pushDocUndo(alreadyFlushed: true)
            document = updated
            onSaveDocument(updated)
            ocrIndexer?.syncImagesImmediately(document: updated)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func addRichLinkCard(from url: URL) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              DocsMediaValidation.safeExternalURL(from: url.absoluteString) != nil else { return }
        pushDocUndo()
        var list = document.docsLinkCards ?? []
        list.append(DocsRichLinkCard(urlString: url.absoluteString, displayStyle: .regular, blockID: capturedActiveBlockID()))
        document.docsLinkCards = list
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Link card added")
    }

    private func setLinkCardStyle(id: UUID, style: DocsLinkDisplayStyle) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              var list = document.docsLinkCards,
              let idx = list.firstIndex(where: { $0.id == id }) else { return }
        pushDocUndo()
        list[idx].displayStyle = style
        document.docsLinkCards = list
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func cancelLinkReloads() {
        for request in linkReloads.values { request.task.cancel() }
        linkReloads.removeAll()
    }

    private func reloadLinkCardMetadata(id: UUID) {
        guard ownsActivePane, !classicToolbars, !docViewMode.isReadOnly, document.id == textDocSessionID,
              linkReloads[id] == nil, let card = document.docsLinkCards?.first(where: { $0.id == id }),
              let url = card.validURL else { return }
        let ticket = mediaTicket(nil)
        let task = Task { @MainActor in
            defer {
                if linkReloads[id]?.ticket.id == ticket.id { linkReloads.removeValue(forKey: id) }
            }
            do {
                let meta = try await DocsMetadataFetcher.fetch(url: url)
                guard !Task.isCancelled, ownsActivePane, !classicToolbars, !docViewMode.isReadOnly,
                      document.id == textDocSessionID,
                      ticket.accepts(presentation: linkReloads[id]?.ticket.id, operation: nil, owner: document.id,
                                     origin: insertionOrigin, revision: externalDocumentUndoNonce),
                      var list = document.docsLinkCards, let idx = list.firstIndex(of: card) else { return }
                pushDocUndo()
                list[idx].title = meta.title
                list[idx].snippet = meta.snippet
                list[idx].lastFetchedAt = Date()
                document.docsLinkCards = list
                document.modifiedAt = Date()
                onSaveDocument(document)
            } catch {
                guard !Task.isCancelled, ownsActivePane,
                      ticket.accepts(presentation: linkReloads[id]?.ticket.id, operation: nil, owner: document.id,
                                     origin: insertionOrigin, revision: externalDocumentUndoNonce),
                      document.docsLinkCards?.contains(card) == true else { return }
                showToast("Couldn’t refresh link information. Original link kept.")
            }
        }
        linkReloads[id] = (ticket, card, task)
    }

    private func turnLinkCardIntoText(id: UUID) {
        // 8O.4 / G7: Replace card with an attributed text link in ONE undoable edit without touching clipboard.
        guard !docViewMode.isReadOnly, document.id == textDocSessionID,
              let card = document.docsLinkCards?.first(where: { $0.id == id }),
              let url = card.validURL else { return }
        textFlushBox.flush?()
        let snapshot = textFlushBox.snapshot?()
        let baseRich = snapshot?.rich ?? NSAttributedString(string: document.richBodyPlainText)
        let mutable = NSMutableAttributedString(attributedString: baseRich)
        let insertLocation: Int = {
            if let blockID = card.blockID, let snapshot,
               let row = snapshot.index.blocks.firstIndex(where: { $0.id == blockID }) {
                return min(mutable.length, NSMaxRange(snapshot.index.range(row)))
            }
            return mutable.length
        }()
        let needsLeadingNewline = insertLocation > 0 && (mutable.string as NSString).substring(with: NSRange(location: insertLocation - 1, length: 1)) != "\n"
        let display = card.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let linkLabel = display.isEmpty ? card.urlString : display
        let linkText = NSAttributedString(string: linkLabel, attributes: [
            .link: url,
            .foregroundColor: UIColor.systemBlue,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .font: UIFont.preferredFont(forTextStyle: .body)
        ])
        let insertion = NSMutableAttributedString()
        if needsLeadingNewline {
            insertion.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.preferredFont(forTextStyle: .body)]))
        }
        insertion.append(linkText)
        mutable.insert(insertion, at: insertLocation)

        do {
            var updated = try TextBlockRTF.saving(mutable, into: document)
            var list = updated.docsLinkCards ?? []
            list.removeAll { $0.id == id }
            updated.docsLinkCards = list.isEmpty ? nil : list
            updated.modifiedAt = Date()
            textFlushBox.endEditGroup?()
            pushDocUndo()
            document = updated
            reloadStructuredText()
            onSaveDocument(updated)
            showToast("Converted to text link")
        } catch {
            showToast("Could not convert link card: \(error.localizedDescription)")
        }
    }

    private func saveSketch(existingID: UUID?, title: String, background: DocsSketchBackground, data: Data, preserveFilename: Bool = false) -> Bool {
        let pending = (existingID == nil && pendingMediaRequest?.option.kind == .sketch) ? pendingMediaRequest : nil
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { return false }
        do {
            if let pending {
                try validatePendingMediaInsertion(pending)
                let filename = try PDFAndExportManager.installAsset("sketch.pkdrawing", bytes: data, directory: assetDirectory, store: store)
                let sketch = DocsSketchObject(title: title, drawingFilename: filename, background: background,
                                              blockID: pending.blockID)
                try commitMedia(.sketch(sketch), request: pending)
                sketchTicket = nil
                showToast("Sketch added")
                return true
            }
            guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
                  textFlushBox.flushForNavigation?() == true else { throw TextBlockError.stale }
            var list = document.docsSketches ?? []
            if let existingID {
                // 8P.2 / P11: Reject stale edits rather than silently creating a duplicate sketch.
                guard let original = editingSketch, original.id == existingID,
                      list.filter({ $0.id == existingID }) == [original], let idx = list.firstIndex(of: original) else {
                    showToast("Sketch changed. Reopen it before editing.")
                    return false
                }
                let filename = preserveFilename ? list[idx].drawingFilename :
                    try PDFAndExportManager.installAsset("sketch.pkdrawing", bytes: data, directory: assetDirectory, store: store)
                list[idx].title = title
                list[idx].background = background
                list[idx].drawingFilename = filename
                list[idx].modifiedAt = Date()
            } else {
                let filename = try PDFAndExportManager.installAsset("sketch.pkdrawing", bytes: data, directory: assetDirectory, store: store)
                list.append(DocsSketchObject(title: title, drawingFilename: filename, background: background, blockID: capturedActiveBlockID()))
            }
            var updated = document
            updated.docsSketches = list
            updated.modifiedAt = Date()
            try persistInsertion(updated)
            pushDocUndo(alreadyFlushed: true)
            document = updated
            onSaveDocument(updated)
            showToast(existingID == nil ? "Sketch added" : "Sketch updated")
            return true
        } catch {
            showToast("Could not save sketch: \(error.localizedDescription)")
            return false
        }
    }

    private func removeSketch(_ target: DocsSketchObject) {
        do {
            guard ownsActivePane, !docViewMode.isReadOnly, document.id == textDocSessionID,
                  editingSketch == nil, !textFlushBox.submitting, textFlushBox.flushForNavigation?() == true,
                  var list = document.docsSketches, list.filter({ $0.id == target.id }) == [target],
                  let idx = list.firstIndex(of: target) else { throw TextBlockError.stale }
            let projection = docsMediaProjection
            guard (projection.owned + projection.unassigned).contains(where: { item in
                if case .sketch(let sketch) = item { return sketch == target }
                return false
            }) else { throw TextBlockError.stale }
            list.remove(at: idx)
            var updated = document
            updated.docsSketches = list.isEmpty ? nil : list
            updated.modifiedAt = Date()
            try persistInsertion(updated)
            pushDocUndo(alreadyFlushed: true)
            document = updated
            onSaveDocument(updated)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func removeLinkCard(id: UUID) {
        guard !docViewMode.isReadOnly, document.id == textDocSessionID else { return }
        guard var list = document.docsLinkCards, let idx = list.firstIndex(where: { $0.id == id }) else { return }
        pushDocUndo()
        list.remove(at: idx)
        document.docsLinkCards = list.isEmpty ? nil : list
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func setImagePlacement(id: UUID, placement: TextObjectPlacement) {
        guard let idx = document.images.firstIndex(where: { $0.id == id }) else { return }
        pushDocUndo()
        if placement == .anchored {
            document.images[idx].placement = .anchored
            // Resolve the on-screen position back into a text character index so it doesn't jump.
            let y = anchoredYById[id] ?? CGFloat(document.images[idx].rect.y)
            anchorResolutionRequests.append(TextDocAnchorRequest(objectID: id, y: y))
            showToast("Image now follows the text")
        } else {
            if let resolved = anchoredYById[id] {
                document.images[idx].rect.y = Double(resolved)
            }
            document.images[idx].placement = .floating
            document.images[idx].anchorCharIndex = nil
            showToast("Image floats freely")
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    /// Switches a table between floating (free) and text-anchored (follows text) placement.
    private func setTablePlacement(id: UUID, placement: TextObjectPlacement) {
        guard let idx = document.tables.firstIndex(where: { $0.id == id && !$0.isLocked }) else { return }
        pushDocUndo()
        if placement == .anchored {
            document.tables[idx].placement = .anchored
            let y = anchoredYById[id] ?? CGFloat(document.tables[idx].rect.y)
            anchorResolutionRequests.append(TextDocAnchorRequest(objectID: id, y: y))
            showToast("Table now follows the text")
        } else {
            if let resolved = anchoredYById[id] {
                document.tables[idx].rect.y = Double(resolved)
            }
            document.tables[idx].placement = .floating
            document.tables[idx].anchorCharIndex = nil
            showToast("Table floats freely")
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func alignImage(id: UUID, alignment: Int) {
        guard let idx = document.images.firstIndex(where: { $0.id == id }) else { return }
        pushDocUndo()
        let colW = Double(effectiveColumnWidth)
        let imgW = min(colW, document.images[idx].rect.width)
        switch alignment {
        case 0: document.images[idx].rect.x = 0
        case 1: document.images[idx].rect.x = max(0, (colW - imgW) * 0.5)
        default: document.images[idx].rect.x = max(0, colW - imgW)
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func exportDocumentRTF() {
        guard exportProgressMessage == nil else {
            showToast("Export in progress…")
            return
        }
        textFlushBox.flush?()
        let docSnapshot = document
        let trimmedTitle = docSnapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = (trimmedTitle.isEmpty ? "Document" : trimmedTitle).replacingOccurrences(of: "/", with: "-")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).rtf")
        if let previous = exportedDocShareURL { try? FileManager.default.removeItem(at: previous) }
        exportProgressMessage = "Exporting RTF…"

        activeExportTask?.cancel()
        activeExportTask = Task {
            let exported: URL? = await Task.detached(priority: .userInitiated) {
                guard let rtf = PDFAndExportManager.exportTextDocumentRTF(document: docSnapshot),
                      !Task.isCancelled else { return nil }
                do {
                    try rtf.write(to: outURL, options: .atomic)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: outURL)
                        return nil
                    }
                    return outURL
                } catch {
                    return nil
                }
            }.value
            await MainActor.run {
                let wasCancelled = Task.isCancelled
                activeExportTask = nil
                exportProgressMessage = nil
                guard !wasCancelled else { return }
                if let exported {
                    exportedDocShareURL = exported
                } else {
                    showToast("Document export failed")
                }
            }
        }
    }

    private func exportDocumentMarkdown() {
        guard exportProgressMessage == nil else {
            showToast("Export in progress…")
            return
        }
        textFlushBox.flush?()
        let docSnapshot = document
        let trimmedTitle = docSnapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = (trimmedTitle.isEmpty ? "Document" : trimmedTitle).replacingOccurrences(of: "/", with: "-")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).md")
        if let previous = exportedDocShareURL { try? FileManager.default.removeItem(at: previous) }
        exportProgressMessage = "Exporting Markdown…"

        activeExportTask?.cancel()
        activeExportTask = Task {
            let exported: URL? = await Task.detached(priority: .userInitiated) {
                guard let mdData = PDFAndExportManager.exportTextDocumentMarkdown(document: docSnapshot),
                      !Task.isCancelled else { return nil }
                do {
                    try mdData.write(to: outURL, options: .atomic)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: outURL)
                        return nil
                    }
                    return outURL
                } catch {
                    return nil
                }
            }.value
            await MainActor.run {
                let wasCancelled = Task.isCancelled
                activeExportTask = nil
                exportProgressMessage = nil
                guard !wasCancelled else { return }
                if let exported {
                    exportedDocShareURL = exported
                } else {
                    showToast("Markdown export failed")
                }
            }
        }
    }

    private func toggleAudioRecording() {
        if let session = recordSession {
            guard !docViewMode.isReadOnly || session.hasCapture else { return }
            if session.hasCapture {
                do {
                    let track = try session.stopCapture()
                    pushDocUndo()
                    document.audioTracks.append(track)
                    document.modifiedAt = Date()
                    showToast("Recording added to draft")
                } catch { showToast("Could not save recording. Retry before closing.") }
            } else {
                let token = session.beginCaptureRequest()
                AVAudioApplication.requestRecordPermission { allowed in
                    Task { @MainActor in
                        guard session.takeCaptureRequest(token), recordDestination == nil, ownsActivePane,
                              document.id == session.initial.id, textDocSessionID == document.id,
                              !docViewMode.isReadOnly else { return }
                        guard allowed else { showToast("Allow microphone access in Settings to record."); return }
                        do { try session.startCapture() }
                        catch { showToast(audioManager.lastError ?? "Recording could not start") }
                    }
                }
            }
            return
        }
        if audioManager.isRecording {
            guard ownsRecording else {
                showToast("Stop recording in the original pane.")
                return
            }
            if let track = audioManager.stopRecording() {
                pushDocUndo()
                document.audioTracks.append(track)
                document.modifiedAt = Date()
                onSaveDocument(document)
                showToast("Saved recording")
            }
        } else {
            audioManager.startRecording(in: assetDirectory)
            showToast(ownsRecording ? "Recording started" : (audioManager.lastError ?? "Recording could not start"))
        }
    }

    private func formatClock(_ secs: Double) -> String {
        let s = max(0, Int(secs.rounded(.down)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func showToast(_ msg: String) {
        showToast(msg, atTop: false)
    }

    private func showToast(_ msg: String, atTop: Bool) {
        let id = UUID()
        toastID = id
        toastAtTop = atTop
        toastMessage = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if toastID == id { toastMessage = nil }
        }
    }
}

// MARK: - Supporting Models, Headings Outline & Notion Slash Menu

public enum TextDocBlockStyle: String, CaseIterable {
    case heading1 = "Heading 1"
    case heading2 = "Heading 2"
    case heading3 = "Heading 3"
    case heading4 = "Heading 4"
    case caption = "Caption"
    case body = "Body"
    case monospaced = "Mono"

    var defaultFontSize: CGFloat {
        switch self {
        case .heading1: return 28
        case .heading2: return 23
        case .heading3: return 19
        case .heading4: return 16.5
        case .body: return 15.5
        case .monospaced: return 14
        case .caption: return 12
        }
    }

    static func resolved(_ font: UIFont) -> Self {
        if font.familyName == "Menlo" { return .monospaced }
        if font.pointSize <= 12.5 { return .caption }
        if font.pointSize >= 26 { return .heading1 }
        if font.pointSize >= 21.5 { return .heading2 }
        if font.pointSize >= 18 { return .heading3 }
        if font.pointSize >= 16 && font.fontDescriptor.symbolicTraits.contains(.traitBold) { return .heading4 }
        return .body
    }

    static func exitsHeading(_ rich: NSAttributedString, range: NSRange, fallback: UIFont?) -> Bool {
        TextBlockSnapshot.headingLevel(in: rich, range: range, fallback: fallback) != nil
    }

    var isDefaultBold: Bool {
        switch self {
        case .heading1, .heading2, .heading3, .heading4: return true
        default: return false
        }
    }
}

public struct TextDocStyleSnapshot: Equatable {
    /// A caret describes the next input. A range describes the selected characters.
    @MainActor
    static func attributes(in view: UITextView, modern: Bool, emptyLine: Bool) -> [NSAttributedString.Key: Any] {
        let range = view.selectedRange
        guard range.location >= 0, range.location < view.textStorage.length,
              range.length > 0 || (!modern && !emptyLine) else { return view.typingAttributes }
        return view.textStorage.attributes(at: range.location, effectiveRange: nil)
    }

    public var blockStyle: TextDocBlockStyle = .body
    public var mixed = false
    var list: DocsList = .plain
    var isToggle = false
    var activeList: DocsListChoice? {
        guard !mixed else { return nil }
        if isToggle { return .toggle }
        switch list {
        case .task: return .task
        case .bullet: return .bullet
        case .number: return .number
        case .plain: return .noneSelected
        }
    }
    var rule = false
    var shaded = false
    var depth = 0
    var hasSelection = false
    var ink: UIColor?
    var fill: UIColor?
    public var isBold: Bool = false
    public var isItalic: Bool = false
    public var isUnderline: Bool = false
    public var isStrikethrough: Bool = false
    public var isLink: Bool = false
    public var activeLinkURLString: String? = nil
    public var alignmentRaw: Int = 0
    public var fontFamily: String = "System"
    public var fontSize: CGFloat = 15.5
}

public struct TextDocHeadingItem: Identifiable, Equatable {
    public let id: String
    public let level: Int // 1..4
    public let title: String
    public let charLocation: Int
    public let yOffset: CGFloat
}

public enum TextDocFormatCommand {
    case undo
    case redo
    case applyBlockStyle(TextDocBlockStyle)
    case callout
    case toggleBold
    case toggleItalic
    case toggleUnderline
    case toggleStrikethrough
    case toggleChecklist
    case toggleBulletList
    case toggleNumberedList
    case insertDivider
    case separator(DocsRule)
    case indent(Int), noList, focusRule, pasteFormat, customFill(UIColor?)
    case setAlignment(Int)
    case adjustFontSize(CGFloat)
    case toggleInlineCode
    case setFontFamily(String)
    case setTextColor(ColorRGBA)
    case highlight(DocsHighlight?)
    case clearTextFormatting
    case insertText(String)
    case insertLink(text: String, url: URL)
    case removeLink(charLocation: Int?)
    case scrollToCharLocation(Int)
}

/// Non-editable atomic horizontal separator attachment for rich text documents.
final class VeritasDividerAttachment: NSTextAttachment {
    static let tokenString = DocsRule.regular.token
    private(set) var rule: DocsRule = .regular
    private(set) var separatorOverride: TextPageStyle.SeparatorStyle?
    var isDarkPaper: Bool
    var lineWidth: CGFloat

    init(isDark: Bool, width: CGFloat, rule: DocsRule = .regular, separatorOverride: TextPageStyle.SeparatorStyle? = nil) {
        self.rule = rule
        self.separatorOverride = rule == .regular ? separatorOverride : nil
        self.isDarkPaper = isDark
        self.lineWidth = max(180, width)
        super.init(data: nil, ofType: nil)
        rebuildImage()
    }

    required init?(coder: NSCoder) {
        self.isDarkPaper = false
        self.lineWidth = 600
        super.init(coder: coder)
        rebuildImage()
    }

    /// A prepared document, its history and the other pane can share the
    /// original attachment. Replace the attribute only in this presentation.
    static func refresh(in text: NSMutableAttributedString, isDark: Bool, width: CGFloat,
                        pageRule: TextPageStyle.SeparatorStyle?) {
        let target = max(180, width)
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length),
                                options: .reverse) { item, range, _ in
            guard let old = item as? VeritasDividerAttachment else { return }
            let override = old.rule == .regular ? pageRule : nil
            guard old.isDarkPaper != isDark || abs(old.lineWidth - target) > 0.5 ||
                    old.separatorOverride != override || old.image == nil else { return }
            let copy = VeritasDividerAttachment(isDark: isDark, width: target, rule: old.rule,
                                                separatorOverride: override)
            text.addAttribute(.attachment, value: copy, range: range)
        }
    }

    private func effectiveSeparator() -> TextPageStyle.SeparatorStyle {
        if let separatorOverride { return separatorOverride }
        switch rule {
        case .regular: return .regular
        case .strong: return .strong
        case .dotted: return .dotted
        case .dashed: return .dashed
        case .pattern: return .diamond
        }
    }

    private func rebuildImage() {
        let h: CGFloat = 18
        let size = CGSize(width: lineWidth, height: h)
        let strokeColor = isDarkPaper ? UIColor.white.withAlphaComponent(0.28) : UIColor.black.withAlphaComponent(0.22)
        let renderer = UIGraphicsImageRenderer(size: size)
        let sep = effectiveSeparator()
        self.image = renderer.image { ctx in
            DocsSeparatorDrawing.draw(sep, size: size, in: ctx.cgContext, color: strokeColor.cgColor)
        }
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?,
        proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint,
        characterIndex charIndex: Int
    ) -> CGRect {
        let availW = max(180, (textContainer?.size.width ?? lineFrag.width) - 4)
        return CGRect(x: 0, y: -2, width: availW, height: 18)
    }
}

private struct TextDocHeadingOutlineOverlay: View {
    let headings: [TextDocHeadingItem]
    @Binding var isExpanded: Bool
    let palette: VeritasThemePalette
    let isPaperDark: Bool
    let onSelectHeading: (TextDocHeadingItem) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Headings")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { isExpanded = false }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(palette.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, 4)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(headings) { h in
                                Button {
                                    onSelectHeading(h)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("H\(h.level)")
                                            .font(.system(size: 9, weight: .bold, design: .rounded))
                                            .foregroundStyle(palette.accentBlue)
                                            .frame(width: 18, alignment: .leading)
                                        Text(h.title)
                                            .font(.system(size: h.level <= 2 ? 12.5 : 11.5, weight: h.level <= 2 ? .semibold : .regular))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(1)
                                    }
                                    .padding(.leading, CGFloat(max(0, h.level - 1) * 10))
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                }
                .padding(12)
                .frame(width: 224)
                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
                .shadow(color: .black.opacity(0.24), radius: 12, y: 4)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            }

            // Notion-style right-edge horizontal tick bar minimap (tap or hover to open outline)
            VStack(alignment: .trailing, spacing: 7) {
                ForEach(headings) { item in
                    let tickW: CGFloat = item.level == 1 ? 18 : (item.level == 2 ? 14 : (item.level == 3 ? 10 : 7))
                    Capsule()
                        .fill(isExpanded ? palette.primaryText.opacity(0.85) : palette.secondaryText.opacity(0.55))
                        .frame(width: tickW, height: 2.2)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering && !isExpanded {
                    withAnimation(.easeInOut(duration: 0.16)) { isExpanded = true }
                }
            }
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
            }
        }
    }
}

private struct TextDocShareURLItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct TextDocActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Rich UITextView Wrapper (Word-by-Word Undo/Redo + Mouse Double-Click + Line Tap Cursor + Exclusion Wrapping + Slash & Headings)

enum TextNoteShortcut: String, CaseIterable {
    case blocks = "b", organize = "o", insert = "i", dates = "d", backlinks = "k", task = "t", focus = "j"

    var title: String {
        switch self {
        case .blocks: return "Pages & Blocks"
        case .organize: return "Organize Blocks"
        case .insert: return "Insert"
        case .dates: return "Daily Notes"
        case .backlinks: return "Block Backlinks"
        case .task: return "Create or Edit Task"
        case .focus: return "Toggle Focus Mode"
        }
    }

    func allowed(readOnly: Bool) -> Bool {
        !readOnly || (self != .task && self != .focus && self != .insert)
    }
}

final class WordUndoTextView: UITextView {
    var capturePaste: ((Bool) -> Bool)?

    override func paste(_ sender: Any?) {
        if capturePaste?(false) != false { super.paste(sender) }
    }

    func pasteMatchingStyle() {
        if capturePaste?(true) == true { super.paste(nil) }
    }

    var flowStorage: NSTextStorage?
    var reservesParagraphGaps = false
    var writingCaret: (offset: Int, top: CGFloat)?
    var focusObjectGap: ((CGPoint) -> Bool)?
    var navigateObjectGap: ((Bool) -> Bool)?
    var startWriting: ((String) -> Bool)?
    // UIKeyInput.insertText can reach textStorage without calling the delegate.
    // Only suppress a matching delegate echo inside the same synchronous call.
    fileprivate private(set) var forwardedKey: (range: NSRange, text: String)?

    override func insertText(_ text: String) {
        if writingCaret != nil, markedTextRange == nil, !text.isEmpty {
            _ = startWriting?(text)
            return
        }
        let range = selectedRange
        guard let coordinator = delegate as? TextDocRichTextView.Coordinator,
              coordinator.parent.projectsPages, isEditable, markedTextRange == nil,
              range.length == 0, range.location <= textStorage.length,
              text.utf16.count == 1, text.first?.isNewline == false else {
            super.insertText(text)
            return
        }
        guard coordinator.textView(self, shouldChangeTextIn: range, replacementText: text) else { return }
        let previous = forwardedKey
        forwardedKey = (range, text)
        defer { forwardedKey = previous }
        super.insertText(text)
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        // Move off the object before UIKit starts composition. All marked
        // characters and selection changes remain owned by the input method.
        if writingCaret != nil, markedTextRange == nil, markedText?.isEmpty == false,
           startWriting?("") != true { return }
        super.setMarkedText(markedText, selectedRange: selectedRange)
    }

    override func deleteBackward() {
        if writingCaret != nil, markedTextRange == nil, navigateObjectGap?(false) == true { return }
        super.deleteBackward()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.count == 1, let key = presses.first?.key, key.modifierFlags.isEmpty,
           !isSlashMenuOpen, markedTextRange == nil, isEditable, selectedRange.length == 0,
           key.keyCode == .keyboardDownArrow || key.keyCode == .keyboardUpArrow,
           navigateObjectGap?(key.keyCode == .keyboardDownArrow) == true { return }
        super.pressesBegan(presses, with: event)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if let sheets = (textContainer as? DocsSheetContainer)?.sheets, !sheets.accepts(point.y) { return false }
        return super.point(inside: point, with: event)
    }

    override func caretRect(for position: UITextPosition) -> CGRect {
        let native = super.caretRect(for: position)
        if let writingCaret, offset(from: beginningOfDocument, to: position) == writingCaret.offset {
            let y = (textContainer as? DocsSheetContainer)?.sheets?.start(writingCaret.top, height: native.height)
                ?? writingCaret.top
            return CGRect(x: textContainerInset.left + textContainer.lineFragmentPadding, y: y,
                          width: max(2, native.width), height: max(1, native.height))
        }
        if let sheets = (textContainer as? DocsSheetContainer)?.sheets, !native.isEmpty {
            return native.offsetBy(dx: 0, dy: sheets.start(native.minY, height: native.height) - native.minY)
        }
        guard reservesParagraphGaps else { return native }
        return DocsTextBoundaries.caret(native, at: offset(from: beginningOfDocument, to: position), in: self)
    }

    var onBodyAction: ((DocsBodyAction) -> Bool)?
    var onStyle: ((TextDocFormatCommand, DocsFormat?) -> Void)?
    let focusLines = CAShapeLayer()
    var onShortcut: ((TextNoteShortcut) -> Void)?
    var onQuickOpen: (() -> Void)?
    var onQuickEntry: (() -> Void)?
    var finishEmoji: ((UUID, String?) -> Void)?
    var finishMention: ((UUID, UUID?) -> Bool)?
    var mentionKeys: (() -> (canConfirm: Bool, handle: (String) -> Void)?)?
    var replaceTag: ((DocsTagEdit, String) -> Bool)?
    var writingFocus = false
    var closeFloatingRail: (() -> Void)?
    var onHardwareUndo: (() -> Void)?
    var onHardwareRedo: (() -> Void)?
    var isReadOnly: Bool = false
    var isSlashMenuOpen: Bool = false
    var onSlashMoveSelection: ((Int) -> Void)?
    var onSlashConfirm: (() -> Void)?
    var onSlashDismiss: (() -> Void)?

    // Suppress UIKit's built-in block-coalescing undo manager so Coordinator's
    // word-boundary snapshot stack is the single source of truth for Undo/Redo.
    override var undoManager: UndoManager? { nil }

    override var keyCommands: [UIKeyCommand]? {
        let undoCmd = UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(handleHardwareUndo))
        undoCmd.wantsPriorityOverSystemBehavior = true
        let redoCmd = UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(handleHardwareRedo))
        redoCmd.wantsPriorityOverSystemBehavior = true
        let redoCmdY = UIKeyCommand(input: "y", modifierFlags: .command, action: #selector(handleHardwareRedo))
        redoCmdY.wantsPriorityOverSystemBehavior = true
        var commands: [UIKeyCommand] = []
        if !isSlashMenuOpen && markedTextRange == nil {
            if onQuickOpen != nil {
                let open = UIKeyCommand(input: "o", modifierFlags: .command, action: #selector(openQuickPalette))
                open.discoverabilityTitle = "Quick Open"
                commands.append(open)
                if !isReadOnly, onQuickEntry != nil {
                    let entry = UIKeyCommand(input: "e", modifierFlags: [.command, .shift], action: #selector(openQuickEntry))
                    entry.discoverabilityTitle = "Quick Entry"
                    commands.append(entry)
                }
            }
            for item in TextNoteShortcut.allCases where item.allowed(readOnly: isReadOnly) {
                let key = UIKeyCommand(input: item.rawValue, modifierFlags: [.control, .command],
                                       action: #selector(handleShortcut(_:)))
                key.discoverabilityTitle = item.title
                commands.append(key)
            }
            if !isReadOnly {
                for input in ["[", "]"] {
                    let key = UIKeyCommand(input: input, modifierFlags: .command, action: #selector(indentText(_:)))
                    key.discoverabilityTitle = input == "[" ? "Outdent" : "Indent"
                    commands.append(key)
                }
            }
            if !isReadOnly, isFirstResponder, let menu = mentionKeys?() {
                var inputs = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputEscape]
                // Ordinary Return stays native until a result is explicitly highlighted.
                if menu.canConfirm { inputs.append("\r") }
                for input in inputs {
                    let key = UIKeyCommand(input: input, modifierFlags: [], action: #selector(mentionKey(_:)))
                    key.wantsPriorityOverSystemBehavior = true
                    commands.append(key)
                }
            } else if closeFloatingRail != nil {
                let exit = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(dismissFloatingRail))
                exit.discoverabilityTitle = "Close Sidebar"
                commands.append(exit)
            } else if writingFocus && !isReadOnly {
                let exit = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(exitFocus))
                exit.discoverabilityTitle = "Exit Focus"
                commands.append(exit)
            }
        }
        if isSlashMenuOpen && !isReadOnly && markedTextRange == nil {
            let downCmd = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleSlashDown))
            downCmd.wantsPriorityOverSystemBehavior = true
            let upCmd = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleSlashUp))
            upCmd.wantsPriorityOverSystemBehavior = true
            let enterCmd = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleSlashConfirm))
            enterCmd.wantsPriorityOverSystemBehavior = true
            let escCmd = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleSlashDismiss))
            escCmd.wantsPriorityOverSystemBehavior = true
            commands.append(contentsOf: [downCmd, upCmd, enterCmd, escCmd])
        }
        if !isReadOnly && markedTextRange == nil {
            commands.append(contentsOf: [undoCmd, redoCmd, redoCmdY])
        }
        return commands + (super.keyCommands ?? [])
    }

    @objc private func indentText(_ key: UIKeyCommand) {
        guard !isReadOnly, !isSlashMenuOpen, markedTextRange == nil, isFirstResponder else { return }
        onStyle?(.indent(key.input == "[" ? -1 : 1), nil)
    }

    // A cached command can be delivered after the other pane takes focus.
    @objc private func handleShortcut(_ key: UIKeyCommand) {
        guard isFirstResponder, markedTextRange == nil, !isSlashMenuOpen, let input = key.input,
              let item = TextNoteShortcut(rawValue: input), item.allowed(readOnly: isReadOnly) else { return }
        onShortcut?(item)
    }

    @objc private func openQuickEntry() {
        guard isFirstResponder, !isReadOnly, markedTextRange == nil, !isSlashMenuOpen else { return }
        onQuickEntry?()
    }

    @objc private func openQuickPalette() {
        guard isFirstResponder, markedTextRange == nil, !isSlashMenuOpen else { return }
        onQuickOpen?()
    }

    @objc private func dismissFloatingRail() {
        guard isFirstResponder, !isSlashMenuOpen, markedTextRange == nil else { return }
        closeFloatingRail?()
    }

    @objc private func exitFocus() {
        guard isFirstResponder, writingFocus, !isReadOnly, !isSlashMenuOpen, markedTextRange == nil else { return }
        onShortcut?(.focus)
    }

    @objc private func handleHardwareUndo() {
        guard isFirstResponder, !isReadOnly, markedTextRange == nil else { return }
        onHardwareUndo?()
    }

    @objc private func handleHardwareRedo() {
        guard isFirstResponder, !isReadOnly, markedTextRange == nil else { return }
        onHardwareRedo?()
    }

    @objc private func mentionKey(_ key: UIKeyCommand) {
        guard isFirstResponder, !isSlashMenuOpen, !isReadOnly, markedTextRange == nil,
              let input = key.input, let menu = mentionKeys?() else { return }
        menu.handle(input)
    }

    @objc private func handleSlashDown() {
        guard isFirstResponder, isSlashMenuOpen, !isReadOnly, markedTextRange == nil else { return }
        onSlashMoveSelection?(1)
    }

    @objc private func handleSlashUp() {
        guard isFirstResponder, isSlashMenuOpen, !isReadOnly, markedTextRange == nil else { return }
        onSlashMoveSelection?(-1)
    }

    @objc private func handleSlashConfirm() {
        guard isFirstResponder, isSlashMenuOpen, !isReadOnly, markedTextRange == nil else { return }
        onSlashConfirm?()
    }

    @objc private func handleSlashDismiss() {
        guard isFirstResponder, isSlashMenuOpen, !isReadOnly, markedTextRange == nil else { return }
        onSlashDismiss?()
    }
}

/// Purely-visual highlight strip for the Text Document find bar. iOS exposes no `NSLayoutManager`
/// temporary-attribute API (those members live on AppKit only), so match highlights are painted
/// here instead: translucent rounded rects derived from the layout manager's glyph rects. Because
/// nothing is written to the text storage, search styling can never be serialized into saved RTF.
private final class TextDocSearchHighlightOverlay: UIView {
    var matches: [(range: NSRange, isActive: Bool)] = [] {
        didSet { setNeedsDisplay() }
    }
    weak var textView: UITextView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Never intercept touches: the text view underneath must keep full editing/selection control.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    override func draw(_ rect: CGRect) {
        guard let tv = textView, !matches.isEmpty else { return }
        let lm = tv.layoutManager
        let tc = tv.textContainer
        let inset = tv.textContainerInset
        for match in matches {
            guard match.range.length > 0, NSMaxRange(match.range) <= tv.textStorage.length else { continue }
            let glyphRange = lm.glyphRange(forCharacterRange: match.range, actualCharacterRange: nil)
            let fill = match.isActive
                ? UIColor.systemOrange.withAlphaComponent(0.55)
                : UIColor.systemYellow.withAlphaComponent(0.40)
            lm.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: tc
            ) { enclosing, _ in
                let r = enclosing.offsetBy(dx: inset.left, dy: inset.top).insetBy(dx: -1.5, dy: -1.0)
                fill.setFill()
                UIBezierPath(roundedRect: r, cornerRadius: 3).fill()
            }
        }
    }
}

@MainActor
enum TextBlockRTF {
    static func restoreDividers(in mutable: NSMutableAttributedString, isDark: Bool, width: CGFloat) {
        let markers = DocsRule.allCases.map { ($0.token, $0) } + [("────────────────────────", DocsRule.regular)]
        for (marker, rule) in markers {
            while true {
                let ns = mutable.string as NSString
                let found = ns.range(of: marker)
                guard found.location != NSNotFound else { break }
                let att = VeritasDividerAttachment(isDark: isDark, width: width, rule: rule)
                let attStr = NSMutableAttributedString(attachment: att)
                attStr.addAttributes([.font: UIFont.systemFont(ofSize: 15.5, weight: .regular)], range: NSRange(location: 0, length: attStr.length))
                mutable.replaceCharacters(in: found, with: attStr)
            }
        }
    }
    static func prepare(_ attr: NSAttributedString) -> (NSMutableAttributedString, String) {
        let rtfCopy = NSMutableAttributedString(attributedString: attr)
        var dividerRanges: [(NSRange, DocsRule)] = []
        rtfCopy.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rtfCopy.length), options: []) { val, rng, _ in
            if let item = val as? VeritasDividerAttachment {
                dividerRanges.append((rng, item.rule))
            }
        }
        for (rng, rule) in dividerRanges.reversed() {
            rtfCopy.replaceCharacters(
                in: rng,
                with: NSAttributedString(
                    string: rule.token,
                    attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.tertiaryLabel]
                )
            )
        }
        let plain = DocsRule.plain(rtfCopy.string)
        return (rtfCopy, plain)
    }

    static func applying(_ plan: TextBlockPlan, rich: NSAttributedString, to note: VeritasDocument,
                         foreground: UIColor) throws -> VeritasDocument {
        let rendered = try plan.render(rich, noteID: note.id, linkKey: .link) { string, kind in
            let font = kind == .paragraph ? UIFont.systemFont(ofSize: 15.5) : UIFont.boldSystemFont(ofSize: 22)
            return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: foreground])
        }
        let updated = try plan.applying(to: note, rendered: rendered.string)
        // A block-level duplicate can include an anchored grid. Its cell pages
        // may live outside the copied paragraph span. Clone those roots too.
        guard updated.tables.count > note.tables.count else { return try saving(rendered, into: updated) }
        let originalTables = Set(note.tables.map(\.id))
        let originals = Set(plan.original.blocks.filter { $0.kind == .page }.map(\.id))
        var edit = DocsCellPageEdit(note: updated, rich: rendered)
        for (t, table) in updated.tables.enumerated() where !originalTables.contains(table.id) {
            for (c, cell) in table.cells.enumerated() {
                guard let id = cell.docsPageID, originals.contains(id) else { continue }
                let newID = try edit.clone(id)
                edit.note.tables[t].cells[c].docsPageID = newID
            }
        }
        return try saving(edit.rich, into: edit.note)
    }

    static func insert(_ source: VeritasDocument, at target: TextBlockSnapshot, into destination: VeritasDocument,
                       dark: Bool, width: CGFloat, replacingBlank: UUID? = nil) throws -> (note: VeritasDocument, first: UUID) {
        guard target.noteID == destination.id else { throw TextBlockError.stale }
        let body: NSMutableAttributedString
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.5),
            .foregroundColor: dark ? UIColor(white: 0.93, alpha: 1) : UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)]
        if let data = source.richBodyRTFData {
            let rich = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil)
            body = NSMutableAttributedString(attributedString: rich)
            restoreDividers(in: body, isDark: dark, width: width)
        } else {
            body = NSMutableAttributedString(string: source.richBodyPlainText, attributes: attrs)
            if source.textBlocks?.first?.kind == .section {
                body.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 22), range: TextBlockIndex(body.string).range(0))
            }
        }
        let copy = try TextBlockTemplate(source: source, body: body, destination: destination, rich: target.rich,
                                         index: target.index, caret: target.offset,
                                         separator: NSAttributedString(string: "\n", attributes: attrs), linkKey: .link,
                                         replacingBlank: replacingBlank)
        return (try saving(copy.content, into: copy.note), copy.first)
    }

    static func saving(_ rendered: NSAttributedString, into note: VeritasDocument) throws -> VeritasDocument {
        var updated = note
        let (body, plain) = prepare(rendered)
        updated.richBodyRTFData = try body.data(from: NSRange(location: 0, length: body.length),
                                              documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        updated.richBodyPlainText = plain
        DocsCellPages.sync(&updated)
        updated.modifiedAt = Date()
        return updated
    }
}

/// A published insertion must decode to the same paragraphs, including empty
/// children. TextBlockIndex otherwise silently repairs invalid metadata with new IDs.
@MainActor
struct DocsInsertionBody {
    let rich: NSAttributedString
    let index: TextBlockIndex
    let data: Data
    let plain: String

    /// Finish Style → Page/Card in the parent before the single persistence and Undo transaction.
    func continuation(after page: UUID, in note: inout VeritasDocument, foreground: UIColor) throws -> UUID {
        guard note.textBlocks == index.blocks, note.richBodyRTFData == data,
              let row = index.blocks.firstIndex(where: { $0.id == page }),
              index.blocks[row].kind == .page else { throw TextBlockError.stale }
        let next = index.end(of: row)
        if index.blocks.indices.contains(next) {
            let block = index.blocks[next]
            if block.depth == index.blocks[row].depth, block.kind == .paragraph,
               block.content == nil, block.task == nil,
               (rich.string as NSString).substring(with: index.range(next)).trimmingCharacters(in: .newlines).isEmpty {
                return block.id
            }
        }
        let plan = try TextBlockPlan(index, first: page, action: .emptySibling)
        note = try TextBlockRTF.applying(plan, rich: rich, to: note, foreground: foreground)
        return plan.destinationID
    }

    init(_ note: VeritasDocument, focus: UUID?, caret: Int, dark: Bool, width: CGFloat) throws {
        guard let data = note.richBodyRTFData, let blocks = note.textBlocks,
              let decoded = try? NSMutableAttributedString(data: data,
                  options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
              DocsRule.plain(decoded.string) == note.richBodyPlainText
        else { throw TextBlockError.cannotSave }
        TextBlockRTF.restoreDividers(in: decoded, isDark: dark, width: width)
        let index = TextBlockIndex(decoded.string, saved: blocks)
        guard index.blocks == blocks else { throw TextBlockError.cannotSave }
        if let focus {
            guard index.location(of: focus) != nil else { throw TextBlockError.stale }
        } else if !(0...decoded.length).contains(caret) {
            throw TextBlockError.stale
        }
        self.data = data
        self.plain = note.richBodyPlainText
        self.rich = decoded
        self.index = index
    }
}

/// Only an exact publication may consume a verified edit. A rejected SwiftUI pass
/// must leave the nonce, caret, history and pending candidate available to its successor.
@MainActor
struct DocsBodyInstallation {
    let operation: UUID
    let owner: UUID
    let revision: Int
    let body: DocsInsertionBody
    let anchors: [UUID: Int]

    func rejection(owner: UUID, revision: Int, data: Data?, plain: String,
                   blocks: [TextBlock]?, anchors: [UUID: Int]) -> DocsBodyContext.Rejection? {
        guard self.owner == owner else { return .owner }
        guard self.revision == revision else { return .revision }
        guard body.data == data else { return .data }
        guard body.plain.utf16.elementsEqual(plain.utf16) else { return .plain }
        guard body.index.blocks == blocks else { return .blocks }
        guard self.anchors == anchors else { return .anchors }
        return nil
    }

    func accepts(_ storage: NSAttributedString, operation: UUID?, active: Bool) -> Bool {
        active && self.operation == operation && body.rich.string.utf16.elementsEqual(storage.string.utf16)
    }
}

private final class TextDocCoordinatorFlushBox {
    var reflowGate = DocsDirectReflowGate()
    let imageDrag = DocsDragLease()
    let tableDrag = DocsDragLease()
    let rangeDrag = DocsDragLease()
    weak var activeView: UITextView?
    var mount = UUID()
    var revealTyping: (() -> Void)?
    var viewportEpoch = 0
    var breakAnimator: UIViewPropertyAnimator?
    var literalSlash: (owner: UUID, revision: Int, route: DocsPageRoute, location: Int)?
    enum Panel { case find, formatting, preview }
    var keyboardReturn: (panel: Panel, owner: UUID, origin: DocsInsertionOrigin, revision: Int, range: NSRange)?
    var submitting = false
    var latestCommand = 0
    var pendingBody: DocsBodyInstallation?
    var hasCaret: (() -> Bool)?
    var endBodyEditing: (() -> Bool)?
    var insertedCaret: (UUID, Int, Int)?
    var currentSelection: (() -> NSRange?)?
    var focusAfter: ((UUID) -> Bool)?
    var focusPageEnd: ((UUID) -> Bool)?
    var boundary: (() -> DocsWritingBoundary?)?
    var performInsert: ((TextDocFormatCommand, TextDocSlashState?) throws -> Void)?
    var blocks: (() -> [TextBlock]?)?
    var snapshot: (() -> TextBlockSnapshot?)?
    var flush: (() -> Void)?
    var pinnedJump: DocsPinnedJump?
    var capturePin: (() -> Void)?
    var restorePosition: (DocsPagePosition, DocsPageRoute)?
    var navigationEdit: (() -> Int)?
    var restoreTag: DocsTagLocation?
    var flushForNavigation: (() -> Bool)?
    var endEditGroup: (() -> Void)?
    var pendingCell: (token: UUID, note: VeritasDocument, table: UUID, cell: VeritasTableCell)?
    var limitHistory: ((Bool, Int) -> Void)?
    var undoCosts: [Int] = []
    var redoCosts: [Int] = []
    var moveTextHistory: ((Bool, UUID, Int) -> Bool)?
    var discardTextRedo: (() -> Void)?
    var initialTextUndoStack: [TextDocUndoSnapshot] = []
    var initialTextRedoStack: [TextDocUndoSnapshot] = []
    var exportTextUndoStacks: (() -> ([TextDocUndoSnapshot], [TextDocUndoSnapshot]))?
    var restoreTextUndoStacks: (([TextDocUndoSnapshot], [TextDocUndoSnapshot]) -> Void)?
}

private struct TextDocRichTextView: UIViewRepresentable {
    let noteID: UUID
    let insertionObserver: DocsInsertionObserver?
    let swipeZoom: CGFloat
    let isCurrent: (UUID, Int) -> Bool
    let currentRoute: () -> DocsPageRoute
    let retryInstallation: Int
    let reportFailure: (UUID) -> Void
    let publishedBody: (Data?, String, [TextBlock]?) -> Bool
    let textBlocks: [TextBlock]?
    let jump: TextBlockJump?
    let currentJump: (UUID) -> Bool
    let didJump: (UUID, CGFloat?) -> Void
    let editingPageJump: UUID?
    let returningPageJump: UUID?
    let supersededEntry: (UUID) -> Void
    let supersededBreak: (UUID) -> Void
    let rtfData: Data?
    let plainText: String
    let isPaperDark: Bool
    let pageStyle: TextPageStyle?
    let searchQuery: String
    let findOptions: DocsFindOptions
    let columnWidth: CGFloat
    let sheets: DocsSheetGeometry?
    var firstSheetHeader: CGFloat = 0
    let viewportKeyboard: CGRect?
    let paperInkBackground: UIColor
    let styleSelectionChanged: (NSRange) -> Void
    let mayRevealTyping: () -> Bool
    /// Reading view mode: read-only, but selection/copy stay enabled.
    let isReadOnly: Bool
    let spaceParagraphs: Bool
    let folded: Set<UUID>
    let route: DocsPageRoute
    let projectsPages: Bool
    @Binding var pageRows: [DocsPageRow]
    @Binding var hiddenObjects: Set<UUID>
    @Binding var sectionGuides: [DocsSectionGuide]
    let pageImages: [UUID: String]
    let pageTableIDs: Set<UUID>
    let pageMediaOwners: Set<UUID>
    let revealBlock: (UUID) -> Void
    let insertAfterSection: (UUID) -> Void
    let liftEmptyChild: (UUID) -> Void
    let warn: (DocsEditWarning) -> Void
    let insertBlank: (DocsTextBoundaries.Gap?, Bool) -> Bool
    /// Floating exclusions. The coordinator lays out anchored objects separately.
    let exclusionRects: [CGRect]
    let anchoredObjects: [TextDocAnchoredObject]
    let collectionOffsets: [UUID: Int]
    @Binding var anchoredYById: [UUID: CGFloat]
    @Binding var anchorRequests: [TextDocAnchorRequest]
    @Binding var resolvedAnchorIndices: [UUID: Int]
    @Binding var pendingSearchCommand: TextDocSearchCommand?
    let searchCommandNonce: Int
    @Binding var bodySearchMatches: [TextDocBodyMatch]
    @Binding var activeBodyMatchIndex: Int
    @Binding var caretCharLocation: Int
    let commandNonce: Int
    let commandIsCurrent: Bool
    let externalDocumentUndoNonce: Int
    let flushBox: TextDocCoordinatorFlushBox
    @Binding var pendingCommand: TextDocFormatCommand?
    @Binding var styleSnapshot: TextDocStyleSnapshot
    @Binding var measuredHeight: CGFloat
    @Binding var canUndo: Bool
    @Binding var canRedo: Bool
    @Binding var headings: [TextDocHeadingItem]
    @Binding var slashState: TextDocSlashState?
    @Binding var cursorY: CGFloat
    @Binding var activeRowRect: CGRect
    @Binding var selectedTextForLink: String
    let twoFingerUndoEnabled: Bool
    let threeFingerRedoEnabled: Bool
    let isSlashMenuOpen: Bool
    let slashEnabled: Bool
    let writingFocus: Bool
    let closeFloatingRail: (() -> Void)?
    let allowBlockSwipe: Bool
    let directSelectionID: () -> UUID?
    let reflowSelection: (UITextView, UUID, CGFloat, [UUID: CGFloat], Bool) -> Void
    @Binding var bodyFocused: Bool
    let selectBlock: (Int) -> Void
    let nativeMerge: (NSRange) -> (() -> Void)?
    let beginDirectSwipe: (Int) -> DocsDirectLayout?
    let updateDirectSelection: (Set<UUID>) -> Void
    let finishDirectSwipe: (Set<UUID>, Bool) -> Void
    let onShortcut: (TextNoteShortcut) -> Void
    let quickEligible: Bool
    let activeQuickPane: () -> Bool
    let onQuickOpen: () -> Void
    let onQuickEntry: () -> Void
    let onEmoji: (DocsEmojiMenu?) -> Void
    let onMention: (DocsMentionQuery?) -> Void
    let onTag: (DocsTagEdit?) -> Void
    let hasOppositeSplitPane: Bool
    let finishCellHistory: () -> Void
    let onTextUndoPushed: () -> Void
    let onTextUndoTrimmed: (Int) -> Void
    let onTriggerTwoFingerUndo: () -> Void
    let onTriggerThreeFingerRedo: () -> Void
    let onTypedBlock: (DocsTypedBlock) -> Void
    let onSlashMoveSelection: (Int) -> Void
    let onSlashConfirmSelection: () -> Void
    let onSlashDismiss: () -> Void
    let onCopyTextExcerpt: (String) -> Void
    let onSendTextExcerptToSplit: (String) -> Void
    let onRequestAddLinkFromMenu: (String) -> Void
    let onTapLinkURL: (URL, Int) -> Void
    let onTapBackground: () -> Bool
    let onCommitEdit: (String, Data?, [TextBlock], [UUID: Int]?) -> Void

    private var defaultForeground: UIColor {
        if let custom = pageStyle?.textColorHex.flatMap({ DocsPageLayout.uiColor(hex: $0) }) {
            return custom
        }
        return DocsWritingPalette.defaultInk(dark: isPaperDark)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let storage = NSTextStorage()
        let manager = DocsFlowManager()
        storage.addLayoutManager(manager)
        let container = DocsSheetContainer(size: CGSize(width: columnWidth, height: .greatestFiniteMagnitude))
        container.sheets = sheets
        container.insetTop = 6 + firstSheetHeader
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        let tv = WordUndoTextView(frame: .zero, textContainer: container)
        tv.flowStorage = storage
        manager.inlineMath = { [weak tv, weak coordinator = context.coordinator] visible in
            guard let tv, let coordinator, coordinator.parent.projectsPages,
                  coordinator.parent.searchQuery.isEmpty, tv.markedTextRange == nil,
                  coordinator.blockIndex.length == tv.textStorage.length else { return [] }
            let selection = tv.isFirstResponder || tv.selectedRange.length > 0 ? tv.selectedRange : nil
            return DocsInlineMath.candidates(tv.textStorage, index: coordinator.blockIndex,
                                             visible: visible, selection: selection)
        }
        tv.reservesParagraphGaps = spaceParagraphs
        flushBox.mount = UUID()
        flushBox.literalSlash = nil
        flushBox.keyboardReturn = nil
        flushBox.activeView = tv
        flushBox.revealTyping = { [weak tv, weak c = context.coordinator] in
            if let tv { c?.scheduleViewport(tv, keyboardOnly: true) }
        }
        tv.delegate = context.coordinator
        if projectsPages {
            tv.pasteDelegate = context.coordinator
            tv.capturePaste = { [weak tv, weak c = context.coordinator] match in
                guard let tv, let c else { return false }
                return c.capturePaste(in: tv, match: match)
            }
        }
        tv.layoutManager.delegate = context.coordinator
        tv.onBodyAction = { [weak coordinator = context.coordinator] in coordinator?.bodyAction($0) ?? false }
        tv.layer.addSublayer(tv.focusLines)
        tv.onStyle = { [weak tv, weak coordinator = context.coordinator] command, copied in
            guard let tv, let coordinator, tv.markedTextRange == nil, tv.isEditable,
                  !coordinator.parent.isReadOnly, coordinator.canEditVisibleSelection(tv.selectedRange),
                  coordinator.owns(tv, coordinator.parent.noteID, coordinator.parent.externalDocumentUndoNonce) else { return }
            if coordinator.parent.projectsPages, coordinator.currentBoundary() == nil,
               let range = DocsStyleScope.headingRange(tv.selectedRange, in: tv.textStorage, command: command),
               coordinator.canEditVisibleSelection(range) {
                coordinator.executeResolved(command, on: tv, copied: copied, heading: range)
            } else {
                coordinator.execute(command, on: tv, copied: copied)
            }
        }
        context.coordinator.installBodyActions(on: tv)
        tv.isScrollEnabled = false
        tv.isEditable = !isReadOnly
        tv.isReadOnly = isReadOnly
        tv.isSelectable = true
        tv.accessibilityLabel = "Text Note body"
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(
            top: 6 + firstSheetHeader,
            left: 0,
            bottom: 160,
            right: DocsActiveRowGeometry.trailingReserve(columnWidth: columnWidth, zoom: swipeZoom, enabled: projectsPages && !isReadOnly)
        )
        tv.textContainer.lineFragmentPadding = 0
        tv.allowsEditingTextAttributes = true
        tv.inputAssistantItem.leadingBarButtonGroups = []
        tv.inputAssistantItem.trailingBarButtonGroups = []
        tv.linkTextAttributes = [
            .foregroundColor: UIColor.systemBlue,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.writingFocus = writingFocus
        tv.closeFloatingRail = closeFloatingRail
        flushBox.navigationEdit = { [weak coordinatorRef = context.coordinator] in coordinatorRef?.bodyEdit ?? 0 }
        flushBox.flushForNavigation = { [weak coordinatorRef = context.coordinator, weak tv] in
            guard let coordinatorRef, let tv else { return false }
            return coordinatorRef.flushForNavigation(tv)
        }
        tv.onShortcut = { [weak coordinator = context.coordinator] command in
            coordinator?.parent.onShortcut(command)
        }
        tv.onHardwareUndo = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onTriggerTwoFingerUndo()
        }
        tv.onHardwareRedo = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onTriggerThreeFingerRedo()
        }
        tv.isSlashMenuOpen = isSlashMenuOpen
        tv.onSlashMoveSelection = { [weak coordinator = context.coordinator] delta in
            coordinator?.parent.onSlashMoveSelection(delta)
        }
        tv.onSlashConfirm = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSlashConfirmSelection()
        }
        tv.onSlashDismiss = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSlashDismiss()
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTextTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        tv.addGestureRecognizer(tap)

        let gapTap = DocsGapTap(target: context.coordinator, action: #selector(Coordinator.insertAtGap(_:)))
        gapTap.numberOfTapsRequired = 2
        gapTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                    NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        gapTap.delaysTouchesEnded = false
        gapTap.cancelsTouchesInView = false
        gapTap.resolve = { [weak coordinator = context.coordinator] in coordinator?.gapTarget(at: $0) }
        gapTap.delegate = context.coordinator
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.interruptBlockSwipe),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(gapTap, selector: #selector(DocsGapTap.interrupt),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        tv.addGestureRecognizer(gapTap)

        let blockSwipe = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swipeBlock(_:)))
        blockSwipe.maximumNumberOfTouches = 1
        blockSwipe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        blockSwipe.delegate = context.coordinator
        context.coordinator.blockSwipe = blockSwipe
        tv.addGestureRecognizer(blockSwipe)

        let undo2 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTwoFingerUndo))
        undo2.numberOfTouchesRequired = 2
        undo2.cancelsTouchesInView = true
        tv.addGestureRecognizer(undo2)

        let redo3 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleThreeFingerRedo))
        redo3.numberOfTouchesRequired = 3
        redo3.cancelsTouchesInView = true
        tv.addGestureRecognizer(redo3)

        let quick = DocsQuickTap(target: context.coordinator, action: #selector(Coordinator.openQuick))
        quick.cancelsTouchesInView = false
        quick.delaysTouchesEnded = false
        quick.isEnabled = projectsPages
        quick.eligible = { [weak coordinator = context.coordinator] in
            guard let coordinator else { return false }
            return coordinator.canOpenQuick && coordinator.parent.activeQuickPane()
        }
        NotificationCenter.default.addObserver(quick, selector: #selector(DocsQuickTap.interrupt),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        tv.addGestureRecognizer(quick)
        context.coordinator.quickTap = quick
        undo2.require(toFail: quick)
        redo3.require(toFail: quick)
        tv.mentionKeys = { [weak coordinator = context.coordinator, weak tv] in
            guard let coordinator, let tv else { return nil }
            if let emoji = coordinator.currentEmoji(in: tv) {
                return (emoji.highlighted != nil, { [weak coordinator, weak tv] input in
                    guard let coordinator, let tv else { return }
                    coordinator.emojiKey(input, id: emoji.id, in: tv)
                })
            }
            guard let menu = coordinator.currentMention(in: tv) else { return nil }
            return (menu.highlighted != nil, { [weak coordinator, weak tv] input in
                guard let coordinator, let tv else { return }
                coordinator.mentionKey(input, id: menu.id, in: tv)
            })
        }
        tv.finishEmoji = { [weak coordinator = context.coordinator, weak tv] id, glyph in
            guard let coordinator, let tv else { return }
            coordinator.finishEmoji(id, glyph: glyph, in: tv)
        }
        tv.finishMention = { [weak coordinator = context.coordinator, weak tv] id, destination in
            guard let coordinator, let tv else { return false }
            return coordinator.finishMention(id, destination: destination, in: tv)
        }
        tv.replaceTag = { [weak coordinator = context.coordinator, weak tv] edit, name in
            guard let coordinator, let tv else { return false }
            return coordinator.replaceTag(edit, name: name, in: tv)
        }

        context.coordinator.attachedTextView = tv
        let coordinatorRef = context.coordinator
        tv.focusObjectGap = { [weak coordinatorRef] in coordinatorRef?.focusObjectGap(at: $0) == true }
        tv.navigateObjectGap = { [weak coordinatorRef] in coordinatorRef?.navigateObjectGap(down: $0) == true }
        tv.startWriting = { [weak coordinatorRef, weak tv] text in
            guard let tv, let coordinatorRef else { return false }
            return coordinatorRef.beginWriting(text, in: tv)
        }
        flushBox.focusAfter = { [weak coordinatorRef] in coordinatorRef?.focusAfter($0) == true }
        flushBox.focusPageEnd = { [weak coordinatorRef] in coordinatorRef?.focusPageEnd($0) == true }
        flushBox.boundary = { [weak coordinatorRef] in coordinatorRef?.currentBoundary() }
        flushBox.limitHistory = { [weak coordinatorRef] redo, count in
            coordinatorRef?.retainNewest(redo: redo, count: count)
        }
        flushBox.moveTextHistory = { [weak coordinatorRef, weak tv] redo, owner, revision in
            guard let c = coordinatorRef, let tv, tv.markedTextRange == nil, tv.isEditable,
                  c.owns(tv, owner, revision), c.parent.currentRoute() == c.parent.route else { return false }
            return c.moveHistory(redo: redo, on: tv)
        }
        flushBox.discardTextRedo = { [weak coordinatorRef] in coordinatorRef?.discardRedo() }
        flushBox.currentSelection = { [weak tv] in
            guard let tv, tv.markedTextRange == nil else { return nil }
            return tv.selectedRange
        }
        flushBox.performInsert = { [weak tv, weak coordinatorRef] command, prefix in
            guard let tv, let coordinatorRef else { throw TextBlockError.stale }
            try coordinatorRef.insert(command, prefix: prefix, in: tv)
        }
        flushBox.endBodyEditing = { [weak tv] in
            guard let tv, tv.markedTextRange == nil else { return false }
            return !tv.isFirstResponder || tv.resignFirstResponder()
        }
        flushBox.hasCaret = { [weak tv] in tv?.isFirstResponder == true && tv?.markedTextRange == nil }
        flushBox.blocks = { [weak coordinatorRef] in coordinatorRef?.blockIndex.blocks }
        flushBox.snapshot = { [weak coordinatorRef, weak tv] in
            guard let coordinatorRef, let tv, tv.markedTextRange == nil,
                  coordinatorRef.owns(tv, coordinatorRef.parent.noteID, coordinatorRef.parent.externalDocumentUndoNonce)
            else { return nil }
            coordinatorRef.reconcileBlocks(tv.textStorage.string)
            return TextBlockSnapshot(noteID: coordinatorRef.parent.noteID, index: coordinatorRef.blockIndex,
                                     rich: tv.textStorage, caret: tv.selectedRange.location)
        }
        flushBox.endEditGroup = { [weak coordinatorRef] in coordinatorRef?.endEditGroup() }
        flushBox.flush = { [weak coordinatorRef, weak tv] in
            guard let coordinatorRef, let tv else { return }
            coordinatorRef.flushPendingCommitIfNeeded(from: tv)
        }
        flushBox.capturePin = { [weak coordinatorRef, weak tv] in
            guard let coordinatorRef, let tv else { return }
            coordinatorRef.capturePinnedScreenPosition(in: tv)
        }
        flushBox.exportTextUndoStacks = { [weak coordinatorRef] in
            coordinatorRef?.exportedUndoStacks() ?? ([], [])
        }
        flushBox.restoreTextUndoStacks = { [weak coordinatorRef, weak tv] undo, redo in
            coordinatorRef?.restoreUndoStacks(undo: undo, redo: redo, tv: tv)
        }
        if !flushBox.initialTextUndoStack.isEmpty || !flushBox.initialTextRedoStack.isEmpty {
            context.coordinator.restoreUndoStacks(
                undo: flushBox.initialTextUndoStack,
                redo: flushBox.initialTextRedoStack,
                tv: tv
            )
        }
        let loaded = acceptsUpdate(tv, coordinatorRef) && loadInitialAttributedText(into: tv, coordinator: coordinatorRef)
        NotificationCenter.default.addObserver(coordinatorRef, selector: #selector(Coordinator.trackTextEdit(_:)),
                                               name: NSTextStorage.didProcessEditingNotification, object: tv.textStorage)
        if loaded { coordinatorRef.recomputeHeightAndHeadings(for: tv) }
        DispatchQueue.main.async { [weak coordinatorRef, weak tv] in
            guard let coordinatorRef, let tv, coordinatorRef.owns(tv, noteID, externalDocumentUndoNonce),
                  coordinatorRef.parent.route == route, currentRoute() == route else { return }
            coordinatorRef.recomputeHeightAndHeadings(for: tv)
            coordinatorRef.syncUndoRedoState(from: tv, deferToNextRunloop: true)
        }
        return tv
    }

    private func deferInstallation(_ pending: DocsBodyInstallation, _ reason: DocsBodyContext.Rejection,
                                   _ tv: UITextView, _ coordinator: Coordinator) {
        coordinator.observe(.skippedReload, tv, rejection: reason)
        DispatchQueue.main.async { [weak tv, weak coordinator] in
            guard let coordinator, let tv, flushBox.activeView === tv, coordinator.attachedTextView === tv,
                  flushBox.pendingBody?.operation == pending.operation,
                  isCurrent(pending.owner, pending.revision), currentRoute() == route else { return }
            reportFailure(pending.operation)
        }
    }

    private func acceptsUpdate(_ tv: UITextView, _ coordinator: Coordinator) -> Bool {
        guard flushBox.activeView === tv, isCurrent(noteID, externalDocumentUndoNonce),
              currentRoute() == route else { return false }
        if let pending = flushBox.pendingBody,
           let reason = pending.rejection(owner: noteID, revision: externalDocumentUndoNonce, data: rtfData,
                                          plain: plainText, blocks: textBlocks, anchors: collectionOffsets) {
            deferInstallation(pending, reason, tv, coordinator)
            return false
        }
        guard publishedBody(rtfData, plainText, textBlocks) else {
            if let pending = flushBox.pendingBody { deferInstallation(pending, .data, tv, coordinator) }
            return false
        }
        return true
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        // A late render must not rebind even the closures or geometry of the live editor.
        guard acceptsUpdate(tv, context.coordinator) else { return }
        let changedNote = context.coordinator.parent.noteID != noteID
        let previous = context.coordinator.parent.route
        let projectionChanged = previous != route || context.coordinator.parent.projectsPages != projectsPages
        if changedNote || projectionChanged || isReadOnly { context.coordinator.clearBoundary() }
        let manager = tv.layoutManager as? DocsFlowManager
        manager?.foldView = tv
        let movesPages = !changedNote && projectsPages && context.coordinator.parent.projectsPages &&
            !UIAccessibility.isReduceMotionEnabled && tv.window != nil
        if !movesPages { manager?.endFold() }
        if !movesPages || previous.current != route.current {
            DocsPageMotion.apply(to: tv, previous: previous, next: route, enabled: movesPages)
        }
        if previous != route && movesPages {
            let changed = route.folded.symmetricDifference(previous.folded)
            if route.current == previous.current, changed.count == 1, let id = changed.first {
                manager?.prepareFold(id, index: context.coordinator.blockIndex)
            } else {
                manager?.endFold()
            }
        }
        let sheetsChanged = context.coordinator.parent.sheets != sheets ||
            context.coordinator.parent.firstSheetHeader != firstSheetHeader
        (tv.textContainer as? DocsSheetContainer)?.insetTop = 6 + firstSheetHeader
        let spacingChanged = context.coordinator.parent.spaceParagraphs != spaceParagraphs || projectionChanged || sheetsChanged
        let actionsChanged = context.coordinator.parent.allowBlockSwipe != allowBlockSwipe
        let widthChanged = context.coordinator.parent.columnWidth != columnWidth
        if widthChanged && !projectionChanged && !changedNote {
            context.coordinator.scheduleViewport(tv, newWidth: columnWidth)
        }
        (tv.textContainer as? DocsSheetContainer)?.sheets = sheets
        let prevPageStyle = context.coordinator.parent.pageStyle
        let styleChanged = prevPageStyle != pageStyle
        context.coordinator.parent = self
        context.coordinator.attachedTextView = tv
        let coordinatorRef = context.coordinator
        if actionsChanged { coordinatorRef.installBodyActions(on: tv) }
        if spacingChanged {
            (tv as? WordUndoTextView)?.reservesParagraphGaps = spaceParagraphs
            tv.layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: tv.textStorage.length),
                                              actualCharacterRange: nil)
        }
        flushBox.flush = { [weak coordinatorRef, weak tv] in
            guard let coordinatorRef, let tv else { return }
            coordinatorRef.flushPendingCommitIfNeeded(from: tv)
        }
        flushBox.capturePin = { [weak coordinatorRef, weak tv] in
            guard let coordinatorRef, let tv else { return }
            coordinatorRef.capturePinnedScreenPosition(in: tv)
        }
        flushBox.exportTextUndoStacks = { [weak coordinatorRef] in
            coordinatorRef?.exportedUndoStacks() ?? ([], [])
        }
        flushBox.restoreTextUndoStacks = { [weak coordinatorRef, weak tv] undo, redo in
            coordinatorRef?.restoreUndoStacks(undo: undo, redo: redo, tv: tv)
        }
        // Reading mode is read-only: no caret or keyboard, but selection stays available.
        if tv.isEditable == isReadOnly {
            tv.isEditable = !isReadOnly
        }
        let targetRightInset = DocsActiveRowGeometry.trailingReserve(
            columnWidth: columnWidth,
            zoom: swipeZoom,
            enabled: projectsPages && !isReadOnly
        )
        if abs(tv.textContainerInset.right - targetRightInset) > 0.5 || tv.textContainerInset.top != 6 + firstSheetHeader {
            var inset = tv.textContainerInset
            inset.right = targetRightInset
            inset.top = 6 + firstSheetHeader
            tv.textContainerInset = inset
            coordinatorRef.recomputeHeightAndHeadings(for: tv)
        }
        if let wtv = tv as? WordUndoTextView {
            if coordinatorRef.quickTap?.isEnabled != projectsPages {
                coordinatorRef.quickTap?.isEnabled = projectsPages
            }
            if projectsPages && quickEligible {
                wtv.onQuickOpen = { [weak coordinatorRef] in coordinatorRef?.openQuick() }
                wtv.onQuickEntry = { [weak coordinatorRef] in
                    guard let coordinatorRef, coordinatorRef.canOpenQuick else { return }
                    coordinatorRef.parent.onQuickEntry()
                }
            } else {
                wtv.onQuickOpen = nil
                wtv.onQuickEntry = nil
            }
            wtv.isSlashMenuOpen = isSlashMenuOpen
            wtv.isReadOnly = isReadOnly
            wtv.writingFocus = writingFocus
            wtv.closeFloatingRail = closeFloatingRail
        }

        // Install the requested revision before running layout, commands or jumps.
        // Consuming its nonce before loading used to lose a reload on a command pass.
        let external = changedNote || coordinatorRef.lastExternalDocumentUndoNonce != externalDocumentUndoNonce ||
            flushBox.pendingBody != nil
        let refresh = !coordinatorRef.isLocallyEditing && !coordinatorRef.hasPendingAsyncRTFCommit &&
            rtfData != coordinatorRef.lastSavedRTFData
        if external || refresh {
            coordinatorRef.cancelPendingDebouncedWork()
            guard loadInitialAttributedText(into: tv, coordinator: coordinatorRef) else { return }
            coordinatorRef.recomputeHeightAndHeadings(for: tv)
            coordinatorRef.observe(.reload, tv)
        }

        if context.coordinator.lastPaperDark != isPaperDark {
            context.coordinator.lastPaperDark = isPaperDark
            context.coordinator.adaptDefaultForeground(in: tv, isDark: isPaperDark, previous: prevPageStyle)
        } else if styleChanged && tv.markedTextRange == nil &&
                    (prevPageStyle?.textColorHex != pageStyle?.textColorHex ||
                     prevPageStyle?.separatorStyle != pageStyle?.separatorStyle) {
            context.coordinator.adaptDefaultForeground(in: tv, isDark: isPaperDark, previous: prevPageStyle)
        } else if widthChanged {
            VeritasDividerAttachment.refresh(in: tv.textStorage, isDark: isPaperDark,
                                              width: max(220, columnWidth - 4), pageRule: pageStyle?.separatorStyle)
        }

        if styleChanged && tv.markedTextRange == nil && tv.selectedRange.length == 0 {
            let location = tv.selectedRange.location
            let text = tv.textStorage.string as NSString
            if text.length == 0 || (location == text.length && text.hasSuffix("\n")) {
                tv.typingAttributes = DocsPageLayout.body(pageStyle, color: defaultForeground)
            }
        }

        if spacingChanged || widthChanged || context.coordinator.lastExclusionRects != exclusionRects || context.coordinator.lastAnchoredObjects != anchoredObjects {
            context.coordinator.lastExclusionRects = exclusionRects
            context.coordinator.lastAnchoredObjects = anchoredObjects
            context.coordinator.recomputeHeightAndHeadings(for: tv)
        }

        if coordinatorRef.lastCommandNonce != commandNonce, let cmd = pendingCommand {
            coordinatorRef.lastCommandNonce = commandNonce
            if commandIsCurrent && coordinatorRef.owns(tv, noteID, externalDocumentUndoNonce) {
                coordinatorRef.execute(cmd, on: tv)
            }
            DispatchQueue.main.async { [weak coordinatorRef] in
                guard coordinatorRef?.parent.flushBox.latestCommand == commandNonce else { return }
                self.pendingCommand = nil
            }
        }

        if isSlashMenuOpen { coordinatorRef.observe(.menu, tv) }
        if let (position, expected) = flushBox.restorePosition {
            flushBox.restorePosition = nil
            if route == expected { coordinatorRef.restorePosition(position, route: expected, in: tv) }
        }
        if let jump, jump.address.noteID == noteID, context.coordinator.lastJump != jump.id {
            let submittedEdit = coordinatorRef.bodyEdit
            DispatchQueue.main.async { [weak tv, weak coordinator = context.coordinator] in
                guard let tv, let coordinator, coordinator.lastJump != jump.id,
                      coordinator.parent.jump?.id == jump.id, coordinator.parent.route == route,
                      currentRoute() == route, coordinator.owns(tv, noteID, externalDocumentUndoNonce),
                      coordinator.parent.currentJump(jump.id) else { return }
                coordinator.lastJump = jump.id
                let returning = coordinator.parent.returningPageJump == jump.id
                if coordinator.parent.editingPageJump == jump.id || returning,
                   submittedEdit != coordinator.bodyEdit || tv.markedTextRange != nil || tv.isFirstResponder {
                    coordinator.parent.supersededEntry(jump.id)
                    return
                }
                // A keystroke can beat the deferred jump. Keep the installed selection in that case.
                if submittedEdit != coordinator.bodyEdit, let row = self.textBlocks?.first(where: { $0.id == jump.address.blockID }),
                   row.content == .pageBreak {
                    coordinator.parent.supersededBreak(jump.id)
                    return
                }
                var highlight = jump.highlightRange
                if let occurrence = jump.contentOccurrence {
                    guard occurrence.address == jump.address, submittedEdit == coordinator.bodyEdit,
                          tv.markedTextRange == nil,
                          let resolved = occurrence.resolve(noteID, index: coordinator.blockIndex,
                                                            text: tv.textStorage.string as NSString) else {
                        coordinator.observe(.missingTarget, tv)
                        coordinator.parent.didJump(jump.id, nil)
                        return
                    }
                    highlight = resolved
                }
                let y = coordinator.jump(to: jump.address.blockID, range: highlight, in: tv)
                if let location = self.flushBox.restoreTag {
                    self.flushBox.restoreTag = nil
                    if y != nil, let tag = location.resolve(DocsInlineTags.scan(tv.textStorage.string,
                        index: coordinator.blockIndex, rich: tv.textStorage), text: tv.textStorage.string),
                       tag.block == jump.address.blockID {
                        tv.selectedRange = tag.range
                    }
                }
                coordinator.observe(y == nil ? .missingTarget : .jump, tv)
                coordinator.parent.didJump(jump.id, y)
            }
        }

        if context.coordinator.lastSearchQuery != searchQuery || context.coordinator.lastFindOptions != findOptions ||
            (projectionChanged && projectsPages && !searchQuery.isEmpty) {
            context.coordinator.lastFindOptions = findOptions
            context.coordinator.lastSearchQuery = searchQuery
            context.coordinator.refreshSearch(in: tv)
        }

        if context.coordinator.lastActiveBodyMatchIndex != activeBodyMatchIndex {
            context.coordinator.lastActiveBodyMatchIndex = activeBodyMatchIndex
            context.coordinator.applySearchHighlights(in: tv)
        }

        if !anchorRequests.isEmpty, context.coordinator.lastAnchorRequests != anchorRequests {
            context.coordinator.lastAnchorRequests = anchorRequests
            context.coordinator.handleAnchorRequests(anchorRequests, in: tv)
        }

        if context.coordinator.lastSearchCommandNonce != searchCommandNonce, let cmd = pendingSearchCommand {
            context.coordinator.lastSearchCommandNonce = searchCommandNonce
            context.coordinator.performSearchCommand(cmd, on: tv)
            DispatchQueue.main.async {
                self.pendingSearchCommand = nil
            }
        }
    }

    private func loadInitialAttributedText(into tv: UITextView, coordinator: Coordinator) -> Bool {
        let pending = flushBox.pendingBody
        let prepared = pending?.body
        coordinator.clearBoundary()
        coordinator.pendingOffsets = nil
        coordinator.loadingText = true
        defer { coordinator.loadingText = false }
        var load = DocsBodyContext.Load.plain
        coordinator.installedBody = nil
        if let prepared {
            load = .prepared
            let mutable = NSMutableAttributedString(attributedString: prepared.rich)
            coordinator.normalizeForegroundIfNeeded(mutable, isDark: isPaperDark)
            let installed = NSAttributedString(attributedString: mutable)
            tv.attributedText = installed
            coordinator.installedBody = installed
        } else if let data = rtfData,
           let attr = try? NSAttributedString(
               data: data,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ), attr.length > 0 || plainText.isEmpty {
            load = .decoded
            let mutable = NSMutableAttributedString(attributedString: attr)
            TextBlockRTF.restoreDividers(in: mutable, isDark: isPaperDark, width: max(220, columnWidth - 4))
            coordinator.normalizeForegroundIfNeeded(mutable, isDark: isPaperDark)
            tv.attributedText = mutable
        } else {
            let attributes = DocsPageLayout.body(pageStyle, color: defaultForeground)
            tv.attributedText = NSAttributedString(string: plainText, attributes: attributes)
        }
        if tv.textStorage.length == 0 {
            tv.typingAttributes = DocsPageLayout.body(pageStyle, color: defaultForeground)
        }
        guard flushBox.activeView === tv, isCurrent(noteID, externalDocumentUndoNonce),
              flushBox.pendingBody?.operation == pending?.operation else { return false }
        if let pending, !pending.accepts(tv.textStorage, operation: flushBox.pendingBody?.operation,
                                        active: flushBox.activeView === tv) {
            deferInstallation(pending, .storage, tv, coordinator)
            return false
        }
        // UIKit can deliver the first insertion without shouldChangeTextIn on
        // initial load as well as after a structured edit. Keep one pre-edit value.
        if coordinator.installedBody == nil {
            coordinator.installedBody = NSAttributedString(attributedString: tv.textStorage)
        }
        coordinator.blockIndex = prepared?.index ?? TextBlockIndex(tv.textStorage.string, saved: textBlocks)
        if let (owner, version, caret) = flushBox.insertedCaret, owner == noteID,
           version == externalDocumentUndoNonce {
            tv.selectedRange = NSRange(location: min(caret, tv.textStorage.length), length: 0)
        }
        coordinator.endEditGroup()
        coordinator.firstEditRange = nil
        coordinator.isLocallyEditing = tv.isFirstResponder
        coordinator.savedSelectionRange = tv.selectedRange
        coordinator.lastSavedRTFData = rtfData
        coordinator.lastExternalDocumentUndoNonce = externalDocumentUndoNonce
        flushBox.insertedCaret = nil
        flushBox.pendingBody = nil
        coordinator.observe(.installed, tv, load: load)
        return true
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UITextPasteDelegate, UIGestureRecognizerDelegate, NSLayoutManagerDelegate {
        private var pasteTarget: (owner: UUID, revision: Int, route: DocsPageRoute, edit: Int,
                                  selection: NSRange, match: Bool, pasteboard: Int)?

        func capturePaste(in tv: UITextView, match: Bool) -> Bool {
            guard tv.isEditable, tv.markedTextRange == nil, !parent.isReadOnly,
                  ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route),
                  canEditVisibleSelection(tv.selectedRange) else { return false }
            pasteTarget = (parent.noteID, parent.externalDocumentUndoNonce, parent.route, bodyEdit,
                           tv.selectedRange, match, UIPasteboard.general.changeCount)
            return true
        }

        func textPasteConfigurationSupporting(_ supporting: UITextPasteConfigurationSupporting,
                                               performPasteOf string: NSAttributedString,
                                               to target: UITextRange) -> UITextRange {
            let saved = pasteTarget
            pasteTarget = nil
            guard let tv = supporting as? UITextView, tv === attachedTextView, string.length > 0,
                  tv.isEditable, tv.markedTextRange == nil, !parent.isReadOnly,
                  ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route) else { return target }
            let range = NSRange(location: tv.offset(from: tv.beginningOfDocument, to: target.start),
                                length: tv.offset(from: target.start, to: target.end))
            guard range.location >= 0, range.length >= 0, NSMaxRange(range) <= tv.textStorage.length,
                  canEditVisibleSelection(range) else { return target }
            if let saved {
                guard saved.owner == parent.noteID, saved.revision == parent.externalDocumentUndoNonce,
                      saved.route == parent.route, saved.edit == bodyEdit, saved.selection == range,
                      tv.selectedRange == range, saved.pasteboard == UIPasteboard.general.changeCount,
                      parent.mayRevealTyping() else { return target }
            }
            var defaults = tv.typingAttributes
            stripLinkFormatting(from: &defaults)
            defaults[.attachment] = nil
            defaults[.foregroundColor] = parent.defaultForeground
            let replacement = DocsPaste.prepare(string, paper: parent.paperInkBackground,
                                                 defaults: defaults, match: saved?.match == true)
            endEditGroup()
            if writing != nil {
                guard tv.selectedRange == range else { return target }
                let normalized = DocsPaste.normalizedLines(replacement)
                guard beginWriting(normalized.string, in: tv, rich: normalized) else { return target }
                endEditGroup()
                guard let end = tv.selectedTextRange?.start,
                      let start = tv.position(from: end, offset: -normalized.length) else { return target }
                return tv.textRange(from: start, to: end) ?? target
            }
            // Retain the normal structural checks, warning path and one Undo entry.
            guard allowChange(tv, range: range, text: string.string, typing: false) else {
                return tv.selectedTextRange ?? target
            }
            tv.textStorage.replaceCharacters(in: range, with: replacement)
            let end = range.location + replacement.length
            tv.selectedRange = NSRange(location: end, length: 0)
            tv.typingAttributes = defaults
            endEditGroup()
            textViewDidChange(tv)
            guard let a = tv.position(from: tv.beginningOfDocument, offset: range.location),
                  let b = tv.position(from: tv.beginningOfDocument, offset: end) else { return target }
            return tv.textRange(from: a, to: b) ?? target
        }

        private enum ActiveEditGroup {
            case none
            case typingWord
            case deletingWord
        }

        var parent: TextDocRichTextView
        weak var attachedTextView: UITextView?
        var lastCommandNonce: Int = 0
        var lastExternalDocumentUndoNonce: Int?
        var lastPaperDark: Bool?
        var lastSavedRTFData: Data?
        var lastSearchQuery: String = ""
        var lastFindOptions = DocsFindOptions()
        var lastExclusionRects: [CGRect] = []
        var lastAnchoredObjects: [TextDocAnchoredObject] = []
        var loadingText = false
        var pendingOffsets: [UUID: Int]?
        var blockIndex = TextBlockIndex("")
        var lastJump: UUID?
        private var layoutGeneration = 0
        private weak var trackedPane: UIScrollView?
        private var panned = false

        @objc private func userScrolled(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .began else { return }
            panned = true
            parent.flushBox.pinnedJump = nil
            parent.flushBox.breakAnimator?.stopAnimation(true)
            parent.flushBox.breakAnimator = nil
            parent.flushBox.viewportEpoch &+= 1
        }

        func capturePinnedScreenPosition(in tv: UITextView) {
            guard let pane = DocsPagePosition.pane(tv),
                  var pin = parent.flushBox.pinnedJump,
                  pin.matches(owner: parent.noteID, revision: parent.externalDocumentUndoNonce, route: parent.route),
                  let resolved = pin.resolve(in: blockIndex),
                  let pos = tv.position(from: tv.beginningOfDocument, offset: resolved.location) else { return }
            let visible = pane.bounds.inset(by: pane.adjustedContentInset)
            let target = tv.convert(tv.caretRect(for: pos), to: pane)
            guard !visible.isEmpty, !target.isEmpty, target.minY.isFinite else { return }
            let clamped = max(0, min(max(0, visible.height - max(22, target.height)), target.minY - visible.minY))
            pin.screenY = clamped
            parent.flushBox.pinnedJump = pin
        }

        func scheduleViewport(_ tv: UITextView, newWidth: CGFloat? = nil, keyboardOnly: Bool = false) {
            let reflow = newWidth != nil
            let box = parent.flushBox
            let validPin = box.pinnedJump.flatMap {
                $0.matches(owner: parent.noteID, revision: parent.externalDocumentUndoNonce, route: parent.route) ? $0 : nil
            }
            guard parent.projectsPages, (!parent.isReadOnly || (reflow && validPin != nil)),
                  parent.mayRevealTyping() || (reflow && validPin != nil),
                  tv.markedTextRange == nil, tv.textStorage.length == blockIndex.length,
                  let pane = DocsPagePosition.pane(tv), let window = tv.window else { return }
            if trackedPane !== pane {
                trackedPane?.panGestureRecognizer.removeTarget(self, action: #selector(userScrolled(_:)))
                trackedPane = pane
                pane.panGestureRecognizer.addTarget(self, action: #selector(userScrolled(_:)))
            }
            guard !pane.isTracking, !pane.isDragging, !pane.isDecelerating else { return }
            if !reflow && !keyboardOnly { panned = false }
            if keyboardOnly && panned { return }
            let visible = pane.bounds.inset(by: pane.adjustedContentInset)
            let activePin = reflow ? validPin : nil
            var anchor: DocsViewportAnchor?
            if activePin == nil {
                var position = tv.selectedTextRange?.end
                let typingIsVisible = tv.isFirstResponder && !panned && tv.selectedRange.length == 0 &&
                    position.map { visible.intersects(tv.convert(tv.caretRect(for: $0), to: pane)) } == true
                if reflow && !typingIsVisible {
                    let top = CGPoint(x: visible.midX, y: visible.minY + 1)
                    let point = tv.convert(top, from: pane)
                    guard point.y >= 0, point.y < tv.bounds.height else { return }
                    position = tv.closestPosition(to: point)
                } else if !tv.isFirstResponder || tv.selectedRange.length != 0 { return }
                guard let point = position else { return }
                let y = tv.convert(tv.caretRect(for: point), to: pane).minY - visible.minY
                let location = tv.offset(from: tv.beginningOfDocument, to: point)
                guard let resolvedAnchor = DocsViewportAnchor(location: location, index: blockIndex, screenY: y) else { return }
                anchor = resolvedAnchor
            }
            box.viewportEpoch &+= 1
            let epoch = box.viewportEpoch, edit = bodyEdit, width = newWidth ?? parent.columnWidth
            let owner = parent.noteID, version = parent.externalDocumentUndoNonce, route = parent.route
            DispatchQueue.main.async { [weak self, weak tv, weak pane, weak window] in
                guard let self, let tv, let pane, let window, epoch == box.viewportEpoch else { return }
                window.layoutIfNeeded()
                guard epoch == box.viewportEpoch, tv.window === window, DocsPagePosition.pane(tv) === pane,
                      !pane.isTracking, !pane.isDragging, !pane.isDecelerating, tv.markedTextRange == nil,
                      self.bodyEdit == edit, self.parent.columnWidth == width,
                      (!self.parent.isReadOnly || activePin != nil),
                      (self.parent.mayRevealTyping() || activePin != nil),
                      self.ownsLayout(tv, owner, version, route) else { return }
                let viewport = pane.bounds.inset(by: pane.adjustedContentInset)
                    .intersection(pane.convert(window.safeAreaLayoutGuide.layoutFrame, from: window))
                let keyboard = pane.convert(self.parent.viewportKeyboard ?? window.keyboardLayoutGuide.layoutFrame, from: window)
                guard !viewport.isEmpty else { return }
                let delta: CGFloat
                if let pin = activePin,
                   let range = pin.resolve(in: self.blockIndex),
                   let current = tv.position(from: tv.beginningOfDocument, offset: range.location) {
                    let target = tv.convert(tv.caretRect(for: current), to: pane)
                    guard !target.isEmpty else { return }
                    var occurrence = target
                    if range.length > 0,
                       let end = tv.position(from: current, offset: range.length) {
                        let bounds = target.union(tv.convert(tv.caretRect(for: end), to: pane))
                        if bounds.height <= viewport.height { occurrence = bounds }
                    }
                    delta = pin.delta(targetRect: occurrence, viewport: viewport, keyboard: keyboard)
                } else if let anchor,
                          let offset = anchor.resolve(self.blockIndex),
                          reflow || (tv.isFirstResponder && tv.selectedRange == NSRange(location: offset, length: 0)),
                          let current = tv.position(from: tv.beginningOfDocument, offset: offset) {
                    let target = tv.convert(tv.caretRect(for: current), to: pane)
                    guard !target.isEmpty else { return }
                    delta = anchor.delta(target, viewport, keyboard, reflow: reflow)
                } else {
                    return
                }
                guard delta.isFinite, abs(delta) > 0.5 else { return }
                let end = pane.contentSize.height - pane.bounds.height + pane.adjustedContentInset.bottom
                pane.contentOffset.y = max(-pane.adjustedContentInset.top, min(end, pane.contentOffset.y + delta))
            }
        }
        private var saveGeneration = 0
        private var visibleObjects = [TextDocAnchoredObject]()
        private var objectTops = [UUID: CGFloat]()
        private var writing: (gap: DocsWritingBoundary, note: UUID, route: DocsPageRoute, revision: Int, edit: Int)?

        func clearBoundary() {
            guard writing != nil else { return }
            writing = nil
            (attachedTextView as? WordUndoTextView)?.writingCaret = nil
        }

        func currentBoundary() -> DocsWritingBoundary? {
            guard let writing, let tv = attachedTextView, parent.projectsPages, !parent.isReadOnly,
                  writing.edit == bodyEdit, tv.selectedRange == writing.gap.selection,
                  writing.gap.offsets == (pendingOffsets ?? parent.collectionOffsets),
                  ownsLayout(tv, writing.note, writing.revision, writing.route) else { return nil }
            return writing.gap
        }

        private func bottom(_ object: TextDocAnchoredObject) -> CGFloat? {
            guard let top = objectTops[object.id] else { return nil }
            return top + object.height
        }

        private func caretTop(_ gap: DocsWritingBoundary) -> CGFloat? {
            if gap.isPageEnd {
                guard let tv = attachedTextView, parent.route.current == gap.owner else { return nil }
                let textBottom = tv.layoutManager.usedRect(for: tv.textContainer).maxY + tv.textContainerInset.top
                let objectBottom = visibleObjects.compactMap { object in
                    bottom(object).map { $0 + object.gap }
                }.max() ?? 0
                return max(textBottom, objectBottom)
            }
            guard let object = visibleObjects.first(where: { $0.id == gap.left }),
                  let edge = bottom(object) else { return nil }
            if let next = gap.right, let top = objectTops[next], top <= edge + 2 * object.gap {
                return edge
            }
            return edge + object.gap
        }

        func focusAfter(_ id: UUID) -> Bool {
            guard let tv = attachedTextView as? WordUndoTextView, tv.window != nil, tv.isEditable,
                  parent.projectsPages, !parent.isReadOnly, tv.markedTextRange == nil,
                  ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route),
                  let gap = DocsWritingBoundary.after(id, in: blockIndex, text: tv.textStorage.string as NSString,
                                                       flow: flow, visible: visibleObjects,
                                                       offsets: pendingOffsets ?? parent.collectionOffsets),
                  let top = caretTop(gap) else { return false }
            return installBoundary(gap, top: top, in: tv)
        }

        func focusPageEnd(_ page: UUID) -> Bool {
            guard let tv = attachedTextView as? WordUndoTextView, tv.window != nil, tv.isEditable,
                  parent.projectsPages, parent.route.current == page, !parent.isReadOnly, tv.markedTextRange == nil,
                  ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route),
                  let gap = DocsWritingBoundary.pageEnd(page, in: blockIndex, text: tv.textStorage.string as NSString,
                                                        flow: flow, offsets: pendingOffsets ?? parent.collectionOffsets),
                  let top = caretTop(gap) else { return false }
            return installBoundary(gap, top: top, in: tv)
        }

        private func installBoundary(_ gap: DocsWritingBoundary, top: CGFloat, in tv: WordUndoTextView) -> Bool {
            guard tv.isFirstResponder || tv.becomeFirstResponder() else { return false }
            endEditGroup()
            clearBoundary()
            if gap.reuse == nil {
                writing = (gap, parent.noteID, parent.route, parent.externalDocumentUndoNonce, bodyEdit)
                tv.writingCaret = (gap.selection.location, top)
            }
            tv.selectedRange = gap.selection
            tv.typingAttributes = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
            savedSelectionRange = gap.selection
            captureSelection(from: tv)
            updateCursorAndSlashMenu(in: tv)
            return true
        }

        func focusObjectGap(at point: CGPoint) -> Bool {
            guard let tv = attachedTextView, tv.isEditable, parent.projectsPages, !parent.isReadOnly,
                  !visibleObjects.isEmpty, ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route),
                  tv.markedTextRange == nil, tv.selectedRange.length == 0, tv.bounds.contains(point),
                  let position = tv.closestPosition(to: point) else { return false }
            clearBoundary()
            let nearest = tv.offset(from: tv.beginningOfDocument, to: position)
            let previous = visibleObjects.last { (bottom($0) ?? .infinity) <= point.y }
            let next = visibleObjects.first { (objectTops[$0.id] ?? -.infinity) > point.y }
            if let observer = parent.insertionObserver {
                let manager = tv.layoutManager
                let glyph = nearest < blockIndex.length ? manager.glyphIndexForCharacter(at: nearest) : manager.numberOfGlyphs
                let rect = glyph < manager.numberOfGlyphs
                    ? manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil) : manager.extraLineFragmentRect
                observer.boundary(point: point, nearest: nearest,
                                  fragment: rect.offsetBy(dx: tv.textContainerInset.left, dy: tv.textContainerInset.top),
                                  previous: previous?.id, next: next?.id, pending: pendingOffsets,
                                  offsets: parent.collectionOffsets, scroll: tv.contentOffset)
            }
            guard let previous, let edge = bottom(previous),
                  !visibleObjects.contains(where: {
                      (objectTops[$0.id] ?? .infinity) <= point.y && (bottom($0) ?? -.infinity) > point.y
                  }) else { return false }
            let native = tv.caretRect(for: position)
            // Leave real lines and wrapped text to UIKit. A final object may
            // have no lower line at all, including in an otherwise empty Doc.
            if native.minY >= edge && point.y >= native.minY && nearest != previous.charIndex { return false }
            guard point.y - edge <= previous.gap + max(24, native.height) ||
                    (next == nil && native.maxY <= edge && blockIndex.index(at: nearest) == blockIndex.index(at: previous.charIndex))
            else { return false }
            return focusAfter(previous.id)
        }

        func navigateObjectGap(down: Bool) -> Bool {
            guard let tv = attachedTextView, parent.projectsPages, tv.selectedRange.length == 0,
                  tv.markedTextRange == nil, !parent.isSlashMenuOpen, tv.isEditable,
                  ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route) else { return false }
            if let gap = currentBoundary() {
                if down {
                    if let next = gap.right, gap.displaced.contains(next) { return focusAfter(next) }
                    guard blockIndex.blocks.indices.contains(gap.row), !flow.hidden.contains(gap.row),
                          !flow.previews.contains(gap.row) else { return true }
                    clearBoundary()
                    tv.selectedRange = NSRange(location: blockIndex.starts[gap.row], length: 0)
                } else {
                    let previous = visibleObjects.prefix { $0.id != gap.left }.last
                    if let previous, blockIndex.index(at: previous.charIndex) == blockIndex.index(at: gap.selection.location) {
                        return focusAfter(previous.id)
                    }
                    clearBoundary()
                    tv.selectedRange = gap.selection
                }
                updateCursorAndSlashMenu(in: tv)
                return true
            }
            guard down, let first = visibleObjects.first(where: { $0.charIndex == tv.selectedRange.location }),
                  let start = tv.selectedTextRange?.start, let top = objectTops[first.id],
                  blockIndex.length == 0 || tv.caretRect(for: start).maxY <= top else { return false }
            return focusAfter(first.id)
        }

        func owns(_ view: UITextView, _ owner: UUID, _ revision: Int) -> Bool {
            !loadingText && attachedTextView === view && parent.flushBox.activeView === view && parent.flushBox.pendingBody == nil &&
                parent.noteID == owner && lastExternalDocumentUndoNonce == revision &&
                parent.externalDocumentUndoNonce == revision && parent.isCurrent(owner, revision)
        }

        private func ownsLayout(_ view: UITextView, _ owner: UUID, _ revision: Int, _ route: DocsPageRoute) -> Bool {
            owns(view, owner, revision) && parent.route == route && parent.currentRoute() == route
        }

        func observe(_ stage: DocsBodyCheckpoint, _ view: UITextView, load: DocsBodyContext.Load? = nil,
                     rejection: DocsBodyContext.Rejection? = nil) {
            parent.insertionObserver?.body(stage, view: view, index: blockIndex, owner: parent.noteID,
                                           revision: parent.externalDocumentUndoNonce, generation: saveGeneration,
                                           context: DocsBodyContext(route: parent.route.path, query: parent.slashState?.range,
                                                                    offsets: parent.collectionOffsets, pendingOffsets: pendingOffsets,
                                                                    load: load, rejection: rejection))
        }

        func reconcileBlocks(_ text: String) {
            blockIndex = TextBlockIndex(text, saved: blockIndex.blocks)
            blockIndex.removeDetachedTasks(in: text)
        }

        func restorePosition(_ position: DocsPagePosition, route: DocsPageRoute, in tv: UITextView) {
            let edit = bodyEdit
            let version = parent.externalDocumentUndoNonce
            let selection = tv.selectedRange
            DispatchQueue.main.async { [weak tv, weak self] in
                guard let tv, let self, self.parent.route == route, self.bodyEdit == edit,
                      self.parent.jump?.address.noteID != position.note, tv.markedTextRange == nil,
                      tv.selectedRange == selection, self.owns(tv, position.note, version) else { return }
                position.restore(tv, index: self.blockIndex, route: route)
                self.savedSelectionRange = tv.selectedRange
                self.captureSelection(from: tv)
            }
        }

        func jump(to id: UUID, range highlightRange: NSRange? = nil, in tv: UITextView) -> CGFloat? {
            guard let row = blockIndex.blocks.firstIndex(where: { $0.id == id }),
                  let offset = blockIndex.location(of: id), offset <= tv.textStorage.length else { return nil }
            clearBoundary()
            endEditGroup()
            let blockRange = blockIndex.range(row)
            let selection: NSRange
            if let hr = highlightRange, hr.length > 0, hr.location >= blockRange.location,
               NSMaxRange(hr) <= NSMaxRange(blockRange), NSMaxRange(hr) <= tv.textStorage.length {
                selection = hr
            } else {
                selection = NSRange(location: offset, length: 0)
            }
            tv.selectedRange = selection
            savedSelectionRange = selection
            captureSelection(from: tv)
            tv.layoutManager.ensureLayout(for: tv.textContainer)
            if let position = tv.position(from: tv.beginningOfDocument, offset: selection.location) {
                let rect = tv.caretRect(for: position)
                if var pin = parent.flushBox.pinnedJump, pin.block == id,
                   pin.matches(owner: parent.noteID, revision: parent.externalDocumentUndoNonce, route: parent.route),
                   let pane = DocsPagePosition.pane(tv) {
                    let visible = pane.bounds.inset(by: pane.adjustedContentInset)
                    if !visible.isEmpty {
                        let screenOffset = tv.convert(rect, to: pane).minY - visible.minY
                        pin.screenY = max(0, min(max(0, visible.height - max(22, rect.height)), screenOffset))
                        parent.flushBox.pinnedJump = pin
                    }
                }
                return rect.midY
            }
            return anchorTopOffset(charIndex: selection.location, in: tv)
        }

        // Follow actual storage changes, including paste, dictation and
        // autocorrection. Publish with the existing RTF save, never per key.
        @objc func trackTextEdit(_ notification: Notification) {
            guard !loadingText, let storage = notification.object as? NSTextStorage,
                  storage.editedMask.contains(.editedCharacters) else { return }
            clearBoundary()
            parent.flushBox.pinnedJump = nil
            (attachedTextView?.layoutManager as? DocsFlowManager)?.endFold()
            bodyEdit &+= 1
            let edited = storage.editedRange
            guard edited.location != NSNotFound, NSMaxRange(edited) <= storage.length else { return }
            let original = NSRange(location: edited.location, length: edited.length - storage.changeInLength)
            let replacement = (storage.string as NSString).substring(with: edited)
            // Replacement input may bypass the preflight delegate. An edit over
            // the dismissed slash starts a new token even at the same offset.
            if let token = parent.flushBox.literalSlash,
               parent.flushBox.activeView === attachedTextView, token.owner == parent.noteID,
               token.revision == parent.externalDocumentUndoNonce, token.route == parent.route,
               original.location <= token.location {
                parent.flushBox.literalSlash = nil
            }
            if let before = installedBody, firstEditRange == nil, !isApplyingUndoRedo,
               NSMaxRange(original) <= before.length, before.string != storage.string {
                firstEditRange = original
            }
            blockIndex.replace(original, with: replacement)
            if storage.changeInLength != 0, !parent.collectionOffsets.isEmpty {
                shiftOffsets(replacing: original, length: edited.length)
            }
        }

        private func shiftOffsets(replacing range: NSRange, length: Int) {
            pendingOffsets = (pendingOffsets ?? parent.collectionOffsets).mapValues {
                CollectionPlacement.shiftedTextIndex($0, replacing: range, withLength: length)
            }
        }

        var lastAnchorRequests: [TextDocAnchorRequest] = []
        var lastSearchCommandNonce: Int = -1
        var lastActiveBodyMatchIndex: Int = -1
        private var searchMatchRanges: [NSRange] = []
        private lazy var searchHighlightOverlay = TextDocSearchHighlightOverlay(frame: .zero)
        var isLocallyEditing = false
        var hasPendingAsyncRTFCommit = false
        private var pendingSaveWorkItem: DispatchWorkItem?
        private var pendingHeadingSearchWorkItem: DispatchWorkItem?
        var savedSelectionRange: NSRange = NSRange(location: 0, length: 0)

        // The first native edit after an insertion may arrive as a storage
        // change without shouldChangeTextIn. Reuse the decoded body until the
        // first history entry, never copy the document per keystroke.
        var installedBody: NSAttributedString?
        var firstEditRange: NSRange?
        private var undoStack: [TextDocUndoSnapshot] = []
        private var redoStack: [TextDocUndoSnapshot] = []
        private var isApplyingUndoRedo = false
        private var suppressNextUndoPush = false
        private var activeEditGroup: ActiveEditGroup = .none
        private var lastEditEndLocation: Int?
        private var lastTypedWasWhitespace = false
        private var lastDeletedWasWhitespace = false
        private var pendingStripLinkFormatting = false

        private var lastTapTimestamp: TimeInterval = 0
        private var lastTapLocation: CGPoint = .zero
        private var consecutiveTapCount = 0

        init(parent: TextDocRichTextView) {
            self.parent = parent
        }

        private(set) var bodyEdit = 0

        private var flow = DocsPageFlow()
        func canEditVisibleSelection(_ range: NSRange) -> Bool {
            flow.allows(range, in: blockIndex)
        }
        private var flowVersion = 0

        private func updateFlow(in tv: UITextView) {
            let enabled = parent.projectsPages && blockIndex.blocks.contains { $0.kind != .paragraph }
            let next = DocsPageFlow(blockIndex, route: parent.route, enabled: enabled)
            // TextKit already invalidates changed paragraphs. Shift the drawing
            // mask on ordinary typing without laying out the entire document.
            let reflow = next.hidden != flow.hidden || next.previews != flow.previews ||
                next.heights != flow.heights || next.insets != flow.insets || next.current != flow.current
            flow = next
            let manager = tv.layoutManager
            (manager as? DocsFlowManager)?.suppressed = next.suppressed
            guard reflow else { return }
            let range = NSRange(location: 0, length: tv.textStorage.length)
            manager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            manager.invalidateDisplay(forCharacterRange: range)
            if !searchMatchRanges.isEmpty { applySearchHighlights(in: tv) }
        }

        func layoutManager(_ manager: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<CGRect>,
                           lineFragmentUsedRect used: UnsafeMutablePointer<CGRect>,
                           baselineOffset baseline: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer,
                           forGlyphRange glyphs: NSRange) -> Bool {
            guard glyphs.length > 0, let storage = manager.textStorage, storage.length > 0 else { return false }
            let start = manager.characterIndexForGlyph(at: glyphs.location)
            guard start < storage.length else { return false }
            let row = blockIndex.index(at: start)
            if flow.hidden.contains(row) || flow.previews.contains(row) {
                let height = start == blockIndex.starts[row] ? (flow.heights[row] ?? 0) : 0
                rect.pointee.size.height = height
                used.pointee.size.height = height
                baseline.pointee = 0
                return true
            }
            var changed = false
            if let inset = flow.insets[row] {
                let dx = min(inset, max(0, rect.pointee.width - used.pointee.width))
                used.pointee.origin.x += dx
                rect.pointee.origin.x += dx
                rect.pointee.size.width -= dx
                changed = dx > 0
            }
            if parent.spaceParagraphs && DocsTextBoundaries.endsParagraph(glyphs, in: manager) {
                // Preserve the entire proposed line, including any tall runs.
                // The caret and hit test both exclude this trailing padding.
                rect.pointee.size.height = max(rect.pointee.height, used.pointee.height) + DocsTextBoundaries.spacing
                changed = true
            }
            return changed
        }

        private func publishRows(in tv: UITextView) {
            flowVersion &+= 1
            let version = flowVersion
            let route = parent.route
            let owner = parent.noteID, revision = parent.externalDocumentUndoNonce
            guard !flow.visible.isEmpty || !parent.pageRows.isEmpty || !parent.hiddenObjects.isEmpty || !parent.sectionGuides.isEmpty else { return }
            let index = blockIndex
            let string = tv.textStorage.string as NSString
            guard index.length == string.length else { return }
            let offsets = pendingOffsets ?? parent.collectionOffsets
            var hidden = Set<UUID>()
            let anchoredRows = DocsPageFlow.occupiedRows(in: index, offsets: offsets, owners: parent.pageMediaOwners)
            var previewLabels = [Int: [String]]()
            for object in parent.anchoredObjects {
                guard let offset = offsets[object.id] else { continue }
                let row = index.index(at: offset)
                let label = parent.pageImages[object.id] != nil ? "Image" :
                    (parent.pageTableIDs.contains(object.id) ? "Table" : "Collection")
                if previewLabels[row]?.contains(label) != true { previewLabels[row, default: []].append(label) }
            }
            let photos = DocsCardPhotos.ordered(parent.anchoredObjects, files: parent.pageImages,
                                               offsets: offsets, index: index)
            for (id, offset) in offsets {
                let row = index.index(at: offset)
                if flow.hidden.contains(row) || flow.previews.contains(row) { hidden.insert(id) }
            }
            func title(_ row: Int) -> String {
                let range = index.range(row)
                return string.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let manager = tv.layoutManager
            let glyphCount = manager.numberOfGlyphs
            let topInset = tv.textContainerInset.top
            var firstLines = [Int: CGRect]()
            var bottoms = [Int: CGFloat]()
            for i in flow.visible {
                let start = index.starts[i]
                let first: CGRect
                if start < string.length && glyphCount > 0 {
                    let glyph = manager.glyphIndexForCharacter(at: start)
                    first = glyph < glyphCount
                        ? manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: 0, dy: topInset)
                        : manager.extraLineFragmentRect.offsetBy(dx: 0, dy: topInset)
                } else {
                    first = manager.extraLineFragmentRect.offsetBy(dx: 0, dy: topInset)
                }
                firstLines[i] = first
                if let fixedHeight = flow.heights[i] {
                    bottoms[i] = first.minY + fixedHeight
                } else {
                    let range = index.range(i)
                    if range.length > 0 && glyphCount > 0 {
                        let lastChar = min(string.length - 1, NSMaxRange(range) - 1)
                        let lastGlyph = manager.glyphIndexForCharacter(at: max(0, lastChar))
                        let lastRect = lastGlyph < glyphCount
                            ? manager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).offsetBy(dx: 0, dy: topInset)
                            : first
                        bottoms[i] = max(first.maxY, lastRect.maxY)
                    } else {
                        bottoms[i] = first.maxY
                    }
                }
            }
            var rows = [DocsPageRow]()
            for i in flow.visible where index.blocks[i].kind != .paragraph {
                let block = index.blocks[i]
                let end = index.end(of: i)
                let height = flow.heights[i] ?? 28
                let first = firstLines[i] ?? manager.extraLineFragmentRect.offsetBy(dx: 0, dy: topInset)
                let left = min(max(0, flow.insets[i] ?? 0), max(0, parent.columnWidth - 44))
                let box = flow.previews.contains(i)
                    ? flow.previewFrame(at: i, card: block.card, top: first.minY, columnWidth: parent.columnWidth)
                    : CGRect(x: left, y: first.minY, width: max(1, parent.columnWidth - left), height: height)
                let names = photos.lazy.filter { $0.0 >= i && $0.0 < end }.prefix(6).map { $0.1 }
                let sample = DocsPageExcerpt.make(page: i, end: end, index: index, text: string, labels: previewLabels)
                let rowTitle = title(i)
                let tState: DocsToggleState? = block.kind == .section
                    ? DocsPageFlow.toggleState(at: i, in: index, text: string, folded: route.folded, anchoredRows: anchoredRows)
                    : nil
                rows.append(DocsPageRow(block: block, title: rowTitle,
                                        excerpt: sample,
                                        rect: box, images: Array(names),
                                        depth: block.depth,
                                        firstLineHeight: max(18, first.height),
                                        toggleState: tState,
                                        emptyChildPrompt: DocsPageFlow.emptyPrompt(for: i, state: tState, in: index,
                                                                                   firstLines: firstLines,
                                                                                   columnWidth: parent.columnWidth)))
            }
            let guides = DocsPageFlow.sectionGuides(
                index: index, flow: flow, folded: route.folded,
                firstLines: firstLines, bottoms: bottoms, columnWidth: parent.columnWidth
            )
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, self.flowVersion == version,
                      self.ownsLayout(tv, owner, revision, route) else { return }
                let motion: Animation? = UIAccessibility.isReduceMotionEnabled || (tv.layoutManager as? DocsFlowManager)?.isFolding != true
                    ? nil : .easeInOut(duration: DocsFoldMotion.duration)
                if self.parent.pageRows != rows { withAnimation(motion) { self.parent.pageRows = rows } }
                if self.parent.hiddenObjects != hidden { self.parent.hiddenObjects = hidden }
                if self.parent.sectionGuides != guides {
                    withAnimation(motion) { self.parent.sectionGuides = guides }
                }
            }
        }

        // Layout only. Existing RTF, print layout and export retain their own spacing.
        func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyphIndex: Int,
                           withProposedLineFragmentRect rect: CGRect) -> CGFloat {
            guard let storage = layoutManager.textStorage, storage.length > 0,
                  glyphIndex < layoutManager.numberOfGlyphs else { return 0 }
            let offset = layoutManager.characterIndexForGlyph(at: glyphIndex)
            guard offset < storage.length else { return 0 }
            let style = storage.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle
            let row = blockIndex.index(at: offset)
            if flow.hidden.contains(row) || flow.previews.contains(row) { return 0 }
            let stored = style?.paragraphSpacing ?? 0
            let start = blockIndex.starts[row]
            guard parent.spaceParagraphs, start < storage.length,
                  let font = storage.attribute(.font, at: start, effectiveRange: nil) as? UIFont else { return stored }
            let metrics = DocsStyleScope.rowMetrics(TextDocBlockStyle.resolved(font))
            return max(stored, metrics.gap - DocsTextBoundaries.spacing)
        }

        func installBodyActions(on view: UITextView) {
            view.accessibilityCustomActions = parent.allowBlockSwipe ? DocsBodyAction.allCases.map { action in
                UIAccessibilityCustomAction(name: action.rawValue) { [weak self] _ in
                    self?.bodyAction(action) ?? false
                }
            } : nil
        }

        func bodyAction(_ action: DocsBodyAction) -> Bool {
            guard let tv = attachedTextView, tv.isEditable, tv.window != nil,
                  tv.markedTextRange == nil, parent.allowBlockSwipe, !parent.isSlashMenuOpen,
                  owns(tv, parent.noteID, parent.externalDocumentUndoNonce) else { return false }
            if action == .select {
                parent.selectBlock(tv.selectedRange.location)
                return true
            }
            return parent.insertBlank(nil, action == .choose)
        }

        private func objectSeam(at point: CGPoint) -> DocsTextBoundaries.Gap? {
            // A tight seam within a stack has no second TextKit paragraph.
            // Require both real edges on each hit. Ignore object interiors.
            guard parent.projectsPages, visibleObjects.count > 1,
                  !parent.exclusionRects.contains(where: { $0.contains(point) }),
                  let left = visibleObjects.last(where: { (bottom($0) ?? .infinity) <= point.y }),
                  let right = visibleObjects.first(where: { (objectTops[$0.id] ?? -.infinity) > point.y }),
                  let lower = bottom(left), let upper = objectTops[right.id],
                  upper - lower <= left.gap + right.gap + 1,
                  blockIndex.index(at: left.charIndex) == blockIndex.index(at: right.charIndex),
                  !visibleObjects.contains(where: {
                      (objectTops[$0.id] ?? .infinity) <= point.y && (bottom($0) ?? -.infinity) > point.y
                  }) else { return nil }
            let offsets = pendingOffsets ?? parent.collectionOffsets
            guard offsets[left.id] == left.charIndex, offsets[right.id] == right.charIndex else { return nil }
            return .init(left: left.id, right: right.id, offset: left.charIndex, objectPair: true)
        }

        func gapTarget(at point: CGPoint) -> DocsGapTap.Target? {
            guard let tv = attachedTextView, tv.window != nil, tv.isEditable, tv.selectedRange.length == 0,
                  tv.markedTextRange == nil, parent.spaceParagraphs, parent.allowBlockSwipe,
                  !parent.isSlashMenuOpen, tv.bounds.contains(point),
                  ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route),
                  let gap = objectSeam(at: point) ?? DocsTextBoundaries(blockIndex, rows: flow.visible.isEmpty ? nil :
                    flow.visible.filter { !flow.previews.contains($0) }).gap(at: point, in: tv) else { return nil }
            return .init(gap: gap, owner: parent.noteID, revision: parent.externalDocumentUndoNonce,
                         width: tv.bounds.width, edit: bodyEdit)
        }

        @objc func insertAtGap(_ gesture: DocsGapTap) {
            guard gesture.state == .ended, let target = gesture.first, let tv = attachedTextView,
                  gapTarget(at: gesture.location(in: tv)) == target else { return }
            consecutiveTapCount = 0
            _ = parent.insertBlank(target.gap, false)
        }

        weak var blockSwipe: UIPanGestureRecognizer?
        private let pullFeedback = DocsPullFeedback()

        private var pullOrigin = DocsPullOrigin()
        private var pullTracking = DocsBlockPull.Tracking()

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === blockSwipe, let tv = attachedTextView {
                guard swipeDirect == nil else { return false }
                pullTracking = DocsBlockPull.Tracking()
                pullOrigin.touch(touch.location(in: tv))
            }
            return true
        }
        private var swipeStart: (offset: Int, note: UUID, revision: Int, id: UUID, frame: CGRect,
                                 editing: (caret: NSRange, route: DocsPageRoute)?)?

        private func canIndent(_ tv: UITextView, row: Int, route: DocsPageRoute) -> Bool {
            guard tv.isFirstResponder, tv.selectedRange.length == 0, tv.markedTextRange == nil,
                  !parent.isReadOnly, !parent.isSlashMenuOpen, parent.allowBlockSwipe, parent.mayRevealTyping(),
                  writing == nil, ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, route),
                  !flow.hidden.contains(row), blockIndex.blocks[row].kind == .paragraph,
                  blockIndex.blocks[row].content == nil else { return false }
            let start = blockIndex.starts[row]
            return start == tv.textStorage.length || (start < tv.textStorage.length &&
                tv.textStorage.attribute(.attachment, at: start, effectiveRange: nil) == nil)
        }

        private var swipeDirect: (layout: DocsDirectLayout, startIndex: Int, current: Set<UUID>)?

        private func traceInput(_ outcome: DocsInputOutcome, at point: @autoclosure () -> CGPoint,
                                offset: Int? = nil, band: Bool? = nil) {
            guard let observer = parent.insertionObserver, let view = attachedTextView else { return }
            let caret = blockIndex.index(at: min(view.selectedRange.location, blockIndex.length))
            let touched = offset.map { blockIndex.blocks[blockIndex.index(at: $0)].id }
            observer.interaction(outcome, point: point(), view: view, touched: touched,
                                 caret: blockIndex.blocks[caret].id, inBand: band)
        }

        @objc func interruptBlockSwipe() {
            let token = swipeDirect?.layout.id
            swipeStart = nil
            swipeDirect = nil
            pullOrigin = DocsPullOrigin()
            pullTracking = DocsBlockPull.Tracking()
            pullFeedback.end()
            if let token, parent.directSelectionID() == token { parent.finishDirectSwipe([], false) }
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = blockSwipe, gestureRecognizer === pan else { return true }
            swipeStart = nil
            guard let tv = attachedTextView else { return false }
            guard parent.activeQuickPane(), !parent.isReadOnly, !parent.isSlashMenuOpen else {
                traceInput(.swipeUnavailable, at: pan.location(in: tv))
                return false
            }
            let motion = pullOrigin.begin(at: pan.location(in: tv), translation: pan.translation(in: tv),
                                          velocity: pan.velocity(in: tv))
            guard let start = pullOrigin.start else { return false }
            let containerPoint = CGPoint(x: start.x - tv.textContainerInset.left, y: start.y - tv.textContainerInset.top)
            if tv.textContainer.exclusionPaths.contains(where: { $0.contains(containerPoint) }) {
                traceInput(.ineligible, at: start, band: false)
                return false
            }
            guard let position = tv.closestPosition(to: start) else {
                traceInput(.noPosition, at: start)
                return false
            }
            let caret = tv.caretRect(for: position)
            let offset = tv.offset(from: tv.beginningOfDocument, to: position)
            guard offset >= 0, offset <= tv.textStorage.length else {
                traceInput(.outsideLine, at: start, offset: offset, band: false)
                return false
            }
            let touchedRow = blockIndex.index(at: offset)
            let caretRow = blockIndex.index(at: min(max(0, tv.selectedRange.location), blockIndex.length))
            // R3.4: Hit-test against the actual laid-out line fragment + modest row padding
            // rather than only the shortened caret band.
            var inRowBand = !caret.isNull && caret.minY - 2 <= start.y && start.y <= caret.maxY + 2
            let lm = tv.layoutManager
            if !inRowBand, lm.numberOfGlyphs > 0, tv.textStorage.length > 0 {
                let probeChar = min(offset, tv.textStorage.length - 1)
                let glyph = lm.glyphIndexForCharacter(at: probeChar)
                if glyph < lm.numberOfGlyphs {
                    let frag = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
                        .offsetBy(dx: tv.textContainerInset.left, dy: tv.textContainerInset.top)
                    let isLastLine = NSMaxRange(blockIndex.range(touchedRow)) <= max(probeChar + 1, offset)
                    let nextMinY: CGFloat? = {
                        guard touchedRow + 1 < blockIndex.blocks.count, !flow.hidden.contains(touchedRow + 1) else { return nil }
                        let nextStart = blockIndex.starts[touchedRow + 1]
                        guard nextStart < tv.textStorage.length else { return nil }
                        let nextGlyph = lm.glyphIndexForCharacter(at: nextStart)
                        guard nextGlyph < lm.numberOfGlyphs else { return nil }
                        return lm.lineFragmentRect(forGlyphAt: nextGlyph, effectiveRange: nil, withoutAdditionalLayout: true).minY + tv.textContainerInset.top
                    }()
                    let band = DocsActiveRowGeometry.swipeBand(
                        for: frag,
                        spacing: parent.spaceParagraphs ? DocsTextBoundaries.spacing : 0,
                        isLastLineOfParagraph: isLastLine,
                        nextParagraphMinY: nextMinY
                    )
                    inRowBand = band.contains(start.y)
                }
            }
            guard inRowBand else {
                traceInput(.outsideLine, at: start, offset: offset, band: false)
                return false
            }
            // Protect iPadOS system back-navigation edges using window coordinates when mounted,
            // so narrow Split View columns remain swipeable across their interior.
            let edgeStartX: CGFloat
            let edgeWidth: CGFloat
            if let win = tv.window {
                edgeStartX = tv.convert(start, to: win).x
                edgeWidth = win.bounds.width
            } else {
                edgeStartX = start.x
                edgeWidth = tv.bounds.width
            }
            let editing = tv.isFirstResponder && touchedRow == caretRow
            if editing {
                guard canIndent(tv, row: touchedRow, route: parent.route),
                      let selection = tv.selectedTextRange,
                      !tv.caretRect(for: selection.start).insetBy(dx: -10, dy: -4).contains(start),
                      DocsBlockSession.maySwipe(start: edgeStartX, width: edgeWidth, velocity: motion,
                                                selected: tv.selectedRange, marked: tv.markedTextRange != nil,
                                                editing: false, enabled: parent.allowBlockSwipe) else { return false }
            } else if !DocsBlockSession.maySwipeBlock(start: edgeStartX, width: edgeWidth, velocity: motion,
                                                 selected: tv.selectedRange, marked: tv.markedTextRange != nil,
                                                 bodyFocused: tv.isFirstResponder, touchedRow: touchedRow, caretRow: caretRow,
                                                 enabled: parent.allowBlockSwipe) {
                traceInput(.ineligible, at: start, offset: offset, band: true)
                return false
            }
            if offset < tv.textStorage.length {
                let attrs = tv.textStorage.attributes(at: offset, effectiveRange: nil)
                if editing && (attrs[.link] != nil || attrs[.attachment] != nil) {
                    var hitsSpecialGlyph = true
                    if lm.numberOfGlyphs > 0 {
                        let glyph = lm.glyphIndexForCharacter(at: offset)
                        if glyph < lm.numberOfGlyphs {
                            let gRect = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tv.textContainer)
                                .offsetBy(dx: tv.textContainerInset.left, dy: tv.textContainerInset.top)
                            hitsSpecialGlyph = gRect.insetBy(dx: -4, dy: -4).contains(start)
                        }
                    }
                    if hitsSpecialGlyph {
                        traceInput(.linkOrAttachment, at: start, offset: offset, band: true)
                        return false
                    }
                }
            }
            guard let frame = try? DocsDirectLayout.contentFrame(tv, index: blockIndex, row: touchedRow,
                                                                  width: parent.columnWidth, flow: flow),
                  !frame.isNull else {
                traceInput(.outsideLine, at: start, offset: offset, band: false)
                return false
            }
            swipeStart = (offset, parent.noteID, parent.externalDocumentUndoNonce,
                          blockIndex.blocks[touchedRow].id, frame, editing ? (tv.selectedRange, parent.route) : nil)
            traceInput(.accepted, at: start, offset: offset, band: true)
            return true
        }

        @objc func swipeBlock(_ pan: UIPanGestureRecognizer) {
            defer {
                if swipeStart == nil || pan.state == .ended || pan.state == .cancelled || pan.state == .failed {
                    pullFeedback.end()
                }
            }
            guard let tv = attachedTextView else {
                interruptBlockSwipe()
                return
            }
            guard parent.activeQuickPane() else { interruptBlockSwipe(); return }
            if let start = swipeStart, let edit = start.editing {
                let row = blockIndex.index(at: min(start.offset, blockIndex.length))
                guard pan.state == .began || pan.state == .changed || pan.state == .ended,
                      start.note == parent.noteID, start.revision == parent.externalDocumentUndoNonce,
                      canIndent(tv, row: row, route: edit.route), tv.selectedRange == edit.caret,
                      blockIndex.index(at: edit.caret.location) == row, blockIndex.blocks[row].id == start.id else {
                    swipeStart = nil
                    return
                }
                let delta = pullOrigin.delta(pan.translation(in: tv))
                let engaged = pullTracking.update(delta, zoom: parent.swipeZoom)
                let loc = blockIndex.starts[row]
                let attrs = loc < tv.textStorage.length
                    ? tv.textStorage.attributes(at: loc, effectiveRange: nil) : tv.typingAttributes
                let depth = DocsLists.depth(attrs[.paragraphStyle] as? NSParagraphStyle)
                let step = DocsBlockSession.indentationStep(direction: delta.x < 0 ? -1 : 1, depth: depth)
                if pan.state == .ended {
                    swipeStart = nil
                    guard engaged, let step else { return }
                    pullFeedback.end(committed: true)
                    execute(.indent(step), on: tv)
                } else if step != nil {
                    pullFeedback.show(in: tv, row: start.frame, x: delta.x, zoom: parent.swipeZoom, removing: false, ink: parent.defaultForeground)
                } else {
                    pullFeedback.end()
                }
                return
            }
            switch pan.state {
            case .began, .changed:
                if pan.state == .began { swipeDirect = nil }
                // Once the overlay opens, new swipes are disabled. The original
                // recognizer may continue only for the layout it actually created.
                guard let start = swipeStart, !parent.isReadOnly,
                      DocsBlockSession.acceptsSwipe(enter: parent.allowBlockSwipe,
                                                    active: swipeDirect?.layout.id, current: parent.directSelectionID()),
                      tv.markedTextRange == nil, tv.selectedRange.length == 0,
                      parent.isCurrent(start.note, start.revision) else {
                    if let active = swipeDirect, parent.directSelectionID() == active.layout.id {
                        parent.finishDirectSwipe([], false)
                    }
                    swipeDirect = nil
                    swipeStart = nil
                    return
                }
                let delta = pullOrigin.delta(pan.translation(in: tv))
                let engaged = pullTracking.update(delta, zoom: parent.swipeZoom)
                if swipeDirect == nil {
                    pullFeedback.show(in: tv, row: start.frame, x: delta.x, zoom: parent.swipeZoom, removing: false, ink: parent.defaultForeground)
                    guard engaged else { return }
                    let touchedRow = blockIndex.index(at: start.offset)
                    let caretRow = blockIndex.index(at: min(max(0, tv.selectedRange.location), blockIndex.length))
                    guard blockIndex.blocks[touchedRow].id == start.id,
                          (!tv.isFirstResponder || touchedRow != caretRow) else {
                        traceInput(.rowChanged, at: pan.location(in: tv), offset: start.offset)
                        swipeStart = nil
                        return
                    }
                    traceInput(.selected, at: pan.location(in: tv), offset: start.offset)
                    if tv.isFirstResponder { tv.resignFirstResponder() }
                    guard let layout = parent.beginDirectSwipe(start.offset),
                          let startIndex = layout.rows.firstIndex(where: { $0.id == layout.initial }) else {
                        swipeStart = nil
                        return
                    }
                    swipeDirect = (layout, startIndex, [layout.initial])
                }
                guard var active = swipeDirect else { return }
                pullFeedback.show(in: tv, row: start.frame, x: delta.x, zoom: parent.swipeZoom, removing: false, ink: parent.defaultForeground)
                let next = active.layout.entrySelection(from: active.startIndex, at: pan.location(in: tv),
                                                        offsetY: tv.contentOffset.y, engaged: engaged,
                                                        previous: active.current)
                if next != active.current {
                    active.current = next
                    swipeDirect = active
                    parent.updateDirectSelection(next)
                }
            case .ended:
                defer {
                    swipeStart = nil
                    swipeDirect = nil
                }
                if let active = swipeDirect {
                    guard parent.directSelectionID() == active.layout.id else { return }
                    let valid = !parent.isReadOnly && tv.markedTextRange == nil &&
                        swipeStart.map { parent.isCurrent($0.note, $0.revision) } == true
                    let delta = pullOrigin.delta(pan.translation(in: tv))
                    let engaged = pullTracking.update(delta, zoom: parent.swipeZoom)
                    let finalIDs = active.layout.entrySelection(from: active.startIndex, at: pan.location(in: tv),
                                                               offsetY: tv.contentOffset.y, engaged: engaged,
                                                               previous: active.current)
                    pullFeedback.end(committed: valid && !finalIDs.isEmpty)
                    parent.finishDirectSwipe(finalIDs, valid && !finalIDs.isEmpty)
                    return
                }
                guard let start = swipeStart,
                      parent.allowBlockSwipe, !parent.isReadOnly, tv.markedTextRange == nil,
                      tv.selectedRange.length == 0, parent.isCurrent(start.note, start.revision) else {
                    traceInput(.stale, at: pan.location(in: tv), offset: swipeStart?.offset)
                    return
                }
                let touchedRow = blockIndex.index(at: start.offset)
                let caretRow = blockIndex.index(at: min(max(0, tv.selectedRange.location), blockIndex.length))
                guard blockIndex.blocks[touchedRow].id == start.id,
                      (!tv.isFirstResponder || touchedRow != caretRow) else {
                    traceInput(.rowChanged, at: pan.location(in: tv), offset: start.offset)
                    return
                }
                let delta = pullOrigin.delta(pan.translation(in: tv))
                guard DocsBlockPull.engages(delta, zoom: parent.swipeZoom) else {
                    traceInput(.shortOrVertical, at: pan.location(in: tv), offset: start.offset)
                    return
                }
                traceInput(.selected, at: pan.location(in: tv), offset: start.offset)
                if tv.isFirstResponder { tv.resignFirstResponder() }
                pullFeedback.show(in: tv, row: start.frame, x: delta.x, zoom: parent.swipeZoom, removing: false, ink: parent.defaultForeground)
                guard let layout = parent.beginDirectSwipe(start.offset) else { return }
                guard let first = layout.rows.firstIndex(where: { $0.id == layout.initial }) else {
                    parent.finishDirectSwipe([], false)
                    return
                }
                let finalIDs = layout.entrySelection(from: first, at: pan.location(in: tv),
                                                     offsetY: tv.contentOffset.y, engaged: true,
                                                     previous: [layout.initial])
                parent.finishDirectSwipe(finalIDs, !finalIDs.isEmpty)
                pullFeedback.end(committed: !finalIDs.isEmpty)
            case .cancelled, .failed:
                if let active = swipeDirect, parent.directSelectionID() == active.layout.id {
                    parent.finishDirectSwipe([], false)
                }
                swipeDirect = nil
                traceInput(.cancelled, at: pan.location(in: tv), offset: swipeStart?.offset)
                swipeStart = nil
            default: break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if let pan = blockSwipe, gestureRecognizer === pan {
                return otherGestureRecognizer.view is UIScrollView && otherGestureRecognizer is UIPanGestureRecognizer
            }
            // Word selection only waits on touches that actually begin in
            // a valid gap. DocsGapTap fails on the first touch everywhere else.
            guard gestureRecognizer is DocsGapTap, let tap = otherGestureRecognizer as? UITapGestureRecognizer else { return false }
            return tap.view === attachedTextView && tap.numberOfTapsRequired == 2 && tap.numberOfTouchesRequired == 1
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is DocsGapTap || otherGestureRecognizer is DocsGapTap {
                let other = gestureRecognizer is DocsGapTap ? otherGestureRecognizer : gestureRecognizer
                guard let tap = other as? UITapGestureRecognizer else { return false }
                return tap.numberOfTapsRequired == 1 && tap.numberOfTouchesRequired == 1
            }
            return true
        }

        weak var quickTap: DocsQuickTap?
        private let tagDecoration = DocsTagDecoration()
        private var emoji: DocsEmojiMenu?
        private var emojiTyping = false

        private func endEmoji() {
            emojiTyping = false
            guard emoji != nil else { return }
            emoji = nil
            parent.onEmoji(nil)
        }

        private func emojiToken(in tv: UITextView) -> DocsEmoji.Token? {
            guard parent.projectsPages, !parent.isReadOnly, !parent.isSlashMenuOpen,
                  !isApplyingUndoRedo, !loadingText, mention == nil, tv.isEditable, tv.isFirstResponder,
                  parent.mayRevealTyping(), ownsLayout(tv, parent.noteID, parent.externalDocumentUndoNonce, parent.route),
                  let token = DocsEmoji.token(tv.textStorage.string as NSString, selection: tv.selectedRange,
                                              marked: tv.markedTextRange != nil),
                  canEditVisibleSelection(token.range),
                  blockIndex.blocks[blockIndex.index(at: token.range.location)].content == nil,
                  !(pendingOffsets ?? parent.collectionOffsets).values.contains(where: { NSLocationInRange($0, token.range) })
            else { return nil }
            var valid = true
            tv.textStorage.enumerateAttributes(in: token.range) { run, _, stop in
                if run[.link] != nil || run[.attachment] != nil ||
                    (run[.font] as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true {
                    valid = false
                    stop.pointee = true
                }
            }
            return valid ? token : nil
        }

        private func updateEmoji(in tv: UITextView) {
            guard emojiTyping else { endEmoji(); return }
            emojiTyping = false
            guard let token = emojiToken(in: tv) else { endEmoji(); return }
            let choices = DocsEmoji.choices(token.key)
            guard !choices.isEmpty else { endEmoji(); return }
            let menu = DocsEmojiMenu(owner: parent.noteID, revision: parent.externalDocumentUndoNonce,
                                     route: parent.route, edit: bodyEdit, token: token, choices: choices)
            emoji = menu
            parent.onEmoji(menu)
        }

        func currentEmoji(in tv: UITextView) -> DocsEmojiMenu? {
            guard let menu = emoji, ownsLayout(tv, menu.owner, menu.revision, menu.route),
                  bodyEdit == menu.edit, emojiToken(in: tv) == menu.token else { return nil }
            return menu
        }

        func emojiKey(_ input: String, id: UUID, in tv: UITextView) {
            guard var menu = currentEmoji(in: tv), menu.id == id else { return }
            switch input {
            case UIKeyCommand.inputEscape: endEmoji()
            case "\r":
                if let glyph = menu.highlighted { finishEmoji(id, glyph: glyph, in: tv) }
            case UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow:
                menu.move(input == UIKeyCommand.inputDownArrow ? 1 : -1)
                emoji = menu
                parent.onEmoji(menu)
            default: break
            }
        }

        func finishEmoji(_ id: UUID, glyph: String?, in tv: UITextView) {
            guard emoji?.id == id else { return }
            guard let glyph, let menu = currentEmoji(in: tv),
                  menu.choices.contains(where: { $0.glyph == glyph }) else { endEmoji(); return }
            endEmoji()
            let range = menu.token.range
            let attrs = tv.textStorage.attributes(at: range.location, effectiveRange: nil)
            let value = NSAttributedString(string: glyph, attributes: attrs)
            editOccurrences(in: tv, edits: [(range, value)],
                            selection: NSRange(location: range.location + value.length, length: 0))
            syncStyleSnapshot(from: tv)
            updateCursorAndSlashMenu(in: tv)
        }

        private var mention: DocsMentionQuery?
        private var mentionStart: Int?

        private func endMention() {
            mentionStart = nil
            guard mention != nil else { return }
            mention = nil
            parent.onMention(nil)
        }

        private func updateMention(_ tv: UITextView) {
            guard mentionStart != nil || mention != nil else { return }
            defer { mentionStart = nil }
            guard parent.projectsPages, tv.isFirstResponder, tv.markedTextRange == nil,
                  !parent.isReadOnly, !parent.isSlashMenuOpen, !isApplyingUndoRedo, !loadingText,
                  parent.mayRevealTyping(), tv.selectedRange.length == 0 else { endMention(); return }
            let text = tv.textStorage.string as NSString
            if let start = mentionStart {
                endMention()
                mention = DocsMentionQuery(owner: parent.noteID, revision: parent.externalDocumentUndoNonce,
                                           route: parent.route, index: blockIndex, text: text, start: start,
                                           caret: tv.selectedRange.location,
                                           recent: DocsRecentMentionCache.shared.recentIDs(for: parent.noteID))
            }
            guard var menu = mention, ownsLayout(tv, menu.owner, menu.revision, menu.route),
                  menu.update(text: text, index: blockIndex, selection: tv.selectedRange, edit: bodyEdit),
                  canEditVisibleSelection(menu.range), !rangeContainsLink(in: tv.textStorage, range: menu.range)
            else { endMention(); return }
            mention = menu
            parent.onMention(menu)
        }

        func currentMention(in tv: UITextView) -> DocsMentionQuery? {
            guard let menu = mention, parent.projectsPages, !parent.isSlashMenuOpen,
                  tv.isEditable, tv.isFirstResponder, tv.markedTextRange == nil, parent.mayRevealTyping(),
                  ownsLayout(tv, menu.owner, menu.revision, menu.route), bodyEdit == menu.edit,
                  tv.selectedRange == NSRange(location: NSMaxRange(menu.range), length: 0) else { return nil }
            return menu
        }

        func mentionKey(_ input: String, id: UUID, in tv: UITextView) {
            guard var menu = currentMention(in: tv), menu.id == id else { return }
            switch input {
            case UIKeyCommand.inputEscape: endMention()
            case "\r":
                if let destination = menu.highlighted { _ = finishMention(id, destination: destination, in: tv) }
            case UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow:
                menu.move(by: input == UIKeyCommand.inputDownArrow ? 1 : -1)
                mention = menu
                parent.onMention(menu)
            default: break
            }
        }

        func finishMention(_ id: UUID, destination: UUID?, in tv: UITextView) -> Bool {
            guard let menu = mention, menu.id == id else { return false }
            endMention()
            guard let destination else { return true }
            guard parent.projectsPages, !parent.isReadOnly, !parent.isSlashMenuOpen,
                  tv.isEditable, tv.isFirstResponder, tv.markedTextRange == nil, parent.mayRevealTyping(),
                  ownsLayout(tv, menu.owner, menu.revision, menu.route), bodyEdit == menu.edit,
                  tv.selectedRange == NSRange(location: NSMaxRange(menu.range), length: 0),
                  let choice = menu.matches.first(where: { $0.id == destination }),
                  blockIndex.location(of: destination) != nil,
                  canEditVisibleSelection(menu.range), NSMaxRange(menu.range) <= tv.textStorage.length,
                  (tv.textStorage.string as NSString).substring(with: menu.range) == menu.prefix + menu.query,
                  !rangeContainsLink(in: tv.textStorage, range: menu.range),
                  !(pendingOffsets ?? parent.collectionOffsets).values.contains(where: { NSLocationInRange($0, menu.range) })
            else { return false }
            let address = TextBlockAddress(noteID: menu.owner, blockID: destination)
            var plain = tv.typingAttributes
            plain[.attachment] = nil
            if plain[.link] != nil { stripLinkFormatting(from: &plain) }
            var attrs = plain
            attrs[.link] = address.url
            let value = NSAttributedString(string: choice.title, attributes: attrs)
            let caret = NSRange(location: menu.start + value.length, length: 0)
            editOccurrences(in: tv, edits: [(menu.range, value)], selection: caret)
            tv.typingAttributes = plain
            guard menu.start < tv.textStorage.length,
                  tv.textStorage.attribute(.link, at: menu.start, effectiveRange: nil) as? URL == address.url
            else { return false }
            DocsRecentMentionCache.shared.record(noteID: menu.owner, blockID: destination)
            syncStyleSnapshot(from: tv)
            updateCursorAndSlashMenu(in: tv)
            return true
        }

        private var tagSelection: NSRange?

        var canOpenQuick: Bool {
            guard parent.projectsPages, parent.quickEligible, !parent.isSlashMenuOpen,
                  let tv = attachedTextView, tv.window != nil, tv.markedTextRange == nil else { return false }
            return owns(tv, parent.noteID, parent.externalDocumentUndoNonce)
        }

        @objc func openQuick() {
            guard canOpenQuick else { return }
            parent.onQuickOpen()
        }

        private func offerTag(_ token: DocsTagToken?, in tv: UITextView, tapped: Bool) {
            guard parent.projectsPages, owns(tv, parent.noteID, parent.externalDocumentUndoNonce) else { return }
            guard let token, !parent.isSlashMenuOpen, tv.markedTextRange == nil,
                  canEditVisibleSelection(token.range), tapped || !parent.isReadOnly else {
                if tagSelection != nil { tagSelection = nil; parent.onTag(nil) }
                return
            }
            tagSelection = tv.selectedRange
            parent.onTag(.init(owner: parent.noteID, revision: parent.externalDocumentUndoNonce,
                               edit: bodyEdit, token: token, tapped: tapped))
        }

        func replaceTag(_ edit: DocsTagEdit, name: String, in tv: UITextView) -> Bool {
            let range = edit.token.range
            guard parent.projectsPages, !parent.isReadOnly, tv.markedTextRange == nil,
                  owns(tv, edit.owner, edit.revision), bodyEdit == edit.edit,
                  DocsInlineTags.valid(name), canEditVisibleSelection(range),
                  DocsInlineTags.scan(tv.textStorage.string, index: blockIndex, rich: tv.textStorage,
                                      caret: NSMaxRange(range)).contains(edit.token) else { return false }
            let attributes = tv.textStorage.attributes(at: range.location, effectiveRange: nil)
            let replacement = NSAttributedString(string: "#" + name, attributes: attributes)
            tagSelection = nil
            if edit.token.name != name {
                replaceWithUndo(in: tv, range: range, replacement: replacement)
            }
            tv.selectedRange = NSRange(location: range.location + replacement.length, length: 0)
            captureSelection(from: tv)
            return true
        }

        @objc func handleTwoFingerUndo() {
            guard !parent.projectsPages || quickTap?.historyCount == 2 else { return }
            guard !parent.isReadOnly, parent.twoFingerUndoEnabled else { return }
            parent.onTriggerTwoFingerUndo()
        }

        @objc func handleThreeFingerRedo() {
            guard !parent.projectsPages || quickTap?.historyCount == 3 else { return }
            guard !parent.isReadOnly, parent.threeFingerRedoEnabled else { return }
            parent.onTriggerThreeFingerRedo()
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            guard owns(textView, parent.noteID, parent.externalDocumentUndoNonce) else { return }
            observe(.beganEditing, textView)
            if parent.projectsPages { (textView.layoutManager as? DocsFlowManager)?.refreshMathSelection(textView) }
            isLocallyEditing = true
            parent.bodyFocused = true
            captureSelection(from: textView)
            sanitizeLinkTypingAttributesIfNeeded(in: textView, forceStripLink: textView.textStorage.length == 0)
            syncStyleSnapshot(from: textView)
            syncUndoRedoState(from: textView)
        }

        private var pendingTypedBlock: (shortcut: DocsTypedBlock, owner: UUID, revision: Int, route: DocsPageRoute)?

        func textViewDidEndEditing(_ textView: UITextView) {
            pendingTypedBlock = nil
            observe(.endEditing, textView)
            if parent.projectsPages { (textView.layoutManager as? DocsFlowManager)?.refreshMathSelection(textView) }
            guard owns(textView, parent.noteID, parent.externalDocumentUndoNonce) else {
                observe(.rejectedSave, textView)
                return
            }
            endMention()
            endEmoji()
            isLocallyEditing = false
            parent.bodyFocused = false
            parent.slashState = nil
            if parent.activeRowRect != .zero { parent.activeRowRect = .zero }
            activeEditGroup = .none
            lastEditEndLocation = nil
            // Search takes focus while SwiftUI is mounting the Insert panel.
            // Capture already flushed edits. Re-encoding a clean body here can
            // invalidate the captured selection before the first Return.
            if !parent.isReadOnly { flushPendingCommitIfNeeded(from: textView) }
            syncUndoRedoState(from: textView)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard owns(textView, parent.noteID, parent.externalDocumentUndoNonce) else { return }
            if writing != nil && currentBoundary() == nil { clearBoundary() }
            if parent.projectsPages { (textView.layoutManager as? DocsFlowManager)?.refreshMathSelection(textView) }
            if let active = emoji {
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView, self.emoji?.id == active.id else { return }
                    if self.currentEmoji(in: textView) == nil { self.endEmoji() }
                }
            }
            if let current = mention {
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView, self.mention?.id == current.id,
                          self.ownsLayout(textView, current.owner, current.revision, current.route) else { return }
                    if textView.selectedRange != NSRange(location: NSMaxRange(current.range), length: 0) ||
                        self.bodyEdit != current.edit || textView.markedTextRange != nil { self.endMention() }
                }
            }
            if let selection = tagSelection, selection != textView.selectedRange {
                tagSelection = nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.tagSelection == nil else { return }
                    self.parent.onTag(nil)
                }
            }
            // Keep collapsed cursor off non-editable divider attachment lines
            let sel = textView.selectedRange
            if sel.length == 0, sel.location < textView.textStorage.length {
                if textView.textStorage.attribute(.attachment, at: sel.location, effectiveRange: nil) is VeritasDividerAttachment {
                    let ns = (textView.text ?? "") as NSString
                    let nextLine = min(ns.length, NSMaxRange(ns.lineRange(for: NSRange(location: sel.location, length: 0))))
                    if nextLine != sel.location {
                        textView.selectedRange = NSRange(location: nextLine, length: 0)
                        return
                    }
                }
            }
            if !isApplyingUndoRedo {
                if sel.length > 0 || sel.location != lastEditEndLocation {
                    activeEditGroup = .none
                }
                sanitizeLinkTypingAttributesIfNeeded(
                    in: textView,
                    forceStripLink: textView.textStorage.length == 0 || pendingStripLinkFormatting
                )
            }
            captureSelection(from: textView)
            syncStyleSnapshot(from: textView)
            updateCursorAndSlashMenu(in: textView)
            syncUndoRedoState(from: textView)
        }

        private func captureSelection(from tv: UITextView) {
            let sel = tv.selectedRange
            guard sel.location != NSNotFound else { return }
            let len = tv.textStorage.length
            let clampedLoc = max(0, min(sel.location, len))
            let clampedLen = max(0, min(sel.length, len - clampedLoc))
            let clamped = NSRange(location: clampedLoc, length: clampedLen)
            if tv.isFirstResponder || clamped.length > 0 {
                savedSelectionRange = clamped
            }
            let selectedSnippet: String
            if clamped.length > 0 {
                selectedSnippet = ((tv.text ?? "") as NSString).substring(with: clamped).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                selectedSnippet = ""
            }
            let owner = parent.noteID, version = parent.externalDocumentUndoNonce
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, self.owns(tv, owner, version), tv.selectedRange == clamped else { return }
                if self.parent.selectedTextForLink != selectedSnippet {
                    self.parent.selectedTextForLink = selectedSnippet
                }
            }
        }

        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard textView.isEditable else { return nil }
            let ns = (textView.text ?? "") as NSString
            let safeLoc = max(0, min(range.location, ns.length))
            let safeLen = max(0, min(range.length, ns.length - safeLoc))
            let safeRange = NSRange(location: safeLoc, length: safeLen)
            let picked = safeLen > 0 ? ns.substring(with: safeRange) : ""
            savedSelectionRange = safeRange

            var customActions: [UIMenuElement] = []
            let linkProbeLoc = linkProbeLocation(in: textView.textStorage, selection: safeRange)
            let hasLink = (linkProbeLoc != nil) || rangeContainsLink(in: textView.textStorage, range: safeRange)

            let addLinkAction = UIAction(
                title: hasLink ? "Edit Link..." : "Add Link...",
                image: UIImage(systemName: "link")
            ) { [weak self] _ in
                guard let self else { return }
                self.savedSelectionRange = safeRange
                DispatchQueue.main.async {
                    self.parent.onRequestAddLinkFromMenu(picked)
                }
            }
            customActions.append(addLinkAction)

            if !picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let copyExcerptAction = UIAction(
                    title: "Copy Linked Excerpt",
                    image: UIImage(systemName: "link.badge.plus")
                ) { [weak self] _ in
                    self?.parent.onCopyTextExcerpt(picked)
                }
                customActions.append(copyExcerptAction)

                if parent.hasOppositeSplitPane {
                    let sendExcerptAction = UIAction(
                        title: "Send Excerpt to Split Pane",
                        image: UIImage(systemName: "arrow.right.doc.on.clipboard")
                    ) { [weak self] _ in
                        self?.parent.onSendTextExcerptToSplit(picked)
                    }
                    customActions.append(sendExcerptAction)
                }
            }

            if hasLink {
                let removeLinkAction = UIAction(
                    title: "Remove Link",
                    image: UIImage(systemName: "link.badge.minus"),
                    attributes: .destructive
                ) { [weak self, weak textView] _ in
                    guard let self, let textView else { return }
                    self.removeLink(in: textView, charLocation: linkProbeLoc)
                }
                customActions.append(removeLinkAction)
            }

            if parent.allowBlockSwipe, textView.markedTextRange == nil {
                let owner = parent.noteID, revision = parent.externalDocumentUndoNonce
                let edit = bodyEdit
                var actions = DocsBodyAction.allCases.map { action in
                    UIAction(title: action.rawValue) { [weak self, weak textView] _ in
                        guard let self, let textView, textView.selectedRange == safeRange,
                              self.owns(textView, owner, revision), self.bodyEdit == edit else { return }
                        _ = self.bodyAction(action)
                    }
                }
                if safeLen > 0, blockIndex.index(at: safeLoc) != blockIndex.index(at: NSMaxRange(safeRange) - 1),
                   let merge = parent.nativeMerge(safeRange) {
                    actions.append(UIAction(title: "Merge Into One Block", image: UIImage(systemName: "text.alignleft")) {
                        [weak self, weak textView] _ in
                        guard let self, let textView, textView.selectedRange == safeRange,
                              textView.markedTextRange == nil, self.owns(textView, owner, revision),
                              self.bodyEdit == edit else { return }
                        merge()
                    })
                }
                customActions.append(UIMenu(title: "Blocks", children: actions))
            }
            return UIMenu(children: customActions + suggestedActions)
        }

        func textViewDidChange(_ textView: UITextView) {
            let pending = pendingTypedBlock
            pendingTypedBlock = nil
            guard owns(textView, parent.noteID, parent.externalDocumentUndoNonce) else {
                observe(.rejectedSave, textView)
                return
            }
            (textView.layoutManager as? DocsFlowManager)?.endFold()
            observe(.changed, textView)
            updateMention(textView)
            updateEmoji(in: textView)
            if let before = installedBody, !loadingText, !isApplyingUndoRedo, !parent.isReadOnly,
               before.string != textView.textStorage.string {
                // The model still contains the installed IDs and anchors. The
                // coordinator's index and pending offsets already follow TextKit.
                let caret = min(before.length, textView.selectedRange.location)
                let snapshot = TextDocUndoSnapshot(attributedText: before,
                                                   selectedRange: firstEditRange ?? NSRange(location: caret, length: 0),
                                                   typingAttributes: textView.typingAttributes,
                                                   textBlocks: parent.textBlocks, collectionOffsets: parent.collectionOffsets)
                recordTextUndo(snapshot, for: textView)
                observe(.firstEditRecovered, textView)
            }
            if !isApplyingUndoRedo {
                sanitizeLinkTypingAttributesIfNeeded(
                    in: textView,
                    forceStripLink: textView.textStorage.length == 0 || pendingStripLinkFormatting
                )
                pendingStripLinkFormatting = false
            }
            scheduleDebouncedSaveAttributedText(from: textView)
            syncStyleSnapshot(from: textView)
            recomputeMeasuredHeightOnly(for: textView)
            scheduleViewport(textView)
            scheduleDebouncedHeadingsAndSearch(for: textView)
            updateCursorAndSlashMenu(in: textView)
            if parent.projectsPages && !isApplyingUndoRedo && !loadingText {
                offerTag(tagDecoration.completion(in: textView, index: blockIndex), in: textView, tapped: false)
            }
            syncUndoRedoState(from: textView)
            if let pending, !isApplyingUndoRedo, !loadingText, textView.isFirstResponder,
               textView.markedTextRange == nil, parent.projectsPages, !parent.isReadOnly,
               ownsLayout(textView, pending.owner, pending.revision, pending.route),
               pending.shortcut.matches(blockIndex, text: textView.textStorage.string as NSString,
                                        selection: textView.selectedRange),
               flow.allows(pending.shortcut.range, in: blockIndex),
               !rangeContainsLink(in: textView.textStorage, range: pending.shortcut.range) {
                parent.onTypedBlock(pending.shortcut)
            }
        }

        func beginWriting(_ text: String, in tv: UITextView, rich: NSAttributedString? = nil) -> Bool {
            guard let gap = currentBoundary(), tv.markedTextRange == nil, tv.isEditable,
                  let edit = try? gap.edit(text, in: blockIndex, text: tv.textStorage.string as NSString,
                                           anchors: pendingOffsets ?? parent.collectionOffsets) else {
                clearBoundary()
                return false
            }
            endEditGroup()
            // The new index preserves the owner even when its paragraph was
            // empty. Applying the ordinary equal-offset shift again would
            // place the object after the new text.
            pushWordBoundaryUndoForInsertion(text: text, range: NSRange(location: gap.insertion + 1, length: 0), in: tv)
            let attrs = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
            clearBoundary()
            loadingText = true
            bodyEdit &+= 1
            blockIndex = edit.index
            pendingOffsets = edit.offsets
            let value = NSMutableAttributedString(string: edit.replacement, attributes: attrs)
            if let rich {
                value.replaceCharacters(in: NSRange(location: 1, length: rich.length), with: rich)
            }
            tv.textStorage.insert(value, at: gap.insertion)
            tv.selectedRange = NSRange(location: edit.caret, length: 0)
            tv.typingAttributes = attrs
            savedSelectionRange = tv.selectedRange
            loadingText = false
            textViewDidChange(tv)
            return true
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if let key = (textView as? WordUndoTextView)?.forwardedKey,
               key.range == range, key.text == text { return true }
            return allowChange(textView, range: range, text: text, typing: true)
        }

        private func applyLineShortcut(_ tv: UITextView, text: NSString, caret: Int, typed: String) -> Bool {
            let row = blockIndex.index(at: caret)
            let block = blockIndex.blocks[row]
            let start = blockIndex.starts[row]
            guard block.kind == .paragraph, block.content == nil, block.task == nil,
                  caret > start, caret - start <= 4, caret <= text.length,
                  caret == text.length || [10, 13, 0x2029].contains(Int(text.character(at: caret))),
                  !flow.hidden.contains(row), !flow.previews.contains(row) else { return false }
            let source = NSRange(location: start, length: caret - start)
            let prefix = text.substring(with: source)
            guard flow.allows(source, in: blockIndex),
                  !rangeContainsLink(in: tv.textStorage, range: source),
                  !(pendingOffsets ?? parent.collectionOffsets).values.contains(where: { blockIndex.index(at: $0) == row })
            else { return false }

            if typed == "-", let divider = DocsTypedDivider(prefix + typed) {
                let body = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                let replacement = divider.rendered(dark: parent.isPaperDark, width: max(220, parent.columnWidth - 4),
                                                   pageRule: parent.pageStyle?.separatorStyle, body: body)
                let target = NSRange(location: start + replacement.length, length: 0)
                editOccurrences(in: tv, edits: [(source, replacement)], selection: target)
                tv.typingAttributes = body
                syncStyleSnapshot(from: tv)
                updateCursorAndSlashMenu(in: tv)
                return true
            }
            guard typed == " ", let shortcut = DocsLineShortcut(prefix) else { return false }
            var attrs = tv.typingAttributes
            attrs[.attachment] = nil
            if attrs[.link] != nil { stripLinkFormatting(from: &attrs) }
            let marker: String
            switch shortcut {
            case .marker(let value):
                marker = value
                if value == "☑ " { attrs[.strikethroughStyle] = nil }
            case .heading, .quote:
                marker = ""
            }

            endEditGroup()
            pushUndoSnapshot(for: tv)
            suppressNextUndoPush = true
            defer { suppressNextUndoPush = false }
            isApplyingUndoRedo = true
            tv.textStorage.replaceCharacters(in: source, with: NSAttributedString(string: marker, attributes: attrs))
            tv.selectedRange = NSRange(location: start + marker.utf16.count, length: 0)
            savedSelectionRange = tv.selectedRange
            tv.typingAttributes = attrs
            isApplyingUndoRedo = false
            if case .heading(let role) = shortcut {
                execute(.applyBlockStyle(role), on: tv)
            } else {
                if case .quote = shortcut { blockIndex.setFocusRule(true, rows: row...row) }
                if marker == "☑ " { tv.typingAttributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                saveAttributedText(from: tv)
                syncStyleSnapshot(from: tv)
                recomputeHeightAndHeadings(for: tv)
                syncUndoRedoState(from: tv)
            }
            captureSelection(from: tv)
            updateCursorAndSlashMenu(in: tv)
            return true
        }

        private func allowChange(_ textView: UITextView, range: NSRange, text: String, typing: Bool) -> Bool {
            emojiTyping = false
            mentionStart = nil
            if mention != nil && (!typing || textView.markedTextRange != nil || text.utf16.count > 2 ||
                text.contains(where: { $0.isNewline })) { endMention() }
            pendingTypedBlock = nil
            guard !isApplyingUndoRedo else { return true }
            guard owns(textView, parent.noteID, parent.externalDocumentUndoNonce) else { return false }
            if let token = parent.flushBox.literalSlash, range.location <= token.location {
                parent.flushBox.literalSlash = nil
            }
            if writing != nil, textView.markedTextRange == nil {
                if range == textView.selectedRange && !text.isEmpty { _ = beginWriting(text, in: textView) }
                else { clearBoundary() }
                return false
            }
            if parent.isSlashMenuOpen && !parent.isReadOnly && textView.markedTextRange == nil && (text == "\n" || text == "\r") {
                let owner = parent.noteID, revision = parent.externalDocumentUndoNonce, route = parent.route
                let edit = bodyEdit, selection = textView.selectedRange, query = parent.slashState
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView, self.ownsLayout(textView, owner, revision, route),
                          self.bodyEdit == edit, self.parent.isSlashMenuOpen, self.parent.slashState == query,
                          textView.selectedRange == selection, textView.markedTextRange == nil else { return }
                    self.parent.onSlashConfirmSelection()
                }
                return false
            }
            let ns = (textView.text ?? "") as NSString

            if typing, parent.projectsPages, !parent.isReadOnly, textView.markedTextRange == nil,
               DocsPageBreakTyping.targetsBoundary(range: range, selection: textView.selectedRange,
                                                   replacement: text, in: blockIndex, text: ns),
               flow.allows(range, in: blockIndex),
               let decision = DocsPageBreakTyping.edit(
                    range: range, replacement: text, in: blockIndex, text: ns,
                    visible: pageBreakVisibleRows(at: range.location, in: textView),
                    protected: pageBreakProtectedRows(),
                    marked: textView.markedTextRange != nil) {
                switch decision {
                case .stay(let caret):
                    let safe = max(0, min(caret, ns.length))
                    textView.selectedRange = NSRange(location: safe, length: 0)
                    savedSelectionRange = textView.selectedRange
                case .replace(let editRange, let replacement, let caret):
                    var attrs = textView.typingAttributes
                    attrs.removeValue(forKey: .attachment)
                    guard flow.allows(editRange, in: blockIndex) else { return false }
                    if attrs[.link] != nil { stripLinkFormatting(from: &attrs) }
                    replaceWithUndo(in: textView, range: editRange,
                                    replacement: NSAttributedString(string: replacement, attributes: attrs))
                    let safe = max(0, min(caret, textView.textStorage.length))
                    textView.selectedRange = NSRange(location: safe, length: 0)
                    savedSelectionRange = textView.selectedRange
                    textView.typingAttributes = attrs
                }
                return false
            }

            if parent.projectsPages && blockIndex.length == ns.length && textView.markedTextRange == nil {
                let row = blockIndex.index(at: range.location)
                guard flow.allows(range, in: blockIndex) else { return false }
                // An empty whiteboard owner is a layout anchor. Typing on its
                // leading line creates a sibling paragraph, keeping the board's
                // ID on the right via TextBlockIndex.replace's keepRight rule.
                if !parent.isReadOnly, range == textView.selectedRange, range.length == 0,
                   range.location == blockIndex.starts[row], !text.isEmpty,
                   !text.contains(where: { $0.isNewline }), case .whiteboard? = blockIndex.blocks[row].content,
                   range.location == ns.length || [10, 13, 0x2029].contains(Int(ns.character(at: range.location))) {
                    let value = NSAttributedString(string: text + "\n", attributes: textView.typingAttributes)
                    editOccurrences(in: textView, edits: [(range, value)],
                                    selection: NSRange(location: range.location + text.utf16.count, length: 0))
                    updateCursorAndSlashMenu(in: textView)
                    return false
                }
                if range.length > 0, !parent.isReadOnly, range == textView.selectedRange,
                   let close = ["(": ")", "[": "]", "{": "}"][text],
                   DocsTextBoundaries.complete(range, in: ns) {
                    let last = blockIndex.index(at: NSMaxRange(range))
                    let marker = DocsMarker(ns.substring(with: blockIndex.range(row)))
                    let endMarker = DocsMarker(ns.substring(with: blockIndex.range(last)))
                    guard range.location >= blockIndex.starts[row] + marker.text.utf16.count,
                          NSMaxRange(range) >= blockIndex.starts[last] + endMarker.text.utf16.count,
                          (row...last).allSatisfy({ blockIndex.blocks[$0].kind == .paragraph &&
                              blockIndex.blocks[$0].content == nil }),
                          !ns.substring(with: range).contains("\u{FFFC}") else { return false }
                    var attrs = textView.typingAttributes
                    attrs.removeValue(forKey: .attachment)
                    stripLinkFormatting(from: &attrs)
                    editOccurrences(in: textView, edits: [
                        (NSRange(location: NSMaxRange(range), length: 0), NSAttributedString(string: close, attributes: attrs)),
                        (NSRange(location: range.location, length: 0), NSAttributedString(string: text, attributes: attrs))
                    ], selection: NSRange(location: range.location + 1, length: range.length))
                    return false
                }
                if (text == "\n" || text == "\r"), range.length == 0 {
                    let block = blockIndex.blocks[row]
                    if block.kind == .section && parent.route.folded.contains(block.id) {
                        parent.insertAfterSection(block.id)
                        return false
                    }
                    if block.kind != .paragraph, row + 1 < blockIndex.end(of: row) {
                        if flow.hidden.contains(row + 1) || flow.previews.contains(row + 1) {
                            parent.revealBlock(blockIndex.blocks[row + 1].id)
                        } else {
                            textView.selectedRange = NSRange(location: blockIndex.starts[row + 1], length: 0)
                            textView.typingAttributes = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                        }
                        return false
                    }
                    if !parent.isReadOnly, block.kind == .paragraph, block.content == nil, block.task == nil,
                       let parentRow = blockIndex.parent(of: row),
                       blockIndex.blocks[parentRow].kind == .section,
                       row == blockIndex.end(of: parentRow) - 1,
                       DocsMarker(ns.substring(with: blockIndex.range(row))).kind == .plain,
                       ns.substring(with: blockIndex.range(row)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       !(pendingOffsets ?? parent.collectionOffsets).values.contains(where: { blockIndex.index(at: $0) == row }) {
                        parent.liftEmptyChild(block.id)
                        return false
                    }
                }
            }

            // A single paragraph cannot own two cards. Reject a separator-only
            // join between cards or across a folded section boundary. Larger
            // intentional selections remain deletable.
            if text.isEmpty, range.length > 0, range.length <= 2,
               NSMaxRange(range) <= ns.length, blockIndex.length == ns.length,
               ["\n", "\r", "\r\n", "\u{2029}"].contains(ns.substring(with: range)) {
                let left = blockIndex.index(at: range.location)
                let right = blockIndex.index(at: NSMaxRange(range))
                if left != right {
                    let touchesCards = blockIndex.blocks[left].content != nil && blockIndex.blocks[right].content != nil
                    let touchesFoldedSection =
                        (blockIndex.blocks[left].kind == .section && parent.folded.contains(blockIndex.blocks[left].id)) ||
                        (blockIndex.blocks[right].kind == .section && parent.folded.contains(blockIndex.blocks[right].id))
                    if touchesCards || touchesFoldedSection { return false }
                }
            }

            if range.length > 0, textView.markedTextRange == nil {
                guard blockIndex.length == ns.length, DocsTextBoundaries.complete(range, in: ns) else { return false }
                let offsets = pendingOffsets ?? parent.collectionOffsets
                let rows: [Int]?
                if !parent.folded.isEmpty, blockIndex.index(at: range.location) != blockIndex.index(at: NSMaxRange(range)) {
                    let snapshot = TextBlockSnapshot(noteID: parent.noteID, index: blockIndex,
                                                     rich: textView.textStorage, caret: range.location)
                    rows = snapshot.rows(page: nil, folded: parent.folded)
                } else { rows = nil }
                let map = DocsTextBoundaries(blockIndex, rows: rows)
                if let message = map.impact(range, in: textView.textStorage, anchors: offsets, folded: parent.folded) {
                    let owner = parent.noteID, revision = parent.externalDocumentUndoNonce
                    let original = NSAttributedString(attributedString: textView.textStorage)
                    let selection = textView.selectedRange
                    var attributes = textView.typingAttributes
                    attributes.removeValue(forKey: .attachment)
                    stripLinkFormatting(from: &attributes)
                    let replacement = NSAttributedString(string: text, attributes: attributes)
                    let detail = text.isEmpty ? message : message + " Replacement text will use the current typing style."
                    parent.warn(DocsEditWarning(message: detail) { [weak self, weak textView] in
                        guard let self, let textView, textView.window != nil, textView.isEditable,
                              self.owns(textView, owner, revision), textView.markedTextRange == nil,
                              textView.selectedRange == selection, original.isEqual(to: textView.textStorage),
                              self.blockIndex.blocks == map.index.blocks,
                              (self.pendingOffsets ?? self.parent.collectionOffsets) == offsets else { return }
                        self.replaceWithUndo(in: textView, range: range, replacement: replacement)
                        textView.selectedRange = NSRange(location: range.location + replacement.length, length: 0)
                    })
                    return false
                }
            }

            // Prevent typing directly on a divider line (allow backspace/deletion only)
            if !text.isEmpty, ns.length > 0 {
                let safeLoc = min(range.location, max(0, ns.length - 1))
                let lineRng = ns.lineRange(for: NSRange(location: safeLoc, length: 0))
                var lineHasDivider = false
                textView.textStorage.enumerateAttribute(.attachment, in: lineRng, options: []) { val, _, stop in
                    if val is VeritasDividerAttachment {
                        lineHasDivider = true
                        stop.pointee = true
                    }
                }
                if lineHasDivider && range.length == 0 {
                    let cleanAttrs = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                    let afterLine = min(ns.length, NSMaxRange(lineRng))
                    if text == "\n" {
                        pushWordBoundaryUndoForInsertion(text: text, range: range, in: textView)
                        textView.selectedRange = NSRange(location: afterLine, length: 0)
                        textView.typingAttributes = cleanAttrs
                        return true
                    }
                    let insertPos: Int
                    if afterLine < ns.length || ns.substring(with: lineRng).hasSuffix("\n") {
                        insertPos = afterLine
                    } else {
                        insertPos = ns.length
                        replaceWithUndo(in: textView, range: NSRange(location: insertPos, length: 0), replacement: NSAttributedString(string: "\n", attributes: cleanAttrs))
                    }
                    let dest = min(textView.textStorage.length, afterLine == insertPos ? insertPos : textView.textStorage.length)
                    let typed = NSAttributedString(string: text, attributes: cleanAttrs)
                    replaceWithUndo(in: textView, range: NSRange(location: dest, length: 0), replacement: typed)
                    textView.selectedRange = NSRange(location: dest + text.utf16.count, length: 0)
                    textView.typingAttributes = cleanAttrs
                    return false
                }
            }

            let allowShortcut = typing && parent.projectsPages && !parent.isReadOnly &&
                !parent.isSlashMenuOpen && textView.markedTextRange == nil && range.length == 0 &&
                range == textView.selectedRange && ns.length == blockIndex.length &&
                text.utf16.count == 1 && " -=*_~:`)".contains(text) &&
                ownsLayout(textView, parent.noteID, parent.externalDocumentUndoNonce, parent.route) &&
                !TextDocSlashState.literal(blockIndex.blocks[blockIndex.index(at: range.location)],
                                            font: textView.typingAttributes[.font] as? UIFont) &&
                !isCaretStrictlyInsideLink(in: textView, at: range.location)
            if allowShortcut, text == " " || text == "-",
               applyLineShortcut(textView, text: ns, caret: range.location, typed: text) { return false }

            if allowShortcut, "*_~:=`)".contains(text) {
                let row = blockIndex.index(at: range.location)
                let block = blockIndex.blocks[row]
                if block.kind == .paragraph, block.content == nil,
                   let match = DocsInlineShortcut(text: ns, from: blockIndex.starts[row], caret: range.location, typed: text),
                   flow.allows(match.source, in: blockIndex),
                   !(pendingOffsets ?? parent.collectionOffsets).values.contains(where: { NSLocationInRange($0, match.source) }),
                   let rich = match.formatted(textView.textStorage, dark: parent.isPaperDark,
                                              fallback: textView.font ?? UIFont.preferredFont(forTextStyle: .body)) {
                    var attributes = textView.typingAttributes
                    attributes[.attachment] = nil
                    if attributes[.link] != nil { stripLinkFormatting(from: &attributes) }
                    let caret = NSRange(location: match.source.location + rich.length, length: 0)
                    editOccurrences(in: textView, edits: [(match.source, rich)], selection: caret)
                    textView.typingAttributes = attributes
                    syncStyleSnapshot(from: textView)
                    updateCursorAndSlashMenu(in: textView)
                    return false
                }
            }

            // Strip sticky link attributes before inserting whitespace/newline or when outside a link,
            // and flag deletions that touch links or clear the document so typingAttributes stays clean.
            if range.length > 0 && rangeContainsLink(in: textView.textStorage, range: range) {
                pendingStripLinkFormatting = true
            }
            if text.isEmpty && range.location == 0 && range.length >= textView.textStorage.length {
                pendingStripLinkFormatting = true
                stripLinkFormatting(from: &textView.typingAttributes)
            } else if !text.isEmpty {
                let containsWhitespace = text.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                if containsWhitespace || !isCaretStrictlyInsideLink(in: textView, at: range.location) {
                    stripLinkFormatting(from: &textView.typingAttributes)
                    if containsWhitespace {
                        pendingStripLinkFormatting = true
                    }
                }
            }

            if (text == "\n" || text == "\r") && textView.markedTextRange == nil {
                let safeLoc = min(range.location, ns.length)
                let lineRange = ns.lineRange(for: NSRange(location: safeLoc, length: 0))
                let line = ns.substring(with: lineRange)
                let marker = DocsMarker(line)
                if range.length == 0, textView.markedTextRange == nil, marker.kind != .plain,
                   safeLoc >= lineRange.location + marker.text.utf16.count {
                    let paragraph = textView.textStorage.attribute(.paragraphStyle, at: lineRange.location,
                                                                    effectiveRange: nil) as? NSParagraphStyle
                    if line.trimmingCharacters(in: .newlines) == marker.text {
                        if DocsLists.depth(paragraph) > 0 {
                            execute(.indent(-1), on: textView)
                        } else {
                            execute(.noList, on: textView)
                            textView.typingAttributes = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                        }
                        syncStyleSnapshot(from: textView)
                        return false
                    }
                    var typing = textView.typingAttributes
                    stripLinkFormatting(from: &typing)
                    typing[.paragraphStyle] = paragraph
                    if marker.kind == .task { typing[.strikethroughStyle] = nil }
                    let insertion = NSAttributedString(string: "\n" + marker.next, attributes: typing)
                    endEditGroup()
                    pushUndoSnapshot(for: textView)
                    isApplyingUndoRedo = true
                    textView.textStorage.replaceCharacters(in: range, with: insertion)
                    let caret = NSRange(location: safeLoc + insertion.length, length: 0)
                    let next = DocsLists.apply(textView.textStorage, index: blockIndex, selection: caret, typing: &typing)
                    textView.selectedRange = next
                    textView.typingAttributes = typing
                    savedSelectionRange = next
                    isApplyingUndoRedo = false
                    saveAttributedText(from: textView)
                    recomputeHeightAndHeadings(for: textView)
                    syncStyleSnapshot(from: textView)
                    updateCursorAndSlashMenu(in: textView)
                    syncUndoRedoState(from: textView)
                    return false
                }

                // Return and Outline use the same persisted paragraph, including any soft breaks.
                let ownerRange = blockIndex.range(blockIndex.index(at: safeLoc))
                let content = TextBlockSnapshot.headingContent(ownerRange, in: ns)
                let isAtEndOfLine = NSMaxRange(range) >= NSMaxRange(content)
                let lineFont: UIFont? = (content.length > 0 && content.location < textView.textStorage.length)
                    ? (textView.textStorage.attribute(.font, at: content.location, effectiveRange: nil) as? UIFont)
                    : (textView.typingAttributes[.font] as? UIFont)
                if isAtEndOfLine && TextDocBlockStyle.exitsHeading(textView.textStorage, range: content, fallback: lineFont) {
                    activeEditGroup = .none
                    lastEditEndLocation = nil
                    let bodyAttrs = cleanBodyAttributes(basedOn: lineFont)
                    let newlineAttr = NSAttributedString(string: "\n", attributes: bodyAttrs)
                    replaceWithUndo(in: textView, range: range, replacement: newlineAttr)
                    let nextPos = min(textView.textStorage.length, range.location + 1)
                    textView.typingAttributes = bodyAttrs
                    textView.selectedRange = NSRange(location: nextPos, length: 0)
                    textView.typingAttributes = bodyAttrs
                    savedSelectionRange = textView.selectedRange
                    syncStyleSnapshot(from: textView)
                    updateCursorAndSlashMenu(in: textView)
                    return false
                }
            }

            if typing, parent.projectsPages, !parent.isReadOnly, !parent.isSlashMenuOpen,
               textView.markedTextRange == nil, range.length == 0, range == textView.selectedRange,
               text == "@" || text == "[",
               !TextDocSlashState.literal(blockIndex.blocks[blockIndex.index(at: range.location)],
                                          font: textView.typingAttributes[.font] as? UIFont),
               !isCaretStrictlyInsideLink(in: textView, at: range.location) {
                mentionStart = DocsMentionQuery.trigger(text: ns, caret: range.location, typed: text)
            }
            emojiTyping = typing && parent.projectsPages && !parent.isReadOnly && !parent.isSlashMenuOpen &&
                textView.markedTextRange == nil && textView.selectedRange.length == 0 &&
                (text.isEmpty || (text.utf16.count == 1 && !text.contains(where: { $0.isNewline })))
            if allowShortcut,
               let shortcut = DocsTypedBlock(index: blockIndex, text: ns, caret: range.location, typed: text) {
                pendingTypedBlock = (shortcut, parent.noteID, parent.externalDocumentUndoNonce, parent.route)
            }

            // Record word-boundary undo snapshots for typing, deletion, and replacement
            if text.isEmpty && range.length > 0 {
                pushWordBoundaryUndoForDeletion(range: range, ns: ns, in: textView)
            } else if range.length == 0 && !text.isEmpty {
                pushWordBoundaryUndoForInsertion(text: text, range: range, in: textView)
            } else if range.length > 0 && !text.isEmpty {
                activeEditGroup = .none
                lastEditEndLocation = nil
                pushUndoSnapshot(for: textView)
            }

            return true
        }

        @objc func handleTextTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let tv = attachedTextView else { return }
            if parent.insertionObserver != nil {
                let point = recognizer.location(in: tv)
                let position = tv.closestPosition(to: point)
                let offset = position.map { tv.offset(from: tv.beginningOfDocument, to: $0) }
                let band = position.map { tv.caretRect(for: $0) }.map { $0.minY <= point.y && point.y <= $0.maxY }
                traceInput(.tap, at: point, offset: offset, band: band)
            }
            guard !parent.onTapBackground() else { return }
            let pt = recognizer.location(in: tv)
            if (tv as? WordUndoTextView)?.focusObjectGap?(pt) == true {
                consecutiveTapCount = 0
                return
            }
            // A seam is neither a link nor a checklist hit. UIKit still owns
            // the first tap, word selection and every handle drag.
            if gapTarget(at: pt) != nil {
                consecutiveTapCount = 0
                return
            }
            guard tv.markedTextRange == nil else { return }

            let now = ProcessInfo.processInfo.systemUptime
            if (now - lastTapTimestamp) <= 0.45,
               hypot(pt.x - lastTapLocation.x, pt.y - lastTapLocation.y) <= 14 {
                consecutiveTapCount += 1
            } else {
                consecutiveTapCount = 1
            }
            lastTapTimestamp = now
            lastTapLocation = pt

            // On double-click / triple-click (including hardware mouse), never collapse
            // UITextView's native word/paragraph selection and provide a tokenizer fallback
            // if the indirect pointer multi-click did not populate a range.
            if consecutiveTapCount >= 2 {
                let tapCount = consecutiveTapCount
                let owner = parent.noteID, revision = parent.externalDocumentUndoNonce
                let edit = bodyEdit
                DispatchQueue.main.async { [weak self, weak tv] in
                    guard let self, let tv, self.owns(tv, owner, revision), self.bodyEdit == edit,
                          tv.window != nil, tv.markedTextRange == nil else { return }
                    if !tv.isFirstResponder {
                        tv.becomeFirstResponder()
                    }
                    if tv.selectedRange.length == 0 {
                        self.selectWordOrParagraphFallback(at: pt, tapCount: tapCount, in: tv)
                    }
                }
                return
            }

            if parent.projectsPages, tv.selectedRange.length == 0, let tag = tagDecoration.hit(pt) {
                offerTag(tag, in: tv, tapped: true)
                return
            }
            if tagSelection != nil { offerTag(nil, in: tv, tapped: false) }

            let lm = tv.layoutManager
            let tc = tv.textContainer
            let adj = CGPoint(x: max(0, pt.x - tv.textContainerInset.left), y: max(0, pt.y - tv.textContainerInset.top))
            let ns = (tv.text ?? "") as NSString

            if ns.length > 0 {
                let charIdx = lm.characterIndex(for: adj, in: tc, fractionOfDistanceBetweenInsertionPoints: nil)
                if charIdx < ns.length {
                    // Tapping on a non-editable Divider places caret cleanly on the line below it
                    let tappedLineRange = ns.lineRange(for: NSRange(location: charIdx, length: 0))
                    var tappedDividerLine = false
                    tv.textStorage.enumerateAttribute(.attachment, in: tappedLineRange, options: []) { val, _, stop in
                        if val is VeritasDividerAttachment {
                            tappedDividerLine = true
                            stop.pointee = true
                        }
                    }
                    if tappedDividerLine {
                        if !tv.isFirstResponder { tv.becomeFirstResponder() }
                        let below = min(ns.length, NSMaxRange(tappedLineRange))
                        tv.selectedRange = NSRange(location: below, length: 0)
                        tv.typingAttributes = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                        return
                    }

                    // Check link tap
                    if let rawLink = tv.textStorage.attribute(.link, at: charIdx, effectiveRange: nil) {
                        let resolvedURL = (rawLink as? URL) ?? (rawLink as? String).flatMap(URL.init(string:))
                        if let resolvedURL {
                            parent.onTapLinkURL(resolvedURL, charIdx)
                        }
                    }

                    guard !parent.isReadOnly else { return }
                    // Toggle checklist if tapped near checkbox symbol
                    let line = ns.substring(with: tappedLineRange)
                    if tv.selectedRange.length == 0, (line.hasPrefix("○ ") || line.hasPrefix("☑ ")),
                       charIdx <= tappedLineRange.location + 1,
                       let marker = tv.position(from: tv.beginningOfDocument, offset: tappedLineRange.location),
                       abs(pt.x - tv.caretRect(for: marker).minX) <= 34 {
                        let checked = line.hasPrefix("☑ ")
                        let updatedLine = NSMutableAttributedString(attributedString: tv.attributedText.attributedSubstring(from: tappedLineRange))
                        updatedLine.replaceCharacters(in: NSRange(location: 0, length: 1), with: checked ? "○" : "☑")
                        let bodySub = NSRange(location: 2, length: max(0, updatedLine.length - 2))
                        if bodySub.length > 0 {
                            if checked {
                                updatedLine.removeAttribute(.strikethroughStyle, range: bodySub)
                            } else {
                                updatedLine.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: bodySub)
                            }
                        }
                        replaceWithUndo(in: tv, range: tappedLineRange, replacement: updatedLine, taskChecked: !checked)
                        return
                    }
                }
            }

            // Guarantee focus & cursor placement on empty lines without clobbering existing drag/multi-click selections
            let wasFirstResponder = tv.isFirstResponder
            if !wasFirstResponder {
                tv.becomeFirstResponder()
            }
            if (!wasFirstResponder || tv.selectedRange.length == 0),
               tv.selectedRange.length == 0,
               let textPos = tv.closestPosition(to: pt) {
                tv.selectedTextRange = tv.textRange(from: textPos, to: textPos)
            }
        }

        private func selectWordOrParagraphFallback(at pt: CGPoint, tapCount: Int, in tv: UITextView) {
            guard tv.textStorage.length > 0, let pos = tv.closestPosition(to: pt) else { return }
            let granularity: UITextGranularity = (tapCount >= 3) ? .paragraph : .word
            let candidate = tv.tokenizer.rangeEnclosingPosition(pos, with: granularity, inDirection: UITextDirection.storage(.forward))
                ?? tv.tokenizer.rangeEnclosingPosition(pos, with: granularity, inDirection: UITextDirection.storage(.backward))
            if let candidate, !candidate.isEmpty {
                tv.selectedTextRange = candidate
                return
            }
            if granularity == .paragraph {
                let lineRange = tv.tokenizer.rangeEnclosingPosition(pos, with: .line, inDirection: UITextDirection.storage(.forward))
                    ?? tv.tokenizer.rangeEnclosingPosition(pos, with: .line, inDirection: UITextDirection.storage(.backward))
                if let lineRange, !lineRange.isEmpty {
                    tv.selectedTextRange = lineRange
                }
            }
        }

        /// Builds a text-container exclusion path from a rect expressed in view coordinates.
        private func exclusionPath(for r: CGRect, inset: UIEdgeInsets) -> UIBezierPath {
            let adj = CGRect(
                x: max(0, r.origin.x - inset.left),
                y: max(0, r.origin.y - inset.top),
                width: r.width,
                height: r.height
            )
            return UIBezierPath(rect: adj)
        }

        /// Lays out floating exclusions first, then resolves each text-anchored object's flowing Y in
        /// document order — appending its own full-width exclusion as it goes so multiple anchored
        /// objects stack cleanly instead of overlapping. Adding/deleting text above an anchor moves
        /// every object below it with the flow. Publishes resolved Y back to SwiftUI for positioning.
        func syncAnchoredObjects(_ objects: [TextDocAnchoredObject], floatingRects: [CGRect], in tv: UITextView) {
            let tc = tv.textContainer
            let lm = tv.layoutManager
            tc.size = CGSize(width: max(200, parent.columnWidth - tv.textContainerInset.right), height: .greatestFiniteMagnitude)
            let sheetContainer = tc as? DocsSheetContainer
            sheetContainer?.resetBreaks()
            tc.exclusionPaths = floatingRects.map { exclusionPath(for: $0, inset: tv.textContainerInset) }
            lm.ensureLayout(for: tc)

            let live = TextDocAnchoredObject.visible(objects, blockIndex: blockIndex, flow: flow,
                                                     pendingOffsets: pendingOffsets)
            let resolved = TextDocAnchoredObject.resolve(live, width: max(40, parent.columnWidth), sheets: parent.sheets,
                                                        reserveBreak: { index, bottom in
                guard parent.projectsPages else { return }
                sheetContainer?.reserveBreak(after: index, through: bottom - tv.textContainerInset.top)
            }, lineBottom: {
                anchorTopOffset(charIndex: $0, in: tv, reserveFragment: parent.projectsPages)
            }, lineTop: {
                anchorLineTop(charIndex: $0, in: tv)
            }, coalescesWithPreviousBreak: { object in
                guard parent.projectsPages else { return false }
                return DocsPageBreakLayout.isAdjacentEmptyBreak(object, in: blockIndex,
                                                                text: tv.textStorage.string as NSString)
            }) { rect in
                tc.exclusionPaths.append(exclusionPath(for: rect, inset: tv.textContainerInset))
                lm.ensureLayout(for: tc)
            }
            lm.ensureLayout(for: tc)
            visibleObjects = parent.projectsPages ? live.sorted { $0.charIndex < $1.charIndex } : []
            objectTops = parent.projectsPages ? resolved : [:]
            if writing != nil {
                if let gap = currentBoundary(), let top = caretTop(gap) {
                    (tv as? WordUndoTextView)?.writingCaret = (gap.selection.location, top)
                } else { clearBoundary() }
            }
            layoutGeneration &+= 1
            let generation = layoutGeneration
            let owner = parent.noteID
            let version = parent.externalDocumentUndoNonce
            let route = parent.route
            let width = parent.columnWidth
            let selection = parent.directSelectionID()
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, self.layoutGeneration == generation,
                      self.ownsLayout(tv, owner, version, route) else { return }
                let changed = self.parent.anchoredYById != resolved
                if changed { self.parent.anchoredYById = resolved }
                if let selection, self.parent.directSelectionID() == selection {
                    self.parent.reflowSelection(tv, selection, width, resolved, changed)
                }
            }
        }

        /// View-coordinate top Y of the text position `charIndex`.
        private func anchorTopOffset(charIndex: Int, in tv: UITextView, reserveFragment: Bool = false) -> CGFloat {
            let storage = tv.textStorage
            if parent.projectsPages, charIndex == storage.length,
               tv.layoutManager.extraLineFragmentTextContainer === tv.textContainer {
                return tv.layoutManager.extraLineFragmentRect.maxY + tv.textContainerInset.top
            }
            guard storage.length > 0 else { return tv.textContainerInset.top }
            let clamped = max(0, min(charIndex, storage.length - 1))
            let glyphRange = tv.layoutManager.glyphRange(forCharacterRange: NSRange(location: clamped, length: 1), actualCharacterRange: nil)
            let rect = tv.layoutManager.boundingRect(forGlyphRange: glyphRange, in: tv.textContainer)
            if reserveFragment, glyphRange.length > 0, glyphRange.location < tv.layoutManager.numberOfGlyphs {
                let line = tv.layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
                return DocsPageBreakLayout.anchorBottom(ink: rect, fragment: line, inset: tv.textContainerInset.top)
            }
            return max(0, rect.maxY + tv.textContainerInset.top)
        }

        /// View-coordinate origin of the line fragment containing `charIndex`.
        private func anchorLineTop(charIndex: Int, in tv: UITextView) -> CGFloat? {
            guard parent.projectsPages else { return nil }
            let storage = tv.textStorage
            let manager = tv.layoutManager
            if charIndex == storage.length,
               manager.extraLineFragmentTextContainer === tv.textContainer {
                return manager.extraLineFragmentRect.minY + tv.textContainerInset.top
            }
            guard storage.length > 0, manager.numberOfGlyphs > 0 else { return nil }
            let clamped = max(0, min(charIndex, storage.length - 1))
            let glyphRange = manager.glyphRange(forCharacterRange: NSRange(location: clamped, length: 1),
                                                actualCharacterRange: nil)
            guard glyphRange.length > 0, glyphRange.location < manager.numberOfGlyphs else { return nil }
            let line = manager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            return line.minY + tv.textContainerInset.top
        }

        private func pageBreakVisibleRows(at location: Int, in tv: UITextView) -> Set<Int>? {
            guard !parent.folded.isEmpty else { return nil }
            let snapshot = TextBlockSnapshot(noteID: parent.noteID, index: blockIndex,
                                             rich: tv.textStorage, caret: location)
            return Set(snapshot.rows(page: nil, folded: parent.folded))
        }

        private func pageBreakProtectedRows() -> Set<Int> {
            guard !blockIndex.blocks.isEmpty else { return [] }
            let offsets = pendingOffsets ?? parent.collectionOffsets
            var rows = Set(offsets.values.map { blockIndex.index(at: $0) })
            for object in parent.anchoredObjects where object.charIndex >= 0 && !object.isPageBreak {
                rows.insert(blockIndex.index(at: object.charIndex))
            }
            let owners = Set(parent.anchoredObjects.compactMap { $0.mediaOwner })
            for (i, block) in blockIndex.blocks.enumerated() where owners.contains(block.id) {
                rows.insert(i)
            }
            return rows
        }

        /// Character index nearest a view-coordinate Y (used when anchoring a floating object).
        private func anchorCharIndex(forY y: CGFloat, in tv: UITextView) -> Int {
            let storage = tv.textStorage
            guard storage.length > 0 else { return 0 }
            let localY = max(0, y - tv.textContainerInset.top)
            let glyphIndex = tv.layoutManager.glyphIndex(for: CGPoint(x: 2, y: localY), in: tv.textContainer)
            let charIndex = tv.layoutManager.characterIndexForGlyph(at: glyphIndex)
            return max(0, min(charIndex, storage.length))
        }

        func handleAnchorRequests(_ requests: [TextDocAnchorRequest], in tv: UITextView) {
            var resolved: [UUID: Int] = [:]
            for req in requests {
                resolved[req.objectID] = anchorCharIndex(forY: req.y, in: tv)
            }
            DispatchQueue.main.async {
                self.parent.resolvedAnchorIndices.merge(resolved) { _, new in new }
            }
        }

        func insert(_ command: TextDocFormatCommand, prefix: TextDocSlashState?, in tv: UITextView) throws {
            guard !parent.isReadOnly, tv.markedTextRange == nil, owns(tv, parent.noteID, parent.externalDocumentUndoNonce)
            else { throw TextBlockError.stale }
            guard let prefix else {
                let selection = tv.selectedRange
                if !tv.isFirstResponder {
                    tv.becomeFirstResponder()
                    tv.selectedRange = selection
                }
                switch command {
                case .insertText, .insertDivider, .separator:
                    if selection.length > 0 {
                        tv.selectedRange = NSRange(location: NSMaxRange(selection), length: 0)
                    }
                default: break
                }
                execute(command, on: tv)
                return
            }
            guard TextDocSlashState.detect(tv.textStorage.string as NSString, selection: tv.selectedRange,
                                           caret: prefix.caretRect) == prefix else { throw TextBlockError.stale }
            endEditGroup()
            pushUndoSnapshot(for: tv)
            suppressNextUndoPush = true
            defer { suppressNextUndoPush = false }
            replaceWithUndo(in: tv, range: prefix.range, replacement: NSAttributedString(string: ""))
            tv.selectedRange = NSRange(location: prefix.slashLocation, length: 0)
            savedSelectionRange = tv.selectedRange
            execute(command, on: tv)
            updateCursorAndSlashMenu(in: tv)
        }

        func execute(_ cmd: TextDocFormatCommand, on tv: UITextView, copied: DocsFormat? = nil) {
            if writing != nil {
                switch cmd {
                case .undo, .redo, .scrollToCharLocation, .removeLink: clearBoundary()
                default:
                    guard beginWriting("", in: tv) else { return }
                    suppressNextUndoPush = true
                    defer { suppressNextUndoPush = false }
                    executeResolved(cmd, on: tv, copied: copied)
                    return
                }
            }
            executeResolved(cmd, on: tv, copied: copied)
        }

        func executeResolved(_ cmd: TextDocFormatCommand, on tv: UITextView, copied: DocsFormat?, heading: NSRange? = nil) {
            let originalSelection = tv.selectedRange
            let sel = heading ?? originalSelection
            let storage = tv.textStorage
            switch cmd {
            case .undo:
                performUndo(on: tv)
                return

            case .redo:
                performRedo(on: tv)
                return

            case .scrollToCharLocation(let loc):
                let safe = max(0, min(loc, storage.length))
                tv.selectedRange = NSRange(location: safe, length: 0)
                return

            case .callout:
                endEditGroup()
                let line = lineScopeRange(in: tv)
                if line.length > 0 {
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: storage))
                    storage.addAttribute(.backgroundColor, value: DocsHighlight.blue.color(dark: parent.isPaperDark), range: line)
                }
                tv.typingAttributes[.backgroundColor] = DocsHighlight.blue.color(dark: parent.isPaperDark)

            case .applyBlockStyle(let block):
                activeEditGroup = .none
                lastEditEndLocation = nil
                if !tv.isFirstResponder {
                    tv.becomeFirstResponder()
                    tv.selectedRange = sel
                }
                let whole = DocsStyleScope.wholeRows(sel, storage.string as NSString)
                let targetRange = whole ? lineScopeRange(in: tv) : sel

                let baseFamily = cleanBodyFontFamily(from: tv.typingAttributes[.font] as? UIFont)
                let family = (block == .monospaced) ? "Menlo" : baseFamily
                let newFont: UIFont
                if whole, let page = parent.pageStyle, block == .body {
                    newFont = DocsPageLayout.font(page.face, size: block.defaultFontSize)
                    let paragraph = (tv.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                    let updated = paragraph ?? NSMutableParagraphStyle()
                    updated.lineSpacing = DocsPageLayout.spacing(page.spacing)
                    tv.typingAttributes[.paragraphStyle] = updated
                } else {
                    newFont = resolveUIFont(family: family, size: block.defaultFontSize, bold: block.isDefaultBold, italic: false)
                }
                if targetRange.length > 0 {
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: tv.attributedText))
                    storage.beginEditing()
                    storage.enumerateAttributes(in: targetRange, options: .reverse) { attrs, run, _ in
                        guard attrs[.attachment] == nil else { return }
                        let current = attrs[.font] as? UIFont ?? newFont
                        var traits = current.fontDescriptor.symbolicTraits
                        if block.isDefaultBold { traits.insert(.traitBold) } else { traits.remove(.traitBold) }
                        let base = current.familyName == "Menlo" ? newFont : current
                        if base.familyName != current.familyName { traits.remove(.traitMonoSpace) }
                        let descriptor = base.fontDescriptor.withSymbolicTraits(traits) ?? base.fontDescriptor
                        let roleFont = block == .monospaced ? newFont : UIFont(descriptor: descriptor, size: block.defaultFontSize)
                        storage.addAttribute(.font, value: roleFont, range: run)
                        if whole, block == .body, let page = parent.pageStyle {
                            let style = (attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                            style.lineSpacing = DocsPageLayout.spacing(page.spacing)
                            storage.addAttribute(.paragraphStyle, value: style, range: run)
                        }
                    }
                    storage.endEditing()
                }
                tv.typingAttributes[.font] = newFont
                tv.typingAttributes[.foregroundColor] = tv.typingAttributes[.foregroundColor] ?? parent.defaultForeground

            case .toggleBold, .toggleItalic:
                let targetRange = sel.length > 0 ? sel : NSRange(location: 0, length: 0)
                if targetRange.length > 0 {
                    let prev = NSAttributedString(attributedString: tv.attributedText)
                    registerAttributedSnapshotUndo(tv: tv, previous: prev)
                    storage.beginEditing()
                    storage.enumerateAttribute(.font, in: targetRange) { val, subRange, _ in
                        let cur = (val as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
                        let traits = cur.fontDescriptor.symbolicTraits
                        var nextTraits = traits
                        if case .toggleBold = cmd {
                            if traits.contains(.traitBold) { nextTraits.remove(.traitBold) } else { nextTraits.insert(.traitBold) }
                        } else {
                            if traits.contains(.traitItalic) { nextTraits.remove(.traitItalic) } else { nextTraits.insert(.traitItalic) }
                        }
                        if let desc = cur.fontDescriptor.withSymbolicTraits(nextTraits) {
                            storage.addAttribute(.font, value: UIFont(descriptor: desc, size: cur.pointSize), range: subRange)
                        }
                    }
                    storage.endEditing()
                } else {
                    let cur = (tv.typingAttributes[.font] as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
                    var nextTraits = cur.fontDescriptor.symbolicTraits
                    if case .toggleBold = cmd {
                        if nextTraits.contains(.traitBold) { nextTraits.remove(.traitBold) } else { nextTraits.insert(.traitBold) }
                    } else {
                        if nextTraits.contains(.traitItalic) { nextTraits.remove(.traitItalic) } else { nextTraits.insert(.traitItalic) }
                    }
                    if let desc = cur.fontDescriptor.withSymbolicTraits(nextTraits) {
                        tv.typingAttributes[.font] = UIFont(descriptor: desc, size: cur.pointSize)
                    }
                }

            case .toggleUnderline:
                toggleBoolAttribute(.underlineStyle, on: tv, range: sel)

            case .toggleStrikethrough:
                toggleBoolAttribute(.strikethroughStyle, on: tv, range: sel)

            case .toggleChecklist, .toggleBulletList, .toggleNumberedList, .noList, .indent, .pasteFormat:
                var kind: DocsList?
                var indent = 0
                var format: DocsFormat?
                switch cmd {
                case .toggleChecklist: kind = .task
                case .toggleBulletList: kind = .bullet
                case .toggleNumberedList: kind = .number
                case .noList: kind = .plain
                case .indent(let amount): indent = amount
                case .pasteFormat:
                    guard let copied else { return }
                    format = copied
                    // A format transfer cannot detach a scheduled task.
                    let rows = DocsLists.rows(blockIndex, sel)
                    if !rows.contains(where: { blockIndex.blocks[$0].task != nil }) { kind = copied.list }
                default: break
                }
                endEditGroup()
                pushUndoSnapshot(for: tv)
                var typing = tv.typingAttributes
                isApplyingUndoRedo = true
                let next = DocsLists.apply(storage, index: blockIndex, selection: sel, kind: kind,
                                           indent: indent, toggle: format == nil, typing: &typing)
                tv.selectedRange = next
                if let format {
                    let line = lineScopeRange(in: tv)
                    format.paste(into: storage, range: next.length > 0 ? next : line)
                    let rows = DocsLists.rows(blockIndex, next)
                    blockIndex.setFocusRule(format.focus, rows: rows)
                    for i in rows {
                        let range = blockIndex.range(i)
                        let text = (storage.string as NSString).substring(with: range).trimmingCharacters(in: .newlines)
                        if TextBlockTask.completion(text) == true, text.utf16.count > 2 {
                            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                                                 range: NSRange(location: range.location + 2, length: text.utf16.count - 2))
                        }
                    }
                    applyAlignment(format.alignment, to: line, in: storage, typing: &typing)
                    for key in DocsFormat.keys { typing[key] = format.attributes[key] }
                }
                tv.selectedRange = next
                if next.length == 0 { tv.typingAttributes = typing }
                savedSelectionRange = next
                isApplyingUndoRedo = false
                updateCursorAndSlashMenu(in: tv)

            case .focusRule:
                endEditGroup()
                let rows = DocsLists.rows(blockIndex, sel)
                pushUndoSnapshot(for: tv)
                blockIndex.setFocusRule(blockIndex.blocks[rows.lowerBound].focusRule != true, rows: rows)

            case .customFill(let color):
                endEditGroup()
                let range = sel.length > 0 ? sel : lineScopeRange(in: tv)
                if range.length > 0 {
                    pushUndoSnapshot(for: tv)
                    if let color { storage.addAttribute(.backgroundColor, value: color, range: range) }
                    else { storage.removeAttribute(.backgroundColor, range: range) }
                }
                tv.typingAttributes[.backgroundColor] = color

            case .insertDivider, .separator:
                let rule: DocsRule
                if case .separator(let choice) = cmd { rule = choice } else { rule = .regular }
                let ns = (tv.text ?? "") as NSString
                guard sel.length == 0, tv.markedTextRange == nil else { return }
                let rawLoc = sel.location
                let len = 0
                let lineStart = ns.lineRange(for: NSRange(location: rawLoc, length: 0)).location
                let needLeadingNewline = rawLoc > lineStart
                let out = NSMutableAttributedString()
                let cleanBodyAttrs = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                if needLeadingNewline {
                    out.append(NSAttributedString(string: "\n", attributes: cleanBodyAttrs))
                }
                let att = VeritasDividerAttachment(isDark: parent.isPaperDark, width: max(220, parent.columnWidth - 4), rule: rule,
                                                   separatorOverride: rule == .regular ? parent.pageStyle?.separatorStyle : nil)
                let attStr = NSMutableAttributedString(attachment: att)
                attStr.addAttributes([.font: UIFont.systemFont(ofSize: 15.5, weight: .regular)], range: NSRange(location: 0, length: attStr.length))
                out.append(attStr)
                out.append(NSAttributedString(string: "\n", attributes: cleanBodyAttrs))
                replaceWithUndo(in: tv, range: NSRange(location: rawLoc, length: len), replacement: out)
                let newPos = min(storage.length, rawLoc + out.length)
                tv.selectedRange = NSRange(location: newPos, length: 0)
                savedSelectionRange = tv.selectedRange
                tv.typingAttributes = cleanBodyAttrs

            case .setAlignment(let raw):
                endEditGroup()
                let range = lineScopeRange(in: tv)
                let options: [NSTextAlignment] = [.left, .center, .right, .justified]
                let alignment = options[min(3, max(0, raw))]
                if range.length > 0 { pushUndoSnapshot(for: tv) }
                var typing = tv.typingAttributes
                applyAlignment(alignment, to: range, in: storage, typing: &typing)
                tv.typingAttributes = typing

            case .adjustFontSize(let delta):
                let range = sel.length > 0 ? sel : NSRange(location: 0, length: 0)
                if range.length > 0 {
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: tv.attributedText))
                    storage.beginEditing()
                    storage.enumerateAttribute(.font, in: range) { val, subRange, _ in
                        let cur = (val as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
                        let nextSize = max(10, min(64, cur.pointSize + delta))
                        storage.addAttribute(.font, value: cur.withSize(nextSize), range: subRange)
                    }
                    storage.endEditing()
                } else {
                    let cur = (tv.typingAttributes[.font] as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
                    let nextSize = max(10, min(64, cur.pointSize + delta))
                    tv.typingAttributes[.font] = cur.withSize(nextSize)
                }

            case .toggleInlineCode:
                guard !parent.isReadOnly, tv.markedTextRange == nil,
                      sel.location <= storage.length, sel.length <= storage.length - sel.location else { return }
                endEditGroup()
                let body = cleanBodyAttributes(basedOn: nil)[.font] as? UIFont ?? UIFont.systemFont(ofSize: 15.5)
                if sel.length == 0 {
                    let current = tv.typingAttributes[.font] as? UIFont ?? body
                    tv.typingAttributes[.font] = DocsInlineCode.font(from: current,
                                                                   restoring: current.familyName == "Menlo" ? body : nil)
                } else {
                    var runs: [(NSRange, UIFont)] = []
                    storage.enumerateAttributes(in: sel) { attrs, range, _ in
                        guard attrs[.attachment] == nil else { return }
                        runs.append((range, attrs[.font] as? UIFont ?? body))
                    }
                    guard !runs.isEmpty else { return }
                    let remove = runs.allSatisfy { $0.1.familyName == "Menlo" }
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: storage))
                    storage.beginEditing()
                    for (range, font) in runs {
                        storage.addAttribute(.font, value: DocsInlineCode.font(from: font, restoring: remove ? body : nil),
                                             range: range)
                    }
                    storage.endEditing()
                }

            case .setFontFamily(let family):
                if sel.length > 0 {
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: tv.attributedText))
                    storage.beginEditing()
                    storage.enumerateAttribute(.font, in: sel) { val, subRange, _ in
                        let cur = (val as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
                        let traits = cur.fontDescriptor.symbolicTraits
                        let next = resolveUIFont(
                            family: family,
                            size: cur.pointSize,
                            bold: traits.contains(.traitBold),
                            italic: traits.contains(.traitItalic)
                        )
                        storage.addAttribute(.font, value: next, range: subRange)
                    }
                    storage.endEditing()
                } else {
                    let cur = (tv.typingAttributes[.font] as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
                    let traits = cur.fontDescriptor.symbolicTraits
                    tv.typingAttributes[.font] = resolveUIFont(
                        family: family,
                        size: cur.pointSize,
                        bold: traits.contains(.traitBold),
                        italic: traits.contains(.traitItalic)
                    )
                }

            case .highlight, .clearTextFormatting:
                guard !parent.isReadOnly, tv.markedTextRange == nil else { return }
                var attributes = tv.typingAttributes
                if sel.length > 0 {
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: tv.attributedText))
                }
                let highlight: DocsHighlight?
                let clearing: Bool
                if case .highlight(let shade) = cmd {
                    highlight = shade
                    clearing = false
                } else {
                    highlight = nil
                    clearing = true
                }
                let color = highlight?.color(dark: parent.isPaperDark)
                let defaults = DocsPageLayout.body(parent.pageStyle, color: parent.defaultForeground)
                DocsPageLayout.format(&attributes, clearing: clearing, highlight: color, defaults: defaults)
                if sel.length > 0 {
                    let copy = storage.attributedSubstring(from: sel)
                    storage.beginEditing()
                    copy.enumerateAttributes(in: NSRange(location: 0, length: copy.length)) { attrs, range, _ in
                        var run = attrs
                        DocsPageLayout.format(&run, clearing: clearing, highlight: color, defaults: defaults)
                        storage.setAttributes(run, range: NSRange(location: sel.location + range.location, length: range.length))
                    }
                    storage.endEditing()
                }
                tv.typingAttributes = attributes

            case .setTextColor(let rgba):
                let uiColor = UIColor(rgba: rgba)
                if sel.length > 0 {
                    registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: tv.attributedText))
                    storage.beginEditing()
                    storage.addAttribute(.foregroundColor, value: uiColor, range: sel)
                    storage.endEditing()
                }
                tv.typingAttributes[.foregroundColor] = uiColor

            case .insertText(let snippet):
                let insertion = NSAttributedString(string: snippet, attributes: tv.typingAttributes)
                let loc = min(sel.location, storage.length)
                replaceWithUndo(in: tv, range: NSRange(location: loc, length: sel.length), replacement: insertion)
                tv.selectedRange = NSRange(location: loc + snippet.utf16.count, length: 0)

            case .insertLink(let linkText, let url):
                if parent.projectsPages, DocsDayLink.day(url) != nil {
                    var attributes = tv.typingAttributes
                    stripLinkFormatting(from: &attributes)
                    attributes[.link] = url
                    attributes[.backgroundColor] = UIColor.systemBlue.withAlphaComponent(0.12)
                    attributes[.foregroundColor] = UIColor.systemBlue
                    let value = NSAttributedString(string: linkText, attributes: attributes)
                    let position = min(NSMaxRange(sel), storage.length)
                    replaceWithUndo(in: tv, range: NSRange(location: position, length: 0), replacement: value)
                    tv.selectedRange = NSRange(location: position + value.length, length: 0)
                    savedSelectionRange = tv.selectedRange
                    var typing = tv.typingAttributes
                    typing.removeValue(forKey: .backgroundColor)
                    stripLinkFormatting(from: &typing)
                    tv.typingAttributes = typing
                    break
                }
                activeEditGroup = .none
                lastEditEndLocation = nil
                var useSel: NSRange
                if tv.isFirstResponder && sel.location != NSNotFound && sel.location <= storage.length && (sel.length > 0 || savedSelectionRange.length == 0) {
                    useSel = NSRange(location: sel.location, length: min(sel.length, storage.length - sel.location))
                } else {
                    let sLoc = max(0, min(savedSelectionRange.location, storage.length))
                    let sLen = max(0, min(savedSelectionRange.length, storage.length - sLoc))
                    useSel = NSRange(location: sLoc, length: sLen)
                }
                if useSel.length == 0, isCaretStrictlyInsideLink(in: tv, at: useSel.location) {
                    var eff = NSRange(location: NSNotFound, length: 0)
                    _ = storage.attribute(.link, at: useSel.location, effectiveRange: &eff)
                    if eff.location != NSNotFound && eff.length > 0 {
                        useSel = eff
                    }
                }
                if !tv.isFirstResponder {
                    tv.becomeFirstResponder()
                }
                let existingSlice = useSel.length > 0 ? ((tv.text ?? "") as NSString).substring(with: useSel) : ""
                if useSel.length > 0 && existingSlice.trimmingCharacters(in: .whitespacesAndNewlines) == linkText.trimmingCharacters(in: .whitespacesAndNewlines) {
                    let prev = NSAttributedString(attributedString: tv.attributedText)
                    registerAttributedSnapshotUndo(tv: tv, previous: prev)
                    storage.beginEditing()
                    storage.addAttribute(.link, value: url, range: useSel)
                    storage.addAttribute(.foregroundColor, value: UIColor.systemBlue, range: useSel)
                    storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: useSel)
                    storage.endEditing()
                    tv.selectedRange = NSRange(location: min(storage.length, NSMaxRange(useSel)), length: 0)
                } else {
                    var attrs = tv.typingAttributes
                    stripLinkFormatting(from: &attrs)
                    if attrs[.font] == nil {
                        attrs[.font] = UIFont.systemFont(ofSize: 15.5, weight: .regular)
                    }
                    attrs[.link] = url
                    attrs[.foregroundColor] = UIColor.systemBlue
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    let linkStr = NSAttributedString(string: linkText, attributes: attrs)
                    replaceWithUndo(in: tv, range: useSel, replacement: linkStr)
                    tv.selectedRange = NSRange(location: min(storage.length, useSel.location + linkStr.length), length: 0)
                }
                savedSelectionRange = tv.selectedRange
                tv.typingAttributes.removeValue(forKey: .link)
                tv.typingAttributes.removeValue(forKey: .underlineStyle)
                tv.typingAttributes[.foregroundColor] = parent.defaultForeground

            case .removeLink(let charLocation):
                removeLink(in: tv, charLocation: charLocation)
                return
            }

            switch cmd {
            case .toggleChecklist, .toggleBulletList, .toggleNumberedList, .noList, .indent, .pasteFormat,
                 .insertText, .insertDivider, .separator, .insertLink: break
            default:
                if let heading, originalSelection.length == 0, heading.length > 0,
                   NSMaxRange(heading) <= storage.length {
                    // The heading was a formatting target only. Selecting it here
                    // would replace the entire heading on the next keystroke.
                    tv.selectedRange = originalSelection
                    savedSelectionRange = originalSelection
                    let sample = min(NSMaxRange(heading) - 1, max(heading.location, originalSelection.location - 1))
                    let key: NSAttributedString.Key
                    switch cmd {
                    case .toggleUnderline: key = .underlineStyle
                    case .toggleStrikethrough: key = .strikethroughStyle
                    case .highlight: key = .backgroundColor
                    case .setTextColor: key = .foregroundColor
                    default: key = .font
                    }
                    // Do not copy link, attachment or paragraph metadata to the caret.
                    tv.typingAttributes[key] = storage.attribute(key, at: sample, effectiveRange: nil)
                } else if sel.length > 0 && NSMaxRange(sel) <= storage.length {
                    tv.selectedRange = sel
                    savedSelectionRange = sel
                }
            }
            saveAttributedText(from: tv)
            syncStyleSnapshot(from: tv)
            recomputeHeightAndHeadings(for: tv)
            syncUndoRedoState(from: tv)
        }

        // MARK: - Word-by-Word Undo / Redo & Link / Heading Helpers

        func retainNewest(redo: Bool, count: Int) {
            if redo { redoStack.removeFirst(max(0, redoStack.count - count)) }
            else { undoStack.removeFirst(max(0, undoStack.count - count)) }
        }

        func discardRedo() { redoStack.removeAll() }

        func exportedUndoStacks() -> ([TextDocUndoSnapshot], [TextDocUndoSnapshot]) {
            (undoStack, redoStack)
        }

        func restoreUndoStacks(undo: [TextDocUndoSnapshot], redo: [TextDocUndoSnapshot], tv: UITextView?) {
            guard undoStack.isEmpty && redoStack.isEmpty else { return }
            undoStack = undo
            redoStack = redo
            if let tv {
                syncUndoRedoState(from: tv, deferToNextRunloop: true)
            }
        }

        private func trimTextUndo() {
            // The parent exports both stacks during this callback. End the
            // inout access before it reads the newly trimmed undo history.
            let previousCount = undoStack.count
            trimUndoHistory(&undoStack) { $0.estimatedBytes }
            let dropped = previousCount - undoStack.count
            if dropped > 0 { parent.onTextUndoTrimmed(dropped) }
        }

        func moveHistory(redo: Bool, on tv: UITextView) -> Bool {
            guard redo ? !redoStack.isEmpty : !undoStack.isEmpty else { return false }
            if redo { performRedo(on: tv) } else { performUndo(on: tv) }
            return true
        }

        func performUndo(on tv: UITextView) {
            guard let prev = undoStack.popLast() else { return }
            endMention()
            endEmoji()
            let current = captureUndoSnapshot(for: tv)
            redoStack.append(current)
            trimUndoHistory(&redoStack) { $0.estimatedBytes }
            restoreUndoSnapshot(prev, on: tv)
        }

        func performRedo(on tv: UITextView) {
            guard let next = redoStack.popLast() else { return }
            endEmoji()
            let current = captureUndoSnapshot(for: tv)
            undoStack.append(current)
            trimTextUndo()
            restoreUndoSnapshot(next, on: tv)
        }

        private func captureUndoSnapshot(for tv: UITextView) -> TextDocUndoSnapshot {
            var attrs = tv.typingAttributes
            if tv.textStorage.length == 0 {
                stripLinkFormatting(from: &attrs)
            }
            return TextDocUndoSnapshot(
                attributedText: NSAttributedString(attributedString: tv.attributedText ?? NSAttributedString(string: "")),
                selectedRange: tv.selectedRange,
                typingAttributes: attrs,
                textBlocks: blockIndex.blocks,
                collectionOffsets: pendingOffsets ?? parent.collectionOffsets
            )
        }

        private func restoreUndoSnapshot(_ snap: TextDocUndoSnapshot, on tv: UITextView) {
            clearBoundary()
            installedBody = snap.attributedText
            firstEditRange = nil
            isApplyingUndoRedo = true
            activeEditGroup = .none
            lastEditEndLocation = nil
            pendingStripLinkFormatting = false
            loadingText = true
            tv.attributedText = snap.attributedText
            blockIndex = TextBlockIndex(snap.attributedText.string, saved: snap.textBlocks)
            loadingText = false
            pendingOffsets = snap.collectionOffsets.isEmpty ? nil : snap.collectionOffsets
            let safeLoc = max(0, min(snap.selectedRange.location, snap.attributedText.length))
            let safeLen = max(0, min(snap.selectedRange.length, snap.attributedText.length - safeLoc))
            tv.selectedRange = NSRange(location: safeLoc, length: safeLen)
            tv.typingAttributes = snap.typingAttributes
            isApplyingUndoRedo = false

            sanitizeLinkTypingAttributesIfNeeded(in: tv, forceStripLink: tv.textStorage.length == 0)
            savedSelectionRange = tv.selectedRange
            saveAttributedText(from: tv, synchronous: true)
            syncStyleSnapshot(from: tv)
            recomputeHeightAndHeadings(for: tv)
            updateCursorAndSlashMenu(in: tv)
            syncUndoRedoState(from: tv)
        }

        private func pushUndoSnapshot(for tv: UITextView, clearRedo: Bool = true) {
            guard !suppressNextUndoPush else { return }
            recordTextUndo(captureUndoSnapshot(for: tv), for: tv, clearRedo: clearRedo)
        }

        private func recordTextUndo(_ snap: TextDocUndoSnapshot, for tv: UITextView, clearRedo: Bool = true) {
            installedBody = nil
            firstEditRange = nil
            parent.finishCellHistory()
            undoStack.append(snap)
            trimTextUndo()
            if clearRedo {
                redoStack.removeAll()
                parent.onTextUndoPushed()
                observe(.textUndoRecorded, tv)
            }
            syncUndoRedoState(from: tv)
        }

        private func pushWordBoundaryUndoForInsertion(text: String, range: NSRange, in tv: UITextView) {
            // Multi-character inserts (paste, dictation, multi-char autocorrect) get their own undo step.
            guard text.count == 1, let ch = text.first else {
                activeEditGroup = .none
                lastEditEndLocation = nil
                pushUndoSnapshot(for: tv)
                return
            }
            let isSpace = ch.isWhitespace || ch.isNewline
            let isContiguous = (activeEditGroup == .typingWord) && (lastEditEndLocation == range.location)
            if !isContiguous || (lastTypedWasWhitespace && !isSpace) {
                pushUndoSnapshot(for: tv)
            }
            activeEditGroup = .typingWord
            lastTypedWasWhitespace = isSpace
            lastEditEndLocation = range.location + text.utf16.count
        }

        private func pushWordBoundaryUndoForDeletion(range: NSRange, ns: NSString, in tv: UITextView) {
            guard range.length == 1, NSMaxRange(range) <= ns.length else {
                activeEditGroup = .none
                lastEditEndLocation = nil
                pushUndoSnapshot(for: tv)
                return
            }
            let deletedSlice = ns.substring(with: range)
            let isSpace = deletedSlice.first.map { $0.isWhitespace || $0.isNewline } ?? false
            let isContiguous = (activeEditGroup == .deletingWord) && (lastEditEndLocation == NSMaxRange(range))
            if !isContiguous || (lastDeletedWasWhitespace && !isSpace) {
                pushUndoSnapshot(for: tv)
            }
            activeEditGroup = .deletingWord
            lastDeletedWasWhitespace = isSpace
            lastEditEndLocation = range.location
        }

        private func replaceWithUndo(in tv: UITextView, range: NSRange, replacement: NSAttributedString,
                                     taskChecked: Bool? = nil) {
            activeEditGroup = .none
            lastEditEndLocation = nil
            let safeLoc = max(0, min(range.location, tv.textStorage.length))
            let safeLen = max(0, min(range.length, tv.textStorage.length - safeLoc))
            let safeRange = NSRange(location: safeLoc, length: safeLen)
            pushUndoSnapshot(for: tv)
            isApplyingUndoRedo = true
            tv.textStorage.beginEditing()
            tv.textStorage.replaceCharacters(in: safeRange, with: replacement)
            tv.textStorage.endEditing()
            if let taskChecked {
                blockIndex.setTaskChecked(taskChecked, atLineStart: safeRange.location)
            }
            isApplyingUndoRedo = false
            saveAttributedText(from: tv)
            recomputeHeightAndHeadings(for: tv)
            syncUndoRedoState(from: tv)
        }

        private func registerAttributedSnapshotUndo(tv: UITextView, previous: NSAttributedString) {
            guard !suppressNextUndoPush else { return }
            activeEditGroup = .none
            lastEditEndLocation = nil
            var attrs = tv.typingAttributes
            if previous.length == 0 {
                stripLinkFormatting(from: &attrs)
            }
            let snap = TextDocUndoSnapshot(
                attributedText: previous,
                selectedRange: tv.selectedRange,
                typingAttributes: attrs,
                textBlocks: blockIndex.blocks,
                collectionOffsets: pendingOffsets ?? parent.collectionOffsets
            )
            recordTextUndo(snap, for: tv)
        }

        private func removeLink(in tv: UITextView, charLocation: Int?) {
            activeEditGroup = .none
            lastEditEndLocation = nil
            let storage = tv.textStorage
            let sel = tv.selectedRange
            var removedAny = false

            if charLocation == nil && sel.length > 0 && rangeContainsLink(in: storage, range: sel) {
                let safeLoc = max(0, min(sel.location, storage.length))
                let safeLen = max(0, min(sel.length, storage.length - safeLoc))
                let safeSel = NSRange(location: safeLoc, length: safeLen)
                var linkRanges: [NSRange] = []
                storage.enumerateAttribute(.link, in: safeSel, options: []) { val, subRange, _ in
                    if val != nil { linkRanges.append(subRange) }
                }
                if !linkRanges.isEmpty {
                    pushUndoSnapshot(for: tv)
                    storage.beginEditing()
                    for r in linkRanges {
                        storage.removeAttribute(.link, range: r)
                        storage.removeAttribute(.underlineStyle, range: r)
                        storage.addAttribute(.foregroundColor, value: parent.defaultForeground, range: r)
                    }
                    storage.endEditing()
                    removedAny = true
                }
            } else if storage.length > 0 {
                let probe: Int?
                if let charLocation, charLocation >= 0, charLocation < storage.length,
                   storage.attribute(.link, at: charLocation, effectiveRange: nil) != nil {
                    probe = charLocation
                } else {
                    probe = linkProbeLocation(in: storage, selection: sel)
                }
                if let probe {
                    var eff = NSRange(location: NSNotFound, length: 0)
                    if storage.attribute(.link, at: probe, effectiveRange: &eff) != nil,
                       eff.location != NSNotFound, eff.length > 0 {
                        pushUndoSnapshot(for: tv)
                        storage.beginEditing()
                        storage.removeAttribute(.link, range: eff)
                        storage.removeAttribute(.underlineStyle, range: eff)
                        storage.addAttribute(.foregroundColor, value: parent.defaultForeground, range: eff)
                        storage.endEditing()
                        removedAny = true
                    }
                }
            }

            tv.typingAttributes.removeValue(forKey: .link)
            tv.typingAttributes.removeValue(forKey: .underlineStyle)
            tv.typingAttributes[.foregroundColor] = parent.defaultForeground
            pendingStripLinkFormatting = false

            if removedAny {
                saveAttributedText(from: tv)
                recomputeHeightAndHeadings(for: tv)
            }
            syncStyleSnapshot(from: tv)
            syncUndoRedoState(from: tv)
        }

        private func cleanBodyFontFamily(from font: UIFont?) -> String {
            guard let font else { return "System" }
            let fam = font.familyName
            if fam.isEmpty || fam.hasPrefix(".") || fam.lowercased().contains("menlo") {
                return "System"
            }
            return fam
        }

        private func cleanBodyAttributes(basedOn font: UIFont?) -> [NSAttributedString.Key: Any] {
            if let style = parent.pageStyle {
                return DocsPageLayout.body(style, color: parent.defaultForeground)
            }
            let bodyFont = resolveUIFont(
                family: cleanBodyFontFamily(from: font),
                size: TextDocBlockStyle.body.defaultFontSize,
                bold: false,
                italic: false
            )
            let para = NSMutableParagraphStyle()
            para.alignment = .left
            return [
                .font: bodyFont,
                .foregroundColor: parent.defaultForeground,
                .paragraphStyle: para
            ]
        }

        private func linkProbeLocation(in storage: NSTextStorage, selection: NSRange) -> Int? {
            guard storage.length > 0 else { return nil }
            let loc = max(0, min(selection.location, storage.length))
            if loc < storage.length, storage.attribute(.link, at: loc, effectiveRange: nil) != nil {
                return loc
            }
            if selection.length > 0 {
                let end = min(storage.length, NSMaxRange(selection))
                for idx in loc..<end {
                    if storage.attribute(.link, at: idx, effectiveRange: nil) != nil {
                        return idx
                    }
                }
            }
            if loc > 0, storage.attribute(.link, at: loc - 1, effectiveRange: nil) != nil {
                return loc - 1
            }
            return nil
        }

        private func rangeContainsLink(in storage: NSTextStorage, range: NSRange) -> Bool {
            guard storage.length > 0, range.length > 0 else { return false }
            let safeLoc = max(0, min(range.location, storage.length))
            let safeLen = max(0, min(range.length, storage.length - safeLoc))
            guard safeLen > 0 else { return false }
            var found = false
            storage.enumerateAttribute(.link, in: NSRange(location: safeLoc, length: safeLen), options: []) { val, _, stop in
                if val != nil {
                    found = true
                    stop.pointee = true
                }
            }
            return found
        }

        private func isCaretStrictlyInsideLink(in tv: UITextView, at location: Int) -> Bool {
            let storage = tv.textStorage
            guard location > 0, location < storage.length else { return false }
            guard let left = storage.attribute(.link, at: location - 1, effectiveRange: nil),
                  let right = storage.attribute(.link, at: location, effectiveRange: nil) else {
                return false
            }
            let leftStr = (left as? URL)?.absoluteString ?? (left as? String)
            let rightStr = (right as? URL)?.absoluteString ?? (right as? String)
            guard let leftStr, let rightStr else { return false }
            return leftStr == rightStr
        }

        private func isLinkBlueColor(_ color: UIColor?) -> Bool {
            guard let color else { return false }
            if color == UIColor.systemBlue { return true }
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            guard color.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
                  UIColor.systemBlue.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else {
                return false
            }
            return abs(r1 - r2) < 0.06 && abs(g1 - g2) < 0.06 && abs(b1 - b2) < 0.06
        }

        private func stripLinkFormatting(from attrs: inout [NSAttributedString.Key: Any]) {
            let hadLink = attrs[.link] != nil
            attrs.removeValue(forKey: .link)
            if hadLink || isLinkBlueColor(attrs[.foregroundColor] as? UIColor) {
                attrs.removeValue(forKey: .underlineStyle)
                attrs[.foregroundColor] = parent.defaultForeground
            }
        }

        private func sanitizeLinkTypingAttributesIfNeeded(in tv: UITextView, forceStripLink: Bool) {
            let sel = tv.selectedRange
            guard sel.length == 0 else { return }
            let outsideOrEmpty = tv.textStorage.length == 0 || !isCaretStrictlyInsideLink(in: tv, at: sel.location)
            guard forceStripLink || outsideOrEmpty else { return }
            let hadLink = tv.typingAttributes[.link] != nil
            if hadLink || forceStripLink {
                stripLinkFormatting(from: &tv.typingAttributes)
            }
        }

        private func toggleBoolAttribute(_ key: NSAttributedString.Key, on tv: UITextView, range: NSRange) {
            if range.length > 0 {
                registerAttributedSnapshotUndo(tv: tv, previous: NSAttributedString(attributedString: tv.attributedText))
                let current = (tv.textStorage.attribute(key, at: range.location, effectiveRange: nil) as? Int) ?? 0
                let next = (current == 0) ? NSUnderlineStyle.single.rawValue : 0
                tv.textStorage.beginEditing()
                if next == 0 {
                    tv.textStorage.removeAttribute(key, range: range)
                } else {
                    tv.textStorage.addAttribute(key, value: next, range: range)
                }
                tv.textStorage.endEditing()
            } else {
                let current = (tv.typingAttributes[key] as? Int) ?? 0
                if current == 0 {
                    tv.typingAttributes[key] = NSUnderlineStyle.single.rawValue
                } else {
                    tv.typingAttributes.removeValue(forKey: key)
                }
            }
        }

        private func applyAlignment(_ alignment: NSTextAlignment, to range: NSRange, in storage: NSTextStorage,
                                    typing: inout [NSAttributedString.Key: Any]) {
            func aligned(_ source: Any?) -> NSParagraphStyle {
                let style = (source as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                style.alignment = alignment
                return style
            }
            storage.enumerateAttribute(.paragraphStyle, in: range, options: .reverse) { value, part, _ in
                storage.addAttribute(.paragraphStyle, value: aligned(value), range: part)
            }
            typing[.paragraphStyle] = aligned(typing[.paragraphStyle])
        }

        private func lineScopeRange(in tv: UITextView) -> NSRange {
            let ns = (tv.text ?? "") as NSString
            guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
            let loc = max(0, min(tv.selectedRange.location, ns.length))
            let len = max(0, min(tv.selectedRange.length, ns.length - loc))
            return ns.lineRange(for: NSRange(location: loc, length: len))
        }

        func adaptDefaultForeground(in tv: UITextView, isDark: Bool, previous: TextPageStyle? = nil) {
            let storage = tv.textStorage
            guard storage.length > 0 else {
                tv.typingAttributes[.foregroundColor] = parent.defaultForeground
                return
            }
            let mutable = NSMutableAttributedString(attributedString: storage)
            normalizeForegroundIfNeeded(mutable, isDark: isDark, previous: previous)
            let sel = tv.selectedRange
            loadingText = true
            tv.attributedText = mutable
            loadingText = false
            tv.selectedRange = sel
            tv.typingAttributes[.foregroundColor] = parent.defaultForeground
        }

        func normalizeForegroundIfNeeded(_ attr: NSMutableAttributedString, isDark: Bool, previous: TextPageStyle? = nil) {
            VeritasDividerAttachment.refresh(in: attr, isDark: isDark, width: max(220, parent.columnWidth - 4),
                                              pageRule: parent.pageStyle?.separatorStyle)
            let targetDefault = parent.defaultForeground
            let oldInk = DocsPageLayout.uiColor(hex: previous?.textColorHex)
            let changingInk = oldInk != nil || parent.pageStyle?.textColorHex != nil
            attr.enumerateAttributes(in: NSRange(location: 0, length: attr.length)) { attrs, range, _ in
                guard attrs[.link] == nil, attrs[.attachment] == nil, attrs[.backgroundColor] == nil else { return }
                if let col = attrs[.foregroundColor] as? UIColor {
                    guard DocsPageLayout.inheritsInk(col, previous: oldInk),
                          changingInk || DocsFormat.contrast(col, parent.paperInkBackground) < 4.5 else { return }
                }
                attr.addAttribute(.foregroundColor, value: targetDefault, range: range)
            }
            DocsPageLayout.adaptHighlights(in: attr, darkPaper: isDark)
        }

        // MARK: - Find & Replace (temporary, non-persistent highlights)

        private func searchRegex() -> NSRegularExpression? {
            let q = parent.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return nil }
            return try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: q), options: .caseInsensitive)
        }

        private func matchRanges(in tv: UITextView) -> [NSRange] {
            if parent.projectsPages {
                return parent.findOptions.ranges(in: tv.textStorage.string, query: parent.searchQuery,
                                                 index: blockIndex, page: parent.route.current)
            }
            guard let regex = searchRegex() else { return [] }
            let ns = (tv.text ?? "") as NSString
            return regex.matches(in: tv.text ?? "", range: NSRange(location: 0, length: ns.length)).map(\.range)
        }

        /// Recomputes the body matches, repaints the purely-visual highlight overlay (iOS has no
        /// `NSLayoutManager` temporary-attribute API, so highlights never touch the saved RTF) and
        /// publishes each match with its flowing Y so the editor can merge body + table matches.
        func refreshSearch(in tv: UITextView) {
            searchMatchRanges = matchRanges(in: tv)
            applySearchHighlights(in: tv)
            publishBodyMatches(in: tv)
        }

        /// Repaints the highlight overlay, marking the active body match (if any) in orange.
        func applySearchHighlights(in tv: UITextView) {
            let active = parent.activeBodyMatchIndex
            var highlights: [(range: NSRange, isActive: Bool)] = []
            highlights.reserveCapacity(searchMatchRanges.count)
            for (index, range) in searchMatchRanges.enumerated() {
                if range.length > 0 && !flow.suppressed.isEmpty &&
                    flow.suppressed.contains(integersIn: range.location..<NSMaxRange(range)) {
                    continue
                }
                highlights.append((range: range, isActive: index == active))
            }
            installSearchHighlightOverlay(in: tv, matches: highlights)
        }

        /// Installs/updates the highlight overlay under the text view's content and repaints it.
        private func installSearchHighlightOverlay(in tv: UITextView, matches: [(range: NSRange, isActive: Bool)]) {
            if searchHighlightOverlay.superview !== tv {
                // Index 0 keeps the strip behind the glyphs, so the text stays fully legible.
                tv.insertSubview(searchHighlightOverlay, at: 0)
            }
            searchHighlightOverlay.textView = tv
            searchHighlightOverlay.matches = matches
            let lm = tv.layoutManager
            let tc = tv.textContainer
            let used = lm.usedRect(for: tc)
            let inset = tv.textContainerInset
            searchHighlightOverlay.frame = CGRect(
                x: 0,
                y: 0,
                width: max(1, max(tv.contentSize.width, tv.bounds.width)),
                height: max(1, max(tv.contentSize.height, used.maxY + inset.top + inset.bottom))
            )
        }

        /// Publishes each body match with its flowing Y for the editor's unified ordering.
        private func publishBodyMatches(in tv: UITextView) {
            let matches = searchMatchRanges.map { range in
                TextDocBodyMatch(range: range, y: anchorTopOffset(charIndex: range.location, in: tv))
            }
            let owner = parent.noteID, revision = parent.externalDocumentUndoNonce, edit = bodyEdit
            let options = parent.findOptions, query = parent.searchQuery, page = parent.route.current
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, self.owns(tv, owner, revision), self.bodyEdit == edit,
                      self.parent.findOptions == options, self.parent.searchQuery == query,
                      self.parent.route.current == page else { return }
                if self.parent.bodySearchMatches != matches {
                    self.parent.bodySearchMatches = matches
                }
            }
        }

        // Descending, disjoint edits. Let TextKit report each delta to block and anchor tracking.
        private func editOccurrences(in tv: UITextView, edits: [(NSRange, NSAttributedString)], selection: NSRange) {
            guard !edits.isEmpty, tv.markedTextRange == nil, !parent.isReadOnly,
                  owns(tv, parent.noteID, parent.externalDocumentUndoNonce) else { return }
            activeEditGroup = .none
            lastEditEndLocation = nil
            pushUndoSnapshot(for: tv)
            isApplyingUndoRedo = true
            for (range, value) in edits { tv.textStorage.replaceCharacters(in: range, with: value) }
            tv.selectedRange = selection
            isApplyingUndoRedo = false
            captureSelection(from: tv)
            saveAttributedText(from: tv)
            recomputeHeightAndHeadings(for: tv)
            syncUndoRedoState(from: tv)
            refreshSearch(in: tv)
        }

        func performSearchCommand(_ cmd: TextDocSearchCommand, on tv: UITextView) {
            guard tv.markedTextRange == nil, !parent.isReadOnly,
                  owns(tv, parent.noteID, parent.externalDocumentUndoNonce) else { return }
            switch cmd {
            case .replaceBody(let index, let expected, let replacement):
                let ranges = matchRanges(in: tv)
                guard ranges.indices.contains(index), ranges[index] == expected else { refreshSearch(in: tv); return }
                let range = ranges[index]
                let attrs: [NSAttributedString.Key: Any]
                if range.length > 0, range.location < tv.textStorage.length {
                    attrs = tv.textStorage.attributes(at: range.location, effectiveRange: nil)
                } else {
                    attrs = tv.typingAttributes
                }
                replaceWithUndo(in: tv, range: range, replacement: NSAttributedString(string: replacement, attributes: attrs))
                refreshSearch(in: tv)

            case .replaceAllBody(let replacement):
                let ranges = matchRanges(in: tv)
                guard !ranges.isEmpty else { refreshSearch(in: tv); return }
                if parent.projectsPages {
                    let edits = ranges.reversed().map { range in
                        (range, NSAttributedString(string: replacement, attributes:
                            tv.textStorage.attributes(at: range.location, effectiveRange: nil)))
                    }
                    editOccurrences(in: tv, edits: edits, selection: NSRange(location: ranges[0].location, length: 0))
                    return
                }
                let base = NSAttributedString(attributedString: tv.attributedText ?? NSAttributedString(string: ""))
                let updated = replacingMatches(in: base, ranges: ranges, with: replacement)
                // TextKit sees one full-document replacement. Apply the real
                // edits in reverse order instead, after capturing undo.
                loadingText = true
                replaceWithUndo(
                    in: tv,
                    range: NSRange(location: 0, length: tv.textStorage.length),
                    replacement: updated
                )
                loadingText = false
                for range in ranges.reversed() { blockIndex.replace(range, with: replacement) }
                if !parent.collectionOffsets.isEmpty {
                    for range in ranges.reversed() {
                        shiftOffsets(replacing: range, length: replacement.utf16.count)
                    }
                    recomputeMeasuredHeightOnly(for: tv)
                }
                refreshSearch(in: tv)
            }
        }

        /// Rebuilds an attributed string with every match range replaced, preserving each match's
        /// surrounding attributes so bold/italic/link formatting survives a Replace All.
        private func replacingMatches(in attr: NSAttributedString, ranges: [NSRange], with replacement: String) -> NSAttributedString {
            guard !ranges.isEmpty else { return attr }
            let result = NSMutableAttributedString()
            var cursor = 0
            for range in ranges {
                guard range.location >= cursor, NSMaxRange(range) <= attr.length else { continue }
                if range.location > cursor {
                    result.append(attr.attributedSubstring(from: NSRange(location: cursor, length: range.location - cursor)))
                }
                let attrs: [NSAttributedString.Key: Any] = range.length > 0 && range.location < attr.length
                    ? attr.attributes(at: range.location, effectiveRange: nil)
                    : [:]
                result.append(NSAttributedString(string: replacement, attributes: attrs))
                cursor = NSMaxRange(range)
            }
            if cursor < attr.length {
                result.append(attr.attributedSubstring(from: NSRange(location: cursor, length: attr.length - cursor)))
            }
            return result
        }

        private func resolveUIFont(family: String, size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
            var base: UIFont
            if family == "Round" || family == "Serif" || family == "Mono" {
                let design: UIFontDescriptor.SystemDesign = family == "Round" ? .rounded : (family == "Serif" ? .serif : .monospaced)
                let font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
                base = font.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? font
            } else if family == "System" || family == "Inter" {
                base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            } else if let custom = UIFont(name: family, size: size) {
                base = custom
            } else {
                base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            }
            var traits: UIFontDescriptor.SymbolicTraits = []
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            if !traits.isEmpty, let desc = base.fontDescriptor.withSymbolicTraits(traits) {
                return UIFont(descriptor: desc, size: size)
            }
            return base
        }

        func syncUndoRedoState(from tv: UITextView, deferToNextRunloop: Bool = false) {
            let u = !undoStack.isEmpty
            let r = !redoStack.isEmpty
            if deferToNextRunloop {
                DispatchQueue.main.async {
                    guard self.owns(tv, self.parent.noteID, self.parent.externalDocumentUndoNonce) else { return }
                    self.syncUndoRedoState(from: tv)
                }
            } else {
                if self.parent.canUndo != u { self.parent.canUndo = u }
                if self.parent.canRedo != r { self.parent.canRedo = r }
            }
        }

        private func computeActiveRowRect(in tv: UITextView) -> CGRect {
            guard tv.isFirstResponder, tv.selectedRange.length == 0,
                  !parent.isReadOnly, parent.allowBlockSwipe,
                  tv.window != nil || !tv.bounds.isEmpty else { return .zero }
            let loc = min(max(0, tv.selectedRange.location), blockIndex.length)
            let row = blockIndex.index(at: loc)
            guard !flow.hidden.contains(row), !flow.previews.contains(row) else { return .zero }
            return (try? DocsDirectLayout.contentFrame(tv, index: blockIndex, row: row,
                                                        width: parent.columnWidth, flow: flow)) ?? .zero
        }

        private func updateCursorAndSlashMenu(in tv: UITextView) {
            guard let selRange = tv.selectedTextRange else { return }
            let caretRect = tv.caretRect(for: selRange.start)
            let yVal = caretRect.isNull || caretRect.isInfinite ? 120 : caretRect.maxY
            let nextRowRect = computeActiveRowRect(in: tv)

            let ns = (tv.text ?? "") as NSString
            let loc = min(tv.selectedRange.location, ns.length)
            let owner = parent.noteID
            let version = parent.externalDocumentUndoNonce
            let selected = tv.selectedRange
            let edit = bodyEdit, route = parent.route
            let literal = TextDocSlashState.literal(blockIndex.blocks[blockIndex.index(at: min(loc, blockIndex.length))],
                                                    font: tv.typingAttributes[.font] as? UIFont)
            let foundSlash = writing == nil && !literal ? TextDocSlashState.detect(ns, selection: selected, caret: caretRect,
                                                      marked: tv.markedTextRange != nil, readOnly: parent.isReadOnly) : nil
            DispatchQueue.main.async { [weak tv, weak self] in
                guard let self, let tv, self.ownsLayout(tv, owner, version, route),
                      self.bodyEdit == edit, tv.selectedRange == selected else { return }
                if abs(self.parent.cursorY - yVal) > 4 {
                    self.parent.cursorY = yVal
                }
                if abs(self.parent.activeRowRect.minX - nextRowRect.minX) > 0.5 ||
                    abs(self.parent.activeRowRect.minY - nextRowRect.minY) > 0.5 ||
                    abs(self.parent.activeRowRect.height - nextRowRect.height) > 0.5 ||
                    abs(self.parent.activeRowRect.width - nextRowRect.width) > 0.5 {
                    self.parent.activeRowRect = nextRowRect
                }
                if self.parent.caretCharLocation != loc {
                    self.parent.caretCharLocation = loc
                }
                let visible = self.parent.slashEnabled && tv.isFirstResponder && tv.markedTextRange == nil
                // A queued selection update may have been captured before Escape.
                if let token = self.parent.flushBox.literalSlash {
                    if token.owner != owner || token.revision != version || token.route != route ||
                        token.location >= ns.length || ns.character(at: token.location) != 47 ||
                        (foundSlash != nil && token.location != foundSlash?.slashLocation) {
                        self.parent.flushBox.literalSlash = nil
                    }
                }
                let suppressed = foundSlash.map { self.parent.flushBox.literalSlash?.location == $0.slashLocation } ?? false
                let next = visible && !suppressed ? foundSlash : nil
                if self.parent.slashState != next { self.parent.slashState = next }
            }
        }

        private func syncStyleSnapshot(from tv: UITextView) {
            let ns = (tv.text ?? "") as NSString
            let selLoc = max(0, min(tv.selectedRange.location, ns.length))
            let curLine = ns.length > 0 ? ns.substring(with: ns.lineRange(for: NSRange(location: selLoc, length: 0))).trimmingCharacters(in: .newlines) : ""
            let attrs = TextDocStyleSnapshot.attributes(in: tv, modern: parent.projectsPages, emptyLine: curLine.isEmpty)
            let font = (attrs[.font] as? UIFont) ?? UIFont.systemFont(ofSize: 15.5)
            let traits = font.fontDescriptor.symbolicTraits
            let para = attrs[.paragraphStyle] as? NSParagraphStyle
            let alignRaw: Int
            switch para?.alignment ?? .left {
            case .center: alignRaw = 1
            case .right: alignRaw = 2
            case .justified: alignRaw = 3
            default: alignRaw = 0
            }
            let block = TextDocBlockStyle.resolved(font)
            let hasLinkAtCursorOrSel: Bool = {
                if tv.selectedRange.length > 0 {
                    return rangeContainsLink(in: tv.textStorage, range: tv.selectedRange)
                }
                return isCaretStrictlyInsideLink(in: tv, at: selLoc)
            }()
            let activeLinkURL: String? = {
                guard hasLinkAtCursorOrSel else { return nil }
                let probe = tv.selectedRange.length > 0
                    ? linkProbeLocation(in: tv.textStorage, selection: tv.selectedRange)
                    : (selLoc < tv.textStorage.length ? selLoc : nil)
                guard let probe, let val = tv.textStorage.attribute(.link, at: probe, effectiveRange: nil) else { return nil }
                return (val as? URL)?.absoluteString ?? (val as? String)
            }()
            var mixed = false
            if tv.selectedRange.length > 1, NSMaxRange(tv.selectedRange) <= tv.textStorage.length {
                if blockIndex.length == tv.textStorage.length {
                    let rows = DocsLists.rows(blockIndex, tv.selectedRange)
                    let first = blockIndex.blocks[rows.lowerBound]
                    let kind = DocsMarker(curLine).kind
                    mixed = rows.contains { row in
                        let block = blockIndex.blocks[row]
                        let range = blockIndex.range(row)
                        let head = ns.substring(with: NSRange(location: range.location, length: min(12, range.length)))
                        return block.kind != first.kind || block.focusRule != first.focusRule || DocsMarker(head).kind != kind
                    }
                }
                tv.textStorage.enumerateAttributes(in: tv.selectedRange) { run, _, stop in
                    if !(attrs as NSDictionary).isEqual(run as NSDictionary) {
                        mixed = true
                        stop.pointee = true
                    }
                }
            }
            let snap = TextDocStyleSnapshot(
                blockStyle: block,
                mixed: mixed,
                list: DocsMarker(curLine).kind,
                isToggle: blockIndex.blocks[blockIndex.index(at: selLoc)].kind == .section,
                rule: blockIndex.blocks[blockIndex.index(at: selLoc)].focusRule == true,
                shaded: attrs[.backgroundColor] != nil,
                depth: DocsLists.depth(para),
                hasSelection: tv.selectedRange.length > 0,
                ink: attrs[.foregroundColor] as? UIColor,
                fill: attrs[.backgroundColor] as? UIColor,
                isBold: traits.contains(.traitBold),
                isItalic: traits.contains(.traitItalic),
                isUnderline: ((attrs[.underlineStyle] as? Int) ?? 0) != 0,
                isStrikethrough: ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0,
                isLink: hasLinkAtCursorOrSel,
                activeLinkURLString: activeLinkURL,
                alignmentRaw: alignRaw,
                fontFamily: font.familyName.isEmpty ? "System" : font.familyName,
                fontSize: font.pointSize
            )
            let owner = parent.noteID, revision = parent.externalDocumentUndoNonce, range = tv.selectedRange
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, self.owns(tv, owner, revision), tv.selectedRange == range else { return }
                self.parent.styleSelectionChanged(range)
                if self.parent.styleSnapshot != snap {
                    self.parent.styleSnapshot = snap
                }
            }
        }

        func cancelPendingDebouncedWork() {
            saveGeneration &+= 1
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
            pendingHeadingSearchWorkItem?.cancel()
            pendingHeadingSearchWorkItem = nil
            hasPendingAsyncRTFCommit = false
        }

        func endEditGroup() {
            activeEditGroup = .none
            lastEditEndLocation = nil
        }

        private var lastSerializationFailed = false
        private var flushingNavigation = false

        func flushForNavigation(_ tv: UITextView) -> Bool {
            let id = parent.noteID
            let revision = parent.externalDocumentUndoNonce
            guard !flushingNavigation, tv.markedTextRange == nil, owns(tv, id, revision) else { return false }
            flushingNavigation = true
            defer { flushingNavigation = false }
            if lastSerializationFailed { hasPendingAsyncRTFCommit = true }
            flushPendingCommitIfNeeded(from: tv)
            return !lastSerializationFailed && !hasPendingAsyncRTFCommit && owns(tv, id, revision)
        }

        func flushPendingCommitIfNeeded(from tv: UITextView) {
            let hadPendingSave = (pendingSaveWorkItem != nil) || hasPendingAsyncRTFCommit
            let hadPendingHeadings = (pendingHeadingSearchWorkItem != nil)
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
            pendingHeadingSearchWorkItem?.cancel()
            pendingHeadingSearchWorkItem = nil
            if hadPendingSave {
                saveAttributedText(from: tv, synchronous: true)
            }
            if hadPendingHeadings {
                recomputeHeadingsAndSearch(for: tv, synchronous: true)
            }
        }

        private func scheduleDebouncedSaveAttributedText(from tv: UITextView) {
            saveGeneration &+= 1
            pendingSaveWorkItem?.cancel()
            hasPendingAsyncRTFCommit = true
            let generation = saveGeneration
            let owner = parent.noteID
            let revision = parent.externalDocumentUndoNonce
            let item = DispatchWorkItem { [weak self, weak tv] in
                guard let self, let tv else { return }
                guard self.saveGeneration == generation, self.owns(tv, owner, revision) else {
                    self.observe(.rejectedSave, tv)
                    return
                }
                self.pendingSaveWorkItem = nil
                self.saveAttributedText(from: tv, synchronous: true)
            }
            pendingSaveWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
        }

        private func scheduleDebouncedHeadingsAndSearch(for tv: UITextView) {
            pendingHeadingSearchWorkItem?.cancel()
            let owner = parent.noteID, revision = parent.externalDocumentUndoNonce, route = parent.route
            let edit = bodyEdit
            let item = DispatchWorkItem { [weak self, weak tv] in
                guard let self, let tv, self.bodyEdit == edit, self.ownsLayout(tv, owner, revision, route) else { return }
                self.pendingHeadingSearchWorkItem = nil
                self.recomputeHeadingsAndSearch(for: tv, synchronous: true)
            }
            pendingHeadingSearchWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: item)
        }

        private func saveAttributedText(from tv: UITextView, synchronous: Bool = false) {
            let owner = parent.noteID
            let revision = parent.externalDocumentUndoNonce
            guard owns(tv, owner, revision) else {
                observe(.rejectedSave, tv)
                return
            }
            pendingSaveWorkItem?.cancel()
            pendingSaveWorkItem = nil
            saveGeneration &+= 1
            let generation = saveGeneration
            let (rtfCopy, plain) = TextBlockRTF.prepare(tv.textStorage)
            let data: Data?
            do {
                data = try rtfCopy.data(from: NSRange(location: 0, length: rtfCopy.length),
                                        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            } catch {
                data = nil
                observe(.serializationFailed, tv)
                AppLogManager.shared.log(.error, category: "TEXTDOC", "RTF serialization failed (keeping prior RTF): \(error.localizedDescription)")
            }
            // Check the identity captured when this work started, even if SwiftUI
            // has already rebound this coordinator to a newer parent.
            let publish = { [weak self, weak tv] in
                guard let self, let tv else { return }
                guard self.saveGeneration == generation, self.owns(tv, owner, revision) else {
                    self.observe(.rejectedSave, tv)
                    return
                }
                self.lastSerializationFailed = data == nil
                if self.flushingNavigation && data == nil {
                    // Keep the unsaved buffer and offsets available for retry.
                    self.hasPendingAsyncRTFCommit = true
                    return
                }
                self.hasPendingAsyncRTFCommit = false
                self.reconcileBlocks(tv.textStorage.string)
                let offsets = self.pendingOffsets
                self.pendingOffsets = nil
                if let data { self.lastSavedRTFData = data }
                self.parent.onCommitEdit(plain, data, self.blockIndex.blocks, offsets)
                if data != nil { self.observe(.saved, tv) }
            }
            if synchronous {
                publish()
            } else {
                hasPendingAsyncRTFCommit = true
                DispatchQueue.main.async { publish() }
            }
        }

        private func recomputeMeasuredHeightOnly(for tv: UITextView) {
            let lm = tv.layoutManager
            let tc = tv.textContainer
            updateFlow(in: tv)
            // Re-resolve text-anchored objects against the current text so they flow with edits.
            syncAnchoredObjects(parent.anchoredObjects, floatingRects: parent.exclusionRects, in: tv)
            tc.size = CGSize(width: max(200, parent.columnWidth - tv.textContainerInset.right), height: .greatestFiniteMagnitude)
            lm.ensureLayout(for: tc)
            (lm as? DocsFlowManager)?.beginFoldAfterLayout()
            publishRows(in: tv)
            if parent.projectsPages { tagDecoration.refresh(tv, index: blockIndex, flow: flow) }
            else { tagDecoration.clear() }
            if let body = tv as? WordUndoTextView {
                let lines = UIBezierPath()
                for (i, block) in blockIndex.blocks.enumerated() where block.focusRule == true && !flow.hidden.contains(i) && !flow.previews.contains(i) {
                    let range = blockIndex.range(i)
                    guard range.length > 0, NSMaxRange(range) <= tv.textStorage.length else { continue }
                    let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                    let box = lm.boundingRect(forGlyphRange: glyphs, in: tc)
                    guard !box.isNull else { continue }
                    let x = max(1.5, box.minX - 6) + tv.textContainerInset.left
                    lines.move(to: CGPoint(x: x, y: box.minY + tv.textContainerInset.top))
                    lines.addLine(to: CGPoint(x: x, y: box.maxY + tv.textContainerInset.top))
                }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                body.focusLines.path = lines.cgPath
                body.focusLines.strokeColor = tv.tintColor.cgColor
                body.focusLines.lineWidth = 2.5
                body.focusLines.lineCap = .round
                CATransaction.commit()
            }
            let used = lm.usedRect(for: tc)
            let extraMaxY = lm.extraLineFragmentRect.isEmpty ? 0 : lm.extraLineFragmentRect.maxY
            let contentH = max(used.maxY, extraMaxY) + tv.textContainerInset.top + tv.textContainerInset.bottom
            let nextRowRect = tv.isFirstResponder ? computeActiveRowRect(in: tv) : .zero
            let totalH = parent.sheets == nil ? max(460, contentH) : max(1, contentH - tv.textContainerInset.bottom)
            let owner = parent.noteID, version = parent.externalDocumentUndoNonce, route = parent.route
            let generation = layoutGeneration
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv, self.layoutGeneration == generation,
                      self.ownsLayout(tv, owner, version, route) else { return }
                if abs(self.parent.measuredHeight - totalH) > 2 {
                    self.parent.measuredHeight = totalH
                    if self.parent.flushBox.pinnedJump != nil, self.parent.jump == nil {
                        self.scheduleViewport(tv, newWidth: self.parent.columnWidth)
                    }
                }
                if tv.isFirstResponder &&
                    (abs(self.parent.activeRowRect.minX - nextRowRect.minX) > 0.5 ||
                     abs(self.parent.activeRowRect.minY - nextRowRect.minY) > 0.5 ||
                     abs(self.parent.activeRowRect.height - nextRowRect.height) > 0.5 ||
                     abs(self.parent.activeRowRect.width - nextRowRect.width) > 0.5) {
                    self.parent.activeRowRect = nextRowRect
                }
            }
        }

        private func recomputeHeadingsAndSearch(for tv: UITextView, synchronous: Bool = false) {
            let lm = tv.layoutManager
            let tc = tv.textContainer
            let ns = (tv.text ?? "") as NSString
            var foundHeadings: [TextDocHeadingItem] = []
            for row in blockIndex.blocks.indices {
                let lineRange = TextBlockSnapshot.headingContent(blockIndex.range(row), in: ns)
                guard lineRange.length > 0, NSMaxRange(lineRange) <= tv.textStorage.length else { continue }
                if !flow.hidden.contains(row), lineRange.location < tv.textStorage.length,
                   let lvl = blockIndex.blocks[row].kind == .paragraph
                    ? TextBlockSnapshot.headingLevel(in: tv.textStorage, range: lineRange)
                    : min(4, blockIndex.blocks[row].depth + 1) {
                    let rawLine = ns.substring(with: lineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rawLine.isEmpty {
                        let glyphRng = lm.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
                        let lineRect = lm.boundingRect(forGlyphRange: glyphRng, in: tc)
                        let yPos = max(1, lineRect.minY + tv.textContainerInset.top)
                        foundHeadings.append(TextDocHeadingItem(
                            id: blockIndex.blocks[row].id.uuidString,
                            level: lvl,
                            title: rawLine,
                            charLocation: lineRange.location,
                            yOffset: yPos
                        ))
                    }
                }
            }
            if synchronous {
                if self.parent.headings != foundHeadings {
                    self.parent.headings = foundHeadings
                }
            } else {
                let owner = parent.noteID, version = parent.externalDocumentUndoNonce, route = parent.route
                let edit = bodyEdit
                DispatchQueue.main.async { [weak self, weak tv] in
                    guard let self, let tv, self.bodyEdit == edit,
                          self.ownsLayout(tv, owner, version, route) else { return }
                    if self.parent.headings != foundHeadings {
                        self.parent.headings = foundHeadings
                    }
                }
            }
            refreshSearch(in: tv)
        }

        func recomputeHeightAndHeadings(for tv: UITextView) {
            pendingHeadingSearchWorkItem?.cancel()
            pendingHeadingSearchWorkItem = nil
            recomputeMeasuredHeightOnly(for: tv)
            recomputeHeadingsAndSearch(for: tv, synchronous: false)
        }
    }
}

private struct TextDocRecordingClockLabel: View {
    @ObservedObject var clock: AudioSyncClock
    let formatClock: (Double) -> String

    var body: some View {
        Text("Recording  \(formatClock(clock.currentTimeSeconds))")
            .font(.caption.monospacedDigit().weight(.semibold))
    }
}

/// Docs-only UIDocumentPickerViewController wrapper matching `ImageFileDocumentPicker`
/// so `.sheet(onDismiss:)` deterministically restores pending `/file` slash requests on
/// cancel, swipe-down, or programmatic dismissal without SwiftUI `.fileImporter` teardown errors.
private struct DocsAttachFilePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            controller.viewIfLoaded?.endEditing(true)
            if let first = urls.first { onPick(first) } else { onCancel() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            controller.viewIfLoaded?.endEditing(true)
            onCancel()
        }
    }
}
