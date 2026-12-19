import Foundation

/// Card, row and badge formatting (pure functions over server fields).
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

    /// "20:39 / 24:29" — the badge on an in-progress card.
    static func timeBadge(_ item: JFItem) -> String? {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return nil }
        return "\(clock(Double(position) / 1e7)) / \(clock(Double(total) / 1e7))"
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

    /// Short pills under a hero title: rating, year, official rating, genre.
    static func heroPills(_ item: JFItem) -> [String] {
        var parts: [String] = []
        if let rating = rating(item.communityRating) { parts.append("★ \(rating)") }
        if let year = item.year { parts.append(year) }
        if let official = item.officialRating, !official.isEmpty { parts.append(official) }
        if let genre = item.genres?.first, !genre.isEmpty { parts.append(genre) }
        if parts.isEmpty, let runtime = runtime(item.runTimeTicks) { parts.append(runtime) }
        return parts
    }

    static func progress(_ item: JFItem) -> Double {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return 0 }
        return min(1, Double(position) / Double(total))
    }
}
