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
/// - Presentation: `PlayerHostingController` overrides
///   `preferredInterfaceOrientationForPresentation`, so UIKit rotates to
///   landscape **as part of the present animation** (smooth, no snap).
/// - Dismissal: the controller leaves the hierarchy, so UIKit restores the
///   root's portrait **as part of the dismiss animation** — no landscape
///   flash of the underlying page.
/// - In-player toggle: we change the controller's mask and notify it; Apple's
///   `setNeedsUpdateOfSupportedInterfaceOrientations()` animates by default.
enum OrientationController {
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
