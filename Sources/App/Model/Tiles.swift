import Observation

/// The albums, artists, genres or composers on the screen, for the arrow keys. `Picks` does the same for songs.
@MainActor @Observable final class Tiles {
    enum Step { case left, right, up, down }
    /// Where the arrow keys are. It has a ring.
    private(set) var cursor: Place?
    @ObservationIgnored private var places: [Place] = []
    /// Where each row begins. A group, such as the playlists of Apple Music, begins with a new one.
    @ObservationIgnored private var rows: [Int] = []
    @ObservationIgnored private var open: (Place) -> Void = { _ in }
    /// What Return opened. On the way back the ring is there again, so that the arrow keys go on from it.
    @ObservationIgnored private var opened: Place?

    /// They came on the screen, in the order they are read, or the number beside each other changed.
    func offer(_ new: [Place], columns: Int, open: @escaping (Place) -> Void) { offer([new], columns: columns, open: open) }
    func offer(_ groups: [[Place]], columns: Int, open: @escaping (Place) -> Void) {
        let new = Array(groups.joined())
        self.open = open
        rows = []
        var start = 0
        for group in groups { rows += stride(from: start, to: start + group.count, by: max(1, columns)); start += group.count }
        guard new != places else { return }
        places = new
        // Another page begins without a ring. A list that only got longer keeps it.
        if let cursor, !new.contains(cursor) { clear() }
        if cursor == nil, let opened, new.contains(opened) { (cursor, self.opened) = (opened, nil) }
    }
    func withdraw(_ old: [Place]) {
        guard places == old else { return }
        offer([[]] as [[Place]], columns: 1) { _ in }
    }
    func clear() { if cursor != nil { cursor = nil } }

    /// - Returns: whether the key was for the tiles. Left and right are only once the ring is there: before, they move through the song.
    func step(_ step: Step) -> Bool {
        guard !places.isEmpty else { return false }
        guard let cursor, let at = places.firstIndex(of: cursor) else {
            guard step == .up || step == .down else { return false }
            self.cursor = step == .down ? places.first : places.last
            return true
        }
        // From a full row to the end of a shorter one.
        func beside(_ by: Int) -> Int {
            let row = rows.lastIndex { $0 <= at } ?? 0, next = row + by
            guard rows.indices.contains(next) else { return at }
            return min(rows[next] + at - rows[row], (rows.indices.contains(next + 1) ? rows[next + 1] : places.count) - 1)
        }
        let to = switch step {
        case .left: at - 1
        case .right: at + 1
        case .up: beside(-1)
        case .down: beside(1)
        }
        if places.indices.contains(to) { self.cursor = places[to] }
        return true
    }
    func openCursor() -> Bool {
        guard let cursor else { return false }
        opened = cursor
        open(cursor)
        return true
    }
}
