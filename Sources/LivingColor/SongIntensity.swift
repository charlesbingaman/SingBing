import Foundation
import Shared

/// How strong a song wants its picture, for Intensity on Auto. One level for the whole song, and a slow curve
/// around it that follows the song's parts. All of it is known before the song starts, so the control can show
/// the same value as the picture: ask for the place in the song.
public struct SongIntensity: Sendable, Equatable {
    /// What others say about a song that can't be measured here, such as its tags or a music database.
    /// This is the one place where such values come in. The song's own sound always counts more.
    public struct Known: Sendable, Equatable {
        public var tempo: Double?
        /// 0 to 1, from calm to wild.
        public var energy: Double?
        public init(tempo: Double? = nil, energy: Double? = nil) { (self.tempo, self.energy) = (tempo, energy) }
    }

    /// Auto never stands still and never leaves the named part of the slider.
    public static let range = 0.20...0.90
    /// How far the parts of a song go from its level.
    static let reach = 0.12
    /// Seconds from one part to the next, and the shortest part that counts. So the level turns at most once in 8 seconds.
    static let glide = 4.0, shortest = 8.0
    /// Under this the beat is left out, as on the slider.
    public static let beatStarts = 0.45

    /// The whole song's.
    public let level: Double
    private let parts: [(start: Double, level: Double)]

    public static func == (a: Self, b: Self) -> Bool { a.level == b.level && a.parts.elementsEqual(b.parts) { $0 == $1 } }

    public init(genre: String, analysis: SongAnalysis?, known: Known = .init()) {
        if let analysis, analysis.activity[.drums]?.values.isEmpty == false {
            level = Self.measured(analysis, genre)
            parts = Self.parts(analysis, level)
        } else {
            level = Self.guessed(genre, known)
            parts = []
        }
    }

    /// At a place in the song, in seconds.
    public func value(at time: Double) -> Double {
        guard let next = parts.lastIndex(where: { $0.start - Self.glide / 2 <= time }) else { return parts.first?.level ?? level }
        guard next > 0 else { return parts[0].level }
        let way = min(1, max(0, (time - parts[next].start + Self.glide / 2) / Self.glide))
        return parts[next - 1].level + (parts[next].level - parts[next - 1].level) * way * way * (3 - 2 * way)
    }

    // MARK: The whole song

    private static func measured(_ song: SongAnalysis, _ genre: String) -> Double {
        // The drums say most: how much of the song has them, and how fast they go. Many ballads have as much drumming
        // as a rock song, so neither is enough alone. How loud the file was mastered
        // says little about the music, so it isn't asked.
        let drums = min(1, mean(song.activity[.drums]?.values) / 0.6), bass = min(1, mean(song.activity[.bass]?.values) / 0.6)
        let trust = Double(song.beatTrust)
        let quick = ease(song.tempo ?? 90, 65, 165) * trust
        // A song that stays near its own loudest is dense, one with many quiet places isn't.
        let dense = ease(mean(song.loudness?.values), 0.75, 0.95)
        let wild = 0.30 * drums + 0.30 * quick * drums + 0.05 * bass + 0.15 * dense + 0.20 * kind(genre)
        // Without a beat to trust it comes near to calm.
        let found = 0.28 + 0.70 * pow(wild, 1.3)
        return clamp(0.35 + (found - 0.35) * (0.4 + 0.6 * min(1, trust / 0.5)))
    }

    /// Without the sound, only its kind and what others know. Nothing known is Standard.
    private static func guessed(_ genre: String, _ known: Known) -> Double {
        if let energy = known.energy { return clamp(0.28 + 0.60 * min(1, max(0, energy))) }
        let kind = named(genre)
        var found = kind.map { 0.30 + 0.52 * $0 } ?? 0.55
        // A tempo alone tells a little: a slow rock song is calmer than a fast one.
        if let tempo = known.tempo, tempo > 0 { found += 0.16 * (ease(tempo, 65, 165) - 0.5) * (kind.map { 0.5 + $0 } ?? 1) }
        return clamp(found)
    }

    /// From calm to wild. Nil if the name says nothing. The first match wins, so narrow names stand before wide ones.
    static func named(_ genre: String) -> Double? {
        let words = genre.folded.split { !$0.isLetter && $0 != "&" }.map(String.init), whole = " " + words.joined(separator: " ")
        return kinds.first { $0.names.contains { whole.contains(" " + $0) } }?.wild
    }
    private static func kind(_ genre: String) -> Double { named(genre) ?? 0.5 }
    private static let kinds: [(wild: Double, names: [String])] = [
        (0.15, ["slack key", "hawai", "ukulele", "lullab"]), (0.05, ["ambien", "new age", "meditation", "sleep"]),
        (0.35, ["soft rock", "acoustic", "singer songwriter", "chill", "lo fi", "downtempo", "ballad"]), (0.5, ["indie", "alternative"]), (0.45, ["reggae", "dub"]),
        (1, ["metal", "punk", "hard rock", "hardcore", "drum & bass", "techno", "edm", "trance"]), (0.9, ["dance", "house", "electro", "disco"]),
        (0.7, ["hip hop", "rap", "funk", "ska", "dancehall", "latin", "k pop"]), (0.2, ["classical", "chamber", "baroque", "opera", "orchestr", "symphon", "choral"]),
        (0.3, ["broadway", "soundtrack", "cinematic", "original cast", "musical", "vocal", "easy listening"]), (0.35, ["jazz", "bop", "swing"]),
        (0.35, ["folk", "americana", "bluegrass", "celtic", "traditional country"]), (0.45, ["blues", "r&b", "soul", "gospel", "country", "world"]),
        (0.75, ["rock", "grunge"]), (0.6, ["pop"]),
    ]

    // MARK: Inside the song

    private static func parts(_ song: SongAnalysis, _ level: Double) -> [(start: Double, level: Double)] {
        var starts: [Double] = []
        let end = song.sections.last?.end ?? 0
        for section in song.sections where starts.isEmpty || section.start - starts.last! >= shortest && end - section.start >= shortest { starts.append(section.start) }
        guard starts.count > 1 else { return [] }
        let ends = starts.dropFirst() + [end]
        // Louder parts with more drums in them are higher, compared with the rest of this song.
        let felt = zip(starts, ends).map { start, end in
            let parts = { (curve: SongAnalysis.Curve?) in curve.map { mean($0, start, end) } ?? 0 }
            return parts(song.loudness) + 0.35 * parts(song.activity[.drums]) + 0.1 * parts(song.activity[.bass])
        }
        let whole = zip(felt, zip(starts, ends)).reduce(0) { $0 + $1.0 * ($1.1.1 - $1.1.0) } / max(1, end - starts[0])
        return zip(starts, felt).map { ($0, clamp(level + reach * tanh(($1 - whole) / 0.22))) }
    }

    // MARK: Small things

    private static func clamp(_ value: Double) -> Double { min(range.upperBound, max(range.lowerBound, value)) }
    private static func ease(_ value: Double, _ low: Double, _ high: Double) -> Double { min(1, max(0, (value - low) / (high - low))) }
    private static func mean(_ values: [Float]?) -> Double {
        guard let values, !values.isEmpty else { return 0 }
        return Double(values.reduce(0, +)) / Double(values.count)
    }
    private static func mean(_ curve: SongAnalysis.Curve, _ start: Double, _ end: Double) -> Double {
        let from = min(curve.values.count, Int(start / curve.step)), to = min(curve.values.count, max(from, Int(end / curve.step)))
        return mean(Array(curve.values[from..<to]))
    }
}
