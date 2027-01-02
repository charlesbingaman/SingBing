// Composes a color scheme around a cover and draws what moves.

import CoreGraphics
import SwiftUI
import Synchronization

/// How a scheme answers its cover. Each fits one kind of cover, and the appearance menu offers them all.
public enum Pairing: String, Codable, CaseIterable, Sendable {
    /// Rich covers: their own hues and a neighbor.
    case echo
    /// One color: deepened, with the opposite hue as the accent.
    case counterpoint
    /// Black, white and gray: graphite with one vivid accent from the song.
    case ember
    /// Muddy covers: the same hue as a jewel tone.
    case lift
    /// Clashing neons: one becomes the accent, the others sink into the field.
    case mediate
    /// Nearly white: its faint tint, deepened.
    case shade
    /// Many colors: the two that cover the most area.
    case anchor
    /// No cover: from the genre, the tempo and the name.
    case invent
}

/// Ground, two field colors and an accent. White text can be read on the ground and the fields, and the accent
/// can be read on near black, whatever the cover.
public struct Scheme: Codable, Equatable, Sendable {
    /// sRGB as it is written in a file, 0 to 1.
    public var ground, field1, field2, accent: SIMD3<Float>
    /// For text and symbols on the accent.
    public var onAccent: SIMD3<Float>
    public var pairing: Pairing

    public init(ground: SIMD3<Float>, field1: SIMD3<Float>, field2: SIMD3<Float>, accent: SIMD3<Float>,
                onAccent: SIMD3<Float> = [0.05, 0.05, 0.06], pairing: Pairing) {
        (self.ground, self.field1, self.field2, self.accent) = (ground, field1, field2, accent)
        (self.onAccent, self.pairing) = (onAccent, pairing)
    }

    public var groundColor: Color { Self.color(ground) }
    public var field1Color: Color { Self.color(field1) }
    public var field2Color: Color { Self.color(field2) }
    public var accentColor: Color { Self.color(accent) }
    /// What small text in the accent stands on. Text of 20 points or more, rings and fills use `accent` itself.
    public enum Card: Sendable, CaseIterable {
        /// The Mac's clear glass, with its dark scrim.
        case clear
        /// Frosted glass with a third of black in it, as on the iPhone. What the glass darkens itself isn't counted.
        case frosted
        var shade: (color: SIMD3<Float>, part: Float) {
            switch self { case .clear: ([10, 12, 18] / 255, 0.55); case .frosted: ([0, 0, 0], 0.35) }
        }
    }
    /// The fill of the playing row: black under white.
    public struct RowFill: Sendable, Equatable {
        public var black: Double, white: Double
        public static let light = RowFill(black: 0, white: 0.13), dark = RowFill(black: 0.25, white: 0.08)
    }

    /// The accent for small text, such as the playing song's title: the same hue, as light as the card needs.
    public func accentTextColor(on card: Card) -> Color { Self.color(smallText(on: card).color) }
    /// What the playing row has to be filled with so that its title can be read. Darker where the text can't get any
    /// lighter without losing its color.
    public func playingRow(on card: Card) -> RowFill { smallText(on: card).row }

    /// The last answers, because every row on the screen asks.
    private static let known = Mutex<[Card: (scheme: Scheme, color: SIMD3<Float>, row: RowFill)]>([:])
    func smallText(on card: Card) -> (color: SIMD3<Float>, row: RowFill) {
        if let last = Self.known.withLock({ $0[card] }), last.scheme == self { return (last.color, last.row) }
        let new = findSmallText(on: card)
        Self.known.withLock { $0[card] = (self, new.color, new.row) }
        return new
    }
    private func findSmallText(on card: Card) -> (color: SIMD3<Float>, row: RowFill) {
        for row in [RowFill.light, .dark] {
            let text = lightened(on: ground(card, row))
            if row == .dark || text.contrast(with: ground(card, row)) >= 4.5 { return (text, row) }
        }
        return (accent, .dark)
    }
    /// The moving field is brighter than its colors where the lights of the music meet: 1.7 times at most, as drawn and measured.
    private func ground(_ card: Card, _ row: RowFill) -> SIMD3<Float> {
        let bright = (field1.luminance > field2.luminance ? field1 : field2).linear * 1.7
        let peak = SIMD3<Float>(Float(Oklab.encoded(Double(bright.x))), Float(Oklab.encoded(Double(bright.y))), Float(Oklab.encoded(Double(bright.z))))
        return Self.stand(peak, card, row)
    }
    static func stand(_ field: SIMD3<Float>, _ card: Card, _ row: RowFill) -> SIMD3<Float> {
        let (color, part) = card.shade, ground = (field * (1 - part) + color * part) * Float(1 - row.black)
        return ground + (1 - ground) * Float(row.white)
    }
    /// Never with less color than 0.08, and never lighter than 0.92. Blue and violet run out of color long before that.
    private func lightened(on ground: SIMD3<Float>) -> SIMD3<Float> {
        let own = Oklab(srgb: SIMD3<Double>(accent)), least = 0.082
        func holds(_ light: Double) -> Bool { light <= 0.92 && Oklab(l: light, chroma: least, hue: own.hue).isOnScreen }
        var light = max(own.l, 0.80)
        while light > own.l, !holds(light) { light -= 0.005 }
        func text() -> SIMD3<Float> { Oklab(l: light, chroma: own.chroma, hue: own.hue).srgb }
        while text().contrast(with: ground) < 4.5, holds(light + 0.005) { light += 0.005 }
        return text()
    }

    /// How strongly the two colors may lie over the dark glass of a panel, as a part of what the design asks for, so that
    /// its quietest text, 62 percent white, still has a contrast of 4.5.
    /// - Parameter parts: how much of each color the design asks for.
    public func wash(ground share: Float, parts: (Float, Float)) -> Double {
        // What shines through the glass is at most a dark gray, because a panel lies over a darkened app.
        let below = ground * share + SIMD3(repeating: 0.2) * (1 - share)
        func isClear(_ part: Float) -> Bool {
            [(field1, parts.0), (field2, parts.1)].allSatisfy { color, most in
                let lit = below + (color - below) * (most * part)
                return (lit + (1 - lit) * 0.62).contrast(with: lit) >= 4.5
            }
        }
        return Double(stride(from: 1, to: 0, by: -0.1).first(where: isClear) ?? 0)
    }

    /// Before any song has played.
    public static let resting = Composer.scheme(cover: nil, genre: "", tempo: nil, name: "SingBing", pairing: nil)

    private static func color(_ value: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(value.x), green: Double(value.y), blue: Double(value.z))
    }
}
