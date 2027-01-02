import Foundation
import MusicLibrary
import Shared

/// Covers for Apple Music songs without a file: only for the ones that are on the screen, playing or next. A few albums
/// at a time, the latest question first, and each cover shows as soon as it is there.
actor StreamCovers {
    enum Answer: Sendable {
        case picture(Data), none
        /// No internet, or Apple was asked too often. It says nothing about the cover.
        case noAnswer
    }
    /// Five at a time worked without one refusal, ten didn't.
    private static let most = 4

    private let library: Library
    private let find: @Sendable (Track) async -> Answer
    private let pause: @Sendable (Double) async -> Void
    /// The latest one last.
    private var wanted: [Track] = []
    private var waiting: [AlbumID: [UUID: AsyncStream<Void>.Continuation]] = [:]
    private var asking: Set<AlbumID> = []
    /// Looked for since the app was opened: there is none, or it is found.
    private var done: Set<AlbumID> = []
    private var tries: [AlbumID: Int] = [:]
    /// Found and not written yet.
    private var batch: [AlbumID: CoverID] = [:]
    private var writing: Task<Void, Never>?
    /// The songs without a cover, as they were at the last look.
    private var songs: [AlbumID: [TrackID]] = [:]

    init(library: Library, pause: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }, find: @escaping @Sendable (Track) async -> Answer) {
        (self.library, self.pause, self.find) = (library, pause, find)
    }

    /// Returns once the cover was found, or there is none. Without an answer it is tried again for as long as somebody waits.
    /// Ends early if the task is cancelled, such as when the song scrolls away.
    func look(for song: Track) async {
        let id = song.albumID
        guard song.cover == nil, !done.contains(id) else { return }
        let (answer, end) = AsyncStream<Void>.makeStream(), me = UUID()
        waiting[id, default: [:]][me] = end
        if !asking.contains(id), tries[id] == nil {
            wanted.removeAll { $0.albumID == id }
            wanted.append(song)
            next()
        }
        for await _ in answer {}
        // Several rows can wait for one album.
        guard waiting[id]?.removeValue(forKey: me) != nil, waiting[id]?.isEmpty == true else { return }
        waiting[id] = nil
        wanted.removeAll { $0.albumID == id }
    }

    /// The internet is back, so what wasn't found may be there.
    func startOver() {
        done = []
        tries = [:]
    }

    private func next() {
        while asking.count < Self.most, let song = wanted.popLast() {
            asking.insert(song.albumID)
            Task(priority: .userInitiated) { took(await find(song), for: song) }
        }
    }

    private func took(_ answer: Answer, for song: Track) {
        let id = song.albumID
        asking.remove(id)
        defer { next() }
        switch answer {
        case .picture(let data):
            // What can't be read as a picture is as good as none.
            if let cover = library.covers.keep(data) {
                batch[id] = cover
                if writing == nil { writing = Task { await write() } }
            }
            finish(id)
        case .none: finish(id)
        case .noAnswer:
            guard waiting[id] != nil else { tries[id] = nil; return }
            let count = (tries[id] ?? 0) + 1
            tries[id] = count
            Task {
                await pause(min(Double(1 << min(count, 6)), 60))
                // Somebody else may have started over, and it may have scrolled away.
                guard tries[id] == count else { return }
                if waiting[id] == nil { tries[id] = nil } else if !asking.contains(id) { wanted.insert(song, at: 0); next() }
            }
        }
    }
    private func finish(_ id: AlbumID) {
        done.insert(id)
        tries[id] = nil
        waiting.removeValue(forKey: id)?.values.forEach { $0.finish() }
    }

    /// Each time the lists are read again. So the first cover goes at once, and what comes in the next moments goes together.
    private func write() async {
        while !batch.isEmpty {
            let found = batch
            batch = [:]
            if found.keys.contains(where: { songs[$0] == nil }) {
                songs = Dictionary(grouping: ((try? await library.streams()) ?? []).filter { $0.cover == nil }, by: \.albumID).mapValues { $0.map(\.id) }
            }
            var covers: [TrackID: CoverID] = [:]
            for (album, cover) in found { for song in songs.removeValue(forKey: album) ?? [] { covers[song] = cover } }
            if !covers.isEmpty { try? await library.setCovers(covers) }
            await pause(0.4)
        }
        writing = nil
    }
}
