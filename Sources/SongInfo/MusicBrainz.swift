import Foundation
import Shared

/// Finds the album in MusicBrainz, and reads what it says about it.
struct MusicBrainz: Sendable {
    /// What is kept of an album.
    struct Album: Codable, Sendable, Equatable {
        struct Song: Codable, Sendable, Equatable {
            var disc, number: Int
            var title: String
            var credits: [Credit]
        }
        var id, group: String
        var artist: String?
        var year: Int?
        var genre: String?
        var songs: [Song]
    }

    let web: any WebReading

    // MARK: Asking

    func album(_ title: String, by artist: String, year: Int?, number: Int?) async throws -> Album? {
        let found: Found = try await get("/release", [("query", "release:\(Self.phrase(title)) AND artist:\(Self.phrase(artist))"), ("limit", "25")])
        guard let best = Self.best(found.releases ?? [], title: title, artist: artist, year: year, number: number), let group = best.group?.id else { return nil }
        guard Self.isID(best.id), Self.isID(group) else { throw WebError.failed }
        let details: Release = try await get("/release/" + best.id, [("inc", "artist-credits+recordings+release-groups+genres+artist-rels+recording-level-rels+work-rels+work-level-rels".replacing("+", with: " "))])
        return Self.album(details, id: best.id, group: group)
    }

    /// The Wikidata number of an album, which tells its Wikipedia page from others with the same name.
    func wikidata(group: String) async throws -> String? {
        guard Self.isID(group) else { return nil }
        let reply: Linked = try await get("/release-group/" + group, [("inc", "url-rels")])
        return Self.wikidata(reply)
    }

    /// Nil when nobody or several artists have that name.
    func wikidata(artist name: String) async throws -> String? {
        let found: FoundArtists = try await get("/artist", [("query", "artist:\(Self.phrase(name))"), ("limit", "10")])
        let same = (found.artists ?? []).filter { Matching.same($0.name, name) }
        guard same.count == 1, Self.isID(same[0].id) else { return nil }
        let reply: Linked = try await get("/artist/" + same[0].id, [("inc", "url-rels")])
        return Self.wikidata(reply)
    }

    private func get<Reply: Decodable>(_ path: String, _ query: [(name: String, value: String)]) async throws -> Reply {
        let data = try await web.get(.musicBrainz, path: "/ws/2" + path, query: query + [("fmt", "json")])
        do { return try JSONDecoder().decode(Reply.self, from: data) } catch { throw WebError.failed }
    }

    /// A name in quotation marks, so that nothing in it is read as a search command.
    static func phrase(_ text: String) -> String {
        "\"" + text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\""
    }

    static func isID(_ text: String) -> Bool { text.count == 36 && UUID(uuidString: text) != nil }

    // MARK: Reading

    static func best(_ releases: [Release], title: String, artist: String, year: Int?, number: Int?) -> Release? {
        func rank(_ release: Release) -> (Int, Int, Int, String) {
            let official = release.status == "Official" ? 0 : 1
            let fits = (release.trackCount ?? 0) >= (number ?? 0) ? 0 : 1
            let apart = year.flatMap { wanted in Self.year(release.date).map { abs($0 - wanted) } } ?? 100
            return (fits, official, apart, release.date.flatMap { $0.isEmpty ? nil : $0 } ?? "9999")
        }
        return releases
            .filter { Matching.same(Matching.plain($0.title), Matching.plain(title)) && credited($0.artists, artist) }
            .min { rank($0) < rank($1) }
    }

    private static func credited(_ artists: [Artist.Credit]?, _ wanted: String) -> Bool {
        guard let artists, !artists.isEmpty else { return false }
        return Matching.same(joined(artists), wanted) || artists.contains { Matching.same($0.name, wanted) || $0.artist.map { Matching.same($0.name, wanted) } == true }
    }

    private static func joined(_ artists: [Artist.Credit]) -> String { artists.map { $0.name + ($0.joinphrase ?? "") }.joined() }

    static func album(_ release: Release, id: String, group: String) -> Album {
        let wholeAlbum = credits(release.relations)
        var songs: [Album.Song] = []
        for (index, disc) in (release.media ?? []).enumerated() {
            for song in disc.tracks ?? [] where songs.count < 2_000 {
                let works = (song.recording?.relations ?? []).compactMap(\.work).flatMap { credits($0.relations) }
                var all: [Credit] = []
                for credit in works + credits(song.recording?.relations) + wholeAlbum where !all.contains(credit) && all.count < 200 { all.append(credit) }
                songs.append(.init(disc: disc.position ?? index + 1, number: song.position ?? 0, title: SafeText.line(song.title) ?? "", credits: all))
            }
        }
        let genres = (release.group?.genres ?? []) + (release.genres ?? [])
        // The one most people chose. Equal votes go by name, so that the answer stays the same.
        let genre = genres.min { (-($0.count ?? 0), $0.name) < (-($1.count ?? 0), $1.name) }?.name
        return Album(id: id, group: group, artist: release.artists.flatMap { SafeText.line(joined($0)) }, year: year(release.group?.firstDate) ?? year(release.date),
                     genre: SafeText.line(genre, limit: 60)?.capitalized, songs: songs)
    }

    static func year(_ date: String?) -> Int? { date.flatMap { Int($0.prefix(4)) }.flatMap { (1000...2999).contains($0) ? $0 : nil } }

    private static func credits(_ relations: [Relation]?) -> [Credit] {
        (relations ?? []).flatMap { relation -> [Credit] in
            guard let artist = relation.artist, let role = roles[relation.type],
                  let name = SafeText.line(relation.credited.flatMap { $0.isEmpty ? nil : $0 } ?? artist.name) else { return [] }
            guard relation.type == "instrument" || relation.type == "vocal" else { return [Credit(name: name, role: role)] }
            // "drums (drum set)" says the same thing twice.
            let named = (relation.attributes ?? []).filter { !["additional", "guest", "solo"].contains($0) }.prefix(8)
                .compactMap { SafeText.line($0.replacing(/\s*\(.*\)$/, with: ""), limit: 60) }
            return (named.isEmpty ? [role] : named).map { Credit(name: name, role: $0.prefix(1).uppercased() + $0.dropFirst()) }
        }
    }

    /// Only what belongs on a credits card.
    private static let roles = [
        "composer": "Composer", "lyricist": "Lyricist", "writer": "Writer", "librettist": "Librettist", "arranger": "Arranger",
        "instrument arranger": "Arranger", "vocal arranger": "Vocal arranger", "orchestrator": "Orchestrator",
        "instrument": "Instruments", "vocal": "Vocals", "performer": "Performer", "performing orchestra": "Orchestra", "conductor": "Conductor",
        "chorus master": "Chorus master", "producer": "Producer", "engineer": "Engineer", "recording": "Recording", "mix": "Mixing",
        "mastering": "Mastering", "programming": "Programming", "editor": "Editing", "sound": "Sound", "remixer": "Remixer", "mix-DJ": "DJ mix",
    ]

    private static func wikidata(_ reply: Linked) -> String? {
        reply.relations?.lazy.filter { $0.type == "wikidata" }.compactMap { $0.url?.resource.split(separator: "/").last.map(String.init) }
            .first { $0.wholeMatch(of: /Q[0-9]{1,12}/) != nil }
    }

    // MARK: Replies

    struct Found: Decodable { var releases: [Release]? }
    struct FoundArtists: Decodable { var artists: [Artist]? }
    struct Linked: Decodable {
        struct Link: Decodable { struct Address: Decodable { var resource: String }; var type: String; var url: Address? }
        var relations: [Link]?
    }
    struct Artist: Decodable {
        struct Credit: Decodable { var name: String; var joinphrase: String?; var artist: Artist? }
        var id, name: String
    }
    struct Genre: Decodable { var name: String; var count: Int? }
    struct Work: Decodable { var relations: [Relation]? }
    struct Relation: Decodable {
        var type: String
        var attributes: [String]?
        var artist: Artist?
        var work: Work?
        var credited: String?
        enum CodingKeys: String, CodingKey { case type, attributes, artist, work, credited = "target-credit" }
    }
    struct Release: Decodable {
        struct Group: Decodable {
            var id: String
            var firstDate: String?
            var genres: [Genre]?
            enum CodingKeys: String, CodingKey { case id, genres, firstDate = "first-release-date" }
        }
        struct Disc: Decodable {
            struct Song: Decodable {
                struct Recording: Decodable { var relations: [Relation]? }
                var position: Int?
                var title: String
                var recording: Recording?
            }
            var position: Int?
            var tracks: [Song]?
        }
        var id, title: String
        var status, date: String?
        var trackCount: Int?
        var artists: [Artist.Credit]?
        var group: Group?
        var genres: [Genre]?
        var media: [Disc]?
        var relations: [Relation]?
        enum CodingKeys: String, CodingKey {
            case id, title, status, date, genres, media, relations
            case trackCount = "track-count", artists = "artist-credit", group = "release-group"
        }
    }
}
