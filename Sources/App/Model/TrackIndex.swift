import MusicLibrary
import Observation
import Shared

/// Every song in memory, because the player and the queue ask for songs by id while drawing.
@MainActor @Observable final class TrackIndex {
    private(set) var all: [TrackID: Track] = [:]
    /// Songs without an artist or an album, or that can't be played.
    private(set) var needsReview = 0
    private(set) var protected = 0
    subscript(_ id: TrackID) -> Track? { all[id] }

    /// The sorting happens away from the main thread, and nothing is told when nothing changed.
    func fill(_ tracks: [Track]) async {
        let old = all
        guard let new = await Self.sort(tracks, old) else { return }
        all = new.all
        if needsReview != new.needsReview { needsReview = new.needsReview }
        if protected != new.protected { protected = new.protected }
        // Letting go of thousands of songs takes time too.
        Task.detached(priority: .utility) { withExtendedLifetime(old) {} }
    }

    @concurrent nonisolated private static func sort(_ tracks: [Track], _ old: [TrackID: Track]) async -> (all: [TrackID: Track], needsReview: Int, protected: Int)? {
        var new: [TrackID: Track] = [:]
        new.reserveCapacity(tracks.count)
        var (needsReview, protected, isSame) = (0, 0, tracks.count == old.count)
        for track in tracks {
            new[track.id] = track
            if track.needsReview { needsReview += 1 }
            if track.access == .protected { protected += 1 }
            if isSame, old[track.id] != track { isSame = false }
        }
        return isSame ? nil : (new, needsReview, protected)
    }
}

extension Track {
    var needsReview: Bool { artist.isEmpty && albumArtist.isEmpty || album.isEmpty || access == .unsupported }
}
