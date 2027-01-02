import Foundation

/// The settings of the equalizer and mixer. A value, so that two of them can be compared, undone and kept.
///
/// Eight bands stand in order of pitch and never cross, like knots in one rubber band. The curve goes through
/// every dot: `EqualizerDesign` works out the filters that make it so. Stereo, mid and side each have a curve.
public struct Equalizer: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A hill or a valley around the dot.
        case bell
        /// Everything below or above the dot goes with it.
        case lowShelf, highShelf
        /// Everything below or above the dot is taken away. Its dot has no gain of its own.
        case lowCut, highCut
        public var isCut: Bool { self == .lowCut || self == .highCut }
    }

    /// Which part of the stereo picture a curve changes: all of it, what both sides share, or what they don't.
    public enum Part: Int, Codable, Sendable, CaseIterable { case stereo, mid, side }

    /// How steep a cut is, in dB per octave.
    public enum Slope: Int, Codable, Sendable, CaseIterable { case gentle = 12, firm = 24, steep = 48 }

    public struct Band: Codable, Sendable, Equatable {
        /// In Hz.
        public fileprivate(set) var frequency: Double
        /// In dB, what the curve has at the dot.
        public fileprivate(set) var gain = 0.0
        /// In octaves, from the dot to where the hill has half its height.
        public var width = 0.75
        public var kind = Kind.bell
        public var slope = Slope.firm
        /// Off leaves the sound of this band as it was.
        public var isOn = true
        /// For a picture of a dot on its way, which may swing past the limits. Never for the sound.
        public func drawn(_ frequency: Double, _ gain: Double) -> Band {
            var band = self
            (band.frequency, band.gain) = (frequency, gain)
            return band
        }
    }

    public static let frequencies = 20.0...20_000, gains = -12.0...12, widths = 0.15...2.5
    public static let bandCount = 8
    /// In octaves. Closer dots would fight each other.
    public static let nearest = log2(1.12)
    static let standard = [40.0, 100, 250, 630, 1600, 4000, 8000, 14000]
    public static let flat = Equalizer()

    /// The curves for stereo, mid and side, in the order of `Part`.
    private var curves: [[Band]]
    /// The curve that is being worked on. The mixer's ranges are those of its bands.
    public var part = Part.stereo
    /// The mixer: a band's range of the spectrum falls silent, or only the ranges with solo are heard.
    public var muted: Set<Int> = []
    public var solo: Set<Int> = []
    /// Of the whole sound, in dB.
    public var level = 0.0 { didSet { level = Self.clean(level, Self.gains, or: oldValue) } }
    public var isOn = true

    public init() { curves = Part.allCases.map { _ in Self.standard.map { Band(frequency: $0) } } }

    /// - Parameter gains: of the stereo curve, from low to high.
    public init(gains: [Double]) {
        self.init()
        for (band, gain) in gains.prefix(Self.bandCount).enumerated() { move(band, to: Self.standard[band], gain: gain) }
    }

    private enum CodingKeys: String, CodingKey { case curves, part, muted, solo, level, isOn }

    /// A damaged file can hold anything.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        let saved = try values.decode([[Band]].self, forKey: .curves)
        for (curve, bands) in saved.prefix(curves.count).enumerated() where bands.count == Self.bandCount {
            let places = bands.map(\.frequency)
            guard places.allSatisfy(Self.frequencies.contains), zip(places, places.dropFirst()).allSatisfy({ log2($1 / $0) > Self.nearest - 1e-6 }) else { continue }
            curves[curve] = bands.map { band in
                var band = band
                band.gain = Self.clean(band.gain, Self.gains, or: 0)
                band.width = Self.clean(band.width, Self.widths, or: 0.75)
                return band
            }
        }
        part = try values.decode(Part.self, forKey: .part)
        muted = try values.decode(Set<Int>.self, forKey: .muted).filter(Self.standard.indices.contains)
        solo = try values.decode(Set<Int>.self, forKey: .solo).filter(Self.standard.indices.contains)
        level = Self.clean(try values.decode(Double.self, forKey: .level), Self.gains, or: 0)
        isOn = try values.decode(Bool.self, forKey: .isOn)
    }

    // MARK: The curve that is being worked on

    public var bands: [Band] { curves[part.rawValue] }
    public func bands(of part: Part) -> [Band] { curves[part.rawValue] }

    /// Pulls a dot. It stops short of its neighbors.
    public mutating func move(_ band: Int, to frequency: Double, gain: Double) {
        guard bands.indices.contains(band) else { return }
        let step = pow(2, Self.nearest)
        let low = band == 0 ? Self.frequencies.lowerBound : bands[band - 1].frequency * step
        let high = band == bands.count - 1 ? Self.frequencies.upperBound : bands[band + 1].frequency / step
        if frequency.isFinite, low <= high { curves[part.rawValue][band].frequency = min(max(frequency, low), high) }
        curves[part.rawValue][band].gain = Self.clean(gain, Self.gains, or: bands[band].gain)
    }

    /// Changes width, kind, slope or whether it is on.
    public mutating func change(_ band: Int, _ change: (inout Band) -> Void) {
        guard bands.indices.contains(band) else { return }
        let old = bands[band]
        change(&curves[part.rawValue][band])
        curves[part.rawValue][band].width = Self.clean(bands[band].width, Self.widths, or: old.width)
    }

    /// The curve that is being worked on becomes that of a preset.
    public mutating func take(_ bands: [Band]) { if bands.count == Self.bandCount { curves[part.rawValue] = bands } }

    // MARK: The mixer

    /// Where the ranges of two neighbors meet, in Hz: halfway between their dots to the ear. One fewer than bands.
    public var edges: [Double] { zip(bands, bands.dropFirst()).map { ($0.frequency * $1.frequency).squareRoot() } }

    /// Whether the band's range is heard. Mute wins over solo.
    public func isHeard(_ band: Int) -> Bool { !muted.contains(band) && (solo.isEmpty || solo.contains(band)) }

    /// Nothing is changed, so the sound goes by untouched.
    public var isNeutral: Bool {
        !isOn || (level == 0 && muted.isEmpty && (solo.isEmpty || solo.count == Self.bandCount)
            && curves.allSatisfy { $0.allSatisfy { !$0.isOn || ($0.gain == 0 && !$0.kind.isCut) } })
    }

    private static func clean(_ value: Double, _ range: ClosedRange<Double>, or other: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : other
    }
}

/// One second-order filter, in the form that stays exact at low pitches and calm while it changes
/// (a state variable filter with trapezoidal integration, after Andrew Simper).
struct Filter: Equatable {
    var g = 0.1, k = 1.0
    /// What goes to the output: of the input, of the middle and of the low part.
    var m0 = 1.0, m1 = 0.0, m2 = 0.0

    var isNeutral: Bool { m0 == 1 && m1 == 0 && m2 == 0 }

    static func pitch(_ frequency: Double, _ rate: Double) -> Double { tan(.pi * min(frequency, rate * 0.45) / rate) }

    static func bell(_ frequency: Double, _ rate: Double, gain: Double, width: Double) -> Filter {
        let a = pow(10, gain / 40), q = 1 / (2 * sinh(log(2) / 2 * width)), k = 1 / (q * a)
        return Filter(g: pitch(frequency, rate), k: k, m0: 1, m1: k * (a * a - 1), m2: 0)
    }
    static func shelf(low: Bool, _ corner: Double, _ rate: Double, gain: Double) -> Filter {
        let a = pow(10, gain / 40), g = pitch(corner, rate), k = 2.0.squareRoot()
        return low ? Filter(g: g / a.squareRoot(), k: k, m0: 1, m1: k * (a - 1), m2: a * a - 1)
            : Filter(g: g * a.squareRoot(), k: k, m0: a * a, m1: k * (1 - a) * a, m2: 1 - a * a)
    }
    static func lowPass(_ frequency: Double, _ rate: Double, k: Double = 2.0.squareRoot()) -> Filter { Filter(g: pitch(frequency, rate), k: k, m0: 0, m1: 0, m2: 1) }
    static func highPass(_ frequency: Double, _ rate: Double, k: Double = 2.0.squareRoot()) -> Filter { Filter(g: pitch(frequency, rate), k: k, m0: 1, m1: -k, m2: -1) }

    /// Its gain at a pitch, in dB. `tangent` is `pitch(frequency, rate)`.
    func decibels(at tangent: Double) -> Double {
        // s = i·w, and the output is m0 + (m1·s + m2) / (s² + k·s + 1).
        let w = tangent / g
        let (re, im) = (1 - w * w, k * w)
        let size = re * re + im * im
        let (top, side) = (m0 * re + m2, m0 * im + m1 * w)
        return 10 * log10(max((top * top + side * side) / size, 1e-20))
    }
}

/// The filters behind one curve, and the shape they really have. What the view draws is what is heard.
public struct EqualizerDesign: Sendable {
    /// A band has up to four filters, for the steepest cut.
    static let sections = 4

    let filters: [[Filter]]
    let rate: Double
    /// How wide each band really is. A dot with close neighbors can't be as wide as was asked, or the curve
    /// would have to swing wildly to still go through all of them.
    public let widths: [Double]

    /// - Parameter rate: of the output, from `EqualizerCore`. The filters differ a little from one to another.
    public init(_ bands: [Equalizer.Band], rate: Double) {
        self.rate = rate
        let room = bands.indices.map { place in
            [place - 1, place + 1].filter(bands.indices.contains).map { abs(log2(bands[$0].frequency / bands[place].frequency)) }.min() ?? 8
        }
        let widths = bands.indices.map { min(bands[$0].width, 0.75 * room[$0]) }
        self.widths = widths
        func made(_ place: Int, _ gain: Double) -> [Filter] {
            let band = bands[place]
            guard band.isOn else { return [] }
            // The dot sits where the shelf is nearly level, not in the middle of its slope.
            let away = pow(2, widths[place])
            switch band.kind {
            case .bell: return [.bell(band.frequency, rate, gain: gain, width: 2 * widths[place])]
            case .lowShelf: return [.shelf(low: true, band.frequency * away, rate, gain: gain)]
            case .highShelf: return [.shelf(low: false, band.frequency / away, rate, gain: gain)]
            case .lowCut, .highCut:
                let order = band.slope.rawValue / 6
                return (0..<order / 2).map { pair in
                    // The poles of a Butterworth filter.
                    let k = 2 * sin(.pi * Double(2 * pair + 1) / Double(2 * order))
                    return band.kind == .lowCut ? .highPass(band.frequency, rate, k: k) : .lowPass(band.frequency, rate, k: k)
                }
            }
        }
        // Neighbors lift each other, so the filters' own gains differ from the dots'. A few steps of
        // Newton's method find them. Near the end of the scale they stop at what is reasonable.
        let free = bands.indices.filter { bands[$0].isOn && !bands[$0].kind.isCut }
        let tangents = bands.map { Filter.pitch($0.frequency, rate) }
        var own = bands.map(\.gain)
        var filters = bands.indices.map { made($0, own[$0]) }
        if free.contains(where: { bands[$0].gain != 0 }) {
            for _ in 0..<6 {
                var miss = free.map { at in
                    bands[at].gain - free.reduce(0) { $0 + Self.decibels(filters[$1], tangents[at]) }
                }
                if miss.allSatisfy({ abs($0) < 0.01 }) { break }
                var matrix = free.map { at in
                    free.map { other -> Double in
                        let probe = abs(own[other]) < 1 ? 1 : own[other]
                        return Self.decibels(abs(own[other]) < 1 ? made(other, probe) : filters[other], tangents[at]) / probe
                    }
                }
                Self.solve(&matrix, &miss)
                for (row, place) in free.enumerated() {
                    own[place] = min(max(own[place] + miss[row], -30), 30)
                    if abs(own[place]) < 1e-6 { own[place] = 0 }
                    filters[place] = made(place, own[place])
                }
            }
        }
        self.filters = filters
    }

    private static func decibels(_ filters: [Filter], _ tangent: Double) -> Double { filters.reduce(0) { $0 + $1.decibels(at: tangent) } }

    /// Gauss with pivots, in place. At most 8 rows.
    private static func solve(_ a: inout [[Double]], _ b: inout [Double]) {
        let count = b.count
        for column in 0..<count {
            let pivot = (column..<count).max { abs(a[$0][column]) < abs(a[$1][column]) }!
            guard abs(a[pivot][column]) > 1e-6 else { continue }
            a.swapAt(column, pivot)
            b.swapAt(column, pivot)
            for row in column + 1..<count {
                let factor = a[row][column] / a[column][column]
                guard factor != 0 else { continue }
                for place in column..<count { a[row][place] -= factor * a[column][place] }
                b[row] -= factor * b[column]
            }
        }
        for row in (0..<count).reversed() {
            guard abs(a[row][row]) > 1e-6 else { b[row] = 0; continue }
            b[row] = (b[row] - (row + 1..<count).reduce(0) { $0 + a[row][$1] * b[$1] }) / a[row][row]
        }
    }

    /// The curve in dB at these pitches, without the overall level.
    public func curve(at frequencies: [Double]) -> [Double] {
        let used = filters.flatMap { $0 }
        return frequencies.map { Self.decibels(used, Filter.pitch($0, rate)) }
    }

    /// What one band adds on its own, for the shape under its dot.
    public func curve(of band: Int, at frequencies: [Double]) -> [Double] {
        guard filters.indices.contains(band) else { return frequencies.map { _ in 0 } }
        return frequencies.map { Self.decibels(filters[band], Filter.pitch($0, rate)) }
    }

    /// Equal steps in pitch over the whole scale, for a view that draws the curve.
    public static func scale(_ count: Int) -> [Double] {
        guard count > 1 else { return [1000] }
        return (0..<count).map { 20 * pow(1000, Double($0) / Double(count - 1)) }
    }
}
