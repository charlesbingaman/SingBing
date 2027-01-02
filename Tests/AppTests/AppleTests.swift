import AppKit
import LivingColor
import MusicLibrary
import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// Apple's catalog with invented music. It never makes a sound and never uses the internet.
@MainActor final class PretendApple: CatalogSearching, CatalogEngine {
    var permission = CatalogPermission.allowed
    var hasSubscription = true
    /// What the next answers are instead: an error for each.
    var faults: [CatalogTrouble] = []
    var asked: [String] = []
    var known: [TrackID: CatalogSong] = [:]
    /// Answers wait while this is set.
    var isSlow = false

    static let artists = ["Velvet Meridian", "Cinder & Lace", "The Long Weekend", "Ida Quill", "Marble Radio", "North of Nine", "Paper Lanterns"]
    static func picture(_ n: Int) -> CatalogPicture { CatalogPicture(small: URL(string: "https://pictures.test/\(n)/small")!, large: URL(string: "https://pictures.test/\(n)/large")!) }
    static func song(_ n: Int, album: Int = 1) -> CatalogTrack {
        let names = ["Glass Harbor", "Slow Arithmetic", "Copper Wire", "Every Window Lit", "The Tide Table", "Understudy", "Salt and Static", "Second Hand Sun", "A Map of Here", "Low Ceiling"]
        var song = CatalogTrack(CatalogSong(id: "\(album)-\(n)", title: names[(n + album * 3) % names.count], artist: artists[album % artists.count], album: albumName(album), seconds: 180 + Double(n * 13 % 90)))
        (song.albumArtist, song.year, song.number, song.disc, song.genre) = (artists[album % artists.count], 2012 + album % 12, n + 1, 1, "Alternative")
        (song.isExplicit, song.canPlay, song.picture) = (n == 2, n != 4, picture(album))
        return song
    }
    static func albumName(_ n: Int) -> String { ["Night Ferry", "Tall Grass", "Weather Permitting", "Blue Hour Radio", "Small Hours", "Open Water", "Kites at Dusk"][n % 7] + (n > 6 ? " \(n / 7 + 1)" : "") }
    static func album(_ n: Int) -> CatalogAlbum {
        var album = CatalogAlbum(id: "\(n)", title: albumName(n), artist: artists[n % artists.count])
        (album.year, album.count, album.picture, album.isSingle) = (2012 + n % 12, 9, picture(n), false)
        return album
    }
    static func artist(_ n: Int) -> CatalogArtist { var artist = CatalogArtist(id: "\(n)", name: artists[n % artists.count]); artist.picture = picture(n + 20); return artist }
    static func list(_ n: Int) -> CatalogList {
        var list = CatalogList(id: "\(n)", name: ["Harbor Lights", "Songs for Rain", "Morning Ferry", "Glass and Wire"][n % 4] + (n > 3 ? " \(n)" : ""))
        (list.curator, list.picture, list.about) = ("SingBing Test Desk", picture(n + 40), "Invented songs for a quiet evening by the water, in an order that nobody has thought about for very long.")
        return list
    }

    func askPermission() async -> CatalogPermission { permission = .allowed; return permission }
    func canPlay() async throws -> Bool { hasSubscription }
    private func answer() async throws {
        while isSlow { try await Task.sleep(for: .milliseconds(10)) }
        if !faults.isEmpty { throw faults.removeFirst() }
    }
    func finds(for words: String, _ kinds: Set<CatalogKind>, from offset: Int, limit: Int) async throws -> CatalogFinds {
        asked.append(words + (offset > 0 ? " from \(offset)" : ""))
        try await answer()
        var finds = CatalogFinds()
        guard !words.contains("zzz") else { return finds }
        let range = offset..<min(offset + limit, 40)
        guard !range.isEmpty else { return finds }
        if kinds.contains(.songs) { finds.songs = range.map { Self.song($0 % 9, album: $0 / 9 + 1) } }
        if kinds.contains(.albums) { finds.albums = range.map { Self.album($0 + 1) } }
        if kinds.contains(.artists) { finds.artists = range.prefix(7).map(Self.artist) }
        if kinds.contains(.lists) { finds.lists = range.map(Self.list) }
        if offset == 0 { finds.best = .album(Self.album(1)) }
        return finds
    }
    func page(of album: CatalogAlbum) async throws -> CatalogAlbumPage {
        asked.append("album \(album.title)")
        try await answer()
        let n = Int(album.id.isEmpty ? String(album.song?.split(separator: "-").first ?? "1") : album.id) ?? 1
        return CatalogAlbumPage(album: Self.album(n), artist: Self.artist(n), songs: (0..<9).map { Self.song($0, album: n) })
    }
    func page(of artist: CatalogArtist, whole: Bool) async throws -> CatalogArtistPage {
        try await answer()
        var page = CatalogArtistPage(artist: artist, top: (0..<9).map { Self.song($0, album: 2) }, albums: (1...(whole ? 7 : 5)).map(Self.album), singles: (8...10).map(Self.album))
        page.hasMore = !whole
        return page
    }
    func page(of list: CatalogList) async throws -> CatalogListPage {
        try await answer()
        return CatalogListPage(list: list, songs: (0..<20).map { Self.song($0 % 9, album: $0 / 9 + 1) })
    }
    func know(_ songs: [TrackID: CatalogSong]) { known.merge(songs) { $1 } }
    func known(_ track: TrackID) -> CatalogSong? { known[track] }

    // The player's half
    var onChange: (@MainActor () -> Void)?
    var heard: String?
    var seconds = 0.0
    var isPlaying = false
    var isAsking: Bool { false }
    var isReady: Bool { true }
    var fault: CatalogFault?
    func find(_ track: Track) async throws -> CatalogSong? { if let fault { throw fault }; return known[track.id] }
    func load(_ song: CatalogSong, at seconds: Double) async throws -> String { (heard, self.seconds) = (song.id, seconds); return song.id }
    func follow(with song: CatalogSong?) async throws -> String? { song?.id }
    func play() async throws { isPlaying = true; onChange?() }
    func pause() { isPlaying = false; onChange?() }
    func seek(to seconds: Double) { self.seconds = seconds }
    func stop() { (isPlaying, heard) = (false, nil) }

    /// Generated pictures, in place of Apple's covers.
    static func paint(_ app: AppModel) {
        for n in 0..<90 {
            let side = 240, context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let hue = Double(n * 47 % 100) / 100
            context.setFillColor(NSColor(hue: hue, saturation: 0.6, brightness: 0.35, alpha: 1).cgColor); context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            for ring in 0..<5 {
                context.setFillColor(NSColor(hue: (hue + Double(ring) * 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.45 + Double(ring) * 0.1, alpha: 1).cgColor)
                let size = Double(side) * (0.95 - Double(ring) * 0.18); context.fillEllipse(in: CGRect(x: Double(n * 31 % 90), y: Double(n * 17 % 70), width: size, height: size))
            }
            let image = context.makeImage()!, picture = picture(n)
            app.pictures.keep(image, for: picture.small); app.pictures.keep(image, for: picture.large)
        }
    }
}

extension OneApp {
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct AppleTests {
    private func make() async throws -> (AppModel, PretendApple) {
        let pretend = PretendApple(), app = try await AppTests.makeApp(pretend: pretend)
        (app.apple.pause, app.apple.waits) = (.milliseconds(1), [.milliseconds(5), .milliseconds(5)])
        PretendApple.paint(app)
        return (app, pretend)
    }
    private func until(_ what: String, _ isTrue: () -> Bool) async throws { try await AppTests.until(what, seconds: 10, isTrue) }

    @Test func whatIsAskedFor() {
        #expect(AppleMusic.words(" harbor ") == "harbor" && AppleMusic.words("Artist Friends") == "Artist Friends")
        for text in ["", "a", " b ", "> strip left", "artist:quill", "blue Genre:folk"] { #expect(AppleMusic.words(text) == nil, "\(text)") }
    }

    @Test func searching() async throws {
        let (app, pretend) = try await make(), apple: AppleMusic = app.apple
        await apple.look(for: "harbor")
        #expect(apple.state == .ready && apple.findsFor == "harbor" && apple.finds.songs.count == 25)
        #expect(apple.brief(besides: []).map(\.kind) == [.albums, .songs, .songs, .songs, .albums, .artists])
        // A song that stands above isn't shown again.
        let song = PretendApple.song(0)
        var own = Track(path: "a.m4a", access: .open, title: song.song.title.uppercased())
        (own.artist, own.album) = (song.song.artist, song.song.album)
        #expect(!apple.brief(besides: [own]).contains(.song(song)))
        // Known words aren't asked for twice, and the last words win.
        await apple.look(for: "quill"); await apple.look(for: "harbor")
        #expect(pretend.asked == ["harbor", "quill"] && apple.findsFor == "harbor")
        pretend.isSlow = true
        let old = Task<Void, Never> { await apple.look(for: "har") }
        try await until("the question") { pretend.asked.last == "har" }
        #expect(apple.state == .asking && apple.findsFor == "harbor", "The old rows stay")
        old.cancel(); pretend.isSlow = false
        await apple.look(for: "harbor li"); await old.value
        #expect(apple.findsFor == "harbor li")
        await apple.look(for: "a")
        #expect(apple.state == .idle && apple.finds.isEmpty)
    }

    @Test func whenItCannot() async throws {
        let (app, pretend) = try await make(), apple: AppleMusic = app.apple
        pretend.faults = [.noAnswer, .noAnswer]
        await apple.look(for: "harbor")
        #expect(apple.state == .ready && pretend.asked.count == 3, "Asked again by itself")
        pretend.faults = [.noAnswer, .noAnswer, .noAnswer]
        await apple.look(for: "quill")
        #expect(apple.state == .failed(isLast: true))
        pretend.faults = [.offline]
        await apple.look(for: "tide")
        #expect(apple.state == .offline && apple.finds.isEmpty)
        let attempt = apple.attempt
        apple.netChanged(isOut: true); await apple.look(for: "tides")
        #expect(pretend.asked.last == "tide", "Without internet it isn't even asked")
        apple.netChanged(isOut: false)
        #expect(apple.attempt == attempt + 1)
        pretend.permission = .notAsked
        await apple.look(for: "tides")
        #expect(apple.state == .notAsked)
        await apple.allow()
        #expect(apple.attempt == attempt + 2)
        await apple.look(for: "tides")
        #expect(apple.state == .ready)
        // Everything else works as before.
        #expect(try await app.library.search("a").tracks.isEmpty == false)
    }

    @Test func aSongPlaysAndItsAlbumFollows() async throws {
        let (app, pretend) = try await make(), apple: AppleMusic = app.apple, song = PretendApple.song(2)
        apple.play(song)
        try await until("the album") { app.player.queue.rest.count == 5 }
        let now = try #require(app.player.current)
        #expect(now.title == song.song.title && now.isStream && now.album == "Tall Grass" && apple.isNow(song))
        // The fifth can't be streamed.
        #expect(app.player.queue.rest.compactMap { app.index[$0.track]?.number } == [4, 6, 7, 8, 9])
        #expect(pretend.known[now.id]?.id == song.id)
        try await until("the sound") { pretend.heard == song.id && pretend.isPlaying && apple.starting == nil }
        // Songs of the album that come later get the cover that the first one has.
        let first = PretendApple.song(0, album: 5), rest = (1..<4).map { PretendApple.song($0, album: 5) }, cover = CoverID("pretend")
        try await app.library.setCovers([#require(await apple.takeIn([first]).first).id: cover])
        let later = await apple.takeIn(rest).map(\.id)
        try await until("the covers") { later.allSatisfy { app.index[$0]?.cover == cover } }
        // It isn't in the library.
        #expect(try await app.library.tracks().count == 76)
        #expect(try await app.library.search("Tall Grass").tracks.isEmpty)
    }

    /// Own songs and streamed ones in one queue, and the internet goes away.
    @Test func aMixedQueueWithoutTheInternet() async throws {
        let (app, pretend) = try await make(), apple: AppleMusic = app.apple
        let own = try await app.library.tracks(sort: .title), streams = await apple.takeIn([PretendApple.song(0), PretendApple.song(1)])
        app.play(streams + own.prefix(2), from: QueueSource(kind: .songs, name: "Songs"))
        try await until("the sound") { pretend.isPlaying }
        pretend.fault = .offline
        app.player.next()
        try await until("the own song") { app.player.current?.id == own[0].id }
        app.player.pause()
        try await until("the notice") { app.notice?.text == "Apple Music needs the internet. Playing the next song on this Mac." }
        // With nothing else to play, it waits and can be tried again.
        app.play(streams, from: QueueSource(kind: .songs, name: "Songs"))
        try await until("the stop") { !app.player.isPlaying && app.notice?.action?.title == "Try again" }
        #expect(app.player.current?.id == streams[0].id && app.notice?.text == "Apple Music needs the internet")
        pretend.fault = nil
        app.pressNotice()
        try await until("the sound") { pretend.isPlaying && app.player.isPlaying && app.player.current?.id == streams[0].id }
        app.player.pause()
    }

    /// Its album isn't in the library, so it leads to Apple's page, and back to where the page was left.
    @Test func aStreamedSongLeadsToItsPages() async throws {
        let (app, _) = try await make(), apple: AppleMusic = app.apple
        let one = try #require(await apple.takeIn([PretendApple.song(0)]).first)
        app.play([one], from: QueueSource(kind: .album, name: one.album, key: one.albumID.value))
        app.player.pause()
        try await until("the song") { app.now.track?.id == one.id }
        #expect(app.now.hasAlbumPage && app.now.hasArtistPage && !app.now.albumIsHere && app.commandContext.hasAlbum)
        app.perform(.goToAlbum)
        try await until("the album") { if case .apple(.album(let album)) = app.browser.place { album.title == one.album } else { false } }
        app.perform(.goToArtist)
        try await until("the artist") { if case .apple(.artist(let artist)) = app.browser.place { artist.name == one.artist } else { false } }
        // What was played from a page of Apple Music leads back to it.
        apple.play((0..<3).map { PretendApple.song($0) }, at: 0, from: AppleMusic.source(PretendApple.list(2)))
        try await until("the playlist") { app.player.queue.source?.name == PretendApple.list(2).name }
        app.player.pause()
        guard case .apple(.list(let list))? = app.playingFrom else { Issue.record("\(String(describing: app.playingFrom))"); return }
        #expect(list.id == PretendApple.list(2).id)
    }

    @Test func queueing() async throws {
        let (app, _) = try await make(), apple: AppleMusic = app.apple
        let own = try await app.library.tracks(sort: .title)
        app.play(Array(own.prefix(3)), from: QueueSource(kind: .songs, name: "Songs")); app.player.pause()
        apple.use(.song(PretendApple.song(1)), .next)
        try await until("Up Next") { app.player.queue.upNext.count == 1 }
        apple.use(.album(PretendApple.album(3)), .last)
        try await until("the album") { app.player.queue.rest.count == 10 }
        #expect(app.player.current?.id == own[0].id)
        // A song that is here already plays from this Mac.
        var mine = CatalogTrack(CatalogSong(id: "x", title: own[5].title, artist: own[5].artist, album: own[5].album, seconds: own[5].seconds))
        mine.albumArtist = own[5].shownAlbumArtist
        #expect(await apple.takeIn([mine]).map(\.id) == [own[5].id])
        // Without a subscription only that one can be played.
        let (other, pretend) = try await make()
        pretend.hasSubscription = false
        await other.apple.look(for: "harbor")
        try await until("the answer") { !other.apple.hasSubscription }
        #expect(!other.apple.canPlay(PretendApple.song(1)) && other.apple.canPlay(mine))
        other.apple.use(.album(PretendApple.album(3)), .play)
        try await Task.sleep(for: .milliseconds(200))
        #expect(other.player.queue.current == nil)
    }

    /// The library fills the panel, and its foot says that there is more below.
    @Test func theWayDown() async throws {
        let (app, pretend) = try await make()
        func shown(_ name: String, in app: AppModel, _ body: (DragTests.Hand) async throws -> Void) async throws {
            // Without motion, because nothing moves while the Mac's screen is off.
            let hand = DragTests.Hand(ZStack { Color.black; SearchPanel(text: "ma") }.environment(app).environment(\.scheme, app.now.scheme).environment(\._accessibilityReduceMotion, true), CGSize(width: 900, height: 900))
            defer { hand.close() }
            app.windowSize = CGSize(width: 1728, height: 1080)
            try await hand.settle(1)
            try hand.picture("apple-foot-" + name)
            try await body(hand)
            try hand.picture("apple-foot-" + name + "-after")
        }
        pretend.isSlow = true; try await shown("asking", in: app) { _ in }; pretend.isSlow = false
        func press(_ hand: DragTests.Hand, _ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags) throws -> Bool {
            hand.window.performKeyEquivalent(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: hand.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
        }
        try await shown("click", in: app) { hand in
            // The pill is at the left of the foot, which is the panel's last 48 points.
            try await hand.click(CGPoint(x: 186, y: 815)); try await hand.settle(0.8)
            // Return opens what was chosen: the album that Apple puts first.
            app.panel = .search
            #expect(try press(hand, 36, "\r", .command))
            try await until("its album") { app.player.queue.upNext.count == 8 }
            #expect(app.player.queue.upNext.allSatisfy { app.index[$0.track]?.album == PretendApple.albumName(1) })
        }
        try await shown("key", in: app) { hand in
            #expect(try press(hand, 125, "\u{F701}", [.command, .numericPad, .function]))
            try await hand.settle(0.8)
        }
        // Without permission it leads to the button, and only the button asks.
        do {
            let (app, pretend) = try await make()
            pretend.permission = .notAsked
            try await shown("allow", in: app) { hand in
                #expect(app.apple.state == .notAsked)
                #expect(try press(hand, 125, "\u{F701}", [.command, .numericPad, .function]))
                try await hand.settle(0.8)
                #expect(pretend.permission == .notAsked)
                try hand.picture("apple-foot-allow-focus")
                hand.window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: hand.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
                try await until("the results") { pretend.permission == .allowed && app.apple.state == .ready }
                try await hand.settle(0.5)
            }
        }
    }

    @Test func places() async throws {
        let (app, _) = try await make()
        // An artist's page begins with the first albums, and then has all of them.
        let artist = ApplePlace.artist(PretendApple.artist(2)), first = try await app.apple.page(artist)
        guard case .artist(let some) = first, case .artist(let all)? = await app.apple.rest(of: first, at: artist) else { Issue.record("No artist"); return }
        #expect(some.albums.count == 5 && all.albums.count == 7 && app.apple.ready(artist) == .artist(all))
        #expect(await app.apple.rest(of: .artist(all), at: artist) == nil)
        let place = Place.apple(.album(PretendApple.album(2)))
        #expect(try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(place)) == place)
        app.open(.section(.albums)); app.open(.apple(.results("harbor"))); app.open(place)
        #expect(app.browser.place == place)
        app.goBack(); app.goBack()
        #expect(app.browser.place == .section(.albums))
        app.goForward()
        #expect(app.browser.place == .apple(.results("harbor")))
    }

    /// What happens when things overlap.
    @Test func oneAfterTheOther() async throws {
        let (app, pretend) = try await make(), apple: AppleMusic = app.apple
        let album = try #require(try await app.library.albums().first { $0.trackCount > 4 }), (own, source) = try #require(await app.songs(in: .album(album.id)))
        // An album that Apple takes long for doesn't push aside what was chosen meanwhile.
        pretend.isSlow = true
        apple.use(.album(PretendApple.album(3)), .play)
        try await until("the question") { pretend.asked.contains("album " + PretendApple.albumName(3)) }
        app.play(own, from: source, at: 0)
        pretend.isSlow = false
        try await until("the album") { apple.ready(.album(PretendApple.album(3))) != nil }
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.player.current?.id == own[0].id && app.player.queue.source == source)
        // The page and Command+K ask at the same time, and each gets its own answer.
        async let page = apple.look(for: "harbor"); async let panel = apple.look(for: "zzz")
        let (harbor, nothing) = await (page, panel)
        #expect(harbor?.songs.count == 25 && nothing?.isEmpty == true)
        pretend.faults = Array(repeating: .noAnswer, count: 9)
        #expect(await apple.look(for: "never") == nil)
        pretend.faults = []
        // A subscription that came later counts.
        pretend.hasSubscription = false
        let (late, other) = try await make()
        other.hasSubscription = false; await late.apple.look(for: "harbor"); #expect(!late.apple.hasSubscription)
        other.hasSubscription = true; await late.apple.look(for: "quill"); #expect(late.apple.hasSubscription)
        // The arrow keys get past a song that a playlist has twice.
        let twice = [1, 2, 1, 3].map { PretendApple.song($0) }, shown = zip(twice, AppleSongs.repeats(twice)).map { $0.shown($1) }
        #expect(Set(shown.map(\.id)).count == 4 && shown[0].id == twice[0].shown().id)
        var played: Int?
        app.picks.offer(shown) { played = $0 }
        for _ in 0..<4 { _ = app.picks.step(1, extends: false) }
        #expect(app.picks.play() && played == 3)
    }

    /// Songs from Apple Music among those of the library: in the queue, in playlists, at the equalizer and in the small window.
    @Test func amongTheOthers() async throws {
        let (app, _) = try await make(), big = CGSize(width: 1728, height: 1080)
        func draw(_ name: String) async throws { app.windowSize = big; try await AppTests.draw(RootView().environment(app), "apple-with-" + name, big) }
        let album = try #require(try await app.library.albums().first { $0.trackCount > 4 }), (own, source) = try #require(await app.songs(in: .album(album.id)))
        app.play(own, from: source, at: 0)
        #expect(!app.equalizer.isLocked)
        // A song and an album, one to each lane, and then a song from one lane into the other.
        app.apple.use(.song(PretendApple.song(1)), .next)
        try await until("the song") { app.player.queue.upNext.count == 1 }
        app.apple.use(.album(PretendApple.album(2)), .last)
        try await until("the album") { app.player.queue.rest.count == own.count - 1 + 8 }
        let moved = try #require(app.player.queue.rest.last), before = try #require(app.player.queue.rest.first)
        app.change { $0.move([moved.id], to: .rest, before: before.id, position: $1) }
        app.change { $0.move([before.id], to: .upNext, before: nil, position: $1) }
        #expect(app.player.queue.rest.first?.id == moved.id && app.player.queue.upNext.map { app.index[$0.track]?.isStream } == [true, false])
        app.undo(); app.undo()
        #expect(app.player.queue.rest.last?.id == moved.id && app.player.queue.upNext.count == 1)
        if !app.queueIsShown { app.perform(.toggleQueue) }
        try await draw("own-playing")
        // Its turn: the equalizer rests, the page of the album is Apple's, and Back leads home again.
        app.perform(.next)
        try await until("the song from Apple") { app.player.current?.isStream == true && app.equalizer.isLocked }
        app.perform(.showNowPlaying); try await draw("now-playing")
        app.perform(.equalizer); try await draw("equalizer")
        try await AppTests.draw(MiniPlayer().environment(app), "apple-with-mini", CGSize(width: 400, height: 132))
        app.perform(.equalizer)
        app.perform(.karaoke); try await draw("karaoke"); app.perform(.karaoke)
        app.perform(.insideTheSong); #expect(app.songView == nil && app.notice?.text.hasPrefix("Apple Music songs can't be opened") == true)
        // Inside an own song when Apple's turn comes.
        app.player.seek(to: 0); app.perform(.previous); try await until("the own song") { app.player.current?.isStream == false }
        app.perform(.insideTheSong); #expect(app.songView == .inside)
        app.perform(.next); try await until("Apple's again") { app.player.current?.isStream == true }
        try await until("the reason") { app.stage.shop.state == .apple }
        try await draw("inside"); app.leaveSongView()
        #expect(app.songView == nil)
        let here = (app.page, app.browser.place), song = try #require(app.player.current)
        app.apple.openAlbum(of: song)
        try await until("its album") { if case .apple(.album) = app.browser.place { app.page == .library } else { false } }
        app.goBack()
        #expect(app.page == here.0 && app.browser.place == here.1, "\(app.page) \(app.browser.place)")
        app.goForward()
        #expect(app.page == .library && app.browser.place != here.1)
        // The next of the library's own wakes the equalizer.
        app.perform(.next)
        try await until("the library's own song") { app.player.current?.isStream == false && !app.equalizer.isLocked }
        // A playlist of one's own takes only one's own songs, and says so.
        let list = try await app.library.createPlaylist(named: "Ferry")
        #expect(!app.add([song.id], to: list) && app.notice?.text.hasPrefix("Your playlists are for songs you own") == true)
        // A menu in the search closes it, as the keys do.
        var hasLeft = 0
        for item in app.menu(of: .song(PretendApple.song(3)), leave: { hasLeft += 1 }) where item.title.hasPrefix("Add to") { item.action() }
        #expect(hasLeft == 2)
        #expect(app.add([song.id, own[0].id], to: list))
        try await until("the one song") { app.browser.playlists.contains { $0.id == list.id && $0.trackCount > 0 } }
        #expect(try await app.library.entries(of: list.id).map(\.track.id) == [own[0].id])
    }

    /// The search in its states, over songs with different colors.
    @Test func picturesOfTheSearch() async throws {
        guard ProcessInfo.processInfo.environment["SINGBING_PICTURES"] != nil else { return }
        let (app, pretend) = try await make()
        app.windowSize = CGSize(width: 1728, height: 1080)
        func show(_ name: String, _ text: String, _ scheme: Scheme? = nil, _ size: CGSize = CGSize(width: 900, height: 840), _ body: (DragTests.Hand) async throws -> Void = { _ in }) async throws {
            let hand = DragTests.Hand(ZStack(alignment: .top) { Color(white: 0.06); SearchPanel(text: text).padding(.top, 40) }.environment(app).environment(\.scheme, scheme ?? app.now.scheme).environment(\.appearsActive, true).environment(\._accessibilityReduceMotion, true), size)
            defer { hand.close() }
            try await hand.settle(1.2)
            try await body(hand)
            try hand.picture("search-" + name)
        }
        func key(_ hand: DragTests.Hand, _ code: UInt16, _ text: String) throws {
            hand.window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0, windowNumber: hand.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
        }
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 }), songs = try await app.library.tracks(sort: .title)
        try await show("nothing-played", "")
        var queue = PlayQueue()
        queue.play(Array(songs.prefix(14)), from: QueueSource(kind: .songs, name: "Many"), startingAt: 0, position: 0)
        app.player.edit { old, _ in old = queue; for _ in 0..<8 { _ = old.next() } }
        try await show("empty", "")
        try await show("empty-along", "") { hand in try key(hand, 124, "\u{F703}"); try await hand.settle(0.3) }
        try await show("letter", "m")
        try await show("song", songs[3].title)
        try await show("album", album.title)
        try await show("artist", album.artist)
        try await show("row", "ma") { hand in for _ in 0..<2 { try key(hand, 125, "\u{F701}"); try await hand.settle(0.3) } }
        try await show("scrolled", "ma") { hand in for _ in 0..<9 { try key(hand, 125, "\u{F701}"); try await hand.settle(0.2) } }
        try await show("apple", "harbor")
        try await show("commands", "> s")
        try await show("none", "zzz")
        try await show("narrow", "ma", nil, CGSize(width: 560, height: 840)) { hand in app.windowSize = CGSize(width: 560, height: 840); try await hand.settle(0.5) }
        app.windowSize = CGSize(width: 1728, height: 1080)
        pretend.isSlow = true; try await show("waiting", "weather"); pretend.isSlow = false
        pretend.permission = .refused; try await show("refused", "night"); pretend.permission = .allowed
        func scheme(_ ground: SIMD3<Float>, _ one: SIMD3<Float>, _ two: SIMD3<Float>, _ accent: SIMD3<Float>) -> Scheme { var new = Scheme.resting; (new.ground, new.field1, new.field2, new.accent) = (ground, one, two, accent); return new }
        try await show("dark", "ma", scheme([0.03, 0.03, 0.05], [0.14, 0.16, 0.25], [0.2, 0.12, 0.18], [0.72, 0.78, 0.95]))
        try await show("bright", "ma", scheme([0.28, 0.25, 0.2], [0.95, 0.88, 0.6], [0.75, 0.9, 0.95], [1, 0.95, 0.75]))
        try await show("saturated", "ma", scheme([0.2, 0.02, 0.1], [0.9, 0.05, 0.35], [0.35, 0.1, 0.9], [1, 0.75, 0.1]))
    }

    /// Every menu on streamed music says so first, and no menu on the person's own files does.
    @Test func menusSayWhereItComesFrom() async throws {
        let (app, _) = try await make()
        let song = app.menu(of: .song(PretendApple.song(0))), artist = app.menu(of: .artist(PretendApple.artist(0))), gone = app.menu(of: .song(PretendApple.song(4)))
        #expect(song[0].isSource && !song[0].canBeChosen && song[1].isDivider && song[0].title == "Streamed from Apple Music")
        #expect(!artist.contains(where: \.isSource) && gone[0].title == "Not available to stream")
        #expect(PopItem.source(nil).isEmpty)
        #expect(try await app.library.albums(sort: .artist).allSatisfy { !$0.isStreamed })
    }

    /// A press on the mark opens its note and plays nothing. Beside it the row plays.
    @Test func theMarkOfARowDoesNotPlayIt() async throws {
        let (app, _) = try await make(), size = CGSize(width: 1500, height: 960)
        app.windowSize = size
        app.open(.apple(.album(PretendApple.album(1))))
        let hand = DragTests.Hand(RootView().environment(app).environment(\._accessibilityReduceMotion, true), size)
        defer { hand.close(); Tips.shared.stop() }
        func mark() -> CGRect? { RowKeys.places.values.filter { $0.width < 50 && $0.minY > 300 && $0.maxY < 760 }.min { $0.minY < $1.minY } }
        try await until("the songs") { mark() != nil }
        try await hand.settle(0.6)
        let place = try #require(mark())
        try await hand.click(CGPoint(x: place.midX, y: place.midY)); try await hand.settle(0.3)
        #expect(Tips.shared.shown?.source == .catalog && app.player.current == nil)
        try hand.picture("mark-note")
        // The first press only closes the note's hold, and is a press on the row as well.
        try await hand.click(CGPoint(x: place.midX - 300, y: place.midY))
        try await until("the song") { app.player.current != nil }
        #expect(Tips.shared.shown == nil)
    }

    @Test func picturesOfTheMark() async throws {
        guard ProcessInfo.processInfo.environment["SINGBING_PICTURES"] != nil else { return }
        let (app, _) = try await make(), size = CGSize(width: 1500, height: 960)
        func show(_ name: String, _ size: CGSize = size, _ body: (DragTests.Hand) async throws -> Void = { _ in }) async throws {
            app.windowSize = size
            let hand = DragTests.Hand(RootView().environment(app).environment(\.appearsActive, true).environment(\._accessibilityReduceMotion, true), size)
            defer { hand.close(); PopMenu.shared.close(); Tips.shared.stop() }
            try await hand.settle(0.9)
            try await body(hand)
            try hand.picture("mark-" + name)
        }
        app.apple.play(PretendApple.song(0))
        try await until("Apple's song") { app.player.current?.access == .protected }
        app.page = .nowPlaying; try await show("now"); try await show("now-small", CGSize(width: 1080, height: 700))
        app.songView = .karaoke; try await show("karaoke"); app.songView = nil
        app.open(.section(.albums)); try await show("albums")
        app.open(.section(.songs)); try await show("songs")
        app.open(.apple(.results("harbor"))); try await show("results")
        try await show("menu") { hand in
            PopMenu.shared.open(app.menu(of: .song(PretendApple.song(0))), at: CGRect(x: 700, y: 400, width: 1, height: 1), from: UUID())
            try await hand.settle(0.5)
        }
    }

    @Test func pictures() async throws {
        let (app, pretend) = try await make(), big = CGSize(width: 1728, height: 1080), small = CGSize(width: 1080, height: 700)
        func draw(_ name: String, _ size: CGSize) async throws { app.windowSize = size; try await AppTests.draw(RootView().environment(app), "apple-" + name, size) }
        func panel(_ text: String, _ name: String) async throws {
            try await AppTests.draw(ZStack { Color.black; SearchPanel(text: text) }.environment(app).environment(\.scheme, app.now.scheme), "apple-panel-" + name, CGSize(width: 900, height: 900))
        }
        app.windowSize = big
        try await panel("a", "short"); try await panel("ma", "both"); try await panel("harbor", "only"); try await panel("zzz", "nothing"); try await panel("mazzz", "no-apple")
        pretend.isSlow = true; try await panel("weather", "asking"); pretend.isSlow = false
        pretend.faults = Array(repeating: .noAnswer, count: 9); try await panel("water", "failed"); pretend.faults = []
        pretend.faults = [.offline]; try await panel("ferry", "offline"); pretend.faults = []
        pretend.permission = .notAsked; try await panel("night", "allow"); pretend.permission = .allowed
        app.open(.section(.albums))
        app.open(.apple(.results("harbor"))); try await draw("results", big); try await draw("results-small", small)
        app.open(.apple(.album(PretendApple.album(1)))); try await draw("album", big); try await draw("album-small", small)
        app.apple.play(PretendApple.song(1)); try await until("it") { app.player.current != nil && app.player.queue.rest.count > 3 }
        try await draw("album-playing", big)
        app.open(.apple(.artist(PretendApple.artist(2)))); try await draw("artist", big)
        app.open(.apple(.list(PretendApple.list(1)))); try await draw("list", big)
        pretend.isSlow = true; app.open(.apple(.album(PretendApple.album(5)))); try await draw("album-waiting", big); pretend.isSlow = false
    }
}
}
