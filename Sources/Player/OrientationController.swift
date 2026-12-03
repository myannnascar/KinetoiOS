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
/// M4-12 asked only the VC gate via `requestGeometryUpdate` while the player
/// was presented as a `.sheet`. A page sheet doesn't fill the window on iPhone,
/// so the VC gate never applied and the request was denied. This revision
/// opens the app gate through `AppDelegate.supportedInterfaceOrientationsFor`
/// and presents the player with `.fullScreenCover`, so both gates agree.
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
        storedMask = orientation
        maskLock.unlock()

        guard let scene = activeScene else { return }
        // Notify the root controller *before* requesting geometry — the app
        // delegate mask changed, so the system must re-evaluate it.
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
