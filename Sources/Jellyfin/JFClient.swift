import Foundation

/// Jellyfin REST client. Endpoint paths and payloads mirror the verified
/// desktop client (`src-tauri/src/jellyfin/client.rs` + `src/session/mod.rs`),
/// which were checked against Jellyfin 12.x OpenAPI and a live 12.1.0 server.
struct JFClient: Sendable {
    let base: String
    let token: String?
    let deviceID: String

    static let clientName = "KinetoiOS"
    /// Single source of truth: the app's Info.plist `CFBundleShortVersionString`.
    /// `object(forInfoDictionaryKey:)` is preferred (Apple docs) because it
    /// returns a localized value when one exists; fall back for safety only.
    static let clientVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    private static func normalize(_ base: String) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.contains("://") ? trimmed : "http://\(trimmed)"
    }

    init(base: String, token: String?, deviceID: String) {
        self.base = Self.normalize(base)
        self.token = token
        self.deviceID = deviceID
    }

    /// Dedicated session with a 15s idle timeout (Apple default is 60s).
    /// `timeoutIntervalForRequest` measures the gap between arriving data, not
    /// the whole request, so a stalled connection fails fast without cutting
    /// off slow-but-live transfers. URLSession is Sendable; `static let` is
    /// thread-safe and shared across all JFClient instances.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private var authHeader: String {
        var value = "MediaBrowser Client=\"\(Self.clientName)\", Device=\"iOS\", DeviceId=\"\(deviceID)\", Version=\"\(Self.clientVersion)\""
        if let token { value += ", Token=\"\(token)\"" }
        return value
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard let url = URL(string: base + path) else { throw JFError.badURL(path) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw JFError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await request(path))
    }

    private func postEmpty(_ path: String, payload: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: payload)
        _ = try await request(path, method: "POST", body: data)
    }

    // MARK: - Login

    static func login(base: String, username: String, password: String, deviceID: String) async throws -> JFClient {
        let client = JFClient(base: base, token: nil, deviceID: deviceID)
        // OpenAPI field is `Pw`, not `Password` — the latter is silently ignored.
        let body = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        let data = try await client.request("/Users/AuthenticateByName", method: "POST", body: body)
        let result = try JSONDecoder().decode(JFAuthResult.self, from: data)
        return JFClient(base: base, token: result.accessToken, deviceID: deviceID)
    }

    // MARK: - Library

    /// Server-authoritative library views. Each result carries `CollectionType`
    /// ("movies" / "tvshows" / ...) and `Name` — the app displays exactly what
    /// the server defines, never a locally invented category (铁律 1).
    func views() async throws -> [JFLibraryView] {
        // Jellyfin 12.x path is /UserViews (not /Users/{id}/Views).
        let response: JFItemsResponse = try await get("/UserViews")
        return response.items.map(JFLibraryView.init(item:))
    }

    /// All fields the UI needs in one request, shared by every row so artwork,
    /// rating, year and progress never require a second round-trip.
    private static let detailFields = [
        "PrimaryImageAspectRatio", "Overview", "CommunityRating", "DisplayTitle",
        "Genres", "OfficialRating", "DateCreated", "PremiereDate", "ProductionYear",
        "OriginalTitle", "Taglines", "MediaStreams", "SeriesPrimaryImageTag",
        "ImageTags", "IndexNumber", "ParentIndexNumber", "EpisodeCount", "RunTimeTicks",
        "People", "Studios", "UserData"
    ].joined(separator: ",")

    /// Items inside one server view. `includeTypes` maps the view's CollectionType
    /// to the Jellyfin item types so a "movies" view yields movies, "tvshows"
    /// yields series, etc. — all decided by the server's own classification.
    func items(parentID: String?, start: Int, limit: Int, includeTypes: String? = nil) async throws -> JFItemsResponse {
        var path = "/Items?recursive=true&startIndex=\(start)&limit=\(limit)&sortBy=SortName&sortOrder=Ascending&fields=\(Self.cardFields)"
        if let parentID { path += "&parentId=\(parentID)" }
        if let includeTypes { path += "&includeItemTypes=\(includeTypes)" }
        return try await get(path)
    }

    /// Newest top-level titles of one library. The home hero needs a title's own
    /// wide backdrop (official `images.md`: a background layer is a wide, opaque
    /// backdrop), so this asks only for Series/Movie — never an Episode still.
    func featured(parentID: String, includeTypes: String?, limit: Int) async throws -> [JFItem] {
        var path = "/Items?recursive=true&startIndex=0&limit=\(limit)&sortBy=DateCreated&sortOrder=Descending&fields=\(Self.cardFields)&parentId=\(parentID)"
        if let includeTypes { path += "&includeItemTypes=\(includeTypes)" }
        let response: JFItemsResponse = try await get(path)
        return response.items
    }

    /// Resume list. Uses the row-sized field set: with `detailFields` this single
    /// request carried cast and studio data for every in-progress title, which is
    /// the heaviest call the app made.
    func resume(limit: Int, fields: String? = nil) async throws -> JFItemsResponse {
        let requested = fields ?? Self.episodeFields
        return try await get("/UserItems/Resume?limit=\(limit)&fields=\(requested)&mediaTypes=Video")
    }

    /// Official route (TvShowsController.cs): GET /Shows/NextUp — not UpNext.
    func upNext(limit: Int) async throws -> JFItemsResponse {
        try await get("/Shows/NextUp?limit=\(limit)&fields=\(Self.cardFields)")
    }

    /// One series' current episode: the in-progress episode when there is one,
    /// otherwise the next episode after the last watched one. `seriesId` limits
    /// the official route to this series; `enableResumable` (default true) is
    /// passed explicitly so an in-progress episode is returned too.
    func nextEpisode(seriesID: String) async throws -> JFItem? {
        let path = "/Shows/NextUp?seriesId=\(seriesID)&limit=1&enableResumable=true&fields=\(Self.episodeFields)"
        let response: JFItemsResponse = try await get(path)
        return response.items.first
    }

    /// Server-authored season list for a series. Every label shown in the UI
    /// comes from these DTOs; the app never synthesizes a season number.
    /// Official route: GET /Shows/{seriesId}/Seasons (TvShowsController.cs).
    func seasons(seriesID: String) async throws -> [JFItem] {
        let response: JFItemsResponse = try await get(
            "/Shows/\(seriesID)/Seasons?fields=\(Self.detailFields)&enableImages=true"
        )
        return response.items
    }

    /// Fields an episode row actually reads. `detailFields` also asks for People,
    /// Studios and MediaStreams, which makes a 24-episode season hundreds of KB
    /// of cast data nobody displays — and that payload sits in front of the
    /// player's previous/next lookup.
    private static let episodeFields = [
        "Overview", "RunTimeTicks", "IndexNumber", "ParentIndexNumber",
        "UserData", "PrimaryImageAspectRatio", "SeriesPrimaryImageTag"
    ].joined(separator: ",")

    /// Fields a poster card or rail item reads. Asking for People, Studios and
    /// MediaStreams here meant every library row downloaded cast lists it never
    /// displays — on a cold start that is the bulk of the payload.
    private static let cardFields = [
        "Overview", "CommunityRating", "OfficialRating", "Genres",
        "ProductionYear", "EpisodeCount", "RunTimeTicks", "UserData",
        "PrimaryImageAspectRatio", "SeriesPrimaryImageTag"
    ].joined(separator: ",")

    /// Episodes of one server-defined season. `seasonId` is an official query
    /// parameter of GET /Shows/{seriesId}/Episodes (TvShowsController.cs), and
    /// it is optional — OpenAPI 12.x: "Optional. Filter by season id." Passing
    /// nil returns the whole series, which is how the player builds a queue that
    /// crosses season boundaries instead of stopping at the last episode of the
    /// current season.
    func episodes(seriesID: String, seasonID: String? = nil) async throws -> [JFItem] {
        var path = "/Shows/\(seriesID)/Episodes?fields=\(Self.episodeFields)&enableImages=true"
        if let seasonID { path += "&seasonId=\(seasonID)" }
        let response: JFItemsResponse = try await get(path)
        return response.items
    }

    func search(term: String, limit: Int = 40) async throws -> JFItemsResponse {
        let escaped = term.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? term
        return try await get("/Search/Hints?searchTerm=\(escaped)&limit=\(limit)&mediaTypes=Video&fields=\(Self.cardFields)")
    }

    /// Server-authoritative resume point lives in `Item.UserData.PlaybackPositionTicks`
    /// (PlaybackInfo.PlayState and MediaSources[].UserData are null on Jellyfin 12.x).
    func itemMeta(id: String) async throws -> JFItemMeta {
        let item: JFItem = try await get("/Items/\(id)?fields=MediaSources,MediaStreams")
        return JFItemMeta(item: item)
    }

    /// Raw item with full fields (needed by the detail hero screen).
    func itemDetail(id: String) async throws -> JFItem {
        try await get("/Items/\(id)?fields=\(Self.detailFields),MediaSources")
    }

    // MARK: - Playback

    func playbackInfo(id: String) async throws -> JFPlaybackInfo {
        let body = try JSONSerialization.data(withJSONObject: ["StartTimeTicks": 0])
        let data = try await request("/Items/\(id)/PlaybackInfo", method: "POST", body: body)
        return try JSONDecoder().decode(JFPlaybackInfo.self, from: data)
    }

    /// Direct-play URL: token in query (`api_key`) because mpv cannot send headers.
    func streamURL(itemID: String, mediaSourceID: String) -> String {
        let key = token ?? ""
        return "\(base)/Videos/\(itemID)/stream?Static=true&MediaSourceId=\(mediaSourceID)&api_key=\(key)"
    }

    // MARK: - Session reporting (铁律 3: server is the source of truth)

    private func sessionBody(session: JFSession, ticks: Int64, paused: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "ItemId": session.itemID,
            "MediaSourceId": session.mediaSourceID,
            "CanSeek": true,
            "PlayMethod": "DirectPlay",
            "PositionTicks": ticks,
            "IsPaused": paused,
            "IsMuted": false,
            "VolumeLevel": 100,
        ]
        if let id = session.playSessionID { body["PlaySessionId"] = id }
        return body
    }

    func reportStart(session: JFSession, ticks: Int64) async throws {
        try await postEmpty("/Sessions/Playing", payload: sessionBody(session: session, ticks: ticks, paused: false))
    }

    /// Every 5 seconds. Progress already persists UserData.PlaybackPositionTicks.
    func reportProgress(session: JFSession, ticks: Int64, paused: Bool) async throws {
        try await postEmpty("/Sessions/Playing/Progress", payload: sessionBody(session: session, ticks: ticks, paused: paused))
    }

    func reportStop(session: JFSession, ticks: Int64) async throws {
        var body: [String: Any] = [
            "ItemId": session.itemID,
            "MediaSourceId": session.mediaSourceID,
            "PositionTicks": ticks,
            "Failed": false,
        ]
        if let id = session.playSessionID { body["PlaySessionId"] = id }
        try await postEmpty("/Sessions/Playing/Stopped", payload: body)
    }

    func imageURL(itemID: String, imageType: String, tag: String, width: Int) -> String {
        var url = "\(base)/Items/\(itemID)/Images/\(imageType)?maxWidth=\(width)&quality=90&tag=\(tag)"
        if let token { url += "&api_key=\(token)" }
        return url
    }

    /// External subtitle stream. Official route (SubtitleController.cs):
    /// `Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/Stream.{format}`.
    /// mpv cannot send headers, so the token travels in `api_key`.
    func subtitleURL(itemID: String, mediaSourceID: String, streamIndex: Int, format: String = "srt") -> String {
        var url = "\(base)/Videos/\(itemID)/\(mediaSourceID)/Subtitles/\(streamIndex)/Stream.\(format)?copyTimestamps=true"
        if let token { url += "&api_key=\(token)" }
        return url
    }
}

enum JFError: Error, LocalizedError {
    case badURL(String)
    case http(Int, String)

    /// Human-readable, localized message (Apple: LocalizedError.errorDescription).
    /// Kept free of Swift's internal representation (e.g. `http(401, "...")`)
    /// so callers can display `\(error)` / `error.localizedDescription` directly.
    var errorDescription: String? {
        switch self {
        case .badURL:
            return "服务器地址格式不正确，请检查后重试。"
        case .http(let code, _):
            switch code {
            case 0:
                return "无法连接服务器，请检查地址与网络。"
            case 401:
                return "用户名或密码错误。"
            case 403:
                return "该账号没有访问权限。"
            case 404:
                return "请求的内容不存在，请稍后重试。"
            case 408:
                return "连接服务器超时，请检查网络后重试。"
            case 500...599:
                return "服务器暂时不可用（HTTP \(code)），请稍后重试。"
            default:
                return "服务器返回错误（HTTP \(code)）。"
            }
        }
    }
}

struct JFSession: Sendable {
    let itemID: String
    let mediaSourceID: String
    let playSessionID: String?
}
