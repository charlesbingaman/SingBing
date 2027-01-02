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
enum Place: Hashable, Codable {
    case section(LibrarySection), album(AlbumID), artist(String), genre(String), composer(String), playlist(PlaylistID)
    /// The page with all playlists. Each of them lies under it.
    case playlists
    /// In Apple's catalog, and not in the library.
    case apple(ApplePlace)
    var isApple: Bool { if case .apple = self { true } else { false } }
    /// It belongs to the page called Playlists, and not to the library.
    var isList: Bool { switch self { case .playlist, .playlists: true; default: false } }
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
    /// The page takes them from `Browser.playlists`.
    case playlists
    /// The page asks Apple itself.
    case apple(ApplePlace)
}

/// Where somebody is or was: one of the three pages, and the way in the library under it.
struct Stand: Equatable { var page: Page; var path: [Place] }

/// Where the library page is and what it shows, and the way there.
@MainActor @Observable final class Browser {
    private(set) var stand: Stand
    private(set) var behind: [Stand] = []
    private(set) var ahead: [Stand] = []
    /// From a section to what is open in it, for the crumbs.
    var path: [Place] { stand.path }
    var page: Page { get { stand.page } set { move { stand.page = newValue } } }
    private(set) var content = BrowserContent.empty
    /// The place that `content` belongs to. It lags behind `place` for the few milliseconds of a load.
    private(set) var shown: Place?
    private(set) var playlists: [Playlist] = []
    var selection = Set<TrackID>()
    var sort: TrackSort { didSet { if sort != oldValue { reload() } } }
    var isDescending: Bool { didSet { if isDescending != oldValue { reload() } } }
    /// Kept in the settings. The app hands it on.
    var origin: TrackOrigin { didSet { if origin != oldValue { selection = []; reload() } } }
    var albumSort: AlbumSort { didSet { if albumSort != oldValue { reload() } } }

    /// Of the page with all playlists, which sorts them itself.
    var listSort: PlaylistsSort

    @ObservationIgnored private let library: Library
    @ObservationIgnored private var loader: Task<Void, Never>?
    init(_ library: Library, origin: TrackOrigin = .all, last: LastPlace = LastPlace(), start: Page? = nil) {
        (self.library, self.origin) = (library, origin)
        let page = start ?? last.page
        var path = last.path.isEmpty ? [.section(.albums)] : last.path
        // Once a playlist had nothing above it.
        if case .playlist = path[0] { path.insert(.playlists, at: 0) }
        // Somebody who starts with Playlists sees all of them. Otherwise it goes on in the one that was open.
        if page == .playlists, start != nil || path.last?.isList != true { path = [.playlists] }
        if page == .library, path.last?.isList == true { path = [.section(.albums)] }
        stand = Stand(page: page, path: path)
        // After a restart Back still leads out of what was open.
        behind = (1..<path.count).map { Stand(page: path[$0 - 1].isList ? .playlists : .library, path: Array(path.prefix($0))) }
        (sort, isDescending, albumSort) = (last.sort, last.isDescending, last.albumSort)
        listSort = last.listSort ?? .name
    }

    var place: Place { path.last ?? .section(.albums) }
    var openPlaylist: PlaylistID? { if case .playlist(let id) = place { id } else { nil } }
    var section: LibrarySection? { path.lazy.compactMap { if case .section(let s) = $0 { s } else { nil } }.first }

    func open(_ new: Place) {
        guard new != place else { return }
        move { stand.path = Self.way(to: new) ?? path + [new] }
    }
    /// From the top, for what always lies at the same place. Nil for what is opened from anywhere.
    private static func way(to new: Place) -> [Place]? {
        switch new { case .section, .playlists: [new]; case .playlist: [.playlists, new]; default: nil }
    }
    /// The app opens it by itself, in place of what was there, so Back doesn't lead there again.
    func replace(with new: Place) {
        guard new != place else { return }
        isMoving = true
        defer { isMoving = false }
        stand.path = Self.way(to: new) ?? [new]
        arrive()
    }
    func back() { if let last = behind.popLast() { ahead.append(stand); go(last) } }
    func forward() { if let next = ahead.popLast() { behind.append(stand); go(next) } }
    func back(to index: Int) {
        move {
            stand.path = Array(path.prefix(index + 1))
            stand.page = place.isList ? .playlists : .library
        }
    }
    /// A playlist that is gone is no longer on the way.
    func forget(_ place: Place) {
        behind.removeAll { $0.path.contains(place) }
        ahead.removeAll { $0.path.contains(place) }
    }

    @ObservationIgnored private var isMoving = false
    /// One step, whatever changes in it: Back undoes all of it.
    func move(_ change: () -> Void) {
        guard !isMoving else { return change() }
        isMoving = true
        defer { isMoving = false }
        let old = stand
        change()
        guard stand != old else { return }
        behind = behind.suffix(99) + [old]
        if !ahead.isEmpty { ahead = [] }
        if stand.path != old.path { arrive() }
    }
    private func go(_ new: Stand) {
        let old = stand
        stand = new
        if new.path != old.path { arrive() }
    }
    private func arrive() { selection = []; reload() }

    /// What was open at the last start may be gone since. Then it is the place before it.
    func leaveWhatIsGone() async {
        let before = path
        var kept = path
        while let last = kept.last, await !Self.exists(last, library) { kept.removeLast() }
        // Somebody was faster and is elsewhere.
        if kept != before, path == before {
            stand.path = kept.isEmpty ? [.section(.albums)] : kept
            behind.removeAll { $0.path.count >= path.count }
        }
    }
    private static func exists(_ place: Place, _ library: Library) async -> Bool {
        func has(_ filter: TrackFilter) async -> Bool { ((try? await library.tracks(filter, limit: 1)) ?? []).isEmpty == false }
        return switch place {
        case .section, .apple, .playlists: true
        case .album(let id): await has(TrackFilter(album: id))
        case .artist(let name): await has(TrackFilter(artist: name))
        case .genre(let name): await has(TrackFilter(genre: name))
        case .composer(let name): await has(TrackFilter(composer: name))
        case .playlist(let id): ((try? await library.playlist(id)) ?? nil) != nil
        }
    }
    /// Returns once the place that is open now is on the page.
    func settled() async { await loader?.value }

    func reload() {
        loader?.cancel()
        let (place, sort, down, albumSort, origin) = (place, sort, isDescending, albumSort, origin)
        loader = Task { [library, content] in
            let lists = (try? await library.playlists()) ?? []
            // Nil when it is what the page shows already, so that it isn't drawn again.
            let new = await Self.changed(place, library, sort, down, albumSort, origin, from: content)
            guard !Task.isCancelled else { return }
            if playlists != lists { playlists = lists }
            if let new { self.content = new }
            if shown != place { shown = place }
        }
    }

    @concurrent nonisolated private static func changed(_ place: Place, _ library: Library, _ sort: TrackSort, _ down: Bool, _ albumSort: AlbumSort, _ origin: TrackOrigin, from old: BrowserContent) async -> BrowserContent? {
        let new = (try? await load(place, library, sort, down, albumSort, origin)) ?? .empty
        return new == old ? nil : new
    }

    /// Away from the main thread, because it also goes through long lists.
    @concurrent nonisolated private static func load(_ place: Place, _ library: Library, _ sort: TrackSort, _ down: Bool, _ albumSort: AlbumSort, _ origin: TrackOrigin) async throws -> BrowserContent {
        switch place {
        case .section(let section):
            switch section {
            case .artists: return .headings(try await library.artists(origin: origin), section)
            case .genres: return .headings(try await library.genres(origin: origin), section)
            case .composers: return .headings(try await library.composers(origin: origin), section)
            case .albums: return .albums(try await library.albums(TrackFilter(origin: origin), sort: albumSort).filter { !$0.title.isEmpty })
            case .recent: return .albums(try await library.albums(TrackFilter(origin: origin), sort: .added, descending: true, limit: 120).filter { !$0.title.isEmpty })
            case .songs: return .songs(try await library.tracks(TrackFilter(origin: origin), sort: sort, descending: down), QueueSource(kind: .songs, name: "Songs"))
            case .favorites: return .songs(try await library.tracks(TrackFilter(favoritesOnly: true, origin: origin), sort: sort, descending: down), QueueSource(kind: .songs, name: "Favorites"))
            case .appleMusic: return .songs(try await library.tracks(TrackFilter(access: .protected), sort: sort, descending: down), QueueSource(kind: .songs, name: "Apple Music"))
            case .needsReview: return .songs(try await library.tracks(TrackFilter(origin: origin), sort: sort, descending: down).filter(\.needsReview), QueueSource(kind: .songs, name: "Needs review"))
            }
        case .album(let id):
            let (origin, songs) = try await shownSongs(TrackFilter(album: id), .album, library, origin)
            guard let album = try await library.album(id, origin: origin) else { return .empty }
            // More by the artist first. If there is nothing, more of the genre.
            var more = try await library.albums(TrackFilter(artist: album.artist, origin: origin), sort: .year).filter { $0.id != id && !$0.title.isEmpty }
            var title = "More by " + album.artist
            if more.isEmpty, !album.genre.isEmpty {
                more = try await library.albums(TrackFilter(genre: album.genre, origin: origin), sort: .artist, limit: 24).filter { $0.id != id && !$0.title.isEmpty }
                title = "More in " + album.genre
            }
            return .album(album, songs, more: more, moreTitle: title)
        case .artist(let name): return try await group(name, .artists, TrackFilter(artist: name), .year, down: true, .album, library, origin)
        case .genre(let name): return try await group(name, .genres, TrackFilter(genre: name), .artist, .artist, library, origin)
        case .composer(let name): return try await group(name, .composers, TrackFilter(composer: name), .artist, .album, library, origin)
        case .playlist(let id):
            guard let list = try await library.playlist(id) else { return .empty }
            return .playlist(list, try await library.entries(of: id))
        case .playlists: return .playlists
        case .apple(let place): return .apple(place)
        }
    }

    /// Somebody who goes to an album from search or from the playing song sees it, even if the library shows only the other kind.
    nonisolated static func shownSongs(_ filter: TrackFilter, _ sort: TrackSort, _ library: Library, _ origin: TrackOrigin) async throws -> (TrackOrigin, [Track]) {
        var some = filter
        some.origin = origin
        let songs = try await library.tracks(some, sort: sort)
        return songs.isEmpty && origin != .all ? (.all, try await library.tracks(filter, sort: sort)) : (origin, songs)
    }

    nonisolated private static func group(_ name: String, _ kind: LibrarySection, _ filter: TrackFilter, _ albumSort: AlbumSort, down: Bool = false, _ sort: TrackSort,
                                          _ library: Library, _ origin: TrackOrigin) async throws -> BrowserContent {
        var filter = filter
        let (shown, songs) = try await shownSongs(filter, sort, library, origin)
        filter.origin = shown
        return .group(title: name, kind: kind, albums: try await library.albums(filter, sort: albumSort, descending: down).filter { !$0.title.isEmpty }, songs: songs)
    }
}
