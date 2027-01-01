import Foundation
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
    /// The playing position in seconds at a time of `CACurrentMediaTime`. Called once a frame on the main thread.
    public var position: @Sendable (Double) -> Double = { _ in 0 }
    /// Nil for protected songs, and until it is ready. Then nothing pretends to follow a beat.
    public var analysis: SongAnalysis?
    public var genre = ""
    /// From the tags, used when nothing was measured.
    public var taggedTempo: Double?
    /// 0 to 1. The design's default is 0.55. At 0 the scheme stands still.
    public var strength = 0.55
    /// 0 to 1. The design's default is 0.45. At 0 the shapes stand still.
    public var speed = 0.45
    public var drivers = Drivers.all
    /// Peaks may be brighter than white where the screen can show it.
    public var hdr = true
    /// The ground is pure black, so those OLED pixels are off. Otherwise it is the scheme's own dark tone.
    public var blackGround = true

    public init(scheme: Scheme) { self.scheme = scheme }
}

public enum VisualizerStyle: String, Codable, CaseIterable, Sendable { case halftone, ribbons, contour }
