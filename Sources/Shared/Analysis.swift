import Foundation

/// What is known about a song's sound, measured once and kept. Times are seconds from its start.
public struct SongAnalysis: Codable, Sendable, Equatable {
    /// Raise it when the measuring changes, so that older results are made again.
    public static let currentVersion = 1

    public struct Section: Codable, Sendable, Equatable {
        /// As the analysis names it, such as "verse". Empty if it only found a boundary.
        public var name: String
        public var start: Double
        public var end: Double
        public init(name: String, start: Double, end: Double) { (self.name, self.start, self.end) = (name, start, end) }
    }

    /// Values from 0 to 1 at a fixed distance in time.
    public struct Curve: Codable, Sendable, Equatable {
        public var step: Double
        public var values: [Float]
        public init(step: Double, values: [Float]) { (self.step, self.values) = (step, values) }
        /// Between two values, a mix of both. Zero outside the song.
        public func value(at time: Double) -> Float {
            guard step > 0, !values.isEmpty, time >= 0 else { return 0 }
            let place = time / step
            guard place < Double(values.count) else { return 0 }
            let index = Int(place)
            let next = values[min(index + 1, values.count - 1)]
            return values[index] + (next - values[index]) * Float(place - Double(index))
        }
    }

    public enum Instrument: String, Codable, Sendable, CaseIterable { case vocals, drums, bass, other }
    public enum Mode: String, Codable, Sendable { case major, minor }

    public var version = currentVersion
    /// The loudness shape for the progress bar, 0 to 1, the same number of bars for every song.
    public var waveform: [Float] = []
    public var tempo: Double?
    public var beats: [Double] = []
    /// 0 to 1: how clearly the sound follows `beats`. Near 0 for speech, noise and free time. Movement should be scaled by it.
    public var beatTrust: Float = 0
    /// The first beat of each bar.
    public var bars: [Double] = []
    public var sections: [Section] = []
    public var loudness: Curve?
    /// Whole song, in LUFS. Playback can use it to even out the volume between songs.
    public var integratedLoudness: Double?
    public var pace: Curve?
    public var activity: [Instrument: Curve] = [:]
    /// Such as "F#".
    public var key: String?
    public var mode: Mode?

    public init() {}
}

public enum AnalysisOutcome: Sendable, Equatable {
    case ready(SongAnalysis)
    /// Protected or unsupported files never get one. The color then follows the cover, the genre and the place in the song.
    case impossible
    case notYet
}

/// Gives what is stored at once, and measures in the background what isn't.
public protocol SongAnalyzing: Sendable {
    func analysis(of track: TrackID) async -> AnalysisOutcome
    /// The songs that play next come first.
    func prefer(_ tracks: [Track]) async
}
