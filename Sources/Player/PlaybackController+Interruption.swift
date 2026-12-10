import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

extension PlaybackController {
    // MARK: - Audio interruption handling

    /// Screen lock is detected with `UIApplication.willResignActive`: it fires
    /// synchronously before the process is suspended, so pausing actually
    /// executes. We deliberately do NOT use `AVAudioSession.didBecomeInactive`
    /// as a start signal — mpv calls `setActive:NO` itself on stop(), and that
    /// `.app` deactivation is indistinguishable from a system one by the time
    /// the delayed main-queue observer runs (it would pause a fresh episode).
    /// End signals are idempotent and both are observed so whichever arrives
    /// first re-expands the UI.
    func startAudioLifecycleObservers() {
        let center = NotificationCenter.default
        #if os(iOS)
        audioObserverTokens.append(center.addObserver(forName: UIApplication.willResignActiveNotification,
                                   object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleAudioInterruptionBegan() }
        })
        audioObserverTokens.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                   object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleAudioInterruptionEnded() }
        })
        #endif
        audioObserverTokens.append(center.addObserver(forName: AVAudioSession.didBecomeActiveNotification,
                           object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleAudioInterruptionEnded() }
        })
    }

    func handleAudioInterruptionBegan() {
        // Only a real playback session can be interrupted. De-duplicate the
        // UIKit + audio-session signals so the captured position is stable.
        guard session != nil, !audioInterrupted else { return }
        audioInterrupted = true
        interruptionPosition = max(0, Self.seconds(player.position))
        player.pause()
        isPaused = true
        awaitingManualResume = true
        // mpv logs audio-device errors while the session is inactive; those
        // are transient and must not become a permanent error pill.
        errorMessage = nil
    }

    func handleAudioInterruptionEnded() {
        guard audioInterrupted else { return }
        audioInterrupted = false
        errorMessage = nil
        // Stay paused (user decision). The UI keeps the cover + Play button.
        isPaused = true
        // Both UIKit and audio-session "active" signals call this; the guard
        // makes them idempotent, so exactly one nudge is delivered on unlock.
        resumeUINudge &+= 1
        attachFrameInterpolation()
    }

    /// Resume after a system interruption. A bare `play()` reuses mpv's
    /// renderer whose audio clock was restarted by the lock-screen flush
    /// (mpv: "this will cause desync") — that is the seconds-long A/V offset.
    /// Seeking to the captured position makes mpv reset `end_time_av` and
    /// re-derive both clocks from the same PTS, so audio and picture start
    /// together. `seekAndWait` preserves our paused intent, then we play.
    func resumeFromInterruption() {
        guard awaitingManualResume else { return }
        awaitingManualResume = false
        audioInterrupted = false
        errorMessage = nil
        let target = interruptionPosition

        if frameInterpolationEnabled {
            seekToken &+= 1
            let token = seekToken
            isSeeking = true
            SampleBufferInterpolationBridge.shared.freezeForSeek()
            Task { [weak self] in
                guard let self else { return }
                do { _ = try await self.player.seekAndWait(to: .seconds(target)) } catch {}
                guard token == self.seekToken else { return }
                self.isSeeking = false
                SampleBufferInterpolationBridge.shared.unfreeze()
                self.player.play()
                self.isPaused = false
            }
        } else {
            Task { [weak self] in
                guard let self else { return }
                do { _ = try await self.player.seekAndWait(to: .seconds(target)) } catch {}
                self.player.play()
                self.isPaused = false
            }
        }
    }
}
