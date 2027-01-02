import Accelerate
import Foundation

/// Measures what really came out of the equalizer: every band's wave and level, the spectrum before and after,
/// loudness, true peak, stereo and phase. It reads what the audio thread put on the tape, up to the moment that
/// is heard, and works only while a view asks. For one caller at a time, where the picture is made.
public final class EqualizerScope {
    /// Peaks in dB below full scale. Nothing is quieter than this.
    public static let silence: Float = -120
    public static let bandCount = Equalizer.bandCount

    /// A level that jumps up at once, falls slowly, and remembers its peak for a second.
    public struct Meter: Sendable {
        public fileprivate(set) var level = silence
        public fileprivate(set) var peak = silence
        private var age = 0.0
        fileprivate mutating func show(_ value: Float, _ elapsed: Double) {
            level = max(value, max(silence, level - Float(24 * elapsed)))
            age += elapsed
            if level >= peak { (peak, age) = (level, 0) } else if age > 1 { peak = max(level, peak - Float(12 * elapsed)) }
        }
        fileprivate var isStill: Bool { level <= silence && peak <= silence }
    }

    /// From low to high, after the equalizer.
    public private(set) var bands = [Meter](repeating: Meter(), count: bandCount)
    public private(set) var left = Meter(), right = Meter()
    /// The spectrum in `columns` equal steps of pitch from 20 Hz to 20 kHz.
    public private(set) var after: [Meter] = []
    public private(set) var before: [Meter] = []
    /// In LUFS after ITU-R BS.1770. Nil until there is enough sound for a number.
    public private(set) var momentary: Double?, shortTerm: Double?, integrated: Double?
    /// In dBTP, the highest since `restart`.
    public private(set) var truePeak: Double?
    /// -1 to 1. Nil in silence.
    public private(set) var correlation: Double?
    /// How far the protection against clipping turned the sound down just now, in dB, 0 or less.
    public private(set) var reduction = 0.0
    /// The newest samples as left and right, for the stereo field.
    public private(set) var field: [SIMD2<Float>] = []

    public var columns = 200 { didSet { if columns != oldValue { layOut() } } }

    private let core: EqualizerCore
    private var rate = 0.0
    private var place = 0, time = 0.0
    private var afterPower: [Float] = [], beforePower: [Float] = []
    private var sinceLong = 0.0, sinceBefore = 0.0
    /// For how long nothing new was heard.
    private var quiet = 0.0
    private var isOn = false
    private var edges: [Double] = [], ready: [SIMD3<Double>] = []
    private var crossovers = [Crossover](repeating: Crossover(), count: bandCount - 1)

    /// The last waves, one row for each band and one for the whole sound.
    private static let waveRoom = 1 << 14
    private var waves = [Float](repeating: 0, count: (bandCount + 1) * waveRoom)
    private var wavePlace = 0
    /// What the spectrum looks at: the sound before and after, in the same kind of ring.
    private var inputs = [SIMD2<Float>](repeating: .zero, count: waveRoom), outputs = [SIMD2<Float>](repeating: .zero, count: waveRoom)

    private var loudness = Loudness(rate: 48000)
    private var peaks = TruePeak(rate: 48000)
    private var products = SIMD3<Double>.zero
    /// Long enough for low pitches, and short enough for drums.
    private var long = Transform(8192), short = Transform(2048)
    private var ranges: [(from: Double, to: Double)] = []
    private static let change = 700.0

    public init(_ core: EqualizerCore) { self.core = core; layOut() }
    deinit { if isOn { core.watch(false) } }

    /// On while the view can be seen. Off, nothing is kept or measured.
    public func watch(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        core.watch(on)
        time = 0
        if on { start(core.rate) }
    }

    /// For a new song: integrated loudness and true peak begin again.
    public func restart() {
        loudness.restart()
        peaks.highest = 0
        (momentary, shortTerm, integrated, truePeak) = (nil, nil, nil, nil)
    }

    /// Measures everything that was heard since the last call.
    /// - Parameter now: when the picture will be seen, which counts like `CACurrentMediaTime()`.
    /// - Returns: false once nothing moves any more, so that drawing can stop.
    @discardableResult public func update(_ equalizer: Equalizer, at now: Double) -> Bool {
        guard isOn else { return false }
        let elapsed = time == 0 ? 0 : min(max(0, now - time), 0.5)
        time = now
        if core.rate != rate { start(core.rate) }
        if equalizer.edges != edges {
            edges = equalizer.edges
            ready = edges.map { Crossover.ready(Filter.pitch($0, rate)) }
        }
        let end = core.heard(at: now)
        // After a long break only the newest sound counts.
        let start = max(place, end - Int(min(rate / 2, Double(EqualizerTape.room / 2))))
        // `place` may be ahead by a little when the clock was put right.
        guard start < end else {
            if now.isFinite { fall(elapsed) }
            return !(left.isStill && right.isStill && bands.allSatisfy(\.isStill) && after.allSatisfy(\.isStill))
        }
        (place, quiet) = (end, 0)
        measure(start..<end, equalizer, elapsed)
        return true
    }

    /// The last samples of a band, or of the whole sound for `bandCount`, oldest first. It begins where the wave
    /// rises through zero, as on an oscilloscope, so that the picture stands still.
    public func wave(_ row: Int, seconds: Double = 0.02) -> [Float] {
        let count = min(Int(seconds * rate), Self.waveRoom / 4)
        guard count > 1, (0...Self.bandCount).contains(row) else { return [] }
        func at(_ back: Int) -> Float { waves[row * Self.waveRoom + ((wavePlace - back) & (Self.waveRoom - 1))] }
        var back = count
        // As far back as one wave of 25 Hz.
        let most = min(Self.waveRoom - 2, count + Int(rate / 25))
        while back < most, !(at(back + 1) < 0 && at(back) >= 0) { back += 1 }
        if back == most { back = count }
        return (0..<count).map { at(back - $0) }
    }

    // MARK: How it does it

    private func start(_ rate: Double) {
        self.rate = rate
        edges = []
        crossovers = crossovers.map { _ in Crossover() }
        loudness = Loudness(rate: rate)
        peaks = TruePeak(rate: rate)
        long = Transform(rate > 50_000 ? 16384 : 8192)
        short = Transform(rate > 50_000 ? 4096 : 2048)
        place = core.tape.end
    }

    private func layOut() {
        (before, after) = ([Meter](repeating: Meter(), count: columns), [Meter](repeating: Meter(), count: columns))
        (afterPower, beforePower) = ([Float](repeating: Self.silence, count: columns), [Float](repeating: Self.silence, count: columns))
        ranges = (0..<columns).map { (20 * pow(1000, Double($0) / Double(columns)), 20 * pow(1000, Double($0 + 1) / Double(columns))) }
    }

    private func fall(_ elapsed: Double) {
        for band in bands.indices { bands[band].show(Self.silence, elapsed) }
        for column in after.indices {
            after[column].show(Self.silence, elapsed)
            before[column].show(Self.silence, elapsed)
        }
        left.show(Self.silence, elapsed)
        right.show(Self.silence, elapsed)
        // One picture without new sound is no silence.
        quiet += elapsed
        guard quiet > 0.2 else { return }
        (momentary, shortTerm, correlation, reduction) = (nil, nil, nil, 0)
        field = []
    }

    private func measure(_ range: Range<Int>, _ equalizer: Equalizer, _ elapsed: Double) {
        let part = equalizer.part
        // What mute and solo take away is gone from the picture as fast as from the sound.
        func pace(_ band: Int) -> Double { !equalizer.isOn || equalizer.isHeard(band) ? elapsed : elapsed * 10 }
        var loudest = [Float](repeating: 0, count: Self.bandCount)
        var sides = SIMD2<Float>.zero, lowest: Float = 1
        // The mean over about 0.3 s.
        let keep = exp(-1 / (0.3 * rate))
        let room = Self.waveRoom, all = Self.bandCount * room
        waves.withUnsafeMutableBufferPointer { waves in
            core.tape.read(range) { input, output, gain in
                lowest = min(lowest, gain)
                let size = SIMD2(abs(output.x), abs(output.y))
                sides = SIMD2(max(sides.x, size.x), max(sides.y, size.y))
                let sound = SIMD2<Double>(output)
                loudness.add(sound)
                peaks.add(output)
                products = products * keep + SIMD3(sound.x * sound.y, sound.x * sound.x, sound.y * sound.y)
                // Waves, bands and spectrum show the part of the picture that is being worked on.
                let (shown, source) = (Self.take(part, output), Self.take(part, input))
                inputs[wavePlace] = source
                outputs[wavePlace] = shown
                waves[all + wavePlace] = (shown.x + shown.y) / 2
                var rest = SIMD2<Double>(shown)
                for band in 0..<Self.bandCount {
                    var mine = rest
                    if band < Self.bandCount - 1 { (mine, rest) = crossovers[band].split(rest, ready[band]) }
                    let own = SIMD2<Float>(mine)
                    loudest[band] = max(loudest[band], max(abs(own.x), abs(own.y)))
                    waves[band * room + wavePlace] = (own.x + own.y) / 2
                }
                wavePlace = (wavePlace + 1) & (room - 1)
            }
        }
        for band in bands.indices { bands[band].show(Self.decibels(loudest[band]), pace(band)) }
        left.show(Self.decibels(sides.x), elapsed)
        right.show(Self.decibels(sides.y), elapsed)
        reduction = 20 * log10(Double(max(lowest, 1e-6)))
        (momentary, shortTerm, integrated) = (loudness.momentary, loudness.shortTerm, loudness.integrated)
        if peaks.highest > 0 { truePeak = 20 * log10(Double(peaks.highest)) }
        let power = (products.y * products.z).squareRoot()
        correlation = power > 1e-9 ? min(1, max(-1, products.x / power)) : nil
        let dots = 512
        field = (0..<dots).map { outputs[(wavePlace - dots + $0) & (room - 1)] }
        // A window of 170 ms hardly changes within 8 ms: at 120 pictures a second the long one is worked out for
        // every other picture, and so is the sound before the equalizer, in turns. What is heard is always new.
        sinceLong += elapsed
        sinceBefore += elapsed
        let isDue = sinceLong > 0.0125 || elapsed == 0
        if isDue { sinceLong = 0 }
        spectrum(outputs, &afterPower, withLong: isDue)
        if elapsed == 0 || sinceBefore > 0.0125 && (!isDue || elapsed > 0.0125) { sinceBefore = 0; spectrum(inputs, &beforePower, withLong: true) }
        var band = 0
        for column in ranges.indices {
            while band < edges.count, band < Self.bandCount - 1, ranges[column].from >= edges[band] { band += 1 }
            after[column].show(afterPower[column], pace(band))
            before[column].show(beforePower[column], elapsed)
        }
    }

    private static func take(_ part: Equalizer.Part, _ x: SIMD2<Float>) -> SIMD2<Float> {
        switch part {
        case .stereo: x
        case .mid: SIMD2(repeating: (x.x + x.y) / 2)
        case .side: SIMD2(repeating: (x.x - x.y) / 2)
        }
    }

    private func spectrum(_ ring: [SIMD2<Float>], _ levels: inout [Float], withLong: Bool) {
        if withLong { long.run(ring, wavePlace) }
        short.run(ring, wavePlace)
        for (column, range) in ranges.enumerated() {
            guard withLong || range.from >= Self.change else { continue }
            let power = range.from < Self.change ? long.power(range.from / rate, range.to / rate) : short.power(range.from / rate, range.to / rate)
            levels[column] = max(Self.silence, Float(10 * log10(max(power, 1e-12))))
        }
    }

    private static func decibels(_ size: Float) -> Float { max(silence, 20 * log10(max(size, 1e-6))) }
}

/// The power of each pitch in the newest samples, both channels at once.
private struct Transform {
    private let size: Int
    private let window: [Float]
    private let transform: vDSP.DiscreteFourierTransform<Float>
    private var real: [Float], imaginary: [Float], outReal: [Float], outImaginary: [Float]
    /// Sums up to each line, so that any range is one subtraction.
    private var sums: [Double]

    init(_ size: Int) {
        self.size = size
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        transform = try! vDSP.DiscreteFourierTransform(count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        (real, imaginary, outReal, outImaginary) = ([Float](repeating: 0, count: size), [Float](repeating: 0, count: size), [Float](repeating: 0, count: size), [Float](repeating: 0, count: size))
        sums = [Double](repeating: 0, count: size / 2 + 1)
    }

    /// - Parameter end: one after the newest sample in the ring.
    mutating func run(_ ring: [SIMD2<Float>], _ end: Int) {
        let mask = ring.count - 1
        for place in 0..<size {
            let sample = ring[(end - size + place) & mask] * window[place]
            (real[place], imaginary[place]) = (sample.x, sample.y)
        }
        transform.transform(inputReal: real, inputImaginary: imaginary, outputReal: &outReal, outputImaginary: &outImaginary)
        // Left is the real part and right the imaginary one: both powers together are those of a line and its mirror.
        // A full tone in both channels gives 1: its line is size/4 high, spread over 1.5 lines by the window.
        let scale = 1 / (Double(size) * Double(size) / 16 * 1.5 * 4)
        var sum = 0.0
        for line in 0..<size / 2 {
            let mirror = (size - line) % size
            let power = outReal[line] * outReal[line] + outImaginary[line] * outImaginary[line] + outReal[mirror] * outReal[mirror] + outImaginary[mirror] * outImaginary[mirror]
            sums[line] = sum
            sum += Double(power) * scale
        }
        sums[size / 2] = sum
    }

    /// Pitches as parts of the sample rate. A range is at least as wide as the window blurs a tone.
    func power(_ from: Double, _ to: Double) -> Double {
        var (low, high) = (from * Double(size) + 0.5, to * Double(size) + 0.5)
        if high - low < 3 { (low, high) = ((low + high) / 2 - 1.5, (low + high) / 2 + 1.5) }
        return max(0, sum(high) - sum(low))
    }
    private func sum(_ line: Double) -> Double {
        let place = min(max(0, line), Double(size / 2) - 0.001), whole = Int(place)
        return sums[whole] + (sums[whole + 1] - sums[whole]) * (place - Double(whole))
    }
}

/// Loudness after ITU-R BS.1770-4 and EBU R 128.
struct Loudness {
    private struct Section {
        let b0, b1, b2, a1, a2: Double
        var one = SIMD2<Double>.zero, two = SIMD2<Double>.zero
        @inline(__always) mutating func step(_ x: SIMD2<Double>) -> SIMD2<Double> {
            let y = b0 * x + one
            one = b1 * x - a1 * y + two
            two = b2 * x - a2 * y
            return y
        }
    }
    private var head: Section, low: Section
    /// Steps of 0.1 s, each with the mean power of both channels together.
    private let stepLength: Int
    private var count = 0, power = 0.0
    private var steps: [Double] = []
    private var blocks: [Double] = []
    private(set) var momentary: Double?, shortTerm: Double?, integrated: Double?

    init(rate: Double) {
        stepLength = Int(rate / 10)
        // The standard gives its filters for 48 kHz. These are the same ones for any rate.
        var k = tan(.pi * 1681.974450955533 / rate)
        var q = 0.7071752369554196
        let vh = pow(10, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        head = Section(b0: (vh + vb * k / q + k * k) / a0, b1: 2 * (k * k - vh) / a0, b2: (vh - vb * k / q + k * k) / a0,
                       a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        k = tan(.pi * 38.13547087602444 / rate)
        q = 0.5003270373238773
        a0 = 1 + k / q + k * k
        low = Section(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    mutating func restart() {
        (count, power, steps, blocks) = (0, 0, [], [])
        (momentary, shortTerm, integrated) = (nil, nil, nil)
    }

    @inline(__always) mutating func add(_ sound: SIMD2<Double>) {
        let heard = low.step(head.step(sound))
        power += heard.x * heard.x + heard.y * heard.y
        count += 1
        if count == stepLength { finishStep() }
    }

    private mutating func finishStep() {
        steps.append(power / Double(count))
        if steps.count > 30 { steps.removeFirst() }
        (count, power) = (0, 0)
        guard steps.count >= 4 else { return }
        let block = steps.suffix(4).reduce(0, +) / 4
        momentary = Self.units(block)
        if steps.count == 30 { shortTerm = Self.units(steps.reduce(0, +) / 30) }
        // Silence doesn't count, and neither does what is far quieter than the rest.
        guard let own = momentary, own > -70 else { return }
        blocks.append(block)
        let limit = blocks.reduce(0, +) / Double(blocks.count) / 10
        let loud = blocks.filter { $0 > limit }
        integrated = Self.units(loud.reduce(0, +) / Double(loud.count))
    }
    private static func units(_ power: Double) -> Double? { power > 1e-12 ? -0.691 + 10 * log10(power) : nil }
}

/// The highest point of the wave between the samples, found with four times as many of them.
struct TruePeak {
    private static let taps = 16
    private let phases: [[Float]]
    private var ring = [SIMD2<Float>](repeating: .zero, count: taps * 2)
    private var place = 0
    var highest: Float = 0

    init(rate: Double) {
        let factor = rate < 80_000 ? 4 : 2
        phases = (1..<factor).map { phase in
            let taps = (0..<Self.taps).map { tap -> Double in
                let x = Double(tap) - Double(Self.taps / 2 - 1) - Double(phase) / Double(factor)
                let window = pow(cos(.pi * x / Double(Self.taps + 1)), 2)
                return sin(.pi * x) / (.pi * x) * window
            }
            let sum = taps.reduce(0, +)
            return taps.map { Float($0 / sum) }
        }
    }

    @inline(__always) mutating func add(_ sample: SIMD2<Float>) {
        // Kept twice, so that the last ones always lie in one row.
        (ring[place], ring[place + Self.taps]) = (sample, sample)
        place = (place + 1) % Self.taps
        highest = max(highest, max(abs(sample.x), abs(sample.y)))
        // Between quiet samples there can't be a new peak.
        guard max(abs(sample.x), abs(sample.y)) * 4 > highest else { return }
        for phase in phases {
            var sum = SIMD2<Float>.zero
            for tap in 0..<Self.taps { sum += ring[place + tap] * phase[Self.taps - 1 - tap] }
            highest = max(highest, max(abs(sum.x), abs(sum.y)))
        }
    }
}
