import Foundation
import Shared

public struct PlaylistID: Hashable, Codable, Sendable {
    public let value: UUID
    public init(_ value: UUID = UUID()) { self.value = value }
}

public struct Playlist: Identifiable, Hashable, Sendable {
    public let id: PlaylistID
    public var name: String
    /// Songs whose files are gone are kept in the playlist, but neither counted nor shown.
    public var trackCount: Int
    public var seconds: Double
    /// Up to four different covers, in the order of the songs.
    public var covers: [CoverID]
    public var created: Date
    public var changed: Date
    /// Came from the Music app. It can be shown, sorted and played, but only another import changes it.
    public var isAppleMusic: Bool { key != nil }
    /// What the Music app knows it by.
    public var key: String?
    public var sort = PlaylistSort.order
    public var isDescending = false
}

/// How a playlist is shown. Its own order is never changed by it.
public enum PlaylistSort: String, Codable, Sendable, CaseIterable {
    case order, title, artist, album, added, year, length
}

/// One place in a playlist. The same song can be in it twice, so places have their own ids.
public struct PlaylistEntry: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var track: Track
}

/// A playlist as it was before a change. `Library.restore` brings it back, also after it was deleted.
public struct PlaylistSnapshot: Hashable, Sendable {
    struct Song: Hashable, Sendable { var entry: Int64, song: Int64, added: Date }
    public let id: PlaylistID
    let name: String
    let created: Date
    let source: String?
    let sort: String
    let isDescending: Bool
    /// The one it stood before, or nil for the last.
    let next: PlaylistID?
    let songs: [Song]
}

/// Playlists are kept in SingBing's own database, never in the music folder.
/// There are two kinds: the person's own, for their own files, and those of the Music app, which can't be edited.
extension Library {
    /// In the person's own order.
    public func playlists() throws -> [Playlist] { try playlists(where: "1", []) }
    public func playlist(_ id: PlaylistID) throws -> Playlist? { try playlists(where: "p.uuid = ?", [Value(id.value)]).first }

    private func playlists(where condition: String, _ values: [Value]) throws -> [Playlist] {
        try db.rows("""
            SELECT p.uuid, p.name, p.created, p.changed, count(t.id), coalesce(sum(f.seconds), 0), p.id, p.source, p.sort, p.descending FROM playlists p
            LEFT JOIN playlist_songs s ON s.playlist = p.id LEFT JOIN tracks t ON t.id = s.song LEFT JOIN files f ON f.id = t.id
            WHERE \(condition) GROUP BY p.id ORDER BY p.position, p.id
            """, values) { r in
            let covers = try db.rows("""
                SELECT t.cover FROM playlist_songs s JOIN tracks t ON t.id = s.song WHERE s.playlist = ? AND t.cover IS NOT NULL
                GROUP BY t.cover ORDER BY min(s.position) LIMIT 4
                """, [.int(r.int64(6))]) { CoverID($0.string(0)) }
            return Playlist(id: PlaylistID(UUID(uuidString: r.string(0)) ?? UUID()), name: r.string(1), trackCount: r.int(4), seconds: r.double(5),
                            covers: covers, created: r.date(2), changed: r.date(3),
                            key: r.stringOrNil(7), sort: PlaylistSort(rawValue: r.string(8)) ?? .order, isDescending: r.bool(9))
        }
    }

    /// In the order that was chosen for this playlist.
    public func entries(of id: PlaylistID) throws -> [PlaylistEntry] {
        guard let list = try playlist(id) else { return [] }
        let down = list.isDescending ? " DESC" : "", inAlbum = "coalesce(t.disc, 1), t.number IS NULL, t.number, t.title_sort"
        let order = switch list.sort {
        case .order: "s.position\(down)"
        case .title: "t.title_sort\(down), t.artist_sort"
        case .artist: "t.artist_sort\(down), t.album_sort, \(inAlbum)"
        case .album: "t.album_sort\(down), \(inAlbum)"
        case .added: "f.added\(down), t.album_sort, \(inAlbum)"
        case .year: "t.year IS NULL, t.year\(down), t.album_sort, \(inAlbum)"
        case .length: "f.seconds\(down)"
        }
        return try db.rows("""
            SELECT \(Self.trackColumns), s.entry FROM playlist_songs s JOIN playlists p ON p.id = s.playlist JOIN tracks o ON o.id = s.song JOIN tracks t ON t.id = coalesce(o.copy_of, o.id) JOIN files f ON f.id = t.id
            WHERE p.uuid = ? ORDER BY \(order), s.position
            """, [Value(id.value)]) { PlaylistEntry(id: $0.int64(Self.trackColumnCount), track: Self.track($0)) }
    }

    /// Remembered for this playlist. Only what is shown changes, so there is nothing to undo.
    public func sort(_ id: PlaylistID, by sort: PlaylistSort, descending: Bool) throws {
        try db.run("UPDATE playlists SET sort = ?, descending = ? WHERE id = ?", [.text(sort.rawValue), Value(descending), .int(try row(id))])
        tell(.updated)
    }

    /// One of the person's own. Apple Music downloads are left out of it.
    @discardableResult
    public func createPlaylist(named name: String, with songs: [TrackID] = []) throws -> Playlist {
        try make(name, try own(songs), source: nil)
    }

    /// A playlist of the Music app. If it is here already, it becomes what the file says now.
    /// - Parameter key: what the Music app knows it by.
    @discardableResult
    public func takeIn(_ name: String, key: String, items: [PlaylistMatch.Item]) throws -> Playlist {
        let songs = try streams(for: items)
        guard let known = try db.rows("SELECT uuid FROM playlists WHERE source = ?", [.text(key)], { UUID(uuidString: $0.string(0)) }).first ?? nil
        else { return try make(name, songs, source: key) }
        try change(PlaylistID(known), isImport: true) { playlist in
            try db.run("UPDATE playlists SET name = ? WHERE id = ?", [.text(Self.playlistName(name)), .int(playlist)])
            try db.run("DELETE FROM playlist_songs WHERE playlist = ?", [.int(playlist)])
            try insert(songs, into: playlist, before: nil)
        }
        guard let list = try playlist(PlaylistID(known)) else { throw LibraryError.noPlaylist }
        return list
    }

    private func make(_ name: String, _ songs: [TrackID], source: String?) throws -> Playlist {
        let id = PlaylistID(), now = Value(Date())
        try db.transaction {
            try db.run("INSERT INTO playlists(uuid, name, position, created, changed, source) VALUES(?, ?, (SELECT coalesce(max(position), 0) + 1 FROM playlists), ?, ?, ?)",
                       [Value(id.value), .text(Self.playlistName(name)), now, now, Value(source)])
            try insert(songs, into: db.lastID, before: nil)
        }
        tell(.updated)
        guard let made = try playlist(id) else { throw LibraryError.noPlaylist }
        return made
    }

    // Each of these gives back the playlist as it was before, for undo.

    @discardableResult
    public func rename(_ id: PlaylistID, to name: String) throws -> PlaylistSnapshot {
        try change(id) { try db.run("UPDATE playlists SET name = ? WHERE id = ?", [.text(Self.playlistName(name)), .int($0)]) }
    }

    @discardableResult
    public func delete(_ id: PlaylistID) throws -> PlaylistSnapshot {
        try change(id, isImport: true) { try db.run("DELETE FROM playlists WHERE id = ?", [.int($0)]) }
    }

    /// - Parameter next: the playlist it is put before, or nil for the end.
    @discardableResult
    public func move(_ id: PlaylistID, before next: PlaylistID?) throws -> PlaylistSnapshot {
        try change(id, isImport: true) { _ in try place(id, before: next) }
    }

    /// Apple Music downloads are left out.
    /// - Parameter next: the entry they are put before, or nil for the end.
    @discardableResult
    public func add(_ songs: [TrackID], to id: PlaylistID, before next: PlaylistEntry.ID? = nil) throws -> PlaylistSnapshot {
        let songs = try own(songs)
        return try change(id) { try insert(songs, into: $0, before: next) }
    }

    @discardableResult
    public func remove(_ entries: Set<PlaylistEntry.ID>, from id: PlaylistID) throws -> PlaylistSnapshot {
        try change(id) { playlist in
            for entry in entries { try db.run("DELETE FROM playlist_songs WHERE playlist = ? AND entry = ?", [.int(playlist), .int(entry)]) }
        }
    }

    /// Several at once stay in the order they have in the list.
    @discardableResult
    public func move(_ entries: Set<PlaylistEntry.ID>, in id: PlaylistID, before next: PlaylistEntry.ID?) throws -> PlaylistSnapshot {
        try change(id) { playlist in
            let all = try order(of: playlist)
            // Dropped on one of the moved ones: the next that stays counts.
            let target = next.flatMap { all.firstIndex(of: $0) }.flatMap { all[$0...].first { !entries.contains($0) } }
            var rest = all.filter { !entries.contains($0) }
            rest.insert(contentsOf: all.filter(entries.contains), at: target.flatMap { rest.firstIndex(of: $0) } ?? rest.count)
            try number(rest)
        }
    }

    /// Brings a playlist back to an earlier state. Gives the present one, for redo, or nil if it was deleted.
    @discardableResult
    public func restore(_ old: PlaylistSnapshot) throws -> PlaylistSnapshot? {
        let present = try? snapshot(old.id)
        try db.transaction {
            try db.run("""
                INSERT INTO playlists(uuid, name, position, created, changed, source, sort, descending) VALUES(?, ?, 0, ?, ?, ?, ?, ?)
                ON CONFLICT(uuid) DO UPDATE SET name = excluded.name, changed = excluded.changed
                """, [Value(old.id.value), .text(old.name), Value(old.created), Value(Date()), Value(old.source), .text(old.sort), Value(old.isDescending)])
            let playlist = try row(old.id)
            try db.run("DELETE FROM playlist_songs WHERE playlist = ?", [.int(playlist)])
            for (i, s) in old.songs.enumerated() {
                try db.run("INSERT INTO playlist_songs(entry, playlist, song, position, added) SELECT ?, ?, id, ?, ? FROM files WHERE id = ?",
                           [.int(s.entry), .int(playlist), Value(i), Value(s.added), .int(s.song)])
            }
            try place(old.id, before: old.next)
        }
        tell(.updated)
        return present
    }

    // MARK: Inside

    private static func playlistName(_ name: String) -> String { SafeText.line(name, limit: 200) ?? "Playlist" }

    private func row(_ id: PlaylistID) throws -> Int64 {
        guard let row = try db.rows("SELECT id FROM playlists WHERE uuid = ?", [Value(id.value)], { $0.int64(0) }).first else { throw LibraryError.noPlaylist }
        return row
    }

    /// The person's own files among these, or an error if there are songs but none of them is.
    private func own(_ songs: [TrackID]) throws -> [TrackID] {
        let some = try songs.filter { try db.rows("SELECT access = 'protected' FROM files WHERE uuid = ?", [Value($0.value)], { $0.bool(0) }).first != true }
        if some.isEmpty, !songs.isEmpty { throw LibraryError.onlyAppleMusic }
        return some
    }

    /// - Parameter isImport: also allowed for a playlist of the Music app, because it leaves its content alone or brings the new one.
    @discardableResult
    private func change(_ id: PlaylistID, isImport: Bool = false, _ body: (Int64) throws -> Void) throws -> PlaylistSnapshot {
        let before = try snapshot(id), playlist = try row(id)
        if before.source != nil, !isImport { throw LibraryError.readOnlyPlaylist }
        try db.transaction {
            try body(playlist)
            try db.run("UPDATE playlists SET changed = ? WHERE id = ?", [Value(Date()), .int(playlist)])
        }
        tell(.updated)
        return before
    }

    private func snapshot(_ id: PlaylistID) throws -> PlaylistSnapshot {
        let playlist = try row(id)
        let (name, created, source, sort, down) = try db.rows("SELECT name, created, source, sort, descending FROM playlists WHERE id = ?", [.int(playlist)]) {
            ($0.string(0), $0.date(1), $0.stringOrNil(2), $0.string(3), $0.bool(4))
        }[0]
        let all = try playlistOrder()
        let next = all.firstIndex(of: id).flatMap { $0 + 1 < all.count ? all[$0 + 1] : nil }
        let songs = try db.rows("SELECT entry, song, added FROM playlist_songs WHERE playlist = ? ORDER BY position", [.int(playlist)]) {
            PlaylistSnapshot.Song(entry: $0.int64(0), song: $0.int64(1), added: $0.date(2))
        }
        return PlaylistSnapshot(id: id, name: name, created: created, source: source, sort: sort, isDescending: down, next: next, songs: songs)
    }

    private func playlistOrder() throws -> [PlaylistID] {
        try db.rows("SELECT uuid FROM playlists ORDER BY position, id") { PlaylistID(UUID(uuidString: $0.string(0)) ?? UUID()) }
    }

    private func place(_ id: PlaylistID, before next: PlaylistID?) throws {
        guard id != next else { return }
        var all = try playlistOrder().filter { $0 != id }
        all.insert(id, at: next.flatMap { all.firstIndex(of: $0) } ?? all.count)
        for (i, p) in all.enumerated() { try db.run("UPDATE playlists SET position = ? WHERE uuid = ?", [Value(i), Value(p.value)]) }
    }

    /// With the entries whose files are gone, so that they keep their place.
    private func order(of playlist: Int64) throws -> [Int64] {
        try db.rows("SELECT entry FROM playlist_songs WHERE playlist = ? ORDER BY position", [.int(playlist)]) { $0.int64(0) }
    }

    private func number(_ entries: [Int64]) throws {
        for (i, entry) in entries.enumerated() { try db.run("UPDATE playlist_songs SET position = ? WHERE entry = ?", [Value(i), .int(entry)]) }
    }

    private func insert(_ songs: [TrackID], into playlist: Int64, before next: Int64?) throws {
        var all = try order(of: playlist)
        var new: [Int64] = []
        for song in songs {
            guard let file = try db.rows("SELECT id FROM files WHERE uuid = ?", [Value(song.value)], { $0.int64(0) }).first else { continue }
            try db.run("INSERT INTO playlist_songs(playlist, song, position, added) VALUES(?, ?, 0, ?)", [.int(playlist), .int(file), Value(Date())])
            new.append(db.lastID)
        }
        all.insert(contentsOf: new, at: next.flatMap { all.firstIndex(of: $0) } ?? all.count)
        try number(all)
    }
}
