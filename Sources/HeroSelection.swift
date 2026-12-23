import Foundation

/// Picks the home hero titles across every server library.
///
/// The server list is authoritative for what exists and how new it is; this
/// only decides which of those titles reach the hero slots. Every library that
/// has film/TV content contributes at least one slot, and titles with a resume
/// point are preferred within their own library.
enum HeroSelection {
    /// - Parameters:
    ///   - perLibrary: Server-ordered candidates for each library (newest first).
    ///   - resumeBySeries: Series/movie id → in-progress episode, when known.
    ///   - limit: Maximum number of hero slots.
    /// - Returns: At most `limit` unique top-level film/TV items.
    static func select(
        perLibrary: [[JFItem]],
        resumeBySeries: [String: JFItem],
        limit: Int
    ) -> [JFItem] {
        guard limit > 0 else { return [] }

        // Each library's ordered candidates: only top-level film/TV titles,
        // deduped by id, with resumable titles moved ahead (stable).
        var prepared: [[JFItem]] = []
        for library in perLibrary {
            var seen = Set<String>()
            var ordered: [JFItem] = []
            for item in library where item.isSeries || item.isMovie {
                if seen.insert(item.id).inserted { ordered.append(item) }
            }
            guard !ordered.isEmpty else { continue }

            let resumable = ordered.filter { resumeBySeries[$0.id] != nil }
            let rest = ordered.filter { resumeBySeries[$0.id] == nil }
            prepared.append(resumable + rest)
        }
        guard !prepared.isEmpty else { return [] }

        // Round-robin across libraries: the first pass covers every library
        // that has film/TV content, later passes fill the remaining slots.
        var selected: [JFItem] = []
        var picked = Set<String>()
        var round = 0
        while selected.count < limit {
            var advanced = false
            for index in prepared.indices {
                guard selected.count < limit else { break }
                guard round < prepared[index].count else { continue }
                advanced = true
                let item = prepared[index][round]
                if picked.insert(item.id).inserted {
                    selected.append(item)
                }
            }
            guard advanced else { break }
            round += 1
        }
        return selected
    }
}
