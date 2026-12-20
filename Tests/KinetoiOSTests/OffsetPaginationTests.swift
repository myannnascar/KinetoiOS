import Foundation
import Testing

// This bundle compiles Sources/Pagination.swift directly (no app host).

/// Pure offset-pagination rules used by the library grid.
@Suite("OffsetPagination")
struct OffsetPaginationTests {

    private struct Row: Identifiable, Equatable {
        let id: String
    }

    private func rows(_ ids: String...) -> [Row] {
        ids.map { Row(id: $0) }
    }

    @Test("appendUnique skips ids already shown and preserves order")
    func appendUniqueSkipsExisting() {
        var items = rows("a", "b")
        let added = OffsetPagination.appendUnique(rows("b", "c", "d"), to: &items)
        #expect(added == 2)
        #expect(items.map(\.id) == ["a", "b", "c", "d"])
    }

    @Test("appendUnique also collapses duplicates inside one incoming page")
    func appendUniqueCollapsesIncomingDuplicates() {
        var items: [Row] = []
        let added = OffsetPagination.appendUnique(rows("x", "x", "y"), to: &items)
        #expect(added == 2)
        #expect(items.map(\.id) == ["x", "y"])
    }

    @Test("nextStart advances by the raw number of records received")
    func nextStartUsesRawCount() {
        #expect(OffsetPagination.nextStart(start: 0, received: 300) == 300)
        #expect(OffsetPagination.nextStart(start: 300, received: 300) == 600)
        #expect(OffsetPagination.nextStart(start: 600, received: 50) == 650)
        #expect(OffsetPagination.nextStart(start: 600, received: 0) == 600)
    }

    @Test("reachedEnd: empty page finishes the sequence")
    func reachedEndOnEmptyPage() {
        #expect(OffsetPagination.reachedEnd(received: 0, pageSize: 300, nextStart: 600, total: 1000) == true)
        #expect(OffsetPagination.reachedEnd(received: 0, pageSize: 300, nextStart: 0, total: nil) == true)
    }

    @Test("reachedEnd: short page finishes the sequence")
    func reachedEndOnShortPage() {
        #expect(OffsetPagination.reachedEnd(received: 299, pageSize: 300, nextStart: 299, total: 1000) == true)
        #expect(OffsetPagination.reachedEnd(received: 50, pageSize: 300, nextStart: 650, total: 650) == true)
        #expect(OffsetPagination.reachedEnd(received: 19, pageSize: 20, nextStart: 19, total: nil) == true)
    }

    @Test("reachedEnd: full page finishes once the offset reaches the server total")
    func reachedEndOnTotal() {
        #expect(OffsetPagination.reachedEnd(received: 300, pageSize: 300, nextStart: 600, total: 600) == true)
        #expect(OffsetPagination.reachedEnd(received: 300, pageSize: 300, nextStart: 600, total: 599) == true)
        #expect(OffsetPagination.reachedEnd(received: 300, pageSize: 300, nextStart: 300, total: 600) == false)
    }

    @Test("reachedEnd: full page continues when the server total is unknown")
    func reachedEndWithoutTotal() {
        #expect(OffsetPagination.reachedEnd(received: 300, pageSize: 300, nextStart: 300, total: nil) == false)
        #expect(OffsetPagination.reachedEnd(received: 20, pageSize: 20, nextStart: 20, total: nil) == false)
    }

    @Test("three-page walk appends every unique record and stops at the short page")
    func threePageWalk() {
        let pageSize = 300
        var items: [Row] = []
        var nextStart = 0
        var total: Int? = 650
        var reachedEnd = false
        var requests: [Int] = []

        // Page 1: ids 0..<300
        requests.append(nextStart)
        var page = (0..<300).map { Row(id: "\($0)") }
        OffsetPagination.appendUnique(page, to: &items)
        nextStart = OffsetPagination.nextStart(start: nextStart, received: page.count)
        reachedEnd = OffsetPagination.reachedEnd(received: page.count, pageSize: pageSize, nextStart: nextStart, total: total)
        #expect(reachedEnd == false)

        // Page 2: the server repeats id 299 (an item was inserted mid-scroll)
        // and returns 299 new ids (300..<599) for a full 300-record page.
        requests.append(nextStart)
        page = [Row(id: "299")] + (300..<599).map { Row(id: "\($0)") }
        let added = OffsetPagination.appendUnique(page, to: &items)
        #expect(added == 299)
        nextStart = OffsetPagination.nextStart(start: nextStart, received: page.count)
        reachedEnd = OffsetPagination.reachedEnd(received: page.count, pageSize: pageSize, nextStart: nextStart, total: total)
        #expect(nextStart == 600)
        #expect(reachedEnd == false)

        // Page 3: ids 600..<650, a short page.
        requests.append(nextStart)
        page = (600..<650).map { Row(id: "\($0)") }
        OffsetPagination.appendUnique(page, to: &items)
        nextStart = OffsetPagination.nextStart(start: nextStart, received: page.count)
        reachedEnd = OffsetPagination.reachedEnd(received: page.count, pageSize: pageSize, nextStart: nextStart, total: total)
        #expect(reachedEnd == true)
        #expect(requests == [0, 300, 600])
        #expect(Set(items.map(\.id)).count == items.count)
        #expect(items.count == 649)
        #expect(items.last?.id == "649")
    }
}
