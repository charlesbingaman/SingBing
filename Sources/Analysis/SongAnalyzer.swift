import Foundation
import Shared

/// Keeps every song's analysis, and measures the missing ones one at a time in the background:
/// first what plays next, then the rest of the library when the Mac has power to spare.
public actor SongAnalyzer: SongAnalyzing {
    private let storage: Storage
    private let source: any AudioSource
    private let measurer: SongMeasuring
    private let power: any PowerSensing

    private var preferred: [Track] = []
    private var backlog: [Track] = []
    /// What the library last said about a song, to notice a changed file.
    private var known: [TrackID: Track] = [:]
    /// Files that were missing, or that Apple's analysis failed on. Tried again at the next start.
    private var setAside: Set<TrackID> = []
    /// Apple's analysis sometimes brings down its whole process, on a song that works the next time.
    private var failedOnce: Set<TrackID> = []
    private var recent: [(id: TrackID, found: SongAnalysis)] = []
    private var listeners: [UUID: AsyncStream<TrackID>.Continuation] = [:]
    private var work: Task<Void, Never>?
    private var watch: Task<Void, Never>?

    public init(storage: Storage, source: any AudioSource, measurer: @escaping SongMeasuring, power: any PowerSensing = MacPower()) {
        (self.storage, self.source, self.measurer, self.power) = (storage, source, measurer, power)
    }

    deinit {
        work?.cancel()
        watch?.cancel()
        for listener in listeners.values { listener.finish() }
    }

    // MARK: Asking

    public func analysis(of track: TrackID) -> AnalysisOutcome {
        if let known = known[track], known.access != .open { return .impossible }
        if let found = recall(track) { return .ready(found) }
        if let record = record(track), !record.isPossible { return .impossible }
        return .notYet
    }

    /// Each song as its analysis becomes ready, or turns out to be impossible.
    public func finished() -> AsyncStream<TrackID> {
        let name = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: TrackID.self)
        listeners[name] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.drop(name) } }
        return stream
    }

    private func drop(_ name: UUID) { listeners[name] = nil }

    // MARK: Work to do

    /// The playing song and the ones after it, in order. Replaces the last list.
    public func prefer(_ tracks: [Track]) {
        for track in tracks { known[track.id] = track }
        preferred = tracks
        start()
    }

    /// The whole library. Songs that are already measured cost one look at their record.
    public func fill(_ library: [Track]) {
        known = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for track in preferred { known[track.id] = track }
        backlog = library.filter { $0.access == .open }.reversed()
        start()
    }

    /// For songs that left the library.
    public func forget(_ tracks: [TrackID]) {
        let gone = Set(tracks)
        for id in gone {
            known[id] = nil
            try? storage.remove(Self.name(id))
        }
        recent.removeAll { gone.contains($0.id) }
        preferred.removeAll { gone.contains($0.id) }
        backlog.removeAll { gone.contains($0.id) }
    }

    private func start() {
        if watch == nil {
            let changes = power.changes()
            watch = Task { [weak self] in for await _ in changes { await self?.resume() } }
        }
        resume()
    }

    private func resume() {
        guard work == nil, let job = nextJob() else { return }
        // The song that plays next is wanted soon; the rest may take its time.
        work = Task.detached(priority: job.isPreferred ? .utility : .background) { [weak self, measurer, source] in
            let result: Result<Measured, any Error>
            do { result = .success(try await measurer(source.address(of: job.track))) } catch { result = .failure(error) }
            await self?.finish(job.track, result)
        }
    }

    private func nextJob() -> (track: Track, isPreferred: Bool)? {
        let allowance = power.allowance()
        let limit = switch allowance { case .all: Int.max; case .next(let count): count; case .nothing: 0 }
        if let track = preferred.prefix(limit).first(where: needsWork) { return (track, true) }
        guard allowance == .all else { return nil }
        while let track = backlog.popLast() { if needsWork(track) { return (track, false) } }
        return nil
    }

    private func needsWork(_ track: Track) -> Bool {
        track.access == .open && !setAside.contains(track.id) && !recent.contains { $0.id == track.id } && record(track.id) == nil
    }

    private func finish(_ track: Track, _ result: Result<Measured, any Error>) {
        work = nil
        defer { resume() }
        // The file changed or left the library meanwhile: this result is for another sound.
        guard let now = known[track.id], Record.Stamp(now) == Record.Stamp(track) else { return }
        switch result {
        case .success(let found):
            remember(track.id, found.analysis)
            if found.isComplete { save(Record(found.analysis, of: track), track.id) } else { setAside.insert(track.id) }
        case .failure(let error):
            let isFinal = error is MeasuringFault || [.protected, .unsupported].contains(error as? SourceError)
            guard isFinal else {
                if error is SourceError || !failedOnce.insert(track.id).inserted { setAside.insert(track.id) } else { backlog.append(now) }
                return
            }
            save(Record(nil, of: track), track.id)
        }
        for listener in listeners.values { listener.yield(track.id) }
    }

    // MARK: Keeping

    private static func name(_ id: TrackID) -> String { "analysis/\(id)" }

    private func save(_ record: Record, _ id: TrackID) {
        // A full disk must not make the same song be measured again and again.
        do { try storage.save(record, Self.name(id)) } catch { setAside.insert(id) }
    }

    /// Nil if there is none, or if it is for an older file or an older way of measuring.
    private func record(_ id: TrackID) -> Record? {
        guard let record = storage.load(Record.self, Self.name(id)), record.version == SongAnalysis.currentVersion else { return nil }
        if let track = known[id], Record.Stamp(track) != record.stamp { return nil }
        return record
    }

    private func recall(_ id: TrackID) -> SongAnalysis? {
        if let found = recent.first(where: { $0.id == id })?.found { return found }
        guard let found = record(id)?.analysis else { return nil }
        remember(id, found)
        return found
    }

    private func remember(_ id: TrackID, _ found: SongAnalysis) {
        recent.removeAll { $0.id == id }
        recent.append((id, found))
        if recent.count > 12 { recent.removeFirst() }
    }
}
