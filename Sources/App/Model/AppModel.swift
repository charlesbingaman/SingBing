import Analysis
import AppKit
import AppSecurity
import Commands
import Link
import LivingColor
import MusicLibrary
import Observation
import OSLog
import Playback
import QuartzCore
import Shared
import SongInfo
import SongParts
import SwiftUI
import UniformTypeIdentifiers

/// Joins the modules and holds what the windows share.
@MainActor @Observable final class AppModel {
    enum Panel: Equatable { case search, appearance, shortcuts, addToPlaylist([TrackID]), newPlaylist([TrackID]), rename(Playlist), importPlaylists, useFolder(URL) }

    let isDemo: Bool
    let storage: Storage
    let settings: Settings
    let folder: MusicFolder
    let library: Library
    let index = TrackIndex()
    let covers: Covers
    let player: Player
    let equalizer: EqualizerDesk
    let devices: OutputDevices
    let analyzer: SongAnalyzer
    /// Sharing with the iPhone.
    let phones: PhoneDesk
    let lookups: Lookups
    let browser: Browser
    let levels: Levels
    let picks = Picks()
    let tiles = Tiles()
    private(set) var now: NowModel!
    private(set) var apple: AppleMusic!
    /// The editor for the cards of Now Playing.
    private(set) var cards: CardDesk!
    /// The name of the change to them that is being made, for undo.
    @ObservationIgnored var cardChange: String?
    @ObservationIgnored let pictures: CatalogPictures
    @ObservationIgnored private let filler: InfoFiller
    private let streamCovers: StreamCovers
    private let coverBook: CoverBook
    @ObservationIgnored private var system: SystemControls?
    /// Whether the Mac's play, next and previous keys may come here.
    var takesMediaKeys: Bool { system != nil }
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    // What the window shows
    /// Going anywhere leaves a song view, also to the page that is under it.
    var page: Page {
        get { browser.page }
        set { browser.page = newValue; if songView != nil { songView = nil }; if newValue != .nowPlaying { cards.end() } }
    }
    /// What stands in place of the page. The strip stays.
    var songView: SongView? { didSet { if songView != oldValue { stage.show(songView); lookAround(); if songView != nil { cards.end() } } } }
    /// Karaoke and Inside the Song.
    let stage: SongStage
    let sung: SungText
    /// How many views show the words of the song now. Only for them is the singer listened to.
    var wordViews = 0
    /// Says whether the Mac has power to spare for that.
    @ObservationIgnored var power: any PowerSensing = MacPower()
    /// A longer song takes too much memory for something that nobody asked for.
    private static let longestForWords = 600.0
    let stillness = Stillness()
    /// The edge that the strip would go to if it were let go now, while it is dragged.
    var stripGoal: Edge?
    /// How often it was put at another edge, which lights it up there.
    var stripDocks = 0
    var panel: Panel?
    /// The open tab beside the cover in Now Playing, for the next start. Nil lets the song decide.
    var wordsTab: String?
    var isFullScreen = false
    /// The Mac leaves the screen black beside its camera, and a full screen begins under that.
    var hasBlackAbove = false
    /// The black frame of a full screen. At the top the Mac's own black is frame enough.
    var frame: EdgeInsets {
        let gap = isFullScreen ? settings.choices.gapWidth : 0
        return EdgeInsets(top: hasBlackAbove ? 0 : gap, leading: gap, bottom: gap, trailing: gap)
    }
    var windowSize = CGSize.zero
    var visualizerIsFull = false { didSet { if visualizerIsFull { cards.end() } } }
    var isMini = false
    @ObservationIgnored var closeMini: (() -> Void)?
    /// Nothing is drawn for a window that can't be seen.
    var isVisible = true
    private(set) var folderStatus: MusicFolder.Status
    private(set) var reading: (done: Int, total: Int)?
    /// Somebody asked to look for new music, and it isn't done.
    private(set) var isLookingForMusic = false
    /// What just happened, or else what is still wrong.
    var notice: Notice? { passing ?? standing }
    /// It leaves by itself.
    private var passing: Notice?
    /// It stays for as long as the folder is away. Without a library, the page itself says so.
    private var standing: Notice? {
        guard case .away = folderStatus, !index.all.isEmpty, !hidesStanding else { return nil }
        return Notice(id: 0, text: "Your music folder is away. If it is on a disk, connect it.",
                      action: .init(title: "Try again") { [weak self] in self?.tryFolderAgain() }, isProblem: true)
    }
    private var hidesStanding = false
    @ObservationIgnored private var standingWasRead = false
    @ObservationIgnored private var notices = 0
    /// Remembers the hints that were given. Nil in tests and demos, which give none.
    @ObservationIgnored var hints: UserDefaults?
    /// The number of a notice that waits for something, and of one whose button undoes the last change.
    @ObservationIgnored private var waitingNotice: Int?
    @ObservationIgnored private var undoNotice: Int?
    /// Reads a notice aloud if VoiceOver is on. Tests listen here.
    @ObservationIgnored var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    /// Set by the main window, because only a view can open the others.
    @ObservationIgnored var openWindow: ((Windows) -> Void)?
    private var undos: [UndoStep] = []
    private var redos: [UndoStep] = []
    /// When a slider last moved, so that one drag is one step.
    @ObservationIgnored private var slid: Date?
    /// Undo itself changes the look, and that is no new step.
    @ObservationIgnored private var isTurningBack = false
    /// Minutes of the sleep timer, for the mark in the menu.
    private var sleepChoice: Int?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    static let log = Logger(subsystem: "SingBing", category: "app")

    /// The Mac's volume, which the roller turns while an Apple Music song plays. Nil in demos and tests.
    private let macVolume: MacVolume?
    let errors: ErrorLog

    init(storage: Storage, folder: MusicFolder, isDemo: Bool, measurer: SongMeasuring? = nil, pretend: (any CatalogSearching & CatalogEngine)? = nil, splitting: (@Sendable () throws -> any PartsSplitting)? = nil) throws {
        macVolume = isDemo ? nil : MacVolume()
        (self.storage, self.folder, self.isDemo) = (storage, folder, isDemo)
        settings = Settings(storage: storage)
        library = try Library(storage: storage)
        covers = Covers(library.covers)
        let index = index
        let catalog = isDemo ? nil : AppleCatalog(storage: storage), engine: (any CatalogSearching & CatalogEngine)? = pretend ?? catalog
        let equalizer = EqualizerDesk(storage: storage)
        self.equalizer = equalizer
        let shop = PartsShop { [folder] in try folder.address(of: $0) } make: {
            if let splitting { return try splitting() }
            // The model lies inside the app. A copy that was built without it says so.
            guard let package = Bundle.main.url(forResource: "SongParts", withExtension: "mpsgraphpackage") else { throw PartsTrouble.noModel }
            return try Splitter(package: package)
        }
        stage = SongStage(shop: shop, storage: storage)
        sung = SungText(storage: storage)
        takesApart = !isDemo || splitting != nil
        let errors = ErrorLog(storage)
        self.errors = errors
        let streams = engine.map { CatalogPlayer(engine: $0) { $0.track } }
        streams?.onFailure = { [errors] in errors.add($0) }
        player = Player(source: folder, storage: storage, files: FilePlayer(parts: shop.core, equalizer: equalizer.control.core), protected: streams, restoresNow: false) { id in MainActor.assumeIsolated { index[id] } }
        sung.place = { [player] in player.position }
        devices = OutputDevices()
        analyzer = SongAnalyzer(storage: storage, source: folder, measurer: measurer ?? { [client = MeasurerClient()] in try await client.measure($0) })
        phones = PhoneDesk(storage: storage, sharing: LibrarySharing(library: library, storage: storage) { [folder] track in
            guard case .ready(let root) = folder.status else { throw SourceError.missing(track.title) }
            return (try folder.address(of: track), root)
        } measured: { [analyzer] id in if case .ready(let found) = await analyzer.analysis(of: id) { found } else { nil } }, isDemo: isDemo)
        lookups = Lookups(web: NetworkGate(), storage: storage, services: isDemo ? [] : settings.choices.services)
        pictures = CatalogPictures(lookups)
        let last = storage.load(LastPlace.self, LastPlace.file) ?? LastPlace()
        browser = Browser(library, origin: settings.choices.origin, last: last, start: settings.choices.start)
        levels = Levels(player)
        coverBook = CoverBook(storage)
        filler = InfoFiller(library: library, lookups: lookups, apple: { [coverBook] track in
            if let known = await coverBook.address(of: track.albumID, side: 1200) { return known }
            return try? await catalog?.artwork(for: track, size: 1200)
        })
        streamCovers = StreamCovers(library: library) { [lookups, coverBook] track in
            guard let catalog, await lookups.services.contains(.appleMusic) else { return .none }
            var address = await coverBook.address(of: track.albumID, side: 600)
            if address == nil { do { address = try await catalog.artwork(for: track, size: 600) } catch { return .noAnswer } }
            if let address { return await lookups.cover(at: address).map(StreamCovers.Answer.picture) ?? .noAnswer }
            return await lookups.cover(for: track).map(StreamCovers.Answer.picture) ?? .none
        }
        folderStatus = folder.status
        now = NowModel(self)
        cards = CardDesk(self)
        apple = AppleMusic(self, catalog: engine)
        wordsTab = last.wordsTab
        player.isLeveling = settings.choices.isLeveling
        player.onHeard = { [library] heard in
            // Half a song counts, as does four minutes of a long one.
            guard heard.isWhole || heard.seconds > 240 || heard.seconds > (index[heard.track]?.seconds ?? .infinity) / 2 else { return }
            Task { try? await library.recordPlay(heard.track) }
        }
        player.onEdit = { [weak self] in self.map { $0.note(UndoStep(name: $0.queueChangeName, what: .queue)) } }
        Clicks.shared.isOn = settings.choices.trackpadClicks
        settings.onChange = { [weak self] old, new in
            Clicks.shared.isOn = new.trackpadClicks
            self?.noteLook(old, new)
            if new.layout != .reading { self?.cards.end() }
        }
        equalizer.songPlace = { [weak player] in player?.position ?? 0 }
        stage.clock = { [weak player] in player?.clock ?? SongClock() }
        shop.place = { [weak player] in player?.position ?? 0 }
        stage.open = { [weak self] new in withAnimation(DS.Motion.calm()) { self?.songView = new } }
        devices.onRemoval = { [weak player, weak devices] gone in player?.devicesRemoved(gone, standard: devices?.standard) }
        // Only the app itself. Tests play too, without a sound, and macOS would give them the media keys of the app that is open.
        if Bundle.main.bundleURL.pathExtension == "app" { system = SystemControls(player) { [covers] in await covers.artwork($0) } }
        start()
    }

    /// What Settings says about sharing, now.
    func usePhones() {
        let choices = settings.choices
        var new = LinkChoices()
        (new.tellsAppleNames, new.allowsPlaylistEdits) = (choices.phoneHearsAppleNames, choices.phoneEditsPlaylists)
        phones.use(choices.sharesWithPhone, new)
    }

    private func start() {
        tasks.append(Task { [weak self, settings] in
            for await _ in Self.changes({ [settings.choices.sharesWithPhone, settings.choices.phoneHearsAppleNames, settings.choices.phoneEditsPlaylists] }) { self?.usePhones() }
        })
        tasks.append(Task { [weak self, library] in
            for await change in await library.changes() { await self?.take(change) }
        })
        tasks.append(Task { [weak self, analyzer] in
            for await id in await analyzer.finished() where self?.now.track?.id == id { await self?.now.readAnalysis() }
        })
        tasks.append(Task { [weak self, player] in
            for await track in Observations({ player.current }) { self?.songChanged(track) }
        })
        // A speaker can have a setting of its own.
        tasks.append(Task { [weak self, player, devices] in
            for await output in Self.changes({ player.output ?? devices.standard }) {
                self?.equalizer.control.nowPlaying(album: player.current?.albumID.value, output: output)
                self?.stage.shop.core.headphones = devices.isOnEars(output)
            }
        })
        tasks.append(Task { [weak self] in for await _ in Self.changes({ [weak self] in self?.around }) { self?.lookAround() } })
        tasks.append(Task { [weak self, now, stage] in
            for await scheme in Observations({ now?.scheme ?? .resting }) { stage.colors = PartColors(scheme); _ = self }
        })
        tasks.append(Task { [weak self, settings] in
            for await _ in Self.changes({ [settings.choices.pairing?.rawValue ?? "", settings.choices.albumPairings.description] }) { await self?.now.compose() }
        })
        tasks.append(Task { [weak self, settings] in
            for await services in Self.changes({ settings.choices.services }) where self?.isDemo == false { await self?.lookups.use(services); await self?.filler.start(); self?.readCoverAddresses() }
        })
        // macOS asks when the first Apple Music song plays. From then on its catalog has covers, too.
        if !isDemo, !AppleCatalog.isAllowed {
            tasks.append(Task { [weak self, player, filler] in
                for await isWithApple in Observations({ player.isWithApple }) where isWithApple && AppleCatalog.isAllowed { self?.readCoverAddresses(); return await filler.startOver() }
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
                if let summary = try? await scan(), summary.altered, let words = Self.words(for: summary) { say(words) }
            }
        })
        tasks.append(Task { [weak self, player] in
            for await problem in Observations({ player.problem }) { if let problem { await self?.tell(problem) } }
        })
        tasks.append(Task { [weak self] in
            // Now Playing says it in the middle of the page.
            for await hasEnded in Self.changes({ [weak self] in self?.hasEnded == true }) where hasEnded {
                guard let self, page != .nowPlaying || songView != nil else { continue }
                say("That's everything.", action: .init(title: "Play again") { [weak self] in self?.playAgain() })
            }
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            tasks.append(Task { [weak self] in
                for await _ in NSWorkspace.shared.notificationCenter.notifications(named: name).map({ _ in () }) { await self?.disksChanged() }
            })
        }
        tasks.append(Task { [weak self] in
            for await _ in Self.changes({ [weak self] in self?.lastPlace }) {
                // Somebody who looks around goes through many places.
                do { try await Task.sleep(for: .seconds(2), tolerance: .seconds(2)) } catch { return }
                self?.savePlace()
            }
        })
        savedPlace = lastPlace
        Task {
            await browser.leaveWhatIsGone()
            await refresh()
            player.restore()
            await browser.settled()
            // A page to start with may not fit what was open. Somebody who was faster is left alone.
            if lastPlace.page == savedPlace?.page { enter(page) }
            await openFolder()
        }
    }

    private var lastPlace: LastPlace {
        LastPlace(page: page, path: browser.path, sort: browser.sort, isDescending: browser.isDescending, albumSort: browser.albumSort, listSort: browser.listSort, wordsTab: wordsTab)
    }
    @ObservationIgnored private var savedPlace: LastPlace?
    private func savePlace() {
        let place = lastPlace
        guard place != savedPlace, (try? storage.save(place, LastPlace.file)) != nil else { return }
        savedPlace = place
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
        case .reading(let done, let total):
            reading = done < total ? (done, total) : nil
            // The numbers say more than the words "Looking for new music".
            if reading != nil, passing?.id == waitingNotice { passing = nil }
        case .updated: await refresh()
        case .folderUnavailable:
            reading = nil
            await lookAtFolder()
            if case .ready = folderStatus { say("The music folder can't be reached. Your library stays as it was.", isProblem: true) }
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

    /// What karaoke and Inside the Song have to know about the music.
    private struct Around: Equatable { var now: Track?, next: Track?, view: SongView?, isPlaying: Bool, lyrics: Lyrics?, isReady: Bool, showsWords: Bool, isWaiting: Bool }
    @ObservationIgnored private let takesApart: Bool
    private var around: Around {
        let queue = player.queue
        return Around(now: player.current, next: (queue.upNext + queue.rest).lazy.compactMap { [index] in index[$0.track] }.first, view: songView, isPlaying: player.isPlaying,
                      lyrics: now?.track?.id == player.current?.id ? now?.lyrics : nil, isReady: stage.shop.state == .ready, showsWords: wordViews > 0 && isVisible, isWaiting: sung.isWaiting)
    }
    private func lookAround() {
        let around = around
        stage.isPlaying = around.isPlaying
        sung.show(around.now?.id, around.lyrics, length: around.now?.seconds ?? 0)
        stage.shop.look(around.now, next: around.next, isWanted: stageIsOpen, forWords: needsSinger(around))
        if stage.shop.state == .ready, let song = stage.shop.song, let id = around.now?.id { sung.listen(to: song, of: id) }
    }

    /// The words are on the screen, and nobody has heard yet when each of them is sung. On battery that can wait.
    private func needsSinger(_ around: Around) -> Bool {
        guard takesApart, songView == nil, around.showsWords, sung.isWaiting, let track = around.now, track.access == .open, !track.isStream, track.seconds <= Self.longestForWords else { return false }
        // What was begun is finished, also while the music rests.
        return (around.isPlaying || stage.shop.song != nil) && power.allowance() == .all
    }

    private func songChanged(_ track: Track?) {
        now.show(track)
        equalizer.songBegan(isLocked: track?.access == .protected, album: track?.albumID.value, output: player.output ?? devices.standard)
        let next = ([player.queue.current].compactMap { $0 } + player.queue.upNext + player.queue.rest).prefix(5).compactMap { index[$0.track] }
        Task { await analyzer.prefer(Array(next)) }
        for song in next where song.isStream { Task { await lookForCover(of: song) } }
    }

    // MARK: Folder

    func chooseFolder() {
        let panel = NSOpenPanel.dark()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (true, false, false)
        panel.message = "Choose your music folder. SingBing only reads it. Nothing in it is changed."
        panel.prompt = "Use this folder"
        panel.directoryURL = URL.homeDirectory.appending(path: "Music")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        use(folder: url)
    }

    /// Opens the chosen folder and reads what is new in it.
    /// - Parameter isAsked: somebody waits for the answer. Otherwise only news is told.
    func openFolder(isAsked: Bool = false) async {
        let answer = await readFolder()
        if isAsked || answer.isNews { say(answer.text, isProblem: answer.isProblem) }
    }

    /// Looks for new music because somebody asked for it, and says what came of it.
    /// - Returns: the same words, for a window that shows them itself.
    @discardableResult func lookForNewMusic() async -> String {
        guard !isLookingForMusic else { return "SingBing is still looking." }
        isLookingForMusic = true
        defer { isLookingForMusic = false }
        say("Looking for new music…", seconds: .infinity)
        waitingNotice = passing?.id
        let answer = await readFolder()
        say(answer.text, isProblem: answer.isProblem)
        return answer.text
    }
    func tryFolderAgain() { Task { await lookForNewMusic() } }

    private struct Answer { var text: String, isNews = false, isProblem = false }
    private func readFolder() async -> Answer {
        folder.retry()
        await lookAtFolder()
        switch folderStatus {
        case .notChosen: return Answer(text: "No music folder is chosen yet.", isProblem: true)
        case .away(let place): return Answer(text: "The music folder is still away. It was at \(place.path(percentEncoded: false)).", isProblem: true)
        case .ready(let url):
            do {
                await library.setRules(rules)
                try await library.use(folder: url)
                let summary = try await scan()
                try await library.startWatching()
                let isEmpty = summary.added + summary.unchanged + summary.changed + summary.moved == 0
                let unread = summary.unreadable.count
                return Answer(text: (Self.words(for: summary) ?? (isEmpty ? "There are no songs in this folder." : "The library is up to date."))
                              + (unread == 0 ? "" : " \(unread == 1 ? "1 file" : unread.formatted() + " files") couldn't be read."), isNews: summary.added > 0)
            } catch {
                Self.log.error("Opening the folder: \(error, privacy: .private)")
                await lookAtFolder()
                // If it is away by now, the notice that stays says so.
                return Answer(text: "The music folder couldn't be read. Check that its disk is connected.", isNews: folderStatus == .ready(url), isProblem: true)
            }
        }
    }

    /// Such as "3 new songs, 1 gone." Nil if nothing is different.
    static func words(for summary: ScanSummary) -> String? {
        let parts = [(summary.added, "new"), (summary.changed, "changed"), (summary.moved, "moved"), (summary.missing, "gone")].filter { $0.0 > 0 }
        guard let (count, kind) = parts.first else { return nil }
        let songs = count == 1 ? "song" : "songs"
        let first = kind == "new" ? "\(count.formatted()) new \(songs)" : "\(count.formatted()) \(songs) \(kind)"
        return ([first] + parts.dropFirst().map { "\($0.0.formatted()) \($0.1)" }).joined(separator: ", ") + "."
    }

    /// An open folder on a disk that was pulled out still counts as ready for `MusicFolder`.
    private func lookAtFolder() async {
        var new = folder.status
        if case .ready(let url) = new, await !Self.isThere(url) { new = .away(url) }
        if folderStatus != new { (folderStatus, hidesStanding, standingWasRead) = (new, false, false) }
        if let standing, !standingWasRead { standingWasRead = true; announce(standing.text) }
    }
    /// A disk in the network may take long to answer.
    @concurrent nonisolated private static func isThere(_ url: URL) async -> Bool { (try? url.checkResourceIsReachable()) == true }

    /// A disk came or went. The system tells, so nobody has to look again and again.
    func disksChanged() async {
        switch folderStatus {
        case .notChosen: return
        case .ready: await lookAtFolder()
        case .away:
            folder.retry()
            await lookAtFolder()
            if case .ready = folderStatus { await openFolder() }
        }
    }

    private var rules: ScanRules {
        var rules = ScanRules()
        rules.skippedPaths = settings.choices.skippedPaths
        return rules
    }

    func rescan() async throws { say(Self.words(for: try await scan()) ?? "The library is up to date.") }

    private func scan() async throws -> ScanSummary {
        let summary: ScanSummary
        do { summary = try await library.scan() } catch {
            // What the library said before it failed may still be on its way here.
            Task { try? await Task.sleep(for: .milliseconds(200)); reading = nil }
            throw error
        }
        reading = nil
        Task {
            // The library tells by itself when the lists changed, and `take` reads them again.
            if let tracks = try? await library.tracks() { await analyzer.fill(tracks) }
            if !isDemo { await filler.start() }
        }
        return summary
    }

    // MARK: Notices

    /// - Parameters:
    ///   - seconds: how long it stays. Nil for 6.
    ///   - action: a button in the notice.
    func say(_ text: String, isProblem: Bool = false, seconds: Double? = nil, action: Notice.Action? = nil, more: Notice.Action? = nil) {
        notices += 1
        // One sentence stands without a full stop, like a title. Two need it between them.
        let text = text.hasSuffix(".") && !text.dropLast().contains(#/[.?!]\s/#) ? String(text.dropLast()) : text
        passing = Notice(id: notices, text: text, action: action, more: more, isProblem: isProblem)
        announce(text)
        noticeTask?.cancel()
        let seconds = seconds ?? 6
        guard seconds.isFinite else { return }
        noticeTask = Task { [weak self] in
            // While a phone asks to be let in, nothing else is said. Afterwards it has its whole time.
            while self?.phones.request != nil { guard (try? await Task.sleep(for: .seconds(0.3))) != nil else { return } }
            guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
            self?.passing = nil
        }
    }
    /// What nobody could guess, said the first time it is of use and never again.
    enum Hint: String { case find = "finds anything.", inside = "Hold anywhere to go inside the song." }
    /// Nothing else is being said, or it waits for another time.
    func hint(_ hint: Hint) {
        let key = "hint.\(hint)"
        guard let hints, !hints.bool(forKey: key), notice == nil, panel == nil else { return }
        hints.set(true, forKey: key)
        // The key may have been changed.
        say(hint == .find ? "\(self.key(of: .commandSearch)?.symbol ?? "Search") \(hint.rawValue)" : hint.rawValue, seconds: 8)
    }
    /// With an Undo button for the change that was just made. Call it after the change.
    func sayWithUndo(_ text: String) {
        guard canUndo else { return say(text) }
        say(text, action: .init(title: "Undo") { [weak self] in self?.undo(isSeen: true) })
        undoNotice = passing?.id
    }
    /// For the button in the notice.
    func pressNotice(_ which: KeyPath<Notice, Notice.Action?> = \.action) {
        guard let action = notice?[keyPath: which] else { return }
        passing = nil
        action.run()
    }
    /// What was said in the tray of the cards would lie over them once the tray is gone. A problem stays.
    func clearTray() { if passing?.isProblem == false { passing = nil } }
    func dismissNotice() { if passing != nil { passing = nil } else { hidesStanding = true } }

    /// One notice in plain words for songs that couldn't be played, however many there are in a row.
    private func tell(_ problem: Player.Problem) async {
        let track = index[problem.track]
        // What Apple's player says is there already, with all of its details.
        if track?.access == .open { errors.add("Playing a file", problem.reason) }
        let details = Notice.Action(title: "Details") { [weak self] in self?.perform(.errorLog) }
        // A file that can't be found may mean that its disk is gone.
        if track?.access == .open { await lookAtFolder() }
        // By now there may be a newer one, or another song plays.
        guard player.problem == problem else { return }
        if let fault = problem.fault {
            let allow = fault == .notAllowed ? Notice.Action(title: "Open settings") { [weak self] in self?.apple.openPrivacySettings() } : nil
            let again = problem.hasStopped ? Notice.Action(title: "Try again") { [weak self] in self?.player.play() } : nil
            let why: String = switch fault { case .notAllowed: "SingBing may not use Apple Music."; case .noSubscription: "Apple Music songs need a subscription."; default: fault.words }
            return say(why + (problem.hasStopped ? "" : " Playing the next song on this Mac."), isProblem: true, seconds: Self.problemTime, action: allow ?? again, more: details)
        }
        let isAway = if case .away = folderStatus { track?.access == .open } else { false }
        let what = problem.hasStopped && problem.count == 1 ? "\(track?.title ?? "This song") couldn't be played."
            : problem.hasStopped ? "The music stopped, because \(problem.count) songs in a row couldn't be played."
            : problem.count == 1 ? "\(track?.title ?? "A song") was skipped." : "\(problem.count) songs were skipped."
        say(what + " " + (isAway ? "Your music folder is away." : problem.reason), isProblem: true, seconds: Self.problemTime,
            action: problem.hasStopped ? .init(title: "Try again") { [weak self] in if isAway { self?.tryFolderAgain() } else { self?.player.play() } }
                : track.map { track in .init(title: "Try again") { [weak self] in self?.playNow(track) } }, more: details)
    }

    /// A problem has more to read and two buttons.
    private static let problemTime = 12.0
    /// Plays this song at once, and then the rest of the queue as it was.
    private func playNow(_ track: Track) { change(playing: true) { queue, place in queue.playNext([track], position: place); _ = queue.next() } }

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

    // MARK: Queue

    func play(_ tracks: [Track], from source: QueueSource, at start: Int? = nil) {
        if let start, tracks.indices.contains(start), !tracks[start].canPlay { return sayWhyNot([tracks[start]]) }
        let some = playable(tracks)
        guard !some.isEmpty else { return }
        player.play(some, from: source, startingAt: start.map { tracks.prefix($0).count { $0.canPlay } })
    }
    func shuffle(_ all: [Track], from source: QueueSource) {
        let tracks = playable(all)
        guard !tracks.isEmpty else { return }
        player.edit(playing: true) { queue, place in
            _ = queue.play(tracks, from: source, startingAt: Int.random(in: tracks.indices), shuffle: .songs, position: place)
        }
    }
    @discardableResult func playNext(_ tracks: [Track]) -> Bool { queue(tracks, "Up Next") { $0.playNext($1, position: $2) } }
    @discardableResult func playLast(_ tracks: [Track]) -> Bool { queue(tracks, "Queue") { $0.playLast($1, position: $2) } }
    /// - Returns: whether anything was added, for a drop.
    @discardableResult
    func queue(_ tracks: [Track], _ place: String, _ body: (inout PlayQueue, [Track], Double) -> Void) -> Bool {
        let some = playable(tracks), left = tracks.count - some.count
        guard !some.isEmpty else { return false }
        change { body(&$0, some, $1) }
        sayWithUndo((some.count == 1 ? "Added \(some[0].title) to \(place)" : "Added \(some.count) songs to \(place)") + (left == 0 ? "" : ". \(left) can't be played on a Mac"))
        return true
    }
    /// The songs that can be played. Says why if there are none.
    private func playable(_ tracks: [Track]) -> [Track] {
        let some = tracks.filter(\.canPlay)
        if some.isEmpty, !tracks.isEmpty { sayWhyNot(tracks) }
        return some
    }
    /// For a click on a song that can't be played.
    func sayWhyNot(_ tracks: [Track]) {
        say(tracks.count == 1 ? "The Mac can't play this kind of file: \(tracks[0].title)" : "The Mac can't play these kinds of files.")
    }
    func change(playing: Bool = false, _ body: (inout PlayQueue, Double) -> Void) { player.edit(playing: playing, body) }

    // MARK: Undo, one for the queue, the playlists and the look

    private func note(_ step: UndoStep) {
        undos.append(step)
        (redos, slid) = ([], nil)
        if undos.count > 100 { undos.removeFirst() }
        // Its button would now take back something else.
        if let undoNotice, passing?.id == undoNotice { passing = nil }
    }

    var canUndo: Bool { !undos.isEmpty }
    var canRedo: Bool { !redos.isEmpty }
    /// What undo and redo would do, such as "Move 3 Songs".
    var undoName: String? { undos.last?.name }
    var redoName: String? { redos.last?.name }

    /// What the last change to the queue was, if undo would take back that one.
    var lastQueueChange: PlayQueue.Change? { if case .queue = undos.last?.what { player.queue.undoable } else { nil } }

    private var queueChangeName: String {
        let queue = player.queue, count = queue.undoableCount
        let songs = count == 1 ? "Song" : "\(count.formatted()) Songs"
        return switch queue.undoable {
        case .play: "Play \((queue.source?.name ?? "Songs").shortened)"
        case .playNow: "Play \(songs) Now"
        case .playNext: "Add \(songs) to Up Next"
        case .playLast, .playAfterAlbum: "Add \(songs) to Queue"
        case .jump: "Skip Ahead"
        case .goBack: "Go Back in the Queue"
        case .move: "Move \(songs)"
        case .remove: "Remove \(songs)"
        case .clear: "Clear \(songs)"
        case .shuffle: [ShuffleMode.off: AppCommand.shuffleOff, .songs: .shuffleSongs, .albums: .shuffleAlbums, .spaced: .shuffleSpaced][queue.shuffle]?.title ?? "Shuffle"
        case nil: "Change to the Queue"
        }
    }

    /// - Parameter isSeen: pressed on the notice or in the queue itself, where the list that changes back is answer enough.
    func undo(isSeen: Bool = false) { travel(\.undos, \.redos, isBack: true, isSeen: isSeen) }
    func redo() { travel(\.redos, \.undos, isBack: false) }

    private func travel(_ from: ReferenceWritableKeyPath<AppModel, [UndoStep]>, _ to: ReferenceWritableKeyPath<AppModel, [UndoStep]>, isBack: Bool, isSeen: Bool = false) {
        guard let step = self[keyPath: from].popLast() else { return }
        slid = nil
        func done(_ opposite: UndoStep.What) {
            self[keyPath: to].append(UndoStep(name: step.name, what: opposite))
            if isSeen { passing = nil } else { say("\(isBack ? "Undid" : "Redid") \(step.said)") }
        }
        switch step.what {
        case .queue:
            if isBack { player.undo() } else { player.redo() }
            done(.queue)
        case .look(let old, let isReset):
            let present = settings.choices
            turnLook { $0.putBackLook(of: old) }
            done(.look(present, isReset: isReset))
        case .playlist, .made, .sort:
            Task { do { done(try await turn(step.what)) } catch { say("The playlist couldn't be brought back. It stays as it is, and you can change it by hand.", isProblem: true) } }
        }
    }
    /// - Returns: what leads back again.
    private func turn(_ what: UndoStep.What) async throws -> UndoStep.What {
        switch what {
        // Without a present state it was deleted, and is new again.
        case .playlist(let old): return try await library.restore(old).map { .playlist($0) } ?? .made(old.id)
        case .made(let id):
            let old = try await library.delete(id)
            leave(id)
            return .playlist(old)
        case .sort(let id, let sort, let isDescending):
            guard let present = try await library.playlist(id) else { throw LibraryError.noPlaylist }
            try await library.sort(id, by: sort, descending: isDescending)
            return .sort(id, present.sort, isDescending: present.isDescending)
        case .queue, .look: return what
        }
    }

    /// Every change of the look ends here, whether it came from a panel, a menu, a key or a drag.
    private func noteLook(_ old: Choices, _ new: Choices) {
        guard !isTurningBack, let change = new.lookChange(from: old) else { return }
        if change.slides, let last = slid, Date.now.timeIntervalSince(last) < 1.5, !undos.isEmpty { undos[undos.count - 1].name = change.name } else {
            note(UndoStep(name: cardChange ?? change.name, what: .look(old, isReset: false)))
        }
        slid = change.slides ? .now : nil
    }
    private func turnLook(_ body: (inout Choices) -> Void) {
        isTurningBack = true
        withAnimation(DS.Motion.calm()) { body(&settings.choices) }
        isTurningBack = false
    }

    func resetLook() {
        note(UndoStep(name: "Reset of the Look", what: .look(settings.choices, isReset: true)))
        turnLook { $0.takeLook(of: Choices()) }
    }
    /// Whether undo would take back a reset of the look.
    var canUndoLook: Bool { if case .look(_, isReset: true) = undos.last?.what { true } else { false } }

    /// Returns once the album's cover was looked for. It goes before all others.
    func lookForCover(of album: AlbumID) async { if !isDemo { await filler.look(for: album) } }

    /// The same for an Apple Music song without a file, which is in no album of the library.
    func lookForCover(of song: Track) async {
        guard song.isStream, song.cover == nil, AppleCatalog.isAllowed else { return }
        await streamCovers.look(for: song)
    }

    /// Reads where the covers of whole playlists are, so that they are there at once when a list is opened.
    func readCoverAddresses(isNew: Bool = false) {
        guard !isDemo, AppleCatalog.isAllowed else { return }
        Task(priority: .utility) {
            guard await lookups.services.contains(.appleMusic), let songs = try? await library.streams() else { return }
            await coverBook.fill(for: Set(songs.filter { $0.cover == nil }.map(\.albumID)), isNew: isNew)
        }
    }

    func lookForCoversAgain() {
        readCoverAddresses()
        Task {
            await streamCovers.startOver()
            for song in [player.queue.current].compactMap({ $0 }) + (player.queue.upNext + player.queue.rest).prefix(5) { if let track = index[song.track] { await lookForCover(of: track) } }
        }
    }

    // MARK: Playlists

    /// - Parameters:
    ///   - name: for undo, such as "Move 3 Songs".
    ///   - text: what to say once it is done, with an Undo button.
    func changePlaylist(_ name: String = "Change to the Playlist", says text: String? = nil, _ body: @escaping @Sendable (Library) async throws -> PlaylistSnapshot) {
        Task {
            do {
                note(UndoStep(name: name, what: .playlist(try await body(library))))
                if let text { sayWithUndo(text) }
            } catch { say("The playlist couldn't be changed.", isProblem: true, action: .init(title: "Try again") { self.changePlaylist(name, says: text, body) }) }
        }
    }
    /// The person's own files among these, for a playlist. Says so if there are none.
    private func own(_ songs: [TrackID]) -> [TrackID]? {
        let some = songs.filter { index[$0]?.access != .protected }
        if some.isEmpty, !songs.isEmpty { say("Your playlists are for songs you own. \(songs.count == 1 ? "This is an Apple Music song" : "These are Apple Music songs"), so add \(songs.count == 1 ? "it" : "them") to the queue instead.") }
        return some.isEmpty ? nil : some
    }
    private func without(_ left: Int) -> String { left == 0 ? "" : left == 1 ? ". 1 Apple Music song was left out" : ". \(left) Apple Music songs were left out" }

    /// - Returns: whether anything was added, for a drop.
    @discardableResult
    func add(_ songs: [TrackID], to list: Playlist, before next: PlaylistEntry.ID? = nil) -> Bool {
        if songs.isEmpty { return false }
        if list.isAppleMusic { say("\(list.name) comes from Apple Music and can't be changed here."); return false }
        guard let some = own(songs) else { return false }
        changePlaylist("Add \(some.count == 1 ? "Song" : "\(some.count) Songs") to \(list.name.shortened)",
                       says: (some.count == 1 ? "Added \(index[some[0]]?.title ?? "the song") to \(list.name)" : "Added \(some.count) songs to \(list.name)") + without(songs.count - some.count)) { try await $0.add(some, to: list.id, before: next) }
        return true
    }
    func pickPlaylist(for songs: [TrackID]) { if own(songs) != nil { show(.addToPlaylist(songs)) } }
    /// Asks for the name of a new playlist that begins with these songs.
    @discardableResult
    func startPlaylist(with songs: [TrackID]) -> Bool {
        guard let some = own(songs) else { return false }
        show(.newPlaylist(some))
        return true
    }
    func createPlaylist(named name: String, with songs: [TrackID]) {
        let some = songs.isEmpty ? [] : own(songs)
        guard let some else { return }
        Task {
            guard let list = try? await library.createPlaylist(named: name, with: some) else { return say("The playlist couldn't be made.", isProblem: true, action: .init(title: "Try again") { self.createPlaylist(named: name, with: songs) }) }
            open(.playlist(list.id))
            note(UndoStep(name: "New Playlist \(list.name.shortened)", what: .made(list.id)))
            sayWithUndo("Made \(list.name)" + without(songs.count - some.count))
        }
    }
    func sort(_ list: Playlist, by sort: PlaylistSort, descending: Bool) {
        guard sort != list.sort || descending != list.isDescending else { return }
        Task {
            do {
                try await library.sort(list.id, by: sort, descending: descending)
                note(UndoStep(name: "Sort \(list.name.shortened)", what: .sort(list.id, list.sort, isDescending: list.isDescending)))
            } catch { say("The playlist couldn't be sorted.", isProblem: true, action: .init(title: "Try again") { self.sort(list, by: sort, descending: descending) }) }
        }
    }

    /// Nil when nobody picked a file.
    func choosePlaylistFile() -> URL? {
        let panel = NSOpenPanel.dark()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (false, true, false)
        panel.allowedContentTypes = [.xml, .propertyList, .m3uPlaylist, UTType(filenameExtension: "m3u8")].compactMap { $0 }
        panel.message = "Choose the file that the Music app or another player saved. SingBing only reads it."
        panel.prompt = "Read playlists"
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
            guard let made else { say("“\(one.list.name)” couldn't be made. Import it again.", isProblem: true); return first }
            if first == nil { first = made.id }
        }
        readCoverAddresses(isNew: true)
        return first
    }

    // MARK: Going somewhere

    func open(_ place: Place) {
        func go() {
            browser.move {
                page = place.isList ? .playlists : .library
                browser.open(place)
            }
            visualizerIsFull = false
        }
        // A menu in ⌘K leads here too, and the place would lie behind it. Both in one step: see `fullScreenVisualizer`.
        if panel == .search { withAnimation(DS.Motion.calm()) { go(); panel = nil } } else { go() }
    }

    /// The way back and forward through the pages and the library.
    func goBack() { browser.back() }
    func goForward() { browser.forward() }

    /// Panels come and go with the same movement, wherever they are asked for.
    func show(_ new: Panel) { withAnimation(DS.Motion.calm()) { panel = new } }
    func closeVisualizer() { withAnimation(DS.Motion.calm()) { visualizerIsFull = false } }
    /// The colors that belong to a cover. For an album they are the ones it has while it plays.
    func scheme(cover: CoverID?, genre: String = "", tempo: Double? = nil, name: String) async -> Scheme {
        let picture: CGImage? = if let cover { await covers.image(cover, .row) } else { nil }
        let choices = settings.choices
        return Composer.scheme(cover: picture, genre: genre, tempo: tempo, name: name, pairing: choices.albumPairings[name] ?? choices.pairing)
    }

    func closePanel() { withAnimation(DS.Motion.calm()) { panel = nil } }

    // MARK: Sleep timer

    /// Nil if it doesn't run.
    var sleepMinutes: Int? { player.sleepsAt == nil ? nil : sleepChoice }
    /// Such as "Sleeps at 11:40 PM", for the strip and the queue. Nil if the timer doesn't run.
    var sleepText: String? { player.sleepsAt.map { "Sleeps at \($0.formatted(date: .omitted, time: .shortened))" } }
    func sleep(_ minutes: Int) {
        let date = Date(timeIntervalSinceNow: Double(minutes) * 60)
        player.sleep(at: date)
        sleepChoice = minutes
        say("The music stops at \(date.formatted(date: .omitted, time: .shortened))")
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
        if choices.songSetsEnergy {
            // For small pictures with a made-up song, and while nothing plays.
            let level = now.intensity?.level ?? Preset.standard.energy
            (input.strength, input.speed, input.drivers) = (level, reduceMotion ? 0 : 0.15 + 0.55 * level, reduceMotion ? [] : choices.drivers(at: level))
            // Without motion it stays calm, and steady for the whole song.
            if reduceMotion { input.strength = min(level, Preset.calm.energy) }
            else { input.auto = now.intensity.map { .init($0, calm: choices.drivers(at: 0.35), full: choices.drivers(at: 0.9)) } }
        }
        input.hdr = choices.highlights
        input.blackGround = !choices.tintedGround
        return input
    }

    /// What Intensity stands at now: the slider's value, or the level the song has chosen at this place.
    /// Ask again while the song plays, about four times a second is enough.
    var intensity: Double {
        guard settings.choices.songSetsEnergy else { return settings.choices.energy }
        guard let song = now.intensity else { return Preset.standard.energy }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return min(song.level, Preset.calm.energy) }
        return song.value(at: player.clock.seconds(at: CACurrentMediaTime()))
    }
    /// Turned off, the strength stays where the song had it, so that nothing jumps.
    func toggleAutoIntensity() {
        if settings.choices.songSetsEnergy { settings.choices.hold(intensity) } else { settings.choices.songSetsEnergy = true }
    }

    var edge: Edge { isFullScreen ? settings.choices.fullScreenEdge : settings.choices.edge }
    var gap: GapStyle {
        // Nothing is behind the app in full screen.
        isFullScreen ? (settings.choices.fullScreenGap == .desktop ? .black : settings.choices.fullScreenGap) : settings.choices.windowGap
    }

    func quit() {
        player.saveNow()
        equalizer.control.saveNow()
        savePlace()
        settings.saveNow()
    }
}
