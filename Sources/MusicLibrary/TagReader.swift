import AVFoundation
import Foundation
import Shared

/// What a file says about itself, before corrections.
struct Tags: Codable, Hashable, Sendable {
    var title, artist, album, albumArtist, composer, genre: String?
    var year, number, disc: Int?
    var compilation: Bool?
    var bpm, gain: Double?
    var titleSort, artistSort, albumSort, albumArtistSort: String?
    var recordingMBID, releaseMBID: String?
    /// Taken from the file's place and name, so a lookup may know better.
    var guessed: Set<Guess> = []
    enum Guess: String, Codable, Sendable { case title, artist, album, albumArtist, number }
}

struct FileFacts: Sendable {
    var tags = Tags()
    var seconds: Double = 0
    var format = ""
    var bitRate: Int?
    var sampleRate: Double?
    var picture: Data?
    var lyrics: String?
    var access: Track.Access
}

/// Reads names, numbers and pictures with the system's own reader. Opens files for reading only.
enum TagReader {
    /// Raise it when the reader learns something, so that known files are read once more.
    static let version = 2

    /// Nil when the file can't be opened now, or isn't an ordinary file inside the folder.
    static func read(_ file: FoundFile, root: URL) async -> FileFacts? {
        let url = root.appending(path: file.path, directoryHint: .notDirectory)
        var facts = FileFacts(format: file.format.uppercased(), access: FolderScanner.access(format: file.format))
        if file.format == "movpkg" {
            facts.seconds = packageLength(url, root)
            facts.format = "ALAC"
        } else if (try? SafeFile.open(url, within: root)) == nil {
            return nil
        } else if facts.access != .unsupported {
            // No options: asking for the default by name makes AVFoundation refuse some AIFF and WAV files with -17770.
            let asset = AVURLAsset(url: url)
            if let (items, duration) = try? await asset.load(.metadata, .duration) {
                facts.seconds = duration.seconds.isFinite ? max(0, duration.seconds) : 0
                await take(items, into: &facts)
                await describe(asset, &facts)
            } else if facts.access == .open {
                facts.access = .unsupported
            }
            if facts.access == .open, (try? await asset.load(.hasProtectedContent)) == true { facts.access = .protected }
        }
        fill(&facts.tags, from: file.path)
        return facts
    }

    private static func describe(_ asset: AVURLAsset, _ facts: inout FileFacts) async {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let (formats, rate) = try? await track.load(.formatDescriptions, .estimatedDataRate) else {
            if facts.access == .open { facts.access = .unsupported }
            return
        }
        facts.bitRate = rate > 0 && rate < 1e9 ? Int(rate.rounded()) : nil
        guard let sound = formats.first?.audioStreamBasicDescription else { return }
        facts.sampleRate = sound.mSampleRate > 0 && sound.mSampleRate < 1e7 ? sound.mSampleRate : nil
        switch sound.mFormatID {
        case kAudioFormatMPEGLayer3: facts.format = "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: facts.format = "AAC"
        case kAudioFormatAppleLossless: facts.format = "ALAC"
        case kAudioFormatFLAC: facts.format = "FLAC"
        default: if facts.access == .protected { facts.format = "AAC" }
        }
    }

    // MARK: Tags

    private static func take(_ items: [AVMetadataItem], into facts: inout FileFacts) async {
        for item in items {
            guard let raw = item.identifier?.rawValue, let slash = raw.firstIndex(of: "/") else { continue }
            let name = raw[raw.index(after: slash)...].removingPercentEncoding.map { $0.replacingOccurrences(of: "\0", with: "") }
                ?? String(raw[raw.index(after: slash)...])
            switch name {
            case "TIT2", "TT2", "%A9nam", "©nam": await set(&facts.tags.title, item)
            case "TPE1", "TP1", "%A9ART", "©ART": await set(&facts.tags.artist, item)
            case "TALB", "TAL", "%A9alb", "©alb": await set(&facts.tags.album, item)
            case "TPE2", "TP2", "aART": await set(&facts.tags.albumArtist, item)
            case "TCOM", "TCM", "%A9wrt", "©wrt": await set(&facts.tags.composer, item)
            case "TCON", "TCO", "%A9gen", "©gen": if facts.tags.genre == nil { facts.tags.genre = await text(item).flatMap(Genres.readable) }
            case "gnre": if facts.tags.genre == nil { facts.tags.genre = await numbers(item).first.flatMap(Genres.mp4) }
            case "geID": if facts.tags.genre == nil { facts.tags.genre = await numbers(item).first.flatMap(Genres.apple) }
            case "TDRC", "TYER", "TYE", "%A9day", "©day": if facts.tags.year == nil { facts.tags.year = await text(item).flatMap(year) }
            case "TRCK", "TRK", "trkn": facts.tags.number = await position(item) ?? facts.tags.number
            case "TPOS", "TPA", "disk": facts.tags.disc = await position(item) ?? facts.tags.disc
            case "TCMP", "TCP", "cpil": facts.tags.compilation = await numbers(item).first.map { $0 != 0 }
            case "TBPM", "TBP", "tmpo": facts.tags.bpm = await numbers(item).first.flatMap { (1...999).contains($0) ? Double($0) : nil }
            case "TSOT", "sonm": await set(&facts.tags.titleSort, item)
            case "TSOP", "soar": await set(&facts.tags.artistSort, item)
            case "TSOA", "soal": await set(&facts.tags.albumSort, item)
            case "TSO2", "soaa": await set(&facts.tags.albumArtistSort, item)
            case "APIC", "PIC", "covr": if facts.picture == nil { facts.picture = try? await item.load(.dataValue) }
            case "USLT", "ULT", "%A9lyr", "©lyr": if facts.lyrics == nil { facts.lyrics = SafeText.block(try? await item.load(.stringValue)) }
            case "TXXX", "TXX":
                let extras = try? await item.load(.extraAttributes)
                if let info = extras?[.info] as? String { await custom(info, item, &facts) }
            case "UFID":
                let extras = try? await item.load(.extraAttributes)
                if (extras?[.info] as? String)?.contains("musicbrainz") == true, let data = try? await item.load(.dataValue) {
                    facts.tags.recordingMBID = mbid(String(decoding: data, as: UTF8.self))
                }
            default:
                if name.hasPrefix("com.apple.iTunes.") { await custom(String(name.dropFirst("com.apple.iTunes.".count)), item, &facts) }
            }
        }
    }

    private static func custom(_ name: String, _ item: AVMetadataItem, _ facts: inout FileFacts) async {
        switch name.lowercased() {
        case "replaygain_track_gain":
            facts.tags.gain = await text(item)?.lowercased().replacingOccurrences(of: "db", with: "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").nonEmpty.flatMap(Double.init).flatMap { abs($0) <= 30 ? $0 : nil }
        case "musicbrainz album id": facts.tags.releaseMBID = await text(item).flatMap(mbid)
        case "musicbrainz track id", "musicbrainz recording id": facts.tags.recordingMBID = await text(item).flatMap(mbid)
        default: break
        }
    }

    private static func mbid(_ text: String) -> String? {
        UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)))?.uuidString.lowercased()
    }

    private static func set(_ field: inout String?, _ item: AVMetadataItem) async {
        if field == nil { field = await text(item) }
    }

    private static func text(_ item: AVMetadataItem) async -> String? {
        guard let text = try? await item.load(.stringValue) else { return nil }
        // Several values are separated by a zero in ID3.
        return text.split(separator: "\0").prefix(20).compactMap { SafeText.line(String($0)) }.joined(separator: "; ").nonEmpty
    }

    /// Numbers come as text in ID3, as a number, or as raw bytes in MP4.
    private static func numbers(_ item: AVMetadataItem) async -> [Int] {
        if let n = try? await item.load(.numberValue) { return [n.intValue] }
        if let s = try? await item.load(.stringValue) { return s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
        guard let data = try? await item.load(.dataValue), data.count <= 8 else { return [] }
        return [data.reduce(0) { $0 << 8 | Int($1) }]
    }

    private static func position(_ item: AVMetadataItem) async -> Int? {
        if let data = try? await item.load(.dataValue), data.count >= 6, item.identifier?.rawValue.hasPrefix("itsk/") == true {
            let bytes = [UInt8](data)
            return (Int(bytes[2]) << 8 | Int(bytes[3])).positive
        }
        return await numbers(item).first.flatMap { (1...9999).contains($0) ? $0 : nil }
    }

    private static func year(_ text: String) -> Int? {
        text.firstMatch(of: /\d{4}/).flatMap { Int($0.output) }.flatMap { (1000...2999).contains($0) ? $0 : nil }
    }

    // MARK: What the place and name of a file tell

    private static let plainFolders: Set<String> = ["music", "apple music", "media.localized", "media", "itunes", "itunes media", "itunes music", "downloads"]

    static func fill(_ tags: inout Tags, from path: String) {
        let parts = path.split(separator: "/").map(String.init)
        let name = (parts.last.map { $0 as NSString })?.deletingPathExtension ?? path
        var folders = Array(parts.dropLast().suffix(2))
        // Only "Artist/Album/Song" says something about artist and album.
        if folders.count < 2 || folders.contains(where: { plainFolders.contains($0.lowercased()) }) { folders = [] }
        let album = folders.last.flatMap { $0 == "Unknown Album" ? nil : $0 }
        let artist = folders.first.flatMap { $0 == "Unknown Artist" || $0 == "Compilations" ? nil : $0 }
        if folders.first == "Compilations", tags.compilation == nil { tags.compilation = true }

        func guess(_ what: Tags.Guess, _ value: String?) -> String? {
            if value != nil { tags.guessed.insert(what) }
            return SafeText.line(value.map(unescaped))
        }

        var title = name
        if !folders.isEmpty, let match = name.wholeMatch(of: /(?:(\d{1,2})-)?(\d{2,3})(?:\s*[.\-_]\s*|\s+)(\S.*)/) {
            title = String(match.3)
            if tags.number == nil { tags.number = Int(match.2)?.positive; tags.guessed.insert(.number) }
            if tags.disc == nil { tags.disc = match.1.flatMap { Int($0) }?.positive }
        }
        // Apple Music downloads only carry the names for sorting, and these leave out the article.
        if tags.title == nil { tags.title = tags.titleSort.map { named($0, like: title) } ?? guess(.title, title) }
        if tags.artist == nil { tags.artist = tags.artistSort.map { named($0, like: artist) } ?? guess(.artist, artist) }
        if tags.album == nil { tags.album = tags.albumSort.map { named($0, like: album) } ?? guess(.album, album) }
        if tags.albumArtist == nil, let artist, tags.compilation != true, tags.artist != artist {
            // "Zac Brown Band/…" holds "Zac Brown Band & Kid Rock" as well.
            tags.albumArtist = tags.albumArtistSort.map { named($0, like: artist) }
            if tags.albumArtist == nil {
                tags.albumArtist = ((Folding.key(tags.artist ?? "") + " ").hasPrefix(Folding.key(artist) + " ") ? guess(.albumArtist, artist) : nil)
            }
        }
    }

    /// The Music app writes "_" for what a file name can't hold, or for a dot at the end.
    static func unescaped(_ name: String) -> String {
        name.replacing(/^_(?=\.\.)/, with: ".")
            .replacing(/(\p{L})_(t|s|d|m|re|ll|ve)\b/) { "\($0.1)'\($0.2)" }
            .replacing(/([\p{L})\]])_ (?=\S)/) { "\($0.1): " }
            .replacing(/(\p{L})_$/) { "\($0.1)." }
    }

    private static func named(_ sorted: String, like seen: String?) -> String {
        guard let seen, let space = seen.firstIndex(of: " ") else { return sorted }
        let article = seen[..<space]
        guard ["the", "a", "an"].contains(article.lowercased()), !Folding.key(sorted).hasPrefix(article.lowercased() + " ") else { return sorted }
        return Folding.key(seen) == Folding.key("\(article) \(sorted)") ? "\(article) \(sorted)" : sorted
    }

    // MARK: Lossless Apple Music downloads

    /// These are folders with an encrypted stream. Only the plain list of its parts is read, for the length.
    private static func packageLength(_ url: URL, _ root: URL) -> Double {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.filter { $0.pathExtension == "m3u8" }.map { list in
            guard let data = try? SafeFile.read(list, limit: 1 << 20, within: root) else { return 0 }
            let length = String(decoding: data, as: UTF8.self).split(separator: "\n").reduce(0) { sum, line in
                guard line.hasPrefix("#EXTINF:"), let part = Double(line.dropFirst(8).prefix { $0 != "," }), part > 0, part < 1e5 else { return sum }
                return sum + part
            }
            return min(length, 1e6)
        }.max() ?? 0
    }
}

extension Int { var positive: Int? { self > 0 ? self : nil } }
extension String { var nonEmpty: String? { isEmpty ? nil : self } }

enum Genres {
    /// ID3 allows a number in place of a name, such as "(17)" or "17".
    static func readable(_ text: String) -> String? {
        if ["unknown", "unknown genre", "genre", "none"].contains(Folding.key(text)) { return nil }
        if let match = text.wholeMatch(of: /\(?(\d{1,3})\)?/) { return Int(match.1).flatMap(id3) }
        if let match = text.wholeMatch(of: /\(\d{1,3}\)(.+)/) { return String(match.1) }
        return text
    }

    /// MP4 counts from one. Any number can stand in a file, so it is checked before it is used.
    static func mp4(_ number: Int) -> String? { number > 0 ? id3(number - 1) : nil }

    static func id3(_ number: Int) -> String? { list.indices.contains(number) ? list[number] : nil }

    private static let list = """
        Blues,Classic Rock,Country,Dance,Disco,Funk,Grunge,Hip-Hop,Jazz,Metal,New Age,Oldies,Other,Pop,R&B,Rap,Reggae,Rock,Techno,Industrial,\
        Alternative,Ska,Death Metal,Pranks,Soundtrack,Euro-Techno,Ambient,Trip-Hop,Vocal,Jazz+Funk,Fusion,Trance,Classical,Instrumental,Acid,House,Game,\
        Sound Clip,Gospel,Noise,Alternative Rock,Bass,Soul,Punk,Space,Meditative,Instrumental Pop,Instrumental Rock,Ethnic,Gothic,Darkwave,\
        Techno-Industrial,Electronic,Pop-Folk,Eurodance,Dream,Southern Rock,Comedy,Cult,Gangsta,Top 40,Christian Rap,Pop/Funk,Jungle,Native American,\
        Cabaret,New Wave,Psychedelic,Rave,Showtunes,Trailer,Lo-Fi,Tribal,Acid Punk,Acid Jazz,Polka,Retro,Musical,Rock & Roll,Hard Rock,Folk,Folk-Rock,\
        National Folk,Swing
        """.split(separator: ",").map(String.init)

    /// The numbers of Apple's store, in Apple Music downloads.
    static func apple(_ number: Int) -> String? { store[number] }

    private static let store: [Int: String] = [
        2: "Blues", 3: "Comedy", 4: "Children's Music", 5: "Classical", 6: "Country", 7: "Electronic", 8: "Holiday", 9: "Opera",
        10: "Singer/Songwriter", 11: "Jazz", 12: "Latin", 13: "New Age", 14: "Pop", 15: "R&B/Soul", 16: "Soundtrack", 17: "Dance",
        18: "Hip-Hop/Rap", 19: "Worldwide", 20: "Alternative", 21: "Rock", 22: "Christian", 23: "Vocal", 24: "Reggae",
        25: "Easy Listening", 27: "J-Pop", 50: "Fitness & Workout", 51: "K-Pop", 53: "Instrumental",
    ]
}
