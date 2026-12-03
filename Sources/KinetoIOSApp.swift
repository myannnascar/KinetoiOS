import SwiftUI

@main
struct KinetoIOSApp: App {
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
