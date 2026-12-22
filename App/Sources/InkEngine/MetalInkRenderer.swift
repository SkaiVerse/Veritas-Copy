import Foundation
import Metal
import MetalKit
import simd
import DocumentModel
import InkEngineMath

public struct CanvasViewportTransform: Equatable {
    public var offset: CGPoint = .zero   // Top-left content point in view coordinates
    public var zoom: CGFloat = 1.0       // 0.10 ... 10.0 (10% ... 1000%)

    public init(offset: CGPoint = .zero, zoom: CGFloat = 1.0) {
        self.offset = offset
        self.zoom = zoom
    }

    public func viewToCanvas(_ pt: CGPoint) -> Vec2 {
        Vec2(Double((pt.x - offset.x) / zoom), Double((pt.y - offset.y) / zoom))
    }

    public func canvasToView(_ pt: Vec2) -> CGPoint {
        CGPoint(x: CGFloat(pt.x) * zoom + offset.x, y: CGFloat(pt.y) * zoom + offset.y)
    }

    public func visibleCanvasRect(viewSize: CGSize) -> RectD {
        let tl = viewToCanvas(.zero)
        let br = viewToCanvas(CGPoint(x: viewSize.width, y: viewSize.height))
        return RectD(x: tl.x, y: tl.y, width: max(1, br.x - tl.x), height: max(1, br.y - tl.y))
    }
}

private struct StrokeUniformsGPU {
    var viewProjMatrix: simd_float4x4
    var color: simd_float4
    var zoomScale: Float
    var toolKind: Float
    var timePhase: Float
    var grainStrength: Float
    var dashMode: Float
    var dashWidth: Float
    var screenScale: Float
    var pad1: Float
}

private struct CachedRibbonMesh {
    let buffer: MTLBuffer
    let vertexCount: Int
    let zoomBucket: Int
    let geometryHash: Int
    let byteSize: Int
    var lastUsedFrame: UInt64
}

/// Offscreen highlighter compositing key: strokes of the *same* alpha bucket and RGB can share a single
/// MAX-blended pass (no muddy double-darkening), while different colors composite in separate premultiplied
/// passes so yellow + cyan overlap naturally instead of channel-wise maxing to pure white.
private struct HighlighterBucketKey: Hashable, Comparable {
    let alphaBucket: Int
    let r8: Int
    let g8: Int
    let b8: Int

    init(color: ColorRGBA, alphaBucket: Int) {
        self.alphaBucket = alphaBucket
        self.r8 = max(0, min(255, Int((color.r * 255.0).rounded())))
        self.g8 = max(0, min(255, Int((color.g * 255.0).rounded())))
        self.b8 = max(0, min(255, Int((color.b * 255.0).rounded())))
    }

    static func < (lhs: HighlighterBucketKey, rhs: HighlighterBucketKey) -> Bool {
        if lhs.alphaBucket != rhs.alphaBucket { return lhs.alphaBucket < rhs.alphaBucket }
        if lhs.r8 != rhs.r8 { return lhs.r8 < rhs.r8 }
        if lhs.g8 != rhs.g8 { return lhs.g8 < rhs.g8 }
        return lhs.b8 < rhs.b8
    }
}

/// Custom 120Hz ProMotion Metal vector renderer with behind-ink highlight compositing and transient predicted overlay.
public final class MetalInkRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let inkPipeline: MTLRenderPipelineState
    private let highlighterOffscreenPipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState

    private struct CachedActiveRibbon {
        let signature: Int
        let vertices: [InkVertexData]
        let arcLength: Double
    }

    private var highlighterTexture: MTLTexture?
    private var pencilTexture: MTLTexture?
    private var unusedHighlighterFrames: Int = 0
    private var unusedPencilFrames: Int = 0
    private var cachedActiveCommittedRibbon: CachedActiveRibbon?
    private var meshCache: [UUID: CachedRibbonMesh] = [:]
    private var totalMeshCacheBytes: Int = 0
    private var frameCounter: UInt64 = 0
    private var currentScreenScale: Float = 2.0

    // Triple-buffered transient vertex ring for the live/predicted stroke overlay. Each GPU
    // frame uploads into its own slot (`frame % slotCount`) and reserves a fresh sub-range
    // per upload, so CPU writes for frame N can never clobber memory that the still-in-flight
    // GPU work for frames N-1 / N-2 is reading.
    private let transientRingSlotCount = 3
    private var transientVertexBuffers: [MTLBuffer?] = [nil, nil, nil]
    private var transientVertexCapacities: [Int] = [0, 0, 0]
    private var transientVertexOffsets: [Int] = [0, 0, 0]

    // Mesh-cache budget. Soft targets keep steady-state GPU memory small; the hard ceilings
    // are enforced *during* insertion so one heavy frame (thousands of strokes visible) can
    // never balloon the cache before the post-frame pass runs.
    private let meshCacheSoftMaxCount = 6000
    private let meshCacheSoftMaxBytes = 48 * 1024 * 1024
    private let meshCacheHardMaxCount = 8000
    private let meshCacheHardMaxBytes = 64 * 1024 * 1024

    // Thread-safe snapshot updated from main thread
    public var viewport = CanvasViewportTransform()
    public var isDarkPaper = false
    public var isNativeDarkPaper = false
    public var contentMatchesTheme = true
    public var isHighlighterBehindText = true
    public var clearBackgroundColor: ColorRGBA = .clear
    public var selectedStrokeIDs: Set<UUID> = []
    var selectedStrokeAffine: CGAffineTransform?
    public var selectedStrokeTranslation: Vec2 = .zero
    public var audioPlaybackHighlightTime: Double? = nil
    /// Pages backed by imported PDF vector assets. Ink drawn on those pages must keep its literal color
    /// (black ink on a white PDF page) instead of being dark-paper adapted into invisible near-white.
    /// Callers in `.whiteboard` layout leave this empty because `pageIndex` is always 0 there.
    public var pdfPageIndices: Set<Int> = []
    /// Page index of the in-progress stroke, used to apply the same PDF-page rule to the live/predicted overlay.
    public var activeStrokePageIndex: Int = 0

    public var committedStrokesProvider: ((RectD) -> [InkStroke])?
    public var activeStrokeSnapshot: (
        tool: InkToolKind,
        dash: InkDashPattern,
        color: ColorRGBA,
        baseWidth: Double,
        committed: [CubicInkSegment],
        predicted: [CubicInkSegment],
        colorMode: InkColorMode,
        authoredPaperDark: Bool
    )?
    public var searchHighlightRect: RectD?

    /// Priority 3: canvas-space region that must be redrawn because transient (predicted) ink was
    /// discarded. Accumulated by `noteDirtyCanvasRect(_:)` and cleared once a frame has drawn, so a
    /// cancellation can never leave ghost geometry from predicted touches on screen.
    private var pendingDirtyCanvasRect: RectD?

    /// Marks `rect` (canvas space) as dirty for the next frame.
    public func noteDirtyCanvasRect(_ rect: RectD) {
        if let existing = pendingDirtyCanvasRect {
            pendingDirtyCanvasRect = existing.union(rect)
        } else {
            pendingDirtyCanvasRect = rect
        }
    }

    public init?(mtkView: MTKView) {
        guard let dev = mtkView.device ?? MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            AppLogManager.shared.log(.error, category: "METAL", "Failed initializing Metal device or command queue.")
            return nil
        }

        let library: MTLLibrary
        if let defaultLib = dev.makeDefaultLibrary() {
            library = defaultLib
        } else {
            do {
                library = try dev.makeLibrary(source: Self.embeddedInkShaderSource, options: nil)
            } catch {
                AppLogManager.shared.log(.error, category: "METAL", "Failed compiling runtime Metal shader library: \(error.localizedDescription)")
                return nil
            }
        }

        guard let inkVert = library.makeFunction(name: "inkVertexShader"),
              let inkFrag = library.makeFunction(name: "inkFragmentShader"),
              let quadVert = library.makeFunction(name: "fullscreenQuadVertex"),
              let compFrag = library.makeFunction(name: "compositeLayerFragment") else {
            AppLogManager.shared.log(.error, category: "METAL", "Failed locating shader functions in MTLLibrary.")
            return nil
        }

        self.device = dev
        self.commandQueue = queue
        mtkView.colorPixelFormat = .bgra8Unorm
        AppLogManager.shared.log(.info, category: "METAL", "Metal renderer ready on GPU: \(dev.name)")

        // 1. Standard premultiplied alpha pipeline for crisp ink / pencil / predicted overlay
        let inkDesc = MTLRenderPipelineDescriptor()
        inkDesc.vertexFunction = inkVert
        inkDesc.fragmentFunction = inkFrag
        inkDesc.colorAttachments[0].pixelFormat = mtkView.colorPixelFormat
        inkDesc.colorAttachments[0].isBlendingEnabled = true
        inkDesc.colorAttachments[0].rgbBlendOperation = .add
        inkDesc.colorAttachments[0].alphaBlendOperation = .add
        inkDesc.colorAttachments[0].sourceRGBBlendFactor = .one
        inkDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        inkDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        inkDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

        // 2. Offscreen highlighter pipeline using MAX blend so overlapping passes never muddy
        let hiDesc = MTLRenderPipelineDescriptor()
        hiDesc.vertexFunction = inkVert
        hiDesc.fragmentFunction = inkFrag
        hiDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        hiDesc.colorAttachments[0].isBlendingEnabled = true
        hiDesc.colorAttachments[0].rgbBlendOperation = .max
        hiDesc.colorAttachments[0].alphaBlendOperation = .max
        hiDesc.colorAttachments[0].sourceRGBBlendFactor = .one
        hiDesc.colorAttachments[0].destinationRGBBlendFactor = .one
        hiDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        hiDesc.colorAttachments[0].destinationAlphaBlendFactor = .one

        // 3. Full-screen composite pipeline for flattening highlighter layer at uniform translucency
        let compDesc = MTLRenderPipelineDescriptor()
        compDesc.vertexFunction = quadVert
        compDesc.fragmentFunction = compFrag
        compDesc.colorAttachments[0].pixelFormat = mtkView.colorPixelFormat
        compDesc.colorAttachments[0].isBlendingEnabled = true
        compDesc.colorAttachments[0].rgbBlendOperation = .add
        compDesc.colorAttachments[0].alphaBlendOperation = .add
        compDesc.colorAttachments[0].sourceRGBBlendFactor = .one
        compDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        compDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        compDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

        do {
            self.inkPipeline = try dev.makeRenderPipelineState(descriptor: inkDesc)
            self.highlighterOffscreenPipeline = try dev.makeRenderPipelineState(descriptor: hiDesc)
            self.compositePipeline = try dev.makeRenderPipelineState(descriptor: compDesc)
        } catch {
            AppLogManager.shared.log(.error, category: "METAL", "Failed compiling Metal render pipelines: \(error.localizedDescription)")
            return nil
        }

        super.init()
        mtkView.device = dev
        mtkView.delegate = self
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.isOpaque = false
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        mtkView.preferredFramesPerSecond = 120
    }

    public func invalidateCache(for strokeID: UUID? = nil) {
        if let strokeID {
            if let removed = meshCache.removeValue(forKey: strokeID) {
                totalMeshCacheBytes -= removed.byteSize
            }
        } else {
            meshCache.removeAll()
            totalMeshCacheBytes = 0
        }
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        highlighterTexture = nil
        pencilTexture = nil
        unusedHighlighterFrames = 0
        unusedPencilFrames = 0
        cachedActiveCommittedRibbon = nil
    }

    public func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let _ = view.currentRenderPassDescriptor,
              let cmdBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let drawableSize = view.drawableSize
        guard drawableSize.width >= 2, drawableSize.height >= 2,
              view.bounds.width >= 2, view.bounds.height >= 2 else { return }
        frameCounter &+= 1
        transientVertexOffsets[Int(frameCounter % UInt64(transientRingSlotCount))] = 0
        // The dirty region (if any) has now been satisfied by this frame's full redraw.
        pendingDirtyCanvasRect = nil

        let viewSize = view.bounds.size
        let resolvedScale = Float(max(Double(view.contentScaleFactor), Double(drawableSize.width) / max(Double(viewSize.width), 1.0), 1.0))
        if abs(resolvedScale - currentScreenScale) > 0.05 {
            meshCache.removeAll()
            totalMeshCacheBytes = 0
        }
        currentScreenScale = resolvedScale
        let visibleRect = viewport.visibleCanvasRect(viewSize: viewSize)
        var queryRect = visibleRect
        if !selectedStrokeIDs.isEmpty && (abs(selectedStrokeTranslation.x) > 0.5 || abs(selectedStrokeTranslation.y) > 0.5) {
            let shifted = RectD(
                x: visibleRect.x - selectedStrokeTranslation.x,
                y: visibleRect.y - selectedStrokeTranslation.y,
                width: visibleRect.width,
                height: visibleRect.height
            )
            queryRect = visibleRect.union(shifted)
        }
        if let matrix = selectedStrokeAffine {
            let source = CGRect(x: visibleRect.x, y: visibleRect.y, width: visibleRect.width,
                                height: visibleRect.height).applying(matrix.inverted())
            queryRect = queryRect.union(RectD(x: source.minX, y: source.minY, width: source.width, height: source.height))
        }
        let visibleStrokes = committedStrokesProvider?(queryRect) ?? []
        if frameCounter % 240 == 0,
           meshCache.count > 2000 || totalMeshCacheBytes > 24 * 1024 * 1024 {
            AppLogManager.shared.log(
                .warning,
                category: "METAL",
                "Heavy ink frame: meshCache=\(meshCache.count) entries (\(totalMeshCacheBytes / (1024 * 1024)) MB), visibleStrokes=\(visibleStrokes.count)"
            )
        }
        let proj = makeProjectionMatrix(viewSize: viewSize)
        var projSelected = makeProjectionMatrix(viewSize: viewSize, canvasTranslation: selectedStrokeTranslation)
        if let m = selectedStrokeAffine {
            let edit = simd_float4x4(columns: (
                simd_float4(Float(m.a), Float(m.b), 0, 0),
                simd_float4(Float(m.c), Float(m.d), 0, 0),
                simd_float4(0, 0, 1, 0),
                simd_float4(Float(m.tx), Float(m.ty), 0, 1)
            ))
            projSelected = proj * edit
        }

        let hasCommittedHighlighter = visibleStrokes.contains { $0.tool == .highlighter }
        let highlighterStrokes = hasCommittedHighlighter ? visibleStrokes.filter { $0.tool == .highlighter } : []
        let foregroundStrokes = hasCommittedHighlighter ? visibleStrokes.filter { $0.tool != .highlighter } : visibleStrokes

        if activeStrokeSnapshot == nil {
            cachedActiveCommittedRibbon = nil
        }

        let activeIsHighlight = (activeStrokeSnapshot?.tool == .highlighter)
        let hasHighlighterWork = !highlighterStrokes.isEmpty || activeIsHighlight
        let hasPencilWork = foregroundStrokes.contains { $0.tool == .pencil } || activeStrokeSnapshot?.tool == .pencil

        if hasHighlighterWork {
            ensureHighlighterTexture(size: drawableSize)
            unusedHighlighterFrames = 0
        } else if highlighterTexture != nil {
            unusedHighlighterFrames += 1
            if unusedHighlighterFrames >= 120 {
                highlighterTexture = nil
                unusedHighlighterFrames = 0
            }
        }

        if hasPencilWork {
            ensurePencilTexture(size: drawableSize)
            unusedPencilFrames = 0
            if let penTex = pencilTexture {
                drawWithPencilScratch(
                    cmdBuffer: cmdBuffer,
                    drawableTexture: drawable.texture,
                    pencilTexture: penTex,
                    proj: proj,
                    projSelected: projSelected,
                    highlighterStrokes: highlighterStrokes,
                    foregroundStrokes: foregroundStrokes
                )
                evictMeshCacheIfNeeded()
                cmdBuffer.present(drawable)
                cmdBuffer.commit()
                return
            }
        } else if pencilTexture != nil {
            unusedPencilFrames += 1
            if unusedPencilFrames >= 120 {
                pencilTexture = nil
                unusedPencilFrames = 0
            }
        }

        // Fast Single-Pass Path (plus per-opacity-bucket offscreen highlighter compositing)
        var hasClearedDrawable = false
        if isHighlighterBehindText, hasHighlighterWork, let hiTex = highlighterTexture {
            renderHighlighterBuckets(
                cmdBuffer: cmdBuffer,
                drawableTexture: drawable.texture,
                hasClearedDrawable: &hasClearedDrawable,
                hiTex: hiTex,
                highlighterStrokes: highlighterStrokes,
                activeHighlight: activeIsHighlight ? activeStrokeSnapshot : nil,
                proj: proj,
                projSelected: projSelected
            )
        }

        let mainPass = MTLRenderPassDescriptor()
        mainPass.colorAttachments[0].texture = drawable.texture
        mainPass.colorAttachments[0].loadAction = hasClearedDrawable ? .load : .clear
        mainPass.colorAttachments[0].storeAction = .store
        mainPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        hasClearedDrawable = true

        guard let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: mainPass) else { return }

        encoder.setRenderPipelineState(inkPipeline)
        for stroke in foregroundStrokes {
            let mat = selectedStrokeIDs.contains(stroke.id) ? projSelected : proj
            let mult = playbackAlphaMultiplier(for: stroke)
            encodeCommittedStroke(stroke, encoder: encoder, proj: mat, alphaOverride: nil, alphaMultiplier: mult)
        }

        if let active = activeStrokeSnapshot, active.tool != .highlighter {
            encodeActiveStroke(active, encoder: encoder, proj: proj, alphaOverride: nil)
        }

        encoder.endEncoding()

        if !isHighlighterBehindText, hasHighlighterWork, let hiTex = highlighterTexture {
            renderHighlighterBuckets(
                cmdBuffer: cmdBuffer,
                drawableTexture: drawable.texture,
                hasClearedDrawable: &hasClearedDrawable,
                hiTex: hiTex,
                highlighterStrokes: highlighterStrokes,
                activeHighlight: activeIsHighlight ? activeStrokeSnapshot : nil,
                proj: proj,
                projSelected: projSelected
            )
        }

        evictMeshCacheIfNeeded()
        cmdBuffer.present(drawable)
        cmdBuffer.commit()
    }

    /// Keeps the GPU ribbon mesh cache inside the soft byte/count budget using LRU-by-frame
    /// eviction so huge notes never balloon GPU memory. Entries touched in the current frame
    /// are never evicted here; the hard ceiling is enforced during insertion instead.
    private func evictMeshCacheIfNeeded() {
        guard meshCache.count > meshCacheSoftMaxCount || totalMeshCacheBytes > meshCacheSoftMaxBytes else { return }
        let targetCount = max(64, Int(Double(meshCacheSoftMaxCount) * 0.8))
        let targetBytes = Int(Double(meshCacheSoftMaxBytes) * 0.8)

        let candidates = meshCache
            .filter { $0.value.lastUsedFrame != frameCounter }
            .sorted { $0.value.lastUsedFrame < $1.value.lastUsedFrame }
        for (id, mesh) in candidates {
            if meshCache.count <= targetCount && totalMeshCacheBytes <= targetBytes { break }
            meshCache.removeValue(forKey: id)
            totalMeshCacheBytes -= mesh.byteSize
        }
    }

    /// Enforces the *hard* mesh-cache ceiling before a newly tessellated mesh enters the cache.
    /// Unlike the post-frame soft pass this may also evict entries touched earlier in the current
    /// frame (never the stroke being encoded) — safe because Metal retains buffers referenced by
    /// the in-flight command buffer. Eviction drains to a low watermark in one batch so the next
    /// few thousand insertions don't trigger another scan.
    private func enforceMeshCacheInsertionBudget(keepingStrokeID: UUID, incomingByteSize: Int) {
        let projectedBytes = totalMeshCacheBytes + incomingByteSize
        let projectedCount = meshCache.count + 1
        guard projectedBytes > meshCacheHardMaxBytes || projectedCount > meshCacheHardMaxCount else { return }

        let lowWaterBytes = Int(Double(meshCacheSoftMaxBytes) * 0.70)
        let lowWaterCount = max(64, Int(Double(meshCacheSoftMaxCount) * 0.70))

        var candidates: [(id: UUID, lastUsedFrame: UInt64, byteSize: Int)] = []
        candidates.reserveCapacity(meshCache.count)
        for (id, mesh) in meshCache where id != keepingStrokeID {
            candidates.append((id, mesh.lastUsedFrame, mesh.byteSize))
        }
        // Prefer evicting entries not used this frame, then the oldest of those that were.
        candidates.sort { a, b in
            let aCurrent = a.lastUsedFrame == frameCounter ? 1 : 0
            let bCurrent = b.lastUsedFrame == frameCounter ? 1 : 0
            if aCurrent != bCurrent { return aCurrent < bCurrent }
            return a.lastUsedFrame < b.lastUsedFrame
        }
        for c in candidates {
            if totalMeshCacheBytes <= lowWaterBytes && meshCache.count <= lowWaterCount { break }
            if let removed = meshCache.removeValue(forKey: c.id) {
                totalMeshCacheBytes -= removed.byteSize
            }
        }
    }

    /// Uploads transient (active/predicted) vertices into the current frame's ring slot,
    /// growing/replacing the slot buffer when necessary. Returns a buffer + byte offset so the
    /// encoder can reference a stable sub-range without per-upload `MTLBuffer` allocations.
    private func uploadTransientVertices(_ verts: [InkVertexData]) -> (buffer: MTLBuffer, offset: Int)? {
        let stride = MemoryLayout<InkVertexData>.stride
        let byteSize = verts.count * stride
        guard byteSize > 0, !verts.isEmpty else { return nil }
        let slot = Int(frameCounter % UInt64(transientRingSlotCount))
        let required = transientVertexOffsets[slot] + byteSize
        if transientVertexBuffers[slot] == nil || transientVertexCapacities[slot] < required {
            let capacity = max(required, max(transientVertexCapacities[slot] * 2, 64 * 1024))
            guard let buf = device.makeBuffer(length: capacity, options: .storageModeShared) else { return nil }
            transientVertexBuffers[slot] = buf
            transientVertexCapacities[slot] = capacity
            transientVertexOffsets[slot] = 0
        }
        guard let buffer = transientVertexBuffers[slot] else { return nil }
        let offset = transientVertexOffsets[slot]
        verts.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                buffer.contents().advanced(by: offset).copyMemory(from: base, byteCount: byteSize)
            }
        }
        transientVertexOffsets[slot] = offset + byteSize
        return (buffer, offset)
    }

    private func highlighterAlphaBucket(for alpha: Double) -> Int {
        max(2, min(50, Int((max(0.05, min(1.0, alpha)) * 50.0).rounded())))
    }

    private func renderHighlighterBuckets(
        cmdBuffer: MTLCommandBuffer,
        drawableTexture: MTLTexture,
        hasClearedDrawable: inout Bool,
        hiTex: MTLTexture,
        highlighterStrokes: [InkStroke],
        activeHighlight: (tool: InkToolKind, dash: InkDashPattern, color: ColorRGBA, baseWidth: Double, committed: [CubicInkSegment], predicted: [CubicInkSegment], colorMode: InkColorMode, authoredPaperDark: Bool)?,
        proj: simd_float4x4,
        projSelected: simd_float4x4
    ) {
        var committedByKey: [HighlighterBucketKey: [InkStroke]] = [:]
        for st in highlighterStrokes {
            let key = HighlighterBucketKey(
                color: st.color,
                alphaBucket: highlighterAlphaBucket(for: st.color.a)
            )
            committedByKey[key, default: []].append(st)
        }
        let activeKey: HighlighterBucketKey? = activeHighlight.map {
            HighlighterBucketKey(color: $0.color, alphaBucket: highlighterAlphaBucket(for: $0.color.a))
        }
        var allKeys = Set(committedByKey.keys)
        if let activeKey { allKeys.insert(activeKey) }

        // Stable key ordering: identical colors keep MAX-blend cleanliness while different colors
        // composite sequentially, and the order never flips while panning the culled stroke set.
        for key in allKeys.sorted() {
            let strokes = committedByKey[key] ?? []
            let includesActive = (activeKey == key)
            guard !strokes.isEmpty || includesActive else { continue }

            let hiPass = MTLRenderPassDescriptor()
            hiPass.colorAttachments[0].texture = hiTex
            hiPass.colorAttachments[0].loadAction = .clear
            hiPass.colorAttachments[0].storeAction = .store
            hiPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let hiEncoder = cmdBuffer.makeRenderCommandEncoder(descriptor: hiPass) {
                hiEncoder.setRenderPipelineState(highlighterOffscreenPipeline)
                for stroke in strokes {
                    let mat = selectedStrokeIDs.contains(stroke.id) ? projSelected : proj
                    let mult = playbackAlphaMultiplier(for: stroke)
                    encodeCommittedStroke(stroke, encoder: hiEncoder, proj: mat, alphaOverride: 1.0, alphaMultiplier: mult)
                }
                if includesActive, let active = activeHighlight {
                    encodeActiveStroke(active, encoder: hiEncoder, proj: proj, alphaOverride: 1.0)
                }
                hiEncoder.endEncoding()
            }

            let compPass = MTLRenderPassDescriptor()
            compPass.colorAttachments[0].texture = drawableTexture
            compPass.colorAttachments[0].loadAction = hasClearedDrawable ? .load : .clear
            compPass.colorAttachments[0].storeAction = .store
            compPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            hasClearedDrawable = true
            if let compEnc = cmdBuffer.makeRenderCommandEncoder(descriptor: compPass) {
                compositeHighlighterTexture(hiTex, encoder: compEnc, opacity: Float(key.alphaBucket) / 50.0)
                compEnc.endEncoding()
            }
        }
    }

    /// Renders `.pencil` strokes via offscreen MAX-blend batches so sharp zig-zag reversals inside one stroke
    /// never double-darken corners, while preserving exact stroke layer ordering and cross-stroke graphite shading buildup.
    private func drawWithPencilScratch(
        cmdBuffer: MTLCommandBuffer,
        drawableTexture: MTLTexture,
        pencilTexture: MTLTexture,
        proj: simd_float4x4,
        projSelected: simd_float4x4,
        highlighterStrokes: [InkStroke],
        foregroundStrokes: [InkStroke]
    ) {
        var hasInitializedDrawable = false
        var mainEncoder: MTLRenderCommandEncoder?
        let activeIsHighlight = (activeStrokeSnapshot?.tool == .highlighter)
        let hasHighlighterWork = !highlighterStrokes.isEmpty || activeIsHighlight

        func ensureMainEncoder() -> MTLRenderCommandEncoder? {
            if let existing = mainEncoder { return existing }
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = drawableTexture
            rp.colorAttachments[0].loadAction = hasInitializedDrawable ? .load : .clear
            rp.colorAttachments[0].storeAction = .store
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            hasInitializedDrawable = true
            let enc = cmdBuffer.makeRenderCommandEncoder(descriptor: rp)
            mainEncoder = enc
            return enc
        }

        func closeMainEncoder() {
            mainEncoder?.endEncoding()
            mainEncoder = nil
        }

        func flushPencilBatch(_ batch: [InkStroke]) {
            guard !batch.isEmpty else { return }
            closeMainEncoder()
            let pPass = MTLRenderPassDescriptor()
            pPass.colorAttachments[0].texture = pencilTexture
            pPass.colorAttachments[0].loadAction = .clear
            pPass.colorAttachments[0].storeAction = .store
            pPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let penEnc = cmdBuffer.makeRenderCommandEncoder(descriptor: pPass) {
                penEnc.setRenderPipelineState(highlighterOffscreenPipeline)
                for stroke in batch {
                    let mat = selectedStrokeIDs.contains(stroke.id) ? projSelected : proj
                    let mult = playbackAlphaMultiplier(for: stroke)
                    encodeCommittedStroke(stroke, encoder: penEnc, proj: mat, alphaOverride: nil, alphaMultiplier: mult)
                }
                penEnc.endEncoding()
            }
            if let enc = ensureMainEncoder() {
                compositeHighlighterTexture(pencilTexture, encoder: enc, opacity: 1.0)
                enc.setRenderPipelineState(inkPipeline)
            }
        }

        if isHighlighterBehindText, hasHighlighterWork, let hiTex = highlighterTexture {
            renderHighlighterBuckets(
                cmdBuffer: cmdBuffer,
                drawableTexture: drawableTexture,
                hasClearedDrawable: &hasInitializedDrawable,
                hiTex: hiTex,
                highlighterStrokes: highlighterStrokes,
                activeHighlight: activeIsHighlight ? activeStrokeSnapshot : nil,
                proj: proj,
                projSelected: projSelected
            )
        }

        if let enc = ensureMainEncoder() {
            enc.setRenderPipelineState(inkPipeline)
        }

        var pencilBatch: [InkStroke] = []
        var pencilRects: [RectD] = []
        var flushCount = 0

        for stroke in foregroundStrokes {
            if stroke.tool == .pencil {
                let pad = stroke.baseWidth * 4.5 + 8.0
                let shift = selectedStrokeIDs.contains(stroke.id) ? selectedStrokeTranslation : .zero
                var sRect = RectD(
                    x: stroke.bounds.x + shift.x - pad,
                    y: stroke.bounds.y + shift.y - pad,
                    width: stroke.bounds.width + pad * 2.0,
                    height: stroke.bounds.height + pad * 2.0
                )
                if let matrix = selectedStrokeAffine, selectedStrokeIDs.contains(stroke.id) {
                    let box = CGRect(x: sRect.x, y: sRect.y, width: sRect.width, height: sRect.height).applying(matrix)
                    sRect = RectD(x: box.minX, y: box.minY, width: box.width, height: box.height)
                }
                if pencilRects.contains(where: { $0.intersects(sRect) }) && flushCount < 48 {
                    flushPencilBatch(pencilBatch)
                    pencilBatch.removeAll(keepingCapacity: true)
                    pencilRects.removeAll(keepingCapacity: true)
                    flushCount += 1
                }
                pencilBatch.append(stroke)
                pencilRects.append(sRect)
            } else {
                if !pencilBatch.isEmpty {
                    flushPencilBatch(pencilBatch)
                    pencilBatch.removeAll(keepingCapacity: true)
                    pencilRects.removeAll(keepingCapacity: true)
                }
                if let enc = ensureMainEncoder() {
                    let mat = selectedStrokeIDs.contains(stroke.id) ? projSelected : proj
                    let mult = playbackAlphaMultiplier(for: stroke)
                    encodeCommittedStroke(stroke, encoder: enc, proj: mat, alphaOverride: nil, alphaMultiplier: mult)
                }
            }
        }
        if !pencilBatch.isEmpty {
            flushPencilBatch(pencilBatch)
        }

        if let active = activeStrokeSnapshot, active.tool != .highlighter {
            if active.tool == .pencil {
                if !active.committed.isEmpty || !active.predicted.isEmpty {
                    closeMainEncoder()
                    let aPass = MTLRenderPassDescriptor()
                    aPass.colorAttachments[0].texture = pencilTexture
                    aPass.colorAttachments[0].loadAction = .clear
                    aPass.colorAttachments[0].storeAction = .store
                    aPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                    if let penEnc = cmdBuffer.makeRenderCommandEncoder(descriptor: aPass) {
                        penEnc.setRenderPipelineState(highlighterOffscreenPipeline)
                        encodeActiveStroke(active, encoder: penEnc, proj: proj, alphaOverride: nil)
                        penEnc.endEncoding()
                    }
                    if let enc = ensureMainEncoder() {
                        compositeHighlighterTexture(pencilTexture, encoder: enc, opacity: 1.0)
                        enc.setRenderPipelineState(inkPipeline)
                    }
                }
            } else if let enc = ensureMainEncoder() {
                encodeActiveStroke(active, encoder: enc, proj: proj, alphaOverride: nil)
            }
        }

        closeMainEncoder()

        if !isHighlighterBehindText, hasHighlighterWork, let hiTex = highlighterTexture {
            renderHighlighterBuckets(
                cmdBuffer: cmdBuffer,
                drawableTexture: drawableTexture,
                hasClearedDrawable: &hasInitializedDrawable,
                hiTex: hiTex,
                highlighterStrokes: highlighterStrokes,
                activeHighlight: activeIsHighlight ? activeStrokeSnapshot : nil,
                proj: proj,
                projSelected: projSelected
            )
        }
    }

    private func compositeHighlighterTexture(_ texture: MTLTexture, encoder: MTLRenderCommandEncoder, opacity: Float) {
        encoder.setRenderPipelineState(compositePipeline)
        encoder.setFragmentTexture(texture, index: 0)
        var op = opacity
        encoder.setFragmentBytes(&op, length: MemoryLayout<Float>.size, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func playbackAlphaMultiplier(for stroke: InkStroke) -> Float {
        guard let playTime = audioPlaybackHighlightTime,
              let strokeTime = stroke.audioOffsetSeconds else {
            return 1.0
        }
        return strokeTime <= playTime + 0.15 ? 1.0 : 0.24
    }

    private func geometrySignature(for stroke: InkStroke) -> Int {
        var hasher = Hasher()
        hasher.combine(stroke.segments.count)
        hasher.combine(Int((stroke.bounds.minX * 16.0).rounded()))
        hasher.combine(Int((stroke.bounds.minY * 16.0).rounded()))
        hasher.combine(Int((stroke.bounds.maxX * 16.0).rounded()))
        hasher.combine(Int((stroke.bounds.maxY * 16.0).rounded()))
        hasher.combine(stroke.dashPattern.rawValue)
        hasher.combine(Int((stroke.baseWidth * 16.0).rounded()))
        if let first = stroke.segments.first {
            hasher.combine(Int((first.p0.x * 16.0).rounded()))
            hasher.combine(Int((first.p0.y * 16.0).rounded()))
        }
        // Interior + tail endpoints: bounds alone stay identical across symmetric interior edits and
        // rotations, which used to leave stale cached meshes on screen.
        if !stroke.segments.isEmpty {
            let mid = stroke.segments[stroke.segments.count / 2]
            hasher.combine(Int((mid.p0.x * 16.0).rounded()))
            hasher.combine(Int((mid.p0.y * 16.0).rounded()))
            hasher.combine(Int((mid.p1.x * 16.0).rounded()))
            hasher.combine(Int((mid.p1.y * 16.0).rounded()))
        }
        if let last = stroke.segments.last {
            hasher.combine(Int((last.p1.x * 16.0).rounded()))
            hasher.combine(Int((last.p1.y * 16.0).rounded()))
        }
        return hasher.finalize()
    }

    private func encodeCommittedStroke(
        _ stroke: InkStroke,
        encoder: MTLRenderCommandEncoder,
        proj: simd_float4x4,
        alphaOverride: Float?,
        alphaMultiplier: Float = 1.0
    ) {
        let bucket = zoomBucket(for: viewport.zoom)
        let sig = geometrySignature(for: stroke)
        let mesh: CachedRibbonMesh
        if let cached = meshCache[stroke.id], cached.zoomBucket == bucket, cached.geometryHash == sig {
            // Direct in-place LRU touch (no struct copy round-trip): marks the mesh as used this frame
            // so eviction can never drop a stroke that is being drawn right now.
            meshCache[stroke.id]?.lastUsedFrame = frameCounter
            mesh = cached
        } else {
            let verts = autoreleasepool {
                StrokeTessellator.tessellateRibbon(
                    segments: stroke.segments,
                    zoomScale: Double(viewport.zoom),
                    screenScale: Double(currentScreenScale),
                    dashPattern: stroke.dashPattern,
                    baseWidth: stroke.baseWidth
                )
            }
            guard verts.count >= 3 else { return }
            let byteSize = verts.count * MemoryLayout<InkVertexData>.stride
            // Bound the cache *before* allocating the new buffer so eviction can free GPU memory
            // first; this prevents one heavy frame from ballooning past the hard ceiling.
            enforceMeshCacheInsertionBudget(keepingStrokeID: stroke.id, incomingByteSize: byteSize)
            guard let buf = device.makeBuffer(bytes: verts, length: byteSize, options: .storageModeShared) else { return }
            // Never let byte accounting drift when a stale entry is replaced (zoom bucket / geometry change).
            if let replaced = meshCache[stroke.id] {
                totalMeshCacheBytes -= replaced.byteSize
            }
            mesh = CachedRibbonMesh(
                buffer: buf,
                vertexCount: verts.count,
                zoomBucket: bucket,
                geometryHash: sig,
                byteSize: byteSize,
                lastUsedFrame: frameCounter
            )
            meshCache[stroke.id] = mesh
            totalMeshCacheBytes += byteSize
        }

        var uniforms = makeUniforms(
            tool: stroke.tool,
            dash: stroke.dashPattern,
            baseWidth: stroke.baseWidth,
            color: stroke.color,
            proj: proj,
            alphaOverride: alphaOverride,
            alphaMultiplier: alphaMultiplier,
            isPDFPage: pdfPageIndices.contains(stroke.pageIndex),
            colorMode: stroke.colorMode,
            authoredPaperDark: stroke.authoredPaperDark
        )
        encoder.setVertexBuffer(mesh.buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<StrokeUniformsGPU>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StrokeUniformsGPU>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: mesh.vertexCount)
    }

    private func activeCommittedSignature(
        segments: [CubicInkSegment],
        bucket: Int,
        dash: InkDashPattern,
        baseWidth: Double,
        includeEndCap: Bool
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(segments.count)
        hasher.combine(bucket)
        hasher.combine(Int((currentScreenScale * 4.0).rounded()))
        hasher.combine(dash.rawValue)
        hasher.combine(Int((baseWidth * 16.0).rounded()))
        hasher.combine(includeEndCap)
        if let first = segments.first {
            hasher.combine(Int((first.p0.x * 16.0).rounded()))
            hasher.combine(Int((first.p0.y * 16.0).rounded()))
            hasher.combine(Int((first.width0 * 16.0).rounded()))
        }
        if !segments.isEmpty {
            let mid = segments[segments.count / 2]
            hasher.combine(Int((mid.p0.x * 16.0).rounded()))
            hasher.combine(Int((mid.p1.x * 16.0).rounded()))
            hasher.combine(Int((mid.width1 * 16.0).rounded()))
        }
        if segments.count >= 2 {
            let prev = segments[segments.count - 2]
            hasher.combine(Int((prev.p0.x * 16.0).rounded()))
            hasher.combine(Int((prev.p1.y * 16.0).rounded()))
            hasher.combine(Int((prev.width1 * 16.0).rounded()))
        }
        if let last = segments.last {
            hasher.combine(Int((last.p0.x * 16.0).rounded()))
            hasher.combine(Int((last.p0.y * 16.0).rounded()))
            hasher.combine(Int((last.p1.x * 16.0).rounded()))
            hasher.combine(Int((last.p1.y * 16.0).rounded()))
            hasher.combine(Int((last.width0 * 16.0).rounded()))
            hasher.combine(Int((last.width1 * 16.0).rounded()))
        }
        return hasher.finalize()
    }

    private func encodeActiveStroke(
        _ active: (
            tool: InkToolKind,
            dash: InkDashPattern,
            color: ColorRGBA,
            baseWidth: Double,
            committed: [CubicInkSegment],
            predicted: [CubicInkSegment],
            colorMode: InkColorMode,
            authoredPaperDark: Bool
        ),
        encoder: MTLRenderCommandEncoder,
        proj: simd_float4x4,
        alphaOverride: Float?
    ) {
        let hasPred = !active.predicted.isEmpty
        let isPDFPage = pdfPageIndices.contains(activeStrokePageIndex)
        let bucket = zoomBucket(for: viewport.zoom)
        var predictedArc: Double = 0.0

        if !active.committed.isEmpty {
            let sig = activeCommittedSignature(
                segments: active.committed,
                bucket: bucket,
                dash: active.dash,
                baseWidth: active.baseWidth,
                includeEndCap: !hasPred
            )
            let verts: [InkVertexData]
            if let cached = cachedActiveCommittedRibbon, cached.signature == sig {
                verts = cached.vertices
                predictedArc = cached.arcLength
            } else {
                let computed = autoreleasepool {
                    StrokeTessellator.tessellateRibbon(
                        segments: active.committed,
                        zoomScale: Double(viewport.zoom),
                        screenScale: Double(currentScreenScale),
                        dashPattern: active.dash,
                        baseWidth: active.baseWidth,
                        includeStartCap: true,
                        includeEndCap: !hasPred,
                        initialArcLength: 0.0
                    )
                }
                let arc = (active.dash != .solid)
                    ? StrokeTessellator.approximateArcLength(of: active.committed)
                    : 0.0
                cachedActiveCommittedRibbon = CachedActiveRibbon(signature: sig, vertices: computed, arcLength: arc)
                verts = computed
                predictedArc = arc
            }
            if verts.count >= 3, let upload = uploadTransientVertices(verts) {
                var uniforms = makeUniforms(
                    tool: active.tool,
                    dash: active.dash,
                    baseWidth: active.baseWidth,
                    color: active.color,
                    proj: proj,
                    alphaOverride: alphaOverride,
                    alphaMultiplier: 1.0,
                    isPDFPage: isPDFPage,
                    colorMode: active.colorMode,
                    authoredPaperDark: active.authoredPaperDark
                )
                encoder.setVertexBuffer(upload.buffer, offset: upload.offset, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<StrokeUniformsGPU>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StrokeUniformsGPU>.stride, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: verts.count)
            }
        }
        if hasPred {
            // Predicted suffix must continue the committed dash/dot phase or the overlay flickers every frame.
            if active.dash != .solid && predictedArc == 0.0 && !active.committed.isEmpty {
                predictedArc = StrokeTessellator.approximateArcLength(of: active.committed)
            }
            encodeSegmentGroup(
                segments: active.predicted,
                tool: active.tool,
                dash: active.dash,
                color: active.color,
                baseWidth: active.baseWidth,
                encoder: encoder,
                proj: proj,
                alphaOverride: alphaOverride,
                includeStartCap: false,
                includeEndCap: true,
                alphaMultiplier: 0.45,
                isPDFPage: isPDFPage,
                colorMode: active.colorMode,
                authoredPaperDark: active.authoredPaperDark,
                initialArcLength: predictedArc
            )
        }
    }

    private func encodeSegmentGroup(
        segments: [CubicInkSegment],
        tool: InkToolKind,
        dash: InkDashPattern,
        color: ColorRGBA,
        baseWidth: Double,
        encoder: MTLRenderCommandEncoder,
        proj: simd_float4x4,
        alphaOverride: Float?,
        includeStartCap: Bool = true,
        includeEndCap: Bool = true,
        alphaMultiplier: Float = 1.0,
        isPDFPage: Bool = false,
        colorMode: InkColorMode? = nil,
        authoredPaperDark: Bool? = nil,
        initialArcLength: Double = 0.0
    ) {
        let verts = autoreleasepool {
            StrokeTessellator.tessellateRibbon(
                segments: segments,
                zoomScale: Double(viewport.zoom),
                screenScale: Double(currentScreenScale),
                dashPattern: dash,
                baseWidth: baseWidth,
                includeStartCap: includeStartCap,
                includeEndCap: includeEndCap,
                initialArcLength: initialArcLength
            )
        }
        guard verts.count >= 3 else { return }
        guard let upload = uploadTransientVertices(verts) else { return }

        var uniforms = makeUniforms(
            tool: tool,
            dash: dash,
            baseWidth: baseWidth,
            color: color,
            proj: proj,
            alphaOverride: alphaOverride,
            alphaMultiplier: alphaMultiplier,
            isPDFPage: isPDFPage,
            colorMode: colorMode,
            authoredPaperDark: authoredPaperDark
        )
        encoder.setVertexBuffer(upload.buffer, offset: upload.offset, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<StrokeUniformsGPU>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StrokeUniformsGPU>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: verts.count)
    }

    private func makeUniforms(
        tool: InkToolKind,
        dash: InkDashPattern,
        baseWidth: Double,
        color: ColorRGBA,
        proj: simd_float4x4,
        alphaOverride: Float?,
        alphaMultiplier: Float = 1.0,
        isPDFPage: Bool = false,
        colorMode: InkColorMode? = nil,
        authoredPaperDark: Bool? = nil
    ) -> StrokeUniformsGPU {
        // Mirrors `InkStroke.displayColor(...)`: a stroke drawn on the current paper polarity
        // renders literally; Black/White ink only mirrors when the paper polarity has changed
        // since it was authored. Legacy strokes (`nil`) keep the "mirror on dark paper" rule.
        let displayColor: ColorRGBA
        if contentMatchesTheme && tool != .highlighter && !isPDFPage && colorMode != .literal {
            displayColor = color.resolvedForPaper(
                isDarkPaper: isDarkPaper,
                contentMatchesTheme: true,
                authoredPaperDark: authoredPaperDark
            )
        } else {
            displayColor = color
        }
        let finalA = (alphaOverride ?? Float(displayColor.a)) * alphaMultiplier
        let kindVal: Float
        switch tool {
        case .pen, .applePen: kindVal = 0
        case .fountain: kindVal = 1
        case .pencil: kindVal = 2
        case .calligraphy: kindVal = 3
        case .highlighter: kindVal = 4
        }
        let dashVal: Float
        switch dash {
        case .solid: dashVal = 0
        case .dashed: dashVal = 1
        case .dotted: dashVal = 2
        }
        return StrokeUniformsGPU(
            viewProjMatrix: proj,
            color: simd_float4(Float(displayColor.r), Float(displayColor.g), Float(displayColor.b), finalA),
            zoomScale: Float(viewport.zoom),
            toolKind: kindVal,
            timePhase: 0,
            grainStrength: 1.0,
            dashMode: dashVal,
            dashWidth: Float(max(baseWidth, 0.8)),
            screenScale: currentScreenScale,
            pad1: 0
        )
    }

    private func zoomBucket(for zoom: CGFloat) -> Int {
        Int((log2(max(Double(zoom), 0.25)) * 3.0).rounded())
    }

    private func makeProjectionMatrix(viewSize: CGSize, canvasTranslation: Vec2 = .zero) -> simd_float4x4 {
        let w = max(Float(viewSize.width), 1.0)
        let h = max(Float(viewSize.height), 1.0)
        let s = Float(viewport.zoom)
        let ox = Float(viewport.offset.x) + Float(canvasTranslation.x) * s
        let oy = Float(viewport.offset.y) + Float(canvasTranslation.y) * s

        // Maps canvas (x, y) -> view (x*s + ox, y*s + oy) -> Metal NDC ([-1,1], [1,-1])
        let sx = (2.0 * s) / w
        let sy = (-2.0 * s) / h
        let tx = (2.0 * ox) / w - 1.0
        let ty = 1.0 - (2.0 * oy) / h

        return simd_float4x4(columns: (
            simd_float4(sx, 0, 0, 0),
            simd_float4(0, sy, 0, 0),
            simd_float4(0, 0, 1, 0),
            simd_float4(tx, ty, 0, 1)
        ))
    }

    private func ensureHighlighterTexture(size: CGSize) {
        let w = max(1, Int(size.width))
        let h = max(1, Int(size.height))
        if let existing = highlighterTexture, existing.width == w, existing.height == h {
            return
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        highlighterTexture = device.makeTexture(descriptor: desc)
    }

    private func ensurePencilTexture(size: CGSize) {
        let w = max(1, Int(size.width))
        let h = max(1, Int(size.height))
        if let existing = pencilTexture, existing.width == w, existing.height == h {
            return
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        pencilTexture = device.makeTexture(descriptor: desc)
    }

    /// Embedded Metal Shading Language source matching InkShaders.metal so CI/iPad builds never fail
    /// when external macOS MetalToolchain cryptex components are absent on CI runners.
    private static let embeddedInkShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct InkVertexIn {
        float x;
        float y;
        float edgeSign;
        float arcLength;
        float halfWidth;
        float force;
        float altitude;
        float azimuth;
    };

    struct StrokeUniforms {
        float4x4 viewProjMatrix;
        float4 color;
        float zoomScale;
        float toolKind;      // 0=pen, 1=fountain, 2=pencil, 3=calligraphy, 4=highlighter
        float timePhase;
        float grainStrength;
        float dashMode;      // 0=solid, 1=dashed, 2=dotted
        float dashWidth;     // base stroke width in canvas points
        float screenScale;   // display contentScaleFactor (e.g. 2.0 on Retina iPad)
        float pad1;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 worldPos;
        float edgeSign;
        float arcLength;
        float halfWidth;
        float force;
        float altitude;
    };

    // High-frequency deterministic noise for procedural graphite grain (no external texture needed)
    static inline float hash21(float2 p) {
        float3 p3 = fract(float3(p.xyx) * 0.1031f);
        p3 += dot(p3, p3.yzx + 33.33f);
        return fract((p3.x + p3.y) * p3.z);
    }

    static inline float valueNoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * (3.0f - 2.0f * f);
        float a = hash21(i);
        float b = hash21(i + float2(1.0f, 0.0f));
        float c = hash21(i + float2(0.0f, 1.0f));
        float d = hash21(i + float2(1.0f, 1.0f));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    vertex VertexOut inkVertexShader(
        uint vertexID [[vertex_id]],
        const device InkVertexIn* vertices [[buffer(0)]],
        constant StrokeUniforms& uniforms [[buffer(1)]]
    ) {
        InkVertexIn v = vertices[vertexID];
        float4 world = float4(v.x, v.y, 0.0f, 1.0f);
        VertexOut out;
        out.position = uniforms.viewProjMatrix * world;
        out.worldPos = float2(v.x, v.y);
        out.edgeSign = v.edgeSign;
        out.arcLength = v.arcLength;
        out.halfWidth = v.halfWidth;
        out.force = v.force;
        out.altitude = v.altitude;
        return out;
    }

    fragment float4 inkFragmentShader(
        VertexOut in [[stage_in]],
        constant StrokeUniforms& uniforms [[buffer(1)]]
    ) {
        // 1-pixel physical screen outer feather AA across ribbon, caps, corners, and dash/dot SDF shapes
        float pxScale = max(uniforms.zoomScale * max(uniforms.screenScale, 1.0f), 0.25f);
        float pixelHalfWidth = max(in.halfWidth * pxScale, 0.55f);
        float featherCanvas = 1.0f / pxScale;
        float edgeDist = abs(in.edgeSign);
        float signedOutPx = (edgeDist - 1.0f) * pixelHalfWidth;
        float coverage = 1.0f - smoothstep(0.0f, 1.0f, signedOutPx);

        if (uniforms.dashMode > 0.5f) {
            float r = max(in.halfWidth, 0.45f);
            if (uniforms.dashMode < 1.5f) {
                // Dashed rounded-capsule SDF segments along arcLength
                float period = max(uniforms.dashWidth * 4.8f, 10.0f);
                period = max(period, 2.0f * (r + featherCanvas) + 1.0f);
                float dashLen = max(uniforms.dashWidth * 2.6f, 5.2f);
                float halfBody = max((dashLen - 2.0f * r) * 0.5f, 0.0f);
                float shiftArc = in.arcLength + period * 0.5f;
                float phase = shiftArc - period * floor(shiftArc / period);
                float dx = max(abs(phase - period * 0.5f) - halfBody, 0.0f);
                float dy = edgeDist * r;
                float dist = length(float2(dx, dy));
                coverage = 1.0f - smoothstep(r, r + featherCanvas, dist);
            } else {
                // Dotted perfect anti-aliased circles at ANY zoom
                float period = max(uniforms.dashWidth * 2.6f, 5.5f);
                period = max(period, 2.0f * (r + featherCanvas) + 1.0f);
                float shiftArc = in.arcLength + period * 0.5f;
                float phase = shiftArc - period * floor(shiftArc / period);
                float dx = abs(phase - period * 0.5f);
                float dy = edgeDist * r;
                float dist = length(float2(dx, dy));
                coverage = 1.0f - smoothstep(r, r + featherCanvas, dist);
            }
        }

        float alpha = uniforms.color.a * coverage;

        if (uniforms.toolKind > 1.5f && uniforms.toolKind < 2.5f) {
            // Fine realistic graphite grain: crisp concentrated tip upright -> soft feathery charcoal shading tilted
            // Wrap infinite-whiteboard coordinates into a periodic domain so the
            // procedural graphite grain never degrades into float banding at large
            // world positions (16384pt tile, negatives normalized into [0, 16384)).
            float2 wp = fmod(in.worldPos, float2(16384.0f));
            wp = select(wp, wp + 16384.0f, wp < 0.0f);
            float2 wpR1 = float2(wp.x * 0.866025f - wp.y * 0.5f, wp.x * 0.5f + wp.y * 0.866025f);
            float2 wpR2 = float2(wp.x * 0.642788f + wp.y * 0.766044f, -wp.x * 0.766044f + wp.y * 0.642788f);
            float gMacro = valueNoise(wp * 0.95f);
            float gTooth = valueNoise(wpR1 * 2.15f + float2(5.1f, 9.7f));
            float gMicro = valueNoise(wpR2 * 4.10f + float2(14.3f, 22.9f));
            float speckA = hash21(floor(wp * 2.60f + float2(3.1f, 7.3f)));
            float speckB = hash21(floor(wpR1 * 3.80f + float2(19.7f, 11.4f)));
            float speckle = speckA * 0.55f + speckB * 0.45f;
            float rawGrain = gTooth * 0.36f + gMicro * 0.32f + speckle * 0.22f + gMacro * 0.10f;
            float paperGrain = clamp((rawGrain - 0.20f) / 0.56f, 0.0f, 1.0f);

            float tiltFactor = clamp((0.92f - in.altitude) / 0.68f, 0.0f, 1.0f);
            float forceDensity = clamp(in.force * 0.68f + 0.32f, 0.22f, 1.0f);

            // Upright: crisp textured core fading smoothly to dusty edges
            float uprightEdge = smoothstep(0.42f, 0.98f, edgeDist);
            float uprightCore = mix(0.52f, 1.0f, paperGrain);
            float uprightRim = smoothstep(mix(0.22f, 0.72f, uprightEdge) - 0.10f, mix(0.22f, 0.72f, uprightEdge) + 0.10f, paperGrain);
            float uprightAlpha = mix(uprightCore, uprightRim * 0.92f, uprightEdge) * 0.88f * mix(0.66f, 1.0f, forceDensity);

            // Tilted: broad velvety charcoal shading across fine paper tooth with soft feathered borders
            float shadedEdge = pow(max(0.0f, 1.0f - edgeDist), 0.72f);
            float shadedTooth = smoothstep(0.16f, 0.86f, paperGrain * 0.82f + speckA * 0.18f);
            float shadedAlpha = shadedEdge * mix(0.24f, 0.95f, shadedTooth) * 0.56f * mix(0.52f, 1.0f, forceDensity);

            alpha *= mix(uprightAlpha, shadedAlpha, tiltFactor);
        }

        return float4(uniforms.color.rgb * alpha, alpha);
    }

    // Full-screen textured quad helper for compositing highlighter & committed cache layers
    struct QuadVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex QuadVertexOut fullscreenQuadVertex(uint vertexID [[vertex_id]]) {
        const float2 positions[4] = {
            float2(-1.0f, -1.0f),
            float2( 1.0f, -1.0f),
            float2(-1.0f,  1.0f),
            float2( 1.0f,  1.0f)
        };
        const float2 uvs[4] = {
            float2(0.0f, 1.0f),
            float2(1.0f, 1.0f),
            float2(0.0f, 0.0f),
            float2(1.0f, 0.0f)
        };
        QuadVertexOut out;
        out.position = float4(positions[vertexID], 0.0f, 1.0f);
        out.uv = uvs[vertexID];
        return out;
    }

    fragment float4 compositeLayerFragment(
        QuadVertexOut in [[stage_in]],
        texture2d<float> layerTexture [[texture(0)]],
        constant float& opacity [[buffer(0)]]
    ) {
        constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
        float4 texel = layerTexture.sample(s, in.uv);
        return texel * opacity;
    }
    """
}
