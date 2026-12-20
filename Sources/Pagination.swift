import Foundation

/// Pure bookkeeping for offset-paged Jellyfin lists (`startIndex` / `limit`).
///
/// Kept separate from the view so the page-merge rules can be exercised by the
/// logic test bundle without SwiftUI.
enum OffsetPagination {
    /// Appends `incoming` to `items`, skipping ids that are already present,
    /// and returns how many records were appended. Existing order is kept and
    /// new records keep the server's order.
    @discardableResult
    static func appendUnique<Element: Identifiable>(_ incoming: [Element], to items: inout [Element]) -> Int {
        var seen = Set(items.map(\.id))
        var added = 0
        for item in incoming where seen.insert(item.id).inserted {
            items.append(item)
            added += 1
        }
        return added
    }

    /// Offset for the next page. Advances by the number of records the server
    /// actually returned — not by the count appended after deduplication — so
    /// a record repeated across pages never shifts the offset.
    static func nextStart(start: Int, received: Int) -> Int {
        start + received
    }

    /// A page sequence is finished when the page is empty, shorter than the
    /// requested page size, or the next offset has reached the server total.
    static func reachedEnd(received: Int, pageSize: Int, nextStart: Int, total: Int?) -> Bool {
        received == 0
            || received < pageSize
            || (total.map { nextStart >= $0 } ?? false)
    }
}
