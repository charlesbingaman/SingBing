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
        anchor = nil
        if isByKeys { isByKeys = false }
        if !ids.isEmpty { ids = [] }
        if cursor != nil { cursor = nil }
    }

    /// In the order of the list.
    var chosen: [Track] { songs.filter { ids.contains($0.id) } }
    /// What a menu or a drag on this song is about: all that is selected if it is part of it, or the song alone.
    func meant(by track: Track) -> [Track] { ids.contains(track.id) && ids.count > 1 ? chosen : [track] }

    func toggle(_ id: TrackID) {
        guard let at = songs.firstIndex(where: { $0.id == id }) else { return }
        if ids.remove(id) == nil { ids.insert(id) }
        (anchor, cursor, isByKeys) = (at, id, false)
    }
    func extend(to id: TrackID) {
        guard let at = songs.firstIndex(where: { $0.id == id }) else { return }
        select(from: anchor ?? at, to: at)
        isByKeys = false
    }
    func step(_ by: Int, extends: Bool) -> Bool {
        guard !songs.isEmpty else { return false }
        let at = cursor.flatMap { id in songs.firstIndex { $0.id == id } }
        let next = at.map { min(max($0 + by, 0), songs.count - 1) } ?? (by > 0 ? 0 : songs.count - 1)
        select(from: extends ? anchor ?? next : next, to: next)
        isByKeys = true
        return true
    }
    func selectAll() -> Bool {
        guard !songs.isEmpty else { return false }
        ids = Set(songs.map(\.id))
        return true
    }
    /// Plays the song the arrow keys are on.
    func play() -> Bool {
        guard let cursor, ids.contains(cursor), let at = songs.firstIndex(where: { $0.id == cursor }), songs[at].access != .unsupported else { return false }
        start(at)
        return true
    }
    private func select(from first: Int, to last: Int) {
        anchor = first
        cursor = songs[last].id
        ids = Set(songs[min(first, last)...max(first, last)].map(\.id))
    }
}
