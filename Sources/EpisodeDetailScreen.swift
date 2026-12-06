import SwiftUI

// MARK: - Model

/// One episode's own page: still, copy from the server, and the two neighbours
/// in the season. Level three of home → series → season → episode: selecting an
/// episode no longer starts a stream, it opens this page first.
struct EpisodeDetailModel {
    var episode: JFItem
    /// The series this episode belongs to; used for the backdrop fallback and
    /// the "剧名 · S1 E4" eyebrow.
    var series: JFItem?
    /// Episodes in server order (the season currently open on the detail page).
    /// They only drive previous/next.
    var siblings: [JFItem] = []
    var error: String?

    private var index: Int? {
        siblings.firstIndex { $0.id == episode.id }
    }

    var previousEpisode: JFItem? {
        guard let index, index > 0 else { return nil }
        return siblings[index - 1]
    }

    var nextEpisode: JFItem? {
        guard let index, index + 1 < siblings.count else { return nil }
        return siblings[index + 1]
    }
}

// MARK: - Screen

private struct EpisodeInfoLine: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

struct EpisodeDetailScreenView: View {
    let model: EpisodeDetailModel
    let imageURL: (JFItem, ArtworkKind, Int) -> URL?
    var onBack: () -> Void = {}
    var onPlay: (JFItem) -> Void = { _ in }
    /// Previous/next stay on this page (no stack churn): the owner swaps `model`.
    var onSelect: (JFItem) -> Void = { _ in }

    @State private var overviewExpanded = false
    /// Re-reads the window's safe-area insets once the view is on screen.
    @State private var appeared = false

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let top = Screen.topInset
            let bottom = Screen.bottomInset
            let heroHeight = min(max(height * 0.42, 300), 440)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    heroBlock(width: width, height: heroHeight)

                    VStack(alignment: .leading, spacing: 24) {
                        actions
                        overviewSection
                        infoSection
                        neighbourRow
                        if let error = model.error {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                        }
                    }
                    // Padding first, then a hard width: the other order makes the
                    // padded block `width + 2 × padding` wide, which is exactly
                    // how earlier screens ended up cropped on both edges (M4-6).
                    .padding(.horizontal, K.pagePadding)
                    .frame(width: width, alignment: .leading)
                    .padding(.top, 20)
                    .padding(.bottom, 36 + bottom)
                    .background(K.background)
                }
                .frame(width: width, alignment: .leading)
            }
            .frame(width: width, height: height)
            .background(K.background)
            .overlay(alignment: .topLeading) { backButton.padding(.top, top) }
        }
        .ignoresSafeArea()
        .onAppear { appeared = true }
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
                    .init(color: K.background.opacity(0.55), location: 0),
                    .init(color: K.background.opacity(0.06), location: 0.26),
                    .init(color: K.background.opacity(0.52), location: 0.70),
                    .init(color: K.background.opacity(0.94), location: 0.92),
                    .init(color: K.background, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            identity(width: width, height: height)

            if progress > 0 {
                ProgressLine(fraction: progress, height: 3)
                    .padding(.horizontal, K.pagePadding)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }

    private func identity(width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)

            Text(eyebrow)
                .font(.caption.weight(.semibold))
                .foregroundStyle(K.accent)
                .kerning(0.4)
                .lineLimit(1)

            Text(model.episode.name)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(K.text)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 3)

            let pills = heroPills
            if !pills.isEmpty {
                HStack(spacing: 6) {
                    ForEach(pills, id: \.self) { pill in
                        Text(pill)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(K.text.opacity(0.9))
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5) }
                    }
                }
            }

            if let watched = MediaFormat.timeBadge(model.episode) {
                Text("已看 \(watched)")
                    .font(.caption)
                    .foregroundStyle(K.textMuted)
            }
        }
        .padding(.horizontal, K.pagePadding)
        .padding(.bottom, 20)
        .frame(width: width, height: height, alignment: .bottomLeading)
    }

    // MARK: Actions

    private var actions: some View {
        PrimaryAction(title: primaryTitle) { onPlay(model.episode) }
    }

    // MARK: Overview

    @ViewBuilder
    private var overviewSection: some View {
        if let overview = model.episode.overview, !overview.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("简介")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(K.text)

                Text(overview)
                    .font(.footnote)
                    .foregroundStyle(K.textMuted)
                    .lineLimit(overviewExpanded ? nil : 5)
                    .fixedSize(horizontal: false, vertical: true)

                if overview.count > 110 {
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
    }

    // MARK: Info

    @ViewBuilder
    private var infoSection: some View {
        let rows = infoRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("本集信息")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(K.text)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in
                        InfoRow(title: row.title, value: row.value)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(radius: K.radiusCard)
            }
        }
    }

    // MARK: Neighbours

    private var neighbourRow: some View {
        HStack(spacing: 10) {
            neighbourButton(model.previousEpisode, forward: false)
            neighbourButton(model.nextEpisode, forward: true)
        }
        .frame(maxWidth: .infinity)
    }

    private func neighbourButton(_ target: JFItem?, forward: Bool) -> some View {
        Button {
            if let target { onSelect(target) }
        } label: {
            HStack(spacing: 6) {
                if !forward {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(K.textMuted)
                }

                VStack(alignment: forward ? .leading : .trailing, spacing: 1) {
                    Text(forward ? "下一集" : "上一集")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(K.text)
                    Text(target.flatMap { MediaFormat.episodeCode($0) } ?? "—")
                        .font(.caption2)
                        .foregroundStyle(K.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: forward ? .leading : .trailing)

                if forward {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(K.textMuted)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .glassCapsule()
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .opacity(target == nil ? 0.4 : 1)
    }

    // MARK: Chrome

    private var backButton: some View {
        Button(action: onBack) {
            Image(systemName: "chevron.left")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6) }
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .padding(.top, 4)
        .accessibilityLabel("返回")
    }

    // MARK: Copy

    private var primaryTitle: String {
        if MediaFormat.progress(model.episode) > 0 { return "继续播放" }
        return "播放"
    }

    private var eyebrow: String {
        var parts: [String] = []
        if let name = model.series?.name ?? model.episode.seriesName, !name.isEmpty { parts.append(name) }
        if let code = MediaFormat.episodeCode(model.episode) { parts.append(code) }
        return parts.joined(separator: " · ")
    }

    private var heroPills: [String] {
        var parts: [String] = []
        if let rating = MediaFormat.rating(model.episode.communityRating) { parts.append("★ \(rating)") }
        if let premiere = premiereText { parts.append(premiere) }
        if let runtime = MediaFormat.runtime(model.episode.runTimeTicks) { parts.append(runtime) }
        return parts
    }

    /// `PremiereDate` is an ISO-8601 string from the server; the page shows the
    /// date only, so nothing here re-formats or guesses a time zone.
    private var premiereText: String? {
        guard let raw = model.episode.premiereDate, raw.count >= 10 else { return nil }
        let date = String(raw.prefix(10))
        return date.replacingOccurrences(of: "-", with: ".")
    }

    private var infoRows: [EpisodeInfoLine] {
        var rows: [EpisodeInfoLine] = []
        if let season = model.episode.parentIndexNumber, season > 0 {
            rows.append(EpisodeInfoLine(title: "季", value: "第 \(season) 季"))
        }
        if let episode = model.episode.indexNumber {
            rows.append(EpisodeInfoLine(title: "集", value: "第 \(episode) 集"))
        }
        if let runtime = MediaFormat.runtime(model.episode.runTimeTicks) {
            rows.append(EpisodeInfoLine(title: "片长", value: runtime))
        }
        if let premiere = premiereText {
            rows.append(EpisodeInfoLine(title: "首播", value: premiere))
        }
        if let rating = MediaFormat.rating(model.episode.communityRating) {
            rows.append(EpisodeInfoLine(title: "评分", value: "★ \(rating)"))
        }
        return rows
    }

    private var progress: Double {
        MediaFormat.progress(model.episode)
    }

    // MARK: Artwork

    private var backdropURL: URL? {
        if let url = imageURL(model.episode, .primary, 1400) { return url }
        guard let series = model.series else { return nil }
        if series.backdropTag != nil { return imageURL(series, .backdrop, 1400) }
        return nil
    }

    private var backdropPreviewURL: URL? {
        if let url = imageURL(model.episode, .primary, 480) { return url }
        guard let series = model.series, series.backdropTag != nil else { return nil }
        return imageURL(series, .backdrop, 480)
    }
}
