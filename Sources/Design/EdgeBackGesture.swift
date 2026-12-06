import SwiftUI

#if os(iOS)
import UIKit

/// Ensures the system's leading-edge swipe-to-pop gesture stays enabled.
///
/// Apple's `UINavigationController.interactivePopGestureRecognizer` is the
/// gesture "that handles interactively popping the top view controller off the
/// navigation stack when a person swipes from the leading screen edge" — the
/// system behaviour to reuse rather than a custom gesture (HIG gestures.md:
/// "Use shortcut gestures to supplement standard gestures").
///
/// SwiftUI's `NavigationStack` wraps a `UINavigationController`. Hiding the
/// navigation bar (`toolbar(.hidden, for: .navigationBar)` + a custom back
/// button) makes SwiftUI hand the recognizer a delegate that *refuses to begin*
/// the gesture — so the previous version's `isEnabled = true` changed nothing,
/// and no page could be swiped back. Replacing that delegate with one whose only
/// rule is "is there anything to pop" restores the system gesture everywhere and
/// still declines at the root page, where popping would wedge the stack.
struct EdgeBackGesture: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { _ in
                Color.clear
                    .onAppear { EdgeSwipe.install() }
            }
        }
    }
}

@MainActor
enum EdgeSwipe {
    private static let delegate = EdgePopDelegate()

    static func install() {
        guard let nav = navigationController(),
              let gesture = nav.interactivePopGestureRecognizer
        else { return }
        gesture.isEnabled = true
        guard gesture.delegate !== delegate else { return }
        delegate.navigation = nav
        gesture.delegate = delegate
    }

    /// The navigation controller that owns the visible page: climb to the window
    /// root, then follow the presentation chain.
    private static func navigationController() -> UINavigationController? {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              var root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
        else { return nil }

        while let parent = root.parent { root = parent }

        var current: UIViewController? = root
        while let controller = current {
            if let nav = controller as? UINavigationController { return nav }
            current = controller.presentedViewController
        }
        return nil
    }
}

/// Only rule: is there anything to pop. At the root page it declines, so the
/// stack can never be wedged by an edge swipe on the first screen.
@MainActor
final class EdgePopDelegate: NSObject, @preconcurrency UIGestureRecognizerDelegate {
    weak var navigation: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        (navigation?.viewControllers.count ?? 0) > 1
    }
}

extension View {
    /// Keeps the system edge-swipe back gesture available on this screen.
    func enableEdgeBackGesture() -> some View {
        modifier(EdgeBackGesture())
    }
}
#endif
