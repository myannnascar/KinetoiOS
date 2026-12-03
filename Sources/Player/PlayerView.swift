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
            MPVVideoView(player: controller.player)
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

                if let message = controller.errorMessage {
                    Text(message).foregroundStyle(.red)
                } else {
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
                    .padding()
                }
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
                controller.errorMessage = "Invalid stream URL"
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
            controller.errorMessage = "\(error)"
        }
    }
}
