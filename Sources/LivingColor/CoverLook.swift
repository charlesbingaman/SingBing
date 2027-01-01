import CoreGraphics

/// What kind of cover it is, from a small copy of it.
struct CoverLook {
    struct Hue { var hue, weight, area: Double }
    /// Strongest first, at least 35 degrees apart. Empty for a cover without color.
    private(set) var hues: [Hue] = []
    /// The faint color of a nearly white or gray cover.
    private(set) var tint: Double?
    /// The hue of its most vivid color.
    private(set) var loudest: Double?
    /// The mean lightness, the mean strength of its colored parts, and their share of the area.
    private(set) var light = 0.0, strength = 0.0, colored = 0.0

    init?(_ image: CGImage) {
        let side = 48
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { memory -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: memory.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        let pixels = stride(from: 0, to: bytes.count, by: 4).map { place in
            Oklab(srgb: SIMD3(Double(bytes[place]), Double(bytes[place + 1]), Double(bytes[place + 2])) / 255)
        }
        let count = Double(pixels.count)
        light = pixels.reduce(0) { $0 + $1.l } / count
        let mean = Oklab(l: light, a: pixels.reduce(0) { $0 + $1.a } / count, b: pixels.reduce(0) { $0 + $1.b } / count)
        if mean.chroma > 0.004 { tint = mean.hue }

        // 36 slices of the wheel. Dark pixels hardly show their hue.
        var weight = [Double](repeating: 0, count: 36), area = weight, peak = 0.0
        for pixel in pixels where pixel.chroma > 0.035 && pixel.l > 0.12 {
            let slice = Int(pixel.hue / 10) % 36
            weight[slice] += pixel.chroma
            area[slice] += 1 / count
            strength += pixel.chroma
            colored += 1 / count
        }
        if colored > 0 { strength /= colored * count }
        // Smoothed in a ring, then the highest places that are far enough apart.
        func around(_ values: [Double], _ slice: Int, _ reach: Int) -> Double { (-reach...reach).reduce(0) { $0 + values[(slice + $1 + 36) % 36] } }
        let total = weight.reduce(0, +)
        var places = (0..<36).map { ($0, around(weight, $0, 1)) }.sorted { ($0.1, -$0.0) > ($1.1, -$1.0) }
        while let (slice, height) = places.first, height > total * 0.07, height > 0 {
            hues.append(Hue(hue: Double(slice) * 10 + 5, weight: around(weight, slice, 2) / total, area: around(area, slice, 2)))
            places.removeAll { Composer.distance(Double($0.0) * 10, Double(slice) * 10) < 40 }
        }
        for hue in hues {
            let vivid = pixels.filter { Composer.distance($0.hue, hue.hue) < 20 }.map(\.chroma).max() ?? 0
            if vivid > peak { (peak, loudest) = (vivid, hue.hue) }
        }
    }

    var bestPairing: Pairing {
        if light > 0.86 && (colored < 0.15 || strength < 0.05) { return .shade }
        if colored < 0.05 || hues.isEmpty { return .ember }
        let spread = hues.map { Composer.distance($0.hue, hues[0].hue) }.max() ?? 0
        if strength > 0.19 && spread > 75 { return .mediate }
        if hues.count >= 4 { return .anchor }
        if light < 0.6 && strength < 0.085 { return .lift }
        return hues.count == 1 || spread < 50 ? .counterpoint : .echo
    }
}
