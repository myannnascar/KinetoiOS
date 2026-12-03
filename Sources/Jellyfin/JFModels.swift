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
    let width: Int?
    let height: Int?
    let bitRate: Int?
    let frameRate: Double?

    enum CodingKeys: String, CodingKey {
        case index = "Index"
        case type = "Type"
        case codec = "Codec"
        case language = "Language"
        case displayTitle = "DisplayTitle"
        case isExternal = "IsExternal"
        case deliveryURL = "DeliveryUrl"
        case width = "Width"
        case height = "Height"
        case bitRate = "BitRate"
        case frameRate = "FrameRate"
    }

    var isVideo: Bool { type == "Video" }
    var isAudio: Bool { type == "Audio" }

    /// "HEVC · 1920×1080 · 60FPS · 8.3 Mbps" — everything reported by the server.
    var technicalLine: String {
        var parts: [String] = []
        if let codec, !codec.isEmpty { parts.append(codec.uppercased()) }
        if let width, let height, width > 0, height > 0 {
            parts.append("\(width)×\(height)")
        }
        if let frameRate, frameRate > 0 {
            parts.append(String(format: "%gFPS", frameRate.rounded()))
        }
        if let bitRate, bitRate > 0 {
            parts.append(String(format: "%.1f Mbps", Double(bitRate) / 1_000_000))
        }
        return parts.joined(separator: " · ")
    }
}

struct JFItem: Codable, Sendable {
    let id: String
    let name: String
    let seriesName: String?
    /// Server ids used to look up the episode list for previous/next and for
    /// resolving a resume point back to the series that owns the backdrop.
    let seriesId: String?
    let seasonId: String?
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
    let premiereDate: String?
    let productionYear: Int?
    let originalTitle: String?
    let taglines: [String]?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let episodeCount: Int?
    let people: [JFPerson]?
    let studios: [JFName]?
    let userData: JFUserData?
    let mediaSources: [JFMediaSource]?
    let mediaStreams: [JFMediaStream]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case seriesName = "SeriesName"
        case seriesId = "SeriesId"
        case seasonId = "SeasonId"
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
        case premiereDate = "PremiereDate"
        case productionYear = "ProductionYear"
        case originalTitle = "OriginalTitle"
        case taglines = "Taglines"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case episodeCount = "EpisodeCount"
        case people = "People"
        case studios = "Studios"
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
        guard let ep = indexNumber, seriesName != nil else { return nil }
        return "S\(parentIndexNumber ?? 0) · E\(ep) · \(name)"
    }

    /// Primary image tag: fall back to the series image for episodes so the
    /// continue-watching row shows real artwork instead of a gray placeholder.
    var artworkTag: String? {
        primaryImageTag ?? seriesPrimaryImageTag ?? imageTags?["Primary"]
    }

    var backdropTag: String? {
        backdropImageTags?.first ?? imageTags?["Backdrop"]
    }

    // MARK: - Type-aware presentation (server field `Type` is the authority)

    var isSeries: Bool { type == "Series" }
    var isMovie: Bool { type == "Movie" }
    var isEpisode: Bool { type == "Episode" }
    var isSeason: Bool { type == "Season" }

    /// Year from the server's ProductionYear, falling back to DateCreated.
    var year: String? {
        if let productionYear { return String(productionYear) }
        guard let dateCreated, dateCreated.count >= 4 else { return nil }
        return String(dateCreated.prefix(4))
    }

    var durationText: String? {
        guard let ticks = runTimeTicks, ticks > 0 else { return nil }
        let minutes = Int(Double(ticks) / 1e7 / 60)
        if minutes >= 60 { return "\(minutes / 60) 小时 \(minutes % 60) 分钟" }
        return "\(minutes) 分钟"
    }

    /// Episode still / series backdrop / primary artwork, in that order.
    var episodeStillTag: String? {
        primaryImageTag ?? imageTags?["Primary"] ?? seriesPrimaryImageTag
    }
}

struct JFPerson: Codable, Sendable {
    let name: String?
    let role: String?
    let primaryImageTag: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case role = "Role"
        case primaryImageTag = "PrimaryImageTag"
    }
}

struct JFName: Codable, Sendable {
    let name: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
    }
}

extension JFItem: Identifiable {}

extension JFItem: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: JFItem, rhs: JFItem) -> Bool { lhs.id == rhs.id }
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
    let videoStream: JFMediaStream?
    let audioStream: JFMediaStream?

    init(item: JFItem) {
        self.resumeTicks = item.userData?.playbackPositionTicks ?? 0
        self.played = item.userData?.played ?? false
        self.mediaSourceID = item.mediaSources?.first?.id ?? item.id
        self.playSessionID = item.mediaSources?.first?.playSessionID
        let streams = item.mediaStreams ?? []
        self.subtitleStreams = streams.filter { $0.type == "Subtitle" }
        self.videoStream = streams.first(where: { $0.type == "Video" })
        self.audioStream = streams.first(where: { $0.type == "Audio" })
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
struct JFLibraryView: Identifiable, Sendable, Codable {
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

extension JFLibraryView: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: JFLibraryView, rhs: JFLibraryView) -> Bool { lhs.id == rhs.id }
}

// MARK: - Server statistics

/// GET /Items/Counts — Jellyfin OpenAPI `ItemCounts`.
struct JFItemCounts: Codable, Sendable {
    let movieCount: Int?
    let seriesCount: Int?
    let episodeCount: Int?
    let artistCount: Int?
    let songCount: Int?
    let albumCount: Int?
    let boxSetCount: Int?
    let itemCount: Int?

    enum CodingKeys: String, CodingKey {
        case movieCount = "MovieCount"
        case seriesCount = "SeriesCount"
        case episodeCount = "EpisodeCount"
        case artistCount = "ArtistCount"
        case songCount = "SongCount"
        case albumCount = "AlbumCount"
        case boxSetCount = "BoxSetCount"
        case itemCount = "ItemCount"
    }
}

/// GET /System/Info — Jellyfin OpenAPI `SystemInfo` (subset the app displays).
struct JFSystemInfo: Codable, Sendable {
    let serverName: String?
    let version: String?
    let productName: String?
    let operatingSystem: String?
    let systemArchitecture: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case productName = "ProductName"
        case operatingSystem = "OperatingSystem"
        case systemArchitecture = "SystemArchitecture"
    }
}
