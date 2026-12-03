import SwiftUI
import MPVUI

/// Full-screen player with complete controls. Video is the official MPVUI
/// surface; text subtitles are drawn by SwiftUI (CJK glyphs from system font —
/// MPVUI ships no fonts, so mpv's own renderer shows tofu for Chinese).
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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MPVVideoPlayer(player: controller.player)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleControls() }

            // Chinese subtitles: system font guarantees glyphs. Positioned above
            // the bottom controls so it stays readable in both orientations.
            if !controller.subtitleText.isEmpty {
                VStack {
                    Spacer()
                    Text(controller.subtitleText)
                        .font(.system(size: landscape ? 22 : 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black, radius: 3)
                        .padding(.horizontal)
                        .padding(.bottom, showControls ? 150 : 40)
                }
                .allowsHitTesting(false)
            }

            if showControls {
                LinearGradient(
                    colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack {
                    topBar
                    Spacer()
                    controls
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
        .onAppear { OrientationController.lock(.landscapeRight) }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("返回")

            Text(item.displayTitle)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 20)

            Button { toggleOrientation() } label: {
                Image(systemName: landscape ? "rectangle.portrait" : "rectangle")
                    .frame(minWidth: 44, minHeight: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("切换横竖屏")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let message = controller.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.red.opacity(0.75), in: Capsule())
                    .textSelection(.enabled)
            }

            // Scrubber: drag to seek anywhere in the timeline.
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
                .tint(.white)
                .padding(.horizontal)

                HStack {
                    Text(formatTime(seeking ? seekTarget : controller.position))
                    Spacer()
                    Text(formatTime(controller.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal)
            }

            // Transport + menus.
            HStack(spacing: 16) {
                menuButton(system: "captions.bubble", label: "字幕") {
                    subtitleMenu
                }
                Button { controller.skip(by: -10) } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 28))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("快退10秒")

                Button { controller.togglePlayback() } label: {
                    Image(systemName: controller.isPaused ? "play.circle.fill" : "pause.circle.fill")
                        .font(.system(size: 46))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel(controller.isPaused ? "播放" : "暂停")

                Button { controller.skip(by: 10) } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 28))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("快进10秒")

                menuButton(system: "gearshape", label: "设置") {
                    settingsMenu
                }
            }

            Text(controller.statusText)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.bottom, 24)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showControls)
    }

    private func menuButton<Content: View>(system: String, label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: system)
                    .font(.system(size: 22))
                Text(label)
                    .font(.caption2)
            }
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(.white)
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
                    Label(
                        track.displayLabel,
                        systemImage: controller.selectedSubtitleID == track.id ? "checkmark" : ""
                    )
                }
            }
            if !controller.externalSubtitles.isEmpty {
                Section("服务器外挂字幕") {
                    ForEach(controller.externalSubtitles, id: \.index) { stream in
                        Button {
                            controller.loadExternalSubtitle(stream)
                        } label: {
                            Label(stream.displayTitle ?? stream.language ?? "轨道 \(stream.index)",
                                  systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
        }
    }

    private var settingsMenu: some View {
        Group {
            Section("播放速度") {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button {
                        controller.setRate(rate)
                    } label: {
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
                    Button {
                        controller.setVolume(Double(level))
                    } label: {
                        Label("\(level)%", systemImage: controller.volume == Double(level) ? "checkmark" : "")
                    }
                }
            }
            if !controller.audioTracks.isEmpty {
                Section("音轨") {
                    ForEach(controller.audioTracks) { track in
                        Button {
                            controller.player.selectTrack(track.id)
                        } label: {
                            Label(track.displayLabel, systemImage: track.isSelected ? "checkmark" : "")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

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
            let startSeconds = Double(meta.resumeTicks) / 1e7
            controller.play(
                url: url,
                startSeconds: startSeconds,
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
