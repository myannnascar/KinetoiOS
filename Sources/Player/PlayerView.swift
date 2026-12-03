import SwiftUI
import MPVUI

/// Full-screen player. The video surface stays untouched (official MPVUI view);
/// the chrome is a thin monochrome layer: title + close/rotate on top, one
/// bottom block with the server's technical line, a hairline seek bar and the
/// transport buttons.
///
/// Track pickers are plain `.sheet` lists rather than `Menu`s: a `Menu`'s content
/// is rebuilt on every state tick (the playback pump runs at 2 Hz), which made
/// the popup flicker and its scroll unusable.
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
    @State private var sheet: PlayerSheet?
    @State private var subtitleSnapshot: [SubtitleOption] = []
    @State private var subtitleSelectedKey = "off"
    @State private var audioSnapshot: [MPVMediaTrack] = []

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
        #if os(iOS)
        .statusBarHidden(true)
        #endif
        .task { await start() }
        .onDisappear {
            hideTask?.cancel()
            OrientationController.unlock()
            controller.stop()
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showControls)
        .sheet(item: $sheet) { which in
            switch which {
            case .subtitles:
                SubtitlePicker(
                    options: subtitleSnapshot,
                    selectedKey: subtitleSelectedKey,
                    size: $subtitleSize,
                    onPick: apply
                )
            case .settings:
                SettingsPicker(
                    rate: controller.playbackRate,
                    volume: controller.volume,
                    isMuted: controller.isMuted,
                    audioTracks: audioSnapshot,
                    onRate: { controller.setRate($0) },
                    onVolume: { controller.setVolume($0) },
                    onMute: { controller.toggleMute() },
                    onAudio: { controller.player.selectTrack($0) },
                    showDiagnostics: $showDiagnostics
                )
            }
        }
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
                barButton("slider.horizontal.3", label: "设置") { openSettings() }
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

                barButton("captions.bubble", label: "字幕") { openSubtitles() }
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

    // MARK: - Pickers

    private func openSubtitles() {
        subtitleSnapshot = makeSubtitleOptions()
        subtitleSelectedKey = currentSubtitleKey
        hideTask?.cancel()
        sheet = .subtitles
    }

    private func openSettings() {
        audioSnapshot = controller.audioTracks
        hideTask?.cancel()
        sheet = .settings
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
    }

    private var currentSubtitleKey: String {
        if let id = controller.selectedSubtitleID {
            return "e:" + String(describing: id)
        }
        return "off"
    }

    /// One readable list: mpv's own tracks first (names cleaned, codecs as a
    /// badge), then Jellyfin's external streams that are not already loaded,
    /// de-duplicated by name.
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

enum PlayerSheet: String, Identifiable {
    case subtitles
    case settings

    var id: String { rawValue }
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

// MARK: - Pickers

/// Native list in a sheet: scrolls properly and keeps its state, unlike a
/// rebuilt `Menu`.
struct SubtitlePicker: View {
    let options: [SubtitleOption]
    let selectedKey: String
    @Binding var size: CGFloat
    let onPick: (SubtitleOption) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(options) { option in
                        Button {
                            onPick(option)
                            dismiss()
                        } label: {
                            row(option)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section("字幕大小") {
                    HStack(spacing: 12) {
                        Text("小")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $size, in: 14...34, step: 2)
                        Text("大")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("字幕")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func row(_ option: SubtitleOption) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                if let detail = option.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let badge = option.badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            }
            if option.id == selectedKey {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(K.accent)
            }
        }
        .contentShape(Rectangle())
    }
}

struct SettingsPicker: View {
    let rate: Double
    let volume: Double
    let isMuted: Bool
    let audioTracks: [MPVMediaTrack]
    let onRate: (Double) -> Void
    let onVolume: (Double) -> Void
    let onMute: () -> Void
    let onAudio: (MPVMediaTrackIdentifier) -> Void
    @Binding var showDiagnostics: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var volumeValue: Double = 0

    private let rates: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            List {
                Section("播放速度") {
                    ForEach(rates, id: \.self) { value in
                        Button {
                            onRate(value)
                        } label: {
                            HStack {
                                Text(rateLabel(value))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                if abs(rate - value) < 0.01 {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(K.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section("音量") {
                    HStack(spacing: 12) {
                        Image(systemName: isMuted ? "speaker.slash" : "speaker.wave.2")
                            .foregroundStyle(.secondary)
                        Slider(value: $volumeValue, in: 0...100, step: 5) { editing in
                            if !editing { onVolume(volumeValue) }
                        }
                        Text("\(Int(volumeValue))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                    Button {
                        onMute()
                    } label: {
                        Text(isMuted ? "取消静音" : "静音")
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }

                if !audioTracks.isEmpty {
                    Section("音轨") {
                        ForEach(Array(audioTracks.enumerated()), id: \.offset) { _, track in
                            Button {
                                onAudio(track.id)
                            } label: {
                                HStack {
                                    Text(track.displayLabel)
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                    if track.isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(K.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("其他") {
                    Toggle("显示诊断信息", isOn: $showDiagnostics)
                }
            }
            .navigationTitle("设置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { volumeValue = volume }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func rateLabel(_ value: Double) -> String {
        value == 1 ? "正常" : String(format: "%gx", value)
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
        let name = title.map { SubtitleNaming.clean($0) ?? $0 } ?? language ?? "轨道 \(mpvID)"
        return "\(name) (\(codec ?? "unknown"))"
    }
}
