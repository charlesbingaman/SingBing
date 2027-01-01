// Turns a song into what the live colors, the visualizer and the progress bar need. Each song is measured once.
import Foundation
import Shared

/// What measuring one file gives. Plain data, so that it can come from a helper process.
public struct Measured: Codable, Sendable, Equatable {
    public var analysis: SongAnalysis
    /// False if Apple's analysis failed on a song long enough for it. It is then tried again at the next start.
    public var isComplete: Bool
    public init(analysis: SongAnalysis, isComplete: Bool = true) { (self.analysis, self.isComplete) = (analysis, isComplete) }
}

/// The file will never give an analysis, however often it is tried.
public enum MeasuringFault: String, Error, Codable { case protected, unreadable }

/// Measures one readable file: a helper process that calls `measureSong`, or a stand-in in tests.
/// Don't call `measureSong` in the app's own process: Apple's analysis can crash, and the music would stop.
public typealias SongMeasuring = @Sendable (URL) async throws -> Measured
