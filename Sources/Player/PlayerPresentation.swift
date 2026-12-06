import SwiftUI
import UIKit

#if os(iOS)

/// App-level orientation gate.
///
/// UIKit intersects a view controller's `supportedInterfaceOrientations` with
/// the app-level mask returned by `application(_:supportedInterfaceOrientations-
/// For:)`. The player is a full-screen modal: while it is on screen we allow
/// all orientations so the scene can rotate to landscape; once it leaves we
/// return portrait-only, so the presenting page stays portrait.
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
/// The 90° rotation is deliberately a **separate, system-owned** animation
/// that runs *after* presentation:
///
/// 1. Present in portrait with `.crossDissolve` — a plain fade, so the
///    presentation itself adds no competing motion.
/// 2. Once present completes, flip `supportedInterfaceOrientations` to
///    landscape and call `setNeedsUpdateOfSupportedInterfaceOrientations()`.
///    Apple's docs: "By default, this method animates any changes to
///    orientation." The whole scene then rotates 90° with UIKit's native
///    animation — the "screen turns" motion the user wants.
///
/// M4-17 set `preferredInterfaceOrientationForPresentation = .landscapeRight`,
/// which made UIKit adopt landscape *during* presentation; the fade absorbed
/// the geometry change so no visible rotation remained.
@MainActor
final class PlayerHostingController: UIHostingController<AnyView> {
    /// Starts portrait; flipped to landscape after presentation completes.
    var playerOrientation: UIInterfaceOrientationMask = .portrait
    /// Guards against double dismiss from both the close button and state sync.
    var didRequestClose = false

    /// Set by the presenter so the close button can notify SwiftUI.
    var onRequestClose: (() -> Void)?

    override init(rootView: AnyView) {
        super.init(rootView: rootView)
        modalPresentationStyle = .fullScreen
        // Plain fade: no cover-vertical slide to fight the rotation.
        modalTransitionStyle = .crossDissolve
    }

    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        playerOrientation
    }

    /// Present in portrait; the rotation happens afterwards as a separate,
    /// system-driven animation (see `PlayerPresenter` present completion).
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        .portrait
    }

    /// Changing the mask + notifying the controller makes UIKit animate the
    /// scene rotation (default behaviour of setNeedsUpdate...).
    func setPlayerOrientation(_ mask: UIInterfaceOrientationMask) {
        playerOrientation = mask
        setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    /// Rotate back to portrait first (animated), then dismiss once settled.
    func rotateToPortraitThenDismiss() {
        setPlayerOrientation(.portrait)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            guard let self, !self.isBeingDismissed else { return }
            OrientationGate.playerActive = false
            self.dismiss(animated: true)
        }
    }
}

/// Presents `PlayerView` through `PlayerHostingController` so UIKit owns both
/// the orientation rotation and the coordinated present/dismiss animations.
///
/// Mounted **once**, at the window root (`AppRootView`). It observes
/// `PlayerCenter`, so any page — home, series, episode — only has to call
/// `PlayerCenter.shared.play(_:client:)`; there is no per-page representable
/// that could stop updating once another page is pushed over it.
struct PlayerPresenter: UIViewControllerRepresentable {
    @ObservedObject var center: PlayerCenter

    func makeCoordinator() -> Coordinator { Coordinator(center: center) }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        attemptPresentation(from: uiViewController, coordinator: context.coordinator, attempt: 0)
    }

    /// Present, or dismiss when the center cleared the item. A modal cannot be
    /// presented while a page transition is in flight — UIKit silently drops the
    /// request — and dropping it would leave the player invisible forever, so the
    /// attempt is retried a few times instead.
    private func attemptPresentation(
        from uiViewController: UIViewController,
        coordinator: Coordinator,
        attempt: Int
    ) {
        guard let item = center.item, let client = center.client else {
            if let presented = coordinator.presented,
               presented === Self.presentedPlayer(from: uiViewController),
               !presented.isBeingDismissed, !presented.didRequestClose {
                // State cleared without the close button: rotate back, then dismiss.
                presented.didRequestClose = true
                presented.rotateToPortraitThenDismiss()
            }
            return
        }

        guard Self.presentedPlayer(from: uiViewController) == nil else { return }

        let presenter = Self.topmostPresenter(from: uiViewController)
        guard presenter.view.window != nil, presenter.transitionCoordinator == nil else {
            guard attempt < 6 else { return }
            Task { @MainActor [weak uiViewController] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let uiViewController, self.center.item != nil else { return }
                self.attemptPresentation(from: uiViewController, coordinator: coordinator, attempt: attempt + 1)
            }
            return
        }

        // Open the gate before presenting so the later landscape rotation is not
        // intersected down to portrait.
        OrientationGate.playerActive = true
        let controller = PlayerHostingController(
            rootView: AnyView(
                PlayerView(item: item, client: client) { coordinator.requestClose() }
            )
        )
        controller.onRequestClose = { coordinator.requestClose() }
        controller.presentationController?.delegate = coordinator
        coordinator.presented = controller
        // Present in portrait with a plain fade; only after the present
        // transition completes do we request landscape. UIKit animates the 90°
        // scene rotation (setNeedsUpdate... animates by default).
        presenter.present(controller, animated: true) { [weak controller] in
            Task { @MainActor in
                guard let controller, !controller.isBeingDismissed,
                      !controller.didRequestClose else { return }
                controller.setPlayerOrientation(.landscapeRight)
                // Let the 90° rotation settle, then tell PlayerView it is safe to
                // create the mpv surface in landscape geometry.
                try? await Task.sleep(for: .milliseconds(450))
                guard !controller.isBeingDismissed, !controller.didRequestClose else { return }
                NotificationCenter.default.post(name: OrientationController.landscapeReadyNotification, object: nil)
            }
        }
    }

    /// Window's deepest visible controller: climb to the root, then follow the
    /// presented chain and the navigation stack's visible page.
    @MainActor
    static func topmostPresenter(from viewController: UIViewController) -> UIViewController {
        var root = viewController
        while let parent = root.parent { root = parent }
        return deepest(from: root)
    }

    @MainActor
    private static func deepest(from controller: UIViewController) -> UIViewController {
        if let presented = controller.presentedViewController {
            return deepest(from: presented)
        }
        if let nav = controller as? UINavigationController, let visible = nav.visibleViewController {
            return deepest(from: visible)
        }
        if let tabs = controller as? UITabBarController, let selected = tabs.selectedViewController {
            return deepest(from: selected)
        }
        return controller
    }

    /// The player, wherever it sits in the presentation chain rooted at the
    /// window's root controller.
    @MainActor
    static func presentedPlayer(from viewController: UIViewController) -> PlayerHostingController? {
        var root = viewController
        while let parent = root.parent { root = parent }
        var current: UIViewController? = root
        while let controller = current {
            if let player = controller as? PlayerHostingController { return player }
            current = controller.presentedViewController
        }
        return nil
    }

    /// Drives the coordinated close and mirrors the center's state.
    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        private let center: PlayerCenter
        weak var presented: PlayerHostingController?

        init(center: PlayerCenter) {
            self.center = center
        }

        /// Close button: rotate back to portrait, then dismiss through UIKit.
        func requestClose() {
            guard let controller = presented, !controller.didRequestClose else {
                OrientationGate.playerActive = false
                center.close()
                return
            }
            controller.didRequestClose = true
            controller.rotateToPortraitThenDismiss()
            center.close()
        }

        /// System-driven dismissal: restore the gate and mirror the state back.
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            OrientationGate.playerActive = false
            center.close()
        }
    }
}

#endif
