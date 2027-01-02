import MusicLibrary
import Observation
import Shared

/// The songs that are selected in the library's list on the screen. Command and Shift select with the mouse,
/// the arrow keys with the keyboard.
@MainActor @Observable final class Picks {
    private(set) var ids: Set<TrackID> = []
    /// Where the arrow keys are.
    private(set) var cursor: TrackID?
    /// The arrow keys were used last, and not the mouse. Then their place has a ring.
    private(set) var isByKeys = false
    @ObservationIgnored private(set) var songs: [Track] = []
    @ObservationIgnored private var anchor: Int?
    /// The song that was clicked last. The arrow keys begin there.
    @ObservationIgnored private var clicked: Int?
    @ObservationIgnored private var start: (Int) -> Void = { _ in }

    /// A list came on the screen. Another list begins without a selection.
    func offer(_ new: [Track], start: @escaping (Int) -> Void) {
        self.start = start
        guard new != songs else { return }
        songs = new
        clear()
    }
    func withdraw(_ old: [Track]) { if songs == old { offer([]) { _ in } } }
    func clear() {
        (anchor, clicked) = (nil, nil)
        if isByKeys { isByKeys = false }
        if !ids.isEmpty { ids = [] }
        if cursor != nil { cursor = nil }
    }

    /// In the order of the list.
    var chosen: [Track] { songs.filter { ids.contains($0.id) } }
    /// What a menu or a drag on this song is about: all that is selected if it is part of it, or the song alone.
    func meant(by track: Track) -> [Track] { ids.contains(track.id) && ids.count > 1 ? chosen : [track] }

    /// A click without a key held: nothing is selected, but the next arrow key begins here.
    func stand(on id: TrackID) {
        clear()
        ListFocus.shared.take()
        clicked = songs.firstIndex { $0.id == id }
    }
    func toggle(_ id: TrackID) {
        guard let at = songs.firstIndex(where: { $0.id == id }) else { return }
        if ids.remove(id) == nil { ids.insert(id) }
        ListFocus.shared.take()
        (anchor, cursor, isByKeys) = (at, id, false)
    }
    func extend(to id: TrackID) {
        guard let at = songs.firstIndex(where: { $0.id == id }) else { return }
        ListFocus.shared.take()
        select(from: anchor ?? at, to: at)
        isByKeys = false
    }
    func step(_ by: Int, extends: Bool) -> Bool {
        guard !songs.isEmpty else { return false }
        let at = cursor.flatMap { id in songs.firstIndex { $0.id == id } }
        let next = at.map { min(max($0 + by, 0), songs.count - 1) } ?? clicked ?? (by > 0 ? 0 : songs.count - 1)
        select(from: extends ? anchor ?? next : next, to: next)
        isByKeys = true
        Keyboard.shared.isUsed = true
        return true
    }
    func selectAll() -> Bool {
        guard !songs.isEmpty else { return false }
        ids = Set(songs.map(\.id))
        return true
    }
    /// Plays the song the arrow keys are on.
    func play() -> Bool {
        guard let cursor, ids.contains(cursor), let at = songs.firstIndex(where: { $0.id == cursor }) else { return false }
        start(at)
        return true
    }
    private func select(from first: Int, to last: Int) {
        anchor = first
        cursor = songs[last].id
        ids = Set(songs[min(first, last)...max(first, last)].map(\.id))
    }

    // MARK: How far each list was scrolled

    /// A place, and how its list is sorted or drawn. In another order the same height shows something else.
    struct Spot: Hashable { let place: Place; let order: String }
    /// Nothing on the screen reads it while it changes, so scrolling costs nothing.
    @ObservationIgnored private var depths: [Spot: Double] = [:]
    func depth(at spot: Spot) -> Double { depths[spot] ?? 0 }
    func keep(_ depth: Double, at spot: Spot) { depths[spot] = depth > 1 ? depth : nil }
    /// Sections and playlists, and the page with all of them, are always kept. An album or an artist only for as long as the way back or forward leads there.
    func forgetDepths(outside path: [Place]) {
        depths = depths.filter { spot, _ in switch spot.place { case .section, .playlist, .playlists: true; default: path.contains(spot.place) } }
    }

    // MARK: What the library says about songs and albums

    /// Kept up to date by the library itself, for the menus, which can't wait for an answer.
    private(set) var favorites: Set<TrackID> = []
    @ObservationIgnored private var listener: Task<Void, Never>?
    func followFavorites(in library: Library) {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            let changes = await library.changes()
            await self?.readFavorites(library)
            for await case .updated in changes { await self?.readFavorites(library) }
        }
    }
    private func readFavorites(_ library: Library) async {
        guard let songs = try? await library.tracks(TrackFilter(favoritesOnly: true)) else { return }
        let new = Set(songs.map(\.id))
        if favorites != new { favorites = new }
    }
    isolated deinit { listener?.cancel() }

    /// The names of the albums on the way back, which are no longer on the page.
    private(set) var titles: [AlbumID: String] = [:]
    func readTitles(on path: [Place], in library: Library) async {
        for case .album(let id) in path where titles[id] == nil {
            if let album = (try? await library.album(id)) ?? nil { titles[id] = album.title }
        }
    }
}
