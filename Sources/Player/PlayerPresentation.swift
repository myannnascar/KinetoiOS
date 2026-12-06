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

    /// Attach the invisible MPVolumeView to this window once the player owns it,
    /// so the volume gesture can drive system volume. Plain UIKit: a
    /// `UIViewRepresentable` for a 1×1 hidden slider crashed SwiftUI's
    /// representable machinery (see `SystemVolume`).
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let window = view.window {
            SystemVolume.shared.install(in: window)
        }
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
        // Present from the deepest visible controller, not from this embedded
        // one. A page pushed later (e.g. the episode page) sits *above* this
        // controller in the navigation stack, and presenting from a covered
        // controller either defers the modal or shows it underneath the pushed
        // page — which is why tapping Play on the episode page looked dead until
        // the page was popped.
        let existing = Self.presentedPlayer(from: uiViewController)
        if let item, existing == nil {
            let presenter = Self.topmostPresenter(from: uiViewController)
            // Open the gate before presenting so the later landscape rotation
            // is not intersected down to portrait.
            OrientationGate.playerActive = true
            let controller = PlayerHostingController(
                rootView: AnyView(
                    PlayerView(item: item, client: client) { context.coordinator.requestClose() }
                )
            )
            controller.onRequestClose = onRequestClose
            controller.presentationController?.delegate = context.coordinator
            context.coordinator.presented = controller
            // Present in portrait with a plain fade; only after the present
            // transition completes do we request landscape. UIKit animates the
            // 90° scene rotation (setNeedsUpdate... animates by default). Doing
            // it mid-presentation is why M4-17 showed no animation at all.
            presenter.present(controller, animated: true) { [weak controller] in
                Task { @MainActor in
                    guard let controller, !controller.isBeingDismissed,
                          !controller.didRequestClose else { return }
                    controller.setPlayerOrientation(.landscapeRight)
                    // Let the 90° rotation settle, then tell PlayerView it is
                    // safe to create the mpv surface in landscape geometry.
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !controller.isBeingDismissed, !controller.didRequestClose else { return }
                    NotificationCenter.default.post(name: OrientationController.landscapeReadyNotification, object: nil)
                }
            }
        } else if item == nil,
                  let presented = Self.presentedPlayer(from: uiViewController),
                  // Only the presenter that owns the modal may tear it down.
                  // Several screens carry a `PlayerPresenter` (home and detail),
                  // and a presenter with a nil item must not close a player that
                  // another screen opened.
                  presented === context.coordinator.presented,
                  !presented.isBeingDismissed, !presented.didRequestClose {
            // SwiftUI state cleared without the close button (e.g. parent pop):
            // rotate back, then dismiss.
            presented.didRequestClose = true
            presented.rotateToPortraitThenDismiss()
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

    /// Keeps SwiftUI's `item` in sync and drives the coordinated close.
    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onRequestClose: () -> Void
        weak var presented: PlayerHostingController?

        init(onRequestClose: @escaping () -> Void) {
            self.onRequestClose = onRequestClose
        }

        /// Close button: rotate back to portrait, then dismiss through UIKit.
        func requestClose() {
            guard let controller = presented, !controller.didRequestClose else {
                OrientationGate.playerActive = false
                onRequestClose()
                return
            }
            controller.didRequestClose = true
            controller.rotateToPortraitThenDismiss()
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
