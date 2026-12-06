import SwiftUI

#if os(iOS)
import AVFAudio
import MediaPlayer
import UIKit

/// System output volume, driven from the player's vertical swipe.
///
/// iOS has no per-app volume. Apple, `AVAudioSession.outputVolume`: "Only the user
/// can directly set the system volume. Provide a volume control in your app, using
/// MPVolumeView", and `MPVolumeView`: "A slider control for setting the system
/// audio output volume". MPVUI's mpv build also bypasses hardware volume on iOS
/// ("iOS/tvOS hardware volume bypasses mpv; software gain 仅 macOS"), so the old
/// `MPVPlayer.setVolume` had no audible effect here. The swipe therefore drives
/// the system volume through the MPVolumeView slider (user decision 2026-12-05,
/// 方案 A).
///
/// The hidden `MPVolumeView` is attached with plain UIKit, **not** through a
/// `UIViewRepresentable`: Apple's `UIViewRepresentable` documentation says
/// "SwiftUI fully controls the layout of the UIKit view's `center`, `bounds`,
/// `frame`, and `transform` properties. Don't directly set these layout-related
/// properties on the view managed by a `UIViewRepresentable` instance from your
/// own code because that conflicts with SwiftUI and results in undefined
/// behavior." A 1×1 hidden representable broke exactly there — assertion inside
/// `UIViewRepresentable._makeView` (crash log `KinetoiOS-2026-12-06-140346.ips`).
@MainActor
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()

    /// 0…100, the current system volume.
    @Published private(set) var level: Double = 0
    /// False when the slider cannot be found (no audio route): the HUD then says
    /// to use the hardware buttons instead of pretending to work.
    @Published private(set) var isAvailable = false

    private weak var volumeView: MPVolumeView?
    private weak var slider: UISlider?

    /// Attach the invisible volume view to the player's window. Must stay in the
    /// hierarchy and must not be `isHidden`, or its slider stops updating.
    func install(in window: UIWindow) {
        if let view = volumeView, view.window === window {
            if slider == nil { resolveSlider() }
            return
        }

        volumeView?.removeFromSuperview()
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.showsVolumeSlider = true
        view.showsRouteButton = false
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        window.addSubview(view)
        volumeView = view
        resolveSlider()
    }

    func refresh() {
        level = Double(AVAudioSession.sharedInstance().outputVolume) * 100
        if slider == nil { resolveSlider() }
    }

    /// Drive the system volume. Returns false when it cannot be done.
    @discardableResult
    func set(_ percent: Double) -> Bool {
        let clamped = min(100, max(0, percent))
        if slider == nil { resolveSlider() }
        guard let slider else { return false }
        slider.setValue(Float(clamped / 100), animated: false)
        slider.sendActions(for: .valueChanged)
        level = clamped
        return true
    }

    private func resolveSlider() {
        guard let found = Self.findSlider(in: volumeView) else { return }
        slider = found
        isAvailable = true
    }

    /// `MPVolumeView`'s slider is a `UISlider` but there is no public accessor, so
    /// it is located by walking the subviews (public API composition, no private
    /// selector, no subclassing — Apple: "You can't subclass the MPVolumeView
    /// class").
    private static func findSlider(in view: UIView?) -> UISlider? {
        guard let view else { return nil }
        for sub in view.subviews {
            if let slider = sub as? UISlider { return slider }
            if let found = findSlider(in: sub) { return found }
        }
        return nil
    }
}
#endif
