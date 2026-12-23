import SwiftUI

// MARK: - Model

struct DetailModel {
    var item: JFItem
    var seasons: [JFItem] = []
    var selectedSeasonID: String?
    var episodes: [JFItem] = []
    var resume: JFItem?
    /// The series' next-up episode when there is no in-progress episode (e.g.
    /// the episode just watched was finished). It anchors both the default
    /// season and the primary action.
    var upNext: JFItem?
    var loading = true
    var error: String?

    var isSeries: Bool { item.isSeries }

    /// What the primary action plays: the server's resume point, else the
    /// next-up episode, else the first episode of the selected season, else
    /// the title itself.
    var playTarget: JFItem? {
        if let resume { return resume }
        if let upNext { return upNext }
        if let first = episodes.first { return first }
        return item.isMovie || item.isEpisode ? item : nil
    }
}

// MARK: - Screen

/// Detail page shared by movies and series. Series never start playback here:
/// seasons and episodes come from Jellyfin and only an episode tap plays.
struct DetailScreenView: View {
    let model: DetailModel
    let imageURL: (JFItem, ArtworkKind, Int) -> URL?
    /// Portraits for the cast section (52pt circles request 160px, 3x).
    var personImageURL: (JFPerson, Int) -> URL? = { _, _ in nil }
    var onBack: () -> Void = {}
    var onPlay: (JFItem) -> Void = { _ in }
    /// Tapping an episode row opens that episode's own page (overview, still,
    /// rating, previous/next). Playback only starts from *that* page, so picking
    /// an episode never starts a stream by accident.
    var onSelectEpisode: (JFItem) -> Void = { _ in }
    var onSeason: (String) -> Void = { _ in }
    var onRetry: () -> Void = {}

    @State private var overviewExpanded = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let top = Screen.topInset
            let bottom = Screen.bottomInset
            let heroHeight = min(max(h * 0.52, 380), 540)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    heroBlock(width: w, height: heroHeight)

                    VStack(alignment: .leading, spacing: 26) {
                        if model.isSeries {
                            seriesSection
                        } else {
                            movieSection
                        }
                        castSection
                        if let error = model.error {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                                .padding(.horizontal, K.pagePadding)
                        }
                    }
                    .frame(width: w, alignment: .leading)
                    .padding(.top, 24)
                    .padding(.bottom, 32 + bottom)
                }
                .frame(width: w, alignment: .leading)
            }
            .frame(width: w, height: h)
            .background(PageBackdrop())
            .overlay(alignment: .topLeading) {
                backButton.padding(.top, top)
            }
            .overlay(alignment: .bottom) { loadingPill }
        }
        .ignoresSafeArea()
    }

    // MARK: Hero

    private func heroBlock(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                K.backgroundSoft
                Artwork(url: backdropURL, contentMode: .fill, preview: backdropPreviewURL)
                    .frame(width: width, height: height)
                    .clipped()
            }
            .frame(width: width, height: height)

            LinearGradient(
                stops: [
                    .init(color: K.background.opacity(0.5), location: 0),
                    .init(color: K.background.opacity(0.08), location: 0.28),
                    .init(color: K.background.opacity(0.46), location: 0.66),
                    .init(color: K.background.opacity(0.94), location: 0.9),
                    .init(color: K.background, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            identity(width: width, height: height)
        }
        .frame(width: width, height: height)
        .clipped()
    }

    // MARK: Identity

    private func identity(width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)

            Text(typeLine)
                .font(.caption.weight(.semibold))
                .foregroundStyle(K.accent)
                .kerning(0.4)

            Text(title)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(K.text)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 3)

            if let tagline = model.item.taglines?.first, !tagline.isEmpty {
                Text(tagline)
                    .font(.subheadline)
                    .foregroundStyle(K.textMuted)
                    .lineLimit(2)
            }

            if let overview = model.item.overview, !overview.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(overviewExpanded ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)

                    if overview.count > 90 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { overviewExpanded.toggle() }
                        } label: {
                            Text(overviewExpanded ? "收起" : "展开")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(K.accent)
                                .frame(minHeight: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 10) {
                if let target = model.playTarget {
                    PrimaryAction(
                        title: primaryTitle,
                        disabled: model.loading && model.episodes.isEmpty && model.resume == nil && model.upNext == nil
                    ) {
                        onPlay(target)
                    }
                } else {
                    PrimaryAction(
                        title: model.loading ? "正在读取…" : "暂无可播放内容",
                        systemImage: nil,
                        disabled: true
                    ) {}
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, K.pagePadding)
        .frame(width: width, height: height, alignment: .bottomLeading)
    }

    private var title: String {
        model.item.isEpisode ? (model.item.seriesName ?? model.item.name) : model.item.name
    }

    private var typeLine: String {
        var parts: [String] = []
        if model.item.isSeries { parts.append("剧集") }
        else if model.item.isMovie { parts.append("电影") }
        else if model.item.isEpisode { parts.append("单集") }
        else if !model.item.type.isEmpty { parts.append(model.item.type) }
        if let year = model.item.year { parts.append(year) }
        if let rating = MediaFormat.rating(model.item.communityRating) { parts.append("★ \(rating)") }
        if let genre = model.item.genres?.first { parts.append(genre) }
        if model.isSeries, let count = model.item.episodeCount, count > 0 { parts.append("\(count) 集") }
        if let runtime = MediaFormat.runtime(model.item.runTimeTicks) { parts.append(runtime) }
        return parts.joined(separator: " · ")
    }

    private var primaryTitle: String {
        if let resume = model.resume {
            if let code = MediaFormat.episodeCode(resume) { return "继续 \(code)" }
            return "继续播放"
        }
        if let next = model.upNext {
            if let code = MediaFormat.episodeCode(next) {
                // NextUp can hand back an in-progress episode too.
                let resumable = (next.userData?.playbackPositionTicks ?? 0) > 0
                return resumable ? "继续 \(code)" : "播放 \(code)"
            }
            return "播放下一集"
        }
        if model.isSeries { return "播放第一集" }
        return "播放"
    }

    // MARK: Seasons

    private var seriesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("选集")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(K.text)

                if model.seasons.count > 1 {
                    Text("\(model.seasons.count) 季")
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                }

                Spacer(minLength: 0)

                if model.seasons.count > 1 {
                    seasonMenu
                }
            }

            if model.episodes.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().tint(K.textMuted)
                    Text(model.seasons.isEmpty ? "正在读取季信息…" : "正在读取剧集…")
                        .font(.footnote)
                        .foregroundStyle(K.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.episodes.enumerated()), id: \.element.id) { index, episode in
                        EpisodeRow(
                            item: episode,
                            url: stillURL(episode),
                            onTap: { onSelectEpisode(episode) }
                        )
                        if index < model.episodes.count - 1 {
                            Rectangle()
                                .fill(K.hairline)
                                .frame(height: 0.5)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, K.pagePadding)
    }

    private var seasonMenu: some View {
        Menu {
            ForEach(model.seasons) { season in
                Button {
                    onSeason(season.id)
                } label: {
                    if season.id == model.selectedSeasonID {
                        Label(season.name, systemImage: "checkmark")
                    } else {
                        Text(season.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedSeasonName)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(K.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .glassCapsule()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择季")
    }

    private var selectedSeasonName: String {
        model.seasons.first { $0.id == model.selectedSeasonID }?.name ?? "选择季"
    }

    // MARK: Movie

    @ViewBuilder
    private var movieSection: some View {
        let studios = model.item.studios?.compactMap(\.name).filter { !$0.isEmpty } ?? []
        let original = model.item.originalTitle
        let hasOriginal = original != nil && original != model.item.name
        let runtime = MediaFormat.runtime(model.item.runTimeTicks)

        if !studios.isEmpty || (hasOriginal && original != nil) || runtime != nil || model.item.officialRating != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("影片信息")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(K.text)

                VStack(alignment: .leading, spacing: 8) {
                    if !studios.isEmpty {
                        InfoRow(title: "出品", value: studios.joined(separator: "、"))
                    }
                    if let original, hasOriginal {
                        InfoRow(title: "原名", value: original)
                    }
                    if let runtime {
                        InfoRow(title: "片长", value: runtime)
                    }
                    if let rating = model.item.officialRating {
                        InfoRow(title: "分级", value: rating)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(radius: K.radiusCard)
            }
            .padding(.horizontal, K.pagePadding)
        }
    }

    // MARK: Cast

    @ViewBuilder
    private var castSection: some View {
        if let cast = model.item.people, !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("演职员")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(K.text)

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                    alignment: .leading,
                    spacing: 14
                ) {
                    ForEach(Array(cast.prefix(12).enumerated()), id: \.offset) { _, person in
                        VStack(spacing: 6) {
                            PersonAvatar(name: person.name, url: personImageURL(person, 160))
                            Text(person.name ?? "")
                                .font(.caption2)
                                .foregroundStyle(K.textMuted)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, K.pagePadding)
        }
    }

    // MARK: Chrome

    private var backButton: some View {
        Button(action: onBack) {
            Image(systemName: "chevron.left")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(width: 44, height: 44)
                .glassEffect(.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .padding(.top, 4)
        .accessibilityLabel("返回")
    }

    @ViewBuilder
    private var loadingPill: some View {
        if model.loading {
            HStack(spacing: 8) {
                ProgressView().tint(K.textMuted)
                Text("正在同步服务器…")
                    .font(.caption)
                    .foregroundStyle(K.textMuted)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .glassCapsule()
            .padding(.bottom, Screen.bottomInset + 12)
            .allowsHitTesting(false)
        }
    }

    // MARK: Artwork

    private var backdropURL: URL? {
        let item = model.item
        if item.backdropTag != nil { return imageURL(item, .backdrop, 1400) }
        if item.artworkTag != nil { return imageURL(item, .primary, 900) }
        return nil
    }

    /// Rail-sized copy of the same backdrop: it is in the image cache already, so
    /// the hero paints instead of holding a placeholder while the sharp one loads.
    private var backdropPreviewURL: URL? {
        guard model.item.backdropTag != nil else { return nil }
        return imageURL(model.item, .backdrop, 720)
    }

    private func stillURL(_ episode: JFItem) -> URL? {
        if episode.artworkTag != nil { return imageURL(episode, .primary, 320) }
        if model.item.artworkTag != nil { return imageURL(model.item, .primary, 320) }
        return nil
    }
}

/// Cast portrait: the server image when it loads, the person's initial while
/// loading, when the server has no portrait, or when loading fails. Uses the
/// shared `ImageStore`, so repeated people decode once.
struct PersonAvatar: View {
    let name: String?
    let url: URL?
    var size: CGFloat = 52

    @State private var image: PlatformImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let image {
                Image(platform: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
            } else {
                Text(String((name ?? "?").prefix(1)))
                    .font(.headline)
                    .foregroundStyle(K.textMuted)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        }
        .onAppear {
            if image == nil { image = ImageStore.shared.cached(url) }
        }
        .task(id: url) {
            if image == nil { image = ImageStore.shared.cached(url) }
            guard image == nil, let url else { return }
            image = await ImageStore.shared.load(url)
        }
        .accessibilityHidden(true)
    }
}
