import CoreGraphics
import Foundation
import Testing
@testable import LivingColor

/// Made-up covers: stripes of the given colors, each with its share of the area.
func cover(_ colors: [(UInt32, Double)]) -> CGImage {
    let context = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    var top = 0.0
    for (hex, share) in colors {
        context.setFillColor(CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: top * 200, width: 200, height: share * 200 + 1))
        top += share
    }
    return context.makeImage()!
}

@Suite struct ComposerTests {
    /// The test covers of design round three, with the pairing each one got there, and two more kinds.
    static let covers: [(String, CGImage?, Pairing)] = [
        ("blue and amber", cover([(0x163a6b, 0.4), (0x2c62a8, 0.45), (0xf3b33d, 0.15)]), .echo),
        ("black and white", cover([(0x111111, 0.5), (0x8a8a8a, 0.3), (0xf0f0f0, 0.2)]), .ember),
        ("beige", cover([(0xb59a78, 0.3), (0xd9c9ac, 0.4), (0xefe6d2, 0.3)]), .counterpoint),
        ("muddy", cover([(0x3f4a2c, 0.4), (0x5b5a35, 0.35), (0x6e5b3c, 0.25)]), .lift),
        ("neon", cover([(0x19e3ff, 0.3), (0xff2bd6, 0.4), (0xb6ff1a, 0.3)]), .mediate),
        ("white", cover([(0xc9d6dc, 0.2), (0xf4f6f7, 0.5), (0xdfe7ea, 0.3)]), .shade),
        ("many colors", cover([(0xa83232, 0.25), (0xb0a030, 0.2), (0x2f8a4a, 0.2), (0x3050a0, 0.35)]), .anchor),
        ("all black", cover([(0x000000, 1)]), .ember),
        ("none", nil, .invent)]

    @Test func everyKindOfCoverGetsItsPairing() {
        for (name, image, pairing) in Self.covers {
            #expect(Composer.scheme(cover: image, genre: "", tempo: nil, name: "x", pairing: nil).pairing == pairing, "\(name)")
        }
    }

    @Test func textStaysReadableForEveryCoverAndPairing() {
        let white = SIMD3<Float>(1, 1, 1), nearBlack = SIMD3<Float>(0.07, 0.07, 0.08)
        for (name, image, _) in Self.covers {
            for pairing in Pairing.allCases {
                for song in 0..<12 {
                    let scheme = Composer.scheme(cover: image, genre: ["Jazz", "Rock", ""][song % 3], tempo: Double(song * 18), name: "\(song)", pairing: pairing)
                    #expect(scheme.ground.contrast(with: white) > 15, "\(name) \(pairing)")
                    #expect(min(scheme.field1.contrast(with: white), scheme.field2.contrast(with: white)) > 5.5, "\(name) \(pairing)")
                    #expect(scheme.accent.contrast(with: nearBlack) > 6, "\(name) \(pairing)")
                    #expect(scheme.accent.contrast(with: scheme.onAccent) > 6, "\(name) \(pairing)")
                }
            }
        }
    }

    /// Beside white text an accent has to look colored, above all for covers that have no color.
    @Test func noAccentLooksWhite() {
        for (name, image, _) in Self.covers {
            for pairing in Pairing.allCases {
                for song in 0..<40 {
                    let scheme = Composer.scheme(cover: image, genre: ["Jazz", "Rock", ""][song % 3], tempo: Double(song * 18 % 200), name: "\(song)", pairing: pairing)
                    let accent = Oklab(srgb: SIMD3<Double>(scheme.accent))
                    #expect(accent.chroma >= 0.11 && accent.l <= 0.861, "\(name) \(pairing): \(accent.chroma) at \(accent.l)")
                    #expect(scheme.accent.contrast(with: scheme.ground) >= 7, "\(name) \(pairing)")
                    for card in Scheme.Card.allCases {
                        let text = Oklab(srgb: SIMD3<Double>(scheme.smallText(on: card).color))
                        #expect(text.chroma >= 0.08 && text.l <= 0.921 && text.l >= accent.l - 0.001, "\(name) \(pairing) \(card): \(text.chroma) at \(text.l)")
                        #expect(Composer.distance(text.hue, accent.hue) < 1.5 && (pow(1 - text.l, 2) + pow(text.chroma, 2)).squareRoot() >= 0.10)
                    }
                }
            }
        }
    }

    @Test func theSameAlbumLooksTheSameAndGrayCoversDiffer() {
        let gray = Self.covers[1].1
        func scheme(_ name: String, _ tempo: Double?) -> Scheme { Composer.scheme(cover: gray, genre: "", tempo: tempo, name: name, pairing: nil) }
        #expect(scheme("Silver", 168) == scheme("Silver", 168))
        #expect(scheme("Silver", 168).accent != scheme("Silver", 70).accent)
        #expect(scheme("Silver", nil).accent != scheme("Gelatin", nil).accent)
    }

    @Test func colorsSurviveTheWayThereAndBack() {
        for color: SIMD3<Double> in [[0.1, 0.5, 0.9], [1, 1, 1], [0, 0, 0], [0.9, 0.2, 0.1]] {
            let back = Oklab(srgb: color).srgb
            #expect(abs(back.x - Float(color.x)) < 0.005 && abs(back.y - Float(color.y)) < 0.005 && abs(back.z - Float(color.z)) < 0.005)
        }
    }
}
