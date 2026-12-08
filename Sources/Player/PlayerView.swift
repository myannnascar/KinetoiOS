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

    @StateObject private var controller = PlaybackController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Remembered between sessions (user request: rate persists).
    @AppStorage("player.rate") private var savedRate: Double = 1
    @AppStorage("player.subtitleSize") private var subtitleSize: Double = 20

    @State private var current: JFItem
    @State private var siblings: [JFItem] = []
    @State private var loading = true
    /// The mpv rendering surface is only created after the scene has rotated
    /// to landscape. Activating it while portrait leaves its video viewport
    /// sized for portrait, which corrupts the picture after rotation (half
    /// screen + black bands). Until then the artwork cover stands in.
    @State private var surfaceReady = false
    /// Set by the landscape-ready notification; consumed by the wait loop.
    @State private var readyFlag = false
    @State private var showControls = true
    @State private var landscape = true
    @State private var hideTask: Task<Void, Never>?
    @State private var seeking = false
    @State private var seekTarget: Double = 0
    @State private var panel: PlayerPanel?
    @State private var techLine = ""
    @State private var rateApplied = false
    @State private var showDiagnostics = false
    /// Developer telemetry (off by default). Backed by UserDefaults so the
    /// switch and address survive a restart; see Telemetry.swift.
    @State private var telemetryEnabled = Telemetry.shared.enabled
    @State private var telemetryEndpoint = Telemetry.shared.endpoint
    /// The system status bar is hidden during playback for immersion. HIG
    /// `status-bars`: "Avoid permanently hiding the status bar" — mirror the
    /// two things viewers miss most (time and battery) into the chrome, which
    /// a single tap reveals, so they needn't leave the app to check either.
    @State private var clockText = Date().formatted(date: .omitted, time: .shortened)
    @State private var batteryLevel: Float = -1
    @State private var batteryCharging = false
    /// Current video's technical + playback info, from Jellyfin's
    /// `itemDetail(id:)` (MediaStreams / UserData). Shown as a standalone card
    /// in the top-left corner, on demand.
    @State private var showMediaInfo = false
    @State private var mediaInfo: JFItem?
    @State private var mediaInfoLoading = false

    @State private var subtitleOptions: [SubtitleOption] = []
    @State private var selectedSubtitleKey = "off"
    @State private var audioOptions: [MPVMediaTrack] = []
    /// Choices remembered per season; only episodes of the same season reuse
    /// them (HIG: adapt without surprising people across contexts).
    @State private var seasonPreferences = SeasonTrackMemory.load()
    @State private var appliedSeasonKey: String?

    @State private var hud: PlayerHUD?
    @State private var hudTask: Task<Void, Never>?
    /// Manual double-tap detection: two taps are compared by time and position,
    /// which is deterministic, unlike relying on gesture-priority between a
    /// count-2 and a count-1 tap recogniser.
    @State private var lastTapAt: Date?
    @State private var lastTapX: CGFloat = 0
    @State private var pendingTap: Task<Void, Never>?
    @State private var dragKind: DragKind?
    @State private var dragStart: Double = 0
    @State private var boostBase: Double?
    @State private var boostReleasedAt: Date?
    /// Held-down timer. `onLongPressGesture`'s `perform` fires when the
    /// gesture *ends* (on release), not when minimumDuration elapses — using
    /// it to start the boost inverted the behaviour. Pressing state drives it.
    @State private var boostPressTask: Task<Void, Never>?

    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var seriesFinished = false
    /// One wake per minute for the clock only. Battery is notification-driven.
    @State private var clockTask: Task<Void, Never>?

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

    // MARK: - Video layer

    /// The title's own artwork stands in for the video until mpv presents its
    /// first frame. It is almost always already in the image cache (the detail
    /// page just showed it), so this is a cross-fade, not a second load.
    private func coverLayer(size: CGSize) -> some View {
        ZStack {
            Color.black
            if let url = coverURL {
                Artwork(url: url, contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                LinearGradient(
                    colors: [Color.black.opacity(0.25), Color.black.opacity(0.65)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private var coverURL: URL? {
        if let tag = current.backdropTag {
            return URL(string: client.imageURL(itemID: current.id, imageType: "Backdrop", tag: tag, width: 1400))
        }
        if let tag = current.artworkTag {
            return URL(string: client.imageURL(itemID: current.id, imageType: "Primary", tag: tag, width: 1000))
        }
        return nil
    }

    /// One source for every chrome offset in the player. Read per evaluation, so
    /// a rotation updates top bar, bottom block, pills and card together.
    private var safe: EdgeInsets { Screen.insets }

    private var needsLoadingPill: Bool {
        controller.errorMessage == nil
            && !controller.finished
            && (loading || !controller.ready)
    }

    private var subtitleLayer: some View {
        VStack {
            Spacer(minLength: 0)
            if !controller.subtitleText.isEmpty {
                Text(controller.subtitleText)
                    .font(.system(size: subtitleSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.horizontal, 24)
                    .shadow(color: .black.opacity(0.9), radius: 4, y: 2)
            }
        }
        .padding(.bottom, subtitleBottomMargin)
        .allowsHitTesting(false)
    }

    /// Keeps subtitles clear of the control block when it is visible.
    private var subtitleBottomMargin: CGFloat {
        guard showControls else { return 30 }
        return landscape ? 128 : 152
    }

    private var scrim: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Color.black.opacity(0.72), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 132)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, Color.black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                .frame(height: 230)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Controls

    @ViewBuilder
    private func controlsLayer(width: CGFloat, height: CGFloat) -> some View {
        // HIG motion.md + glassEffectTransition docs: Liquid Glass views must
        // live in a GlassEffectContainer so the system owns their add/remove
        // animation. A custom `.scale/.opacity` transition on a glass view
        // re-composites the material every frame and stutters; the system's
        // `.materialize` transition is GPU-optimized and brief.
        let content = controlsContent(width: width, height: height)
        // iOS 27 baseline: the container is always there, no availability branch.
        GlassEffectContainer(spacing: 8) { content }
    }

    @ViewBuilder
    private func controlsContent(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            topBar
            statusLine
            Spacer(minLength: 0)
            if let panel {
                // Sits immediately above the chip row that opened it, aligned
                // trailing so it stays near its source (HIG popovers.md).
                panelLayer(panel, width: width, height: height)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 16 + safe.trailing)
                    .padding(.bottom, 6)
            }
            bottomBar
        }
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            barButton("xmark", label: "关闭") { closePlayer() }

            Spacer(minLength: 8)

            Text(headerTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)

            Spacer(minLength: 8)

            barButton(landscape ? "rectangle.portrait" : "rectangle", label: "切换横竖屏") { toggleOrientation() }
        }
        // All four edges: in landscape the island eats the leading side, not the
        // top, so a top-only inset puts the close button under the hardware.
        .padding(.leading, 8 + safe.leading)
        .padding(.trailing, 8 + safe.trailing)
        .padding(.top, max(safe.top, 6))
        .frame(height: 44 + max(safe.top, 6))
    }

    /// "HEVC · 1920×1080 · 60FPS · 硬解 VideoToolbox" — codec facts from the
    /// server, decode path from mpv (`playbackDiagnostics`), never guessed.
    private var statusLine: some View {
        let interpolation = controller.frameInterpolationEnabled ? "插帧 2×" : nil
        let parts = [techLine, controller.decoderLine, interpolation]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return HStack(spacing: 8) {
            Text(parts.isEmpty ? "直接播放" : parts.joined(separator: " · "))
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            deviceStatusReadout
                .layoutPriority(1)
        }
        .padding(.leading, 16 + safe.leading)
        .padding(.trailing, 16 + safe.trailing)
        .frame(height: 18)
        .allowsHitTesting(false)
    }

    /// Wall clock + battery at the top-right of the chrome. The player hides
    /// the system status bar (HIG `status-bars` allows this for full-screen
    /// media), but the same guidance warns against hiding it permanently —
    /// so the readout travels with the controls a tap brings back.
    ///
    /// Apple `UIDevice.batteryLevel`: 0.0…1.0, or –1.0 when monitoring is off;
    /// `isBatteryMonitoringEnabled` must be true before reading, and the
    /// level/state notifications likewise require it. Unknown is shown as
    /// "—" rather than a fabricated percentage.
    private var deviceStatusReadout: some View {
        HStack(spacing: 8) {
            Text(clockText)
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)

            if batteryLevel >= 0 {
                HStack(spacing: 3) {
                    Image(systemName: batterySymbol)
                        .font(.caption2)
                        .foregroundStyle(batteryCharging ? Color.green : Color.white.opacity(0.82))
                    Text(batteryText)
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                    // HIG colour: never rely on colour alone to convey state.
                    // A bolt symbol makes "charging" legible without colour.
                    if batteryCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("时间 \(clockText)，电量 \(batteryText)")
    }

    private var batterySymbol: String {
        guard batteryLevel >= 0 else { return "battery.100" }
        switch batteryLevel {
        case ..<0.06: return "battery.0"
        case ..<0.30: return "battery.25"
        case ..<0.55: return "battery.50"
        case ..<0.80: return "battery.75"
        default: return "battery.100"
        }
    }

    private var batteryText: String {
        guard batteryLevel >= 0 else { return "—" }
        return "\(Int((batteryLevel * 100).rounded()))%"
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                chip("字幕", "captions.bubble") { open(.subtitles) }
                chip("音轨", "waveform") { open(.audio) }
                chip(rateLabel(controller.playbackRate), "gauge.with.dots.needle.67percent") { open(.speed) }
                chip(nil, "slider.horizontal.3") { open(.settings) }
            }

            seekRow

            transportRow

            if showDiagnostics {
                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.statusText)
                        .lineLimit(2)

                    // Counters come from real intake / VideoToolbox completion /
                    // display-layer submission events. "提交" is a submission
                    // rate, not the screen's actual refresh rate, and no value
                    // here is derived from video PTS.
                    if controller.frameInterpolationEnabled {
                        if let stats = controller.interpolationStats {
                            Text(String(
                                format: "插帧性能 · 输入 %.0f / 插帧 %.0f / 提交 %.0f FPS",
                                stats.inputFPS, stats.interpolatedFPS, stats.submittedFPS
                            ))
                            .lineLimit(1)
                            Text(String(
                                format: "耗时 均 %.1f / 峰 %.1f ms · 队列 %d · 丢 %d · 超时 %d · 失败 %d",
                                stats.averageProcessingMs, stats.maximumProcessingMs,
                                stats.queueDepth, stats.droppedFrames,
                                stats.timeouts, stats.failures
                            ))
                            .lineLimit(1)
                            Text("输入 \(stats.inputSize) · \(stats.inputFormat) · 间隔 \(String(format: "%.1f", stats.frameIntervalMs))ms")
                                .lineLimit(1)
                            if stats.observedFormat != "—" {
                                Text("实测帧 \(stats.observedFormat) · enqueue \(stats.enqueueEvents)")
                                    .lineLimit(1)
                                Text("VT支持 \(stats.supportedFormats) · 转换 \(stats.conversionCount) 帧 均 \(String(format: "%.1f", stats.averageConversionMs))ms")
                                    .lineLimit(1)
                            }
                            Text("目标 \(stats.destinationInfo) · CMS状态 \(stats.cmsSampleStatus)")
                                .lineLimit(1)
                            Text("VT \(stats.lastVTError) · 迟到 \(stats.lateCompletionCount) · busy \(stats.busyCount) · 包装 \(stats.wrapFailureCount) · 过期 \(stats.staleCount)")
                                .lineLimit(1)
                            if !stats.hookAttached {
                                Text("桥接未挂载 · 等待视频显示层")
                                    .foregroundStyle(.orange.opacity(0.85))
                                    .lineLimit(1)
                            }
                            if stats.degraded {
                                Text("性能不足 · 已临时降级，普通播放优先")
                                    .foregroundStyle(.orange.opacity(0.85))
                                    .lineLimit(1)
                            }
                        }
                    } else if controller.frameInterpolationAvailable {
                        Text("插帧性能 · 未启用")
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
        }
        .padding(.leading, 16 + safe.leading)
        .padding(.trailing, 16 + safe.trailing)
        .padding(.bottom, max(10, safe.bottom + 4))
    }

    private func chip(_ title: String?, _ system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: system)
                    .font(.system(size: 12.5, weight: .medium))
                if let title {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title ?? "设置")
    }

    private var seekRow: some View {
        HStack(spacing: 10) {
            Text(timeLabel(displayPosition))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.78))
                .frame(width: 44, alignment: .leading)

            SeekBar(
                fraction: controller.duration > 0 ? displayPosition / controller.duration : 0,
                onScrub: { value in
                    seeking = true
                    seekTarget = value * controller.duration
                },
                onCommit: { value in
                    controller.seek(to: value * controller.duration)
                    seeking = false
                    scheduleHide()
                }
            )
            .disabled(controller.duration <= 0)

            Text(timeLabel(controller.duration))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.78))
                .frame(width: 52, alignment: .trailing)
        }
    }

    private var transportRow: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            episodeButton(previousEpisode, system: "backward.end.fill", label: "上一集") {
                if let previousEpisode { play(previousEpisode) }
            }

            // ±10s is handled by double-tap on either side (see handleTap);
            // no transport buttons — HIG playing-video.md asks for a minimal
            // control set that doesn't crowd the picture.
            Button { controller.togglePlayback(); scheduleHide() } label: {
                Image(systemName: controller.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 50)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(controller.isPaused ? "播放" : "暂停")

            episodeButton(nextEpisode, system: "forward.end.fill", label: "下一集") {
                if let nextEpisode { play(nextEpisode) }
            }

            Spacer(minLength: 0)
        }
        .frame(height: 50)
    }

    private func episodeButton(
        _ target: JFItem?,
        system: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white.opacity(target == nil ? 0.3 : 0.9))
                .frame(width: 52, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .accessibilityLabel(label)
    }

    private func barButton(_ system: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - HUD / pills

    private func hudView(_ hud: PlayerHUD) -> some View {
        HStack(spacing: 10) {
            Image(systemName: hud.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22)

            if let text = hud.text {
                Text(text)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, alignment: .leading)
            } else {
                ProgressLine(fraction: hud.value / 100, color: .white, height: 4)
                    .frame(width: 120)
                Text("\(Int(hud.value))%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color.black.opacity(0.62), in: Capsule())
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5) }
        .allowsHitTesting(false)
    }

    private var loadingPill: some View {
        HStack(spacing: 8) {
            ProgressView().tint(.white)
            Text("正在载入…")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.55), in: Capsule())
        .allowsHitTesting(false)
    }

    private func errorPill(_ message: String) -> some View {
        Text(message)
            .font(.caption2)
            .foregroundStyle(.white)
            .lineLimit(3)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.red.opacity(0.72), in: Capsule())
            .padding(.leading, 24 + safe.leading)
            .padding(.trailing, 24 + safe.trailing)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, safe.bottom + 120)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var upNextPill: some View {
        HStack(spacing: 12) {
            if let remaining = countdown {
                VStack(alignment: .leading, spacing: 2) {
                    Text("即将播放下一集")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    HStack(spacing: 6) {
                        if let nextEpisode {
                            // Show the code as well: the auto-advance can now cross
                            // into another season, where the bare title is ambiguous.
                            Text(upNextLabel(nextEpisode))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Text("\(remaining)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(K.accent)
                    }
                }

                Button("立即播放") {
                    countdownTask?.cancel()
                    countdown = nil
                    if let nextEpisode { play(nextEpisode) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(K.ink)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(Color.white))

                Button("取消") {
                    countdownTask?.cancel()
                    countdown = nil
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
            } else {
                Text(finishedTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Button("关闭") { seriesFinished = false }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.68), in: Capsule())
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5) }
    }

    private func upNextLabel(_ episode: JFItem) -> String {
        if let code = MediaFormat.episodeCode(episode) { return "\(code) · \(episode.name)" }
        return episode.name
    }

    // MARK: - Panels

    /// Compact floating capsule. `playing-video.md` says supporting content
    /// must not obscure playback; `popovers.md` says make it only big enough
    /// for its contents, and close it when an item is selected. So this floats
    /// just above the buttons that opened it, never spans the full height,
    /// and every selection dismisses it immediately.
    private func panelLayer(_ kind: PlayerPanel, width: CGFloat, height: CGFloat) -> some View {
        // HIG popovers.md: only big enough for its contents. The option rows
        // now fit in a compact list, so the capsule hugs them instead of
        // reserving a fixed 300pt block. Cap height only as a safety net for
        // long subtitle/audio lists (then it scrolls internally).
        let capsuleWidth = min(max(196, width * 0.42), landscape ? 288 : 320)
        let maxListHeight = min(height * 0.38, 210)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: kind.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(K.accent)
                Text(kind.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                Button { closePanel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 14)
            .frame(height: 28)

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.5)

            ScrollView(showsIndicators: false) {
                panelBody(kind)
                    .padding(.vertical, 3)
            }
            .frame(maxHeight: maxListHeight)
        }
        .frame(width: capsuleWidth)
        // HIG materials.md: regular glass keeps text legible on a text-heavy
        // popover; the system supplies contrast, no hand-rolled dimming.
        .modifier(GlassCapsuleShape())
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func panelBody(_ kind: PlayerPanel) -> some View {
        switch kind {
        case .subtitles:
            VStack(spacing: 0) {
                ForEach(subtitleOptions) { option in
                    PanelRow(
                        title: option.title,
                        detail: option.detail,
                        badge: option.badge,
                        selected: option.id == selectedSubtitleKey
                    ) {
                        apply(option)
                    }
                    PanelDivider()
                }
                subtitleSizeControl
            }

        case .audio:
            if audioOptions.isEmpty {
                PanelEmpty(text: "这条视频只有一条音轨")
            } else {
                VStack(spacing: 0) {
                    ForEach(audioOptions, id: \.mpvID) { track in
                        PanelRow(
                            title: track.displayLabel,
                            detail: nil,
                            badge: track.codec?.uppercased(),
                            selected: track.isSelected
                        ) {
                            controller.player.selectTrack(track.id)
                            rememberAudio(Self.audioSignature(track))
                            closePanel()
                        }
                        PanelDivider()
                    }
                }
            }

        case .speed:
            VStack(spacing: 0) {
                ForEach(Self.rates, id: \.self) { value in
                    PanelRow(
                        title: rateLabel(value),
                        detail: value == 1 ? "默认速度" : nil,
                        badge: nil,
                        selected: abs(controller.playbackRate - value) < 0.01
                    ) {
                        applyRate(value)
                    }
                    PanelDivider()
                }
            }

        case .settings:
            VStack(alignment: .leading, spacing: 0) {
                // Real-time 2× interpolation. Default off; the toggle is
                // disabled when the device cannot run the VideoToolbox
                // low-latency processor, which keeps the original output path.
                Toggle(isOn: Binding(
                    get: { controller.frameInterpolationEnabled },
                    set: { controller.setFrameInterpolationEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("实时插帧 2×")
                            .font(.subheadline)
                            .foregroundStyle(
                                controller.frameInterpolationAvailable
                                    ? Color.white : Color.white.opacity(0.45)
                            )
                        if !controller.frameInterpolationAvailable {
                            Text("此设备不支持")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.4))
                        }
                    }
                }
                .tint(K.accent)
                .disabled(!controller.frameInterpolationAvailable)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)

                PanelDivider()

                Toggle(isOn: $showDiagnostics) {
                    Text("诊断信息")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
                .tint(K.accent)
                .padding(.horizontal, 14)
                .frame(height: 40)

                PanelDivider()

                // Developer telemetry for acceptance tests. Off by default;
                // the address is only used while the switch is on.
                Toggle(isOn: Binding(
                    get: { telemetryEnabled },
                    set: { value in
                        telemetryEnabled = value
                        Telemetry.shared.enabled = value
                    }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("遥测上报（开发用）")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                        Text("每 5 秒上报统计到本机地址")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                .tint(K.accent)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)

                if telemetryEnabled {
                    TextField("http://10.10.10.150:8899", text: Binding(
                        get: { telemetryEndpoint },
                        set: { value in
                            telemetryEndpoint = value
                            Telemetry.shared.endpoint = value
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }

                PanelDivider()

                Button {
                    closePanel()
                    showMediaInfo = true
                    scheduleHide()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(K.accent)
                        Text("视频信息")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .frame(minHeight: 38)
                    .padding(.horizontal, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                PanelDivider()

                Text("Kineto \(JFClient.clientVersion)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
    }

    /// A standalone card for the *current video's* information. Jellyfin's
    /// `Item` (MediaStreams + UserData) is the authoritative source. Grouped
    /// label/value rows follow HIG layout.md; the glass surface follows
    /// materials.md (regular glass for text-heavy content).
    @ViewBuilder
    private func mediaInfoCard(maxHeight: CGFloat) -> some View {
        let info = mediaInfo ?? current
        let video = info.mediaStreams?.first(where: { $0.isVideo })
        let audio = info.mediaStreams?.first(where: { $0.isAudio })
        let subtitleCount = info.mediaStreams?.filter { $0.type == "Subtitle" }.count ?? 0
        let userData = info.userData

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(K.accent)
                Text("视频信息")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 12)
                Button { showMediaInfo = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭视频信息")
            }
            .padding(.horizontal, 14)
            .frame(height: 34)

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.5)

            if mediaInfoLoading && mediaInfo == nil {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("读取视频信息…").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                .frame(minHeight: 40).padding(.horizontal, 14)
            } else {
                ScrollView(showsIndicators: false) {
                    // An explicit VStack is required: ScrollView does not lay
                    // out a bare TupleView vertically, which stacked every
                    // label/value on the same line.
                    VStack(alignment: .leading, spacing: 0) {
                        // Title block.
                        VStack(alignment: .leading, spacing: 2) {
                            Text(info.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            if let series = info.seriesName {
                                Text(series)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.6))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)

                        MediaInfoDivider()

                        // Video stream.
                        if let video {
                            mediaInfoSection("视频") {
                                mediaInfoRow("编码", video.codec?.uppercased() ?? "—")
                                if let width = video.width, let height = video.height {
                                    mediaInfoRow("分辨率", "\(width)×\(height)")
                                }
                                if let fps = video.frameRate, fps > 0 {
                                    mediaInfoRow("帧率", String(format: "%g fps", fps))
                                }
                                if let rate = video.bitRate, rate > 0 {
                                    mediaInfoRow("码率", String(format: "%.1f Mbps", Double(rate) / 1_000_000))
                                }
                            }
                        }

                        // Audio stream.
                        if let audio {
                            MediaInfoDivider()
                            mediaInfoSection("音频") {
                                mediaInfoRow("编码", audio.codec?.uppercased() ?? "—")
                                if let ch = audio.channels, ch > 0 {
                                    mediaInfoRow("声道", "\(ch)")
                                }
                                if let sr = audio.sampleRate, sr > 0 {
                                    mediaInfoRow("采样率", "\(sr / 1000) kHz")
                                }
                                if let lang = audio.language, !lang.isEmpty {
                                    mediaInfoRow("语言", lang)
                                }
                            }
                        }

                        if subtitleCount > 0 {
                            MediaInfoDivider()
                            mediaInfoSection("字幕") {
                                mediaInfoRow("字幕轨", "\(subtitleCount)")
                            }
                        }

                        // Playback stats from UserData.
                        if let userData {
                            MediaInfoDivider()
                            mediaInfoSection("播放") {
                                if let plays = userData.playCount {
                                    mediaInfoRow("播放次数", "\(plays)")
                                }
                                mediaInfoRow("状态", userData.played == true ? "已播放" : "未播放")
                                if userData.isFavorite == true {
                                    mediaInfoRow("收藏", "是")
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: max(120, maxHeight - 34))
            }
        }
        .frame(width: 300)
        .modifier(GlassCapsuleShape())
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func mediaInfoSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(K.accent)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 2)
            content()
        }
    }

    private func mediaInfoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.65))
            Spacer(minLength: 8)
            Text(value).font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white).lineLimit(1)
        }
        .frame(minHeight: 26).padding(.horizontal, 14)
    }

    private func loadMediaInfoIfNeeded() async {
        guard mediaInfo == nil else { return }
        mediaInfoLoading = true
        let detail: JFItem? = try? await client.itemDetail(id: current.id)
        mediaInfo = detail
        mediaInfoLoading = false
    }

    private var subtitleSizeControl: some View {
        HStack(spacing: 8) {
            Text("字幕")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
            Slider(value: $subtitleSize, in: 14...34, step: 2)
                .tint(K.accent)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .padding(.top, 2)
    }

    // MARK: - Gestures

    private func gestureLayer(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 1).onEnded { value in
                    handleTap(at: value.location, size: size)
                }
            )
            .simultaneousGesture(verticalDrag(size: size))
            // `perform` fires when the gesture ENDS (on release), so it cannot
            // start a hold-to-boost. Instead: on touch-down start a timer for
            // the hold duration and begin boosting only if the finger is still
            // down then; on release, cancel the timer and restore immediately.
            .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 30) {
                // Deliberately empty — see onPressingChanged.
            } onPressingChanged: { pressing in
                if pressing {
                    // A brightness/volume drag is recognised simultaneously;
                    // don't start a boost timer if a drag is already underway.
                    guard dragKind == nil else { return }
                    boostPressTask?.cancel()
                    boostPressTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        guard !Task.isCancelled, self.dragKind == nil else { return }
                        self.beginBoost()
                    }
                } else {
                    boostPressTask?.cancel()
                    boostPressTask = nil
                    endBoost()
                }
            }
    }

    /// One tap toggles the chrome, two taps seek ±10s on the tapped side.
    private func handleTap(at location: CGPoint, size: CGSize) {
        // HIG popovers.md: a popover closes when people tap outside its bounds.
        // Dismiss immediately — never wait out the double-tap judgement window
        // (that delay was what made dismissal feel ~1s late).
        if panel != nil {
            closePanel()
            return
        }
        // A long press that completed also ends as a "tap" on release; ignore
        // both the release window and the boost itself.
        guard boostBase == nil, !tapIsFromBoostRelease() else { return }
        let now = Date()
        if let last = lastTapAt, now.timeIntervalSince(last) < 0.32, abs(lastTapX - location.x) < 70 {
            pendingTap?.cancel()
            pendingTap = nil
            lastTapAt = nil
            skip(seconds: location.x < size.width / 2 ? -10 : 10)
            return
        }
        lastTapAt = now
        lastTapX = location.x
        pendingTap?.cancel()
        pendingTap = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            toggleControls()
        }
    }

    private func verticalDrag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                let dy = value.translation.height
                guard abs(dy) > abs(value.translation.width) * 1.2 else { return }
                if dragKind == nil {
                    let leftSide = value.startLocation.x < size.width / 2
                    dragKind = leftSide ? .brightness : .volume
                    // Volume is the *system* volume (no per-app volume on iOS);
                    // read its live value so the gesture continues from where the
                    // hardware buttons left it.
                    SystemVolume.shared.refresh()
                    dragStart = leftSide ? Double(Brightness.value) * 100 : SystemVolume.shared.level
                    hideTask?.cancel()
                    // A vertical drag wins over hold-to-boost: cancel any
                    // pending timer so adjusting brightness/volume never
                    // accidentally enters 3× (HIG gestures.md: distinct).
                    boostPressTask?.cancel()
                    boostPressTask = nil
                }
                let delta = -Double(dy) / Double(max(1, size.height)) * 100
                let next = min(100, max(0, dragStart + delta))
                switch dragKind {
                case .brightness:
                    Brightness.value = CGFloat(next / 100)
                    hud = PlayerHUD(icon: "sun.max.fill", value: next, text: nil)
                case .volume:
                    // mpv's own gain stays at 100 so the system slider is the only
                    // attenuation (otherwise the two multiply).
                    let applied = SystemVolume.shared.set(next)
                    hud = PlayerHUD(
                        icon: next <= 0.5 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        value: next,
                        text: applied ? nil : "请用音量键调整"
                    )
                case .none:
                    break
                }
            }
            .onEnded { _ in
                dragKind = nil
                dismissHUDAfter(0.7)
            }
    }

    private func skip(seconds: Double) {
        controller.skip(by: seconds)
        hud = PlayerHUD(
            icon: seconds < 0 ? "gobackward.10" : "goforward.10",
            value: 0,
            text: seconds < 0 ? "-10 秒" : "+10 秒"
        )
        dismissHUDAfter(0.6)
    }

    private func beginBoost() {
        guard boostBase == nil else { return }
        boostBase = controller.playbackRate
        controller.setRate(3)
        hud = PlayerHUD(icon: "forward.fill", value: 0, text: "3× 倍速")
    }

    private func endBoost() {
        guard let base = boostBase else { return }
        boostBase = nil
        boostReleasedAt = Date()
        controller.setRate(base)
        dismissHUDAfter(0.2)
    }

    /// Releasing a long press can also read as a tap; ignore taps for a moment
    /// so boosting never toggles the chrome.
    private func tapIsFromBoostRelease() -> Bool {
        guard let end = boostReleasedAt else { return false }
        return Date().timeIntervalSince(end) < 0.45
    }

    private func dismissHUDAfter(_ seconds: Double) {
        hudTask?.cancel()
        hudTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            guard !Task.isCancelled else { return }
            hud = nil
        }
    }

    // MARK: - Behaviour

    private var headerTitle: String {
        if current.isEpisode {
            let code = MediaFormat.episodeCode(current).map { " · \($0)" } ?? ""
            return (current.seriesName ?? current.name) + code
        }
        return current.name
    }

    private var previousEpisode: JFItem? {
        guard let index = siblingIndex, index > 0 else { return nil }
        return siblings[index - 1]
    }

    private var nextEpisode: JFItem? {
        guard let index = siblingIndex, index + 1 < siblings.count else { return nil }
        return siblings[index + 1]
    }

    /// The very last episode of the series (the queue is the whole series, so
    /// this is a plain position check — no season/`EpisodeCount` arithmetic).
    private var isSeriesFinalEpisode: Bool {
        guard current.isEpisode, let index = siblingIndex else { return false }
        return index >= siblings.count - 1
    }

    /// Copy shown once the file ends. "本剧已完结" only when there is genuinely
    /// nothing after this episode; a movie or a broken queue just says so.
    private var finishedTitle: String {
        if !current.isEpisode { return "播放结束" }
        return isSeriesFinalEpisode ? "本剧已完结" : "本集已播完"
    }

    private var siblingIndex: Int? {
        siblings.firstIndex { $0.id == current.id }
    }

    private var displayPosition: Double {
        seeking ? seekTarget : controller.position
    }

    private func toggleControls() {
        guard panel == nil else { closePanel(); return }
        showControls.toggle()
        hideTask?.cancel()
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard panel == nil else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                showControls = false
            }
        }
    }

    private func syncOrientation() {
        #if os(iOS)
        landscape = OrientationController.isLandscape
        #else
        landscape = true
        #endif
    }

    /// Ask the presenter to dismiss. UIKit animates the modal out and, because
    /// the presenting controller only supports portrait, rotates the scene
    /// back in the *same* transition — the underlying page never flashes in
    /// landscape ahead of the rotation.
    private func closePlayer() {
        hideTask?.cancel()
        boostPressTask?.cancel()
        onRequestClose()
    }

    private func toggleOrientation() {
        let next: UIInterfaceOrientationMask
        #if os(iOS)
        next = OrientationController.isLandscape ? .portrait : .landscapeRight
        #else
        next = .landscapeRight
        #endif
        // Notify the live player controller; its supportedInterfaceOrientations
        // drives UIKit, which animates the rotation by default.
        OrientationController.setPlayerOrientation(next)
        landscape = next == .landscapeRight
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            syncOrientation()
        }
        scheduleHide()
    }

    private func open(_ kind: PlayerPanel) {
        hideTask?.cancel()
        showControls = true
        switch kind {
        case .subtitles:
            subtitleOptions = makeSubtitleOptions()
            selectedSubtitleKey = currentSubtitleKey
        case .audio:
            audioOptions = controller.audioTracks
        default:
            break
        }
        panel = kind
    }

    private func closePanel() {
        panel = nil
        scheduleHide()
    }

    private func apply(_ option: SubtitleOption) {
        switch option.kind {
        case .off:
            controller.disableSubtitle()
        case .embedded:
            if let track = option.track { controller.selectSubtitle(track) }
        case .external:
            if let stream = option.stream { controller.loadExternalSubtitle(stream) }
        }
        selectedSubtitleKey = option.id
        rememberSubtitle(option.id)
        closePanel()
    }

    private func applyRate(_ rate: Double) {
        controller.setRate(rate)
        savedRate = rate
        hud = PlayerHUD(icon: "gauge.with.dots.needle.67percent", value: 0, text: rateLabel(rate))
        dismissHUDAfter(0.6)
        closePanel()
    }

    private func rateLabel(_ value: Double) -> String {
        value == 1 ? "1.0×" : String(format: "%g×", value)
    }

    private func timeLabel(_ seconds: Double) -> String {
        MediaFormat.clock(seconds)
    }

    // MARK: - Device status readout

    /// `.shortened` follows the user's 12/24-hour preference and locale
    /// instead of hard-coding a format.
    private func refreshClock() {
        clockText = Date().formatted(date: .omitted, time: .shortened)
    }

    /// Called only on entry and on the two system battery notifications —
    /// never on a timer. Apple's Energy Efficiency Guide: "Timers prevent the
    /// CPU from going to or staying in the idle state"; event notifications
    /// are the recommended replacement for polling.
    private func refreshBattery() {
        #if os(iOS)
        let device = UIDevice.current
        batteryLevel = device.batteryLevel
        batteryCharging = device.batteryState == .charging || device.batteryState == .full
        #endif
    }

    /// The clock only has minute resolution, so sleep until the next minute
    /// boundary instead of waking every second for an unchanged string.
    /// Apple's guide: repeating timers should fire no more often than needed
    /// and be stopped when the view leaves — both hold here.
    private func startClockTicker() {
        clockTask?.cancel()
        clockTask = Task { @MainActor in
            while !Task.isCancelled {
                let now = Date()
                let component = Calendar.current.dateComponents([.second, .nanosecond], from: now)
                let remaining = 60 - Double(component.second ?? 0) - Double(component.nanosecond ?? 0) / 1_000_000_000
                // SwiftUI views are structs: capturing `self` copies the view
                // value, but @State storage is shared (same as boostPressTask).
                try? await Task.sleep(for: .seconds(max(0.05, remaining)))
                guard !Task.isCancelled else { return }
                refreshClock()
            }
        }
    }

    // MARK: - Per-season track memory

    /// Jellyfin SeasonId identifies one season across all its episodes. Series
    /// and movies have no season, so they never reuse another title's choice.
    private var seasonKey: String? {
        guard current.isEpisode else { return nil }
        return current.seasonId
    }

    private var storedPreference: SeasonTrackPreference? {
        guard let key = seasonKey else { return nil }
        return seasonPreferences[key]
    }

    /// Apply remembered subtitle/audio choices once, after the stream's tracks
    /// are available. Called from the `ready` observer.
    private func applyStoredPreferenceIfNeeded() {
        guard let key = seasonKey, appliedSeasonKey != key,
              let pref = seasonPreferences[key]
        else { return }
        appliedSeasonKey = key

        if let subtitleKey = pref.subtitleKey {
            applySubtitleKey(subtitleKey)
        }
        if let audioKey = pref.audioKey,
           let track = controller.audioTracks.first(where: { Self.audioSignature($0) == audioKey }) {
            controller.player.selectTrack(track.id)
        }
    }

    private func applySubtitleKey(_ key: String) {
        if key == "off" {
            controller.disableSubtitle()
            selectedSubtitleKey = "off"
            return
        }
        if key.hasPrefix("e:") {
            let signature = String(key.dropFirst(2))
            if let track = controller.subtitleTracks.first(where: { Self.subtitleSignature($0) == signature }) {
                controller.selectSubtitle(track)
                selectedSubtitleKey = key
            }
            return
        }
        if key.hasPrefix("x:"), let index = Int(key.dropFirst(2)),
           let stream = controller.externalSubtitles.first(where: { $0.index == index }) {
            controller.loadExternalSubtitle(stream)
            selectedSubtitleKey = key
        }
    }

    /// Stable across episodes: mpv track IDs are per-file, so use content.
    private static func subtitleSignature(_ track: MPVMediaTrack) -> String {
        "\(track.language ?? "")|\(track.title ?? "")"
    }

    private static func audioSignature(_ track: MPVMediaTrack) -> String {
        "\(track.language ?? "")|\(track.codec ?? "")|\(track.title ?? "")"
    }

    private func rememberSubtitle(_ key: String) {
        guard let seasonKey else { return }
        seasonPreferences[seasonKey, default: SeasonTrackPreference()].subtitleKey = key
        SeasonTrackMemory.save(seasonPreferences)
    }

    private func rememberAudio(_ key: String) {
        guard let seasonKey else { return }
        seasonPreferences[seasonKey, default: SeasonTrackPreference()].audioKey = key
        SeasonTrackMemory.save(seasonPreferences)
    }

    // MARK: - Subtitle naming

    private var currentSubtitleKey: String {
        if let id = controller.selectedSubtitleID {
            return "e:" + String(describing: id)
        }
        return "off"
    }

    private func makeSubtitleOptions() -> [SubtitleOption] {
        var options: [SubtitleOption] = [
            SubtitleOption(id: "off", title: "关闭字幕", detail: nil, badge: nil, kind: .off, track: nil, stream: nil)
        ]
        var usedNames = Set<String>()

        for track in controller.subtitleTracks {
            var name = SubtitleNaming.name(title: track.title, language: track.language)
            name = unique(name, in: &usedNames)
            options.append(
                SubtitleOption(
                    id: "e:" + String(describing: track.id),
                    title: name,
                    detail: track.isSelected ? "正在使用" : nil,
                    badge: track.codec?.uppercased(),
                    kind: .embedded,
                    track: track,
                    stream: nil
                )
            )
        }

        for stream in controller.externalSubtitles {
            let name = SubtitleNaming.name(title: stream.displayTitle, language: stream.language)
            guard !usedNames.contains(name) else { continue }
            let uniqueName = unique(name, in: &usedNames)
            options.append(
                SubtitleOption(
                    id: "x:\(stream.index)",
                    title: uniqueName,
                    detail: "服务器外挂",
                    badge: (stream.codec ?? "srt").uppercased(),
                    kind: .external,
                    track: nil,
                    stream: stream
                )
            )
        }
        return options
    }

    private func unique(_ name: String, in used: inout Set<String>) -> String {
        var candidate = name
        var index = 2
        while used.contains(candidate) {
            candidate = "\(name) \(index)"
            index += 1
        }
        used.insert(candidate)
        return candidate
    }

    // MARK: - Session

    /// Resolve the queue and load. Orientation is handled entirely by the
    /// presentation: `PlayerHostingController` declares landscape in
    /// `preferredInterfaceOrientationForPresentation`, so UIKit rotates to
    /// landscape *with the present animation*. No `requestGeometryUpdate`
    /// here — that would compete with the presentation animation and snap.
    private func begin() async {
        syncOrientation()

        #if os(iOS)
        // Wait for the scene to finish rotating to landscape before creating
        // the mpv surface and starting playback. Doing it in portrait is what
        // left mpv's video viewport half-width after the rotation.
        await waitForLandscapeReady()
        #endif
        surfaceReady = true
        await Task.yield()

        // The season list only feeds previous/next, so it must never gate the
        // first frame: both start together and the queue is filled in after.
        async let queue = fetchSiblings()
        await load(current)
        siblings = await queue
        prefetchNeighbours()
        scheduleHide()

        // Reflect the settled geometry in the toggle icon (never requests
        // geometry again — the rotation is already complete by now).
        syncOrientation()
    }

    #if os(iOS)
    /// Suspends until `.onReceive` flips `readyFlag` (landscape rotation
    /// settled), or a short fallback timeout. Polling a @MainActor flag avoids
    /// the double-resume hazard of a continuation with two wake sources.
    @MainActor
    private func waitForLandscapeReady() async {
        guard !surfaceReady else { return }
        let deadline = Date().addingTimeInterval(1.2)
        while !readyFlag && !surfaceReady && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
    #endif

    /// The play queue is the *whole series*, not just the season that was tapped.
    ///
    /// Fetching one season made the last episode of a season a dead end: the
    /// queue had no successor, so the old code either stopped or fell back to a
    /// stale index and replayed S01E01. Omitting `seasonId` is the official way
    /// to ask for every episode (OpenAPI: "Optional. Filter by season id."), and
    /// the order is then the server's own numbering.
    private func fetchSiblings() async -> [JFItem] {
        guard item.isEpisode, let seriesID = item.seriesId else { return [] }
        let all = (try? await client.episodes(seriesID: seriesID)) ?? []

        let queue = all
            // Season 0 is Jellyfin's bucket for specials. Extras are not part of
            // the sequential run, so they never become "next episode".
            .filter { ($0.parentIndexNumber ?? 1) > 0 }
            .sorted {
                ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0)
                    < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0)
            }

        // A special, or an item the list does not contain, gets no neighbours
        // rather than a wrong one.
        guard queue.contains(where: { $0.id == item.id }) else { return [item] }
        return queue
    }

    private func play(_ target: JFItem) {
        countdownTask?.cancel()
        countdown = nil
        seriesFinished = false
        Task { await load(target) }
    }

    private func load(_ target: JFItem) async {
        loading = true
        rateApplied = false
        techLine = ""
        panel = nil
        showMediaInfo = false
        mediaInfo = nil
        current = target
        // Each episode is a fresh mpv file with fresh track IDs; re-apply the
        // season's remembered choice when its tracks become ready.
        appliedSeasonKey = nil

        do {
            // Already in flight since the tap (or since the previous episode
            // started), so this usually returns without touching the network.
            let prepared = try await PlaybackPreflight.shared.take(target, client: client)
            techLine = prepared.techLine
            controller.play(
                url: prepared.url,
                startSeconds: prepared.startSeconds,
                client: client,
                session: prepared.session,
                externalSubtitles: prepared.externalSubtitles
            )
        } catch {
            controller.fail("\(error)")
        }
        loading = false
        // The queue spans the whole series, so a target is normally already in
        // it. If it is not (a special, or a resumed episode the list skipped),
        // rebuild it instead of leaving next/previous dead or pointing at the
        // previous season's last episode.
        if !siblings.isEmpty, siblingIndex == nil {
            siblings = await fetchSiblings()
        }
        prefetchNeighbours()
    }

    /// Warm the neighbours while this episode plays, so "next episode" and the
    /// auto-advance countdown start instantly instead of after two round trips.
    private func prefetchNeighbours() {
        guard let index = siblingIndex else { return }
        for offset in [1, -1] where siblings.indices.contains(index + offset) {
            PlaybackPreflight.shared.prefetch(siblings[index + offset], client: client)
        }
    }

    /// Auto-advance after the file ends (user request). The countdown can be
    /// overridden. The queue spans the whole series, so the countdown also runs
    /// for the last episode of a season and rolls into the next season. Only the
    /// true final episode says "本剧已完结" and never restarts anything.
    private func scheduleNextEpisode() {
        hideTask?.cancel()
        showControls = true
        guard nextEpisode != nil else {
            countdownTask?.cancel()
            countdown = nil
            seriesFinished = true
            return
        }
        countdownTask?.cancel()
        countdownTask = Task { @MainActor in
            for remaining in stride(from: 5, through: 1, by: -1) {
                countdown = remaining
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            guard let next = nextEpisode else {
                seriesFinished = true
                return
            }
            await load(next)
        }
    }

    static let rates: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]
}

// MARK: - Supporting types

enum PlayerPanel: String, Identifiable, Equatable {
    case subtitles
    case audio
    case speed
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .subtitles: return "字幕"
        case .audio: return "音轨"
        case .speed: return "播放速度"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .subtitles: return "captions.bubble"
        case .audio: return "waveform"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .settings: return "slider.horizontal.3"
        }
    }
}

private enum DragKind {
    case brightness
    case volume
}

struct PlayerHUD: Equatable {
    let icon: String
    let value: Double
    let text: String?
}

/// System screen brightness. `UIScreen.main` is deprecated, so the active
/// window scene's screen is used instead.
enum Brightness {
    #if os(iOS)
    static var value: CGFloat {
        get { screen?.brightness ?? 0.5 }
        set { screen?.brightness = min(1, max(0, newValue)) }
    }

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .screen
    }
    #else
    static var value: CGFloat = 1
    #endif
}

// MARK: - Subtitle model

struct SubtitleOption: Identifiable {
    enum Kind { case off, embedded, external }

    let id: String
    let title: String
    let detail: String?
    let badge: String?
    let kind: Kind
    let track: MPVMediaTrack?
    let stream: JFMediaStream?
}

/// mpv often reports a subtitle track's title as the file URL it was loaded
/// from, and Jellyfin titles carry release-group noise — both are unusable in a
/// picker, so names are normalised here.
enum SubtitleNaming {
    private static let separators: [Character] = ["£", "|", "/", "\\"]

    static func name(title: String?, language code: String?) -> String {
        if let cleaned = clean(title) { return cleaned }
        if let code, let mapped = languageName(code) { return "\(mapped) 字幕" }
        return "未命名字幕"
    }

    static func clean(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

        let lower = text.lowercased()
        if lower.contains("://") || lower.contains("api_key") || lower.hasPrefix("stream.") { return nil }

        if let cut = text.firstIndex(where: { separators.contains($0) }) {
            text = String(text[..<cut])
        }

        for suffix in ["-ASS", "-SRT", "-SSA", "-VTT", " ASS", " SRT"] where text.uppercased().hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 32 else { return nil }
        return text
    }

    static func languageName(_ code: String) -> String? {
        switch code.lowercased() {
        case "zh", "chi", "zho", "chs", "cht", "zh-cn", "zh-hans", "zh-hant": return "中文"
        case "en", "eng": return "英文"
        case "ja", "jpn": return "日文"
        case "ko", "kor": return "韩文"
        case "yue": return "粤语"
        default: return nil
        }
    }
}

// MARK: - Panel pieces

/// Liquid Glass capsule for the player's option panels.
///
/// `glassEffect(_:in:)` is iOS 26+; `.clear` is the variant HIG `materials.md`
/// prescribes for components that float above rich media backgrounds. Older
/// systems fall back to the standard thin material — same shape and layout.
/// Hairline separator inside the media-info card (kept local to the player).
struct MediaInfoDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(height: 0.5)
            .padding(.horizontal, 14)
            .padding(.top, 4)
    }
}

struct GlassCapsuleShape: ViewModifier {
    private static let cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        // HIG `materials`: the *regular* variant is for capsules carrying text
        // ("when components have a significant amount of text"); `.clear` would
        // wash these labels out over video. iOS 27 baseline — no fallback.
        content
            .glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            )
            // System-owned add/remove animation for the glass material: keeps the
            // chip tap responsive instead of re-compositing per frame.
            .glassEffectTransition(.materialize)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    }
}

struct PanelRow: View {
    let title: String
    var detail: String?
    var badge: String?
    var selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }

                if selected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(K.accent)
                }
            }
            .frame(minHeight: 36)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.5)
            .padding(.leading, 14)
    }
}

struct PanelEmpty: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
    }
}

/// Hairline progress bar with a drag thumb — the reference player's scrubber.
struct SeekBar: View {
    let fraction: Double
    var onScrub: (Double) -> Void
    var onCommit: (Double) -> Void

    @State private var dragging = false
    @State private var dragFraction: Double = 0

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let value = min(1, max(0, dragging ? dragFraction : fraction))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.26))
                    .frame(height: 3)
                Capsule()
                    .fill(Color.white)
                    .frame(width: value * width, height: 3)
                Circle()
                    .fill(Color.white)
                    .frame(width: dragging ? 14 : 11, height: dragging ? 14 : 11)
                    .offset(x: value * width - (dragging ? 7 : 5.5))
            }
            .frame(height: 26, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        dragging = true
                        dragFraction = min(1, max(0, gesture.location.x / width))
                        onScrub(dragFraction)
                    }
                    .onEnded { _ in
                        onCommit(dragFraction)
                        dragging = false
                    }
            )
        }
        .frame(height: 26)
    }
}

extension MPVMediaTrack {
    var displayLabel: String {
        let name = title.map { SubtitleNaming.clean($0) ?? $0 } ?? language ?? "轨道 \(mpvID)"
        return "\(name) (\(codec ?? "unknown"))"
    }
}
