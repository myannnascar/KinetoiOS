import SwiftUI

/// Detail entry point: loads the server's detail, seasons and episodes, then
/// hands a plain `DetailModel` to `DetailScreenView`.
///
/// The screen paints immediately from the item the caller already had (the rail
/// or grid item carries name, year, rating, genres, overview, artwork and
/// progress), and everything else is filled in underneath. Requests that do not
/// depend on each other run at the same time, so opening a title costs one round
/// trip instead of four.
struct DetailView: View {
    let item: JFItem
    let client: JFClient

    @State private var model: DetailModel
    @State private var playing: JFItem?
    /// Level three: one episode's own page. Wrapped in its own route type so it
    /// does not register a second `JFItem` destination on the same stack (the
    /// home screen already owns that type and SwiftUI resolves destinations by
    /// type, which made duplicate registrations unpredictable).
    @State private var episodeRoute: EpisodeRoute?

    @Environment(\.dismiss) private var dismiss

    /// `resumeHint` is the in-progress episode the caller already knows about
    /// (the home screen's 继续观看 list), so the primary action is correct on the
    /// first frame instead of after a request.
    init(item: JFItem, client: JFClient, resumeHint: JFItem? = nil) {
        self.item = item
        self.client = client
        var initial = DetailModel(item: item)
        initial.resume = resumeHint
        initial.loading = false
        _model = State(initialValue: initial)
    }

    var body: some View {
        DetailScreenView(
            model: model,
            imageURL: artwork,
            onBack: { dismiss() },
            onPlay: { episode in playNow(episode) },
            onSelectEpisode: { episode in episodeRoute = EpisodeRoute(item: episode) },
            onSeason: { seasonID in Task { await loadEpisodes(seasonID: seasonID) } },
            onRetry: { Task { await load() } }
        )
        #if os(iOS)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationDestination(item: $episodeRoute) { route in
            EpisodeDetailView(
                episode: route.item,
                series: model.item,
                siblings: model.episodes,
                client: client
            )
        }
        #if os(iOS)
        .background(
            PlayerPresenter(item: $playing, client: client) { playing = nil }
        )
        #else
        .fullScreenCover(item: $playing) { episode in
            PlayerView(item: episode, client: client)
        }
        #endif
        .task { await load() }
        #if os(iOS)
        .enableEdgeBackGesture()
        #endif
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

    /// One playback entry point, used by the hero button and by the episode
    /// page, so the stream is always prefetched before the player appears.
    private func playNow(_ episode: JFItem) {
        PlaybackPreflight.shared.prefetch(episode, client: client)
        playing = episode
    }

    private func load() async {
        model.error = nil

        guard item.isSeries else {
            // A movie needs nothing beyond its own detail record.
            model.item = (try? await client.itemDetail(id: item.id)) ?? item
            return
        }

        model.loading = true
        defer { model.loading = false }

        // Three independent requests in one wave: detail, season list and the
        // resume list. Previously they were awaited one after another, and the
        // episode list was a fourth.
        async let detailResult = client.itemDetail(id: item.id)
        async let seasonsResult = client.seasons(seriesID: item.id)
        async let resumeResult = client.resume(limit: 30)

        let full = (try? await detailResult) ?? item
        model.item = full

        let seasons = (try? await seasonsResult) ?? []
        model.seasons = seasons

        let resumable = (try? await resumeResult)?.items ?? []
        if model.resume == nil {
            model.resume = resumable.first { $0.seriesId == full.id || $0.id == full.id }
        }

        // Open the season that holds the resume point; otherwise the first one.
        let season = seasons.first { $0.id == model.resume?.seasonId }
            ?? seasons.first { $0.indexNumber == 1 }
            ?? seasons.first
        model.selectedSeasonID = season?.id

        if let season {
            model.episodes = (try? await client.episodes(seriesID: full.id, seasonID: season.id)) ?? []
            // The episode list carries per-episode progress, so the resume point
            // is available even when the resume list did not mention this series.
            if model.resume == nil {
                model.resume = model.episodes.first { ($0.userData?.playbackPositionTicks ?? 0) > 0 }
            }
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

// MARK: - Episode route

/// Distinct `Hashable` wrapper so the episode page gets its own navigation
/// destination type.
struct EpisodeRoute: Hashable {
    let item: JFItem

    var id: String { item.id }

    static func == (lhs: EpisodeRoute, rhs: EpisodeRoute) -> Bool { lhs.item.id == rhs.item.id }

    func hash(into hasher: inout Hasher) { hasher.combine(item.id) }
}

// MARK: - Episode page (data owner)

/// Data owner for `EpisodeDetailScreenView`. The row that opened this page
/// already carried the copy, so it paints on the first frame; `itemDetail` only
/// fills in what the slim episode field set leaves out (rating, premiere date,
/// a longer overview). Previous/next swap the episode in place — pushing one
/// screen per episode would fill the stack after a few taps.
struct EpisodeDetailView: View {
    let series: JFItem
    let siblings: [JFItem]
    let client: JFClient

    @State private var model: EpisodeDetailModel
    /// This page presents the player itself. The series page underneath is
    /// covered by this one, and a covered page's presenter is exactly what made
    /// Play look dead here; the visible page presents without any of that.
    @State private var playing: JFItem?
    @Environment(\.dismiss) private var dismiss

    init(episode: JFItem, series: JFItem, siblings: [JFItem], client: JFClient) {
        self.series = series
        self.siblings = siblings
        self.client = client
        _model = State(initialValue: EpisodeDetailModel(episode: episode, series: series, siblings: siblings))
    }

    var body: some View {
        EpisodeDetailScreenView(
            model: model,
            imageURL: artwork,
            onBack: { dismiss() },
            onPlay: { episode in present(episode) },
            onSelect: { next in
                model = EpisodeDetailModel(episode: next, series: series, siblings: siblings)
                Task { await enrich(next) }
            }
        )
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .enableEdgeBackGesture()
        .background(PlayerPresenter(item: $playing, client: client) { playing = nil })
        #endif
        .task { await enrich(model.episode) }
    }

    private func present(_ episode: JFItem) {
        PlaybackPreflight.shared.prefetch(episode, client: client)
        playing = episode
    }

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

    private func enrich(_ episode: JFItem) async {
        guard let full = try? await client.itemDetail(id: episode.id) else { return }
        // The person may have tapped next while this was in flight.
        guard model.episode.id == full.id else { return }
        var updated = model
        updated.episode = full
        model = updated
    }
}
