import AppKit
import Commands
@testable import SingBing
import SwiftUI
import Testing

extension OneApp {
    @MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct FullVisualizerTests {
        /// The page once stayed over the full-window visualizer now and then, mostly on a busy Mac.
        @Test func thePageMakesRoomEveryTime() async throws {
            let app = try await AppTests.app(), hand = DragTests.Hand(app), old = (app.page, app.settings.choices.visualizer)
            defer { app.visualizerIsFull = false; (app.page, app.settings.choices.visualizer) = old; hand.close() }
            let album = try #require(try await app.library.albums().first { $0.trackCount > 4 }), (songs, source) = try #require(await app.songs(in: .album(album.id)))
            app.play(songs, from: source, at: 1)
            app.page = .nowPlaying
            // Only the page has lists that songs can be dropped on.
            func pageIsThere(_ wanted: Bool) async throws -> Bool {
                let end = Date(timeIntervalSinceNow: 3)
                repeat { try await hand.settle(0.1) } while Carry.shared.spots.isEmpty == wanted && Date() < end
                return Carry.shared.spots.isEmpty != wanted
            }
            var stayed = 0
            for _ in 0..<20 {
                app.perform(.visualizerOff)
                #expect(try await pageIsThere(true))
                app.perform(.fullScreenVisualizer)
                #expect(app.showsOnlyVisualizer)
                if try await !pageIsThere(false) { stayed += 1 }
            }
            #expect(stayed == 0, "The page stayed \(stayed) times of 20")
        }
    }
}
