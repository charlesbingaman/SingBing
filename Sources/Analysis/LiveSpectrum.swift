import Accelerate

/// Frequency levels of the sound that is playing now, for a visualizer. It knows nothing about the player:
/// whoever has the samples hands them over, and only while something shows them.
///
/// Not for the audio thread, and for one caller at a time. Use it where the picture is made.
public final class LiveSpectrum {
    /// From low to high, 0 to 1. Rises at once and falls slowly.
    public private(set) var bands: [Float]
    /// The whole sound, 0 to 1.
    public private(set) var level: Float = 0

    private let spectrum = Spectrum(size: 2048)
    private let edges: [Int]
    private let rate: Double
    /// Decibels a band falls in a second.
    private let fall: Float

    public init(bands count: Int = 48, rate: Double, fall: Float = 40) {
        precondition(count > 0 && rate > 0)
        (self.rate, self.fall) = (rate, fall)
        bands = [Float](repeating: 0, count: count)
        // Equal steps in pitch from 40 Hz to 16 kHz. The lowest bands are at least one line wide.
        let top = min(16_000, rate / 2 * 0.9), width = rate / 2048
        var edges = [max(1, Int(40 / width))]
        for band in 1...count {
            let line = Int(40 * pow(top / 40, Double(band) / Double(count)) / width)
            edges.append(min(1023, max(edges.last! + 1, line)))
        }
        self.edges = edges
    }

    /// How many samples `update` looks at.
    public static let window = 2048

    /// - Parameters:
    ///   - samples: the newest ones, one channel, at least `window`. Fewer count as silence.
    ///   - elapsed: seconds since the last call.
    public func update(_ samples: UnsafeBufferPointer<Float>, elapsed: Double) {
        let drop = fall * Float(max(0, elapsed)) / 60
        guard samples.count >= Self.window else { return settle(drop) }
        let newest = UnsafeBufferPointer(rebasing: samples.suffix(Self.window))
        level = max(level - drop, Self.scale(vDSP.rootMeanSquare(newest)))
        let lines = spectrum.magnitudes(newest)
        for band in bands.indices {
            var peak: Float = 0
            for line in edges[band]..<max(edges[band] + 1, edges[band + 1]) where line < lines.count { peak = max(peak, lines[line]) }
            // A full-scale tone gives the window's size divided by 2.
            bands[band] = max(bands[band] - drop, Self.scale(peak / Float(Self.window / 2)))
        }
    }

    /// Paused or stopped: everything sinks. True once all is still, so that drawing can stop.
    @discardableResult public func rest(elapsed: Double) -> Bool {
        settle(fall * Float(max(0, elapsed)) / 60)
        return level == 0 && bands.allSatisfy { $0 == 0 }
    }

    private func settle(_ drop: Float) {
        level = max(0, level - drop)
        for band in bands.indices { bands[band] = max(0, bands[band] - drop) }
    }

    /// 60 dB below full scale is 0, full scale is 1.
    private static func scale(_ amplitude: Float) -> Float { min(1, max(0, 20 * log10(max(amplitude, 1e-9)) / 60 + 1)) }
}
