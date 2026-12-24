import SwiftUI
import UIKit

/// A native sheet reports an outside dismissal attempt through its presentation
/// delegate. Borrow that role only while the expression has unsaved changes.
struct DocsDraftDismissal: UIViewControllerRepresentable {
    let dirty: Bool
    let ask: () -> Void

    func makeUIViewController(context: Context) -> Observer { Observer() }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.ask = dirty ? ask : nil
        observer.sync()
    }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) {
        observer.restore()
    }

    final class Observer: UIViewController, UIAdaptivePresentationControllerDelegate {
        var ask: (() -> Void)?
        private weak var borrowed: UIPresentationController?
        private weak var original: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            sync()
        }

        func sync() {
            guard ask != nil else { restore(); return }
            var host: UIViewController? = parent
            while let ancestor = host?.parent { host = ancestor }
            guard let controller = host?.presentationController,
                  controller.delegate !== self else { return }
            restore()
            original = controller.delegate
            borrowed = controller
            controller.delegate = self
        }

        func restore() {
            if borrowed?.delegate === self { borrowed?.delegate = original }
            borrowed = nil
            original = nil
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            ask == nil
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            ask?()
        }
    }
}
