import Foundation
import simd

/// A weightless ball between upright strings. Each beat throws it in a new direction, it bounces off the edges,
/// comes nearer and falls back, and the strings it pushes aside ring on. Lengths are parts of the picture's width.
/// The rules are in docs/design-system/VISUALIZER-STRINGS.md.
///
/// It moves in fixed steps of the song's own time, so the same song always plays the same way and a late frame
/// changes nothing. What is shown is always the exact moment between two steps.
struct Tumble: Equatable {
    /// What moves it.
    struct Forces {
        /// The chosen energy, 0 to 1, and its own speed beside it, where 1 belongs to that energy.
        var energy = 0.55, pace = 1.0
        /// 0 without a beat to trust. Then gravity turns slowly by itself.
        var trust = 0.0
        /// 0.5 is the song's usual loudness.
        var loudness = 0.5
        /// Different for every song.
        var seed = 0.0
        /// Of the picture, in points.
        var size = SIMD2<Double>(1728, 1117)
    }

    private(set) var shown = Ball()
    private var exact = Ball()
    private var time: Double?
    private static let step = 1.0 / 240

    /// - Parameter beat: how many beats have passed at a place in the song.
    mutating func move(to now: Double, _ forces: Forces, beat: (Double) -> Double?) {
        // At the start, and when the song jumps, it goes on from where it is.
        if let time, now >= time, now - time < 0.5 {} else { time = now }
        var at = time ?? now
        while at + Self.step <= now {
            at += Self.step
            exact.advance(Self.step, forces, beat: beat(at))
        }
        time = at
        shown = exact
        if now > at { shown.advance(now - at, forces, beat: beat(now)) }
    }
}

struct Ball: Equatable {
    static let most = 64

    var place = SIMD2<Double>(0.3, 0.32), speed = SIMD2<Double>(0.2, 0.1)
    /// How near it is. 1 is the middle.
    var depth = 1.0
    /// 1 on the beat, and then falling. The flash is how white that makes it.
    var pulse = 0.0, flash = 0.0
    /// How the ball is turned. Its bands turn with it.
    var turn = simd_quatd(angle: 0.64, axis: [1, 0, 0])
    /// For each string: how far it is pushed aside, how fast that changes, how high up, how tall the bend is, and its light.
    var offset = SIMD64<Float>(repeating: 0), push = SIMD64<Float>(repeating: 0)
    var height = SIMD64<Float>(repeating: 0.3), reach = SIMD64<Float>(repeating: 0.05), light = SIMD64<Float>(repeating: 0)
    /// Strings in use: one for about every 27 points.
    var count = most
    /// The time it has moved.
    var hours = 0.0
    private(set) var radius = 0.017

    private var follows = 0.0
    private var pull = SIMD2<Double>(0, 0), target = 1.0, number: Int?

    /// The stops of the Energy slider: still, calm, standard and vivid.
    private static func at(_ energy: Double, _ values: SIMD4<Double>) -> Double {
        let stops: [Double] = [0, 0.35, 0.55, 0.9]
        for next in 1..<4 where energy < stops[next] {
            return values[next - 1] + (values[next] - values[next - 1]) * max(0, energy - stops[next - 1]) / (stops[next] - stops[next - 1])
        }
        return values[3]
    }

    fileprivate mutating func advance(_ elapsed: Double, _ forces: Tumble.Forces, beat: Double?) {
        let energy = forces.energy, width = max(1, forces.size.x), tall = forces.size.y / width
        let time = elapsed * forces.pace * min(1, energy / 0.1)
        count = min(Self.most, max(9, Int((width / 27).rounded())))
        let listens = beat != nil && forces.trust >= 0.35 && energy >= 0.45
        follows += ((listens ? 1 : 0) - follows) * (1 - exp(-elapsed / 0.4))
        let trust = min(1, forces.trust)
        let near = Self.at(energy, [1, 1.5, 2.3, 2.8]), far = Self.at(energy, [1, 0.8, 0.55, 0.45])
        let force = Self.at(energy, [0, 0.45, 1, 1.5]), fastest = Self.at(energy, [0, 0.4, 0.95, 1.3])

        var lands = false, phase = 1.0
        if let beat {
            phase = beat - beat.rounded(.down)
            let now = Int(beat.rounded(.down))
            if now != number {
                lands = listens && number != nil
                number = now
                let angle = Self.chance(now, 3.3 + forces.seed) * 2 * .pi
                pull = SIMD2(cos(angle), sin(angle)) * (1.5 + 1.2 * Self.chance(now, 5.7 + forces.seed))
                target = Self.chance(now, 9.1 + forces.seed)
            }
        }
        let hit = exp(-5 * phase) * trust * follows
        pulse += (hit - pulse) * (1 - exp(-elapsed / (hit > pulse ? 0.008 : 0.03)))
        flash = pulse * Self.at(energy, [0, 0.3, 0.8, 1])

        hours += time
        let own = hours * 0.45 + sin(hours * 0.17) * 2
        let thrown = pull * exp(-2.4 * phase) * (0.7 + 0.6 * forces.loudness) * force * trust
        speed += (thrown * follows + SIMD2(cos(own), sin(own)) * 0.22 * (1 - follows)) * time
        speed *= exp(-0.8 * time)
        let fast = simd_length(speed)
        if fast > fastest { speed *= fastest / fast }
        place += speed * time
        let alone = (near + far) / 2 + (near - far) / 2 * 0.69 * sin(hours * 0.5)
        depth += ((far + (near - far) * target) * follows + alone * (1 - follows) - depth) * (1 - exp(-3.5 * time))
        // In a small picture the ball is larger beside its frame, so it can still be seen.
        // Its usual size is a share of the picture's height, and the depth goes around that.
        let share = Self.at(energy, [0.03, 0.05, 0.07, 0.095])
        radius = max(share * tall / (near + far), 5 / width) * depth
        let room = radius * (1 + 0.18 * pulse)
        for axis in 0..<2 {
            let end = axis == 0 ? 1 : tall
            if place[axis] < room { place[axis] = room; speed[axis] = abs(speed[axis]) * 0.9 }
            if place[axis] > end - room { place[axis] = max(room, end - room); speed[axis] = -abs(speed[axis]) * 0.9 }
        }
        // How many strings shine beside it, as half their width together.
        let lit = Float(Self.at(energy, [3, 5, 8, 14])) / Float(count) / 2
        // It rolls the way it flies.
        let quick = simd_length(speed)
        turn = simd_normalize(simd_quatd(angle: time * (0.9 + 9 * quick), axis: simd_normalize(SIMD3(-speed.y, speed.x, 0.25 * quick + 0.05))) * turn)
        bend(elapsed, tall: Float(tall), ring: Float(Self.at(energy, [0.1, 0.6, 1, 1.35])), lit: lit)
        if lands { pluck(lit) }
    }

    func rest(_ string: Int) -> Float { (Float(string) + 0.5) / Float(count) }

    /// Each string is a spring that the ball pushes aside. When the ball has passed its middle it slips behind it to
    /// the other side, and rings on once the ball is gone. So it never jumps and is never seen across the ball.
    private mutating func bend(_ time: Double, tall: Float, ring: Float, lit: Float) {
        let dt = Float(time), r = Float(radius), center = SIMD2<Float>(place), wide = r * 3.2
        let fades = exp(-1.5 * dt), quick = 1 - exp(-dt / 0.018), spread = 1 - exp(-dt / 0.5), glows = 1 - exp(-dt / 0.02)
        for i in 0..<count {
            let away = rest(i) - center.x, near = exp(-away * away / (2 * wide * wide)), side: Float = away < 0 ? -1 : 1
            // Pushed clear of the ball's edge, and straight again behind its middle, where it can't be seen.
            let part = min(1, abs(away) / (r * 0.8)), eased = part * part * (3 - 2 * part)
            let goal = near > 0.02 ? side * (max(0, r * 1.9 - abs(away)) + near * r * 0.9) * eased : 0
            let stiff = 20 + 40 * near, damp = 3 / ring + 2 * 0.5 * stiff * near
            push[i] += (-(offset[i] - goal) * stiff * stiff - push[i] * damp) * dt
            offset[i] += push[i] * dt
            height[i] += (center.y - height[i]) * quick * min(1, near * 1.5)
            reach[i] += near > 0.3 ? (r * 2.4 - reach[i]) * quick : (0.16 * tall - reach[i]) * spread
            let wanted = exp(-1.2 * away * away / (lit * lit))
            light[i] = max(light[i] * fades, light[i] + (wanted - light[i]) * glows)
        }
    }

    /// The beat itself shakes the strings next to the ball.
    private mutating func pluck(_ lit: Float) {
        for i in 0..<count {
            let away = rest(i) - Float(place.x), near = max(0, 1 - abs(away) / 0.05)
            push[i] += (away < 0 ? -1 : 1) * near * Float(radius) * 11
            light[i] = max(light[i], exp(-1.2 * away * away / (lit * lit)))
        }
    }

    /// The same beat of the same song always throws the same way.
    private static func chance(_ number: Int, _ seed: Double) -> Double {
        let value = sin(Double(number) * seed * 127.1 + seed * 311.7) * 43758.5453
        return value - value.rounded(.down)
    }
}
