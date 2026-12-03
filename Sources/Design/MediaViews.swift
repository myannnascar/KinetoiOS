import SwiftUI

/// Which server image a card should ask for.
enum ArtworkKind {
    case primary
    case backdrop
}

enum CardShape {
    case portrait
    case landscape

    var size: CGSize {
        switch self {
        case .portrait: return CGSize(width: 132, height: 198)
        case .landscape: return CGSize(width: 248, height: 139)
        }
    }
}

enum MediaFormat {
    static func rating(_ value: Double?) -> String? {
        guard let value, value > 0 else { return nil }
        return String(format: "%.1f", value)
    }

    static func runtime(_ ticks: Int64?) -> String? {
        guard let ticks, ticks > 0 else { return nil }
        let minutes = Int(Double(ticks) / 1e7 / 60)
        if minutes >= 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分" }
        return "\(minutes) 分钟"
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    /// "S1 E4" — the server's own season/episode indexes, never renumbered.
    static func episodeCode(_ item: JFItem) -> String? {
        guard let episode = item.indexNumber else { return nil }
        if let season = item.parentIndexNumber { return "S\(season) E\(episode)" }
        return "E\(episode)"
    }

    /// "2024 · 8.5 · 剧情 · 2 小时 12 分" from server fields only.
    static func metaLine(_ item: JFItem, includeType: Bool = false) -> String {
        var parts: [String] = []
        if includeType {
            if item.isSeries { parts.append("剧集") } else if item.isMovie { parts.append("电影") }
            else if item.isEpisode { parts.append("单集") }
        }
        if let year = item.year { parts.append(year) }
        if let rating = rating(item.communityRating) { parts.append("★ \(rating)") }
        if let genre = item.genres?.first, !genre.isEmpty { parts.append(genre) }
        if item.isSeries, let count = item.episodeCount, count > 0 { parts.append("\(count) 集") }
        if let runtime = runtime(item.runTimeTicks) { parts.append(runtime) }
        return parts.joined(separator: " · ")
    }

    static func progress(_ item: JFItem) -> Double {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return 0 }
        return min(1, Double(position) / Double(total))
    }
}

// MARK: - Cards

/// Poster / still card used by every rail on the home screen.
struct MediaCard: View {
    let item: JFItem
    let shape: CardShape
    let url: URL?
    let onTap: () -> Void

    private var size: CGSize { shape.size }
    private var progress: Double { MediaFormat.progress(item) }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: url)
                        .frame(width: size.width, height: size.height)

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.62)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    if progress > 0 {
                        ProgressLine(fraction: progress, height: 3)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.shortTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(K.text)
                        .lineLimit(1)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(1)
                }
                .frame(width: size.width, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.displayTitle)
    }

    private var caption: String {
        if let line = item.subtitleLine { return line }
        if let year = item.year, let rating = MediaFormat.rating(item.communityRating) {
            return "\(year) · ★ \(rating)"
        }
        return item.year ?? item.type
    }
}

// MARK: - Rails

/// Horizontal rail. The scroll view is hard-locked to the screen width so a row
/// of cards can never widen the page (that is what pushed the UI off-screen).
struct MediaRail: View {
    let title: String
    var subtitle: String?
    let items: [JFItem]
    let shape: CardShape
    let width: CGFloat
    let imageURL: (JFItem, ArtworkKind, Int) -> URL?
    var onShowAll: (() -> Void)?
    let onTap: (JFItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: title, subtitle: subtitle, actionTitle: onShowAll == nil ? nil : "全部", action: onShowAll)
                .padding(.horizontal, K.pagePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: K.railSpacing) {
                    ForEach(items) { item in
                        MediaCard(
                            item: item,
                            shape: shape,
                            url: imageURL(item, artworkKind, imageWidth),
                            onTap: { onTap(item) }
                        )
                    }
                }
                .padding(.horizontal, K.pagePadding)
                .padding(.vertical, 2)
            }
            .frame(width: width)
        }
    }

    private var artworkKind: ArtworkKind {
        shape == .portrait ? .primary : .backdrop
    }

    private var imageWidth: Int {
        shape == .portrait ? 420 : 640
    }
}

// MARK: - Episode row

/// One episode in the season list: still, code, title, progress.
struct EpisodeRow: View {
    let item: JFItem
    let url: URL?
    let onTap: () -> Void

    private var progress: Double { MediaFormat.progress(item) }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 12) {
                ZStack(alignment: .bottom) {
                    Artwork(url: url)
                        .frame(width: 108, height: 61)

                    if progress > 0 {
                        ProgressLine(fraction: progress, height: 2)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 3)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 3) {
                    if let code = MediaFormat.episodeCode(item) {
                        Text(code)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(K.accent)
                    }
                    Text(item.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(K.text)
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "play.circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(K.textMuted)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放 \(item.name)")
    }

    private var detail: String {
        if let runtime = MediaFormat.runtime(item.runTimeTicks) { return runtime }
        return item.overview?.isEmpty == false ? (item.overview ?? "") : "—"
    }
}

// MARK: - Info row

struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .font(.caption)
                .foregroundStyle(K.textFaint)
                .frame(width: 48, alignment: .leading)
            Text(value)
                .font(.footnote)
                .foregroundStyle(K.textMuted)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - State cards

struct MessageCard: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(K.textFaint)
            Text(title)
                .font(.headline)
                .foregroundStyle(K.text)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.footnote)
                .foregroundStyle(K.textMuted)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(K.background)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .glassSurface(radius: K.radiusPanel)
    }
}
