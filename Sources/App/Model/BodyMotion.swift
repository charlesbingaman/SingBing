import Foundation
import SongParts

/// Turns what was measured into how the bodies move. Sizes may strike as often as the drums do,
/// but light never goes up and down more than three times a second.
struct BodyMotion {
    var open = 0.0, lobes = SIMD3<Double>(1, 0, 0)
    var kick = 0.0, kickLight = 0.0, ring = 0.0, snare = 0.0, snareLight = 0.0, hat = 0.0, hatTurn = 0
    var bass = 0.0, bump = 0.0, bumpAt = 0.0
    var pluck = [Double](repeating: 0, count: 9), pluckLight = [Double](repeating: 0, count: 9), sway = 0.0
    var time = 0.0

    private var step = -1, peak = [Double](repeating: 0.02, count: 4), slow = [[Double]](repeating: .init(repeating: 0, count: 12), count: 4), wait = [String: Double]()
    init() {}

    /// A flash only if the last one of its kind was more than a third of a second ago.
    private mutating func mayFlash(_ name: String) -> Bool { if time - (wait[name] ?? -1) > 0.34 { wait[name] = time; return true }; return false }

    mutating func advance(_ song: SplitSong?, heard seconds: Double, dt: Double, playing: Bool) {
        time += dt
        var voice = 0.0, low = 0.0, rest = 0.0
        if let song, playing, song.has(seconds: seconds) {
            let now = Int(seconds * SplitSong.rate) / SplitSong.hop
            if step < 0 || now < step || now - step > 30 { step = now - 1 }
            while step < now {
                step += 1
                for p in SongPart.allCases {
                    let look = song.look(p, step: step), i = p.rawValue
                    peak[i] = max(0.02, max(Double(look[0]), peak[i] * 0.9995))
                    for b in 0..<12 {
                        let e = Double(look[1 + b]) / peak[i], jump = e - slow[i][b]
                        slow[i][b] += jump * (jump > 0 ? 0.35 : 0.12)
                        strike(p, b, jump)
                    }
                }
            }
            func level(_ p: SongPart) -> Double { min(1, Double(song.look(p, step: now)[0]) / peak[p.rawValue]) }
            voice = level(.voice) > 0.06 ? min(1, pow(level(.voice), 0.5) * 1.15) : 0
            low = pow(level(.bass), 0.6); rest = pow(level(.rest), 0.6)
            let v = song.look(.voice, step: now)
            // Low, middle and high notes: where the strongest band up to 1100 Hz lies.
            let top = (2...6).max { v[1 + $0] < v[1 + $1] } ?? 3
            let want: SIMD3<Double> = top <= 3 ? .init(1, 0.25, 0.1) : top == 4 ? .init(0.4, 1, 0.1) : .init(0.4, 0.25, 1)
            lobes += (want - lobes) * (1 - exp(-dt * 7))
        } else { step = -1 }
        open += (voice - open) * (1 - exp(-dt * (voice > open ? 18 : 6)))
        bass += (low - bass) * (1 - exp(-dt * (low > bass ? 16 : 5)))
        sway += (rest - sway) * (1 - exp(-dt * 4))
        kick *= exp(-dt * 9); kickLight *= exp(-dt * 6); ring *= exp(-dt * 3.5); snare *= exp(-dt * 8); snareLight *= exp(-dt * 6); hat *= exp(-dt * 7)
        bump *= exp(-dt * 5); bumpAt += dt * 14
        for j in 0..<9 { pluck[j] *= exp(-dt * 4.5); pluckLight[j] *= exp(-dt * 4) }
    }

    private mutating func strike(_ p: SongPart, _ b: Int, _ jump: Double) {
        switch (p, b) {
        case (.drums, 0...2) where jump > 0.07:
            kick = max(kick, min(1, jump * 5)); if mayFlash("kick") { kickLight = 1; ring = 1 }
        case (.drums, 5...8) where jump > 0.03:
            snare = max(snare, min(1, jump * 12)); if snare > 0.4, mayFlash("snare") { snareLight = 1 }
        case (.drums, 10...11) where jump > 0.01:
            if mayFlash("hat") { hat = min(1, jump * 40); hatTurn += 1 }
        case (.bass, 0...4) where jump > 0.08:
            if bump < 0.5 { bump = 1; bumpAt = 0 }
        case (.rest, 2...10) where jump > 0.035:
            let j = b - 2
            pluck[j] = max(pluck[j], min(1, jump * 10)); if mayFlash("pluck\(j)") { pluckLight[j] = pluck[j] }
        default: break
        }
    }
}
