import SwiftUI
import UIKit

/// Requests an interface orientation for the scene that hosts the player.
///
/// SwiftUI has no public orientation API. Apple's supported path (iOS 16+) is
/// `UIWindowScene.requestGeometryUpdate(.iOS(interfaceOrientations:))` on the
/// scene, with the **topmost presented view controller** notified through
/// `setNeedsUpdateOfSupportedInterfaceOrientations()` first — the player is
/// presented as a `.sheet`, so the app's root controller is not the one that
/// decides rotation. The app/window delegate's supported orientations are
/// intersected with this controller's, which is why asking only the root was
/// silently denied in M4-9/M4-11.
///
/// This helper ONLY changes orientation — it never touches mpv's render
/// surface, so it does not repeat the M3-1 black-screen bridge mistake.
enum OrientationController {
    @MainActor
    static func lock(_ orientation: UIInterfaceOrientationMask) {
        guard let scene = activeScene else { return }
        guard let controller = scene.topViewController else { return }

        // Tell the controller that decides rotation that its supported
        // orientations changed *before* asking the scene for new geometry.
        controller.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
            // A denial is non-fatal (e.g. the sheet is still animating in);
            // the next attempt retries. Kept for diagnostics only.
            NSLog("Orientation request denied: \(error.localizedDescription)")
        }
    }

    @MainActor
    static func unlock() {
        lock(.allButUpsideDown)
    }

    /// True when the scene is actually showing a landscape orientation.
    /// Used to keep the player's toggle icon in sync with the device rather
    /// than with an assumption.
    @MainActor
    static var isLandscape: Bool {
        guard let scene = activeScene else { return false }
        return scene.effectiveGeometry.interfaceOrientation.isLandscape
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

private extension UIWindowScene {
    /// The controller at the end of the presentation chain. A `.sheet` wraps
    /// `PlayerView` in its own hosting controller above the root, and UIKit
    /// intersects its supported orientations with the app's — so it is the
    /// controller that must be told about an orientation change.
    @MainActor
    var topViewController: UIViewController? {
        var controller = windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? windows.first?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller
    }
}
