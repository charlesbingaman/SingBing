import MusicLibrary
import Observation
import Shared

/// Every song in memory, because the player and the queue ask for songs by id while drawing.
@MainActor @Observable final class TrackIndex {
    private(set) var all: [TrackID: Track] = [:]
    /// Songs without an artist or an album, or that can't be played.
    private(set) var needsReview = 0
    private(set) var protected = 0
    /// Those of `needsReview` that are Apple Music downloads.
    private(set) var protectedToReview = 0
    /// For a copy that isn't shown, the song that is shown for it.
    var shownForCopies: [TrackID: TrackID] = [:]
    subscript(_ id: TrackID) -> Track? { all[id] ?? shownForCopies[id].flatMap { all[$0] } }

    /// The sorting happens away from the main thread, and nothing is told when nothing changed.
    func fill(_ tracks: [Track]) async {
        let old = all
        guard let new = await Self.sort(tracks, old) else { return }
        all = new.all
        if needsReview != new.needsReview { needsReview = new.needsReview }
        if protected != new.protected { protected = new.protected }
        if protectedToReview != new.protectedToReview { protectedToReview = new.protectedToReview }
        // Letting go of thousands of songs takes time too.
        Task.detached(priority: .utility) { withExtendedLifetime(old) {} }
    }

    @concurrent nonisolated private static func sort(_ tracks: [Track], _ old: [TrackID: Track]) async -> (all: [TrackID: Track], needsReview: Int, protected: Int, protectedToReview: Int)? {
        var new: [TrackID: Track] = [:]
        new.reserveCapacity(tracks.count)
        var (needsReview, protected, both, isSame) = (0, 0, 0, tracks.count == old.count)
        for track in tracks {
            new[track.id] = track
            if isSame, old[track.id] != track { isSame = false }
            // These are only in playlists, and the counts are for the library.
            if track.isStream { continue }
            if track.needsReview { needsReview += 1 }
            if track.access == .protected { protected += 1; if track.needsReview { both += 1 } }
        }
        return isSame ? nil : (new, needsReview, protected, both)
    }
}

extension TrackIndex {
    func needsReview(_ origin: TrackOrigin) -> Int {
        switch origin { case .all: needsReview; case .local: needsReview - protectedToReview; case .appleMusic: protectedToReview }
    }
}

extension Track {
    /// Apple Music songs play through Apple's own player.
    var canPlay: Bool { access != .unsupported }
    var needsReview: Bool { artist.isEmpty && albumArtist.isEmpty || album.isEmpty || access == .unsupported }
}
