import AVFAudio
import Foundation
import Synchronization

/// The four parts of one song as they lie in memory, for the sound thread: drums, bass, the rest and the voice, each with
/// left and right, at 44.1 kHz. Stretches that aren't taken apart yet are marked, and the original is heard there.
public final class PartsSound: @unchecked Sendable {
    public static let rate = 44100.0
    /// A sample of 1.0.
    public static let full: Float = 16384
    let key: Int
    let parts: UnsafePointer<Int16>, frames: Int, step: Int, done: UnsafePointer<Atomic<Bool>>, count: Int
    private let owner: AnyObject

    /// - Parameters:
    ///   - url: the file, by which the player knows the song.
    ///   - parts: eight numbers for each frame.
    ///   - step: frames in one stretch, and `done` says which of the `count` stretches are ready.
    ///   - owner: holds the memory.
    public init(url: URL, parts: UnsafePointer<Int16>, frames: Int, step: Int, done: UnsafePointer<Atomic<Bool>>, count: Int, owner: AnyObject) {
        key = PartsCore.key(url)
        (self.parts, self.frames, self.step, self.done, self.count, self.owner) = (parts, frames, step, done, count, owner)
    }
    /// Reads one number of every page of a stretch. The parts lie in a file, and the Mac may have put its memory to other use
    /// meanwhile. Here it is read back without the sound thread waiting for it.
    func bringIn(from: Double, to: Double) {
        let first = max(0, Int((from * Self.rate).rounded(.down)) - 4096) * 8, last = min(frames, Int((to * Self.rate).rounded(.up)) + 4096) * 8
        guard first < last else { return }
        var sum = 0
        for i in stride(from: first, to: last, by: 16384 / 2) { sum &+= Int(parts[i]) }
        sum &+= Int(parts[last - 1])
        Self.seen.store(sum, ordering: .relaxed)
    }
    /// Only so that the reading isn't left out as useless.
    private static let seen = Atomic<Int>(0)
    func has(_ frame: Int) -> Bool { done[min(max(frame / step, 0), count - 1)].load(ordering: .acquiring) }
}

/// Makes the voice, the drums, the bass and the rest of a playing song louder, quieter, silent or heard from another place.
///
/// It sits right behind the player's node and only adds or takes away what was changed. While nothing is changed it passes
/// the sound on untouched, number for number, so that it can always be there and never interrupts the music.
public final class PartsCore: @unchecked Sendable {
    public struct Wish: Sendable, Equatable {
        /// 1 as in the song, 0 silent.
        public var level: Float = 1
        /// Degrees from straight ahead, to the right.
        public var angle: Float = 0
        /// How much of it comes from there, and not from where the song has it.
        public var placing: Float = 0
        public init(level: Float = 1, angle: Float = 0, placing: Float = 0) { (self.level, self.angle, self.placing) = (level, angle, placing) }
        var isUntouched: Bool { abs(level - 1) < 1e-4 && placing < 1e-4 }
    }
    public static let partCount = 4

    public init() {}
    deinit { for i in 0..<2 { slot(i) { $0.load(ordering: .relaxed) }.map { Unmanaged<PartsSound>.fromOpaque($0).release() } } }

    static func key(_ url: URL) -> Int { let key = url.standardizedFileURL.path(percentEncoded: false).hashValue; return key == 0 ? 1 : key }

    // MARK: From the app

    private struct Cell: ~Copyable { let level = Atomic<UInt32>(Float(1).bitPattern), angle = Atomic<UInt32>(0), placing = Atomic<UInt32>(0) }
    private let drums = Cell(), bass = Cell(), rest = Cell(), voice = Cell()
    private func cell<T>(_ i: Int, _ body: (borrowing Cell) -> T) -> T { switch i { case 0: body(drums); case 1: body(bass); case 2: body(rest); default: body(voice) } }
    /// The only song the wishes are for, or 0 for every song.
    private let only = Atomic<Int>(0)
    private let onHeadphones = Atomic<Bool>(false)
    private let first = Atomic<UnsafeMutableRawPointer?>(nil), second = Atomic<UnsafeMutableRawPointer?>(nil)
    private func slot<T>(_ i: Int, _ body: (borrowing Atomic<UnsafeMutableRawPointer?>) -> T) -> T { i == 0 ? body(first) : body(second) }
    private let isRendering = Atomic<Bool>(false)
    private let changing = Mutex(())

    /// The songs that can be changed: the playing one and the one after it. The others are let go.
    public func use(_ sounds: [PartsSound]) {
        changing.withLock { _ in
            for i in 0..<2 {
                let new = sounds.indices.contains(i) ? Unmanaged.passRetained(sounds[i]).toOpaque() : nil
                let old = slot(i) { $0.exchange(new, ordering: .sequentiallyConsistent) }
                guard let old else { continue }
                // The sound thread may be reading it for another moment, which is far less than a millisecond.
                while isRendering.load(ordering: .sequentiallyConsistent) { usleep(50) }
                Unmanaged<PartsSound>.fromOpaque(old).release()
            }
        }
        // What the player has ready already will be mixed with these. This may be the main thread, which doesn't wait either.
        Self.readers.async { [self] in bringIn() }
    }
    /// Whether it holds the parts of any song.
    var hasSound: Bool { slot(0) { $0.load(ordering: .relaxed) } != nil }
    private static let readers = DispatchQueue(label: "SingBing.parts", qos: .userInitiated)

    /// The stretches that the player has read ahead, the newest last.
    private struct Stretch { var key: Int, from: Double, to: Double }
    private let ahead = Mutex<[Stretch]>([])
    /// Has the parts of everything that is scheduled in memory. For a start after a long pause. Never on the sound thread.
    func bringIn() { for one in ahead.withLock({ $0 }) { bringIn(one) } }
    private func bringIn(_ one: Stretch) {
        let sound = changing.withLock { _ in
            (0..<2).lazy.compactMap { i in self.slot(i) { $0.load(ordering: .relaxed) }.map { Unmanaged<PartsSound>.fromOpaque($0).takeUnretainedValue() } }.first { $0.key == one.key }
        }
        sound?.bringIn(from: one.from, to: one.to)
    }
    /// Counts from the next block on, and glides there within 40 ms.
    /// - Parameter url: the only song that it is for. Nil for every song, as in karaoke.
    public func set(_ wishes: [Wish], for url: URL? = nil) {
        only.store(url.map(Self.key) ?? 0, ordering: .relaxed)
        for (i, wish) in wishes.prefix(Self.partCount).enumerated() {
            cell(i) { $0.level.store(wish.level.bitPattern, ordering: .relaxed); $0.angle.store(wish.angle.bitPattern, ordering: .relaxed); $0.placing.store(wish.placing.bitPattern, ordering: .relaxed) }
        }
    }
    /// Headphones get Apple's spatial sound, speakers plain left and right.
    public var headphones: Bool { get { onHeadphones.load(ordering: .relaxed) } set { onHeadphones.store(newValue, ordering: .relaxed) } }

    // MARK: From the player

    /// What a scheduled piece of sound is, so that the sound thread finds its place in the parts.
    private struct Mark: ~Copyable {
        let number = Atomic<Int>(0), key = Atomic<Int>(0), seconds = Atomic<UInt64>(0), gain = Atomic<UInt32>(0), fade = Atomic<Int>(0)
    }
    private final class Marks: @unchecked Sendable {
        let all: UnsafeMutablePointer<Mark>
        init() { all = .allocate(capacity: PartsCore.markCount); for i in 0..<PartsCore.markCount { (all + i).initialize(to: Mark()) } }
        deinit { all.deinitialize(count: PartsCore.markCount); all.deallocate() }
    }
    private static let markCount = 1024
    private let marks = Marks()
    private let pieces = Atomic<Int>(0)

    /// The player's own format with two more channels: the number of the piece, and the number of the frame in it. They go the
    /// same way as the sound, so the place is exact whatever the player does, such as pausing, seeking or joining songs.
    static func marked(_ rate: Double) -> AVAudioFormat? {
        AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4).map { AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: $0) }
    }
    /// - Parameter fade: the frames at its start in which the sound comes up.
    func mark(_ buffer: AVAudioPCMBuffer, url: URL, seconds: Double, gain: Float, fade: Int) -> AVAudioPCMBuffer? {
        guard let format = Self.marked(buffer.format.sampleRate), let from = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), let to = out.floatChannelData else { return nil }
        let count = Int(buffer.frameLength)
        out.frameLength = buffer.frameLength
        // Numbers up to here are exact in a sample. After that many pieces the first are long gone.
        let number = pieces.wrappingAdd(1, ordering: .relaxed).newValue & 0xff_ffff | 1 << 23
        let mark = marks.all + number % Self.markCount
        mark.pointee.number.store(0, ordering: .releasing)
        mark.pointee.key.store(Self.key(url), ordering: .relaxed); mark.pointee.seconds.store(seconds.bitPattern, ordering: .relaxed)
        mark.pointee.gain.store(gain.bitPattern, ordering: .relaxed); mark.pointee.fade.store(fade, ordering: .relaxed)
        mark.pointee.number.store(number, ordering: .releasing)
        let stretch = Stretch(key: Self.key(url), from: seconds, to: seconds + Double(count) / buffer.format.sampleRate)
        // Five seconds are read ahead, in pieces of up to four.
        ahead.withLock { $0.append(stretch); if $0.count > 6 { $0.removeFirst() } }
        bringIn(stretch)
        for channel in 0..<2 { to[channel].update(from: from[channel], count: count) }
        to[2].update(repeating: Float(number), count: count)
        for i in 0..<count { to[3][i] = Float(i) }
        return out
    }

    // MARK: On the sound thread

    struct Place { var sound: Unmanaged<PartsSound>, seconds: Double, gain: Float, fade: Int, key: Int }
    func beginBlock() { isRendering.store(true, ordering: .sequentiallyConsistent) }
    func endBlock() { isRendering.store(false, ordering: .sequentiallyConsistent) }
    /// Only between `beginBlock` and `endBlock`.
    func place(_ number: Int) -> Place? {
        guard number > 0 else { return nil }
        let mark = marks.all + number % Self.markCount
        guard mark.pointee.number.load(ordering: .acquiring) == number else { return nil }
        let key = mark.pointee.key.load(ordering: .relaxed)
        for i in 0..<2 {
            guard let raw = slot(i, { $0.load(ordering: .sequentiallyConsistent) }) else { continue }
            let sound = Unmanaged<PartsSound>.fromOpaque(raw)
            guard sound._withUnsafeGuaranteedRef({ $0.key }) == key else { continue }
            return Place(sound: sound, seconds: Double(bitPattern: mark.pointee.seconds.load(ordering: .relaxed)), gain: Float(bitPattern: mark.pointee.gain.load(ordering: .relaxed)),
                         fade: mark.pointee.fade.load(ordering: .relaxed), key: key)
        }
        return nil
    }
    func isMeant(_ key: Int) -> Bool { let only = only.load(ordering: .relaxed); return only == 0 || only == key }
    func wish(_ i: Int) -> Wish {
        cell(i) { Wish(level: Float(bitPattern: $0.level.load(ordering: .relaxed)), angle: Float(bitPattern: $0.angle.load(ordering: .relaxed)), placing: Float(bitPattern: $0.placing.load(ordering: .relaxed))) }
    }

    // MARK: In the engine

    private static let description = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x73627061,
                                                               componentManufacturer: 0x53696e67, componentFlags: AudioComponentFlags.sandboxSafe.rawValue, componentFlagsMask: 0)
    private static let isRegistered: Bool = {
        AUAudioUnit.registerSubclass(PartsUnit.self, as: description, name: "SingBing: Parts", version: 1)
        return true
    }()
    /// A node for an engine that plays at this rate. Each engine needs its own. In: `marked`. Out: two channels.
    func node(rate: Double) -> AVAudioUnitEffect? {
        guard Self.isRegistered else { return nil }
        let node = AVAudioUnitEffect(audioComponentDescription: Self.description), kernel = PartsKernel(core: self, rate: rate)
        let isOurs = node.withAUAudioUnit { unit in
            guard let unit = unit as? PartsUnit else { return false }
            unit.kernel = kernel
            return true
        }
        return isOurs ? node : nil
    }
}

/// The mixing as a part that an audio engine accepts: four channels in, two out, in this process only.
final class PartsUnit: AUAudioUnit {
    private final class Work: @unchecked Sendable {
        var kernel: PartsKernel?
        var input: AVAudioPCMBuffer?, output: AVAudioPCMBuffer?
        var list: UnsafeMutableAudioBufferListPointer?, into: UnsafePointer<UnsafeMutablePointer<Float>>?, out: UnsafePointer<UnsafeMutablePointer<Float>>?
        var most: AUAudioFrameCount = 0
    }
    private let work = Work()
    /// Set before the engine runs.
    var kernel: PartsKernel? { get { work.kernel } set { work.kernel = newValue } }
    private var inputs: AUAudioUnitBusArray!, outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        guard let marked = PartsCore.marked(48000), let plain = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { throw CocoaError(.featureUnsupported) }
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: marked)])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: plain)])
    }
    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var channelCapabilities: [NSNumber]? { [4, 2] }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let input = AVAudioPCMBuffer(pcmFormat: inputs[0].format, frameCapacity: maximumFramesToRender), output = AVAudioPCMBuffer(pcmFormat: outputs[0].format, frameCapacity: maximumFramesToRender)
        (work.input, work.output, work.into, work.out) = (input, output, input?.floatChannelData, output?.floatChannelData)
        work.list = input.map { UnsafeMutableAudioBufferListPointer($0.mutableAudioBufferList) }
        work.most = min(input?.frameCapacity ?? 0, output?.frameCapacity ?? 0)
        work.kernel?.prepare(Int(work.most))
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        { [work] flags, time, count, _, output, _, pull in
            guard let pull, let list = work.list, let into = work.into, let own = work.out, count <= work.most, list.count == 4 else { return kAudioUnitErr_Uninitialized }
            let out = UnsafeMutableAudioBufferListPointer(output)
            guard out.count == 2 else { return kAudioUnitErr_FormatNotSupported }
            for channel in 0..<4 { list[channel].mData = UnsafeMutableRawPointer(into[channel]); list[channel].mDataByteSize = count * 4 }
            for channel in 0..<2 where out[channel].mData == nil {
                out[channel].mData = UnsafeMutableRawPointer(own[channel])
                out[channel].mDataByteSize = count * 4
            }
            var pulled = AudioUnitRenderActionFlags()
            let status = pull(&pulled, time, count, 0, list.unsafeMutablePointer)
            guard status == noErr else { return status }
            guard let left = out[0].mData?.assumingMemoryBound(to: Float.self), let right = out[1].mData?.assumingMemoryBound(to: Float.self),
                  let l = list[0].mData, let r = list[1].mData, let number = list[2].mData?.assumingMemoryBound(to: Float.self), let frame = list[3].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            memcpy(left, l, Int(count) * 4)
            memcpy(right, r, Int(count) * 4)
            let changed = work.kernel?.process(left, right, number, frame, Int(count)) ?? false
            if !changed, pulled.contains(.unitRenderAction_OutputIsSilence) { flags.pointee.insert(.unitRenderAction_OutputIsSilence) }
            return noErr
        }
    }
}
