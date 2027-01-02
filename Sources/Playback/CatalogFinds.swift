import Foundation
import Shared

/// Where a picture of Apple's catalog is, for a row and for a page.
public struct CatalogPicture: Hashable, Codable, Sendable {
    public let small, large: URL
    public init(small: URL, large: URL) { (self.small, self.large) = (small, large) }
}

/// A song of Apple's catalog with everything that a list shows.
public struct CatalogTrack: Hashable, Codable, Sendable, Identifiable {
    public let song: CatalogSong
    public var id: String { song.id }
    public var albumArtist = "", genre = "", composer = ""
    public var year, number, disc: Int?
    public var isExplicit = false
    /// Some songs are in the catalog but can't be played, in this country or not any more.
    public var canPlay = true
    public var picture: CatalogPicture?
    public init(_ song: CatalogSong) { self.song = song }
}

public struct CatalogAlbum: Hashable, Codable, Sendable, Identifiable {
    /// Empty if only one of its songs is known so far. Then `song` leads to it.
    public var id: String
    public var title, artist: String
    public var year: Int?
    public var count = 0
    public var isExplicit = false, isSingle = false
    public var picture: CatalogPicture?
    public var song: String?
    public init(id: String, title: String, artist: String) { (self.id, self.title, self.artist) = (id, title, artist) }
    public init(of track: CatalogTrack) {
        self.init(id: "", title: track.song.album, artist: track.albumArtist.isEmpty ? track.song.artist : track.albumArtist)
        (year, picture, song) = (track.year, track.picture, track.id)
    }
}

public struct CatalogArtist: Hashable, Codable, Sendable, Identifiable {
    /// Empty if only one of the songs is known so far. Then `song` leads to the artist.
    public var id: String
    public var name: String
    public var picture: CatalogPicture?
    public var song: String?
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
    public init(of track: CatalogTrack) { self.init(id: "", name: track.song.artist); song = track.id }
}

public struct CatalogList: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var curator = "", about = ""
    public var picture: CatalogPicture?
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

public enum CatalogKind: String, CaseIterable, Codable, Sendable { case songs, albums, artists, lists }

public enum CatalogHit: Hashable, Sendable, Identifiable {
    case song(CatalogTrack), album(CatalogAlbum), artist(CatalogArtist), list(CatalogList)
    /// Apple gives each kind numbers of its own.
    public var id: String {
        switch self { case .song(let one): "song " + one.id; case .album(let one): "album " + one.id; case .artist(let one): "artist " + one.id; case .list(let one): "list " + one.id }
    }
    public var kind: CatalogKind { switch self { case .song: .songs; case .album: .albums; case .artist: .artists; case .list: .lists } }
}

/// What Apple's catalog has for some words, each kind in Apple's own order.
public struct CatalogFinds: Equatable, Sendable {
    public var best: CatalogHit?
    public var songs: [CatalogTrack] = [], albums: [CatalogAlbum] = [], artists: [CatalogArtist] = [], lists: [CatalogList] = []
    public init() {}
    public var isEmpty: Bool { best == nil && songs.isEmpty && albums.isEmpty && artists.isEmpty && lists.isEmpty }

    /// A few of them for a short list: the best one first, then songs, an album and an artist, and playlists where one of these is missing.
    /// - Parameter isHere: what the person has already and sees elsewhere.
    public func brief(_ count: Int = 6, leavingOut isHere: (CatalogHit) -> Bool) -> [CatalogHit] {
        var seen = Set<String>()
        func some(_ hits: [CatalogHit], _ most: Int) -> [CatalogHit] { Array(hits.filter { !seen.contains($0.id) && !isHere($0) }.prefix(most)) }
        func take(_ hits: [CatalogHit], _ most: Int) -> [CatalogHit] {
            let new = some(hits, most)
            seen.formUnion(new.map(\.id))
            return new
        }
        var all = take(best.map { [$0] } ?? [], 1)
        all += take(songs.map(CatalogHit.song), 3)
        all += take(albums.map(CatalogHit.album), 1)
        all += take(artists.map(CatalogHit.artist), 1)
        all += take(lists.map(CatalogHit.list), max(0, count - all.count))
        return Array(all.prefix(count))
    }

    /// The next part of a long list.
    public mutating func append(_ more: CatalogFinds) {
        func add<One: Identifiable>(_ new: [One], to old: inout [One]) { let known = Set(old.map(\.id)); old += new.filter { !known.contains($0.id) } }
        add(more.songs, to: &songs); add(more.albums, to: &albums); add(more.artists, to: &artists); add(more.lists, to: &lists)
    }
    public func count(_ kind: CatalogKind) -> Int { switch kind { case .songs: songs.count; case .albums: albums.count; case .artists: artists.count; case .lists: lists.count } }
}

public struct CatalogAlbumPage: Equatable, Sendable {
    public var album: CatalogAlbum, artist: CatalogArtist?, songs: [CatalogTrack]
    public init(album: CatalogAlbum, artist: CatalogArtist?, songs: [CatalogTrack]) { (self.album, self.artist, self.songs) = (album, artist, songs) }
}
public struct CatalogArtistPage: Equatable, Sendable {
    public var artist: CatalogArtist, top: [CatalogTrack], albums: [CatalogAlbum], singles: [CatalogAlbum]
    /// There are more albums or singles than these.
    public var hasMore = false
    public init(artist: CatalogArtist, top: [CatalogTrack], albums: [CatalogAlbum], singles: [CatalogAlbum]) { (self.artist, self.top, self.albums, self.singles) = (artist, top, albums, singles) }
}
public struct CatalogListPage: Equatable, Sendable {
    public var list: CatalogList, songs: [CatalogTrack]
    public init(list: CatalogList, songs: [CatalogTrack]) { (self.list, self.songs) = (list, songs) }
}

public enum CatalogPermission: Sendable {
    case allowed, notAsked, refused
    /// This build of the app can't ask, as in tests.
    case impossible
}

public enum CatalogTrouble: Error, Equatable {
    case offline, notAllowed, notFound
    /// An error on Apple's side, or asked too often.
    case noAnswer

    public init(_ error: any Error) {
        if let known = error as? CatalogTrouble { self = known; return }
        // The reason may lie inside of another error.
        var next: NSError? = error as NSError
        for _ in 0..<5 {
            guard let one = next else { break }
            if one.domain == NSURLErrorDomain, Self.noInternet.contains(one.code) { self = .offline; return }
            next = one.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self = .noAnswer
    }
    private static let noInternet: Set<Int> = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                                            NSURLErrorDNSLookupFailed, NSURLErrorTimedOut, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff]
}

/// Apple's whole catalog, for reading. Tests put a pretend one here.
@MainActor public protocol CatalogSearching: AnyObject {
    /// Never makes macOS ask.
    var permission: CatalogPermission { get }
    /// macOS asks the person, once.
    func askPermission() async -> CatalogPermission
    /// Whether the person has a subscription. Searching works without one.
    func canPlay() async throws -> Bool
    /// - Parameter limit: at most 25.
    func finds(for words: String, _ kinds: Set<CatalogKind>, from offset: Int, limit: Int) async throws -> CatalogFinds
    func page(of album: CatalogAlbum) async throws -> CatalogAlbumPage
    /// - Parameter whole: every album and single. Somebody with many takes seconds, so the first ones come without it.
    func page(of artist: CatalogArtist, whole: Bool) async throws -> CatalogArtistPage
    func page(of list: CatalogList) async throws -> CatalogListPage
    /// These tracks are exactly these songs, so the player doesn't have to look for them by name.
    func know(_ songs: [TrackID: CatalogSong])
    /// The song that a track was found to be, if it was looked for before.
    func known(_ track: TrackID) -> CatalogSong?
}

/// Which songs of the catalog are in the music folder, as files of the person's own or as downloads.
public struct OwnedSongs: Sendable {
    private var byTitle: [String: [Track]] = [:]
    private var albums: [String: Int] = [:]
    public init() {}
    public init(_ tracks: some Sequence<Track>) {
        for track in tracks where !track.isStream && track.access != .unsupported {
            byTitle[Self.title(track.title), default: []].append(track)
            if !track.album.isEmpty { albums[Self.album(track.album, track.shownAlbumArtist), default: 0] += 1 }
        }
    }
    /// The same song on the same album. Another recording, or the song on another album, doesn't count.
    public func track(for song: CatalogSong) -> Track? {
        byTitle[Self.title(song.title)]?.compactMap { track in
            CatalogMatch.isSameAlbum(song, track) ? CatalogMatch.score(song, track).map { (track, $0) } : nil
        }.min { ($0.1, $0.0.access == .open ? 0 : 1) < ($1.1, $1.0.access == .open ? 0 : 1) }?.0
    }
    /// With all its songs. An album that is here in part is still worth showing.
    public func has(_ album: CatalogAlbum) -> Bool { (albums[Self.album(album.title, album.artist)] ?? 0) >= max(album.count, 1) }

    // A title taken from a file's name can be cut off after 22 letters or more.
    private static func title(_ text: String) -> String { String(CatalogMatch.key(text).prefix(22)) }
    private static func album(_ title: String, _ artist: String) -> String { CatalogMatch.key(title) + "/" + CatalogMatch.key(artist) }
}
