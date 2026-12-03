import SwiftUI
import MPVUI

/// LEGACY / UNUSED — kept only as a record of the M3-1 black-screen root cause.
/// PlayerView now uses MPVUI's official `MPVVideoPlayer` SwiftUI view. This
/// hand-rolled bridge only called `activateRenderingSurface()` and omitted
/// surface registration + window lifecycle handling, leaving mpv waiting for a
/// view forever (`state=loading`, `duration=0`). Do not re-adopt.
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
