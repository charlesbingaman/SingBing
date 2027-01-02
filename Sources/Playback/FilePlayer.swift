import AVFAudio
import CoreAudio
import Foundation
import QuartzCore
import Synchronization

/// Plays ordinary audio files through one engine, without gaps.
///
/// Songs are read a few seconds ahead in large pieces, and the sound hardware asks for big blocks, so the
/// processor sleeps most of the time. Paused, the hardware is let go and nothing runs at all.
public actor FilePlayer: SongPlayer {
    public nonisolated let events: AsyncStream<PlayerEvent>
    private let report: AsyncStream<PlayerEvent>.Continuation

    private var engine = AVAudioEngine()
    private var node = AVAudioPlayerNode()
    private let parts: PartsCore?
    private let equalizer: EqualizerCore?
    private var format: AVAudioFormat?
    private var device: String?
    private var gain: Float = 1
    private var observer: (any NSObjectProtocol)?

    private var stream: SongStream?
    private var next: Sound?
    private var isPlaying = false
    /// Raised whenever everything that was scheduled is thrown away, so that its late answers are ignored.
    private var run = 0

    private struct Scheduled {
        let item: Int
        let number: Int
        let seconds: Double
        /// On the node's own count of frames.
        let start: Int64
        let length: Int64
        let buffer: AVAudioPCMBuffer
    }
    private var scheduled: [Scheduled] = []
    private var end: Int64 = 0
    private var clock = SongClock() { didSet { showWindow() } }

    /// What the visualizer may look at. The pieces are never written to once they are scheduled, so they can
    /// be read from another thread. They are there anyway, so this costs nothing while nobody looks.
    private struct Window: @unchecked Sendable {
        var pieces: [Scheduled] = []
        /// Which song the clock speaks of.
        var number = 0
        var clock = SongClock()
        var rate = 0.0
    }
    private nonisolated let window = Mutex(Window())
    /// The piece before the current one, for the moment just after a join.
    private var passed: Scheduled?

    /// Smaller answers faster, bigger sleeps longer. Measured on the Mac's own speakers:
    /// 512 is heard after 51 ms and costs 0.63 % of a core, 1024 101 ms and 0.32 %, 2048 208 ms and 0.17 %.
    static let blockFrames: UInt32 = 1024
    /// The first piece is short so that it is heard at once.
    static let firstPiece = 0.25, piece = 4.0, ahead = 5.0

    public init(parts: PartsCore? = nil, equalizer: EqualizerCore? = nil) {
        (self.parts, self.equalizer) = (parts, equalizer)
        (events, report) = AsyncStream.makeStream()
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        report.finish()
    }

    // MARK: What it is told

    public func start(_ sound: Sound, at seconds: Double, playing: Bool) async {
        next = nil
        await load(sound, at: seconds, playing: playing)
    }

    public func lineUp(_ sound: Sound?) async {
        next = sound
        guard let stream, let playing = scheduled.first else { return }
        let newest = stream.newest
        if newest.number > playing.number {
            // It was read already. Going back to the place now heard throws it away.
            if newest.sound != sound { await seek(to: place()) }
        } else if stream.isDone, let sound {
            do {
                try stream.goOn(with: sound)
                lateFault = nil
                fill()
            } catch { lateFault = error }
        } else {
            stream.lineUp = sound
        }
    }

    public func play() async {
        guard !isPlaying, stream != nil else { return }
        // After a long pause the parts of the song may have left the memory.
        parts?.bringIn()
        isPlaying = true
        run(from: clock.seconds)
    }

    public func pause() async {
        guard isPlaying else { return }
        isPlaying = false
        setClock(place(), running: false)
        let current = run
        await hush()
        guard current == run, !isPlaying else { return }
        node.pause()
        engine.pause()
        node.volume = gain
    }

    public func seek(to seconds: Double) async {
        guard let sound = current else { return }
        await load(sound, at: seconds, playing: isPlaying)
    }

    public func stop() async {
        run += 1
        heading = nil
        isPlaying = false
        next = nil
        clear()
        engine.stop()
        setClock(0, running: false, item: nil)
    }

    public func setGain(_ gain: Float) {
        self.gain = gain
        // The first order of all. Opening the output takes 80 ms, better now than at the first song.
        _ = try? prepare()
        node.volume = gain
    }

    public nonisolated func soundNow(_ count: Int, at time: Double) -> SoundNow? {
        let now = window.withLock { $0 }
        guard now.clock.isRunning, count > 0, let here = now.pieces.first(where: { $0.number == now.number }) else { return nil }
        let end = here.start + Int64((now.clock.seconds(at: time) - here.seconds) * now.rate)
        var samples = [Float](repeating: 0, count: count)
        for piece in now.pieces {
            guard let data = piece.buffer.floatChannelData else { continue }
            let first = max(piece.start, end - Int64(count)), last = min(piece.start + piece.length, end)
            guard first < last else { continue }
            let (from, to) = (Int(first - piece.start), Int(first - end) + count)
            for place in 0..<Int(last - first) { samples[to + place] = (data[0][from + place] + data[1][from + place]) / 2 }
        }
        return SoundNow(samples: samples, sampleRate: now.rate)
    }

    private func showWindow() {
        let new = Window(pieces: [passed].compactMap { $0 } + scheduled, number: scheduled.first?.number ?? 0, clock: clock, rate: format?.sampleRate ?? 0)
        window.withLock { $0 = new }
    }

    public func setOutput(_ device: String?) async {
        guard device != self.device else { return }
        self.device = device
        await rebuild()
    }

    // MARK: How it does it

    private var current: Sound?
    /// Where a load is going while it waits for the old sound to fade. If the device changes just then, it goes there, not back.
    private var heading: (sound: Sound, seconds: Double)?

    private func load(_ sound: Sound, at seconds: Double, playing: Bool) async {
        run += 1
        let mine = run
        heading = (sound, seconds)
        do {
            let format = try prepare()
            // Read first, while the old place still sounds, so that the silence between is as short as can be.
            let fresh = try SongStream(sound, at: seconds, format: format)
            fresh.lineUp = next
            let pieces = try fresh.read(AVAudioFrameCount(Self.firstPiece * format.sampleRate))
            // A header can promise more than there is. Started at its end, a song may well be empty.
            if pieces.isEmpty, !(seconds > 0) { throw SongStream.empty(sound) }
            if isPlaying, engine.isRunning {
                await hush()
                guard mine == run else { return }
            }
            clear()
            current = sound
            heading = nil
            stream = fresh
            isPlaying = playing
            schedule(pieces)
            clock = SongClock(item: sound.item, seconds: pieces.first?.seconds ?? seconds)
            if playing { run(from: clock.seconds) } else { setClock(clock.seconds, running: false) }
            if pieces.isEmpty { finished() }
        } catch {
            heading = nil
            clear()
            isPlaying = false
            fail(error, item: sound.item)
        }
    }

    /// Lets the sound out and fills up what comes after it.
    private func run(from seconds: Double) {
        do {
            node.volume = gain
            if !engine.isRunning { try engine.start() }
            equalizer?.setLatency(latency)
            try node.playAudio()
            // The hardware needs a moment before it can say where it is. Until then a good guess, then the truth.
            setClock(seconds, running: true, time: CACurrentMediaTime() + lead + latency)
            let mine = run
            // It sounds already. Whoever called doesn't have to wait for the next seconds to be read.
            Task { if mine == self.run { self.fill() } }
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                self.correctClock(mine)
            }
        } catch {
            isPlaying = false
            fail(error)
        }
    }

    /// From one block to the next the mixer glides to a new volume, so this ends without a click.
    private func hush() async {
        guard engine.isRunning else { return }
        node.volume = 0
        try? await Task.sleep(for: .seconds(1.25 * Double(Self.blockFrames) / (format?.sampleRate ?? 48000)))
    }

    private func clear() {
        node.stop()
        scheduled = []
        passed = nil
        end = 0
        stream = nil
        lateFault = nil
    }

    private func schedule(_ pieces: [SongStream.Piece]) {
        for piece in pieces {
            // With its place in the song beside the sound, for `PartsCore`.
            guard let buffer = parts == nil ? piece.buffer : parts?.mark(piece.buffer, url: piece.url, seconds: piece.exact, gain: piece.gain, fade: piece.fade) else { continue }
            let length = Int64(buffer.frameLength)
            scheduled.append(Scheduled(item: piece.item, number: piece.number, seconds: piece.seconds, start: end, length: length, buffer: buffer))
            end += length
            let mine = run
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                Task { await self.heard(mine) }
            }
        }
        showWindow()
    }

    /// Keeps a few seconds ready. Only the end of a piece wakes this up.
    private func fill() {
        guard let stream, let format else { return }
        do {
            while !stream.isDone, Double(end - (heardFrames() ?? scheduled.first?.start ?? 0)) / format.sampleRate < Self.ahead {
                schedule(try stream.read(AVAudioFrameCount(Self.piece * format.sampleRate)))
            }
        } catch { lateFault = error }
    }
    /// A fault in what is read ahead is told only when the good part has been heard.
    private var lateFault: (any Error)?

    private func heard(_ which: Int) {
        guard which == run, !scheduled.isEmpty else { return }
        let old = scheduled.removeFirst()
        passed = old
        defer { showWindow() }
        if let new = scheduled.first {
            if new.number != old.number {
                current = nextSound(after: old, new)
                next = nil
                report.yield(.movedOn(from: old.item, to: new.item))
                setClock(new.seconds, running: isPlaying, item: new.item)
                correctClock(run)
            }
            fill()
        } else if stream?.isDone == true || lateFault != nil { finished() } else { fill() }
    }

    private func nextSound(after old: Scheduled, _ new: Scheduled) -> Sound? {
        if let next, next.item == new.item { return next }
        return stream?.newest.sound
    }

    private func finished() {
        let item = current?.item ?? 0
        let fault = lateFault
        lateFault = nil
        isPlaying = false
        run += 1
        clear()
        engine.pause()
        setClock(place(), running: false)
        if let fault { fail(fault, item: item) } else { report.yield(.ended(item)) }
    }

    private func fail(_ error: any Error, item: Int? = nil) {
        let fault = error as? SongStream.Fault
        report.yield(.failed(fault?.item ?? item ?? current?.item ?? 0, fault?.reason ?? error.localizedDescription))
    }

    // MARK: Time

    /// The engine works this far ahead of what is heard, measured at every block size.
    private var lead: Double { 4.75 * Double(Self.blockFrames) / (format?.sampleRate ?? 48000) }
    private var latency: Double { engine.outputNode.presentationLatency }

    /// Frames of the schedule that have left the node, or nil while the hardware is silent.
    private func heardFrames() -> Int64? {
        guard engine.isRunning, let now = node.lastRenderTime, now.isSampleTimeValid, let own = node.playerTime(forNodeTime: now) else { return nil }
        return own.sampleTime
    }

    private func place() -> Double { clock.seconds(at: CACurrentMediaTime()) }

    private func correctClock(_ which: Int) {
        guard which == run, isPlaying, let format, let now = node.lastRenderTime, now.isHostTimeValid,
              let own = node.playerTime(forNodeTime: now), let first = scheduled.first else { return }
        let seconds = first.seconds + Double(own.sampleTime - first.start) / format.sampleRate
        let time = AVAudioTime.seconds(forHostTime: now.hostTime) + latency
        // Small differences are not worth a redraw.
        if abs(clock.seconds(at: time) - seconds) > 0.003 { setClock(seconds, running: true, time: time) }
    }

    private func setClock(_ seconds: Double, running: Bool, item: Int?? = .none, time: Double = CACurrentMediaTime()) {
        clock = SongClock(item: item ?? current?.item, seconds: seconds, time: time, isRunning: running)
        report.yield(.clock(clock))
    }

    // MARK: The engine

    /// The engine in the format of the device, connected and ready.
    private func prepare() throws -> AVAudioFormat {
        if let format { return format }
        let fresh = AVAudioEngine()
        let player = AVAudioPlayerNode()
        fresh.attach(player)
        if let device, let id = OutputDevices.number(of: device) { try fresh.outputNode.withAUAudioUnit { try $0.setDeviceID(id) } }
        fresh.outputNode.withAudioUnit { unit in
            guard let unit else { return }
            // A wish: a device that can't do it keeps its own size.
            var frames = Self.blockFrames
            AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, UInt32(MemoryLayout<UInt32>.size))
        }
        let rate = fresh.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw SongStream.Fault(item: current?.item ?? 0, reason: "There is no sound output.")
        }
        // The parts of the song first, then the equalizer. The volume comes after both.
        var last: AVAudioNode = player
        if let parts {
            guard let marked = PartsCore.marked(rate), let mix = parts.node(rate: rate) else { throw SongStream.Fault(item: current?.item ?? 0, reason: "The sound can't be set up.") }
            fresh.attach(mix)
            try fresh.connectNode(player, to: mix, format: marked)
            last = mix
        }
        if let effect = equalizer?.node(rate: rate) {
            fresh.attach(effect)
            try fresh.connectNode(last, to: effect, format: stereo)
            last = effect
        }
        try fresh.connectNode(last, to: fresh.mainMixerNode, format: stereo)
        player.volume = gain
        fresh.prepare()
        (engine, node, format) = (fresh, player, stereo)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: fresh, queue: nil) { [weak self] _ in
            guard let self else { return }
            Task { await self.rebuild() }
        }
        return stereo
    }

    /// The device changed, or its format did. The song goes on where it was.
    func rebuild() async {
        let (seconds, playing, sound) = (heading?.seconds ?? place(), isPlaying, heading?.sound ?? current)
        run += 1
        clear()
        engine.stop()
        format = nil
        guard let sound else { return }
        await load(sound, at: seconds, playing: playing)
    }
}
