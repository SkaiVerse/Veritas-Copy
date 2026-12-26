import UIKit
import UIKit.UIGestureRecognizerSubclass

/// A chord must actually overlap. Count all arrivals until the last lift so
/// releasing a fourth finger early cannot turn a rejected gesture into Undo.
struct DocsTapSequence {
    private(set) var count = 0
    private(set) var down = 0
    private(set) var rejected = false
    private var start: TimeInterval = 0
    private var lifting = false

    mutating func begin(_ added: Int, time: TimeInterval, valid: Bool) {
        if count == 0 { start = time }
        count += added
        down += added
        if lifting || count > 4 || !valid || time - start > 0.18 { rejected = true }
    }

    mutating func interrupt() { rejected = true }

    mutating func end(_ lifted: Int, time: TimeInterval) -> Bool {
        lifting = true
        down -= lifted
        if time - start > 0.35 || down < 0 { rejected = true }
        return !rejected && count == 4 && down == 0
    }
}

@MainActor
final class DocsQuickTap: UIGestureRecognizer {
    private var sequence = DocsTapSequence()
    private var beganEligible = false
    private var points = [ObjectIdentifier: CGPoint]()
    var eligible: (() -> Bool)?
    var historyCount = 0

    private func local(_ event: UIEvent) -> Bool {
        guard let view else { return false }
        return (event.allTouches ?? []).allSatisfy { touch in
            touch.type == .direct && (touch.view === view || touch.view?.isDescendant(of: view) == true)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        historyCount = 0
        if sequence.count == 0 { beganEligible = !UIAccessibility.isVoiceOverRunning && eligible?() == true }
        sequence.begin(touches.count, time: event.timestamp, valid: local(event))
        for touch in touches { points[ObjectIdentifier(touch)] = touch.location(in: view) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !local(event) { sequence.interrupt() }
        for touch in touches {
            let point = touch.location(in: view)
            guard let first = points[ObjectIdentifier(touch)],
                  hypot(point.x - first.x, point.y - first.y) <= 12 else {
                sequence.interrupt()
                return
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        touchesMoved(touches, with: event)
        let complete = sequence.end(touches.count, time: event.timestamp)
        guard sequence.down == 0 else { return }
        historyCount = sequence.rejected ? 0 : sequence.count
        state = complete && beganEligible && !UIAccessibility.isVoiceOverRunning && eligible?() == true
            ? .recognized : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { interrupt() }

    @objc func interrupt(_ notification: Notification? = nil) {
        historyCount = 0
        sequence.interrupt()
        if state == .possible { state = .failed }
    }

    override func reset() {
        super.reset()
        points.removeAll(keepingCapacity: true)
        sequence = DocsTapSequence()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
