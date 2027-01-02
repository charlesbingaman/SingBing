import Foundation
import Shared
import Testing
@testable import MusicLibrary

/// Songs that are played from Apple's catalog. Invented names only.
@Suite struct CatalogSongsTests {
    private func song(_ title: String, number: Int = 1) -> PlaylistFile.Song {
        .catalog(title: title, artist: "Mara Flint & Oda", album: "Kites", albumArtist: "Mara Flint", seconds: 200, genre: "Folk", composer: "M. Flint", year: 2019, number: number, disc: 1)
    }

    @Test func theyHaveAPlaceButAreNotListed() async throws {
        let place = try await Place(), library = place.library, before = try place.state()
        let songs = [song("Updraft", number: 3), song("Tailwind"), song("Updraft", number: 3)]
        let tracks = try await library.takeIn(songs)
        #expect(tracks.map(\.title) == ["Updraft", "Tailwind", "Updraft"] && tracks[0].id == tracks[2].id)
        let one = try #require(tracks.first)
        #expect(one.isStream && one.access == .protected && one.number == 3 && one.year == 2019 && one.shownAlbumArtist == "Mara Flint" && one.genre == "Folk" && one.seconds == 200)
        #expect(try await library.takeIn(songs).map(\.id) == tracks.map(\.id), "The same again")
        #expect(try await library.streams().count == 2)
        #expect(try await library.tracks().isEmpty)
        #expect(try await library.albums().isEmpty)
        #expect(try await library.artists().isEmpty)
        // A play alone doesn't make it one of the person's songs.
        try await library.recordPlay(one.id)
        #expect(try await library.search("updraft").tracks.isEmpty)
        #expect(try place.state() == before, "The music folder is as it was")
    }

    @Test func aFavoriteOrAPlaylistSongIsFound() async throws {
        let place = try await Place(), library = place.library
        defer { withExtendedLifetime(place) {} }
        let tracks = try await library.takeIn([song("Updraft"), song("Tailwind"), song("Downdraft")])
        try await library.setFavorite([tracks[0].id], true)
        try await library.takeIn("Dawn", key: "id 1", items: [.stream(song("Tailwind"))])
        let found = try await library.search("kites").tracks.map(\.id)
        #expect(Set(found) == Set(tracks.prefix(2).map(\.id)))
        try await library.setFavorite([tracks[0].id], false)
        #expect(try await library.search("updraft").tracks.isEmpty)
    }
}
