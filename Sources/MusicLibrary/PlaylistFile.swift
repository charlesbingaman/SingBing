import Foundation
import Shared

/// Playlists in a file that another player has saved: a library or a playlist exported as XML by Apple's Music app, or M3U.
/// The file names songs. Which of them are here is for `Library.match` to say.
public struct PlaylistFile: Sendable {
    public struct Song: Hashable, Sendable {
        /// Title and artist in one, when `isLabel`.
        public var title: String
        public var artist = ""
        public var albumArtist = ""
        public var album = ""
        public var seconds: Double = 0
        var composer = "", genre = ""
        var year, number, disc: Int?
        var isCompilation = false
        var added: Date?
        /// Apple's catalog can be asked for it, so it doesn't need a file.
        var canStream = false
        /// Where the file was for the other player.
        var path: String?
        /// M3U has "Title - Artist" from some players and "Artist - Title" from others.
        var isLabel = false
        public init(title: String, artist: String = "", albumArtist: String = "", album: String = "", seconds: Double = 0) {
            (self.title, self.artist, self.albumArtist, self.album, self.seconds) = (title, artist, albumArtist, album, seconds)
        }
        init(title: String, seconds: Double = 0, isLabel: Bool) { (self.title, self.seconds, self.isLabel) = (title, seconds, isLabel) }
        /// One that Apple Music itself named.
        public static func streamed(title: String, artist: String, album: String, seconds: Double, genre: String = "", year: Int? = nil, isVideo: Bool = false) -> Song {
            func line(_ text: String) -> String { SafeText.line(text) ?? "" }
            var song = Song(title: line(title), artist: line(artist), album: line(album), seconds: seconds.isFinite ? max(0, seconds) : 0)
            (song.genre, song.year, song.canStream) = (line(genre), year, !isVideo && !song.title.isEmpty && !song.artist.isEmpty)
            return song
        }
        public var shown: String { artist.isEmpty ? title : title + " · " + artist }
    }
    public struct List: Hashable, Sendable {
        public var name: String
        public var songs: [Song]
        /// One that fills itself in the Music app. Here it stays as it was when the file was saved.
        public var isSmart = false
        /// Made by the Music app itself, such as Purchased.
        public var isBuiltIn = false
        /// What the Music app knows it by, also in its next file. Nil for a playlist of another player.
        public var key: String?

        /// A list that Apple Music gave without a file. Its name for a playlist may differ from the one in a file, so the
        /// playlist that is here is found by its name as well, if only one is called that.
        /// - Parameter known: the playlists that are here already.
        public init(id: String, name: String, songs: [Song], isOnlyOfItsName: Bool, known: [Playlist]) {
            self.name = SafeText.line(name, limit: 200) ?? "Playlist"
            self.songs = songs
            // A file writes the same number in hexadecimal.
            let number = (UInt64(id) ?? Int64(id).map { UInt64(bitPattern: $0) }).map { String(format: "id %016llX", $0) }
            let keys = Set(known.compactMap(\.key)), names = known.filter { $0.isAppleMusic && $0.name == self.name }
            key = if let number, keys.contains(number) { number } else if isOnlyOfItsName, names.count == 1 { names[0].key } else { number ?? "id " + id }
        }
        init(name: String, songs: [Song], isSmart: Bool = false, isBuiltIn: Bool = false, key: String? = nil) {
            (self.name, self.songs, self.isSmart, self.isBuiltIn, self.key) = (name, songs, isSmart, isBuiltIn, key)
        }
    }
    public enum Problem: Error { case unreadable, noPlaylists }

    public let lists: [List]

    /// A library of 100,000 songs is about 150 MB.
    private static let limit = 512 << 20

    public init(_ url: URL) throws {
        guard let data = try? SafeFile.read(url, limit: Self.limit) else { throw Problem.unreadable }
        let name = url.deletingPathExtension().lastPathComponent
        let found = ["m3u", "m3u8"].contains(url.pathExtension.lowercased()) ? Self.m3u(data, name) : try Self.exported(data, name)
        lists = found.filter { !$0.songs.isEmpty }
        if lists.isEmpty { throw Problem.noPlaylists }
    }

    // MARK: The Music app

    private static func exported(_ data: Data, _ fallback: String) throws -> [List] {
        func read(_ data: Data) -> [String: Any]? { (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] }
        // The Music app copies control characters from tags into its file, which XML doesn't allow.
        guard let all = read(data) ?? read(withoutControls(data)), let playlists = all["Playlists"] as? [[String: Any]] else { throw Problem.unreadable }
        var songs: [Int: Song] = [:]
        for case let track as [String: Any] in (all["Tracks"] as? [String: Any] ?? [:]).values {
            guard let id = track["Track ID"] as? Int, let title = SafeText.line(track["Name"] as? String) else { continue }
            func text(_ key: String) -> String { SafeText.line(track[key] as? String) ?? "" }
            var song = Song(title: title, artist: text("Artist"), albumArtist: text("Album Artist"), album: text("Album"))
            song.seconds = Double(max(0, track["Total Time"] as? Int ?? 0)) / 1000
            song.path = (track["Location"] as? String).flatMap(path)
            (song.composer, song.genre) = (text("Composer"), text("Genre"))
            (song.year, song.number, song.disc) = (track["Year"] as? Int, track["Track Number"] as? Int, track["Disc Number"] as? Int)
            song.isCompilation = track["Compilation"] as? Bool == true
            song.added = track["Date Added"] as? Date
            // Without an artist nobody can tell which song it is.
            song.canStream = !song.artist.isEmpty && !otherKinds.contains { track[$0] as? Bool == true }
            songs[id] = song
        }
        return playlists.compactMap { list in
            // The whole library, folders and what the Music app itself hides. A folder repeats the songs of its playlists.
            if list["Master"] as? Bool == true || list["Folder"] as? Bool == true || list["Visible"] as? Bool == false { return nil }
            let kind = list["Distinguished Kind"] as? Int ?? 0
            if wholeKinds.contains(where: { list[$0] as? Bool == true }) { return nil }
            let items = (list["Playlist Items"] as? [[String: Any]] ?? []).compactMap { ($0["Track ID"] as? Int).flatMap { songs[$0] } }
            let name = SafeText.line(list["Name"] as? String, limit: 200) ?? fallback
            return List(name: name, songs: items, isSmart: list["Smart Info"] != nil, isBuiltIn: kind != 0,
                        key: SafeText.line(list["Playlist Persistent ID"] as? String, limit: 64).map { "id " + $0 } ?? "name " + name)
        }
    }

    /// The file marks lists that hold everything of a kind with one of these.
    private static let wholeKinds = ["Music", "Movies", "TV Shows", "Podcasts", "Audiobooks", "Books"]

    /// What isn't a song.
    private static let otherKinds = ["Has Video", "Music Video", "Movie", "TV Show", "Podcast", "Audiobook"]

    private static func withoutControls(_ data: Data) -> Data {
        func isBad(_ n: Int) -> Bool { n < 32 && n != 9 && n != 10 && n != 13 || n == 0xFFFE || n == 0xFFFF }
        let bytes = [UInt8](data)
        var out = Data(capacity: bytes.count), i = 0
        while i < bytes.count {
            let c = bytes[i]
            // "&#3;" and "&#x3;"
            if c == 0x26, i + 2 < bytes.count, bytes[i + 1] == 0x23, let end = bytes[i..<min(i + 12, bytes.count)].firstIndex(of: 0x3B) {
                let number = String(decoding: bytes[(i + 2)..<end], as: UTF8.self).lowercased()
                if let n = number.hasPrefix("x") ? Int(number.dropFirst(), radix: 16) : Int(number), isBad(n) { i = end + 1; continue }
            }
            if !isBad(Int(c)) { out.append(c) }
            i += 1
        }
        return out
    }

    // MARK: M3U

    private static func m3u(_ data: Data, _ fallback: String) -> [List] {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        var list = List(name: SafeText.line(fallback, limit: 200) ?? "Playlist", songs: [])
        var next: Song?
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if line.isEmpty { continue }
            if line.hasPrefix("#PLAYLIST:") { list.name = SafeText.line(String(line.dropFirst(10)), limit: 200) ?? list.name; continue }
            if line.hasPrefix("#EXTINF:") {
                let parts = line.dropFirst(8).split(separator: ",", maxSplits: 1)
                guard parts.count == 2, let label = SafeText.line(String(parts[1])) else { continue }
                next = Song(title: label, seconds: max(0, Double(parts[0].prefix { $0.isNumber || $0 == "." }) ?? 0), isLabel: true)
                continue
            }
            if line.hasPrefix("#") { continue }
            let path = path(line), name = (path ?? line).split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? line
            var song = next ?? Song(title: SafeText.line((name as NSString).deletingPathExtension) ?? name, isLabel: true)
            song.path = path
            list.songs.append(song)
            next = nil
        }
        return [list]
    }

    /// Only for comparing with the songs that are known. Nothing is opened there.
    private static func path(_ text: String) -> String? {
        if text.contains("://") { return URL(string: text).flatMap { $0.isFileURL ? $0.path(percentEncoded: false) : nil } }
        return text.contains("/") ? text : text.replacingOccurrences(of: "\\", with: "/")
    }
}
