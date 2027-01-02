import AVFAudio
import Foundation
import Shared
import Synchronization
import Testing
@testable import Playback

/// Four tones that add up to a song, as a file and as its parts.
final class FourTones: @unchecked Sendable {
    static let step = 11025, tones = [220.0, 440, 880, 1760.0]
    let folder: URL, url: URL, frames: Int
    private let parts: UnsafeMutablePointer<Int16>, done: UnsafeMutablePointer<Atomic<Bool>>, count: Int

    /// - Parameter shift: moves the tones, so that two songs differ.
    init(frames: Int, shift: Double = 0) throws {
        self.frames = frames
        folder = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        url = folder.appending(path: "song.wav")
        count = (frames + Self.step - 1) / Self.step
        parts = .allocate(capacity: frames * 8); done = .allocate(capacity: count)
        for i in 0..<count { (done + i).initialize(to: Atomic(true)) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false])
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for f in 0..<frames {
            var (l, r) = (Float(0), Float(0))
            for p in 0..<4 {
                let value = Int16((sin(Double(f) / 44100 * 2 * .pi * Self.tones[p] + shift + Double(p)) * 1600).rounded())
                // The second part sits at the left and the third at the right.
                let left = p == 2 ? 0 : value, right = p == 1 ? 0 : value
                parts[f * 8 + p * 2] = left; parts[f * 8 + p * 2 + 1] = right
                l += Float(left) / PartsSound.full; r += Float(right) / PartsSound.full
            }
            buffer.floatChannelData![0][f] = l; buffer.floatChannelData![1][f] = r
        }
        try file.write(from: buffer)
    }
    deinit { parts.deallocate(); done.deallocate() }
    func setDone(_ i: Int, _ value: Bool) { done[i].store(value, ordering: .releasing) }
    var sound: PartsSound { PartsSound(url: url, parts: parts, frames: frames, step: Self.step, done: done, count: count, owner: self) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Suite(.serialized) struct PartsTests {
    /// Plays files through the same nodes as the app, but into memory. `during` is asked before each block of 512 frames.
    func play(_ songs: [FourTones], core: PartsCore, rate: Double, at seconds: Double = 0, gain: Float = 1, during: (Int) -> Void = { _ in }) throws -> (left: [Float], right: [Float], plain: [Float]) {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let stream = try SongStream(Sound(item: 0, url: songs[0].url, gain: gain), at: seconds, format: format)
        var pieces: [SongStream.Piece] = []
        while !stream.isDone {
            let number = stream.newest.number
            stream.lineUp = songs.indices.contains(number + 1) ? Sound(item: number + 1, url: songs[number + 1].url, gain: gain) : nil
            pieces += try stream.read(7000)
        }
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        let node = try #require(core.node(rate: rate))
        engine.attach(player); engine.attach(node)
        try engine.connectNode(player, to: node, format: PartsCore.marked(rate)!)
        try engine.connectNode(node, to: engine.mainMixerNode, format: format)
        try engine.start()
        var plain: [Float] = []
        for piece in pieces {
            plain += UnsafeBufferPointer(start: piece.buffer.floatChannelData![0], count: Int(piece.buffer.frameLength))
            player.scheduleBuffer(try #require(core.mark(piece.buffer, url: piece.url, seconds: piece.exact, gain: piece.gain, fade: piece.fade)))
        }
        try player.playAudio()
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        var (left, right) = ([Float](), [Float]())
        while left.count < plain.count {
            during(left.count)
            guard try engine.renderOffline(512, to: block) == .success else { break }
            left += UnsafeBufferPointer(start: block.floatChannelData![0], count: Int(block.frameLength))
            right += UnsafeBufferPointer(start: block.floatChannelData![1], count: Int(block.frameLength))
        }
        engine.stop()
        return (Array(left.prefix(plain.count)), Array(right.prefix(plain.count)), plain)
    }
    /// How strong one tone is, from 0.
    func tone(_ x: ArraySlice<Float>, _ hertz: Double, _ rate: Double) -> Double {
        var (c, s) = (0.0, 0.0)
        for (i, v) in x.enumerated() { let a = 2 * .pi * hertz * Double(i) / rate; c += Double(v) * cos(a); s += Double(v) * sin(a) }
        return 2 * (c * c + s * s).squareRoot() / Double(x.count)
    }

    @Test(arguments: [44100.0, 48000, 96000]) func anUntouchedSongIsTheSameNumberForNumber(_ rate: Double) throws {
        let song = try FourTones(frames: 50000)
        defer { song.remove() }
        let core = PartsCore()
        core.use([song.sound])
        let out = try play([song], core: core, rate: rate)
        #expect(out.left == out.plain)
    }

    @Test(arguments: [44100.0, 48000, 96000, 24000]) func oneGoneLeavesTheOthersAsTheyWere(_ rate: Double) throws {
        let song = try FourTones(frames: 88200)
        defer { song.remove() }
        for part in 0..<4 {
            let core = PartsCore()
            core.use([song.sound])
            var wishes = [PartsCore.Wish](repeating: .init(), count: 4)
            wishes[part].level = 0
            core.set(wishes)
            let out = try play([song], core: core, rate: rate), n = Int(rate)
            for other in 0..<4 {
                let side = other == 2 ? out.right : out.left, heard = tone(side[(n / 2)..<(n * 3 / 2)], FourTones.tones[other], rate), full = 1600.0 / 16384
                if other == part { #expect(heard < full * 0.001, "part \(part) is still heard at \(heard / full)") } else { #expect(abs(heard - full) < full * 0.002, "part \(other) is at \(heard / full)") }
            }
        }
    }

    /// The level of the song, as set by its loudness, holds for its parts too.
    @Test func theSongsOwnLevelAndAStartInTheMiddle() throws {
        let song = try FourTones(frames: 132300)
        defer { song.remove() }
        let core = PartsCore()
        core.use([song.sound])
        core.set([.init(), .init(), .init(), .init(level: 0)])
        let out = try play([song], core: core, rate: 48000, at: 1.2345, gain: 0.5), full = 800.0 / 16384
        #expect(tone(out.left[4800..<52800], 1760, 48000) < full * 0.002)
        #expect(abs(tone(out.left[4800..<52800], 440, 48000) - full) < full * 0.003)
    }

    /// Two songs without a gap: the singer stays gone in both, and the change between them makes no sound of its own.
    @Test(arguments: [44100.0, 48000]) func theNextSongBeginsTheSameWay(_ rate: Double) throws {
        let songs = [try FourTones(frames: 50021), try FourTones(frames: 50000, shift: 1)]
        defer { songs.forEach { $0.remove() } }
        let core = PartsCore()
        core.use(songs.map(\.sound))
        core.set([.init(), .init(), .init(), .init(level: 0)])
        let out = try play(songs, core: core, rate: rate)
        let n = Int(50021 * rate / 44100), full = 1600.0 / 16384
        #expect(tone(out.left[(n + 400)..<(n + 400 + Int(rate / 2))], 1760, rate) < full * 0.002)
        // The part that was taken out is exactly the song's fourth tone, up to the last frame and from the first.
        var worst: Float = 0
        for i in (n - 300)..<(n + 300) {
            let inFirst = Double(i) < 50021 * rate / 44100, at = inFirst ? Double(i) / rate : (Double(i) - 50021 * rate / 44100) / rate
            let gone = Float(sin(at * 2 * .pi * 1760 + (inFirst ? 0 : 1) + 3) * full)
            if abs(Double(i) - 50021 * rate / 44100) > (rate == 44100 ? 1 : 24) { worst = max(worst, abs(out.plain[i] - out.left[i] - gone)) }
        }
        #expect(worst < 0.0006, "off by \(worst)")
    }

    /// The parts lie in a file. What the Mac has put away is back before the sound thread asks for it.
    @Test func whatWasPutAwayIsReadBackInTime() throws {
        let frames = 44100 * 20, bytes = (frames * 16 + 16383) / 16384 * 16384, page = Int(getpagesize())
        var name = Array((NSTemporaryDirectory() + "SingBing-parts-XXXXXX").utf8CString)
        let file = mkstemp(&name)
        try #require(file >= 0)
        unlink(name); defer { close(file) }
        try #require(ftruncate(file, off_t(bytes)) == 0)
        let map = try #require(mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0))
        try #require(map != MAP_FAILED)
        defer { munmap(map, bytes) }
        memset(map, 1, bytes)
        func isThere(_ seconds: Double) -> Bool {
            var state = CChar(0)
            mincore(map + Int(seconds * 44100) * 16 / page * page, page, &state)
            return state & CChar(MINCORE_INCORE) != 0
        }
        func putAway() { msync(map, bytes, MS_SYNC); msync(map, bytes, MS_SYNC | MS_INVALIDATE) }
        let done = UnsafeMutablePointer<Atomic<Bool>>.allocate(capacity: 1)
        done.initialize(to: Atomic(true)); defer { done.deinitialize(count: 1); done.deallocate() }
        let url = URL(filePath: "/nowhere/song.wav"), core = PartsCore()
        core.use([PartsSound(url: url, parts: map.assumingMemoryBound(to: Int16.self), frames: frames, step: frames, done: done, count: 1, owner: NSObject())])
        defer { core.use([]) }
        putAway()
        try #require(!isThere(5) && !isThere(8) && !isThere(15))
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)), buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 192000))
        buffer.frameLength = 192000
        _ = core.mark(buffer, url: url, seconds: 4.5, gain: 1, fade: 0)
        #expect(stride(from: 4.5, to: 8.5, by: 0.05).allSatisfy(isThere) && !isThere(15))
        putAway()
        try #require(!isThere(5))
        core.bringIn()
        #expect(stride(from: 4.5, to: 8.5, by: 0.05).allSatisfy(isThere) && !isThere(15))
    }

    @Test func whatIsMeantForOneSongLeavesTheNextAlone() throws {
        let songs = [try FourTones(frames: 44100), try FourTones(frames: 44100, shift: 1)]
        defer { songs.forEach { $0.remove() } }
        let core = PartsCore()
        core.use(songs.map(\.sound))
        core.set([.init(level: 0), .init(level: 0), .init(level: 0), .init(level: 0)], for: songs[0].url)
        let out = try play(songs, core: core, rate: 44100)
        #expect(out.left[10000..<44100].allSatisfy { abs($0) < 1e-4 })
        #expect(zip(out.left[44100...], out.plain[44100...]).allSatisfy { abs($0 - $1) < 1e-6 })
    }

    /// Where the song isn't taken apart yet it is heard as it is, and the change is soft.
    @Test func aStretchThatIsNotReadyPlaysTheOriginal() throws {
        let song = try FourTones(frames: 11025 * 8)
        defer { song.remove() }
        for i in 0..<4 { song.setDone(i, false) }
        let core = PartsCore()
        core.use([song.sound])
        core.set([.init(), .init(), .init(), .init(level: 0)])
        let out = try play([song], core: core, rate: 44100), full = 1600.0 / 16384
        #expect(zip(out.left[..<(11025 * 4 - 600)], out.plain).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(tone(out.left[(11025 * 5)..<(11025 * 7)], 1760, 44100) < full * 0.002)
        let steepest = zip(out.left, out.left.dropFirst()).map { abs($0 - $1) }.max()!, usual = zip(out.plain, out.plain.dropFirst()).map { abs($0 - $1) }.max()!
        #expect(steepest <= usual * 1.01)
    }

    @Test func aChangeNeverClicksAndComesBackToTheSameNumbers() throws {
        let song = try FourTones(frames: 88200)
        defer { song.remove() }
        let core = PartsCore()
        core.use([song.sound])
        let out = try play([song], core: core, rate: 44100) { frame in
            core.set([.init(), .init(), .init(), .init(level: (20000..<50000).contains(frame) ? 0 : 1)])
        }
        let steepest = zip(out.left, out.left.dropFirst()).map { abs($0 - $1) }.max()!, usual = zip(out.plain, out.plain.dropFirst()).map { abs($0 - $1) }.max()!
        #expect(steepest <= usual * 1.01)
        #expect(Array(out.left.suffix(20000)) == Array(out.plain.suffix(20000)))
    }

    /// The parts arrive in the middle of a song that is already playing: soft as well.
    @Test func partsThatArriveLateComeSoftly() throws {
        let song = try FourTones(frames: 88200)
        defer { song.remove() }
        let core = PartsCore()
        core.set([.init(), .init(), .init(), .init(level: 0)])
        let out = try play([song], core: core, rate: 44100) { if $0 == 20480 { core.use([song.sound]) } }
        let steepest = zip(out.left, out.left.dropFirst()).map { abs($0 - $1) }.max()!, usual = zip(out.plain, out.plain.dropFirst()).map { abs($0 - $1) }.max()!
        #expect(steepest <= usual * 1.01)
        #expect(out.left[..<20480] == out.plain[..<20480])
        #expect(tone(out.left[30000..<74100], 1760, 44100) < 1600 / 16384 * 0.002)
    }

    @Test(arguments: [false, true]) func aPartIsHeardFromWhereItIsPut(_ headphones: Bool) throws {
        let song = try FourTones(frames: 88200)
        defer { song.remove() }
        for (angle, isRight) in [(Float(90), true), (-90, false)] {
            let core = PartsCore()
            core.headphones = headphones
            core.use([song.sound])
            core.set([.init(level: 0), .init(level: 0), .init(level: 0), .init(level: 1, angle: angle, placing: 1)])
            let out = try play([song], core: core, rate: 48000)
            let l = tone(out.left[40000..<80000], 1760, 48000), r = tone(out.right[40000..<80000], 1760, 48000)
            #expect(isRight ? r > l * 1.5 : l > r * 1.5, "left \(l), right \(r)")
            #expect(max(l, r) > 0.03)
        }
    }

    /// What it costs while four parts are placed, as a share of the time the sound lasts. Only says something with optimized code.
    @Test func itIsCheap() throws {
        let song = try FourTones(frames: 44100 * 4)
        defer { song.remove() }
        let core = PartsCore()
        core.headphones = true
        core.use([song.sound])
        core.set((0..<4).map { .init(level: 0.5, angle: Float($0) * 60 - 90, placing: 1) })
        let begin = ContinuousClock.now
        _ = try play([song], core: core, rate: 48000)
        let took = (ContinuousClock.now - begin) / .seconds(1)
        print("Four placed parts cost \(took / 4 * 100) % of a core, with everything around them")
        #if !DEBUG
        #expect(took < 0.2)
        #endif
    }
}
