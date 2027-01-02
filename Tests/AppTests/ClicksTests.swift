import AppKit
import Testing
@testable import SingBing

@MainActor @Suite struct ClicksTests {
    /// Moves through the values, one each `every` seconds, and gives what was reached.
    private func run(_ notches: Notches, _ values: [Double], every: Double = 0.2) -> [(Double, Clicks.Kind)] {
        var notches = notches, found: [(Double, Clicks.Kind)] = []
        notches.begin(at: values[0])
        for (place, value) in values.enumerated().dropFirst() { if let kind = notches.move(to: value, at: Double(place) * every) { found.append((value, kind)) } }
        return found
    }

    @Test func neverCloserThanNinetyMilliseconds() {
        var felt = 0, clicks: [Clicks.Click] = []
        let shared = Clicks { _ in felt += 1 }
        shared.heard = { clicks.append($0) }
        for time in 0..<1000 { shared.click(time % 3 == 0 ? .stop : .tick, time % 2 == 0 ? "one" : "two", at: Double(time) / 100, isByHand: true) }
        #expect(felt == clicks.count && felt > 90)
        #expect(zip(clicks, clicks.dropFirst()).allSatisfy { $1.time - $0.time >= Clicks.apart - 1e-6 })
    }

    @Test func onlyByHandAndOnlyIfWanted() throws {
        var felt: [Clicks.Kind] = []
        let clicks = Clicks { felt.append($0) }
        #expect(!clicks.click(.stop, "key", at: 1, isByHand: false))
        clicks.isOn = false
        #expect(!clicks.click(.stop, "off", at: 2, isByHand: true))
        clicks.isOn = true
        #expect(clicks.click(.edge, "on", at: 2, isByHand: true) && felt == [.edge])
        let drag = try #require(NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        #expect(Clicks.isByHand(drag) && !Clicks.isByHand(key))
        func scroll(_ phase: Int64, _ momentum: Int64) throws -> NSEvent {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return try #require(NSEvent(cgEvent: event))
        }
        #expect(try Clicks.isByHand(scroll(2, 0)), "fingers on the trackpad")
        #expect(try !Clicks.isByHand(scroll(0, 2)), "it runs on by itself")
        #expect(try !Clicks.isByHand(scroll(0, 0)), "a wheel")
    }

    @Test func aStopClicksOnceForEachLanding() {
        let stop = Notches(stops: [.init(place: 0, reach: 0.25)], ends: -12...12, endReach: 0.5)
        #expect(run(stop, [3, 1, 0.2, 0, -0.1, 0.1, 0]).map(\.0) == [0.2])
        #expect(run(stop, [3, 0, 1, 0]).count == 2, "left and back")
        #expect(run(stop, [3, -3]).map(\.1) == [.stop], "fast, right over it")
        #expect(run(stop, [0, 0.1, 1]).isEmpty, "it began there")
    }

    @Test func anEndClicksOnceAndWins() {
        let all = Notches(stops: [.init(place: 11.9, reach: 0.2)], ends: -12...12, endReach: 0.5, step: 1)
        #expect(run(all, [11.5, 12, 12, 12]).map(\.1) == [.edge])
        let ends = Notches(ends: 0...1, endReach: 0.02)
        #expect(run(ends, [0.5, 1, 0.99, 1, 0.9, 1, 0]).map(\.1) == [.edge, .edge, .edge])
        #expect(run(ends, [1, 1, 0.5]).isEmpty)
    }

    @Test func ticksOfAScale() {
        let volume = Notches(ends: 0...1, endReach: 0.02, step: 0.1)
        let slow = run(volume, stride(from: 0.45, through: 1.0001, by: 0.01).map { min($0, 1) }, every: 0.05)
        #expect(slow.map(\.1) == [.tick, .tick, .tick, .tick, .tick, .edge])
        #expect(run(volume, [0.55, 0.61, 0.595, 0.605, 0.595], every: 0.5).count == 1, "trembling on one place")
        let gaps = Notches(step: 1)
        #expect(run(gaps, [2.5, 3.5, 2.5, 3.5], every: 0.2).count == 3, "each jump of a gap")
    }

    @Test func fastTicksThinOut() {
        // 30 steps a second for 2 seconds.
        var notches = Notches(step: 0.1), times: [Double] = []
        notches.begin(at: 0)
        for picture in 1...240 { if notches.move(to: Double(picture) * 0.025, at: Double(picture) / 120) != nil { times.append(Double(picture) / 120) } }
        #expect(times.count <= 16 && times.count >= 8, "\(times.count)")
        #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= Notches.ticksApart - 1e-9 })
    }

    /// Scrubs at so many seconds of the song a second, and gives the times of the clicks that are really made.
    private func scrub(_ speed: Double, from start: Double = 0.1, for seconds: Double = 2, events: Double = 120) -> [Double] {
        var notches = Notches.song, times: [Double] = []
        let clicks = Clicks { _ in }
        clicks.heard = { times.append($0.time) }
        notches.begin(at: start)
        for event in 1...Int(seconds * events) {
            let now = Double(event) / events
            if let kind = notches.move(to: start + now * speed, at: now) { clicks.click(kind, "progress", at: now, apart: Notches.songApart, isByHand: true) }
        }
        return times
    }

    @Test func everyFiveSecondsOfTheSong() {
        #expect(run(.song, [0.1, 4.9, 5, 7, 12, 9.9, 4, 0]).map(\.1) == [.tick, .tick, .tick, .tick, .tick], "5, 10, back over 10, 5 and 0, and nothing special anywhere")
        #expect(scrub(50).count == 20, "10 places a second, for 2 seconds")
        #expect(scrub(-50, from: 100.1).count == 20, "and back")
        #expect(scrub(0).isEmpty)
    }

    @Test func fasterIsNeverSlowerAndStaysEven() {
        for events in [60.0, 120] {
            var before = 0
            for speed in stride(from: 10.0, through: 1000, by: 10) {
                let times = scrub(speed, events: events)
                #expect(times.count >= before - 1, "\(speed) at \(events): \(times.count) after \(before)")
                before = max(before, times.count)
                let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
                #expect(gaps.allSatisfy { $0 >= Notches.songApart - 1e-6 })
                // At the top rate, no more uneven than the pointer's own events.
                if speed >= 250, let least = gaps.min(), let most = gaps.max() { #expect(most - least < 1.01 / events, "\(speed) at \(events)") }
            }
        }
    }

    @Test func theNudgeSettles() {
        #expect(Nudge.strength(0) == 1 && Nudge.strength(Nudge.seconds) == 0 && Nudge.strength(-1) == 0)
        #expect(Nudge.strength(0.05) > Nudge.strength(0.1))
    }
}
