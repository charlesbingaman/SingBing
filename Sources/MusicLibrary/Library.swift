import Foundation
import os
import Shared

/// The music library: reads a folder, remembers what is in it, and answers the lists and the search.
/// The folder is only ever read. Everything the library keeps goes through `Storage`.
public actor Library {
    private static let log = Logger(subsystem: "SingBing", category: "library")
    private static let signposts = OSSignposter(subsystem: "SingBing", category: "library")

    public nonisolated let covers: CoverStore
    private let storage: Storage
    /// Also for `Playlists.swift`. Only ever used inside this actor.
    let db: Database
    private var root: URL?
    private var rules: ScanRules
    private var watcher: FolderWatcher?
    private var listeners: [UUID: AsyncStream<LibraryChange>.Continuation] = [:]
    private var running: Task<ScanSummary, Error>?
    private var waiting: Set<String> = []
    private var groupCache: [GroupKey: [Heading]] = [:]

    private struct GroupKey: Hashable { let kind: NameKind, origin: TrackOrigin }

    private enum NameKind: Int64 { case albumArtist = 0, artist = 1, composer = 2, genre = 3 }

    public init(storage: Storage, rules: ScanRules = ScanRules()) throws {
        self.storage = storage
        self.rules = rules
        covers = CoverStore(storage: storage)
        let file = try storage.file("library/library.sqlite")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        db = try Database(path: file.path(percentEncoded: false))
        try db.migrate()
    }

    // MARK: The folder

    /// The caller holds the permission to read the folder while the library uses it.
    public func use(folder: URL) throws {
        // `Storage` was made before this folder was chosen, so it is checked against it as well.
        do { _ = try Storage(root: storage.root, neverInside: [folder]) } catch { throw LibraryError.insideMusic }
        watcher = nil
        root = folder
    }

    public func setRules(_ new: ScanRules) { rules = new }

    /// Reads new and changed files. Known ones are not opened again.
    /// - Parameter folders: paths from the music folder, or nil for all of it.
    @discardableResult
    public func scan(folders: [String]? = nil) async throws -> ScanSummary {
        // One at a time, each behind the one before. Waiting in a loop here would never end: a finished
        // task answers at once, and the scan that has to clear `running` never gets its turn.
        let task = Task(priority: .utility) { [before = running] in
            _ = try? await before?.value
            return try await self.read(folders ?? [""])
        }
        running = task
        defer { if running == task { running = nil } }
        do { return try await task.value } catch LibraryError.folderUnavailable {
            tell(.folderUnavailable)
            throw LibraryError.folderUnavailable
        }
    }

    public func startWatching() throws {
        guard let root else { throw LibraryError.noFolder }
        watcher = FolderWatcher(root: root) { [weak self] folders in
            Task { await self?.noticed(folders) }
        }
        if watcher == nil { throw LibraryError.folderUnavailable }
    }

    public func stopWatching() { watcher = nil }

    private func noticed(_ folders: [String]) async {
        let first = waiting.isEmpty
        waiting.formUnion(folders)
        guard first else { return }
        // Events that arrive during a scan gather here and share the next one.
        _ = try? await running?.value
        let now = FolderWatcher.outermost(waiting)
        waiting = []
        do { try await scan(folders: now) } catch { Self.log.error("Scan after a change: \(error, privacy: .private)") }
    }

    /// Ends when the caller stops listening.
    public func changes() -> AsyncStream<LibraryChange> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<LibraryChange>.makeStream(bufferingPolicy: .bufferingNewest(8))
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.drop(id) } }
        return stream
    }

    private func drop(_ id: UUID) { listeners[id] = nil }
    func tell(_ change: LibraryChange) { for l in listeners.values { l.yield(change) } }

    // MARK: Reading

    private struct Known { var id: Int64; var path: String; var size: Int64; var modified: Double; var inode: Int64; var missing: Bool; var reader: Int }

    private func read(_ folders: [String]) async throws -> ScanSummary {
        guard let root else { throw LibraryError.noFolder }
        let interval = Self.signposts.beginInterval("scan")
        defer { Self.signposts.endInterval("scan", interval) }
        let rules = rules
        let found = try await Task.detached(priority: .utility) { try FolderScanner.list(root: root, folders: folders, rules: rules) }.value
        try Task.checkCancellation()

        func inside(_ path: String, _ list: [String]) -> Bool { list.contains { $0.isEmpty || path == $0 || path.hasPrefix($0 + "/") } }
        let known = try db.rows("SELECT id, path, size, modified, inode, missing IS NOT NULL, reader FROM files WHERE stream = 0") {
            Known(id: $0.int64(0), path: $0.string(1), size: $0.int64(2), modified: $0.double(3), inode: $0.int64(4), missing: $0.bool(5), reader: $0.int(6))
        }
        let byPath = Dictionary(known.map { ($0.path, $0) }) { a, _ in a }
        let present = Set(found.songs.map(\.path))
        var summary = ScanSummary()
        summary.unreadable = found.unreadable

        // Files that were here before and are not any more, unless their folder could not be read.
        var gone = known.filter { !present.contains($0.path) && inside($0.path, folders) && !inside($0.path, found.unreadable) }
        var toRead: [(file: FoundFile, id: Int64?)] = []
        var back: [Int64] = []
        var moves: [(id: Int64, file: FoundFile)] = []
        for file in found.songs {
            if let k = byPath[file.path] {
                if k.size == file.size, abs(k.modified - file.modified) < 0.001, k.reader == TagReader.version {
                    if k.missing { back.append(k.id) } else { summary.unchanged += 1 }
                } else { toRead.append((file, k.id)) }
            } else if let i = gone.firstIndex(where: { $0.size == file.size && ($0.inode == file.inode || abs($0.modified - file.modified) < 0.001)
                        && ($0.path as NSString).pathExtension.lowercased() == file.format }) {
                // Moved or renamed: the same song, with its plays and corrections. Its names may come from the path, so it is read again.
                let k = gone.remove(at: i)
                moves.append((k.id, file))
                toRead.append((file, k.id))
            } else { toRead.append((file, nil)) }
        }
        let now = Date()
        try db.transaction {
            // Two songs can swap their names, so old paths are cleared first.
            for m in moves { try db.run("UPDATE files SET path = ? WHERE id = ?", [.text("\u{1}moving/\(m.id)"), .int(m.id)]) }
            for m in moves { try db.run("UPDATE files SET path = ?, missing = NULL WHERE id = ?", [.text(m.file.path), .int(m.id)]) }
            for id in back { try db.run("UPDATE files SET missing = NULL WHERE id = ?", [.int(id)]) }
            for k in gone where !k.missing { try db.run("UPDATE files SET missing = ? WHERE id = ?", [Value(now), .int(k.id)]) }
        }
        summary.moved = moves.count
        summary.missing = gone.count { !$0.missing }
        summary.added = toRead.count { $0.id == nil } + back.count
        summary.changed = toRead.count - toRead.count { $0.id == nil } - moves.count

        let unread = try await readFiles(toRead, root: root, now: now)
        summary.unreadable += unread.map(\.file.path)
        summary.added -= unread.count { $0.id == nil }
        summary.changed = max(0, summary.changed - unread.count { $0.id != nil })
        let coversChanged = try await readCovers(found.covers, folders: folders, unreadable: found.unreadable, root: root, inside: inside)
        if summary.altered || coversChanged { try rebuild(); tell(.updated) }
        Self.log.info("Scan: \(summary.added) new, \(summary.changed) changed, \(summary.moved) moved, \(summary.missing) missing")
        return summary
    }

    private func readFiles(_ list: [(file: FoundFile, id: Int64?)], root: URL, now: Date) async throws -> [(file: FoundFile, id: Int64?)] {
        var unread: [(file: FoundFile, id: Int64?)] = []
        let store = covers
        // Few at once: the disk is fast, and the rest of the Mac has other things to do.
        let width = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 6
        var done = 0
        for start in stride(from: 0, to: list.count, by: 96) {
            try Task.checkCancellation()
            let batch = Array(list[start..<min(start + 96, list.count)])
            var facts = [(Int, FileFacts?, String?)]()
            await withTaskGroup(of: (Int, FileFacts?, String?).self) { group in
                var next = 0
                func more() {
                    guard next < batch.count else { return }
                    let i = next, file = batch[i].file
                    next += 1
                    group.addTask(priority: .utility) {
                        var f = await TagReader.read(file, root: root)
                        let cover = f?.picture.flatMap { store.keep($0) }
                        f?.picture = nil
                        return (i, f, cover?.value)
                    }
                }
                for _ in 0..<width { more() }
                for await result in group { facts.append(result); more() }
            }
            let encoder = JSONEncoder()
            try db.transaction {
                for (i, f, cover) in facts.sorted(by: { $0.0 < $1.0 }) {
                    guard let f else { unread.append(batch[i]); continue }
                    let file = batch[i].file
                    let tags = String(decoding: try encoder.encode(f.tags), as: UTF8.self)
                    let common: [Value] = [.int(file.size), .real(file.modified), .int(file.inode), .text(f.access.rawValue), .text(f.format), .real(f.seconds), Value(f.bitRate), Value(f.sampleRate), .text(tags), Value(cover), .int(Int64(TagReader.version))]
                    let id: Int64
                    if let old = batch[i].id {
                        id = old
                        try db.run("UPDATE files SET size=?, modified=?, inode=?, access=?, format=?, seconds=?, bit_rate=?, sample_rate=?, tags=?, cover=?, reader=?, missing=NULL WHERE id=?", common + [.int(id)])
                    } else {
                        try db.run("INSERT INTO files(size, modified, inode, access, format, seconds, bit_rate, sample_rate, tags, cover, reader, path, added, uuid) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)", common + [.text(file.path), Value(now), Value(UUID())])
                        id = db.lastID
                    }
                    try db.run("DELETE FROM lyrics WHERE id = ?", [.int(id)])
                    if let lyrics = f.lyrics { try db.run("INSERT INTO lyrics(id, text) VALUES(?, ?)", [.int(id), .text(lyrics)]) }
                }
            }
            done += batch.count
            tell(.reading(done: done, total: list.count))
        }
        return unread
    }

    private func readCovers(_ covers: [FoundFile], folders: [String], unreadable: [String], root: URL, inside: (String, [String]) -> Bool) async throws -> Bool {
        let known = Dictionary(try db.rows("SELECT path, size, modified FROM covers") { ($0.string(0), ($0.int64(1), $0.double(2))) }) { a, _ in a }
        let store = self.covers
        var fresh: [(FoundFile, String)] = []
        for cover in covers {
            if let k = known[cover.path], k.0 == cover.size, abs(k.1 - cover.modified) < 0.001 { continue }
            let url = root.appending(path: cover.path)
            let id = await Task.detached(priority: .utility) { (try? SafeFile.read(url, limit: ArtworkCheck.maxBytes, within: root)).flatMap { store.keep($0) } }.value
            if let id { fresh.append((cover, id.value)) }
        }
        let present = Set(covers.map(\.path))
        let gone = known.keys.filter { !present.contains($0) && inside($0, folders) && !inside($0, unreadable) }
        try db.transaction {
            for path in gone { try db.run("DELETE FROM covers WHERE path = ?", [.text(path)]) }
            for (cover, id) in fresh {
                try db.run("INSERT OR REPLACE INTO covers(path, folder, size, modified, cover) VALUES(?,?,?,?,?)",
                           [.text(cover.path), .text(cover.folder), .int(cover.size), .real(cover.modified), .text(id)])
            }
        }
        return !fresh.isEmpty || !gone.isEmpty
    }

    /// Works out songs, albums and the search index anew from what the files and the corrections say.
    private func rebuild() throws {
        let interval = Self.signposts.beginInterval("rebuild")
        defer { Self.signposts.endInterval("rebuild", interval) }
        let decoder = JSONDecoder()
        var edits: [Int64: [Correction.Origin: Correction]] = [:]
        for (id, edit) in try db.rows("SELECT id, value FROM edits", [], { ($0.int64(0), try decoder.decode(Correction.self, from: Data($0.string(1).utf8))) }) {
            edits[id, default: [:]][edit.origin] = edit
        }
        let all = try db.rows("SELECT id, path, access, seconds, size, added, cover, tags, stream FROM files WHERE missing IS NULL ORDER BY id") { r in
            (Source(id: r.int64(0), path: r.string(1), access: Track.Access(rawValue: r.string(2)) ?? .unsupported, seconds: r.double(3),
                    size: r.int64(4), added: r.date(5), cover: r.stringOrNil(6), tags: try decoder.decode(Tags.self, from: Data(r.string(7).utf8)),
                    byPerson: edits[r.int64(0)]?[.person], byService: edits[r.int64(0)]?[.service]), isStream: r.bool(8))
        }
        let sources = all.filter { !$0.isStream }.map(\.0)
        let covers = Dictionary(try db.rows("SELECT folder, cover FROM covers") { ($0.string(0), $0.string(1)) }) { a, _ in a }
        let catalog = Catalog(sources, covers: covers)
        groupCache = [:]
        try db.transaction {
            try db.script("DELETE FROM tracks; DELETE FROM names; INSERT INTO search(search) VALUES('delete-all');")
            // Album ids outlive a rebuild, because they are found again by their key.
            let keys = Set(catalog.albums.map(\.key))
            for key in try db.rows("SELECT key FROM albums", [], { $0.string(0) }) where !keys.contains(key) { try db.run("DELETE FROM albums WHERE key = ?", [.text(key)]) }
            for a in catalog.albums {
                try db.run("""
                    INSERT INTO albums(key, title, artist, year, genre, tracks, open, seconds, cover, added, title_sort, artist_sort) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                    ON CONFLICT(key) DO UPDATE SET title=excluded.title, artist=excluded.artist, year=excluded.year, genre=excluded.genre, tracks=excluded.tracks,
                      open=excluded.open, seconds=excluded.seconds, cover=excluded.cover, added=excluded.added, title_sort=excluded.title_sort, artist_sort=excluded.artist_sort
                    """, [.text(a.key), .text(a.title), .text(a.artist), Value(a.year), .text(a.genre), Value(a.tracks), Value(a.open), .real(a.seconds), Value(a.cover), Value(a.added), .text(a.titleSort), .text(a.artistSort)])
            }
            let ids = Dictionary(uniqueKeysWithValues: try db.rows("SELECT key, id FROM albums") { ($0.string(0), $0.int64(1)) })
            for s in catalog.songs {
                let t = s.tags, id = s.source.id
                let artist = t.artist ?? t.albumArtist ?? "", albumArtist = t.albumArtist ?? artist
                try insert(t, id, album: s.albumKey.flatMap { ids[$0] }, cover: s.cover, copyOf: s.copyOf)
                guard s.copyOf == nil else { continue }
                func name(_ kind: NameKind, _ names: [String]) throws {
                    for n in names where !n.isEmpty {
                        try db.run("INSERT OR IGNORE INTO names(kind, key, track, name, sort) VALUES(?,?,?,?,?)", [.int(kind.rawValue), .text(Folding.key(n)), .int(id), .text(n), .text(Folding.sortKey(n))])
                    }
                }
                try name(.albumArtist, [albumArtist])
                try name(.artist, [artist, albumArtist])
                try name(.composer, Catalog.split(t.composer ?? "", people: true))
                try name(.genre, Catalog.split(t.genre ?? ""))
                try index(t, id)
            }
            for one in all where one.isStream { try show(stream: one.0) }
        }
    }

    private func insert(_ t: Tags, _ id: Int64, album: Int64?, cover: String?, copyOf: Int64? = nil) throws {
        let artist = t.artist ?? t.albumArtist ?? "", albumArtist = t.albumArtist ?? artist
        try db.run("""
            INSERT INTO tracks(id, title, artist, album_artist, album, album_id, composer, genre, year, number, disc, compilation, bpm, gain, cover, recording, release, title_sort, artist_sort, album_sort, copy_of)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.int(id), .text(t.title ?? ""), .text(artist), .text(t.albumArtist ?? ""), .text(t.album ?? ""), Value(album), .text(t.composer ?? ""), .text(t.genre ?? ""),
                  Value(t.year), Value(t.number), Value(t.disc), Value(t.compilation ?? false), Value(t.bpm), Value(t.gain), Value(cover), Value(t.recordingMBID), Value(t.releaseMBID),
                  .text(Folding.sortKey(t.title ?? "")), .text(Folding.sortKey(albumArtist)), .text(Folding.sortKey(t.album ?? "")), Value(copyOf)])
    }

    private func index(_ t: Tags, _ id: Int64) throws {
        let artist = t.artist ?? t.albumArtist ?? "", albumArtist = t.albumArtist ?? artist
        try db.run("INSERT INTO search(rowid, title, artist, album, composer, genre) VALUES(?,?,?,?,?,?)",
                   [.int(id), .text(Folding.indexed(t.title)), .text(Folding.indexed(artist, albumArtist)), .text(Folding.indexed(t.album)), .text(Folding.indexed(t.composer)), .text(Folding.indexed(t.genre))])
    }

    // MARK: Songs without a file

    /// Songs of Apple Music playlists that aren't in the music folder. They are in playlists, in search and among the
    /// favorites, but in no album and no list of the library. One that was only played from Apple's catalog isn't even in search.
    public func streams() throws -> [Track] {
        try db.rows("SELECT \(Self.trackColumns) FROM \(Self.trackTables) WHERE f.stream = 1", [], Self.track)
    }

    /// The songs behind these items. One without a file is written down the first time, and is the same song in every playlist.
    func streams(for items: [PlaylistMatch.Item]) throws -> [TrackID] {
        let encoder = JSONEncoder(), now = Date()
        var ids: [TrackID] = []
        try db.transaction {
            for item in items {
                guard case .stream(let song) = item else { if case .file(let id) = item { ids.append(id) }; continue }
                let path = Track.streamPrefix + [song.title, song.artist, song.album, String(Int(song.seconds.rounded()))].map(Folding.key).joined(separator: "/")
                if let known = try db.rows("SELECT uuid FROM files WHERE path = ?", [.text(path)], { UUID(uuidString: $0.string(0)) }).first ?? nil { ids.append(TrackID(known)); continue }
                var tags = Tags()
                (tags.title, tags.artist, tags.album) = (song.title, song.artist, song.album.nonEmpty)
                (tags.albumArtist, tags.composer, tags.genre) = (song.albumArtist.nonEmpty, song.composer.nonEmpty, song.genre.nonEmpty)
                (tags.year, tags.number, tags.disc, tags.compilation) = (song.year, song.number, song.disc, song.isCompilation)
                let id = UUID(), added = song.added ?? now
                try db.run("INSERT INTO files(uuid, path, size, modified, inode, added, access, format, seconds, tags, reader, stream) VALUES(?,?,0,0,0,?,?,'Apple Music',?,?,0,1)",
                           [Value(id), .text(path), Value(added), .text(Track.Access.protected.rawValue), .real(song.seconds), .text(String(decoding: try encoder.encode(tags), as: UTF8.self))])
                try show(stream: Source(id: db.lastID, path: path, access: .protected, seconds: song.seconds, size: 0, added: added, tags: tags))
                ids.append(TrackID(id))
            }
        }
        return ids
    }

    private func show(stream s: Source) throws {
        let t = Catalog.corrected(s)
        // An album that is partly in the folder lends its cover.
        let album = AlbumID(artist: t.albumArtist ?? t.artist ?? "", album: t.album ?? "")
        let cover = try s.byPerson?.cover?.value ?? s.cover ?? s.byService?.cover?.value
            ?? db.rows("SELECT cover FROM albums WHERE key = ?", [.text(album.value)]) { $0.stringOrNil(0) }.first ?? nil
        try insert(t, s.id, album: nil, cover: cover)
        try index(t, s.id)
    }

    /// Covers that were found for songs without a file.
    public func setCovers(_ covers: [TrackID: CoverID]) throws {
        try db.transaction {
            for (song, cover) in covers {
                try db.run("UPDATE files SET cover = ? WHERE uuid = ? AND stream = 1", [.text(cover.value), Value(song.value)])
                try db.run("UPDATE tracks SET cover = ? WHERE id = (SELECT id FROM files WHERE uuid = ? AND stream = 1)", [.text(cover.value), Value(song.value)])
            }
        }
        tell(.updated)
    }

    // MARK: Lists

    static let trackColumnCount: Int32 = 23
    static let trackColumns = """
        f.uuid, f.path, f.size, f.modified, f.added, f.access, t.title, t.artist, t.album_artist, t.album, t.genre, t.composer,
        t.year, t.number, t.disc, t.compilation, f.seconds, t.bpm, f.format, f.bit_rate, f.sample_rate, t.cover, t.gain
        """
    private static let trackTables = "tracks t JOIN files f ON f.id = t.id LEFT JOIN listening l ON l.id = t.id"

    static func track(_ r: Row) -> Track {
        var t = Track(id: TrackID(UUID(uuidString: r.string(0)) ?? UUID()), path: r.string(1), size: r.int64(2), modified: r.date(3), added: r.date(4),
                      access: Track.Access(rawValue: r.string(5)) ?? .unsupported, title: r.string(6))
        (t.artist, t.albumArtist, t.album, t.genre, t.composer) = (r.string(7), r.string(8), r.string(9), r.string(10), r.string(11))
        (t.year, t.number, t.disc, t.isCompilation) = (r.intOrNil(12), r.intOrNil(13), r.intOrNil(14), r.bool(15))
        (t.seconds, t.taggedTempo, t.format, t.bitRate, t.sampleRate) = (r.double(16), r.doubleOrNil(17), r.string(18), r.intOrNil(19), r.doubleOrNil(20))
        t.cover = r.stringOrNil(21).map(CoverID.init)
        t.gain = r.doubleOrNil(22)
        return t
    }

    /// An album that is only partly of this origin counts only those songs.
    private static func albumColumns(_ origin: TrackOrigin = .all) -> String {
        func part(_ what: String, _ whole: String) -> String {
            origin.condition.map { "(SELECT \(what) FROM tracks t JOIN files f ON f.id = t.id WHERE t.album_id = a.id AND t.copy_of IS NULL AND \($0))" } ?? whole
        }
        return "a.title, a.artist, a.year, a.genre, \(part("count(*)", "a.tracks")), \(part("coalesce(sum(f.access = 'open'), 0)", "a.open")), \(part("coalesce(sum(f.seconds), 0)", "a.seconds")), a.cover, a.added, a.title_sort"
    }

    private static func album(_ r: Row) -> Album {
        Album(title: r.string(0), artist: r.string(1), year: r.intOrNil(2), genre: r.string(3), trackCount: r.int(4), openCount: r.int(5),
              seconds: r.double(6), cover: r.stringOrNil(7).map(CoverID.init), added: r.date(8), section: Folding.section(ofSortKey: r.string(9)))
    }

    private func condition(_ filter: TrackFilter) -> (String, [Value]) {
        var parts = ["t.copy_of IS NULL"], values: [Value] = []
        func named(_ kind: NameKind, _ name: String?) {
            guard let name else { return }
            parts.append("t.id IN (SELECT track FROM names WHERE kind = ? AND key = ?)")
            values += [.int(kind.rawValue), .text(Folding.key(name))]
        }
        named(.genre, filter.genre); named(.artist, filter.artist); named(.composer, filter.composer)
        if let album = filter.album { parts.append("t.album_id = (SELECT id FROM albums WHERE key = ?)"); values.append(.text(album.value)) }
        if let access = filter.access { parts.append("f.access = ?"); values.append(.text(access.rawValue)) }
        if filter.favoritesOnly { parts.append("l.favorite = 1") } else { parts.append("f.stream = 0") }
        if let origin = filter.origin.condition { parts.append(origin) }
        return (parts.joined(separator: " AND "), values)
    }

    /// One album's songs come in the order of the record, whatever the sorting.
    public func tracks(_ filter: TrackFilter = .everything, sort: TrackSort = .title, descending: Bool = false, limit: Int? = nil) throws -> [Track] {
        let (condition, values) = condition(filter)
        let down = descending ? " DESC" : ""
        let inAlbum = "coalesce(t.disc, 1), t.number IS NULL, t.number, t.title_sort"
        let order = switch sort {
        case _ where filter.album != nil: inAlbum
        case .title: "t.title_sort\(down), t.artist_sort"
        case .artist: "t.artist_sort\(down), t.album = '', t.year, t.album_sort, \(inAlbum)"
        case .album: "t.album = '', t.album_sort\(down), t.album_id, \(inAlbum)"
        case .genre: "t.genre = '', t.genre\(down), t.artist_sort, t.album_sort, \(inAlbum)"
        case .year: "t.year IS NULL, t.year\(down), t.album_sort, \(inAlbum)"
        case .length: "f.seconds\(down), t.title_sort"
        case .added: "f.added\(down), t.album_sort, \(inAlbum)"
        case .plays: "coalesce(l.plays, 0)\(down), t.title_sort"
        case .lastPlayed: "l.last IS NULL, l.last\(down), t.title_sort"
        }
        return try db.rows("SELECT \(Self.trackColumns) FROM \(Self.trackTables) WHERE \(condition) ORDER BY \(order), t.id LIMIT ?", values + [Value(limit ?? -1)], Self.track)
    }

    public func albums(_ filter: TrackFilter = .everything, sort: AlbumSort = .title, descending: Bool = false, limit: Int? = nil) throws -> [Album] {
        let down = descending ? " DESC" : ""
        let order = switch sort {
        case .title: "a.title_sort\(down), a.artist_sort"
        case .artist: "a.artist_sort\(down), a.year, a.title_sort"
        case .year: "a.year IS NULL, a.year\(down), a.title_sort"
        case .added: "a.added\(down), a.title_sort"
        }
        let (condition, values) = condition(filter)
        let some = filter == .everything ? "" : "WHERE a.id IN (SELECT t.album_id FROM \(Self.trackTables) WHERE \(condition))"
        return try db.rows("SELECT \(Self.albumColumns(filter.origin)) FROM albums a \(some) ORDER BY \(order), a.id LIMIT ?", (some.isEmpty ? [] : values) + [Value(limit ?? -1)], Self.album)
    }

    /// Artists of albums, as in Apple Music. With guests, everyone who is named on a song.
    public func artists(includingGuests: Bool = false, origin: TrackOrigin = .all) throws -> [Heading] { try groups(includingGuests ? .artist : .albumArtist, origin) }
    public func genres(origin: TrackOrigin = .all) throws -> [Heading] { try groups(.genre, origin) }
    public func composers(origin: TrackOrigin = .all) throws -> [Heading] { try groups(.composer, origin) }

    private func groups(_ kind: NameKind, _ origin: TrackOrigin = .all) throws -> [Heading] {
        let key = GroupKey(kind: kind, origin: origin)
        if let known = groupCache[key] { return known }
        let some = origin.condition.map { "JOIN files f ON f.id = t.id AND \($0)" } ?? ""
        let list = try db.rows("""
            SELECT n.name, count(*), count(DISTINCT t.album_id), max(t.cover), min(n.sort) FROM names n JOIN tracks t ON t.id = n.track \(some)
            WHERE n.kind = ? GROUP BY n.key ORDER BY min(n.sort)
            """, [.int(kind.rawValue)]) { r in
            Heading(name: r.string(0), trackCount: r.int(1), albumCount: r.int(2), cover: r.stringOrNil(3).map(CoverID.init), section: Folding.section(ofSortKey: r.string(4)))
        }
        groupCache[key] = list
        return list
    }

    public func album(_ id: AlbumID, origin: TrackOrigin = .all) throws -> Album? {
        try db.rows("SELECT \(Self.albumColumns(origin)) FROM albums a WHERE a.key = ?", [.text(id.value)], Self.album).first
    }

    /// In the order asked for. Ids without a song are left out.
    public func tracks(ids: [TrackID]) throws -> [Track] {
        let sql = "SELECT \(Self.trackColumns) FROM \(Self.trackTables) WHERE f.uuid = ?"
        return try ids.compactMap { try db.rows(sql, [Value($0.value)], Self.track).first }
    }

    /// Other files with the same recording in the same album, such as the AAC next to the AIFF.
    public func copies(of id: TrackID) throws -> [Track] {
        try db.rows("SELECT \(Self.trackColumns) FROM \(Self.trackTables) WHERE t.copy_of = (SELECT id FROM files WHERE uuid = ?) ORDER BY t.id", [Value(id.value)], Self.track)
    }

    /// Copies that are not shown, each with the song that is shown for it. For queues that were saved when it was the other way round.
    public func shownForCopies() throws -> [TrackID: TrackID] {
        Dictionary(try db.rows("SELECT c.uuid, f.uuid FROM tracks t JOIN files c ON c.id = t.id JOIN files f ON f.id = t.copy_of") {
            (TrackID(UUID(uuidString: $0.string(0)) ?? UUID()), TrackID(UUID(uuidString: $0.string(1)) ?? UUID()))
        }) { first, _ in first }
    }

    public func details(of id: TrackID) throws -> TrackDetails? {
        try db.rows("SELECT coalesce(l.plays, 0), l.last, coalesce(l.favorite, 0), t.recording, t.release FROM \(Self.trackTables) WHERE f.uuid = ?", [Value(id.value)]) {
            TrackDetails(plays: $0.int(0), lastPlayed: $0.dateOrNil(1), isFavorite: $0.bool(2), recordingMBID: $0.stringOrNil(3), releaseMBID: $0.stringOrNil(4))
        }.first
    }

    /// The words stored in the file, not looked up online.
    public func lyrics(for id: TrackID) throws -> Lyrics? {
        try db.rows("SELECT y.text FROM lyrics y JOIN files f ON f.id = y.id WHERE f.uuid = ?", [Value(id.value)]) { LyricsText.read($0.string(0)) }.first
    }

    // MARK: Search

    /// Every word may be the beginning of a longer one. Accents, ʻokina and case don't matter.
    public func search(_ text: String, limit: Int = 50) throws -> SearchResults {
        let interval = Self.signposts.beginInterval("search")
        defer { Self.signposts.endInterval("search", interval) }
        guard let query = Folding.query(text) else { return SearchResults() }
        var results = SearchResults()
        results.tracks = try db.rows("""
            SELECT \(Self.trackColumns) FROM (SELECT rowid AS hit, bm25(search, 10, 6, 4, 2, 1) AS score FROM search WHERE search MATCH ?
                AND rowid NOT IN (SELECT id FROM files WHERE stream = 1 AND id NOT IN (SELECT song FROM playlist_songs) AND id NOT IN (SELECT id FROM listening WHERE favorite = 1)) ORDER BY score LIMIT ?)
            JOIN tracks t ON t.id = hit JOIN files f ON f.id = t.id LEFT JOIN listening l ON l.id = t.id ORDER BY score, t.title_sort
            """, [.text(query), Value(limit)], Self.track)
        results.albums = try db.rows("""
            SELECT \(Self.albumColumns()) FROM albums a WHERE a.id IN (SELECT album_id FROM tracks WHERE id IN (SELECT rowid FROM search WHERE search MATCH ?))
            ORDER BY a.title_sort LIMIT ?
            """, [.text("{album artist} : (\(query))"), Value(limit)], Self.album)
        let words = Folding.words(text)
        func matching(_ kind: NameKind) throws -> [Heading] {
            Array(try groups(kind).filter { g in
                let own = Folding.indexed(g.name).split(separator: " ")
                return words.allSatisfy { w in own.contains { $0.hasPrefix(w) } }
            }.prefix(limit))
        }
        results.artists = try matching(.artist)
        results.composers = try matching(.composer)
        results.genres = try matching(.genre)
        results.playlists = Array(try playlists().filter { p in
            let own = Folding.indexed(p.name).split(separator: " ")
            return words.allSatisfy { w in own.contains { $0.hasPrefix(w) } }
        }.prefix(limit))
        return results
    }

    // MARK: What the app adds

    /// Keeps better values in SingBing's own storage. Files are never changed.
    /// Each song has one correction by a person and one by a service, and a new one replaces the old.
    public func correct(_ corrections: [TrackID: Correction]) throws {
        let encoder = JSONEncoder()
        try db.transaction {
            for (id, correction) in corrections {
                try db.run("INSERT OR REPLACE INTO edits(id, origin, value) SELECT id, ?, ? FROM files WHERE uuid = ?",
                           [.text(correction.origin.rawValue), .text(String(decoding: try encoder.encode(correction), as: UTF8.self)), Value(id.value)])
            }
        }
        try rebuild()
        tell(.updated)
    }

    /// For editing and for undo.
    public func correction(of id: TrackID, by origin: Correction.Origin) throws -> Correction? {
        try db.rows("SELECT value FROM edits WHERE origin = ? AND id = (SELECT id FROM files WHERE uuid = ?)", [.text(origin.rawValue), Value(id.value)]) {
            try JSONDecoder().decode(Correction.self, from: Data($0.string(0).utf8))
        }.first
    }

    public func removeCorrections(of ids: [TrackID], by origin: Correction.Origin) throws {
        try db.transaction {
            for id in ids { try db.run("DELETE FROM edits WHERE origin = ? AND id = (SELECT id FROM files WHERE uuid = ?)", [.text(origin.rawValue), Value(id.value)]) }
        }
        try rebuild()
        tell(.updated)
    }

    public func recordPlay(_ id: TrackID, at date: Date = Date()) throws {
        try db.run("INSERT INTO listening(id, plays, last) SELECT id, 1, ? FROM files WHERE uuid = ? ON CONFLICT(id) DO UPDATE SET plays = plays + 1, last = excluded.last", [Value(date), Value(id.value)])
        tell(.updated)
    }

    public func setFavorite(_ ids: [TrackID], _ favorite: Bool) throws {
        try db.transaction {
            for id in ids {
                try db.run("INSERT INTO listening(id, favorite) SELECT id, ? FROM files WHERE uuid = ? ON CONFLICT(id) DO UPDATE SET favorite = excluded.favorite", [Value(favorite), Value(id.value)])
            }
        }
        tell(.updated)
    }
}

/// Words in a file are plain, or carry a time before each line: "[01:02.50]Words".
enum LyricsText {
    static func read(_ text: String) -> Lyrics {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        let timed = lines.flatMap { line -> [Lyrics.Line] in
            var rest = Substring(line), times: [Double] = []
            while let match = rest.prefixMatch(of: /\[(\d{1,3}):(\d{2}(?:[.:]\d{1,3})?)\]/) {
                times.append((Double(match.1) ?? 0) * 60 + (Double(match.2.replacing(":", with: ".")) ?? 0))
                rest = rest[match.range.upperBound...]
            }
            return times.map { Lyrics.Line(start: $0, text: rest.trimmingCharacters(in: .whitespaces)) }
        }
        if !timed.isEmpty { return Lyrics(lines: timed.sorted { $0.start! < $1.start! }, source: "File") }
        return Lyrics(lines: lines.map { Lyrics.Line(start: nil, text: $0.trimmingCharacters(in: .whitespaces)) }, source: "File")
    }
}
