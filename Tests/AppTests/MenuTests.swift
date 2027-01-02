import AppKit
import Shared
import SwiftUI
import Testing
@testable import SingBing

/// The customization menu stands beside the page and covers nothing, whatever the window's size and wherever the strip is.
/// Beside the drags, because both use the one app there is.
extension DragTests {
    @Test func standsBesideThePage() async throws {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        let before = app.settings.choices
        defer { app.settings.choices = before; app.panel = nil; app.page = .library }
        app.play(songs, from: source, at: 0)
        app.player.pause()
        for (name, size) in [("small", CGSize(width: 1080, height: 700)), ("large", CGSize(width: 1728, height: 1080))] {
            let hand = Hand(app, size)
            defer { hand.close() }
            app.page = .library
            app.open(.album(album.id))
            for edge in SingBing.Edge.allCases {
                app.settings.choices.edge = edge
                app.panel = .appearance
                try await hand.settle(0.8)
                try hand.picture("menu-\(name)-\(edge.rawValue)")
                #expect(app.roomWidth < size.width)
            }
            app.settings.choices.edge = .bottom
            for layout in CardLayout.allCases {
                app.settings.choices.layout = layout
                app.page = .nowPlaying
                try await hand.settle(0.8)
                try hand.picture("menu-\(name)-\(layout.rawValue)")
            }
            app.panel = nil
            try await hand.settle(0.6)
            #expect(app.roomWidth == size.width && app.queueIsShown)
        }
    }

    @Test func theQueueGivesWay() async throws {
        let app = try await AppTests.app()
        defer { app.panel = nil }
        app.panel = .appearance
        app.windowSize = CGSize(width: 1080, height: 700)
        #expect(app.queueIsFolded && !app.queueIsShown && app.menuWidth == PanelSize.appearanceNarrow)
        app.windowSize = CGSize(width: 1728, height: 1080)
        #expect(!app.queueIsFolded && app.menuWidth == PanelSize.appearance)
    }

    /// The song sets the strength until a hand does, and nothing jumps when Auto goes off.
    @Test func theSongSetsTheIntensity() async throws {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.play(songs, from: source, at: 0)
        app.player.pause()
        let before = app.settings.choices
        defer { app.settings.choices = before }
        app.settings.choices.hold(0.9)
        app.perform(.intensityAuto)
        #expect(app.settings.choices.songSetsEnergy && app.commandContext.isActive(.intensityAuto) && !app.commandContext.isActive(.presetVivid))
        #expect((0.2...0.9).contains(app.intensity))
        let live = app.intensity
        app.perform(.intensityAuto)
        #expect(!app.settings.choices.songSetsEnergy && abs(app.settings.choices.energy - live) < 0.01)
        app.perform(.intensityAuto); app.perform(.presetCalm)
        #expect(!app.settings.choices.songSetsEnergy && app.intensity == Preset.calm.energy)
        guard let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"] else { return }
        app.panel = .appearance
        app.settings.choices.edge = .left
        defer { app.panel = nil }
        for isAuto in [false, true] {
            app.settings.choices.songSetsEnergy = isAuto
            for (window, width) in [(1080.0, PanelSize.appearanceNarrowest), (2000, PanelSize.appearance)] {
                app.windowSize = CGSize(width: window, height: 1000)
                let view = NSHostingView(rootView: AppearancePanel().environment(app).environment(\.scheme, app.now.scheme).frame(width: width, height: 760).background(DS.Ink.stripTop).preferredColorScheme(.dark))
                view.frame = CGRect(x: 0, y: 0, width: width, height: 760)
                let end = Date(timeIntervalSinceNow: 2)
                while Date() < end { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(15)) }
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "auto-\(isAuto)-\(Int(width)).png"))
            }
        }
    }

    /// All of it at once, as if the window were high enough, in its three widths.
    @Test func inAllWidths() async throws {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.play(songs, from: source, at: 0)
        app.player.pause()
        let before = app.settings.choices
        defer { app.panel = nil; app.settings.choices = before }
        app.panel = .appearance
        app.settings.choices.edge = .left
        for (window, width) in [(1080.0, PanelSize.appearanceNarrowest), (1400, PanelSize.appearanceNarrow), (2000, PanelSize.appearance)] {
            app.windowSize = CGSize(width: window, height: 1000)
            #expect(app.menuWidth == width)
            let view = NSHostingView(rootView: AppearancePanel().environment(app).environment(\.scheme, app.now.scheme).frame(width: width, height: 1560).background(DS.Ink.stripTop).preferredColorScheme(.dark))
            view.frame = CGRect(x: 0, y: 0, width: width, height: 1560)
            let end = Date(timeIntervalSinceNow: 1)
            while Date() < end { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(15)) }
            #expect(view.fittingSize.width <= width)
            guard let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"], let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "menu-width-\(Int(width)).png"))
        }
    }
}
