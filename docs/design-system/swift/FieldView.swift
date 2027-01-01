// SingBing field: three broad shapes that drift, stretch and turn. No hot spot, no flashes.
// SwiftUI Canvas reference version. The Metal version should match these numbers.
import SwiftUI

struct FieldView: View {
    var bpm: Double? = nil
    var pace: Double = 0.5              // 0 slow ... 1 fast, from genre and tempo
    var beatTrust: Double = 0           // 0...1; protected songs pass 0
    var preset: MotionPreset = .standard
    var isPlaying = true
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = reduceMotion || preset == .still || !isPlaying
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { timeline in
            let t = still ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(scheme.deep))
                let period = Theme.Motion.driftPeriod(bpm: bpm)
                let amp = Theme.Motion.swellAmount(preset: preset, pace: pace, beatTrust: beatTrust)
                let bar = (bpm ?? 0) > 0 ? 240 / bpm! : 1
                ctx.opacity = 1 - amp * (0.5 - 0.5 * cos(t / bar * 2 * .pi))
                // (color, centre x, centre y, width, height, period factor, phase)
                let blobs: [(Color, Double, Double, Double, Double, Double, Double)] = [
                    (scheme.field1, 0.28, 0.35, 0.95, 1.40, 1.0, 0.0),
                    (scheme.field2, 0.74, 0.62, 0.90, 1.50, 1.3, 2.1),
                    (scheme.accent.opacity(0.24), 0.55, 0.20, 0.95, 1.15, 0.8, 4.2),
                ]
                for (color, cx, cy, w, h, k, ph) in blobs {
                    let a = t / (period * k) * 2 * .pi + ph
                    let x = (cx + 0.16 * sin(a)) * size.width, y = (cy + 0.14 * cos(a * 0.8)) * size.height
                    let sx = 1 + 0.2 * sin(a * 0.7), sy = 1 + 0.2 * cos(a * 0.9)
                    var c = ctx
                    c.translateBy(x: x, y: y); c.rotate(by: .degrees(30 * sin(a * 0.6))); c.scaleBy(x: sx, y: sy)
                    let rw = w * size.width / 2, rh = h * size.height / 2
                    c.scaleBy(x: 1, y: rh / rw)
                    c.fill(Path(ellipseIn: CGRect(x: -rw, y: -rw, width: rw * 2, height: rw * 2)),
                           with: .radialGradient(Gradient(colors: [color, color.opacity(0)]), center: .zero, startRadius: 0, endRadius: rw))
                }
            }
        }
        .animation(Theme.Motion.schemeChange, value: scheme)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.piece, style: .continuous))
    }
}

/// Generated cover for songs with no artwork yet. No spinner.
struct MissingCover: View {
    var album: String
    var scheme: Scheme
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [scheme.field1, scheme.field2], startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { ctx, size in
                    let step = max(4, size.width / 14)
                    for i in 0..<7 { for j in 0..<7 where i + j < 7 {
                        let r = step * 0.38 * (1 - CGFloat(i + j) / 7)
                        let c = CGPoint(x: size.width - step * (CGFloat(i) + 0.7), y: step * (CGFloat(j) + 0.7))
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(scheme.accent.opacity(0.4)))
                    } }
                }
                Text(Self.initials(album)).font(Theme.TypeStyle.display(s * 0.34)).foregroundStyle(Theme.ink.opacity(0.9))
                    .padding(s * 0.08)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
    static func initials(_ s: String) -> String {
        let words = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2)
        return words.compactMap { $0.first.map { String($0).uppercased() } }.joined()
    }
}
