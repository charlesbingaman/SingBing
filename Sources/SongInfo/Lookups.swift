import CryptoKit
import Foundation
import Shared

/// Fills in what the files don't say, from the services that are switched on. Every answer is kept, so
/// that each thing is asked once and is there without a network.
///
/// Sent: artist, album and song names, and a song's length for lyrics. Nothing else.
public actor Lookups: SongInfoSource {
    /// A switched-off service is not asked, and its stored answers are not shown.
    public private(set) var services: Set<WebService>

    private struct Kept<Value: Codable>: Codable { var saved: Date; var value: Value? }
    /// Raise it when answers are read differently, so that older ones are asked for again.
    private static let version = "1"
    private static let folder = "song-info"
    private static let day = 86_400.0

    private let web: any WebReading
    private let storage: Storage
    private let now: @Sendable () -> Date
    /// Two questions for the same thing share one request.
    private var running: [String: Task<any Sendable, Never>] = [:]
    /// After a failure a thing is left alone for a while, so that a missing network costs no battery.
    private var quiet: [String: Date] = [:]
    private var quietServices: [WebService: Date] = [:]

    public init(web: any WebReading, storage: Storage, services: Set<WebService> = Set(WebService.allCases), now: @escaping @Sendable () -> Date = { Date() }) {
        self.web = web
        self.storage = storage
        self.services = services
        self.now = now
    }

    public func use(_ services: Set<WebService>) { self.services = services }

    /// For "Clear downloaded info" in the settings.
    public func forgetEverything() throws {
        quiet = [:]
        quietServices = [:]
        try storage.remove(Self.folder)
    }

    /// For when the network is back.
    public func tryAgain() {
        quiet = [:]
        quietServices = [:]
    }

    /// How many seconds until all of these may be asked again, after a failure. Nil if they may be asked now.
    public func rest(of needed: Set<WebService>) -> Double? {
        let until = needed.intersection(services).compactMap { quietServices[$0] }.max()
        return until.map { $0.timeIntervalSince(now()) }.flatMap { $0 > 0 ? $0 : nil }
    }

    // MARK: Questions

    public func lyrics(for track: Track) async -> Lyrics? {
        guard let title = Matching.askable(Matching.plain(track.title)), let artist = askableArtist(track.artist) else { return nil }
        let album = Matching.askable(track.album)
        let search = LyricsSearch(web: web)
        return await answer(["lyrics", title.folded, artist.folded, (album ?? "").folded, String(Int(min(max(track.seconds, 0), 1e6)))], [.lrclib]) {
            try await search.lyrics(title, by: artist, album: album, seconds: track.seconds)
        }
    }

    public func credits(for track: Track) async -> [Credit] {
        guard let album = await found(track) else { return [] }
        return Self.song(track, in: album)?.credits ?? []
    }

    public func album(for track: Track) async -> Article? {
        guard let (title, artist) = askableAlbum(track) else { return nil }
        // Without MusicBrainz the page is still found, by its words.
        let group = await found(track)?.group
        let number = await wikidata("group", group) { try await $0.wikidata(group: $1) }
        let wikipedia = Wikipedia(web: web)
        return await answer(["album", title.folded, artist.folded, number ?? ""], [.wikipedia]) {
            try await wikipedia.article(title, .album(artist: artist), wikidata: number)
        }
    }

    public func artist(named name: String) async -> Article? {
        guard let name = askableArtist(name) else { return nil }
        let number = await wikidata("artist", name) { try await $0.wikidata(artist: $1) }
        let wikipedia = Wikipedia(web: web)
        return await answer(["artist", name.folded, number ?? ""], [.wikipedia]) { try await wikipedia.article(name, .artist, wikidata: number) }
    }

    public func cover(for track: Track) async -> Data? {
        guard let album = await found(track) else { return nil }
        let web = web
        // The library stores the picture. Only "there is none" is kept here.
        return await answer(["cover", album.group], [.coverArtArchive], keepFound: false) {
            let data = try await web.get(.coverArtArchive, path: "/release-group/\(album.group)/front-1200", query: [])
            guard (try? ArtworkCheck.facts(data)) != nil else { throw WebError.failed }
            return data
        }
    }

    /// The cover at an address from Apple's catalog.
    public func cover(at address: URL) async -> Data? {
        let web = web
        return await answer(["apple cover", address.absoluteString], [.appleMusic], keepFound: false) {
            let data = try await web.get(.appleMusic, at: address)
            guard (try? ArtworkCheck.facts(data)) != nil else { throw WebError.failed }
            return data
        }
    }

    /// Only fills in what the file leaves open. It never replaces a tag.
    public func correction(for track: Track) async -> Correction? {
        guard let album = await found(track) else { return nil }
        let song = Self.song(track, in: album)
        var correction = Correction(origin: .service)
        if track.albumArtist.isEmpty, !track.isCompilation { correction.albumArtist = album.artist }
        if track.genre.isEmpty { correction.genre = album.genre }
        if track.year == nil { correction.year = album.year }
        if track.number == nil { correction.number = song?.number }
        if track.disc == nil { correction.disc = song?.disc }
        if track.composer.isEmpty {
            let writers = (song?.credits ?? []).filter { ["Composer", "Writer"].contains($0.role) }.map(\.name)
            if !writers.isEmpty { correction.composer = writers.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }
        }
        return correction == Correction(origin: .service) ? nil : correction
    }

    // MARK: Parts

    private func askableArtist(_ name: String) -> String? {
        Matching.askable(name).flatMap { Matching.same($0, "Various Artists") ? nil : $0 }
    }

    private func askableAlbum(_ track: Track) -> (title: String, artist: String)? {
        guard let title = Matching.askable(Matching.plain(track.album)), let artist = Matching.askable(track.shownAlbumArtist) else { return nil }
        return (title, artist)
    }

    private func found(_ track: Track) async -> MusicBrainz.Album? {
        guard let (title, artist) = askableAlbum(track) else { return nil }
        let brainz = MusicBrainz(web: web)
        // The same key for all songs of an album: they share the answer.
        return await answer(["found", title.folded, artist.folded], [.musicBrainz]) {
            try await brainz.album(title, by: artist, year: track.year, number: track.number)
        }
    }

    private func wikidata(_ kind: String, _ thing: String?, _ ask: @escaping @Sendable (MusicBrainz, String) async throws -> String?) async -> String? {
        guard let thing, services.contains(.wikipedia) else { return nil }
        let brainz = MusicBrainz(web: web)
        return await answer(["wikidata", kind, thing.folded], [.musicBrainz]) { try await ask(brainz, thing) }
    }

    private static func song(_ track: Track, in album: MusicBrainz.Album) -> MusicBrainz.Album.Song? {
        let same = album.songs.filter { Matching.same(Matching.plain($0.title), Matching.plain(track.title)) }
        return same.first { $0.number == track.number && $0.disc == (track.disc ?? 1) } ?? same.first
    }

    // MARK: Keeping answers

    private func answer<Value: Codable & Sendable>(_ parts: [String], _ needed: Set<WebService>, keepFound: Bool = true,
                                                   _ ask: @escaping @Sendable () async throws -> Value?) async -> Value? {
        guard needed.isSubset(of: services) else { return nil }
        let name = Self.name(parts)
        let kept = storage.load(Kept<Value>.self, name)
        if let kept {
            let age = now().timeIntervalSince(kept.saved)
            if age >= 0, age < (kept.value == nil ? 30 : 180) * Self.day { return kept.value }
        }
        let time = now()
        if (quiet[name] ?? .distantPast) > time || needed.contains(where: { (quietServices[$0] ?? .distantPast) > time }) { return kept?.value }
        if let task = running[name] { return await task.value as? Value }

        let task = Task { () -> any Sendable in
            do {
                let value: Value?
                do { value = try await ask() } catch WebError.notFound { value = nil }
                if value == nil || keepFound { try? storage.save(Kept(saved: now(), value: value), name) }
                return value
            } catch {
                switch error {
                case WebError.offline: for service in needed { quietServices[service] = now() + 60 }
                case WebError.busy: for service in needed { quietServices[service] = now() + 120 }
                default: quiet[name] = now() + 3600
                }
                // An old answer is better than none.
                return kept?.value
            }
        }
        running[name] = task
        let value = await task.value
        running[name] = nil
        return value as? Value
    }

    /// Names never become part of a path.
    private static func name(_ parts: [String]) -> String {
        let text = ([version] + parts).joined(separator: "\u{1F}")
        return folder + "/" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
