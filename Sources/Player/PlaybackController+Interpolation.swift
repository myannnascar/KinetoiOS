import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

extension PlaybackController {
    // MARK: - Frame interpolation

    /// User switch. Persisted, default off, and forced off on unsupported
    /// hardware. Toggling off restores the untouched MPV output path.
    func setFrameInterpolationEnabled(_ enabled: Bool) {
        let next = enabled && frameInterpolationAvailable
        frameInterpolationEnabled = next
        UserDefaults.standard.set(enabled, forKey: Self.frameInterpolationDefaultsKey)
        SampleBufferInterpolationBridge.shared.setEnabled(next)
        SampleBufferInterpolationBridge.shared.invalidate()
    }

    /// Re-attaches the bridge after the landscape mpv surface has been created.
    func attachFrameInterpolation() {
        guard frameInterpolationEnabled else { return }
        SampleBufferInterpolationBridge.shared.attachIfNeeded()
    }

    /// PlayerView teardown only (not called by auto-advance): leaves the saved
    /// preference and the runtime hook intact, and just suspends processing.
    /// A later attach restores it without requiring the user to toggle again.
    func teardownFrameInterpolation() {
        SampleBufferInterpolationBridge.shared.suspendForTeardown()
    }
}
