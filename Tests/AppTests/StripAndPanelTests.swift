import AppKit
import Commands
import Foundation
import Playback
@testable import SingBing
import SwiftUI
import Testing

/// The strip, the notices and what happens behind an open panel.
extension DragTests {
    private func playing(_ app: AppModel) async throws {
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.play(songs, from: source, at: 0)
        app.player.pause()
    }
    private func bar(in view: NSView) -> WaveView? { (view as? WaveView) ?? view.subviews.lazy.compactMap { bar(in: $0) }.first }

    /// In the smallest window and a large one, flat and upright, with a song and without.
    @Test func stripEverywhere() async throws {
        let app = try await AppTests.app(), before = app.settings.choices, queue = app.player.queue
        defer { app.settings.choices = before; app.clearStop(); app.player.edit { new, _ in new = queue }; app.player.pause() }
        try await playing(app)
        app.perform(.showNowPlaying)
        for (name, size) in [("small", CGSize(width: 1080, height: 700)), ("large", CGSize(width: 1728, height: 1080))] {
            for edge in [Edge.bottom, .left] {
                app.settings.choices.edge = edge
                let hand = Hand(app, size)
                defer { hand.close() }
                try await hand.settle(1)
                let wave = try #require(bar(in: hand.view))
                #expect(wave.bounds.width > 20 && wave.bounds.height > 20)
                #expect((wave.accessibilityValue() as? String)?.contains(" of ") == true)
                app.perform(.stopAfterAlbum)
                app.perform(.sleep30)
                app.turnVolume { $0.roll(by: 0.03) }
                try await hand.settle(0.4)
                try hand.picture("strip-\(name)-\(edge)")
                app.perform(.sleepOff)
                app.clearStop()
            }
        }
        app.settings.choices.edge = .bottom
        app.player.edit { queue, _ in queue = PlayQueue() }
        #expect(app.player.current == nil && !app.commandContext.isAvailable(.next))
        for edge in [Edge.bottom, .left] {
            app.settings.choices.edge = edge
            let hand = Hand(app, CGSize(width: 1080, height: 700))
            defer { hand.close() }
            try await hand.settle(1)
            #expect(bar(in: hand.view)?.accessibilityValue() as? String == "Nothing playing")
            try hand.picture("strip-nothing-\(edge)")
        }
    }

    /// A window that gets smaller shows the whole page, with the customization menu and without it.
    @Test func aSmallerWindowShowsTheWholePage() async throws {
        let app = try await AppTests.app(), before = app.settings.choices
        defer { app.panel = nil; app.settings.choices = before }
        app.settings.choices.edge = .bottom
        app.perform(.showLibrary)
        let hand = Hand(app, CGSize(width: 1728, height: 1080))
        defer { hand.close() }
        for isOpen in [false, true] {
            app.panel = isOpen ? .appearance : nil
            for width in [1728.0, 1300, 1080, 1500] {
                let size = CGSize(width: width, height: width * 0.625)
                hand.window.setContentSize(size); hand.view.setFrameSize(size)
                try await hand.settle(0.8)
                let page = Carry.shared.page
                #expect(abs(Double(app.windowSize.width) - width) < 0.5, "The window is \(app.windowSize.width) for \(width), menu \(isOpen)")
                #expect(page.minX >= 0 && page.maxX <= width + 0.5 && abs(page.width - app.pageWidth) < 1, "\(page) in \(width), menu \(isOpen)")
                if width == 1080 { try hand.picture("smaller-\(isOpen)") }
            }
        }
    }

    /// Nothing behind a panel answers, and a click beside it closes it. The notice is above it and does.
    @Test func panelCovers() async throws {
        let app = try await AppTests.app(), before = app.settings.choices
        defer { app.panel = nil; app.settings.choices = before; app.dismissNotice() }
        try await playing(app)
        app.settings.choices.edge = .bottom
        app.perform(.showNowPlaying)
        let hand = Hand(app, CGSize(width: 1080, height: 700))
        defer { hand.close() }
        try await hand.settle(1)
        let wave = try #require(bar(in: hand.view)), middle = wave.convert(CGPoint(x: wave.bounds.midX, y: wave.bounds.midY), to: hand.view)
        // NSHostingView counts from the top, as the hand does.
        try await hand.click(middle)
        let place = app.player.position
        #expect(place > 1, "The bar answers while nothing is open")
        for panel in [AppModel.Panel.shortcuts, .search, .useFolder(URL(filePath: "/tmp/Other Music", directoryHint: .isDirectory)), .importPlaylists] {
            app.show(panel)
            try await hand.settle(0.6)
            try hand.picture("panel-\(String(describing: panel).prefix(6))")
            // On the bar, and where the search panel has its lower edge and no command.
            try await hand.click(CGPoint(x: middle.x + 120, y: middle.y + 15))
            #expect(abs(app.player.position - place) < 0.01, "The strip is covered by \(panel)")
            // The list of shortcuts is so large that it lies there itself.
            if app.panel != nil { try await hand.click(CGPoint(x: 12, y: 690)) }
            #expect(app.panel == nil, "A click beside it closes \(panel)")
            try await hand.settle(0.5)
        }
        var pressed = 0
        app.show(.shortcuts)
        app.say("Removed 3 songs", action: .init(title: "Undo") { pressed += 1 })
        try await hand.settle(0.6)
        try hand.picture("notice-above-panel")
        // In the middle of the page, 16 points above its lower edge. The button is at the right end.
        let y = 700 - app.stripReach(.bottom) - app.settings.choices.gapWidth - DS.Space.n - DS.Size.touch / 2
        for x in stride(from: 660.0, through: 560, by: -20) where pressed == 0 && app.panel != nil { try await hand.click(CGPoint(x: x, y: y)) }
        #expect(pressed == 1)
        #expect(app.panel == .shortcuts)
    }

    /// A dropped folder asks first, and everything else gets an answer.
    @Test func whatIsDropped() async throws {
        let app = try await AppTests.app()
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing drop \(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let list = base.appending(path: "Evening.m3u8"), song = base.appending(path: "Song.mp3")
        for file in [list, song] { try Data().write(to: file) }
        guard case .ready(let here) = app.folderStatus else { Issue.record("No folder"); return }
        #expect(app.look(at: here) == .sameFolder)
        #expect(app.look(at: base) == .folder)
        #expect(app.look(at: list) == .playlists)
        #expect(app.look(at: song) == .other)
        #expect(app.look(at: try #require(URL(string: "https://example.com/music"))) == .other)
    }

    /// The light only runs while a song is being started.
    @Test func waiting() {
        let clock = SongClock(item: 1, seconds: 63, isRunning: false)
        func view(_ isWaiting: Bool) -> WaveBar { WaveBar(wave: [], seconds: 240, clock: clock, isWaiting: isWaiting, accent: .white, scrub: { _ in }, endScrub: {}, skip: { _ in }) }
        let bar = WaveView(frame: CGRect(x: 0, y: 0, width: 300, height: 40))
        bar.show(view(false))
        bar.layout()
        #expect(!bar.isShowingWait)
        #expect(bar.accessibilityValue() as? String == "1 minute, 3 seconds of 4 minutes")
        bar.show(view(true))
        #expect(bar.isShowingWait)
        #expect(bar.accessibilityValue() as? String == "Starting")
        bar.show(view(false))
        #expect(!bar.isShowingWait)
    }

    /// Increase Contrast makes the quiet text and the lines stronger by itself.
    @Test func contrast() async throws {
        let app = try await AppTests.app()
        defer { DS.Ink.strongForTests = false; app.panel = nil }
        func alphas() -> [Double] {
            [DS.Ink.secondary, DS.Ink.tertiary, DS.Ink.off, DS.Ink.line, DS.Ink.edge, DS.Ink.stripEdge].map { Double(NSColor($0).usingColorSpace(.sRGB)?.alphaComponent ?? 0) }
        }
        let normal = alphas()
        #expect(abs(normal[1] - 0.62) < 0.01)
        DS.Ink.strongForTests = true
        #expect(zip(normal, alphas()).allSatisfy { $0 + 0.1 < $1 })
        try await playing(app)
        let hand = Hand(app, CGSize(width: 1080, height: 700))
        defer { hand.close() }
        try await hand.settle(1)
        try hand.picture("contrast")
    }

    /// The small window, with a song and with a notice.
    @Test func miniPlayer() async throws {
        let app = try await AppTests.app(), wasVisible = app.isVisible, opens = app.openWindow
        defer { app.isVisible = wasVisible; app.openWindow = opens; app.dismissNotice(); app.isMini = false }
        try await playing(app)
        let hand = Hand(MiniPlayer().environment(app), CGSize(width: 400, height: 132))
        defer { hand.close() }
        try await hand.settle(0.8)
        try hand.picture("mini-song")
        var opened: [Windows] = []
        app.openWindow = { opened.append($0) }
        try await hand.click(CGPoint(x: 60, y: 66))
        #expect(opened.contains(.main), "The cover leads to the main window")
        app.isVisible = false
        app.turnVolume { $0.roll(by: 0.04) }
        try await hand.settle(0.3)
        try hand.picture("mini-volume")
        app.say("Removed 3 songs", action: .init(title: "Undo") {})
        try await hand.settle(0.5)
        try hand.picture("mini-notice")
    }
}
