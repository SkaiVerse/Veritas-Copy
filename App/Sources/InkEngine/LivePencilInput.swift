import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

/// The pane's ordinary PKCanvasView still renders the drawing. This clear
/// sibling receives Pencil samples only while the optional mode is selected.
@MainActor
final class LivePencilInput: UIView {
    var begin: (() -> PKInkingTool?)?
    var publish: ((PKStroke, CGPoint) -> Void)?
    var end: (() -> Void)?
    var pencilOnly = true
    var response = BrushResponse()
    private(set) weak var contact: UITouch?
    private var filter = LiveBrushFilter(response: BrushResponse())
    private var points: [PKStrokePoint] = []
    private var date = Date()
    private var startTime: TimeInterval = 0
    private var tool: PKInkingTool?
    private var seed: UInt32 = 0
    private struct Nib {
        let nominal: CGFloat
        let size: CGSize
        let opacity: CGFloat
        let secondary: CGFloat
    }
    private var reference: [InkToolKind: Nib] = [:]
    private var nib: Nib?

    // Tool width is not the control-point diameter. If the pane has a
    // native example at this setting, keep its typical nib and aspect.
    func observeNative(_ stroke: PKStroke, kind: InkToolKind, nominal: CGFloat) {
        guard stroke.path.count >= 8, nominal > 0 else { return }
        let samples = (1...15).map { i in
            stroke.path.interpolatedPoint(at: CGFloat(stroke.path.count - 1) * CGFloat(i) / 16)
        }.sorted { $0.size.width < $1.size.width }
        let typical = samples[7]
        let scale = hypot(stroke.transform.a, stroke.transform.b)
        let size = CGSize(width: typical.size.width * scale, height: typical.size.height * scale)
        guard size.width > 0, size.height > 0, typical.opacity > 0 else { return }
        reference[kind] = Nib(nominal: nominal, size: size, opacity: typical.opacity, secondary: typical.secondaryScale)
    }

    func selectNib(for kind: InkToolKind, width: CGFloat) {
        nib = reference[kind].flatMap { abs($0.nominal - width) < 0.01 ? $0 : nil }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .hover { return nil }
        return super.hitTest(point, with: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard contact == nil, let touch = touches.first(where: { $0.type == .pencil }) ??
                (pencilOnly ? nil : touches.first(where: { $0.type == .direct })) else { return }
        contact = touch
        guard let ink = begin?() else { contact = nil; return }
        tool = ink
        startTime = touch.timestamp
        date = Date()
        seed = UInt32.random(in: 0...UInt32.max)
        filter = LiveBrushFilter(response: response)
        points.removeAll(keepingCapacity: true)
        append([touch])
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let contact, touches.contains(contact) else { return }
        append(event?.coalescedTouches(for: contact) ?? [contact])
    }

    private func append(_ samples: [UITouch]) {
        guard let tool else { return }
        let before = points.count
        for sample in samples {
            let time = sample.timestamp - startTime
            if let previous = points.last, time <= previous.timeOffset { continue }
            let p = sample.preciseLocation(in: self)
            let stylus = sample.type == .pencil
            let force = stylus && sample.maximumPossibleForce > 0
                ? Double(sample.force / sample.maximumPossibleForce) : 0.25
            let point = filter.append(Vec2(Double(p.x), Double(p.y)), timestamp: sample.timestamp,
                                      pressure: force, monoline: tool.inkType == .monoline)
            let source = nib?.size ?? CGSize(width: tool.width, height: tool.width)
            let size = CGSize(width: max(0.05, source.width * CGFloat(point.scale)),
                              height: max(0.05, source.height * CGFloat(point.scale)))
            let location = CGPoint(x: CGFloat(point.position.x), y: CGFloat(point.position.y))
            let altitude = stylus ? sample.altitudeAngle : CGFloat.pi / 2
            let azimuth = stylus ? sample.azimuthAngle(in: self) : 0
            let opacity = nib?.opacity ?? (tool.inkType == .pencil ? 0.65 : 1)
            points.append(PKStrokePoint(location: location, timeOffset: time,
                size: size, opacity: opacity, force: CGFloat(force),
                azimuth: azimuth, altitude: altitude, secondaryScale: nib?.secondary ?? 1))
        }
        guard points.count > before, let last = points.last else { return }
        let path = PKStrokePath(controlPoints: points, creationDate: date)
        let ink = tool.ink
        publish?(PKStroke(ink: ink, path: path, transform: .identity, mask: nil, randomSeed: seed), last.location)
    }

    func resetStroke() {
        tool = nil
        nib = nil
        contact = nil
        points.removeAll(keepingCapacity: true)
    }

    private func finish(_ touches: Set<UITouch>) {
        guard let contact, touches.contains(contact) else { return }
        // Tool-up often carries zero force. Commit the last displayed points.
        resetStroke()
        end?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
}
