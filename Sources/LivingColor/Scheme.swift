// Composes a color scheme around a cover and draws what moves.

import CoreGraphics
import SwiftUI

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
    public var onAccentColor: Color { Self.color(onAccent) }

    /// Before any song has played.
    public static let resting = Composer.scheme(cover: nil, genre: "", tempo: nil, name: "SingBing", pairing: nil)

    private static func color(_ value: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(value.x), green: Double(value.y), blue: Double(value.z))
    }
}
