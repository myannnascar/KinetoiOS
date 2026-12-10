import SwiftUI

extension PlayerView {
    // MARK: - Video layer

    /// The title's own artwork stands in for the video until mpv presents its
    /// first frame. It is almost always already in the image cache (the detail
    /// page just showed it), so this is a cross-fade, not a second load.
    func coverLayer(size: CGSize) -> some View {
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

    var coverURL: URL? {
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
    var safe: EdgeInsets { Screen.insets }

    var needsLoadingPill: Bool {
        controller.errorMessage == nil
            && !controller.finished
            && (loading || !controller.ready)
    }

    var subtitleLayer: some View {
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
    var subtitleBottomMargin: CGFloat {
        guard showControls else { return 30 }
        return landscape ? 128 : 152
    }

    var scrim: some View {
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
    func controlsLayer(width: CGFloat, height: CGFloat) -> some View {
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
    func controlsContent(width: CGFloat, height: CGFloat) -> some View {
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

    var topBar: some View {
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
    var statusLine: some View {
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
    var deviceStatusReadout: some View {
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

    var batterySymbol: String {
        guard batteryLevel >= 0 else { return "battery.100" }
        switch batteryLevel {
        case ..<0.06: return "battery.0"
        case ..<0.30: return "battery.25"
        case ..<0.55: return "battery.50"
        case ..<0.80: return "battery.75"
        default: return "battery.100"
        }
    }

    var batteryText: String {
        guard batteryLevel >= 0 else { return "—" }
        return "\(Int((batteryLevel * 100).rounded()))%"
    }

    var bottomBar: some View {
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

    func chip(_ title: String?, _ system: String, action: @escaping () -> Void) -> some View {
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

    var seekRow: some View {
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
                },
                accessibilityValueText: "\(timeLabel(displayPosition)) / \(timeLabel(controller.duration))",
                onAdjustBy: { controller.skip(by: $0); scheduleHide() }
            )
            .disabled(controller.duration <= 0)

            Text(timeLabel(controller.duration))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.78))
                .frame(width: 52, alignment: .trailing)
        }
    }

    var transportRow: some View {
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

    func episodeButton(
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

    func barButton(_ system: String, label: String, action: @escaping () -> Void) -> some View {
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

    func hudView(_ hud: PlayerHUD) -> some View {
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

    var loadingPill: some View {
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

    func errorPill(_ message: String) -> some View {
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
    var upNextPill: some View {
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

    func upNextLabel(_ episode: JFItem) -> String {
        if let code = MediaFormat.episodeCode(episode) { return "\(code) · \(episode.name)" }
        return episode.name
    }

}
