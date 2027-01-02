import Analysis
import Foundation
import MusicLibrary
import Shared
import SongInfo

/// Looks for the covers and tags that files lack, slowly. Albums on the screen come first, also on battery.
/// Everything else waits until the Mac has power to spare. The lookups remember what they didn't find,
/// so a later run asks only for what is new.
actor InfoFiller {
    private let library: Library, lookups: Lookups, power: any PowerSensing
    private let pause: @Sendable (Double) async -> Void
    /// Where Apple's catalog has the cover of a downloaded song's album.
    private let apple: (@Sendable (Track) async -> URL?)?
    private var run: Task<Void, Never>?
    /// Albums without a cover that were not asked for yet.
    private var open: [AlbumID: [Track]] = [:]
    private var isLoaded = false
    /// On the screen, the latest one last.
    private var wanted: [AlbumID] = []
    private var waiting: [AlbumID: [AsyncStream<Void>.Continuation]] = [:]
    private var wake: AsyncStream<Void>.Continuation?
    /// Found and not written yet, and the albums whose answer it is.
    private var batch: [TrackID: Correction] = [:], done: [AlbumID] = [], written = ContinuousClock.now

    init(library: Library, lookups: Lookups, power: any PowerSensing = MacPower(),
         pause: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }, apple: (@Sendable (Track) async -> URL?)? = nil) {
        (self.library, self.lookups, self.power, self.apple, self.pause) = (library, lookups, power, apple, pause)
    }

    func start() {
        guard run == nil else { return }
        run = Task(priority: .background) {
            await fill()
            run = nil
        }
    }

    func stop() { run?.cancel() }

    /// Once more from the beginning, for when there is a new place to look.
    func startOver() async {
        run?.cancel()
        await run?.value
        start()
    }

    private func cover(of songs: [Track], _ first: Track) async -> Data? {
        if let apple, let song = songs.first(where: { $0.access == .protected }), await lookups.services.contains(.appleMusic),
           let address = await apple(song), let data = await lookups.cover(at: address) { return data }
        return await lookups.cover(for: first)
    }

    /// Returns once the cover was looked for, found or not. Ends early if the task is cancelled, such as when the album scrolls away.
    func look(for id: AlbumID) async {
        if isLoaded, open[id] == nil { return }
        let (answer, end) = AsyncStream<Void>.makeStream()
        waiting[id, default: []].append(end)
        wanted.append(id)
        wake?.yield()
        for await _ in answer {}
        if let place = wanted.lastIndex(of: id) { wanted.remove(at: place) }
    }

    private func answered(_ ids: some Sequence<AlbumID>) {
        for id in ids { waiting.removeValue(forKey: id)?.forEach { $0.finish() } }
    }

    private func may(isSeen: Bool) -> Bool {
        switch power.allowance() {
        case .all: true
        case .next(let count): isSeen && count > 1
        case .nothing: false
        }
    }

    private func fill() async {
        guard let tracks = try? await library.tracks() else { return }
        open = Dictionary(grouping: tracks.filter { $0.cover == nil && !$0.album.isEmpty && !$0.shownAlbumArtist.isEmpty && $0.access != .unsupported }, by: \.albumID)
        isLoaded = true
        answered(waiting.keys.filter { open[$0] == nil })

        let (signs, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.wake = wake
        let watching = Task { [power] in for await _ in power.changes() { wake.yield() } }
        defer { watching.cancel(); self.wake = nil }

        var tries = 1.0
        // One question for each album without a cover.
        while !open.isEmpty, !Task.isCancelled {
            let seen = wanted.last { open[$0] != nil }
            guard may(isSeen: seen != nil) else {
                await write()
                for await _ in signs { break }
                continue
            }
            guard let id = seen ?? open.keys.first, let songs = open[id], let first = songs.first else { break }
            let data = await cover(of: songs, first)
            // No answer is not the same as no cover: the service is busy or the network is away.
            if data == nil, let seconds = await lookups.rest(of: [.musicBrainz, .coverArtArchive]) {
                await write()
                await pause(min(seconds * tries, 900))
                tries += 1
                continue
            }
            tries = 1
            open[id] = nil
            done.append(id)
            if let data, let cover = library.covers.keep(data) {
                for song in songs { batch[song.id] = await merged(song) { $0.cover = cover } }
            }
            let isWaitedFor = seen != nil && (batch.isEmpty || written.duration(to: .now) > .seconds(3) || !wanted.contains { open[$0] != nil })
            if batch.count >= 40 || isWaitedFor { await write() }
        }
        await write()
        // Songs without a genre or a year. Without an album or an artist there is nothing to ask with.
        for song in tracks where (song.genre.isEmpty || song.year == nil) && !song.album.isEmpty && !song.artist.isEmpty && song.access != .unsupported {
            while !may(isSeen: false), !Task.isCancelled { for await _ in signs { break } }
            guard !Task.isCancelled else { break }
            var found = await lookups.correction(for: song)
            while found == nil, !Task.isCancelled, let seconds = await lookups.rest(of: [.musicBrainz]) {
                await pause(min(seconds * tries, 900))
                tries += 1
                found = await lookups.correction(for: song)
            }
            tries = 1
            guard let found else { continue }
            batch[song.id] = await merged(song) { old in
                let cover = found.cover ?? old.cover
                old = found
                old.cover = cover
            }
            if batch.count >= 40 { await write() }
        }
        await write()
    }

    private func write() async {
        let (found, albums) = (batch, done)
        (batch, done, written) = ([:], [], .now)
        if !found.isEmpty { try? await library.correct(found) }
        answered(albums)
    }

    private func merged(_ song: Track, _ change: (inout Correction) -> Void) async -> Correction {
        var value = ((try? await library.correction(of: song.id, by: .service)) ?? nil) ?? Correction(origin: .service)
        change(&value)
        return value
    }
}
