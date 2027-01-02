import Foundation
import MusicLibrary
import Shared

/// Covers for Apple Music songs without a file: only for the ones that are on the screen, playing or next, one album
/// after the other, and the latest question first.
actor StreamCovers {
    private let library: Library
    /// Nil if it wasn't found.
    private let find: @Sendable (Track) async -> Data?
    private var wanted: [Track] = []
    private var waiting: [AlbumID: [AsyncStream<Void>.Continuation]] = [:]
    /// Asked for since the app was opened, found or not.
    private var asked: Set<AlbumID> = []
    private var batch: [TrackID: CoverID] = [:]
    private var run: Task<Void, Never>?

    init(library: Library, find: @escaping @Sendable (Track) async -> Data?) { (self.library, self.find) = (library, find) }

    /// Returns once the cover was looked for. Ends early if the task is cancelled, such as when the song scrolls away.
    func look(for song: Track) async {
        let id = song.albumID
        guard song.cover == nil, !asked.contains(id) else { return }
        let (answer, end) = AsyncStream<Void>.makeStream()
        waiting[id, default: []].append(end)
        wanted.append(song)
        if run == nil { run = Task(priority: .utility) { await work() } }
        for await _ in answer {}
        // Several rows can wait for one album. Each takes back only its own question.
        if Task.isCancelled, let place = wanted.lastIndex(where: { $0.albumID == id }) { wanted.remove(at: place) }
    }

    /// The internet is back, so what wasn't found may be there.
    func startOver() { asked = [] }

    private func work() async {
        while let song = wanted.popLast() {
            let id = song.albumID
            if asked.insert(id).inserted, let data = await find(song), let cover = library.covers.keep(data) {
                for one in (try? await library.streams()) ?? [] where one.cover == nil && one.albumID == id { batch[one.id] = cover }
            }
            wanted.removeAll { $0.albumID == id }
            waiting.removeValue(forKey: id)?.forEach { $0.finish() }
            // Each time the lists are read again, so a screen full of covers comes in one or two steps.
            if batch.count >= 24 || wanted.isEmpty { await write() }
        }
        run = nil
    }

    private func write() async {
        guard !batch.isEmpty else { return }
        let found = batch
        batch = [:]
        try? await library.setCovers(found)
    }
}
