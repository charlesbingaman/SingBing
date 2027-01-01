import Analysis
import Playback
import QuartzCore

/// What the visualizer hears. Asked once per frame, and idle when nobody asks.
@MainActor final class Levels {
    private let player: Player
    private var spectrum: LiveSpectrum?
    private var rate = 0.0
    private var last = 0.0
    init(_ player: Player) { self.player = player }

    func now() -> [Float]? {
        let time = CACurrentMediaTime()
        guard let sound = player.soundNow(LiveSpectrum.window, at: time) else { spectrum = nil; return nil }
        if spectrum == nil || rate != sound.sampleRate { (spectrum, rate, last) = (LiveSpectrum(rate: sound.sampleRate), sound.sampleRate, time) }
        sound.samples.withUnsafeBufferPointer { spectrum?.update($0, elapsed: time - last) }
        last = time
        return spectrum?.bands
    }
}
