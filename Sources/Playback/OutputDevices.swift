import CoreAudio
import Foundation
import Observation

public struct OutputDevice: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case builtIn, bluetooth, airPlay, display, usb, other }
    /// The same after a restart.
    public let id: String
    public let name: String
    public let kind: Kind
}

/// Where sound can go. Core Audio tells when something changes, so nothing is asked again and again.
@MainActor @Observable public final class OutputDevices {
    public private(set) var all: [OutputDevice] = []
    /// The one the Mac has chosen.
    public private(set) var standard: String?
    /// Called with the devices that went away, such as headphones that were pulled out.
    @ObservationIgnored public var onRemoval: ((Set<String>) -> Void)?
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?

    public init() {
        refresh()
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }
        self.listener = listener
        for selector in Self.watched {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
    }

    isolated deinit {
        guard let listener else { return }
        for selector in Self.watched {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
    }

    private static let watched = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]

    private func refresh() {
        let new = Self.numbers().compactMap(Self.describe)
        let gone = Set(all.map(\.id)).subtracting(new.map(\.id))
        if new != all { all = new }
        let chosen = Self.value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
            .flatMap { Self.text($0, kAudioDevicePropertyDeviceUID) }
        // Before `standard` changes, so that the listener still sees which one was in use.
        if !gone.isEmpty { onRemoval?(gone) }
        if chosen != standard { standard = chosen }
    }

    /// Whether it is worn: Bluetooth, which nearly always is, or something in the Mac's own jack.
    public func isOnEars(_ id: String?) -> Bool {
        guard let device = all.first(where: { $0.id == id }) else { return false }
        if device.kind == .bluetooth { return true }
        guard device.kind == .builtIn, let number = Self.number(of: device.id) else { return false }
        var address = Self.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput), source: UInt32 = 0, size = UInt32(4)
        return AudioObjectGetPropertyData(number, &address, 0, nil, &size, &source) == noErr && source == 0x6864_706E // "hdpn"
    }

    nonisolated static func number(of id: String) -> AudioObjectID? { numbers().first { text($0, kAudioDevicePropertyDeviceUID) == id } }

    private nonisolated static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private nonisolated static func numbers() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private nonisolated static func describe(_ number: AudioObjectID) -> OutputDevice? {
        var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(number, &streams, 0, nil, &size) == noErr, size > 0,
              value(number, kAudioDevicePropertyIsHidden, UInt32(0)) != 1,
              let id = text(number, kAudioDevicePropertyDeviceUID), let name = text(number, kAudioObjectPropertyName) else { return nil }
        let kind: OutputDevice.Kind = switch value(number, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
        case kAudioDeviceTransportTypeAirPlay: .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: .display
        case kAudioDeviceTransportTypeUSB: .usb
        default: .other
        }
        return OutputDevice(id: id, name: name, kind: kind)
    }

    private nonisolated static func value<Value: BitwiseCopyable>(_ number: AudioObjectID, _ selector: AudioObjectPropertySelector, _ empty: Value) -> Value? {
        var address = address(selector)
        var value = empty
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(number, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private nonisolated static func text(_ number: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(number, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
