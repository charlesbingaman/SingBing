import Foundation
import QuartzCore
import Shared

/// Apple's music player, as far as SingBing needs it. Tests put a pretend one here, because the real one needs
/// a subscription and makes sound.
@MainActor public protocol CatalogEngine: AnyObject {
    /// Told after anything changed: playing, pausing, another song.
    var onChange: (@MainActor () -> Void)? { get set }
    /// The name that `load` or `follow` gave the song that is heard. Nil when nothing is, and another name if Apple's
    /// player has gone back to what stands before that song.
    var heard: String? { get }
    var seconds: Double { get }
    var isPlaying: Bool { get }
    /// macOS's question for permission is open, and nobody knows how long the answer takes.
    var isAsking: Bool { get }
    /// Songs can be found without a question to the person.
    var isReady: Bool { get }
    /// Nil if the catalog doesn't have the song.
    func find(_ track: Track) async throws -> CatalogSong?
    /// - Parameter hasBefore: a song stands before it, so that the previous key has somewhere to go.
    func load(_ song: CatalogSong, at seconds: Double, hasBefore: Bool) async throws -> String
    /// What follows the song that is heard, in place of anything that was lined up.
    func follow(with song: CatalogSong?) async throws -> String?
    func play() async throws
    func pause()
    func seek(to seconds: Double)
    func stop()
}

/// Plays Apple Music downloads through Apple's own player, by finding the same song in Apple's catalog.
/// The downloads themselves are never opened. There is no sound data, so no visualizer samples and no leveling.
@MainActor public final class CatalogPlayer: SongPlayer {
    public nonisolated let events: AsyncStream<PlayerEvent>
    private let report: AsyncStream<PlayerEvent>.Continuation
    private let engine: any CatalogEngine
    private let track: (Sound) -> Track?
    private struct Loaded { let sound: Sound, song: CatalogSong, name: String }
    private var current: Loaded?
    private var next: Loaded?
    /// A song is being looked up or loaded, and begins at this place.
    private var startsAt: Double?
    /// What should follow, also while that is still being looked up.
    private var wanted: Sound?
    private var starter: Task<Void, Never>?
    private var liner: Task<Void, Never>?
    /// Counts up with every order that replaces the one before, so that a slow answer can't overtake a newer one.
    private var turn = 0
    private var wantsToPlay = false
    /// Apple's player tells its state up to a third of a second late. Only what comes after it was seen playing
    /// can be an ending.
    private var hasPlayed = false
    /// Apple's player has said that it is at the current song. Before that it may still name another one.
    private var hasArrived = false
    private var clock = SongClock()
    /// Waits to see whether Apple's player was only late.
    private var doubt: Task<Void, Never>?
    private let patience: Duration
    /// How long Apple may take to begin a song.
    private let limit: Duration

    /// - Parameter track: the song behind a sound, for its title, artist, album and length.
    public init(engine: any CatalogEngine, patience: Duration = .milliseconds(600), limit: Duration = .seconds(20), track: @escaping (Sound) -> Track?) {
        (events, report) = AsyncStream.makeStream()
        (self.patience, self.limit) = (patience, limit)
        (self.engine, self.track) = (engine, track)
        engine.onChange = { [weak self] in self?.changed() }
    }

    isolated deinit {
        doubt?.cancel()
        report.finish()
    }

    /// Returns at once, so that whatever is pressed while a song loads is answered: a pause, another song, another place.
    public func start(_ sound: Sound, at seconds: Double, playing: Bool) async {
        turn += 1
        let mine = turn
        forgetDoubt()
        engine.stop()
        (current, next, wanted, wantsToPlay, hasPlayed, hasArrived, startsAt) = (nil, nil, nil, playing, false, false, seconds)
        starter = Task { await begin(sound, mine) }
    }

    private func begin(_ sound: Sound, _ mine: Int) async {
        let watch = Task { [limit] in
            repeat { do { try await Task.sleep(for: limit) } catch { return } } while engine.isAsking
            if turn == mine { giveUp(sound, CatalogFault.noAnswer) }
        }
        defer { watch.cancel() }
        do {
            guard let track = track(sound) else { throw CatalogFault.unknown }
            guard let song = try await engine.find(track) else { throw CatalogFault.notFound }
            guard turn == mine else { return }
            let place = startsAt ?? 0
            let name = try await engine.load(song, at: place, hasBefore: sound.hasBefore)
            guard turn == mine else { return }
            current = Loaded(sound: sound, song: song, name: name)
            // Somebody moved on in the song while it was loading.
            if let startsAt, startsAt != place { engine.seek(to: startsAt) }
            startsAt = nil
            if wanted != nil { lineUp() }
            if wantsToPlay { try await playNow(mine) }
            if turn == mine { changed() }
        } catch { if turn == mine { giveUp(sound, error) } }
    }

    private func playNow(_ mine: Int) async throws {
        try await engine.play()
        // It was paused before it began.
        if turn == mine, !wantsToPlay { engine.pause() }
    }

    private func giveUp(_ sound: Sound, _ error: any Error) {
        turn += 1
        forgetDoubt()
        (current, next, wanted, wantsToPlay, hasPlayed, startsAt) = (nil, nil, nil, false, false, nil)
        engine.stop()
        let fault = CatalogFault(error)
        report.yield(fault?.isForAll == true ? .refused(sound.item, fault!) : .failed(sound.item, fault?.words ?? "Apple Music couldn't play this song: " + error.localizedDescription))
    }

    public func lineUp(_ sound: Sound?) async {
        guard current != nil || startsAt != nil, wanted != sound else { return }
        wanted = sound
        if current != nil { lineUp() }
    }
    /// One after the other, and only the newest counts.
    private func lineUp() {
        let mine = turn, sound = wanted
        liner = Task { [before = liner] in
            await before?.value
            guard turn == mine, wanted == sound, current != nil else { return }
            next = nil
            do {
                // A song that can't be found isn't lined up. When its turn comes, starting it says why.
                let song: CatalogSong? = if let sound, let track = track(sound) { try? await engine.find(track) } else { nil }
                guard turn == mine, wanted == sound, current != nil else { return }
                let name = try await engine.follow(with: song)
                if turn == mine, current != nil, let sound, let song, let name { next = Loaded(sound: sound, song: song, name: name) }
            } catch {}
            // Worth another try when somebody asks again.
            if turn == mine, wanted == sound, next == nil { wanted = nil }
        }
    }

    /// Looks the song up while another player still plays, so that the silence before it is shorter.
    public func prepare(_ sound: Sound) async {
        guard engine.isReady, let track = track(sound) else { return }
        _ = try? await engine.find(track)
    }

    /// For tests: everything that was told has been done.
    func settled() async {
        await starter?.value
        await liner?.value
    }

    public func play() async {
        guard let current else { wantsToPlay = startsAt != nil; return }
        forgetDoubt()
        (wantsToPlay, hasPlayed) = (true, false)
        let mine = turn
        do {
            try await playNow(mine)
            // It may run already, with nothing more to tell.
            if turn == mine, wantsToPlay, engine.isPlaying { tellClock() }
        } catch { if turn == mine { giveUp(current.sound, error) } }
    }

    public func pause() async {
        forgetDoubt()
        wantsToPlay = false
        guard current != nil else { return }
        engine.pause()
        tellClock()
    }

    public func seek(to seconds: Double) async {
        guard seconds.isFinite else { return }
        guard let current else { if startsAt != nil { startsAt = max(0, seconds) }; return }
        engine.seek(to: max(0, seconds))
        // The player's own answer would still be the old place.
        clock = SongClock(item: current.sound.item, seconds: max(0, seconds), isRunning: wantsToPlay && engine.isPlaying)
        report.yield(.clock(clock))
    }

    public func stop() async {
        turn += 1
        forgetDoubt()
        (current, next, wanted, wantsToPlay, hasPlayed, startsAt) = (nil, nil, nil, false, false, nil)
        engine.stop()
    }

    /// Apple's player has no volume of its own.
    public func setGain(_ gain: Float) async {}
    /// It always uses the Mac's own choice of speakers.
    public func setOutput(_ device: String?) async {}
    public nonisolated func soundNow(_ count: Int, at time: Double) -> SoundNow? { nil }

    private func changed() {
        guard let current else { return }
        if let after = next, engine.heard == after.name {
            let place = clock.seconds(), isWhole = isNearEnd(current.song, place)
            forgetDoubt()
            (self.current, next, hasArrived) = (after, nil, true)
            if wanted == after.sound { wanted = nil }
            report.yield(isWhole ? .movedOn(from: current.sound.item, to: after.sound.item)
                                 : .skipped(current.sound.item, at: place, to: after.sound.item))
        } else if isBack {
            // With a song lined up, only the previous key leads here. Without one Apple's player also goes to the top of
            // its queue at the end, and may say a moment too long that it plays.
            if next != nil { return finish(.wentBack(current.sound.item)) }
            guard doubt == nil else { return }
            let place = clock.seconds()
            doubt = Task { [weak self, patience] in
                do { try await Task.sleep(for: patience) } catch { return }
                self?.decide(place)
            }
            return
        } else if isOdd {
            let place = clock.seconds()
            // At the end it stops by itself, and may say so as a pause at the start of the song.
            if wantsToPlay, next == nil, isNearEnd(current.song, place) { return finish(.ended(current.sound.item)) }
            guard doubt == nil else { return }
            doubt = Task { [weak self, patience] in
                do { try await Task.sleep(for: patience) } catch { return }
                self?.decide(place)
            }
            return
        }
        forgetDoubt()
        if engine.heard == current.name { hasArrived = true }
        if wantsToPlay, engine.isPlaying { hasPlayed = true }
        tellClock()
    }

    /// Apple's player has gone back to what stands before the current song.
    private var isBack: Bool {
        guard hasArrived, let current, let heard = engine.heard else { return false }
        return heard != current.name && heard != next?.name
    }

    /// Apple's player does something else than it was told. It may only be late.
    private var isOdd: Bool { wantsToPlay ? hasPlayed && !engine.isPlaying : engine.isPlaying }

    /// It still does, so somebody else wanted it: a media key, Control Center or headphones.
    /// - Parameter place: where the song was when it began.
    private func decide(_ place: Double) {
        doubt = nil
        guard let current else { return }
        if isBack {
            let isMeant = !wantsToPlay || engine.isPlaying
            return finish(isMeant ? .wentBack(current.sound.item) : isNearEnd(current.song, place) ? .ended(current.sound.item) : .skipped(current.sound.item, at: place, to: nil))
        }
        guard isOdd else { return changed() }
        if !wantsToPlay {
            (wantsToPlay, hasPlayed) = (true, true)
        } else if isNearEnd(current.song, place) {
            return finish(.ended(current.sound.item))
        } else if engine.heard == nil || engine.seconds < 1 && place > 3 {
            // Skipped with nothing after it: it ends up as it does at the end of a song.
            return finish(.skipped(current.sound.item, at: place, to: nil))
        } else { wantsToPlay = false }
        report.yield(.turned(current.sound.item, isPlaying: wantsToPlay))
        tellClock()
    }

    private func finish(_ event: PlayerEvent) {
        forgetDoubt()
        turn += 1
        (current, next, wanted, wantsToPlay, hasPlayed, hasArrived) = (nil, nil, nil, false, false, false)
        // Or it would stay in Control Center, paused, beside the song that follows.
        engine.stop()
        report.yield(event)
    }

    private func forgetDoubt() {
        doubt?.cancel()
        doubt = nil
    }

    /// Without a length nobody can tell, and it counts as heard.
    private func isNearEnd(_ song: CatalogSong, _ place: Double) -> Bool { song.seconds <= 0 || place >= song.seconds - 2 }

    private func tellClock() {
        guard let current else { return }
        clock = SongClock(item: current.sound.item, seconds: max(0, engine.seconds), isRunning: wantsToPlay && engine.isPlaying)
        report.yield(.clock(clock))
    }
}

public enum CatalogFault: Error, Equatable {
    case unknown, notFound, notAllowed, noSubscription, unreadable, offline, noAnswer
    /// Nil if only the error itself can say what is wrong.
    init?(_ error: any Error) {
        if let known = error as? CatalogFault { self = known; return }
        switch CatalogTrouble(error) { case .offline: self = .offline; case .notAllowed: self = .notAllowed; case .notFound: self = .notFound; case .noAnswer: return nil }
    }
    /// Every other song of Apple Music would fail in the same way.
    public var isForAll: Bool { switch self { case .notAllowed, .noSubscription, .offline: true; case .unknown, .notFound, .unreadable, .noAnswer: false } }
    public var words: String {
        switch self {
        case .unknown: "The song isn't in the library any more."
        case .notFound: "Apple Music doesn't have this song any more."
        case .notAllowed: "SingBing may not use Apple Music. You can allow it in System Settings, under Privacy & Security, Media & Apple Music."
        case .unreadable: "Apple Music didn't give the songs of a playlist."
        case .offline: "Apple Music needs the internet."
        case .noAnswer: "Apple Music did not answer."
        case .noSubscription: "This song needs an Apple Music subscription."
        }
    }
}
