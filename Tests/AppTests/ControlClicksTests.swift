import AppKit
import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// Every control is dragged with real events, and its clicks are checked against docs/design-system/HAPTICS.md.
typealias ControlClicksTests = OneApp.ControlClicksTests
extension OneApp {
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct ControlClicksTests {
    /// Listens to the app's clicks as if a finger were on the trackpad.
    @MainActor final class Ear {
        var made: [Clicks.Click] = []
        var kinds: [Clicks.Kind] { made.map(\.kind) }
        init() {
            Clicks.shared.isOn = true
            Clicks.shared.hand = { true }
            Clicks.shared.heard = { [weak self] in self?.made.append($0); print("MEASURED click \($0.control) \($0.kind) \($0.time)") }
        }
        func stop() {
            (Clicks.shared.heard, Clicks.shared.hand) = (nil, { Clicks.isByHand })
            #expect(zip(made, made.dropFirst()).allSatisfy { $1.time - $0.time >= ($1.control == "progress" ? Notches.songApart : Clicks.apart) - 1e-6 })
        }
    }
    private func scroll(_ x: Double, _ y: Double, _ phase: Int64, momentum: Int64 = 0) throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try #require(NSEvent(cgEvent: event))
    }
    private func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double = 20) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    @Test func progressBar() async throws {
        let ear = Ear(); defer { ear.stop() }
        var places: [Double] = [], ends = 0
        let bar = WaveView(frame: CGRect(x: 0, y: 0, width: 600, height: 40))
        // 200 seconds: 3 points are one second.
        bar.show(WaveBar(wave: [], seconds: 200, clock: SongClock(item: 1, seconds: 52), accent: .white, scrub: { places.append($0) }, endScrub: { ends += 1 }, skip: { _ in Issue.record("no jumps") }))
        try bar.mouseDown(with: mouse(.leftMouseDown, 6))
        // From 2 to 42 seconds, and back.
        for step in 1...40 { try bar.mouseDragged(with: mouse(.leftMouseDragged, 6 + Double(step) * 3)); try await Task.sleep(for: .milliseconds(15)) }
        #expect(ear.made.count == 8, "5 to 40: \(ear.made.count)")
        for step in 1...42 { try bar.mouseDragged(with: mouse(.leftMouseDragged, 126 - Double(step) * 3)); try await Task.sleep(for: .milliseconds(15)) }
        #expect(ear.made.count == 16 || ear.made.count == 17, "the same on the way back, and nothing more at the start: \(ear.made.count)")
        try bar.mouseUp(with: mouse(.leftMouseUp, 0))
        #expect(Set(ear.kinds) == [.tick] && ends == 1)
        // Nothing holds it: each event moves the song by the same.
        let steps = zip(places, places.dropFirst()).map { abs($1 - $0) }.filter { $0 > 0.001 }
        #expect(steps.allSatisfy { abs($0 - 1) < 0.001 })

        // Two fingers: 60 points are ten seconds, from 52 to 72.
        (ear.made, places) = ([], [])
        try bar.scrollWheel(with: scroll(0, 0, 1))
        for _ in 1...40 { try bar.scrollWheel(with: scroll(3, 0, 2)); try await Task.sleep(for: .milliseconds(15)) }
        try bar.scrollWheel(with: scroll(0, 0, 4))
        #expect(ear.made.count == 4 && ends == 2, "55, 60, 65 and 70: \(ear.made.count)")
        #expect(abs((places.last ?? 0) - 72) < 1, "\(places.last ?? 0)")
        // What runs on by itself does nothing.
        try bar.scrollWheel(with: scroll(30, 0, 0, momentum: 2))
        #expect(ear.made.count == 4 && ends == 2)
    }

    @Test func volume() async throws {
        let ear = Ear(); defer { ear.stop() }
        _ = NSApplication.shared
        struct Shown: View {
            @State var volume = Volume(level: 0.55)
            var body: some View { VolumeRoller(volume: volume, roll: { volume = Volume(level: volume.level + $0) }, mute: {}).frame(width: 200, height: 60).padding(20).background(.black).allowsWindowActivationEvents(true) }
        }
        let hand = DragTests.Hand(Shown(), CGSize(width: 240, height: 400))
        defer { hand.close() }
        try await hand.settle(0.4)
        // 200 points are the whole way. Up to full and a little more, then down to silent.
        // The part that takes the swipes, which a window on no screen doesn't find by itself.
        func pad(in view: NSView) -> NSView? { String(describing: type(of: view)).contains("Pad") ? view : view.subviews.lazy.compactMap { pad(in: $0) }.first }
        let roller = try #require(pad(in: hand.view))
        try roller.mouseDown(with: mouse(.leftMouseDown, 120, 200))
        for step in 1...50 { try roller.mouseDragged(with: mouse(.leftMouseDragged, 120, 200 + Double(step) * 2)); try await hand.settle(0.015) }
        #expect(ear.kinds == [.tick, .tick, .tick, .tick, .edge], "60, 70, 80 and 90 percent, and full: \(ear.kinds)")
        ear.made = []
        for step in 1...110 { try roller.mouseDragged(with: mouse(.leftMouseDragged, 120, 300 - Double(step) * 2)); try await hand.settle(0.015) }
        try await hand.settle(0.1)
        try roller.mouseUp(with: mouse(.leftMouseUp, 120, 80))
        #expect(ear.kinds == Array(repeating: .tick, count: 9) + [.edge], "\(ear.kinds)")
        // A flick runs on without a hand, so without a click.
        try await hand.settle(0.3)
        try roller.mouseDown(with: mouse(.leftMouseDown, 120, 0))
        for step in 1...3 { try roller.mouseDragged(with: mouse(.leftMouseDragged, 120, Double(step) * 6)); try await hand.settle(0.008) }
        ear.made = []
        try roller.mouseUp(with: mouse(.leftMouseUp, 120, 18))
        try await hand.settle(0.5)
        #expect(ear.made.isEmpty, "\(ear.made)")
    }

    @Test func sliders() async throws {
        let ear = Ear(); defer { ear.stop() }
        _ = NSApplication.shared
        struct Shown: View {
            @State var energy = 0.0
            @State var width = 8.0
            var body: some View {
                VStack(spacing: 20) {
                    GlideSlider(title: "Intensity", value: $energy, in: 0...1, stops: Preset.allCases.map(\.energy), hasEnds: false)
                    GlideSlider(title: "Width", value: $width, in: 8...24, stops: [14])
                }.frame(width: 400).padding(20).background(.black).allowsWindowActivationEvents(true)
            }
        }
        let hand = DragTests.Hand(Shown(), CGSize(width: 440, height: 160))
        defer { hand.close() }
        try await hand.settle(0.4)
        let way = 400 - 2 * GlideSlider.inset
        func drag(_ y: Double, _ from: Double, _ to: Double) async throws {
            ear.made = []
            hand.send(.leftMouseDown, CGPoint(x: 20 + GlideSlider.inset + from * way, y: y)); try await hand.settle(0.05)
            for step in 1...60 { hand.send(.leftMouseDragged, CGPoint(x: 20 + GlideSlider.inset + (from + (to - from) * Double(step) / 60) * way, y: y)); try await hand.settle(0.015) }
            hand.send(.leftMouseUp, CGPoint(x: 20 + GlideSlider.inset + to * way, y: y)); try await hand.settle(0.3)
        }
        let high = hand.view.fittingSize.height, top = (160 - high) / 2 + 20, tall = (high - 60) / 2
        try await drag(top + tall / 2, 0, 1)
        let named = Set(Preset.allCases.map(\.energy)).filter { $0 > 0.01 }.count
        #expect(ear.kinds == Array(repeating: .stop, count: named), "\(ear.kinds)")
        try await drag(top + tall * 1.5 + 20, 0, 1)
        #expect(ear.kinds == [.stop, .edge], "its default, and the end: \(ear.kinds)")
    }

    @Test func topBarOrder() async throws {
        let app = try await AppTests.app(), old = app.settings.choices.pageOrder
        defer { app.settings.choices.pageOrder = old }
        let ear = Ear(); defer { ear.stop() }
        let hand = DragTests.Hand(PageOrder().environment(app).environment(\.scheme, app.now.scheme).frame(width: 600, height: 60, alignment: .leading).background(.black).allowsWindowActivationEvents(true), CGSize(width: 600, height: 60))
        defer { hand.close() }
        try await hand.settle(0.4)
        // The first one to the end, one place after the other.
        hand.send(.leftMouseDown, CGPoint(x: 30, y: 30))
        try await hand.settle(0.05)
        for step in 1...60 { hand.send(.leftMouseDragged, CGPoint(x: 30 + Double(step) * 6, y: 30)); try await hand.settle(0.015) }
        hand.send(.leftMouseUp, CGPoint(x: 390, y: 30))
        try await hand.settle(0.5)
        #expect(app.settings.choices.pageOrder == Array(old.dropFirst()) + [old[0]])
        #expect(ear.kinds == Array(repeating: .stop, count: old.count - 1), "\(ear.kinds)")
    }

    @Test func songs() async throws {
        let app = try await AppTests.app()
        let songs = Array(try await app.library.tracks(sort: .title).prefix(9))
        app.play(songs, from: QueueSource(kind: .songs, name: "Songs"), at: 0)
        app.player.pause()
        app.player.edit { queue, place in queue.clear(.upNext, position: place) }
        app.perform(.showLibrary)
        let ear = Ear(); defer { ear.stop() }
        let hand = DragTests.Hand(app)
        defer { hand.close() }
        try await hand.settle(1)
        let list = try #require(Carry.shared.spots.values.map(\.frame).filter { $0.minX > 1100 && $0.height > 200 }.min { $0.height < $1.height })
        func row(_ n: Double) -> CGPoint { CGPoint(x: list.midX, y: list.minY + 44 + 38 + 44 + 68 * (n + 0.5)) }
        try await hand.pull(from: row(1), to: row(3))
        #expect(ear.kinds == [.tick, .tick], "two gaps further: \(ear.kinds)")
        try await hand.drop()
        #expect(ear.kinds == [.tick, .tick, .stop], "the drop")
        app.undo()
        try await hand.settle()
        // Where nothing takes it, it goes back without a click.
        try await hand.pull(from: row(1), to: CGPoint(x: 700, y: 900))
        ear.made = []
        try await hand.drop()
        #expect(ear.made.isEmpty, "\(ear.made)")

        // The strip, at a new edge and then at the one where it is.
        ear.made = []
        let old = app.edge, size = app.windowSize
        app.dropStrip(at: CGPoint(x: size.width / 2, y: 5))
        #expect(ear.kinds == [.stop])
        app.dropStrip(at: CGPoint(x: size.width / 2, y: 5))
        #expect(ear.made.count == 1)
        app.dock(old)

        // Switched off.
        ear.made = []
        app.perform(.trackpadClicks)
        #expect(!app.settings.choices.trackpadClicks && app.commandContext.title(of: .trackpadClicks) == "Turn Trackpad Clicks On")
        try await hand.pull(from: row(1), to: row(3))
        try await hand.drop()
        #expect(ear.made.isEmpty)
        app.undo()
        app.perform(.trackpadClicks)
        #expect(app.settings.choices.trackpadClicks && app.commandContext.title(of: .trackpadClicks) == "Turn Trackpad Clicks Off")
    }
}
}
