import Foundation
import Shared

/// Lyrics from LRCLIB. Only asks, never publishes.
struct LyricsSearch: Sendable {
    let web: any WebReading

    func lyrics(_ title: String, by artist: String, album: String?, seconds: Double) async throws -> Lyrics? {
        var query: [(name: String, value: String)] = [("track_name", title), ("artist_name", artist)]
        // It finds only records within two seconds of this length.
        if seconds.isFinite, (1...3600).contains(seconds.rounded()) { query.append(("duration", String(Int(seconds.rounded())))) }
        if let album {
            do { return try await ask(query + [("album_name", album)], title, artist) } catch WebError.notFound {}
        }
        do { return try await ask(query, title, artist) } catch WebError.notFound { return nil }
    }

    private func ask(_ query: [(name: String, value: String)], _ title: String, _ artist: String) async throws -> Lyrics? {
        let data = try await web.get(.lrclib, path: "/api/get", query: query)
        guard let record = try? JSONDecoder().decode(Record.self, from: data) else { throw WebError.failed }
        guard Matching.same(Matching.plain(record.trackName), Matching.plain(title)),
              Matching.key(record.artistName).contains(Matching.key(artist)) || Matching.key(artist).contains(Matching.key(record.artistName)) else { throw WebError.notFound }
        return Self.lyrics(record)
    }

    static func lyrics(_ record: Record) -> Lyrics? {
        let synced = LRC.lines(record.syncedLyrics ?? "")
        if synced.contains(where: { !$0.text.isEmpty }) { return Lyrics(lines: synced, source: "LRCLIB") }
        guard let plain = SafeText.block(record.plainLyrics) else { return nil }
        let lines = plain.split(separator: "\n", omittingEmptySubsequences: false).prefix(LRC.maxLines)
        return Lyrics(lines: lines.map { Lyrics.Line(start: nil, text: $0.trimmingCharacters(in: .whitespaces)) }, source: "LRCLIB")
    }

    struct Record: Decodable {
        var trackName, artistName: String
        var plainLyrics, syncedLyrics: String?
    }
}
