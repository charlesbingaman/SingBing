import Analysis
import AppSecurity
import Foundation
import MusicLibrary
import Playback
import Shared
import SongInfo
import Synchronization
import Testing
import TestSupport

/// Stands in for the system's bookmarks, which need a sandboxed app.
private struct PlainBookmarks: Bookmarking {
    func bookmark(for url: URL) throws -> Data { Data(url.path.utf8) }
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) { (URL(filePath: String(decoding: bookmark, as: UTF8.self), directoryHint: .isDirectory), false) }
    func start(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    func stop(_ url: URL) {}
}

/// Makes no sound and notes the files it gets.
private final class SilentPlayer: SongPlayer {
    let events: AsyncStream<PlayerEvent>
    let report: AsyncStream<PlayerEvent>.Continuation
    private let log = Mutex<[String]>([])
    init() { (events, report) = AsyncStream.makeStream() }
    var told: [String] { log.withLock { $0 } }
    private func note(_ word: String, _ sound: Sound?) { log.withLock { $0.append(word + " " + (sound?.url.lastPathComponent ?? "-")) } }
    func start(_ sound: Sound, at seconds: Double, playing: Bool) async { note("start", sound) }
    func lineUp(_ sound: Sound?) async { note("then", sound) }
    func play() async {}
    func pause() async {}
    func seek(to seconds: Double) async {}
    func stop() async {}
    func setGain(_ gain: Float) async {}
    func soundNow(_ count: Int, at time: Double) -> SoundNow? { nil }
    func setOutput(_ device: String?) async {}
}

private struct PluggedIn: PowerSensing {
    func allowance() -> Allowance { .all }
    func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
}

private struct Offline: WebReading {
    func get(_ service: WebService, path: String, query: [(name: String, value: String)]) async throws -> Data { throw WebError.offline }
}

/// The modules joined the way the app will join them, with generated songs. Each has its own tests; this one
/// checks that what one gives is what the next one needs.
@MainActor @Suite struct TogetherTests {
    private func wait(_ holds: () async throws -> Bool) async throws {
        for _ in 0..<500 {
            if try await holds() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("It didn't happen within five seconds")
    }

    private func state(of folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted().map { name in
            let facts = try FileManager.default.attributesOfItem(atPath: folder.appending(path: name).path)
            return "\(name) \(facts[.size] ?? 0) \(facts[.modificationDate] ?? 0)"
        }
    }

    @Test(.timeLimit(.minutes(1))) func fromTheFolderToTheSound() async throws {
        let base = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: base) }
        let music = base.appending(path: "Music", directoryHint: .isDirectory), album = music.appending(path: "Ann/Shore")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        let cover = try Songs.cover(red: 0.1, green: 0.5, blue: 0.8)
        for (number, title) in ["Sand", "Tide", "Wind"].enumerated() {
            try await Songs.m4a(at: album.appending(path: "0\(number + 1) \(title).m4a"),
                                tags: .init(title: title, artist: "Ann", album: "Shore", genre: "Folk", number: number + 1, cover: cover))
        }
        // A stand-in for an Apple Music download. It is listed and lined up, and nothing but Apple's player gets it.
        try Data("not a song".utf8).write(to: album.appending(path: "04 Locked.m4p"))
        let before = try state(of: music)

        // The app's start: the folder first, then the library reads it.
        let storage = try Storage(root: base.appending(path: "App"), neverInside: [music])
        let folder = MusicFolder(storage: storage, bookmarks: PlainBookmarks())
        try folder.choose(music)
        guard case .ready(let open) = folder.status else { Issue.record("The folder isn't open"); return }
        let library = try Library(storage: storage)
        try await library.use(folder: open)
        #expect(try await library.scan().added == 4)
        let found = try #require(try await library.albums().first)
        let songs = try await library.tracks(TrackFilter(album: found.id))
        #expect(songs.map(\.title) == ["Sand", "Tide", "Wind", "Locked"])
        let picture = try #require(found.cover)
        #expect(await library.covers.file(picture, .card) != nil)

        // Analysis opens what the folder gives it, and leaves the protected song alone.
        let opened = Mutex<Set<String>>([])
        let analyzer = SongAnalyzer(storage: storage, source: folder, measurer: { url in
            _ = try Data(contentsOf: url)
            opened.withLock { _ = $0.insert(url.lastPathComponent) }
            var analysis = SongAnalysis()
            (analysis.tempo, analysis.beatTrust) = (100, 1)
            return Measured(analysis: analysis)
        }, power: PluggedIn())
        await analyzer.fill(songs)
        try await wait { if case .ready = await analyzer.analysis(of: songs[2].id) { true } else { false } }
        #expect(await analyzer.analysis(of: songs[3].id) == .impossible)
        #expect(!opened.withLock { $0.contains("04 Locked.m4p") })

        // A tap on the second song plays it, and the album follows.
        let known = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        let files = SilentPlayer(), protected = SilentPlayer()
        let player = Player(source: folder, storage: storage, files: files, protected: protected) { known[$0] }
        var heard: [TrackID] = []
        player.onHeard = { if $0.isWhole { heard.append($0.track) } }
        player.play(songs, from: QueueSource(kind: .album, name: found.title, key: found.id.value), startingAt: 1)
        try await wait { files.told.contains("then 03 Wind.m4a") }
        #expect(files.told.contains("start 02 Tide.m4a"))
        let (tide, wind) = (try #require(player.queue.current).id, try #require(player.queue.following).id)
        files.report.yield(.movedOn(from: tide, to: wind))
        try await wait { player.current?.title == "Wind" }
        files.report.yield(.ended(wind))
        try await wait { protected.told.contains("start 04 Locked.m4p") }
        #expect(!files.told.contains { $0.contains("Locked") })

        // Plays count, a playlist holds the songs, and without a network everything still works.
        for id in heard { try await library.recordPlay(id) }
        #expect(try await library.details(of: songs[1].id)?.plays == 1)
        let list = try await library.createPlaylist(named: "Beach", with: heard)
        #expect(list.trackCount == 2)
        let lookups = Lookups(web: Offline(), storage: storage)
        #expect(await lookups.lyrics(for: songs[0]) == nil)
        #expect(await lookups.correction(for: songs[0]) == nil)

        // After a restart all of it is there, and the music is as it was.
        player.saveNow()
        let folderAgain = MusicFolder(storage: storage, bookmarks: PlainBookmarks())
        let libraryAgain = try Library(storage: storage)
        try await libraryAgain.use(folder: music)
        #expect(try await libraryAgain.scan().unchanged == 4)
        #expect(try await libraryAgain.playlists().map(\.name) == ["Beach"])
        let playerAgain = Player(source: folderAgain, storage: storage, files: SilentPlayer(), protected: SilentPlayer()) { known[$0] }
        #expect(playerAgain.current?.title == "Locked" && !playerAgain.isPlaying)
        #expect(try state(of: music) == before, "Nothing in the music folder changed")
    }
}
