import SwiftUI
import MPVUI

/// Full-screen player. The video surface stays untouched (official MPVUI view);
/// the chrome is a thin monochrome layer: title + close/rotate on top, a single
/// bottom block with the server's technical line, a hairline progress bar and
/// the transport buttons.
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
    @State private var techLine = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MPVVideoPlayer(player: controller.player)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }

            if !controller.ready && controller.errorMessage == nil {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("正在载入…")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Capsule().fill(.ultraThinMaterial))
                .allowsHitTesting(false)
            }

            if !controller.subtitleText.isEmpty {
                VStack {
                    Spacer(minLength: 0)
                    Text(controller.subtitleText)
                        .font(.system(size: subtitleSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.horizontal, 24)
                        .padding(.bottom, showControls ? (landscape ? 150 : 190) : 56)
                        .shadow(color: .black.opacity(0.9), radius: 4, y: 2)
                }
                .allowsHitTesting(false)
            }

            if showControls {
                scrim
                VStack(spacing: 0) {
                    topBar
                    if let message = controller.errorMessage {
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.7), in: Capsule())
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                    }
                    Spacer(minLength: 0)
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .task { await start() }
        .onDisappear {
            hideTask?.cancel()
            OrientationController.unlock()
            controller.stop()
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showControls)
    }

    // MARK: - Scrim

    private var scrim: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Color.black.opacity(0.78), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 150)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, Color.black.opacity(0.86)], startPoint: .top, endPoint: .bottom)
                .frame(height: 240)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Top

    private var topBar: some View {
        ZStack {
            Text(headerTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .padding(.horizontal, 130)

            HStack(spacing: 4) {
                barButton("xmark", label: "关闭") { dismiss() }
                Spacer(minLength: 0)
                barButton(landscape ? "rectangle.portrait" : "rectangle", label: "切换横竖屏") { toggleOrientation() }
                Menu {
                    settingsMenu
                } label: {
                    barIcon("ellipsis")
                }
                .accessibilityLabel("更多设置")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func barButton(_ system: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            barIcon(system)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func barIcon(_ system: String) -> some View {
        Image(systemName: system)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var headerTitle: String {
        if item.isEpisode {
            let code = MediaFormat.episodeCode(item).map { " · \($0)" } ?? ""
            return (item.seriesName ?? item.name) + code
        }
        return item.name
    }

    // MARK: - Bottom

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(techLine.isEmpty ? "直接播放" : techLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)

                Spacer(minLength: 8)

                Menu { subtitleMenu } label: {
                    barIcon("captions.bubble")
                }
                .accessibilityLabel("字幕")

                playerMenu(system: "slider.horizontal.3", label: "设置") { settingsMenu }
            }
            .frame(height: 40)

            HStack(spacing: 12) {
                Text(timeLabel(displayPosition))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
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
                    }
                )
                .disabled(controller.duration <= 0)

                Text(timeLabel(controller.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 52, alignment: .trailing)
            }

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                transport("gobackward.10", label: "快退 10 秒") { controller.skip(by: -10) }
                Button { controller.togglePlayback() } label: {
                    Image(systemName: controller.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.isPaused ? "播放" : "暂停")
                transport("goforward.10", label: "快进 10 秒") { controller.skip(by: 10) }
                Spacer(minLength: 0)
            }
            .frame(height: 56)

            if showDiagnostics {
                Text(controller.statusText)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.5))
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    private var displayPosition: Double {
        seeking ? seekTarget : controller.position
    }

    private func transport(_ system: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: 72, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func playerMenu<Content: View>(system: String, label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu { content() } label: {
            barIcon(system)
        }
        .accessibilityLabel(label)
    }

    private func timeLabel(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    // MARK: - Menus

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

    private func start() async {
        do {
            let info = try await client.playbackInfo(id: item.id)
            let meta = try await client.itemMeta(id: item.id)
            let mediaID = info.mediaSources?.first?.id ?? meta.mediaSourceID
            guard let url = URL(string: client.streamURL(itemID: item.id, mediaSourceID: mediaID)) else {
                controller.fail("无效的播放地址")
                return
            }
            techLine = meta.videoStream?.technicalLine ?? ""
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
                    .frame(width: dragging ? 14 : 10, height: dragging ? 14 : 10)
                    .offset(x: value * width - (dragging ? 7 : 5))
            }
            .frame(height: 24, alignment: .center)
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
        .frame(height: 24)
    }
}

extension MPVMediaTrack {
    var displayLabel: String {
        let name = title ?? language ?? "轨道 \(mpvID)"
        return "\(name) (\(codec ?? "unknown"))"
    }
}
