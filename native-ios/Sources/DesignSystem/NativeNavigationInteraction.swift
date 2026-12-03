import SwiftUI
import UIKit

/// Ordinary pushed pages deliberately use UIKit's own interactive-pop gesture.
/// This bridge only intervenes for an in-place subpage or a blocking overlay.
struct NativeNavigationInteraction: UIViewControllerRepresentable {
    var rootPage = false
    var blocked = false
    var localBack: (() -> Void)? = nil
    var preservesInteractivePopWithCustomBack = false
    var onPageDidAppear: (() -> Void)? = nil

    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.blocked = blocked
        probe.localBack = localBack
        probe.preservesInteractivePopWithCustomBack = preservesInteractivePopWithCustomBack
        probe.onPageDidAppear = onPageDidAppear
        probe.synchronize()
    }

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        var blocked = false
        var localBack: (() -> Void)?
        var preservesInteractivePopWithCustomBack = false
        var onPageDidAppear: (() -> Void)?
        private weak var installedNavigation: UINavigationController?
        private var edgeGesture: UIScreenEdgePanGestureRecognizer?
        private weak var customBackGesture: UIGestureRecognizer?
        private weak var originalPopDelegate: (any UIGestureRecognizerDelegate)?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            synchronize()
            guard onPageDidAppear != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.viewIfLoaded?.window != nil,
                      let navigation = self.navigationController,
                      self.belongsToTopPage(of: navigation) else { return }
                self.onPageDidAppear?()
            }
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            restoreSystemGesture()
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { restoreSystemGesture() }
        }

        func synchronize() {
            guard isViewLoaded, view.window != nil, let nav = navigationController else { return }
            if preservesInteractivePopWithCustomBack, !belongsToTopPage(of: nav) { return }
            installedNavigation = nav
            updateSystemPopDelegate(in: nav)
            let needsLocalHandling = blocked || localBack != nil
            if nav.interactivePopGestureRecognizer?.isEnabled == needsLocalHandling {
                nav.interactivePopGestureRecognizer?.isEnabled = !needsLocalHandling
            }
            if localBack != nil, edgeGesture == nil {
                let recognizer = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(localEdge(_:)))
                recognizer.edges = .left
                nav.view.addGestureRecognizer(recognizer)
                edgeGesture = recognizer
            } else if localBack == nil, let edgeGesture {
                nav.view.removeGestureRecognizer(edgeGesture)
                self.edgeGesture = nil
            }
            edgeGesture?.isEnabled = !blocked
        }

        private func restoreSystemGesture() {
            restoreSystemPopDelegate()
            guard let nav = installedNavigation else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = true
            if let edgeGesture { nav.view.removeGestureRecognizer(edgeGesture) }
            edgeGesture = nil
            installedNavigation = nil
        }

        private func updateSystemPopDelegate(in nav: UINavigationController) {
            guard preservesInteractivePopWithCustomBack, let gesture = nav.interactivePopGestureRecognizer else {
                restoreSystemPopDelegate()
                return
            }
            guard gesture.delegate !== self else { return }
            restoreSystemPopDelegate()
            originalPopDelegate = gesture.delegate
            customBackGesture = gesture
            gesture.delegate = self
        }

        private func restoreSystemPopDelegate() {
            if let gesture = customBackGesture, gesture.delegate === self {
                gesture.delegate = originalPopDelegate
            }
            customBackGesture = nil
            originalPopDelegate = nil
        }

        private func belongsToTopPage(of nav: UINavigationController) -> Bool {
            guard let top = nav.topViewController else { return false }
            var controller: UIViewController? = self
            while let current = controller {
                if current === top { return true }
                controller = current.parent
            }
            return false
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === customBackGesture, !blocked, localBack == nil,
                  let nav = installedNavigation, nav.viewControllers.count > 1,
                  nav.transitionCoordinator == nil else { return false }
            return belongsToTopPage(of: nav)
        }

        @objc private func localEdge(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended, !blocked else { return }
            let distance = gesture.translation(in: gesture.view).x
            let velocity = gesture.velocity(in: gesture.view).x
            if distance > 60 || (distance > 15 && velocity > 350) {
                localBack?()
            }
        }
    }
}
