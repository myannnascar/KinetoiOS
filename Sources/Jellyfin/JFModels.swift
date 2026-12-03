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

struct JFItem: Codable, Sendable {
    let id: String
    let name: String
    let seriesName: String?
    let type: String
    let collectionType: String?
    let runTimeTicks: Int64?
    let primaryImageTag: String?
    let backdropImageTags: [String]?
    let userData: JFUserData?
    let mediaSources: [JFMediaSource]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case seriesName = "SeriesName"
        case type = "Type"
        case collectionType = "CollectionType"
        case runTimeTicks = "RunTimeTicks"
        case primaryImageTag = "PrimaryImageTag"
        case backdropImageTags = "BackdropImageTags"
        case userData = "UserData"
        case mediaSources = "MediaSources"
    }

    var displayTitle: String { seriesName.map { "\($0) — \(name)" } ?? name }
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

    init(item: JFItem) {
        self.resumeTicks = item.userData?.playbackPositionTicks ?? 0
        self.played = item.userData?.played ?? false
        self.mediaSourceID = item.mediaSources?.first?.id ?? item.id
        self.playSessionID = item.mediaSources?.first?.playSessionID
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
