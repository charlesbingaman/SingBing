import Accelerate
import AVFAudio

/// Turns songs into one unbroken stream of samples, in the format the output wants.
///
/// Songs of the same kind go through the same converter, so an album recorded without pauses has none:
/// the converter never notices where one file ends and the next begins.
final class SongStream {
    struct Piece {
        let buffer: AVAudioPCMBuffer
        let item: Int
        /// The place in the song where it begins.
        let seconds: Double
        /// Which song of the stream this is, counted from 0. The same song can follow itself.
        let number: Int
        let url: URL
        let gain: Float
        /// The frames at its start in which the sound comes up.
        let fade: Int
        /// Where it is in the song, also between two frames. For what has to fit the song sample by sample.
        let exact: Double
    }
    struct Fault: Error { let item: Int, reason: String }

    let format: AVAudioFormat
    /// Asked once, when a song runs out.
    var lineUp: Sound?
    private(set) var isDone = false
    /// The song that was read last, and its number in the stream.
    var newest: (number: Int, sound: Sound) { (first + songs.count - 1, songs[songs.count - 1].sound) }

    private struct Open {
        let sound: Sound
        let file: AVAudioFile
        /// The first frame of the output that belongs to it, and the place in the song it stands for.
        let start: Int64
        let seconds: Double
        /// Where it really begins, which may be between two frames of the output.
        let exact: Double
    }
    private var songs: [Open]
    /// The number of `songs[0]`.
    private var first = 0
    private var converter: AVAudioConverter
    /// Its format is the converter's too. The converter itself may not be asked anything while it converts.
    private var input: AVAudioPCMBuffer
    /// Frames since the converter was made.
    private var consumed: Int64 = 0
    private var base: Int64 = 0
    private var written: Int64 = 0
    /// Where the songs end that have been read to their end.
    private var ends: [Int64] = []
    private var fadeIn: Int
    private var fault: Fault?
    private var waiting: Sound?

    static let readFrames: AVAudioFrameCount = 16384

    init(_ sound: Sound, at seconds: Double, format: AVAudioFormat) throws {
        self.format = format
        let file = try Self.open(sound)
        let rate = file.processingFormat.sampleRate
        // The place comes from a saved file or from Control Center, so it can be anything.
        let frame = seconds.isFinite ? Int64(min(max(0, seconds * rate), Double(file.length))) : 0
        file.framePosition = frame
        songs = [Open(sound: sound, file: file, start: 0, seconds: Double(frame) / rate, exact: 0)]
        // Starting in the middle of a wave makes a click.
        fadeIn = frame == 0 ? 0 : Int(format.sampleRate * 0.008)
        (converter, input) = try Self.converter(from: file, to: format, item: sound.item)
    }

    /// A song without any sound would end at once, and on repeat start again for good.
    static func empty(_ sound: Sound) -> Fault { Fault(item: sound.item, reason: "There is no sound in this file.") }

    private static func open(_ sound: Sound) throws -> AVAudioFile {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: sound.url) } catch { throw Fault(item: sound.item, reason: error.localizedDescription) }
        guard file.length > 0 else { throw empty(sound) }
        return file
    }

    private static func converter(from file: AVAudioFile, to format: AVAudioFormat, item: Int) throws -> (AVAudioConverter, AVAudioPCMBuffer) {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: readFrames) else {
            throw Fault(item: item, reason: "This kind of sound can't be converted.")
        }
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        // Measured: as exact as the highest setting (-138 dB up to 19 kHz), for a quarter of its work.
        converter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue
        converter.downmix = file.processingFormat.channelCount > format.channelCount
        if file.processingFormat.channelCount == 1, format.channelCount == 2 { converter.channelMap = [0, 0] }
        return (converter, input)
    }

    /// The next piece of about this length, cut where a song ends. Empty once everything has been read.
    func read(_ frames: AVAudioFrameCount) throws -> [Piece] {
        guard !isDone else { return [] }
        if let fault { throw fault }
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return [] }
        var problem: NSError?
        let status = converter.convert(to: output, error: &problem) { [self] _, status in
            if let data = nextInput() {
                status.pointee = .haveData
                return data
            }
            status.pointee = .endOfStream
            return nil
        }
        if status == .error { throw Fault(item: songs[0].sound.item, reason: problem?.localizedDescription ?? "It can't be decoded.") }

        let pieces = cut(output)
        if status == .endOfStream {
            if let next = waiting {
                waiting = nil
                do { try change(to: next) } catch let error as Fault { fault = error }
            } else if fault == nil { isDone = true }
        }
        if pieces.isEmpty, !isDone { return try read(frames) }
        return pieces
    }

    /// Reads on, and straight into the song that is lined up if it is of the same kind.
    private func nextInput() -> AVAudioPCMBuffer? {
        guard waiting == nil, fault == nil else { return nil }
        while true {
            let song = songs[songs.count - 1]
            if song.file.framePosition < song.file.length {
                do { try song.file.read(into: input) } catch {
                    fault = Fault(item: song.sound.item, reason: error.localizedDescription)
                    return nil
                }
                if input.frameLength > 0 {
                    consumed += Int64(input.frameLength)
                    return input
                }
            }
            let exact = Double(base) + Double(consumed) * format.sampleRate / input.format.sampleRate, end = Int64(exact.rounded())
            ends.append(end)
            guard let next = lineUp else { return nil }
            lineUp = nil
            do {
                let file = try Self.open(next)
                guard file.processingFormat == input.format else {
                    waiting = next
                    return nil
                }
                songs.append(Open(sound: next, file: file, start: end, seconds: 0, exact: exact))
            } catch {
                fault = error as? Fault
                return nil
            }
        }
    }

    /// A song came after the stream had already ended.
    func goOn(with sound: Sound) throws {
        try change(to: sound)
        isDone = false
    }

    private func change(to sound: Sound) throws {
        let file = try Self.open(sound)
        (converter, input) = try Self.converter(from: file, to: format, item: sound.item)
        base = written
        consumed = 0
        first += songs.count
        songs = [Open(sound: sound, file: file, start: written, seconds: 0, exact: Double(written))]
        ends = []
    }

    private func cut(_ buffer: AVAudioPCMBuffer) -> [Piece] {
        var pieces: [Piece] = []
        var place = 0
        let total = Int(buffer.frameLength)
        // The last song takes whatever rounding leaves over.
        let isEnd = ends.count == songs.count
        while place < total {
            let song = songs[0]
            let ending = ends.first.map { max(0, Int($0 - written)) } ?? .max
            let isLastSong = isEnd && songs.count == 1
            let length = isLastSong ? total - place : min(total - place, ending)
            let reachesEnd = length == ending
            if length > 0, let part = length == total ? buffer : copy(buffer, place, length) {
                let fade = min(fadeIn, length)
                finish(part, song.sound.gain)
                let seconds = song.seconds + Double(written - song.start) / format.sampleRate, exact = song.seconds + (Double(written) - song.exact) / format.sampleRate
                pieces.append(Piece(buffer: part, item: song.sound.item, seconds: seconds, number: first, url: song.sound.url, gain: song.sound.gain, fade: fade, exact: exact))
                written += Int64(length)
                place += length
            }
            if reachesEnd, !isLastSong {
                songs.removeFirst()
                ends.removeFirst()
                first += 1
            }
        }
        return pieces
    }

    private func copy(_ buffer: AVAudioPCMBuffer, _ place: Int, _ length: Int) -> AVAudioPCMBuffer? {
        guard let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
              let from = buffer.floatChannelData, let to = part.floatChannelData else { return nil }
        part.frameLength = AVAudioFrameCount(length)
        for channel in 0..<Int(format.channelCount) { to[channel].update(from: from[channel] + place, count: length) }
        return part
    }

    private func finish(_ buffer: AVAudioPCMBuffer, _ gain: Float) {
        guard let data = buffer.floatChannelData else { return }
        let length = Int(buffer.frameLength)
        let ramp = min(fadeIn, length)
        for channel in 0..<Int(format.channelCount) {
            if gain != 1 { 
                var gain = gain
                vDSP_vsmul(data[channel], 1, &gain, data[channel], 1, vDSP_Length(length))
            }
            if ramp > 0 {
                var (start, step) = (Float(0), 1 / Float(ramp))
                vDSP_vrampmul(data[channel], 1, &start, &step, data[channel], 1, vDSP_Length(ramp))
            }
        }
        fadeIn = 0
    }
}
