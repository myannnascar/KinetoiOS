import SwiftUI

/// Detail entry point: loads the server's detail, seasons and episodes, then
/// hands a plain `DetailModel` to `DetailScreenView`.
struct DetailView: View {
    let item: JFItem
    let client: JFClient

    @State private var model: DetailModel
    @State private var playing: JFItem?

    @Environment(\.dismiss) private var dismiss

    init(item: JFItem, client: JFClient) {
        self.item = item
        self.client = client
        _model = State(initialValue: DetailModel(item: item))
    }

    var body: some View {
        DetailScreenView(
            model: model,
            imageURL: artwork,
            onBack: { dismiss() },
            onPlay: { episode in
                // Start the two metadata requests now: by the time the player has
                // presented, they are usually already answered.
                PlaybackPreflight.shared.prefetch(episode, client: client)
                playing = episode
            },
            onSeason: { seasonID in Task { await loadEpisodes(seasonID: seasonID) } },
            onRetry: { Task { await load() } }
        )
        #if os(iOS)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .sheet(item: $playing) { episode in
            PlayerView(item: episode, client: client)
        }
        .task { await load() }
    }

    // MARK: - Artwork

    private func artwork(_ item: JFItem, _ kind: ArtworkKind, _ width: Int) -> URL? {
        switch kind {
        case .primary:
            guard let tag = item.artworkTag else { return nil }
            return URL(string: client.imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: width))
        case .backdrop:
            if let tag = item.backdropTag {
                return URL(string: client.imageURL(itemID: item.id, imageType: "Backdrop", tag: tag, width: width))
            }
            guard let tag = item.artworkTag else { return nil }
            return URL(string: client.imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: width))
        }
    }

    // MARK: - Data

    private func load() async {
        model.loading = true
        model.error = nil
        defer { model.loading = false }

        do {
            let full = try await client.itemDetail(id: item.id)
            model.item = full
            guard full.isSeries else { return }

            let serverSeasons = (try? await client.seasons(seriesID: full.id)) ?? []
            model.seasons = serverSeasons

            let initial = serverSeasons.first { $0.indexNumber == 1 } ?? serverSeasons.first
            model.selectedSeasonID = initial?.id
            if let initial {
                model.episodes = (try? await client.episodes(seriesID: full.id, seasonID: initial.id)) ?? []
            }

            let resumable = (try? await client.resume(limit: 80))?.items ?? []
            model.resume = resumable.first {
                $0.seriesName?.caseInsensitiveCompare(full.name) == .orderedSame || $0.id == full.id
            }
        } catch {
            model.error = "读取详情失败：\(error)"
        }
    }

    private func loadEpisodes(seasonID: String) async {
        model.selectedSeasonID = seasonID
        model.episodes = []
        do {
            model.episodes = try await client.episodes(seriesID: model.item.id, seasonID: seasonID)
        } catch {
            model.error = "读取剧集失败：\(error)"
        }
    }
}
