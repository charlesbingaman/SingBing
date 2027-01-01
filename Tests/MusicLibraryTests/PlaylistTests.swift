import Foundation
import Shared
import Testing
@testable import MusicLibrary

@Suite struct PlaylistTests {
    /// Five songs, a to e, in their order.
    private func five() async throws -> (Place, [TrackID]) {
        let place = try await Place()
        for name in ["a", "b", "c", "d", "e"] { try place.wav("S/\(name).wav", seconds: 0.1) }
        try await place.library.scan()
        return (place, try await place.library.tracks().map(\.id))
    }
    private func titles(_ library: Library, _ id: PlaylistID) async throws -> String { try await library.entries(of: id).map(\.track.title).joined() }

    @Test func songsAreAddedMovedAndRemoved() async throws {
        let (place, songs) = try await five(), library = place.library
        let before = try place.state()
        let list = try await library.createPlaylist(named: "  Beach\n day ", with: [songs[0], songs[1], songs[2]])
        #expect(list.name == "Beach day" && list.trackCount == 3 && abs(list.seconds - 0.3) < 0.01)
        var e = try await library.entries(of: list.id)
        try await library.add([songs[3], songs[0]], to: list.id, before: e[1].id)
        #expect(try await titles(library, list.id) == "adabc", "The same song may be in it twice")
        e = try await library.entries(of: list.id)
        try await library.move([e[0].id, e[3].id], in: list.id, before: nil)
        #expect(try await titles(library, list.id) == "dacab")
        try await library.move([e[4].id, e[2].id], in: list.id, before: e[2].id)
        #expect(try await titles(library, list.id) == "dacab", "Dropped on itself: they stay together before the next one")
        try await library.remove([e[2].id], from: list.id)
        #expect(try await titles(library, list.id) == "dcab")
        #expect(try place.state() == before, "The music folder is as it was")
    }

    @Test func everyChangeCanBeUndone() async throws {
        let (place, songs) = try await five(), library = place.library
        let one = try await library.createPlaylist(named: "One", with: songs), two = try await library.createPlaylist(named: "Two"), three = try await library.createPlaylist(named: "Three")
        func names() async throws -> [String] { try await library.playlists().map(\.name) }
        let entries = try await library.entries(of: one.id)

        let removed = try await library.remove([entries[1].id, entries[3].id], from: one.id)
        #expect(try await titles(library, one.id) == "ace")
        let redo = try #require(try await library.restore(removed))
        #expect(try await library.entries(of: one.id).map(\.id) == entries.map(\.id))
        try await library.restore(redo)
        #expect(try await titles(library, one.id) == "ace")

        let moved = try await library.move(three.id, before: one.id)
        #expect(try await names() == ["Three", "One", "Two"])
        try await library.restore(moved)
        #expect(try await names() == ["One", "Two", "Three"])

        let gone = try await library.delete(one.id)
        #expect(try await names() == ["Two", "Three"])
        #expect(try await library.restore(gone) == nil)
        #expect(try await names() == ["One", "Two", "Three"])
        #expect(try await titles(library, one.id) == "ace")

        let renamed = try await library.rename(two.id, to: "Zwei")
        #expect(try await library.search("zw").playlists.map(\.id) == [two.id])
        try await library.restore(renamed)
        #expect(try await names() == ["One", "Two", "Three"])
    }

    @Test func playlistsOutliveFilesAndRestarts() async throws {
        let (place, songs) = try await five(), library = place.library
        let list = try await library.createPlaylist(named: "Keep", with: songs)
        let away = place.base.appending(path: "b.wav")
        try FileManager.default.moveItem(at: place.url("S/b.wav"), to: away)
        try place.rename("S/d.wav", "S/x.wav")
        try await library.scan()
        #expect(try await titles(library, list.id) == "acxe")
        // Reordering leaves the hidden song in the list.
        let shown = try await library.entries(of: list.id)
        try await library.move([shown[3].id], in: list.id, before: shown[0].id)
        try FileManager.default.moveItem(at: away, to: place.url("S/b.wav"))
        try await library.scan()
        #expect(try await titles(library, list.id) == "eabcx")

        let again = try Library(storage: place.storage)
        #expect(try await again.playlists().map(\.name) == ["Keep"])
        #expect(try await again.entries(of: list.id).count == 5)
    }

    @Test func whatIsNotThereIsAnErrorNotACrash() async throws {
        let (place, _) = try await five(), library = place.library
        await #expect(throws: LibraryError.noPlaylist) { try await library.rename(PlaylistID(), to: "x") }
        let list = try await library.createPlaylist(named: "", with: [TrackID()])
        #expect(list.name == "Playlist" && list.trackCount == 0 && list.covers.isEmpty)
        try await library.move([99, 100], in: list.id, before: 7)
        #expect(try await library.entries(of: list.id).isEmpty)
    }
}
