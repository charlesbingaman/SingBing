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
        #expect(matches[0].missing.map(\.shown) == ["Pier · Somebody Else", "Pier · The Lanterns"], "Another artist or another length is another recording")

        let list = try await place.library.createPlaylist(named: matches[0].list.name, with: matches[0].found)
        let entries = try await place.library.entries(of: list.id)
        try await place.library.remove([entries[0].id], from: list.id)
        #expect(try await place.library.entries(of: list.id).count == 3)
        #expect(try place.state() == before, "The music folder is as it was")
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
        #expect(try await titles(place.library, match) == ["Harbor/Pier", "Live/Pier", "Brass/Sleet"])
        #expect(match.missing.map(\.shown) == ["nothing", "Nobody - Nothing"])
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
}
