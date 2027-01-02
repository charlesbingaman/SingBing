import Analysis
import AppKit
import AppSecurity
import Commands
import LivingColor
import MusicLibrary
import Observation
import OSLog
import Playback
import QuartzCore
import Shared
import SongInfo
import SwiftUI
import UniformTypeIdentifiers

/// Joins the modules and holds what the windows share.
@MainActor @Observable final class AppModel {
    enum Panel: Equatable { case search, appearance, shortcuts, addToPlaylist([TrackID]), newPlaylist([TrackID]), rename(Playlist), importPlaylists }
    enum Undoable { case queue, playlist(PlaylistSnapshot), look(Choices) }

    let isDemo: Bool
    let storage: Storage
    let settings: Settings
    let folder: MusicFolder
    let library: Library
    let index = TrackIndex()
    let covers: Covers
    let player: Player
    let devices: OutputDevices
    let analyzer: SongAnalyzer
    let lookups: Lookups
    let browser: Browser
    let levels: Levels
    let picks = Picks()
    private(set) var now: NowModel!
    @ObservationIgnored private let filler: InfoFiller
    private let streamCovers: StreamCovers
    @ObservationIgnored private var system: SystemControls?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    // What the window shows
    var page = Page.library
    var panel: Panel?
    var isFullScreen = false
    var windowSize = CGSize.zero
    var visualizerIsFull = false
    var isMini = false
    @ObservationIgnored var closeMini: (() -> Void)?
    /// Nothing is drawn for a window that can't be seen.
    var isVisible = true
    private(set) var folderStatus: MusicFolder.Status
    private(set) var reading: (done: Int, total: Int)?
    /// A short line at the top that leaves by itself.
    private(set) var notice: String?
    /// Set by the main window, because only a view can open the others.
    @ObservationIgnored var openWindow: ((Windows) -> Void)?
    private var undos: [Undoable] = []
    private var redos: [Undoable] = []
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    static let log = Logger(subsystem: "SingBing", category: "app")

    /// The Mac's volume, which the roller turns while an Apple Music song plays. Nil in demos and tests.
    private let macVolume: MacVolume?

    init(storage: Storage, folder: MusicFolder, isDemo: Bool, measurer: SongMeasuring? = nil) throws {
        macVolume = isDemo ? nil : MacVolume()
        (self.storage, self.folder, self.isDemo) = (storage, folder, isDemo)
        settings = Settings(storage: storage)
        library = try Library(storage: storage)
        covers = Covers(library.covers)
        let index = index
        let catalog = isDemo ? nil : AppleCatalog(storage: storage)
        player = Player(source: folder, storage: storage, protected: catalog.map { CatalogPlayer(engine: $0) { $0.track } }, restoresNow: false) { id in MainActor.assumeIsolated { index[id] } }
        devices = OutputDevices()
        analyzer = SongAnalyzer(storage: storage, source: folder, measurer: measurer ?? { [client = MeasurerClient()] in try await client.measure($0) })
        lookups = Lookups(web: NetworkGate(), storage: storage, services: isDemo ? [] : settings.choices.services)
        browser = Browser(library, origin: settings.choices.origin)
        levels = Levels(player)
        filler = InfoFiller(library: library, lookups: lookups, apple: { track in await catalog?.artwork(for: track, size: 1200) })
        streamCovers = StreamCovers(library: library) { [lookups] track in
            guard let catalog, await lookups.services.contains(.appleMusic), let address = await catalog.artwork(for: track, size: 600) else { return nil }
            return await lookups.cover(at: address)
        }
        folderStatus = folder.status
        now = NowModel(self)
        player.isLeveling = settings.choices.isLeveling
        player.onHeard = { [library] heard in
            // Half a song counts, as does four minutes of a long one.
            guard heard.isWhole || heard.seconds > 240 || heard.seconds > (index[heard.track]?.seconds ?? .infinity) / 2 else { return }
            Task { try? await library.recordPlay(heard.track) }
        }
        devices.onRemoval = { [weak player, weak devices] gone in player?.devicesRemoved(gone, standard: devices?.standard) }
        system = SystemControls(player) { [covers] in await covers.artwork($0) }
        start()
    }

    private func start() {
        tasks.append(Task { [weak self, library] in
            for await change in await library.changes() { await self?.take(change) }
        })
        tasks.append(Task { [weak self, analyzer] in
            for await id in await analyzer.finished() where self?.now.track?.id == id { await self?.now.readAnalysis() }
        })
        tasks.append(Task { [weak self, player] in
            for await track in Observations({ player.current }) { self?.songChanged(track) }
        })
        tasks.append(Task { [weak self, settings] in
            for await _ in Self.changes({ [settings.choices.pairing?.rawValue ?? "", settings.choices.albumPairings.description] }) { await self?.now.compose() }
        })
        tasks.append(Task { [weak self, settings] in
            for await services in Self.changes({ settings.choices.services }) where self?.isDemo == false { await self?.lookups.use(services); await self?.filler.start() }
        })
        // macOS asks when the first Apple Music song plays. From then on its catalog has covers, too.
        if !isDemo, !AppleCatalog.isAllowed {
            tasks.append(Task { [player, filler] in
                for await isWithApple in Observations({ player.isWithApple }) where isWithApple && AppleCatalog.isAllowed { return await filler.startOver() }
            })
        }
        tasks.append(Task { [browser, settings] in
            for await origin in Self.changes({ settings.choices.origin }) { browser.origin = origin }
        })
        tasks.append(Task { [player, settings] in
            for await level in Self.changes({ settings.choices.isLeveling }) { player.isLeveling = level }
        })
        tasks.append(Task { [weak self, settings] in
            var isFirst = true
            for await _ in Self.changes({ settings.choices.skippedPaths }) {
                // The first one is only the present value.
                if isFirst { isFirst = false; continue }
                guard let self else { return }
                await library.setRules(rules)
                try? await rescan()
            }
        })
        page = settings.choices.startPage
        Task {
            await refresh()
            player.restore()
            await openFolder()
        }
    }

    /// The value now and whenever it is another one. Every setting lives in one struct, so without the
    /// comparison each of them would answer to all the others.
    private static func changes<T: Equatable & Sendable>(_ value: @escaping @MainActor @Sendable () -> T) -> AsyncStream<T> {
        AsyncStream { continuation in
            let task = Task {
                var last: T?
                for await new in Observations(value) where new != last { last = new; continuation.yield(new) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func take(_ change: LibraryChange) async {
        switch change {
        case .reading(let done, let total): reading = done < total ? (done, total) : nil
        case .updated: await refresh()
        case .folderUnavailable: folderStatus = folder.status; say("The music folder can't be reached. Your library stays as it was.")
        }
    }

    @ObservationIgnored private var nextRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh: Task<Void, Never>?

    func refresh() async {
        // One at a time. Whoever asks while another is still waiting shares it, so many changes in a row are read once or twice.
        if let waiting = nextRefresh { return await waiting.value }
        let task = Task { [before = lastRefresh] in
            await before?.value
            nextRefresh = nil
            guard let files = try? await library.tracks() else { return }
            let tracks = files + ((try? await library.streams()) ?? [])
            if let shown = try? await library.shownForCopies(), shown != index.shownForCopies { index.shownForCopies = shown }
            await index.fill(tracks)
            browser.reload()
        }
        (nextRefresh, lastRefresh) = (task, task)
        await task.value
    }

    private func songChanged(_ track: Track?) {
        now.show(track)
        let next = ([player.queue.current].compactMap { $0 } + player.queue.upNext + player.queue.rest).prefix(5).compactMap { index[$0.track] }
        Task { await analyzer.prefer(Array(next)) }
        for song in next where song.isStream { Task { await lookForCover(of: song) } }
    }

    // MARK: Folder

    func chooseFolder() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (true, false, false)
        panel.message = "Choose your music folder. SingBing only reads it and never changes a file."
        panel.prompt = "Use This Folder"
        panel.directoryURL = URL.homeDirectory.appending(path: "Music")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        use(folder: url)
    }

    func openFolder() async {
        folder.retry()
        folderStatus = folder.status
        guard case .ready(let url) = folderStatus else { return }
        do {
            await library.setRules(rules)
            try await library.use(folder: url)
            try await rescan()
            try await library.startWatching()
        } catch { Self.log.error("Opening the folder: \(error, privacy: .private)"); say("The music folder couldn't be read.") }
    }

    private var rules: ScanRules {
        var rules = ScanRules()
        rules.skippedPaths = settings.choices.skippedPaths
        return rules
    }

    func rescan() async throws {
        let summary = try await library.scan()
        reading = nil
        if summary.added > 0 { say("\(summary.added.formatted()) new songs") }
        // The library tells by itself when the lists changed, and `take` reads them again.
        if let tracks = try? await library.tracks() { await analyzer.fill(tracks) }
        if !isDemo { await filler.start() }
    }

    func say(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            self?.notice = nil
        }
    }

    // MARK: Volume

    private var turnsTheMac: Bool { macVolume != nil && player.current?.access == .protected }
    /// What the roller shows. Apple's player has no volume of its own, so during its songs it is the Mac's.
    var volume: Volume {
        guard turnsTheMac, let macVolume else { return player.volume }
        return Volume(level: macVolume.level ?? 1, isMuted: macVolume.isMuted)
    }
    func turnVolume(_ body: (inout Volume) -> Void) {
        guard turnsTheMac, let macVolume else { return body(&player.volume) }
        let old = volume
        var new = old
        body(&new)
        if new.isMuted != old.isMuted {
            if macVolume.canMute { macVolume.mute(new.isMuted) } else if new.level == old.level { say("These speakers can't be muted from the Mac.") }
        }
        if new.level != old.level {
            if macVolume.level == nil { say("The volume of these speakers can only be changed on the speakers.") } else { macVolume.set(new.level) }
        }
    }

    // MARK: Queue, with one undo for it and the playlists

    func play(_ tracks: [Track], from source: QueueSource, at start: Int? = nil) {
        if let start, tracks.indices.contains(start), !tracks[start].canPlay { return sayWhyNot([tracks[start]]) }
        let some = playable(tracks)
        guard !some.isEmpty else { return }
        note(.queue)
        player.play(some, from: source, startingAt: start.map { tracks.prefix($0).count { $0.canPlay } })
    }
    func shuffle(_ all: [Track], from source: QueueSource) {
        let tracks = playable(all)
        guard !tracks.isEmpty else { return }
        note(.queue)
        player.edit(playing: true) { queue, place in
            _ = queue.play(tracks, from: source, startingAt: Int.random(in: tracks.indices), position: place)
            queue.setShuffle(.songs, position: place)
        }
    }
    func playNext(_ tracks: [Track]) { queue(tracks, "Up Next") { $0.playNext($1, position: $2) } }
    func playLast(_ tracks: [Track]) { queue(tracks, "Queue") { $0.playLast($1, position: $2) } }
    /// - Returns: whether anything was added, for a drop.
    @discardableResult
    func queue(_ tracks: [Track], _ place: String, _ body: (inout PlayQueue, [Track], Double) -> Void) -> Bool {
        let some = playable(tracks), left = tracks.count - some.count
        guard !some.isEmpty else { return false }
        change { body(&$0, some, $1) }
        say((some.count == 1 ? "Added to \(place): \(some[0].title)" : "Added \(some.count) songs to \(place)") + (left == 0 ? "" : ". \(left) can't be played on a Mac"))
        return true
    }
    /// The songs that can be played. Says why if there are none.
    private func playable(_ tracks: [Track]) -> [Track] {
        let some = tracks.filter(\.canPlay)
        if some.isEmpty, !tracks.isEmpty { sayWhyNot(tracks) }
        return some
    }
    private func sayWhyNot(_ tracks: [Track]) {
        say(tracks.count == 1 ? "The Mac can't play this kind of file: \(tracks[0].title)" : "The Mac can't play these kinds of files.")
    }
    func change(playing: Bool = false, _ body: (inout PlayQueue, Double) -> Void) { note(.queue); player.edit(playing: playing, body) }

    private func note(_ step: Undoable) { undos.append(step); redos = []; if undos.count > 100 { undos.removeFirst() } }

    var canUndo: Bool { !undos.isEmpty && (!isQueue(undos.last) || player.queue.undoable != nil) }
    var canRedo: Bool { !redos.isEmpty && (!isQueue(redos.last) || player.queue.redoable != nil) }
    private func isQueue(_ step: Undoable?) -> Bool { if case .queue = step { true } else { false } }

    /// What the last change to the queue was, if undo would take back that one.
    var lastQueueChange: PlayQueue.Change? { isQueue(undos.last) ? player.queue.undoable : nil }

    func undo() {
        guard let step = undos.popLast() else { return }
        switch step {
        case .queue: player.undo(); redos.append(.queue)
        case .look(let old): redos.append(.look(settings.choices)); withAnimation(DS.Motion.move) { settings.choices.takeLook(of: old) }
        case .playlist(let old): restore(old) { self.redos.append($0) }
        }
    }
    func redo() {
        guard let step = redos.popLast() else { return }
        switch step {
        case .queue: player.redo(); undos.append(.queue)
        case .look(let old): undos.append(.look(settings.choices)); withAnimation(DS.Motion.move) { settings.choices.takeLook(of: old) }
        case .playlist(let old): restore(old) { self.undos.append($0) }
        }
    }
    private func restore(_ old: PlaylistSnapshot, then keep: @escaping (Undoable) -> Void) {
        Task {
            guard let present = try? await library.restore(old) else { return say("The playlist couldn't be brought back.") }
            keep(.playlist(present))
        }
    }

    func resetLook() {
        note(.look(settings.choices))
        withAnimation(DS.Motion.move) { settings.choices.takeLook(of: Choices()) }
    }
    /// Whether undo would take back a reset of the look.
    var canUndoLook: Bool { if case .look = undos.last { true } else { false } }

    /// Returns once the album's cover was looked for. It goes before all others.
    func lookForCover(of album: AlbumID) async { if !isDemo { await filler.look(for: album) } }

    /// The same for an Apple Music song without a file, which is in no album of the library.
    func lookForCover(of song: Track) async {
        guard song.isStream, song.cover == nil, AppleCatalog.isAllowed else { return }
        await streamCovers.look(for: song)
    }

    // MARK: Playlists

    func changePlaylist(_ body: @escaping @Sendable (Library) async throws -> PlaylistSnapshot) {
        Task {
            do { note(.playlist(try await body(library))) } catch { say("The playlist couldn't be changed.") }
        }
    }
    /// The person's own files among these, for a playlist. Says so if there are none.
    private func own(_ songs: [TrackID]) -> [TrackID]? {
        let some = songs.filter { index[$0]?.access != .protected }
        if some.isEmpty, !songs.isEmpty { say("Your playlists are for songs you own. \(songs.count == 1 ? "This is an Apple Music download" : "These are Apple Music downloads"), so add \(songs.count == 1 ? "it" : "them") to the queue instead.") }
        return some.isEmpty ? nil : some
    }
    private func without(_ left: Int) -> String { left == 0 ? "" : left == 1 ? ". 1 Apple Music download was left out" : ". \(left) Apple Music downloads were left out" }

    /// - Returns: whether anything was added, for a drop.
    @discardableResult
    func add(_ songs: [TrackID], to list: Playlist, before next: PlaylistEntry.ID? = nil) -> Bool {
        if songs.isEmpty { return false }
        if list.isAppleMusic { say("\(list.name) comes from Apple Music and can't be changed here."); return false }
        guard let some = own(songs) else { return false }
        changePlaylist { try await $0.add(some, to: list.id, before: next) }
        say((some.count == 1 ? "Added to \(list.name)" : "Added \(some.count) songs to \(list.name)") + without(songs.count - some.count))
        return true
    }
    func pickPlaylist(for songs: [TrackID]) { if own(songs) != nil { panel = .addToPlaylist(songs) } }
    /// Asks for the name of a new playlist that begins with these songs.
    @discardableResult
    func startPlaylist(with songs: [TrackID]) -> Bool {
        guard let some = own(songs) else { return false }
        panel = .newPlaylist(some)
        return true
    }
    func createPlaylist(named name: String, with songs: [TrackID]) {
        let some = songs.isEmpty ? [] : own(songs)
        guard let some else { return }
        Task {
            guard let list = try? await library.createPlaylist(named: name, with: some) else { return say("The playlist couldn't be made.") }
            page = .playlists
            browser.open(.playlist(list.id))
            say("Made \(list.name)" + without(songs.count - some.count))
        }
    }
    func sort(_ list: Playlist, by sort: PlaylistSort, descending: Bool) {
        Task { do { try await library.sort(list.id, by: sort, descending: descending) } catch { say("The playlist couldn't be sorted.") } }
    }

    /// Nil when nobody picked a file.
    func choosePlaylistFile() -> URL? {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (false, true, false)
        panel.allowedContentTypes = [.xml, .propertyList, .m3uPlaylist, UTType(filenameExtension: "m3u8")].compactMap { $0 }
        panel.message = "Choose the file that the Music app or another player saved. SingBing only reads it."
        panel.prompt = "Read Playlists"
        return panel.runModal() == .OK ? panel.url : nil
    }
    func readPlaylists(_ url: URL) async throws -> [PlaylistMatch] {
        try await library.match(try await Self.read(url).lists)
    }
    /// The same playlists without a file, from Apple Music on this Mac. Nothing is changed there.
    func readAppleMusic(progress: @escaping @MainActor (Int, Int) -> Void) async throws -> [PlaylistMatch] {
        let all = try await AppleCatalog.playlists(progress: progress), known = browser.playlists
        let names = Dictionary(all.map { ($0.name, 1) }, uniquingKeysWith: +)
        return try await library.match(all.filter { !$0.songs.isEmpty }.map { one in
            PlaylistFile.List(id: one.id, name: one.name, songs: one.songs.map {
                .streamed(title: $0.title, artist: $0.artist, album: $0.album, seconds: $0.seconds, genre: $0.genre, year: $0.year, isVideo: $0.isVideo)
            }, isOnlyOfItsName: names[one.name] == 1, known: known)
        })
    }
    /// A large library takes a moment to read, so this stays off the main thread.
    @concurrent nonisolated private static func read(_ url: URL) async throws -> PlaylistFile { try PlaylistFile(url) }

    /// Lists of the Music app stay as they are there, and are updated if they were here before. Those of other players
    /// become the person's own. Gives back the first.
    func importPlaylists(_ lists: [PlaylistMatch]) async -> PlaylistID? {
        var first: PlaylistID?
        for one in lists where !one.items.isEmpty {
            let made = if let key = one.list.key { try? await library.takeIn(one.list.name, key: key, items: one.items) }
                else { try? await library.createPlaylist(named: one.list.name, with: one.found) }
            guard let made else { say("“\(one.list.name)” couldn't be made."); return first }
            if first == nil { first = made.id }
        }
        return first
    }

    // MARK: Going somewhere

    func open(_ place: Place) {
        page = if case .playlist = place { .playlists } else { .library }
        browser.open(place)
        visualizerIsFull = false
    }

    // MARK: The moving color

    func living(reduceMotion: Bool) -> LivingInput {
        let choices = settings.choices
        var input = LivingInput(scheme: now.scheme)
        let clock = player.clock
        input.isPlaying = player.isPlaying && isVisible
        input.position = { clock.seconds(at: $0) }
        input.analysis = now.analysis
        input.genre = now.track?.genre ?? ""
        input.taggedTempo = now.track?.taggedTempo
        input.strength = choices.strength
        input.speed = reduceMotion ? 0 : choices.speed
        input.drivers = reduceMotion ? [] : choices.drivers
        input.hdr = choices.highlights
        input.blackGround = !choices.tintedGround
        return input
    }

    var edge: Edge { isFullScreen ? settings.choices.fullScreenEdge : settings.choices.edge }
    var gap: GapStyle { isFullScreen ? settings.choices.fullScreenGap : settings.choices.windowGap }
    var queueIsShown: Bool { settings.choices.queueShown[page] ?? true }

    func quit() {
        player.saveNow()
        settings.saveNow()
    }
}
