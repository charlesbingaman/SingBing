import AppKit
import AVFAudio
import LivingColor
@testable import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// The equalizer's view model without a screen, and its page drawn to images with a generated sound in it.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct EqualizerViewTests {
    private func settle(_ desk: EqualizerDesk, from start: Double = 100, seconds: Double = 2) {
        for frame in 0...Int(seconds * 60) { desk.step(to: start + Double(frame) / 60) }
    }

    @Test func aDotSwingsToItsPlace() {
        let desk = EqualizerDesk(storage: nil)
        desk.step(to: 100)
        desk.take(.init(band: 3, grip: .dot))
        desk.pull(to: 800, gain: 7.33)
        #expect(desk.control.equalizer.bands[3].gain == 7.3, "the sound follows at once")
        #expect(desk.bands[3].gain == 0)
        var highest = 0.0
        for frame in 1...120 { desk.step(to: 100 + Double(frame) / 60); highest = max(highest, desk.bands[3].gain) }
        #expect(highest > 7.5 && highest < 11, "a small overshoot, not \(highest)")
        #expect(abs(desk.bands[3].gain - 7.3) < 0.01 && abs(desk.bands[3].frequency - 800) < 1)
        desk.letGo()
        #expect(desk.control.equalizer.bands[3].gain == 7.5)
        desk.undo()
        #expect(desk.control.equalizer.bands[3].gain == 0 && !desk.control.canUndo, "one drag is one step")
    }

    @Test func aDotResistsBeyondItsLimit() {
        let desk = EqualizerDesk(storage: nil)
        desk.take(.init(band: 2, grip: .dot))
        desk.pull(to: 250, gain: 22)
        settle(desk)
        #expect(desk.control.equalizer.bands[2].gain == 12)
        #expect(abs(desk.bands[2].gain - 13.5) < 0.05)
        desk.letGo()
        settle(desk, from: 103)
        #expect(abs(desk.bands[2].gain - 12) < 0.01)
    }

    @Test func withoutMotionNothingSwings() {
        let desk = EqualizerDesk(storage: nil)
        desk.isStill = true
        desk.change { $0.move(1, to: 100, gain: -6) }
        #expect(!desk.step(to: 100))
        #expect(desk.bands[1].gain == -6)
    }

    @Test func itRestsWhenNothingMoves() {
        let desk = EqualizerDesk(storage: nil)
        desk.change { $0.move(1, to: 100, gain: 6) }
        desk.isMono = true
        #expect(desk.step(to: 100))
        settle(desk, from: 100.1, seconds: 4)
        #expect(!desk.step(to: 105))
        #expect(desk.look == .mono)
    }

    @Test func aLockedDeskTakesNothing() {
        let desk = EqualizerDesk(storage: nil)
        desk.isLocked = true
        desk.take(.init(band: 0, grip: .dot)); desk.pull(to: 60, gain: 5); desk.nudge { $0.level = 3 }; desk.change { $0.level = 3 }
        #expect(desk.held == nil && desk.control.equalizer == .flat)
    }

    @Test func theMapGoesBothWays() {
        let map = PlotMap(size: CGSize(width: 1400, height: 420))
        for hertz in [20.0, 440, 20000] { #expect(abs(map.frequency(map.x(hertz)) - hertz) < 0.01) }
        for gain in [-12.0, 0, 7.5] { #expect(abs(map.gain(map.y(gain)) - gain) < 1e-9) }
        for gain in [-12.0, 0, 7.5] { #expect(abs(MixerMap.gain(MixerMap.thumb(gain, 104), 104) - gain) < 1e-9) }
        // Where two ranges meet, the sound belongs to both alike.
        let (band, next, share) = EqualizerPlotView.owners(1.5, [1, 2, 4])
        #expect(band == 0 && next == 1 && abs(share - 0.5) < 1e-6)
    }

    /// Real events of the mouse and the keyboard, as the window would deliver them.
    @Test func handsAndKeysMoveTheCurve() throws {
        _ = NSApplication.shared
        let desk = EqualizerDesk(storage: nil), plot = EqualizerPlotView(desk), size = CGSize(width: 1400, height: 420), map = PlotMap(size: size)
        desk.isStill = true
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = plot
        plot.layoutSubtreeIfNeeded()
        desk.step(to: 100)
        func band(_ place: Int) -> Equalizer.Band { desk.control.equalizer.bands[place] }
        func point(_ hertz: Double, _ gain: Double) -> CGPoint { CGPoint(x: map.x(hertz), y: size.height - map.y(gain)) }
        func mouse(_ type: NSEvent.EventType, _ at: CGPoint, clicks: Int = 1, _ flags: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            switch type { case .leftMouseDown: plot.mouseDown(with: event); case .leftMouseDragged: plot.mouseDragged(with: event); default: plot.mouseUp(with: event) }
            desk.step(to: 100)
        }
        func key(_ code: UInt16, _ word: String = "", _ flags: NSEvent.ModifierFlags = []) throws {
            plot.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: word, charactersIgnoringModifiers: word, isARepeat: false, keyCode: code)))
        }
        let start = band(3).frequency
        try mouse(.leftMouseDown, point(start, 0))
        #expect(desk.held == .init(band: 3, grip: .dot) && desk.selected == 3)
        try mouse(.leftMouseDragged, point(900, 6))
        #expect(abs(band(3).frequency - 900) < 5 && abs(band(3).gain - 6) < 0.11)
        #expect(band(2).gain == 0 && band(4).gain == 0, "the others keep their own")
        try mouse(.leftMouseUp, point(900, 6))
        #expect(desk.held == nil && band(3).gain == 6)
        // With Option a quarter of the way.
        try mouse(.leftMouseDown, point(band(3).frequency, 6))
        try mouse(.leftMouseDragged, point(band(3).frequency, 2), .option)
        #expect(abs(band(3).gain - 5) < 0.11, "\(band(3).gain)")
        try mouse(.leftMouseUp, point(900, 2))
        // Twice on the dot brings it back to zero.
        try mouse(.leftMouseDown, point(band(3).frequency, band(3).gain), clicks: 2)
        #expect(band(3).gain == 0)
        // Nowhere near a dot nothing is taken.
        try mouse(.leftMouseDown, point(900, -11))
        #expect(desk.held == nil)
        try key(126); try key(126)
        #expect(band(3).gain == 1)
        try key(124)
        #expect(desk.selected == 4)
        let pitch = band(4).frequency
        try key(124, "", .shift)
        #expect(abs(band(4).frequency / pitch - 1.06) < 0.001)
        let wide = band(4).width
        try key(24, "=")
        #expect(band(4).width > wide)
        #expect((plot.accessibilityValue() as? String)?.hasPrefix("Band 5, Bell") == true)
        #expect(plot.accessibilityPerformIncrement() && band(4).gain == 0.5)
        window.contentView = nil
    }

    /// Black and white means that: no mark, meter or warning has a hue.
    @Test func theTechnicalStyleHasNoHue() {
        let mono = EqualizerLook.mono
        for color in mono.marks + [mono.near, mono.clip, mono.out] { #expect(color == [1, 1, 1]) }
        #expect(EqualizerLook.between(0) == .color && EqualizerLook.between(1) == .mono)
    }

    // MARK: Pictures

    /// Another way to look at the page for each picture.
    private struct Shot {
        var name: String, size = CGSize(width: 1700, height: 863), seconds = 0.7, loud: Float = 1
        var set: (EqualizerDesk) -> Void = { _ in }
    }
    @Test(arguments: [false, true]) func pictures(isMono: Bool) async throws {
        guard let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"] else { return }
        _ = NSApplication.shared
        let shots = [
            Shot(name: "16-inch", seconds: 3.4),
            Shot(name: "tall", size: CGSize(width: 1700, height: 1048)),
            Shot(name: "narrow", size: CGSize(width: 1080, height: 1000)),
            Shot(name: "large", size: CGSize(width: 1728, height: 824)),
            Shot(name: "low", size: CGSize(width: 1440, height: 572)),
            Shot(name: "1280x800", size: CGSize(width: 1280, height: 467)),
            Shot(name: "1080x700", size: CGSize(width: 1080, height: 367)),
            Shot(name: "drag") { $0.take(.init(band: 3, grip: .dot)) },
            Shot(name: "hover") { $0.hovered = .init(band: 4, grip: .dot) },
            Shot(name: "focus") { $0.isKeyed = true },
            Shot(name: "mute-solo") { $0.change { $0.solo = [3, 4]; $0.muted = [6] } },
            Shot(name: "cut") { $0.change { $0.change(0) { $0.kind = .lowCut } }; $0.selected = 0 },
            Shot(name: "limited") { $0.change { $0.change(3) { $0.width = 2.5 } } },
            Shot(name: "near-clip", seconds: 1.05, loud: 1.85) { $0.change { $0 = .flat } },
            Shot(name: "clip", loud: 2.5) { $0.change { $0 = .flat } },
            Shot(name: "apple-music") { $0.isLocked = true },
        ]
        for shot in shots {
            let desk = EqualizerDesk(storage: nil)
            desk.isMono = isMono
            desk.songPlace = { 72 }
            desk.change {
                for (band, place) in [(38.0, 4.5), (120, -3), (270, 1.5), (867, 7.5), (1900, -4), (4100, 2), (8300, 5), (14500, -2)].enumerated() { $0.move(band, to: place.0, gain: place.1) }
            }
            desk.selected = 3
            try await draw(desk, "eq-\(shot.name)-\(isMono ? "mono" : "color")", shot, folder)
        }
    }

    /// The first sound comes a moment after Play. Until then the drawing must not fall asleep, or it would stay so.
    @Test func drawsFromTheFirstSound() {
        let desk = EqualizerDesk(storage: nil)
        for picture in 1...60 { desk.step(to: 10 + Double(picture) / 60) }
        #expect(!desk.step(to: 12), "Nothing moves while it is quiet")
        desk.isPlaying = true
        #expect(desk.step(to: 12.1))
        desk.isLocked = true
        #expect(!desk.step(to: 14), "Apple Music can't be heard here")
        desk.isLocked = false; desk.isPlaying = false
        #expect(!desk.step(to: 16))
    }

    /// Each control of the page is dragged as a hand would, and clicks where docs/design-system/HAPTICS.md says.
    @Test func whereItClicks() {
        var now = 500.0, made: [Clicks.Click] = [], isByHand = true
        let clicks = Clicks { _ in }
        (clicks.clock, clicks.hand, clicks.heard) = ({ now }, { isByHand }, { made.append($0); print("MEASURED click \($0.control) \($0.kind) \($0.time)") })
        let desk = EqualizerDesk(storage: nil, clicks: clicks)
        /// From one value to another within a second. Returns the kinds that clicked and whether the mark was nudged.
        func go(_ mark: EqualizerDesk.Mark, _ from: Double, _ to: Double, _ move: (Double) -> Void) -> ([Clicks.Kind], Bool) {
            made = []
            var isSeen = false
            for picture in 0...60 {
                now += 1 / 60.0
                move(from + (to - from) * Double(picture) / 60)
                desk.step(to: now)
                if desk.nudge(of: mark) > 0 { isSeen = true }
            }
            desk.letGo(settles: false)
            for _ in 0..<60 { now += 1 / 60.0; desk.step(to: now) }
            #expect(desk.nudge(of: mark) == 0, "it has settled")
            #expect(zip(made, made.dropFirst()).allSatisfy { $1.time - $0.time >= Clicks.apart - 1e-6 })
            return (made.map(\.kind), isSeen)
        }
        func dot(gain from: Double, _ to: Double) -> ([Clicks.Kind], Bool) { desk.take(.init(band: 3, grip: .dot)); return go(.dot(3), from, to) { desk.pull(to: 630, gain: $0) } }
        #expect(dot(gain: 0, 8) == ([], false), "nothing where it began, and nothing on the way")
        #expect(dot(gain: 8, -8) == ([.stop], true), "0 dB")
        #expect(dot(gain: -8, -20) == ([.edge], true), "-12 dB")
        #expect(dot(gain: -12, 14) == ([.stop, .edge], true))
        desk.take(.init(band: 3, grip: .dot))
        #expect(go(.dot(3), 630, 900) { desk.pull(to: $0, gain: 12) } == ([], false))
        desk.take(.init(band: 3, grip: .dot))
        #expect(go(.dot(3), 900, 630) { desk.pull(to: $0, gain: 12) } == ([.stop], true), "its first pitch")
        desk.take(.init(band: 0, grip: .dot))
        #expect(go(.dot(0), 40, 10) { desk.pull(to: $0, gain: 0) } == ([.edge], true), "the lowest pitch")

        let width = Equalizer.flat.bands[3].width
        desk.take(.init(band: 3, grip: .high))
        #expect(go(.width(3), width, 3) { desk.widen(to: desk.control.equalizer.bands[3].frequency * exp2($0)) } == ([.edge], true), "the widest")
        desk.take(.init(band: 3, grip: .high))
        #expect(go(.width(3), 2.5, 0.1) { desk.widen(to: desk.control.equalizer.bands[3].frequency * exp2($0)) } == ([.stop, .edge], true))

        for place in [5, EqualizerDesk.output] {
            func fader(_ from: Double, _ to: Double) -> ([Clicks.Kind], Bool) {
                go(.fader(place), from, to) { gain in let new = min(max((gain * 2).rounded() / 2, -12), 12); if new != desk.gain(place) { desk.nudge(fader: place) { desk.setGain(place, new, in: &$0) } } }
            }
            #expect(fader(0, 12) == ([.edge], true))
            #expect(fader(12, -12) == ([.stop, .edge], true), "the thumb of \(place)")
            isByHand = false
            #expect(fader(-12, 6) == ([], true), "with the keys it is only seen")
            isByHand = true
        }
        made = []
        desk.change { $0 = .flat }
        desk.undo()
        #expect(made.isEmpty, "presets and undo don't click")
    }

    /// Without color: outlines from -3 dB on, and while it clips the two highest blink twice a second.
    @Test func clippingIsSeenWithoutColor() {
        let frame = CGRect(x: 0, y: 0, width: 10, height: 132)
        func top(_ level: Float, _ isClipping: Bool, _ time: Double, _ look: EqualizerLook = .mono, isStill: Bool = false) -> [EqualizerPen.Shape] {
            var pen = EqualizerPen()
            MixerPainter.paintMeter(&pen, frame, level, MixerPainter.steps, look.out, look, isClipping: isClipping, time: time, isStill: isStill)
            return Array(pen.shapes.suffix(2))
        }
        #expect(top(-0.5, false, 0).allSatisfy { $0.stroke == 1 } && top(-2, false, 0).map(\.stroke) == [1, 0])
        #expect(top(-0.5, false, 0, .color).allSatisfy { $0.stroke == 0 && $0.color == EqualizerPen.solid(EqualizerLook.color.near) })
        #expect(top(0, true, 0, .color).allSatisfy { $0.color == EqualizerPen.solid(EqualizerLook.color.clip) })
        let lights = (0..<100).map { top(0, true, Double($0) / 100 + 0.001)[0].color.w }
        #expect(zip(lights, lights.dropFirst()).count { $0 < $1 } == 1 && lights.first == 1, "on, and on again once within a second")
        #expect((0..<100).allSatisfy { top(0, true, Double($0) / 100, isStill: true)[0].color.w == 1 }, "steady where motion is reduced")
    }

    /// A right click meets the menu of the preset under the pointer, and the app's own ones have none.
    @Test func ownPresetsHaveAMenu() async throws {
        _ = NSApplication.shared
        let control = EqualizerControl(storage: nil)
        control.edit { $0.move(2, to: 250, gain: 5) }
        control.keep(as: "Mine")
        var asked: [String] = []
        let bar = PresetBar(control: control, rename: { asked.append("rename " + $0.name) }, delete: { asked.append("delete " + $0.name) })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: bar.fixedSize().frame(width: 700, height: 60, alignment: .leading))
        window.contentView = view
        for _ in 0..<5 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30)) }
        defer { PopMenu.shared.eventForTests = nil; PopMenu.shared.close(); window.contentView = nil }
        // From left to right until the right edge, whatever the words' widths are.
        var found: [[String]] = []
        for x in stride(from: 10.0, to: 690, by: 10) {
            let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: x, y: 30), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            PopMenu.shared.eventForTests = click
            view.hitTest(CGPoint(x: x, y: 30))?.rightMouseDown(with: click)
            guard let level = PopMenu.shared.levels.first else { continue }
            found.append(level.items.map(\.title))
            if found.count == 1 { PopMenu.shared.choose(0, in: level.id) } else if found.count == 2 { PopMenu.shared.choose(1, in: level.id) } else { PopMenu.shared.close() }
        }
        #expect(found.count > 2 && found.count < 12, "only the one that was saved")
        #expect(Set(found) == [["Rename…", "Delete"]] && asked == ["rename Mine", "delete Mine"])
    }

    /// What the whole page costs with music in it, at 60 pictures a second. Only on request.
    @Test func cost() async throws {
        guard ProcessInfo.processInfo.environment["SINGBING_COST"] != nil else { return }
        _ = NSApplication.shared
        let desk = EqualizerDesk(storage: nil), size = CGSize(width: 1700, height: 863)
        desk.change { for band in 0..<8 { $0.move(band, to: $0.bands[band].frequency, gain: band.isMultiple(of: 2) ? 4 : -3) } }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: EqualizerPage(desk: desk, isPlaying: true).preferredColorScheme(.dark))
        view.frame = CGRect(origin: .zero, size: size)
        window.contentView = view
        for _ in 0..<8 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
        desk.scope.watch(true)
        let sound = Self.sound.prefix(96000), kernel = EqualizerKernel(core: desk.control.core, rate: 48000)
        desk.control.core.use(rate: 48000)
        var (left, right) = (sound.map(\.x), sound.map(\.y))
        let canvases = Self.canvases(in: view)
        func used() -> Double { var info = rusage(); getrusage(RUSAGE_SELF, &info); return [info.ru_utime, info.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 } }
        for (rate, draws) in [(60, false), (60, true), (120, false), (120, true)] {
            let begin = CACurrentMediaTime(), before = used(), size = 48000 / rate
            var slowest = 0.0, late = 0, skipped = 0
            for frame in 0..<rate * 8 {
                let now = CACurrentMediaTime(), start = frame % (sound.count / size) * size
                left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in _ = kernel.process(l.baseAddress! + start, r.baseAddress! + start, size, hostTime: AVAudioTime.hostTime(forSeconds: now)) } }
                desk.step(to: now + 1 / Double(rate))
                if draws, !EqualizerCanvas.draw(canvases) { skipped += 1 }
                let took = CACurrentMediaTime() - now
                slowest = max(slowest, took)
                if took > 1 / Double(rate) { late += 1 }
                try await Task.sleep(for: .seconds(max(0, begin + Double(frame + 1) / Double(rate) - CACurrentMediaTime())))
            }
            print("MEASURED \(rate) pictures, \(draws ? "sound, meters and drawing" : "sound and meters"): \((used() - before) / (CACurrentMediaTime() - begin) * 100) % of a core, slowest \(slowest * 1000) ms, \(late) late, \(skipped) left out")
        }
        var chip = 0.0
        for canvas in Self.canvases(in: view) { _ = await canvas.picture(); _ = await canvas.picture(); chip += canvas.chipTime }
        print("MEASURED graphics chip: \(chip * 1000) ms for one picture")
        desk.scope.watch(false)
        window.contentView = nil
    }

    /// Invented music: chords with overtones, a bass and noise like a cymbal, a little different left and right.
    private static let sound: [SIMD2<Float>] = {
        var noise = SystemRandomNumberGenerator(), last = SIMD2<Float>.zero
        var tones: [(Double, Double)] = []
        for note in [220.0, 277.2, 329.6, 440] { for overtone in 1...12 { let n = Double(overtone); tones.append((note * n * 2 * .pi, 0.05 / pow(n, 0.9))) } }
        return (0..<48000 * 7 / 2).map { (frame: Int) -> SIMD2<Float> in
            let t = Double(frame) / 48000, beat = (t * 2).truncatingRemainder(dividingBy: 1)
            let deep: Double = sin(t * 55 * 2 * .pi) * 0.3 * exp(-2 * beat)
            let low: Double = deep + sin(t * 110 * 2 * .pi) * 0.08
            var chord = 0.0
            for (place, tone) in tones.enumerated() { chord += sin(t * tone.0 + Double(place)) * tone.1 }
            let wide = sin(t * 660 * 2 * .pi) * 0.05
            let hiss = SIMD2<Float>(Float.random(in: -1...1, using: &noise), Float.random(in: -1...1, using: &noise))
            let high = hiss - last * 0.7
            last = hiss
            let strong = Float(0.04 * (0.3 + exp(-6 * beat))), both = low + chord
            let music = SIMD2<Float>(Float(both + wide), Float(both - wide))
            return music * 0.8 + high * strong
        }
    }()

    private func draw(_ desk: EqualizerDesk, _ name: String, _ shot: Shot, _ folder: String) async throws {
        // As in the app: the living colors, over them the page's own ground, and the page with a margin.
        let full = shot.size, colors = CGColor(srgbRed: 0.1, green: 0.12, blue: 0.24, alpha: 1), neutral = CGColor(srgbRed: 11 / 255, green: 12 / 255, blue: 15 / 255, alpha: 1)
        let root = ZStack { Color(cgColor: colors); EqualizerGround(isMono: desk.isMono); EqualizerPage(desk: desk, isPlaying: true).padding(DS.Space.l) }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: full), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = NSHostingView(rootView: root.preferredColorScheme(.dark))
        view.frame = CGRect(origin: .zero, size: full)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        for _ in 0..<8 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
        let plot = try #require(Self.canvases(in: view).compactMap { $0.superview as? EqualizerPlotView }.first)
        // The real filters and meters, fed by hand.
        desk.show(in: plot)
        shot.set(desk)
        let kernel = EqualizerKernel(core: desk.control.core, rate: 48000), sound = Self.sound.prefix(Int(48000 * shot.seconds)).map { $0 * shot.loud }
        desk.control.core.use(rate: 48000)
        var (left, right) = (sound.map(\.x), sound.map(\.y)), now = CACurrentMediaTime()
        for start in stride(from: 0, to: sound.count - 800, by: 800) {
            if !desk.isLocked {
                let ticks = AVAudioTime.hostTime(forSeconds: now)
                left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in _ = kernel.process(l.baseAddress! + start, r.baseAddress! + start, 800, hostTime: ticks) } }
            }
            now += 1 / 60.0
            desk.step(to: now)
        }
        if shot.seconds > 3.2 { #expect(desk.numbers.shortTerm != nil && desk.numbers.since == "since 1:12", "every number is there after three seconds") }
        for _ in 0..<8 { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext
        for canvas in Self.canvases(in: view) {
            let frame = canvas.convert(canvas.bounds, to: view), image = try #require(await canvas.picture())
            let place = CGRect(x: frame.minX, y: full.height - frame.maxY, width: frame.width, height: frame.height)
            guard let plot = canvas.superview as? EqualizerPlotView else {
                // What the page scrolls out of sight stays out of the picture.
                let seen = canvas.convert(canvas.visibleRect, to: view)
                context.saveGState()
                context.clip(to: CGRect(x: seen.minX, y: full.height - seen.maxY, width: seen.width, height: seen.height))
                context.draw(image, in: place)
                context.restoreGState()
                continue
            }
            if desk.isLocked {
                // The words over a locked plot are in the page's own picture, on black. Light is added to them.
                context.saveGState()
                context.setBlendMode(.plusLighter)
                // Behind the words is their dark ground, which lets a fifth through.
                let words = CGRect(x: place.midX - 264, y: place.midY - 82, width: 528, height: 164)
                context.saveGState()
                context.addRect(place); context.addPath(CGPath(roundedRect: words, cornerWidth: 22, cornerHeight: 22, transform: nil)); context.clip(using: .evenOdd)
                context.draw(image, in: place)
                context.restoreGState()
                context.clip(to: words); context.setAlpha(0.2)
                context.draw(image, in: place)
                context.restoreGState()
            } else {
                context.setFillColor(.black); context.fill(place)
                context.draw(image, in: place)
                context.saveGState()
                context.translateBy(x: place.minX, y: place.maxY); context.scaleBy(x: 1, y: -1)
                plot.layer?.sublayers?.last { $0.zPosition == 1 }?.render(in: context)
                context.restoreGState()
            }
            // This way to a picture leaves out the plot's round corners and, under the canvas, its edge.
            let shape = CGPath(roundedRect: place, cornerWidth: DS.Radius.panel, cornerHeight: DS.Radius.panel, transform: nil)
            context.addRect(place); context.addPath(shape); context.setFillColor(desk.isMono ? neutral : colors); context.fillPath(using: .evenOdd)
            context.addPath(CGPath(roundedRect: place.insetBy(dx: 0.5, dy: 0.5), cornerWidth: DS.Radius.panel, cornerHeight: DS.Radius.panel, transform: nil))
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.14)); context.setLineWidth(1); context.strokePath()
        }
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: folder).appending(path: name + ".png"))
        window.contentView = nil
    }
    private static func canvases(in view: NSView) -> [EqualizerCanvas] { view.subviews.flatMap { ($0 as? EqualizerCanvas).map { [$0] } ?? canvases(in: $0) } }
}
