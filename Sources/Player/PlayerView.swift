import SwiftUI
import MPVUI

/// Full-screen player. Video stays untouched (official MPVUI surface); all
/// chrome lives above it in one consistent control layer. Plain-text subtitles
/// are drawn by SwiftUI; ASS/SSA effects render inside mpv with the bundled
/// Noto Sans CJK SC font configured in PlaybackController.
struct PlayerView: View {
    let item: JFItem
    let client: JFClient
    @StateObject private var controller = PlaybackController()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showControls = true
    @State private var landscape = false
    @State private var hideTask: Task<Void, Never>?
    @State private var seeking = false
    @State private var seekTarget: Double = 0
    @State private var subtitleSize: CGFloat = 20
    @State private var showDiagnostics = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MPVVideoPlayer(player: controller.player)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }

            if !controller.ready && controller.errorMessage == nil {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("正在载入影片…")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(Capsule().fill(.ultraThinMaterial))
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7) }
                .allowsHitTesting(false)
            }

            if let message = controller.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.red.opacity(0.78)))
                    .padding(.top, 54)
                    .allowsHitTesting(false)
            }

            if !controller.subtitleText.isEmpty {
                VStack {
                    Spacer(minLength: 0)
                    Text(controller.subtitleText)
                        .font(.system(size: subtitleSize, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.48), in: Capsule())
                        .padding(.horizontal, 20)
                        .padding(.bottom, showControls ? (landscape ? 132 : 176) : 46)
                        .shadow(color: .black.opacity(0.9), radius: 4, y: 2)
                }
                .allowsHitTesting(false)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: controller.subtitleText)
            }

            if showControls {
                LinearGradient(
                    colors: [Color.black.opacity(0.82), .clear, .clear, Color.black.opacity(0.86)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack {
                    topBar
                    Spacer(minLength: 0)
                    controlPanel
                }
            }
        }
        .statusBarHidden(true)
        .task { await start() }
        .onDisappear {
            hideTask?.cancel()
            OrientationController.unlock()
            controller.stop()
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                .frame(minWidth: 44, minHeight: 44)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(item.seriesName ?? item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if item.isEpisode {
                    Text(item.name)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)

            Button { toggleOrientation() } label: {
                Image(systemName: landscape ? "rectangle.portrait" : "rectangle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                .frame(minWidth: 44, minHeight: 44)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换横竖屏")
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var controlPanel: some View {
        VStack(spacing: 12) {
            if let message = controller.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.red.opacity(0.75), in: Capsule())
                    .textSelection(.enabled)
            }

            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { seeking ? seekTarget : controller.position },
                        set: { newValue in
                            seeking = true
                            seekTarget = newValue
                        }
                    ),
                    in: 0...max(controller.duration, 1),
                    onEditingChanged: { editing in
                        if !editing {
                            controller.seek(to: seekTarget)
                            seeking = false
                        }
                    },
                    label: { EmptyView() }
                )
                .tint(K.accent)

                HStack {
                    Text(formatTime(seeking ? seekTarget : controller.position))
                    Spacer()
                    Text(formatTime(controller.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
            }

            HStack(spacing: 8) {
                playerMenu(system: "captions.bubble", label: "字幕") { subtitleMenu }
                transportButton(system: "gobackward.10", label: "快退 10 秒", size: 25) {
                    controller.skip(by: -10)
                }
                Button { controller.togglePlayback() } label: {
                    Image(systemName: controller.isPaused ? "play.circle.fill" : "pause.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.isPaused ? "播放" : "暂停")
                transportButton(system: "goforward.10", label: "快进 10 秒", size: 25) {
                    controller.skip(by: 10)
                }
                playerMenu(system: "slider.horizontal.3", label: "设置") { settingsMenu }
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)

            if showDiagnostics {
                Text(controller.statusText)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .padding(.bottom, 12)
        .background(
            RoundedRectangle(cornerRadius: K.radiusCard, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay {
            RoundedRectangle(cornerRadius: K.radiusCard, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
        }
        .padding(.horizontal, landscape ? 40 : 12)
        .padding(.bottom, landscape ? 18 : 26)
    }

    private func transportButton(system: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func playerMenu<Content: View>(system: String, label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu { content() } label: {
            VStack(spacing: 3) {
                Image(systemName: system)
                    .font(.system(size: 20, weight: .semibold))
                Text(label)
                    .font(.caption2)
            }
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitleMenu: some View {
        Group {
            Button {
                controller.disableSubtitle()
            } label: {
                Label("关闭字幕", systemImage: controller.selectedSubtitleID == nil ? "checkmark" : "")
            }
            ForEach(controller.subtitleTracks) { track in
                Button {
                    controller.selectSubtitle(track)
                } label: {
                    Label(track.displayLabel, systemImage: controller.selectedSubtitleID == track.id ? "checkmark" : "")
                }
            }
            if !controller.externalSubtitles.isEmpty {
                Section("服务器外挂字幕") {
                    ForEach(controller.externalSubtitles, id: \.index) { stream in
                        Button { controller.loadExternalSubtitle(stream) } label: {
                            Label(stream.displayTitle ?? stream.language ?? "轨道 \(stream.index)",
                                  systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
            Section("字幕大小") {
                Button { subtitleSize = max(14, subtitleSize - 2) } label: {
                    Label("缩小", systemImage: "textformat.size.smaller")
                }
                Button { subtitleSize = min(34, subtitleSize + 2) } label: {
                    Label("放大", systemImage: "textformat.size.larger")
                }
            }
        }
    }

    private var settingsMenu: some View {
        Group {
            Section("播放速度") {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button { controller.setRate(rate) } label: {
                        Label(String(format: "%.2gx", rate),
                              systemImage: controller.playbackRate == rate ? "checkmark" : "")
                    }
                }
            }
            Section("音量") {
                Button { controller.toggleMute() } label: {
                    Label(controller.isMuted ? "取消静音" : "静音",
                          systemImage: controller.isMuted ? "speaker.slash" : "speaker.wave.2")
                }
                ForEach([0, 25, 50, 75, 100], id: \.self) { level in
                    Button { controller.setVolume(Double(level)) } label: {
                        Label("\(level)%", systemImage: controller.volume == Double(level) ? "checkmark" : "")
                    }
                }
            }
            if !controller.audioTracks.isEmpty {
                Section("音轨") {
                    ForEach(controller.audioTracks) { track in
                        Button { controller.player.selectTrack(track.id) } label: {
                            Label(track.displayLabel, systemImage: track.isSelected ? "checkmark" : "")
                        }
                    }
                }
            }
            Section("其他") {
                Button { showDiagnostics.toggle() } label: {
                    Label(showDiagnostics ? "隐藏诊断信息" : "显示诊断信息", systemImage: "ladybug")
                }
            }
        }
    }

    // MARK: - Behaviour

    private func toggleControls() {
        showControls.toggle()
        hideTask?.cancel()
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                showControls = false
            }
        }
    }

    private func toggleOrientation() {
        landscape.toggle()
        OrientationController.lock(landscape ? .landscapeRight : .portrait)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    private func start() async {
        do {
            let info = try await client.playbackInfo(id: item.id)
            let meta = try await client.itemMeta(id: item.id)
            let mediaID = info.mediaSources?.first?.id ?? meta.mediaSourceID
            guard let url = URL(string: client.streamURL(itemID: item.id, mediaSourceID: mediaID)) else {
                controller.fail("无效的播放地址")
                return
            }
            let session = JFSession(
                itemID: item.id,
                mediaSourceID: mediaID,
                playSessionID: info.playSessionID ?? meta.playSessionID
            )
            controller.play(
                url: url,
                startSeconds: Double(meta.resumeTicks) / 1e7,
                client: client,
                session: session,
                externalSubtitles: meta.subtitleStreams
            )
            scheduleHide()
        } catch {
            controller.fail("\(error)")
        }
    }
}

extension MPVMediaTrack {
    var displayLabel: String {
        let name = title ?? language ?? "轨道 \(mpvID)"
        return "\(name) (\(codec ?? "unknown"))"
    }
}
