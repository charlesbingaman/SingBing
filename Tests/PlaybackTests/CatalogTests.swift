import Foundation
import Shared
import Testing
@testable import Playback

@MainActor final class PretendCatalog: CatalogEngine {
    var onChange: (@MainActor () -> Void)?
    var heard: String?
    var seconds = 0.0
    var isPlaying = false
    var fault: (any Error)?
    var missing: Set<String> = []
    var told: [String] = []
    /// Holds the search for this title until it is let go.
    var slow: String?
    private var held: CheckedContinuation<Void, Never>?
    func letGo() { held?.resume(); held = nil }

    func find(_ track: Track) async throws -> CatalogSong? {
        if track.title == slow { await withCheckedContinuation { held = $0 } }
        if let fault { throw fault }
        return missing.contains(track.title) ? nil : CatalogSong(id: track.title, title: track.title, artist: track.artist, album: track.album, seconds: 100)
    }
    func load(_ song: CatalogSong, at seconds: Double) async throws -> String {
        told.append("load \(song.id) at \(Int(seconds))")
        (heard, self.seconds) = (song.id, seconds)
        return song.id
    }
    func follow(with song: CatalogSong?) async throws -> String? { told.append("then \(song?.id ?? "-")"); return song?.id }
    func play() async throws { told.append("play"); isPlaying = true }
    func pause() { told.append("pause"); isPlaying = false }
    func seek(to seconds: Double) { self.seconds = seconds }
    func stop() { (isPlaying, heard) = (false, nil) }
    func change(heard: String?, seconds: Double, isPlaying: Bool) {
        (self.heard, self.seconds, self.isPlaying) = (heard, seconds, isPlaying)
        onChange?()
    }
}

@MainActor @Suite struct CatalogTests {
    let apple = PretendCatalog()
    let player: CatalogPlayer

    init() {
        player = CatalogPlayer(engine: apple) { sound in
            var track = Track(path: sound.url.path, title: sound.url.lastPathComponent)
            track.artist = "The Inventions"
            return track
        }
    }
    func sound(_ item: Int, _ name: String) -> Sound { Sound(item: item, url: URL(filePath: "/pretend/\(name)")) }
    /// Everything but the clock that it has said so far.
    func events(_ count: Int) async -> [PlayerEvent] {
        var all: [PlayerEvent] = []
        for await event in player.events {
            if case .clock = event { continue }
            all.append(event)
            if all.count == count { break }
        }
        return all
    }

    @Test func itMovesOnAndEnds() async {
        await player.start(sound(1, "One"), at: 5, playing: true)
        await player.lineUp(sound(2, "Two"))
        #expect(apple.told == ["load One at 5", "play", "then Two"])
        apple.change(heard: "Two", seconds: 0, isPlaying: true)
        apple.change(heard: "Two", seconds: 99, isPlaying: true)
        apple.change(heard: "Two", seconds: 0, isPlaying: false)
        #expect(await events(2) == [.movedOn(from: 1, to: 2), .ended(2)])
    }

    @Test func aLateAnswerIsNoEnding() async {
        await player.start(sound(1, "One"), at: 0, playing: false)
        // It was told to play, but still says that nothing is heard.
        await player.play()
        apple.change(heard: nil, seconds: 0, isPlaying: false)
        apple.change(heard: "One", seconds: 1, isPlaying: true)
        apple.change(heard: nil, seconds: 0, isPlaying: false)
        #expect(await events(1) == [.ended(1)])
        #expect(apple.told == ["load One at 0", "play"])
    }

    @Test func aPauseNearTheEndIsNoEnding() async {
        await player.start(sound(1, "One"), at: 99, playing: true)
        await player.pause()
        apple.change(heard: "One", seconds: 99, isPlaying: false)
        await player.start(sound(2, "Gone"), at: 0, playing: true)
        apple.missing = ["Lost"]
        await player.start(sound(3, "Lost"), at: 0, playing: true)
        #expect(await events(1) == [.failed(3, CatalogFault.notFound.words)])
    }

    @Test func reasonsAreTold() async {
        apple.fault = CatalogFault.noSubscription
        await player.start(sound(1, "One"), at: 0, playing: true)
        #expect(await events(1) == [.failed(1, CatalogFault.noSubscription.words)])
    }

    @Test func theNewestSongWins() async {
        apple.slow = "Slow"
        async let first: Void = player.start(sound(1, "Slow"), at: 0, playing: true)
        for _ in 0..<50 { await Task.yield() }
        await player.start(sound(2, "Quick"), at: 0, playing: true)
        apple.letGo()
        await first
        #expect(apple.told == ["load Quick at 0", "play"])
    }

    @Test func aLostSongIsNotLinedUp() async {
        apple.missing = ["Lost"]
        await player.start(sound(1, "One"), at: 0, playing: true)
        await player.lineUp(sound(2, "Lost"))
        #expect(apple.told.last == "then -")
    }

    /// As on GitHub's Macs: no text for the permission question, so nothing is asked and nothing crashes.
    @Test func withoutPermissionItOnlyFails() async {
        let real = CatalogPlayer(engine: AppleCatalog(storage: nil)) { _ in Track(path: "a", title: "One") }
        await real.start(sound(1, "One"), at: 0, playing: true)
        await real.stop()
        for await event in real.events { #expect(event == .failed(1, CatalogFault.notAllowed.words)); break }
    }

    @Test func theRightRecordingIsPicked() {
        var track = Track(path: "a", title: "Paper Moon_Song?")
        (track.artist, track.album, track.seconds) = ("The Inventions", "Second Try", 200)
        func song(_ id: String, _ title: String = "Paper Moon/Song?", _ artist: String = "The Inventions & Guest", _ album: String = "Hits", _ seconds: Double = 200) -> CatalogSong {
            CatalogSong(id: id, title: title, artist: artist, album: album, seconds: seconds)
        }
        let right = song("right", "Paper Moon/Song?", "The Inventions", "Second Try", 201)
        #expect(CatalogMatch.best([song("hits"), right], for: track) == right)
        #expect(CatalogMatch.best([song("hits")], for: track)?.id == "hits")
        #expect(CatalogMatch.best([song("live", "Paper Moon/Song? (Live)"), song("long", "Paper Moon/Song?", "The Inventions", "Second Try", 260),
                                   song("other", "Paper Moon/Song?", "Somebody")], for: track) == nil)
        // The same people in another order, and a compilation that names nobody.
        track.artist = "Guest, Inventions"
        #expect(CatalogMatch.best([song("hits")], for: track)?.id == "hits")
        track.artist = "Various Artists"
        #expect(CatalogMatch.best([song("hits")], for: track) == nil)
        #expect(CatalogMatch.best([song("hits"), right], for: track) == right)
        #expect(CatalogMatch.term(track) == "Paper Moon Song? Second Try")
        track.title = "???"
        #expect(CatalogMatch.best([song("x", "!!!")], for: track) == nil)
    }
}

@MainActor @Suite struct MacVolumeTests {
    /// Only reads. A test never turns the Mac's volume.
    @Test func itTellsWhatTheMacHas() {
        let volume = MacVolume()
        if let level = volume.level { #expect((0...1).contains(level)) }
    }
}
