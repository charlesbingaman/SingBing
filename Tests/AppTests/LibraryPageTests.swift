import AppKit
import AppSecurity
import MusicLibrary
import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// The library's pages in a real view that is on no screen: where a list was left, what a click on a row does, and the
/// arrow keys among covers. Beside the drags, because all of them use the one app there is.
extension DragTests {
    /// The page's own list, which is the tallest one that is wide.
    private func list(_ hand: Hand) throws -> NSScrollView {
        func deep(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(deep) }
        return try #require(deep(hand.view).filter { $0.frame.width > 600 }.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
    }
    private func depth(_ hand: Hand) throws -> Double { try list(hand).contentView.bounds.minY }
    private func expect(_ hand: Hand, at y: Double, line: SourceLocation = #_sourceLocation) throws {
        let now = try depth(hand)
        #expect(abs(now - y) < 1, "\(now)", sourceLocation: line)
    }
    private func scroll(_ hand: Hand, to y: Double) async throws {
        let list = try list(hand)
        list.contentView.scroll(to: CGPoint(x: 0, y: y)); list.reflectScrolledClipView(list.contentView)
        try await hand.settle(0.4)
        #expect(abs(list.contentView.bounds.minY - y) < 1)
    }

    @Test func listsAreWhereTheyWereLeft() async throws {
        let app = try await AppTests.app(), choices = app.settings.choices
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let titles = try await app.library.tracks(sort: .title).prefix(40)
        let made = try await app.library.createPlaylist(named: "Long Walk", with: titles.map(\.id))
        app.perform(.showLibrary); app.open(.section(.songs))
        let hand = Hand(app, CGSize(width: 1400, height: 800)), sort = app.browser.sort
        defer { hand.close(); app.browser.sort = sort; app.settings.choices = choices; app.perform(.showLibrary) }
        try await hand.settle(1)
        try await scroll(hand, to: 1500)
        // To an album and back.
        app.open(.album(album.id)); try await hand.settle(0.8)
        // A page that is new begins at its top.
        try expect(hand, at: 0)
        try await scroll(hand, to: 120)
        app.browser.back(); try await hand.settle(0.8)
        try expect(hand, at: 1500)
        app.browser.forward(); try await hand.settle(0.8)
        try expect(hand, at: 120)
        app.browser.back(); try await hand.settle(0.8)
        // To another page and back.
        app.perform(.showNowPlaying); try await hand.settle(0.8)
        app.perform(.showLibrary); try await hand.settle(0.8)
        try expect(hand, at: 1500)
        // Another order begins at its top, and the old one is still where it was.
        app.browser.sort = .length; try await hand.settle(0.8)
        try expect(hand, at: 0)
        app.browser.sort = sort; try await hand.settle(0.8)
        try expect(hand, at: 1500)
        // The thumb still moves it.
        let here = try list(hand), box = here.convert(here.bounds, to: nil)
        try await scroll(hand, to: 300)
        let thumb = CGPoint(x: box.maxX - 4, y: 800 - box.maxY + 60)
        try await hand.pull(from: thumb, to: CGPoint(x: thumb.x, y: thumb.y + 150)); try await hand.drop()
        let pulled = try depth(hand); #expect(pulled > 700, "\(pulled)")

        // Covers, and a playlist, which is another kind of list.
        app.open(.section(.albums)); try await hand.settle(0.8)
        try await scroll(hand, to: 260)
        app.open(.playlist(made.id)); try await hand.settle(0.8)
        try expect(hand, at: 0)
        try await scroll(hand, to: 900)
        app.open(.section(.albums)); try await hand.settle(0.8)
        try expect(hand, at: 260)
        app.open(.playlist(made.id)); try await hand.settle(0.8)
        try expect(hand, at: 900)
        app.delete(made)
    }

    @Test func aClickOnThePlayingSongPausesIt() async throws {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.perform(.showLibrary); app.open(.album(album.id))
        app.play(songs, from: source, at: 0)
        let hand = Hand(app), row = CGPoint(x: 950, y: 452)
        defer { app.player.pause(); hand.close() }
        try await hand.settle(2.5)
        try await hand.click(row)
        let item = app.player.queue.current?.id
        #expect(app.player.queue.current?.track == songs[4].id && app.player.isPlaying)
        #expect(app.spokenState(of: songs[4]) == "Playing" && app.spokenState(of: songs[3]).isEmpty)
        try await hand.click(row)
        #expect(!app.player.isPlaying && app.player.queue.current?.id == item && app.spokenState(of: songs[4]) == "Paused")
        try await hand.click(row)
        #expect(app.player.isPlaying && app.player.queue.current?.id == item, "It goes on and doesn't start again")
        // The keyboard begins at the song that was clicked, and Return does the same as a click.
        #expect(app.picks.step(1, extends: false) && app.picks.cursor == songs[4].id)
        #expect(app.picks.play() && !app.player.isPlaying && app.player.queue.current?.id == item)
        #expect(app.picks.step(1, extends: false) && app.picks.play() && app.player.queue.current?.track == songs[5].id)
        try hand.picture("library-playing-row")
    }

    @Test func aSongThatCannotPlaySaysWhy() async throws {
        let app = try await AppTests.app()
        var odd = Track(path: "odd.ape", title: "Tin Whistle")
        odd.access = .unsupported
        let source = QueueSource(kind: .songs, name: "Songs"), current = app.player.queue.current?.id
        let hand = Hand(SongRow(track: odd, style: .cover) { [odd] in app.play([odd], from: source, at: 0) }.environment(app).frame(width: 700, height: 200).allowsWindowActivationEvents(true), CGSize(width: 700, height: 200))
        defer { hand.close() }
        try await hand.settle(0.5)
        try await hand.click(CGPoint(x: 300, y: 100))
        #expect(app.notice?.text.contains("can't play this kind of file: Tin Whistle") == true)
        #expect(app.player.queue.current?.id == current)
        #expect(app.spokenState(of: odd) == "Can't be played on this Mac")
    }

    @Test func arrowKeysWalkOnThePages() async throws {
        let app = try await AppTests.app(), choices = app.settings.choices
        app.perform(.showLibrary); app.open(.section(.albums))
        let hand = Hand(app, CGSize(width: 1400, height: 800))
        defer { hand.close(); app.settings.choices = choices; app.open(.section(.albums)) }
        app.settings.choices.albumView = .grid
        try await hand.settle(1)
        guard case .albums(let all) = app.browser.content else { Issue.record("No albums"); return }
        #expect(app.tiles.cursor == nil)
        _ = app.tiles.step(.down); _ = app.tiles.step(.down)
        let beside = try #require(all.firstIndex { .album($0.id) == app.tiles.cursor })
        #expect(beside > 1, "A step down goes to the next row")
        try await hand.settle(0.5)
        try hand.picture("library-tiles-ring")
        for _ in 0..<10 { _ = app.tiles.step(.down) }
        try await hand.settle(0.6)
        #expect(app.tiles.cursor == all.last.map { .album($0.id) })
        #expect(try depth(hand) > 100, "The page follows")
        #expect(app.tiles.openCursor())
        try await hand.settle(0.8)
        #expect(app.browser.place == all.last.map { .album($0.id) } && app.tiles.cursor == nil)
        #expect(app.picks.step(1, extends: false), "There the arrow keys are for the songs")
        app.browser.back()
        app.settings.choices.albumView = .list
        try await hand.settle(0.8)
        #expect(app.tiles.cursor == all.last.map { .album($0.id) }, "Back to where Return was pressed")
        app.tiles.clear()
        _ = app.tiles.step(.down); _ = app.tiles.step(.down)
        #expect(app.tiles.cursor == .album(all[1].id))
        for section in [LibrarySection.artists, .genres, .composers] {
            app.open(.section(section)); try await hand.settle(0.8)
            #expect(app.tiles.cursor == nil && app.tiles.step(.down), "\(section)")
            try await hand.settle(0.3)
            if section == .artists { _ = app.tiles.step(.right); try await hand.settle(0.3); try hand.picture("library-artists-ring") }
            #expect(app.tiles.openCursor()); try await hand.settle(0.6)
            if case .section = app.browser.place { Issue.record("\(section) didn't open") }
        }
    }

    /// Playlists in the top bar and the word beside a playlist's name lead to the page with all of them.
    @Test func playlistsHaveAPageOfTheirOwn() async throws {
        let app = try await AppTests.app(), choices = app.settings.choices, songs = try await app.library.tracks(sort: .title)
        var made: [Playlist] = []
        for i in 0..<24 { made.append(try await app.library.createPlaylist(named: "Porch \(i + 10)", with: songs.dropFirst(i).prefix(i % 5 * 3).map(\.id))) }
        try await AppTests.until("the lists") { app.browser.playlists.count >= 24 }
        app.settings.choices.albumView = .grid
        app.perform(.showLibrary)
        let hand = Hand(app, CGSize(width: 1400, height: 800)), sort = app.browser.listSort
        defer { hand.close(); app.browser.listSort = sort; app.settings.choices = choices; for one in made { app.delete(one) }; app.perform(.showLibrary); app.open(.section(.albums)) }
        try await hand.settle(0.8)
        app.perform(.showPlaylists); try await hand.settle(0.8)
        #expect(app.page == .playlists && app.browser.path == [.playlists])
        try hand.picture("playlists-page")
        try await scroll(hand, to: 300)
        app.open(.playlist(made[7].id)); try await hand.settle(0.8)
        #expect(app.page == .playlists && app.browser.path == [.playlists, .playlist(made[7].id)])
        try hand.picture("playlists-inside")
        // The top bar, although Playlists is already chosen there.
        try await hand.click(Self.tab); try await hand.settle(0.6)
        #expect(app.browser.path == [.playlists])
        try expect(hand, at: 300)
        // The same place is no second step on the way back.
        try await hand.click(Self.tab); try await hand.settle(0.4)
        app.perform(.goBack); #expect(app.browser.place == .playlist(made[7].id))
        app.browser.back(to: 0); try await hand.settle(0.8)
        #expect(app.browser.place == .playlists && app.page == .playlists)
        try expect(hand, at: 300)
        // Another order begins at its top.
        app.browser.listSort = .songs; try await hand.settle(0.8)
        try expect(hand, at: 0)
        let sorted = PlaylistsSort.songs.sorted(app.browser.playlists)
        #expect(zip(sorted, sorted.dropFirst()).allSatisfy { $0.trackCount >= $1.trackCount })
        _ = app.tiles.step(.down); #expect(app.tiles.cursor == .playlist(sorted[0].id))
        try await hand.settle(0.3); try hand.picture("playlists-ring")
        #expect(app.tiles.openCursor()); try await hand.settle(0.6)
        // From inside a playlist that goes away, the page with the others is next.
        let open = try #require(app.browser.openPlaylist)
        let list = try #require(app.browser.playlists.first { $0.id == open })
        app.leave(list.id); #expect(app.browser.path == [.playlists])
        app.settings.choices.albumView = .list; try await hand.settle(0.8); try hand.picture("playlists-list")
        // The library doesn't keep a playlist.
        app.perform(.showLibrary); #expect(app.browser.path == [.section(.albums)])
    }
    /// The middle of Playlists in the top bar.
    private static let tab = CGPoint(x: 226, y: 35)

    /// What an older version kept, and the page to start with.
    @Test func playlistsAfterARestart() async throws {
        let app = try await AppTests.app(), id = PlaylistID()
        var last = LastPlace(); (last.page, last.path) = (.playlists, [.playlist(id)])
        func path(_ start: Page? = nil) -> [Place] { Browser(app.library, last: last, start: start).path }
        #expect(path() == [.playlists, .playlist(id)], "It goes on in the one that was open")
        #expect(path(.playlists) == [.playlists])
        #expect(path(.library) == [.section(.albums)])
        last.path = [.section(.songs)]
        #expect(path() == [.playlists] && path(.library) == [.section(.songs)])
        let old = Data(#"{"page":"library","path":[{"section":{"_0":"songs"}}],"sort":"title","isDescending":false,"albumSort":"artist"}"#.utf8)
        #expect(try JSONDecoder().decode(LastPlace.self, from: old).listSort == nil, "An older file can still be read")
    }

    @Test func favoritesAreAddedAndRemoved() async throws {
        let app = try await AppTests.app(), all = try await app.library.tracks(sort: .title), two = [all[30].id, all[31].id]
        app.perform(.showLibrary); app.open(.section(.favorites))
        let hand = Hand(app)
        defer { hand.close(); app.open(.section(.albums)) }
        try await hand.settle(0.8)
        try hand.picture("library-favorites-empty")
        #expect(app.favoriteItem([two[0]]).title == "Add to Favorites" && app.favoriteItem(two).title == "Add 2 Songs to Favorites")
        app.setFavorites(two, true)
        try await AppTests.until("the favorites") { app.picks.favorites.isSuperset(of: two) }
        try await hand.settle(0.5)
        #expect(app.favoriteItem([two[0]]).title == "Remove from Favorites" && app.favoriteItem(two).title == "Remove 2 Songs from Favorites")
        #expect(app.favoriteItem(two + [all[32].id]).title == "Add 3 Songs to Favorites", "Only if all of them are there")
        try hand.picture("library-favorites")
        // The heart of the playing song goes along.
        app.play([all[30]], from: QueueSource(kind: .songs, name: "Songs")); app.player.pause()
        try await AppTests.until("the heart") { app.now.track?.id == two[0] && app.now.isFavorite }
        app.setFavorites(two, false)
        #expect(!app.now.isFavorite)
        try await AppTests.until("no favorites") { app.picks.favorites.isDisjoint(with: two) }
    }

    @Test func theWayBackHasNames() async throws {
        let app = try await AppTests.app(), album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        app.perform(.showLibrary); app.open(.section(.albums)); app.open(.album(album.id)); app.open(.artist(album.artist))
        let hand = Hand(app, CGSize(width: 1400, height: 800))
        defer { hand.close(); app.open(.section(.albums)) }
        try await hand.settle(0.8)
        #expect(app.picks.titles[album.id] == album.title)
        try hand.picture("library-crumbs")
        app.open(.section(.songs)); try await hand.settle(0.8)
        // The ring comes with the arrow keys and not with the mouse.
        _ = app.picks.step(1, extends: false); _ = app.picks.step(1, extends: false); try await hand.settle(0.4)
        #expect(app.picks.isByKeys)
        hand.send(.mouseMoved, CGPoint(x: 600, y: 400)); try await hand.settle(0.3)
        try hand.picture("library-songs")
        app.picks.stand(on: try #require(app.picks.cursor))
        #expect(!app.picks.isByKeys && app.picks.cursor == nil)
        let list = try #require(app.browser.playlists.first { !$0.isAppleMusic && $0.trackCount > 2 })
        app.open(.playlist(list.id)); try await hand.settle(0.8)
        hand.send(.mouseMoved, CGPoint(x: 600, y: 480)); try await hand.settle(0.3)
        try hand.picture("library-playlist")
    }

    /// What is seen before the library was read, and where nothing is.
    @Test func waitingAndNothing() async throws {
        let app = try await AppTests.app()
        let hand = Hand(LoadingRows().padding(24).background(.black), CGSize(width: 900, height: 500))
        defer { hand.close() }
        try await hand.settle(0.1); try hand.picture("library-loading-first")
        try await hand.settle(0.9); try hand.picture("library-loading")
        let gone = Place.album(AlbumID(artist: "Nobody", album: "Nowhere"))
        app.perform(.showLibrary); app.open(gone)
        let page = Hand(app, CGSize(width: 1400, height: 800))
        defer { page.close(); app.open(.section(.albums)) }
        try await page.settle(0.8); try page.picture("library-gone")
    }
}
