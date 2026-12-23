import Foundation
import Testing

// This bundle compiles Sources/Jellyfin/JFModels.swift and Sources/FeedModels.swift
// directly (no app host), so the DTOs are visible without importing a module.

/// DTO decoding must stay 1:1 with Jellyfin's PascalCase JSON.
@Suite("Jellyfin DTO decoding")
struct JellyfinDecodingTests {

    private static let episodeJSON = """
    {
      "Id": "ep-1",
      "Name": "The Pilot",
      "SeriesName": "Show",
      "SeriesId": "series-1",
      "SeasonId": "season-1",
      "Type": "Episode",
      "RunTimeTicks": 27000000000,
      "CommunityRating": 8.5,
      "ProductionYear": 2024,
      "SeriesPrimaryImageTag": "stage",
      "BackdropImageTags": ["b1", "b2"],
      "IndexNumber": 4,
      "ParentIndexNumber": 1,
      "Genres": ["剧情", "科幻"],
      "UserData": { "PlaybackPositionTicks": 2700000000, "Played": false }
    }
    """

    private static let movieJSON = """
    {
      "Id": "movie-1",
      "Name": "Dune",
      "Type": "Movie",
      "RunTimeTicks": 9000000000,
      "ProductionYear": 2021
    }
    """

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    @Test("JFItem decodes PascalCase fields and derives presentation values")
    func jfItemPascalCaseDecoding() throws {
        let item = try decode(JFItem.self, Self.episodeJSON)

        #expect(item.id == "ep-1")
        #expect(item.name == "The Pilot")
        #expect(item.type == "Episode")
        #expect(item.isEpisode)
        #expect(!item.isSeries)
        #expect(item.runTimeTicks == 27_000_000_000)
        #expect(item.communityRating == 8.5)
        #expect(item.genres == ["剧情", "科幻"])
        #expect(item.userData?.playbackPositionTicks == 2_700_000_000)
        #expect(item.userData?.played == false)

        #expect(item.year == "2024")
        #expect(item.displayTitle == "Show S1·E4 · The Pilot")
        #expect(item.shortTitle == "Show")
        #expect(item.subtitleLine == "S1 · E4 · The Pilot")
        #expect(item.artworkTag == "stage")
        #expect(item.backdropTag == "b1")
    }

    @Test("year falls back to the first four characters of DateCreated")
    func yearFallsBackToDateCreated() throws {
        let item = try decode(JFItem.self, #"{"Id":"x","Name":"X","Type":"Movie","DateCreated":"2019-05-01T00:00:00Z"}"#)
        #expect(item.year == "2019")

        let none = try decode(JFItem.self, #"{"Id":"x","Name":"X","Type":"Movie"}"#)
        #expect(none.year == nil)
    }

    @Test("movie, series and season flags follow the server Type field")
    func typeFlagsFollowServer() throws {
        let movie = try decode(JFItem.self, #"{"Id":"m1","Name":"Dune","Type":"Movie"}"#)
        #expect(movie.isMovie)
        #expect(!movie.isSeries && !movie.isEpisode && !movie.isSeason)

        let series = try decode(JFItem.self, #"{"Id":"s1","Name":"Show","Type":"Series"}"#)
        #expect(series.isSeries)
        #expect(!series.isMovie)
    }

    @Test("camelCase JSON does not decode — the DTO mirrors server PascalCase")
    func camelCaseIsRejected() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(JFItem.self, from: Data(#"{"id":"x","name":"y","type":"Movie"}"#.utf8))
        }
    }

    @Test("FeedSnapshot survives a decode → encode → decode round trip")
    func feedSnapshotRoundTrip() throws {
        let snapshotJSON = """
        {
          "heroes": [
            {
              "item": \(Self.movieJSON),
              "resume": \(Self.episodeJSON)
            }
          ],
          "resume": [\(Self.episodeJSON)],
          "upNext": [],
          "sections": [
            {
              "id": "sec-1",
              "title": "武侠",
              "subtitle": "共 1 部",
              "totalCount": 1,
              "items": [\(Self.movieJSON)]
            }
          ]
        }
        """

        let snapshot = try decode(FeedSnapshot.self, snapshotJSON)
        #expect(snapshot.heroes.count == 1)
        #expect(snapshot.heroes.first?.item.id == "movie-1")
        #expect(snapshot.heroes.first?.resume?.id == "ep-1")
        #expect(snapshot.resume.map(\.id) == ["ep-1"])
        #expect(snapshot.upNext.isEmpty)
        #expect(snapshot.sections.map(\.id) == ["sec-1"])
        #expect(snapshot.sections.first?.items.map(\.name) == ["Dune"])

        let encoded = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(FeedSnapshot.self, from: encoded)
        #expect(decoded.heroes.map(\.item.id) == ["movie-1"])
        #expect(decoded.heroes.first?.resume?.id == "ep-1")
        #expect(decoded.resume.map(\.id) == ["ep-1"])
        #expect(decoded.sections.map(\.id) == ["sec-1"])
        #expect(decoded.sections.first?.items.map(\.id) == ["movie-1"])

        // Semantic equality with the source document (independent of key order).
        let lhs = try JSONSerialization.jsonObject(with: encoded) as? NSObject
        let rhs = try JSONSerialization.jsonObject(with: Data(snapshotJSON.utf8))
        #expect(lhs != nil)
        #expect(lhs?.isEqual(rhs) == true)
    }

    @Test("JFPerson decodes Id, Name, Role and PrimaryImageTag, with missing keys optional")
    func jfPersonDecoding() throws {
        let full = try decode(
            JFPerson.self,
            #"{"Id":"person-1","Name":"Actor","Role":"Lead","Type":"Actor","PrimaryImageTag":"ptag"}"#
        )
        #expect(full.id == "person-1")
        #expect(full.name == "Actor")
        #expect(full.role == "Lead")
        #expect(full.primaryImageTag == "ptag")

        let bare = try decode(JFPerson.self, #"{"Name":"No Image"}"#)
        #expect(bare.id == nil)
        #expect(bare.name == "No Image")
        #expect(bare.role == nil)
        #expect(bare.primaryImageTag == nil)
    }
}
