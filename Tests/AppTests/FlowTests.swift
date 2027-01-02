import Foundation
import MusicLibrary
import Playback
import Testing
@testable import SingBing

extension OneApp {
    /// The small rules that hold everywhere: one notice, hints once, and what happens when the music is over.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct FlowTests {
        @Test func aHintIsGivenOnce() async throws {
            let app = try await AppTests.app(), name = "SingBing tests " + UUID().uuidString
            let kept = try #require(UserDefaults(suiteName: name))
            defer { kept.removePersistentDomain(forName: name); app.hints = nil; while app.notice?.id ?? 0 > 0 { app.dismissNotice() } }
            app.panel = nil
            while app.notice?.id ?? 0 > 0 { app.dismissNotice() }
            app.hint(.find)
            #expect(app.notice == nil, "None in tests and demos")
            app.hints = kept
            app.say("Something else")
            app.hint(.find)
            #expect(app.notice?.text == "Something else")
            app.dismissNotice()
            app.hint(.find)
            #expect(app.notice?.text == "⌘K finds anything.")
            app.dismissNotice()
            app.hint(.find)
            #expect(app.notice == nil)
        }

        @Test func backWalksTheWholeWay() async throws {
            let app = try await AppTests.app(), album = try #require(try await app.library.albums(sort: .artist).first)
            defer { app.perform(.showLibrary); app.open(.section(.albums)) }
            app.panel = nil
            app.open(.section(.albums))
            app.open(.album(album.id)); app.open(.section(.artists)); app.perform(.showNowPlaying)
            func back() -> Stand { app.perform(.goBack); return app.browser.stand }
            #expect(app.commandContext.isAvailable(.goBack))
            #expect(back() == Stand(page: .library, path: [.section(.artists)]))
            #expect(back() == Stand(page: .library, path: [.section(.albums), .album(album.id)]))
            app.perform(.goForward); app.perform(.goForward)
            #expect(app.page == .nowPlaying && !app.commandContext.isAvailable(.goForward))
            _ = back()
            // Something new ends the way forward, and one step is one step, also from another page.
            app.perform(.showNowPlaying); app.open(.section(.songs))
            #expect(!app.commandContext.isAvailable(.goForward))
            #expect(back().page == .nowPlaying)
            // A playlist that is gone is not on the way any more.
            let list = try await app.library.createPlaylist(named: "Short Walk", with: [])
            app.open(.playlist(list.id)); app.open(.section(.songs))
            app.browser.forget(.playlist(list.id)); _ = try await app.library.delete(list.id)
            #expect(back().page == .nowPlaying)
        }

        @Test func theEndOfTheMusic() async throws {
            let app = try await AppTests.app(), page = app.page
            defer { app.page = page; app.dismissNotice(); if app.player.isPlaying { app.player.togglePlay() } }
            let song = try #require(app.index.all.values.first { $0.canPlay && $0.access == .open && !$0.isStream })
            app.page = .library
            app.player.edit { queue, _ in queue.repeatMode = .off }
            app.play([song], from: QueueSource(kind: .songs, name: "Songs"), at: 0)
            try await AppTests.until("the sound") { app.player.position > 0.1 }
            #expect(!app.hasEnded)
            app.player.seek(to: song.seconds - 0.7)
            try await AppTests.until("the end") { app.hasEnded }
            try await AppTests.until("the words") { app.notice?.text == "That's everything." }
            app.pressNotice()
            #expect(!app.hasEnded && app.player.isPlaying && app.player.current?.id == song.id)
            // Songs that were added one by one have no beginning to go back to.
            app.player.seek(to: song.seconds - 0.7)
            try await AppTests.until("the end again") { app.hasEnded }
            app.playNext([song])
            #expect(!app.hasEnded, "Something is queued again")
        }
    }
}
