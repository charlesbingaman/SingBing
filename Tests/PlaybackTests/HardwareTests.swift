import AVFAudio
import Darwin
import Foundation
import QuartzCore
import Shared
import Testing
@testable import Playback

/// Uses the Mac's sound output, always silent. Only when asked: SINGBING_SOUND=1 ./test.sh Playback --filter HardwareTests
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SINGBING_SOUND"] != nil))
struct HardwareTests {
    /// Collects what a player says, with the time.
    actor Listener {
        private(set) var events: [(time: Double, event: PlayerEvent)] = []
        func add(_ event: PlayerEvent) { events.append((CACurrentMediaTime(), event)) }
        var clock: SongClock? { events.reversed().lazy.compactMap { if case .clock(let clock) = $0.event { clock } else { nil } }.first }
        func wait(seconds: Double = 5, for match: @Sendable (PlayerEvent) -> Bool) async -> Double? {
            let limit = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < limit {
                if let found = events.first(where: { match($0.event) }) { return found.time }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return nil
        }
        func forget() { events = [] }
    }

    func listen(to player: any SongPlayer) -> Listener {
        let listener = Listener()
        Task { for await event in player.events { await listener.add(event) } }
        return listener
    }

    /// Processor time and wake-ups of this process.
    func cost() -> (seconds: Double, wakeups: UInt64) {
        var info = rusage_info_v4()
        withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { _ = proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let nanoseconds = Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom)
        return (nanoseconds / 1e9, info.ri_interrupt_wkups + info.ri_pkg_idle_wkups)
    }

    enum Kind: String, CaseIterable, Sendable { case files, equalized }
    func make(_ kind: Kind) async -> any SongPlayer {
        let player: any SongPlayer = switch kind { case .files: FilePlayer(); case .equalized: FilePlayer(equalizer: EqualizerCore(Equalizer(gains: [3, -2, 1, 4, -3, 2, 5, -2]))) }
        await player.setGain(0)
        return player
    }

    /// The device changes its format while a seek waits for the old sound to fade: the song still goes to the new place.
    @Test func seekSurvivesANewDevice() async throws {
        let tone = try CutTone(lengths: [44100 * 12])
        defer { tone.remove() }
        let player = FilePlayer()
        await player.setGain(0)
        let listener = listen(to: player)
        await player.start(Sound(item: 1, url: tone.files[0]), at: 0, playing: true)
        try await Task.sleep(for: .milliseconds(500))
        for target in [8.0, 3, 9] {
            async let seek: Void = player.seek(to: target)
            try await Task.sleep(for: .milliseconds(5))
            await player.rebuild()
            await seek
            try await Task.sleep(for: .milliseconds(400))
            let clock = try #require(await listener.clock)
            #expect(clock.isRunning && abs(clock.seconds() - target) < 1, "\(clock.seconds()) instead of \(target)")
        }
        await player.stop()
    }

    @Test(arguments: Kind.allCases) func playsSeeksAndMovesOn(_ kind: Kind) async throws {
        let tone = try CutTone(lengths: [44100 * 12, 44100 * 3, 44100 * 2])
        defer { tone.remove() }
        let player = await make(kind)
        let listener = listen(to: player)
        let begin = CACurrentMediaTime()
        await player.start(Sound(item: 1, url: tone.files[0]), at: 0, playing: true)
        await player.lineUp(Sound(item: 2, url: tone.files[1]))
        let running = await listener.wait { if case .clock(let clock) = $0 { clock.isRunning } else { false } }
        print("MEASURE \(kind) start: \(Int(((running ?? .infinity) - begin) * 1000)) ms")
        try await Task.sleep(for: .seconds(1))
        let first = try #require(await listener.clock)
        #expect(abs(first.seconds() - (CACurrentMediaTime() - begin)) < 0.3)

        // The same wave, and as loud as in the file although the volume is at zero.
        if let sound = player.soundNow(2048, at: CACurrentMediaTime()) {
            #expect(abs(sound.samples.map(abs).max()! - 0.25) < 0.01)
            let wave = (0..<2047).filter { sound.samples[$0] < 0 && sound.samples[$0 + 1] >= 0 }.count
            #expect(abs(Double(wave) - 441 * 2048 / sound.sampleRate) <= 1)
        } else { Issue.record("No sound") }

        var slowest = 0.0
        for target in [5.0, 2, 7, 9] {
            let before = CACurrentMediaTime()
            await player.seek(to: target)
            slowest = max(slowest, CACurrentMediaTime() - before)
            try await Task.sleep(for: .milliseconds(300))
            let clock = try #require(await listener.clock)
            #expect(abs(clock.seconds() - target - 0.3) < 0.15, "\(clock.seconds()) after going to \(target)")
        }
        print("MEASURE \(kind) slowest seek: \(Int(slowest * 1000)) ms")

        await player.pause()
        // The listener hears of it a moment later.
        try await Task.sleep(for: .milliseconds(50))
        let paused = try #require(await listener.clock)
        #expect(!paused.isRunning)
        try await Task.sleep(for: .milliseconds(500))
        await player.play()
        try await Task.sleep(for: .milliseconds(400))
        let resumed = try #require(await listener.clock)
        #expect(resumed.isRunning && abs(resumed.seconds() - paused.seconds - 0.4) < 0.2)

        // To the end of the first song, over the join and out of the second.
        let left = 12 - resumed.seconds()
        let here = CACurrentMediaTime()
        let moved = await listener.wait { $0 == .movedOn(from: 1, to: 2) }
        #expect(abs((moved ?? .infinity) - here - left) < 0.25)
        let ended = await listener.wait { $0 == .ended(2) }
        #expect(abs((ended ?? .infinity) - (moved ?? 0) - 3) < 0.25)
        print("MEASURE \(kind) second song lasted \((ended ?? 0) - (moved ?? 0)) s of 3")
        await player.stop()
    }

    @Test func aSongAddedAtTheLastMomentStillFollows() async throws {
        let tone = try CutTone(lengths: [44100 * 3, 44100, 44100])
        defer { tone.remove() }
        let player = await make(.files)
        let listener = listen(to: player)
        await player.start(Sound(item: 1, url: tone.files[0]), at: 0, playing: true)
        try await Task.sleep(for: .milliseconds(500))
        // Everything was read already. First there is nothing after it, then one song, then another instead.
        await player.lineUp(Sound(item: 2, url: tone.files[1]))
        try await Task.sleep(for: .milliseconds(500))
        await player.lineUp(Sound(item: 3, url: tone.files[2]))
        #expect(await listener.wait { $0 == .movedOn(from: 1, to: 3) } != nil)
        #expect(await listener.wait { $0 == .ended(3) } != nil)
    }

    @Test func costsNextToNothing() async throws {
        let tone = try CutTone(lengths: [44100 * 30])
        defer { tone.remove() }
        let m4a = tone.folder.appending(path: "a.m4a")
        do {
            let input = try AVAudioFile(forReading: tone.files[0])
            let output = try AVAudioFile(forWriting: m4a, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100.0, AVNumberOfChannelsKey: 2])
            let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 65536)!
            while input.framePosition < input.length {
                try input.read(into: buffer)
                try output.write(from: buffer)
            }
        }
        for kind in Kind.allCases {
            let player = await make(kind)
            await player.start(Sound(item: 1, url: m4a), at: 0, playing: true)
            try await Task.sleep(for: .seconds(2))
            let before = cost()
            try await Task.sleep(for: .seconds(8))
            let after = cost()
            print("MEASURE \(kind) playing AAC: \(String(format: "%.2f", (after.seconds - before.seconds) / 8 * 100)) % of a core, \((after.wakeups - before.wakeups) / 8) wake-ups a second")
            await player.pause()
            try await Task.sleep(for: .seconds(1))
            let quiet = cost()
            try await Task.sleep(for: .seconds(3))
            let still = cost()
            print("MEASURE \(kind) paused: \(String(format: "%.3f", (still.seconds - quiet.seconds) / 3 * 100)) % of a core, \(still.wakeups - quiet.wakeups) wake-ups in 3 s")
            await player.stop()
        }
    }

    /// The volume comes after the equalizer: the meters show the music, however low it is turned.
    @Test func theVolumeComesAfterTheEqualizer() async throws {
        let tone = try CutTone(lengths: [44100 * 6])
        defer { tone.remove() }
        let core = EqualizerCore(), player = FilePlayer(equalizer: core)
        await player.setGain(0)
        core.watch(true)
        await player.start(Sound(item: 1, url: tone.files[0]), at: 0, playing: true)
        try await Task.sleep(for: .seconds(1))
        print("MEASURE tape: \(core.heard(at: CACurrentMediaTime())) frames")
        let level = await MainActor.run { () -> String in
            let scope = EqualizerScope(core)
            scope.watch(true)
            var now = CACurrentMediaTime()
            for _ in 0..<30 { Thread.sleep(forTimeInterval: 1.0 / 60); now = CACurrentMediaTime(); scope.update(.flat, at: now) }
            return "left \(scope.left.level), bands \(scope.bands.map(\.level)), peak \(String(describing: scope.truePeak))"
        }
        print("MEASURE meters at volume zero: \(level)")
        await player.stop()
    }

    /// What reaches the output at a volume of a half, without a device.
    @Test func theVolumeIsObeyed() throws {
        for gain in [Float(1), 0.5, 0] {
            let engine = AVAudioEngine(), node = AVAudioPlayerNode(), format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            let effect = try #require(EqualizerCore().node(rate: 48000))
            engine.attach(node); engine.attach(effect)
            try engine.connectNode(node, to: effect, format: format)
            try engine.connectNode(effect, to: engine.mainMixerNode, format: format)
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            node.volume = gain
            let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
            sound.frameLength = 48000
            for channel in 0..<2 { for at in 0..<48000 { sound.floatChannelData![channel][at] = 0.25 * sin(Float(at) * 0.06) } }
            try engine.start()
            node.scheduleBuffer(sound, completionHandler: nil)
            try node.playAudio()
            let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
            var most: Float = 0
            for _ in 0..<8 { _ = try engine.renderOffline(4096, to: out); for at in 0..<Int(out.frameLength) { most = max(most, abs(out.floatChannelData![0][at])) } }
            print("MEASURE volume \(gain): \(most) of 0.25")
            #expect(abs(most - 0.25 * gain) < 0.01)
        }
    }
}
