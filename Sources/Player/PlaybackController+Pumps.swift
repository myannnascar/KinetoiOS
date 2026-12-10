import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

extension PlaybackController {
    // MARK: - State pumps

    /// Single 500 ms heartbeat replacing the former three independent 500 ms
    /// poll loops (status / interpolation stats / progress), each of which woke
    /// the CPU twice a second even when idle. Apple's Energy Efficiency Guide
    /// says to invalidate repeating timers when no longer needed and to widen
    /// their interval when the work is not time-critical; this heartbeat does
    /// both: it widens to 1 s while no session is active, and it is one wake
    /// instead of three during playback.
    ///
    /// Ordering inside a beat is deliberate:
    ///  1. status/track reads + the one-shot `ready` edge (subtitle selection).
    ///     Kept synchronous and first so a slow progress upload can never
    ///     starve the `autoSubtitleAttempted` edge.
    ///  2. interpolation stats snapshot (short NSLock, no VideoToolbox/frame path).
    ///  3. progress position/duration + a 5 s report (every 10th beat).
    /// The report is fire-and-forget so the next beat is never delayed by the
    /// network; the `sessionReporter` 10-beat counter resets in `play()` so the first report is 5 s
    /// after that source starts, not after an arbitrary idle beat.
    func startHeartbeat() {
        heartbeatTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                // ---- 1. status / tracks (former startStatusPump) ----
                let state = player.state
                var text = "state=\(Self.stateLabel(state)) ready=\(player.isPlaybackReady)"
                // Only a *fatal* failure is a persistent red error pill.
                // MPVUI writes every error event into `lastError`, including
                // the non-fatal ones it explicitly publishes with
                // `fatal: false` (sub-add failures, seek errors, event queue
                // overflow). Reading `lastError` first — as the old code did —
                // turned a recoverable subtitle/HTTP hiccup into a stuck error
                // message after every pause/resume. `state.error` is non-nil
                // only for `state == .failed`, i.e. playback cannot continue;
                // that is the one condition the pill is meant for.
                // Non-fatal errors stay in `statusText` for diagnostics.
                if let fatal = state.error {
                    text += " err=\(fatal.message)"
                    if !audioInterrupted { errorMessage = fatal.message }
                } else if let nonFatal = player.lastError {
                    text += " err=\(nonFatal.message)"
                }
                // Only publish real changes: @Published fires on every assignment,
                // and this heartbeat runs twice a second while playing. Re-publishing
                // identical values re-evaluates the whole player body for nothing.
                assign(\.statusText, text)
                let isReady = player.isPlaybackReady
                assign(\.ready, isReady)
                // Auto-select an external subtitle only once the file is fully
                // loaded. MPVUI's `sub-add` runs only when `isFileLoaded` is
                // true; calling it earlier (the old fixed 600ms timer) failed
                // with "error running command" on slow loads and on any
                // pause/resume or seek that overlapped the timer. `ready` is
                // the heartbeat's proxy for that loaded state. This edge check
                // runs every beat, first, before any network work below.
                if isReady, !self.autoSubtitleAttempted {
                    self.autoSubtitleAttempted = true
                    self.autoSelectExternalSubtitleIfNeeded()
                }
                // After an interruption mpv's renderer restart can flip its
                // internal pause flag back to false. While we are waiting for
                // the user's explicit Play, keep our paused state instead of
                // mirroring that stale value — otherwise the button reads
                // "Pause" while the screen shows the cover.
                if !self.awaitingManualResume {
                    assign(\.isPaused, player.isPaused)
                }
                assign(\.subtitleTracks, player.subtitleTracks)
                assign(\.audioTracks, player.audioTracks)
                assign(\.volume, player.volume)
                assign(\.isMuted, player.isMuted)
                assign(\.playbackRate, player.playbackRate)
                assign(\.selectedSubtitleID, player.selectedSubtitle()?.id)
                assign(\.decoderLine, Self.decoderLine(player))

                // ---- 2. interpolation stats (former startInterpolationStatsPump) ----
                self.interpolationStats = self.frameInterpolationEnabled
                    ? SampleBufferInterpolationBridge.shared.stats.snapshot()
                    : nil

                // ---- 3. progress (former startPump) ----
                // The reporter is started/stopped alongside client/session, so
                // its tick is a no-op unless a session is active.
                if client != nil, session != nil {
                    position = Self.seconds(player.position)
                    duration = Self.seconds(player.duration)
                    // Safety net for the end of a file: some containers stop at the
                    // last frame without mpv reporting `.ended`, which used to leave
                    // the player sitting there instead of moving on.
                    if !finished, !isSeeking, duration > 1, position >= duration - 0.75 {
                        finished = true
                    }
                    // S2: one beat per 500 ms drives the reporter; it owns the
                    // 10-beat (5 s) counter and the fire-and-forget report.
                    sessionReporter.tick(position: position, paused: player.isPaused)
                }

                // Widening: no active session → 1 s instead of 500 ms. The beat
                // counter stays put while idle, so play() always starts at 0.
                try? await Task.sleep(for: session == nil ? .seconds(1) : .milliseconds(500))
            }
        }
    }

    /// End of file, straight from mpv's event stream (official `makeEventStream`).
    func startEventPump() {
        eventTask = Task { [weak self] in
            guard let self else { return }
            for await event in player.makeEventStream() {
                if Task.isCancelled { return }
                switch event.change {
                case let .stateChanged(state):
                    if state == .ended { finished = true }
                    if state == .playing { hasFrame = true }
                case let .readinessChanged(ready):
                    // mpv fires this on the playback restart, i.e. the first
                    // presented frame — the moment the artwork cover can go.
                    if ready { hasFrame = true }
                default:
                    break
                }
            }
        }
    }

    func assign<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<PlaybackController, T>,
        _ value: T
    ) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }


    /// Draw text subtitles in SwiftUI so CJK glyphs come from the system font.
    func startSubtitlePump() {
        let stream = player.makeTextSubtitleStream()
        subtitleTask = Task { [weak self] in
            for await snapshot in stream {
                guard let self, !Task.isCancelled else { return }
                subtitleText = snapshot.text
            }
        }
    }
}
