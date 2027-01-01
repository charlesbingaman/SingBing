import Analysis
import Foundation
import MusicLibrary
import Shared
import SongInfo

/// Looks for the covers and tags that files lack, slowly and only while the Mac has power to spare.
/// The lookups remember what they didn't find, so a later run asks only for what is new.
actor InfoFiller {
    private let library: Library, lookups: Lookups, power: any PowerSensing
    private var run: Task<Void, Never>?
    init(library: Library, lookups: Lookups, power: any PowerSensing = MacPower()) { (self.library, self.lookups, self.power) = (library, lookups, power) }

    func start() {
        guard run == nil else { return }
        run = Task(priority: .background) {
            await fill()
            run = nil
        }
    }
    func stop() { run?.cancel(); run = nil }

    private func fill() async {
        guard let tracks = try? await library.tracks() else { return }
        var batch: [TrackID: Correction] = [:]
        // One question for each album without a cover.
        for (_, songs) in Dictionary(grouping: tracks.filter { $0.cover == nil && !$0.album.isEmpty && !$0.shownAlbumArtist.isEmpty && $0.access != .unsupported }, by: \.albumID) {
            guard !Task.isCancelled, power.allowance() == .all else { break }
            guard let first = songs.first, let data = await lookups.cover(for: first), let id = library.covers.keep(data) else { continue }
            for song in songs { batch[song.id] = await merged(song) { $0.cover = id } }
            if batch.count >= 40 { await write(&batch) }
        }
        await write(&batch)
        // Songs without a genre or a year. Without an album or an artist there is nothing to ask with.
        for song in tracks where (song.genre.isEmpty || song.year == nil) && !song.album.isEmpty && !song.artist.isEmpty && song.access != .unsupported {
            guard !Task.isCancelled, power.allowance() == .all else { break }
            guard let found = await lookups.correction(for: song) else { continue }
            batch[song.id] = await merged(song) { old in
                let cover = found.cover ?? old.cover
                old = found
                old.cover = cover
            }
            if batch.count >= 40 { await write(&batch) }
        }
        await write(&batch)
    }

    private func merged(_ song: Track, _ change: (inout Correction) -> Void) async -> Correction {
        var value = ((try? await library.correction(of: song.id, by: .service)) ?? nil) ?? Correction(origin: .service)
        change(&value)
        return value
    }
    private func write(_ batch: inout [TrackID: Correction]) async {
        guard !batch.isEmpty else { return }
        try? await library.correct(batch)
        batch = [:]
    }
}
