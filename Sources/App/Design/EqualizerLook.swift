import LivingColor
import SwiftUI

/// Sizes of the equalizer and mixer, from docs/design-system/EQ-MIXER.md.
enum EQSize {
    /// The light of what can't be used during an Apple Music song. The cards behind it keep their black.
    static let locked = 0.38
    static let gap = 10.0, output = 212.0, outputRow = 168.0, wide = 1280.0, least = 1016.0, plotLeast = 300.0, tall = 900.0
    static let left = 46.0, right = 14.0, top = 14.0, bottom = 30.0
    static let bar = 3.0, pitch = 5.0, cap = 1.5
    static let dot = 9.0, dotHovered = 11.0, dotHeld = 13.0, dotRing = 3.0, reach = 22.0
    static let widthBar = CGSize(width: 5, height: 24)
    /// Seconds from one style to the other.
    static let swap = 0.16
    static let channel = DS.Radius.panel, field = CGSize(width: 76, height: 40)
    static let wave = 54.0, fader = CGSize(width: 44, height: 132), thumb = CGSize(width: 36, height: 20), meter = 10.0
    static let key = CGSize(width: 44, height: 36), keyRadius = DS.Radius.row
    static let frequencyLine = 18.0, gainLine = 16.0
    static let diamond = 120.0, badge = 20.0
    /// The plot's scale, more than the 12 dB that a dot can go.
    static let shown = 15.0, floor = -64.0, spectrumShare = 0.92
}

/// What differs between the colorful style and the one in black and white. Everything that draws takes it from
/// here, so there is one view with two sets of values, and a place between them while one fades into the other.
struct EqualizerLook: Equatable {
    /// From low to high.
    var marks: [SIMD3<Float>]
    /// The bars of the spectrum: how bright all are, and those outside the band in hand.
    var bars: Float, otherBars: Float
    var before: Float, caps: Float
    var dotGrowth: Double
    /// The numbers in the dots, on the channels and along the plot, and the lines between the bands.
    var numbers: Float
    var otherWave: Float, otherWaveWidth: Double
    var near: SIMD3<Float>, clip: SIMD3<Float>, out: SIMD3<Float>
    var isMono: Bool

    static let white = SIMD3<Float>(1, 1, 1)
    static let color = EqualizerLook(
        marks: [0xFF5A4D, 0xFF9440, 0xFFC847, 0x9BD85A, 0x3FD0A4, 0x3DB8FF, 0x7D8BFF, 0xC77DFF].map(rgb),
        bars: 0.9, otherBars: 0.9, before: 0.3, caps: 0.7, dotGrowth: 0, numbers: 0, otherWave: 1, otherWaveWidth: 1.6,
        near: rgb(0xFFB020), clip: rgb(0xFF6B6B), out: rgb(0xE9E9E6), isMono: false)
    static let mono = EqualizerLook(
        marks: Array(repeating: white, count: 8),
        bars: 0.85, otherBars: 0.45, before: 0.45, caps: 1, dotGrowth: 2, numbers: 1, otherWave: 0.7, otherWaveWidth: 1.2,
        near: white, clip: white, out: white, isMono: true)

    /// - Parameter place: 0 is the colorful style, 1 the other.
    static func between(_ place: Double) -> EqualizerLook {
        if place <= 0 { return color }
        if place >= 1 { return mono }
        let t = Float(place), (a, b) = (color, mono)
        func mix(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * place }
        func mix(_ x: SIMD3<Float>, _ y: SIMD3<Float>) -> SIMD3<Float> { x + (y - x) * t }
        return EqualizerLook(
            marks: zip(a.marks, b.marks).map { mix($0, $1) }, bars: mix(a.bars, b.bars), otherBars: mix(a.otherBars, b.otherBars),
            before: mix(a.before, b.before), caps: mix(a.caps, b.caps), dotGrowth: mix(a.dotGrowth, b.dotGrowth), numbers: mix(a.numbers, b.numbers),
            otherWave: mix(a.otherWave, b.otherWave), otherWaveWidth: mix(a.otherWaveWidth, b.otherWaveWidth),
            near: mix(a.near, b.near), clip: mix(a.clip, b.clip), out: mix(a.out, b.out), isMono: place > 0.5)
    }

    func mark(_ band: Int) -> Color { let c = marks[band]; return Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }

    private static func rgb(_ hex: Int) -> SIMD3<Float> { SIMD3(Float(hex >> 16), Float(hex >> 8 & 255), Float(hex & 255)) / 255 }
}

extension Scheme {
    /// For the switches and words of the black and white style.
    var withoutColor: Scheme { var copy = self; (copy.accent, copy.onAccent) = ([1, 1, 1], [0, 0, 0]); return copy }
}

/// What lies behind the cards: the app's living colors, or nothing with a hue.
struct EqualizerGround: View {
    let isMono: Bool
    var body: some View { Color(.sRGB, red: 11 / 255, green: 12 / 255, blue: 15 / 255).opacity(isMono ? 1 : 0).animation(DS.Motion.swap, value: isMono).allowsHitTesting(false) }
}

/// Switches between the two styles. It shows the one that is on, and has no words.
struct StyleToggle: View {
    let isMono: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(AngularGradient(colors: Self.wheel, center: .center, startAngle: .degrees(-90), endAngle: .degrees(270))).opacity(isMono ? 0 : 1)
                Circle().fill(LinearGradient(stops: [.init(color: .white, location: 0.5), .init(color: .black, location: 0.5)], startPoint: .leading, endPoint: .trailing))
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).opacity(isMono ? 1 : 0)
            }
            .frame(width: 22, height: 22).frame(width: DS.Size.touch, height: DS.Size.touch)
            .animation(DS.Motion.swap, value: isMono)
        }
        .buttonStyle(PressStyle(shape: AnyShape(Circle())))
        .tip(name).accessibilityLabel(name)
    }
    private var name: String { isMono ? "Black and white style" : "Color style" }
    private static let wheel = (0...8).map { EqualizerLook.color.mark($0 % 8) }
}
