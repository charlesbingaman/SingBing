import AVFAudio
import Foundation
import QuartzCore
import Synchronization

/// The sound as it went in and came out of the equalizer, for the last second or more. The audio thread writes,
/// one view reads, and neither waits for the other.
final class EqualizerTape: @unchecked Sendable {
    /// Of two frames a power, so that a place is found without dividing.
    static let room = 1 << 17
    private let before = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: room)
    private let after = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: room)
    private let gains = UnsafeMutablePointer<Float>.allocate(capacity: room)
    /// How many frames were ever written.
    private let written = Atomic<Int>(0)

    // Fresh memory is only taken once it is touched, so an equalizer that nobody looks at needs none.
    init() {}
    deinit {
        before.deallocate()
        after.deallocate()
        gains.deallocate()
    }

    var end: Int { written.load(ordering: .acquiring) }

    func write(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, _ count: Int) {
        let start = written.load(ordering: .relaxed)
        for frame in 0..<count {
            let place = (start + frame) & (Self.room - 1), sound = SIMD2(left[frame], right[frame])
            (before[place], after[place], gains[place]) = (sound, sound, 1)
        }
        written.store(start + count, ordering: .releasing)
    }

    func write(_ dry: UnsafePointer<SIMD2<Double>>, _ wet: UnsafePointer<SIMD2<Double>>, _ gain: UnsafePointer<Float>, _ count: Int) {
        let start = written.load(ordering: .relaxed)
        for frame in 0..<count {
            let place = (start + frame) & (Self.room - 1)
            (before[place], after[place], gains[place]) = (SIMD2(dry[frame]), SIMD2(wet[frame]), gain[frame])
        }
        written.store(start + count, ordering: .releasing)
    }

    /// Hands over every frame in the range, in order. Frames that are gone already are left out.
    func read(_ range: Range<Int>, _ each: (_ before: SIMD2<Float>, _ after: SIMD2<Float>, _ gain: Float) -> Void) {
        for frame in range {
            let place = frame & (Self.room - 1)
            each(before[place], after[place], gains[place])
        }
    }
}

/// Joins the settings, the audio thread and the meters. One for the whole app, also when the output changes.
public final class EqualizerCore: Sendable {
    private struct Wanted: @unchecked Sendable {
        var equalizer = Equalizer.flat
        var rate = 48000.0
        var targets = EqualizerTargets()
    }
    private let wanted = Mutex(Wanted())
    /// Goes up with every change, so the audio thread only looks when there is something new.
    private let version = Atomic<Int>(0)
    private let watchers = Atomic<Int>(0)
    let tape = EqualizerTape()

    private struct Moment {
        /// The frame on the tape that was made at `time`, in seconds of the system's clock.
        var frame = 0, time = 0.0, rate = 48000.0, latency = 0.0
    }
    private let moment = Mutex(Moment())

    public init(_ equalizer: Equalizer = .flat) { set(equalizer) }
    deinit { wanted.withLock { $0.targets.free() } }

    /// New settings. The sound glides to them.
    public func set(_ equalizer: Equalizer) {
        wanted.withLock {
            $0.equalizer = equalizer
            $0.targets.set(equalizer, rate: $0.rate)
        }
        version.add(1, ordering: .releasing)
    }

    /// The rate of the output, which the curve has to be worked out for.
    public var rate: Double { wanted.withLock { $0.rate } }

    func use(rate: Double) {
        wanted.withLock {
            $0.rate = rate
            $0.targets.set($0.equalizer, rate: rate)
        }
        moment.withLock { ($0.rate, $0.frame, $0.time) = (rate, tape.end, 0) }
        version.add(1, ordering: .releasing)
    }

    /// From the audio unit's work to the ear, in seconds.
    func setLatency(_ seconds: Double) { moment.withLock { $0.latency = seconds } }

    // MARK: For the meters

    /// Only while somebody watches is anything kept.
    func watch(_ isOn: Bool) { watchers.add(isOn ? 1 : -1, ordering: .relaxed) }

    /// The end of what is heard at `time`, on the tape.
    func heard(at time: Double) -> Int {
        let now = moment.withLock { $0 }
        guard now.time > 0 else { return tape.end }
        return min(tape.end, max(0, now.frame + Int((time - now.latency - now.time) * now.rate)))
    }

    // MARK: For the audio thread. It never waits: if somebody holds the lock, the next block tries again.

    func fetch(_ targets: inout EqualizerTargets, newerThan seen: inout Int) -> Bool {
        let newest = version.load(ordering: .acquiring)
        guard newest != seen, wanted.withLockIfAvailable({ targets.copy($0.targets) }) != nil else { return false }
        seen = newest
        return true
    }

    /// - Returns: whether the sound has to go on the tape.
    func beginBlock(_ count: Int, hostTime: UInt64) -> Bool {
        guard watchers.load(ordering: .relaxed) > 0 else { return false }
        if hostTime > 0 {
            let time = AVAudioTime.seconds(forHostTime: hostTime), frame = tape.end
            _ = moment.withLockIfAvailable { ($0.frame, $0.time) = (frame, time) }
        }
        return true
    }

    // MARK: In the engine

    /// Without the mark that it is safe there, a sandboxed app such as this one may not use it (error -3000).
    private static let description = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x73627165,
                                                               componentManufacturer: 0x53696e67, componentFlags: AudioComponentFlags.sandboxSafe.rawValue, componentFlagsMask: 0)
    private static let isRegistered: Bool = {
        AUAudioUnit.registerSubclass(EqualizerUnit.self, as: description, name: "SingBing: Equalizer", version: 1)
        return true
    }()

    /// A node for an engine that plays at this rate. Each engine needs its own.
    func node(rate: Double) -> AVAudioUnitEffect? {
        guard Self.isRegistered else { return nil }
        let node = AVAudioUnitEffect(audioComponentDescription: Self.description)
        use(rate: rate)
        let kernel = EqualizerKernel(core: self, rate: rate)
        let isOurs = node.withAUAudioUnit { unit in
            guard let unit = unit as? EqualizerUnit else { return false }
            unit.kernel = kernel
            return true
        }
        return isOurs ? node : nil
    }
}

/// The equalizer as a part that an audio engine accepts. Two channels, in this process only.
final class EqualizerUnit: AUAudioUnit {
    /// What the render block works with. The system may ask for the block before any of it is there. All of it
    /// is set while the engine stands still.
    private final class Parts: @unchecked Sendable {
        var kernel: EqualizerKernel?
        var buffer: AVAudioPCMBuffer?
        var channels: UnsafePointer<UnsafeMutablePointer<Float>>?
        var most: AUAudioFrameCount = 0
    }
    private let parts = Parts()
    /// Set before the engine runs.
    var kernel: EqualizerKernel? {
        get { parts.kernel }
        set { parts.kernel = newValue }
    }
    private var inputs: AUAudioUnitBusArray!, outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: format)])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: format)])
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var canProcessInPlace: Bool { true }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let buffer = AVAudioPCMBuffer(pcmFormat: outputs[0].format, frameCapacity: maximumFramesToRender)
        (parts.buffer, parts.channels, parts.most) = (buffer, buffer?.floatChannelData, buffer?.frameCapacity ?? 0)
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        { [parts] flags, time, count, _, output, _, pull in
            guard let pull, let channels = parts.channels, count <= parts.most else { return kAudioUnitErr_Uninitialized }
            let list = UnsafeMutableAudioBufferListPointer(output)
            guard list.count == 2 else { return kAudioUnitErr_FormatNotSupported }
            for channel in 0..<2 where list[channel].mData == nil {
                list[channel].mData = UnsafeMutableRawPointer(channels[channel])
                list[channel].mDataByteSize = count * 4
            }
            var pulled = AudioUnitRenderActionFlags()
            let status = pull(&pulled, time, count, 0, output)
            guard status == noErr else { return status }
            guard let left = list[0].mData?.assumingMemoryBound(to: Float.self), let right = list[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let hostTime = time.pointee.mFlags.contains(.hostTimeValid) ? time.pointee.mHostTime : 0
            let changed = parts.kernel?.process(left, right, Int(count), hostTime: hostTime) ?? false
            // Silence that goes in may still ring out.
            if !changed, pulled.contains(.unitRenderAction_OutputIsSilence) { flags.pointee.insert(.unitRenderAction_OutputIsSilence) }
            return noErr
        }
    }
}
