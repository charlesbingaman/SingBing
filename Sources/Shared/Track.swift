import Foundation

/// A song's own name, given once when it is first found. Never its file path: a file can move, and a
/// phone or a home server would see another path.
public struct TrackID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let value: UUID
    public init(_ value: UUID = UUID()) { self.value = value }
    public init(from decoder: Decoder) throws { value = try decoder.singleValueContainer().decode(UUID.self) }
    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(value)
    }
    public var description: String { value.uuidString }
}

/// Artist and album together, folded, so that "Hōkūleʻa" and "Hokule'a" are one album.
public struct AlbumID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let value: String
    public init(artist: String, album: String) { value = artist.folded + "\u{1F}" + album.folded }
    public var description: String { value.replacingOccurrences(of: "\u{1F}", with: " / ") }
}

/// A stored picture, named by its content: the same cover in ten songs is kept once.
public struct CoverID: Hashable, Codable, Sendable {
    public let value: String
    public init(_ value: String) { self.value = value }
}

public struct Track: Identifiable, Hashable, Codable, Sendable {
    /// Whether macOS can open the file as ordinary audio.
    public enum Access: String, Codable, Sendable {
        case open
        /// An Apple Music download, a .m4p file or a .movpkg package. It can't be analyzed, and ordinary players can't play it.
        case protected
        /// A format macOS can't decode, such as WMA.
        case unsupported
    }

    public let id: TrackID
    /// Below the music folder, never absolute.
    public var path: String
    public var size: Int64
    public var modified: Date
    public var added: Date
    public var access: Access

    public var title: String
    public var artist = ""
    /// Empty when the file names none. Use `albumID` and `shownAlbumArtist` instead.
    public var albumArtist = ""
    public var album = ""
    public var genre = ""
    public var composer = ""
    public var year: Int?
    public var number: Int?
    public var disc: Int?
    public var isCompilation = false
    public var seconds: Double = 0
    /// Only if the file's tags say so. Measured tempo is in `SongAnalysis`.
    public var taggedTempo: Double?
    /// ReplayGain for the song in decibels, if the tags have it. For evening out the volume.
    public var gain: Double?
    /// Such as "AAC", with bits per second and samples per second.
    public var format = ""
    public var bitRate: Int?
    public var sampleRate: Double?
    public var cover: CoverID?

    public init(id: TrackID = TrackID(), path: String, size: Int64 = 0, modified: Date = .distantPast, added: Date = .distantPast,
                access: Access = .open, title: String) {
        self.id = id
        self.path = path
        self.size = size
        self.modified = modified
        self.added = added
        self.access = access
        self.title = title
    }

    public var shownAlbumArtist: String {
        if !albumArtist.isEmpty { return albumArtist }
        return isCompilation ? "Various Artists" : artist
    }
    public var albumID: AlbumID { AlbumID(artist: shownAlbumArtist, album: album) }

    /// What stands in place of a path for a song that has no file.
    public static let streamPrefix = "apple-music:"
    /// A song of an Apple Music playlist that isn't in the music folder. Apple's own player finds it by its name.
    public var isStream: Bool { path.hasPrefix(Self.streamPrefix) }
}

extension String {
    /// For comparing and searching: small letters, no accents, no kahakō, no ʻokina or apostrophes.
    public var folded: String {
        // Most names are plain, and the general way is much slower.
        if utf8.allSatisfy({ $0 < 0x80 }) {
            return String(unsafeUninitializedCapacity: utf8.count) { out in
                var n = 0
                for c in utf8 where c != 0x27 && c != 0x60 { out[n] = (0x41...0x5A).contains(c) ? c | 0x20 : c; n += 1 }
                return n
            }
        }
        let plain = folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(String.UnicodeScalarView(plain.unicodeScalars.filter { !Self.marks.contains($0) }))
    }
    private static let marks: Set<Unicode.Scalar> = ["'", "`", "\u{2018}", "\u{2019}", "\u{02BB}", "\u{02BC}", "\u{00B4}"]
}
