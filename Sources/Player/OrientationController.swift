import SwiftUI
import UIKit

#if os(iOS)

/// Drives the player's orientation through the presented view controller.
///
/// Apple's `UIViewController.supportedInterfaceOrientations` docs say rotation
/// is decided by "the root view controller or the topmost modal view
/// controller that fills the window", intersected with the app's supported
/// orientations (Info.plist). The player is a full-screen modal, so its
/// `PlayerHostingController` is that controller.
///
/// - Presentation: the modal is presented in portrait (plain fade), then the
///   presenter flips this controller to landscape in the present completion —
///   UIKit animates the 90° scene rotation as its own, distinct animation.
/// - Dismissal: `PlayerHostingController.rotateToPortraitThenDismiss()` first
///   animates back to portrait, then dismisses — no landscape flash.
/// - In-player toggle: we change the controller's mask and notify it; Apple's
///   `setNeedsUpdateOfSupportedInterfaceOrientations()` animates by default.
enum OrientationController {
    /// Posted once the presented player has rotated into landscape and the
    /// scene geometry is settled. `PlayerView` waits for this before creating
    /// the mpv rendering surface — activating it in portrait leaves its video
    /// viewport sized for portrait, which produces the half-screen/black-band
    /// corruption after rotation (M3-1 root-cause note in MPVVideoView.swift).
    static let landscapeReadyNotification = Notification.Name("player.landscapeReady")

    /// Apply an orientation to the live player controller and let UIKit
    /// animate the change. No geometry re-request loop: repeated requests
    /// cancel the in-flight rotation animation and cause a snap.
    @MainActor
    static func setPlayerOrientation(_ mask: UIInterfaceOrientationMask) {
        guard let player = activePlayerController else { return }
        player.playerOrientation = mask
        player.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    /// True when the scene is actually showing a landscape orientation.
    @MainActor
    static var isLandscape: Bool {
        activeScene?.effectiveGeometry.interfaceOrientation.isLandscape ?? false
    }

    @MainActor
    private static var activePlayerController: PlayerHostingController? {
        guard let scene = activeScene else { return nil }
        var controller = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? scene.windows.first?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller as? PlayerHostingController
    }

    @MainActor
    private static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
    }
}

#endif
