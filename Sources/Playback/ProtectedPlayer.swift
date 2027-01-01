import AVFoundation
import QuartzCore

/// Plays what only the system may open: Apple Music downloads, on a Mac that is allowed to play them.
///
/// It hands the file to Apple's own player and hears back whether it plays. SingBing never sees the sound
/// itself, so there is no waveform, no analysis and no leveling for these songs. If the system refuses,
/// the answer is an ordinary `failed`.
@MainActor public final class ProtectedPlayer: SongPlayer {
    public nonisolated let events: AsyncStream<PlayerEvent>
    private let report: AsyncStream<PlayerEvent>.Continuation
    private let player = AVQueuePlayer()
    private var current: (sound: Sound, item: AVPlayerItem)?
    private var next: (sound: Sound, item: AVPlayerItem)?
    private var watches: [NSKeyValueObservation] = []
    private var ending: (any NSObjectProtocol)?
    private var wantsToPlay = false

    public nonisolated init() { (events, report) = AsyncStream.makeStream() }

    isolated deinit {
        if let ending { NotificationCenter.default.removeObserver(ending) }
        report.finish()
    }

    public func start(_ sound: Sound, at seconds: Double, playing: Bool) async {
        prepare()
        player.pause()
        player.removeAllItems()
        next = nil
        let item = AVPlayerItem(url: sound.url)
        current = (sound, item)
        watch(item)
        player.insert(item, after: nil)
        wantsToPlay = playing
        if let place = Self.place(seconds), seconds > 0 { _ = await item.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero) }
        guard current?.item === item else { return }
        if wantsToPlay { player.play() } else { tellClock() }
    }

    public func lineUp(_ sound: Sound?) async {
        guard next?.sound != sound, let current else { return }
        if let next { player.remove(next.item) }
        next = nil
        guard let sound else { return }
        let item = AVPlayerItem(url: sound.url)
        next = (sound, item)
        player.insert(item, after: current.item)
    }

    public func play() async {
        guard current != nil else { return }
        wantsToPlay = true
        player.play()
    }

    public func pause() async {
        wantsToPlay = false
        player.pause()
        tellClock()
    }

    public func seek(to seconds: Double) async {
        guard let item = current?.item, let place = Self.place(seconds) else { return }
        await player.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero)
        if current?.item === item { tellClock() }
    }

    public func stop() async {
        wantsToPlay = false
        player.pause()
        player.removeAllItems()
        (current, next) = (nil, nil)
        watches = Array(watches.prefix(1))
    }

    public func setGain(_ gain: Float) async { player.volume = gain }
    public func setOutput(_ device: String?) async { player.audioOutputDeviceUniqueID = device }

    public nonisolated func soundNow(_ count: Int, at time: Double) -> SoundNow? { nil }

    private static func place(_ seconds: Double) -> CMTime? {
        seconds.isFinite ? CMTime(seconds: min(max(0, seconds), 1e6), preferredTimescale: 44100) : nil
    }

    private func prepare() {
        guard ending == nil else { return }
        player.automaticallyWaitsToMinimizeStalling = false
        player.allowsExternalPlayback = false
        watches = [player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.tellClock() }
        }]
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.ended(item) }
        }
    }

    private func watch(_ item: AVPlayerItem) {
        watches = Array(watches.prefix(1)) + [item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let (reason, id) = ("This Apple Music download can't play here. macOS says: " + (item.error?.localizedDescription ?? "no reason given."), ObjectIdentifier(item))
            Task { @MainActor in self?.failed(id, reason) }
        }]
    }

    private func failed(_ item: ObjectIdentifier, _ reason: String) {
        guard let current, ObjectIdentifier(current.item) == item else { return }
        player.removeAllItems()
        (self.current, next) = (nil, nil)
        report.yield(.failed(current.sound.item, reason))
    }

    private func ended(_ item: ObjectIdentifier?) {
        guard let old = current, ObjectIdentifier(old.item) == item else { return }
        current = next
        next = nil
        if let current {
            report.yield(.movedOn(from: old.sound.item, to: current.sound.item))
            watch(current.item)
            tellClock()
        } else {
            wantsToPlay = false
            report.yield(.ended(old.sound.item))
        }
    }

    private func tellClock() {
        guard let current else { return }
        let seconds = current.item.currentTime().seconds
        report.yield(.clock(SongClock(item: current.sound.item, seconds: seconds.isFinite ? max(0, seconds) : 0,
                                      isRunning: wantsToPlay && player.timeControlStatus == .playing)))
    }
}
