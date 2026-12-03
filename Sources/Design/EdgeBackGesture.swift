import SwiftUI

#if os(iOS)
import UIKit

/// Ensures the system's leading-edge swipe-to-pop gesture stays enabled.
///
/// Apple's `UINavigationController.interactivePopGestureRecognizer` is the
/// gesture "that handles interactively popping the top view controller off the
/// navigation stack when a person swipes from the leading screen edge" — the
/// system behaviour to reuse rather than a custom gesture (HIG gestures.md:
/// "Use shortcut gestures to supplement standard gestures", "distinct from
/// other gestures").
///
/// SwiftUI's `NavigationStack` wraps a `UINavigationController`. Hiding the
/// navigation bar/back button can leave the gesture disabled on some iOS
/// versions, so each screen re-enables it on appear.
struct EdgeBackGesture: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { _ in
                Color.clear
                    .onAppear { enableEdgeSwipe() }
            }
        }
    }

    @MainActor
    private func enableEdgeSwipe() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
        else { return }
        // The deepest visible navigation controller owns the pop gesture.
        var controller: UIViewController? = root
        var found: UINavigationController?
        while let current = controller {
            if let nav = current as? UINavigationController { found = nav }
            controller = current.presentedViewController ?? current.navigationController
        }
        found?.interactivePopGestureRecognizer?.isEnabled = true
    }
}

extension View {
    /// Keeps the system edge-swipe back gesture available on this screen.
    func enableEdgeBackGesture() -> some View {
        modifier(EdgeBackGesture())
    }
}
#endif
