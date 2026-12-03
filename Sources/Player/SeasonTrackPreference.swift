import Foundation

/// Per-season subtitle/audio choices, remembered across episodes of the same
/// season. Switching to another season or title uses the server default.
///
/// Stored as a stable signature rather than an mpv track ID because track IDs
/// are assigned per file and can differ between episodes of one season.
struct SeasonTrackPreference: Codable, Sendable, Equatable {
    /// Stable key for the chosen subtitle: "off", "e:<language>:<title>" for
    /// embedded tracks, or "x:<streamIndex>" for Jellyfin external streams.
    var subtitleKey: String?
    /// Stable key for the chosen audio track: "<language>:<codec>:<title>".
    var audioKey: String?
}

/// Serialised dictionary keyed by Jellyfin `SeasonId`.
enum SeasonTrackMemory {
    static let defaultsKey = "player.seasonTrackPreferences"

    static func load() -> [String: SeasonTrackPreference] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: SeasonTrackPreference].self, from: data)
        else { return [:] }
        return decoded
    }

    static func save(_ preferences: [String: SeasonTrackPreference]) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
