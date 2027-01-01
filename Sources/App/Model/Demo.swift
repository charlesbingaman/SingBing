import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A made-up music library for `--demo`, so that the app is never tried out with real music.
/// Names, covers and sound are all invented here.
enum Demo {
    enum Fault: Error { case noPicture, noSound, noExport }

    /// Writes 12 albums and a few loose songs into an empty folder.
    static func makeLibrary(in folder: URL) async throws {
        let work = FileManager.default.temporaryDirectory.appending(path: "SingBing-demo-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // One long recording for each groove. Every song is a part of one of them.
        let grooves = Set(albums.map(\.groove))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for groove in grooves { group.addTask { try record(groove, to: work.appending(path: groove.file)) } }
            try await group.waitForAll()
        }
        var songs: [Song] = []
        for album in albums {
            let cover = album.hasCover ? try draw(album) : nil
            let place = folder.appending(path: album.artist ?? "Unknown").appending(path: album.title ?? "Loose songs")
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            for (index, title) in album.songs.enumerated() {
                // 20 to 90 s, the same on every run.
                let seconds = Double(20 + (title.utf8.reduce(index * 31) { $0 + Int($1) * 7 }) % 71)
                let name = String(format: "%02d ", index + 1) + title + ".m4a"
                songs.append(Song(album: album, number: index + 1, title: title, seconds: seconds, cover: cover,
                                  sound: work.appending(path: album.groove.file), file: place.appending(path: name)))
            }
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, song) in songs.enumerated() {
                if index >= 8 { try await group.next() }
                group.addTask { try await write(song) }
            }
            try await group.waitForAll()
        }
    }

    // MARK: What is in it

    private struct Groove: Hashable {
        /// 0 has no beat at all.
        let tempo: Double
        /// The lowest note, as a MIDI number.
        let root: Int
        let isMinor: Bool
        var file: String { "\(Int(tempo))-\(root)-\(isMinor).m4a" }
    }
    private enum Drawing { case disc, photo, folds, hills, clash, frost, stripes, moon, blocks }
    private struct Album {
        let title: String?, artist: String?
        let genre: String, year: Int
        let composer: String?
        let groove: Groove
        /// Dark, middle and light.
        let colors: [UInt32]
        let drawing: Drawing
        var hasCover = true
        let songs: [String]
    }
    private struct Song {
        let album: Album
        let number: Int, title: String, seconds: Double
        let cover: Data?
        let sound: URL, file: URL
    }

    private static let albums: [Album] = [
        // The six hard covers of round three.
        Album(title: "Ferry Terminal Sessions", artist: "The Okumura Quartet", genre: "Jazz", year: 1961, composer: "Kenji Okumura",
              groove: Groove(tempo: 124, root: 38, isMinor: true), colors: [0x163A6B, 0x2C62A8, 0xF3B33D], drawing: .disc,
              songs: ["Pier 41", "Salt and Brass", "Harbor Lights at Nine", "Blue Tarpaulin", "Last Boat Out", "Gull Waltz", "Moorings"]),
        Album(title: "Silver Gelatin", artist: "Pale Motorik", genre: "Post-punk", year: 1981, composer: "Ines Kolar",
              groove: Groove(tempo: 168, root: 40, isMinor: true), colors: [0x111111, 0x8A8A8A, 0xF0F0F0], drawing: .photo,
              songs: ["Contact Sheet", "Grey Card", "Static Bloom", "Stairwell", "Fixer", "Negative Space", "Dark Room"]),
        Album(title: "Linen", artist: "Wren Halloway", genre: "Folk", year: 2014, composer: "Wren Halloway",
              groove: Groove(tempo: 84, root: 43, isMinor: false), colors: [0xB59A78, 0xD9C9AC, 0xEFE6D2], drawing: .folds,
              songs: ["Kettle Song", "Clothesline", "Paper Boats", "Flour and Water", "Window Seat", "Slow River", "Linen"]),
        Album(title: "Peat", artist: "Dust Cartel", genre: "Blues", year: 1994, composer: "Earl Tibbs",
              groove: Groove(tempo: 96, root: 45, isMinor: true), colors: [0x3F4A2C, 0x5B5A35, 0x6E5B3C], drawing: .hills,
              songs: ["Sunday Shoes", "Borrowed Guitar", "Marrow Road", "Toll Bridge", "River Keeps Its Own", "Low Gear", "No Map"]),
        Album(title: "Hyperfruit", artist: "NEON KOI", genre: "Electronic", year: 2023, composer: "Yuki Amano",
              groove: Groove(tempo: 128, root: 42, isMinor: true), colors: [0x19E3FF, 0xFF2BD6, 0xB6FF1A], drawing: .clash,
              songs: ["Boot Sequence", "Pixel Fruit", "Sugar Circuit", "Thousand Suns", "Ceiling Glow", "Loop Garden", "Say My Name"]),
        Album(title: "Salt", artist: "Ilse Varga", genre: "Ambient", year: 2019, composer: "Ilse Varga",
              groove: Groove(tempo: 0, root: 36, isMinor: false), colors: [0xC9D6DC, 0xF4F6F7, 0xDFE7EA], drawing: .frost,
              songs: ["Brine", "White Field", "Hoarfrost", "Thaw Line", "Glass Lake", "Salt", "North Window"]),
        // More to fill the shelves.
        Album(title: "Night Ferry", artist: "The Okumura Quartet", genre: "Jazz", year: 1963, composer: "Kenji Okumura",
              groove: Groove(tempo: 124, root: 38, isMinor: true), colors: [0x3B1D5E, 0x7A3FB0, 0xFFD166], drawing: .moon,
              songs: ["Crossing", "Engine Room", "Half Past Two", "Lantern", "The Other Shore"]),
        Album(title: "Brass Weather", artist: "Dolores Vane", genre: "Soul", year: 1972, composer: "Dolores Vane",
              groove: Groove(tempo: 96, root: 45, isMinor: true), colors: [0x5E1D1D, 0xC0392B, 0xF6E7C1], drawing: .stripes,
              songs: ["Barometer", "Hold the Umbrella", "Heatwave on Vine", "Thunder, Darling", "Clear by Morning", "Porch Light"]),
        Album(title: "Low Ceiling", artist: "Sam Adeyemi Trio", genre: "Hip-Hop", year: 2008, composer: nil,
              groove: Groove(tempo: 84, root: 43, isMinor: false), colors: [0x0F3D3E, 0x1F8A70, 0xF2A65A], drawing: .blocks,
              songs: ["Mind Your Head", "Basement Sun", "Two Steps Down", "Radiator", "Landlord", "Key Under the Mat"]),
        Album(title: "Tin Roof", artist: "Marcel Oyelaran", genre: "World", year: 1999, composer: "Marcel Oyelaran",
              groove: Groove(tempo: 128, root: 42, isMinor: true), colors: [0x3A2A12, 0xA9742B, 0xE9E1CF], drawing: .stripes,
              songs: ["First Rain", "Market Day", "Iron and Mango", "Cousins", "Dry Season"]),
        // What real folders lack: a cover, an artist, an album.
        Album(title: "Quiet Hours", artist: "Ruth Lindqvist", genre: "Classical", year: 2016, composer: "Ruth Lindqvist",
              groove: Groove(tempo: 0, root: 36, isMinor: false), colors: [0x22223B, 0x4A4E69, 0xC9ADA7], drawing: .moon, hasCover: false,
              songs: ["Prelude for a Sleeping House", "Lamp", "Snow on the Sill", "Étude in Grey", "Before the Birds"]),
        Album(title: "Second Set", artist: nil, genre: "Jazz", year: 1965, composer: nil,
              groove: Groove(tempo: 124, root: 38, isMinor: true), colors: [0x102A43, 0x486581, 0xF0B429], drawing: .disc,
              songs: ["Count Us In", "Ashtray Blues", "Who Called a Cab?", "Encore, Maybe", "Chairs on Tables"]),
        Album(title: nil, artist: "Dolores Vane", genre: "Soul", year: 1974, composer: nil,
              groove: Groove(tempo: 96, root: 45, isMinor: true), colors: [0x3D2C2E, 0x8C5E58, 0xF2D0A4], drawing: .moon, hasCover: false,
              songs: ["Slow Ferry (Demo)", "Untitled Tape, Side B"]),
    ]

    // MARK: Files

    private static func write(_ song: Song) async throws {
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: song.sound), presetName: AVAssetExportPresetPassthrough) else { throw Fault.noExport }
        // Another part of the recording for every song, always from the start of a bar of 4.
        let beat = song.album.groove.tempo > 0 ? 60 / song.album.groove.tempo : 1
        let start = min(Double(song.number - 1) * 8 * beat, recorded - 90)
        export.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 44100), duration: CMTime(seconds: song.seconds, preferredTimescale: 44100))
        var items: [AVMetadataItem] = []
        func add(_ name: AVMetadataIdentifier, _ value: (any NSCopying & NSObjectProtocol)?) {
            guard let value else { return }
            let item = AVMutableMetadataItem()
            (item.identifier, item.value) = (name, value)
            items.append(item)
        }
        add(.iTunesMetadataSongName, song.title as NSString)
        add(.iTunesMetadataArtist, song.album.artist as NSString?)
        add(.iTunesMetadataAlbum, song.album.title as NSString?)
        add(.iTunesMetadataUserGenre, song.album.genre as NSString)
        add(.iTunesMetadataComposer, song.album.composer as NSString?)
        add(.iTunesMetadataReleaseDate, String(song.album.year) as NSString)
        if song.album.title != nil {
            add(.iTunesMetadataTrackNumber, Data([0, 0, 0, UInt8(song.number), 0, UInt8(song.album.songs.count), 0, 0]) as NSData)
        }
        if song.album.groove.tempo > 0 { add(.iTunesMetadataBeatsPerMin, NSNumber(value: Int16(song.album.groove.tempo))) }
        add(.iTunesMetadataCoverArt, song.cover as NSData?)
        export.metadata = items
        try await export.export(to: song.file, as: .m4a)
    }

    // MARK: Sound

    private static let rate = 44100.0
    /// Long enough for the longest song to begin a few bars in.
    private static let recorded = 130.0

    /// Three parts of four bars, quiet, full and with a melody, put together like a song.
    private static func record(_ groove: Groove, to url: URL) throws {
        let parts = (0..<3).map { phrase(groove, part: $0) }
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        let length = parts[0].count
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(length)), let channels = buffer.floatChannelData else { throw Fault.noSound }
        buffer.frameLength = AVAudioFrameCount(length)
        let order = [0, 1, 1, 2, 1, 2, 0, 2]
        for step in 0..<Int((recorded * rate / Double(length)).rounded(.up)) {
            for channel in 0..<2 {
                parts[order[step % order.count]].withUnsafeBufferPointer { channels[channel].update(from: $0.baseAddress!, count: length) }
            }
            try file.write(from: buffer)
        }
    }

    private static func phrase(_ groove: Groove, part: Int) -> [Float] {
        let beat = 60 / (groove.tempo > 0 ? groove.tempo : 60)
        let hasBeat = groove.tempo > 0
        var out = [Float](repeating: 0, count: Int(16 * beat * rate))
        /// Adds a voice from a beat on. The shape gets seconds since its start.
        func voice(at place: Double, for length: Double, _ shape: (Double) -> Double) {
            let first = Int(place * beat * rate), count = min(Int(length * rate), out.count - first)
            guard count > 0 else { return }
            for frame in 0..<count { out[first + frame] += Float(shape(Double(frame) / rate)) }
        }
        func hertz(_ note: Int) -> Double { 440 * pow(2, Double(note - 69) / 12) }
        let third = groove.isMinor ? 3 : 4
        for (bar, step) in (groove.isMinor ? [0, 8, 3, 10] : [0, 5, 9, 7]).enumerated() {
            // The pad swells at both ends of its bar, so that joining the parts makes no click.
            let bar4 = 4 * beat
            for note in [0, third, 7, 12] {
                let turn = 2 * Double.pi * hertz(groove.root + 12 + step + note)
                voice(at: Double(bar * 4), for: bar4) { sin($0 * turn) * 0.045 * min(1, $0 * 8, (bar4 - $0) * 8) }
            }
            guard part > 0 else { continue }
            if hasBeat {
                let bass = 2 * Double.pi * hertz(groove.root + step)
                for quarter in 0..<4 {
                    let place = Double(bar * 4 + quarter)
                    voice(at: place, for: min(0.3, beat * 0.9)) { sin(2 * .pi * (55 * $0 + 4 * (1 - exp(-$0 * 30)))) * exp(-$0 * 14) * 0.34 }
                    voice(at: place + 0.5, for: beat * 0.45) { sin($0 * bass) * 0.16 * min(1, $0 * 200, (beat * 0.45 - $0) * 60) }
                    if quarter % 2 == 1 {
                        var noise = UInt32(7)
                        voice(at: place, for: 0.18) { noise = noise &* 1664525 &+ 1013904223; return (Double(noise >> 8) / 8388608 - 1) * exp(-$0 * 26) * 0.16 }
                    }
                    var hiss = UInt32(3), last = 0.0
                    voice(at: place + 0.5, for: 0.05) {
                        hiss = hiss &* 1664525 &+ 1013904223
                        let now = Double(hiss >> 8) / 8388608 - 1
                        defer { last = now }
                        return (now - last) * exp(-$0 * 90) * 0.09
                    }
                }
            }
            guard part == 2 else { continue }
            for (place, note) in [(0.0, 12), (1.5, 7), (2, 12 + third), (3, 7)] {
                let turn = 2 * Double.pi * hertz(groove.root + 24 + step + note)
                voice(at: Double(bar * 4) + place, for: beat * 0.95) { time in
                    (sin(time * turn) + 0.3 * sin(time * turn * 2)) * exp(-time * 3) * 0.11 * min(1, time * 150, (beat * 0.95 - time) * 60)
                }
            }
        }
        return out
    }

    // MARK: Covers

    private static func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }

    private static func draw(_ album: Album) throws -> Data {
        let side = 900.0
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Fault.noPicture }
        // From 0 to 1, with y going up.
        context.scaleBy(x: side, y: side)
        let (dark, middle, light) = (album.colors[0], album.colors[1], album.colors[2])
        func sweep(_ from: UInt32, _ to: UInt32, _ a: CGPoint = CGPoint(x: 0, y: 1), _ b: CGPoint = CGPoint(x: 1, y: 0)) {
            guard let gradient = CGGradient(colorsSpace: space, colors: [color(from), color(to)] as CFArray, locations: nil) else { return }
            context.drawLinearGradient(gradient, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        func disc(_ x: Double, _ y: Double, _ r: Double, _ fill: UInt32, _ alpha: Double = 1) {
            context.setFillColor(color(fill, alpha))
            context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        func shape(_ points: [(Double, Double)], _ fill: UInt32, _ alpha: Double = 1) {
            context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            context.closePath()
            context.setFillColor(color(fill, alpha))
            context.fillPath()
        }
        switch album.drawing {
        case .disc:
            sweep(middle, dark)
            disc(0.2, 0.1, 0.42, dark)
            shape([(0.48, 1), (0.56, 1), (1, 0.28), (1, 0.16)], dark, 0.7)
            disc(0.68, 0.7, 0.16, light)
        case .photo:
            sweep(light, dark)
            // Stairs, like a print from a darkroom.
            for step in 0..<9 {
                let at = Double(step) / 9
                shape([(at, 0), (at, 0.1 + at * 0.8), (1, 0.1 + at * 0.8), (1, 0)], step % 2 == 0 ? dark : middle, 0.5)
            }
            disc(0.24, 0.76, 0.12, light)
        case .folds:
            sweep(light, middle)
            for fold in 0..<6 {
                let at = Double(fold) * 0.19
                shape([(at, 0), (at + 0.07, 0), (at + 0.2, 1), (at + 0.05, 1)], dark, 0.28)
            }
        case .hills:
            sweep(light, middle, CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 0.3))
            shape([(0, 0), (0, 0.55), (0.3, 0.68), (0.62, 0.5), (1, 0.62), (1, 0)], middle)
            shape([(0, 0), (0, 0.3), (0.42, 0.42), (1, 0.24), (1, 0)], dark)
            shape([(0.44, 0), (0.6, 0), (0.5, 0.39), (0.48, 0.39)], light, 0.8)
        case .clash:
            sweep(middle, middle)
            shape([(0, 0), (0, 0.72), (0.72, 0)], dark)
            disc(0.62, 0.6, 0.27, light)
            disc(0.62, 0.6, 0.15, middle)
            shape([(0.05, 0.94), (0.5, 0.94), (0.5, 0.86), (0.05, 0.86)], dark)
        case .frost:
            sweep(middle, light)
            disc(0.5, 0.52, 0.3, dark, 0.45)
            disc(0.5, 0.52, 0.22, middle)
            shape([(0, 0.2), (1, 0.24), (1, 0.215), (0, 0.19)], dark, 0.7)
        case .stripes:
            sweep(light, light)
            for stripe in 0..<7 {
                let at = Double(stripe) / 7
                shape([(0, at), (0, at + 0.08), (1, at + 0.22), (1, at + 0.06)], stripe % 2 == 0 ? middle : dark)
            }
        case .moon:
            sweep(dark, middle)
            disc(0.5, 0.62, 0.21, light)
            disc(0.59, 0.67, 0.18, dark, 0.85)
            shape([(0, 0), (0, 0.24), (1, 0.3), (1, 0)], dark)
        case .blocks:
            sweep(dark, dark)
            shape([(0.08, 0.08), (0.08, 0.62), (0.47, 0.62), (0.47, 0.08)], middle)
            shape([(0.53, 0.38), (0.53, 0.92), (0.92, 0.92), (0.92, 0.38)], light)
            disc(0.725, 0.2, 0.12, middle)
        }
        let data = NSMutableData()
        guard let image = context.makeImage(), let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw Fault.noPicture }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw Fault.noPicture }
        return data as Data
    }
}
