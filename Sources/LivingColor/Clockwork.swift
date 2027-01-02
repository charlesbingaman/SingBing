import Foundation
import Shared
import simd

/// Turns the song's place and the settings into the numbers the picture is drawn from. No graphics and no
/// clock of its own, so it can be tested. Everything in it moves smoothly: nothing may flash.
struct Clockwork {
    /// The character of the motion. The analysis names no genre or mood, so the tag and the measurements decide.
    enum Character { case stillWater, tide, pulse }

    /// What one picture needs.
    struct Frame: Equatable {
        /// Runs on with the music, in radians. Never jumps, also not when the song does.
        var drift = 0.0
        /// Beats since the song began, with the part of the current one. 0 without a clear beat.
        var beat = 0.0
        /// How strongly rings and swells may follow the beat.
        var beatPower: Float = 0
        /// The whole field's brightness beside 1.
        var lift: Float = 0
        var kick: Float = 0, snare: Float = 0, loudness: Float = 0.5, bass: Float = 0, vocals: Float = 0
        /// How much wider the shapes are now than at the start of the bar.
        var swell: Float = 0
        /// The chosen strength, 0 to 1.
        var amount: Float = 0.55
        /// The kind of music: 0 still water, 0.5 tide, 1 pulse. Calm music gets wide shapes, driving music tight ones.
        var manner: Float = 0.5
        /// Each section of the song arranges the picture anew. This glides from one arrangement to the next.
        var scene: Float = 0
        /// Eight parts of the sound, low to high, 0 to 1.
        var bands = SIMD8<Float>(repeating: 0)
        /// How hard the low notes hit right now, already as strong as the energy allows. 0 when nothing is heard.
        var punch: Float = 0
        var ball = Ball()
        var ground = SIMD3<Float>(), field1 = SIMD3<Float>(), field2 = SIMD3<Float>(), accent = SIMD3<Float>()
    }

    private(set) var frame = Frame()
    /// Nothing will change until something new arrives, so drawing can stop.
    private(set) var isSettled = false

    private var rate = 0.0
    /// The sound as it arrives, smoothed once. The picture follows this, so it neither starts nor stops with a jerk.
    private var heard = SIMD8<Float>(repeating: 0)
    /// Each part's own quiet and loud end of the last seconds. Loud modern songs leave little between them.
    private var quiet = SIMD8<Float>(repeating: 1), loudest = SIMD8<Float>(repeating: 0)
    /// Seconds since each part's last full hit, how much of the current one is shown, and if it has fallen since.
    private var since = SIMD8<Double>(repeating: 9), share = SIMD8<Float>(repeating: 1), isDown = SIMD8<Float>(repeating: 1)
    private var isJumping = false
    /// The strength there is now. On Auto it glides to another song's, and nil is before the first picture.
    private var held: Double?
    private var tumble = Tumble()
    private var turn = 0.0
    /// Moves the slow waves of songs that can't be heard. Runs faster the stronger the energy is.
    private var breath = 0.0
    private var from: [Oklab] = [], to: [Oklab] = [], fade = 1.0
    private var target: (scheme: Scheme, black: Bool)?
    private var range: LoudnessRange?

    /// Seconds a change of scheme takes.
    static let crossfade = 1.4

    /// - Parameters:
    ///   - time: the place in the song, in seconds.
    ///   - elapsed: seconds since the last picture.
    ///   - levels: what is heard, if the player says so.
    ///   - size: of the picture in points, if it shows the ball.
    mutating func step(_ given: LivingInput, time: Double, elapsed: Double, levels: [Float]?, isStill: Bool, size: SIMD2<Double>? = [1728, 1117]) {
        let elapsed = min(0.1, max(0, elapsed)), before = frame, input = decide(given, time, elapsed)
        let moves = input.isPlaying && !isStill
        let chosen = Float(min(1, max(0, input.strength))), strength = chosen / 0.55, analysis = input.analysis
        let song = analysis.flatMap { moves ? Place($0, at: time) : nil }

        // Drift: one slow turn every eight bars at the standard speed.
        let tempo = input.drivers.contains(.tempo) ? 84 * pow(min(190, max(50, analysis?.tempo ?? input.taggedTempo ?? 84)) / 84, 0.7) : 84
        let manner = input.drivers.contains(.songType) ? Self.character(genre: input.genre, analysis: analysis) : .tide
        let pace = switch manner { case .stillWater: 0.6; case .tide: 1.0; case .pulse: 1.1 }
        let wanted = moves ? 2 * .pi / (32 * 60 / tempo) * pace * Self.haste(input.speed) : 0
        rate = Self.near(rate, wanted, elapsed, 0.6)
        if wanted == 0 && rate < 0.002 { rate = 0 }
        frame.drift += rate * elapsed
        breath += rate * elapsed * (1 + 1.4 * Double(min(1, Self.force(frame.amount))))

        frame.amount = Self.near(frame.amount, chosen, elapsed, 0.15)
        frame.manner = Self.near(frame.manner, manner == .stillWater ? 0 : manner == .tide ? 0.5 : 1, elapsed, 0.8)

        // Beats, only as far as they can be trusted.
        var power: Float = 0
        if let song, let analysis, input.drivers.contains(.beat), song.beat != nil {
            power = min(1, analysis.beatTrust * 1.3) * min(1.3, strength) * (manner == .stillWater ? 0.5 : manner == .tide ? 0.8 : 1)
        }
        let beat = song?.beat ?? 0, phase = Float(beat - beat.rounded(.down))
        // When the song jumps, its waves run on and fade before new ones start. None disappears at once.
        if song?.beat != nil {
            let next = frame.beat + elapsed * tempo / 84 * 1.4
            if abs(beat - next) > 0.75, frame.beatPower > 0.02 { isJumping = true }
            if isJumping, frame.beatPower > 0.02 { frame.beat = next } else { (frame.beat, isJumping) = (beat, false) }
        }
        frame.beatPower = Self.near(frame.beatPower, isJumping ? 0 : power, elapsed, isJumping ? 0.12 : 0.3)
        let plays = input.drivers.contains(.instruments)
        let drums = plays ? song?.activity(.drums) ?? 0 : 0.5
        // Above 160 beats a minute every second one is small, see `rise`.
        let small: Float = (analysis?.tempo ?? 0) > 160 && Int(beat) % 2 == 1 ? 0.2 : 1
        // The hits that are heard: how far each part rises out of its own last seconds. Then they alone say when, and not
        // the analysis beside them, or a fast song would hit twice as often.
        let raw = moves ? levels.flatMap(Self.parts) : nil
        let hits = input.drivers.contains(.beat) ? raw.map { rise($0, elapsed) } ?? SIMD8(repeating: 0) : SIMD8(repeating: 0)
        let hit = frame.beatPower * (raw == nil ? exp(-phase * 4) * small : hits[0]) * (0.35 + 0.65 * min(1, drums * 1.5))
        frame.kick = Self.pulse(frame.kick, hit, elapsed)
        frame.snare = Self.pulse(frame.snare, Int(beat) % 2 == 1 ? hit * 0.8 : 0, elapsed)
        // Once a bar, 2 to 5 percent, as a slow swell.
        let swell = Float(song?.bar.map { 0.5 - 0.5 * cos(2 * .pi * $0) } ?? 0)
        frame.lift = Self.near(frame.lift, swell * min(0.05, 0.035 * frame.beatPower), elapsed, 0.08)

        // The shapes themselves breathe with the bar: 6 percent at the standard strength, 14 when vivid.
        let widest = max(0, 0.06 + (chosen - 0.55) * 0.2286) * min(1, analysis?.beatTrust ?? 0)
        frame.swell = Self.near(frame.swell, power > 0 ? swell * widest : 0, elapsed, 0.08)

        var loud: Float = 0.5
        if input.drivers.contains(.loudness), let song, let curve = analysis?.loudness {
            if range?.fits(curve) != true { range = LoudnessRange(curve) }
            loud = range?.place(curve.value(at: song.time)) ?? 0.5
        }
        frame.loudness = Self.near(frame.loudness, moves ? loud : 0.5, elapsed, 0.8)
        frame.bass = Self.near(frame.bass, plays ? song?.activity(.bass) ?? 0 : 0, elapsed, 0.3)
        frame.vocals = Self.near(frame.vocals, plays ? song?.activity(.vocals) ?? 0 : 0, elapsed, 0.3)
        let force = Self.force(chosen)
        let wantedBands = Self.bands(raw, frame, breath, moves: moves, apart: plays)
        for band in 0..<8 {
            heard[band] = Self.near(heard[band], wantedBands[band], elapsed, wantedBands[band] > heard[band] ? 0.06 : 0.35)
            // The stronger the energy, the less of the steady sound is left between the hits.
            let goal = raw == nil ? heard[band] : min(1, heard[band] * (1 - 0.7 * min(1, force)) + hits[band] * 0.9 * force)
            frame.bands[band] = Self.near(frame.bands[band], goal, elapsed, goal > frame.bands[band] ? 0.07 - 0.045 * Double(min(1, force)) : 0.09)
        }
        // What is heard counts. Where only the analysis is known, its beat does.
        let punch = raw == nil ? min(1, frame.kick) : max(hits[0], hits[1] * 0.7)
        frame.punch = Self.near(frame.punch, punch * force, elapsed, punch * force > frame.punch ? 0.022 : 0.10)

        if let size {
            if moves, input.speed > 0 {
                let energy = Double(chosen), own = Self.haste(0.15 + 0.55 * energy)
                let beats = input.drivers.contains(.beat) ? analysis?.beats ?? [] : []
                tumble.move(to: time, .init(energy: energy, pace: min(2, Self.haste(input.speed) / own), trust: Double(analysis?.beatTrust ?? 0),
                                            loudness: Double(frame.loudness), seed: (beats.first ?? 0).truncatingRemainder(dividingBy: 1) + tempo / 1000, size: size)) { Place.place($0, beats) }
            }
            frame.ball = tumble.shown
        }

        let section = moves && input.drivers.contains(.sections) ? song?.section : nil
        if let section {
            // Never faster than the shapes drift by themselves, so a new section does not lurch.
            let way = Self.near(frame.scene, [0, 1.6, 0.6, 2.2][section % 4] * min(1.3, strength), elapsed, 1.6) - frame.scene
            frame.scene += min(0.3 * Float(elapsed), max(-0.3 * Float(elapsed), way))
        }
        color(input, section: section, strength: Double(chosen), elapsed: elapsed, isStill: isStill)
        isSettled = !moves && (given.auto == nil || held == given.auto?.song.value(at: time)) && rate == 0 && fade >= 1 && Self.isClose(before, frame)
    }

    /// On Auto, what the song wants at this place. Within a song the level comes as a slow curve; another song's,
    /// or another place's, is reached in about 1.2 seconds.
    private mutating func decide(_ given: LivingInput, _ time: Double, _ elapsed: Double) -> LivingInput {
        guard let auto = given.auto else { held = given.strength; return given }
        let wanted = auto.song.value(at: time), now = held ?? wanted
        let next = now + (wanted - now) * (1 - exp(-elapsed / 0.4))
        held = abs(wanted - next) < 0.0005 ? wanted : next
        var input = given
        input.strength = held!
        input.speed = given.speed > 0 ? 0.15 + 0.55 * input.strength : 0
        input.drivers = given.speed > 0 ? input.strength < SongIntensity.beatStarts ? auto.calm : auto.full : given.drivers
        return input
    }

    // MARK: Color

    private mutating func color(_ input: LivingInput, section: Int?, strength: Double, elapsed: Double, isStill: Bool) {
        if target?.scheme != input.scheme || target?.black != input.blackGround {
            from = target == nil ? [] : mixed
            let scheme = input.scheme
            to = [input.blackGround ? SIMD3() : scheme.ground, scheme.field1, scheme.field2, scheme.accent].map { Oklab(srgb: SIMD3<Double>($0)) }
            fade = from.isEmpty ? 1 : 0
            target = (scheme, input.blackGround)
        }
        fade = min(1, fade + elapsed / Self.crossfade)
        // The sections have no names, so the scheme turns a little at each and comes back at every other one.
        var wanted = section.map { [0, 1, 0, -0.9][$0 % 4] * Self.hueTurn(strength) } ?? (isStill ? 0 : turn)
        if section == nil && !input.drivers.contains(.sections) { wanted = 0 }
        turn = Self.near(turn, wanted, elapsed, 1.2)
        let colors = mixed.enumerated().map { index, color in
            // Lightness stays, so text on top stays readable however strong the colors are.
            switch index {
            case 0: color.srgb
            case 3: Oklab(l: color.l, chroma: color.chroma * (0.45 + Double(frame.amount)), hue: color.hue + turn * 0.4).srgb
            default: Oklab(l: color.l, chroma: color.chroma * (0.3 + 1.273 * Double(frame.amount)), hue: color.hue + turn).srgb
            }
        }
        (frame.ground, frame.field1, frame.field2, frame.accent) = (colors[0], colors[1], colors[2], colors[3])
    }

    /// Degrees from one section to the next: none when calm, 15 as standard, 30 when vivid.
    private static func hueTurn(_ strength: Double) -> Double {
        strength < 0.55 ? max(0, strength - 0.35) * 75 : 15 + (strength - 0.55) * 43
    }

    private var mixed: [Oklab] {
        guard fade < 1 else { return to }
        let part = fade * fade * (3 - 2 * fade)
        return zip(from, to).map { Oklab(l: $0.l + ($1.l - $0.l) * part, a: $0.a + ($1.a - $0.a) * part, b: $0.b + ($1.b - $0.b) * part) }
    }

    // MARK: Sound

    /// How hard the music may hit: not at all when still, softly when calm, clearly as standard, with everything when vivid.
    static func force(_ energy: Float) -> Float { pow(energy / 0.9, 1.3) }

    private static func parts(_ levels: [Float]) -> SIMD8<Float>? {
        guard levels.count >= 8 else { return nil }
        var parts = SIMD8<Float>()
        for band in 0..<8 {
            let part = levels[(band * levels.count / 8)..<((band + 1) * levels.count / 8)]
            parts[band] = part.reduce(0, +) / Float(part.count)
        }
        return parts
    }

    private mutating func rise(_ raw: SIMD8<Float>, _ elapsed: Double) -> SIMD8<Float> {
        var hits = SIMD8<Float>()
        for band in 0..<8 {
            quiet[band] = Self.near(quiet[band], raw[band], elapsed, raw[band] < quiet[band] ? 0.03 : 2.5)
            loudest[band] = Self.near(loudest[band], raw[band], elapsed, raw[band] > loudest[band] ? 0.02 : 2.5)
            let part = min(1, max(0, (raw[band] - quiet[band]) / max(0.12, loudest[band] - quiet[band])))
            // More than three flashes in a second can cause seizures. In very fast music every second hit is a small one,
            // so there are never more than three full ones.
            since[band] += elapsed
            if isDown[band] > 0, part > 0.5 {
                share[band] = since[band] < 0.37 ? 0.2 : 1
                if share[band] == 1 { since[band] = 0 }
                isDown[band] = 0
            } else if part < 0.4 { isDown[band] = 1 }
            hits[band] = part * part * share[band]
        }
        return hits
    }

    private static func bands(_ parts: SIMD8<Float>?, _ frame: Frame, _ breath: Double, moves: Bool, apart: Bool) -> SIMD8<Float> {
        var wanted = SIMD8<Float>(repeating: 0)
        if let parts {
            // Near Still the picture hardly follows the sound.
            let follows = min(1, frame.amount / 0.5)
            for band in 0..<8 { wanted[band] = 0.35 + (min(1, max(0, (parts[band] - 0.25) / 0.6)) - 0.35) * follows }
        } else if moves {
            // Without the sound itself, slow waves, and what the analysis knows. They reach further the stronger the
            // energy is: each part comes and goes by itself, like breath, and nothing looks like a beat.
            let deep = min(1, force(frame.amount))
            for band in 0..<8 {
                let wave = Float(0.5 + 0.5 * sin(breath * (1.3 + 0.37 * Double(band)) + Double(band) * 2.1))
                wanted[band] = ((0.2 + 0.35 * wave) * (1 - deep) + (0.03 + 0.95 * wave * wave) * deep) * (0.5 + 0.5 * frame.loudness)
            }
            wanted[0] = max(wanted[0], frame.kick)
            wanted[1] = max(wanted[1], frame.bass * 0.6)
            wanted[3] = max(wanted[3], frame.vocals * 0.6)
            wanted[5] = max(wanted[5], frame.snare)
        }
        // Without the instruments the whole picture moves as one.
        if !apart { wanted = SIMD8(repeating: wanted.sum() / 8) }
        return simd_min(wanted * (0.45 + frame.amount), SIMD8(repeating: 1))
    }

    static func character(genre: String, analysis: SongAnalysis?) -> Character {
        let genre = genre.folded
        func has(_ words: [String]) -> Bool { words.contains(where: genre.contains) }
        if let analysis, let drums = analysis.activity[.drums]?.values, !drums.isEmpty {
            let share = drums.reduce(0, +) / Float(drums.count)
            if share < 0.1 { return .stillWater }
            return share > 0.3 && analysis.beatTrust > 0.5 && (analysis.tempo ?? 0) >= 100 ? .pulse : .tide
        }
        if has(["ambient", "classical", "new age", "slack key"]) { return .stillWater }
        return has(["electro", "dance", "metal", "punk", "hip", "house", "techno"]) ? .pulse : .tide
    }

    /// From standing still to half as fast again as standard. Vivid is richer, not hurried.
    private static func haste(_ speed: Double) -> Double {
        let speed = min(1, max(0, speed))
        return speed < 0.45 ? pow(speed / 0.45, 2) : 1 + (speed - 0.45) * 1.3
    }

    // MARK: Smoothing

    /// Comes closer in about `span` seconds, whatever the frame rate.
    private static func near(_ value: Double, _ goal: Double, _ elapsed: Double, _ span: Double) -> Double { value + (goal - value) * (1 - exp(-elapsed / span)) }
    private static func near(_ value: Float, _ goal: Float, _ elapsed: Double, _ span: Double) -> Float { Float(near(Double(value), Double(goal), elapsed, span)) }
    /// A beat is quick and clear, but it takes a few frames to rise, and it falls slowly.
    private static func pulse(_ value: Float, _ goal: Float, _ elapsed: Double) -> Float { near(value, goal, elapsed, goal > value ? 0.05 : 0.30) }

    private static func isClose(_ one: Frame, _ two: Frame) -> Bool {
        let small: Float = 0.0005
        return abs(one.beatPower - two.beatPower) < small && abs(one.kick - two.kick) < small && abs(one.punch - two.punch) < small && abs(one.snare - two.snare) < small
            && abs(one.lift - two.lift) < small && abs(one.swell - two.swell) < small && abs(one.loudness - two.loudness) < small && abs(one.bass - two.bass) < small
            && abs(one.vocals - two.vocals) < small && abs(one.amount - two.amount) < small && abs(one.manner - two.manner) < small && simd_reduce_max(simd_abs(one.bands - two.bands)) < small
            && [(one.ground, two.ground), (one.field1, two.field1), (one.field2, two.field2), (one.accent, two.accent)].allSatisfy { simd_reduce_max(simd_abs($0 - $1)) < small }
    }
}

/// Most songs are loud from start to end. Measured against its own quiet and loud places, each one has both.
private struct LoudnessRange {
    private let low, high: Float
    private let count: Int, first: Float, last: Float

    init(_ curve: SongAnalysis.Curve) {
        let sorted = curve.values.sorted()
        (count, first, last) = (sorted.count, curve.values.first ?? 0, curve.values.last ?? 0)
        (low, high) = sorted.isEmpty ? (0, 1) : (sorted[sorted.count / 10], sorted[sorted.count * 95 / 100])
    }
    func fits(_ curve: SongAnalysis.Curve) -> Bool { count == curve.values.count && first == curve.values.first ?? 0 && last == curve.values.last ?? 0 }
    /// A song that hardly changes stays near the middle.
    func place(_ value: Float) -> Float { min(1, max(0, 0.5 + (value - (low + high) / 2) / max(0.15, high - low))) }
}

/// The place in the song's beats, bars and sections.
private struct Place {
    let time: Double
    let beat: Double?
    /// 0 to 1 within the bar.
    let bar: Double?
    let section: Int?
    private let analysis: SongAnalysis

    init(_ analysis: SongAnalysis, at time: Double) {
        (self.analysis, self.time) = (analysis, time)
        beat = Self.place(time, analysis.beats)
        bar = Self.place(time, analysis.bars).map { $0 - $0.rounded(.down) }
        section = Self.last(analysis.sections.count) { analysis.sections[$0].start <= time }
    }

    func activity(_ instrument: SongAnalysis.Instrument) -> Float { analysis.activity[instrument]?.value(at: time) ?? 0 }

    /// The index of the last mark with the part of the way to the next. Nil outside the marks.
    static func place(_ time: Double, _ marks: [Double]) -> Double? {
        guard let index = last(marks.count, { marks[$0] <= time }), index + 1 < marks.count, marks[index + 1] > marks[index] else { return nil }
        return Double(index) + (time - marks[index]) / (marks[index + 1] - marks[index])
    }

    private static func last(_ count: Int, _ holds: (Int) -> Bool) -> Int? {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low + high) / 2
            if holds(middle) { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }
}
