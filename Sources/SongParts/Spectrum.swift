import Accelerate

/// Sound to spectrum and back, like PyTorch's stft and istft: 2048 samples, Hann, centred, mirrored ends.
final class Spectrum: @unchecked Sendable {
    let size: Int, hop: Int, bins: Int
    private let window: [Float]
    private let forward: vDSP.DiscreteFourierTransform<Float>, back: vDSP.DiscreteFourierTransform<Float>

    init(size: Int, hop: Int) throws {
        (self.size, self.hop, bins) = (size, hop, size / 2 + 1)
        window = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(size)) }
        forward = try .init(previous: nil, count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        back = try .init(previous: nil, count: size, direction: .inverse, transformType: .complexComplex, ofType: Float.self)
    }

    /// Both channels in one transform. Written as frame × (bin, channel, real or imaginary).
    func forward(_ left: [Float], _ right: [Float], frames: Int, into out: UnsafeMutableBufferPointer<Float>) {
        let count = left.count, half = size / 2, stride = bins * 4
        nonisolated(unsafe) let out = out
        DispatchQueue.concurrentPerform(iterations: frames) { f in
            var a = [Float](repeating: 0, count: size), b = a, x = a, y = a
            let start = f * hop - half
            for i in 0..<size {
                var p = start + i
                if p < 0 { p = -p }
                if p >= count { p = 2 * (count - 1) - p }
                p = min(max(p, 0), count - 1)
                a[i] = left[p] * window[i]; b[i] = right[p] * window[i]
            }
            forward.transform(inputReal: a, inputImaginary: b, outputReal: &x, outputImaginary: &y)
            let row = out.baseAddress! + f * stride
            for k in 0..<bins {
                let m = (size - k) % size
                row[k * 4] = (x[k] + x[m]) / 2; row[k * 4 + 1] = (y[k] - y[m]) / 2
                row[k * 4 + 2] = (y[k] + y[m]) / 2; row[k * 4 + 3] = (x[m] - x[k]) / 2
            }
        }
    }

    /// One part: the mask times the spectrum, back to sound.
    func inverse(_ spectrum: UnsafePointer<Float>, mask: UnsafePointer<Float16>, frames: Int, count: Int) -> (left: [Float], right: [Float]) {
        let half = size / 2, stride = bins * 4
        var left = [Float](repeating: 0, count: count + size), right = left, weight = left
        var x = [Float](repeating: 0, count: size), y = x, a = x, b = x
        for f in 0..<frames {
            let s = spectrum + f * stride, m = mask + f * stride
            x[0] = 0; y[0] = 0 // no constant offset
            for k in 1..<bins {
                func product(_ c: Int) -> (Float, Float) {
                    let (sr, si, mr, mi) = (s[k * 4 + c], s[k * 4 + c + 1], Float(m[k * 4 + c]), Float(m[k * 4 + c + 1]))
                    return (sr * mr - si * mi, sr * mi + si * mr)
                }
                var (lr, li) = product(0), (rr, ri) = product(2)
                if k == bins - 1 { li = 0; ri = 0; x[k] = lr; y[k] = rr; continue }
                x[k] = lr - ri; y[k] = li + rr
                x[size - k] = lr + ri; y[size - k] = rr - li
                (lr, rr) = (0, 0)
            }
            back.transform(inputReal: x, inputImaginary: y, outputReal: &a, outputImaginary: &b)
            let at = f * hop
            guard at + size <= left.count else { break }
            let scale = 1 / Float(size)
            for i in 0..<size {
                let w = window[i]
                left[at + i] += a[i] * w * scale; right[at + i] += b[i] * w * scale; weight[at + i] += w * w
            }
        }
        var l = [Float](repeating: 0, count: count), r = l
        for i in 0..<count { let w = max(weight[i + half], 1e-8); l[i] = left[i + half] / w; r[i] = right[i + half] / w }
        return (l, r)
    }
}
