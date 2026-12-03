import SwiftUI
import UIKit

/// Requests an interface orientation for the scene that hosts the player.
///
/// SwiftUI has no public orientation API. Apple's supported path (iOS 16+) is
/// `UIWindowScene.requestGeometryUpdate(.iOS(interfaceOrientations:))` on the
/// scene, then telling the view controller its supported orientations changed.
/// This helper ONLY changes orientation — it never touches mpv's render
/// surface, so it does not repeat the M3-1 black-screen bridge mistake.
enum OrientationController {
    @MainActor
    static func lock(_ orientation: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first
        else { return }

        // Ask the system for the new geometry.
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation))

        // Let the hosting view controller re-evaluate what it supports.
        scene.windows.first?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    @MainActor
    static func unlock() {
        lock(.allButUpsideDown)
    }
}
