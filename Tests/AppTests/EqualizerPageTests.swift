import AppKit
import Playback
import SwiftUI
import Testing
@testable import SingBing

extension OneApp {
    /// The equalizer in the app itself: how it opens and closes, and what the keys do meanwhile.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct EqualizerPageTests {
        @Test func opensAndCloses() async throws {
            let app = try await AppTests.app()
            defer { app.songView = nil; app.equalizer.isMono = false }
            app.page = .library
            app.songView = .equalizer
            #expect(app.commandContext.isActive(.equalizer) && !app.commandContext.isAvailable(.toggleQueue) && app.commandContext.canGoBack)
            #expect(app.escape() && !app.equalizerIsOpen)
            app.songView = .equalizer
            app.page = .library
            #expect(!app.equalizerIsOpen, "The page that is under it can be gone to")
        }

        /// Undo belongs to the curve while it is open, and to the queue after that.
        @Test func undoIsItsOwn() async throws {
            let app = try await AppTests.app(), desk = app.equalizer, before = app.canUndo
            defer { app.songView = nil; desk.control.reset() }
            app.songView = .equalizer
            let gain = desk.control.equalizer.bands[2].gain
            desk.change { $0.move(2, to: $0.bands[2].frequency, gain: 6) }
            #expect(app.commandContext.canUndo && desk.control.equalizer.bands[2].gain == 6)
            desk.undo()
            #expect(desk.control.equalizer.bands[2].gain == gain)
            app.songView = nil
            #expect(app.commandContext.canUndo == before)
        }

        @Test func pictures() async throws {
            let app = try await AppTests.app(), choices = app.settings.choices
            defer { app.settings.choices = choices; app.songView = nil; app.equalizer.isMono = false; app.equalizer.control.reset(); app.player.pause() }
            let songs = app.index.all.values.filter { $0.album == "Brass Weather" }.sorted { ($0.number ?? 0) < ($1.number ?? 0) }
            app.play(songs, from: QueueSource(kind: .album, name: "Brass Weather"), at: 0)
            app.player.pause()
            app.equalizer.change { $0.move(1, to: 110, gain: 5); $0.move(5, to: 3800, gain: -3) }
            app.songView = .equalizer
            for (name, size, edge) in [("large", CGSize(width: 1728, height: 1080), Edge.bottom), ("small", CGSize(width: 1080, height: 700), .bottom), ("left", CGSize(width: 1440, height: 900), .left), ("low", CGSize(width: 1080, height: 700), .left)] {
                app.settings.choices.edge = edge
                for isMono in [false, true] {
                    app.equalizer.isMono = isMono
                    let hand = DragTests.Hand(app, size)
                    try await hand.settle(1.2)
                    try hand.picture("eq-\(name)-\(isMono ? "mono" : "color")")
                    hand.close()
                }
            }
        }
    }
}

extension OneApp {
    @MainActor @Suite(.serialized) struct StripGoalTests {
        /// Dragging the strip shows where it would go, and letting go takes it there.
        @Test func showsTheGoal() async throws {
            let app = try await AppTests.app(), choices = app.settings.choices
            defer { app.settings.choices = choices; app.stripGoal = nil }
            app.settings.choices.edge = .bottom
            let hand = DragTests.Hand(app, CGSize(width: 1440, height: 900))
            defer { hand.close() }
            try await hand.settle(0.8)
            #expect(app.edge(at: CGPoint(x: 1400, y: 400)) == .right && app.edge(at: CGPoint(x: 700, y: 30)) == .top)
            app.stripGoal = .right
            try await hand.settle(0.5)
            try hand.picture("strip-goal")
            app.dropStrip(at: CGPoint(x: 1400, y: 400))
            #expect(app.stripGoal == nil && app.edge == .right)
        }
    }
}

extension OneApp {
    @MainActor @Suite(.serialized) struct PlayingFromTests {
        /// The pill that leads back to what is playing answers the pointer and the click, from another page.
        @Test func leadsBack() async throws {
            let app = try await AppTests.app()
            let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
            let (songs, source) = try #require(await app.songs(in: .album(album.id)))
            app.play(songs, from: source, at: 0)
            app.player.pause()
            app.perform(.showNowPlaying)
            let hand = DragTests.Hand(app, CGSize(width: 1500, height: 960))
            defer { hand.close(); app.perform(.showLibrary) }
            try await hand.settle(1)
            // The pill takes the place of the choice of layouts.
            app.perform(.showPlaylists)
            try await hand.settle(1)
            let pill = CGPoint(x: 1320, y: 54)
            try hand.picture("from-rest")
            hand.send(.mouseMoved, pill); try await hand.settle(0.4)
            try hand.picture("from-hover")
            try await hand.click(pill)
            try await hand.settle(0.5)
            #expect(app.page == .library && app.browser.place == .album(album.id))
        }
    }
}
