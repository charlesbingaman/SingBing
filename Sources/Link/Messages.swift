// The Mac shares its library with the phones it knows, on the home network. Both ends and their rules are here.
import CryptoKit
import Foundation
import Shared

/// A song as the phone hears of it. No path and nothing else about the Mac's folders is in it.
public struct LinkSong: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        /// The Mac sends the file.
        case file
        /// An Apple Music song: a name only. The phone streams it from Apple itself.
        case apple
    }
    public var id: TrackID
    public var kind: Kind
    public var title, artist, albumArtist, album, genre, composer: String
    public var year, number, disc: Int?
    public var isCompilation: Bool
    public var seconds: Double
    public var size: Int64
    public var added: Date
    public var tempo, gain: Double?
    public var cover: CoverID?
    /// Such as "m4a". Letters and digits only.
    public var type: String

    /// Nil for what must not be told at all.
    public init?(_ track: Track, includingApple: Bool) {
        if LinkRules.mayServe(track) { kind = .file } else if track.access == .protected || track.isStream {
            guard includingApple else { return nil }
            kind = .apple
        } else { return nil }
        id = track.id
        (title, artist, albumArtist, album, genre, composer) = (track.title, track.artist, track.albumArtist, track.album, track.genre, track.composer)
        (year, number, disc, isCompilation, seconds) = (track.year, track.number, track.disc, track.isCompilation, track.seconds)
        (tempo, gain, cover, added) = (track.taggedTempo, track.gain, track.cover, track.added)
        size = kind == .file ? track.size : 0
        type = kind == .file ? LinkRules.type(of: track.path) : ""
    }

    /// For the phone's library. Its path only says that it is the Mac's.
    public var track: Track {
        var track = Track(id: id, path: Self.prefix + id.description + (type.isEmpty ? "" : "." + LinkRules.clean(type)), size: size, added: added, access: kind == .file ? .open : .protected, title: title)
        (track.artist, track.albumArtist, track.album, track.genre, track.composer) = (artist, albumArtist, album, genre, composer)
        (track.year, track.number, track.disc, track.isCompilation) = (year, number, disc, isCompilation)
        track.seconds = seconds.isFinite ? max(0, seconds) : 0
        (track.taggedTempo, track.gain, track.cover) = (tempo, gain, cover.flatMap { LinkRules.isCover($0.value) ? $0 : nil })
        return track
    }
    public static let prefix = "mac:"
}

public struct LinkPlaylist: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var songs: [TrackID]
    /// It came from Apple Music, and is only shown.
    public var isReadOnly: Bool
    public init(id: UUID, name: String, songs: [TrackID], isReadOnly: Bool) { (self.id, self.name, self.songs, self.isReadOnly) = (id, name, songs, isReadOnly) }
}

public struct LinkLibrary: Codable, Sendable, Equatable {
    public var songs: [LinkSong]
    public var playlists: [LinkPlaylist]
    public init(songs: [LinkSong], playlists: [LinkPlaylist]) { (self.songs, self.playlists) = (songs, playlists) }
}

/// The only things a phone can change, and only in SingBing's own playlists.
public enum LinkEdit: Codable, Sendable, Equatable {
    case create(id: UUID, name: String, songs: [TrackID])
    case rename(id: UUID, name: String)
    case setSongs(id: UUID, songs: [TrackID])
    case delete(id: UUID)
    public var id: UUID { switch self { case .create(let id, _, _), .rename(let id, _), .setSongs(let id, _), .delete(let id): id } }
}

public enum LinkRules {
    public static let service = "_singbing._tcp", version = 1

    /// The one place that decides whether a song's file may leave the Mac. Apple Music downloads never do, whatever asks for them.
    public static func mayServe(_ track: Track) -> Bool {
        guard track.access == .open, !track.isStream, !track.path.isEmpty else { return false }
        return !isProtected(track.path)
    }
    private static let protected = [".m4p", ".movpkg"]
    /// By name. A package's own pieces carry harmless names, so every part of the path counts.
    static func isProtected(_ path: String) -> Bool {
        path.lowercased().split(separator: "/").contains { part in protected.contains { part.hasSuffix($0) } }
    }
    static func type(of path: String) -> String { clean((path as NSString).pathExtension) }
    static func clean(_ type: String) -> String { String(type.lowercased().unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }.prefix(5)) }
    /// A cover's name is used in a file name on both sides.
    public static func isCover(_ name: String) -> Bool { (8...64).contains(name.utf8.count) && name.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) } }
}

enum Secret {
    static func random(_ count: Int = 32) -> Data { SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) } }
    static func hash(_ parts: Data...) -> Data {
        var hash = SHA256()
        // With their lengths, so that two different sets of parts can't look the same.
        for part in parts { withUnsafeBytes(of: UInt64(part.count).bigEndian) { hash.update(bufferPointer: $0) }; hash.update(data: part) }
        return Data(hash.finalize())
    }
    /// Takes as long for a near miss as for a wild guess.
    static func equal(_ a: Data, _ b: Data) -> Bool { a.count == b.count && zip(a, b).reduce(0 as UInt8) { $0 | ($1.0 ^ $1.1) } == 0 }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    init?(hex: String) {
        let digits = Array(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let high = Character(UnicodeScalar(digits[i])).hexDigitValue, let low = Character(UnicodeScalar(digits[i + 1])).hexDigitValue else { return nil }
            bytes.append(UInt8(high * 16 + low))
        }
        self.init(bytes)
    }
}
