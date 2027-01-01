// Finds the songs in the music folder, reads their tags and keeps the lists.
// `Library` is the way in. Everything else in this module works for it.
import Foundation
import Shared

public struct Album: Identifiable, Hashable, Sendable {
    public var title: String
    public var artist: String
    public var year: Int?
    public var genre = ""
    public var trackCount = 0
    /// Less than `trackCount` when some songs are protected or can't be decoded.
    public var openCount = 0
    public var seconds: Double = 0
    public var cover: CoverID?
    public var added = Date.distantPast
    /// Under which letter it is filed, "#" for everything else.
    public var section = "#"
    public var id: AlbumID { AlbumID(artist: artist, album: title) }
}

/// An artist, a genre or a composer with how much is filed under it.
public struct Heading: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var trackCount: Int
    public var albumCount: Int
    public var cover: CoverID?
    public var section: String
}

/// Where a song came from. An Apple Music download is locked, everything else is a file of one's own.
public enum TrackOrigin: String, Codable, Sendable, CaseIterable {
    case all, local, appleMusic
    public func includes(_ track: Track) -> Bool {
        switch self { case .all: true; case .local: track.access != .protected; case .appleMusic: track.access == .protected }
    }
    /// For the files of the library, or nil when every file counts.
    var condition: String? {
        switch self { case .all: nil; case .local: "f.access <> 'protected'"; case .appleMusic: "f.access = 'protected'" }
    }
}

/// Limits what a list shows. Everything set has to match.
public struct TrackFilter: Hashable, Sendable {
    public var genre: String?
    /// Matches the album's artist as well as the song's.
    public var artist: String?
    public var composer: String?
    public var album: AlbumID?
    public var access: Track.Access?
    public var favoritesOnly: Bool
    public var origin: TrackOrigin
    public init(genre: String? = nil, artist: String? = nil, composer: String? = nil, album: AlbumID? = nil,
                access: Track.Access? = nil, favoritesOnly: Bool = false, origin: TrackOrigin = .all) {
        (self.genre, self.artist, self.composer, self.album) = (genre, artist, composer, album)
        (self.access, self.favoritesOnly, self.origin) = (access, favoritesOnly, origin)
    }
    public static let everything = TrackFilter()
}

public enum TrackSort: String, Codable, Sendable, CaseIterable {
    case title, artist, album, genre, year, length, added, plays, lastPlayed
}

public enum AlbumSort: String, Codable, Sendable, CaseIterable {
    case title, artist, year, added
}

public struct SearchResults: Sendable {
    public var tracks: [Track] = []
    public var albums: [Album] = []
    public var artists: [Heading] = []
    public var composers: [Heading] = []
    public var genres: [Heading] = []
    public var playlists: [Playlist] = []
    public var isEmpty: Bool { playlists.isEmpty && tracks.isEmpty && albums.isEmpty && artists.isEmpty && composers.isEmpty && genres.isEmpty }
}

/// What the library knows about a song beyond `Track`.
public struct TrackDetails: Hashable, Sendable {
    public var plays = 0
    public var lastPlayed: Date?
    public var isFavorite = false
    /// For exact lookups at MusicBrainz, when the file has them.
    public var recordingMBID: String?
    public var releaseMBID: String?
}

public struct ScanSummary: Hashable, Sendable {
    public var added = 0, changed = 0, moved = 0, missing = 0, unchanged = 0
    /// Folders and files that could not be read. What was known about their songs stays.
    public var unreadable: [String] = []
    public var altered: Bool { added + changed + moved + missing > 0 }
}

public enum LibraryChange: Sendable, Equatable {
    case reading(done: Int, total: Int)
    /// The lists may differ from before. Ask again for what is on screen.
    case updated
    /// The folder is gone, such as on a disk that was removed. The library stays as it was.
    case folderUnavailable
}

public enum LibraryError: Error, Equatable {
    case folderUnavailable
    case noFolder
    case insideMusic
    case noPlaylist
    /// It came from the Music app, and is only shown here.
    case readOnlyPlaylist
    /// None of the songs is a file of the person's own.
    case onlyAppleMusic
    case database(String)
}
