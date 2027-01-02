import CoreGraphics
import Foundation
import Shared

/// Makes a scheme that complements a cover. The same input always gives the same scheme.
public enum Composer {
    /// - Parameters:
    ///   - tempo: measured or tagged. It helps to choose the accent when the cover has no color. To keep an album's
    ///     scheme the same, give the same value, or nil, for all of its songs.
    ///   - name: the album and artist, so that two gray covers don't look alike.
    ///   - pairing: nil chooses by the kind of cover.
    public static func scheme(cover: CGImage?, genre: String, tempo: Double?, name: String, pairing: Pairing?) -> Scheme {
        let seed = Seed(genre: genre, tempo: tempo, name: name)
        let look = cover.flatMap(CoverLook.init)
        let pairing = pairing ?? look?.bestPairing ?? .invent
        return compose(pairing, look: look, seed: seed)
    }

    private static func compose(_ pairing: Pairing, look: CoverLook?, seed: Seed) -> Scheme {
        // The cover's hues, strongest first. A cover without color borrows one from the song.
        let hues = look?.hues ?? []
        let main = hues.first?.hue ?? look?.tint ?? seed.hue
        let second = hues.dropFirst().first?.hue
        let far = hues.dropFirst().first { distance($0.hue, main) > 70 }?.hue

        switch pairing {
        case .echo:
            let side = second.map { turn(from: main, to: $0) < 0 ? -1.0 : 1 } ?? -1
            return make(pairing, f1: (main, 0.13), f2: (main + side * 42, 0.10), accent: (far ?? main + side * -60, 0.15))
        case .counterpoint:
            return make(pairing, f1: (main, 0.10), f2: (main + 165, 0.07), accent: (main + 180, 0.13))
        case .ember:
            return make(pairing, f1: (265, 0.035), f2: (seed.accentHue, 0.075), accent: (seed.accentHue, 0.20), ground: 0.012)
        case .lift:
            let other = second ?? main - 40
            return make(pairing, f1: (main, 0.13), f2: (distance(other, main) < 20 ? main - 40 : other, 0.10), accent: (main + 225, 0.17))
        case .mediate:
            let loud = look?.loudest ?? main
            let others = hues.map(\.hue).filter { distance($0, loud) > 40 }
            return make(pairing, f1: (loud - 20, 0.14), f2: (others.first ?? loud - 80, 0.07), accent: (loud, 0.24))
        case .shade:
            let tint = look?.tint ?? 230
            return make(pairing, f1: (tint, 0.09), f2: (tint + 38, 0.09), accent: (tint, 0.13), accentLight: 0.86)
        case .anchor:
            let areas = (look?.hues ?? []).sorted { $0.area > $1.area }.map(\.hue)
            let one = areas.first ?? main, two = areas.dropFirst().first ?? main + 120
            let third = areas.dropFirst(2).max { min(distance($0, one), distance($0, two)) < min(distance($1, one), distance($1, two)) }
            return make(pairing, f1: (one, 0.12), f2: (two, 0.11), accent: (third ?? one + 180, 0.17))
        case .invent:
            return make(pairing, f1: (seed.hue, 0.12), f2: (seed.hue + 55, 0.10), accent: (seed.hue + 55 + seed.spread, 0.16))
        }
    }

    private typealias Tone = (hue: Double, chroma: Double)
    /// Lightness is set here alone, which is what keeps text readable for every cover.
    private static func make(_ pairing: Pairing, f1: Tone, f2: Tone, accent: Tone, accentLight: Double = 0.81, ground: Double = 0.025) -> Scheme {
        Scheme(ground: Oklab(l: 0.13, chroma: ground, hue: f1.hue).srgb,
               field1: Oklab(l: 0.45, chroma: f1.chroma, hue: f1.hue).srgb,
               field2: Oklab(l: 0.42, chroma: f2.chroma, hue: f2.hue).srgb,
               accent: colored(Oklab(l: lightness(of: accent, accentLight), chroma: accent.chroma, hue: accent.hue)).srgb,
               onAccent: Oklab(l: 0.16, chroma: 0.02, hue: accent.hue).srgb, pairing: pairing)
    }
    /// The least color of an accent, and the lightest it may be. So it never looks white beside white text, also on a
    /// white, gray or black cover.
    static let leastChroma = 0.11, lightest = 0.86
    /// The same hue with enough color. Blues and violets are only as strong as that when they are a little darker.
    static func colored(_ accent: Oklab) -> Oklab {
        var light = min(accent.l, lightest)
        let chroma = max(accent.chroma, leastChroma + 0.002)
        while light > 0.6, !Oklab(l: light, chroma: leastChroma + 0.002, hue: accent.hue).isOnScreen { light -= 0.005 }
        return Oklab(l: light, chroma: chroma, hue: accent.hue)
    }
    /// Reds and violets lose their color when they are as light as a yellow.
    private static func lightness(of accent: Tone, _ light: Double) -> Double {
        guard accent.chroma > 0.1 else { return light }
        return light - 0.10 * max(0, 1 - distance(accent.hue, 330) / 85)
    }

    /// 0 to 180 degrees.
    static func distance(_ one: Double, _ two: Double) -> Double { abs(turn(from: one, to: two)) }
    /// -180 to 180 degrees.
    static func turn(from one: Double, to two: Double) -> Double { (two - one).remainder(dividingBy: 360) }
}

/// What the song adds where the cover says too little.
private struct Seed {
    let hue, accentHue, spread: Double

    init(genre: String, tempo: Double?, name: String) {
        // FNV-1a. Swift's own hash changes at every start.
        let hash = name.folded.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let first = Double(hash % 1000) / 1000, second = Double(hash / 1000 % 1000) / 1000
        let genre = genre.folded
        let homes: [(String, Double)] = [("reggae", 145), ("dub", 145), ("hawai", 195), ("blues", 255), ("jazz", 275), ("bop", 275), ("classical", 75),
                                         ("country", 55), ("folk", 95), ("metal", 20), ("punk", 350), ("rock", 30), ("electro", 310), ("dance", 325),
                                         ("soul", 345), ("r&b", 345), ("pop", 335), ("ambient", 225), ("hip", 300)]
        if let home = homes.first(where: { genre.contains($0.0) })?.1 { hue = home + (first - 0.5) * 60 } else { hue = first * 360 }
        spread = second < 0.5 ? 120 : 165
        // Fast songs burn red and orange, slow ones glow blue and violet, the rest lie between.
        let center = switch tempo ?? 0 { case 140...: 30.0; case 105...: 65.0; case 80...: 160.0; case 1...: 265.0; default: hue }
        accentHue = center + (second - 0.5) * 50
    }
}
