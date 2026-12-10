import SwiftUI
import MPVUI

#if os(iOS)
import UIKit
#endif

/// Full-screen player.
///
/// Layout follows the reference clients and HIG `playing-video.md` ("If your app
/// truly requires a custom video player, reference the behavior and interface of
/// the system video player"): a thin monochrome chrome, one bottom block, and
/// option pickers are compact Liquid Glass capsules anchored to the button row
/// that opened them — HIG `playing-video.md` asks that metadata "doesn't
/// obscure media playback", `popovers.md` asks that a popover point at its
/// source and be "only big enough to display its contents", and `materials.md`
/// prescribes the clear glass variant for controls over media.
struct PlayerView: View {
    let item: JFItem
    let client: JFClient
    /// Requests dismissal from the presenter so it can tear down the modal —
    /// UIKit then restores the underlying page's portrait in the same animation.
    var onRequestClose: () -> Void = {}

    @StateObject var controller = PlaybackController()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// Remembered between sessions (user request: rate persists).
    @AppStorage("player.rate") var savedRate: Double = 1
    @AppStorage("player.subtitleSize") var subtitleSize: Double = 20

    @State var current: JFItem
    @State var siblings: [JFItem] = []
    @State var loading = true
    /// The mpv rendering surface is only created after the scene has rotated
    /// to landscape. Activating it while portrait leaves its video viewport
    /// sized for portrait, which corrupts the picture after rotation (half
    /// screen + black bands). Until then the artwork cover stands in.
    @State var surfaceReady = false
    /// Set by the landscape-ready notification; consumed by the wait loop.
    @State var readyFlag = false
    @State var showControls = true
    @State var landscape = true
    @State var hideTask: Task<Void, Never>?
    @State var seeking = false
    @State var seekTarget: Double = 0
    @State var panel: PlayerPanel?
    @State var techLine = ""
    @State var rateApplied = false
    @State var showDiagnostics = false
    /// Developer telemetry (off by default). Backed by UserDefaults so the
    /// switch and address survive a restart; see Telemetry.swift.
    @State var telemetryEnabled = Telemetry.shared.enabled
    @State var telemetryEndpoint = Telemetry.shared.endpoint
    /// The system status bar is hidden during playback for immersion. HIG
    /// `status-bars`: "Avoid permanently hiding the status bar" — mirror the
    /// two things viewers miss most (time and battery) into the chrome, which
    /// a single tap reveals, so they needn't leave the app to check either.
    @State var clockText = Date().formatted(date: .omitted, time: .shortened)
    @State var batteryLevel: Float = -1
    @State var batteryCharging = false
    /// Current video's technical + playback info, from Jellyfin's
    /// `itemDetail(id:)` (MediaStreams / UserData). Shown as a standalone card
    /// in the top-left corner, on demand.
    @State var showMediaInfo = false
    @State var mediaInfo: JFItem?
    @State var mediaInfoLoading = false

    @State var subtitleOptions: [SubtitleOption] = []
    @State var selectedSubtitleKey = "off"
    @State var audioOptions: [MPVMediaTrack] = []
    /// Choices remembered per season; only episodes of the same season reuse
    /// them (HIG: adapt without surprising people across contexts).
    @State var seasonPreferences = SeasonTrackMemory.load()
    @State var appliedSeasonKey: String?

    @State var hud: PlayerHUD?
    @State var hudTask: Task<Void, Never>?
    /// Manual double-tap detection: two taps are compared by time and position,
    /// which is deterministic, unlike relying on gesture-priority between a
    /// count-2 and a count-1 tap recogniser.
    @State var lastTapAt: Date?
    @State var lastTapX: CGFloat = 0
    @State var pendingTap: Task<Void, Never>?
    @State var dragKind: DragKind?
    @State var dragStart: Double = 0
    @State var boostBase: Double?
    @State var boostReleasedAt: Date?
    /// Held-down timer. `onLongPressGesture`'s `perform` fires when the
    /// gesture *ends* (on release), not when minimumDuration elapses — using
    /// it to start the boost inverted the behaviour. Pressing state drives it.
    @State var boostPressTask: Task<Void, Never>?

    @State var countdown: Int?
    @State var countdownTask: Task<Void, Never>?
    @State var seriesFinished = false
    /// One wake per minute for the clock only. Battery is notification-driven.
    @State var clockTask: Task<Void, Never>?

    init(item: JFItem, client: JFClient, onRequestClose: @escaping () -> Void = {}) {
        self.item = item
        self.onRequestClose = onRequestClose
        self.client = client
        _current = State(initialValue: item)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Color.black

                // Create the mpv surface only in landscape geometry (see
                // `surfaceReady`). Before that, showing it would size mpv's
                // video viewport for portrait and corrupt the frame later.
                if surfaceReady {
                    MPVVideoPlayer(player: controller.player)
                }

                if !surfaceReady || !controller.hasFrame || controller.awaitingManualResume {
                    coverLayer(size: size)
                        .transition(.opacity)
                }

                gestureLayer(size: size)

                subtitleLayer

                if let hud {
                    hudView(hud)
                        .transition(.opacity)
                }

                // Chrome appears only in the settled landscape layout. During
                // the initial rotation the artwork cover alone is shown, so
                // there is no "flash of a portrait player" before the turn.
                if showControls && surfaceReady {
                    scrim
                    controlsLayer(width: size.width, height: size.height)
                }

                // Current-video info: a standalone card pinned to the
                // top-left, opened from the settings chip. Not nested inside
                // the settings capsule (HIG popovers.md: one popover at a
                // time; a distinct task gets its own surface).
                if showMediaInfo {
                    mediaInfoCard(maxHeight: size.height - max(safe.top, 6) - 70)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.leading, 12 + safe.leading)
                        .padding(.top, max(safe.top, 6) + 46)
                        .transition(
                            reduceMotion
                                ? AnyTransition.identity
                                : AnyTransition.opacity.combined(with: .scale(scale: 0.94, anchor: .topLeading))
                        )
                        .task { await loadMediaInfoIfNeeded() }
                }

                if countdown != nil || seriesFinished {
                    upNextPill
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, max(safe.top, 6) + 64)
                }

                if needsLoadingPill {
                    loadingPill
                }

                if let message = controller.errorMessage {
                    errorPill(message)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        #if os(iOS)
        .statusBarHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: OrientationController.landscapeReadyNotification)) { _ in
            readyFlag = true
        }
        // Apple `UIDevice.batteryLevelDidChangeNotification` /
        // `batteryStateDidChangeNotification`: event-driven, so no polling
        // timer wakes the CPU just to re-read a value that hasn't changed.
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            refreshBattery()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
            refreshBattery()
        }
        #endif
        .task {
            SystemVolume.shared.refresh()
            #if os(iOS)
            // Apple: monitoring must be enabled before batteryLevel is valid
            // and before level/state notifications are posted. Player is the
            // only consumer, so turn it back off when the view goes away.
            UIDevice.current.isBatteryMonitoringEnabled = true
            refreshBattery()
            #endif
            refreshClock()
            startClockTicker()
            await begin()
        }
        .onChange(of: controller.ready) { _, ready in
            // The native sample-buffer renderer exists by the time mpv reports
            // playback ready, so retry the bridge attachment here as well.
            if ready { controller.attachFrameInterpolation() }
            guard ready else { return }
            if !rateApplied {
                rateApplied = true
                controller.setRate(savedRate)
            }
            // Tracks are populated by now; apply this season's remembered
            // subtitle/audio once (no-op on first episode of a season).
            applyStoredPreferenceIfNeeded()
        }
        .onChange(of: controller.finished) { _, done in
            if done { scheduleNextEpisode() }
        }
        .onChange(of: controller.awaitingManualResume) { _, waiting in
            // After a system audio interruption the player is paused. Keep the
            // cover + controls visible so Play is obvious; never auto-hide.
            if waiting {
                hideTask?.cancel()
                showControls = true
            }
        }
        .onChange(of: controller.resumeUINudge) { _, _ in
            // Interruption begin/end happened while the app was backgrounded,
            // where SwiftUI doesn't re-render. On unlock `awaitingManualResume`
            // keeps the same value, so its onChange never fires — this nudge
            // is the explicit signal to expand the chrome and show Play.
            guard controller.awaitingManualResume else { return }
            hideTask?.cancel()
            showControls = true
        }
        .onChange(of: surfaceReady) { _, ready in
            // The mpv sample-buffer renderer only exists after the surface is
            // attached in landscape geometry.
            if ready { controller.attachFrameInterpolation() }
        }
        .onDisappear {
            hideTask?.cancel()
            hudTask?.cancel()
            boostPressTask?.cancel()
            pendingTap?.cancel()
            countdownTask?.cancel()
            clockTask?.cancel()
            clockTask = nil
            #if os(iOS)
            UIDevice.current.isBatteryMonitoringEnabled = false
            #endif
            // No orientation call here: UIKit restores the presenting
            // controller's portrait as part of the modal dismiss animation.
            // Forcing it here is what made the underlying page flash in
            // landscape and then rotate back (M4-15).
            controller.teardownFrameInterpolation()
            controller.stop()
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showControls)
        // iOS interaction texture: the system's own haptic for state changes.
        .sensoryFeedback(.impact(weight: .light), trigger: controller.isPaused)
        .sensoryFeedback(.selection, trigger: panel)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: controller.hasFrame)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: panel)
    }

    static let rates: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]
}
