import Foundation
import Testing

// This bundle compiles Sources/DetailFocus.swift and Sources/Jellyfin/JFModels.swift
// directly (no app host), so the models are visible without importing a module.

/// Pure rules for choosing the default season of a series detail page.
@Suite("DetailFocus")
struct DetailFocusTests {

    private func item(_ fields: [String: Any]) -> JFItem {
        let data = try! JSONSerialization.data(withJSONObject: fields)
        return try! JSONDecoder().decode(JFItem.self, from: data)
    }

    private func season(_ id: String, _ number: Int) -> JFItem {
        item(["Id": id, "Name": "Season \(number)", "Type": "Season", "IndexNumber": number])
    }

    private func episode(
        _ id: String,
        series: String? = nil,
        season: String? = nil,
        parent: Int? = nil,
        ticks: Int64? = nil
    ) -> JFItem {
        var fields: [String: Any] = ["Id": id, "Name": id, "Type": "Episode"]
        if let series { fields["SeriesId"] = series }
        if let season { fields["SeasonId"] = season }
        if let parent { fields["ParentIndexNumber"] = parent }
        if let ticks { fields["UserData"] = ["PlaybackPositionTicks": ticks] }
        return item(fields)
    }

    @Test("resumeEpisode keeps the first episode of this series only")
    func resumeEpisodeFiltersBySeries() {
        let series = item(["Id": "series-1", "Name": "Show", "Type": "Series", "SeriesId": "series-1"])
        let other = episode("ep-other", series: "series-2", season: "season-2")
        let target = episode("ep-2", series: "series-1", season: "season-2")
        let found = DetailFocus.resumeEpisode(in: [series, other, target], seriesID: "series-1")
        #expect(found?.id == "ep-2")
        #expect(DetailFocus.resumeEpisode(in: [series, other], seriesID: "series-1") == nil)
    }

    @Test("focusEpisode prefers the in-progress episode and falls back to next up")
    func focusPrefersResume() {
        let resume = episode("ep-a", season: "season-2")
        let next = episode("ep-b", season: "season-2")
        #expect(DetailFocus.focusEpisode(resume: resume, upNext: next)?.id == "ep-a")
        #expect(DetailFocus.focusEpisode(resume: nil, upNext: next)?.id == "ep-b")
        #expect(DetailFocus.focusEpisode(resume: nil, upNext: nil) == nil)
    }

    @Test("seasonID matches the episode's season id before the season number")
    func seasonIDMatchesByIDFirst() {
        let seasons = [season("season-1", 1), season("season-2", 2)]
        let focus = episode("ep", season: "season-2", parent: 1)
        #expect(DetailFocus.seasonID(in: seasons, for: focus) == "season-2")
    }

    @Test("seasonID falls back to ParentIndexNumber when the season id is missing")
    func seasonIDFallsBackToNumber() {
        let seasons = [season("season-1", 1), season("season-2", 2)]
        let focus = episode("ep", parent: 2)
        #expect(DetailFocus.seasonID(in: seasons, for: focus) == "season-2")
    }

    @Test("seasonID falls back to the first season when nothing matches")
    func seasonIDFallsBackToSeasonOne() {
        let seasons = [season("season-2", 2), season("season-1", 1)]
        let unmatched = episode("ep", season: "missing", parent: 9)
        #expect(DetailFocus.seasonID(in: seasons, for: unmatched) == "season-1")
        #expect(DetailFocus.seasonID(in: seasons, for: nil) == "season-1")
    }

    @Test("seasonID returns nil without seasons and uses the first listed season if none is numbered 1")
    func seasonIDEdgeCases() {
        let focus = episode("ep", parent: 2)
        #expect(DetailFocus.seasonID(in: [], for: focus) == nil)
        let specials = [season("season-0", 0), season("season-2", 2)]
        #expect(DetailFocus.seasonID(in: specials, for: nil) == "season-0")
    }

    @Test("seasonID can resolve a specials season through its season number")
    func seasonIDMatchesSpecials() {
        let seasons = [season("season-0", 0), season("season-1", 1)]
        let focus = episode("ep", parent: 0)
        #expect(DetailFocus.seasonID(in: seasons, for: focus) == "season-0")
    }
}
