import MusicLibrary
import Shared

extension Demo {
    /// Invented words, names and texts, because the demo asks no service.
    static func words(for track: Track) -> (Lyrics?, [Credit], Article?, Article?) {
        let lines = ["The kettle hums before the street wakes up", "I count the buses by their tired lights", "You left a window open to the rain", "and all the letters learned to swim",
                     "Hold on, hold on, the map is upside down", "We walk until the numbers disappear", "", "There is a harbor in your coat", "I hear it when you turn to go",
                     "The bakery is singing in its sleep", "and every chair remembers us", "Hold on, hold on, the map is upside down", "We walk until the morning knows our names"]
        // A line every four seconds, one album without any words.
        let timed = lines.enumerated().map { Lyrics.Line(start: 2 + Double($0) * 4, text: $1) }
        let hasWords = track.number.map { $0 % 4 != 0 } ?? false
        let credits = [Credit(name: track.artist, role: "Performer"), Credit(name: "Ada Quill", role: "Writer"), Credit(name: "Tomas Reed", role: "Producer"), Credit(name: "June Okafor", role: "Bass")]
        return (hasWords ? Lyrics(lines: timed, source: "Invented for the demo") : nil, credits,
                track.album.isEmpty ? nil : Article(text: "\(track.album) was never recorded in a real room. Its rhythm, its cover and the names on its sleeve were made up so that SingBing can be tried without anybody's music.", source: "Invented for the demo", page: nil),
                Article(text: "\(track.shownAlbumArtist) exists only in this demo library.", source: "Invented for the demo", page: nil))
    }
}
