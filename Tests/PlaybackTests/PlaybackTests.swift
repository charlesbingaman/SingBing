import AVFAudio
import Foundation
import MediaPlayer
import QuartzCore
import Shared
import Synchronization
import Testing
@testable import Playback

/// Notes what it is told, and says what the test wants.
final class PretendPlayer: SongPlayer {
    let events: AsyncStream<PlayerEvent>
    let report: AsyncStream<PlayerEvent>.Continuation
    private let log = Mutex<[String]>([])
    init() { (events, report) = AsyncStream.makeStream() }
    var told: [String] { log.withLock { $0 } }
    func forgetAll() { log.withLock { $0 = [] } }
    private func note(_ text: String) { log.withLock { $0.append(text) } }
    private func name(_ sound: Sound) -> String { sound.url.deletingPathExtension().lastPathComponent }
    var gains: [Float] { heardGains.withLock { $0 } }
    private let heardGains = Mutex<[Float]>([])
    func start(_ sound: Sound, at seconds: Double, playing: Bool) async { heardGains.withLock { $0.append(sound.gain) }; note("start \(name(sound)) at \(Int(seconds))") }
    func lineUp(_ sound: Sound?) async { note("then \(sound.map(name) ?? "-")") }
    func prepare(_ sound: Sound) async { note("prepare \(name(sound))") }
    func play() async { note("play") }
    func pause() async { note("pause") }
    func seek(to seconds: Double) async { note("seek \(Int(seconds))") }
    func stop() async { note("stop") }
    func setGain(_ gain: Float) async { note("gain \(String(format: "%.2f", gain))") }
    func soundNow(_ count: Int, at time: Double) -> SoundNow? { nil }
    func setOutput(_ device: String?) async { note("output \(device ?? "-")") }
}

struct PretendSource: AudioSource {
    var missing: Set<String> = []
    func address(of track: Track) throws -> URL {
        if missing.contains(track.title) { throw SourceError.missing(track.path) }
        return URL(filePath: "/pretend").appending(path: track.path)
    }
}

@MainActor @Suite struct PlaybackTests {
    let songs: [Track]
    let files = PretendPlayer(), protected = PretendPlayer()
    let source = QueueSource(kind: .album, name: "A")

    init() {
        var songs = album("A", 5)
        songs[3].access = .protected
        songs[4].access = .unsupported
        self.songs = songs
    }

    func player(missing: Set<String> = [], storage: Storage? = nil) -> Player {
        let all = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        return Player(source: PretendSource(missing: missing), storage: storage, files: files, protected: protected) { all[$0] }
    }
    /// Lets the orders run.
    /// It waits for the orders themselves, because a busy Mac needs longer for them than any fixed time.
    func settle(_ player: Player) async {
        for _ in 0..<50 { await Task.yield() }
        await player.settled()
        try? await Task.sleep(for: .milliseconds(20))
        await player.settled()
    }

    @Test func aTapPlaysAndLinesUpTheNext() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        await settle(player)
        #expect(files.told == ["gain 0.34", "start A1 at 0", "then A2"])
        #expect(player.isPlaying && player.current?.title == "A1")
        files.report.yield(.movedOn(from: player.queue.current!.id, to: player.queue.rest[0].id))
        await settle(player)
        #expect(player.current?.title == "A2")
        #expect(files.told.last == "then A3")
        #expect(!files.told.contains("start A2 at 0"))
    }

    @Test func protectedSongsGoToTheirOwnPlayerAndUnsupportedOnesAreSkipped() async {
        let player = player()
        player.play(songs, from: source, startingAt: 2)
        await settle(player)
        // The other player can't take over by itself.
        #expect(files.told.suffix(2) == ["start A3 at 0", "then -"])
        files.report.yield(.ended(player.queue.current!.id))
        await settle(player)
        #expect(protected.told.suffix(2) == ["start A4 at 0", "then -"])
        protected.report.yield(.ended(player.queue.current!.id))
        await settle(player)
        #expect(player.problem?.track == songs[4].id)
        #expect(!player.isPlaying && player.current?.access == .unsupported && player.problem?.hasStopped == true, "The last one stays, with its reason")
    }

    /// It has no file that could be missing.
    @Test func aSongWithoutAFileGoesToApplesPlayer() async {
        var song = Track(path: Track.streamPrefix + "s1", access: .protected, title: "S1")
        song.seconds = 100
        let player = Player(source: PretendSource(missing: ["S1"]), storage: nil, files: files, protected: protected) { [song] _ in song }
        player.play([song], from: source, startingAt: 0)
        await settle(player)
        #expect(player.problem == nil && player.isPlaying && protected.told.contains("start null at 0"))
    }

    @Test func aRefusedSongIsSkippedWithAReason() async {
        let player = player()
        player.play([songs[3], songs[0]], from: source, startingAt: 0)
        protected.report.yield(.failed(player.queue.current!.id, "Not allowed"))
        await settle(player)
        #expect(player.problem?.track == songs[3].id && player.problem?.reason == "Not allowed")
        #expect(player.current?.title == "A1" && player.isPlaying)
    }

    /// A single, for example: it stays, and nothing says that everything was played.
    @Test func aSongThatCannotStartStaysIfNothingFollows() async {
        let player = player()
        player.play([songs[3]], from: source, startingAt: 0)
        protected.report.yield(.failed(player.queue.current!.id, "Error 6"))
        await settle(player)
        #expect(player.current?.id == songs[3].id && !player.isPlaying && !player.isWaiting && !player.hasReachedEnd)
        #expect(player.problem?.hasStopped == true && player.problem?.reason == "Error 6" && player.problem?.count == 1)
        // It can be tried again.
        let tries = protected.told.filter { $0.hasPrefix("start") }.count
        player.play()
        await settle(player)
        #expect(player.isPlaying && protected.told.filter { $0.hasPrefix("start") }.count == tries + 1)
    }

    /// All of an album fail. The first one waits with the others behind it, and what was heard before stays heard.
    @Test(arguments: [RepeatMode.off, .all]) func anAlbumThatCannotStartStaysInTheQueue(_ mode: RepeatMode) async {
        var three = album("P", 3)
        for i in three.indices { three[i].access = .protected }
        let heard = songs[0], all = [heard] + three
        let player = Player(source: PretendSource(), storage: nil, files: files, protected: protected) { id in all.first { $0.id == id } }
        player.play([heard], from: source, startingAt: 0)
        player.edit { queue, _ in queue.repeatMode = mode }
        player.play(three, from: source, startingAt: 0)
        for _ in 0..<10 where player.isPlaying {
            protected.report.yield(.failed(player.queue.current!.id, "Error 6"))
            await settle(player)
        }
        #expect(player.current?.title == "P1" || mode == .all)
        #expect(player.current != nil && !player.isPlaying && !player.hasReachedEnd && player.problem?.hasStopped == true)
        #expect(player.queue.rest.count >= 2)
    }

    /// Without the internet no song of Apple Music plays, and the person's own ones do.
    @Test func withoutTheInternetItGoesOnWithOwnSongs() async {
        let other = Track(path: "P2", access: .protected, title: "P2"), all = [songs[3], other] + songs.prefix(2)
        let player = Player(source: PretendSource(), storage: nil, files: files, protected: protected) { id in all.first { $0.id == id } }
        player.play(all, from: source, startingAt: 0)
        protected.report.yield(.refused(player.queue.current!.id, .offline))
        await settle(player)
        #expect(player.current?.title == "A1" && player.isPlaying)
        #expect(player.problem?.fault == .offline && player.problem?.hasStopped == false && player.problem?.track == songs[3].id)
        player.play([songs[3], other], from: source, startingAt: 0)
        player.seek(to: 20)
        protected.report.yield(.refused(player.queue.current!.id, .offline))
        await settle(player)
        // Nothing else can be heard, so this one waits where it was.
        #expect(!player.isPlaying && player.current?.id == songs[3].id && player.position == 20 && player.problem?.hasStopped == true)
    }

    @Test func anAppleMusicSongIsLookedUpBeforeItsTurn() async {
        let player = player()
        player.play([songs[0], songs[3]], from: source, startingAt: 0)
        await settle(player)
        #expect(protected.told.filter { $0.hasPrefix("prepare") } .count == 1)
    }

    /// Apple's player needs a moment. Until there is sound, the clock stands still.
    @Test func anAppleMusicSongWaitsForItsSound() async {
        let player = player()
        player.play([songs[3], songs[0]], from: source, startingAt: 0)
        #expect(player.isPlaying && player.isWaiting && !player.clock.isRunning)
        player.seek(to: 30)
        #expect(player.isWaiting && !player.clock.isRunning && player.position == 30)
        await settle(player)
        let item = player.queue.current!.id
        protected.report.yield(.clock(SongClock(item: item, seconds: 30, isRunning: true)))
        await settle(player)
        #expect(!player.isWaiting && player.clock.isRunning)
        player.pause(); #expect(!player.isWaiting)
        player.play(); #expect(player.isWaiting && !player.clock.isRunning)
        player.pause(); #expect(!player.isWaiting && !player.isPlaying)
        player.play()
        protected.report.yield(.failed(item, "Not allowed"))
        await settle(player)
        #expect(!player.isWaiting && player.current?.title == "A1" && player.clock.isRunning, "A file plays at once")
    }

    @Test func onlyRealChangesAreTold() async {
        let player = player()
        var told = 0
        player.onEdit = { told += 1 }
        player.play(Array(songs.prefix(3)), from: source, startingAt: 0)
        #expect(told == 1)
        player.edit { queue, _ in queue.setShuffle(.off) }
        player.edit { queue, _ in queue.repeatMode = .all }
        player.edit { queue, _ in queue.stopAfterSong() }
        #expect(told == 1, "Undo could take none of these back")
        player.edit { queue, _ in queue.setShuffle(.songs) }
        #expect(told == 2 && player.queue.undoable == .shuffle)
        player.undo()
        #expect(told == 2)
    }

    @Test func problemsInARowAreCounted() async {
        let many = album("M", 7), all = Dictionary(uniqueKeysWithValues: many.map { ($0.id, $0) })
        let player = Player(source: PretendSource(missing: Set(many.map(\.title))), storage: nil, files: files, protected: protected) { all[$0] }
        player.play(many, from: source, startingAt: 0)
        #expect(!player.isPlaying && player.problem?.count == 5 && player.problem?.hasStopped == true)
        let old = player.problem
        player.play(many, from: source, startingAt: 0)
        #expect(player.problem != old, "The same again is told again")
    }

    @Test func theSleepTimerCanComeBeforeTheEnd() {
        let player = player()
        player.play(Array(songs.prefix(3)), from: source, startingAt: 0)
        let sleep = Date(timeIntervalSinceNow: 60)
        player.sleep(at: sleep)
        #expect(player.endsAt == sleep)
        player.edit { queue, _ in queue.repeatMode = .all }
        #expect(player.endsAt == sleep, "Also if it would go on for good")
        player.sleep(at: nil)
        #expect(player.endsAt == nil)
    }

    @Test func aMissingFolderDoesNotRunForever() async {
        let player = player(missing: ["A1", "A2"])
        player.edit { queue, _ in queue.repeatMode = .all }
        player.play(Array(songs.prefix(2)), from: source, startingAt: 0)
        #expect(!player.isPlaying)
        #expect(player.problem != nil)
    }

    /// With the real player. There is nothing in the files that could be heard.
    @Test(arguments: [RepeatMode.one, .all]) func emptyFilesOnRepeatComeToAnEnd(_ mode: RepeatMode) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "empty.wav")
        _ = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
        #expect(try AVAudioFile(forReading: url).length == 0)
        struct One: AudioSource { let url: URL; func address(of track: Track) -> URL { url } }
        let all = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        let player = Player(source: One(url: url), storage: nil, protected: nil) { all[$0] }
        var heard = 0
        player.onHeard = { _ in heard += 1 }
        player.volume.set(0)
        player.edit { queue, _ in queue.repeatMode = mode }
        player.play(Array(songs.prefix(2)), from: source, startingAt: 0)
        for _ in 0..<100 where player.isPlaying { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!player.isPlaying && heard == 0)
        #expect(player.problem?.reason == "There is no sound in this file.")
    }

    /// Muted, with the real player. The good song is read to its end before the empty one is lined up.
    @Test func anEmptyNextSongDoesNotCutOffTheGoodOne() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16]
        let (good, empty) = (folder.appending(path: "good.wav"), folder.appending(path: "empty.wav"))
        _ = try AVAudioFile(forWriting: empty, settings: settings)
        do {
            let file = try AVAudioFile(forWriting: good, settings: settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 22050))
            buffer.frameLength = 22050
            try file.write(from: buffer)
        }
        struct Two: AudioSource { let good: URL, empty: URL; func address(of track: Track) -> URL { track.title == "A1" ? good : empty } }
        let all = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        let player = Player(source: Two(good: good, empty: empty), storage: nil, protected: nil) { all[$0] }
        var heard: [(track: TrackID, time: Double)] = []
        player.onHeard = { heard.append(($0.track, CACurrentMediaTime())) }
        player.volume.set(0)
        player.edit { queue, _ in queue.repeatMode = .all }
        player.play(Array(songs.prefix(2)), from: source, startingAt: 0)
        for _ in 0..<200 where heard.count < 3 { try await Task.sleep(for: .milliseconds(25)) }
        #expect(player.isPlaying && player.problem?.track == songs[1].id)
        player.pause()
        #expect(heard.count >= 3 && heard.allSatisfy { $0.track == songs[0].id })
        for (one, next) in zip(heard, heard.dropFirst()) { #expect(next.time - one.time > 0.45) }
    }

    @Test func manySeeksSendOnlyTheNewest() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        await settle(player)
        files.forgetAll()
        for second in 1...60 { player.seek(to: Double(second)) }
        await settle(player)
        #expect(files.told == ["seek 60"])
        player.scrub(to: 30)
        #expect(player.position == 30)
        await settle(player)
        #expect(files.told == ["seek 60"])
        player.scrub(to: 500)
        player.endScrub()
        await settle(player)
        #expect(files.told.last == "seek 100")
    }

    @Test func manyVolumeStepsSendOnlyTheNewest() async {
        let player = player()
        await settle(player)
        files.forgetAll()
        for _ in 0..<100 { player.volume.roll(by: 0.01) }
        await settle(player)
        #expect(files.told == ["gain 1.00"])
    }

    @Test func undoBringsTheQueueBackWithoutABreak() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        player.play([songs[2]], from: source, startingAt: 0)
        await settle(player)
        files.forgetAll()
        player.undo()
        await settle(player)
        #expect(files.told == ["then A2"], "Nothing starts again")
        #expect(player.isPlaying && player.current?.title == "A3")
    }

    /// The Mac refused a whole library of downloads once, and the queue ran through all of it.
    @Test func stopsAfterAFewRefusedSongs() async {
        var many = album("P", 30)
        for i in many.indices { many[i].access = .protected }
        let all = Dictionary(uniqueKeysWithValues: many.map { ($0.id, $0) })
        let player = Player(source: PretendSource(), storage: nil, files: files, protected: protected) { all[$0] }
        player.play(many, from: source, startingAt: 0)
        for _ in 0..<30 where player.isPlaying {
            await settle(player)
            let item = player.queue.current!.id
            protected.report.yield(.clock(SongClock(item: item, seconds: 0.1, isRunning: true)))
            protected.report.yield(.failed(item, "Not allowed"))
            await settle(player)
        }
        #expect(!player.isPlaying && player.problem?.hasStopped == true && player.problem?.count == 5)
        #expect(player.current?.title == "P1" && player.queue.rest.count == 29 && !player.hasReachedEnd, "None was heard, so all are still there")
    }

    @Test func stopsAfterTheSongAndPlayGoesOn() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        player.edit { queue, _ in queue.stopAfterSong() }
        await settle(player)
        #expect(files.told.last == "then -")
        files.report.yield(.ended(player.queue.current!.id))
        await settle(player)
        #expect(!player.isPlaying && player.current?.title == "A2")
        player.play()
        await settle(player)
        #expect(files.told.suffix(2) == ["start A2 at 0", "then A3"])
    }

    @Test func lateNewsOfAnOldSongIsIgnored() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        let old = player.queue.current!.id
        player.next()
        files.report.yield(.ended(old))
        files.report.yield(.clock(SongClock(item: old, seconds: 99, isRunning: true)))
        await settle(player)
        #expect(player.current?.title == "A2")
        #expect(player.position < 50) // Far from 99. A slow Mac may let some seconds pass meanwhile.
    }

    @Test func countsWhatWasHeard() async {
        let player = player()
        var heard: [Player.Heard] = []
        player.onHeard = { heard.append($0) }
        player.play(songs, from: source, startingAt: 0)
        files.report.yield(.movedOn(from: player.queue.current!.id, to: player.queue.rest[0].id))
        await settle(player)
        player.next()
        #expect(heard.map(\.isWhole) == [true, false])
        #expect(heard[0] == Player.Heard(track: songs[0].id, seconds: 100, isWhole: true))
    }

    @Test func levelingOnlyTurnsDown() async {
        let player = player()
        var wanted: Double? = -6.0206
        player.isLeveling = true
        player.wantedGain = { _ in wanted }
        func gain() async -> Float {
            player.play(songs, from: source, startingAt: 0)
            await settle(player)
            return files.gains.last!
        }
        #expect(abs(await gain() - 0.5) < 0.001)
        for odd in [40, .nan, .infinity, nil] {
            wanted = odd
            #expect(await gain() == 1)
        }
    }

    @Test func aDamagedPlaceIsHarmless() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        player.seek(to: .nan)
        player.seek(to: .infinity)
        #expect(player.position < 50) // Far from 99. A slow Mac may let some seconds pass meanwhile.
        player.seek(to: 1e300)
        #expect(player.position == 100)
    }

    @Test func pulledOutHeadphonesPause() async {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        player.devicesRemoved(["other"], standard: "headphones")
        #expect(player.isPlaying)
        player.devicesRemoved(["headphones"], standard: "headphones")
        #expect(!player.isPlaying)
    }

    @Test func everythingIsThereAfterARestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = try Storage(root: folder, neverInside: [])
        let first = player(storage: storage)
        first.play(songs, from: source, startingAt: 0)
        first.edit { $0.playNext([self.songs[2]], position: $1) }
        first.volume.set(0.25)
        first.pause()
        first.seek(to: 33)
        first.saveNow()
        let second = player(storage: storage)
        #expect(second.current?.title == "A1" && !second.isPlaying)
        #expect(second.position == 33)
        #expect(second.volume.percent == 25)
        #expect(second.queue.upNext.count == 1 && second.queue.rest.count == 4)
        await settle(second)
        files.forgetAll()
        second.play()
        await settle(second)
        #expect(files.told == ["start A1 at 33", "then A3"])
    }

    @Test func controlCenterGetsTheSong() {
        let player = player()
        player.play(songs, from: source, startingAt: 0)
        let info = SystemControls.Shown(player).info(at: player.clock.time + 7)
        #expect(info[MPMediaItemPropertyTitle] as? String == "A1")
        #expect(info[MPMediaItemPropertyArtist] as? String == "Artist A")
        #expect(info[MPMediaItemPropertyPlaybackDuration] as? Double == 100)
        #expect(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 7)
        #expect(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1)
    }

    /// Apple's player announces itself, so SingBing says nothing beside it.
    @Test func controlCenterIsLeftToApplesPlayer() async {
        let player = player()
        player.play(songs, from: source, startingAt: 3)
        await settle(player)
        #expect(player.isWithApple && SystemControls.Shown(player).info().isEmpty)
        player.play(songs, from: source, startingAt: 0)
        #expect(!player.isWithApple && !SystemControls.Shown(player).info().isEmpty)
    }

    @Test func aPauseFromOutsideShows() async {
        let player = player()
        player.play(songs, from: source, startingAt: 3)
        await settle(player)
        protected.forgetAll()
        let id = player.queue.current!.id
        protected.report.yield(.turned(id, isPlaying: false))
        await settle(player)
        #expect(!player.isPlaying && !player.clock.isRunning)
        protected.report.yield(.turned(id, isPlaying: true))
        await settle(player)
        #expect(player.isPlaying && player.clock.isRunning)
        // It was told, so it needs no order.
        #expect(protected.told.isEmpty)
    }

    @Test func aSkipFromOutsideCountsAsSkipped() async {
        let player = player()
        var heard: [Player.Heard] = []
        player.onHeard = { heard.append($0) }
        player.play([songs[3], songs[3], songs[0]], from: source, startingAt: 0)
        await settle(player)
        protected.forgetAll()
        protected.report.yield(.skipped(player.queue.current!.id, at: 12, to: player.queue.rest[0].id))
        await settle(player)
        #expect(player.isPlaying && player.queue.rest.count == 1 && !protected.told.contains { $0.hasPrefix("start") })
        protected.report.yield(.skipped(player.queue.current!.id, at: 7, to: nil))
        await settle(player)
        #expect(player.current?.title == "A1" && files.told.contains("start A1 at 0"))
        #expect(heard.map(\.seconds) == [12, 7] && !heard.contains { $0.isWhole })
    }
}
