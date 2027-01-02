import Analysis
import AppKit
import AppSecurity
import Commands
import LivingColor
import MusicLibrary
import Playback
import Shared
@testable import SingBing
import SwiftUI
import SongParts
import Testing

/// The whole app without its windows: the real model on the demo library, and the pages drawn to images.
/// SINGBING_PICTURES names a folder for the images.
/// The tests share the one app there is, so they wait for each other.
@Suite(.serialized) enum OneApp {}
typealias AppTests = OneApp.AppTests
extension OneApp {
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct AppTests {
    static var made: AppModel?

    static func app() async throws -> AppModel {
        if let made { return made }
        let app = try await makeApp()
        made = app
        return app
    }
    /// Suites run side by side, so each needs an app of its own.
    static func makeApp(pretend: (any CatalogSearching & CatalogEngine)? = nil, splitting: (@Sendable () throws -> any PartsSplitting)? = nil) async throws -> AppModel {
        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing app test " + UUID().uuidString, directoryHint: .isDirectory)
        let music = base.appending(path: "Music", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try await Demo.makeLibrary(in: music)
        let storage = try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music])
        let folder = MusicFolder(storage: storage, bookmarks: DemoBookmarks())
        try folder.choose(music)
        let app = try AppModel(storage: storage, folder: folder, isDemo: true, measurer: { try await measureSong(at: $0) }, pretend: pretend, splitting: splitting)
        // No sound comes out of this Mac during tests.
        app.player.volume.isMuted = true
        try await until("the library") { app.index.all.count >= 76 }
        #expect(app.index.all.count == 76, "\(app.folderStatus) \(app.notice?.text ?? "")")
        return app
    }

    static func until(_ what: String, seconds: Double = 20, _ isTrue: () -> Bool) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isTrue() {
            if Date() > end { Issue.record("Waited in vain for \(what)"); return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func anAlbumSongBringsTheRest() async throws {
        let app = try await Self.app()
        let album = try #require(try await app.library.albums().first { $0.trackCount > 4 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.play(songs, from: source, at: 1)
        #expect(app.player.current?.id == songs[1].id)
        #expect(app.player.queue.rest.map(\.track) == songs.dropFirst(2).map(\.id))
        try await Self.until("the song to move") { app.player.position > 0.3 }
        #expect(app.player.problem == nil)
        app.perform(.next)
        #expect(app.player.current?.id == songs[2].id)
        app.perform(.playPause)
        #expect(!app.player.isPlaying)
        app.perform(.playPause)
        #expect(app.player.isPlaying)
        app.player.seek(to: 10)
        try await Self.until("the seek") { app.player.position > 10 }
        try await Self.until("Now Playing") { app.now.track?.id == songs[2].id && app.now.album.count == songs.count }
    }

    @Test func queueAndUndo() async throws {
        let app = try await Self.app()
        let all = try await app.library.tracks(sort: .title)
        app.play(Array(all.prefix(10)), from: QueueSource(kind: .songs, name: "Songs"))
        app.playNext([all[20]])
        app.playLast([all[21]])
        #expect(app.player.queue.upNext.map(\.track) == [all[20].id] && app.player.queue.rest.last?.track == all[21].id)
        app.perform(.undoQueue)
        #expect(app.player.queue.upNext.map(\.track) == [all[20].id] && app.player.queue.rest.last?.track == all[9].id)
        app.perform(.redoQueue)
        #expect(app.player.queue.rest.last?.track == all[21].id)
        app.perform(.clearUpNext)
        #expect(app.player.queue.upNext.isEmpty)
        app.perform(.shuffleSongs); #expect(app.player.queue.shuffle == .songs)
        app.perform(.shuffleOff); #expect(app.player.queue.shuffle == .off)
        app.perform(.repeatAll); #expect(app.player.queue.repeatMode == .all)
        app.perform(.repeatOff)
        app.perform(.stopAfterSong); #expect(app.player.queue.stopPoint != .never)
        app.perform(.stopAfterSong); #expect(app.player.queue.stopPoint == .never)
    }

    @Test func playlists() async throws {
        let app = try await Self.app()
        let all = try await app.library.tracks(sort: .title)
        app.createPlaylist(named: "Evening", with: [all[0].id, all[1].id])
        try await Self.until("the playlist") { app.browser.playlists.contains { $0.name == "Evening" } && app.page == .playlists }
        let list = try #require(app.browser.playlists.first { $0.name == "Evening" })
        app.add([all[2].id], to: list)
        func count() async throws -> Int { try await app.library.entries(of: list.id).count }
        for _ in 0..<100 where try await count() != 3 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try await count() == 3)
        try await Self.until("undo") { app.undoName == "Add Song to Evening" }
        app.perform(.undoQueue)
        for _ in 0..<100 where try await count() != 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try await count() == 2)
    }

    /// A library of its own, because the demo has no Apple Music downloads. The two here are empty files with that ending.
    @Test func originAndImport() async throws {
        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing origin test " + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let music = base.appending(path: "Music", directoryHint: .isDirectory), locked = music.appending(path: "Apple Music/Mirela Stone/Undertow")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try await Demo.makeLibrary(in: music)
        for name in ["01 Breakwater", "02 Low Lamp"] { try Data("x".utf8).write(to: locked.appending(path: name + ".m4p")) }
        let storage = try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music])
        let folder = MusicFolder(storage: storage, bookmarks: DemoBookmarks())
        try folder.choose(music)
        let app = try AppModel(storage: storage, folder: folder, isDemo: true, measurer: { try await measureSong(at: $0) })
        app.player.volume.isMuted = true
        try await Self.until("the library") { app.index.all.count == 78 }
        func albums() -> Int { if case .albums(let all) = app.browser.content { all.count } else { -1 } }
        app.open(.section(.albums))
        try await Self.until("all albums") { albums() == 14 }
        let big = CGSize(width: 1728, height: 1080)
        try await draw(app, "origin-all", big)
        if case .albums(let all) = app.browser.content { #expect(all.filter(\.isStreamed).map(\.title) == ["Undertow"]) }

        app.perform(.showPlaylists)
        app.perform(.showAppleMusicOnly)
        #expect(app.page == .library && app.commandContext.isActive(.showAppleMusicOnly) && !app.commandContext.isActive(.showAllMusic))
        try await Self.until("only Apple Music") { albums() == 1 }
        try await draw(app, "origin-apple", big); try await draw(app, "origin-apple-small", CGSize(width: 1080, height: 700))
        // Search leads to a local album all the same.
        let local = try #require(try await app.library.albums(TrackFilter(origin: .local)).first { $0.trackCount > 4 })
        app.open(.album(local.id))
        try await Self.until("the local album") { if case .album(let a, let songs, _, _) = app.browser.content { a.id == local.id && songs.count == local.trackCount } else { false } }
        app.perform(.showLocalOnly)
        app.open(.section(.albums))
        try await Self.until("only local files") { albums() == 13 }
        app.settings.saveNow()
        #expect(Settings(storage: storage).choices.origin == .local, "It is remembered")

        let file = base.appending(path: "Library.xml")
        let all = try await app.library.tracks(sort: .artist)
        var tracks = Dictionary(uniqueKeysWithValues: all.enumerated().map { i, t in ("\(i)", ["Track ID": i, "Name": t.title, "Artist": t.artist, "Album": t.album, "Total Time": Int(t.seconds * 1000)] as [String: Any]) })
        for (i, name) in ["Paper Lighthouse", "Ninth Floor", "Violet Hour"].enumerated() { tracks["\(900 + i)"] = ["Track ID": 900 + i, "Name": name, "Artist": "Mirela Stone", "Album": "Small Hours", "Total Time": 214_000, "Apple Music": true] }
        tracks["903"] = ["Track ID": 903, "Name": "Untitled Memo"]
        func items(_ ids: [Int]) -> [[String: Any]] { ids.map { ["Track ID": $0] } }
        try PropertyListSerialization.data(fromPropertyList: ["Tracks": tracks, "Playlists": [
            ["Name": "Rainy Sunday", "Playlist Items": items([3, 9, 27, 900, 41, 903])], ["Name": "Long Drive", "Playlist Items": items(Array(10..<34))],
            ["Name": "Top Rated", "Smart Info": Data([1]), "Distinguished Kind": 43, "Playlist Items": items([1, 2])], ["Name": "Not Here", "Playlist Items": items([901, 902])],
        ]] as [String: Any], format: .xml, options: 0).write(to: file)
        app.perform(.importPlaylists)
        #expect(app.panel == .importPlaylists)
        try await draw(app, "import-start", big)
        app.panel = nil
        try await Self.draw(ImportPanel(file: file).environment(app), "import-choose", CGSize(width: 700, height: 560))
        let lists = try await app.readPlaylists(file)
        #expect(lists.map(\.list.name) == ["Rainy Sunday", "Long Drive", "Top Rated", "Not Here"])
        #expect(lists.map(\.items.count) == [5, 24, 2, 2] && lists.map(\.found.count) == [4, 24, 2, 0] && lists.map(\.missing.count) == [1, 0, 0, 0])
        let counts = (app.index.protected, app.index.needsReview)
        let first = try #require(await app.importPlaylists([lists[0], lists[3], lists[1]]))
        try await Self.until("the playlists") { app.browser.playlists.map(\.name) == ["Rainy Sunday", "Not Here", "Long Drive"] }
        try await Self.until("the songs without a file") { app.index.all.values.count { $0.isStream } == 3 }
        #expect(counts == (app.index.protected, app.index.needsReview), "They don't count for the library")
        app.open(.playlist(first))
        // A playlist keeps all its songs, whatever the library shows.
        try await Self.until("its songs") { if case .playlist(_, let entries) = app.browser.content { entries.map(\.track.title) == [all[3], all[9], all[27]].map(\.title) + ["Paper Lighthouse", all[41].title] } else { false } }
        try await draw(app, "import-playlist", big)

        // A list of Apple Music can be sorted, queued and played, and nothing else.
        let theirs = try #require(app.browser.playlists.first { $0.id == first })
        #expect(theirs.isAppleMusic && !app.add([all[40].id], to: theirs))
        #expect(app.notice?.text.contains("can't be changed here") == true)
        app.sort(theirs, by: .title, descending: false)
        try await Self.until("its songs by name") { if case .playlist(let p, let e) = app.browser.content { p.sort == .title && e.map(\.track.title) == e.map(\.track.title).sorted() } else { false } }
        try await Self.until("the notice to leave") { app.notice == nil }
        try await draw(app, "playlist-apple-sorted", big)
        if let (songs, source) = await app.songs(in: .playlist(first)) { app.play(songs, from: source) }
        #expect((app.player.queue.history.suffix(5) + [app.player.queue.current].compactMap { $0 } + app.player.queue.rest).map(\.track).suffix(5) == (try await app.library.entries(of: first).map(\.track.id))[...], "Queued in the order that is shown")
        // The same file once more updates the lists instead of doubling them.
        #expect(await app.importPlaylists([lists[1], lists[0]]) != nil)
        #expect(try await app.library.playlists().count == 3)

        // The person's own hold only their own songs.
        let apple = all.filter { $0.access == .protected }.map(\.id)
        #expect(apple.count == 2 && !app.startPlaylist(with: apple) && app.panel == nil)
        #expect(app.notice?.text.contains("songs you own") == true)
        app.pickPlaylist(for: apple); #expect(app.panel == nil)
        let mine = all.filter { $0.access == .open }.prefix(6).map(\.id)
        #expect(app.startPlaylist(with: mine + apple) && app.panel == .newPlaylist(mine))
        app.panel = nil
        app.createPlaylist(named: "My Own", with: mine)
        try await Self.until("the new list") { if case .playlist(let p, let e) = app.browser.content { p.name == "My Own" && e.count == 6 } else { false } }
        let own = try #require(app.browser.playlists.first { $0.name == "My Own" })
        #expect(!app.add(apple, to: own) && app.add([all[50].id] + apple, to: own))
        try await Self.until("the notice") { app.notice?.text.contains("left out") == true }
        try await Self.until("seven songs") { if case .playlist(_, let e) = app.browser.content { e.count == 7 } else { false } }
        try await Self.until("the notice to leave") { app.notice == nil }
        try await draw(app, "playlist-own", big); try await draw(app, "playlist-own-small", CGSize(width: 1080, height: 700))
        // The page with all of them: the person's own, then those of Apple Music.
        app.perform(.showPlaylists)
        #expect(app.browser.path == [.playlists] && app.page == .playlists)
        try await draw(app, "playlists-both", big); try await draw(app, "playlists-both-small", CGSize(width: 1080, height: 700))
        app.settings.choices.albumView = .list; try await draw(app, "playlists-both-list", big); app.settings.choices.albumView = .grid
        // Without any list, the page says how to begin.
        for list in app.browser.playlists { app.delete(list) }
        try await Self.until("no lists") { app.browser.playlists.isEmpty }
        app.browser.open(.section(.albums))
        app.perform(.showPlaylists)
        try await draw(app, "playlists-none", big)
    }

    @Test func typedCommands() async throws {
        let app = try await Self.app()
        app.perform(.volume(40)); #expect(app.player.volume.percent == 40)
        app.player.volume.isMuted = true
        let album = try #require(try await app.library.albums().first { $0.trackCount > 4 })
        app.perform(.play(album.title))
        try await Self.until("the album by name") { app.player.queue.source?.name == album.title }
        app.perform(.goTo(album.artist))
        try await Self.until("the artist") { if case .artist = app.browser.place { true } else { false } }
        for command in [AppCommand.stripLeft, .stripTop, .stripRight, .stripBottom] { app.perform(command); #expect(app.commandContext.isActive(command)) }
        app.perform(.sleep30); #expect(app.player.sleepsAt != nil)
        app.perform(.sleepOff); #expect(app.player.sleepsAt == nil)
    }

    /// Every command that is available runs without a crash. Those that open windows or panels of the Mac are left out.
    @Test func everyCommandRuns() async throws {
        let app = try await Self.app()
        let before = app.settings.choices
        for command in AppCommand.allCases where command != .chooseFolder && app.commandContext.isAvailable(command) { app.perform(command); await Task.yield() }
        app.settings.choices = before
        for command in [AppCommand.shuffleOff, .repeatOff] { app.perform(command) }
        app.player.edit { queue, _ in queue.stopAfterSong(false); queue.stopAfterAlbum(false) }
        (app.panel, app.visualizerIsFull) = (nil, false)
        app.perform(.sleepOff)
    }

    @Test func pictures() async throws {
        let app = try await Self.app()
        app.player.volume.isMuted = true
        app.player.volume.set(0.64); app.player.volume.isMuted = true
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.play(songs, from: source, at: 2)
        try await Self.until("the song") { app.now.track?.id == songs[2].id && app.player.position > 0.2 }
        app.playNext([Array(app.index.all.values)[5]])
        app.player.seek(to: 40)
        app.player.pause()
        for _ in 0..<1200 where app.now.analysis == nil { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .seconds(4.2))
        let big = CGSize(width: 1728, height: 1080), small = CGSize(width: 1080, height: 700)
        app.open(.section(.albums)); try await draw(app, "albums", big)
        app.open(.album(album.id)); try await draw(app, "album", big); try await draw(app, "album-small", small)
        app.open(.section(.artists)); try await draw(app, "artists", big)
        app.open(.section(.songs)); try await draw(app, "songs", big)
        app.open(.artist(album.artist)); try await draw(app, "artist", big)
        app.perform(.showPlaylists); #expect(app.browser.place == .playlists); try await draw(app, "playlists", big)
        if let first = app.browser.playlists.first { app.open(.playlist(first.id)); try await draw(app, "playlist", big) }
        for (command, name) in [(AppCommand.layoutReading, "reading"), (.layoutStage, "stage"), (.layoutParty, "party")] { app.perform(command); try await draw(app, name, big) }
        app.perform(.layoutReading); #expect(app.now.analysis != nil); #expect(app.now.line(at: 40) != nil)
        try await draw(app, "reading-small", small)
        app.perform(.showLibrary)
        app.perform(.repeatOne); app.perform(.stopAfterAlbum); app.perform(.shuffleSongs)
        try await draw(app, "modes", big)
        for (command, name) in [(AppCommand.stripLeft, "left"), (.stripTop, "top")] { app.perform(command); try await draw(app, "strip-" + name, big) }
        app.perform(.stripLeft); try await draw(app, "strip-left-small", small)
        app.perform(.stripBottom); app.perform(.shuffleOff); app.perform(.repeatOff); app.player.edit { queue, _ in queue.stopAfterSong(false) }
        // "Recently played" after many different songs. This once crashed.
        app.play(Array(try await app.library.tracks(sort: .title).prefix(12)), from: QueueSource(kind: .songs, name: "Many"))
        for _ in 0..<10 { app.player.next() }
        for (panel, name) in [(AppModel.Panel.search, "search"), (.appearance, "appearance"), (.shortcuts, "shortcuts")] { app.panel = panel; try await draw(app, name, big) }
        app.panel = nil
        try await Self.draw(MiniPlayer().environment(app), "mini", CGSize(width: 400, height: 132))
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing first start " + UUID().uuidString, directoryHint: .isDirectory)
        let storage = try Storage(root: base, neverInside: [])
        let first = try AppModel(storage: storage, folder: MusicFolder(storage: storage, bookmarks: DemoBookmarks()), isDemo: true)
        try await Self.draw(RootView().environment(first), "first-start", big)
        first.perform(.showNowPlaying); try await Self.draw(RootView().environment(first), "nothing-playing", big)
    }

    private func draw(_ app: AppModel, _ name: String, _ size: CGSize) async throws { try await Self.draw(RootView().environment(app), name, size) }

    static func draw(_ root: some View, _ name: String, _ size: CGSize) async throws {
        guard let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"] else { return }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: root.preferredColorScheme(.dark))
        view.frame = CGRect(origin: .zero, size: size)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        for _ in 0..<12 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(60)) }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: folder).appending(path: name + ".png"))
        window.contentView = nil
    }
}
}
