import Foundation
import Shared
import Testing
@testable import Playback

/// Invented names only.
@Suite struct CatalogFindsTests {
    func song(_ id: String, _ title: String = "", artist: String = "The Inventions", album: String = "Paper Boats", seconds: Double = 200) -> CatalogTrack {
        CatalogTrack(CatalogSong(id: id, title: title.isEmpty ? "Song \(id)" : title, artist: artist, album: album, seconds: seconds))
    }
    func file(_ title: String, artist: String = "The Inventions", album: String = "Paper Boats", seconds: Double = 200, access: Track.Access = .open) -> Track {
        var track = Track(path: title + ".m4a", access: access, title: title)
        (track.artist, track.album, track.seconds) = (artist, album, seconds)
        return track
    }
    var finds: CatalogFinds {
        var finds = CatalogFinds()
        finds.songs = (1...5).map { song("\($0)") }
        finds.albums = [CatalogAlbum(id: "1", title: "Paper Boats", artist: "The Inventions"), CatalogAlbum(id: "2", title: "Glass", artist: "The Inventions")]
        finds.artists = [CatalogArtist(id: "1", name: "The Inventions")]
        finds.lists = (1...4).map { CatalogList(id: "\($0)", name: "List \($0)") }
        return finds
    }

    @Test func theBestComesFirstAndOnlyOnce() {
        var finds = finds
        finds.best = .artist(finds.artists[0])
        #expect(finds.brief { _ in false }.map(\.id) == ["artist 1", "song 1", "song 2", "song 3", "album 1", "list 1"])
        finds.best = .song(finds.songs[1])
        #expect(finds.brief { _ in false }.map(\.id) == ["song 2", "song 1", "song 3", "song 4", "album 1", "artist 1"])
    }
    @Test func whatIsHereMakesRoom() {
        let brief = finds.brief { $0.id == "song 2" || $0.kind == .albums }
        #expect(brief.map(\.id) == ["song 1", "song 3", "song 4", "artist 1", "list 1", "list 2"])
        #expect(CatalogFinds().brief { _ in false }.isEmpty)
    }
    @Test func aLongListGrowsWithoutDoubles() {
        var all = finds
        var more = CatalogFinds()
        more.songs = [song("5"), song("6")]
        all.append(more)
        #expect(all.songs.map(\.id) == ["1", "2", "3", "4", "5", "6"] && all.count(.songs) == 6 && all.count(.lists) == 4)
    }
    @Test func ownedSongs() {
        let download = file("Harbor", access: .protected), own = file("harbor", seconds: 201)
        var stream = Track(path: Track.streamPrefix + "x", access: .protected, title: "Lantern")
        (stream.artist, stream.album) = ("The Inventions", "Paper Boats")
        let owned = OwnedSongs([download, own, stream, file("Tide", album: "Live in the Shed")])
        #expect(owned.track(for: song("1", "Harbor").song) != nil)
        #expect(owned.track(for: song("1", "Harbor", artist: "Somebody Else").song) == nil)
        #expect(owned.track(for: song("1", "Harbor", seconds: 320).song) == nil)
        // On another album, or only streamed before.
        #expect(owned.track(for: song("1", "Tide").song) == nil)
        #expect(owned.track(for: song("1", "Lantern").song) == nil)
        var album = CatalogAlbum(id: "1", title: "Paper Boats", artist: "The Inventions")
        album.count = 2
        #expect(owned.has(album))
        album.count = 12
        #expect(!owned.has(album))
    }
    @Test func whyThereIsNoAnswer() {
        #expect(CatalogTrouble(URLError(.notConnectedToInternet)) == .offline)
        #expect(CatalogTrouble(NSError(domain: "Other", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.timedOut) as NSError])) == .offline)
        #expect(CatalogTrouble(URLError(.badServerResponse)) == .noAnswer && CatalogTrouble(CatalogTrouble.notFound) == .notFound)
    }

    // MARK: The rest of an album that comes later

    let source = QueueSource(kind: .album, name: "Paper Boats")
    @Test func theAlbumFollowsWithoutAStepOfItsOwn() {
        let tracks = (1...5).map { file("Song \($0)") }, other = file("Other")
        var queue = PlayQueue(seed: 1)
        queue.play([tracks[2]], from: source)
        let playing = queue.current?.id, edits = queue.edits
        queue.playLast([other])
        let isDone = queue.complete(with: tracks, at: 2)
        #expect(isDone)
        #expect(queue.current?.id == playing && queue.edits == edits + 1)
        #expect(queue.rest.map(\.track) == [tracks[3].id, tracks[4].id, other.id])
        let again = queue.complete(with: tracks, at: 2)
        #expect(!again)
    }
    @Test func aRepeatedAlbumStartsAtItsTop() {
        let tracks = (1...3).map { file("Song \($0)") }
        var queue = PlayQueue(seed: 1)
        queue.repeatMode = .all
        queue.play([tracks[1]], from: source)
        queue.complete(with: tracks, at: 1)
        let heard = (0..<3).map { _ in queue.next(); return queue.current?.track }
        #expect(heard == [tracks[2].id, tracks[0].id, tracks[1].id])
    }
    @Test func shuffledTheWholeAlbumFollows() {
        let tracks = (1...6).map { file("Song \($0)") }
        var queue = PlayQueue(seed: 3)
        queue.setShuffle(.songs)
        queue.play([tracks[3]], from: source)
        queue.complete(with: tracks, at: 3)
        #expect(Set(queue.rest.map(\.track)) == Set(tracks.map(\.id)).subtracting([tracks[3].id]))
        queue.setShuffle(.off)
        #expect(queue.rest.map(\.track) == [tracks[4].id, tracks[5].id])
    }
    @Test func aSongThatPlaysElsewhereIsLeftAlone() {
        let tracks = (1...3).map { file("Song \($0)") }
        var queue = PlayQueue(seed: 1)
        queue.play([tracks[0]], from: source)
        queue.play([file("Other")], from: source)
        let before = queue.state
        let isDone = queue.complete(with: tracks, at: 0)
        #expect(!isDone && queue.state == before)
    }
}
