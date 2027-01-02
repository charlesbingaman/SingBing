import AppKit
import Commands
import Testing
@testable import SingBing

extension OneApp {
    /// What all song views share: how one comes and goes, and what the keys do meanwhile.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct SongViewTests {
        @Test func leadsBackToThePlace() async throws {
            let app = try await AppTests.app(), page = app.page
            defer { app.songView = nil; app.visualizerIsFull = false; app.panel = nil; app.page = page }
            for place in Page.allCases {
                app.page = place
                for view in SongView.allCases {
                    app.perform(view.command)
                    #expect(app.songView == view && app.commandContext.canGoBack && !app.commandContext.canGoForward && app.commandContext.isActive(view.command))
                    app.perform(.goBack)
                    #expect(app.songView == nil && app.page == place)
                    app.perform(view.command); app.perform(view.command)
                    #expect(app.songView == nil && app.page == place, "Its own key closes it too")
                }
            }
        }

        @Test func escapeTakesOneStepAtATime() async throws {
            let app = try await AppTests.app()
            defer { app.songView = nil; app.visualizerIsFull = false; app.panel = nil }
            app.songView = nil; app.visualizerIsFull = true
            app.show(.appearance)
            app.perform(.equalizer)
            #expect(!app.showsOnlyVisualizer)
            #expect(app.escape() && app.songView == nil && app.showsOnlyVisualizer && app.panel == .appearance, "Back to the visualizer that it was opened from")
            #expect(app.escape() && !app.visualizerIsFull && app.panel == .appearance)
            #expect(app.escape() && app.panel == nil)
            app.picks.clear(); app.tiles.clear()
            #expect(!app.escape(), "And never further")
        }

        @Test func headGoesOutOnlyInFullScreen() async throws {
            let app = try await AppTests.app(), isFull = app.isFullScreen
            defer { app.isFullScreen = isFull; app.songView = nil }
            app.songView = .equalizer
            app.isFullScreen = true
            #expect(!app.headIsHidden)
            let watch = Task { await app.stillness.watch(nil) }
            defer { watch.cancel() }
            try await Task.sleep(for: .seconds(DS.Motion.stillAfter + 0.6))
            #expect(app.stillness.isStill && !app.headIsHidden, "The equalizer is worked with, so its head stays")
            app.stillness.moved()
            #expect(!app.stillness.isStill)
        }
    }
}
