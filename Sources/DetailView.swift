import SwiftUI

/// Title page shared by movies and series. Series never start playback here:
/// season/episode data comes from Jellyfin and only an explicit episode tap
/// opens the player. Layout is one continuous cinematic surface — artwork fills
/// the screen, text and controls float on the same scrim.
struct DetailView: View {
    let item: JFItem
    let client: JFClient

    @State private var detail: JFItem
    @State private var seasons: [JFItem] = []
    @State private var episodes: [JFItem] = []
    @State private var selectedSeasonID: String?
    @State private var resumeEpisode: JFItem?
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var overviewExpanded = false
    @State private var playing: JFItem?
    @State private var backdropSelection = 0

    @Environment(\.dismiss) private var dismiss

    init(item: JFItem, client: JFClient) {
        self.item = item
        self.client = client
        _detail = State(initialValue: item)
    }

    var body: some View {
        ZStack {
            CinematicBackdrop(
                urls: backdropURLs,
                selection: $backdropSelection,
                topScrim: 0.42,
                bottomScrim: 0.99
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 30) {
                    identity
                    if detail.isSeries {
                        seasonSection
                    } else {
                        movieExtras
                    }
                    if let cast = detail.people, !cast.isEmpty {
                        castSection(cast)
                    }
                    if let error = errorMessage {
                        errorBanner(error)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, K.pagePadding)
                .padding(.top, 108)
                .padding(.bottom, 64)
            }
            .frame(maxWidth: .infinity)

            if loading {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ProgressView().tint(K.accent)
                        Text("正在读取影片信息…")
                            .font(.footnote)
                            .foregroundStyle(K.textMuted)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassCapsule()
                    .padding(.bottom, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) { backButton }
        .overlay(alignment: .topTrailing) {
            BackdropDots(count: backdropURLs.count, selection: backdropSelection)
                .padding(.trailing, K.pagePadding)
                .padding(.top, 30)
        }
        .navigationBarBackButtonHidden(true)
        .sheet(item: $playing) { episode in
            PlayerView(item: episode, client: client)
        }
        .task { await load() }
        .onChange(of: selectedSeasonID) { _, newValue in
            guard let newValue else { return }
            Task { await loadEpisodes(seasonID: newValue) }
        }
    }

    // MARK: - Chrome

    private var backButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(minWidth: 44, minHeight: 44)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7) }
        }
        .buttonStyle(.plain)
        .padding(.leading, K.pagePadding - 6)
        .padding(.top, 14)
        .accessibilityLabel("返回")
    }

    // MARK: - Identity

    private var identity: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(detail.isSeries ? "剧集" : detail.isMovie ? "电影" : detail.type,
                  systemImage: detail.isSeries ? "tv" : "film")
                .font(.caption.weight(.semibold))
                .foregroundStyle(K.accent)

            Text(detail.isEpisode ? detail.seriesName ?? detail.name : detail.name)
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundStyle(K.text)
                .lineLimit(3)
                .shadow(color: .black.opacity(0.55), radius: 12, y: 4)

            if let tagline = detail.taglines?.first, !tagline.isEmpty {
                Text(tagline)
                    .font(.subheadline)
                    .foregroundStyle(K.textMuted)
                    .lineLimit(2)
            }

            metadataRow

            PrimaryAction(title: actionTitle, disabled: !canPlay) { play() }

            if let overview = detail.overview, !overview.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(overviewExpanded ? nil : 3)
                    Button { overviewExpanded.toggle() } label: {
                        Text(overviewExpanded ? "收起" : "展开剧情")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(K.accent)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var metadataRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let rating = detail.communityRating, rating > 0 {
                    metaPill(Text(Image(systemName: "star.fill")) + Text(" \(String(format: "%.1f", rating))"))
                }
                if let year = detail.year { metaPill(year) }
                if let duration = detail.durationText { metaPill(duration) }
                if let official = detail.officialRating { metaPill(official) }
                if let genres = detail.genres, !genres.isEmpty {
                    ForEach(genres.prefix(3), id: \.self) { genre in
                        metaPill(genre)
                    }
                }
                if detail.isSeries, let count = detail.episodeCount {
                    metaPill("\(count) 集")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func metaPill(_ label: Text) -> some View {
        label
            .font(.caption.weight(.semibold))
            .foregroundStyle(K.textMuted)
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .background(Capsule().fill(Color.white.opacity(0.10)))
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6) }
    }

    private func metaPill(_ title: String) -> some View {
        metaPill(Text(title))
    }

    private var canPlay: Bool {
        resumeEpisode != nil || !episodes.isEmpty || detail.isEpisode || detail.isMovie
    }

    private var actionTitle: String {
        if let resume = resumeEpisode {
            return "继续播放 \(Self.episodeCode(resume)) \(resume.name)"
        }
        return detail.isSeries ? "播放第一集" : "播放"
    }

    private func play() {
        if let resumeEpisode {
            playing = resumeEpisode
        } else if detail.isSeries {
            if let first = episodes.first { playing = first }
        } else if detail.isEpisode || detail.isMovie {
            playing = detail
        }
    }

    // MARK: - Seasons / episodes

    private var seasonSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("选集")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(K.text)
                    Text(seasons.isEmpty ? "读取季信息…" : "\(seasons.count) 季 · 来自服务器")
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                }
                Spacer()
                if seasons.count > 1 {
                    seasonMenu
                }
            }

            if seasons.isEmpty {
                Text("服务器没有返回季信息。")
                    .font(.footnote)
                    .foregroundStyle(K.textFaint)
                    .padding(.vertical, 20)
            } else if seasons.count > 1 {
                seasonChips
            }

            if episodes.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().tint(K.accent)
                    Spacer()
                }
                .padding(.vertical, 30)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(episodes) { episode in
                            episodeCard(episode)
                        }
                    }
                    .padding(.horizontal, K.pagePadding)
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var seasonMenu: some View {
        Menu {
            ForEach(seasons) { season in
                Button {
                    selectedSeasonID = season.id
                } label: {
                    Label(season.name, systemImage: season.id == selectedSeasonID ? "checkmark" : "")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedSeasonName)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(K.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .glassCapsule()
        }
    }

    private var seasonChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(seasons) { season in
                    Button { selectedSeasonID = season.id } label: {
                        Text(season.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(season.id == selectedSeasonID ? K.background : K.textMuted)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 38)
                            .background(
                                Capsule().fill(season.id == selectedSeasonID ? Color.white : Color.white.opacity(0.09))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, K.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var selectedSeasonName: String {
        seasons.first { $0.id == selectedSeasonID }?.name ?? "选择季"
    }

    private func episodeCard(_ episode: JFItem) -> some View {
        let progress = Self.progressFraction(episode)
        return Button { playing = episode } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: stillURL(episode))
                        .frame(width: 190, height: 110)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.78)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    if let code = episodeCodeCompact(episode) {
                        Text(code)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(K.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .padding(8)
                    }

                    if progress > 0 {
                        ProgressLine(fraction: progress, height: 3)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 7)
                    }
                }
                .frame(width: 190, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(K.text)
                        .lineLimit(1)
                    Text(episode.overview ?? episode.durationText ?? "")
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(2)
                        .frame(height: 32, alignment: .top)
                }
            }
            .frame(width: 190, alignment: .leading)
            .padding(10)
            .glassSurface(radius: K.radiusCard)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放 \(Self.episodeCode(episode)) \(episode.name)")
    }

    // MARK: - Movie extras / cast

    private var movieExtras: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "影片信息", subtitle: nil)
            if let studios = detail.studios?.compactMap({ $0.name }), !studios.isEmpty {
                InfoRow(title: "出品", value: studios.joined(separator: "、"))
            }
            if let original = detail.originalTitle, original != detail.name {
                InfoRow(title: "原名", value: original)
            }
            if let duration = detail.durationText {
                InfoRow(title: "片长", value: duration)
            }
        }
    }

    private func castSection(_ cast: [JFPerson]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "演职员", subtitle: nil)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(cast.prefix(12), id: \.name) { person in
                        VStack(spacing: 6) {
                            Circle()
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 56, height: 56)
                                .overlay {
                                    Text(String((person.name ?? "?").prefix(1)))
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(K.textMuted)
                                }
                            Text(person.name ?? "")
                                .font(.caption2)
                                .foregroundStyle(K.textMuted)
                                .lineLimit(1)
                        }
                        .frame(width: 64)
                    }
                }
                .padding(.horizontal, K.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func errorBanner(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.orange)
            .textSelection(.enabled)
            .padding(12)
            .glassSurface(radius: K.radiusSmall)
    }

    // MARK: - Artwork URLs

    private var backdropURLs: [URL] {
        var result: [URL] = []
        var seen = Set<String>()

        func append(_ itemID: String, _ type: String, _ tag: String?) {
            guard let tag else { return }
            let string = client.imageURL(itemID: itemID, imageType: type, tag: tag, width: 1600)
            guard seen.insert(string).inserted, let url = URL(string: string) else { return }
            result.append(url)
        }

        append(detail.id, "Backdrop", detail.backdropTag)
        append(detail.id, "Primary", detail.artworkTag)
        append(detail.id, "Primary", detail.seriesPrimaryImageTag)
        for episode in episodes.prefix(5) {
            append(episode.id, "Primary", episode.episodeStillTag)
        }
        return result
    }

    private func stillURL(_ episode: JFItem) -> URL? {
        let tag = episode.episodeStillTag ?? detail.artworkTag
        guard let tag else { return nil }
        return URL(string: client.imageURL(itemID: episode.id, imageType: "Primary", tag: tag, width: 420))
    }

    // MARK: - Data

    private func load() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let full = try await client.itemDetail(id: item.id)
            detail = full
            guard full.isSeries else { return }

            let serverSeasons = try await client.seasons(seriesID: full.id)
            seasons = serverSeasons
            let initial = serverSeasons.first { $0.indexNumber == 1 } ?? serverSeasons.first
            selectedSeasonID = initial?.id
            if let initial { await loadEpisodes(seasonID: initial.id) }

            let resumable = (try? await client.resume(limit: 80))?.items ?? []
            resumeEpisode = resumable.first {
                $0.seriesName?.caseInsensitiveCompare(full.name) == .orderedSame
                    || $0.id == full.id
            }
        } catch {
            errorMessage = "读取详情失败：\(error)"
        }
    }

    private func loadEpisodes(seasonID: String) async {
        do {
            episodes = try await client.episodes(seriesID: detail.id, seasonID: seasonID)
        } catch {
            errorMessage = "读取剧集失败：\(error)"
        }
    }

    private static func episodeCode(_ item: JFItem) -> String {
        guard let episode = item.indexNumber else { return "" }
        if let season = item.parentIndexNumber { return "S\(season) E\(episode)" }
        return "E\(episode)"
    }

    private func episodeCodeCompact(_ item: JFItem) -> String? {
        guard let episode = item.indexNumber else { return nil }
        if let season = item.parentIndexNumber { return "E\(episode) · 第\(season)季" }
        return "E\(episode)"
    }

    private static func progressFraction(_ item: JFItem) -> Double {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return 0 }
        return min(1, Double(position) / Double(total))
    }
}

private struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .font(.caption)
                .foregroundStyle(K.textFaint)
                .frame(width: 46, alignment: .leading)
            Text(value)
                .font(.footnote)
                .foregroundStyle(K.textMuted)
            Spacer(minLength: 0)
        }
    }
}
