import Foundation
import Observation
import QuartzCore
import Shared

/// The player as the rest of the app sees it: the queue, what is heard, and every command.
///
/// Commands answer at once and the sound follows in the same order. Views read `clock` and work out the
/// place in the song for each frame themselves, so nothing here runs while a song simply plays.
@MainActor @Observable public final class Player {
    public struct Problem: Equatable, Sendable {
        public let track: TrackID
        public let reason: String
        /// How many songs in a row it is by now.
        public let count: Int
        /// So many failed that the music stopped, and this song waits. Otherwise the next one follows.
        public let hasStopped: Bool
        /// Apple Music can't play anything at the moment, and this is why.
        public var fault: CatalogFault?
        /// Tells the same problem at another try apart.
        let number: Int
    }
    /// For play counts. Told when a song is left.
    public struct Heard: Equatable, Sendable {
        public let track: TrackID
        /// How far it was when it was left.
        public let seconds: Double
        public let isWhole: Bool
    }
    private struct Saved: Codable {
        var queue: PlayQueue
        var seconds: Double
        var volume: Volume
        var output: String?
    }

    public private(set) var queue = PlayQueue()
    public private(set) var clock = SongClock()
    /// What the play button shows. The sound may be a few milliseconds behind it.
    public private(set) var isPlaying = false
    /// It should play, but Apple's player has no sound yet. The clock stands still until it has.
    public private(set) var isWaiting = false
    /// Why the last song was skipped.
    public private(set) var problem: Problem?
    public private(set) var sleepsAt: Date?
    public var volume = Volume() { didSet { if volume != oldValue { sendGain(); save() } } }
    /// A device from `OutputDevices`, or nil for the Mac's own choice.
    public var output: String? { didSet { if output != oldValue { sendOutput(); save() } } }
    /// While a finger is on the progress bar. The sound follows when it lets go.
    public private(set) var scrubbing: Double?

    @ObservationIgnored public var onHeard: ((Heard) -> Void)?
    /// Told after every change to the queue that undo can take back, wherever it came from.
    @ObservationIgnored public var onEdit: (() -> Void)?
    /// Loud songs come down to the level of the others. Counts from the next song on.
    public var isLeveling = false { didSet { if isLeveling != oldValue { lineUp() } } }
    /// How much louder a song should be, in dB. Its ReplayGain tag, unless the app knows better.
    @ObservationIgnored public var wantedGain: (Track) -> Double? = { $0.gain }

    @ObservationIgnored private let source: any AudioSource
    @ObservationIgnored private let track: (TrackID) -> Track?
    @ObservationIgnored private let files: any SongPlayer
    @ObservationIgnored private let protected: (any SongPlayer)?
    @ObservationIgnored private let storage: Storage?

    /// The item that the sound side has, and which player has it.
    @ObservationIgnored private var loaded: (item: Int, isProtected: Bool)? {
        didSet { if isWithApple != (loaded?.isProtected == true) { isWithApple.toggle() } }
    }
    /// The music went on until nothing was left. True until a song is there again.
    public private(set) var hasReachedEnd = false
    /// Apple's player has the song. It tells the Mac itself what is playing, and media keys go to it.
    public private(set) var isWithApple = false
    /// Orders on their way to the sound side.
    @ObservationIgnored private var ordersWaiting = 0
    @ObservationIgnored private var orders: AsyncStream<@MainActor @Sendable () async -> Void>.Continuation?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var saver: Task<Void, Never>?
    @ObservationIgnored private var fade: Float = 1
    @ObservationIgnored private var gainIsWaiting = false
    @ObservationIgnored private var seekIsWaiting: Double?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var problems = 0
    /// The Apple Music song that was last looked up ahead of its turn.
    @ObservationIgnored private var prepared: TrackID?
    /// Where the song that is heard began.
    @ObservationIgnored private var begun = 0.0
    /// Until then nothing is saved, or the empty queue would replace the kept one.
    @ObservationIgnored private var isRestored = false
    nonisolated static let file = "playback/state", mostFailures = 5

    /// - Parameters:
    ///   - track: finds a song in the library.
    ///   - protected: plays Apple Music songs. Without it they are skipped.
    ///   - restoresNow: false if the library isn't in memory yet. Then call `restore()` once it is.
    ///   - storage: remembers the queue and the place in the song. Nil in tests and demos.
    public init(source: any AudioSource, storage: Storage?, files: any SongPlayer = FilePlayer(),
                protected: (any SongPlayer)? = nil, restoresNow: Bool = true, track: @escaping (TrackID) -> Track?) {
        (self.source, self.storage, self.files, self.protected, self.track) = (source, storage, files, protected, track)
        let (stream, orders) = AsyncStream.makeStream(of: (@MainActor @Sendable () async -> Void).self)
        self.orders = orders
        tasks = [Task { for await order in stream { await order() } }]
        for player in [files, protected].compactMap({ $0 }) {
            tasks.append(Task { [weak self, events = player.events] in
                for await event in events { self?.handle(event) }
            })
        }
        if restoresNow { restore() }
        sendGain()
    }

    isolated deinit {
        orders?.finish()
        tasks.forEach { $0.cancel() }
        sleeper?.cancel()
        saver?.cancel()
    }

    // MARK: What is there

    public var current: Track? { queue.current.flatMap { track($0.track) } }
    /// The place in the song at this moment, or where the finger is.
    public var position: Double { scrubbing ?? min(clock.seconds(), queue.current?.seconds ?? .infinity) }
    /// For a visualizer, called where the picture is drawn: the newest samples that are heard at `time`.
    /// Nil while nothing plays, and for protected songs.
    public func soundNow(_ count: Int = 2048, at time: Double = CACurrentMediaTime()) -> SoundNow? {
        loaded?.isProtected == false ? files.soundNow(count, at: time) : nil
    }
    /// When it falls silent, by itself or by the sleep timer, or nil if it repeats for good.
    public var endsAt: Date? { [queue.secondsLeft(at: position).map { Date(timeIntervalSinceNow: $0) }, sleepsAt].compactMap { $0 }.min() }

    // MARK: Playing

    public func play() {
        guard !isPlaying else { return }
        if queue.current == nil {
            if case .end = queue.next() { _ = queue.restart() }
        }
        guard let item = queue.current else { return }
        problem = nil
        failures = 0
        isPlaying = true
        if loaded?.item == item.id {
            send { await $0.play() }
            isWaiting = isWithApple
            clock = SongClock(item: item.id, seconds: clock.seconds, isRunning: !isWaiting)
        } else { begin(item, at: clock.seconds) }
    }

    public func pause() {
        guard isPlaying else { return }
        (isPlaying, isWaiting) = (false, false)
        clock = SongClock(item: clock.item, seconds: clock.seconds())
        send { await $0.pause() }
        save()
    }

    public func togglePlay() { if isPlaying { pause() } else { play() } }

    /// A tap on a song in a list: it plays, and the rest of the list follows.
    public func play(_ tracks: [Track], from source: QueueSource, startingAt start: Int? = nil) {
        edit(playing: true) { $0.play(tracks, from: source, startingAt: start, position: $1) }
    }

    public func next() { edit { queue, _ in queue.next() } }

    /// Back to the start of the song, or to the one before if it has only just begun.
    public func previous() {
        if position > 3 || queue.history.isEmpty { seek(to: 0) } else { edit { queue, _ in queue.previous() } }
    }

    /// Only what is to come changes. The sound goes on without a break.
    public func undo() { travel { $0.undo() } }
    public func redo() { travel { $0.redo() } }

    /// Any other change to the queue, with the place in the song, which undo needs. If it puts another song
    /// in front, that one is heard.
    /// - Parameter playing: whether it should be heard even if the player was paused.
    public func edit(playing: Bool = false, _ change: (inout PlayQueue, Double) -> Void) {
        let (old, place, edits) = (queue.current, position, queue.edits)
        change(&queue, place)
        if queue.current?.id != old?.id {
            if let old { left(old, at: place, isWhole: false) }
            if playing { isPlaying = true }
            settle(at: 0)
        } else { lineUp() }
        save()
        if queue.edits != edits { onEdit?() }
    }

    private func travel(_ step: (inout PlayQueue) -> Void) {
        step(&queue)
        lineUp()
        save()
    }

    /// The queue has another current song. Sound and clock follow.
    private func settle(at seconds: Double) {
        problem = nil
        failures = 0
        scrubbing = nil
        guard let item = queue.current else { return fallSilent() }
        if isPlaying { begin(item, at: seconds) } else { wait(item, at: seconds) }
    }

    // MARK: The progress bar

    public func scrub(to seconds: Double) {
        guard let item = queue.current else { return }
        scrubbing = min(max(0, seconds), item.seconds)
    }

    public func endScrub() {
        guard let target = scrubbing else { return }
        scrubbing = nil
        seek(to: target)
    }

    public func cancelScrub() { scrubbing = nil }

    public func seek(to seconds: Double) {
        guard let item = queue.current, seconds.isFinite else { return }
        let target = min(max(0, seconds), item.seconds > 0 ? item.seconds : .infinity)
        clock = SongClock(item: item.id, seconds: target, isRunning: isPlaying && !isWaiting)
        save()
        guard loaded?.item == item.id else { return }
        // Of many seeks in a row only the newest counts.
        let isSending = seekIsWaiting != nil
        seekIsWaiting = target
        guard !isSending else { return }
        send { [weak self] player in
            guard let target = self?.seekIsWaiting else { return }
            self?.seekIsWaiting = nil
            await player.seek(to: target)
        }
    }

    // MARK: Sleep timer

    /// Fades out and pauses at that moment. Nil calls it off.
    public func sleep(at date: Date?) {
        sleeper?.cancel()
        sleeper = nil
        sleepsAt = date
        setFade(1)
        guard let date else { return }
        sleeper = Task { [weak self] in
            let fading = 8.0, steps = 40
            do {
                try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow - fading)), tolerance: .seconds(1))
                for step in 1...steps where self?.isPlaying == true {
                    self?.setFade(1 - Float(step) / Float(steps))
                    try await Task.sleep(for: .seconds(fading / Double(steps)))
                }
            } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pause()
            self.sleepsAt = nil
            // After the pause, so that the full volume isn't heard once more.
            self.setFade(1)
        }
    }

    private func setFade(_ value: Float) {
        guard fade != value else { return }
        fade = value
        sendGain()
    }

    // MARK: Devices

    /// Headphones that are pulled out pause the song, instead of sending it to the speakers.
    public func devicesRemoved(_ gone: Set<String>, standard: String?) {
        guard let used = output ?? standard, gone.contains(used) else { return }
        pause()
        if output != nil { output = nil }
    }

    // MARK: Keeping

    /// At once, for when the app quits.
    public func saveNow() {
        saver?.cancel()
        saver = nil
        guard isRestored else { return }
        try? storage?.save(state, Self.file)
    }

    private var state: Saved { Saved(queue: queue, seconds: clock.seconds(), volume: volume, output: output) }

    /// Many changes in a row are written once.
    private func save() {
        guard let storage, isRestored, saver == nil else { return }
        saver = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1), tolerance: .seconds(1)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.saver = nil
            let state = self.state
            await Task.detached(priority: .utility) { try? storage.save(state, Self.file) }.value
        }
    }

    /// Brings back the queue and the place in the song. Songs that the library doesn't know are left out.
    public func restore() {
        guard !isRestored else { return }
        isRestored = true
        // Somebody was faster and plays already.
        guard queue.isEmpty, queue.current == nil, let saved = storage?.load(Saved.self, Self.file) else { return }
        queue = saved.queue
        (volume, output) = (saved.volume, saved.output)
        let all = (queue.history + queue.upNext + queue.rest).map(\.track)
        queue.forget(Set(all.filter { track($0) == nil }))
        if let item = queue.current {
            if track(item.track) != nil {
                let seconds = saved.seconds.isFinite ? max(0, saved.seconds) : 0
                clock = SongClock(item: item.id, seconds: seconds)
            } else { queue.next() }
        }
        // Property observers don't run while the player is being made.
        if output != nil { sendOutput() }
    }

    // MARK: The sound side

    private func send(_ order: @escaping @MainActor @Sendable (any SongPlayer) async -> Void) {
        guard let player = loaded?.isProtected == true ? protected : files else { return }
        ordersWaiting += 1
        orders?.yield { [weak self] in
            await order(player)
            self?.ordersWaiting -= 1
        }
    }

    /// Waits until the players have done what they were told so far. For tests.
    func settled() async {
        guard let orders else { return }
        await withCheckedContinuation { done in orders.yield { done.resume() } }
    }

    private func sendGain() {
        guard !gainIsWaiting else { return }
        gainIsWaiting = true
        orders?.yield { [weak self, files, protected] in
            guard let self else { return }
            self.gainIsWaiting = false
            let gain = self.volume.gain * self.fade
            await files.setGain(gain)
            await protected?.setGain(gain)
        }
    }

    private func sendOutput() {
        orders?.yield { [weak self, files, protected] in
            let output = self?.output
            await files.setOutput(output)
            await protected?.setOutput(output)
        }
    }

    private func sound(_ item: QueueItem) throws -> (sound: Sound, isProtected: Bool) {
        guard let track = track(item.track) else { throw SourceError.missing("") }
        if track.access == .unsupported { throw SourceError.unsupported }
        let isProtected = track.access == .protected
        if isProtected, protected == nil { throw SourceError.protected }
        // A song without a file is found by its name, and nobody opens this address.
        let url = track.isStream ? URL(filePath: "/dev/null") : try source.address(of: track)
        return (Sound(item: item.id, url: url, track: track, gain: isProtected ? 1 : gain(track)), isProtected)
    }

    /// Only ever down: turning a song up could push its peaks over the limit, and a wrong tag can't make it
    /// blast out of the speakers.
    private func gain(_ track: Track) -> Float {
        guard isLeveling, let wanted = wantedGain(track), wanted.isFinite else { return 1 }
        return Float(pow(10, min(max(wanted, -30), 0) / 20))
    }

    private func begin(_ item: QueueItem, at seconds: Double) {
        hasReachedEnd = false
        do {
            let (sound, isProtected) = try sound(item)
            if let loaded, loaded.isProtected != isProtected { send { await $0.stop() } }
            loaded = (item.id, isProtected)
            seekIsWaiting = nil
            isWaiting = isProtected
            clock = SongClock(item: item.id, seconds: seconds, isRunning: !isWaiting)
            begun = seconds
            send { await $0.start(sound, at: seconds, playing: true) }
            lineUp()
        } catch { skip(item, error) }
    }

    private func wait(_ item: QueueItem, at seconds: Double) {
        hasReachedEnd = false
        isWaiting = false
        unload()
        clock = SongClock(item: item.id, seconds: seconds)
    }

    private func fallSilent() {
        unload()
        (isPlaying, isWaiting) = (false, false)
        clock = SongClock()
    }

    private func unload() {
        guard loaded != nil else { return }
        send { await $0.stop() }
        loaded = nil
    }

    /// Opens what follows by itself early, so that there is no gap. A song for the other player waits its turn.
    private func lineUp() {
        guard let loaded, loaded.item == queue.current?.id else { return }
        let next = queue.following.flatMap { try? sound($0) }
        let sound = next?.isProtected == loaded.isProtected ? next?.sound : nil
        send { await $0.lineUp(sound) }
        // Until then there is time to find it in Apple's catalog.
        if let next, next.isProtected, !loaded.isProtected, let protected, prepared != next.sound.track?.id {
            prepared = next.sound.track?.id
            Task { await protected.prepare(next.sound) }
        }
    }

    private func handle(_ event: PlayerEvent) {
        switch event {
        case .clock(let new):
            guard new.item == queue.current?.id, seekIsWaiting == nil, new.isRunning == isPlaying else { return }
            // A refused song also says for a moment that it runs.
            if new.isRunning, abs(new.seconds - begun) > 1 { failures = 0 }
            clock = new
            if isWaiting { isWaiting = false }
        case .movedOn(let old, let new):
            guard let item = queue.current, item.id == old, loaded?.item == old else { return }
            left(item, at: item.seconds, isWhole: true)
            arrive(queue.finish(), at: new)
        case .skipped(let old, let seconds, let new):
            guard let item = queue.current, item.id == old, loaded?.item == old else { return }
            left(item, at: seconds, isWhole: false)
            if new == nil { loaded = nil }
            arrive(queue.next(), at: new)
        case .turned(let id, let plays):
            // An order that is on its way is newer.
            guard loaded?.item == id, queue.current?.id == id, ordersWaiting == 0, plays != isPlaying else { return }
            (isPlaying, isWaiting) = (plays, false)
            clock = SongClock(item: id, seconds: clock.seconds(), isRunning: plays)
            save()
        case .ended(let old):
            guard let item = queue.current, item.id == old, loaded?.item == old else { return }
            left(item, at: item.seconds, isWhole: true)
            loaded = nil
            follow(queue.finish())
            save()
        case .failed(let id, let reason):
            guard let item = queue.current, loaded?.item == item.id else { return }
            if item.id == id {
                loaded = nil
                skip(item, reason)
            } else {
                // The one after it couldn't be read. Starting it says why.
                handle(.ended(item.id))
            }
        case .refused(let id, let fault):
            guard let item = queue.current, item.id == id, loaded?.item == id else { return }
            loaded = nil
            passApple(item, fault)
        }
    }

    /// The sound side went on by itself, to `new`. Nil if it only stopped.
    private func arrive(_ step: PlayQueue.Step, at new: Int?) {
        if case .play(let next) = step, next.id == new {
            loaded?.item = next.id
            isWaiting = false
            clock = SongClock(item: next.id, isRunning: isPlaying)
            begun = 0
            scrubbing = nil
            lineUp()
        } else if case .play(let next) = step, !isPlaying {
            scrubbing = nil
            wait(next, at: 0)
        } else { follow(step) }
        save()
    }

    private func follow(_ step: PlayQueue.Step) {
        scrubbing = nil
        switch step {
        case .play(let item): begin(item, at: 0)
        case .wait(let item):
            isPlaying = false
            wait(item, at: 0)
        case .end:
            fallSilent()
            hasReachedEnd = true
        }
    }

    private func skip(_ item: QueueItem, _ error: any Error) {
        let reason = switch error as? SourceError {
        case .noFolder: "The music folder isn't open."
        case .missing: "The file isn't there any more."
        case .protected: "Only Apple's Music app can play this song."
        case .unsupported: "The Mac can't read this kind of file."
        case nil: error.localizedDescription
        }
        skip(item, reason)
    }

    /// Every song of Apple Music would fail now. It goes on with the next one that is a file of the person's own,
    /// or waits at this song if there is none.
    private func passApple(_ item: QueueItem, _ fault: CatalogFault) {
        problems += 1
        var ahead = queue, found: QueueItem?
        for _ in 0..<(queue.upNext.count + queue.rest.count) {
            guard case .play(let next) = ahead.next() else { break }
            if track(next.track)?.access == .open { found = next; break }
        }
        problem = Problem(track: item.track, reason: fault.words, count: 1, hasStopped: found == nil, fault: fault, number: problems)
        if let found {
            queue = ahead
            follow(.play(found))
            save()
        } else {
            isPlaying = false
            wait(item, at: clock.seconds)
        }
    }

    /// What can't be played is passed over, and the next one follows. If there is none, or too many have failed in a row,
    /// the music stops at the first of them, with everything after it still in the queue: nothing was heard, so nothing is over.
    private func skip(_ item: QueueItem, _ reason: String) {
        failures += 1
        problems += 1
        var ahead = queue
        let step = ahead.next(), hasStopped: Bool
        // A folder that is gone would otherwise run through the whole queue.
        if failures < Self.mostFailures, case .play(let after) = step, after.id != item.id { hasStopped = false } else { hasStopped = true }
        problem = Problem(track: item.track, reason: reason, count: failures, hasStopped: hasStopped, number: problems)
        guard hasStopped else {
            queue = ahead
            return follow(step)
        }
        for _ in 1..<max(failures, 1) where !queue.history.isEmpty { queue.previous() }
        failures = 0
        isPlaying = false
        wait(queue.current ?? item, at: 0)
        save()
    }

    private func left(_ item: QueueItem, at seconds: Double, isWhole: Bool) {
        onHeard?(Heard(track: item.track, seconds: seconds, isWhole: isWhole))
    }
}
