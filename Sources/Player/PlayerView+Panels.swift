import SwiftUI
import MPVUI

extension PlayerView {
    // MARK: - Panels

    /// Compact floating capsule. `playing-video.md` says supporting content
    /// must not obscure playback; `popovers.md` says make it only big enough
    /// for its contents, and close it when an item is selected. So this floats
    /// just above the buttons that opened it, never spans the full height,
    /// and every selection dismisses it immediately.
    func panelLayer(_ kind: PlayerPanel, width: CGFloat, height: CGFloat) -> some View {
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
    func panelBody(_ kind: PlayerPanel) -> some View {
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
    func mediaInfoCard(maxHeight: CGFloat) -> some View {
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
    func mediaInfoSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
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

    func mediaInfoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.65))
            Spacer(minLength: 8)
            Text(value).font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white).lineLimit(1)
        }
        .frame(minHeight: 26).padding(.horizontal, 14)
    }

    func loadMediaInfoIfNeeded() async {
        guard mediaInfo == nil else { return }
        mediaInfoLoading = true
        let detail: JFItem? = try? await client.itemDetail(id: current.id)
        mediaInfo = detail
        mediaInfoLoading = false
    }

    var subtitleSizeControl: some View {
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

}
