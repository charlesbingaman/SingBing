import Foundation
import MediaPlayer
import Observation
import Shared

/// Media keys, headphone buttons, Control Center, the lock screen and Siri.
@MainActor public final class SystemControls {
    private let player: Player
    private let cover: (CoverID) async -> MPMediaItemArtwork?
    private var watcher: Task<Void, Never>?
    private var artwork: (id: CoverID, image: MPMediaItemArtwork)?
    private var tokens: [(MPRemoteCommand, Any)] = []

    /// - Parameter cover: a picture of about 600 points. The app makes it, because the system wants an
    ///   AppKit image and this module has no interface code.
    public init(_ player: Player, cover: @escaping (CoverID) async -> MPMediaItemArtwork?) {
        (self.player, self.cover) = (player, cover)
        answerCommands()
        watcher = Task { [weak self, player] in
            // Runs only when something it reads has changed.
            for await now in Observations({ Shown(player) }) { await self?.show(now) }
        }
    }

    isolated deinit {
        watcher?.cancel()
        for (command, token) in tokens { command.removeTarget(token) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    struct Shown: Equatable, Sendable {
        var track: Track?
        var clock: SongClock
        var isPlaying: Bool
        var shuffle: ShuffleMode
        var repeats: RepeatMode
        /// Apple's player tells the Mac itself. A second entry would only compete with it for the media keys.
        var isWithApple: Bool
        @MainActor init(_ player: Player) {
            (track, clock, isPlaying) = (player.current, player.clock, player.isPlaying)
            (shuffle, repeats) = (player.queue.shuffle, player.queue.repeatMode)
            isWithApple = player.isWithApple
        }

        func info(at time: Double = CACurrentMediaTime()) -> [String: Any] {
            guard let track, !isWithApple else { return [:] }
            var info: [String: Any] = [
                // The system takes only a number here.
                MPMediaItemPropertyPersistentID: NSNumber(value: UInt64(track.id.description.filter(\.isHexDigit).prefix(16), radix: 16) ?? 0),
                MPMediaItemPropertyTitle: track.title,
                MPMediaItemPropertyPlaybackDuration: track.seconds,
                MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.seconds(at: time),
                MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            ]
            if !track.artist.isEmpty { info[MPMediaItemPropertyArtist] = track.artist }
            if !track.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = track.album }
            if !track.genre.isEmpty { info[MPMediaItemPropertyGenre] = track.genre }
            if let number = track.number { info[MPMediaItemPropertyAlbumTrackNumber] = number }
            return info
        }
    }

    private func show(_ now: Shown) async {
        let center = MPNowPlayingInfoCenter.default()
        var info = now.info()
        if let id = now.track?.cover, artwork?.id == id { info[MPMediaItemPropertyArtwork] = artwork?.image }
        center.nowPlayingInfo = info.isEmpty ? nil : info
        center.playbackState = info.isEmpty ? .stopped : now.isPlaying ? .playing : .paused

        let commands = MPRemoteCommandCenter.shared()
        commands.changeShuffleModeCommand.currentShuffleType = switch now.shuffle { case .off: .off; case .albums: .collections; case .songs, .spaced: .items }
        commands.changeRepeatModeCommand.currentRepeatType = switch now.repeats { case .off: .off; case .all: .all; case .one: .one }

        // The title doesn't wait for the picture.
        guard !now.isWithApple, let id = now.track?.cover, artwork?.id != id, let image = await cover(id) else { return }
        artwork = (id, image)
        guard player.current?.cover == id, !player.isWithApple, var info = center.nowPlayingInfo else { return }
        info[MPMediaItemPropertyArtwork] = artwork?.image
        center.nowPlayingInfo = info
    }

    private func answerCommands() {
        let center = MPRemoteCommandCenter.shared()
        on(center.playCommand) { player, _ in player.play() }
        on(center.pauseCommand) { player, _ in player.pause() }
        on(center.stopCommand) { player, _ in player.pause() }
        on(center.togglePlayPauseCommand) { player, _ in player.togglePlay() }
        on(center.nextTrackCommand) { player, _ in player.next() }
        on(center.previousTrackCommand) { player, _ in player.previous() }
        on(center.changePlaybackPositionCommand) { player, value in if case .position(let seconds) = value { player.seek(to: seconds) } }
        on(center.changeShuffleModeCommand) { player, value in
            if case .shuffle(let mode) = value { player.edit { $0.setShuffle(mode, position: $1) } }
        }
        on(center.changeRepeatModeCommand) { player, value in
            if case .repeats(let mode) = value { player.edit { queue, _ in queue.repeatMode = mode } }
        }
    }

    enum Value: Equatable, Sendable {
        case none, position(Double), shuffle(ShuffleMode), repeats(RepeatMode)
        init(_ event: MPRemoteCommandEvent) {
            switch event {
            case let event as MPChangePlaybackPositionCommandEvent: self = .position(event.positionTime)
            case let event as MPChangeShuffleModeCommandEvent:
                switch event.shuffleType {
                case .items: self = .shuffle(.songs)
                case .collections: self = .shuffle(.albums)
                default: self = .shuffle(.off)
                }
            case let event as MPChangeRepeatModeCommandEvent:
                switch event.repeatType {
                case .one: self = .repeats(.one)
                case .all: self = .repeats(.all)
                default: self = .repeats(.off)
                }
            default: self = .none
            }
        }
    }

    private func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor (Player, Value) -> Void) {
        command.isEnabled = true
        let token = command.addTarget { @Sendable [weak self] event in
            let value = Value(event)
            Task { @MainActor in if let player = self?.player { act(player, value) } }
            return .success
        }
        tokens.append((command, token))
    }
}
