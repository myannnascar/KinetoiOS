import Foundation

/// Pure rules for "where the person is" in a series. Both inputs come from the
/// server: the in-progress resume episode and the series' next-up episode
/// (`/Shows/NextUp?seriesId=…`). The season list opens on the season that
/// contains that focus episode instead of always starting at the first season.
enum DetailFocus {
    /// First in-progress episode that belongs to this series. Series-level
    /// entries are ignored because they carry no season id.
    static func resumeEpisode(in resumable: [JFItem], seriesID: String) -> JFItem? {
        resumable.first { $0.isEpisode && $0.seriesId == seriesID }
    }

    /// The episode whose season should open first. An in-progress episode wins;
    /// otherwise the next-up episode covers "finished the last one watched".
    static func focusEpisode(resume: JFItem?, upNext: JFItem?) -> JFItem? {
        resume ?? upNext
    }

    /// Season that holds the focus episode: by server season id, then by
    /// season number (`ParentIndexNumber` on episodes), then the first season
    /// (or whatever season the server listed first).
    static func seasonID(in seasons: [JFItem], for focus: JFItem?) -> String? {
        if let focus {
            if let seasonID = focus.seasonId,
               let match = seasons.first(where: { $0.id == seasonID }) {
                return match.id
            }
            if let number = focus.parentIndexNumber,
               let match = seasons.first(where: { $0.indexNumber == number }) {
                return match.id
            }
        }
        return seasons.first { $0.indexNumber == 1 }?.id ?? seasons.first?.id
    }
}
