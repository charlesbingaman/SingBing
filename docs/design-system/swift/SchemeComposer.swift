// SingBing palette engine: cover pixels -> pairing -> Scheme. Pure Swift, no dependencies.
// Run once per cover off the main actor and cache by cover hash.
import SwiftUI
import CoreGraphics

struct OKLCH: Equatable, Sendable {
    var l: Double, c: Double, h: Double         // h in degrees 0..<360

    init(l: Double, c: Double, h: Double) { self.l = l; self.c = c; self.h = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) }

    init(r: Double, g: Double, b: Double) {      // sRGB 0...1
        func lin(_ u: Double) -> Double { u <= 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (lin(r), lin(g), lin(b))
        let l_ = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m_ = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s_ = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
        let a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
        let bb = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        self.init(l: L, c: (a * a + bb * bb).squareRoot(), h: atan2(bb, a) * 180 / .pi)
    }

    var rgb: (r: Double, g: Double, b: Double) {
        let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let (L, M, S) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
        func gam(_ u: Double) -> Double { let v = min(1, max(0, u)); return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return (gam(4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S),
                gam(-1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S),
                gam(-0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S))
    }
    var color: Color { let v = rgb; return Color(.sRGB, red: v.r, green: v.g, blue: v.b, opacity: 1) }
    var luminance: Double {
        func lin(_ u: Double) -> Double { u <= 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4) }
        let v = rgb; return 0.2126 * lin(v.r) + 0.7152 * lin(v.g) + 0.0722 * lin(v.b)
    }
}

struct CoverCluster: Sendable { var color: OKLCH; var weight: Double }   // weight = share of area, 0...1

enum SchemeComposer {
    /// Whole pipeline. `cover` nil gives the Invent pairing from the artist name.
    static func compose(cover: CGImage?, artist: String, bpm: Double? = nil, isMinor: Bool? = nil,
                        override: Pairing? = nil) -> Scheme {
        let clusters = cover.map(clusters(from:)) ?? []
        return compose(clusters: clusters, artist: artist, bpm: bpm, isMinor: isMinor, override: override)
    }

    static func compose(clusters: [CoverCluster], artist: String, bpm: Double?, isMinor: Bool?, override: Pairing?) -> Scheme {
        let pairing = override ?? choosePairing(clusters)
        let chroma = clusters.filter { $0.color.c >= 0.06 }.sorted { $0.weight > $1.weight }
        let byArea = clusters.sorted { $0.weight > $1.weight }
        let seed = Double(stableHash(artist) % 360)
        let h1 = chroma.first?.color.h ?? byArea.first?.color.h ?? seed
        let h2 = chroma.dropFirst().first?.color.h
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }
        var f1: OKLCH, f2: OKLCH, acc: OKLCH
        switch pairing {
        case .echo:
            let spark = chroma.filter { $0.weight < 0.25 }.max { $0.color.c < $1.color.c }?.color.h ?? h1 + 150
            f1 = OKLCH(l: 0.42, c: clamp(chroma.first?.color.c ?? 0.12, 0.10, 0.16), h: h1)
            f2 = OKLCH(l: 0.40, c: 0.10, h: h1 + 40 * (hueDelta(h1, h2 ?? h1 + 40) >= 0 ? 1 : -1))
            acc = OKLCH(l: 0.80, c: 0.17, h: spark)
        case .counterpoint:
            f1 = OKLCH(l: 0.40, c: 0.11, h: h1); f2 = OKLCH(l: 0.34, c: 0.08, h: h1 + 150); acc = OKLCH(l: 0.80, c: 0.17, h: h1 + 180)
        case .ember:
            let ah: Double = (bpm ?? 0) >= 140 ? 35 : ((bpm ?? 0) >= 100 ? 75 : 200)
            f1 = OKLCH(l: 0.42, c: 0.035, h: 265); f2 = OKLCH(l: 0.28, c: 0.08, h: ah - 20); acc = OKLCH(l: 0.80, c: 0.19, h: ah)
        case .lift:
            var ah = h1 + 180
            if let h2, abs(hueDelta(ah, h2)) < 30 { ah += hueDelta(ah, h2) >= 0 ? -20 : 20 }
            f1 = OKLCH(l: 0.42, c: 0.13, h: h1); f2 = OKLCH(l: 0.40, c: 0.11, h: h2 ?? h1 + 50); acc = OKLCH(l: 0.80, c: 0.17, h: ah)
        case .mediate:
            let neon = clusters.filter { $0.color.c > 0.20 }.sorted { $0.weight > $1.weight }
            let n1 = neon.first?.color.h ?? h1, n2 = neon.dropFirst().first?.color.h ?? h1 + 90
            f1 = OKLCH(l: 0.36, c: 0.14, h: n1); f2 = OKLCH(l: 0.30, c: 0.09, h: n2); acc = OKLCH(l: 0.78, c: 0.19, h: n1)
        case .shade:
            let tint = clusters.filter { $0.color.c >= 0.02 }.max { $0.weight < $1.weight }?.color.h ?? 230
            f1 = OKLCH(l: 0.44, c: 0.09, h: tint); f2 = OKLCH(l: 0.36, c: 0.09, h: tint + 35); acc = OKLCH(l: 0.92, c: 0.05, h: tint)
        case .anchor:
            let a = byArea.first?.color.h ?? h1, b = byArea.dropFirst().first?.color.h ?? h1 + 40
            let rest = byArea.dropFirst(2).max { $0.color.c < $1.color.c }?.color.h ?? a + 180
            f1 = OKLCH(l: 0.42, c: 0.13, h: a); f2 = OKLCH(l: 0.40, c: 0.11, h: b); acc = OKLCH(l: 0.80, c: 0.17, h: rest)
        case .invent:
            f1 = OKLCH(l: 0.42, c: 0.11, h: seed); f2 = OKLCH(l: 0.40, c: 0.09, h: seed + 40); acc = OKLCH(l: 0.80, c: 0.17, h: seed + 180)
        }
        // Key: major leans warm (+6), minor cool (-6).
        if let isMinor { let d: Double = isMinor ? -6 : 6; f1 = OKLCH(l: f1.l, c: f1.c, h: f1.h + d); f2 = OKLCH(l: f2.l, c: f2.c, h: f2.h + d) }
        f1.l = min(f1.l, 0.46); f2.l = min(f2.l, 0.46)
        let deep = OKLCH(l: 0.13, c: min(0.04, f1.c), h: f1.h)
        // Guard: accent reaches 7:1 on deep.
        while contrast(acc, deep) < 7, acc.l < 0.97 { acc.l += 0.02 }
        return Scheme(deep: deep.color, field1: f1.color, field2: f2.color, accent: acc.color, pairing: pairing)
    }

    /// First match wins. Empty clusters = no cover = Invent.
    static func choosePairing(_ clusters: [CoverCluster]) -> Pairing {
        guard !clusters.isEmpty else { return .invent }
        let total = clusters.reduce(0) { $0 + $1.weight }
        let lm = clusters.reduce(0) { $0 + $1.color.l * $1.weight } / total
        let cm = clusters.reduce(0) { $0 + $1.color.c * $1.weight } / total
        let cx = clusters.map(\.color.c).max() ?? 0
        let chroma = clusters.filter { $0.color.c >= 0.06 }
        if lm > 0.88 && cm < 0.04 { return .shade }
        if cm < 0.03 { return .ember }
        let neon = clusters.filter { $0.color.c > 0.20 }
        for i in neon.indices { for j in neon.indices where j > i {
            let d = abs(hueDelta(neon[i].color.h, neon[j].color.h)); if d >= 60 && d <= 150 { return .mediate }
        } }
        var distinct: [Double] = []
        for c in chroma where distinct.allSatisfy({ abs(hueDelta($0, c.color.h)) > 40 }) { distinct.append(c.color.h) }
        if distinct.count >= 4 { return .anchor }
        if cx < 0.09 { return .lift }
        let hues = chroma.map(\.color.h)
        var spread = 0.0
        for a in hues { for b in hues { spread = max(spread, abs(hueDelta(a, b))) } }
        if spread < 40 { return .counterpoint }
        return .echo
    }

    /// 64 x 64 downscale, k-means with k = 5 in OKLab, clusters under 4% dropped.
    static func clusters(from image: CGImage) -> [CoverCluster] {
        let n = 64
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var pts: [SIMD3<Double>] = []
        pts.reserveCapacity(n * n)
        for i in 0..<(n * n) {
            let o = OKLCH(r: Double(px[i * 4]) / 255, g: Double(px[i * 4 + 1]) / 255, b: Double(px[i * 4 + 2]) / 255)
            pts.append(SIMD3(o.l, o.c * cos(o.h * .pi / 180), o.c * sin(o.h * .pi / 180)))
        }
        let k = 5
        var centers = (0..<k).map { pts[($0 * pts.count) / k + pts.count / (2 * k)] }
        var assign = [Int](repeating: 0, count: pts.count)
        for _ in 0..<12 {
            for (i, p) in pts.enumerated() {
                var best = 0, bd = Double.infinity
                for (j, c) in centers.enumerated() { let d = p - c; let dd = (d * d).sum(); if dd < bd { bd = dd; best = j } }
                assign[i] = best
            }
            var sum = [SIMD3<Double>](repeating: .zero, count: k), cnt = [Double](repeating: 0, count: k)
            for (i, p) in pts.enumerated() { sum[assign[i]] += p; cnt[assign[i]] += 1 }
            for j in 0..<k where cnt[j] > 0 { centers[j] = sum[j] / cnt[j] }
        }
        var cnt = [Double](repeating: 0, count: k)
        for a in assign { cnt[a] += 1 }
        return (0..<k).compactMap { j in
            let w = cnt[j] / Double(pts.count)
            guard w >= 0.04 else { return nil }
            let c = centers[j]
            return CoverCluster(color: OKLCH(l: c.x, c: (c.y * c.y + c.z * c.z).squareRoot(), h: atan2(c.z, c.y) * 180 / .pi), weight: w)
        }
    }

    /// Signed shortest hue distance from a to b, -180...180.
    static func hueDelta(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }; if d < -180 { d += 360 }
        return d
    }
    static func contrast(_ a: OKLCH, _ b: OKLCH) -> Double {
        let (x, y) = (a.luminance, b.luminance); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    /// Stable across launches (String.hashValue is not).
    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}
