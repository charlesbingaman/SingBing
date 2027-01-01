import Foundation

public struct Lyrics: Codable, Sendable, Equatable {
    public struct Line: Codable, Sendable, Equatable {
        /// Nil when the words have no times.
        public var start: Double?
        public var text: String
        public init(start: Double?, text: String) { (self.start, self.text) = (start, text) }
    }
    public var lines: [Line]
    public var isSynced: Bool { !lines.isEmpty && lines.allSatisfy { $0.start != nil } }
    /// Where they came from, shown with them: "File" or the service's name.
    public var source: String
    public init(lines: [Line], source: String) { (self.lines, self.source) = (lines, source) }
}

public struct Credit: Codable, Sendable, Equatable {
    public var name: String
    public var role: String
    public init(name: String, role: String) { (self.name, self.role) = (name, role) }
}

/// Text from a service, with what has to be shown beside it.
public struct Article: Codable, Sendable, Equatable {
    public var text: String
    public var source: String
    public var page: URL?
    public init(text: String, source: String, page: URL?) { (self.text, self.source, self.page) = (text, source, page) }
}

/// Better values for a song's tags. Kept in SingBing's own storage; the file is never changed.
public struct Correction: Codable, Sendable, Equatable {
    public enum Origin: String, Codable, Sendable { case person, service }
    public var title, artist, albumArtist, album, genre, composer: String?
    public var year, number, disc: Int?
    public var cover: CoverID?
    /// What a person entered always wins over a service.
    public var origin: Origin
    public init(origin: Origin) { self.origin = origin }
}

/// Every answer may be nil: switched off, offline, or nothing found. The app works fully without any of them.
public protocol SongInfoSource: Sendable {
    func lyrics(for track: Track) async -> Lyrics?
    func credits(for track: Track) async -> [Credit]
    func artist(named name: String) async -> Article?
    func album(for track: Track) async -> Article?
    /// Encoded picture data, for the library to store.
    func cover(for track: Track) async -> Data?
    func correction(for track: Track) async -> Correction?
}
