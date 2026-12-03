import SwiftUI
import UIKit

/// Controls the app-wide interface orientation while the player is on screen.
///
/// Apple's `UIViewController.supportedInterfaceOrientations` docs state that
/// rotation requires agreement between three gates: the app's supported
/// orientations (Info.plist / app delegate), the root or topmost view
/// controller **that fills the window**, and the device's capabilities.
/// `UIWindowScene.requestGeometryUpdate` only *asks* — it cannot override a
/// closed gate.
///
/// The player is presented with `.fullScreenCover` so its controller fills the
/// window, and `AppDelegate` opens the app-level gate via `allowedMask`.
///
/// Animation: Apple's `setNeedsUpdateOfSupportedInterfaceOrientations()` docs
/// say "By default, this method animates any changes to orientation."
/// Therefore geometry is requested **once, only when the mask changes**.
/// Repeated requests (the M4-13 retry loop) re-applied geometry each time and
/// cut the system rotation animation into an instant, flash-like snap.
enum OrientationController {
    /// Guarded because the app delegate is called on UIKit's callback thread.
    private static let maskLock = NSLock()
    private static var storedMask: UIInterfaceOrientationMask = .allButUpsideDown

    /// Read from `AppDelegate.application(_:supportedInterfaceOrientationsFor:)`.
    nonisolated static var allowedMask: UIInterfaceOrientationMask {
        maskLock.lock()
        defer { maskLock.unlock() }
        return storedMask
    }

    @MainActor
    static func lock(_ orientation: UIInterfaceOrientationMask) {
        maskLock.lock()
        let changed = storedMask != orientation
        storedMask = orientation
        maskLock.unlock()

        // Only ask for a geometry change when the mask actually changed:
        // re-requesting an already-active orientation cancels the in-flight
        // rotation animation and produces a visible snap.
        guard changed, let scene = activeScene else { return }
        scene.windows.first(where: { $0.isKeyWindow })?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { error in
            NSLog("Orientation request denied: \(error.localizedDescription)")
        }
    }

    @MainActor
    static func unlock() {
        lock(.allButUpsideDown)
    }

    /// True when the scene is actually showing a landscape orientation.
    @MainActor
    static var isLandscape: Bool {
        activeScene?.effectiveGeometry.interfaceOrientation.isLandscape ?? false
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
