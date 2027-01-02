import Foundation
import SQLite3

enum Value {
    case null, int(Int64), real(Double), text(String)
    init(_ v: Int?) { self = v.map { .int(Int64($0)) } ?? .null }
    init(_ v: Int64?) { self = v.map { .int($0) } ?? .null }
    init(_ v: Double?) { self = v.map { .real($0) } ?? .null }
    init(_ v: String?) { self = v.map { .text($0) } ?? .null }
    init(_ v: Date?) { self = v.map { .real($0.timeIntervalSince1970) } ?? .null }
    init(_ v: UUID) { self = .text(v.uuidString) }
    init(_ v: Bool) { self = .int(v ? 1 : 0) }
}

struct Row {
    fileprivate let statement: OpaquePointer
    private func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
    func int64(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
    func int(_ i: Int32) -> Int { Int(int64(i)) }
    func intOrNil(_ i: Int32) -> Int? { isNull(i) ? nil : int(i) }
    func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
    func doubleOrNil(_ i: Int32) -> Double? { isNull(i) ? nil : double(i) }
    func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: double(i)) }
    func dateOrNil(_ i: Int32) -> Date? { isNull(i) ? nil : date(i) }
    func bool(_ i: Int32) -> Bool { int64(i) != 0 }
    func string(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
    func stringOrNil(_ i: Int32) -> String? { isNull(i) ? nil : string(i) }
}

/// A thin layer over the system's SQLite. Used from one actor only.
final class Database {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_PRIVATECACHE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let error = problem
            sqlite3_close_v2(handle)
            throw error
        }
        sqlite3_busy_timeout(handle, 2000)
        try script("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY; PRAGMA trusted_schema=OFF;")
    }

    deinit {
        for s in statements.values { sqlite3_finalize(s) }
        sqlite3_close_v2(handle)
    }

    private var problem: LibraryError { .database(handle.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory") }

    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw problem }
    }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        let s: OpaquePointer
        if let known = statements[sql] { s = known } else {
            var new: OpaquePointer?
            guard sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &new, nil) == SQLITE_OK, let new else { throw problem }
            statements[sql] = new
            s = new
        }
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1)
            let code = switch value {
            case .null: sqlite3_bind_null(s, n)
            case .int(let v): sqlite3_bind_int64(s, n, v)
            case .real(let v): sqlite3_bind_double(s, n, v)
            case .text(let v): sqlite3_bind_text(s, n, v, -1, Self.transient)
            }
            guard code == SQLITE_OK else { throw problem }
        }
        return s
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        let s = try prepare(sql, values)
        defer { sqlite3_reset(s); sqlite3_clear_bindings(s) }
        var code = sqlite3_step(s)
        while code == SQLITE_ROW { code = sqlite3_step(s) }
        guard code == SQLITE_DONE else { throw problem }
    }

    func rows<T>(_ sql: String, _ values: [Value] = [], _ read: (Row) throws -> T) throws -> [T] {
        let s = try prepare(sql, values)
        defer { sqlite3_reset(s); sqlite3_clear_bindings(s) }
        var out: [T] = []
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: out.append(try read(Row(statement: s)))
            case SQLITE_DONE: return out
            default: throw problem
            }
        }
    }

    var lastID: Int64 { sqlite3_last_insert_rowid(handle) }

    func transaction(_ body: () throws -> Void) throws {
        try script("BEGIN IMMEDIATE")
        do { try body(); try script("COMMIT") } catch { try? script("ROLLBACK"); throw error }
    }

    // MARK: Layout

    /// Each step runs once. Never change a step that has shipped: add another.
    static let steps = ["""
        CREATE TABLE files(
          id INTEGER PRIMARY KEY AUTOINCREMENT, uuid TEXT NOT NULL UNIQUE, path TEXT NOT NULL UNIQUE, size INTEGER NOT NULL, modified REAL NOT NULL,
          inode INTEGER NOT NULL, added REAL NOT NULL, missing REAL, access TEXT NOT NULL, format TEXT NOT NULL,
          seconds REAL NOT NULL, bit_rate INTEGER, sample_rate REAL, tags TEXT NOT NULL, cover TEXT, reader INTEGER NOT NULL);
        CREATE TABLE covers(path TEXT PRIMARY KEY, folder TEXT NOT NULL, size INTEGER NOT NULL, modified REAL NOT NULL, cover TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE lyrics(id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, text TEXT NOT NULL);
        CREATE TABLE edits(id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE, origin TEXT NOT NULL,
          value TEXT NOT NULL, PRIMARY KEY(id, origin)) WITHOUT ROWID;
        CREATE TABLE listening(id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, plays INTEGER NOT NULL DEFAULT 0, last REAL, favorite INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE albums(
          id INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT NOT NULL UNIQUE, title TEXT NOT NULL, artist TEXT NOT NULL, year INTEGER, genre TEXT NOT NULL,
          tracks INTEGER NOT NULL, open INTEGER NOT NULL, seconds REAL NOT NULL, cover TEXT, added REAL NOT NULL,
          title_sort TEXT NOT NULL, artist_sort TEXT NOT NULL);
        CREATE TABLE tracks(
          id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, title TEXT NOT NULL, artist TEXT NOT NULL, album_artist TEXT NOT NULL, album TEXT NOT NULL, album_id INTEGER,
          composer TEXT NOT NULL, genre TEXT NOT NULL, year INTEGER, number INTEGER, disc INTEGER, compilation INTEGER NOT NULL, bpm REAL, gain REAL, cover TEXT, recording TEXT, release TEXT,
          title_sort TEXT NOT NULL, artist_sort TEXT NOT NULL, album_sort TEXT NOT NULL, copy_of INTEGER);
        CREATE INDEX tracks_album ON tracks(album_id, disc, number);
        CREATE TABLE names(kind INTEGER NOT NULL, key TEXT NOT NULL, track INTEGER NOT NULL, name TEXT NOT NULL, sort TEXT NOT NULL,
          PRIMARY KEY(kind, key, track)) WITHOUT ROWID;
        CREATE VIRTUAL TABLE search USING fts5(title, artist, album, composer, genre, content='', prefix='1 2 3', tokenize='unicode61');
        """, """
        CREATE TABLE playlists(id INTEGER PRIMARY KEY AUTOINCREMENT, uuid TEXT NOT NULL UNIQUE, name TEXT NOT NULL, position INTEGER NOT NULL,
          created REAL NOT NULL, changed REAL NOT NULL);
        CREATE TABLE playlist_songs(entry INTEGER PRIMARY KEY AUTOINCREMENT, playlist INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
          song INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE, position INTEGER NOT NULL, added REAL NOT NULL);
        CREATE INDEX playlist_order ON playlist_songs(playlist, position);
        CREATE INDEX playlist_song ON playlist_songs(song);
        """, """
        ALTER TABLE playlists ADD COLUMN source TEXT;
        ALTER TABLE playlists ADD COLUMN sort TEXT NOT NULL DEFAULT 'order';
        ALTER TABLE playlists ADD COLUMN descending INTEGER NOT NULL DEFAULT 0;
        CREATE UNIQUE INDEX playlist_source ON playlists(source);
        """, """
        ALTER TABLE files ADD COLUMN stream INTEGER NOT NULL DEFAULT 0;
        """]

    func migrate() throws {
        let done = try rows("PRAGMA user_version") { $0.int(0) }.first ?? 0
        guard done <= Self.steps.count else { throw LibraryError.database("made by a newer version of SingBing") }
        // An older SingBing can't read what the steps below make of the library. A copy lets the person go back to it.
        let file = try rows("PRAGMA database_list") { $0.string(2) }.first ?? ""
        if done > 0, done < Self.steps.count, !file.isEmpty {
            let copy = URL(filePath: file).deletingPathExtension().path(percentEncoded: false) + "-before-\(done + 1).sqlite"
            if !FileManager.default.fileExists(atPath: copy) { try run("VACUUM INTO ?", [.text(copy)]) }
        }
        for (i, step) in Self.steps.enumerated().dropFirst(done) {
            try transaction { try script(step); try script("PRAGMA user_version=\(i + 1)") }
        }
    }
}
