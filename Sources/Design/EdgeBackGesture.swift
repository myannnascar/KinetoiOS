import SwiftUI

#if os(iOS)
import UIKit

/// Keeps a leading-edge swipe-to-go-back interaction available on every page.
///
/// The system gesture itself is unusable in this app: with the navigation bar
/// hidden, SwiftUI gives `interactivePopGestureRecognizer` a delegate whose
/// `gestureRecognizerShouldBegin` returns false, and it re-installs that delegate
/// on navigation changes — so simply enabling the recognizer (the previous
/// version) or swapping its delegate is a race the app loses. This drives the
/// same interaction with the same system recognizer class instead: a left-edge
/// `UIScreenEdgePanGestureRecognizer` on the window that pops the visible page.
struct EdgeBackGesture: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { _ in
                Color.clear
                    .onAppear { EdgeBack.shared.install() }
            }
        }
    }
}

@MainActor
final class EdgeBack: NSObject {
    static let shared = EdgeBack()

    private weak var navigation: UINavigationController?
    private var edgePan: UIScreenEdgePanGestureRecognizer?

    func install() {
        guard let nav = Self.findNavigation(), let window = Self.window() else { return }
        navigation = nav
        // SwiftUI already disabled the system recognizer; keep it that way so a
        // single swipe can never pop twice.
        nav.interactivePopGestureRecognizer?.isEnabled = false

        guard edgePan == nil else { return }
        let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
        gesture.edges = .left
        gesture.cancelsTouchesInView = false
        gesture.delegate = SimultaneousRecognition.shared
        window.addGestureRecognizer(gesture)
        edgePan = gesture
    }

    @objc private func handleEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard gesture.state == .ended,
              let nav = navigation,
              nav.viewControllers.count > 1,
              nav.transitionCoordinator == nil
        else { return }
        let translation = gesture.translation(in: gesture.view).x
        let velocity = gesture.velocity(in: gesture.view).x
        guard translation > 70 || velocity > 600 else { return }
        nav.popViewController(animated: true)
    }

    // MARK: Lookup

    /// SwiftUI's navigation controller is a **child** of the window's root hosting
    /// controller — it is neither an ancestor nor in the presentation chain. The
    /// old lookup walked parent + presented only, so it never found a controller
    /// and the gesture was never installed at all (that is why no page could be
    /// swiped back since M4-16).
    private static func findNavigation() -> UINavigationController? {
        guard let root = window()?.rootViewController else { return nil }
        var queue: [UIViewController] = [root]
        while !queue.isEmpty {
            let controller = queue.removeFirst()
            if let nav = controller as? UINavigationController { return nav }
            queue.append(contentsOf: controller.children)
            if let presented = controller.presentedViewController {
                queue.append(presented)
            }
        }
        return nil
    }

    private static func window() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .windows.first { $0.isKeyWindow }
    }
}

/// The edge pan must not take touches away from scrolling or from buttons.
@MainActor
final class SimultaneousRecognition: NSObject, @preconcurrency UIGestureRecognizerDelegate {
    static let shared = SimultaneousRecognition()

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

extension View {
    /// Keeps the edge-swipe back interaction available on this screen.
    func enableEdgeBackGesture() -> some View {
        modifier(EdgeBackGesture())
    }
}
#endif
