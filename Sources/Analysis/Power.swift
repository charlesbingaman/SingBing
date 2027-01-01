import Foundation
import IOKit.ps
import notify

/// How much measuring the Mac can take right now.
public enum Allowance: Sendable, Equatable {
    /// Everything that is waiting.
    case all
    /// On battery: only the first songs that play next.
    case next(Int)
    /// Hot.
    case nothing
}

public protocol PowerSensing: Sendable {
    func allowance() -> Allowance
    /// Says when to ask again. Nothing is polled.
    func changes() -> AsyncStream<Void>
}

public struct MacPower: PowerSensing {
    public init() {}

    public func allowance() -> Allowance {
        let info = ProcessInfo.processInfo
        return Self.allowance(heat: info.thermalState, saving: info.isLowPowerModeEnabled, onBattery: Self.isOnBattery)
    }

    static func allowance(heat: ProcessInfo.ThermalState, saving: Bool, onBattery: Bool) -> Allowance {
        if heat == .serious || heat == .critical { return .nothing }
        if saving { return .next(1) }
        return onBattery ? .next(2) : .all
    }

    private static var isOnBattery: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMBatteryPowerKey
    }

    public func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
            var token: Int32 = 0
            notify_register_dispatch(kIOPSNotifyPowerSource, &token, .global(qos: .utility)) { _ in stream.yield() }
            let watching = [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange].map { name in
                Task { for await _ in NotificationCenter.default.notifications(named: name).map({ _ in }) { stream.yield() } }
            }
            let registered = token
            stream.onTermination = { _ in
                notify_cancel(registered)
                for task in watching { task.cancel() }
            }
        }
    }
}
