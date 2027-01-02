import Foundation
import QuartzCore
import Shared

/// Everything the moving color needs to know. It is the same for the background and the visualizers.
public struct LivingInput: Sendable {
    /// What in the music may move the picture.
    public struct Drivers: OptionSet, Codable, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let tempo = Drivers(rawValue: 1), beat = Drivers(rawValue: 2), sections = Drivers(rawValue: 4)
        public static let loudness = Drivers(rawValue: 8), instruments = Drivers(rawValue: 16), songType = Drivers(rawValue: 32)
        public static let all: Drivers = [.tempo, .beat, .sections, .loudness, .instruments, .songType]
    }

    public var scheme: Scheme
    public var isPlaying = false
    /// The playing position in seconds at a time of `CACurrentMediaTime`. Called once a frame, not on the main thread.
    public var position: @Sendable (Double) -> Double = { _ in 0 }
    /// Nil for protected songs, and until it is ready. Then nothing pretends to follow a beat.
    public var analysis: SongAnalysis?
    public var genre = ""
    /// From the tags, used when nothing was measured.
    public var taggedTempo: Double?
    /// 0 to 1: how rich the colors are and how far the music moves the picture. The design's default is 0.55.
    public var strength = 0.55
    /// 0 to 1. The design's default is 0.45. At 0 the shapes stand still.
    public var speed = 0.45
    public var drivers = Drivers.all
    /// Intensity on Auto: the song decides, and the picture takes its strength, speed and drivers from here instead
    /// of from `strength`, `speed` and `drivers`. Only a speed of 0 still means that nothing moves. Nil for the slider.
    public var auto: Auto?
    public struct Auto: Sendable {
        public var song: SongIntensity
        /// What may move the picture where the song is under `SongIntensity.beatStarts`, and from there on.
        public var calm: Drivers, full: Drivers
        public init(_ song: SongIntensity, calm: Drivers = [.tempo, .sections, .songType], full: Drivers = .all) {
            (self.song, self.calm, self.full) = (song, calm, full)
        }
    }
    /// Peaks may be brighter than white where the screen can show it.
    public var hdr = true
    /// The plain background's ground is pure black. Otherwise it is the scheme's own dark tone. Visualizers always lie on pure black.
    public var blackGround = true

    public init(scheme: Scheme) { self.scheme = scheme }

    /// The same look with a made-up song, for a small live picture beside the settings. It moves when nothing plays too.
    public var preview: LivingInput {
        var copy = self
        // The sample is another song, so the level chosen for the real one stays as it is.
        (copy.isPlaying, copy.analysis, copy.genre, copy.auto) = (true, Self.sample, "", nil)
        copy.position = { $0.truncatingRemainder(dividingBy: 256) }
        return copy
    }
    private static let sample: SongAnalysis = {
        var song = SongAnalysis()
        (song.tempo, song.beatTrust) = (120, 1)
        (song.beats, song.bars) = ((0...514).map { Double($0) / 2 }, (0...130).map { Double($0) * 2 })
        song.sections = (0..<32).map { .init(name: "", start: Double($0) * 8, end: Double($0 + 1) * 8) }
        func wave(_ low: Float, _ high: Float, _ pace: Double) -> SongAnalysis.Curve {
            .init(step: 0.5, values: (0...514).map { low + (high - low) * Float(0.5 + 0.5 * sin(Double($0) * pace)) })
        }
        song.loudness = wave(0.3, 1, 0.2)
        song.activity = [.drums: wave(0.5, 0.9, 0.11), .bass: wave(0.1, 0.9, 0.17), .vocals: wave(0, 0.9, 0.13)]
        return song
    }()
}

public enum VisualizerStyle: String, Codable, CaseIterable, Sendable { case halftone, ribbons, contour, strings }
