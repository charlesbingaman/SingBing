import AVFAudio
import Foundation
import Testing
@testable import Playback

@Suite struct EqualizerTests {
    /// Runs sound through the real audio unit in a real engine, without a device.
    final class Rig {
        let core: EqualizerCore, engine = AVAudioEngine(), player = AVAudioPlayerNode(), format: AVAudioFormat
        init(_ equalizer: Equalizer = .flat, rate: Double = 48000, volume: Float = 1) throws {
            core = EqualizerCore(equalizer)
            format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
            let node = try #require(core.node(rate: rate))
            engine.attach(player)
            engine.attach(node)
            try engine.connectNode(player, to: node, format: format)
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
            player.volume = volume
            try engine.start()
        }
        func play(_ samples: [SIMD2<Float>]) throws {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = buffer.frameCapacity
            for (frame, sample) in samples.enumerated() { (buffer.floatChannelData![0][frame], buffer.floatChannelData![1][frame]) = (sample.x, sample.y) }
            player.scheduleBuffer(buffer)
            try player.playAudio()
        }
        func render(_ count: Int, each: (Int) -> Void = { _ in }) throws -> [SIMD2<Float>] {
            var out: [SIMD2<Float>] = []
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
            while out.count < count {
                each(out.count)
                #expect(try engine.renderOffline(AVAudioFrameCount(min(1024, count - out.count)), to: buffer) == .success)
                for frame in 0..<Int(buffer.frameLength) { out.append([buffer.floatChannelData![0][frame], buffer.floatChannelData![1][frame]]) }
            }
            return out
        }
    }

    static func tone(_ hertz: Double, _ count: Int = 48000, rate: Double = 48000, size: Double = 0.1) -> [SIMD2<Float>] {
        (0..<count).map { SIMD2(repeating: Float(sin(Double($0) / rate * 2 * .pi * hertz) * size)) }
    }
    /// How loud a pitch is in the second half, in dB against `size`.
    static func decibels(_ sound: [Float], _ hertz: Double, rate: Double = 48000, size: Double = 0.1) -> Double {
        let half = sound.suffix(sound.count / 2)
        var (a, b) = (0.0, 0.0)
        for (frame, sample) in half.enumerated() {
            let turn = Double(frame) / rate * 2 * .pi * hertz
            (a, b) = (a + Double(sample) * cos(turn), b + Double(sample) * sin(turn))
        }
        return 20 * log10(max(hypot(a, b) * 2 / Double(half.count) / size, 1e-9))
    }
    static func noise(_ count: Int, size: Float = 0.5) -> [SIMD2<Float>] {
        var seed: UInt64 = 7
        func next() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Float(seed >> 40) / Float(1 << 24) * 2 - 1) * size
        }
        return (0..<count).map { _ in [next(), next()] }
    }

    @Test func flatChangesNothing() throws {
        let rig = try Rig(), sound = Self.noise(20000)
        try rig.play(sound)
        #expect(try rig.render(20000) == sound)
    }

    @Test(arguments: [44100.0, 48000, 96000]) func theCurveGoesThroughEveryDot(_ rate: Double) {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            var equalizer = Equalizer.flat
            for (number, band) in equalizer.bands.enumerated() {
                equalizer.move(number, to: band.frequency * .random(in: 0.8...1.2, using: &random), gain: .random(in: -12...12, using: &random))
                equalizer.change(number) { $0.width = .random(in: 0.3...4, using: &random) }
            }
            let curve = EqualizerDesign(equalizer.bands, rate: rate).curve(at: equalizer.bands.map(\.frequency))
            for (band, height) in zip(equalizer.bands, curve) { #expect(abs(height - band.gain) < 0.3, "\(band.frequency): \(height), not \(band.gain)") }
        }
    }

    @Test(arguments: [32.0, 125, 1000, 5000, 16000]) func whatIsDrawnIsWhatIsHeard(_ hertz: Double) throws {
        let equalizer = Equalizer(gains: [9, -6, 4, 0, -12, 6, 3, -9])
        let rig = try Rig(equalizer)
        try rig.play(Self.tone(hertz, 96000))
        let heard = Self.decibels(try rig.render(96000).map(\.x), hertz)
        #expect(abs(heard - EqualizerDesign(equalizer.bands, rate: 48000).curve(at: [hertz])[0]) < 0.1)
    }

    @Test(arguments: [Equalizer.Kind.lowCut, .highCut]) func cutsTakeAwayOneSide(_ kind: Equalizer.Kind) throws {
        for slope in Equalizer.Slope.allCases {
            var equalizer = Equalizer.flat
            equalizer.move(4, to: 1000, gain: 0)
            equalizer.change(4) { ($0.kind, $0.slope) = (kind, slope) }
            let hertz = kind == .lowCut ? 500.0 : 2000
            let rig = try Rig(equalizer)
            try rig.play(Self.tone(hertz))
            let heard = Self.decibels(try rig.render(48000).map(\.x), hertz)
            #expect(abs(heard + Double(slope.rawValue)) < 2, "\(slope): \(heard)")
        }
    }

    @Test(arguments: Equalizer.Part.allCases) func aBandCanChangeOnePartOnly(_ part: Equalizer.Part) throws {
        var equalizer = Equalizer.flat
        equalizer.part = part
        equalizer.move(4, to: 1000, gain: 6)
        let rig = try Rig(equalizer)
        // Different tones left and right, so mid and side each hold half of both.
        try rig.play(zip(Self.tone(1000), Self.tone(1000)).map { SIMD2($0.x, $1.x * 0.5) })
        let out = try rig.render(48000)
        let (left, right) = (pow(10, Self.decibels(out.map(\.x), 1000) / 20), pow(10, Self.decibels(out.map(\.y), 1000) / 20))
        let up = pow(10, 6.0 / 20)
        let expected: (Double, Double) = switch part {
        case .stereo: (up, up / 2)
        case .mid: (0.75 * up + 0.25, 0.75 * up - 0.25)
        case .side: (0.75 + 0.25 * up, 0.75 - 0.25 * up)
        }
        #expect(abs(left - expected.0) < 0.02 && abs(right - expected.1) < 0.02, "\(left) \(right)")
    }

    @Test func muteAndSolo() throws {
        func level(_ hertz: Double, _ change: (inout Equalizer) -> Void) throws -> Double {
            var equalizer = Equalizer.flat
            change(&equalizer)
            let rig = try Rig(equalizer)
            try rig.play(Self.tone(hertz))
            return Self.decibels(try rig.render(48000).map(\.x), hertz)
        }
        let mute = { (equalizer: inout Equalizer) in equalizer.muted = [3] }
        let solo = { (equalizer: inout Equalizer) in equalizer.solo = [3] }
        #expect(try level(630, mute) < -9)
        #expect(try abs(level(60, mute)) < 0.1)
        #expect(try abs(level(8000, mute)) < 0.1)
        #expect(try abs(level(630, solo)) < 3)
        #expect(try level(60, solo) < -55)
        #expect(try level(8000, solo) < -55)
    }

    /// A pure tone has no high pitches of its own, so a click would show as a jump in its curve.
    @Test func changesNeverClick() throws {
        let rig = try Rig(), hertz = 100.0
        try rig.play(Self.tone(hertz, 200_000, size: 0.2))
        var equalizer = Equalizer.flat
        let out = try rig.render(200_000) { frame in
            switch frame / 1024 {
            case 10: equalizer.move(1, to: 90, gain: 6)
            case 30: equalizer.move(1, to: 60, gain: -6)
            case 50: equalizer.solo = [3]
            case 70: equalizer.solo = []
            case 90: equalizer.muted = [2]
            case 110: equalizer.muted = []; equalizer.part = .side
            case 130: equalizer.level = -6
            case 150: equalizer.isOn = false
            case 170: equalizer.part = .stereo; equalizer.change(1) { $0.kind = .lowCut }; equalizer.isOn = true
            default: return
            }
            rig.core.set(equalizer)
        }.map { Double($0.x) }
        // The tone's own second difference is at most 0.4 · (2π·100/48000)² = 0.00007.
        let sharpest = (1..<out.count - 1).map { abs(out[$0 - 1] - 2 * out[$0] + out[$0 + 1]) }.max()!
        print("MEASURE EQ sharpest corner while changing: \(sharpest)")
        #expect(sharpest < 0.002)
    }

    @Test func nothingClips() throws {
        var equalizer = Equalizer(gains: Array(repeating: 12, count: 8))
        equalizer.level = 12
        let rig = try Rig(equalizer)
        try rig.play(Self.noise(96000, size: 0.9))
        let peak = try rig.render(96000).map { max(abs($0.x), abs($0.y)) }.max()!
        #expect(peak <= 0.98, "\(peak)")
        #expect(peak > 0.9)
    }

    @Test func aDamagedSampleDoesNotStay() throws {
        var equalizer = Equalizer.flat
        equalizer.move(4, to: 1000, gain: 6)
        let rig = try Rig(equalizer)
        var sound = Self.tone(1000)
        sound[5000] = [.nan, .infinity]
        try rig.play(sound)
        let out = try rig.render(48000)
        #expect(out.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        #expect(abs(Self.decibels(out.map(\.x), 1000) - 6) < 0.1)
    }

    /// The player's own volume has to go on working behind the equalizer, because pauses and seeks fade with it.
    @Test func thePlayersVolumeStillCounts() throws {
        let rig = try Rig(volume: 0.5)
        try rig.play(Self.tone(1000))
        #expect(abs(Self.decibels(try rig.render(48000).map(\.x), 1000) + 6.02) < 0.1)
    }

    @Test func dotsNeverCross() {
        var equalizer = Equalizer.flat
        equalizer.move(3, to: 50_000, gain: 99)
        #expect(equalizer.bands[3].frequency < 1600 && equalizer.bands[3].gain == 12)
        equalizer.move(3, to: .nan, gain: .nan)
        #expect(equalizer.bands[3].gain == 12)
        equalizer.move(9, to: 100, gain: 1)
        equalizer.part = .side
        #expect(equalizer.bands[3].gain == 0)
    }

    @Test func aDamagedFileStaysInRange() throws {
        var equalizer = Equalizer(gains: [1, 2, 3, 4, 5, 6, 7, 8])
        equalizer.muted = [2]
        let good = try JSONEncoder().encode(equalizer)
        #expect(try JSONDecoder().decode(Equalizer.self, from: good) == equalizer)
        var file = try #require(try JSONSerialization.jsonObject(with: good) as? [String: Any])
        file["level"] = 1e9
        file["solo"] = [99, 1]
        var curves = try #require(file["curves"] as? [[[String: Any]]])
        curves[0][1]["frequency"] = -5
        curves[1][0]["gain"] = 1e9
        file["curves"] = curves
        var read = try JSONDecoder().decode(Equalizer.self, from: JSONSerialization.data(withJSONObject: file))
        #expect(read.level == 12 && read.solo == [1])
        #expect(read.bands == Equalizer.flat.bands)
        read.part = .mid
        #expect(read.bands[0].gain == 12)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SINGBING_COST"] != nil)) func cost() {
        func measure(_ name: String, _ equalizer: Equalizer) {
            let core = EqualizerCore(equalizer)
            core.use(rate: 48000)
            let kernel = EqualizerKernel(core: core, rate: 48000), sound = Self.noise(1024)
            var left = sound.map(\.x), right = sound.map(\.y)
            let time = ContinuousClock().measure {
                for _ in 0..<469 {
                    for frame in 0..<1024 { (left[frame], right[frame]) = (sound[frame].x, sound[frame].y) }
                    _ = kernel.process(&left, &right, 1024, hostTime: 0)
                }
            }
            print("MEASURE EQ \(name): \(Double(time.components.attoseconds) / 1e18 * 10) % of a core")
        }
        var curve = Equalizer(gains: Array(repeating: 4, count: 8))
        measure("flat", .flat)
        measure("eight bands", curve)
        curve.solo = [3]
        measure("eight bands and solo", curve)
    }
}
