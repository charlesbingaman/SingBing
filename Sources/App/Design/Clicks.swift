import AppKit
import OSLog
import SwiftUI

/// Every click that can be felt in the trackpad comes from here, so that two never come too close together.
/// The rules are in docs/design-system/HAPTICS.md.
@MainActor final class Clicks {
    enum Kind: String, Comparable {
        /// One step of a scale passed, landed on a place that matters, or reached the end.
        case tick, stop, edge
        private var pattern: NSHapticFeedbackManager.FeedbackPattern { switch self { case .tick: .generic; case .stop: .alignment; case .edge: .levelChange } }
        fileprivate func perform() { NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now) }
        static func < (a: Kind, b: Kind) -> Bool { a.weight < b.weight }
        private var weight: Int { switch self { case .tick: 0; case .stop: 1; case .edge: 2 } }
    }
    struct Click: Equatable { var control: String, kind: Kind, time: Double }

    static let shared = Clicks()
    /// Seconds between any two clicks. One that would come sooner is left out. Only the progress bar may be faster.
    static let apart = 0.09
    private static let log = Logger(subsystem: "SingBing", category: "clicks")

    /// The setting "Trackpad clicks".
    var isOn = true
    private var last = -Double.infinity
    private let perform: (Kind) -> Void
    /// For tests, which have no hand and can't feel anything.
    var heard: ((Click) -> Void)?
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var hand: () -> Bool = { Clicks.isByHand }

    init(perform: @escaping (Kind) -> Void = { $0.perform() }) { self.perform = perform }

    /// - Parameter isByHand: whether fingers move it right now. Nothing clicks by itself.
    /// - Returns: whether it clicked.
    @discardableResult func click(_ kind: Kind, _ control: String, at now: Double? = nil, apart: Double = Clicks.apart, isByHand: Bool? = nil) -> Bool {
        let now = now ?? clock()
        guard isOn, isByHand ?? hand(), now - last >= apart - 1e-6 else { return false }
        last = now
        perform(kind)
        Self.log.info("click \(control, privacy: .public) \(kind.rawValue, privacy: .public) \(now, format: .fixed(precision: 3), privacy: .public)")
        heard?(Click(control: control, kind: kind, time: now))
        return true
    }

    /// Whether the event that is being answered comes from a pointer that moves something, and not from a key or from
    /// a scroll that runs on by itself. The Mac leaves the click out if no finger is on a trackpad that can click.
    static var isByHand: Bool { NSApp?.currentEvent.map(isByHand) ?? false }
    static func isByHand(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .magnify, .pressure: true
        // A wheel has no phase.
        case .scrollWheel: event.phase != [] && event.momentumPhase == []
        default: false
        }
    }

    /// "Force Click and haptic feedback" in System Settings. With it off, the Mac makes no clicks at all.
    static var isOffInSystem: Bool { UserDefaults.standard.object(forKey: "com.apple.trackpad.forceClick") as? Bool == false }
}

/// The places on a control's way where it clicks. It is told each new value, and says what was reached.
struct Notches {
    struct Stop: Equatable { var place: Double, reach: Double }
    /// Places worth stopping at, and how near counts as being there.
    var stops: [Stop] = []
    /// The two ends, and how far it has to leave them before they click again.
    var ends: ClosedRange<Double>?
    var endReach = 0.0
    /// Ticks at each multiple of this.
    var step: Double?
    /// Every step ticks, as fast as single clicks can be told apart. Faster than that it stays at this distance in
    /// seconds, and never gets slower again.
    var steadyApart: Double?

    private var value: Double?
    /// Those that clicked and were not left since.
    private var resting: [Bool] = []
    private var isAtEnd = (low: false, high: false)
    private var lastTick: (place: Double, hasLeft: Bool)?
    /// A step that came too soon. Its tick is given as soon as it may be.
    private var isOwed = false
    private var tickTime = -Double.infinity, passTime = -Double.infinity
    /// Ticks for one control come at most 8 times a second.
    static let ticksApart = 0.125

    init(stops: [Stop] = [], ends: ClosedRange<Double>? = nil, endReach: Double = 0, step: Double? = nil, steadyApart: Double? = nil) {
        (self.stops, self.ends, self.endReach, self.step, self.steadyApart) = (stops, ends, endReach, step, steadyApart)
    }

    /// A hand takes it here. Where it lies already, it doesn't click.
    mutating func begin(at value: Double) {
        self.value = value
        resting = stops.map { abs(value - $0.place) <= $0.reach }
        isAtEnd = ends.map { (value <= $0.lowerBound, value >= $0.upperBound) } ?? (false, false)
        (lastTick, tickTime, passTime, isOwed) = (nil, -.infinity, -.infinity, false)
    }

    /// - Returns: the strongest of what was reached on the way from the last value to this one.
    mutating func move(to new: Double, at now: Double = ProcessInfo.processInfo.systemUptime) -> Clicks.Kind? {
        guard let old = value, resting.count == stops.count else { begin(at: new); return nil }
        guard new != old else { return nil }
        value = new
        var found: Clicks.Kind?
        if let ends {
            let low = new <= ends.lowerBound, high = new >= ends.upperBound
            if low && !isAtEnd.low || high && !isAtEnd.high { found = .edge }
            isAtEnd.low = low || isAtEnd.low && new <= ends.lowerBound + endReach
            isAtEnd.high = high || isAtEnd.high && new >= ends.upperBound - endReach
        }
        for (place, stop) in stops.enumerated() {
            let isNear = abs(new - stop.place) <= stop.reach
            // Also if a fast movement goes right over it.
            if !resting[place], isNear || Self.passes(stop.place, old, new) { found = max(found ?? .stop, .stop) }
            resting[place] = isNear
        }
        if let tick = tick(from: old, to: new, at: now), found == nil { found = tick }
        return found
    }

    private static func passes(_ place: Double, _ old: Double, _ new: Double) -> Bool { old < place && place <= new || new <= place && place < old }

    private mutating func tick(from old: Double, to new: Double, at now: Double) -> Clicks.Kind? {
        guard let step, step > 0 else { return nil }
        defer { if let last = lastTick, abs(new - last.place) > step * (steadyApart == nil ? 0.2 : 0.05) { lastTick?.hasLeft = true } }
        // Numbers, so that of many close ones only every second or fourth is taken.
        let first = Int((min(old, new) / step).rounded(.down)), end = Int((max(old, new) / step).rounded(.up))
        var passed = (first...end).map { (number: $0, place: Double($0) * step) }.filter { Self.passes($0.place, old, new) }
        // The ends have a click of their own.
        if let ends { passed.removeAll { $0.place <= ends.lowerBound || $0.place >= ends.upperBound } }
        // Trembling on one place is one tick.
        if passed.count == 1, let last = lastTick, last.place == passed[0].place, !last.hasLeft { passed = [] }
        if let steadyApart {
            // What is owed from before a rest is forgotten.
            if now - passTime > steadyApart * 2 { isOwed = false }
            if !passed.isEmpty { (isOwed, passTime) = (true, now) }
            guard isOwed, now - tickTime >= steadyApart - 1e-6 else { return nil }
            isOwed = false
            tickTime = now
            if let nearest = passed.min(by: { abs($0.place - new) < abs($1.place - new) }) { lastTick = (nearest.place, false) }
            return .tick
        }
        guard !passed.isEmpty else { return nil }
        let many = Double(passed.count) * Self.ticksApart / max(now - passTime, 0.001)
        passTime = now
        let every = many <= 1 ? 1 : many <= 2 ? 2 : 4
        guard now - tickTime >= Self.ticksApart, let hit = passed.last(where: { $0.number.isMultiple(of: every) }) else { return nil }
        (tickTime, lastTick) = (now, (hit.place, false))
        return .tick
    }
}

extension Notches {
    /// The progress bar: one click for every 5 seconds of the song, at the same places each time. Nothing else on it clicks.
    static let song = Notches(step: 5, steadyApart: songApart)
    /// 25 a second. To be tuned by feel: what the trackpad can still give as single clicks.
    static let songApart = 0.04
    /// Every tenth of the way, and both ends.
    static let volume = Notches(ends: 0...1, endReach: 0.01, step: 0.1)
    /// Each jump of the gap between songs. A gap's number is given as its middle, `gap + 0.5`.
    static let gaps = Notches(step: 1)
    static func slider(_ range: ClosedRange<Double>, stops: [Double], reach: Double, hasEnds: Bool) -> Notches {
        Notches(stops: stops.map { Stop(place: $0, reach: reach) }, ends: hasEnds ? range : nil, endReach: reach)
    }
}

/// One control's clicks: where they are, and the hand that is on it.
@MainActor final class Feel {
    private let clicks: Clicks
    private var notches: Notches?
    init(_ clicks: Clicks = .shared) { self.clicks = clicks }

    /// A hand takes it here.
    func begin(_ new: Notches, at value: Double) {
        notches = new
        notches?.begin(at: value)
    }
    /// - Returns: whether it reached a stop or an end, which is also shown.
    @discardableResult func move(to value: Double, _ control: String, isByHand: Bool? = nil) -> Bool {
        guard let kind = notches?.move(to: value, at: clicks.clock()) else { return false }
        clicks.click(kind, control, apart: notches?.steadyApart ?? Clicks.apart, isByHand: isByHand)
        return kind != .tick
    }
    /// One change that is no drag: a key, a scroll, a second click.
    @discardableResult func jump(_ new: Notches, from old: Double, to value: Double, _ control: String) -> Bool {
        begin(new, at: old)
        return move(to: value, control)
    }
}

/// What is seen at every stop and end, whatever moves it: 12 percent larger for a moment, or brighter where motion is reduced.
enum Nudge {
    static let size = 1.12, seconds = 0.14
    /// 1 at once, and 0 when it has settled.
    static func strength(_ since: Double) -> Double {
        guard since >= 0, since < seconds else { return 0 }
        let rest = 1 - since / seconds
        return rest * rest
    }
}

extension View {
    /// Shows the nudge each time the number changes.
    /// - Parameter grows: false for what has no room, which only gets brighter.
    func nudged(by count: Int, grows: Bool = true) -> some View { modifier(Nudged(count: count, grows: grows)) }
}
private struct Nudged: ViewModifier {
    let count: Int
    let grows: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: count) { [isStill = isStill || !grows] view, strength in
            view.scaleEffect(isStill ? 1 : 1 + (Nudge.size - 1) * strength).brightness(isStill ? 0.35 * strength : 0)
        } keyframes: { _ in
            MoveKeyframe(1)
            CubicKeyframe(0, duration: Nudge.seconds)
        }
    }
}
