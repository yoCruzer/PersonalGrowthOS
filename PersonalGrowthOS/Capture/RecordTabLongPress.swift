import SwiftUI
import UIKit

/// Observes a press on the native Record item while leaving navigation with SwiftUI.
struct RecordTabLongPress: UIViewControllerRepresentable {
    static let recordSymbol = "plus.circle.fill"

    let action: () -> Void

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.action = action
        return observer
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.action = action
        observer.attachToHost()
    }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) {
        observer.detach()
    }

    final class Observer: UIViewController, UIGestureRecognizerDelegate {
        var action: (() -> Void)?
        private let recordTitle = String(localized: "Record")
        private weak var host: UIView?
        private lazy var longPress: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress))
            gesture.cancelsTouchesInView = false
            gesture.delegate = self
            return gesture
        }()

        override func loadView() {
            let anchor = UIView()
            anchor.isUserInteractionEnabled = false
            anchor.accessibilityElementsHidden = true
            view = anchor
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attachToHost()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachToHost()
        }

        func attachToHost() {
            guard isViewLoaded, view.window != nil,
                  let host = parent?.viewIfLoaded, self.host !== host else { return }
            detach()
            host.addGestureRecognizer(longPress)
            self.host = host
        }

        func detach() {
            host?.removeGestureRecognizer(longPress)
            host = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var isRecord = false
            var target = touch.view
            while let current = target, current !== host {
                if current.accessibilityLabel == recordTitle {
                    // The native side rail identifies its buttons by their symbol.
                    if current.accessibilityIdentifier == RecordTabLongPress.recordSymbol { return true }
                    isRecord = true
                }
                if current is UITabBar { return isRecord }
                target = current.superview
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // The native tab bar can begin handling selection before a long press is recognized.
            true
        }

        @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { action?() }
        }
    }
}
