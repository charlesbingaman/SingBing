import Foundation
import Shared

/// One file as it is stored, with the corrections made in the app.
struct Source: Sendable {
    var id: Int64
    var path: String
    var access: Track.Access
    var type: String { (path as NSString).pathExtension.lowercased() }
    var seconds: Double
    var size: Int64
    var added: Date
    var cover: String?
    var tags: Tags
    var byPerson: Correction?
    var byService: Correction?
}

/// Turns what the files say into songs and albums. Knows neither files nor the database.
struct Catalog: Sendable {
    struct Song: Sendable {
        var source: Source
        var tags: Tags
        var cover: String?
        var albumKey: String?
        /// Another file with the same recording that is shown in place of this one.
        var copyOf: Int64?
    }
    struct Record: Sendable {
        var key, title, artist: String
        var year: Int?
        var genre = ""
        var tracks = 0, open = 0
        var seconds: Double = 0
        var cover: String?
        var added = Date.distantPast
        var titleSort, artistSort: String
    }
    var songs: [Song] = []
    var albums: [Record] = []

    static let various = "Various Artists"

    init(_ sources: [Source], covers: [String: String] = [:]) {
        songs = sources.map { source in
            let tags = Self.corrected(source)
            let art = source.byPerson?.cover?.value ?? source.cover ?? Self.cover(for: source.path, covers) ?? source.byService?.cover?.value
            return Song(source: source, tags: tags, cover: art)
        }
        spellGuessesLikeTags()
        decideAlbumArtists()
        findCopies()
        collectAlbums()
    }

    // MARK: Details

    private static func corrected(_ s: Source) -> Tags {
        var t = s.tags
        // A service fills what the file leaves open or only its name suggests. A person's word always counts.
        func pick<V>(_ own: V?, _ path: KeyPath<Correction, V?>, guess: Tags.Guess? = nil) -> V? {
            if let value = s.byPerson?[keyPath: path] { return value }
            let isGuess = guess.map { t.guessed.contains($0) } ?? false
            return isGuess ? s.byService?[keyPath: path] ?? own : own ?? s.byService?[keyPath: path]
        }
        let sorted = (t.title, t.artist, t.album)
        t.title = pick(t.title, \.title, guess: .title)
        t.artist = pick(t.artist, \.artist, guess: .artist)
        t.album = pick(t.album, \.album, guess: .album)
        t.albumArtist = pick(t.albumArtist, \.albumArtist, guess: .albumArtist)
        t.composer = pick(t.composer, \.composer)
        t.genre = pick(t.genre, \.genre)
        t.year = pick(t.year, \.year)
        t.number = pick(t.number, \.number, guess: .number)
        t.disc = pick(t.disc, \.disc)
        // The names for sorting belong to the old names.
        if t.title != sorted.0 { t.titleSort = nil }
        if t.artist != sorted.1 { t.artistSort = nil }
        if t.album != sorted.2 { t.albumSort = nil }
        // "Lanternland [Disc 2]" and "Lanternland [Disc 1]" are one album.
        // The quick looks before each pattern matter: patterns over every song took most of a rebuild.
        if let album = t.album, let end = album.last, end == "]" || end == ")" || end.isNumber, Self.mentions(album, "dis", "cd"),
           let match = album.wholeMatch(of: /(.+?)\s*(?:[\[(]\s*(?i:disc|disk|cd)\s*(\d{1,2})\s*[\])]|[,\-]?\s+(?i:disc|disk|cd)\s*(\d{1,2}))/) {
            t.album = String(match.1)
            t.albumSort = nil
            t.disc = (match.2 ?? match.3).flatMap { Int($0) } ?? t.disc
        }
        // "Moa Nui (AAC)" is Moa Nui.
        if let album = t.album, let end = album.last, end == "]" || end == ")", Self.mentions(album, "aac", "mp3", "lac", "aif", "wav", "lossless"),
           let match = album.wholeMatch(of: /(.+?)\s*[\[(](?i:aac|mp3|alac|flac|aiff?|wav|lossless)[\])]/) {
            t.album = String(match.1)
            t.albumSort = nil
        }
        if let a = t.albumArtist, ["various", "various artists", "va", "verschiedene interpreten", "verschiedene"].contains(Folding.key(a)) { t.albumArtist = various }
        return t
    }

    private static func mentions(_ text: String, _ parts: String...) -> Bool {
        let low = text.lowercased()
        return parts.contains { low.utf8.firstRange(of: $0.utf8) != nil }
    }

    /// A folder's picture also counts for the disc folders inside it.
    private static func cover(for path: String, _ covers: [String: String]) -> String? {
        let folder = FoundFile.folder(of: path)
        if let own = covers[folder] { return own }
        let name = (folder as NSString).lastPathComponent
        guard mentions(name, "dis", "cd"), name.wholeMatch(of: /(?i)(?:disc|disk|cd)\s*\d+.*/) != nil else { return nil }
        return covers[FoundFile.folder(of: folder)]
    }

    // MARK: Albums

    /// A folder can't be called "AB/CD". Where the same name stands in a tag, that spelling counts.
    private mutating func spellGuessesLikeTags() {
        var spellings: [String: [String: Int]] = [:]
        for s in songs {
            for (name, kind) in [(s.tags.artist, Tags.Guess.artist), (s.tags.albumArtist, .albumArtist)] {
                if let name, !s.source.tags.guessed.contains(kind) { spellings[Folding.key(name), default: [:]][name, default: 0] += 1 }
            }
        }
        func spelled(_ name: String?) -> String? {
            name.map { n in spellings[Folding.key(n)]?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? n }
        }
        for i in songs.indices {
            if songs[i].source.tags.guessed.contains(.artist) { songs[i].tags.artist = spelled(songs[i].tags.artist) }
            if songs[i].source.tags.guessed.contains(.albumArtist) { songs[i].tags.albumArtist = spelled(songs[i].tags.albumArtist) }
        }
    }

    private mutating func decideAlbumArtists() {
        let groups = Dictionary(grouping: songs.indices.filter { songs[$0].tags.album != nil }) { i in
            FoundFile.folder(of: songs[i].source.path) + "\n" + Folding.key(songs[i].tags.album!)
        }
        var nameless: [[Int]] = [], artists: [String: Set<String>] = [:]
        for group in groups.values {
            let named = group.compactMap { songs[$0].tags.albumArtist }
            let artist: String
            if let most = Self.mostCommon(named) {
                artist = most
            } else if group.contains(where: { songs[$0].tags.compilation == true }) {
                artist = Self.various
            } else {
                let main = group.compactMap { songs[$0].tags.artist.map(Self.mainArtist) }
                let most = Self.mostCommon(main)
                let share = most.map { m in main.count { Folding.key($0) == Folding.key(m) } } ?? 0
                artist = most.map { share * 2 > main.count ? $0 : Self.various } ?? "Unknown Artist"
            }
            // Lossless downloads under "Compilations" name nobody at all. Another copy of the album may know.
            if named.isEmpty, group.allSatisfy({ songs[$0].tags.artist == nil }) { nameless.append(group) }
            else if artist != Self.various { artists[Folding.key(songs[group[0]].tags.album!), default: []].insert(artist) }
            for i in group where songs[i].tags.albumArtist == nil { songs[i].tags.albumArtist = artist }
        }
        for group in nameless {
            guard let known = artists[Folding.key(songs[group[0]].tags.album!)], known.count == 1, let artist = known.first else { continue }
            for i in group { (songs[i].tags.albumArtist, songs[i].tags.artist) = (artist, artist) }
        }
        for i in songs.indices {
            guard let album = songs[i].tags.album, let artist = songs[i].tags.albumArtist else { continue }
            songs[i].albumKey = AlbumID(artist: artist, album: album).value
        }
    }

    static func mainArtist(_ name: String) -> String {
        guard mentions(name, "ft", "feat") else { return name }
        return name.firstMatch(of: /(?i)\s*[\[(]?\s*\b(?:feat\.?|ft\.?|featuring)\s/).map { String(name[..<$0.range.lowerBound]) }?.nonEmpty ?? name
    }

    private static func mostCommon(_ names: [String]) -> String? {
        let counts = Dictionary(grouping: names, by: Folding.key)
        guard let best = counts.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { return nil }
        return Dictionary(grouping: best.value, by: { $0 }).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
    }

    /// The same song twice in one album, such as AIFF and AAC: the better playable file is shown.
    private mutating func findCopies() {
        let groups = Dictionary(grouping: songs.indices.filter { songs[$0].albumKey != nil }) { i in
            songs[i].albumKey! + "\n\(songs[i].tags.disc ?? 1)\n" + Folding.key(songs[i].tags.title ?? "")
        }
        for group in groups.values where group.count > 1 {
            var shown: [Int] = []
            for i in group.sorted(by: { rank(songs[$0]) < rank(songs[$1]) }) {
                if let first = shown.first(where: { isCopy(songs[i], of: songs[$0]) }) { songs[i].copyOf = songs[first].source.id } else { shown.append(i) }
            }
        }
        // The Music app names a second download "Toes 1". Only where place and length agree as well, as "Part 1" is a title.
        let places = Dictionary(grouping: songs.indices.filter { songs[$0].albumKey != nil && songs[$0].tags.number != nil && songs[$0].copyOf == nil }) { i in
            songs[i].albumKey! + "\n\(songs[i].tags.disc ?? 1)\n\(songs[i].tags.number!)"
        }
        for group in places.values where group.count > 1 {
            func base(_ i: Int) -> String {
                let title = songs[i].tags.title ?? ""
                guard songs[i].source.tags.guessed.contains(.title), let match = title.wholeMatch(of: /(.+) [1-9]/) else { return title }
                return String(match.1)
            }
            var shown: [Int] = []
            for i in group.sorted(by: { rank(songs[$0]) < rank(songs[$1]) }) {
                if let first = shown.first(where: { Folding.key(base($0)) == Folding.key(base(i)) && abs(songs[$0].source.seconds - songs[i].source.seconds) < 1 }) {
                    songs[i].copyOf = songs[first].source.id
                    songs[first].tags.title = base(first)
                    // Whatever pointed at this one now points at the one that is shown.
                    for j in songs.indices where songs[j].copyOf == songs[i].source.id { songs[j].copyOf = songs[first].source.id }
                } else { shown.append(i) }
            }
        }
    }

    private func isCopy(_ a: Song, of b: Song) -> Bool {
        if let x = a.tags.number, let y = b.tags.number, x != y { return false }
        // Files without a readable length are compared by name and number alone.
        return a.source.seconds == 0 || b.source.seconds == 0 || abs(a.source.seconds - b.source.seconds) < 3
    }

    private func rank(_ s: Song) -> (Int, Int, Int64, Int64) {
        let lossless = ["aif", "aiff", "aifc", "wav", "wave", "flac", "alac", "caf"].contains(s.source.type)
        // macOS gives the key to a .movpkg package only to Apple's Music app, so the .m4p next to it goes first.
        let state = switch s.source.access { case .open: 0; case .protected: s.source.type == "movpkg" ? 2 : 1; case .unsupported: 3 }
        return (state, lossless ? 0 : 1, -s.source.size, s.source.id)
    }

    private mutating func collectAlbums() {
        // The shown file may be the one without tags. Its copy lends what it knows.
        var copies: [Int64: [Int]] = [:]
        for i in songs.indices { if let id = songs[i].copyOf { copies[id, default: []].append(i) } }
        for i in songs.indices {
            for c in copies[songs[i].source.id] ?? [] {
                let other = songs[c]
                songs[i].cover = songs[i].cover ?? other.cover
                songs[i].tags.composer = songs[i].tags.composer ?? other.tags.composer
                songs[i].tags.genre = songs[i].tags.genre ?? other.tags.genre
                songs[i].tags.year = songs[i].tags.year ?? other.tags.year
                songs[i].tags.bpm = songs[i].tags.bpm ?? other.tags.bpm
                songs[i].tags.recordingMBID = songs[i].tags.recordingMBID ?? other.tags.recordingMBID
                songs[i].tags.releaseMBID = songs[i].tags.releaseMBID ?? other.tags.releaseMBID
            }
        }
        let groups = Dictionary(grouping: songs.indices.filter { songs[$0].albumKey != nil && songs[$0].copyOf == nil }) { songs[$0].albumKey! }
        for (key, group) in groups {
            let title = Self.mostCommon(group.compactMap { songs[$0].tags.album }) ?? ""
            let artist = Self.mostCommon(group.compactMap { songs[$0].tags.albumArtist }) ?? "Unknown Artist"
            let art = Dictionary(grouping: group.compactMap { songs[$0].cover }) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
            var album = Record(key: key, title: title, artist: artist, titleSort: Folding.sortKey(title), artistSort: Folding.sortKey(artist))
            album.year = group.compactMap { songs[$0].tags.year }.max()
            album.genre = Self.mostCommon(group.compactMap { songs[$0].tags.genre.flatMap { Self.split($0).first } }) ?? ""
            album.tracks = group.count
            album.open = group.count { songs[$0].source.access == .open }
            album.seconds = group.reduce(0) { $0 + songs[$1].source.seconds }
            album.cover = art
            album.added = group.map { songs[$0].source.added }.max() ?? .distantPast
            albums.append(album)
            for i in group where songs[i].cover == nil { songs[i].cover = art }
        }
    }

    /// "Lennon; McCartney" are two. "Hip-Hop/Rap" is one genre, but "Lennon/McCartney" are two people.
    static func split(_ text: String, people: Bool = false) -> [String] {
        var seen: Set<String> = []
        return text.split { $0 == ";" || (people && $0 == "/") }.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert(Folding.key($0)).inserted }
    }
}
