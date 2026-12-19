import Foundation
import Testing

// This bundle compiles Sources/Design/MediaFormat.swift and
// Sources/Jellyfin/JFModels.swift directly (no app host).

/// Pure formatting helpers for cards and rows (no SwiftUI rendering involved).
@Suite("MediaFormat")
struct MediaFormatTests {

    // MARK: clock

    @Test("clock returns 0:00 for non-positive, NaN and infinite input")
    func clockRejectsNonPositive() {
        #expect(MediaFormat.clock(0) == "0:00")
        #expect(MediaFormat.clock(-3.5) == "0:00")
        #expect(MediaFormat.clock(.nan) == "0:00")
        #expect(MediaFormat.clock(.infinity) == "0:00")
    }

    @Test("clock truncates to whole seconds and switches format at one hour")
    func clockFormatsSecondsMinutesHours() {
        #expect(MediaFormat.clock(0.9) == "0:00")
        #expect(MediaFormat.clock(59.99) == "0:59")
        #expect(MediaFormat.clock(60) == "1:00")
        #expect(MediaFormat.clock(3599) == "59:59")
        #expect(MediaFormat.clock(3600) == "1:00:00")
        #expect(MediaFormat.clock(3661) == "1:01:01")
    }

    // MARK: runtime

    @Test("runtime ignores nil and zero ticks")
    func runtimeRejectsEmpty() {
        #expect(MediaFormat.runtime(nil) == nil)
        #expect(MediaFormat.runtime(0) == nil)
        #expect(MediaFormat.runtime(-1) == nil)
    }

    @Test("runtime reports minutes under an hour and hours plus minutes from 60 minutes on")
    func runtimeFormatsMinutesAndHours() {
        // 1 tick = 1e-7 s → ticks = seconds * 10_000_000
        #expect(MediaFormat.runtime(600_000_000) == "1 分钟")
        // 59 min 59 s truncates to 59 minutes (still the minutes branch)
        #expect(MediaFormat.runtime(35_990_000_000) == "59 分钟")
        #expect(MediaFormat.runtime(36_000_000_000) == "1 小时 0 分")
        #expect(MediaFormat.runtime(54_000_000_000) == "1 小时 30 分")
    }

    // MARK: rating

    @Test("rating hides missing or zero scores and keeps one decimal")
    func ratingFormats() {
        #expect(MediaFormat.rating(nil) == nil)
        #expect(MediaFormat.rating(0) == nil)
        #expect(MediaFormat.rating(-1) == nil)
        #expect(MediaFormat.rating(8.5) == "8.5")
        #expect(MediaFormat.rating(7) == "7.0")
    }

    // MARK: episodeCode

    private func decode(_ json: String) throws -> JFItem {
        try JSONDecoder().decode(JFItem.self, from: Data(json.utf8))
    }

    @Test("episodeCode uses server season and episode indexes, never renumbers")
    func episodeCodeUsesServerIndexes() throws {
        let withSeason = try decode(#"{"Id":"e1","Name":"Pilot","Type":"Episode","ParentIndexNumber":1,"IndexNumber":4}"#)
        #expect(MediaFormat.episodeCode(withSeason) == "S1 E4")

        let withoutSeason = try decode(#"{"Id":"e2","Name":"Pilot","Type":"Episode","IndexNumber":4}"#)
        #expect(MediaFormat.episodeCode(withoutSeason) == "E4")

        let noIndex = try decode(#"{"Id":"e3","Name":"Movie","Type":"Movie"}"#)
        #expect(MediaFormat.episodeCode(noIndex) == nil)
    }

    // MARK: progress / timeBadge

    @Test("progress is zero without a positive total or position, and clamps to 1")
    func progressComputesFraction() throws {
        let empty = try decode(#"{"Id":"m0","Name":"No runtime","Type":"Movie"}"#)
        #expect(MediaFormat.progress(empty) == 0)

        let noPosition = try decode(#"{"Id":"m1","Name":"X","Type":"Movie","RunTimeTicks":1000,"UserData":{"Played":false}}"#)
        #expect(MediaFormat.progress(noPosition) == 0)

        let quarter = try decode(#"{"Id":"m2","Name":"X","Type":"Movie","RunTimeTicks":1000,"UserData":{"PlaybackPositionTicks":250}}"#)
        #expect(abs(MediaFormat.progress(quarter) - 0.25) < 1e-12)

        let overshoot = try decode(#"{"Id":"m3","Name":"X","Type":"Movie","RunTimeTicks":1000,"UserData":{"PlaybackPositionTicks":2500}}"#)
        #expect(MediaFormat.progress(overshoot) == 1)
    }

    @Test("timeBadge joins position and total clocks and hides until playback starts")
    func timeBadgeFormats() throws {
        let fresh = try decode(#"{"Id":"m1","Name":"X","Type":"Movie","RunTimeTicks":147_000_000_000,"UserData":{"PlaybackPositionTicks":0}}"#)
        #expect(MediaFormat.timeBadge(fresh) == nil)

        // 1239 s = 20:39, 1469 s = 24:29
        let inProgress = try decode(#"{"Id":"m2","Name":"X","Type":"Movie","RunTimeTicks":14_690_000_000,"UserData":{"PlaybackPositionTicks":12_390_000_000}}"#)
        #expect(MediaFormat.timeBadge(inProgress) == "20:39 / 24:29")
    }

    // MARK: metaLine / heroPills

    @Test("metaLine assembles server fields in a fixed order")
    func metaLineOrder() throws {
        let series = try decode("""
        {"Id":"s1","Name":"Show","Type":"Series","ProductionYear":2024,"CommunityRating":8.5,
         "Genres":["剧情","科幻"],"EpisodeCount":12,"RunTimeTicks":54_000_000_000}
        """)
        #expect(MediaFormat.metaLine(series, includeType: true) == "剧集 · 2024 · ★ 8.5 · 剧情 · 12 集 · 1 小时 30 分")

        let movie = try decode(#"{"Id":"m1","Name":"Film","Type":"Movie","ProductionYear":2023}"#)
        #expect(MediaFormat.metaLine(movie) == "2023")
        #expect(MediaFormat.metaLine(movie, includeType: true) == "电影 · 2023")
    }

    @Test("heroPills prefers rating/year/officialRating/genre and falls back to runtime")
    func heroPillsContent() throws {
        let full = try decode("""
        {"Id":"s1","Name":"Show","Type":"Series","ProductionYear":2024,"CommunityRating":8.5,
         "OfficialRating":"TV-14","Genres":["剧情"]}
        """)
        #expect(MediaFormat.heroPills(full) == ["★ 8.5", "2024", "TV-14", "剧情"])

        let runtimeOnly = try decode(#"{"Id":"m1","Name":"Film","Type":"Movie","RunTimeTicks":54_000_000_000}"#)
        #expect(MediaFormat.heroPills(runtimeOnly) == ["1 小时 30 分"])

        let empty = try decode(#"{"Id":"m2","Name":"Film","Type":"Movie"}"#)
        #expect(MediaFormat.heroPills(empty).isEmpty)
    }
}
