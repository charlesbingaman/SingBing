import Shared

/// What kind of song it is. Apple's analysis names no genre or mood, so this comes from the tags and the
/// measurements together. It says what the song is like, never how that should look.
public struct SongCharacter: Sendable, Equatable {
    public enum Family: String, Codable, Sendable, CaseIterable {
        case rock, metal, pop, soul, hipHop, electronic, reggae, blues, jazz, country, folk, hawaiian, classical, stage, ambient, other
    }
    public var family: Family
    /// The values below are 0 to 1, and nil without an analysis, as for protected songs.
    /// From the tempo, the drums and how dense the loudness is.
    public var energy: Float?
    /// How much of the song has singing.
    public var vocals: Float?
    /// High when there are hardly any drums, and not much bass. A plucked string can pass for a bass, so that counts less.
    public var acoustic: Float?
    /// How strongly the loudness changes over the song.
    public var contrast: Float?

    public init(genre: String, analysis: SongAnalysis?) {
        family = Self.family(genre)
        guard let analysis, !analysis.activity.isEmpty else { return }
        func share(_ instrument: SongAnalysis.Instrument) -> Float {
            guard let values = analysis.activity[instrument]?.values, !values.isEmpty else { return 0 }
            return values.reduce(0, +) / Float(values.count)
        }
        let drums = share(.drums), bass = share(.bass)
        vocals = min(1, share(.vocals) / 0.6)
        acoustic = 1 - min(1, (drums * 1.5 + bass * 0.5) / 0.6)
        // 60 beats a minute and slower count as calm, 160 and faster as quick, as far as there is a beat.
        let quick = Float(min(1, max(0, ((analysis.tempo ?? 60) - 60) / 100))) * analysis.beatTrust
        // Loud masters measure around -8 LUFS, quiet recordings below -24.
        let loud = Float(min(1, max(0, ((analysis.integratedLoudness ?? -30) + 24) / 16)))
        energy = quick * 0.3 + min(1, drums / 0.6) * 0.4 + loud * 0.3
        if let values = analysis.loudness?.values.sorted(), values.count > 10 {
            contrast = min(1, (values[values.count * 9 / 10] - values[values.count / 10]) / 0.6)
        }
    }

    /// The first match wins, so narrow names stand before wide ones: "Country Blues" is blues, "Classic Rock" is rock.
    private static let words: [(Family, [String])] = [
        (.hawaiian, ["hawai", "slack key", "ukulele", "polynesia"]),
        (.stage, ["broadway", "soundtrack", "original cast", "musical", "cinematic", "film", "score"]),
        (.reggae, ["reggae", "dub", "dancehall", "ska", "roots reggae"]),
        (.hipHop, ["hip-hop", "hip hop", "rap"]),
        (.soul, ["r&b", "soul", "funk", "motown", "gospel"]),
        (.metal, ["metal"]),
        (.blues, ["blues"]),
        (.jazz, ["jazz", "bop", "swing", "big band"]),
        (.electronic, ["electro", "dance", "house", "techno", "trance", "edm"]),
        (.ambient, ["ambient", "new age", "meditation"]),
        (.country, ["country", "bluegrass", "americana", "honky"]),
        (.rock, ["rock", "punk", "grunge", "alternative", "indie"]),
        (.folk, ["folk", "singer/songwriter", "celtic", "acoustic"]),
        (.classical, ["classical", "baroque", "opera", "symphon", "chamber", "orchestra"]),
        (.pop, ["pop", "vocal"]),
    ]

    static func family(_ genre: String) -> Family {
        let genre = genre.folded
        // Whole words or their beginnings: "ska" is not in "Alaska", "rap" not in "therapy".
        func has(_ word: String) -> Bool {
            genre.ranges(of: word).contains { $0.lowerBound == genre.startIndex || !genre[genre.index(before: $0.lowerBound)].isLetter }
        }
        return words.first { $0.1.contains(where: has) }?.0 ?? .other
    }
}
