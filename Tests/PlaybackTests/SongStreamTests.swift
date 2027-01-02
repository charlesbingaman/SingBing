import AVFAudio
import Foundation
import Shared
import Testing
@testable import Playback

/// One long tone cut into files, as an album recorded without pauses is.
struct CutTone {
    let folder: URL
    let files: [URL]
    static func sample(_ frame: Int, _ rate: Double) -> Float { Float(sin(Double(frame) / rate * 2 * .pi * 441) * 0.25) }

    init(rate: Double = 44100, channels: AVAudioChannelCount = 2, lengths: [Int]) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var start = 0
        var files: [URL] = []
        for (number, length) in lengths.enumerated() {
            let url = folder.appending(path: "\(number).wav")
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                                                                   AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(length))!
            buffer.frameLength = AVAudioFrameCount(length)
            for channel in 0..<Int(channels) { for frame in 0..<length { buffer.floatChannelData![channel][frame] = Self.sample(start + frame, rate) } }
            try file.write(from: buffer)
            start += length
            files.append(url)
        }
        self.files = files
    }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Suite struct SongStreamTests {
    func output(_ rate: Double) -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)! }

    /// Reads everything, lining up one file after the other.
    func read(_ files: [URL], _ format: AVAudioFormat, frames: AVAudioFrameCount = 10000, at seconds: Double = 0) throws -> (samples: [Float], pieces: [SongStream.Piece]) {
        let stream = try SongStream(Sound(item: 0, url: files[0]), at: seconds, format: format)
        var pieces: [SongStream.Piece] = []
        while !stream.isDone {
            let number = stream.newest.number
            stream.lineUp = files.indices.contains(number + 1) ? Sound(item: number + 1, url: files[number + 1]) : nil
            pieces += try stream.read(frames)
        }
        let samples = pieces.flatMap { Array(UnsafeBufferPointer(start: $0.buffer.floatChannelData![1], count: Int($0.buffer.frameLength))) }
        return (samples, pieces)
    }

    @Test(arguments: [44100.0, 48000, 96000]) func songsJoinWithoutAGap(_ rate: Double) throws {
        let lengths = [30011, 20101, 40007]
        let tone = try CutTone(lengths: lengths)
        defer { tone.remove() }
        let (samples, pieces) = try read(tone.files, output(rate))
        let total = lengths.reduce(0, +)
        #expect(abs(samples.count - Int(Double(total) * rate / 44100)) <= 2)
        var worst: Float = 0
        // Away from the very start and end, where a converter has nothing to lean on.
        for frame in 200..<(samples.count - 200) { worst = max(worst, abs(samples[frame] - CutTone.sample(frame, rate))) }
        #expect(worst < 0.0005, "off by \(worst)")
        // Each song begins where the one before ended.
        for number in 0..<3 {
            let frames = pieces.filter { $0.number == number }.reduce(0) { $0 + Int($1.buffer.frameLength) }
            #expect(abs(Double(frames) - Double(lengths[number]) * rate / 44100) <= 2)
            #expect(pieces.first { $0.number == number }?.seconds == 0)
        }
    }

    @Test func startsInTheMiddle() throws {
        let tone = try CutTone(lengths: [88200])
        defer { tone.remove() }
        let (samples, pieces) = try read(tone.files, output(44100), at: 1)
        #expect(samples.count == 44100)
        #expect(pieces[0].seconds == 1)
        #expect(samples[0] == 0)
        #expect(abs(samples[2000] - CutTone.sample(46100, 44100)) < 0.0005)
        for odd in [Double.nan, .infinity, -5] { #expect(try read(tone.files, output(44100), at: odd).pieces[0].seconds == 0) }
        #expect(try read(tone.files, output(44100), at: 1e300).samples.isEmpty)
    }

    @Test func monoIsHeardOnBothSides() throws {
        let tone = try CutTone(channels: 1, lengths: [20000])
        defer { tone.remove() }
        let (samples, _) = try read(tone.files, output(44100))
        #expect(samples.map(abs).max()! > 0.24)
    }

    @Test func songsOfDifferentKindsFollowEachOther() throws {
        let one = try CutTone(lengths: [30000]), two = try CutTone(rate: 96000, channels: 1, lengths: [96000])
        defer { one.remove(); two.remove() }
        let (samples, pieces) = try read([one.files[0], two.files[0], one.files[0]], output(48000))
        #expect(Set(pieces.map(\.number)) == [0, 1, 2])
        #expect(abs(samples.count - (2 * 32653 + 48000)) <= 200)
    }

    /// Encoders add silence at both ends. The file says how much, and none of it may be heard.
    @Test func compressedSongsJoinWithoutAGapToo() throws {
        let lengths = [60011, 50101, 44100]
        let tone = try CutTone(lengths: lengths)
        defer { tone.remove() }
        let songs = try tone.files.map { url in
            let to = url.deletingPathExtension().appendingPathExtension("m4a")
            let input = try AVAudioFile(forReading: url)
            let output = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100.0, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
            let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length))!
            try input.read(into: buffer)
            try output.write(from: buffer)
            return to
        }
        let (samples, _) = try read(songs, output(44100))
        #expect(samples.count == lengths.reduce(0, +))
        var worst: Float = 0
        for frame in 1000..<(samples.count - 1000) { worst = max(worst, abs(samples[frame] - CutTone.sample(frame, 44100))) }
        print("MEASURE AAC worst difference \(worst) of 0.25")
        #expect(worst < 0.05)

        // Starting inside a compressed song gives the same sound as playing up to there.
        let (late, _) = try read([songs[0]], output(44100), at: 0.5)
        var off: Float = 0
        for frame in 500..<20000 { off = max(off, abs(late[frame] - samples[22050 + frame])) }
        print("MEASURE AAC seek difference \(off)")
        #expect(off < 0.01)
    }

    @Test func aBrokenFileIsNamed() throws {
        let tone = try CutTone(lengths: [30000])
        defer { tone.remove() }
        let broken = tone.folder.appending(path: "broken.m4a")
        try Data("not a song".utf8).write(to: broken)
        #expect(throws: SongStream.Fault.self) { try read([tone.files[0], broken], output(48000)) }
    }
}

@Suite struct VolumeTests {
    @Test func stepsLandOnWholeSteps() {
        var volume = Volume(level: 0.5)
        volume.step(up: true)
        #expect(volume.level == 17.0 / 32)
        volume.roll(by: 0.01)
        volume.step(up: false)
        #expect(volume.level == 17.0 / 32)
        for _ in 0..<40 { volume.step(up: false) }
        #expect(volume.level == 0 && volume.gain == 0)
    }
    @Test(arguments: [("50", 1.0), ("1e300", 1), ("-3", 0), ("0.25", 0.25)]) func aDamagedFileStaysInRange(_ level: String, _ expected: Double) throws {
        let volume = try JSONDecoder().decode(Volume.self, from: Data(#"{"level":\#(level),"isMuted":false}"#.utf8))
        #expect(volume.level == expected && volume.gain <= 1 && volume.percent <= 100)
        #expect(try JSONDecoder().decode(Volume.self, from: JSONEncoder().encode(volume)) == volume)
    }
    @Test func turningUpEndsAMute() {
        var volume = Volume(level: 0.5, isMuted: true)
        #expect(volume.gain == 0)
        volume.roll(by: -0.1)
        #expect(volume.isMuted)
        volume.roll(by: 0.1)
        #expect(!volume.isMuted && volume.percent == 50)
        volume.set(.nan)
        #expect(volume.percent == 50)
    }
}
