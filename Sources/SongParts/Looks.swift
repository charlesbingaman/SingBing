import Accelerate

/// What the picture follows: how loud each part is and where its sound lies, 100 times a second, worked out once.
enum Looks {
    static let size = 1024
    /// Twelve bands from 40 Hz to 16 kHz, each about three quarters of an octave.
    static let edges: [Int] = (0...SplitSong.bands).map { i in min(size / 2, max(1, Int((40 * pow(400, Double(i) / 12) / 44100 * Double(size)).rounded()))) }

    static func measure(_ song: SplitSong, from: Int, to: Int) {
        let first = from / SplitSong.hop, last = min(song.steps - 1, to / SplitSong.hop)
        guard first <= last else { return }
        nonisolated(unsafe) let fft = try! vDSP.DiscreteFourierTransform(previous: nil, count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        DispatchQueue.concurrentPerform(iterations: 4) { p in
            var re = [Float](repeating: 0, count: size), im = re, x = re, y = re
            for step in first...last {
                let centre = step * SplitSong.hop
                var sum: Float = 0
                for i in 0..<size {
                    let at = centre - size / 2 + i
                    guard at >= 0, at < song.frames else { re[i] = 0; im[i] = 0; continue }
                    let l = Float(song.parts[at * 8 + p * 2]) / SplitSong.full, r = Float(song.parts[at * 8 + p * 2 + 1]) / SplitSong.full
                    sum += l * l + r * r
                    re[i] = l * window[i]; im[i] = r * window[i]
                }
                fft.transform(inputReal: re, inputImaginary: im, outputReal: &x, outputImaginary: &y)
                let out = song.looks + (step * 4 + p) * (1 + SplitSong.bands)
                out[0] = (sum / Float(2 * size)).squareRoot()
                for b in 0..<SplitSong.bands {
                    var e: Float = 0
                    let lo = edges[b], hi = max(edges[b + 1], lo + 1)
                    for k in lo..<hi { let m = size - k; e += x[k] * x[k] + y[k] * y[k] + x[m] * x[m] + y[m] * y[m] }
                    out[1 + b] = (e).squareRoot() / Float(size / 2)
                }
            }
        }
    }
}
