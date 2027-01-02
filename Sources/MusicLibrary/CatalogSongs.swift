import Foundation
import Shared

extension PlaylistFile.Song {
    /// One of Apple's catalog, with its place on the album.
    public static func catalog(title: String, artist: String, album: String, albumArtist: String, seconds: Double, genre: String, composer: String,
                               year: Int?, number: Int?, disc: Int?) -> Self {
        var song = streamed(title: title, artist: artist, album: album, seconds: seconds, genre: genre, year: year)
        (song.albumArtist, song.composer) = (SafeText.line(albumArtist) ?? "", SafeText.line(composer) ?? "")
        (song.number, song.disc) = (number, disc)
        return song
    }
}

extension Library {
    /// Songs of Apple's catalog that are about to be played or queued. They need a place here, so that the queue knows them
    /// after a restart and their plays, covers and favorites can be kept. The library doesn't list them.
    /// - Returns: one track for each song, in their order. Nobody is told: whoever asked reads the songs again.
    public func takeIn(_ songs: [PlaylistFile.Song]) throws -> [Track] {
        let ids = try streams(for: songs.map { .stream($0) }), wanted = Set(ids)
        let known = Dictionary(try self.streams().filter { wanted.contains($0.id) }.map { ($0.id, $0) }) { first, _ in first }
        return ids.compactMap { known[$0] }
    }
}
