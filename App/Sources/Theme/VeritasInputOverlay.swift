import SwiftUI
import UIKit
import ObjectiveC

/// Read-only, pass-through visualizer for screen recordings and gesture diagnostics.
/// All three toggles default to `false` in `UserDefaults`. Never logs, persists, or
/// modifies document data, and never intercepts or delays any touch/Pencil/key event.
@MainActor
public final class VeritasInputOverlayCenter {
    public static let shared = VeritasInputOverlayCenter()

    public static let fingerKey = "veritas.inputOverlay.fingerTouches"
    public static let pencilKey = "veritas.inputOverlay.pencilTouches"
    public static let keysKey = "veritas.inputOverlay.pressedKeys"

    private var showFinger = false
    private var showPencil = false
    private var showKeys = false
    private var swizzled = false

    private let overlays = NSMapTable<UIWindow, VeritasInputOverlayView>.weakToStrongObjects()

    private init() {}

    public func configure(finger: Bool, pencil: Bool, keys: Bool) {
        showFinger = finger
        showPencil = pencil
        showKeys = keys
        if finger || pencil || keys {
            installObserverIfNeeded()
        }
        let enumerator = overlays.objectEnumerator()
        while let overlay = enumerator?.nextObject() as? VeritasInputOverlayView {
            if !finger { overlay.clearDots(kind: .finger) }
            if !pencil { overlay.clearDots(kind: .pencil) }
            if !keys { overlay.clearKeys() }
        }
    }

    private func installObserverIfNeeded() {
        guard !swizzled else { return }
        swizzled = true
        let originalSel = #selector(UIWindow.sendEvent(_:))
        let replacementSel = #selector(UIWindow.veritas_inputOverlay_sendEvent(_:))
        guard let original = class_getInstanceMethod(UIWindow.self, originalSel),
              let replacement = class_getInstanceMethod(UIWindow.self, replacementSel) else {
            return
        }
        method_exchangeImplementations(original, replacement)
    }

    fileprivate func observe(event: UIEvent, in window: UIWindow) {
        guard showFinger || showPencil || showKeys else { return }
        if event.type == .touches, (showFinger || showPencil), let touches = event.allTouches {
            var activeOverlay: VeritasInputOverlayView?
            for touch in touches {
                let kind: TouchDotKind?
                switch touch.type {
                case .direct where showFinger:
                    kind = .finger
                case .pencil where showPencil:
                    kind = .pencil
                default:
                    kind = nil
                }
                guard let kind else { continue }
                let overlay = activeOverlay ?? overlayView(for: window)
                activeOverlay = overlay
                let id = ObjectIdentifier(touch)
                let point = touch.location(in: overlay)
                switch touch.phase {
                case .began:
                    overlay.showDot(id: id, kind: kind, at: point)
                case .moved, .stationary:
                    overlay.moveDot(id: id, kind: kind, to: point)
                case .ended, .cancelled:
                    overlay.endDot(id: id)
                default:
                    break
                }
            }
        } else if event.type == .presses, showKeys, let pressesEvent = event as? UIPressesEvent {
            for press in pressesEvent.allPresses where press.phase == .began {
                guard let key = press.key else { continue }
                let label = Self.formatKey(key)
                guard !label.isEmpty else { continue }
                overlayView(for: window).showKey(label)
            }
        }
    }

    private func overlayView(for window: UIWindow) -> VeritasInputOverlayView {
        if let existing = overlays.object(forKey: window) {
            if existing.superview !== window {
                existing.frame = window.bounds
                window.addSubview(existing)
            }
            window.bringSubviewToFront(existing)
            return existing
        }
        let view = VeritasInputOverlayView(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.layer.zPosition = .greatestFiniteMagnitude
        window.addSubview(view)
        overlays.setObject(view, forKey: window)
        return view
    }

    private static func formatKey(_ key: UIKey) -> String {
        let usage = key.keyCode
        let isStandaloneModifier: Bool
        let base: String
        switch usage {
        case .keyboardReturnOrEnter:
            base = "⏎"; isStandaloneModifier = false
        case .keyboardEscape:
            base = "Esc"; isStandaloneModifier = false
        case .keyboardDeleteOrBackspace:
            base = "⌫"; isStandaloneModifier = false
        case .keyboardDeleteForward:
            base = "⌦"; isStandaloneModifier = false
        case .keyboardTab:
            base = "⇥"; isStandaloneModifier = false
        case .keyboardSpacebar:
            base = "Space"; isStandaloneModifier = false
        case .keyboardUpArrow:
            base = "↑"; isStandaloneModifier = false
        case .keyboardDownArrow:
            base = "↓"; isStandaloneModifier = false
        case .keyboardLeftArrow:
            base = "←"; isStandaloneModifier = false
        case .keyboardRightArrow:
            base = "→"; isStandaloneModifier = false
        case .keyboardCapsLock:
            base = "Caps"; isStandaloneModifier = false
        case .keyboardLeftGUI, .keyboardRightGUI:
            base = "⌘"; isStandaloneModifier = true
        case .keyboardLeftShift, .keyboardRightShift:
            base = "⇧"; isStandaloneModifier = true
        case .keyboardLeftAlt, .keyboardRightAlt:
            base = "⌥"; isStandaloneModifier = true
        case .keyboardLeftControl, .keyboardRightControl:
            base = "⌃"; isStandaloneModifier = true
        default:
            let raw = key.charactersIgnoringModifiers.trimmingCharacters(in: .whitespacesAndNewlines)
            base = raw.isEmpty ? "" : raw.uppercased()
            isStandaloneModifier = false
        }
        guard !base.isEmpty else { return "" }
        if isStandaloneModifier { return base }

        var parts: [String] = []
        let flags = key.modifierFlags
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.alternate) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        parts.append(base)
        return parts.joined(separator: " ")
    }
}

private enum TouchDotKind {
    case finger
    case pencil
}

@MainActor
private final class VeritasInputOverlayView: UIView {
    private var dots: [ObjectIdentifier: (kind: TouchDotKind, view: UIView)] = [:]
    private let keyStack = UIStackView()
    private var keyDismissWork: DispatchWorkItem?
    private let maxKeyPills = 4

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        keyStack.axis = .horizontal
        keyStack.spacing = 6
        keyStack.alignment = .center
        keyStack.isUserInteractionEnabled = false
        keyStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keyStack)
        NSLayoutConstraint.activate([
            keyStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            keyStack.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showDot(id: ObjectIdentifier, kind: TouchDotKind, at point: CGPoint) {
        endDot(id: id, animated: false)
        let size: CGFloat = kind == .pencil ? 20 : 30
        let dot = UIView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        dot.center = point
        dot.layer.cornerRadius = size * 0.5
        dot.isUserInteractionEnabled = false
        if kind == .pencil {
            dot.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.38)
            dot.layer.borderColor = UIColor.systemOrange.cgColor
            dot.layer.borderWidth = 2.0
        } else {
            dot.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.24)
            dot.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
            dot.layer.borderWidth = 2.0
            dot.layer.shadowColor = UIColor.black.cgColor
            dot.layer.shadowOpacity = 0.25
            dot.layer.shadowRadius = 3
            dot.layer.shadowOffset = .zero
        }
        addSubview(dot)
        dots[id] = (kind, dot)
    }

    func moveDot(id: ObjectIdentifier, kind: TouchDotKind, to point: CGPoint) {
        if let existing = dots[id] {
            existing.view.center = point
        } else {
            showDot(id: id, kind: kind, at: point)
        }
    }

    func endDot(id: ObjectIdentifier, animated: Bool = true) {
        guard let removed = dots.removeValue(forKey: id) else { return }
        let view = removed.view
        guard animated else {
            view.removeFromSuperview()
            return
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            view.alpha = 0
            view.transform = CGAffineTransform(scaleX: 1.35, y: 1.35)
        } completion: { _ in
            view.removeFromSuperview()
        }
    }

    func clearDots(kind: TouchDotKind) {
        for (id, entry) in dots where entry.kind == kind {
            entry.view.removeFromSuperview()
            dots.removeValue(forKey: id)
        }
    }

    func showKey(_ label: String) {
        let pill = VeritasKeycapLabel()
        pill.text = label
        pill.font = .systemFont(ofSize: 15, weight: .semibold)
        pill.textColor = .white
        pill.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        pill.layer.cornerRadius = 8
        pill.layer.masksToBounds = true
        pill.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        pill.layer.borderWidth = 1
        pill.alpha = 0
        keyStack.addArrangedSubview(pill)
        while keyStack.arrangedSubviews.count > maxKeyPills {
            keyStack.arrangedSubviews.first?.removeFromSuperview()
        }
        keyStack.alpha = 1
        UIView.animate(withDuration: 0.12) { pill.alpha = 1 }

        keyDismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.25) {
                self.keyStack.alpha = 0
            } completion: { _ in
                if self.keyStack.alpha == 0 {
                    self.clearKeys()
                }
            }
        }
        keyDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    func clearKeys() {
        keyDismissWork?.cancel()
        keyDismissWork = nil
        for view in keyStack.arrangedSubviews {
            view.removeFromSuperview()
        }
        keyStack.alpha = 1
    }
}

private final class VeritasKeycapLabel: UILabel {
    private let insets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right,
                      height: size.height + insets.top + insets.bottom)
    }
}

extension UIWindow {
    @objc fileprivate func veritas_inputOverlay_sendEvent(_ event: UIEvent) {
        VeritasInputOverlayCenter.shared.observe(event: event, in: self)
        self.veritas_inputOverlay_sendEvent(event)
    }
}
