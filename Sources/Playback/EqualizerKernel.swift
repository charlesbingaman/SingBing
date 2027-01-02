import AVFAudio
import Foundation
import Synchronization

/// What the filters should become. Plain memory, so that the audio thread never allocates or frees anything.
struct EqualizerTargets {
    /// Three curves of eight bands with up to four filters each.
    static let slots = Equalizer.Part.allCases.count * Equalizer.bandCount * EqualizerDesign.sections

    let filters = UnsafeMutablePointer<Filter>.allocate(capacity: slots)
    /// The pitches where the mixer's ranges meet, as `Filter.pitch`, and how loud each range is.
    let edges = UnsafeMutablePointer<Double>.allocate(capacity: Equalizer.bandCount)
    let levels = UnsafeMutablePointer<Double>.allocate(capacity: Equalizer.bandCount)
    var level = 1.0

    init() {
        filters.initialize(repeating: Filter(), count: Self.slots)
        edges.initialize(repeating: 1, count: Equalizer.bandCount)
        levels.initialize(repeating: 1, count: Equalizer.bandCount)
    }
    func free() {
        filters.deallocate()
        edges.deallocate()
        levels.deallocate()
    }

    /// Not for the audio thread.
    mutating func set(_ equalizer: Equalizer, rate: Double) {
        var slot = 0
        for part in Equalizer.Part.allCases {
            for made in EqualizerDesign(equalizer.bands(of: part), rate: rate).filters {
                for section in 0..<EqualizerDesign.sections {
                    if equalizer.isOn, section < made.count { filters[slot] = made[section] } else {
                        // It fades out where it is.
                        (filters[slot].m0, filters[slot].m1, filters[slot].m2) = (1, 0, 0)
                    }
                    slot += 1
                }
            }
        }
        for band in 0..<Equalizer.bandCount { levels[band] = !equalizer.isOn || equalizer.isHeard(band) ? 1 : 0 }
        for (place, edge) in equalizer.edges.enumerated() { edges[place] = Filter.pitch(edge, rate) }
        level = equalizer.isOn ? pow(10, equalizer.level / 20) : 1
    }

    mutating func copy(_ other: EqualizerTargets) {
        filters.update(from: other.filters, count: Self.slots)
        edges.update(from: other.edges, count: Equalizer.bandCount)
        levels.update(from: other.levels, count: Equalizer.bandCount)
        level = other.level
    }
}

/// The memory of one filter, for both channels.
struct FilterMemory { var one = SIMD2<Double>.zero, two = SIMD2<Double>.zero }

/// A filter's numbers ready for use: a1, a2, a3, m0, m1, m2.
typealias Ready = SIMD8<Double>

extension Filter {
    @inline(__always) var ready: Ready {
        let a1 = 1 / (1 + g * (g + k)), a2 = g * a1
        return [a1, a2, g * a2, m0, m1, m2, 0, 0]
    }
}

extension FilterMemory {
    /// One step. Gives the middle and the low part, from which every kind of filter is mixed.
    @inline(__always) mutating func step(_ input: SIMD2<Double>, _ a1: Double, _ a2: Double, _ a3: Double) -> (middle: SIMD2<Double>, low: SIMD2<Double>) {
        let v3 = input - two
        let v1 = a1 * one + a2 * v3
        let v2 = two + a2 * one + a3 * v3
        one = 2 * v1 - one
        two = 2 * v2 - two
        return (v1, v2)
    }
}

/// Splits sound in two at one pitch, 24 dB per octave, so that both parts together are as loud as before.
struct Crossover {
    private var first = FilterMemory(), low = FilterMemory(), high = FilterMemory()
    private static let k = 2.0.squareRoot()
    /// a1, a2, a3.
    @inline(__always) static func ready(_ g: Double) -> SIMD3<Double> {
        let a1 = 1 / (1 + g * (g + k))
        return [a1, g * a1, g * g * a1]
    }
    @inline(__always) mutating func split(_ x: SIMD2<Double>, _ a: SIMD3<Double>) -> (low: SIMD2<Double>, high: SIMD2<Double>) {
        let one = first.step(x, a.x, a.y, a.z)
        let under = low.step(one.low, a.x, a.y, a.z).low
        let over = x - Self.k * one.middle - one.low
        let two = high.step(over, a.x, a.y, a.z)
        return (under, over - Self.k * two.middle - two.low)
    }
    /// Turns the phase as the two parts of `split` together do.
    @inline(__always) static func turn(_ x: SIMD2<Double>, _ a: SIMD3<Double>, _ memory: inout FilterMemory) -> SIMD2<Double> {
        x - 2 * k * memory.step(x, a.x, a.y, a.z).middle
    }
}

/// The equalizer, the mixer and the protection against clipping, on the audio thread.
///
/// Every number glides to its new value within a few hundredths of a second, so nothing clicks. With nothing to
/// do the sound goes by untouched, bit for bit.
final class EqualizerKernel: @unchecked Sendable {
    private static let chunk = 32, bands = Equalizer.bandCount, sections = EqualizerDesign.sections
    /// -0.3 dB. Above it the limiter steps in.
    static let ceiling = 0.966
    /// How far the limiter looks ahead, which is also how much later the sound comes while the equalizer works.
    static let lookAhead = 0.0015
    private static let delayRoom = 512

    private struct State {
        var seen = -1
        var isAwake = false
        /// Of the changed sound against the untouched one, 0 to 1.
        var wet = 0.0
        var level = 1.0
        var mixer = 0.0
        // The limiter.
        var held = 1.0, sum = 0.0, place = 0
        /// The lowest gain that was needed in this stretch and in the one before. Each is as long as the delay.
        var lowest = 1.0, before = 1.0
    }

    private let core: EqualizerCore
    private let rate: Double
    private let glide: Double, fade: Double, release: Double
    private let delay: Int

    private var target = EqualizerTargets()
    private let state = UnsafeMutablePointer<State>.allocate(capacity: 1)
    private let filters = UnsafeMutablePointer<Filter>.allocate(capacity: EqualizerTargets.slots)
    private let memory = UnsafeMutablePointer<FilterMemory>.allocate(capacity: EqualizerTargets.slots)
    private let edges = UnsafeMutablePointer<Double>.allocate(capacity: bands)
    private let levels = UnsafeMutablePointer<Double>.allocate(capacity: bands)
    private let crossovers = UnsafeMutablePointer<Crossover>.allocate(capacity: bands)
    private let turns = UnsafeMutablePointer<FilterMemory>.allocate(capacity: bands)
    private let dry = UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity: chunk)
    private let sound = UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity: chunk)
    private let part = UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity: chunk)
    private let gains = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
    private let late = UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity: delayRoom)
    private let pulls = UnsafeMutablePointer<Double>.allocate(capacity: delayRoom)

    init(core: EqualizerCore, rate: Double) {
        (self.core, self.rate) = (core, rate)
        glide = 1 - exp(-Double(Self.chunk) / (0.012 * rate))
        fade = 1 / (0.02 * rate)
        release = 1 - exp(-1 / (0.12 * rate))
        delay = min(Int(Self.lookAhead * rate), Self.delayRoom)
        state.initialize(to: State())
        filters.initialize(repeating: Filter(), count: EqualizerTargets.slots)
        memory.initialize(repeating: FilterMemory(), count: EqualizerTargets.slots)
        edges.initialize(repeating: 1, count: Self.bands)
        levels.initialize(repeating: 1, count: Self.bands)
        crossovers.initialize(repeating: Crossover(), count: Self.bands)
        turns.initialize(repeating: FilterMemory(), count: Self.bands)
        for buffer in [dry, sound, part] { buffer.initialize(repeating: .zero, count: Self.chunk) }
        gains.initialize(repeating: 1, count: Self.chunk)
        late.initialize(repeating: .zero, count: Self.delayRoom)
        pulls.initialize(repeating: 1, count: Self.delayRoom)
    }

    deinit {
        target.free()
        state.deallocate()
        filters.deallocate()
        memory.deallocate()
        edges.deallocate()
        levels.deallocate()
        crossovers.deallocate()
        turns.deallocate()
        for buffer in [dry, sound, part, late] { buffer.deallocate() }
        gains.deallocate()
        pulls.deallocate()
    }

    /// Changes the sound in place.
    /// - Returns: false if it was left alone.
    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ count: Int, hostTime: UInt64) -> Bool {
        let s = state
        if core.fetch(&target, newerThan: &s.pointee.seen), !s.pointee.isAwake, !isFlat { wake() }
        let watched = core.beginBlock(count, hostTime: hostTime)
        guard s.pointee.isAwake else {
            if watched { core.tape.write(left, right, count) }
            return false
        }
        var start = 0
        while start < count {
            let length = min(Self.chunk, count - start)
            for frame in 0..<length {
                let x = SIMD2(Double(left[start + frame]), Double(right[start + frame]))
                // A damaged file can hold numbers that aren't any. They would stay in the filters for good.
                dry[frame] = x.x.isFinite && x.y.isFinite ? x : .zero
                sound[frame] = dry[frame]
            }
            filter(length)
            mix(length)
            finish(length)
            for frame in 0..<length {
                let out = SIMD2<Float>(sound[frame])
                left[start + frame] = out.x
                right[start + frame] = out.y
            }
            if watched { core.tape.write(dry, sound, gains, length) }
            start += length
        }
        if s.pointee.wet == 0, isFlat { s.pointee.isAwake = false }
        return true
    }

    private var isFlat: Bool {
        guard target.level == 1 else { return false }
        for slot in 0..<EqualizerTargets.slots where !target.filters[slot].isNeutral { return false }
        for band in 0..<Self.bands where target.levels[band] != 1 { return false }
        return true
    }

    /// Everything glides from flat again.
    private func wake() {
        state.pointee = State(seen: state.pointee.seen, isAwake: true)
        for slot in 0..<EqualizerTargets.slots {
            filters[slot] = target.filters[slot]
            (filters[slot].m0, filters[slot].m1, filters[slot].m2) = (1, 0, 0)
            memory[slot] = FilterMemory()
        }
        for place in 0..<Self.delayRoom { (late[place], pulls[place]) = (.zero, 1) }
        state.pointee.sum = Double(delay)
        // Below zero: nothing is heard of it until the delay has filled.
        state.pointee.wet = -Double(delay) * fade
    }

    /// One step nearer. Arrives when the rest can't be heard.
    @inline(__always) private func near(_ value: inout Double, _ goal: Double) {
        let rest = goal - value
        if abs(rest) <= 1e-6 * max(1e-3, abs(goal)) { value = goal } else { value += rest * glide }
    }

    // MARK: The curve

    private func filter(_ length: Int) {
        let size = Self.bands * Self.sections
        for curve in 0..<Equalizer.Part.allCases.count {
            let slots = curve * size..<(curve + 1) * size
            var isUsed = false
            for slot in slots where !filters[slot].isNeutral || !target.filters[slot].isNeutral { isUsed = true }
            guard isUsed else { continue }
            // Mid is the same on both sides, side is the opposite. What the curve doesn't touch stays in `sound`.
            let other = curve == 1 ? 0.5 : -0.5
            if curve > 0 {
                for frame in 0..<length {
                    let x = sound[frame]
                    part[frame] = 0.5 * x + other * SIMD2(x.y, x.x)
                    sound[frame] = x - part[frame]
                }
            }
            let buffer = curve > 0 ? part : sound
            for slot in slots {
                let goal = target.filters[slot]
                if filters[slot].isNeutral, goal.isNeutral {
                    filters[slot] = goal
                    memory[slot] = FilterMemory()
                } else if filters[slot] == goal { steady(buffer, length, &memory[slot], goal.ready) } else {
                    let old = filters[slot].ready
                    near(&filters[slot].g, goal.g)
                    near(&filters[slot].k, goal.k)
                    near(&filters[slot].m0, goal.m0)
                    near(&filters[slot].m1, goal.m1)
                    near(&filters[slot].m2, goal.m2)
                    gliding(buffer, length, &memory[slot], old, filters[slot].ready)
                }
            }
            if curve > 0 { for frame in 0..<length { sound[frame] += part[frame] } }
        }
    }

    @inline(__always) private func steady(_ buffer: UnsafeMutablePointer<SIMD2<Double>>, _ length: Int, _ memory: inout FilterMemory, _ c: Ready) {
        var own = memory
        let (a1, a2, a3, m0, m1, m2) = (c[0], c[1], c[2], c[3], c[4], c[5])
        for frame in 0..<length {
            let x = buffer[frame], out = own.step(x, a1, a2, a3)
            buffer[frame] = m0 * x + m1 * out.middle + m2 * out.low
        }
        memory = own
    }

    @inline(__always) private func gliding(_ buffer: UnsafeMutablePointer<SIMD2<Double>>, _ length: Int, _ memory: inout FilterMemory, _ from: Ready, _ to: Ready) {
        var own = memory, c = from
        let step = (to - from) / Double(length)
        for frame in 0..<length {
            c += step
            let x = buffer[frame], out = own.step(x, c[0], c[1], c[2])
            buffer[frame] = c[3] * x + c[4] * out.middle + c[5] * out.low
        }
        memory = own
    }

    // MARK: Mute and solo

    /// Takes the sound apart at the edges and puts it together again, each range as loud as it should be.
    private func mix(_ length: Int) {
        let s = state
        var isNeeded = false
        for band in 0..<Self.bands where levels[band] != 1 || target.levels[band] != 1 { isNeeded = true }
        if s.pointee.mixer == 0 {
            guard isNeeded else { return }
            edges.update(from: target.edges, count: Self.bands)
            for place in 0..<Self.bands { (crossovers[place], turns[place]) = (Crossover(), FilterMemory()) }
        }
        let count = Self.bands - 1
        for frame in 0..<length { (part[frame], scratch[frame]) = (.zero, sound[frame]) }
        for place in 0...count {
            let old = levels[place]
            near(&levels[place], target.levels[place])
            let step = (levels[place] - old) / Double(length)
            var level = old
            guard place < count else {
                for frame in 0..<length {
                    level += step
                    part[frame] += level * scratch[frame]
                }
                break
            }
            let before = edges[place]
            near(&edges[place], target.edges[place])
            let (from, to) = (Crossover.ready(before), Crossover.ready(edges[place]))
            let move = (to - from) / Double(length)
            var a = from
            for frame in 0..<length {
                a += move
                level += step
                let split = crossovers[place].split(scratch[frame], a)
                part[frame] = Crossover.turn(part[frame], a, &turns[place]) + level * split.low
                scratch[frame] = split.high
            }
        }
        for frame in 0..<length {
            s.pointee.mixer = isNeeded ? min(1, s.pointee.mixer + fade) : max(0, s.pointee.mixer - fade)
            sound[frame] += s.pointee.mixer * (part[frame] - sound[frame])
        }
    }
    private let scratch: UnsafeMutablePointer<SIMD2<Double>> = {
        let made = UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity: chunk)
        made.initialize(repeating: .zero, count: chunk)
        return made
    }()

    // MARK: Level and protection

    /// Too loud a peak is seen before it is heard, and the sound has gone down smoothly by the time it comes.
    private func finish(_ length: Int) {
        var s = state.pointee
        let old = s.level
        near(&s.level, target.level)
        let step = (s.level - old) / Double(length)
        var level = old
        let wanted = isFlat && isStill ? 0.0 : 1.0
        for frame in 0..<length {
            level += step
            let x = sound[frame] * level
            let peak = max(abs(x.x), abs(x.y))
            let need = peak > Self.ceiling ? Self.ceiling / peak : 1
            s.lowest = min(s.lowest, need)
            // It comes back up slowly, and never above what a peak that is still waiting needs.
            s.held = min(s.held + (1 - s.held) * release, min(s.lowest, s.before))
            // The mean of the last values glides down exactly as long as the sound waits.
            s.sum += s.held - pulls[s.place]
            pulls[s.place] = s.held
            let delayed = late[s.place]
            late[s.place] = x
            s.place += 1
            if s.place == delay { (s.place, s.before, s.lowest) = (0, s.lowest, 1) }
            let gain = min(1, s.sum / Double(delay))
            let out = (delayed * gain).clamped(lowerBound: SIMD2(repeating: -1), upperBound: SIMD2(repeating: 1))
            s.wet = wanted > s.wet ? min(wanted, s.wet + fade) : max(wanted, s.wet - fade)
            let wet = max(0, s.wet)
            sound[frame] = wet == 1 ? out : dry[frame] + wet * (out - dry[frame])
            gains[frame] = Float(1 + wet * (gain - 1))
        }
        state.pointee = s
    }

    /// All that was gliding has arrived.
    private var isStill: Bool {
        guard state.pointee.level == target.level, state.pointee.mixer == 0 else { return false }
        for slot in 0..<EqualizerTargets.slots where !filters[slot].isNeutral { return false }
        return true
    }
}
