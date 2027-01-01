import AVFoundation
import Foundation
import Shared
import Synchronization
import Testing
import TestSupport
@testable import Analysis

@Suite struct MeasuringTests {
    /// The one test that runs Apple's analysis. About 5 seconds.
    @Test func findsTheBeatOfAGeneratedSong() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.wav")
        try Songs.wav(at: file, seconds: 20, tempo: 120)
        let found = try await measureSong(at: file)
        #expect(found.isComplete)
        #expect(found.analysis.waveform.count == 480)
        #expect(abs((found.analysis.tempo ?? 0) - 120) < 2)
        #expect(found.analysis.beatTrust > 0.5)
        // Clicks are at every half second.
        let late = found.analysis.beats.map { abs($0 * 2 - ($0 * 2).rounded()) / 2 }.sorted()
        #expect(late[late.count / 2] < 0.03)
        let sent = try JSONDecoder().decode(Measured.self, from: JSONEncoder().encode(found))
        #expect(sent.analysis.beats.count == found.analysis.beats.count)
    }

    @Test func aShortSoundOnlyHasAWaveform() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.wav")
        try Songs.wav(at: file, seconds: 1)
        let found = try await measureSong(at: file)
        #expect(found.isComplete && found.analysis.beats.isEmpty && found.analysis.tempo == nil)
        #expect(found.analysis.waveform.max() == 1)
    }

    @Test func aFileWithoutSoundIsUnreadable() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.mp3")
        try Data("not a song".utf8).write(to: file)
        await #expect(throws: MeasuringFault.unreadable) { try await measureSong(at: file) }
    }

    @Test func beatsThatAreNotHeardGetNoTrust() {
        var clicks = Sketch(rate: 44100), silence = Sketch(rate: 44100), noise = Sketch(rate: 44100)
        let count = 44100 * 10
        clicks.add((0..<count).map { $0 % 22050 < 400 ? Float(sin(Double($0) * 0.3)) * 0.5 : 0 })
        silence.add([Float](repeating: 0, count: count))
        var random = SystemRandomNumberGenerator()
        noise.add((0..<count).map { _ in Float.random(in: -0.3...0.3, using: &random) })
        let beats = (1..<19).map { Double($0) * 0.5 }
        #expect(clicks.trust(in: beats) > 0.8)
        #expect(clicks.trust(in: beats.map { $0 + 0.25 }) == 0)
        #expect(silence.trust(in: beats) == 0)
        #expect(noise.trust(in: beats) == 0)
        #expect(silence.waveform(bars: 10) == [Float](repeating: 0, count: 10))
    }

    @Test func sectionsCoverTheSong() {
        let sections = Measured.sections([(0.7, 2), (2, 20), (20, 40), (40, 58), (58, 60)], seconds: 60)
        #expect(sections.map(\.start) == [0, 20, 40])
        #expect(sections.map(\.end) == [20, 40, 60])
        #expect(Measured.sections([], seconds: 60).isEmpty)
    }

    @Test func curvesSurviveOddValues() {
        #expect(Measured.loudness([(0.1, -.infinity), (0.2, -.infinity)]) == nil)
        let curve = Measured.loudness([(0.1, -.infinity), (0.2, -10), (0.3, -25)])
        #expect(curve?.values.allSatisfy { (0...1).contains($0) } == true)
        #expect(Measured.tempo(of: [0, 0.5, 1, 1.5, 4]) == 120)
        #expect(Measured.tempo(of: [1]) == nil)
    }
}

@Suite struct LookupTests {
    private var song: SongAnalysis {
        var song = SongAnalysis()
        (song.beats, song.bars) = ([1, 1.5, 2, 2.5], [1])
        song.sections = [.init(name: "", start: 0, end: 2), .init(name: "", start: 2, end: 4)]
        return song
    }

    @Test func tellsThePlaceInTheSong() {
        #expect(song.moment(at: 0.5).beat == nil)
        #expect(song.moment(at: 1.75).beat == 1 && song.moment(at: 1.75).beatPhase == 0.5)
        #expect(song.moment(at: 2.75).beatPhase == 0.5)
        #expect(song.moment(at: 3.5).beat == nil)
        #expect(song.moment(at: 2).section == 1 && song.moment(at: 3).sectionPhase == 0.5)
        #expect(song.moment(at: 9).section == nil)
        #expect(song.nextBeat(after: 0) == 1 && song.nextBeat(after: 1.5) == 2 && song.nextBeat(after: 2.5) == nil)
        #expect(SongAnalysis().moment(at: 1) == Moment())
    }

    @Test func aRecordGivesBackWhatWasStored() throws {
        var full = song
        full.waveform = [0, 0.5, 1]
        full.loudness = .init(step: 0.1, values: [0.25, 0.75])
        full.activity = [.drums: .init(step: 0.2, values: [1, 0])]
        (full.key, full.mode, full.tempo, full.beatTrust, full.integratedLoudness) = ("F#", .minor, 120, 0.7, -12)
        let track = Track(path: "a", title: "a")
        let data = try PropertyListEncoder().encode(Record(full, of: track))
        let back = try #require(try PropertyListDecoder().decode(Record.self, from: data).analysis)
        #expect(back.beats == full.beats && back.sections == full.sections && back.key == "F#" && back.beatTrust == 0.7)
        #expect(back.integratedLoudness == -12 && back.activity[.drums]?.values == [1, 0])
        #expect(abs(back.loudness!.values[1] - 0.75) < 0.003)
    }

    @Test func genresFindTheirFamily() {
        let expected: [(String, SongCharacter.Family)] = [
            ("Classic Rock", .rock), ("Classical", .classical), ("Contemporary Blues", .blues), ("Reggae / Dancehall", .reggae),
            ("Roots Reggae / Dub", .reggae), ("Soul and R&B", .soul), ("Metal & Hard Rock", .metal), ("Broadway / Original Cast", .stage),
            ("Americana / Roots", .country), ("Hawaiian", .hawaiian), ("Hip-Hop/Rap", .hipHop), ("World Pop", .pop), ("Alaskan therapy", .other), ("", .other)]
        for (genre, family) in expected { #expect(SongCharacter.family(genre) == family, "\(genre)") }
        #expect(SongCharacter(genre: "Jazz", analysis: nil).energy == nil)
    }

    @Test func theSpectrumFollowsATone() {
        let live = LiveSpectrum(bands: 24, rate: 44100)
        func tone(_ hertz: Double) -> [Float] { (0..<2048).map { Float(sin(Double($0) * 2 * .pi * hertz / 44100)) * 0.9 } }
        func strongest() -> Int { live.bands.indices.max { live.bands[$0] < live.bands[$1] }! }
        tone(100).withUnsafeBufferPointer { live.update($0, elapsed: 1) }
        let low = strongest()
        #expect(live.bands[low] > 0.9)
        #expect(!live.rest(elapsed: 0.1))
        #expect(live.rest(elapsed: 10))
        tone(6000).withUnsafeBufferPointer { live.update($0, elapsed: 1) }
        #expect(strongest() > low + 8)
    }
}

@Suite struct AnalyzerTests {
    private struct Anywhere: AudioSource {
        func address(of track: Track) throws -> URL {
            if track.path == "missing" { throw SourceError.missing(track.path) }
            return URL(filePath: "/" + track.path)
        }
    }
    private final class Power: PowerSensing {
        private let state: Mutex<Allowance>
        private let (stream, signal) = AsyncStream.makeStream(of: Void.self)
        init(_ allowance: Allowance) { state = Mutex(allowance) }
        func allowance() -> Allowance { state.withLock { $0 } }
        func changes() -> AsyncStream<Void> { stream }
        func set(_ allowance: Allowance) { state.withLock { $0 = allowance }; signal.yield() }
    }
    private final class Log: Sendable {
        private let paths = Mutex<[String]>([])
        var all: [String] { paths.withLock { $0 } }
        func add(_ path: String) { paths.withLock { $0.append(path) } }
    }

    private struct Crash: Error {}
    private let log = Log()
    private func analyzer(_ folder: URL, _ power: Power) throws -> SongAnalyzer {
        SongAnalyzer(storage: try Storage(root: folder, neverInside: []), source: Anywhere(), measurer: { [log] url in
            log.add(url.lastPathComponent)
            if url.lastPathComponent == "broken" { throw MeasuringFault.unreadable }
            if url.lastPathComponent == "crash" || log.all.filter({ $0 == "shaky" }).count == 1 && url.lastPathComponent == "shaky" { throw Crash() }
            var analysis = SongAnalysis()
            analysis.tempo = 100
            return Measured(analysis: analysis)
        }, power: power)
    }
    private func wait(_ stream: AsyncStream<TrackID>, _ count: Int) async {
        var left = count
        for await _ in stream { left -= 1; if left == 0 { return } }
    }

    @Test(.timeLimit(.minutes(1))) func measuresOnceAndKeepsIt() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var song = Track(path: "a", size: 5, title: "a")
        let locked = Track(path: "b", access: .protected, title: "b"), broken = Track(path: "broken", title: "c")
        let first = try analyzer(folder, Power(.all))
        #expect(await first.analysis(of: song.id) == .notYet)
        let done = await first.finished()
        await first.fill([song, locked, broken])
        await wait(done, 2)
        #expect(await first.analysis(of: locked.id) == .impossible)
        #expect(await first.analysis(of: broken.id) == .impossible)
        guard case .ready(let found) = await first.analysis(of: song.id) else { Issue.record("not ready"); return }
        #expect(found.tempo == 100)
        #expect(log.all.sorted() == ["a", "broken"])

        // A new start reads what is stored, and only a changed file is measured again.
        let second = try analyzer(folder, Power(.all))
        #expect(await second.analysis(of: broken.id) == .impossible)
        song.size = 6
        let again = await second.finished()
        await second.fill([song, locked, broken])
        #expect(await second.analysis(of: song.id) == .notYet)
        await wait(again, 1)
        #expect(log.all.count == 3)
        await second.forget([song.id])
        #expect(await second.analysis(of: song.id) == .notYet)
    }

    @Test(.timeLimit(.minutes(1))) func batteryOnlyMeasuresWhatPlaysNext() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let songs = (0..<5).map { Track(path: "s\($0)", title: "") }, missing = Track(path: "missing", title: "")
        let power = Power(.nothing)
        let analyzer = try analyzer(folder, power)
        let done = await analyzer.finished()
        await analyzer.fill(songs)
        await analyzer.prefer([songs[3], missing, songs[4]])
        #expect(log.all.isEmpty)
        power.set(.next(2))
        await wait(done, 1)
        #expect(log.all == ["s3"])
        power.set(.all)
        await wait(done, 4)
        #expect(log.all == ["s3", "s4", "s0", "s1", "s2"])
        // A file that is only missing may come back.
        #expect(await analyzer.analysis(of: missing.id) == .notYet)
    }

    @Test(.timeLimit(.minutes(1))) func aCrashedHelperGetsOneMoreTry() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let crash = Track(path: "crash", title: ""), shaky = Track(path: "shaky", title: ""), last = Track(path: "z", title: "")
        let analyzer = try analyzer(folder, Power(.all))
        let done = await analyzer.finished()
        await analyzer.fill([crash, shaky, last])
        await wait(done, 2)
        #expect(log.all == ["crash", "crash", "shaky", "shaky", "z"])
        #expect(await analyzer.analysis(of: crash.id) == .notYet)
        if case .ready = await analyzer.analysis(of: shaky.id) {} else { Issue.record("not ready") }
    }

    @Test func powerRules() {
        #expect(MacPower.allowance(heat: .nominal, saving: false, onBattery: false) == .all)
        #expect(MacPower.allowance(heat: .fair, saving: false, onBattery: true) == .next(2))
        #expect(MacPower.allowance(heat: .nominal, saving: true, onBattery: false) == .next(1))
        #expect(MacPower.allowance(heat: .serious, saving: false, onBattery: false) == .nothing)
    }
}
