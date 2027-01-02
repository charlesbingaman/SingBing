import AudioToolbox
import Foundation

/// The arithmetic of `PartsCore`, for one engine at one rate. Everything here belongs to the sound thread: no locks, no
/// waiting, no new memory.
final class PartsKernel: @unchecked Sendable {
    private let core: PartsCore, rate: Double, step: Double

    /// Reads between the samples of the parts. With the same rate and no fraction it isn't needed.
    private let taps: Int, table: UnsafeMutablePointer<Float>
    private static let phases = 512

    private var levels = SIMD4<Float>(repeating: 1), placings = SIMD4<Float>.zero
    private var toLeft = SIMD4<Float>(repeating: 1), toRight = SIMD4<Float>(repeating: 1)
    /// 1 where the song is taken apart.
    private var ready: Float = 0
    /// The song that was mixed last, or what was heard instead of one.
    private var key = PartsKernel.nothing
    private static let nothing = 0, unchanged = -1, unknown = -2
    private let smooth: Float

    /// For headphones: what each side of each part gives to the spatial mixer, and what comes back.
    private var feed: UnsafeMutablePointer<Float>, around: UnsafeMutablePointer<Float>, most = 0
    private let list = AudioBufferList.allocate(maximumBuffers: 2)
    private var space: AudioUnit?
    private var time = 0.0, tail = 0
    /// Makes the spatial mixer as loud as the song itself.
    private static let spaceGain: Float = 0.7

    init(core: PartsCore, rate: Double) {
        (self.core, self.rate) = (core, rate)
        step = PartsSound.rate / rate
        smooth = Float(1 - exp(-1 / (0.013 * rate)))
        // For a slow output, such as a headset on a call, the filter also takes away what that output can't play.
        let ratio = min(1, rate / PartsSound.rate), cutoff = ratio < 1 ? ratio * 0.94 : 1
        taps = Int((32 / ratio).rounded(.up) / 2) * 2
        table = .allocate(capacity: (Self.phases + 1) * taps)
        let half = Double(taps / 2), beta = 9.0
        func bessel(_ x: Double) -> Double { var (sum, term) = (1.0, 1.0); for k in 1..<40 { term *= (x / 2 / Double(k)) * (x / 2 / Double(k)); sum += term }; return sum }
        for phase in 0...Self.phases {
            let row = table + phase * taps
            var sum = 0.0
            for t in 0..<taps {
                let x = Double(t) - half + 1 - Double(phase) / Double(Self.phases), inside = 1 - (x / half) * (x / half)
                let sinc = abs(x) < 1e-9 ? cutoff : sin(.pi * cutoff * x) / (.pi * x)
                let value = inside > 0 ? sinc * bessel(beta * inside.squareRoot()) / bessel(beta) : 0
                row[t] = Float(value); sum += value
            }
            for t in 0..<taps { row[t] /= Float(sum) }
        }
        feed = .allocate(capacity: 0); around = .allocate(capacity: 0)
    }
    deinit {
        if let space { AudioUnitUninitialize(space); AudioComponentInstanceDispose(space) }
        table.deallocate(); feed.deallocate(); around.deallocate(); free(list.unsafeMutablePointer)
    }

    /// While the engine stands still.
    func prepare(_ most: Int) {
        guard most > self.most else { return }
        feed.deallocate(); around.deallocate()
        feed = .allocate(capacity: 8 * most); feed.initialize(repeating: 0, count: 8 * most)
        around = .allocate(capacity: 2 * most); around.initialize(repeating: 0, count: 2 * most)
        self.most = most
        if let space { AudioUnitUninitialize(space); AudioComponentInstanceDispose(space) }
        space = makeSpace()
    }

    /// - Returns: whether the sound was changed.
    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ number: UnsafePointer<Float>, _ frame: UnsafePointer<Float>, _ count: Int) -> Bool {
        let w = (core.wish(0), core.wish(1), core.wish(2), core.wish(3))
        let isWished = !(w.0.isUntouched && w.1.isUntouched && w.2.isUntouched && w.3.isUntouched)
        let off = levels - 1, isSettled = (off * off).max() < 1e-7 && placings.max() < 1e-4
        if !isWished, isSettled, tail == 0 {
            (levels, placings, key) = (SIMD4(repeating: 1), .zero, Self.unchanged)
            return false
        }
        guard count <= most else { return false }
        core.beginBlock()
        defer { core.endBlock() }
        let ear = core.headphones && space != nil
        if ear { feed.update(repeating: 0, count: 8 * most) }
        let angles = SIMD4(w.0.angle, w.1.angle, w.2.angle, w.3.angle)
        var wantLeft = SIMD4<Float>.zero, wantRight = SIMD4<Float>.zero
        for p in 0..<4 { let x = sin(angles[p] * .pi / 180); wantLeft[p] = (1 - x).squareRoot(); wantRight[p] = (1 + x).squareRoot() }

        var at = 0
        while at < count {
            // A block can hold the end of one piece and the beginning of the next, or a moment of silence between them.
            let mark = number[at], from = frame[at]
            var end = count
            if number[end - 1] != mark || frame[end - 1] != from + Float(end - 1 - at) {
                end = at + 1
                while end < count, number[end] == mark, frame[end] == from + Float(end - at) { end += 1 }
            }
            if let place = core.place(Int(mark)) {
                let isMeant = core.isMeant(place.key)
                let wantLevel = isMeant ? SIMD4(w.0.level, w.1.level, w.2.level, w.3.level) : SIMD4(repeating: 1), wantPlacing = isMeant ? SIMD4(w.0.placing, w.1.placing, w.2.placing, w.3.placing) : .zero
                place.sound._withUnsafeGuaranteedRef { sound in
                    mix(sound, place, Double(from), at, end, left, right, wantLevel, wantPlacing, wantLeft, wantRight, ear)
                }
            } else { key = mark > 0 ? Self.unknown : Self.nothing }
            at = end
        }
        if ear {
            if placings.max() > 1e-4 { tail = 8 }
            if tail > 0 { tail -= 1; surround(angles, count, left, right) }
        } else { tail = 0 }
        // Two parts pulled close can add up to more than full. Their tops are rounded off, not cut.
        for i in 0..<count { left[i] = Self.soft(left[i]); right[i] = Self.soft(right[i]) }
        return true
    }

    private func mix(_ sound: PartsSound, _ place: PartsCore.Place, _ from: Double, _ begin: Int, _ end: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>,
                     _ wantLevel: SIMD4<Float>, _ wantPlacing: SIMD4<Float>, _ wantLeft: SIMD4<Float>, _ wantRight: SIMD4<Float>, _ ear: Bool) {
        let start = (place.seconds + from / rate) * PartsSound.rate, half = taps / 2
        let isReady = sound.has(Int(start)) && sound.has(min(sound.frames - 1, Int(start + Double(end - begin) * step) + half))
        if key != place.key {
            // A new song begins with its voice already where it should be. In the middle of one, everything glides.
            (ready, toLeft, toRight) = (isReady && key != Self.unknown ? 1 : 0, wantLeft, wantRight)
            if key != Self.unchanged { (levels, placings) = (wantLevel, wantPlacing) }
            key = place.key
        }
        let goal: Float = isReady ? 1 : 0
        if goal == 0, ready < 1e-4 {
            ready = 0
            (levels, placings, toLeft, toRight) = (wantLevel, wantPlacing, wantLeft, wantRight)
            return
        }
        let isExact = abs(step - 1) < 1e-12 && abs(start - start.rounded()) < 1e-4
        let scale = place.gain / PartsSound.full, parts = sound.parts, frames = sound.frames
        let odd = SIMD4(1, 3, 5, 7), even = SIMD4(0, 2, 4, 6)
        for i in begin..<end {
            ready += (goal - ready) * smooth
            levels += (wantLevel - levels) * smooth
            placings += (wantPlacing - placings) * smooth
            toLeft += (wantLeft - toLeft) * smooth
            toRight += (wantRight - toRight) * smooth
            let x = start + Double(i - begin) * step
            var all = SIMD8<Float>.zero
            if isExact {
                let f = Int(x.rounded())
                if f >= 0, f < frames { all = SIMD8<Float>(UnsafeRawPointer(parts + f * 8).loadUnaligned(as: SIMD8<Int16>.self)) }
            } else {
                let whole = x.rounded(.down), phase = (x - whole) * Double(Self.phases), row = Int(phase), blend = Float(phase - Double(row))
                let a = table + row * taps, b = table + min(row + 1, Self.phases) * taps, first = Int(whole) - half + 1
                for t in max(0, -first)..<max(max(0, -first), min(taps, frames - first)) {
                    all.addProduct(SIMD8<Float>(UnsafeRawPointer(parts + (first + t) * 8).loadUnaligned(as: SIMD8<Int16>.self)), a[t] + (b[t] - a[t]) * blend)
                }
            }
            var k = scale * ready
            let into = Int(from) + i - begin
            if into < place.fade { k *= Float(into) / Float(place.fade) }
            all *= k
            let l = all[even], r = all[odd]
            let stays = levels * (1 - placings) - 1, goes = levels * placings
            var (outLeft, outRight) = ((l * stays).sum(), (r * stays).sum())
            if ear {
                let sl = l * goes, sr = r * goes
                for p in 0..<4 { feed[p * 2 * most + i] = sl[p]; feed[(p * 2 + 1) * most + i] = sr[p] }
            } else {
                let middle = (l + r) * 0.5 * goes
                outLeft += (middle * toLeft).sum()
                outRight += (middle * toRight).sum()
            }
            left[i] += outLeft
            right[i] += outRight
        }
    }

    /// Nothing happens below 0.9. Above, it bends toward 1.
    private static func soft(_ x: Float) -> Float { let a = abs(x); guard a > 0.9 else { return x }; let over = (a - 0.9) / 0.1; return (x < 0 ? -1 : 1) * (0.9 + 0.1 * over / (1 + over)) }

    // MARK: Headphones

    private func surround(_ angles: SIMD4<Float>, _ count: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        guard let space else { return }
        for p in 0..<4 { for side in 0..<2 {
            let angle = remainder(angles[p] + (side == 0 ? -18 : 18), 360)
            AudioUnitSetParameter(space, AudioUnitParameterID(kSpatialMixerParam_Azimuth), kAudioUnitScope_Input, AudioUnitElement(p * 2 + side), angle, 0)
        } }
        var flags = AudioUnitRenderActionFlags(), stamp = AudioTimeStamp()
        stamp.mSampleTime = time; stamp.mFlags = .sampleTimeValid
        list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: around)
        list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: around + most)
        if AudioUnitRender(space, &flags, &stamp, 0, UInt32(count), list.unsafeMutablePointer) == noErr {
            for i in 0..<count { left[i] += around[i] * Self.spaceGain; right[i] += around[most + i] * Self.spaceGain }
        }
        time += Double(count)
    }

    /// Apple's own spatial mixer with eight small sources, the two sides of each part 36° apart.
    private func makeSpace() -> AudioUnit? {
        var what = AudioComponentDescription(componentType: kAudioUnitType_Mixer, componentSubType: kAudioUnitSubType_SpatialMixer, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &what), AudioComponentInstanceNew(component, &made) == noErr, let unit = made else { return nil }
        func put<T: BitwiseCopyable>(_ id: AudioUnitPropertyID, _ scope: AudioUnitScope, _ bus: Int, _ value: T) -> Bool {
            var value = value
            return AudioUnitSetProperty(unit, id, scope, AudioUnitElement(bus), &value, UInt32(MemoryLayout<T>.size)) == noErr
        }
        func format(_ channels: UInt32) -> AudioStreamBasicDescription {
            .init(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
        }
        var good = put(kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, UInt32(8))
        good = put(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, format(2)) && good
        good = put(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, UInt32(most)) && good
        good = put(kAudioUnitProperty_SpatialMixerOutputType, kAudioUnitScope_Global, 0, AUSpatialMixerOutputType.spatialMixerOutputType_Headphones.rawValue) && good
        for bus in 0..<8 {
            good = put(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, bus, format(1)) && good
            good = put(kAudioUnitProperty_SpatializationAlgorithm, kAudioUnitScope_Input, bus, AUSpatializationAlgorithm.spatializationAlgorithm_UseOutputType.rawValue) && good
            good = put(kAudioUnitProperty_SpatialMixerSourceMode, kAudioUnitScope_Input, bus, AUSpatialMixerSourceMode.spatialMixerSourceMode_PointSource.rawValue) && good
            good = put(kAudioUnitProperty_SpatialMixerRenderingFlags, kAudioUnitScope_Input, bus, UInt32(0)) && good
            let callback = AURenderCallbackStruct(inputProc: { from, _, _, _, count, list in
                guard let list else { return noErr }
                for buffer in UnsafeMutableAudioBufferListPointer(list) { if let data = buffer.mData { memcpy(data, from, Int(count) * 4) } }
                return noErr
            }, inputProcRefCon: feed + bus * most)
            good = put(kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, bus, callback) && good
            // A source without a distance sits inside the head and has no direction.
            good = AudioUnitSetParameter(unit, AudioUnitParameterID(kSpatialMixerParam_Distance), kAudioUnitScope_Input, AudioUnitElement(bus), 1, 0) == noErr && good
        }
        guard good, AudioUnitInitialize(unit) == noErr else { AudioComponentInstanceDispose(unit); return nil }
        return unit
    }
}
