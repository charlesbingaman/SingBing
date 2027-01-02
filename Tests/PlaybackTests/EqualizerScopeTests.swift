import Foundation
import Shared
import Testing
@testable import Playback

@Suite struct EqualizerScopeTests {
    /// Puts sound through the kernel in blocks, as the engine does, and measures it like a view at 60 pictures a second.
    func measure(_ sound: [SIMD2<Float>], _ equalizer: Equalizer = .flat, rate: Double = 48000) -> EqualizerScope {
        let core = EqualizerCore(equalizer)
        core.use(rate: rate)
        let kernel = EqualizerKernel(core: core, rate: rate), scope = EqualizerScope(core)
        scope.watch(true)
        var place = 0, time = 1.0
        while place + 800 <= sound.count {
            var left = sound[place..<place + 800].map(\.x), right = sound[place..<place + 800].map(\.y)
            _ = kernel.process(&left, &right, 800, hostTime: 0)
            place += 800
            time += 800 / rate
            scope.update(equalizer, at: time)
        }
        return scope
    }

    /// The standard's own check: a full tone of 997 Hz on one side reads -3.01 LUFS.
    @Test(arguments: [44100.0, 48000, 96000]) func loudnessIsThatOfTheStandard(_ rate: Double) throws {
        let tone = EqualizerTests.tone(997, Int(rate * 4), rate: rate, size: 1).map { SIMD2($0.x, 0) }
        let scope = measure(tone, rate: rate)
        for value in [scope.momentary, scope.shortTerm, scope.integrated] { #expect(abs(try #require(value) + 3.01) < 0.05) }
    }

    @Test func quietPartsDoNotCountInTheWhole() throws {
        let loud = EqualizerTests.tone(997, 240_000, size: 0.1), quiet = EqualizerTests.tone(997, 240_000, size: 0.001)
        let scope = measure(loud + quiet)
        #expect(abs(try #require(scope.integrated) + 20) < 0.3)
        #expect(try #require(scope.momentary) < -55)
        scope.restart()
        #expect(scope.integrated == nil && scope.truePeak == nil)
    }

    /// Every sample of this tone lies 3 dB below the top of its wave.
    @Test func truePeakLiesBetweenTheSamples() throws {
        let tone = (0..<48000).map { SIMD2(repeating: Float(sin(Double($0) * .pi / 2 + .pi / 4) * 0.5)) }
        let scope = measure(tone)
        #expect(abs(try #require(scope.truePeak) + 6.02) < 0.2)
        #expect(abs(scope.left.level + 9.03) < 0.1)
    }

    @Test(arguments: [60.0, 440, 3000, 12000]) func theSpectrumShowsATone(_ hertz: Double) {
        let scope = measure(EqualizerTests.tone(hertz, size: 0.5))
        let top = scope.after.indices.max { scope.after[$0].level < scope.after[$1].level }!
        let found = 20 * pow(1000, (Double(top) + 0.5) / Double(scope.columns))
        #expect(abs(log2(found / hertz)) < 0.15, "\(found)")
        #expect(abs(scope.after[top].level + 6) < 1.5, "\(scope.after[top].level)")
    }

    @Test func beforeAndAfterDifferByTheCurve() {
        let equalizer = Equalizer(gains: [0, 0, 0, 0, 9, 0, 0, 0])
        let scope = measure(EqualizerTests.tone(1600, 96000, size: 0.05), equalizer)
        let top = scope.before.indices.max { scope.before[$0].level < scope.before[$1].level }!
        #expect(abs(scope.after[top].level - scope.before[top].level - 9) < 0.3)
    }

    @Test func eachBandHasItsOwnWave() {
        // One tone in band 2, one in band 6.
        let sound = zip(EqualizerTests.tone(100, size: 0.3), EqualizerTests.tone(4000, size: 0.1)).map { $0 + $1 }
        let scope = measure(sound)
        // Neighbours share the sound at their crossover, so a tone in the middle of a band is a little under its full level.
        func share(_ hertz: Double, _ from: Double, _ to: Double) -> Double {
            -20 * log10((1 + pow(from / hertz, 4)) * (1 + pow(hertz / to, 4)))
        }
        let edges = Equalizer.flat.edges
        #expect(abs(Double(scope.bands[1].level) - 20 * log10(0.3) - share(100, edges[0], edges[1])) < 0.2, "\(scope.bands[1].level)")
        #expect(abs(Double(scope.bands[5].level) - 20 * log10(0.1) - share(4000, edges[4], edges[5])) < 0.2, "\(scope.bands[5].level)")
        #expect(scope.bands[3].level < -45)
        let low = scope.wave(1), high = scope.wave(5)
        #expect(low.count == 960)
        #expect(low[0] >= 0 && low[0] < 0.01)
        func waves(_ samples: [Float]) -> Int { zip(samples, samples.dropFirst()).count { $0 < 0 && $1 >= 0 } }
        #expect((1...2).contains(waves(low)) && abs(waves(high) - 80) <= 1)
    }

    @Test func phase() throws {
        let tone = EqualizerTests.tone(500)
        #expect(try #require(measure(tone).correlation) > 0.99)
        #expect(try #require(measure(tone.map { SIMD2($0.x, -$0.y) }).correlation) < -0.99)
        #expect(measure([SIMD2<Float>](repeating: .zero, count: 48000)).correlation == nil)
    }

    @Test func itSettlesWhenTheSoundStops() {
        let core = EqualizerCore(), scope = EqualizerScope(core)
        core.use(rate: 48000)
        scope.watch(true)
        var (left, right) = ([Float](repeating: 0.5, count: 800), [Float](repeating: 0.5, count: 800))
        let kernel = EqualizerKernel(core: core, rate: 48000)
        _ = kernel.process(&left, &right, 800, hostTime: 0)
        #expect(scope.update(.flat, at: 1))
        var time = 1.0
        while scope.update(.flat, at: time), time < 30 { time += 0.1 }
        #expect(time < 15)
        // Nobody watches: nothing is kept.
        let end = core.tape.end
        scope.watch(false)
        _ = kernel.process(&left, &right, 800, hostTime: 0)
        #expect(core.tape.end == end)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SINGBING_COST"] != nil)) func cost() {
        let sound = EqualizerTests.noise(480_000)
        let time = ContinuousClock().measure { _ = measure(sound, Equalizer(gains: [1, 2, 3, 4, 5, 6, 7, 8])) }
        print("MEASURE EQ with all meters at 60 pictures a second: \((Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18) * 10) % of a core")
    }

    /// Solo in the middle of a song: nothing below is heard any more, and the bars there fall away with the sound.
    @Test func soloLeavesNothingElse() {
        let rate = 48000.0, core = EqualizerCore(.flat), kernel = EqualizerKernel(core: core, rate: rate), scope = EqualizerScope(core)
        core.use(rate: rate)
        scope.watch(true)
        scope.columns = 200
        var equalizer = Equalizer.flat, out: [Float] = [], now = 100.0, story: [String] = []
        func lowest() -> Float { zip(scope.after.indices, scope.after).filter { 20 * pow(1000, Double($0.0) / 200) < 150 }.map(\.1.level).max()! }
        /// How loud a pitch is in the last half second of the sound that is heard.
        func tone(_ hertz: Double) -> Double {
            var sum = SIMD2<Double>.zero
            for (place, sample) in out.suffix(24000).enumerated() { let turn = 2 * .pi * hertz * Double(place) / rate; sum += Double(sample) * SIMD2(cos(turn), sin(turn)) }
            return 20 * log10(max(1e-9, (sum.x * sum.x + sum.y * sum.y).squareRoot() / 12000))
        }
        for picture in 0..<300 {
            if picture == 60 { #expect(tone(56) > -15 && lowest() > -20); equalizer.solo = [3, 4]; core.set(equalizer) }
            var left = (0..<800).map { frame -> Float in
                let t = Double(picture * 800 + frame) / rate
                return Float(0.25 * sin(2 * .pi * 56 * t) + 0.25 * sin(2 * .pi * 1000 * t))
            }
            var right = left
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in _ = kernel.process(l.baseAddress!, r.baseAddress!, 800, hostTime: 0) } }
            out += left
            now += 1 / 60.0
            scope.update(equalizer, at: now)
            if picture == 90 { #expect(lowest() < -64, "gone from the picture within half a second") }
            if picture >= 60, picture % 15 == 0 { story.append("\(Double(picture - 60) / 60) s: \(lowest())") }
        }
        print("MEASURED 56 Hz heard \(tone(56)) dB, 1 kHz \(tone(1000)) dB, bars below 150 Hz after", story)
        #expect(tone(56) < -70 && tone(1000) > -14)
        #expect(lowest() < -64, "below what the plot shows")
    }
}

@MainActor @Suite struct EqualizerControlTests {
    @Test func aDeletedPresetComesBack() {
        let control = EqualizerControl(storage: nil)
        control.edit { $0.move(2, to: 250, gain: 5) }
        control.keep(as: "One"); control.keep(as: "Two")
        control.delete(control.presets.first { $0.name == "One" }!)
        control.edit { $0.move(2, to: 250, gain: 1) }
        control.undo()
        #expect(control.equalizer.bands[2].gain == 5 && !control.presets.contains { $0.name == "One" })
        control.undo()
        #expect(control.presets.suffix(2).map(\.name) == ["One", "Two"] && control.equalizer.bands[2].gain == 5)
        control.redo()
        #expect(control.presets.last?.name == "Two" && !control.presets.contains { $0.name == "One" })
    }

    @Test func aDragIsOneStep() {
        let control = EqualizerControl(storage: nil)
        control.beginDrag()
        for gain in 1...8 { control.edit { $0.move(2, to: 250, gain: Double(gain)) } }
        control.endDrag()
        control.edit { $0.level = 3 }
        control.undo()
        #expect(control.equalizer.level == 0 && control.equalizer.bands[2].gain == 8)
        control.undo()
        #expect(control.equalizer == .flat && !control.canUndo)
        control.redo()
        #expect(control.equalizer.bands[2].gain == 8)
        control.beginDrag()
        control.endDrag()
        #expect(control.canRedo)
        for step in 0..<100 { control.edit { $0.level = Double(step % 10) } }
        for _ in 0..<60 { control.undo() }
        #expect(!control.canUndo)
    }

    @Test func compareAndPresets() {
        let control = EqualizerControl(storage: nil)
        #expect(control.preset?.name == "Flat")
        control.use(EqualizerControl.builtIn[3])
        #expect(control.preset?.name == "Bass")
        control.choose(.b)
        #expect(control.preset?.name == "Flat")
        control.choose(.a)
        control.copyToOther()
        control.choose(.b)
        #expect(control.preset?.name == "Bass")
        control.edit { $0.move(0, to: 50, gain: 2) }
        #expect(control.preset == nil)
        #expect(control.keep(as: " Kitchen ") && !control.keep(as: "kitchen") && !control.keep(as: "Flat") && !control.keep(as: " "))
        #expect(control.preset?.name == "Kitchen")
        #expect(control.rename(control.preset!, to: "Car"))
        #expect(!control.isOwn(EqualizerControl.builtIn[0]))
        control.delete(control.preset!)
        #expect(control.presets.count == 6)
    }

    @Test func albumsAndOutputsKeepTheirOwn() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = try Storage(root: folder, neverInside: [])
        let control = EqualizerControl(storage: storage)
        control.keep(for: .album)
        #expect(control.reach == .everything)
        control.nowPlaying(album: "One", output: "Speakers")
        control.keep(for: .output)
        control.edit { $0.level = 2 }
        control.keep(for: .album)
        control.edit { $0.level = 5 }
        control.nowPlaying(album: "Two", output: "Speakers")
        #expect(control.reach == .output && control.equalizer.level == 0 || control.equalizer.level == 2)
        control.nowPlaying(album: "Two", output: "Headphones")
        #expect(control.reach == .everything && control.equalizer.level == 0)
        control.nowPlaying(album: "One", output: "Headphones")
        #expect(control.reach == .album && control.equalizer.level == 5)
        control.saveNow()
        let again = EqualizerControl(storage: storage)
        again.nowPlaying(album: "One", output: nil)
        #expect(again.equalizer == control.equalizer)
        again.keep(for: .everything)
        #expect(again.equalizer.level == 0)
    }
}
