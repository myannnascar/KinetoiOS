import Foundation

// MARK: - Home feed models

/// One server library section on the home screen. Title, type and contents all
/// come from Jellyfin; the app never re-classifies them.
struct HomeSection: Identifiable, Codable {
    let id: String
    let title: String
    var subtitle: String?
    var totalCount: Int
    var items: [JFItem]
    var view: JFLibraryView?
}

/// A featured title on the home hero. `item` is always a top-level series or
/// movie, because the hero paints that title's own wide backdrop — an episode
/// still would be the wrong artwork (and the wrong copy). `resume` carries the
/// server's in-progress episode when there is one, so the primary action can
/// read "继续 S1 E4".
struct HeroItem: Identifiable, Codable {
    var item: JFItem
    var resume: JFItem?

    var id: String { item.id }
}

/// Last successful home feed, cached on disk so the app opens with content
/// already on screen and refreshes in the background.
struct FeedSnapshot: Codable {
    var heroes: [HeroItem]
    var resume: [JFItem]
    var upNext: [JFItem]
    var sections: [HomeSection]
}
