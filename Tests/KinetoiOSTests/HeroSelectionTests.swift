import Foundation
import Testing

// This bundle compiles Sources/HeroSelection.swift and Sources/Jellyfin/JFModels.swift
// directly (no app host), so the models are visible without importing a module.

/// Pure hero-picking rules used by the home screen.
@Suite("HeroSelection")
struct HeroSelectionTests {

    private func item(_ id: String, _ type: String = "Movie") -> JFItem {
        let json = #"{"Id":"\#(id)","Name":"\#(id)","Type":"\#(type)"}"#
        return try! JSONDecoder().decode(JFItem.self, from: Data(json.utf8))
    }

    @Test("two libraries each get a slot and fill the limit in round-robin order")
    func twoLibrariesRoundRobin() {
        let movies = (1...5).map { item("m\($0)", "Movie") }
        let series = (1...5).map { item("s\($0)", "Series") }
        let picked = HeroSelection.select(perLibrary: [movies, series], resumeBySeries: [:], limit: 5)
        #expect(picked.map(\.id) == ["m1", "s1", "m2", "s2", "m3"])
    }

    @Test("a single library keeps its server order up to the limit")
    func singleLibraryKeepsOrder() {
        let movies = (1...6).map { item("m\($0)") }
        let picked = HeroSelection.select(perLibrary: [movies], resumeBySeries: [:], limit: 5)
        #expect(picked.map(\.id) == ["m1", "m2", "m3", "m4", "m5"])
    }

    @Test("a resumable title is preferred within its own library")
    func resumePreferredWithinLibrary() {
        let movies = (1...3).map { item("m\($0)") }
        let series = [item("s1", "Series")]
        let resume = ["m3": item("ep-1", "Episode")]
        let picked = HeroSelection.select(perLibrary: [movies, series], resumeBySeries: resume, limit: 5)
        #expect(picked.map(\.id) == ["m3", "s1", "m1", "m2"])
    }

    @Test("non film/TV entries are filtered out and duplicates collapse")
    func filtersAndDedupes() {
        let movies = [item("ep", "Episode"), item("m1"), item("m1")]
        let series = [item("s1", "Series"), item("m1"), item("s1")]
        let picked = HeroSelection.select(perLibrary: [movies, series], resumeBySeries: [:], limit: 5)
        #expect(picked.map(\.id) == ["m1", "s1"])
    }

    @Test("duplicate ids across libraries are kept once without consuming a slot")
    func crossLibraryDuplicates() {
        let first = [item("x"), item("a2")]
        let second = [item("x"), item("b2")]
        let picked = HeroSelection.select(perLibrary: [first, second], resumeBySeries: [:], limit: 5)
        #expect(picked.map(\.id) == ["x", "a2", "b2"])
    }

    @Test("empty input and zero limit return nothing")
    func emptyInputs() {
        #expect(HeroSelection.select(perLibrary: [], resumeBySeries: [:], limit: 5).isEmpty)
        #expect(HeroSelection.select(perLibrary: [[]], resumeBySeries: [:], limit: 5).isEmpty)
        let movies = [item("m1")]
        #expect(HeroSelection.select(perLibrary: [movies], resumeBySeries: [:], limit: 0).isEmpty)
    }

    @Test("a library with only non film/TV items is skipped")
    func libraryWithoutFilmTVIsSkipped() {
        let music = [item("album", "MusicAlbum")]
        let movies = [item("m1")]
        let picked = HeroSelection.select(perLibrary: [music, movies], resumeBySeries: [:], limit: 5)
        #expect(picked.map(\.id) == ["m1"])
    }
}
