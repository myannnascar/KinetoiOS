import SwiftUI
import MPVUI

/// Bridges MPVUI's UIKit surface into SwiftUI. Unlike the old Tauri/WKWebView
/// approach there is no transparent-webview-over-video hack: the native video
/// layer is a normal SwiftUI view, so hit testing and layout stay simple.
struct MPVVideoView: UIViewRepresentable {
    let player: MPVPlayer

    func makeUIView(context: Context) -> MPVPlatformVideoPlayer {
        let surface = MPVPlatformVideoPlayer(player: player)
        surface.activateRenderingSurface()
        return surface
    }

    func updateUIView(_ uiView: MPVPlatformVideoPlayer, context: Context) {}

    static func dismantleUIView(_ uiView: MPVPlatformVideoPlayer, coordinator: ()) {
        uiView.detach()
    }
}
