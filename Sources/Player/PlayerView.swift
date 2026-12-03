import SwiftUI
import MPVUI

struct PlayerView: View {
    let item: JFItem
    let client: JFClient
    @StateObject private var controller = PlaybackController()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // Official MPVUI SwiftUI surface: handles surface registration and
            // window lifecycle so video actually starts (the hand-rolled
            // UIViewRepresentable only called activateRenderingSurface()).
            MPVVideoPlayer(player: controller.player)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.title2)
                    }
                    Spacer()
                    Text(item.displayTitle).lineLimit(1)
                    Spacer()
                }
                .padding()
                .foregroundStyle(.white)

                Spacer()

                VStack(spacing: 6) {
                    if let message = controller.errorMessage {
                        Text(message).foregroundStyle(.red).font(.footnote)
                    }
                    // Diagnostic status (state/ready/error) so a silent mpv
                    // failure is visible during M3-1 bring-up.
                    Text(controller.statusText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                    HStack {
                        Button {
                            controller.setPaused(true)
                        } label: {
                            Image(systemName: "pause.circle.fill").font(.largeTitle)
                        }
                        Text("\(Int(controller.position))s / \(Int(controller.duration))s")
                        Button {
                            controller.setPaused(false)
                        } label: {
                            Image(systemName: "play.circle.fill").font(.largeTitle)
                        }
                    }
                    .foregroundStyle(.white)
                }
                .padding()
            }
        }
        .task { await start() }
        .onDisappear { controller.stop() }
    }

    private func start() async {
        do {
            // Server is authoritative for playability and the resume point.
            let info = try await client.playbackInfo(id: item.id)
            let meta = try await client.itemMeta(id: item.id)
            let mediaID = info.mediaSources?.first?.id ?? meta.mediaSourceID
            guard let url = URL(string: client.streamURL(itemID: item.id, mediaSourceID: mediaID)) else {
                controller.fail("Invalid stream URL")
                return
            }
            let session = JFSession(
                itemID: item.id,
                mediaSourceID: mediaID,
                playSessionID: info.playSessionID ?? meta.playSessionID
            )
            let startSeconds = Double(meta.resumeTicks) / 1e7
            controller.play(url: url, startSeconds: startSeconds, client: client, session: session)
        } catch {
            controller.fail("\(error)")
        }
    }
}
