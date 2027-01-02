import Foundation

/// Colors as they are seen: lightness, strength and hue can be changed apart from each other.
struct Oklab: Equatable {
    var l, a, b: Double

    init(l: Double, a: Double, b: Double) { (self.l, self.a, self.b) = (l, a, b) }
    /// Hue in degrees.
    init(l: Double, chroma: Double, hue: Double) {
        self.init(l: l, a: chroma * cos(hue * .pi / 180), b: chroma * sin(hue * .pi / 180))
    }
    init(srgb: SIMD3<Double>) {
        let rgb = SIMD3(Self.linear(srgb.x), Self.linear(srgb.y), Self.linear(srgb.z))
        let l = cbrt(0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z)
        let m = cbrt(0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z)
        let s = cbrt(0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z)
        self.init(l: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                  a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                  b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    var chroma: Double { (a * a + b * b).squareRoot() }
    /// 0 up to 360.
    var hue: Double { let degrees = atan2(b, a) * 180 / .pi; return degrees < 0 ? degrees + 360 : degrees }

    /// Linear light, perhaps outside 0 to 1.
    var linearRGB: SIMD3<Double> {
        let l1 = l + 0.3963377774 * a + 0.2158037573 * b, m1 = l - 0.1055613458 * a - 0.0638541728 * b, s1 = l - 0.0894841775 * a - 1.2914855480 * b
        let (l3, m3, s3) = (l1 * l1 * l1, m1 * m1 * m1, s1 * s1 * s1)
        return [4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
                -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
                -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3]
    }

    /// Whether the screen has it exactly as it is.
    var isOnScreen: Bool { let rgb = linearRGB; return rgb.min() >= -0.0005 && rgb.max() <= 1.0005 }

    /// The nearest color the screen has: the same lightness and hue, with less strength if need be.
    var srgb: SIMD3<Float> {
        var (low, high) = (0.0, 1.0)
        if !isOnScreen {
            for _ in 0..<16 {
                let middle = (low + high) / 2
                if Oklab(l: l, a: a * middle, b: b * middle).isOnScreen { low = middle } else { high = middle }
            }
        } else { low = 1 }
        let rgb = Oklab(l: l, a: a * low, b: b * low).linearRGB
        return SIMD3<Float>(Float(Self.encoded(rgb.x)), Float(Self.encoded(rgb.y)), Float(Self.encoded(rgb.z)))
    }

    static func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    static func encoded(_ value: Double) -> Double {
        let value = min(1, max(0, value))
        return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }
}

extension SIMD3<Float> {
    var linear: SIMD3<Float> { [Float(Oklab.linear(Double(x))), Float(Oklab.linear(Double(y))), Float(Oklab.linear(Double(z)))] }
    /// How bright it looks beside others, as the contrast rules count it.
    var luminance: Float { let rgb = linear; return 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z }
    func contrast(with other: SIMD3<Float>) -> Float {
        let (one, two) = (luminance + 0.05, other.luminance + 0.05)
        return Swift.max(one, two) / Swift.min(one, two)
    }
}
