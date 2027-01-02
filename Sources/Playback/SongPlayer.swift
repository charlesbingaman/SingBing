import AVFAudio
import Foundation
import QuartzCore
import Shared

/// One song, ready to be played.
public struct Sound: Sendable, Equatable {
    /// The number of its place in the queue.
    public let item: Int
    public let url: URL
    /// For the player that finds the song by its name instead of opening the file.
    public let track: Track?
    /// For loudness leveling. 1 leaves the song as it is.
    public var gain: Float
    /// A song was heard before it, and the previous key may lead there.
    public var hasBefore: Bool
    public init(item: Int, url: URL, track: Track? = nil, gain: Float = 1, hasBefore: Bool = false) {
        (self.item, self.url, self.track, self.gain, self.hasBefore) = (item, url, track, gain, hasBefore)
    }
}

/// Where the song is, for any moment. Nobody has to ask the player again and again: a view works the place
/// out for the frame it draws, with the time its display link gives it.
public struct SongClock: Sendable, Equatable {
    public var item: Int?
    /// The place in the song at the moment `time`, which counts like `CACurrentMediaTime()`.
    public var seconds: Double
    public var time: Double
    public var isRunning: Bool

    public init(item: Int? = nil, seconds: Double = 0, time: Double = CACurrentMediaTime(), isRunning: Bool = false) {
        (self.item, self.seconds, self.time, self.isRunning) = (item, seconds, time, isRunning)
    }
    public func seconds(at time: Double = CACurrentMediaTime()) -> Double {
        isRunning ? max(0, seconds + time - self.time) : seconds
    }
}

public enum PlayerEvent: Sendable, Equatable {
    /// The song that was lined up has taken over without a gap.
    case movedOn(from: Int, to: Int)
    /// It ended and nothing was lined up.
    case ended(Int)
    case failed(Int, String)
    /// Apple Music can't play this song, nor any other at the moment.
    case refused(Int, CatalogFault)
    /// Somebody outside SingBing paused it or let it go on, such as a media key that reached Apple's player.
    case turned(Int, isPlaying: Bool)
    /// Somebody outside skipped the rest of it, at that place. `to` is the lined-up song if it plays already.
    case skipped(Int, at: Double, to: Int?)
    /// Somebody outside wants the song before this one. It has stopped.
    case wentBack(Int)
    case clock(SongClock)
}

/// The sound of this moment, for a visualizer: one channel, oldest first, before the volume.
public struct SoundNow: Sendable, Equatable {
    public let samples: [Float]
    public let sampleRate: Double
}

/// Something that makes sound. One plays ordinary files, one the Apple Music songs.
public protocol SongPlayer: Sendable {
    /// Read by one listener, for as long as the player lives.
    var events: AsyncStream<PlayerEvent> { get }
    /// In place of whatever plays now.
    func start(_ sound: Sound, at seconds: Double, playing: Bool) async
    /// What comes after the current song. Nil to stop there.
    func lineUp(_ sound: Sound?) async
    /// It may be this player's turn soon.
    func prepare(_ sound: Sound) async
    func play() async
    func pause() async
    func seek(to seconds: Double) async
    func stop() async
    func setGain(_ gain: Float) async
    /// The newest samples that are heard at `time`, which counts like `CACurrentMediaTime()`. Nil while it is
    /// silent, and always for protected songs. It may be asked from any thread but the audio thread.
    func soundNow(_ count: Int, at time: Double) -> SoundNow?
    /// A device's own name from `OutputDevices`, or nil to follow the Mac's choice.
    func setOutput(_ device: String?) async
}
public extension SongPlayer {
    func prepare(_ sound: Sound) async {}
}
