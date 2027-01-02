import Foundation
import Shared

/// A song that Apple's catalog offers.
public struct CatalogSong: Codable, Hashable, Sendable {
    public let id, title, artist, album: String
    public let seconds: Double
    public init(id: String, title: String, artist: String, album: String, seconds: Double) {
        (self.id, self.title, self.artist, self.album, self.seconds) = (id, title, artist, album, seconds)
    }
}

/// Picks the catalog's song for a download. A wrong song is worse than none, so title, artist and length all have to fit.
public enum CatalogMatch {
    static func term(_ track: Track) -> String { "\(track.title) \(isNobody(track.artist) ? track.album : track.artist)".replacingOccurrences(of: "_", with: " ") }

    public static func best(_ songs: [CatalogSong], for track: Track) -> CatalogSong? {
        songs.enumerated().compactMap { place, song in score(song, track).map { (song, $0, place) } }
            .min { ($0.1, $0.2) < ($1.1, $1.2) }?.0
    }

    /// Lower is better. Nil if it is another song.
    static func score(_ song: CatalogSong, _ track: Track) -> Int? {
        let isAlbum = isSameAlbum(song, track)
        // Without an artist's name only the album can tell.
        guard same(track.title, song.title), isNobody(track.artist) ? isAlbum
            : artist(track.artist, song.artist) || artist(track.albumArtist, song.artist) else { return nil }
        let apart = track.seconds > 0 && song.seconds > 0 ? abs(track.seconds - song.seconds) : 0
        // Another length is another recording: live, a radio edit, a remix.
        guard apart <= 8 else { return nil }
        return (isAlbum ? 0 : 100) + Int(apart)
    }

    static func isSameAlbum(_ song: CatalogSong, _ track: Track) -> Bool { same(track.album, song.album) }

    static func key(_ text: String) -> String { String(text.folded.filter { $0.isLetter || $0.isNumber }) }

    private static func same(_ a: String, _ b: String) -> Bool {
        let (a, b) = (key(a), key(b))
        // Names taken from a file's own name can be cut off.
        return !a.isEmpty && (a == b || a.count >= 22 && b.hasPrefix(a))
    }
    /// "A" and "A & B" are the same artist here; the catalog and the file often name guests differently.
    private static func artist(_ a: String, _ b: String) -> Bool { !names(a).isDisjoint(with: names(b)) }

    private static func names(_ text: String) -> Set<String> {
        let parts = text.folded.replacingOccurrences(of: #"\s(and|feat\.?|featuring|ft\.?|with)\s|[,&;/]"#, with: "\n", options: .regularExpression)
        return Set(([text.folded] + parts.split(separator: "\n").map(String.init)).map { name in
            let name = name.trimmingCharacters(in: .whitespaces)
            return key(name.hasPrefix("the ") ? String(name.dropFirst(4)) : name)
        }.filter { !$0.isEmpty && !isNobody($0) })
    }

    /// What stands in place of an artist on a compilation.
    private static func isNobody(_ artist: String) -> Bool {
        ["", "compilations", "variousartists", "various", "unknownartist"].contains(key(artist))
    }
}
