import Foundation
import Observation
import OSLog
import Playback
import Shared
import SongParts

/// Takes the playing song apart into voice, drums, bass and the rest, and then the next one. It works while somebody has
/// Karaoke or Inside the Song open, and lets go of everything soon after. For the times of the words alone it takes
/// the playing song apart behind everything else, and the sound knows nothing of it.
@MainActor @Observable final class PartsShop {
    enum State: Equatable {
        /// Nothing plays, or nobody wants it.
        case idle
        /// On its way. Until `isAwake` nothing can be changed yet.
        case working
        case ready
        /// Apple gives no sound data for its songs.
        case apple
        case failed
        /// It would need gigabytes.
        case tooLong
        /// This copy of SingBing was built without the model.
        case missing
        var isImpossible: Bool { switch self { case .apple, .failed, .tooLong, .missing: true; case .idle, .working, .ready: false } }
    }
    /// Seconds. A song of this length takes about two gigabytes while it is split.
    static let longest = 1800.0
    private(set) var state = State.idle
    /// How much of the playing song is done.
    private(set) var progress = 0.0
    /// The playing song can be changed where it is now. From there on the work stays ahead of the music.
    private(set) var isAwake = false
    /// The playing song, once the work has begun.
    private(set) var song: SplitSong?
    /// The same one is there again and again until another plays.
    private(set) var address: URL?

    let core: PartsCore
    @ObservationIgnored private let make: @Sendable () throws -> any PartsSplitting
    @ObservationIgnored private let find: (Track) throws -> URL
    /// Where in the playing song the music is, in seconds.
    @ObservationIgnored var place: () -> Double = { 0 }

    private final class Job {
        let track: Track, address: URL
        var sound: SongSound?, song: SplitSong?, hasFailed = false
        init(_ track: Track, _ address: URL) { (self.track, self.address) = (track, address) }
        var needsWork: Bool { !hasFailed && song?.isReady != true }
    }
    @ObservationIgnored private var jobs: [Job] = []
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var isForWords = false
    /// The sound side has the parts.
    @ObservationIgnored private var isFed = false
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The one before may still be busy with a piece after it was called off. Two at once would need twice the memory.
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// Seconds that the finished songs stay after the view was closed, for somebody who comes right back.
    @ObservationIgnored var stays = 30.0
    /// Seconds that a song plays before it is taken apart for its words alone. Somebody may be looking for another one.
    @ObservationIgnored var patience = 4.0
    /// Seconds between two pieces for the words alone, for everything else that is drawn and computed.
    private static let breath = 0.1
    private static let log = Logger(subsystem: "SingBing", category: "parts")

    init(core: PartsCore = PartsCore(), find: @escaping (Track) throws -> URL, make: @escaping @Sendable () throws -> any PartsSplitting) {
        (self.core, self.find, self.make) = (core, find, make)
    }

    /// Says what plays and what comes next. Told whenever that or the open view changes.
    /// - Parameter forWords: nobody has such a view open, and the singer is still needed for the times of the words.
    func look(_ now: Track?, next: Track?, isWanted: Bool, forWords: Bool = false) {
        let wasWanted = self.isWanted
        (self.isWanted, isForWords) = (isWanted, forWords && !isWanted)
        // What was begun in the one way goes on in the other.
        if wasWanted != isWanted { work?.cancel(); work = nil }
        if isWanted { leaving?.cancel(); leaving = nil; isFed = true } else { leave() }
        guard isWanted || isForWords else { return }
        var new: [Job] = []
        for track in [now, isWanted ? next : nil].compactMap({ $0 }) where track.access == .open && !track.isStream && track.seconds <= Self.longest && !new.contains(where: { $0.track.id == track.id }) {
            if let old = jobs.first(where: { $0.track.id == track.id }) { new.append(old) } else if let address = try? find(track) { new.append(Job(track, address)) }
        }
        jobs = new
        isApple = now.map { $0.access != .open || $0.isStream } ?? false
        isTooLong = now.map { $0.seconds > Self.longest } ?? false
        playing = now?.id
        feed(); tell(); run()
    }
    @ObservationIgnored private var playing: TrackID?
    @ObservationIgnored private var isApple = false
    @ObservationIgnored private var isTooLong = false
    private var job: Job? { jobs.first { $0.track.id == playing } }

    func tryAgain() {
        jobs.forEach { $0.hasFailed = false }
        isMissing = false
        tell(); run()
    }

    private func leave() {
        if !isForWords { work?.cancel(); work = nil }
        guard isFed else { if !isForWords, !jobs.isEmpty || state != .idle { empty() }; return }
        guard leaving == nil else { return }
        leaving = Task { [weak self, stays] in
            guard (try? await Task.sleep(for: .seconds(stays))) != nil, let self else { return }
            (self.leaving, self.isFed) = (nil, false)
            if self.isForWords { self.feed() } else { self.empty() }
        }
    }
    private func empty() {
        (jobs, playing, isApple, isTooLong) = ([], nil, false, false)
        feed(); tell()
    }

    /// Hands the sound side what there is.
    private func feed() {
        let sounds = !isFed ? [] : jobs.compactMap { job in
            job.song.map { PartsSound(url: job.address, parts: $0.parts, frames: $0.frames, step: $0.pieces.step, done: $0.done, count: $0.pieces.count, owner: $0) }
        }
        core.use(sounds)
    }
    /// Whether the model itself couldn't be used.
    @ObservationIgnored private var isMissing = false
    private func tell() {
        let job = job
        if song !== job?.song { song = job?.song }
        if address != job?.address { (address, isAwake) = (job?.address, false) }
        let done = job?.song?.progress ?? 0
        if progress != done { progress = done }
        if !isAwake, let song = job?.song, song.has(seconds: min(place(), song.seconds - 0.1)) { isAwake = true }
        let new: State = playing == nil ? .idle : isApple ? .apple : isTooLong ? .tooLong : job == nil || job?.hasFailed == true ? .failed : job?.song?.isReady == true ? .ready : isMissing ? .missing : .working
        if state != new { state = new }
    }

    private func run() {
        guard work == nil, isWanted || isForWords, !isMissing, jobs.contains(where: \.needsWork) else { return }
        let isQuiet = isForWords, priority = isQuiet ? TaskPriority.utility : .userInitiated
        let task = Task { [weak self, make, last, patience] in
            await last?.value
            if isQuiet { try? await Task.sleep(for: .seconds(patience)) }
            guard !Task.isCancelled else { return }
            // It holds up to two gigabytes, so it is made for the work and gone with it.
            let begin = ContinuousClock.now
            let splitter: any PartsSplitting
            do { splitter = try await Task.detached(priority: priority) { try make() }.value } catch {
                Self.log.error("The model can't be used: \(String(describing: error), privacy: .public)")
                guard let self, !Task.isCancelled else { return }
                (self.isMissing, self.work) = (true, nil)
                return self.tell()
            }
            while !Task.isCancelled, let job = self?.jobs.first(where: \.needsWork) {
                do {
                    if job.song == nil {
                        let address = job.address, piece = splitter.piece
                        let (sound, song) = try await Task.detached(priority: priority) {
                            let sound = try await SongSound(address)
                            return (sound, try SplitSong(frames: sound.left.count, piece: piece))
                        }.value
                        guard let self, !Task.isCancelled else { return }
                        (job.sound, job.song) = (sound, song)
                        self.feed(); self.tell()
                    }
                    guard let self, let sound = job.sound, let song = job.song else { return }
                    if let slot = song.nextSlot(from: job.track.id == self.playing ? self.place() : 0) {
                        await Task.detached(priority: priority) { song.split(slot, of: sound, with: splitter) }.value
                        if isQuiet { try? await Task.sleep(for: .seconds(Self.breath)) }
                        if Task.isCancelled { return }
                        if !self.isAwake { Self.log.info("The first piece took \((ContinuousClock.now - begin) / .seconds(1), format: .fixed(precision: 2)) s") }
                    }
                    if song.isReady { job.sound = nil }
                } catch {
                    if Task.isCancelled { return }
                    job.hasFailed = true
                    Self.log.error("A song can't be taken apart: \(String(describing: error), privacy: .public)")
                }
                self?.tell()
            }
            if !Task.isCancelled { self?.work = nil }
        }
        (work, last) = (task, task)
    }
}
