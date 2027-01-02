import Combine
import Foundation
// Apple's player is made for the main thread but not marked so.
@preconcurrency import MusicKit
import Shared

/// A playlist of the person's Apple Music library.
public struct LibraryList: Sendable {
    public struct Song: Sendable {
        public let title, artist, album: String, seconds: Double, genre: String, year: Int?, isVideo: Bool
    }
    public let id, name: String
    public let songs: [Song]
}

/// Apple's catalog and player, by way of MusicKit. Needs macOS's permission, an Apple Music subscription and an
/// app ID that is registered for MusicKit. Without them every song fails with its reason, and nothing is asked
/// of Apple before the first such song is played.
///
/// It only searches and plays. Nothing is added to the Apple Music library.
@MainActor public final class AppleCatalog: CatalogEngine {
    public var onChange: (@MainActor () -> Void)?
    private let storage: Storage?
    /// Which catalog song belongs to which of ours, so that each is searched for once.
    private var matches: [String: CatalogSong]
    /// Everything that Apple has named so far, also by the search.
    var songs: [String: Song] = [:]
    private var isAllowed = false
    public private(set) var isAsking = false
    public var isReady: Bool { Self.isAllowed }
    private var isLoaded = false
    /// The names of the song that is heard and the one after it. Apple's player gives its entries new names once it has
    /// loaded them, so their places in its queue count, and `place` is where the current one is.
    private var current: String?
    private var next: String?
    private var place = 0
    private var names = 0
    private var watches: [AnyCancellable] = []
    private lazy var player = ApplicationMusicPlayer.shared
    private nonisolated static let file = "playback/catalog"

    /// - Parameter storage: remembers the matches. Nil in tests and demos.
    public init(storage: Storage?) {
        self.storage = storage
        matches = storage?.load([String: CatalogSong].self, Self.file) ?? [:]
    }

    public var heard: String? {
        guard isLoaded, let entry = player.queue.currentEntry,
              let now = player.queue.entries.firstIndex(where: { $0.id == entry.id }) else { return nil }
        return now > place ? next : now == place ? current : "before"
    }
    public var seconds: Double { isLoaded && player.playbackTime.isFinite ? player.playbackTime : 0 }
    public var isPlaying: Bool { isLoaded && player.state.playbackStatus == .playing }

    public func find(_ track: Shared.Track) async throws -> CatalogSong? {
        try await allow()
        return try await match(track)
    }

    /// Where the cover of the song's album is, in Apple's catalog. Never makes macOS ask for permission: nil without
    /// it, as when the album isn't there. A cover of another album that has the song doesn't count. For many albums,
    /// ask for one after the other: Apple stops answering when it is asked too fast.
    /// - Throws: if Apple doesn't answer, which says nothing about the cover.
    public func artwork(for track: Shared.Track, size: Int) async throws -> URL? {
        guard Self.isAllowed, let found = try await match(track),
              CatalogMatch.isSameAlbum(found, track) else { return nil }
        return songs[found.id]?.artwork?.url(width: size, height: size)
    }

    /// The playlists of the person's Apple Music library, with all their songs, as the Music app on this Mac knows them.
    /// Only reads. Asks for macOS's permission if it isn't there yet.
    /// - Parameter progress: how many are read, and how many there are.
    public static func playlists(progress: @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> [LibraryList] {
        guard mayAsk, await MusicAuthorization.request() == .authorized else { throw CatalogFault.notAllowed }
        var all = try await MusicLibraryRequest<Playlist>().response().items
        while all.hasNextBatch, let more = try await all.nextBatch() { all += more }
        var lists: [LibraryList] = []
        for (i, one) in all.enumerated() {
            try Task.checkCancellation()
            progress(i, all.count)
            // The answer above has only the names. The songs have to be asked for, list by list.
            guard var entries = try await one.with([.entries]).entries else { throw CatalogFault.unreadable }
            while entries.hasNextBatch, let more = try await entries.nextBatch() { entries += more }
            lists.append(LibraryList(id: one.id.rawValue, name: one.name, songs: entries.map { entry in
                let isVideo = if case .musicVideo = entry.item { true } else { false }
                return LibraryList.Song(title: entry.title, artist: entry.artistName, album: entry.albumTitle ?? "", seconds: entry.duration ?? 0,
                                        genre: entry.genreNames.first { $0 != "Music" } ?? "", year: entry.releaseDate.map { Calendar(identifier: .gregorian).component(.year, from: $0) }, isVideo: isVideo)
            }))
        }
        return lists
    }

    private func match(_ track: Shared.Track) async throws -> CatalogSong? {
        let key = track.id.description
        // Corrected song info asks again.
        if let known = matches[key], CatalogMatch.score(known, track) != nil {
            if songs[known.id] != nil { return known }
            let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(known.id))
            if let song = try await request.response().items.first {
                songs[known.id] = song
                return known
            }
        }
        var request = MusicCatalogSearchRequest(term: CatalogMatch.term(track), types: [Song.self])
        request.limit = 25
        let answer: MusicCatalogSearchResponse
        do { answer = try await request.response() } catch is DecodingError {
            // Asked too often in a short time, Apple sends an empty answer. That says nothing about the song.
            try await Task.sleep(for: .seconds(1))
            answer = try await request.response()
        }
        let found = answer.songs.filter { $0.playParameters != nil }
        let offers = found.map {
            CatalogSong(id: $0.id.rawValue, title: $0.title, artist: $0.artistName, album: $0.albumTitle ?? "", seconds: $0.duration ?? 0)
        }
        let best = CatalogMatch.best(offers, for: track)
        if let best { songs[best.id] = found.first { $0.id.rawValue == best.id } }
        if matches[key] != best { matches[key] = best; keepMatches() }
        return best
    }

    public func know(_ songs: [TrackID: CatalogSong]) {
        let old = matches
        for (track, song) in songs { matches[track.description] = song }
        if matches != old { keepMatches() }
    }

    public func known(_ track: TrackID) -> CatalogSong? { matches[track.description] }

    private func keepMatches() {
        guard let storage else { return }
        let all = matches
        Task.detached(priority: .utility) { try? storage.save(all, Self.file) }
    }

    /// What stands before the song is the same song once more, and not the one that really came before: that can be a file
    /// of the person's own or not in the catalog. When Apple's player goes there, SingBing stops it and starts the right one.
    public func load(_ song: CatalogSong, at seconds: Double, hasBefore: Bool) async throws -> String {
        guard let item = songs[song.id] else { throw CatalogFault.notFound }
        let entry = MusicPlayer.Queue.Entry(item)
        player.queue = ApplicationMusicPlayer.Queue(hasBefore ? [MusicPlayer.Queue.Entry(item), entry] : [entry], startingAt: entry)
        let name = newName()
        (current, next, place, isLoaded) = (name, nil, hasBefore ? 1 : 0, true)
        player.state.repeatMode = MusicPlayer.RepeatMode.none
        player.state.shuffleMode = .off
        watch()
        try await player.prepareToPlay()
        // It didn't begin where it was told, and the song would play twice.
        if hasBefore, isLoaded, current == name, heard == "before" { return try await load(song, at: seconds, hasBefore: false) }
        // By now it may be another song.
        if seconds > 0, isLoaded, current == name { player.playbackTime = seconds }
        return name
    }

    public func follow(with song: CatalogSong?) async throws -> String? {
        guard isLoaded else { return nil }
        if let next, heard == next { (current, self.next, place) = (next, nil, place + 1) }
        next = nil
        if player.queue.entries.count > place + 1 { player.queue.entries.removeSubrange((place + 1)...) }
        guard let song, let item = songs[song.id] else { return nil }
        try await player.queue.insert(MusicPlayer.Queue.Entry(item), position: .afterCurrentEntry)
        next = newName()
        return next
    }

    private func newName() -> String {
        names += 1
        return String(names)
    }

    public func play() async throws { if isLoaded { try await player.play() } }
    public func pause() { if isLoaded { player.pause() } }
    public func seek(to seconds: Double) { if isLoaded { player.playbackTime = seconds } }
    public func stop() {
        guard isLoaded else { return }
        player.stop()
        (isLoaded, current, next, watches) = (false, nil, nil, [])
    }

    /// Whether macOS's permission is there already. Never asks for it.
    public static var isAllowed: Bool { mayAsk && MusicAuthorization.currentStatus == .authorized }

    /// Without this text macOS would end the app instead of asking.
    static var mayAsk: Bool { Bundle.main.object(forInfoDictionaryKey: "NSAppleMusicUsageDescription") != nil }

    private func allow() async throws {
        guard !isAllowed else { return }
        guard Self.mayAsk else { throw CatalogFault.notAllowed }
        isAsking = true
        let answer = await MusicAuthorization.request()
        isAsking = false
        guard answer == .authorized else { throw CatalogFault.notAllowed }
        guard try await MusicSubscription.current.canPlayCatalogContent else { throw CatalogFault.noSubscription }
        isAllowed = true
    }

    /// Both tell just before something changes, so the look at it comes a moment later.
    private func watch() {
        watches = [player.state.objectWillChange, player.queue.objectWillChange].map { changes in
            changes.sink { [weak self] _ in Task { @MainActor in self?.onChange?() } }
        }
    }
}
