import SwiftUI

/// A real title page. Series open here first: seasons and episodes come from
/// Jellyfin (`/Shows/{id}/Seasons`, `/Shows/{id}/Episodes?seasonId=...`) and only
/// an explicit tap on an episode starts playback. Movies get the same page with
/// a direct Play action instead of a season picker.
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

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(item: JFItem, client: JFClient) {
        self.item = item
        self.client = client
        _detail = State(initialValue: item)
    }

    var body: some View {
        ZStack {
            K.background.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    VStack(alignment: .leading, spacing: 30) {
                        identity
                        playAction
                        if detail.isSeries {
                            seasonSection
                        } else {
                            movieExtras
                        }
                    }
                    .padding(.horizontal, K.pagePadding)
                    .padding(.top, -64)
                    .padding(.bottom, 56)
                }
            }

            if loading {
                ZStack {
                    K.background.opacity(0.8).ignoresSafeArea()
                    ProgressView("正在读取影片信息…")
                        .foregroundStyle(K.textMuted)
                }
            }
        }
        .overlay(alignment: .topLeading) { backButton }
        .sheet(item: $playing) { episode in
            PlayerView(item: episode, client: client)
        }
        .task { await load() }
        .onChange(of: selectedSeasonID) { _, newValue in
            guard let newValue else { return }
            Task { await loadEpisodes(seasonID: newValue) }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Backdrop(url: backdropURL, height: 440, topScrim: 0.55)
            VStack(alignment: .leading, spacing: 10) {
                Text(detail.isEpisode ? detail.seriesName ?? detail.name : detail.name)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(K.text)
                    .lineLimit(2)
                if let tagline = detail.taglines?.first, !tagline.isEmpty {
                    Text(tagline)
                        .font(.subheadline)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, K.pagePadding)
            .padding(.bottom, 26)
        }
    }

    private var backButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(minWidth: 44, minHeight: 44)
                .background(K.background.opacity(0.5), in: Circle())
                .overlay { Circle().stroke(K.hairline, lineWidth: 0.5) }
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .padding(.top, 10)
        .accessibilityLabel("返回")
    }

    // MARK: - Identity

    private var identity: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom, spacing: 16) {
                Artwork(url: posterURL)
                    .frame(width: 112, height: 168)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(K.hairline, lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.6), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 8) {
                    factRow
                    if let genres = detail.genres, !genres.isEmpty {
                        Text(genres.prefix(3).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(K.textMuted)
                            .lineLimit(2)
                    }
                    if let rating = detail.communityRating, rating > 0 {
                        HStack(spacing: 5) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(K.accent)
                            Text(String(format: "%.1f", rating))
                                .font(.subheadline.weight(.semibold))
                            if let official = detail.officialRating {
                                Text(official)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(K.surfaceRaised, in: Capsule())
                                    .foregroundStyle(K.textMuted)
                            }
                        }
                    }
                }
                .padding(.bottom, 4)
            }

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

            if let cast = detail.people, !cast.isEmpty {
                let names = cast.compactMap { $0.name }.prefix(5).joined(separator: "、")
                Text("主演：\(names)")
                    .font(.caption)
                    .foregroundStyle(K.textFaint)
            }

            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
        }
    }

    private var factRow: some View {
        HStack(spacing: 8) {
            if let year = detail.year { Text(year) }
            if let duration = detail.durationText { Text(duration) }
            if detail.isSeries, let count = detail.episodeCount {
                Text("\(count) 集")
            }
            if let season = detail.parentIndexNumber, let episode = detail.indexNumber {
                Text("S\(season) · E\(episode)")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(K.textMuted)
    }

    // MARK: - Action

    private var playAction: some View {
        Button {
            if let resumeEpisode { playing = resumeEpisode }
            else if detail.isSeries { if let first = episodes.first { playing = first } }
            else if detail.isEpisode || detail.isMovie { playing = detail }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "play.fill")
                    .font(.system(size: 15))
                Text(actionTitle)
                    .font(.headline)
            }
            .foregroundStyle(K.background)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(K.brandGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(detail.isSeries && episodes.isEmpty && resumeEpisode == nil)
        .opacity(detail.isSeries && episodes.isEmpty && resumeEpisode == nil ? 0.45 : 1)
    }

    private var actionTitle: String {
        if let resume = resumeEpisode {
            return "继续播放 \(Self.episodeCode(resume)) \(resume.name)"
        }
        if detail.isSeries { return "播放第一集" }
        return "播放"
    }

    // MARK: - Seasons / episodes

    private var seasonSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            blockTitle("选集", subtitle: seasons.isEmpty ? nil : "\(seasons.count) 季 · 来自服务器")

            if seasons.isEmpty {
                Text("服务器没有返回季信息。")
                    .font(.footnote)
                    .foregroundStyle(K.textFaint)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(seasons, id: \.id) { season in
                            Button { selectedSeasonID = season.id } label: {
                                Text(season.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(season.id == selectedSeasonID ? K.background : K.textMuted)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .background(
                                        Capsule().fill(season.id == selectedSeasonID ? K.accent : K.surface)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, -K.pagePadding)

                if episodes.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().tint(K.accent)
                        Spacer()
                    }
                    .padding(.vertical, 30)
                } else {
                    LazyVStack(spacing: 16) {
                        ForEach(episodes, id: \.id) { episode in
                            episodeRow(episode)
                        }
                    }
                }
            }
        }
    }

    private func episodeRow(_ episode: JFItem) -> some View {
        let progress = Self.progressFraction(episode)
        return Button { playing = episode } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottom) {
                    Artwork(url: stillURL(episode))
                        .frame(width: 116, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    if progress > 0 {
                        ProgressLine(fraction: progress, height: 3)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 6)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("\(Self.episodeCode(episode)) \(episode.name)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(K.text)
                        .lineLimit(2)
                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.caption)
                            .foregroundStyle(K.textMuted)
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        if let duration = episode.durationText {
                            Text(duration)
                        }
                        if episode.userData?.played == true {
                            Label("已看", systemImage: "checkmark.circle.fill")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(K.textFaint)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle")
                    .font(.title3)
                    .foregroundStyle(K.accent)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放 \(Self.episodeCode(episode)) \(episode.name)")
    }

    // MARK: - Movie extras

    private var movieExtras: some View {
        VStack(alignment: .leading, spacing: 16) {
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

    private func blockTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(K.text)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(K.textMuted)
            }
        }
    }

    // MARK: - URLs

    private var backdropURL: URL? {
        guard let tag = detail.backdropTag else { return nil }
        return URL(string: client.imageURL(itemID: detail.id, imageType: "Backdrop", tag: tag, width: 1200))
    }

    private var posterURL: URL? {
        guard let tag = detail.artworkTag else { return nil }
        return URL(string: client.imageURL(itemID: detail.id, imageType: "Primary", tag: tag, width: 400))
    }

    private func stillURL(_ episode: JFItem) -> URL? {
        guard let tag = episode.episodeStillTag else { return nil }
        return URL(string: client.imageURL(itemID: episode.id, imageType: "Primary", tag: tag, width: 360))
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
