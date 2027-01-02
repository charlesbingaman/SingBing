import AppKit
import Playback
import QuartzCore
import Shared
@testable import SingBing
import SwiftUI
import Testing

extension OneApp {
/// The equalizer in the whole window while music plays, with real events that find their own way to it.
@MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct RunningEqualizerTests {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func fader(_ name: String, in hand: DragTests.Hand) throws -> NSView { try #require(all(hand.view).first { $0.accessibilityLabel() == name }) }
    private func plot(in hand: DragTests.Hand) throws -> EqualizerPlotView { try #require(all(hand.view).compactMap { $0 as? EqualizerPlotView }.first) }
    private func open() async throws -> (AppModel, DragTests.Hand) {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.player.volume.isMuted = true
        app.equalizer.control.reset()
        app.play(songs, from: source, at: 0)
        app.songView = .equalizer
        let hand = DragTests.Hand(app)
        try await hand.settle(1.2)
        return (app, hand)
    }
    /// A window on no screen gets no pictures, so the page's clock is turned by hand. The sound is real.
    private func runs(_ desk: EqualizerDesk, _ what: String, seconds: Double = 8, _ isTrue: () -> Bool) async throws {
        let end = CACurrentMediaTime() + seconds
        while !isTrue() {
            if CACurrentMediaTime() > end { Issue.record("Waited in vain for \(what)"); return }
            desk.step(to: CACurrentMediaTime()); try await Task.sleep(for: .milliseconds(16))
        }
    }
    private func scroll(_ hand: DragTests.Hand, _ point: CGPoint, _ x: Double, _ y: Double, _ phase: Int64) throws {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        let made = try #require(NSEvent(cgEvent: event)), place = hand.view.convert(point, to: nil)
        hand.view.hitTest(hand.view.superview?.convert(place, from: nil) ?? place)?.scrollWheel(with: made)
    }

    @Test func handsFindTheirWay() async throws {
        let (app, hand) = try await open(), desk = app.equalizer
        defer { hand.close(); app.songView = nil; desk.control.reset(); app.player.pause() }
        #expect(app.player.isPlaying && !desk.isLocked)
        let plot = try plot(in: hand), map = PlotMap(size: plot.bounds.size), area = plot.convert(plot.bounds, to: hand.view)
        print("MEASURED plot", area)
        func at(_ hertz: Double, _ gain: Double) -> CGPoint { CGPoint(x: area.minX + map.x(hertz), y: area.minY + map.y(gain)) }
        let first = desk.control.equalizer.bands[3].frequency
        hand.send(.mouseMoved, at(first, 0)); try await hand.settle(0.2)
        try await hand.pull(from: at(first, 0), to: at(900, 6)); try await hand.drop()
        #expect(abs(desk.control.equalizer.bands[3].frequency - 900) < 20 && abs(desk.control.equalizer.bands[3].gain - 6) < 0.3, "\(desk.control.equalizer.bands[3])")
        #expect(app.commandContext.canUndo)
        // The notice, the strip's drop and the songs take nothing of it.
        #expect(app.edge == .bottom && app.songView == .equalizer)
        app.perform(.undoQueue)
        #expect(desk.control.equalizer.bands[3].gain == 0)
        for name in ["Band 2 level", "Output level"] {
            let fader = try fader(name, in: hand), frame = fader.convert(fader.bounds, to: hand.view)
            try await hand.pull(from: CGPoint(x: frame.midX, y: frame.midY), to: CGPoint(x: frame.midX, y: frame.midY - 30)); try await hand.drop()
            let gain = name == "Output level" ? desk.control.equalizer.level : desk.control.equalizer.bands[1].gain
            print("MEASURED", name, frame, gain)
            #expect(gain > 2)
            try scroll(hand, CGPoint(x: frame.midX, y: frame.midY), 0, -20, 1); try scroll(hand, CGPoint(x: frame.midX, y: frame.midY), 0, -20, 2); try scroll(hand, CGPoint(x: frame.midX, y: frame.midY), 0, 0, 4)
            let after = name == "Output level" ? desk.control.equalizer.level : desk.control.equalizer.bands[1].gain
            #expect(after != gain, "Scrolling over \(name)")
        }
        try hand.picture("run-color")
    }

    @Test func aNewSongKeepsItOpen() async throws {
        let (app, hand) = try await open(), desk = app.equalizer
        defer { hand.close(); app.songView = nil; desk.control.reset(); app.player.pause() }
        desk.change { $0.move(1, to: 110, gain: 5) }
        // It only listens while it can be seen, which no one can here.
        #expect(!desk.scope.update(desk.control.equalizer, at: CACurrentMediaTime()))
        desk.show(in: try plot(in: hand))
        try await runs(desk, "the meters") { desk.numbers.momentary != nil }
        try await runs(desk, "the loudness") { desk.numbers.integrated != nil }
        print("MEASURED numbers before", desk.numbers)
        let curve = desk.control.equalizer
        for _ in 0..<3 {
            app.perform(.next); try await hand.settle(0.6)
            #expect(app.songView == .equalizer && !desk.isLocked && desk.control.equalizer == curve)
        }
        try await runs(desk, "the meters again") { desk.numbers.momentary != nil }
        print("MEASURED numbers after", desk.numbers)
        // A dot in the hand stays there when the song changes.
        desk.take(.init(band: 4, grip: .dot)); desk.pull(to: 1200, gain: 4)
        app.perform(.next); try await hand.settle(0.4)
        #expect(desk.held?.band == 4)
        desk.letGo()
        app.player.seek(to: 3); try await hand.settle(0.5)
        app.player.pause(); try await runs(desk, "silence") { desk.numbers.momentary == nil }
        print("MEASURED paused", desk.numbers)
        app.player.play(); try await runs(desk, "the meters after the pause") { desk.numbers.momentary != nil }
    }

    @Test func anAppleSongLocksItInPlace() async throws {
        let pretend = PretendApple(), app = try await AppTests.makeApp(pretend: pretend), desk = app.equalizer
        (app.apple.pause, app.apple.waits) = (.milliseconds(1), [.milliseconds(5), .milliseconds(5)])
        let own = app.index.all.values.sorted { $0.title < $1.title }
        app.player.volume.isMuted = true
        app.play(Array(own.prefix(3)), from: QueueSource(kind: .songs, name: "Songs"))
        desk.change { $0.move(2, to: 260, gain: 4) }
        let curve = desk.control.equalizer
        app.songView = .equalizer
        let hand = DragTests.Hand(app); defer { hand.close(); app.player.pause() }
        try await hand.settle(1)
        desk.take(.init(band: 2, grip: .dot))
        app.apple.play(PretendApple.song(2))
        try await AppTests.until("Apple's song") { app.player.current?.access == .protected }
        try await hand.settle(1)
        #expect(desk.isLocked && app.songView == .equalizer && desk.held == nil && desk.control.equalizer == curve)
        #expect(!app.commandContext.canUndo && !app.commandContext.canRedo)
        desk.change { $0.level = 5 }
        #expect(desk.control.equalizer == curve)
        try hand.picture("run-locked")
        app.play(Array(own.prefix(3)), from: QueueSource(kind: .songs, name: "Songs"))
        try await hand.settle(1)
        #expect(!desk.isLocked && app.songView == .equalizer && desk.control.equalizer == curve)
    }

    /// Escape gives up a drag first, then closes the sheet, and only then leaves the page.
    @Test func escapeGoesOneStepBack() async throws {
        let (app, hand) = try await open(), desk = app.equalizer
        defer { hand.close(); app.songView = nil; desk.control.reset(); app.player.pause() }
        let before = desk.control.equalizer, buttons = desk.control.summary
        let plot = try plot(in: hand), map = PlotMap(size: plot.bounds.size), area = plot.convert(plot.bounds, to: hand.view)
        let dot = CGPoint(x: area.minX + map.x(before.bands[3].frequency), y: area.minY + map.y(0))
        try await hand.pull(from: dot, to: CGPoint(x: dot.x + 60, y: dot.y - 40))
        #expect(desk.control.equalizer != before)
        #expect(app.escape() && desk.held == nil && desk.control.equalizer == before)
        try await hand.drop()
        #expect(desk.control.equalizer == before && desk.control.summary == buttons)
        let fader = try fader("Band 2 level", in: hand), frame = fader.convert(fader.bounds, to: hand.view), middle = CGPoint(x: frame.midX, y: frame.midY)
        try await hand.pull(from: middle, to: CGPoint(x: middle.x, y: middle.y - 30))
        #expect(desk.gain(1) > 2)
        #expect(app.escape() && desk.gain(1) == 0)
        try await hand.drop()
        #expect(desk.gain(1) == 0 && app.songView == .equalizer)
        desk.naming = .new
        #expect(app.escape() && desk.naming == nil && app.songView == .equalizer)
        #expect(app.escape() && app.songView == nil)
    }

    /// The graph gives way first, then the channels become compact, and then the page scrolls with everything whole.
    @Test func fitsTheWindow() async throws {
        let (app, first) = try await open(); first.close()
        defer { app.songView = nil; app.player.pause() }
        for (width, height, hasFaders, fits) in [(1728.0, 1117.0, true, true), (1728, 1080, true, true), (1500, 960, true, true), (1440, 900, false, true), (1280, 800, true, false), (1080, 700, true, false)] {
            let size = CGSize(width: width, height: height), hand = DragTests.Hand(app, size); defer { hand.close() }
            try await hand.settle(1)
            let plot = try plot(in: hand), scroll = try #require(plot.enclosingScrollView), needs = scroll.documentView?.frame.height ?? 0
            print("MEASURED fits", size, "plot", plot.frame.size, "needs", needs, "has", scroll.contentSize)
            #expect(plot.frame.height >= EQSize.plotLeast && (needs <= scroll.contentSize.height + 0.5) == fits, "\(size)")
            #expect(all(hand.view).contains { $0.accessibilityLabel() == "Band 1 level" } == hasFaders, "\(size)")
            try hand.picture("fits-\(Int(size.width))x\(Int(size.height))")
        }
    }
}
}
