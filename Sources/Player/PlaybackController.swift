import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

/// Owns the MPV player, the server-authoritative progress pump (铁律 3),
/// and every runtime control the player UI exposes.
@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var statusText: String = "idle"
    @Published private(set) var ready = false
    @Published private(set) var isPaused = false
    @Published private(set) var isMuted = false
    @Published private(set) var volume: Double = 100
    @Published private(set) var playbackRate: Double = 1
    @Published private(set) var subtitleTracks: [MPVMediaTrack] = []
    @Published private(set) var audioTracks: [MPVMediaTrack] = []
    @Published private(set) var selectedSubtitleID: MPVMediaTrackIdentifier?
    @Published private(set) var subtitleText: String = ""
    @Published private(set) var externalSubtitles: [JFMediaStream] = []
    /// Set from MPVUI's own event stream when the file reaches its end, so the
    /// UI can queue the next episode instead of sitting on a spinner.
    @Published private(set) var finished = false
    /// True after a system audio interruption (screen lock, call): playback is
    /// paused and waits for the user to tap Play. The UI shows the cover and
    /// expanded controls instead of auto-resuming, which used to start audio
    /// before the video surface was rebuilt (seconds of sound-only playback).
    @Published private(set) var awaitingManualResume = false
    /// Incremented when the app returns to the foreground so PlayerView can
    /// force the chrome open again. `awaitingManualResume` is set while the
    /// app is backgrounded, where SwiftUI doesn't re-render; on unlock its
    /// value is unchanged, so a plain `onChange` never fires.
    @Published private(set) var resumeUINudge: Int = 0
    /// "硬解 · VideoToolbox" / "软解", reported by mpv instead of guessed.
    @Published private(set) var decoderLine: String?
    /// First frame is on screen. The player covers the black canvas with the
    /// title's artwork until this flips, so opening a video looks like a
    /// cross-fade instead of a blank wait.
    @Published private(set) var hasFrame = false
    /// Real-time 2× frame interpolation (VideoToolbox low-latency processor).
    /// Default off; only offered on devices/reporting capability.
    @Published private(set) var frameInterpolationAvailable = false
    @Published private(set) var frameInterpolationEnabled = false
    /// Snapshot of the one-second sliding windows, refreshed every 500 ms.
    /// Nil means the user switch is off; the UI says "未启用" instead of
    /// showing zero counters that could be mistaken for measurement.
    @Published private(set) var interpolationStats: FrameInterpolationStats.Snapshot?
    private static let frameInterpolationDefaultsKey = "player.frameInterpolation"

    /// MPVUI renders no Chinese glyphs itself (official: "MPVUI ships no fonts").
    /// Intercept plain-text subtitles and draw them with SwiftUI's system font,
    /// which always includes CJK glyphs. Enabled BEFORE load so mpv never flashes
    /// its own tofu-box renderer.
    /// MPVUI ships no fonts. Plain text subtitles are intercepted and drawn by
    /// SwiftUI, but **ASS/SSA effects and bitmaps still render inside mpv**
    /// (official API comment). Those need a real CJK font, so we bundle
    /// Noto Sans CJK SC (SIL OFL) and force it as the ASS font family — otherwise
    /// effect subtitles show □ boxes even though SRT looks correct.
    /// mpv/libass scans a *directory* for fonts. XcodeGen may place resources
    /// either at the bundle root or inside `Resources/`, so normalize both into
    /// one Application Support directory before the player is created.
    private static let subtitleFontsDir: String = {
        let fm = FileManager.default
        let dir = (fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory).appendingPathComponent("Fonts", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let candidates = [
            Bundle.main.url(forResource: "NotoSansCJKsc-Regular", withExtension: "otf"),
            Bundle.main.bundleURL.appendingPathComponent("Resources/NotoSansCJKsc-Regular.otf")
        ]
        let destination = dir.appendingPathComponent("NotoSansCJKsc-Regular.otf")
        if !fm.fileExists(atPath: destination.path),
           let source = candidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }) {
            try? fm.copyItem(at: source, to: destination)
        }
        return dir.path
    }()

    let player = MPVPlayer(configuration: .init(
        additionalOptions: [
            "sub-fonts-dir": PlaybackController.subtitleFontsDir,
            "sub-font": "Noto Sans CJK SC",
            "sub-ass-force-style": "FontName=Noto Sans CJK SC",
            "sub-border-size": "2",
            "sub-shadow-offset": "1"
        ],
        automaticallyPlays: true,
        // mpv's cache-pause gate: waiting for a whole second of media before the
        // first frame is a visible delay on every single play. 400ms is enough to
        // stay smooth on a LAN and starts noticeably sooner.
        initialBufferDuration: .milliseconds(400),
        logLevel: .error
    ))
    private var client: JFClient?
    private var session: JFSession?
    /// One 500 ms heartbeat replaces the three independent 500 ms poll loops
    /// (status, interpolation stats, progress). See `startHeartbeat`.
    private var heartbeatTask: Task<Void, Never>?
    /// Counts 500 ms beats while a session is active; reset on play() so the
    /// first server progress report is exactly 5 s after the source starts.
    private var progressTick = 0
    private var subtitleTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var audioLifecycleTask: Task<Void, Never>?
    private var audioObserverTokens: [NSObjectProtocol] = []
    private var currentItemID: String?
    private var currentMediaSourceID: String?
    /// External subtitle auto-selection is attempted once per source, only after
    /// mpv reports playback ready (file loaded). See `autoSelectExternalSubtitleIfNeeded`.
    private var autoSubtitleAttempted = false

    // MARK: - Audio interruption (iOS 27 lifecycle notifications)
    // Locking the screen deactivates the app's audio session. mpv then logs
    // audio errors that used to be shown as a permanent player error, and
    // playback stayed paused after unlocking. iOS 27 model: audio session
    // deactivation/resumption instead of begin/end interruption; adopt these
    // per Apple "Handling audio interruptions".
    private var audioInterrupted = false
    /// mpv position captured when the interruption began. Resume seeks to just
    /// before it so A/V clocks are rebuilt from one PTS instead of a bare
    /// play() on mpv's flushed desynchronised renderer.
    private var interruptionPosition: Double = 0

    func fail(_ message: String) {
        errorMessage = message
    }

    /// mpv logs a handful of HTTP/network messages at *error* level that it
    /// always recovers from in-process. They must not become a permanent red
    /// error pill — that made a normally playing video look broken to the user
    /// after every pause/resume. Keep this list tight and explicit: anything
    /// not matched here still reaches the error UI, so real failures stay
    /// visible.
    ///
    /// Official basis: FFmpeg `libavformat/http.c` emits "Stream ends
    /// prematurely at %ld, should be %ld" when a response ends before
    /// Content-Length; mpv/lavf reconnects via Range and continues (FFmpeg
    /// trac ticket #9429). Jellyfin `/Videos/{id}/stream?Static=true` is such
    /// a fixed-length HTTP stream.
    private static func isRecoverableStreamLog(_ text: String) -> Bool {
        text.contains("Stream ends prematurely")
    }

    init() {
        player.logHandler = { [weak self] message in
            guard let self, !self.audioInterrupted else { return }
            // All libavcodec video-decoder diagnostics carry mpv's
            // "ffmpeg/video" log prefix (mpv common/av_log.c registers the
            // decoder log as `mp_log_new("ffmpeg") -> "video"`; MPVUI uses the
            // same prefix for its native diagnostics). A locked/unlocked
            // screen invalidates the VideoToolbox session, producing a family
            // of error strings there — "Failed to decode frame (invalid
            // session, -12903)", "vt decoder cb: output image buffer is null:
            // -12909", "hardware accelerator failed to decode picture" — for
            // every hardware codec (h264/hevc/h265/vp9/av1 all funnel through
            // ff_videotoolbox_common_end_frame). FFmpeg sets reconfig_needed
            // and rebuilds the session, so playback continues. Filtering by
            // prefix covers every error code and codec; real playback failures
            // are a separate typed channel (lastError/state.error) shown by
            // the status pump.
            guard message.prefix != "ffmpeg/video" else { return }
            // HTTP demuxer messages such as "Stream ends prematurely at N,
            // should be M" are emitted at AV_LOG_ERROR by FFmpeg's http
            // protocol when a server closes a connection before the declared
            // Content-Length is fully read. This is a *recoverable* condition:
            // mpv/lavf reconnects with a Range request and resumes at the same
            // byte offset (FFmpeg trac #9429). It is especially common when a
            // Jellyfin Static stream is paused/resumed — the server drops the
            // idle connection while paused, then mpv reopens it. The picture
            // keeps playing, so surfacing it as a red error pill is misleading.
            // Genuine failures still arrive via state.error (state == .failed).
            guard !Self.isRecoverableStreamLog(message.message) else { return }
            if message.level == .error || message.level == .fatal {
                self.errorMessage = "mpv: \(message.message)"
            }
        }
        // Text interception must be on before any source is loaded.
        player.setTextSubtitleInterceptionEnabled(true)
        // Needed for the decoder figure shown in the status line.
        player.setDiagnosticsEnabled(true)
        frameInterpolationAvailable = FrameInterpolationManager.isSupported()
        SampleBufferInterpolationBridge.shared.bind(player: player)
        let requested = UserDefaults.standard.bool(forKey: Self.frameInterpolationDefaultsKey)
            && frameInterpolationAvailable
        frameInterpolationEnabled = requested
        if requested {
            SampleBufferInterpolationBridge.shared.setEnabled(true)
        }
        startHeartbeat()
        startSubtitlePump()
        startEventPump()
        startAudioLifecycleObservers()
    }

    // MARK: - Audio interruption handling

    /// Screen lock is detected with `UIApplication.willResignActive`: it fires
    /// synchronously before the process is suspended, so pausing actually
    /// executes. We deliberately do NOT use `AVAudioSession.didBecomeInactive`
    /// as a start signal — mpv calls `setActive:NO` itself on stop(), and that
    /// `.app` deactivation is indistinguishable from a system one by the time
    /// the delayed main-queue observer runs (it would pause a fresh episode).
    /// End signals are idempotent and both are observed so whichever arrives
    /// first re-expands the UI.
    private func startAudioLifecycleObservers() {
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

    deinit {
        for token in audioObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    private func handleAudioInterruptionBegan() {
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

    private func handleAudioInterruptionEnded() {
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

    // MARK: - Playback

    func play(
        url: URL,
        startSeconds: Double,
        client: JFClient,
        session: JFSession,
        externalSubtitles: [JFMediaStream]
    ) {
        stop()
        self.client = client
        self.session = session
        self.currentItemID = session.itemID
        self.currentMediaSourceID = session.mediaSourceID
        self.externalSubtitles = externalSubtitles
        errorMessage = nil
        finished = false
        awaitingManualResume = false
        audioInterrupted = false
        interruptionPosition = 0
        hasFrame = false
        decoderLine = nil
        autoSubtitleAttempted = false
        // New source = new frame-interpolation generation. No old frame may
        // survive into this playback period.
        SampleBufferInterpolationBridge.shared.invalidate()
        // A new source can replace the native sample-buffer renderer. Re-attach
        // now and keep retrying briefly until MPVUI inserts its video layer.
        SampleBufferInterpolationBridge.shared.attachIfNeeded()

        player.load(url, playAutomatically: true, startTime: .seconds(max(0, startSeconds)))
        isPaused = false

        // Auto-select the first external subtitle is driven by the status pump
        // on the first `ready` edge (see `autoSubtitleAttempted`). A fixed
        // 600ms sleep used to fire while the file was still loading or while a
        // resume/seek was in flight; MPVUI executes `sub-add` only when the
        // file is loaded, so the command failed with "error running command".
        Task { [weak self] in
            guard let self else { return }
            try? await client.reportStart(session: session, ticks: Self.ticks(startSeconds))
        }
        // Reset the progress beat so the first 5 s report is measured from this
        // source's start, not from however many idle beats elapsed before play.
        progressTick = 0
    }

    /// Load a Jellyfin external subtitle stream into mpv, then select it.
    func loadExternalSubtitle(_ stream: JFMediaStream) {
        guard let itemID = currentItemID, let sourceID = currentMediaSourceID, let client else { return }
        let format = (stream.codec ?? "srt").lowercased()
        let supported = ["srt", "vtt", "ass", "ssa", "sub"].contains(format) ? format : "srt"
        let url = client.subtitleURL(
            itemID: itemID,
            mediaSourceID: sourceID,
            streamIndex: stream.index,
            format: supported
        )
        guard let subtitleURL = URL(string: url) else { return }
        player.loadExternalSubtitle(subtitleURL, selecting: .primary)
    }

    private func autoSelectExternalSubtitleIfNeeded() {
        guard player.subtitleTracks.isEmpty, let first = externalSubtitles.first else { return }
        loadExternalSubtitle(first)
    }

    func selectSubtitle(_ track: MPVMediaTrack) {
        player.selectTrack(track.id)
        selectedSubtitleID = track.id
    }

    func disableSubtitle() {
        player.disableTrack(.subtitle)
        selectedSubtitleID = nil
        subtitleText = ""
    }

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

    /// Monotonic token: a late seek completion must not restore interpolation
    /// while a newer seek is still in flight or after the player was stopped.
    private var seekToken: UInt64 = 0
    /// True while `seekAndWait` is in flight. The end-of-file safety net must
    /// not mistake a seek near the tail for a real end and auto-advance.
    private var isSeeking = false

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

    /// Stops the engine first and reports the final position afterwards. The
    /// player is cleared synchronously: auto-advance calls `play()` right after
    /// `stop()`, and a deferred teardown would kill the episode that just started.
    func stop() {
        // The heartbeat is intentionally left running: auto-advance calls
        // play() immediately after stop(), and it widens to 1 s on its own once
        // `session` clears. Only the progress beat counter is reset below.
        // Invalidate any in-flight seek-and-unfreeze Task so it cannot restore
        // interpolation after teardown.
        seekToken &+= 1
        isSeeking = false

        let client = self.client
        let session = self.session
        // Read mpv's live position instead of the 500ms-polled `position`
        // snapshot so the final resume point is accurate to the moment of exit.
        let finalTicks = Self.ticks(Self.seconds(player.position))

        // Ordered teardown: bypass + drop in-flight interpolation work BEFORE
        // mpv detaches its display layer. A deferred VideoToolbox completion
        // enqueueing to a renderer mid-detach was the close-time crash.
        SampleBufferInterpolationBridge.shared.shutdown()
        player.stop()

        self.client = nil
        self.session = nil
        self.currentItemID = nil
        self.currentMediaSourceID = nil
        position = 0
        duration = 0
        subtitleText = ""
        finished = false
        hasFrame = false
        decoderLine = nil
        awaitingManualResume = false
        audioInterrupted = false
        interruptionPosition = 0

        if let client, let session {
            Task {
                try? await client.reportStop(session: session, ticks: finalTicks)
            }
        }
    }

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
    /// network; `progressTick` resets in `play()` so the first report is 5 s
    /// after that source starts, not after an arbitrary idle beat.
    private func startHeartbeat() {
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
                if let client, let session {
                    position = Self.seconds(player.position)
                    duration = Self.seconds(player.duration)
                    // Safety net for the end of a file: some containers stop at the
                    // last frame without mpv reporting `.ended`, which used to leave
                    // the player sitting there instead of moving on.
                    if !finished, !isSeeking, duration > 1, position >= duration - 0.75 {
                        finished = true
                    }
                    progressTick += 1
                    if progressTick % 10 == 0 {
                        let reportTicks = Self.ticks(position)
                        let reportPaused = player.isPaused
                        let reportPosition = position
                        let reportEnabled = frameInterpolationEnabled
                        // Fire-and-forget: never let a slow server delay the
                        // next heartbeat (which carries the ready edge). The
                        // captured values are already unwrapped locals, so the
                        // task needs no reference to self.
                        Task {
                            try? await client.reportProgress(
                                session: session, ticks: reportTicks, paused: reportPaused
                            )
                            // Optional developer telemetry (off by default, silent).
                            // Read the bridge stats directly: `interpolationStats` is
                            // nil while the user switch is off, but acceptance needs
                            // to observe enqueueEvents in exactly that state.
                            let t = Telemetry.shared
                            if t.enabled {
                                let s = SampleBufferInterpolationBridge.shared.stats.snapshot()
                                t.send(
                                    enqueueEvents: s.enqueueEvents,
                                    lateCompletionCount: s.lateCompletionCount,
                                    timeouts: s.timeouts,
                                    interpolationEnabled: reportEnabled,
                                    positionSeconds: reportPosition
                                )
                            }
                        }
                    }
                }

                // Widening: no active session → 1 s instead of 500 ms. The beat
                // counter stays put while idle, so play() always starts at 0.
                try? await Task.sleep(for: session == nil ? .seconds(1) : .milliseconds(500))
            }
        }
    }

    /// End of file, straight from mpv's event stream (official `makeEventStream`).
    private func startEventPump() {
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

    private func assign<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<PlaybackController, T>,
        _ value: T
    ) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    /// mpv reports the active decoder; software decoding is a real state, not a
    /// missing value, so it is shown as well.
    private static func decoderLine(_ player: MPVPlayer) -> String? {
        switch player.playbackDiagnostics.decoder.session {
        case .hardware(let name): return "硬解 · \(prettyDecoder(name))"
        case .software: return "软解"
        case .unknown: break
        }
        if let hw = player.mediaInformation.hardwareDecoder, !hw.isEmpty {
            return "硬解 · \(prettyDecoder(hw))"
        }
        return nil
    }

    private static func prettyDecoder(_ raw: String) -> String {
        switch raw.lowercased() {
        case "videotoolbox": return "VideoToolbox"
        case "videotoolbox-copy": return "VideoToolbox (copy)"
        case "ffmpeg", "software": return "FFmpeg"
        default: return raw
        }
    }

    /// Draw text subtitles in SwiftUI so CJK glyphs come from the system font.
    private func startSubtitlePump() {
        let stream = player.makeTextSubtitleStream()
        subtitleTask = Task { [weak self] in
            for await snapshot in stream {
                guard let self, !Task.isCancelled else { return }
                subtitleText = snapshot.text
            }
        }
    }

    private static func stateLabel(_ state: MPVPlaybackState) -> String {
        switch state {
        case .idle: return "idle"
        case .loading: return "loading"
        case .ready: return "ready"
        case .playing: return "playing"
        case .paused: return "paused"
        case .buffering: return "buffering"
        case .seeking: return "seeking"
        case .ended: return "ended"
        case .stopped: return "stopped"
        case .failed: return "failed"
        }
    }

    private static func seconds(_ value: Duration) -> Double {
        Double(value.components.seconds)
            + Double(value.components.attoseconds) / 1_000_000_000_000_000_000
    }

    private static func ticks(_ seconds: Double) -> Int64 {
        Int64(max(0, seconds) * 1e7)
    }
}
