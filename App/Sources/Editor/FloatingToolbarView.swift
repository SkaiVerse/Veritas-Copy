import SwiftUI
import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

// Widths are in document points at 100%. The writing surface applies
// viewport zoom and clamps the final device width to the same native range.
enum NativeBrushWidths {
    static func standard(_ kind: InkToolKind) -> Double {
        Double(PKInkingTool(PencilKitStrokeBridge.inkType(kind), color: .black).width)
    }

    static func range(_ tool: ActiveEditorTool) -> ClosedRange<Double> {
        let limits = PencilKitStrokeBridge.inkType(InkToolKind(rawValue: tool.rawValue) ?? .applePen).validWidthRange
        return Double(limits.lowerBound)...Double(limits.upperBound)
    }

    static let eraserRange = NativeEraserSize.range
}

public struct ToolbarToolStyleState: Codable, Equatable {
    var brushResponses: [String: BrushResponse] = [:]
    public var penStyle: InkToolKind = .applePen
    var selectedPenTool: ActiveEditorTool {
        switch penStyle {
        case .applePen, .calligraphy: return .applePen
        case .fountain: return .fountain
        default: return .pen
        }
    }
    public var penColor: ColorRGBA = .black
    public var penColorMode: InkColorMode = .adaptive
    public var penWidth: Double = NativeBrushWidths.standard(.applePen)
    public var ballpointWidth: Double = NativeBrushWidths.standard(.pen)
    public var fountainWidth: Double = NativeBrushWidths.standard(.fountain)
    public var pencilColor: ColorRGBA = ColorRGBA(hex: "#2C2F36")
    public var pencilColorMode: InkColorMode = .adaptive
    public var pencilWidth: Double = NativeBrushWidths.standard(.pencil)
    public var highlighterColor: ColorRGBA = .highlighterYellow
    public var highlighterWidth: Double = NativeBrushWidths.standard(.highlighter)
    public var dashPattern: InkDashPattern = .solid

    // Shapes
    public var activeShapeKind: GeometricShapeKind = .rectangle
    public var shapeHasStroke: Bool = true
    public var shapeStrokeColor: ColorRGBA = .black
    public var shapeStrokeWidth: Double = 3.1875
    public var shapeFillOpacity: Double = 1.0
    public var shapeFillColor: ColorRGBA? = nil
    public var shapeFilled: Bool {
        get { shapeFillColor != nil }
        set {
            shapeFillColor = newValue
                ? ColorRGBA(r: shapeStrokeColor.r, g: shapeStrokeColor.g, b: shapeStrokeColor.b, a: shapeFillOpacity)
                : nil
        }
    }

    // Lasso
    public var lassoBoxMode: Bool = false

    // Tape
    public var tapeColor: ColorRGBA = ColorRGBA(hex: "#F6C33D")
    public var tapeThickness: Double = 24.0
    public var tapePattern: TapePatternStyle = .diagonalStripes

    // Pointer
    public var pointerColor: ColorRGBA = .veritasRed
    public var pointerWidth: Double = 5.0
    public var pointerHasTail: Bool = true

    public static let defaultQuickPenColors: [ColorRGBA] = [
        .black,
        .veritasBlue,
        .veritasRed,
        .veritasGreen
    ]

    public static let defaultQuickHighlighterColors: [ColorRGBA] = [
        ColorRGBA(hex: "#FFFF00", alpha: 0.42),
        ColorRGBA(hex: "#00FFFF", alpha: 0.42),
        ColorRGBA(hex: "#60BA46", alpha: 0.42),
        ColorRGBA(hex: "#FF6FB5", alpha: 0.42)
    ]

    public static let defaultQuickTapeColors: [ColorRGBA] = [
        ColorRGBA(hex: "#F6C33D"),
        ColorRGBA(hex: "#8E63F4"),
        ColorRGBA(hex: "#3DBCC8"),
        ColorRGBA(hex: "#F39C12"),
        ColorRGBA(hex: "#414754"),
        ColorRGBA(hex: "#FF6FB5")
    ]

    public static let defaultQuickPointerColors: [ColorRGBA] = [
        .veritasRed,
        ColorRGBA(hex: "#F5A623"),
        .veritasGreen,
        .veritasBlue
    ]

    public var quickPenColors: [ColorRGBA] = ToolbarToolStyleState.defaultQuickPenColors

    public var quickHighlighterColors: [ColorRGBA] = ToolbarToolStyleState.defaultQuickHighlighterColors

    public var quickTapeColors: [ColorRGBA] = ToolbarToolStyleState.defaultQuickTapeColors

    public var quickPointerColors: [ColorRGBA] = ToolbarToolStyleState.defaultQuickPointerColors

    /// Paper polarity the current selection colours were last synced to. `nil` for legacy installs;
    /// used to make the Black ⇄ White auto-switch idempotent across the editor + split panes.
    public var selectionPaperDark: Bool?

    public static let palette24Hex: [String] = [
        "#FFD60A", "#FF9F0A", "#FF375F", "#FF2D55", "#AF52DE", "#5E5CE6", "#006FFF", "#32ADE6",
        "#64D2FF", "#30D158", "#60BA46", "#A2845E", "#FFFFFF", "#D1D1D6", "#8E8E93", "#48484A",
        "#2C2C2E", "#000000", "#8B572A", "#D0021B", "#7ED321", "#417505", "#9013FE", "#009688"
    ]

    public init() {}

    enum CodingKeys: String, CodingKey {
        case penStyle, penColor, penColorMode, penWidth, pencilColor, pencilColorMode, pencilWidth, highlighterColor, highlighterWidth
        case dashPattern, ballpointWidth, fountainWidth, brushResponses
        case activeShapeKind, shapeHasStroke, shapeStrokeColor, shapeStrokeWidth, shapeFillOpacity, shapeFillColor
        case lassoBoxMode
        case tapeColor, tapeThickness, tapePattern
        case pointerColor, pointerWidth, pointerHasTail
        case quickPenColors, quickHighlighterColors, quickTapeColors, quickPointerColors
        case selectionPaperDark
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        penStyle = try c.decodeIfPresent(InkToolKind.self, forKey: .penStyle) ?? .applePen
        if penStyle == .calligraphy { penStyle = .applePen }
        penColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .penColor) ?? .black
        penColorMode = try c.decodeIfPresent(InkColorMode.self, forKey: .penColorMode) ?? .adaptive
        let migrated = c.contains(.brushResponses)
        brushResponses = try c.decodeIfPresent([String: BrushResponse].self, forKey: .brushResponses) ?? [:]
        func width(_ key: CodingKeys, _ kind: InkToolKind) throws -> Double {
            // Start with the native defaults once. Keep explicit slider changes thereafter.
            if migrated, let saved = try c.decodeIfPresent(Double.self, forKey: key) { return saved }
            return NativeBrushWidths.standard(kind)
        }
        penWidth = try width(.penWidth, .applePen)
        ballpointWidth = try width(.ballpointWidth, .pen)
        fountainWidth = try width(.fountainWidth, .fountain)
        pencilColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .pencilColor) ?? ColorRGBA(hex: "#2C2F36")
        pencilColorMode = try c.decodeIfPresent(InkColorMode.self, forKey: .pencilColorMode) ?? .adaptive
        pencilWidth = try width(.pencilWidth, .pencil)
        highlighterColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .highlighterColor) ?? .highlighterYellow
        highlighterWidth = try width(.highlighterWidth, .highlighter)
        dashPattern = try c.decodeIfPresent(InkDashPattern.self, forKey: .dashPattern) ?? .solid
        activeShapeKind = try c.decodeIfPresent(GeometricShapeKind.self, forKey: .activeShapeKind) ?? .rectangle
        shapeHasStroke = try c.decodeIfPresent(Bool.self, forKey: .shapeHasStroke) ?? true
        shapeStrokeColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .shapeStrokeColor) ?? penColor
        shapeStrokeWidth = try c.decodeIfPresent(Double.self, forKey: .shapeStrokeWidth) ?? 3.1875
        shapeFillOpacity = try c.decodeIfPresent(Double.self, forKey: .shapeFillOpacity) ?? 1.0
        shapeFillColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .shapeFillColor)
        lassoBoxMode = try c.decodeIfPresent(Bool.self, forKey: .lassoBoxMode) ?? false
        tapeColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .tapeColor) ?? ColorRGBA(hex: "#F6C33D")
        tapeThickness = try c.decodeIfPresent(Double.self, forKey: .tapeThickness) ?? 24.0
        tapePattern = try c.decodeIfPresent(TapePatternStyle.self, forKey: .tapePattern) ?? .diagonalStripes
        pointerColor = try c.decodeIfPresent(ColorRGBA.self, forKey: .pointerColor) ?? .veritasRed
        pointerWidth = try c.decodeIfPresent(Double.self, forKey: .pointerWidth) ?? 5.0
        pointerHasTail = try c.decodeIfPresent(Bool.self, forKey: .pointerHasTail) ?? true
        quickPenColors = try c.decodeIfPresent([ColorRGBA].self, forKey: .quickPenColors) ?? Self.defaultQuickPenColors
        quickHighlighterColors = try c.decodeIfPresent([ColorRGBA].self, forKey: .quickHighlighterColors) ?? Self.defaultQuickHighlighterColors
        quickTapeColors = try c.decodeIfPresent([ColorRGBA].self, forKey: .quickTapeColors) ?? Self.defaultQuickTapeColors
        quickPointerColors = try c.decodeIfPresent([ColorRGBA].self, forKey: .quickPointerColors) ?? Self.defaultQuickPointerColors
        selectionPaperDark = try c.decodeIfPresent(Bool.self, forKey: .selectionPaperDark)
    }
}

// MARK: - Last-Used Tool Settings Persistence

public extension ToolbarToolStyleState {
    /// UserDefaults key for the last-used tool settings. Deliberately global
    /// (not per document) so choices like the pen color or highlighter width
    /// carry across different notes/canvases and app sessions.
    static var persistedToolStyleKey: String { "com.veritas.toolbarToolStyleState.v1" }
    static var persistedEraserModeKey: String { "com.veritas.toolbarEraserMode.v1" }
    static var persistedEraserRadiusKey: String { "com.veritas.toolbarEraserRadius.screen.v2" }
    static var persistedEraserTiltToSizeKey: String { "com.veritas.toolbarEraserTiltToSize.v1" }
    static var persistedInsertSpaceAxisKey: String { "com.veritas.insertSpaceAxis.v1" }

    /// Restores the last-used tool settings, falling back to factory defaults
    /// when nothing has been persisted yet (first launch / corrupt data).
    static func loadPersisted() -> ToolbarToolStyleState {
        guard let data = UserDefaults.standard.data(forKey: persistedToolStyleKey),
              let state = try? JSONDecoder().decode(ToolbarToolStyleState.self, from: data) else {
            return ToolbarToolStyleState()
        }
        return state
    }

    /// Writes the current tool settings to UserDefaults.
    func persistToDefaults() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.persistedToolStyleKey)
        }
    }

    /// Restores the last-used eraser swipe mode (falls back to `.partial`).
    static func loadPersistedEraserMode() -> EraserMode {
        EraserMode(rawValue: UserDefaults.standard.string(forKey: persistedEraserModeKey) ?? "") ?? .partial
    }

    /// The native bitmap width is a diameter. Veritas stores the radius.
    static func loadPersistedEraserRadius() -> Double {
        let radius = UserDefaults.standard.double(forKey: persistedEraserRadiusKey)
        let limits = NativeBrushWidths.eraserRange
        let oldRadius = UserDefaults.standard.double(forKey: "com.veritas.toolbarEraserRadius.v1")
        let value = radius > 0 ? radius : max(24, oldRadius)
        return min(limits.upperBound, max(limits.lowerBound, value))
    }

    static func persistEraserMode(_ mode: EraserMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: persistedEraserModeKey)
    }

    static func persistEraserRadius(_ radius: Double) {
        UserDefaults.standard.set(radius, forKey: persistedEraserRadiusKey)
    }

    static func loadPersistedEraserTiltToSize() -> Bool {
        if let stored = UserDefaults.standard.object(forKey: persistedEraserTiltToSizeKey) as? Bool {
            return stored
        }
        return true
    }

    static func persistEraserTiltToSize(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: persistedEraserTiltToSizeKey)
    }

    /// Restores the last-used Insert Space axis (falls back to `.row`, the axis that has
    /// always existed in Pages notes).
    static func loadPersistedInsertSpaceAxis() -> InsertSpaceAxis {
        InsertSpaceAxis(rawValue: UserDefaults.standard.string(forKey: persistedInsertSpaceAxisKey) ?? "") ?? .row
    }

    static func persistInsertSpaceAxis(_ axis: InsertSpaceAxis) {
        UserDefaults.standard.set(axis.rawValue, forKey: persistedInsertSpaceAxisKey)
    }
}

/// Dual-tier floating pill toolbar for Veritas,
/// supporting 4-edge docking (Top/Bottom/Left/Right) with automatic horizontal/vertical orientation flip.
public struct FloatingToolbarView: View {
    @Binding public var activeTool: ActiveEditorTool
    /// The ink tool that was active before a non-ink tool. Lets the Insert Space button
    /// toggle back to it, exactly like tapping outside the canvas rail does.
    @Binding public var previousInkTool: ActiveEditorTool
    @Binding public var isRulerVisible: Bool
    @Binding public var isCompassVisible: Bool
    @Binding public var eraserMode: EraserMode
    @Binding public var eraserRadius: Double
    @Binding public var eraserTiltToSize: Bool
    /// Row/column axis for the Infinite-Canvas Insert Space tool (drives its toolbar sub-tray).
    @Binding public var insertSpaceAxis: InsertSpaceAxis
    @Binding public var styleState: ToolbarToolStyleState
    @Binding public var dockEdge: ToolbarDockEdge

    public let palette: VeritasThemePalette
    public let isDarkPaper: Bool
    public let contentMatchesTheme: Bool
    public let containerSize: CGSize
    public let isRecordingAudio: Bool
    public let onTogglePageManager: () -> Void
    public let onInsertAction: () -> Void
    public let onToggleAudioRecording: () -> Void
    public let onOpenEditorSettings: () -> Void
    public let onColorPickCustom: (Color) -> Void
    public let onClearAllTapes: () -> Void
    public let onClearHandwritingOnly: () -> Void
    public let onClearCanvasEverything: () -> Void
    public let onDragDockStateChanged: ((ToolbarDockEdge?) -> Void)?
    /// Alignment tool context (defaults keep the toolbar usable without a host).
    public var isInfiniteCanvas: Bool = false
    public var selectedElementCount: Int = 0
    public var extraHorizontalNavReserve: CGFloat = 0
    public var onAlignSelection: ((SelectionAlignmentCommand) -> Void)? = nil
    /// Distribute-spacing callback carrying the optional fixed gap in points
    /// (nil = equalize the empty gaps between the objects).
    public var onDistributeSelection: ((_ horizontal: Bool, _ spacingPoints: Double?) -> Void)? = nil
    @Binding public var keyObjectAnchorID: UUID?
    @Binding public var isKeyObjectAnchorActive: Bool
    public var onAlignmentBarVisibilityChanged: ((Bool) -> Void)? = nil

    @State private var showInkStylePopover = false
    @State private var editingPen: ActiveEditorTool?
    @State private var showAllTapeWidths = false
    @State private var showAllPointerWidths = false
    @State private var showShapeStrokePopover = false
    @State private var showShapeFillPopover = false
    @State private var showTapePatternPopover = false
    @State private var showInkColorPopover = false
    @State private var showTapeColorPopover = false
    @State private var customColor: Color = .blue
    @State private var tapeCustomColor: Color = .yellow
    @State private var shapeFillCustomColor: Color = .blue
    @State private var shapeStrokeCustomColor: Color = .black
    @State private var editingSwatchTarget: SwatchEditTarget?
    @State private var swatchEditorDraftColor: Color = .blue
    @State private var dockDragTranslation: CGSize = .zero
    /// Hovered tool name + frame (in `floatingToolbarSpace`) shown as a pill
    /// above the toolbar — rendered outside the tools ScrollView so it is never
    /// clipped away.
    @State private var hoverHint: ToolbarHoverHint?
    /// Horizontal alignment sub-bar visibility — toggled from the main-toolbar
    /// Align button and rendered in the same sub-tray slot as the color swatches.
    @State private var showAlignmentBar = false
    /// Which anchor the six align buttons use: each other (selection), the
    /// locked key object, or the page/artboard bounds.
    @State private var alignmentAnchor: AlignmentAnchorMode = .selection
    @State private var wasAutoSwitchedToPageAnchor = false
    /// Fixed gap (points) applied by the distribute-spacing buttons. `0` means
    /// "equalize the existing gaps"; a positive value places an exact gap.
    @State private var distributeSpacingPoints: Double = 0
    /// Editable mirror of `distributeSpacingPoints` for the compact pt field.
    @State private var distributeSpacingText: String = "0"
    @FocusState private var alignmentSpacingFocused: Bool

    public init(
        activeTool: Binding<ActiveEditorTool>,
        previousInkTool: Binding<ActiveEditorTool> = .constant(.pen),
        isRulerVisible: Binding<Bool>,
        isCompassVisible: Binding<Bool> = .constant(false),
        eraserMode: Binding<EraserMode>,
        eraserRadius: Binding<Double>,
        eraserTiltToSize: Binding<Bool> = .constant(true),
        insertSpaceAxis: Binding<InsertSpaceAxis> = .constant(.row),
        styleState: Binding<ToolbarToolStyleState>,
        dockEdge: Binding<ToolbarDockEdge>,
        palette: VeritasThemePalette,
        isDarkPaper: Bool = false,
        contentMatchesTheme: Bool = true,
        containerSize: CGSize = CGSize(width: 1024, height: 768),
        isRecordingAudio: Bool,
        onTogglePageManager: @escaping () -> Void,
        onInsertAction: @escaping () -> Void,
        onToggleAudioRecording: @escaping () -> Void,
        onOpenEditorSettings: @escaping () -> Void,
        onColorPickCustom: @escaping (Color) -> Void,
        onClearAllTapes: @escaping () -> Void = {},
        onClearHandwritingOnly: @escaping () -> Void = {},
        onClearCanvasEverything: @escaping () -> Void = {},
        onDragDockStateChanged: ((ToolbarDockEdge?) -> Void)? = nil,
        isInfiniteCanvas: Bool = false,
        selectedElementCount: Int = 0,
        extraHorizontalNavReserve: CGFloat = 0,
        keyObjectAnchorID: Binding<UUID?> = .constant(nil),
        isKeyObjectAnchorActive: Binding<Bool> = .constant(false),
        onAlignSelection: ((SelectionAlignmentCommand) -> Void)? = nil,
        onDistributeSelection: ((_ horizontal: Bool, _ spacingPoints: Double?) -> Void)? = nil,
        onAlignmentBarVisibilityChanged: ((Bool) -> Void)? = nil
    ) {
        self._activeTool = activeTool
        self._previousInkTool = previousInkTool
        self._isRulerVisible = isRulerVisible
        self._isCompassVisible = isCompassVisible
        self._eraserMode = eraserMode
        self._eraserRadius = eraserRadius
        self._eraserTiltToSize = eraserTiltToSize
        self._insertSpaceAxis = insertSpaceAxis
        self._styleState = styleState
        self._dockEdge = dockEdge
        self.palette = palette
        self.isDarkPaper = isDarkPaper
        self.contentMatchesTheme = contentMatchesTheme
        self.containerSize = containerSize
        self.isRecordingAudio = isRecordingAudio
        self.onTogglePageManager = onTogglePageManager
        self.onInsertAction = onInsertAction
        self.onToggleAudioRecording = onToggleAudioRecording
        self.onOpenEditorSettings = onOpenEditorSettings
        self.onColorPickCustom = onColorPickCustom
        self.onClearAllTapes = onClearAllTapes
        self.onClearHandwritingOnly = onClearHandwritingOnly
        self.onClearCanvasEverything = onClearCanvasEverything
        self.onDragDockStateChanged = onDragDockStateChanged
        self.isInfiniteCanvas = isInfiniteCanvas
        self.selectedElementCount = selectedElementCount
        self.extraHorizontalNavReserve = extraHorizontalNavReserve
        self._keyObjectAnchorID = keyObjectAnchorID
        self._isKeyObjectAnchorActive = isKeyObjectAnchorActive
        self.onAlignSelection = onAlignSelection
        self.onDistributeSelection = onDistributeSelection
        self.onAlignmentBarVisibilityChanged = onAlignmentBarVisibilityChanged
    }

    private var isVerticalDock: Bool {
        dockEdge == .left || dockEdge == .right
    }

    private func nearestDockEdge(forGlobalPoint loc: CGPoint) -> ToolbarDockEdge {
        let w = max(containerSize.width, 320)
        let h = max(containerSize.height, 320)
        let dLeft = loc.x
        let dRight = w - loc.x
        let dTop = loc.y
        let dBottom = h - loc.y
        let minD = min(min(dLeft, dRight), min(dTop, dBottom))
        if minD == dLeft { return .left }
        if minD == dRight { return .right }
        if minD == dBottom { return .bottom }
        return .top
    }

    private var dockDragGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
            .onChanged { value in
                dockDragTranslation = value.translation
                onDragDockStateChanged?(nearestDockEdge(forGlobalPoint: value.location))
            }
            .onEnded { value in
                let target = nearestDockEdge(forGlobalPoint: value.location)
                onDragDockStateChanged?(nil)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    dockDragTranslation = .zero
                    dockEdge = target
                }
            }
    }

    public var body: some View {
        let _ = EditorOpenBreadcrumbs.recordToolbarEntry()
        Group {
            if isVerticalDock {
                HStack(spacing: 0) {
                    if dockEdge == .right && hasSubTray {
                        contextSubTray
                        Divider().frame(width: 1).overlay(palette.pillBorder)
                    }
                    primaryToolsContainer
                    if dockEdge == .left && hasSubTray {
                        Divider().frame(width: 1).overlay(palette.pillBorder)
                        contextSubTray
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if dockEdge == .bottom && hasSubTray {
                        contextSubTray
                        Divider().overlay(palette.pillBorder)
                    }
                    primaryToolsContainer
                    if dockEdge == .top && hasSubTray {
                        Divider().overlay(palette.pillBorder)
                        contextSubTray
                    }
                }
            }
        }
        .background(palette.pillBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(palette.pillBorder, lineWidth: 1)
        )
        .coordinateSpace(name: "floatingToolbarSpace")
        .onPreferenceChange(ToolbarHoverHintKey.self) { hint in
            // No `withAnimation` here: an animated assignment fed by a continuous hover
            // preference is a classic SwiftUI feedback loop (each animation frame re-evaluates
            // the preference and re-assigns, driving the whole editor root at display rate).
            if hoverHint != hint {
                hoverHint = hint
            }
        }
        .onChange(of: activeTool) { _, _ in
            editingPen = nil
            showInkStylePopover = false
            showBrushWidth = false
            // Picking any other tool dismisses the alignment sub-bar so the
            // regular tool sub-tray (swatches, widths, …) takes its slot back.
            if showAlignmentBar {
                showAlignmentBar = false
            }
        }
        .onChange(of: showAlignmentBar) { _, isOpen in
            onAlignmentBarVisibilityChanged?(isOpen)
            if isOpen {
                syncAnchorForSelectionCount(oldCount: selectedElementCount, newCount: selectedElementCount)
            }
            isKeyObjectAnchorActive = isOpen && (alignmentAnchor == .keyObject)
        }
        .onChange(of: selectedElementCount) { oldCount, newCount in
            syncAnchorForSelectionCount(oldCount: oldCount, newCount: newCount)
        }
        .onChange(of: isInfiniteCanvas) { _, infinite in
            if infinite, alignmentAnchor == .page {
                wasAutoSwitchedToPageAnchor = false
                alignmentAnchor = .selection
                isKeyObjectAnchorActive = false
            }
        }
        .overlay(alignment: .topLeading) {
            if let hint = hoverHint {
                Text(hint.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.pillBackground, in: Capsule())
                    .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                    .fixedSize()
                    .position(x: hint.frame.midX, y: max(14, hint.frame.minY - 24))
                    .allowsHitTesting(false)
                    .zIndex(50)
            }
        }
        .shadow(color: .black.opacity(palette.isDark ? 0.42 : 0.12), radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .gesture(dockDragGesture)
        .simultaneousGesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                .onChanged { value in
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    // Pulling perpendicular out of the docked edge undocks cleanly from anywhere on the bar
                    let isPerp = isVerticalDock ? (dx > dy * 1.25) : (dy > dx * 1.25)
                    if isPerp {
                        dockDragTranslation = value.translation
                        onDragDockStateChanged?(nearestDockEdge(forGlobalPoint: value.location))
                    }
                }
                .onEnded { value in
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    let isPerp = isVerticalDock ? (dx > dy * 1.25) : (dy > dx * 1.25)
                    guard isPerp || dockDragTranslation != .zero else { return }
                    let target = nearestDockEdge(forGlobalPoint: value.location)
                    onDragDockStateChanged?(nil)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        dockDragTranslation = .zero
                        dockEdge = target
                    }
                }
        )
        .offset(dockDragTranslation)
    }

    private var horizontalToolbarMaxContentWidth: CGFloat {
        let dockReserve: CGFloat
        if dockEdge == .top && containerSize.width >= 680 {
            dockReserve = 392 + extraHorizontalNavReserve
        } else if dockEdge == .bottom {
            dockReserve = 92
        } else {
            dockReserve = 88
        }
        return max(140, min(690, containerSize.width - dockReserve))
    }

    private var horizontalSubTrayMaxWidth: CGFloat {
        let dockReserve: CGFloat
        if dockEdge == .top && containerSize.width >= 680 {
            dockReserve = 344 + extraHorizontalNavReserve
        } else {
            dockReserve = 52
        }
        return max(180, min(680, containerSize.width - dockReserve))
    }

    private var verticalScrollMaxHeight: CGFloat {
        max(120, containerSize.height - 196)
    }

    @ViewBuilder
    private var primaryToolsContainer: some View {
        if isVerticalDock {
            VStack(spacing: 6) {
                dragDockGrip(vertical: false)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        primaryToolButtons
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: verticalScrollMaxHeight)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.001).contentShape(Rectangle()).gesture(dockDragGesture))
        } else {
            HStack(spacing: 6) {
                dragDockGrip(vertical: true)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        primaryToolButtons
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxWidth: horizontalToolbarMaxContentWidth)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.001).contentShape(Rectangle()).gesture(dockDragGesture))
        }
    }

    private func dragDockGrip(vertical: Bool) -> some View {
        Capsule()
            .fill(palette.secondaryText.opacity(0.55))
            .frame(width: vertical ? 4.5 : 26, height: vertical ? 24 : 4.5)
            .frame(width: vertical ? 26 : 44, height: vertical ? 40 : 24)
            .contentShape(Rectangle())
            .gesture(dockDragGesture)
            .help("Drag handle to dock Top, Bottom, Left, or Right")
    }

    /// Tool buttons, built in three separately type-erased groups.
    ///
    /// As a single `@ViewBuilder` this produced one deeply nested generic type (≈20 tool buttons,
    /// each a `Button` with an optional `.popover`, plus a `Menu`, a `Divider` and nested
    /// `frame`/`padding`/`overlay` modifiers). Instantiating that type's metadata recursed through
    /// `swift_getTypeByMangledName` until it blew the 1 MB main-thread stack in Release `-O`
    /// (see the `FloatingToolbarView.primaryToolButtons` backtrace), and the same layout graph
    /// churned every frame, which is the `region=toolbar` / `region=noteEditor` re-render storm.
    /// Erasing each group to `AnyView` keeps the outer toolbar type small — the same remedy the
    /// pane layers already use (`LazyTypeErasedNode` / `IsolatedEditorNode`).
    @ViewBuilder
    private var primaryToolButtons: some View {
        LazyTypeErasedNode { primaryInkToolButtons }
        LazyTypeErasedNode { primaryInsertToolButtons }
        LazyTypeErasedNode { primaryCanvasToolButtons }
    }

    @ViewBuilder
    private var primaryInkToolButtons: some View {
        penButton(.applePen, icon: .pen)
        penButton(.pen, icon: .ballpoint)
        penButton(.fountain, icon: .fountain)

        penButton(.pencil, icon: .pencil)
        penButton(.highlighter, icon: .highlighter)

        toolButton(.eraser, icon: .eraser, underline: Color.pink, isActive: activeTool == .eraser) {
            activeTool = .eraser
        }

        toolButton(.lasso, icon: .lasso, underline: palette.accentBlue, isActive: activeTool == .lasso) {
            activeTool = .lasso
        }

        toolButton(.shapes, icon: .shapes, underline: palette.accentBlue, isActive: activeTool == .shapes) {
            activeTool = .shapes
        }
    }

    @ViewBuilder
    private var primaryInsertToolButtons: some View {
        if isInfiniteCanvas {
            // One icon for both axes. The sub-tray beneath the bar picks Row (push down) or
            // Column (push right); Pages notes reach the tool through the press-and-hold
            // capsule instead and stay row-only. Tapping while the tool is already active
            // turns it off and restores the previous ink tool — the same rule the canvas
            // applies when you tap outside the rail.
            toolButton(.insertSpace, icon: .insertSpace, underline: palette.accentBlue, isActive: activeTool == .insertSpace) {
                if activeTool == .insertSpace {
                    activeTool = previousInkTool == .insertSpace ? .pen : previousInkTool
                } else {
                    activeTool = .insertSpace
                }
            }
        }

        actionButton(icon: .pageManager, isActive: false, help: "Page & Media Manager") {
            onTogglePageManager()
        }

        toolButton(.textBox, icon: .textBox, underline: palette.accentBlue, isActive: activeTool == .textBox) {
            activeTool = .textBox
        }

        actionButton(icon: .insertMedia, isActive: false, help: "Insert Media") {
            onInsertAction()
        }

        toolButton(.ruler, icon: .ruler, underline: palette.accentBlue, isActive: isRulerVisible) {
            withAnimation(.easeInOut(duration: 0.16)) {
                isRulerVisible.toggle()
            }
        }

        actionButton(icon: .compass, isActive: isCompassVisible, help: "Compass") {
            withAnimation(.easeInOut(duration: 0.16)) {
                isCompassVisible.toggle()
            }
        }

        if isVerticalDock {
            Divider().frame(width: 22).overlay(palette.pillBorder).padding(.vertical, 2)
        } else {
            Rectangle().fill(palette.pillBorder).frame(width: 1, height: 22).padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private var primaryCanvasToolButtons: some View {
        toolButton(.pointer, icon: .pointer, underline: Color(rgba: styleState.pointerColor), isActive: activeTool == .pointer) {
            activeTool = .pointer
        }

        toolButton(.tape, icon: .tape, underline: Color(rgba: styleState.tapeColor), isActive: activeTool == .tape) {
            activeTool = .tape
        }

        toolButton(.pan, icon: .panHand, underline: palette.accentBlue, isActive: activeTool == .pan) {
            activeTool = .pan
        }

        alignmentBarButton

        actionButton(icon: .audioMic, isActive: isRecordingAudio, tintOverride: isRecordingAudio ? .red : nil, help: isRecordingAudio ? "Stop Recording" : "Record Audio") {
            onToggleAudioRecording()
        }

        actionButton(icon: .settingsGear, isActive: false, help: "Editor Settings") {
            onOpenEditorSettings()
        }

        Menu {
            Button("Dock Top") { dockEdge = .top }
            Button("Dock Bottom") { dockEdge = .bottom }
            Button("Dock Left") { dockEdge = .left }
            Button("Dock Right") { dockEdge = .right }
            Divider()
            Button("App Settings") { onOpenEditorSettings() }
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(palette.pillIcon)
                .frame(width: 24, height: 24)
                .frame(width: 42, height: 40)
                .contentShape(Rectangle())
        }
    }

    private var hasSubTray: Bool {
        if showAlignmentBar { return true }
        if activeTool == .insertSpace {
            // Row/Column switch — Infinite Canvas only. Pages notes hide the axis switch so
            // the tool keeps its pre-existing single-axis behaviour there.
            return isInfiniteCanvas
        }
        switch activeTool {
        case .pen, .fountain, .applePen, .pencil, .highlighter, .eraser, .shapes, .lasso, .tape, .pointer:
            return true
        default:
            return false
        }
    }

    private var brushWidth: Binding<Double> {
        switch activeTool {
        case .pen: return $styleState.ballpointWidth
        case .fountain: return $styleState.fountainWidth
        case .pencil: return $styleState.pencilWidth
        case .highlighter: return $styleState.highlighterWidth
        case .applePen: return $styleState.penWidth
        default: return .constant(0)
        }
    }

    @ViewBuilder
    private var contextSubTray: some View {
        if showAlignmentBar {
            alignmentSubBar
        } else {
            switch activeTool {
            case .pen, .fountain, .applePen:
                inkSubTray(
                    paletteKind: .ink,
                    colors: styleState.quickPenColors,
                    selectedColor: $styleState.penColor,
                    selectedWidth: brushWidth,
                    showStyleSelector: true
                )
            case .pencil:
                inkSubTray(
                    paletteKind: .ink,
                    colors: styleState.quickPenColors,
                    selectedColor: $styleState.pencilColor,
                    selectedWidth: brushWidth,
                    showStyleSelector: true
                )
            case .highlighter:
                inkSubTray(
                    paletteKind: .highlighter,
                    colors: styleState.quickHighlighterColors,
                    selectedColor: $styleState.highlighterColor,
                    selectedWidth: brushWidth,
                    showStyleSelector: true
                )
            case .eraser:
                eraserSubTray
            case .lasso:
                lassoSubTray
            case .shapes:
                shapesSubTray
            case .tape:
                tapeSubTray
            case .pointer:
                pointerSubTray
            case .insertSpace:
                if isInfiniteCanvas { insertSpaceSubTray }
            default:
                EmptyView()
            }
        }
    }

    /// Row / Column switch for the Infinite-Canvas Insert Space tool. Uses the same capsule
    /// treatment as the eraser's Whole/Partial pair (and the same icon-only fallback in a
    /// vertical dock) so the sub-tray reads identically in all four dock edges.
    private var insertSpaceSubTray: some View {
        adaptiveStack(spacing: 8) {
            insertSpaceAxisCapsule(.row, icon: .insertSpace, title: "Row", help: "Insert Row Space")
            insertSpaceAxisCapsule(.column, icon: .insertColumnSpace, title: "Column", help: "Insert Column Space")
        }
    }

    private func insertSpaceAxisCapsule(
        _ axis: InsertSpaceAxis,
        icon: ToolbarVectorIcon,
        title: String,
        help: String
    ) -> some View {
        let isSelected = insertSpaceAxis == axis
        return Button {
            insertSpaceAxis = axis
        } label: {
            HStack(spacing: 6) {
                icon
                    .foregroundStyle(palette.pillIcon)
                if !isVerticalDock {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                }
            }
            .padding(.horizontal, isVerticalDock ? 10 : 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(isSelected ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
            .overlay(Capsule().stroke(isSelected ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
            .frame(minWidth: 36, minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .help(help)
    }

    private func adaptiveStack<Content: View>(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) -> some View {
        Group {
            if isVerticalDock {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: max(8, spacing)) { content() }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                }
                .frame(maxHeight: verticalScrollMaxHeight)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: max(10, spacing)) { content() }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }
                .frame(maxWidth: horizontalSubTrayMaxWidth)
            }
        }
    }

    private func rainbowColorButton(
        activeColor: ColorRGBA,
        selection: Binding<Color>,
        isPresented: Binding<Bool>,
        alphaOverride: Double,
        onSelectRGBA: @escaping (ColorRGBA) -> Void,
        onPickCustom: @escaping (Color) -> Void
    ) -> some View {
        let isPresetColor: Bool = {
            if activeTool == .tape {
                return styleState.quickTapeColors.contains { colorsMatch($0, activeColor) }
            } else if activeTool == .highlighter {
                return styleState.quickHighlighterColors.contains { colorsMatch($0, activeColor) }
            }
            return styleState.quickPenColors.contains { colorsMatch($0, activeColor) }
        }()
        return Button {
            selection.wrappedValue = Color(rgba: displayActiveInkColor(activeColor))
            isPresented.wrappedValue.toggle()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red]),
                            center: .center
                        ),
                        lineWidth: isPresetColor ? 2.5 : 3.5
                    )
                    .frame(width: 28, height: 28)

                Circle()
                    .fill(Color(rgba: displayActiveInkColor(activeColor)))
                    .frame(width: 19, height: 19)
            }
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: isPresented) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Colors")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") {
                        isPresented.wrappedValue = false
                    }
                    .font(.caption.weight(.semibold))
                }

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                        let keepAlpha = max(0.05, min(1.0, activeColor.a > 0.01 ? activeColor.a : alphaOverride))
                        let base = ColorRGBA(hex: hex, alpha: keepAlpha)
                        let disp = base
                        let isSel = colorsMatch(base, activeColor)
                        Button {
                            onSelectRGBA(base)
                            selection.wrappedValue = Color(rgba: disp)
                        } label: {
                            Circle()
                                .fill(Color(rgba: disp))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    let currentAlpha = max(0.05, min(1.0, activeColor.a > 0.01 ? activeColor.a : alphaOverride))
                    HStack {
                        Text("Opacity")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int(round(currentAlpha * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { max(0.05, min(1.0, activeColor.a > 0.01 ? activeColor.a : alphaOverride)) },
                            set: { newAlpha in
                                let clamped = max(0.05, min(1.0, newAlpha))
                                onSelectRGBA(activeColor.withAlpha(clamped))
                            }
                        ),
                        in: 0.05...1.0
                    )
                }

                Divider()

                ColorPicker("Custom Color", selection: selection, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: selection.wrappedValue) { _, newColor in
                        onPickCustom(newColor)
                    }

                if activeTool == .pen || activeTool == .fountain || activeTool == .applePen || activeTool == .pencil || activeTool == .highlighter || activeTool == .tape {
                    let kind: SwatchPaletteKind = activeTool == .highlighter ? .highlighter : (activeTool == .tape ? .tape : .ink)
                    let currentSwatches = swatches(for: kind)
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Save to Quick Swatch")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Reset") {
                                resetAllSwatches(for: kind)
                            }
                            .font(.caption2.weight(.semibold))
                        }
                        HStack(spacing: 8) {
                            ForEach(Array(currentSwatches.enumerated()), id: \.offset) { idx, c in
                                let disp = displaySwatchColor(c)
                                Button {
                                    replaceSwatch(activeColor, at: idx, for: kind)
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(Color(rgba: disp))
                                            .frame(width: 22, height: 22)
                                            .overlay(Circle().stroke(Color.primary.opacity(0.28), lineWidth: 1))
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white, palette.accentBlue)
                                            .offset(x: 8, y: 8)
                                    }
                                }
                                .buttonStyle(.plain)
                                .help("Replace swatch \(idx + 1) with current color")
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 248)
        }
    }

    private func customizableSwatchButton(
        color: ColorRGBA,
        index: Int,
        kind: SwatchPaletteKind,
        selectedColor: Binding<ColorRGBA>,
        applyDarkInversion: Bool
    ) -> some View {
        let isSelected = colorsMatch(color, selectedColor.wrappedValue)
        let display = applyDarkInversion ? displaySwatchColor(color) : color
        let isEditingThis = editingSwatchTarget == SwatchEditTarget(kind: kind, index: index)
        let alphaOverride = (kind == .highlighter) ? 0.42 : 1.0

        return Button {
            // Pinned quick swatches mirror the paper theme (Black ⇄ White), so they stay adaptive:
            // tapping one draws exactly the colour the chip shows. Literal Black/White picks live
            // in the full palette, which renders its colours verbatim.
            if kind == .ink {
                if activeTool == .pencil { styleState.pencilColorMode = .adaptive } else { styleState.penColorMode = .adaptive }
            }
            selectedColor.wrappedValue = color
        } label: {
            ZStack {
                if isSelected {
                    Circle()
                        .stroke(palette.accentBlue, lineWidth: 2.2)
                        .frame(width: 28, height: 28)
                } else {
                    Circle()
                        .stroke(palette.pillBorder, lineWidth: 1)
                        .frame(width: 24, height: 24)
                }
                Circle()
                    .fill(Color(rgba: display))
                    .frame(width: 22, height: 22)
            }
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                swatchEditorDraftColor = Color(rgba: display)
                editingSwatchTarget = SwatchEditTarget(kind: kind, index: index)
            } label: {
                Label("Customize Swatch Color...", systemImage: "paintpalette")
            }

            Button {
                replaceSwatch(selectedColor.wrappedValue, at: index, for: kind)
            } label: {
                Label("Set to Current Color", systemImage: "eyedropper")
            }

            Divider()

            Button {
                resetSingleSwatch(at: index, for: kind)
                if let defaults = defaultSwatches(for: kind).dropFirst(index).first {
                    selectedColor.wrappedValue = defaults
                }
            } label: {
                Label("Reset This Swatch", systemImage: "arrow.uturn.backward")
            }

            Button(role: .destructive) {
                resetAllSwatches(for: kind)
            } label: {
                Label("Reset All Swatches to Defaults", systemImage: "arrow.counterclockwise")
            }
        }
        .popover(isPresented: Binding(
            get: { isEditingThis },
            set: { if !$0 && isEditingThis { editingSwatchTarget = nil } }
        )) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Customize Swatch \(index + 1)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") {
                        editingSwatchTarget = nil
                    }
                    .font(.caption.weight(.semibold))
                }

                let swatchAlpha = swatches(for: kind)[safe: index]?.a ?? alphaOverride
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                        let base = ColorRGBA(hex: hex, alpha: max(0.05, min(1.0, swatchAlpha)))
                        let disp = base
                        let isSel = colorsMatch(base, swatches(for: kind)[safe: index] ?? base)
                        Button {
                            replaceSwatch(base, at: index, for: kind)
                            selectedColor.wrappedValue = base
                            swatchEditorDraftColor = Color(rgba: disp)
                        } label: {
                            Circle()
                                .fill(Color(rgba: disp))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    let curA = max(0.05, min(1.0, swatches(for: kind)[safe: index]?.a ?? alphaOverride))
                    HStack {
                        Text("Opacity")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int(round(curA * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { max(0.05, min(1.0, swatches(for: kind)[safe: index]?.a ?? alphaOverride)) },
                            set: { newAlpha in
                                let clamped = max(0.05, min(1.0, newAlpha))
                                let cur = swatches(for: kind)[safe: index] ?? selectedColor.wrappedValue
                                let updated = cur.withAlpha(clamped)
                                replaceSwatch(updated, at: index, for: kind)
                                selectedColor.wrappedValue = updated
                            }
                        ),
                        in: 0.05...1.0
                    )
                }

                Divider()

                ColorPicker("Custom Color", selection: $swatchEditorDraftColor, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: swatchEditorDraftColor) { _, picked in
                        let ui = UIColor(picked)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                        let curA = max(0.05, min(1.0, swatches(for: kind)[safe: index]?.a ?? alphaOverride))
                        let newRGBA = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: curA)
                        replaceSwatch(newRGBA, at: index, for: kind)
                        selectedColor.wrappedValue = newRGBA
                    }

                HStack {
                    Button("Reset Swatch") {
                        resetSingleSwatch(at: index, for: kind)
                        if let restored = swatches(for: kind)[safe: index] {
                            selectedColor.wrappedValue = restored
                            swatchEditorDraftColor = Color(rgba: restored)
                        }
                    }
                    .font(.caption)
                    Spacer()
                    Button("Reset All", role: .destructive) {
                        resetAllSwatches(for: kind)
                        if let restored = swatches(for: kind)[safe: index] {
                            selectedColor.wrappedValue = restored
                            swatchEditorDraftColor = Color(rgba: restored)
                        }
                    }
                    .font(.caption)
                }
            }
            .padding(14)
            .frame(width: 248)
        }
    }

    private func swatches(for kind: SwatchPaletteKind) -> [ColorRGBA] {
        switch kind {
        case .ink: return styleState.quickPenColors
        case .highlighter: return styleState.quickHighlighterColors
        case .tape: return styleState.quickTapeColors
        case .pointer: return styleState.quickPointerColors
        }
    }

    private func defaultSwatches(for kind: SwatchPaletteKind) -> [ColorRGBA] {
        switch kind {
        case .ink: return ToolbarToolStyleState.defaultQuickPenColors
        case .highlighter: return ToolbarToolStyleState.defaultQuickHighlighterColors
        case .tape: return ToolbarToolStyleState.defaultQuickTapeColors
        case .pointer: return ToolbarToolStyleState.defaultQuickPointerColors
        }
    }

    private func replaceSwatch(_ color: ColorRGBA, at index: Int, for kind: SwatchPaletteKind) {
        switch kind {
        case .ink:
            if styleState.quickPenColors.indices.contains(index) {
                styleState.quickPenColors[index] = color
            }
        case .highlighter:
            if styleState.quickHighlighterColors.indices.contains(index) {
                styleState.quickHighlighterColors[index] = ColorRGBA(r: color.r, g: color.g, b: color.b, a: max(0.05, min(1.0, color.a)))
            }
        case .tape:
            if styleState.quickTapeColors.indices.contains(index) {
                styleState.quickTapeColors[index] = ColorRGBA(r: color.r, g: color.g, b: color.b, a: max(0.05, min(1.0, color.a)))
            }
        case .pointer:
            if styleState.quickPointerColors.indices.contains(index) {
                styleState.quickPointerColors[index] = ColorRGBA(r: color.r, g: color.g, b: color.b, a: max(0.05, min(1.0, color.a)))
            }
        }
    }

    private func resetSingleSwatch(at index: Int, for kind: SwatchPaletteKind) {
        let defs = defaultSwatches(for: kind)
        guard defs.indices.contains(index) else { return }
        replaceSwatch(defs[index], at: index, for: kind)
    }

    private func resetAllSwatches(for kind: SwatchPaletteKind) {
        switch kind {
        case .ink: styleState.quickPenColors = ToolbarToolStyleState.defaultQuickPenColors
        case .highlighter: styleState.quickHighlighterColors = ToolbarToolStyleState.defaultQuickHighlighterColors
        case .tape: styleState.quickTapeColors = ToolbarToolStyleState.defaultQuickTapeColors
        case .pointer: styleState.quickPointerColors = ToolbarToolStyleState.defaultQuickPointerColors
        }
    }

    private func inkSubTray(
        paletteKind: SwatchPaletteKind,
        colors: [ColorRGBA],
        selectedColor: Binding<ColorRGBA>,
        selectedWidth: Binding<Double>,
        showStyleSelector: Bool
    ) -> some View {
        adaptiveStack(spacing: 8) {
            Group {
                ForEach(Array(colors.enumerated()), id: \.offset) { idx, c in
                    customizableSwatchButton(
                        color: c,
                        index: idx,
                        kind: paletteKind,
                        selectedColor: selectedColor,
                        applyDarkInversion: true
                    )
                }

                rainbowColorButton(
                    activeColor: selectedColor.wrappedValue,
                    selection: $customColor,
                    isPresented: $showInkColorPopover,
                    alphaOverride: activeTool == .highlighter ? 0.42 : 1.0,
                    onSelectRGBA: { pickedRGBA in
                        if paletteKind == .ink {
                            if activeTool == .pencil { styleState.pencilColorMode = .adaptive } else { styleState.penColorMode = .adaptive }
                        }
                        selectedColor.wrappedValue = pickedRGBA
                    },
                    onPickCustom: { newColor in
                        let resolved = UIColor(newColor)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
                        let keepAlpha = max(0.05, min(1.0, selectedColor.wrappedValue.a > 0.01 ? selectedColor.wrappedValue.a : (activeTool == .highlighter ? 0.42 : 1.0)))
                        let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: keepAlpha)
                        if paletteKind == .ink {
                            if activeTool == .pencil { styleState.pencilColorMode = .adaptive } else { styleState.penColorMode = .adaptive }
                        }
                        selectedColor.wrappedValue = picked
                        onColorPickCustom(newColor)
                    }
                )
            }

            if isVerticalDock {
                Divider().frame(width: 22).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 22).overlay(palette.pillBorder)
            }

            widthControl(selectedWidth, range: NativeBrushWidths.range(activeTool), label: "Width")
                .id(activeTool.rawValue)

            if showStyleSelector {
                if isVerticalDock {
                    Divider().frame(width: 22).overlay(palette.pillBorder)
                } else {
                    Divider().frame(height: 22).overlay(palette.pillBorder)
                }

                Button {
                    showInkStylePopover.toggle()
                } label: {
                    Canvas { ctx, size in
                        var wave = Path()
                        wave.move(to: CGPoint(x: 3, y: size.height * 0.72))
                        wave.addLine(to: CGPoint(x: size.width * 0.28, y: size.height * 0.28))
                        wave.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.72))
                        wave.addLine(to: CGPoint(x: size.width * 0.72, y: size.height * 0.30))
                        wave.addLine(to: CGPoint(x: size.width - 3, y: size.height * 0.64))
                        ctx.stroke(wave, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round))
                    }
                    .frame(width: 24, height: 24)
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showInkStylePopover) {
                    inkStylePopover
                }
                .accessibilityLabel("Stroke style and PencilKit brush")
            }
        }
    }

    private var eraserSubTray: some View {
        adaptiveStack(spacing: 8) {
            if eraserMode == .partial {
                if eraserTiltToSize {
                    Text(isVerticalDock ? "Auto" : "Tilt 3–80 pt")
                        .font(.caption.monospacedDigit())
                        .accessibilityLabel("Automatic tilt radius, 3 to 80 points")
                } else {
                    widthControl($eraserRadius, range: NativeBrushWidths.eraserRange, label: "Radius")
                        .id("eraser-radius")
                }
            }

            if isVerticalDock {
                Divider().frame(width: 22).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 22).overlay(palette.pillBorder)
            }

            Button {
                eraserMode = .whole
            } label: {
                Label(isVerticalDock ? "" : "Whole", systemImage: "scribble")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 10 : 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(eraserMode == .whole ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(eraserMode == .whole ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                eraserMode = .partial
            } label: {
                Label(isVerticalDock ? "" : "Partial", systemImage: "line.diagonal")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 10 : 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(eraserMode == .partial ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(eraserMode == .partial ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                eraserTiltToSize.toggle()
            } label: {
                Label(isVerticalDock ? "" : "Tilt", systemImage: "angle")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 10 : 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(eraserTiltToSize ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(eraserTiltToSize ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Tilt Apple Pencil to increase eraser size")

            if isVerticalDock {
                Divider().frame(width: 22).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 22).overlay(palette.pillBorder)
            }

            Menu {
                Button(role: .destructive) {
                    onClearHandwritingOnly()
                } label: {
                    Label("Clear Handwriting Only", systemImage: "scribble")
                }
                Button(role: .destructive) {
                    onClearCanvasEverything()
                } label: {
                    Label("Clear Canvas (Everything)", systemImage: "trash")
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .semibold))
                    if !isVerticalDock {
                        Text("Clear All")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .foregroundStyle(.red)
                .padding(.horizontal, isVerticalDock ? 8 : 11)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.red.opacity(0.12)))
                .overlay(Capsule().stroke(Color.red.opacity(0.32), lineWidth: 1))
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .help("Clear handwriting or entire canvas")
        }
        .foregroundStyle(palette.pillIcon)
    }

    private var lassoSubTray: some View {
        adaptiveStack(spacing: 10) {
            Button {
                styleState.lassoBoxMode = false
            } label: {
                Label(isVerticalDock ? "" : "Freeform", systemImage: "lasso")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 10 : 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(!styleState.lassoBoxMode ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(!styleState.lassoBoxMode ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                styleState.lassoBoxMode = true
            } label: {
                Label(isVerticalDock ? "" : "Box", systemImage: "rectangle.dashed")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 10 : 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(styleState.lassoBoxMode ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(styleState.lassoBoxMode ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.pillIcon)
    }

    private var shapesSubTray: some View {
        adaptiveStack(spacing: 8) {
            ForEach(GeometricShapeKind.allCases, id: \.self) { kind in
                let symbol: String = {
                    switch kind {
                    case .connector: return "line.diagonal"
                    case .arrow: return "arrow.up.right"
                    case .orthogonalArrow: return "arrow.turn.down.right"
                    case .rectangle: return "square"
                    case .circle: return "circle"
                    case .triangle: return "triangle"
                    case .star: return "star"
                    case .diamond: return "diamond"
                    case .hexagon: return "hexagon"
                    }
                }()
                Button {
                    styleState.activeShapeKind = kind
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(palette.pillIcon)
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 8).fill(styleState.activeShapeKind == kind ? palette.accentBlue.opacity(0.22) : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(styleState.activeShapeKind == kind ? palette.accentBlue : Color.clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isVerticalDock {
                Divider().frame(width: 22).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 22).overlay(palette.pillBorder)
            }

            // Fill Color button (24-color palette + No Fill, Tools.mp4 1:21)
            Button {
                if let fill = styleState.shapeFillColor { shapeFillCustomColor = Color(rgba: fill) }
                showShapeFillPopover.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(styleState.shapeFillColor.map { Color(rgba: $0) } ?? Color.clear)
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .stroke(styleState.shapeFillColor != nil ? palette.accentBlue : palette.pillIcon, lineWidth: 1.8)
                        )
                    if styleState.shapeFillColor == nil {
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 19, height: 1.8)
                            .rotationEffect(.degrees(-45))
                    }
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showShapeFillPopover) {
                shapeFillPopover
            }

            // Stroke Color/Width/Style button (Tools.mp4 1:17)
            Button {
                shapeStrokeCustomColor = Color(rgba: styleState.shapeStrokeColor)
                showShapeStrokePopover.toggle()
            } label: {
                Circle()
                    .stroke(styleState.shapeHasStroke ? Color(rgba: displaySwatchColor(styleState.shapeStrokeColor)) : Color.red, lineWidth: 2.6)
                    .frame(width: 22, height: 22)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showShapeStrokePopover) {
                shapeStrokePopover
            }
        }
    }

    private var tapeSubTray: some View {
        adaptiveStack(spacing: 8) {
            ForEach(Array(styleState.quickTapeColors.enumerated()), id: \.offset) { idx, c in
                customizableSwatchButton(
                    color: c,
                    index: idx,
                    kind: .tape,
                    selectedColor: $styleState.tapeColor,
                    applyDarkInversion: false
                )
            }

            rainbowColorButton(
                activeColor: styleState.tapeColor,
                selection: $tapeCustomColor,
                isPresented: $showTapeColorPopover,
                alphaOverride: 1.0,
                onSelectRGBA: { pickedRGBA in
                    styleState.tapeColor = pickedRGBA
                },
                onPickCustom: { picked in
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    styleState.tapeColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: 1.0)
                }
            )

            // Live tile pattern selector matching Tape tool video (0:19)
            Button {
                showTapePatternPopover.toggle()
            } label: {
                let tileImg = PaperCanvasUnderlayView.makeTapeTileImage(pattern: styleState.tapePattern, baseColor: styleState.tapeColor)
                Image(uiImage: tileImg)
                    .resizable(resizingMode: .tile)
                    .frame(width: 30, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(palette.accentBlue, lineWidth: 1.6))
                    .frame(width: 40, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showTapePatternPopover) {
                tapePatternPopover
            }

            if isVerticalDock {
                Divider().frame(width: 20).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 20).overlay(palette.pillBorder)
            }

            ForEach(Array([14.0, 24.0, 36.0].enumerated()), id: \.offset) { idx, thick in
                let isSelected = abs(styleState.tapeThickness - thick) < 1.8
                let dotD = CGFloat(7 + idx * 5)
                Button {
                    if isSelected {
                        showAllTapeWidths.toggle()
                    } else {
                        styleState.tapeThickness = thick
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Circle()
                                .stroke(palette.accentBlue, lineWidth: 2)
                                .frame(width: 28, height: 28)
                        }
                        Circle()
                            .fill(palette.pillIcon)
                            .frame(width: dotD, height: dotD)
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { showAllTapeWidths && isSelected },
                    set: { if !$0 { showAllTapeWidths = false } }
                )) {
                    twelveSizeStripPopover(
                        sizes: InkCalibrationPreset.veritasTapeWidths,
                        selectedValue: $styleState.tapeThickness,
                        onClose: { showAllTapeWidths = false }
                    )
                }
            }

            if !([14.0, 24.0, 36.0].contains { abs($0 - styleState.tapeThickness) < 1.8 }) {
                Button {
                    showAllTapeWidths.toggle()
                } label: {
                    Text("\(Int(styleState.tapeThickness.rounded()))")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(palette.accentBlue)
                        .frame(width: 30, height: 30)
                        .background(Circle().stroke(palette.accentBlue, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAllTapeWidths) {
                    twelveSizeStripPopover(
                        sizes: InkCalibrationPreset.veritasTapeWidths,
                        selectedValue: $styleState.tapeThickness,
                        onClose: { showAllTapeWidths = false }
                    )
                }
            }

            if isVerticalDock {
                Divider().frame(width: 20).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 20).overlay(palette.pillBorder)
            }

            Button {
                onClearAllTapes()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .semibold))
                    if !isVerticalDock {
                        Text("Remove All")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .foregroundStyle(.red)
                .padding(.horizontal, isVerticalDock ? 8 : 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.red.opacity(0.12)))
                .overlay(Capsule().stroke(Color.red.opacity(0.32), lineWidth: 1))
                .frame(minWidth: 38, minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove all tapes from note")
        }
    }

    private var pointerSubTray: some View {
        adaptiveStack(spacing: 10) {
            ForEach(Array(styleState.quickPointerColors.enumerated()), id: \.offset) { idx, c in
                customizableSwatchButton(
                    color: c,
                    index: idx,
                    kind: .pointer,
                    selectedColor: $styleState.pointerColor,
                    applyDarkInversion: false
                )
            }

            if isVerticalDock {
                Divider().frame(width: 20).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 20).overlay(palette.pillBorder)
            }

            Button {
                styleState.pointerHasTail = true
            } label: {
                Label(isVerticalDock ? "" : "Tail", systemImage: "scribble")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 8 : 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(styleState.pointerHasTail ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(styleState.pointerHasTail ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                styleState.pointerHasTail = false
            } label: {
                Label(isVerticalDock ? "" : "No Tail", systemImage: "smallcircle.filled.circle")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, isVerticalDock ? 8 : 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(!styleState.pointerHasTail ? palette.accentBlue.opacity(0.22) : palette.cardBackground))
                    .overlay(Capsule().stroke(!styleState.pointerHasTail ? palette.accentBlue : palette.pillBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)

            if isVerticalDock {
                Divider().frame(width: 20).overlay(palette.pillBorder)
            } else {
                Divider().frame(height: 20).overlay(palette.pillBorder)
            }

            ForEach(Array([3.5, 5.5, 10.0].enumerated()), id: \.offset) { idx, pw in
                let isSelected = abs(styleState.pointerWidth - pw) < 1.0
                let dotD = CGFloat(6 + idx * 4)
                Button {
                    if isSelected {
                        showAllPointerWidths.toggle()
                    } else {
                        styleState.pointerWidth = pw
                    }
                } label: {
                    ZStack {
                        if isSelected {
                            Circle().stroke(palette.accentBlue, lineWidth: 2).frame(width: 26, height: 26)
                        }
                        Circle().fill(Color(rgba: styleState.pointerColor)).frame(width: dotD, height: dotD)
                    }
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { showAllPointerWidths && isSelected },
                    set: { if !$0 { showAllPointerWidths = false } }
                )) {
                    twelveSizeStripPopover(
                        sizes: InkCalibrationPreset.veritasPointerWidths,
                        selectedValue: $styleState.pointerWidth,
                        onClose: { showAllPointerWidths = false }
                    )
                }
            }
        }
        .foregroundStyle(palette.pillIcon)
    }

    // MARK: - Popovers Matching Tools.mp4 & Tape Video

    private var inkStylePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Style")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                dashStyleChip(.solid, title: "Solid")
                dashStyleChip(.dashed, title: "Dashed")
                dashStyleChip(.dotted, title: "Dotted")
            }

            Divider()
            if styleState.dashPattern == .solid, let kind = InkToolKind(rawValue: activeTool.rawValue) {
                let type = PencilKitStrokeBridge.inkType(kind)
                NativeInkControls(title: activeTool.tooltipName, type: type, width: brushWidth,
                    response: Binding(get: { styleState.brushResponses[kind.rawValue] ?? BrushResponse() },
                                      set: { styleState.brushResponses[kind.rawValue] = $0 }))
            } else {
                Text("Select Solid to write with PencilKit. Dashed and dotted lines use Veritas geometry.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 295)
    }

    private func dashStyleChip(_ pattern: InkDashPattern, title: String) -> some View {
        let active = styleState.dashPattern == pattern
        return Button {
            styleState.dashPattern = pattern
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? Color.blue.opacity(0.2) : Color.secondary.opacity(0.12)))
                .overlay(Capsule().stroke(active ? Color.blue : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }


    @ViewBuilder
    private func widthControl(_ value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        if isVerticalDock {
            Button {
                showBrushWidth.toggle()
            } label: {
                Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
                    .font(.caption2.monospacedDigit()).frame(width: 42, height: 36)
            }
            .popover(isPresented: $showBrushWidth) {
                BrushWidthSlider(value: value, range: range, label: label).padding().frame(width: 260)
            }
        } else {
            BrushWidthSlider(value: value, range: range, label: label).frame(width: 155)
        }
    }

    @State private var showBrushWidth = false

    private func twelveSizeStripPopover(
        sizes: [Double],
        selectedValue: Binding<Double>,
        onClose: @escaping () -> Void
    ) -> some View {
        Group {
            if containerSize.width < 560 {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 6), spacing: 6) {
                    twelveSizeDotButtons(sizes: sizes, selectedValue: selectedValue, onClose: onClose)
                }
            } else {
                HStack(spacing: 6) {
                    twelveSizeDotButtons(sizes: sizes, selectedValue: selectedValue, onClose: onClose)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func twelveSizeDotButtons(
        sizes: [Double],
        selectedValue: Binding<Double>,
        onClose: @escaping () -> Void
    ) -> some View {
        ForEach(Array(sizes.enumerated()), id: \.offset) { idx, w in
            let isSelected = abs(selectedValue.wrappedValue - w) < 0.001
            let dotDiameter = CGFloat(3.5 + Double(idx) * 1.65)
            Button {
                selectedValue.wrappedValue = w
                onClose()
            } label: {
                Circle()
                    .fill(Color.primary)
                    .frame(width: dotDiameter, height: dotDiameter)
                    .frame(width: 28, height: 28)
                    .background(Circle().stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var shapeStrokePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Shape Stroke")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showShapeStrokePopover = false }
                    .font(.caption.weight(.semibold))
            }
            HStack {
                Text("Width")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Slider(value: $styleState.shapeStrokeWidth, in: 1.0...20.0)
                Text("\(Int(styleState.shapeStrokeWidth.rounded()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                dashStyleChip(.solid, title: "Solid")
                dashStyleChip(.dashed, title: "Dashed")
                dashStyleChip(.dotted, title: "Dotted")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let keepAlpha = max(0.05, min(1.0, styleState.shapeStrokeColor.a))
                    let col = ColorRGBA(hex: hex, alpha: keepAlpha)
                    let isSel = colorsMatch(col, styleState.shapeStrokeColor) && styleState.shapeHasStroke
                    Button {
                        styleState.shapeHasStroke = true
                        styleState.shapeStrokeColor = col
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                let strokeAlpha = max(0.05, min(1.0, styleState.shapeStrokeColor.a))
                HStack {
                    Text("Stroke Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round(strokeAlpha * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { max(0.05, min(1.0, styleState.shapeStrokeColor.a)) },
                        set: { newAlpha in
                            let clamped = max(0.05, min(1.0, newAlpha))
                            styleState.shapeHasStroke = true
                            styleState.shapeStrokeColor = styleState.shapeStrokeColor.withAlpha(clamped)
                        }
                    ),
                    in: 0.05...1.0
                )
            }

            HStack {
                ColorPicker("Custom Color", selection: $shapeStrokeCustomColor, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: shapeStrokeCustomColor) { _, picked in
                        let ui = UIColor(picked)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                        let keepAlpha = max(0.05, min(1.0, styleState.shapeStrokeColor.a))
                        styleState.shapeHasStroke = true
                        styleState.shapeStrokeColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: keepAlpha)
                    }
            }

            Button {
                styleState.shapeHasStroke = false
                showShapeStrokePopover = false
            } label: {
                Text("No stroke")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 248)
    }

    private var shapeFillPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Colors")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showShapeFillPopover = false }
                    .font(.caption.weight(.semibold))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = styleState.shapeFillColor.map { colorsMatch(col, $0) } ?? false
                    Button {
                        styleState.shapeFillColor = ColorRGBA(r: col.r, g: col.g, b: col.b, a: styleState.shapeFillOpacity)
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fill Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round((styleState.shapeFillColor?.a ?? styleState.shapeFillOpacity) * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { styleState.shapeFillColor?.a ?? styleState.shapeFillOpacity },
                        set: { newAlpha in
                            let clamped = max(0.05, min(1.0, newAlpha))
                            styleState.shapeFillOpacity = clamped
                            if let cur = styleState.shapeFillColor {
                                styleState.shapeFillColor = ColorRGBA(r: cur.r, g: cur.g, b: cur.b, a: clamped)
                            } else {
                                let ui = UIColor(shapeFillCustomColor)
                                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                                ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                                styleState.shapeFillColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: clamped)
                            }
                        }
                    ),
                    in: 0.05...1.0
                )
            }

            ColorPicker("Custom Fill", selection: $shapeFillCustomColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: shapeFillCustomColor) { _, picked in
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    styleState.shapeFillColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: styleState.shapeFillOpacity)
                }

            Button {
                styleState.shapeFillColor = nil
                showShapeFillPopover = false
            } label: {
                Text("No fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 248)
    }

    private var tapePatternPopover: some View {
        VStack(spacing: 8) {
            ForEach(TapePatternStyle.allCases, id: \.self) { pat in
                let isSelected = styleState.tapePattern == pat
                Button {
                    styleState.tapePattern = pat
                    showTapePatternPopover = false
                } label: {
                    Canvas { ctx, size in
                        let rect = CGRect(origin: .zero, size: size)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(Color(rgba: styleState.tapeColor).opacity(0.85)))
                        switch pat {
                        case .solid:
                            break
                        case .diagonalStripes:
                            var p = Path()
                            var x: CGFloat = -size.height
                            while x < size.width + size.height {
                                p.move(to: CGPoint(x: x, y: size.height))
                                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                                x += 8
                            }
                            ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 2.5)
                        case .checkerboard:
                            let s: CGFloat = 6
                            var x: CGFloat = 0
                            while x < size.width {
                                var y: CGFloat = 0
                                while y < size.height {
                                    if (Int(x / s) + Int(y / s)) % 2 == 0 {
                                        ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(.black.opacity(0.22)))
                                    }
                                    y += s
                                }
                                x += s
                            }
                        case .dots:
                            var x: CGFloat = 4
                            while x < size.width {
                                var y: CGFloat = 4
                                while y < size.height {
                                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 3, height: 3)), with: .color(.white.opacity(0.4)))
                                    y += 8
                                }
                                x += 8
                            }
                        case .crosshatch:
                            var p = Path()
                            var x: CGFloat = 0
                            while x < size.width {
                                p.move(to: CGPoint(x: x, y: 0))
                                p.addLine(to: CGPoint(x: x, y: size.height))
                                x += 8
                            }
                            ctx.stroke(p, with: .color(.white.opacity(0.32)), lineWidth: 1.5)
                        }
                    }
                    .frame(width: 72, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Color.blue : Color.primary.opacity(0.2), lineWidth: isSelected ? 2 : 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
    }

    private func penButton(_ pen: InkToolKind, icon: ToolbarVectorIcon) -> some View {
        let tool = ActiveEditorTool(rawValue: pen.rawValue) ?? .applePen
        let color = pen == .highlighter ? styleState.highlighterColor :
            displayActiveInkColor(pen == .pencil ? styleState.pencilColor : styleState.penColor)
        return toolButton(tool, icon: icon, underline: Color(rgba: color),
                          isActive: activeTool == tool) {
            if activeTool == tool {
                editingPen = tool
                return
            }
            if pen != .pencil && pen != .highlighter { styleState.penStyle = pen }
            activeTool = tool
        }
        .popover(isPresented: Binding(
            get: { editingPen == tool && activeTool == tool },
            set: { if !$0 && editingPen == tool { editingPen = nil } }
        )) {
            inkStylePopover
        }
    }

    /// Swatch chips always show the exact stored colour. The Black ⇄ White auto-switch happens on the
    /// *stored* quick-swatch colours when the paper polarity changes (see
    /// `VeritasInkThemeDefaultSync.flippedForPaperChange`), so display needs no mirroring.
    private func displaySwatchColor(_ color: ColorRGBA) -> ColorRGBA {
        color
    }

    /// Whether the active pen/pencil ink was explicitly chosen as a literal Black/White swatch.
    private var activeInkColorMode: InkColorMode {
        switch activeTool {
        case .pencil: return styleState.pencilColorMode
        case .highlighter: return .adaptive
        default: return styleState.penColorMode
        }
    }

    /// The active chip shows exactly the stored selection; the selection itself is auto-switched
    /// when the paper polarity changes, so the chip always matches what the next stroke draws.
    private func displayActiveInkColor(_ color: ColorRGBA) -> ColorRGBA {
        color
    }

    private func colorsMatch(_ a: ColorRGBA, _ b: ColorRGBA) -> Bool {
        abs(a.r - b.r) < 0.04 && abs(a.g - b.g) < 0.04 && abs(a.b - b.b) < 0.04
    }

    /// Main-toolbar Align button: toggles the horizontal alignment sub-bar
    /// (replaces the former vertical dropdown Menu).
    private var alignmentBarButton: some View {
        ToolToolbarButton(
            icon: .alignment,
            activeUnderline: showAlignmentBar ? palette.accentBlue : Color.clear,
            tint: nil,
            helpText: "Align",
            palette: palette,
            action: {
                withAnimation(.easeOut(duration: 0.14)) {
                    showAlignmentBar.toggle()
                }
            }
        )
    }

    /// Divider matching the color-swatch / stroke-width sub-bars.
    @ViewBuilder
    private func subBarDivider() -> some View {
        if isVerticalDock {
            Divider().frame(width: 22).overlay(palette.pillBorder)
        } else {
            Divider().frame(height: 22).overlay(palette.pillBorder)
        }
    }

    /// Horizontal alignment sub-toolbar (rendered beneath the main toolbar on
    /// horizontal docks, exactly where the color swatch sub-bars live):
    /// [Align To anchors] | [6 align glyphs] | [2 distribute-spacing glyphs + pt field].
    ///
    /// The Align To anchors pick the reference: the selection's combined
    /// bounding box, the locked key object, or the page/artboard boundaries
    /// (the page anchor is hidden on Infinite Canvas, which has no page bounds).
    /// Distribute equalizes the empty gaps between the objects, or places the
    /// exact gap typed into the pt field when it is greater than zero.
    private var alignmentSubBar: some View {
        // Infinite canvas has no page bounds, so fall back to selection there.
        let anchor: AlignmentAnchorMode = (isInfiniteCanvas && alignmentAnchor == .page) ? .selection : alignmentAnchor
        let count = selectedElementCount
        let spacingValue = parsedDistributeSpacing()
        let distributeDisabled = spacingValue > 0 ? count < 2 : count < 3

        return adaptiveStack(spacing: 8) {
            alignmentModeButton(
                glyph: .alignToSelection,
                label: "Align to Selection",
                isSelected: anchor == .selection
            ) {
                wasAutoSwitchedToPageAnchor = false
                alignmentAnchor = .selection
                isKeyObjectAnchorActive = false
            }
            alignmentModeButton(
                glyph: .alignToKeyObject,
                label: keyObjectAnchorID != nil
                    ? "Align to Key Object (tap another selected object to change key)"
                    : "Align to Key Object (tap a selected object to lock it)",
                isSelected: anchor == .keyObject,
                accentOverride: (anchor == .keyObject) ? Color.orange : nil
            ) {
                wasAutoSwitchedToPageAnchor = false
                alignmentAnchor = .keyObject
                isKeyObjectAnchorActive = true
            }
            if !isInfiniteCanvas {
                alignmentModeButton(
                    glyph: .alignToPage,
                    label: "Align to Page",
                    isSelected: anchor == .page
                ) {
                    wasAutoSwitchedToPageAnchor = false
                    alignmentAnchor = .page
                    isKeyObjectAnchorActive = false
                }
            }

            if anchor == .keyObject && count >= 2 {
                HStack(spacing: 4) {
                    Image(systemName: keyObjectAnchorID != nil ? "lock.fill" : "hand.tap")
                        .font(.system(size: 10, weight: .bold))
                    Text(keyObjectAnchorID != nil ? "Key Locked" : "Tap Key")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(keyObjectAnchorID != nil ? Color.white : Color.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(keyObjectAnchorID != nil ? Color.orange : Color.orange.opacity(0.16))
                )
                .overlay(
                    Capsule().stroke(Color.orange.opacity(0.75), lineWidth: 1)
                )
            }

            subBarDivider()

            alignmentAxisButton(.left, anchor: anchor, selectedCount: count)
            alignmentAxisButton(.horizontalCenter, anchor: anchor, selectedCount: count)
            alignmentAxisButton(.right, anchor: anchor, selectedCount: count)
            alignmentAxisButton(.top, anchor: anchor, selectedCount: count)
            alignmentAxisButton(.verticalCenter, anchor: anchor, selectedCount: count)
            alignmentAxisButton(.bottom, anchor: anchor, selectedCount: count)

            subBarDivider()

            alignmentActionButton(
                glyph: .distributeHorizontally,
                label: spacingValue > 0
                    ? "Distribute Horizontal Spacing (\(formattedSpacing(spacingValue)) pt gap)"
                    : "Distribute Horizontal Spacing",
                isDisabled: distributeDisabled
            ) {
                distributeSelection(horizontal: true)
            }
            alignmentActionButton(
                glyph: .distributeVertically,
                label: spacingValue > 0
                    ? "Distribute Vertical Spacing (\(formattedSpacing(spacingValue)) pt gap)"
                    : "Distribute Vertical Spacing",
                isDisabled: distributeDisabled
            ) {
                distributeSelection(horizontal: false)
            }

            distributeSpacingControl
        }
        .foregroundStyle(palette.pillIcon)
        .onAppear {
            syncAnchorForSelectionCount(oldCount: selectedElementCount, newCount: selectedElementCount)
            isKeyObjectAnchorActive = showAlignmentBar && (alignmentAnchor == .keyObject)
        }
        .onChange(of: alignmentAnchor) { _, newAnchor in
            isKeyObjectAnchorActive = showAlignmentBar && (newAnchor == .keyObject)
        }
    }

    private func syncAnchorForSelectionCount(oldCount: Int, newCount: Int) {
        if newCount == 1 && !isInfiniteCanvas && alignmentAnchor != .page {
            alignmentAnchor = .page
            isKeyObjectAnchorActive = false
            wasAutoSwitchedToPageAnchor = true
        } else if newCount >= 2 && oldCount <= 1 && wasAutoSwitchedToPageAnchor && alignmentAnchor == .page {
            alignmentAnchor = .selection
            wasAutoSwitchedToPageAnchor = false
        }
    }

    /// "Align To" anchor button (selection box, key object, or page bounds).
    private func alignmentModeButton(
        glyph: AlignmentGlyphIcon,
        label: String,
        isSelected: Bool,
        accentOverride: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let tint = accentOverride ?? palette.accentBlue
        return Button(action: action) {
            glyph
                .foregroundStyle(palette.pillIcon)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isSelected ? tint.opacity(0.26) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isSelected ? tint : Color.clear, lineWidth: 1.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(ToolbarHoverHintModifier(text: label, palette: palette, cornerRadius: 8, highlight: true))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// One of the six align buttons, resolved against the active anchor mode.
    private func alignmentAxisButton(
        _ axis: AlignmentAxis,
        anchor: AlignmentAnchorMode,
        selectedCount: Int
    ) -> some View {
        let command: SelectionAlignmentCommand
        let isDisabled: Bool
        switch anchor {
        case .selection:
            command = axis.selectionCommand
            isDisabled = selectedCount < 2
        case .keyObject:
            command = axis.keyCommand
            isDisabled = selectedCount < 2
        case .page:
            command = axis.pageCommand
            isDisabled = isInfiniteCanvas || selectedCount == 0
        }
        return alignmentActionButton(
            glyph: axis.glyph,
            label: axis.title,
            isDisabled: isDisabled
        ) {
            onAlignSelection?(command)
        }
    }

    /// Align / distribute action button. Commands are no-ops upstream when the
    /// selection is too small, and disabled here so the state reads clearly.
    private func alignmentActionButton(
        glyph: AlignmentGlyphIcon,
        label: String,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            glyph
                .foregroundStyle(palette.pillIcon)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
                .opacity(isDisabled ? 0.32 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .modifier(
            ToolbarHoverHintModifier(
                text: label,
                palette: palette,
                cornerRadius: 8,
                highlight: !isDisabled
            )
        )
        .help(label)
        .accessibilityLabel(label)
    }

    /// Compact vertical stepper beside the rounded `0 pt` gap field, matching
    /// the reference: the typed value becomes the exact gap between objects.
    private var distributeSpacingControl: some View {
        HStack(spacing: 4) {
            VStack(spacing: 1) {
                distributeSpacingStepButton(up: true)
                distributeSpacingStepButton(up: false)
            }
            HStack(spacing: 2) {
                TextField("0", text: $distributeSpacingText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.pillIcon)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 26)
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($alignmentSpacingFocused)
                    .onSubmit { commitDistributeSpacing() }
                Text("pt")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(.horizontal, 7)
            .frame(width: 58, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(palette.pillBorder, lineWidth: 1)
            )
        }
        .onChange(of: alignmentSpacingFocused) { _, isFocused in
            if !isFocused { commitDistributeSpacing() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Spacing between objects in points")
    }

    private func distributeSpacingStepButton(up: Bool) -> some View {
        Button {
            setDistributeSpacing(parsedDistributeSpacing() + (up ? 1 : -1))
        } label: {
            Image(systemName: up ? "chevron.up" : "chevron.down")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(palette.pillIcon)
                .frame(width: 15, height: 12)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(palette.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.04))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(up ? "Increase spacing" : "Decrease spacing")
    }

    private func formattedSpacing(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func distributeSelection(horizontal: Bool) {
        let typedSpacing = min(999, max(0, parsedDistributeSpacing()))
        if typedSpacing != distributeSpacingPoints {
            setDistributeSpacing(typedSpacing)
        }
        let spacing = typedSpacing > 0 ? typedSpacing : nil
        if let onDistributeSelection {
            onDistributeSelection(horizontal, spacing)
        } else {
            onAlignSelection?(horizontal ? .distributeHorizontally : .distributeVertically)
        }
    }

    /// Current field text as points; falls back to the last committed value.
    private func parsedDistributeSpacing() -> Double {
        let cleaned = distributeSpacingText
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned) ?? distributeSpacingPoints
    }

    private func commitDistributeSpacing() {
        setDistributeSpacing(parsedDistributeSpacing())
    }

    /// Clamps to 0…999 and snaps to half points so the field stays tidy.
    private func setDistributeSpacing(_ value: Double) {
        let clamped = min(999, max(0, (value * 2).rounded() / 2))
        distributeSpacingPoints = clamped
        distributeSpacingText = clamped == 0
            ? "0"
            : (clamped.rounded() == clamped ? String(Int(clamped)) : String(format: "%.1f", clamped))
    }

    private func toolButton(
        _ tool: ActiveEditorTool,
        icon: ToolbarVectorIcon,
        underline: Color,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        ToolToolbarButton(
            icon: icon,
            activeUnderline: isActive ? underline : Color.clear,
            tint: nil,
            helpText: tool.tooltipName,
            palette: palette,
            action: action
        )
    }

    private func actionButton(icon: ToolbarVectorIcon, isActive: Bool, tintOverride: Color? = nil, help: String, action: @escaping () -> Void) -> some View {
        ToolToolbarButton(
            icon: icon,
            activeUnderline: isActive ? (tintOverride ?? palette.accentBlue) : Color.clear,
            tint: tintOverride,
            helpText: help,
            palette: palette,
            action: action
        )
    }
}

struct BrushWidthSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String
    @State private var draft: Double?
    var body: some View {
        let shown = draft ?? min(range.upperBound, max(range.lowerBound, value))
        HStack(spacing: 5) {
            Slider(value: Binding(get: { draft ?? shown }, set: { draft = $0 }), in: range,
                   onEditingChanged: { dragging in
                       if !dragging, let next = draft {
                           value = next
                           draft = nil
                       }
                   })
                .accessibilityLabel(Text(label))
            Text(String(format: "%.2f pt", shown)).font(.caption.monospacedDigit()).fixedSize()
        }
    }
}

private struct NativeInkControls: View {
    let title: String
    let type: PKInkingTool.InkType
    @Binding var width: Double
    @Binding var response: BrushResponse

    var body: some View {
        let range = type.validWidthRange
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("Reset") {
                    width = Double(PKInkingTool(type, color: .black).width)
                    response = BrushResponse()
                }
            }
            Text("Width")
            BrushWidthSlider(value: $width, range: Double(range.lowerBound)...Double(range.upperBound), label: "Width")
            Toggle(type == .marker ? "Live controls" : "Custom point input", isOn: $response.liveControls)
            if response.liveControls {
                if type != .monoline {
                    Toggle("Width follows speed", isOn: $response.speedWidth)
                    BrushPercentSlider(title: "Pressure", value: $response.pressure)
                }
                BrushPercentSlider(title: "Stabilization", value: $response.stabilization)
                Text(response.usesLiveInput(monoline: type == .monoline)
                     ? "PencilKit renders custom points as you write. The nib can feel different from Apple’s standard brush."
                     : "Using Apple’s standard brush at these settings. Changes take effect on the next stroke.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if type == .marker {
                Text("Apple’s standard brush. Turn on Live controls for custom pressure and stabilization.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                nativeSteps("Stabilization", selection: $response.nativeSmoothingStep, maximum: 3)
                if type == .pen || type == .pencil {
                    nativeSteps(type == .pencil ? "Pressure · darkness" : "Pressure · width",
                                selection: $response.nativePressureStep, maximum: 4)
                }
                if type == .pen {
                    Toggle("Width follows speed", isOn: $response.nativeSpeedWidth)
                }
                Text("0 keeps PencilKit’s standard response. Native adjustments depend on iPadOS support.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.subheadline)
    }

    private func nativeSteps(_ title: String, selection: Binding<Int>, maximum: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Picker(title, selection: selection) {
                ForEach(0...maximum, id: \.self) { step in Text(String(step)).tag(step) }
            }.pickerStyle(.segmented)
        }
    }
}

private struct BrushPercentSlider: View {
    let title: String
    @Binding var value: Double
    @State private var draft: Double?
    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(draft ?? value, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            HStack(spacing: 4) {
                ForEach(BrushLevel.allCases, id: \.rawValue) { level in
                    let selected = abs((draft ?? value) - level.rawValue) < 0.001
                    Button {
                        draft = nil
                        value = level.rawValue
                    } label: {
                        Text(level == .zero ? "0" : level == .low ? "Low" : level == .medium ? "Med" : "Heavy")
                            .font(.caption).frame(maxWidth: .infinity, minHeight: 28)
                            .background(Capsule().fill(Color.accentColor.opacity(selected ? 0.22 : 0.06)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(title) \(Int((level.rawValue * 100).rounded())) percent"))
                }
            }
            Slider(value: Binding(get: { draft ?? value }, set: { draft = $0 }),
                   in: 0...1, step: 0.01, onEditingChanged: { dragging in
                       if !dragging, let next = draft {
                           value = next
                           draft = nil
                       }
                   }).accessibilityLabel(Text(title))
        }
    }
}

private extension ActiveEditorTool {
    var tooltipName: String {
        switch self {
        case .pen: return "Ballpoint"
        case .fountain: return "Fountain Pen"
        case .pencil: return "Pencil"
        case .applePen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        case .lasso: return "Lasso Select"
        case .shapes: return "Shapes"
        case .textBox: return "Text Box"
        case .ruler: return "Ruler"
        case .pointer: return "Laser Pointer"
        case .tape: return "Tape"
        case .insertSpace: return "Insert Space"
        case .pan: return "Pan Canvas"
        }
    }
}

/// Hover hint posted by tool buttons so the toolbar can draw the name pill
/// OUTSIDE the tools ScrollView (a ScrollView clips its content, which used to
/// swallow every per-button tooltip).
struct ToolbarHoverHint: Equatable {
    let name: String
    let frame: CGRect
}

private struct ToolbarHoverHintKey: PreferenceKey {
    static var defaultValue: ToolbarHoverHint? = nil
    static func reduce(value: inout ToolbarHoverHint?, nextValue: () -> ToolbarHoverHint?) {
        value = value ?? nextValue()
    }
}

/// Toolbar control with Apple Pencil / pointer hover feedback and a name pill
/// that appears after a short hover delay (the native `.help` tooltip remains
/// as the accessibility fallback).
private struct ToolToolbarButton: View {
    let icon: ToolbarVectorIcon
    let activeUnderline: Color
    let tint: Color?
    let helpText: String
    let palette: VeritasThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon
                    .foregroundStyle(tint ?? palette.pillIcon)
                    .frame(width: 32, height: 27)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(activeUnderline)
                    .frame(width: 21, height: 2.8)
            }
            .frame(minWidth: 42, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(
            ToolbarHoverHintModifier(
                text: helpText,
                palette: palette,
                cornerRadius: 9,
                scalesOnHover: true
            )
        )
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

/// Shared hover feedback + delayed name pill for every toolbar button.
///
/// Important Apple Pencil detail: `.onContinuousHover` delivers `.active` on
/// *every* pointer move, and pencil hover constantly jitters by a point or two
/// even when it feels stationary. The dwell timer therefore must only start
/// once per hover session — restarting it on each `.active` event (as the old
/// implementation did) means hand shake keeps resetting the timer and the name
/// never appears. Entering again while still hovered is a no-op, and a short
/// leave grace window absorbs micro-movements across the button's edge.
private struct ToolbarHoverHintModifier: ViewModifier {
    /// How long the pointer must dwell on a button before its name pill shows,
    /// so quick pencil/pointer passes across the toolbar never flash labels.
    static let dwellNanos: UInt64 = 450_000_000
    /// Apple Pencil hand jitter can briefly cross the button's bounds; keep the
    /// hover (and the pending dwell) alive across these short gaps.
    static let leaveGraceNanos: UInt64 = 220_000_000

    let text: String
    let palette: VeritasThemePalette
    var cornerRadius: CGFloat = 8
    var highlight: Bool = true
    var scalesOnHover: Bool = false

    @State private var isHovered = false
    @State private var showHint = false
    @State private var dwellTask: Task<Void, Never>?
    @State private var leaveTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(highlight && isHovered ? palette.accentBlue.opacity(0.14) : Color.clear)
            )
            .scaleEffect(scalesOnHover && isHovered ? 1.05 : 1.0)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ToolbarHoverHintKey.self,
                        value: showHint
                            ? ToolbarHoverHint(
                                name: text,
                                // Quantize to whole points so sub-pixel layout jitter can never
                                // re-trigger the preference every frame (feedback loop).
                                frame: geo.frame(in: .named("floatingToolbarSpace")).integral
                            )
                            : nil
                    )
                }
            )
            // Pointer / trackpad hover.
            .onHover { inside in
                updateHover(inside)
            }
            // Apple Pencil hover (M2 iPad Pro / Pencil Pro): far hover arrives
            // here, not through `.onHover`, so highlight and pill stay in sync.
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    updateHover(true)
                case .ended:
                    updateHover(false)
                }
            }
            .onDisappear {
                dwellTask?.cancel()
                leaveTask?.cancel()
            }
    }

    private func updateHover(_ inside: Bool) {
        if inside {
            // Still inside the same button (or back after a wobble): keep the
            // dwell timer that is already running instead of restarting it.
            leaveTask?.cancel()
            leaveTask = nil
            guard !isHovered else { return }
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = true
            }
            dwellTask?.cancel()
            dwellTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.dwellNanos)
                guard !Task.isCancelled, isHovered else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    showHint = true
                }
            }
        } else {
            guard isHovered else { return }
            // Wait out a short grace window before dropping the hover so the
            // pending dwell survives pencil jitter across the button edge.
            leaveTask?.cancel()
            leaveTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.leaveGraceNanos)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = false
                    showHint = false
                }
                dwellTask?.cancel()
                dwellTask = nil
            }
        }
    }
}

/// Anchor mode for the horizontal alignment sub-toolbar.
private enum AlignmentAnchorMode: String, CaseIterable {
    case selection
    case keyObject
    case page
}

/// The six alignment axes, mapped to the three anchor modes.
private enum AlignmentAxis {
    case left
    case horizontalCenter
    case right
    case top
    case verticalCenter
    case bottom

    var glyph: AlignmentGlyphIcon {
        switch self {
        case .left: return .alignLeft
        case .horizontalCenter: return .alignHorizontalCenter
        case .right: return .alignRight
        case .top: return .alignTop
        case .verticalCenter: return .alignVerticalCenter
        case .bottom: return .alignBottom
        }
    }

    var title: String {
        switch self {
        case .left: return "Align Left"
        case .horizontalCenter: return "Align Horizontal Center"
        case .right: return "Align Right"
        case .top: return "Align Top"
        case .verticalCenter: return "Align Vertical Center"
        case .bottom: return "Align Bottom"
        }
    }

    var selectionCommand: SelectionAlignmentCommand {
        switch self {
        case .left: return .objectsLeft
        case .horizontalCenter: return .objectsHCenter
        case .right: return .objectsRight
        case .top: return .objectsTop
        case .verticalCenter: return .objectsVCenter
        case .bottom: return .objectsBottom
        }
    }

    var keyCommand: SelectionAlignmentCommand {
        switch self {
        case .left: return .keyObjectLeft
        case .horizontalCenter: return .keyObjectHCenter
        case .right: return .keyObjectRight
        case .top: return .keyObjectTop
        case .verticalCenter: return .keyObjectVCenter
        case .bottom: return .keyObjectBottom
        }
    }

    var pageCommand: SelectionAlignmentCommand {
        switch self {
        case .left: return .pageLeft
        case .horizontalCenter: return .pageHCenter
        case .right: return .pageRight
        case .top: return .pageTop
        case .verticalCenter: return .pageVCenter
        case .bottom: return .pageBottom
        }
    }
}

private enum SwatchPaletteKind: String, Equatable, Hashable {
    case ink
    case highlighter
    case tape
    case pointer
}

private struct SwatchEditTarget: Equatable, Hashable {
    let kind: SwatchPaletteKind
    let index: Int
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
