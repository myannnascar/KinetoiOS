import SwiftUI
#if os(iOS)
import UIKit

/// Opens the app-level orientation gate while the player is on screen.
///
/// Apple (`UIApplicationDelegate.supportedInterfaceOrientationsFor`) says the
/// system intersects this mask with the view controller's supported
/// orientations before allowing rotation. `requestGeometryUpdate` alone
/// cannot rotate the scene if this gate stays at the Info.plist default.
/// Deprecated in iOS 27 in favour of the scene delegate, but still honoured;
/// the full-screen cover makes the player's own VC gate agree.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationController.allowedMask
    }
}
#endif

@main
struct KinetoIOSApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    init() {
        // Artwork is the bulk of what the app loads, and Jellyfin image URLs
        // change whenever the server regenerates a tag, so a large shared cache
        // is safe: same URL = same bytes. Without it every launch re-downloads
        // the whole home screen.
        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 512 * 1024 * 1024,
            diskPath: "kineto-images"
        )
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
        }
    }
}
