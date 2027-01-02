import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SingBing

extension OneApp {
    /// How close the page comes to the top of the screen and of a window.
    @MainActor @Suite struct TopEdgeTests {
        @Test func theFrameIsNotDoubledUnderTheCamera() async throws {
            let app = try await AppTests.app()
            defer { (app.isFullScreen, app.hasBlackAbove) = (false, false) }
            let gap = app.settings.choices.gapWidth
            (app.isFullScreen, app.hasBlackAbove) = (false, false)
            #expect(app.frame == EdgeInsets())
            app.isFullScreen = true
            #expect(app.frame == EdgeInsets(top: gap, leading: gap, bottom: gap, trailing: gap))
            app.hasBlackAbove = true
            #expect(app.frame == EdgeInsets(top: 0, leading: gap, bottom: gap, trailing: gap))
        }

        /// For looking at, with the strip at every edge.
        @Test(arguments: [false, true]) func pictures(isFull: Bool) async throws {
            guard ProcessInfo.processInfo.environment["SINGBING_PICTURES"] != nil else { return }
            let app = try await AppTests.app(), hand = DragTests.Hand(app, CGSize(width: 1736, height: 1088)), edges = (app.settings.choices.edge, app.settings.choices.fullScreenEdge)
            defer { hand.close(); (app.isFullScreen, app.hasBlackAbove) = (false, false); (app.settings.choices.edge, app.settings.choices.fullScreenEdge) = edges; app.page = .library }
            (app.settings.choices.edge, app.settings.choices.fullScreenEdge) = (.bottom, .bottom)
            app.windowSize = CGSize(width: 1736, height: 1088)
            try await hand.settle(0.5)
            (app.isFullScreen, app.hasBlackAbove) = (isFull, isFull)
            let name = isFull ? "full" : "window"
            app.page = .library; try await hand.settle(0.8); try hand.picture("top-library-" + name)
            app.page = .nowPlaying; try await hand.settle(0.8); try hand.picture("top-now-" + name)
            app.page = .library
            for edge in [Edge.top, .left, .right] {
                (app.settings.choices.edge, app.settings.choices.fullScreenEdge) = (edge, edge)
                try await hand.settle(0.8); try hand.picture("top-strip-\(edge)-" + name)
            }
        }

        @Test func picturesOfASmallWindow() async throws {
            guard ProcessInfo.processInfo.environment["SINGBING_PICTURES"] != nil else { return }
            let app = try await AppTests.app(), hand = DragTests.Hand(app, CGSize(width: 1080, height: 700))
            defer { hand.close(); app.panel = nil }
            app.windowSize = CGSize(width: 1080, height: 700)
            app.page = .library; try await hand.settle(1); try hand.picture("top-small")
            app.perform(.toggleAppearance); try await hand.settle(0.8); try hand.picture("top-small-appearance")
        }
    }
}
