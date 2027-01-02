import CoreGraphics
import Foundation
import ImageIO
import Metal
import Shared
import simd
import Testing
import UniformTypeIdentifiers
@testable import LivingColor

func song(tempo: Double = 120, trust: Float = 1) -> SongAnalysis {
    var song = SongAnalysis()
    (song.tempo, song.beatTrust) = (tempo, trust)
    song.beats = (0..<400).map { Double($0) * 60 / tempo }
    song.bars = (0..<100).map { Double($0) * 240 / tempo }
    song.sections = (0..<10).map { .init(name: "", start: Double($0) * 16, end: Double($0 + 1) * 16) }
    song.loudness = .init(step: 1, values: [Float](repeating: 0.9, count: 200))
    song.activity = [.drums: .init(step: 1, values: [Float](repeating: 0.7, count: 200)), .bass: .init(step: 1, values: [Float](repeating: 0.5, count: 200))]
    return song
}
func input(_ analysis: SongAnalysis? = song(), playing: Bool = true) -> LivingInput {
    var input = LivingInput(scheme: .resting)
    (input.analysis, input.isPlaying, input.strength, input.speed) = (analysis, playing, 1, 1)
    return input
}

@Suite struct MotionTests {
    @Test func theFieldLiftsALittleOnceABarAndNeverFlashes() {
        var clock = Clockwork(), lifts: [Float] = []
        for frame in 0..<1800 {
            clock.step(input(), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false)
            lifts.append(clock.frame.lift)
        }
        let settled = lifts.dropFirst(300)
        #expect(settled.max()! > 0.02 && settled.max()! <= 0.05 && settled.min()! >= 0)
        #expect(zip(settled, settled.dropFirst()).allSatisfy { abs($0 - $1) < 0.003 })
        #expect(clock.frame.kick <= 1.3)
    }

    @Test func aSongWithoutAnalysisFollowsNoBeat() {
        var clock = Clockwork()
        for frame in 0..<600 {
            clock.step(input(nil), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false)
            #expect(clock.frame.beatPower == 0 && clock.frame.kick == 0 && clock.frame.lift == 0)
        }
        #expect(clock.frame.drift > 1)
        for frame in 0..<100 { clock.step(input(song(trust: 0)), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
        #expect(clock.frame.kick == 0)
    }

    @Test func pausedComesToRestAndAJumpDoesNotMoveTheShapes() {
        var clock = Clockwork()
        for frame in 0..<300 { clock.step(input(), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
        #expect(!clock.isSettled)
        let before = clock.frame.drift
        clock.step(input(), time: 100, elapsed: 1 / 60, levels: nil, isStill: false)
        #expect(abs(clock.frame.drift - before) < 0.03)
        var steps = 0
        while !clock.isSettled, steps < 1200 { clock.step(input(playing: false), time: 100, elapsed: 1 / 60, levels: nil, isStill: false); steps += 1 }
        #expect(steps < 480)
        // Reduce Motion stands still while the song plays.
        var still = Clockwork()
        for _ in 0..<600 { still.step(input(), time: 1, elapsed: 1 / 60, levels: [Float](repeating: 1, count: 48), isStill: true) }
        #expect(still.isSettled && still.frame.drift == 0)
    }

    @Test func schemesCrossfade() {
        var clock = Clockwork(), now = input()
        (now.drivers, now.strength) = ([], 0.55)
        clock.step(now, time: 0, elapsed: 1 / 60, levels: nil, isStill: false)
        let first = clock.frame.accent
        now.scheme = Composer.scheme(cover: nil, genre: "Reggae", tempo: 75, name: "other", pairing: .counterpoint)
        clock.step(now, time: 0, elapsed: 1 / 60, levels: nil, isStill: false)
        #expect(abs(clock.frame.accent.x - first.x) < 0.02)
        for _ in 0..<120 { clock.step(now, time: 0, elapsed: 1 / 60, levels: nil, isStill: false) }
        #expect(abs(clock.frame.accent.x - now.scheme.accent.x) < 0.01 && abs(clock.frame.field1.y - now.scheme.field1.y) < 0.01)
    }

    /// The named stops of the Energy slider have to differ at a glance.
    @Test func calmStandardAndVividDiffer() {
        func run(_ x: Double) -> (drift: Double, swell: Float, hue: Double) {
            var clock = Clockwork(), now = input()
            (now.strength, now.speed) = (x, 0.15 + 0.55 * x)
            now.drivers = x < 0.45 ? [.tempo, .sections, .songType] : .all
            var (swell, hues): (Float, [Double]) = (0, [])
            for frame in 0..<1860 {
                clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false)
                swell = max(swell, clock.frame.swell)
                if frame == 900 || frame == 1859 { hues.append(Oklab(srgb: SIMD3<Double>(clock.frame.field1)).hue) }
            }
            return (clock.frame.drift, swell, abs(Composer.turn(from: hues[0], to: hues[1])))
        }
        let (calm, standard, vivid) = (run(0.35), run(0.55), run(0.9))
        #expect(standard.drift > calm.drift * 1.5 && vivid.drift > standard.drift * 1.15)
        #expect(calm.swell == 0 && abs(standard.swell - 0.06) < 0.012 && abs(vivid.swell - 0.14) < 0.02)
        #expect(calm.hue < 1 && abs(standard.hue - 15) < 3 && abs(vivid.hue - 30) < 4)
    }

    private static let pictures = ProcessInfo.processInfo.environment["SINGBING_PICTURES"].map { URL(filePath: $0) }
    private func save(_ texture: any MTLTexture, _ name: String) throws {
        guard let folder = Self.pictures else { return }
        let (width, height) = (texture.width, texture.height)
        var pixels = [UInt32](repeating: 0, count: width * height)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        var bytes = pixels.map { p in (p >> 22 & 255) | (p >> 12 & 255) << 8 | (p >> 2 & 255) << 16 | 255 << 24 }
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let target = try #require(CGImageDestinationCreateWithURL(folder.appending(path: name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
        CGImageDestinationFinalize(target)
    }
    private func canvas(_ painter: Painter, _ width: Int, _ height: Int) throws -> any MTLTexture {
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Painter.plain, width: width, height: height, mipmapped: false)
        (plan.usage, plan.storageMode) = ([.renderTarget, .shaderRead], .shared)
        return try #require(painter.device.makeTexture(descriptor: plan))
    }

    /// The three stops side by side at the screen's own pixels, for looking at.
    @Test(.enabled(if: pictures != nil)) func picturesOfTheEnergyStops() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 3472, 2266)
        for (name, x) in [("calm", 0.35), ("standard", 0.55), ("vivid", 0.9)] {
            var clock = Clockwork(), now = input()
            now.scheme = Composer.scheme(cover: ComposerTests.covers[0].1, genre: "Rock", tempo: 120, name: "stops", pairing: nil)
            (now.strength, now.speed) = (x, 0.15 + 0.55 * x)
            now.drivers = x < 0.45 ? [.tempo, .sections, .songType] : .all
            for frame in 0..<1215 { clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
            for subject in Painter.Subject.allCases {
                let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [3472, 2266], scale: 2), into: texture))
                await done.completed()
                try save(texture, "stop \(subject) \(name)")
                if subject == .strings, name != "calm" {
                    for later in 1...5 {
                        for frame in 0..<22 { clock.step(now, time: 20.25 + Double(later * 22 + frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
                        let next = try #require(painter.draw(.strings, clock.frame, on: .init(size: [3472, 2266], scale: 2), into: texture))
                        await next.completed()
                        try save(texture, "move \(name) \(later)")
                    }
                }
                let behind = try #require(painter.draw(subject, clock.frame, on: .init(size: [3472, 2266], scale: 2, isBehindText: true), into: texture))
                await behind.completed()
                try save(texture, "behind \(subject) \(name)")
            }
        }
    }

    /// A film of one song at several energies, with the levels heard in real sound: `levels.raw` holds 48 numbers a frame, 60 a second.
    @Test(.enabled(if: pictures.map { FileManager.default.fileExists(atPath: $0.appending(path: "levels.raw").path) } ?? false)) func films() async throws {
        let folder = Self.pictures!, painter = try await Painter(), (w, h) = (1280, 800), texture = try canvas(painter, w, h)
        let sound = try Data(contentsOf: folder.appending(path: "levels.raw")).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        for subject in [Painter.Subject.ribbons, .halftone, .contour] {
            for (name, x, hears) in [("low", 0, true), ("middle", 0.5, true), ("high", 1, true), ("protected", 1, false)] as [(String, Double, Bool)] {
                let path = folder.appending(path: "\(subject) \(name).raw")
                FileManager.default.createFile(atPath: path.path, contents: nil)
                let file = try FileHandle(forWritingTo: path)
                var clock = Clockwork(), now = input(nil)
                now.scheme = Composer.scheme(cover: ComposerTests.covers[0].1, genre: "Rock", tempo: 120, name: "stops", pairing: nil)
                (now.strength, now.speed) = (x, x < 0.005 ? 0 : 0.15 + 0.55 * x)
                now.drivers = x < 0.005 ? [] : x < 0.45 ? [.tempo, .sections, .songType] : .all
                for frame in 0..<(sound.count / 48) {
                    clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: hears ? Array(sound[frame * 48..<frame * 48 + 48]) : nil, isStill: false)
                    guard frame >= 240 else { continue }
                    let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [Float(w), Float(h)], scale: 1), into: texture))
                    await done.completed()
                    var raw = [UInt32](repeating: 0, count: w * h)
                    texture.getBytes(&raw, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                    try raw.withUnsafeBytes { try file.write(contentsOf: Data($0)) }
                }
            }
        }
    }

    /// The small live picture beside the settings has fewer strings and a ball that can be seen.
    @Test func stringsFitASmallPicture() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 200, 168)
        var clock = Clockwork()
        for frame in 0..<400 { clock.step(input(), time: Double(frame) / 30, elapsed: 1 / 30, levels: nil, isStill: false, size: [100, 84]) }
        #expect(clock.frame.ball.count == 9 && clock.frame.ball.radius * 100 > 2)
        let done = try #require(painter.draw(.strings, clock.frame, on: .init(size: [200, 168], scale: 2), into: texture))
        await done.completed()
        try save(texture, "tile strings")
    }

    /// Every ink the app writes with, on the brightest thing that can lie below it.
    @Test func textIsReadableOnTheBrightestPictures() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 868, 566)
        func worst(_ pixels: [SIMD3<Float>], ink: Float) -> Float { pixels.map { ($0 + (1 - $0) * ink).contrast(with: $0) }.min() ?? 0 }
        var lowest: [Painter.Subject: Float] = [:]
        for (name, image, _) in ComposerTests.covers {
            for pairing in Pairing.allCases {
                var clock = Clockwork(), now = input()
                now.blackGround = pairing != .lift
                now.scheme = Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: pairing)
                for frame in 0..<420 { clock.step(now, time: 8 + Double(frame) / 60, elapsed: 1 / 60, levels: [Float](repeating: 1, count: 48), isStill: false) }
                for subject in Painter.Subject.allCases {
                    let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [868, 566], scale: 2, headroom: 4, isBehindText: true), into: texture))
                    await done.completed()
                    var raw = [UInt32](repeating: 0, count: 868 * 566)
                    texture.getBytes(&raw, bytesPerRow: 868 * 4, from: MTLRegionMake2D(0, 0, 868, 566), mipmapLevel: 0)
                    let some = stride(from: 0, to: raw.count, by: 149).map { SIMD3(Float(raw[$0] >> 20 & 1023), Float(raw[$0] >> 10 & 1023), Float(raw[$0] & 1023)) / 1023 }
                    lowest[subject] = min(lowest[subject] ?? 99, worst(some, ink: subject == .field ? 0.82 : 0.62))
                }
            }
        }
        print("CONTRAST", lowest.map { "\($0.key) \(String(format: "%.2f", $0.value))" }.sorted())
        #expect(lowest.values.allSatisfy { $0 >= 4.5 })
    }

    /// The playing song's title on its lit row, over the brightest place that is really drawn behind it.
    @Test func smallTextInTheAccentIsReadable() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 868, 566)
        var least: [Scheme.Card: (Float, String)] = [:], dark: [Scheme.Card: Int] = [:], count = 0
        for (name, image, _) in ComposerTests.covers {
            for pairing in Pairing.allCases {
                for isTinted in [false, true] {
                    var clock = Clockwork(), now = input()
                    (now.blackGround, now.scheme) = (!isTinted, Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: pairing))
                    for frame in 0..<420 { clock.step(now, time: 8 + Double(frame) / 60, elapsed: 1 / 60, levels: [Float](repeating: 1, count: 48), isStill: false) }
                    var peak = SIMD3<Float>()
                    for subject in Painter.Subject.allCases {
                        let drawn = try await pixels(painter, subject, clock.frame, texture, behind: true)
                        peak = ([peak] + drawn).max { $0.luminance < $1.luminance }!
                    }
                    count += 1
                    for card in Scheme.Card.allCases {
                        let (text, row) = now.scheme.smallText(on: card)
                        let found = [row, .init(black: 0, white: 0)].map { text.contrast(with: Scheme.stand(peak, card, $0)) }.min()!
                        if found < least[card]?.0 ?? 99 { least[card] = (found, "\(name) \(pairing)") }
                        if row == .dark { dark[card, default: 0] += 1 }
                    }
                }
            }
        }
        for card in Scheme.Card.allCases {
            print("SMALL \(card): at least \(least[card]!), dark row for \(dark[card] ?? 0) of \(count)")
            #expect(least[card]!.0 >= 4.5, "\(card)")
        }
    }

    /// Nothing snaps: not the sound's own jitter, not a jump in the song, not a new section.
    @Test func everythingMovesSmoothly() {
        var clock = Clockwork(), now = input(), before = Clockwork.Frame(), most: (bands: Float, scene: Float, wave: Float) = (0, 0, 0)
        (now.strength, now.speed) = (0.9, 0.645)
        for frame in 0..<2400 {
            // The song jumps twice, and the levels change at random.
            let time = Double(frame) / 60 + (frame > 900 ? 40.3 : 0) - (frame > 1700 ? 25.7 : 0)
            let levels = (0..<48).map { Float(abs(sin(Double($0 * 7 + frame * 13) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)) }
            clock.step(now, time: time, elapsed: 1 / 60, levels: levels, isStill: false)
            if frame > 120 {
                most.bands = max(most.bands, simd_reduce_max(simd_abs(clock.frame.bands - before.bands)))
                most.scene = max(most.scene, abs(clock.frame.scene - before.scene))
                // A wave may only move to another place while it can't be seen.
                if abs(clock.frame.beat - before.beat) > 0.2 { most.wave = max(most.wave, before.beatPower) }
            }
            before = clock.frame
        }
        print("SMOOTH", most)
        // Levels that change at random are all hits. Even those take a few frames to rise.
        #expect(most.bands < 0.42 && most.scene < 0.0055 && most.wave < 0.03)
    }

    /// The same song plays the same way, also with late frames and another frame rate, and after every beat it flies differently.
    @Test func theBallKeepsItsPathWhateverTheFramesDo() {
        func run(_ times: [Double], _ strength: Double = 0.55) -> (ball: Ball, places: [SIMD2<Double>]) {
            var tumble = Tumble(), places: [SIMD2<Double>] = []
            for time in times { tumble.move(to: time, .init(energy: strength, trust: 1)) { $0 * 2 }; places.append(tumble.shown.place) }
            return (tumble.shown, places)
        }
        let times: [Double] = (0...3600).map { Double($0) / 120 }
        // Every seventh frame comes late, and some are missing.
        var late: [Double] = []
        for (frame, time) in times.enumerated() where frame % 3600 == 0 || (frame % 7 != 3 && frame % 50 > 4) { late.append(time) }
        let even = run(times), slow = run((0...1800).map { Double($0) / 60 }), rough = run(late)
        #expect(simd_distance(even.ball.place, slow.ball.place) < 0.002 && simd_distance(even.ball.place, rough.ball.place) < 0.002)
        // It uses the whole picture, and never leaves it.
        var (low, high) = (SIMD2<Double>(9, 9), SIMD2<Double>(0, 0))
        for place in even.places { (low, high) = (simd_min(low, place), simd_max(high, place)) }
        #expect(low.x > 0 && low.y > 0 && high.x < 1 && high.y < 1117.0 / 1728)
        #expect(high.x - low.x > 0.5 && high.y - low.y > 0.35)
        // No place is further from the last than the top speed allows.
        for (strength, top) in [(0.35, 0.4), (0.55, 0.95), (0.9, 1.3)] {
            let places = run(times, strength).places
            #expect(zip(places, places.dropFirst()).allSatisfy { simd_distance($0, $1) <= top / 120 + 1e-6 })
        }
        // At rest at the lowest energy.
        let still = run((0...600).map { Double($0) / 120 }, 0).places
        #expect(simd_distance(still.first!, still.last!) < 1e-6)
    }

    /// The strings bend and ring without a jump.
    @Test func theStringsNeverSnap() {
        var tumble = Tumble(), last = Ball(), most: Float = 0
        for frame in 0...7200 {
            tumble.move(to: Double(frame) / 120, .init(energy: 0.9, trust: 1, loudness: 1)) { $0 * 2 }
            most = max(most, (tumble.shown.offset - last.offset).max(), -(tumble.shown.offset - last.offset).min())
            last = tumble.shown
        }
        print("STRINGS move at most \(most * 1728) points in a frame")
        // The ball itself moves up to 19 points in a frame, and a string has to get out of its way.
        #expect(most * 1728 < 60)
    }

    /// The Energy slider is how hard the music hits. Heard sound is enough: the song needs no beat data.
    @Test func energyDecidesHowHardTheMusicHits() {
        func run(_ x: Double, heard: Bool) -> (punch: Float, bands: Float, rest: Float) {
            var clock = Clockwork(), now = input(nil), punches: [Float] = [], lows: [Float] = []
            (now.strength, now.speed) = (x, x < 0.005 ? 0 : 0.15 + 0.55 * x)
            now.drivers = x < 0.005 ? [] : x < 0.45 ? [.tempo, .sections, .songType] : .all
            for frame in 0..<1200 {
                // A loud, dense song: the sound falls by a quarter between two beats.
                let time = Double(frame) / 120, phase = Float((time * 2).truncatingRemainder(dividingBy: 1))
                clock.step(now, time: time, elapsed: 1 / 120, levels: heard ? [Float](repeating: 0.9 - 0.25 * phase, count: 48) : nil, isStill: false)
                if frame > 600 { punches.append(clock.frame.punch); lows.append(clock.frame.bands[0]) }
            }
            return (punches.max()!, lows.max()! - lows.min()!, punches.min()!)
        }
        let all = [0, 0.35, 0.55, 0.75, 0.9].map { run($0, heard: true) }
        print("PUNCH", all)
        #expect(all[0].punch == 0 && all[0].bands < 0.02 && all[1].punch == 0)
        #expect(all[2].punch > 0.3 && all[3].punch > all[2].punch * 1.3 && all[4].punch > all[3].punch * 1.2)
        #expect(all[4].bands > 0.5 && all[4].bands > all[2].bands * 1.4 && all[4].rest < 0.2)
        // Nothing is made up when nothing is heard.
        #expect(run(0.9, heard: false).punch == 0)
    }

    /// The worst case: a fast, hard song at full strength and speed, with levels that jump on every beat.
    /// A flash is light that rises and falls again by a tenth of white. More than three in any second can
    /// cause seizures (WCAG 2.3.1).
    @Test func nothingFlickersOrFlashes() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 480, 312)
        let (columns, rows) = (12, 8)
        // By hand at its strongest, and on Auto while a fast song goes from a quiet part into a loud one.
        for (subject, isAuto) in Painter.Subject.allCases.flatMap({ [($0, false), ($0, true)] }) {
            // The sound and the analysis are of the same song.
            var analysis = song(tempo: 170)
            if isAuto { analysis.loudness = .init(step: 1, values: (0..<200).map { $0 < 16 ? 0.4 : 1 }) }
            var clock = Clockwork(), now = input(analysis)
            (now.strength, now.speed) = (1, 0.7)
            if isAuto { now.auto = .init(SongIntensity(genre: "Electronic", analysis: analysis)) }
            now.scheme = Composer.scheme(cover: nil, genre: "Electronic", tempo: 170, name: "hard", pairing: nil)
            var tiles: [[Float]] = [], before: [Float] = [], moved = 0.0
            for frame in 0..<480 {
                let time = 8 + Double(frame) / 60, beat = time * 170 / 60
                let levels = (0..<48).map { Float(beat - beat.rounded(.down) < 0.15 ? 1 : 0.25 + 0.4 * abs(sin(Double($0) * 1.7 + time * 31))) }
                clock.step(now, time: time, elapsed: 1 / 60, levels: levels, isStill: false)
                guard frame >= 240, frame % 2 == 0 else { continue }
                let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [480, 312], scale: 1), into: texture))
                await done.completed()
                var raw = [UInt32](repeating: 0, count: 480 * 312)
                texture.getBytes(&raw, bytesPerRow: 480 * 4, from: MTLRegionMake2D(0, 0, 480, 312), mipmapLevel: 0)
                var tile = [Float](repeating: 0, count: columns * rows)
                for y in stride(from: 0, to: 312, by: 3) {
                    for x in stride(from: 0, to: 480, by: 3) {
                        let c = raw[y * 480 + x], color = (SIMD3(Float(c >> 20 & 1023), Float(c >> 10 & 1023), Float(c & 1023)) / 1023).linear
                        tile[y * rows / 312 * columns + x * columns / 480] += (color * SIMD3(0.2126, 0.7152, 0.0722)).sum() / Float(40 * 39) * 9
                    }
                }
                if !before.isEmpty { moved += Double(zip(tile, before).map { abs($0 - $1) }.reduce(0, +)) / Double(tile.count) * 30 }
                before = tile
                tiles.append(tile)
            }
            var most = 0
            for place in 0..<(columns * rows) {
                // Turning points at least a tenth of white apart. Two of them make a flash.
                var turns: [Int] = [], low = tiles[0][place], high = low, rises = true
                for (index, tile) in tiles.enumerated() {
                    let light = tile[place]
                    (low, high) = (min(low, light), max(high, light))
                    if rises, high - light >= 0.1 { turns.append(index); rises = false; low = light }
                    else if !rises, light - low >= 0.1 { turns.append(index); rises = true; high = light }
                }
                for first in turns { most = max(most, turns.count { $0 >= first && $0 < first + 30 } / 2) }
            }
            let calm = moved / Double(tiles.count)
            print("MOTION \(subject)\(isAuto ? " auto" : ""): light moved \(String(format: "%.3f", calm)) a second, most flashes in a second \(most)")
            #expect(most <= 3, "\(subject)")
        }
    }

    /// On OLED black is a pixel that is off, and the contrast to it is what makes the colors shine.
    @Test func muchOfEveryVisualizerIsPureBlack() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 1736, 1133)
        var share: [Painter.Subject: [Double]] = [:]
        for (index, (name, image, _)) in ComposerTests.covers.enumerated() {
            // On Auto a song may choose any level, not only the named ones.
            for strength in [0.55, 0.9, [0.45, 0.5, 0.65, 0.72, 0.8][index % 5]] {
                var clock = Clockwork(), now = input()
                (now.strength, now.scheme) = (strength, Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: nil))
                // A tinted background is for the plain one only.
                now.blackGround = false
                for frame in 0..<(400 + index * 90) { clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
                for subject in Painter.Subject.allCases where subject != .field {
                    let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [1736, 1133], scale: 2), into: texture))
                    await done.completed()
                    var raw = [UInt32](repeating: 0, count: 1736 * 1133)
                    texture.getBytes(&raw, bytesPerRow: 1736 * 4, from: MTLRegionMake2D(0, 0, 1736, 1133), mipmapLevel: 0)
                    let some = stride(from: 0, to: raw.count, by: 97)
                    share[subject, default: []].append(Double(some.count { raw[$0] & 0x3FFF_FFFF == 0 }) / Double(some.underestimatedCount))
                }
            }
        }
        for (subject, all) in share {
            let mean = all.reduce(0, +) / Double(all.count)
            print("BLACK \(subject): mean \(String(format: "%.0f", mean * 100)) %, least \(String(format: "%.0f", all.min()! * 100)) %")
            #expect(mean > [.contour: 0.38, .strings: 0.7][subject, default: 0.45], "\(subject)")
        }
    }

    /// In HDR the highlights are far above white, never above what the screen can show, and black stays off.
    @Test func aloneThePictureUsesTheScreensLight() async throws {
        let painter = try await Painter()
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Painter.bright, width: 1736, height: 1133, mipmapped: false)
        (plan.usage, plan.storageMode) = ([.renderTarget, .shaderRead], .shared)
        let texture = try #require(painter.device.makeTexture(descriptor: plan))
        for (name, image, _) in ComposerTests.covers {
            var clock = Clockwork(), now = input()
            (now.strength, now.scheme) = (0.9, Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: nil))
            now.blackGround = false
            for frame in 0..<420 { clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
            for subject in Painter.Subject.allCases where subject != .field {
                for headroom: Float in [1, 2, 8] {
                    let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [1736, 1133], scale: 2, headroom: headroom, isLinear: true), into: texture))
                    await done.completed()
                    var raw = [SIMD4<Float16>](repeating: .zero, count: 1736 * 1133)
                    texture.getBytes(&raw, bytesPerRow: 1736 * 8, from: MTLRegionMake2D(0, 0, 1736, 1133), mipmapLevel: 0)
                    // Exactly nothing, so that those pixels are off. Almost black would still glow in the dark.
                    let off = Double(stride(from: 0, to: raw.count, by: 31).count { raw[$0].x == 0 && raw[$0].y == 0 && raw[$0].z == 0 }) / Double(raw.count / 31)
                    let faint = Double(stride(from: 0, to: raw.count, by: 31).count { let most = max(raw[$0].x, raw[$0].y, raw[$0].z); return most > 0 && most < 0.0003 }) / Double(raw.count / 31)
                    if headroom == 8, name == "beige" { print("OFF in HDR \(subject): \(Int(off * 100)) % exactly zero, \(Int(faint * 100)) % almost") }
                    #expect(off > [.contour: 0.15, .strings: 0.6, .halftone: 0.2][subject, default: 0.2] && faint < 0.06, "\(name) \(subject)")
                    let tops = stride(from: 0, to: raw.count, by: 31).map { Float(max(raw[$0].x, raw[$0].y, raw[$0].z)) }
                    // The screen's own colors lie a little outside sRGB, so a single part may be over.
                    #expect(tops.max()! <= min(4, headroom) * 1.23, "\(name) \(subject) \(headroom)")
                    if headroom > 1 {
                        let above = Double(tops.filter { $0 > 1.25 }.count) / Double(tops.count)
                        print("HDR \(subject) \(name) \(headroom): top \(tops.max()!), \(String(format: "%.1f", above * 100)) % far above white")
                        #expect(above > 0.0001 && above < 0.3, "\(name) \(subject)")
                    }
                }
            }
        }
    }

    /// Draws every picture off screen: text stays readable on the field and black stays black. With
    /// SINGBING_PICTURES set to a folder, PNG files to look at.
    @Test func everyPictureDraws() async throws {
        let painter = try await Painter(), (width, height) = (1736, 1133), texture = try canvas(painter, width, height)
        for (index, (name, image, _)) in ComposerTests.covers.enumerated() {
            for strength in Self.pictures == nil ? [0, 0.55, 1] : [0.55] {
                var clock = Clockwork(), now = input()
                now.strength = strength
                now.scheme = Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: nil)
                for frame in 0..<(300 + index * 97) { clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
                for subject in Painter.Subject.allCases {
                    let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [Float(width), Float(height)], scale: 1), into: texture))
                    await done.completed()
                    #expect(done.status == .completed)
                    var pixels = [UInt32](repeating: 0, count: width * height)
                    texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                    func color(_ p: UInt32) -> SIMD3<Float> { SIMD3(Float(p >> 20 & 1023), Float(p >> 10 & 1023), Float(p & 1023)) / 1023 }
                    let some = stride(from: 0, to: pixels.count, by: 251).map { color(pixels[$0]) }
                    if subject == .field { #expect(some.allSatisfy { $0.contrast(with: [1, 1, 1]) >= 4.5 }, "\(name)") }
                    if subject == .halftone { #expect(some.filter { $0.max() < 0.004 }.count > some.count / 6, "\(name) \(strength)") }
                    #expect(some.contains { $0.max() > 0.1 }, "\(name) \(subject)")
                    try save(texture, "\(subject) \(name)")
                }
            }
        }
    }

    /// In the loudest moment at full intensity the dots still stand apart on black, and the hills leave land between them.
    @Test func aLoudMomentLeavesBlack() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 1736, 1133)
        for subject in [Painter.Subject.halftone, .contour] {
            var least = 1.0
            for name in ["neon", "blue and amber"] {
                var clock = Clockwork(), now = input()
                (now.strength, now.speed) = (0.9, 0.65)
                now.scheme = Composer.scheme(cover: try #require(ComposerTests.covers.first { $0.0 == name }).1, genre: "Electronic", tempo: 120, name: name, pairing: nil)
                for frame in 0..<1500 {
                    // Almost silent, then everything at once.
                    clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: [Float](repeating: frame / 45 % 2 == 0 ? 0.05 : 1, count: 48), isStill: false)
                    guard frame > 300, frame % 7 == 0 else { continue }
                    let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [1736, 1133], scale: 2), into: texture))
                    await done.completed()
                    var raw = [UInt32](repeating: 0, count: 1736 * 1133)
                    texture.getBytes(&raw, bytesPerRow: 1736 * 4, from: MTLRegionMake2D(0, 0, 1736, 1133), mipmapLevel: 0)
                    let some = stride(from: 0, to: raw.count, by: 97)
                    least = min(least, Double(some.count { raw[$0] & 0x3FFF_FFFF == 0 }) / Double(some.underestimatedCount))
                }
            }
            print("LOUD \(subject): least \(Int(least * 100)) % black")
            #expect(least > (subject == .halftone ? 0.38 : 0.28), "\(subject)")
        }
    }

    private func pixels(_ painter: Painter, _ subject: Painter.Subject, _ frame: Clockwork.Frame, _ texture: any MTLTexture, behind: Bool = false) async throws -> [SIMD3<Float>] {
        let (w, h) = (texture.width, texture.height)
        let done = try #require(painter.draw(subject, frame, on: .init(size: [Float(w), Float(h)], scale: 2, isBehindText: behind), into: texture))
        await done.completed()
        var raw = [UInt32](repeating: 0, count: w * h)
        texture.getBytes(&raw, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return stride(from: 0, to: raw.count, by: 97).map { SIMD3(Float(raw[$0] >> 20 & 1023), Float(raw[$0] >> 10 & 1023), Float(raw[$0] & 1023)) / 1023 }
    }

    /// The switch "Tinted background" has to be seen at a glance: black land between the shapes, or a deep tone of the cover.
    @Test func aTintedBackgroundLooksDifferent() async throws {
        let painter = try await Painter(), texture = try canvas(painter, 1736, 1133)
        for (index, (name, image, _)) in ComposerTests.covers.enumerated() {
            var looks: [[SIMD3<Float>]] = []
            for black in [true, false] {
                var clock = Clockwork(), now = input()
                (now.strength, now.blackGround) = (0.55, black)
                now.scheme = Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: nil)
                for frame in 0..<(300 + index * 97) { clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
                looks.append(try await pixels(painter, .field, clock.frame, texture))
                try save(texture, "ground \(name) \(black ? "off" : "on")")
            }
            let count = Double(looks[0].count)
            let off = Double(looks[0].count { $0 == SIMD3() }) / count, on = Double(looks[1].count { $0 == SIMD3() }) / count
            let differ = Double(zip(looks[0], looks[1]).count { simd_reduce_max(simd_abs($0 - $1)) > 0.05 }) / count
            print("TINT \(name): \(Int(off * 100)) % black without, \(Int(on * 100)) % with, \(Int(differ * 100)) % differ")
            #expect(off > 0.10 && on == 0 && differ > 0.3, "\(name)")
            #expect(looks.joined().allSatisfy { $0.contrast(with: [1, 1, 1]) >= 4.5 }, "\(name)")
        }
    }

    /// Size, shine and the number of lit strings at the four stops, from the design check.
    @Test func theBallGrowsWithTheEnergy() {
        for (x, share, strings) in [(0, 0.03, 3), (0.35, 0.05, 5), (0.55, 0.07, 8), (0.9, 0.10, 14)] as [(Double, Double, Int)] {
            var tumble = Tumble(), sizes: [Double] = []
            for frame in 0...14400 {
                tumble.move(to: Double(frame) / 120, .init(energy: x, trust: 0)) { _ in nil }
                sizes.append(tumble.shown.radius * 2 * 1728 / 1117)
            }
            var still = Tumble()
            for frame in 0...240 { still.move(to: Double(frame) / 120, .init(energy: x, pace: 0, trust: 0)) { _ in nil } }
            let lit = (0..<still.shown.count).count { still.shown.light[$0] > 0.3 }, mean = sizes.reduce(0, +) / Double(sizes.count)
            print("BALL \(x): \(String(format: "%.1f", mean * 100)) % of the height, \(lit) strings lit")
            #expect(abs(mean - share) < share * 0.15 && abs(lit - strings) <= 1, "\(x)")
        }
    }
}
