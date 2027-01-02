import AudioToolbox
import CoreAudio
import Foundation
import Observation

/// The volume of the whole Mac, for songs that Apple's player plays, because that has none of its own.
///
/// It changes only when `set`, `roll`, `step` or `isMuted` is used. Anything else that turns the volume, such as the
/// Mac's own keys, arrives here by itself.
@MainActor @Observable public final class MacVolume {
    /// 0 to 1, as the Mac's own slider shows it. Nil if these speakers have no volume that the Mac can turn, as
    /// with many screens and audio interfaces.
    public private(set) var level: Double?
    public private(set) var isMuted = false
    public var canMute: Bool { muteIsThere }

    private var muteIsThere = false
    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    /// Speakers round the volume to their own steps. Right after a turn that must not pull a slow swipe back.
    @ObservationIgnored private var turned = ContinuousClock.now - .seconds(9)
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let standard = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    private static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let mute = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    public init() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }
        self.listener = listener
        listen(Self.system, Self.standard, true)
        refresh()
    }

    isolated deinit {
        listen(Self.system, Self.standard, false)
        listenToDevice(false)
    }

    /// Freely, not in the Mac's sixteen steps. Turning it up ends a mute.
    public func set(_ new: Double) {
        guard let level, new.isFinite else { return }
        let target = min(max(new, 0), 1)
        if isMuted, target > level { mute(false) }
        var value = Float32(target), address = Self.volume
        if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr { (self.level, turned) = (target, .now) }
    }

    /// The roller or the scroll wheel moved by a part of its whole way.
    public func roll(by part: Double) { if let level { set(level + part) } }

    /// One press of a key: 32 steps from silent to full. It lands on whole steps.
    public func step(up: Bool) {
        guard let level else { return }
        let place = level * 32
        set((up ? (place + 0.01).rounded(.down) + 1 : (place - 0.01).rounded(.up) - 1) / 32)
    }

    public func mute(_ on: Bool) {
        var value: UInt32 = on ? 1 : 0, address = Self.mute
        if muteIsThere, AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr { isMuted = on }
    }

    private func refresh() {
        let now = Self.read(Self.system, Self.standard, AudioObjectID(kAudioObjectUnknown)) ?? AudioObjectID(kAudioObjectUnknown)
        if now != device {
            listenToDevice(false)
            device = now
            listenToDevice(true)
        }
        let level = Self.canSet(device, Self.volume) ? Self.read(device, Self.volume, Float32(0)).map { Double(min(max($0, 0), 1)) } : nil
        let canMute = Self.canSet(device, Self.mute)
        let isMuted = canMute && Self.read(device, Self.mute, UInt32(0)) == 1
        let isRounded = if let level, let mine = self.level { abs(level - mine) < 0.03 && .now - turned < .milliseconds(500) } else { false }
        if level != self.level, !isRounded { self.level = level }
        if canMute != muteIsThere { muteIsThere = canMute }
        if isMuted != self.isMuted { self.isMuted = isMuted }
    }

    private func listenToDevice(_ on: Bool) {
        guard device != kAudioObjectUnknown else { return }
        for address in [Self.volume, Self.mute] { listen(device, address, on) }
    }

    private func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ on: Bool) {
        guard let listener else { return }
        var address = address
        if on { AudioObjectAddPropertyListenerBlock(object, &address, .main, listener) } else { AudioObjectRemovePropertyListenerBlock(object, &address, .main, listener) }
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func canSet(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address, answer = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &address) && AudioObjectIsPropertySettable(object, &address, &answer) == noErr && answer.boolValue
    }

    private static func read<Value: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ empty: Value) -> Value? {
        var address = address, value = empty, size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}
