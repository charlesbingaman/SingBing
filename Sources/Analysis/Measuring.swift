import AVFoundation
import MusicUnderstanding
import Shared
import Synchronization

/// Reads a song once, and gives the same sound to Apple's MusicUnderstanding and to `Sketch`.
/// Keeps nothing of its own. MusicUnderstanding holds on to about 600 MB in the process that calls this.
public func measureSong(at file: URL) async throws -> Measured { try await Measuring.measure(file) }

enum Measuring {
    /// Bars in every song's waveform.
    static let waveformBars = 480
    /// Apple's analysis needs some music to work with. Shorter sounds only get a waveform.
    static let shortest = 10.0
    /// Longer files, such as a whole concert in one piece, only get a waveform too.
    static let longest = 45.0 * 60

    static func measure(_ file: URL) async throws -> Measured {
        // Asked first, so that a protected song is never opened as audio.
        if (try? await AVURLAsset(url: file).load(.hasProtectedContent)) == true { throw MeasuringFault.protected }
        guard let opened = try? AVAudioFile(forReading: file), opened.length > 0 else { throw MeasuringFault.unreadable }
        let seconds = Double(opened.length) / opened.processingFormat.sampleRate
        let reader = Reader(opened)
        var result: MusicUnderstandingSession.SessionResult?
        let isSuitable = (Self.shortest...Self.longest).contains(seconds)
        if isSuitable {
            let session = MusicUnderstandingSession(audioProvider: Feed(reader: reader))
            result = try await withTaskCancellationHandler {
                do { return try await session.analyze() } catch {
                    try Task.checkCancellation()
                    return nil
                }
            } onCancel: { Task { await session.cancel() } }
        }
        // Whatever the analysis left unread, for the waveform.
        while reader.next() != nil { try Task.checkCancellation() }
        try Task.checkCancellation()
        let sketch = reader.sketch
        guard !sketch.energy.isEmpty else { throw MeasuringFault.unreadable }

        var analysis = SongAnalysis()
        analysis.waveform = sketch.waveform(bars: Self.waveformBars)
        var found = Measured(analysis: analysis, isComplete: !isSuitable || result != nil)
        if let result { found.take(result, sketch: sketch, seconds: seconds) }
        return found
    }
}

/// One pass over a file, shared by both listeners.
private final class Reader: Sendable {
    private struct State { var file: AVAudioFile; var sketch: Sketch; var ended = false }
    private let state: Mutex<State>

    init(_ file: sending AVAudioFile) {
        let rate = file.processingFormat.sampleRate
        state = Mutex(State(file: file, sketch: Sketch(rate: rate)))
    }

    var sketch: Sketch { state.withLock { $0.sketch } }

    /// Nil at the end, and where a damaged file stops being readable.
    func next() -> AVReadOnlyAudioPCMBuffer? {
        state.withLock { state in
            guard !state.ended, let buffer = AVAudioPCMBuffer(pcmFormat: state.file.processingFormat, frameCapacity: 65536),
                  (try? state.file.read(into: buffer)) != nil, buffer.frameLength > 0 else {
                state.ended = true
                return nil
            }
            state.sketch.add(buffer)
            return AVReadOnlyAudioPCMBuffer(copying: buffer)
        }
    }
}

private struct Feed: AsyncSequence, Sendable {
    let reader: Reader
    struct AsyncIterator: AsyncIteratorProtocol {
        let reader: Reader
        func next() async -> AVReadOnlyAudioPCMBuffer? { reader.next() }
        func next(isolation actor: isolated (any Actor)?) async -> AVReadOnlyAudioPCMBuffer? { reader.next() }
    }
    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(reader: reader) }
}

extension Measured {
    mutating func take(_ result: MusicUnderstandingSession.SessionResult, sketch: Sketch, seconds: Double) {
        if let rhythm = result.rhythm {
            let beats = rhythm.beats.map(\.seconds).filter { $0.isFinite && $0 >= 0 }
            analysis.beatTrust = sketch.trust(in: beats)
            // Apple names a tempo even for silence and noise, so beats the sound doesn't show are dropped.
            if analysis.beatTrust > 0 {
                analysis.beats = beats
                analysis.bars = rhythm.bars.map(\.seconds).filter { $0.isFinite && $0 >= 0 }
                analysis.tempo = Self.tempo(of: beats)
            }
        }
        if let loudness = result.loudness {
            let whole = Double(loudness.integrated.value)
            analysis.integratedLoudness = whole.isFinite && whole > -70 ? whole : nil
            analysis.loudness = Self.loudness(loudness.momentary.map { ($0.time.seconds, $0.value) })
        }
        if let structure = result.structure {
            analysis.sections = Self.sections(structure.sections.map { ($0.start.seconds, $0.end.seconds) }, seconds: seconds)
        }
        if let pace = result.pace {
            analysis.pace = Self.pace(pace.ranges.map { ($0.range.start.seconds, $0.range.end.seconds, $0.value) }, seconds: seconds)
        }
        // The key that holds longest. Apple gave one for the whole song in every trial.
        if let key = result.key?.ranges.max(by: { $0.range.duration < $1.range.duration })?.value {
            analysis.key = Self.name(key.tonic)
            analysis.mode = key.mode == .minor ? .minor : .major
        }
        if let activity = result.instrumentActivity?.activity {
            for (theirs, ours) in [(InstrumentActivityResult.Instrument.vocal, SongAnalysis.Instrument.vocals),
                                   (.drum, .drums), (.bass, .bass), (.other, .other)] {
                analysis.activity[ours] = activity[theirs].flatMap { Self.curve($0.map { ($0.time.seconds, $0.value) }, step: 0.2) }
            }
        }
    }

    /// The middle beat length. Apple's own number is an average, which a pause or a slow ending pulls down.
    static func tempo(of beats: [Double]) -> Double? {
        let lengths = zip(beats, beats.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }.sorted()
        return lengths.isEmpty ? nil : 60 / lengths[lengths.count / 2]
    }

    /// 1 is the song's own loud level, 0 is 30 dB below it or quieter.
    static func loudness(_ values: [(time: Double, value: Float)]) -> SongAnalysis.Curve? {
        let heard = values.map(\.value).filter { $0.isFinite && $0 > -70 }.sorted()
        guard !heard.isEmpty else { return nil }
        let loud = heard[min(heard.count - 1, heard.count * 95 / 100)]
        return curve(values.map { ($0.time, $0.value.isFinite ? ($0.value - loud + 30) / 30 : 0) }, step: 0.1)
    }

    /// From the song's start to its end without gaps. A piece shorter than 4 seconds joins its neighbor.
    static func sections(_ found: [(start: Double, end: Double)], seconds: Double) -> [SongAnalysis.Section] {
        var starts: [Double] = [0]
        for start in found.map(\.start).sorted() where start.isFinite && start - starts.last! >= 4 && seconds - start >= 4 { starts.append(start) }
        guard !found.isEmpty else { return [] }
        return zip(starts, starts.dropFirst() + [seconds]).map { SongAnalysis.Section(name: "", start: $0, end: $1) }
    }

    /// Against the song's own fastest stretch.
    static func pace(_ ranges: [(start: Double, end: Double, value: Double)], seconds: Double) -> SongAnalysis.Curve? {
        guard let most = ranges.map(\.value).filter(\.isFinite).max(), most > 0, seconds > 0 else { return nil }
        var index = 0
        let sorted = ranges.sorted { $0.start < $1.start }
        return .init(step: 1, values: (0...Int(seconds)).map { second in
            while index + 1 < sorted.count, sorted[index + 1].start <= Double(second) { index += 1 }
            return Float(min(1, max(0, sorted[index].value / most)))
        })
    }

    /// Evenly spaced in time, each value the mean of what falls in its step.
    static func curve(_ values: [(time: Double, value: Float)], step: Double) -> SongAnalysis.Curve? {
        guard let end = values.last?.time, end.isFinite, end >= 0 else { return nil }
        var sums = [Float](repeating: 0, count: Int(end / step) + 1), counts = sums
        for (time, value) in values where time.isFinite && value.isFinite {
            let place = min(sums.count - 1, max(0, Int((time / step).rounded(.down))))
            sums[place] += min(1, max(0, value))
            counts[place] += 1
        }
        var last: Float = 0
        return .init(step: step, values: sums.indices.map { place in
            if counts[place] > 0 { last = sums[place] / counts[place] }
            return last
        })
    }

    static func name(_ tonic: KeyResult.Tonic) -> String {
        let raw = tonic.rawValue
        return raw.prefix(1).uppercased() + (raw.hasSuffix("Sharp") ? "#" : raw.hasSuffix("Flat") ? "b" : "")
    }
}
