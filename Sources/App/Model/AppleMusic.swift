import AppKit
import CryptoKit
import MusicLibrary
import Network
import Observation
import Playback
import Shared

/// A place in Apple's catalog. It carries what the row knew, so that the page has its head at once.
enum ApplePlace: Hashable, Codable {
    case results(String), album(CatalogAlbum), artist(CatalogArtist), list(CatalogList)
    var name: String {
        switch self { case .results(let words): "“\(words)”"; case .album(let one): one.title; case .artist(let one): one.name; case .list(let one): one.name }
    }
}

/// Searching, opening and playing what is in Apple's catalog and not in the library. Nothing is added to Apple Music.
@MainActor @Observable final class AppleMusic {
    /// How the search for the words in the panel is going.
    enum State: Equatable {
        /// Nothing to ask for, or this build can't ask.
        case idle
        case asking, slow, ready, offline, notAsked, refused
        /// It didn't answer. It is asked again by itself, unless that was the last time.
        case failed(isLast: Bool)
    }
    enum Page: Equatable { case album(CatalogAlbumPage), artist(CatalogArtistPage), list(CatalogListPage) }

    private(set) var state = State.idle
    private(set) var finds = CatalogFinds()
    /// The words that `finds` belongs to. While somebody types, they are the words before.
    private(set) var findsFor = ""
    /// Counts up when it is worth asking again: the internet is back, macOS's permission came, or somebody wants to.
    private(set) var attempt = 0
    /// Without a subscription the catalog can be read but not played. True until it is known.
    private(set) var hasSubscription = true
    /// The song that was asked for and isn't heard yet.
    private(set) var starting: String?
    /// The track in the library for a song that was played or queued from here.
    private(set) var tracks: [String: TrackID] = [:]
    private(set) var owned = OwnedSongs()
    /// What the results pages had loaded and which part was open, for the way back to them.
    var kept: [String: Results] = [:]
    struct Results {
        /// Nil for a little of everything.
        var kind: CatalogKind?
        var all = CatalogFinds()
        var ended: Set<CatalogKind> = []
    }

    /// Nil in the demo.
    @ObservationIgnored private let catalog: (any CatalogSearching)?
    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private var recent: [(words: String, finds: CatalogFinds)] = []
    @ObservationIgnored private var pages: [(place: ApplePlace, page: Page)] = []
    @ObservationIgnored private var ownedCount = -1
    @ObservationIgnored private var knowsSubscription = false
    @ObservationIgnored private var net: NWPathMonitor?
    @ObservationIgnored private var isOffline = false
    @ObservationIgnored private var playing: Task<Void, Never>?
    /// How long somebody has to stop typing. Shorter in tests.
    @ObservationIgnored var pause = Duration.milliseconds(300)
    @ObservationIgnored var waits: [Duration] = [.seconds(2), .seconds(4), .seconds(8)]

    init(_ app: AppModel, catalog: (any CatalogSearching)?) { (self.app, self.catalog) = (app, catalog) }

    var isHere: Bool { catalog != nil && catalog?.permission != .impossible }

    // MARK: Searching

    /// The words to ask Apple for, or nil if the text isn't meant for it: too short, a command, or a filter of the library.
    static func words(_ text: String) -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count >= 2, !words.hasPrefix(">"), words.range(of: #"\b(artist|album|song|title|genre|composer|year|playlist):"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return words
    }

    /// Looks for the words, once nobody has typed for a moment. Cancel it when the words change.
    /// - Returns: what there is for the words, or nil if it isn't known. Another search may have answered since, so `finds` can belong to that one.
    @discardableResult func look(for text: String) async -> CatalogFinds? {
        await ask(for: text)
        return Self.words(text).flatMap { words in recent.first { $0.words == words }?.finds }
    }
    private func ask(for text: String) async {
        guard isHere, let catalog, let words = Self.words(text) else { return settle(.idle, CatalogFinds(), "") }
        if findsFor == words, state == .ready { return }
        if let known = recent.first(where: { $0.words == words }) { return settle(.ready, known.finds, words) }
        guard mayAsk(catalog) else { return }
        // The old rows stay until there are new ones. Only the first search has nothing to show.
        state = .asking
        do { try await Task.sleep(for: pause) } catch { return }
        let slow = Task { if (try? await Task.sleep(for: .seconds(3))) != nil, state == .asking { state = .slow } }
        defer { slow.cancel() }
        for wait in waits.map(Optional.init) + [nil] {
            do {
                let new = try await catalog.finds(for: words, Set(CatalogKind.allCases), from: 0, limit: 25)
                guard !Task.isCancelled else { return }
                await readOwned()
                guard !Task.isCancelled else { return }
                recent.removeAll { $0.words == words }
                recent = Array(([(words, new)] + recent).prefix(20))
                settle(.ready, new, words)
                return await askForSubscription()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                switch CatalogTrouble(error) {
                // Too slow is not the same as no internet.
                case .offline where net != nil && !isOffline: settle(.failed(isLast: wait == nil), CatalogFinds(), words)
                case .offline: watchNet(); return settle(.offline, CatalogFinds(), words)
                case .notAllowed: return settle(.refused, CatalogFinds(), words)
                case .notFound, .noAnswer: settle(.failed(isLast: wait == nil), CatalogFinds(), words)
                }
                guard let wait, (try? await Task.sleep(for: wait)) != nil else { return }
            }
        }
    }
    private func settle(_ new: State, _ finds: CatalogFinds, _ words: String) {
        if self.finds != finds { self.finds = finds }
        if findsFor != words { findsFor = words }
        if state != new { state = new }
    }
    private func mayAsk(_ catalog: any CatalogSearching) -> Bool {
        switch catalog.permission {
        case .allowed: break
        case .notAsked: settle(.notAsked, CatalogFinds(), ""); return false
        case .refused: settle(.refused, CatalogFinds(), ""); return false
        case .impossible: settle(.idle, CatalogFinds(), ""); return false
        }
        watchNet()
        if isOffline { settle(.offline, CatalogFinds(), "") }
        return !isOffline
    }

    /// What the short list shows for these words, without what the person has already.
    /// - Parameter shown: songs of the library that stand above.
    func brief(besides shown: [Track]) -> [CatalogHit] {
        let above = Set(shown.map { Self.key($0.title, $0.artist, $0.album) })
        return finds.brief { hit in
            switch hit {
            case .song(let one): owned.track(for: one.song) != nil || above.contains(Self.key(one.song.title, one.song.artist, one.song.album))
            case .album(let one): owned.has(one)
            // Apple has more by an artist than the library does.
            case .artist, .list: false
            }
        }
    }
    private static func key(_ parts: String...) -> String { parts.map(\.folded).joined(separator: "\u{1F}") }

    /// More of one kind, for the results page.
    func more(_ kind: CatalogKind, for words: String, from offset: Int) async throws -> CatalogFinds {
        guard let catalog else { throw CatalogTrouble.notAllowed }
        return try await catalog.finds(for: words, [kind], from: offset, limit: 25)
    }

    func allow() async {
        guard let catalog else { return }
        if await catalog.askPermission() == .allowed { tryAgain() } else { state = .refused }
    }
    var wasNeverAsked: Bool { catalog?.permission == .notAsked }
    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Media") { NSWorkspace.shared.open(url) }
    }
    func tryAgain() {
        if state != .ready { state = .idle }
        attempt += 1
    }

    /// From the first search on, so that it is known when the internet comes back.
    private func watchNet() {
        guard net == nil, !app.isDemo else { return }
        let monitor = NWPathMonitor()
        net = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let isOut = path.status == .unsatisfied
            Task { @MainActor in self?.netChanged(isOut: isOut) }
        }
        monitor.start(queue: .global(qos: .utility))
    }
    func netChanged(isOut: Bool) {
        let isBack = isOffline && !isOut
        isOffline = isOut
        // Pages, covers and the search that failed without it.
        if isBack || !isOut && state == .offline { tryAgain(); app.lookForCoversAgain() }
    }

    private func askForSubscription() async {
        guard !knowsSubscription, let catalog, let can = try? await catalog.canPlay() else { return }
        // Without one it is asked again with the next search, because it may have been the sign-in that was late, or somebody subscribes.
        (knowsSubscription, hasSubscription) = (can, can)
    }

    /// Which songs are in the music folder. Read again when the library has grown or shrunk.
    private func readOwned() async {
        let all = app.index.all
        guard all.count != ownedCount else { return }
        owned = await Self.owned(all)
        ownedCount = all.count
    }
    @concurrent nonisolated private static func owned(_ all: [TrackID: Track]) async -> OwnedSongs { OwnedSongs(all.values) }

    // MARK: Pages

    /// The page of the album or the artist of a song that streams, by way of the song itself.
    func openAlbum(of track: Track) { open(track) { .album(CatalogAlbum(of: $0)) } }
    func openArtist(of track: Track) { open(track) { .artist(CatalogArtist(of: $0)) } }
    private func open(_ track: Track, _ place: @escaping (CatalogTrack) -> ApplePlace) {
        Task {
            var song = catalog?.known(track.id)
            // In the queue since an earlier day, and not played yet.
            if song == nil, let finds = try? await catalog?.finds(for: track.title + " " + track.artist, [.songs], from: 0, limit: 25) {
                song = CatalogMatch.best(finds.songs.map(\.song), for: track)
            }
            guard let song else { return app.say(catalog?.permission == .allowed && !isOffline ? "Apple Music doesn't have “\(track.title)” any more." : "This page comes from Apple Music and needs the internet.", isProblem: true) }
            var shown = CatalogTrack(song)
            (shown.albumArtist, shown.year) = (track.albumArtist, track.year)
            app.open(.apple(place(shown)))
        }
    }

    /// At once, if it was open before.
    func ready(_ place: ApplePlace) -> Page? { pages.first { $0.place == place }?.page }

    func page(_ place: ApplePlace) async throws -> Page {
        watchNet()
        await readOwned()
        if let known = ready(place) { return known }
        guard let catalog else { throw CatalogTrouble.notAllowed }
        let page: Page = switch place {
        case .album(let one): .album(try await catalog.page(of: one))
        case .artist(let one): .artist(try await catalog.page(of: one, whole: false))
        case .list(let one): .list(try await catalog.page(of: one))
        case .results: throw CatalogTrouble.notFound
        }
        keep(page, for: place)
        await askForSubscription()
        return page
    }
    /// The artist's other albums and singles, if the page began without them.
    func rest(of page: Page, at place: ApplePlace) async -> Page? {
        guard case .artist(let one) = page, one.hasMore, let catalog, let all = try? await catalog.page(of: one.artist, whole: true) else { return nil }
        keep(.artist(all), for: place)
        return .artist(all)
    }
    private func keep(_ page: Page, for place: ApplePlace) { pages = Array(([(place, page)] + pages.filter { $0.place != place }).prefix(30)) }

    // MARK: Playing

    /// The songs as the library and the queue know them: the person's own file where there is one.
    func takeIn(_ songs: [CatalogTrack]) async -> [Track] {
        await readOwned()
        let new = songs.filter { $0.canPlay && owned.track(for: $0.song) == nil }
        var known: [String: Track] = [:]
        if !new.isEmpty {
            let wanted = new.map { one in
                PlaylistFile.Song.catalog(title: one.song.title, artist: one.song.artist, album: one.song.album, albumArtist: one.albumArtist, seconds: one.song.seconds,
                                          genre: one.genre, composer: one.composer, year: one.year, number: one.number, disc: one.disc)
            }
            guard let made = try? await app.library.takeIn(wanted), made.count == new.count else { return [] }
            for (song, track) in zip(new, made) { (known[song.id], tracks[song.id]) = (track, track.id) }
            catalog?.know(Dictionary(zip(made, new).map { ($0.id, $1.song) }) { first, _ in first })
            // The cover was asked for with the first song of an album, and isn't asked for again.
            if made.contains(where: { $0.cover == nil }) {
                let covers = Dictionary(((try? await app.library.streams()) ?? []).compactMap { one in one.cover.map { (one.albumID, $0) } }) { first, _ in first }
                let missing = made.filter { $0.cover == nil }.compactMap { one in covers[one.albumID].map { (one.id, $0) } }
                if !missing.isEmpty { try? await app.library.setCovers(Dictionary(missing) { first, _ in first }) }
            }
            // The player finds songs by their number, so the list in memory has to have them first.
            if made.contains(where: { app.index[$0.id] == nil }) { await app.refresh() }
        }
        return songs.compactMap { one in owned.track(for: one.song) ?? known[one.id] }
    }

    /// Whether this is the song that plays.
    func isNow(_ song: CatalogTrack) -> Bool {
        guard let now = app.player.queue.current?.track else { return false }
        return tracks[song.id] == now || owned.track(for: song.song)?.id == now
    }
    func canPlay(_ song: CatalogTrack) -> Bool { song.canPlay && (hasSubscription || owned.track(for: song.song) != nil) }

    /// One song from the search. It starts at once, and the rest of its album follows as soon as Apple has named it.
    func play(_ song: CatalogTrack) {
        begin(song) { [self] in
            let first = await takeIn([song]).first
            guard !Task.isCancelled else { return }
            guard let first else { return app.say("“\(song.song.title)” couldn't be played.", isProblem: true, action: .init(title: "Try again") { [weak self] in self?.play(song) }) }
            let source = Self.source(of: first)
            app.play([first], from: source)
            guard !song.song.album.isEmpty, case .album(let page)? = try? await page(.album(CatalogAlbum(of: song))) else { return }
            let songs = page.songs.filter(canPlay)
            let all = await takeIn(songs)
            guard !Task.isCancelled, all.count == songs.count, let at = all.firstIndex(where: { $0.id == first.id }) else { return }
            app.player.edit { queue, _ in queue.complete(with: all, at: at) }
        }
    }
    /// A song of a page, and the page's other songs follow.
    func play(_ songs: [CatalogTrack], at place: Int, from source: QueueSource) {
        guard songs.indices.contains(place), canPlay(songs[place]) else { return }
        begin(songs[place]) { [self] in
            let some = songs.enumerated().filter { canPlay($0.element) }, at = some.firstIndex { $0.offset == place } ?? 0
            let all = await takeIn(some.map(\.element))
            guard !Task.isCancelled else { return }
            guard all.count == some.count else { return app.say("“\(songs[place].song.title)” couldn't be played.", isProblem: true, action: .init(title: "Try again") { [weak self] in self?.play(songs, at: place, from: source) }) }
            app.play(all, from: source, at: at)
        }
    }
    func shuffle(_ songs: [CatalogTrack], from source: QueueSource) {
        begin(nil) { [self] in
            let all = await takeIn(songs.filter(canPlay))
            if !Task.isCancelled, !all.isEmpty { app.shuffle(all, from: source) }
        }
    }
    func playNext(_ songs: [CatalogTrack]) { with(songs) { self.app.playNext($0) } }
    func playLast(_ songs: [CatalogTrack]) { with(songs) { self.app.playLast($0) } }

    enum Use { case play, next, last }
    /// A whole album or playlist.
    func use(_ hit: CatalogHit, _ use: Use) {
        switch hit {
        case .song(let one): switch use { case .play: play(one); case .next: playNext([one]); case .last: playLast([one]) }
        case .artist: break
        case .album, .list:
            guard let place = Self.place(hit) else { return }
            let before = app.player.queue.source
            let work: @MainActor @Sendable () async -> Void = { [self] in
                do {
                    guard let (songs, source) = Self.songs(try await page(place)) else { return }
                    // Something else was chosen while Apple looked it up.
                    guard use != .play || !Task.isCancelled && app.player.queue.source == before else { return }
                    guard let first = songs.firstIndex(where: canPlay) else { return app.say(whyNot) }
                    switch use { case .play: play(songs, at: first, from: source); case .next: playNext(songs); case .last: playLast(songs) }
                } catch {
                    guard !Task.isCancelled else { return }
                    let text = switch CatalogTrouble(error) { case .offline: "Apple Music needs the internet."; case .notAllowed: "SingBing may not use Apple Music."; case .notFound: "Apple Music doesn't have this any more."; case .noAnswer: "Apple Music did not answer." }
                    app.say(text, isProblem: true, action: .init(title: "Try again") { self.use(hit, use) })
                }
            }
            if use == .play { begin(nil, work) } else { Task { await work() } }
        }
    }
    /// For a drag: the songs are looked up when they land.
    func songs(of hit: CatalogHit) async -> [Track] {
        if case .song(let one) = hit { return await takeIn([one].filter(canPlay)) }
        guard let place = Self.place(hit), let page = try? await page(place), let (songs, _) = Self.songs(page) else { return [] }
        return await takeIn(songs.filter(canPlay))
    }

    /// Why a song or a whole page can't be played.
    var whyNot: String { hasSubscription ? "Not available to stream" : "Playing these needs an Apple Music subscription." }
    private func with(_ songs: [CatalogTrack], _ use: @escaping ([Track]) -> Void) {
        let some = songs.filter(canPlay)
        guard !some.isEmpty else { return app.say(whyNot) }
        Task {
            let all = await takeIn(some)
            if all.isEmpty { app.say("The songs couldn't be added. Try it once more.", isProblem: true) } else { use(all) }
        }
    }
    /// Only the newest choice counts.
    private func begin(_ song: CatalogTrack?, _ body: @escaping @MainActor () async -> Void) {
        playing?.cancel()
        starting = song?.id
        playing = Task {
            await body()
            guard !Task.isCancelled else { return }
            // Until it is heard, or something else plays. A problem says so itself.
            while let song, isNow(song), app.player.isPlaying, app.player.isWaiting { if (try? await Task.sleep(for: .milliseconds(100))) == nil { return } }
            starting = nil
        }
    }

    // MARK: Names

    static func place(_ hit: CatalogHit) -> ApplePlace? {
        switch hit { case .song(let one): one.song.album.isEmpty ? nil : .album(CatalogAlbum(of: one)); case .album(let one): .album(one); case .artist(let one): .artist(one); case .list(let one): .list(one) }
    }
    static func songs(_ page: Page) -> ([CatalogTrack], QueueSource)? {
        switch page {
        case .album(let page): (page.songs, source(page.album))
        case .list(let page): (page.songs, source(page.list))
        case .artist(let page): (page.top, source(page.artist))
        }
    }
    static func source(_ album: CatalogAlbum) -> QueueSource { QueueSource(kind: .album, name: album.title, key: AlbumID(artist: album.artist, album: album.title).value) }
    static func source(_ list: CatalogList) -> QueueSource { QueueSource(kind: .playlist, name: list.name, key: "apple " + list.id) }
    static func source(_ artist: CatalogArtist) -> QueueSource { QueueSource(kind: .artist, name: artist.name, key: "apple " + artist.id) }
    /// Where "Playing from" leads for something that was played from a page of Apple Music.
    static func place(_ source: QueueSource) -> ApplePlace? {
        guard source.key.hasPrefix("apple ") else { return nil }
        let id = String(source.key.dropFirst(6))
        return source.kind == .artist ? .artist(CatalogArtist(id: id, name: source.name)) : source.kind == .playlist ? .list(CatalogList(id: id, name: source.name)) : nil
    }
    private static func source(of track: Track) -> QueueSource {
        track.album.isEmpty ? QueueSource(kind: .search, name: track.title) : QueueSource(kind: .album, name: track.album, key: track.albumID.value)
    }
}

extension CatalogTrack {
    /// What a list on the screen selects and the arrow keys go through. It always has the same number, and isn't in the library.
    /// - Parameter before: how often the song stands above it in the same list, so that the arrow keys can tell them apart.
    func shown(_ before: Int = 0) -> Track {
        let n = Array(SHA256.hash(data: Data(("apple music song " + id + (before > 0 ? " again \(before)" : "")).utf8)))
        let number = UUID(uuid: (n[0], n[1], n[2], n[3], n[4], n[5], n[6], n[7], n[8], n[9], n[10], n[11], n[12], n[13], n[14], n[15]))
        var track = Track(id: TrackID(number), path: Track.streamPrefix + id, access: canPlay ? .protected : .unsupported, title: song.title)
        (track.artist, track.album, track.seconds) = (song.artist, song.album, song.seconds)
        return track
    }
}
