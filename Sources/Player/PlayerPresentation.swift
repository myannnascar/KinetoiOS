import SwiftUI
import UIKit

#if os(iOS)

/// App-level orientation gate.
///
/// UIKit intersects a view controller's `supportedInterfaceOrientations` with
/// the app-level mask returned by `application(_:supportedInterfaceOrientations-
/// For:)`. The player is a full-screen modal: while it is on screen we allow
/// all orientations so `preferredInterfaceOrientationForPresentation` can
/// rotate the scene to landscape **as part of the present animation** (Apple's
/// documented mechanism for a smooth 90° rotation). Once the player leaves we
/// return portrait-only, so dismissing rotates the underlying page back in the
/// *same* coordinated animation instead of briefly flashing it in landscape.
@MainActor
enum OrientationGate {
    static var playerActive = false
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationGate.playerActive
            ? UIInterfaceOrientationMask.portrait.union(.landscapeLeft).union(.landscapeRight)
            : .portrait
    }
}

/// Hosts `PlayerView` as a full-screen modal presented through UIKit.
///
/// There is deliberately **no** custom `UIViewControllerTransitioningDelegate`.
/// HIG `motion.md` asks for brief, precise motion that matches the action; the
/// system's full-screen presentation combined with
/// `preferredInterfaceOrientationForPresentation = .landscapeRight` produces
/// the native 90° rotation the user expects (the whole picture turns), while a
/// custom push animator only slides the view sideways. `.crossDissolve` keeps
/// the present from adding a conflicting vertical slide, so the rotation is
/// the one clear motion. On dismissal UIKit runs one coordinated animation:
/// the modal fades out and the scene returns to the presenting page's portrait.
@MainActor
final class PlayerHostingController: UIHostingController<AnyView> {
    var playerOrientation: UIInterfaceOrientationMask = .landscapeRight

    /// Set by the presenter so the close button can dismiss directly through
    /// UIKit (reliable) and still notify SwiftUI to clear its `item` state.
    var onRequestClose: (() -> Void)?

    override init(rootView: AnyView) {
        super.init(rootView: rootView)
        modalPresentationStyle = .fullScreen
        // No vertical cover slide: let the orientation rotation be the motion.
        modalTransitionStyle = .crossDissolve
    }

    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        playerOrientation
    }

    /// UIKit applies this during a full-screen presentation, rotating the
    /// whole scene into landscape as part of the present animation.
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        playerOrientation == .portrait ? .portrait : .landscapeRight
    }
}

/// Presents `PlayerView` through `PlayerHostingController` so UIKit owns both
/// the orientation rotation and the coordinated present/dismiss animations.
struct PlayerPresenter: UIViewControllerRepresentable {
    @Binding var item: JFItem?
    let client: JFClient
    let onRequestClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRequestClose: onRequestClose) }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.onRequestClose = onRequestClose
        if let item, uiViewController.presentedViewController == nil {
            // Open the app-level gate *before* presenting so the preferred
            // landscape orientation is not intersected down to portrait.
            OrientationGate.playerActive = true
            let controller = PlayerHostingController(
                rootView: AnyView(
                    PlayerView(item: item, client: client) { context.coordinator.requestClose() }
                )
            )
            controller.onRequestClose = onRequestClose
            controller.presentationController?.delegate = context.coordinator
            context.coordinator.presented = controller
            uiViewController.present(controller, animated: true)
        } else if item == nil, let presented = uiViewController.presentedViewController,
                  !presented.isBeingDismissed {
            presented.dismiss(animated: true)
        }
    }

    /// Keeps SwiftUI's `item` in sync and dismisses directly through UIKit.
    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onRequestClose: () -> Void
        weak var presented: PlayerHostingController?

        init(onRequestClose: @escaping () -> Void) {
            self.onRequestClose = onRequestClose
        }

        /// Called by the player's close button. Close the gate first (so the
        /// presenting page is portrait during the coordinated dismiss), then
        /// dismiss through UIKit.
        func requestClose() {
            OrientationGate.playerActive = false
            let controller = presented
            if let controller, !controller.isBeingDismissed {
                controller.dismiss(animated: true)
            }
            onRequestClose()
        }

        /// System-driven dismissal (e.g. edge swipe): restore the gate and
        /// mirror the state back into SwiftUI.
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            OrientationGate.playerActive = false
            onRequestClose()
        }
    }
}

#endif
