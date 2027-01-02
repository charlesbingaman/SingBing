import Foundation
import Shared
import Testing
import TestSupport
@testable import MusicLibrary

/// Invented songs, and files such as the Music app and other players write.
@Suite struct ImportTests {
    private func place() async throws -> Place {
        let place = try await Place()
        try await place.m4a("Own/Lanterns/Harbor/01 Pier.m4a", .init(title: "Pier", artist: "The Lanterns", album: "Harbor", number: 1), seconds: 1)
        try await place.m4a("Own/Lanterns/Harbor/02 Tide (feat. Ada Quill).m4a", .init(title: "Tide (feat. Ada Quill)", artist: "The Lanterns", album: "Harbor", number: 2), seconds: 1)
        try await place.m4a("Own/Lanterns/Live/01 Pier.m4a", .init(title: "Pier", artist: "The Lanterns", album: "Live", number: 1), seconds: 9)
        try place.write("Apple Music/Vane/Brass/01 Hail.m4p")
        try place.write("Apple Music/Vane/Brass/02 Sleet.m4p")
        // One album of both kinds.
        try await place.m4a("Apple Music/Vane/Brass/03 Thaw.m4a", .init(title: "Thaw", artist: "Vane", album: "Brass", number: 3), seconds: 1)
        try await place.library.scan()
        return place
    }

    private func xml(_ place: Place, _ tracks: [[String: Any]], _ playlists: [[String: Any]]) throws -> URL {
        let url = place.base.appending(path: "Library.xml")
        let all: [String: Any] = ["Tracks": Dictionary(uniqueKeysWithValues: tracks.map { ("\($0["Track ID"]!)", $0) }), "Playlists": playlists]
        try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0).write(to: url)
        return url
    }
    private func items(_ ids: Int...) -> [[String: Any]] { ids.map { ["Track ID": $0] } }
    private func titles(_ library: Library, _ match: PlaylistMatch) async throws -> [String] { try await library.tracks(ids: match.found).map { $0.album + "/" + $0.title } }

    @Test func aLibraryOfTheMusicApp() async throws {
        let place = try await place(), before = try place.state()
        let url = try xml(place, [
            ["Track ID": 1, "Name": "Something else", "Location": "file:///Users/someone/Old%20Music/Apple%20Music/Vane/Brass/01%20Hail.m4p"],
            ["Track ID": 2, "Name": "Pier", "Artist": "The Lanterns", "Album": "Live", "Total Time": 9000],
            ["Track ID": 3, "Name": "Tide", "Artist": "Lanterns feat. Ada Quill", "Album Artist": "The Lanterns", "Album": "Harbor - Single", "Total Time": 1400],
            ["Track ID": 4, "Name": "Pier", "Artist": "Somebody Else", "Total Time": 1000, "Track Type": "Remote", "Apple Music": true],
            ["Track ID": 5, "Name": "Pier", "Artist": "The Lanterns", "Album": "Remixes", "Total Time": 300_000],
        ], [
            ["Name": "Library", "Master": true, "Visible": false, "Playlist Items": items(1, 2, 3)],
            ["Name": "Music", "Distinguished Kind": 4, "Music": true, "Playlist Items": items(1, 2)],
            ["Name": "Folder", "Folder": true, "Playlist Items": items(1, 2)],
            ["Name": "Empty"],
            ["Name": "Evening\u{202E}", "Playlist Items": items(3, 1, 4, 2, 1, 5, 99)],
            ["Name": "Recent", "Smart Info": Data([1]), "Distinguished Kind": 44, "Playlist Items": items(2)],
        ])
        let file = try PlaylistFile(url)
        #expect(file.lists.map(\.name) == ["Evening", "Recent"])
        #expect(file.lists[1].isSmart && file.lists[1].isBuiltIn && !file.lists[0].isSmart && !file.lists[0].isBuiltIn)
        let matches = try await place.library.match(file.lists)
        #expect(try await titles(place.library, matches[0]) == ["Harbor/Tide (feat. Ada Quill)", "Brass/Hail", "Live/Pier", "Brass/Hail"], "In order, and twice if it is there twice")
        let streams = matches[0].items.compactMap { if case .stream(let song) = $0 { song.shown + " · " + song.album } else { nil } }
        #expect(streams == ["Pier · Somebody Else · ", "Pier · The Lanterns · Remixes"], "Another artist or another length is another recording")
        #expect(matches[0].missing.isEmpty)

        let library = place.library, key = try #require(matches[0].list.key)
        let list = try await library.takeIn(matches[0].list.name, key: key, items: matches[0].items)
        #expect(list.isAppleMusic && list.trackCount == 6)
        // It can be shown and sorted, but not edited.
        let entry = try await library.entries(of: list.id)[0].id, own = matches[1].found
        await #expect(throws: LibraryError.readOnlyPlaylist) { try await library.remove([entry], from: list.id) }
        await #expect(throws: LibraryError.readOnlyPlaylist) { try await library.add(own, to: list.id) }
        await #expect(throws: LibraryError.readOnlyPlaylist) { try await library.move([entry], in: list.id, before: nil) }
        await #expect(throws: LibraryError.readOnlyPlaylist) { try await library.rename(list.id, to: "x") }
        try await library.sort(list.id, by: .title, descending: false)
        #expect(try await library.entries(of: list.id).map(\.track.title) == ["Hail", "Hail", "Pier", "Pier", "Pier", "Tide (feat. Ada Quill)"])
        // Importing again brings what is new, and keeps how it is sorted.
        let again = try await library.takeIn("Night", key: key, items: own.map { .file($0) })
        #expect(again.id == list.id && again.name == "Night" && again.trackCount == 1 && again.sort == .title)
        #expect(try await library.playlists().count == 1)
        // Deleting and bringing back leaves it what it was.
        try await library.restore(try await library.delete(list.id))
        #expect(try await library.playlists().map { $0.isAppleMusic && $0.sort == .title } == [true])
        #expect(try place.state() == before, "The music folder is as it was")
    }

    /// Songs of an Apple Music playlist without a file are whole songs there, and nowhere else in the library.
    @Test func songsWithoutAFile() async throws {
        let place = try await place(), library = place.library, before = try await library.tracks().map(\.id), albums = try await library.albums()
        func song(_ id: Int, _ name: String, _ more: [String: Any] = [:]) -> [String: Any] {
            ["Track ID": id, "Name": name, "Artist": "Mara Flint", "Album": "Kites", "Total Time": 200_000, "Apple Music": true, "Track Type": "Remote"].merging(more) { $1 }
        }
        let url = try xml(place, [
            song(1, "Updraft", ["Year": 2011, "Genre": "Folk", "Composer": "Ida Moss", "Track Number": 3]), song(2, "Updraft"), song(3, "Kite Film", ["Has Video": true]), song(4, "Memo", ["Artist": ""]),
            ["Track ID": 5, "Name": "Pier", "Artist": "The Lanterns", "Album": "Live", "Total Time": 9000], song(6, "Squall", ["Artist": "Vane", "Album": "Brass"]),
        ], [["Name": "A", "Playlist Items": items(1, 5, 3, 4, 6)], ["Name": "B", "Playlist Items": items(2)]])
        let matches = try await library.match(try PlaylistFile(url).lists)
        #expect(matches[0].missing.map(\.title) == ["Kite Film", "Memo"], "A video and a song without an artist can't be looked up")
        var lists: [Playlist] = []
        for one in matches { lists.append(try await library.takeIn(one.list.name, key: try #require(one.list.key), items: one.items)) }
        let a = try await library.entries(of: lists[0].id).map(\.track), b = try await library.entries(of: lists[1].id).map(\.track)
        #expect(a.map(\.title) == ["Updraft", "Pier", "Squall"] && a.map(\.isStream) == [true, false, true])
        #expect(a[0].id == b[0].id, "The same song in every playlist")
        #expect(a[0].access == .protected && a[0].seconds == 200 && a[0].year == 2011 && a[0].composer == "Ida Moss" && a[0].number == 3)
        #expect(try await library.tracks().map(\.id) == before)
        #expect(try await library.albums() == albums)
        #expect(try await library.search("updraft flint").tracks.map(\.id) == [a[0].id])
        await #expect(throws: LibraryError.onlyAppleMusic) { try await library.createPlaylist(named: "Mine", with: [a[0].id]) }

        // They stay through a scan, and through a correction, which makes all lists anew.
        try await library.setFavorite([a[0].id], true)
        try await library.setCovers([a[0].id: CoverID("kites"), a[1].id: CoverID("wrong")])
        try await library.scan()
        var new = Correction(origin: .person)
        new.genre = "Ballad"
        try await library.correct([a[2].id: new])
        let after = try await library.entries(of: lists[0].id).map(\.track)
        #expect(after.map(\.id) == a.map(\.id) && after[2].genre == "Ballad" && after[0].cover == CoverID("kites") && after[1].cover == a[1].cover)
        #expect(try await library.tracks(TrackFilter(favoritesOnly: true)).map(\.id) == [a[0].id])
        #expect(try await library.tracks().map(\.id) == before)

        // Importing again doubles nothing. Once the file is here, it takes the song's place.
        try await place.m4a("Own/Flint/Kites/03 Updraft.m4a", .init(title: "Updraft", artist: "Mara Flint", album: "Kites", number: 3), seconds: 1)
        try await library.scan()
        let again = try await library.match(try PlaylistFile(url).lists)
        for one in again { try await library.takeIn(one.list.name, key: try #require(one.list.key), items: one.items) }
        #expect(try await library.playlists().map(\.trackCount) == [3, 1])
        #expect(try await library.streams().count == 2)
        #expect(try await library.entries(of: lists[0].id).map(\.track.isStream) == [false, false, true])
    }

    /// A playlist that came from a file is found again when Apple Music itself names it.
    @Test func listsWithoutAFileMeetTheirOldSelves() async throws {
        let place = try await place(), library = place.library, song = PlaylistFile.Song.streamed(title: "Updraft", artist: "Mara Flint", album: "Kites", seconds: 200)
        for (name, key) in [("Dawn", "id FEDCBA9876543210"), ("Dusk", "id 00000000000000AB"), ("Twin", "id 01"), ("Twin", "id 02")] { try await library.takeIn(name, key: key, items: [.stream(song)]) }
        let known = try await library.playlists()
        func key(_ id: String, _ name: String, only: Bool = true) -> String? { PlaylistFile.List(id: id, name: name, songs: [song], isOnlyOfItsName: only, known: known).key }
        #expect(key("171", "Renamed") == "id 00000000000000AB" && key(String(Int64(bitPattern: 0xFEDCBA9876543210)), "Dawn") == "id FEDCBA9876543210")
        #expect(key("p.x1", "Dusk") == "id 00000000000000AB", "By its name")
        #expect(key("p.x2", "Twin") == "id p.x2" && key("p.x3", "Dusk", only: false) == "id p.x3" && key("p.x4", "New") == "id p.x4", "Never by a name that two have")
        #expect(try await library.streams().count == 1)
    }

    @Test func controlCharactersAreRepaired() async throws {
        let place = try await place()
        let url = try xml(place, [["Track ID": 1, "Name": "Pier QQ & Co", "Artist": "The Lanterns"]], [["Name": "One", "Playlist Items": items(1)]])
        let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "QQ", with: "\u{3}&#x1;&#2;")
        try Data(text.utf8).write(to: url)
        #expect(try PlaylistFile(url).lists.first?.songs.first?.title == "Pier & Co")
    }

    @Test func otherPlayers() async throws {
        let place = try await place(), url = place.base.appending(path: "Night.m3u8")
        try Data("""
            \u{FEFF}#EXTM3U\r
            #EXTINF:1,The Lanterns - Pier\r
            ..\\Lanterns\\Harbor\\gone.mp3\r
            #EXTINF:9,Pier - The Lanterns\r
            /gone.mp3\r
            Vane/Brass/../../nothing.mp3\r
            Somewhere/Apple Music/Vane/Brass/02 Sleet.m4p\r
            #EXTINF:10,Nobody - Nothing\r
            https://example.com/stream\r
            """.utf8).write(to: url)
        let file = try PlaylistFile(url)
        #expect(file.lists.map(\.name) == ["Night"])
        let match = try #require(try await place.library.match(file.lists).first)
        #expect(try await titles(place.library, match) == ["Harbor/Pier", "Live/Pier"])
        #expect(match.list.key == nil && match.leftOut.count == 1, "It becomes one of the person's own, so the Apple Music download stays out")
        #expect(match.missing.map(\.shown) == ["nothing", "Nobody - Nothing"])
    }

    @Test func ownPlaylistsHoldOwnFiles() async throws {
        let place = try await place(), library = place.library
        let own = try await library.tracks(TrackFilter(origin: .local), sort: .title).map(\.id), apple = try await library.tracks(TrackFilter(origin: .appleMusic)).map(\.id)
        let list = try await library.createPlaylist(named: "Mine", with: own + apple)
        #expect(list.trackCount == 4 && !list.isAppleMusic)
        await #expect(throws: LibraryError.onlyAppleMusic) { try await library.add(apple, to: list.id) }
        await #expect(throws: LibraryError.onlyAppleMusic) { try await library.createPlaylist(named: "Theirs", with: apple) }
        #expect(try await library.playlists().count == 1)
    }

    @Test func sortingLeavesTheOrderAlone() async throws {
        let place = try await place(), library = place.library
        let all = try await library.tracks(TrackFilter(origin: .local)), ids = [3, 0, 2, 1].map { all[$0].id }
        let list = try await library.createPlaylist(named: "Mine", with: ids)
        for sort in PlaylistSort.allCases {
            try await library.sort(list.id, by: sort, descending: false)
            let up = try await library.entries(of: list.id).map(\.track)
            #expect(Set(up.map(\.id)) == Set(ids))
            try await library.sort(list.id, by: sort, descending: true)
            let down = try await library.entries(of: list.id).map(\.track)
            if sort == .length { #expect(up.map(\.seconds) == down.map(\.seconds).reversed()) }
            if sort == .title { #expect(up.map(\.title) == down.map(\.title).reversed()) }
            if sort == .order { #expect(up.map(\.id) == ids && down.map(\.id) == ids.reversed()) }
        }
        let now = try #require(try await library.playlist(list.id))
        #expect(now.sort == .length && now.isDescending && now.changed == list.changed, "Remembered, and not a change to the playlist")
        try await library.sort(list.id, by: .order, descending: false)
        #expect(try await library.entries(of: list.id).map(\.track.id) == ids)
    }

    @Test func whatIsNoPlaylistSaysSo() async throws {
        let place = try await place(), url = place.base.appending(path: "a.xml")
        #expect(throws: PlaylistFile.Problem.unreadable) { try PlaylistFile(url) }
        for text in ["", "hello", "<plist><dict>", "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict/></plist>"] {
            try Data(text.utf8).write(to: url)
            #expect(throws: PlaylistFile.Problem.unreadable) { try PlaylistFile(url) }
        }
        #expect(throws: PlaylistFile.Problem.noPlaylists) { try PlaylistFile(try xml(place, [], [["Name": "x", "Playlist Items": "odd"]])) }
    }

    @Test func libraryShowsOneOriginOrBoth() async throws {
        let place = try await place(), library = place.library
        func count(_ origin: TrackOrigin) async throws -> [Int] {
            let filter = TrackFilter(origin: origin)
            return [try await library.tracks(filter).count, try await library.albums(filter).count, try await library.artists(origin: origin).count]
        }
        #expect(try await count(.all) == [6, 3, 2])
        #expect(try await count(.local) == [4, 3, 2])
        #expect(try await count(.appleMusic) == [2, 1, 1])
        #expect(try await count(.all) == [6, 3, 2], "What was asked before doesn't stick")
        let brass = try #require(try await library.albums(TrackFilter(origin: .appleMusic)).first)
        #expect(brass.title == "Brass" && brass.trackCount == 2 && brass.openCount == 0)
        #expect(try await library.album(brass.id, origin: .local)?.trackCount == 1)
        #expect(try await library.album(brass.id)?.trackCount == 3)
        #expect(try await library.artists(origin: .appleMusic).map(\.trackCount) == [2])
    }

    /// An older SingBing refuses an upgraded library, so the one from before is kept beside it.
    @Test func upgradingKeepsTheOldLibrary() throws {
        let folder = try Songs.folder(), file = folder.appending(path: "library.sqlite").path(percentEncoded: false)
        do {
            let old = try Database(path: file)
            for step in Database.steps.prefix(2) { try old.script(step) }
            try old.script("PRAGMA user_version=2")
            try old.run("INSERT INTO playlists(uuid, name, position, created, changed) VALUES('a', 'Evening', 0, 0, 0)")
        }
        try Database(path: file).migrate()
        let copy = try Database(path: folder.appending(path: "library-before-3.sqlite").path(percentEncoded: false))
        #expect(try copy.rows("PRAGMA user_version") { $0.int(0) } == [2])
        #expect(try copy.rows("SELECT name FROM playlists") { $0.string(0) } == ["Evening"])
    }
}
