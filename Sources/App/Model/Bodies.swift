import Foundation
import SongParts

typealias StagePoint = SIMD2<Double>
extension StagePoint { var size: Double { (x * x + y * y).squareRoot() } }

/// Where the four bodies are, what fingers do with them, and what that means for the sound. The rules are in INSIDE-THE-SONG.md.
/// Points are measured from the middle of the stage, x to the right and y down. It knows nothing of screens, so it can be tested.
@MainActor final class Bodies {
    enum Place: Equatable { case free, held(Int), springing, flying, away }
    struct Body {
        let part: SongPart
        var at = StagePoint.zero, speed = StagePoint.zero, place = Place.springing
        var goal: StagePoint? = .zero, wait = 0.0
        /// Where it goes back to after a flick, and where its spark sits.
        var before = StagePoint.zero
        var spark = StagePoint.zero
        /// Changed by a person. Until then the sound stays exactly as in the song, whatever the body does on its way.
        var touched = false
        var label = 0.0
        /// How far it was ever taken from its first place, up to 1. From there on its sound comes from where it is.
        var placed = 0.0
        /// Under the pointer or held: full at once, and gone softly.
        var press = 0.0, hover = 0.0
    }
    private(set) var bodies: [Body] = [SongPart.voice, .drums, .bass, .rest].map { Body(part: $0) }
    private(set) var isInside = false
    /// 0 together, 1 apart.
    private(set) var apart = 0.0
    private(set) var alone: Int?
    var picked: Int?
    var hovered: Int?
    /// The voice gliding closer and back by itself, to show what can be done: seconds since it began.
    private var showing: Double?
    var half = StagePoint(600, 400) { didSet { if half != oldValue { follow(from: oldValue) } } }
    var reduceMotion = false
    var R: Double { min(half.x, half.y) }
    /// Fades back to the original while the song closes.
    private var closing: Double = 1

    private struct Finger { var body: Int?, offset = StagePoint.zero, start: StagePoint, began: Double, last: StagePoint, lastTime: Double, moved = 0.0, lifted = false }
    private var fingers: [Int: Finger] = [:]
    var heldCount: Int { bodies.count { if case .held = $0.place { true } else { false } } }

    init() {}

    static let directions: [StagePoint] = [StagePoint(0, -1), StagePoint(0, 1), StagePoint(-1, 0), StagePoint(1, 0)]
    func home(_ i: Int) -> StagePoint { Self.directions[i] * (R * 0.6) }
    /// Level in dB for a place. Inside the ring of normal level it rises to +6. Outside it falls to −24 where the stage ends in that
    /// direction, or at 1.4 R: on a wide and low stage a body pushed straight up gets just as quiet as one pushed aside.
    static func decibels(_ at: StagePoint, _ half: StagePoint) -> Double {
        let R = min(half.x, half.y), d = at.size, ring = 0.6 * R
        if d <= ring { return min(6, (0.6 - d / R) * 30) }
        return max(-24, -24 * (d - ring) / (end(at, half) - ring))
    }
    /// The stage got another size. Every body keeps its direction and how loud it is, so the four stay on their ring.
    /// A body that is held stays under its finger.
    private func follow(from old: StagePoint) {
        let edge = half - 20, inner = half - 26, was = old - 26
        func moved(_ p: StagePoint) -> StagePoint {
            let R = min(old.x, old.y), new = min(half.x, half.y), d = p.size
            guard R > 0, d > 0 else { return p }
            let ring = 0.6 * R
            let far = d <= ring ? d / R * new : 0.6 * new + (d - ring) / (Self.end(p, old) - ring) * (Self.end(p, half) - 0.6 * new)
            let goal = p / d * far
            return StagePoint(min(edge.x, max(-edge.x, goal.x)), min(edge.y, max(-edge.y, goal.y)))
        }
        let R = min(old.x, old.y), part = R > 0 ? min(half.x, half.y) / R : 1
        for i in bodies.indices {
            // What nobody has moved belongs on its ring, however small the stage was on its way here.
            if !bodies[i].touched {
                if case .held = bodies[i].place { continue }
                let home = isInside ? home(i) : .zero
                if bodies[i].place == .springing { bodies[i].at *= part; bodies[i].goal = home } else { bodies[i].at = home; bodies[i].speed = .zero }
                continue
            }
            if case .held = bodies[i].place {} else if bodies[i].place != .flying, bodies[i].place != .away { bodies[i].at = moved(bodies[i].at) }
            bodies[i].goal = bodies[i].goal.map(moved)
            bodies[i].before = moved(bodies[i].before)
            if was.x > 0, was.y > 0 { bodies[i].spark = bodies[i].spark / was * inner }
        }
    }
    private static func end(_ at: StagePoint, _ half: StagePoint) -> Double {
        let R = min(half.x, half.y), way = at / max(1e-9, at.size), edge = half - 58
        return max(0.75 * R, min(1.4 * R, abs(way.x) > 1e-6 ? edge.x / abs(way.x) : .infinity, abs(way.y) > 1e-6 ? edge.y / abs(way.y) : .infinity))
    }
    func decibels(_ i: Int) -> Double { bodies[i].touched ? Self.decibels(bodies[i].at, half) : 0 }
    /// Degrees from straight ahead, positive to the right.
    func angle(_ i: Int) -> Double { atan2(bodies[i].at.x, -bodies[i].at.y) * 180 / .pi }
    func scale(_ i: Int) -> Double {
        let near = min(1.15, max(0.45, 1 + Self.decibels(bodies[i].at, half) * (bodies[i].at.size > R * 0.6 ? 0.55 / 24 : 0.15 / 6)))
        return (0.72 + (near - 0.72) * apart) * R / 235
    }

    // MARK: In and out

    func goInside() {
        guard !isInside else { return }
        isInside = true; alone = nil; closing = 1
        for i in bodies.indices {
            bodies[i].touched = false; bodies[i].placed = 0
            bodies[i].place = .springing; bodies[i].goal = home(i); bodies[i].wait = Double(i) * 0.04
            if reduceMotion { bodies[i].at = home(i); bodies[i].place = .free; bodies[i].goal = nil; bodies[i].speed = .zero }
        }
    }
    func goTogether() {
        guard isInside else { return }
        isInside = false; alone = nil; picked = nil; fingers = [:]; closing = 0
        for i in bodies.indices {
            if bodies[i].place == .away { bodies[i].at = bodies[i].spark; bodies[i].speed = .zero }
            bodies[i].place = .springing; bodies[i].goal = .zero; bodies[i].wait = 0
            if reduceMotion { bodies[i].at = .zero; bodies[i].place = .free; bodies[i].speed = .zero }
        }
    }
    func everyoneHome() {
        for i in bodies.indices {
            if bodies[i].place == .away { bodies[i].at = bodies[i].spark }
            bodies[i].place = .springing; bodies[i].goal = home(i); bodies[i].wait = 0
            bodies[i].touched = false; bodies[i].placed = 0
        }
    }

    // MARK: Fingers and the mouse

    /// The nearest body whose drawing reaches the point. The strings and the bass are wide, and their ends can be taken too.
    func hit(_ p: StagePoint) -> Int? {
        bodies.indices.filter { bodies[$0].place != .away && bodies[$0].place != .flying }.map { ($0, (bodies[$0].at - p).size) }
            .filter { $0.1 < reach($0.0) }.min { $0.1 < $1.1 }?.0
    }
    func hitSpark(_ p: StagePoint) -> Int? { bodies.indices.first { bodies[$0].place == .away && (bodies[$0].spark - p).size < 30 } }

    func down(_ id: Int, _ p: StagePoint, _ time: Double) {
        guard isInside else { return }
        if showing != nil { showing = nil; bodies[0].goal = home(0); bodies[0].place = .springing }
        if let i = hitSpark(p) { bringBack(i); return }
        var finger = Finger(body: nil, start: p, began: time, last: p, lastTime: time)
        if let i = hit(p) {
            if case .held = bodies[i].place { return }
            finger.body = i; finger.offset = bodies[i].at - p
            bodies[i].before = bodies[i].at; bodies[i].place = .held(id); bodies[i].goal = nil; bodies[i].speed = .zero
        }
        fingers[id] = finger
    }
    /// The stage moved below a finger that rests. That is no movement of the finger.
    func carry(_ id: Int, _ p: StagePoint) {
        guard var f = fingers[id] else { return }
        f.start += p - f.last; f.last = p
        fingers[id] = f
        if let i = f.body { let edge = half - 20, goal = p + f.offset; bodies[i].at = StagePoint(min(edge.x, max(-edge.x, goal.x)), min(edge.y, max(-edge.y, goal.y))) }
    }
    func move(_ id: Int, _ p: StagePoint, _ time: Double) {
        guard var f = fingers[id] else { return }
        f.moved = max(f.moved, (p - f.start).size)
        if let i = f.body {
            let dt = max(0.001, time - f.lastTime), now = (p - f.last) / dt
            bodies[i].speed += (now - bodies[i].speed) * 0.5
            let edge = half - 20, goal = p + f.offset
            bodies[i].at = StagePoint(min(edge.x, max(-edge.x, goal.x)), min(edge.y, max(-edge.y, goal.y)))
            if f.moved > 3 { bodies[i].touched = true }
            if alone == i, f.moved > 28 { alone = nil }
        }
        f.last = p; f.lastTime = time
        fingers[id] = f
    }
    /// True if it was a tap on the black, which puts the song back together.
    @discardableResult func up(_ id: Int, _ p: StagePoint, _ time: Double) -> Bool {
        guard let f = fingers.removeValue(forKey: id) else { return false }
        guard let i = f.body else {
            if f.moved < 10, time - f.began < 0.5 { goTogether(); return true }
            return false
        }
        if alone == i { alone = nil }
        bodies[i].place = .free
        if time - f.lastTime > 0.09 { bodies[i].speed = .zero }
        if bodies[i].speed.size > 1300 { sendAway(i) } else { bodies[i].speed *= 0.35 }
        return false
    }

    func forget(_ id: Int) {
        guard let f = fingers.removeValue(forKey: id), let i = f.body else { return }
        if alone == i { alone = nil }
        bodies[i].place = .free; bodies[i].speed = .zero
    }

    func sendAway(_ i: Int) {
        guard bodies[i].place != .away, bodies[i].place != .flying else { return }
        var v = bodies[i].speed
        // Without a flick it leaves from where it is. On its way somewhere, that is where it belongs when it comes back.
        if v.size < 1 || bodies[i].place == .springing { let d = bodies[i].at; v = (d.size > 1 ? d / d.size : Self.directions[i]); bodies[i].before = bodies[i].goal ?? d }
        v = v / v.size * max(v.size, 1800)
        let edge = half - 26, at = bodies[i].at
        func reach(_ x: Double, _ v: Double, _ e: Double) -> Double { v > 0 ? (e - x) / v : v < 0 ? (-e - x) / v : .infinity }
        let t = max(0, min(reach(at.x, v.x, edge.x), reach(at.y, v.y, edge.y))), out = at + v * t
        bodies[i].spark = StagePoint(min(edge.x, max(-edge.x, out.x)), min(edge.y, max(-edge.y, out.y)))
        bodies[i].speed = v; bodies[i].goal = nil; bodies[i].touched = true
        bodies[i].place = reduceMotion ? .away : .flying
    }
    func bringBack(_ i: Int) {
        guard bodies[i].place == .away || bodies[i].place == .flying else { return }
        bodies[i].at = bodies[i].spark; bodies[i].speed = .zero
        bodies[i].goal = bodies[i].before; bodies[i].place = .springing; bodies[i].wait = 0
        if reduceMotion { bodies[i].at = bodies[i].before; bodies[i].place = .free }
    }
    /// How far from its middle a body can be taken. Its drawing reaches as far.
    func reach(_ i: Int) -> Double { max(44, 98 * scale(i)) }
    var isUntouched: Bool { fingers.isEmpty && !bodies.contains { $0.touched } }
    func showOnce() { if isInside, isUntouched { showing = 0 } }
    func isAway(_ i: Int) -> Bool { bodies[i].place == .away || bodies[i].place == .flying }

    // MARK: Keys

    func nudge(_ i: Int, _ by: StagePoint) {
        guard !isAway(i) else { return }
        let edge = half - 40, goal = (bodies[i].goal ?? bodies[i].at) + by
        bodies[i].goal = StagePoint(min(edge.x, max(-edge.x, goal.x)), min(edge.y, max(-edge.y, goal.y)))
        bodies[i].place = .springing; bodies[i].wait = 0; bodies[i].touched = true
    }
    /// Nearer or farther by some dB, along its line to the middle.
    func nearer(_ i: Int, _ dB: Double) {
        let from = bodies[i].goal ?? bodies[i].at, d = from.size
        guard d > 1 else { return }
        let ring = 0.6 * R, now = Self.decibels(from, half) + dB
        let want = now >= 0 ? max(0.4 * R, ring - now / 30 * R) : ring + min(24, -now) / 24 * (Self.end(from, half) - ring)
        nudge(i, from / d * want - from)
    }
    func hearAlone(_ i: Int?) { alone = i }

    // MARK: Time

    var isMoving: Bool {
        !fingers.isEmpty || closing < 1 || (isInside ? apart < 0.999 : apart > 0.001)
            || bodies.indices.contains { i in let b = bodies[i]; return b.place == .springing || b.place == .flying || b.speed.size > 1 || (isInside && picked == i ? b.label < 0.99 : b.label > 0.01) || (b.press > 0.01 && b.press < 1) || (b.hover > 0.01 && b.hover < 0.99) } || showing != nil
    }

    func step(_ dt: Double, _ time: Double) {
        apart += ((isInside ? 1 : 0) - apart) * (reduceMotion ? 1 : 1 - exp(-dt * 9))
        closing = min(1, closing + dt / 0.3)
        for (_, f) in fingers { if let i = f.body, alone == nil, f.moved < 8, time - f.began > 0.45 { alone = i } }
        // Short steps keep the springs steady when a frame is late.
        let parts = max(1, Int((dt / 0.004).rounded(.up))), h = dt / Double(parts)
        for i in bodies.indices {
            for _ in 0..<parts { advance(i, h) }
            if isInside, bodies[i].touched, !isAway(i) { bodies[i].placed = max(bodies[i].placed, min(1, (bodies[i].at - home(i)).size / (R * 0.14))) }
            var held = false
            if case .held = bodies[i].place { held = true }
            let want = isInside && (held || picked == i) ? 1.0 : 0
            bodies[i].press = held ? 1 : bodies[i].press * exp(-dt * 12)
            bodies[i].hover += ((isInside && (held || hovered == i) ? 1 : 0) - bodies[i].hover) * (1 - exp(-dt * 20))
            bodies[i].label += (want - bodies[i].label) * (1 - exp(-dt * 12))
        }
        if let t = showing {
            let wave = sin(.pi * t / 2), isOver = t >= 2 || !isInside
            if isInside { bodies[0].at = home(0) * (isOver ? 1 : 1 - 0.5 * wave * wave); bodies[0].speed = .zero }
            showing = isOver ? nil : t + dt
        }
    }
    private func advance(_ i: Int, _ dt: Double) {
        switch bodies[i].place {
        case .held, .away: return
        case .flying:
            bodies[i].at += bodies[i].speed * dt
            if abs(bodies[i].at.x) > half.x + 160 || abs(bodies[i].at.y) > half.y + 160 { bodies[i].place = .away }
        case .springing:
            if bodies[i].wait > 0 { bodies[i].wait -= dt; return }
            let goal = bodies[i].goal ?? .zero, (stiff, damp) = (438.6, 35.2) // the Move spring: response 0.30, damping 0.84
            bodies[i].speed += ((goal - bodies[i].at) * stiff - bodies[i].speed * damp) * dt
            bodies[i].at += bodies[i].speed * dt
            if (goal - bodies[i].at).size < 0.3, bodies[i].speed.size < 4 { bodies[i].at = goal; bodies[i].speed = .zero; bodies[i].goal = nil; bodies[i].place = .free }
        case .free:
            bodies[i].speed *= exp(-dt * 6)
            bodies[i].at += bodies[i].speed * dt
            guard isInside else { return }
            let edge = half - 50, over = StagePoint(max(0, abs(bodies[i].at.x) - edge.x), max(0, abs(bodies[i].at.y) - edge.y))
            if over.x > 0 { bodies[i].speed.x -= (bodies[i].at.x < 0 ? -1 : 1) * over.x * 90 * dt }
            if over.y > 0 { bodies[i].speed.y -= (bodies[i].at.y < 0 ? -1 : 1) * over.y * 90 * dt }
        }
    }

    // MARK: Sound

    struct Sound: Equatable { var level: Float, angle: Float, placing: Float }
    func sound(_ i: Int) -> Sound {
        let b = bodies[i]
        var s = Sound(level: 1, angle: Float(angle(i)), placing: 0)
        if b.touched {
            s.level = isAway(i) ? 0 : Float(pow(10, Self.decibels(b.at, half) / 20))
            // Close to the middle a direction means nothing, so the placing gives way there.
            // Once placed it stays placed, also when it comes past its first place again: what is at the left is heard at the left.
            s.placing = Float(b.placed * min(1, b.at.size / (R * 0.12)))
        }
        if i == 0, showing != nil { s.level = Float(pow(10, Self.decibels(b.at, half) / 20)) }
        if let alone, alone != i { s.level *= 0.08 }
        if !isInside { s.level = 1 * Float(closing) + s.level * Float(1 - closing); s.placing *= Float(1 - closing) }
        return s
    }
}
