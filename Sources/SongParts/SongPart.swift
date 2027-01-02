/// What a song is made of, for SingBing.
public enum SongPart: Int, CaseIterable, Codable, Sendable {
    // In the model's order.
    case drums, bass, rest, voice
    public var name: String { switch self { case .voice: "Voice"; case .drums: "Drums"; case .bass: "Bass"; case .rest: "The rest" } }
}

public enum PartsTrouble: Error, Equatable { case protected, unreadable, noModel, noGraphicsChip }

public typealias StereoSound = (left: [Float], right: [Float])

/// Takes one piece of a song apart. The app uses the model, and tests something simpler.
public protocol PartsSplitting: Sendable {
    /// Samples in one piece.
    var piece: Int { get }
    /// One piece, exactly that long. The answer is in the order of `SongPart`.
    func split(_ sound: StereoSound) -> [StereoSound]
}
