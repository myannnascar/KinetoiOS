import Foundation

/// Last successful home feed, cached on disk so the app opens with content
/// already on screen and refreshes in the background.
struct FeedSnapshot: Codable {
    var heroes: [HeroItem]
    var resume: [JFItem]
    var upNext: [JFItem]
    var sections: [HomeSection]
}

enum FeedCache {
    private static var fileURL: URL? {
        FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("home-feed-v2.json")
    }

    static func load() -> FeedSnapshot? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(FeedSnapshot.self, from: data)
    }

    static func save(_ snapshot: FeedSnapshot) {
        guard let fileURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func clear() {
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
