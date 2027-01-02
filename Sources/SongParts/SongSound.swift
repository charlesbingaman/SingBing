import AVFoundation

/// A song's sound, read once into memory as 44.1 kHz stereo. Files are only ever opened for reading.
public struct SongSound: Sendable {
    public var left: [Float], right: [Float]
    public static let rate = 44100.0
    public var seconds: Double { Double(left.count) / Self.rate }
    public init(left: [Float], right: [Float]) { (self.left, self.right) = (left, right) }

    /// Apple Music downloads are turned away by their name alone, before anything is opened.
    public static func isProtected(_ url: URL) -> Bool { ["m4p", "movpkg", "m4b", "aax"].contains(url.pathExtension.lowercased()) }

    public init(_ url: URL) async throws {
        guard !Self.isProtected(url) else { throw PartsTrouble.protected }
        if (try? await AVURLAsset(url: url).load(.hasProtectedContent)) == true { throw PartsTrouble.protected }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0, let goal = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2), let whole = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else { throw PartsTrouble.unreadable }
        var l: [Float] = [], r: [Float] = []
        let expected = Int(Double(file.length) / format.sampleRate * Self.rate) + 4096
        l.reserveCapacity(expected); r.reserveCapacity(expected)
        func take(_ b: AVAudioPCMBuffer) {
            guard let d = b.floatChannelData, b.frameLength > 0 else { return }
            let n = Int(b.frameLength)
            l.append(contentsOf: UnsafeBufferPointer(start: d[0], count: n))
            r.append(contentsOf: UnsafeBufferPointer(start: d[b.format.channelCount > 1 ? 1 : 0], count: n))
        }
        if format.sampleRate == Self.rate, format.channelCount <= 2 {
            while file.framePosition < file.length { try file.read(into: whole); if whole.frameLength == 0 { break }; take(whole) }
        } else {
            guard let converter = AVAudioConverter(from: format, to: goal), let out = AVAudioPCMBuffer(pcmFormat: goal, frameCapacity: 65536) else { throw PartsTrouble.unreadable }
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            // As it is played, or what sits in the middle of six channels would be missing from the parts.
            converter.downmix = format.channelCount > goal.channelCount
            nonisolated(unsafe) let source = whole
            while true {
                var problem: NSError?
                let state = converter.convert(to: out, error: &problem) { _, status in
                    source.frameLength = 0
                    if file.framePosition < file.length { try? file.read(into: source) }
                    status.pointee = source.frameLength > 0 ? .haveData : .endOfStream
                    return source.frameLength > 0 ? source : nil
                }
                if let problem { throw problem }
                take(out)
                if state != .haveData { break }
            }
        }
        guard !l.isEmpty else { throw PartsTrouble.unreadable }
        (left, right) = (l, r)
    }
}
