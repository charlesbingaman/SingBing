import Foundation
import Shared

/// A playlist from a file, and which of its songs are in the library.
public struct PlaylistMatch: Sendable {
    public let list: PlaylistFile.List
    public enum Item: Hashable, Sendable {
        case file(TrackID)
        /// Not in the music folder, but in Apple Music.
        case stream(PlaylistFile.Song)
    }
    /// In the order of the list.
    public let items: [Item]
    /// Those of them that are in the music folder.
    public var found: [TrackID] { items.compactMap { if case .file(let id) = $0 { id } else { nil } } }
    /// What can't be used: no file here, and nothing that Apple Music could be asked for.
    public let missing: [PlaylistFile.Song]
    /// Apple Music downloads in the list of another player. It becomes one of the person's own, and those hold only their own files.
    public let leftOut: [PlaylistFile.Song]
}

extension Library {
    /// First by the place of the file, then by title and artist, with the album and the length to tell versions apart.
    /// A song that fits only by its name doesn't count, because it may be another recording. In a list of the Music app
    /// such a song streams instead.
    public func match(_ lists: [PlaylistFile.List]) throws -> [PlaylistMatch] {
        let known = try KnownSongs(db)
        var answers: [PlaylistFile.Song: TrackID?] = [:]
        return lists.map { list in
            var items: [PlaylistMatch.Item] = [], missing: [PlaylistFile.Song] = [], leftOut: [PlaylistFile.Song] = []
            for song in list.songs {
                let answer: TrackID?
                if let before = answers[song] { answer = before } else { answer = known.find(song); answers[song] = .some(answer) }
                guard let answer else {
                    if list.key != nil, song.canStream { items.append(.stream(song)) } else { missing.append(song) }
                    continue
                }
                if list.key == nil, known.protected.contains(answer) { leftOut.append(song) } else { items.append(.file(answer)) }
            }
            return PlaylistMatch(list: list, items: items, missing: missing, leftOut: leftOut)
        }
    }
}

private struct KnownSongs {
    private struct Song { var id: TrackID, artists: Set<String>, album: String, seconds: Double, isProtected: Bool }
    private var songs: [Song] = []
    private var byPath: [String: TrackID] = [:]
    private(set) var protected = Set<TrackID>()
    private var byTitle: [String: [Int]] = [:]

    init(_ db: Database) throws {
        // Of a song that is here twice, the other file leads to the one that is shown.
        let paths = try db.rows("SELECT f.path, coalesce(c.uuid, f.uuid) FROM tracks t JOIN files f ON f.id = t.id LEFT JOIN files c ON c.id = t.copy_of WHERE f.stream = 0") {
            (Self.place($0.string(0)), UUID(uuidString: $0.string(1)))
        }
        for (path, id) in paths { if let id { byPath[path] = TrackID(id) } }
        let all = try db.rows("SELECT f.uuid, t.title, t.artist, t.album_artist, t.album, f.seconds, f.access = 'protected' FROM tracks t JOIN files f ON f.id = t.id WHERE t.copy_of IS NULL AND f.stream = 0 ORDER BY t.id") { r in
            (r.string(1), Song(id: TrackID(UUID(uuidString: r.string(0)) ?? UUID()), artists: Self.artists(r.string(2), r.string(3)),
                               album: Folding.key(r.string(4)), seconds: r.double(5), isProtected: r.bool(6)))
        }
        for (title, song) in all {
            for key in Self.titles(title) { byTitle[key, default: []].append(songs.count) }
            songs.append(song)
            if song.isProtected { protected.insert(song.id) }
        }
    }

    func find(_ song: PlaylistFile.Song) -> TrackID? {
        if let path = song.path, let id = find(path: path) { return id }
        guard song.isLabel else { return find(song.title, Self.artists(song.artist, song.albumArtist), song) }
        let parts = song.title.components(separatedBy: " - ")
        for cut in parts.indices.dropFirst() {
            let (a, b) = (parts[..<cut].joined(separator: " - "), parts[cut...].joined(separator: " - "))
            if let id = find(a, Self.artists(b), song) ?? find(b, Self.artists(a), song) { return id }
        }
        return find(song.title, [], song)
    }

    /// The music folder may have been elsewhere for the other player, so the beginning of the path doesn't have to agree.
    private func find(path: String) -> TrackID? {
        var parts = Self.place(path).split(separator: "/")[...]
        while parts.count >= 2 {
            if let id = byPath[parts.joined(separator: "/")] { return id }
            parts = parts.dropFirst()
        }
        return nil
    }

    private func find(_ title: String, _ artists: Set<String>, _ wanted: PlaylistFile.Song) -> TrackID? {
        let album = Folding.key(wanted.album)
        func distance(_ s: Song) -> Double? { s.seconds > 0 && wanted.seconds > 0 ? abs(s.seconds - wanted.seconds) : nil }
        let places = Set(Self.titles(title).flatMap { byTitle[$0] ?? [] })
        var fitting = places.sorted().map { songs[$0] }
        if artists.isEmpty {
            // Without an artist only the length can confirm it, and only if there is no second one.
            fitting = fitting.filter { distance($0).map { $0 <= 2 } ?? false }
            return fitting.count == 1 ? fitting[0].id : nil
        }
        fitting = fitting.filter { s in
            !s.artists.isDisjoint(with: artists) && (!album.isEmpty && s.album == album || (distance(s) ?? 0) <= 3)
        }
        func rank(_ s: Song) -> (Int, Double, Int) { (s.album == album ? 0 : 1, distance(s) ?? 0, s.isProtected ? 1 : 0) }
        return fitting.min { rank($0) < rank($1) }?.id
    }

    private static func place(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }
    /// Also without "(feat. …)", which one player writes and another doesn't.
    private static func titles(_ title: String) -> Set<String> { title.isEmpty ? [] : [Folding.key(title), Folding.key(Catalog.mainArtist(title))] }
    private static func artists(_ names: String...) -> Set<String> {
        Set(names.filter { !$0.isEmpty }.flatMap { [Folding.key($0), Folding.key(Catalog.mainArtist($0))] })
    }
}
