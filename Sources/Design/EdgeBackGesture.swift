import SwiftUI

#if os(iOS)
import UIKit

/// Keeps the system's leading-edge swipe-to-go-back gesture working on every
/// page.
///
/// Two facts drove this version:
///
/// 1. `UINavigationController.interactivePopGestureRecognizer` is documented as
///    "the gesture recognizer that handles interactively popping the top view
///    controller off the navigation stack when a person swipes from the leading
///    screen edge", installed by the navigation controller on its own view.
/// 2. SwiftUI's `NavigationStack` is driven by its bindings — `navigationDestination(item:)`
///    documents "Programmatically update the binding to display or remove the
///    view". A UIKit `popViewController(animated:)` changes the stack without
///    touching that binding, so the two disagree and SwiftUI can present an
///    empty page on the next reconcile. That is why the previous version drove
///    `popViewController` itself and produced an occasional blank page.
///
/// So this version only *enables* the system interaction (which SwiftUI keeps in
/// sync) instead of performing pops on its own. Worst case it does nothing — it
/// can no longer create a phantom page.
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

    private let popDelegate = EdgePopDelegate()

    func install() {
        guard let nav = Self.findNavigation() else { return }
        configure(nav)
        // SwiftUI installs its own delegate when it hides the navigation bar, and
        // can install it again after a push. Re-assert for a moment instead of
        // racing once at appear time.
        for delay in [120, 350, 800] {
            Task { @MainActor [weak nav] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard let nav, nav.view.window != nil else { return }
                EdgeBack.shared.configure(nav)
            }
        }
    }

    /// Enable the system recognizer and give it a delegate whose only rule is
    /// "is there anything to pop" — at the root page it declines, so the stack
    /// can never be wedged.
    func configure(_ nav: UINavigationController) {
        guard let gesture = nav.interactivePopGestureRecognizer else { return }
        gesture.isEnabled = true
        if gesture.delegate !== popDelegate {
            popDelegate.navigation = nav
            gesture.delegate = popDelegate
        }
    }

    // MARK: Lookup

    /// SwiftUI's navigation controller is a **child** of the window's root hosting
    /// controller — neither an ancestor nor in the presentation chain. The old
    /// lookup walked parent + presented only, so it never found a controller and
    /// nothing was ever enabled.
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

/// Only rule: is there anything to pop. At the root page it declines.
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
