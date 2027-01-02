import AppSecurity
import Foundation
import MusicLibrary
import Playback
import Shared
@testable import SingBing
import Testing

/// In the same suite as the others, so that only one app plays at a time.
extension AppTests {
    @Test func everythingIsThereAfterARestart() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing restart test " + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let music = base.appending(path: "Music", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try await Demo.makeLibrary(in: music)
        /// As at a start of the app: everything comes from the storage.
        func start(choosing: Bool = false) throws -> AppModel {
            let storage = try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music])
            let folder = MusicFolder(storage: storage, bookmarks: DemoBookmarks())
            if choosing { try folder.choose(music) }
            return try AppModel(storage: storage, folder: folder, isDemo: true)
        }

        let first = try start(choosing: true)
        first.player.volume.isMuted = true
        try await Self.until("the library") { first.index.all.count >= 76 }
        let album = try #require(try await first.library.albums().first { $0.trackCount > 4 })
        let (songs, source) = try #require(await first.songs(in: .album(album.id)))
        let others = try await first.library.tracks(sort: .title).filter { $0.albumID != album.id }
        first.play(songs, from: source, at: 1)
        first.playNext([others[0]])
        first.playLast([others[1]])
        first.perform(.repeatAll)
        try await Self.until("the song to move") { first.player.position > 0.3 }
        first.player.pause()
        first.player.seek(to: 42)
        first.player.volume.set(0.3)
        first.player.volume.isMuted = true
        first.settings.choices.edge = .left
        first.settings.choices.tileWidth = 210
        first.settings.choices.skippedPaths = ["Nowhere"]
        try await first.library.setFavorite([songs[1].id], true)
        let list = try await first.library.createPlaylist(named: "Evening", with: [songs[0].id, others[2].id])
        let queue = first.player.queue
        // In the songs of an artist, in another order, with the words open.
        let artist = try #require(songs.first?.shownAlbumArtist)
        first.open(.section(.artists)); first.open(.artist(artist))
        (first.browser.sort, first.browser.isDescending, first.browser.albumSort) = (.year, true, .added)
        (first.page, first.wordsTab) = (.nowPlaying, "lyrics")
        first.quit()

        let second = try start()
        try await Self.until("the queue") { second.player.current != nil }
        #expect(second.player.current?.id == songs[1].id)
        #expect(second.page == .nowPlaying && second.wordsTab == "lyrics" && second.browser.path == [.section(.artists), .artist(artist)])
        #expect(second.browser.sort == .year && second.browser.isDescending && second.browser.albumSort == .added)
        #expect(second.player.queue.upNext.map(\.track) == [others[0].id] && second.player.queue.rest.last?.track == others[1].id)
        #expect(second.player.queue.rest == queue.rest && second.player.queue.rest.count == songs.count - 1)
        #expect(second.player.queue.source == source && second.player.queue.repeatMode == .all)
        #expect(!second.player.isPlaying && abs(second.player.position - 42) < 0.5, "\(second.player.position)")
        #expect(second.player.volume.isMuted && second.player.volume.percent == 30)
        #expect(second.settings.choices == first.settings.choices && second.settings.choices.edge == .left)
        #expect(second.folderStatus == .ready(music) || { if case .ready(let url) = second.folderStatus { url.standardizedFileURL.path == music.standardizedFileURL.path } else { false } }())
        #expect(try await second.library.details(of: songs[1].id)?.isFavorite == true)
        #expect(try await second.library.details(of: songs[0].id)?.isFavorite == false)
        #expect(try await second.library.playlist(list.id)?.name == "Evening")
        #expect(try await second.library.entries(of: list.id).map(\.track.id) == [songs[0].id, others[2].id])

        // Quitting before the library is in memory must not replace the kept queue with an empty one.
        let third = try start()
        third.quit()
        let fourth = try start()
        try await Self.until("the queue again") { fourth.player.current != nil }
        #expect(fourth.player.current?.id == songs[1].id)

        // A place that is gone gives way to the one before it, and a chosen page wins.
        fourth.open(.playlist(list.id))
        fourth.settings.choices.start = .library
        try await Self.until("the list") { fourth.browser.openPlaylist != nil }
        _ = try await fourth.library.delete(list.id)
        fourth.quit()
        let fifth = try start()
        #expect(fifth.page == .library)
        try await Self.until("another place") { fifth.browser.openPlaylist == nil && !fifth.browser.path.contains(.playlist(list.id)) }
    }
}
