import SwiftUI
import MPVUI

/// Full-screen player. The video layer is the official MPVUI SwiftUI surface.
/// Controls float above a dimming layer (HIG: media playback controls over
/// visually rich content need a dimming layer for legibility). The diagnostic
/// line stays visible from M3-1 bring-up, but is styled as an unobtrusive
/// capsule instead of raw red text.
struct PlayerView: View {
    let item: JFItem
    let client: JFClient
    @StateObject private var controller = PlaybackController()
    @Environment(\.dismiss) private var dismiss
    @State private var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Official MPVUI SwiftUI surface: handles surface registration and
            // window lifecycle so video actually starts (the hand-rolled
            // UIViewRepresentable only called activateRenderingSurface()).
            MPVVideoPlayer(player: controller.player)
                .ignoresSafeArea()

            // Dimming layer keeps overlaid controls legible over any frame.
            LinearGradient(
                colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)],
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
        .statusBarHidden(false)
        .task { await start() }
        .onDisappear { controller.stop() }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .accessibilityLabel("返回")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)

            Text(item.displayTitle)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 44)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var controls: some View {
        VStack(spacing: 14) {
            if let message = controller.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.red.opacity(0.75), in: Capsule())
                    .textSelection(.enabled)
            }

            // Diagnostic capsule: subtle, but keeps mpv failures visible.
            Text(controller.statusText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.35), in: Capsule())

            HStack(spacing: 20) {
                Button {
                    paused.toggle()
                    controller.setPaused(paused)
                } label: {
                    Image(systemName: paused ? "play.circle.fill" : "pause.circle.fill")
                        .font(.system(size: 44))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(paused ? "播放" : "暂停")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)

                Text("\(formatTime(controller.position)) / \(formatTime(controller.duration))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 28)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: paused)
    }

    // MARK: - Helpers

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
            // Server is authoritative for playability and the resume point.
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
            controller.play(url: url, startSeconds: startSeconds, client: client, session: session)
            paused = false
        } catch {
            controller.fail("\(error)")
        }
    }
}
