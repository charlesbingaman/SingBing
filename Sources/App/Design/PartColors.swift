import LivingColor
import SongParts
import SwiftUI

/// Four colors for the parts of a song, from the colors of its album: the accent for the voice, then three more of equal
/// lightness that are easy to tell apart.
struct PartColors: Equatable {
    /// Voice, drums, bass, the rest. sRGB as it is written in a file.
    let all: [SIMD3<Float>]
    static let resting = PartColors(.resting)
    /// How far apart two of them are at least, in degrees of hue.
    static let apart = 50.0

    init(_ scheme: Scheme) {
        let accent = Hue(scheme.accent), light = min(max(accent.light, 0.74), 0.86)
        // A gray accent keeps its calm for the voice. The others need some color to be told apart.
        let isGray = accent.strength < 0.04, strength = min(max(accent.strength, 0.13), 0.2)
        var hues = [isGray ? 30 : accent.hue]
        // The album's own colors first, and what is missing lies as far from the others as it can.
        for own in [scheme.field1, scheme.field2].map(Hue.init) where own.strength > 0.05 && hues.count < 4 && hues.allSatisfy({ Hue.gap($0, own.hue) >= Self.apart }) { hues.append(own.hue) }
        while hues.count < 4 {
            hues.append((0..<72).map { Double($0) * 5 }.max { a, b in hues.map { Hue.gap($0, a) }.min()! < hues.map { Hue.gap($0, b) }.min()! }!)
        }
        all = hues.enumerated().map { place, hue in Hue(light: light, strength: place == 0 && isGray ? accent.strength : strength, hue: hue).color }
    }
    subscript(_ body: Int) -> Color { Color(.sRGB, red: Double(all[body].x), green: Double(all[body].y), blue: Double(all[body].z)) }
    var voice: Color { self[0] }

    /// Lightness, strength and hue as the eye sees them (OKLCH).
    struct Hue {
        var light: Double, strength: Double, hue: Double
        init(light: Double, strength: Double, hue: Double) { (self.light, self.strength, self.hue) = (light, strength, hue) }
        init(_ color: SIMD3<Float>) {
            func linear(_ v: Float) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let (r, g, b) = (linear(color.x), linear(color.y), linear(color.z))
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b), m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b), s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            light = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
            let x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
            strength = (x * x + y * y).squareRoot()
            hue = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        }
        static func gap(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: 360); return min(d, 360 - d) }
        /// As strong as the screen can show it at this lightness.
        var color: SIMD3<Float> {
            var strength = strength
            while true {
                let v = linear(strength)
                if strength < 0.005 || (v.min() >= -0.001 && v.max() <= 1.001) {
                    func written(_ v: Double) -> Float { let v = min(max(v, 0), 1); return Float(v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) }
                    return [written(v.x), written(v.y), written(v.z)]
                }
                strength -= 0.004
            }
        }
        private func linear(_ strength: Double) -> SIMD3<Double> {
            let x = strength * cos(hue * .pi / 180), y = strength * sin(hue * .pi / 180)
            let l = pow(light + 0.3963377774 * x + 0.2158037573 * y, 3), m = pow(light - 0.1055613458 * x - 0.0638541728 * y, 3), s = pow(light - 0.0894841775 * x - 1.2914855480 * y, 3)
            return [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s]
        }
    }
}
