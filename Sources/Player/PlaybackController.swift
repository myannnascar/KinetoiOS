import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

/// Owns the MPV player, the server-authoritative progress pump (铁律 3),
/// and every runtime control the player UI exposes.
///
/// Contract: published state is outwardly read-only; writes are confined to
/// this type's own methods by convention only — the compiler no longer
/// enforces it after the access-level widening. Review every cross-file write.
@MainActor
final class PlaybackController: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var errorMessage: String?
    @Published var statusText: String = "idle"
    @Published var ready = false
    @Published var isPaused = false
    @Published var isMuted = false
    @Published var volume: Double = 100
    @Published var playbackRate: Double = 1
    @Published var subtitleTracks: [MPVMediaTrack] = []
    @Published var audioTracks: [MPVMediaTrack] = []
    @Published var selectedSubtitleID: MPVMediaTrackIdentifier?
    @Published var subtitleText: String = ""
    @Published var externalSubtitles: [JFMediaStream] = []
    /// Set from MPVUI's own event stream when the file reaches its end, so the
    /// UI can queue the next episode instead of sitting on a spinner.
    @Published var finished = false
    /// True after a system audio interruption (screen lock, call): playback is
    /// paused and waits for the user to tap Play. The UI shows the cover and
    /// expanded controls instead of auto-resuming, which used to start audio
    /// before the video surface was rebuilt (seconds of sound-only playback).
    @Published var awaitingManualResume = false
    /// Incremented when the app returns to the foreground so PlayerView can
    /// force the chrome open again. `awaitingManualResume` is set while the
    /// app is backgrounded, where SwiftUI doesn't re-render; on unlock its
    /// value is unchanged, so a plain `onChange` never fires.
    @Published var resumeUINudge: Int = 0
    /// "硬解 · VideoToolbox" / "软解", reported by mpv instead of guessed.
    @Published var decoderLine: String?
    /// First frame is on screen. The player covers the black canvas with the
    /// title's artwork until this flips, so opening a video looks like a
    /// cross-fade instead of a blank wait.
    @Published var hasFrame = false
    /// Real-time 2× frame interpolation (VideoToolbox low-latency processor).
    /// Default off; only offered on devices/reporting capability.
    @Published var frameInterpolationAvailable = false
    @Published var frameInterpolationEnabled = false
    /// Snapshot of the one-second sliding windows, refreshed every 500 ms.
    /// Nil means the user switch is off; the UI says "未启用" instead of
    /// showing zero counters that could be mistaken for measurement.
    @Published var interpolationStats: FrameInterpolationStats.Snapshot?
    static let frameInterpolationDefaultsKey = "player.frameInterpolation"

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
    static let subtitleFontsDir: String = {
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
    /// Strongly holds the lifecycle observer; it owns and removes its own
    /// notification tokens in its deinit.
    private let audioObserver = AudioLifecycleObserver()
    /// Owns the 5 s server progress report; driven once per heartbeat beat.
    let sessionReporter = PlaybackSessionReporter()
    var client: JFClient?
    var session: JFSession?
    /// One 500 ms heartbeat replaces the three independent 500 ms poll loops
    /// (status, interpolation stats, progress). See `startHeartbeat`.
    var heartbeatTask: Task<Void, Never>?
    /// Counts 500 ms beats while a session is active; reset on play() so the
    /// first server progress report is exactly 5 s after the source starts.
    var progressTick = 0
    var subtitleTask: Task<Void, Never>?
    var eventTask: Task<Void, Never>?
    var audioLifecycleTask: Task<Void, Never>?
    var audioObserverTokens: [NSObjectProtocol] = []
    var currentItemID: String?
    var currentMediaSourceID: String?
    /// External subtitle auto-selection is attempted once per source, only after
    /// mpv reports playback ready (file loaded). See `autoSelectExternalSubtitleIfNeeded`.
    var autoSubtitleAttempted = false

    // MARK: - Audio interruption (iOS 27 lifecycle notifications)
    // Locking the screen deactivates the app's audio session. mpv then logs
    // audio errors that used to be shown as a permanent player error, and
    // playback stayed paused after unlocking. iOS 27 model: audio session
    // deactivation/resumption instead of begin/end interruption; adopt these
    // per Apple "Handling audio interruptions".
    var audioInterrupted = false
    /// mpv position captured when the interruption began. Resume seeks to just
    /// before it so A/V clocks are rebuilt from one PTS instead of a bare
    /// play() on mpv's flushed desynchronised renderer.
    var interruptionPosition: Double = 0

    func fail(_ message: String) {
        errorMessage = message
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
        // S2: the observer owns its own tokens and removes them in its deinit;
        // this call only installs the callbacks that run the unchanged
        // pause / save-position / seek-rebuild logic. Passing the observer in
        // keeps the access level legal: the wiring method lives in another file.
        startAudioLifecycleObservers(audioObserver)
    }
    deinit {
        // S2: token removal now lives in AudioLifecycleObserver.deinit.
    }
    /// Monotonic token: a late seek completion must not restore interpolation
    /// while a newer seek is still in flight or after the player was stopped.
    var seekToken: UInt64 = 0
    /// True while `seekAndWait` is in flight. The end-of-file safety net must
    /// not mistake a seek near the tail for a real end and auto-advance.
    var isSeeking = false
}
