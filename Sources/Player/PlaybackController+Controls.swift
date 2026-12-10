import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

extension PlaybackController {
    // MARK: - Runtime controls

    func togglePlayback() {
        // A Play tap after an interruption must go through the seek-rebuild
        // path, not a bare toggle on mpv's desynchronised renderer.
        if awaitingManualResume {
            if isPaused { resumeFromInterruption() }
            return
        }
        player.togglePlayback()
        isPaused = player.isPaused
    }

    func setPaused(_ paused: Bool) {
        if awaitingManualResume, !paused {
            resumeFromInterruption()
            return
        }
        if paused { player.pause() } else { player.play() }
        isPaused = paused
    }

    /// Absolute seek (progress slider). Server progress pump uses the new position.
    ///
    /// With interpolation on, mpv flushes its renderer asynchronously *after*
    /// seek returns. Frames in that window used to enter the 10-bit→8-bit
    /// conversion and get enqueued to a renderer mid-flush — the seek crash.
    /// Freeze the bridge, then use MPVUI's official `seekAndWait` (documented
    /// to wait for playback restart and readiness) and restore only once the
    /// new timeline is actually rendering.
    func seek(to seconds: Double) {
        let target = max(0, seconds)
        guard frameInterpolationEnabled else {
            player.seek(to: .seconds(target))
            return
        }
        seekToken &+= 1
        let token = seekToken
        isSeeking = true
        SampleBufferInterpolationBridge.shared.freezeForSeek()
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.player.seekAndWait(to: .seconds(target))
            } catch {
                // A newer seek, stop, or source replacement cancels the wait.
            }
            guard token == self.seekToken else { return }
            self.isSeeking = false
            SampleBufferInterpolationBridge.shared.unfreeze()
        }
    }

    func skip(by seconds: Double) {
        guard frameInterpolationEnabled else {
            player.seek(by: .seconds(seconds))
            return
        }
        seekToken &+= 1
        let token = seekToken
        isSeeking = true
        SampleBufferInterpolationBridge.shared.freezeForSeek()
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.player.seekAndWait(by: .seconds(seconds))
            } catch {
                // Cancelled by a newer seek / stop.
            }
            guard token == self.seekToken else { return }
            self.isSeeking = false
            SampleBufferInterpolationBridge.shared.unfreeze()
        }
    }

    func setVolume(_ value: Double) {
        player.setVolume(value)
        volume = value
    }

    func toggleMute() {
        player.toggleMute()
        isMuted = player.isMuted
    }

    func setRate(_ rate: Double) {
        player.setPlaybackRate(rate)
        playbackRate = rate
    }
}
