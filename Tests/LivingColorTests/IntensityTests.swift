import Foundation
import Shared
import simd
import Testing
@testable import LivingColor

@Suite struct IntensityTests {
    /// - Parameter parts: seconds, loudness and share of drums of each part.
    private func made(_ tempo: Double, _ trust: Float, _ parts: [(Double, Float, Float)], lufs: Double = -12) -> SongAnalysis {
        var song = SongAnalysis(), start = 0.0, loud: [Float] = [], drums: [Float] = []
        for (long, loudness, drum) in parts {
            song.sections.append(.init(name: "", start: start, end: start + long))
            loud += [Float](repeating: loudness, count: Int(long)); drums += [Float](repeating: drum, count: Int(long))
            start += long
        }
        (song.tempo, song.beatTrust, song.integratedLoudness) = (tempo, trust, lufs)
        song.beats = stride(from: 0, to: start, by: 60 / tempo).map { $0 }
        song.bars = stride(from: 0, to: start, by: 240 / tempo).map { $0 }
        song.loudness = .init(step: 1, values: loud)
        song.activity = [.drums: .init(step: 1, values: drums), .bass: .init(step: 1, values: drums)]
        return song
    }
    private func whole(_ tempo: Double, _ trust: Float, _ drums: Float, _ loud: Float = 0.85, lufs: Double = -12) -> SongAnalysis { made(tempo, trust, [(200, loud, drums)], lufs: lufs) }

    @Test func calmSongsStayLowAndWildOnesGoHigh() {
        let piano = SongIntensity(genre: "Classical", analysis: whole(70, 0.1, 0, 0.6)).level
        let ballad = SongIntensity(genre: "Pop", analysis: whole(72, 1, 0.2, 0.75)).level
        let band = SongIntensity(genre: "Pop", analysis: whole(105, 1, 0.4)).level
        let punk = SongIntensity(genre: "Punk", analysis: whole(170, 1, 0.65, 0.95)).level
        #expect((0.28...0.40).contains(piano) && ballad > piano && ballad < 0.52, "\(piano) \(ballad)")
        #expect((0.48...0.68).contains(band), "\(band)")
        #expect((0.80...0.90).contains(punk), "\(punk)")
        // How loud the file was made changes nothing.
        #expect(SongIntensity(genre: "Pop", analysis: whole(72, 1, 0.2, 0.75, lufs: -5)).level == ballad)
    }

    @Test func withoutTheSoundItsKindDecides() {
        func level(_ genre: String, _ known: SongIntensity.Known = .init()) -> Double { SongIntensity(genre: genre, analysis: nil, known: known).level }
        #expect(level("") == 0.55 && level("Something nobody has heard of") == 0.55)
        #expect(level("Ambient") < level("Classical") && level("Classical") < level("Jazz") && level("Jazz") < level("Pop") && level("Pop") < level("Hard Rock"))
        #expect(level("Soft Rock") < level("Rock") && level("Therapy") == 0.55)
        #expect(level("Rock", .init(tempo: 80)) < level("Rock", .init(tempo: 150)))
        #expect(level("Ambient", .init(energy: 0.95)) > 0.8 && level("Metal", .init(energy: 0)) < 0.3)
        // What was measured counts more than what others say.
        #expect(SongIntensity(genre: "Pop", analysis: whole(105, 1, 0.4), known: .init(energy: 1)).level == SongIntensity(genre: "Pop", analysis: whole(105, 1, 0.4)).level)
    }

    @Test func itFollowsTheSongsPartsAndNeverJumps() {
        let song = SongIntensity(genre: "Pop", analysis: made(120, 1, [(16, 0.5, 0), (4, 1, 0.9), (30, 0.8, 0.5), (5, 0.3, 0), (30, 1, 0.9), (20, 0.5, 0.1), (40, 1, 0.9), (4, 0, 0)]))
        let values = (0...1500).map { song.value(at: Double($0) / 10) }
        #expect(values.allSatisfy { SongIntensity.range.contains($0) && abs($0 - song.level) <= SongIntensity.reach + 0.0001 })
        #expect(song.value(at: 75) > song.level + 0.03 && song.value(at: 8) < song.level - 0.05)
        // At most 0.24 in four seconds, as a soft curve.
        #expect(zip(values, values.dropFirst()).allSatisfy { abs($0 - $1) < 0.0095 })
        var turns: [Int] = [], way = 0.0
        for (i, step) in zip(values, values.dropFirst()).map({ $1 - $0 }).enumerated() where abs(step) > 1e-9 {
            if way * step < 0 { turns.append(i) }
            way = step
        }
        #expect(!turns.isEmpty && zip(turns, turns.dropFirst()).allSatisfy { $1 - $0 >= 79 })
    }

    @Test func thePictureGlidesToAnotherSong() {
        var calm = input(whole(70, 1, 0)), wild = input(whole(170, 1, 0.7, 0.95))
        calm.auto = .init(SongIntensity(genre: "Ambient", analysis: calm.analysis)); wild.auto = .init(SongIntensity(genre: "Metal", analysis: wild.analysis))
        var clock = Clockwork(), amounts: [Float] = [], beats: [Float] = []
        func run(_ input: LivingInput, _ seconds: Double) {
            for frame in 0..<Int(seconds * 120) {
                clock.step(input, time: 40 + Double(frame) / 120, elapsed: 1 / 120, levels: nil, isStill: false)
                amounts.append(clock.frame.amount); beats.append(clock.frame.beatPower)
            }
        }
        run(calm, 4)
        // Under 45 the beat is left out.
        #expect(abs(Double(clock.frame.amount) - calm.auto!.song.level) < 0.01 && clock.frame.beatPower == 0)
        amounts = []
        run(wild, 3)
        let low = Float(calm.auto!.song.level), far = Float(wild.auto!.song.level) - low
        #expect(far > 0.4 && clock.frame.beatPower > 0.5)
        #expect(amounts[60] - low < far * 0.8 && amounts[200] - low > far * 0.9, "It takes about 1.2 seconds")
        #expect(zip(amounts, amounts.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
        // Reduce Motion still wins.
        wild.speed = 0
        wild.drivers = []
        run(wild, 3)
        #expect(clock.frame.beatPower < 0.01)
    }
}
