import Foundation
import Observation
import OSLog
import Playback
import Shared
import SongParts

/// Takes the playing song apart into voice, drums, bass and the rest, and then the next one. It works only while somebody
/// has Karaoke or Inside the Song open, and lets go of everything soon after.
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
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The one before may still be busy with a piece after it was called off. Two at once would need twice the memory.
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// Seconds that the finished songs stay after the view was closed, for somebody who comes right back.
    @ObservationIgnored var stays = 30.0
    private static let log = Logger(subsystem: "SingBing", category: "parts")

    init(core: PartsCore = PartsCore(), find: @escaping (Track) throws -> URL, make: @escaping @Sendable () throws -> any PartsSplitting) {
        (self.core, self.find, self.make) = (core, find, make)
    }

    /// Says what plays and what comes next. Told whenever that or the open view changes.
    func look(_ now: Track?, next: Track?, isWanted: Bool) {
        self.isWanted = isWanted
        guard isWanted else { return leave() }
        leaving?.cancel(); leaving = nil
        var new: [Job] = []
        for track in [now, next].compactMap({ $0 }) where track.access == .open && !track.isStream && track.seconds <= Self.longest && !new.contains(where: { $0.track.id == track.id }) {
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
        work?.cancel(); work = nil
        guard leaving == nil, !jobs.isEmpty || state != .idle else { return }
        leaving = Task { [weak self, stays] in
            guard (try? await Task.sleep(for: .seconds(stays))) != nil, let self else { return }
            self.jobs = []; self.playing = nil; self.isApple = false; self.leaving = nil
            self.feed(); self.tell()
        }
    }

    /// Hands the sound side what there is.
    private func feed() {
        let sounds = jobs.compactMap { job in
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
        guard work == nil, isWanted, !isMissing, jobs.contains(where: \.needsWork) else { return }
        let task = Task { [weak self, make, last] in
            await last?.value
            guard !Task.isCancelled else { return }
            // It holds up to two gigabytes, so it is made for the work and gone with it.
            let begin = ContinuousClock.now
            let splitter: any PartsSplitting
            do { splitter = try await Task.detached(priority: .userInitiated) { try make() }.value } catch {
                Self.log.error("The model can't be used: \(String(describing: error), privacy: .public)")
                guard let self, !Task.isCancelled else { return }
                (self.isMissing, self.work) = (true, nil)
                return self.tell()
            }
            while !Task.isCancelled, let job = self?.jobs.first(where: \.needsWork) {
                do {
                    if job.song == nil {
                        let address = job.address, piece = splitter.piece
                        let (sound, song) = try await Task.detached(priority: .userInitiated) {
                            let sound = try await SongSound(address)
                            return (sound, try SplitSong(frames: sound.left.count, piece: piece))
                        }.value
                        guard let self, !Task.isCancelled else { return }
                        (job.sound, job.song) = (sound, song)
                        self.feed(); self.tell()
                    }
                    guard let self, let sound = job.sound, let song = job.song else { return }
                    if let slot = song.nextSlot(from: job.track.id == self.playing ? self.place() : 0) {
                        await Task.detached(priority: .userInitiated) { song.split(slot, of: sound, with: splitter) }.value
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
