import AVFoundation
import CoreGraphics
import ImageIO
import Shared
import UniformTypeIdentifiers

/// Makes small songs for tests and demos. No real music is ever used.
public enum Songs {
    public struct Tags: Sendable {
        public var title, artist, album, albumArtist, genre: String?
        public var number: Int?
        public var cover: Data?
        public init(title: String? = nil, artist: String? = nil, album: String? = nil, albumArtist: String? = nil,
                    genre: String? = nil, number: Int? = nil, cover: Data? = nil) {
            (self.title, self.artist, self.album, self.albumArtist) = (title, artist, album, albumArtist)
            (self.genre, self.number, self.cover) = (genre, number, cover)
        }
    }
    public enum Fault: Error { case noPicture, noExport }

    /// An empty folder that the test removes when it is done.
    public static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A tone with a click on each beat, 16-bit WAV, no tags.
    public static func wav(at url: URL, seconds: Double = 1, hertz: Double = 440, tempo: Double = 120, rate: Double = 44100) throws {
        try write(url, [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false],
                  seconds: seconds, hertz: hertz, tempo: tempo, rate: rate)
    }

    /// The same as AAC, with tags.
    public static func m4a(at url: URL, tags: Tags, seconds: Double = 1, hertz: Double = 440, tempo: Double = 120) async throws {
        let plain = url.deletingLastPathComponent().appending(path: "." + UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: plain) }
        try write(plain, [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100.0, AVNumberOfChannelsKey: 2],
                  seconds: seconds, hertz: hertz, tempo: tempo, rate: 44100)
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPresetPassthrough) else { throw Fault.noExport }
        var items: [AVMetadataItem] = []
        func add(_ name: AVMetadataIdentifier, _ value: (any NSCopying & NSObjectProtocol)?) {
            guard let value else { return }
            let item = AVMutableMetadataItem()
            item.identifier = name
            item.value = value
            items.append(item)
        }
        add(.iTunesMetadataSongName, tags.title as NSString?)
        add(.iTunesMetadataArtist, tags.artist as NSString?)
        add(.iTunesMetadataAlbum, tags.album as NSString?)
        add(.iTunesMetadataAlbumArtist, tags.albumArtist as NSString?)
        add(.iTunesMetadataUserGenre, tags.genre as NSString?)
        if let number = tags.number { add(.iTunesMetadataTrackNumber, Data([0, 0, 0, UInt8(clamping: number), 0, 0, 0, 0]) as NSData) }
        add(.iTunesMetadataCoverArt, tags.cover as NSData?)
        export.metadata = items
        try await export.export(to: url, as: .m4a)
    }

    /// A square PNG of one color.
    public static func cover(red: Double, green: Double, blue: Double, side: Int = 64) throws -> Data {
        let data = NSMutableData()
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Fault.noPicture }
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        guard let image = context.makeImage() else { throw Fault.noPicture }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw Fault.noPicture }
        return data as Data
    }

    private static func write(_ url: URL, _ settings: [String: Any], seconds: Double, hertz: Double, tempo: Double, rate: Double) throws {
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let frames = AVAudioFrameCount(seconds * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames), let channels = buffer.floatChannelData else { return }
        buffer.frameLength = frames
        let beat = 60 / tempo
        for frame in 0..<Int(frames) {
            let time = Double(frame) / rate
            let click = exp(-time.truncatingRemainder(dividingBy: beat) * 40) * 0.5 * sin(time * 2 * .pi * 1500)
            let sample = Float(sin(time * 2 * .pi * hertz) * 0.2 + click)
            for channel in 0..<Int(file.processingFormat.channelCount) { channels[channel][frame] = sample }
        }
        try file.write(from: buffer)
    }
}
