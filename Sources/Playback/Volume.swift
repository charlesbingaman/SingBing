import Foundation

/// The volume behind the roller, the keys and the menu.
public struct Volume: Codable, Sendable, Equatable {
    /// Where the roller stands, 0 to 1. Half sounds about half as loud.
    public private(set) var level: Double
    public var isMuted: Bool

    public init(level: Double = 0.7, isMuted: Bool = false) {
        self.level = level.isFinite ? min(max(level, 0), 1) : 0
        self.isMuted = isMuted
    }

    private enum CodingKeys: CodingKey { case level, isMuted }
    /// A damaged file must not make it louder than full.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(level: try values.decode(Double.self, forKey: .level), isMuted: try values.decode(Bool.self, forKey: .isMuted))
    }

    /// For the number beside the roller.
    public var percent: Int { Int((level * 100).rounded()) }

    /// What the sound is multiplied by. Hearing is not linear: with the plain level, nearly everything
    /// would happen in the lowest fifth of the roller.
    public var gain: Float { isMuted ? 0 : Float(level * level * level) }

    /// The roller or the scroll wheel moved by a part of its whole way. Turning it up ends a mute.
    public mutating func roll(by part: Double) { set(level + part, isLouder: part > 0) }

    public mutating func set(_ new: Double) { set(new, isLouder: new > level) }

    /// One press of a key: 32 steps from silent to full, twice as fine as the Mac's own keys. It lands on whole steps.
    public mutating func step(up: Bool) {
        let place = level * 32
        set((up ? (place + 0.01).rounded(.down) + 1 : (place - 0.01).rounded(.up) - 1) / 32, isLouder: up)
    }

    private mutating func set(_ new: Double, isLouder: Bool) {
        guard new.isFinite else { return }
        level = min(max(new, 0), 1)
        if isLouder { isMuted = false }
    }
}
