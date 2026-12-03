import Foundation

/// DTOs mirror Jellyfin's PascalCase JSON 1:1 (铁律 1: server is authoritative
/// for classification, titles, progress and watch state — never compute locally).
struct JFServerInfo: Codable, Sendable {
    let serverName: String
    let version: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
    }
}

struct JFAuthResult: Codable, Sendable {
    let accessToken: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
    }
}

struct JFUser: Codable, Sendable {
    let id: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
    }
}

/// One Jellyfin media stream (audio / video / subtitle). Used for the
/// subtitle picker: `Index` is the track number passed to the subtitle stream
/// endpoint, `Type == "Subtitle"` filters subtitle tracks (official
/// Jellyfin MediaStream DTO, verified against SubtitleController.cs source).
struct JFMediaStream: Codable, Sendable {
    let index: Int
    let type: String
    let codec: String?
    let language: String?
    let displayTitle: String?
    let isExternal: Bool?
    let deliveryURL: String?

    enum CodingKeys: String, CodingKey {
        case index = "Index"
        case type = "Type"
        case codec = "Codec"
        case language = "Language"
        case displayTitle = "DisplayTitle"
        case isExternal = "IsExternal"
        case deliveryURL = "DeliveryUrl"
    }
}

struct JFItem: Codable, Sendable {
    let id: String
    let name: String
    let seriesName: String?
    let type: String
    let collectionType: String?
    let runTimeTicks: Int64?
    let primaryImageTag: String?
    let backdropImageTags: [String]?
    let imageTags: [String: String]?
    let seriesPrimaryImageTag: String?
    let overview: String?
    let communityRating: Double?
    let officialRating: String?
    let genres: [String]?
    let dateCreated: String?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let userData: JFUserData?
    let mediaSources: [JFMediaSource]?
    let mediaStreams: [JFMediaStream]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case seriesName = "SeriesName"
        case type = "Type"
        case collectionType = "CollectionType"
        case runTimeTicks = "RunTimeTicks"
        case primaryImageTag = "PrimaryImageTag"
        case backdropImageTags = "BackdropImageTags"
        case imageTags = "ImageTags"
        case seriesPrimaryImageTag = "SeriesPrimaryImageTag"
        case overview = "Overview"
        case communityRating = "CommunityRating"
        case officialRating = "OfficialRating"
        case genres = "Genres"
        case dateCreated = "DateCreated"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case userData = "UserData"
        case mediaSources = "MediaSources"
        case mediaStreams = "MediaStreams"
    }

    /// Server-authored display title. Episode rows read like the reference
    /// client: "Series — S01·E177 · Episode name".
    var displayTitle: String {
        if let series = seriesName, let ep = indexNumber {
            let season = parentIndexNumber ?? 0
            return "\(series) S\(season)·E\(ep) · \(name)"
        }
        return seriesName.map { "\($0) — \(name)" } ?? name
    }

    var shortTitle: String { seriesName ?? name }

    var subtitleLine: String? {
        guard let series = seriesName, let ep = indexNumber else { return nil }
        return "S\(parentIndexNumber ?? 0) · E\(ep) · \(name)"
    }

    /// Year from the server's DateCreated (ISO 8601). Never derived locally.
    var year: String? {
        guard let dateCreated, dateCreated.count >= 4 else { return nil }
        return String(dateCreated.prefix(4))
    }

    /// Primary image tag: fall back to the series image for episodes so the
    /// continue-watching row shows real artwork instead of a gray placeholder.
    var artworkTag: String? {
        primaryImageTag ?? seriesPrimaryImageTag ?? imageTags?["Primary"]
    }

    var backdropTag: String? {
        backdropImageTags?.first ?? imageTags?["Backdrop"]
    }
}

struct JFUserData: Codable, Sendable {
    let playbackPositionTicks: Int64?
    let played: Bool?

    enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks"
        case played = "Played"
    }
}

struct JFMediaSource: Codable, Sendable {
    let id: String
    let playSessionID: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case playSessionID = "PlaySessionId"
    }
}

struct JFItemsResponse: Codable, Sendable {
    let items: [JFItem]
    let totalRecordCount: Int?

    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }
}

/// Resume point is the only authoritative source on Jellyfin 12.x.
struct JFItemMeta: Sendable {
    let resumeTicks: Int64
    let played: Bool
    let mediaSourceID: String
    let playSessionID: String?
    let subtitleStreams: [JFMediaStream]

    init(item: JFItem) {
        self.resumeTicks = item.userData?.playbackPositionTicks ?? 0
        self.played = item.userData?.played ?? false
        self.mediaSourceID = item.mediaSources?.first?.id ?? item.id
        self.playSessionID = item.mediaSources?.first?.playSessionID
        self.subtitleStreams = (item.mediaStreams ?? []).filter { $0.type == "Subtitle" }
    }
}

struct JFPlaybackInfo: Codable, Sendable {
    let mediaSources: [JFMediaSource]?
    let playSessionID: String?

    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources"
        case playSessionID = "PlaySessionId"
    }
}

/// A server-defined library view. `CollectionType` is the server's own
/// classification ("movies", "tvshows", ...) — the app never invents one.
struct JFLibraryView: Identifiable, Sendable {
    let id: String
    let name: String
    let collectionType: String?
    let primaryImageTag: String?

    init(item: JFItem) {
        self.id = item.id
        self.name = item.name
        self.collectionType = item.collectionType
        self.primaryImageTag = item.artworkTag
    }

    /// SF Symbol is only a fallback for servers without cover art; the label
    /// text still comes from the server.
    var fallbackSymbol: String {
        switch collectionType {
        case "movies": return "film"
        case "tvshows": return "tv"
        case "music": return "music.note"
        case "photos": return "photo"
        case "livetv": return "antenna.radiowaves.left.and.right"
        default: return "square.grid.2x2"
        }
    }
}
