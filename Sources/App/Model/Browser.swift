import Foundation
import MusicLibrary
import Observation
import Playback
import Shared

enum LibrarySection: String, Codable, CaseIterable, Hashable {
    case artists, albums, songs, genres, composers, recent, favorites, appleMusic, needsReview
    var title: String {
        switch self {
        case .artists: "Artists"; case .albums: "Albums"; case .songs: "Songs"; case .genres: "Genres"; case .composers: "Composers"
        case .recent: "Recently added"; case .favorites: "Favorites"; case .appleMusic: "Apple Music"; case .needsReview: "Needs review"
        }
    }
    static let main: [LibrarySection] = [.artists, .albums, .songs, .genres, .composers, .recent]
    static let shelves: [LibrarySection] = [.favorites, .appleMusic, .needsReview]
}

/// A place in the library. The way back is a list of them.
enum Place: Hashable {
    case section(LibrarySection), album(AlbumID), artist(String), genre(String), composer(String), playlist(PlaylistID)
}

enum BrowserContent: Equatable {
    case empty
    case headings([Heading], LibrarySection)
    case albums([Album])
    case songs([Track], QueueSource)
    /// An artist, a genre or a composer.
    case group(title: String, kind: LibrarySection, albums: [Album], songs: [Track])
    case album(Album, [Track], more: [Album], moreTitle: String)
    case playlist(Playlist, [PlaylistEntry])
}

/// Where the library page is and what it shows.
@MainActor @Observable final class Browser {
    private(set) var path: [Place] = [.section(.albums)]
    private(set) var ahead: [Place] = []
    private(set) var content = BrowserContent.empty
    /// The place that `content` belongs to. It lags behind `place` for the few milliseconds of a load.
    private(set) var shown: Place?
    private(set) var playlists: [Playlist] = []
    var selection = Set<TrackID>()
    var sort = TrackSort.title { didSet { if sort != oldValue { reload() } } }
    var isDescending = false { didSet { if isDescending != oldValue { reload() } } }
    var albumSort = AlbumSort.artist { didSet { if albumSort != oldValue { reload() } } }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private var loader: Task<Void, Never>?
    init(_ library: Library) { self.library = library }

    var place: Place { path.last ?? .section(.albums) }
    var section: LibrarySection? { path.lazy.compactMap { if case .section(let s) = $0 { s } else { nil } }.first }

    func open(_ new: Place) {
        guard new != place else { return }
        ahead = []
        if case .section = new { path = [new] } else if case .playlist = new { path = [new] } else { path.append(new) }
        selection = []
        reload()
    }
    func back() { guard path.count > 1 else { return }; ahead.append(path.removeLast()); selection = []; reload() }
    func forward() { guard let next = ahead.popLast() else { return }; path.append(next); selection = []; reload() }
    func back(to index: Int) { while path.count > index + 1 { ahead.append(path.removeLast()) }; selection = []; reload() }

    func reload() {
        loader?.cancel()
        let (place, sort, down, albumSort) = (place, sort, isDescending, albumSort)
        loader = Task { [library, content] in
            let lists = (try? await library.playlists()) ?? []
            // Nil when it is what the page shows already, so that it isn't drawn again.
            let new = await Self.changed(place, library, sort, down, albumSort, from: content)
            guard !Task.isCancelled else { return }
            if playlists != lists { playlists = lists }
            if let new { self.content = new }
            if shown != place { shown = place }
        }
    }

    @concurrent nonisolated private static func changed(_ place: Place, _ library: Library, _ sort: TrackSort, _ down: Bool, _ albumSort: AlbumSort, from old: BrowserContent) async -> BrowserContent? {
        let new = (try? await load(place, library, sort, down, albumSort)) ?? .empty
        return new == old ? nil : new
    }

    /// Away from the main thread, because it also goes through long lists.
    @concurrent nonisolated private static func load(_ place: Place, _ library: Library, _ sort: TrackSort, _ down: Bool, _ albumSort: AlbumSort) async throws -> BrowserContent {
        switch place {
        case .section(let section):
            switch section {
            case .artists: return .headings(try await library.artists(), section)
            case .genres: return .headings(try await library.genres(), section)
            case .composers: return .headings(try await library.composers(), section)
            case .albums: return .albums(try await library.albums(sort: albumSort).filter { !$0.title.isEmpty })
            case .recent: return .albums(try await library.albums(sort: .added, descending: true, limit: 120).filter { !$0.title.isEmpty })
            case .songs: return .songs(try await library.tracks(sort: sort, descending: down), QueueSource(kind: .songs, name: "Songs"))
            case .favorites: return .songs(try await library.tracks(TrackFilter(favoritesOnly: true), sort: sort, descending: down), QueueSource(kind: .songs, name: "Favorites"))
            case .appleMusic: return .songs(try await library.tracks(TrackFilter(access: .protected), sort: sort, descending: down), QueueSource(kind: .songs, name: "Apple Music"))
            case .needsReview: return .songs(try await library.tracks(sort: sort, descending: down).filter(\.needsReview), QueueSource(kind: .songs, name: "Needs review"))
            }
        case .album(let id):
            guard let album = try await library.album(id) else { return .empty }
            let songs = try await library.tracks(TrackFilter(album: id), sort: .album)
            // More by the artist first. If there is nothing, more of the genre.
            var more = try await library.albums(TrackFilter(artist: album.artist), sort: .year).filter { $0.id != id && !$0.title.isEmpty }
            var title = "More by " + album.artist
            if more.isEmpty, !album.genre.isEmpty {
                more = try await library.albums(TrackFilter(genre: album.genre), sort: .artist, limit: 24).filter { $0.id != id && !$0.title.isEmpty }
                title = "More in " + album.genre
            }
            return .album(album, songs, more: more, moreTitle: title)
        case .artist(let name):
            let filter = TrackFilter(artist: name)
            return .group(title: name, kind: .artists, albums: try await library.albums(filter, sort: .year, descending: true).filter { !$0.title.isEmpty }, songs: try await library.tracks(filter, sort: .album))
        case .genre(let name):
            let filter = TrackFilter(genre: name)
            return .group(title: name, kind: .genres, albums: try await library.albums(filter, sort: .artist).filter { !$0.title.isEmpty }, songs: try await library.tracks(filter, sort: .artist))
        case .composer(let name):
            let filter = TrackFilter(composer: name)
            return .group(title: name, kind: .composers, albums: try await library.albums(filter, sort: .artist).filter { !$0.title.isEmpty }, songs: try await library.tracks(filter, sort: .album))
        case .playlist(let id):
            guard let list = try await library.playlist(id) else { return .empty }
            return .playlist(list, try await library.entries(of: id))
        }
    }
}
