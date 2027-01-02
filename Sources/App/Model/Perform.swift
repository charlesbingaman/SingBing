import AppKit
import Commands
import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// What each command does. Menus, keys, the strip and Command+K all end here.
extension AppModel {
    var commandContext: CommandContext {
        var c = CommandContext()
        let queue = player.queue, choices = settings.choices
        c.isPlaying = player.isPlaying
        c.hasSong = player.current != nil
        (c.hasAlbum, c.hasArtist) = (c.hasSong && now.hasAlbumPage, c.hasSong && now.hasArtistPage)
        c.hasPlayable = player.queue.isEmpty ? index.all.values.contains { $0.canPlay && !$0.isStream } : true
        c.hasAppleMusic = index.protected > 0
        let isCovered = visualizerIsFull || panel != nil && panel != .appearance
        (c.canGoBack, c.canGoForward) = (songView != nil || !isCovered && !browser.behind.isEmpty, songView == nil && !isCovered && !browser.ahead.isEmpty)
        let level = volume
        (c.canTurnUp, c.canTurnDown) = (level.level < 1 || level.isMuted, level.level > 0)
        (c.hasSleepTimer, c.isLooking) = (player.sleepsAt != nil, isLookingForMusic)
        if case .notChosen = folderStatus { c.hasFolder = false }
        c.upNextCount = queue.upNext.count
        (c.canUndo, c.canRedo, c.undoName, c.redoName) = (canUndo, canRedo, undoName, redoName)
        func on(_ command: AppCommand) { c.active.insert(command) }
        c.hasNoQueue = equalizerIsOpen
        if let songView { on(songView.command) }
        if cards.isEditing { on(.editCards) }
        c.hasOwnCards = choices.cards != .original
        if equalizerIsOpen {
            (c.canUndo, c.canRedo, c.undoName, c.redoName) = (equalizer.control.canUndo && !equalizer.isLocked, equalizer.control.canRedo && !equalizer.isLocked, nil, nil)
        }
        if equalizer.isMono { on(.equalizerMono) }
        let c1: AppCommand = switch page { case .library: .showLibrary; case .playlists: .showPlaylists; case .nowPlaying: .showNowPlaying }
        on(c1)
        let c2: AppCommand = switch choices.layout { case .reading: .layoutReading; case .stage: .layoutStage; case .party: .layoutParty }
        on(c2)
        let c3: AppCommand = switch choices.visualizer { case nil: .visualizerOff; case .halftone: .visualizerHalftone; case .ribbons: .visualizerRibbons; case .contour: .visualizerContour; case .strings: .visualizerStrings }
        on(c3)
        if choices.songSetsEnergy { on(.intensityAuto) } else if let preset = choices.preset {
            let c4: AppCommand = switch preset { case .calm: .presetCalm; case .standard: .presetStandard; case .vivid: .presetVivid; case .still: .presetStill }
            on(c4)
        }
        on(edge.command)
        let c6: AppCommand = switch queue.shuffle { case .off: .shuffleOff; case .songs: .shuffleSongs; case .albums: .shuffleAlbums; case .spaced: .shuffleSpaced }
        on(c6)
        let c7: AppCommand = switch queue.repeatMode { case .off: .repeatOff; case .all: .repeatAll; case .one: .repeatOne }
        on(c7)
        if stopsAfterThisSong { on(.stopAfterSong) }
        if stopsAfterThisAlbum { on(.stopAfterAlbum) }
        let c8: AppCommand = switch choices.origin { case .all: .showAllMusic; case .local: .showLocalOnly; case .appleMusic: .showAppleMusicOnly }
        on(c8)
        if queueIsShown { c.active.insert(.toggleQueue) }
        if panel == .appearance { c.active.insert(.toggleAppearance) }
        if level.isMuted { c.active.insert(.mute) }
        if now.isFavorite { c.active.insert(.favorite) }
        switch sleepMinutes { case 15: on(.sleep15); case 30: on(.sleep30); case 60: on(.sleep60); default: break }
        if showsOnlyVisualizer { c.active.insert(.fullScreenVisualizer) }
        if isFullScreen { c.active.insert(.fullScreen) }
        if isMini { c.active.insert(.miniPlayer) }
        if choices.trackpadClicks { c.active.insert(.trackpadClicks) }
        c.canClick = !Clicks.isOffInSystem
        return c
    }

    func key(of command: AppCommand) -> KeyPress? {
        settings.choices.key(for: command)
    }

    func perform(_ command: AppCommand) {
        // It was only out of sight, so showing it again is what was meant.
        if command.needsMainWindow, showMain(), isShown(command) { return }
        switch command {
        case .settings: openWindow?(.settings)
        case .trackpadClicks: settings.choices.trackpadClicks.toggle()
        case .chooseFolder: chooseFolder()
        case .rescan: Task { await lookForNewMusic() }
        case .newPlaylist: show(.newPlaylist([]))
        case .importPlaylists: show(.importPlaylists)
        case .showAllMusic: show(only: .all)
        case .showLocalOnly: show(only: .local)
        case .showAppleMusicOnly: show(only: .appleMusic)
        case .commandSearch: if panel == .search { closePanel() } else { show(.search) }
        case .undoQueue: if !textEditing(Selector(("undo:"))) { if equalizerIsOpen { equalizer.undo() } else { undo() } }
        case .redoQueue: if !textEditing(Selector(("redo:"))) { if equalizerIsOpen { equalizer.redo() } else { redo() } }
        case .clearUpNext: change { $0.clear(.upNext, position: $1) }
        case .showLibrary: show(.library)
        // Always all of them, also from inside one.
        case .showPlaylists: withAnimation(DS.Motion.calm()) { browser.move { show(.playlists); browser.open(.playlists) } }
        case .showNowPlaying: show(.nowPlaying)
        case .goBack: if songView != nil { leaveSongView() } else { goBack() }
        case .goForward: goForward()
        case .toggleQueue:
            if bringBackQueue() { return }
            withAnimation(DS.Motion.calm()) {
                // There isn't room for both. Asking for the queue closes the menu.
                if queueIsFolded { panel = nil; settings.choices.queueShown[queuePage] = true } else { settings.choices.queueShown[queuePage] = !queueIsShown }
            }
        case .toggleAppearance: if panel == .appearance { closePanel() } else if !cards.isEditing { show(.appearance) }
        case .equalizer: toggle(.equalizer)
        case .karaoke: toggle(.karaoke)
        case .insideTheSong: toggleInside()
        // It is seen only on the page itself.
        case .equalizerMono: equalizer.isMono.toggle(); if !equalizerIsOpen { perform(.equalizer) }
        case .layoutReading: use(.reading)
        case .layoutStage: use(.stage)
        case .layoutParty: use(.party)
        case .editCards: editCards()
        case .originalCards: restoreCards()
        case .visualizerOff: settings.choices.visualizer = nil; visualizerIsFull = false
        case .visualizerHalftone: settings.choices.visualizer = .halftone
        case .visualizerRibbons: settings.choices.visualizer = .ribbons
        case .visualizerContour: settings.choices.visualizer = .contour
        case .visualizerStrings: settings.choices.visualizer = .strings
        case .fullScreenVisualizer:
            withAnimation(DS.Motion.calm()) {
                // In the same step: after a change without this animation, SwiftUI could miss the one that follows, and the page stayed over the visualizer.
                if settings.choices.visualizer == nil { settings.choices.visualizer = .halftone }
                if songView != nil { (songView, visualizerIsFull) = (nil, true) } else { visualizerIsFull.toggle() }
            }
        case .fullScreen: mainWindow?.toggleFullScreen(nil)
        case .presetCalm: settings.choices.use(.calm)
        case .presetStandard: settings.choices.use(.standard)
        case .intensityAuto: toggleAutoIntensity()
        case .presetVivid: settings.choices.use(.vivid)
        case .presetStill: settings.choices.use(.still)
        case .anotherPairing: anotherPairing()
        case .stripBottom: dock(.bottom)
        case .stripTop: dock(.top)
        case .stripLeft: dock(.left)
        case .stripRight: dock(.right)
        case .playPause: playPause()
        case .next: player.next()
        case .previous: player.previous()
        case .back10: player.seek(to: player.position - 10)
        case .forward10: player.seek(to: player.position + 10)
        case .playAlbumAgain: if let track = player.current, now.albumIsHere { play(now.album, from: QueueSource(kind: .album, name: track.album, key: track.albumID.value), at: 0) }
        case .volumeUp: turnVolume { $0.step(up: true) }
        case .volumeDown: turnVolume { $0.step(up: false) }
        case .mute: turnVolume { $0.isMuted.toggle() }
        case .shuffleOff: change { $0.setShuffle(.off, position: $1) }
        case .shuffleSongs: change { $0.setShuffle(.songs, position: $1) }
        case .shuffleAlbums: change { $0.setShuffle(.albums, position: $1) }
        case .shuffleSpaced: change { $0.setShuffle(.spaced, position: $1) }
        // Undo is for the order of the queue, so these three are not kept there.
        case .repeatOff: player.edit { queue, _ in queue.repeatMode = .off }
        case .repeatAll: player.edit { queue, _ in queue.repeatMode = .all }
        case .repeatOne: player.edit { queue, _ in queue.repeatMode = .one }
        case .stopAfterSong: let on = stopsAfterThisSong; player.edit { queue, _ in queue.stopAfterSong(!on) }
        case .stopAfterAlbum: let on = stopsAfterThisAlbum; player.edit { queue, _ in queue.stopAfterAlbum(!on) }
        case .sleep15: sleep(15)
        case .sleep30: sleep(30)
        case .sleep60: sleep(60)
        case .sleepOff: player.sleep(at: nil); say("Sleep timer off")
        case .favorite: now.toggleFavorite()
        case .addToPlaylist: if let track = player.current { pickPlaylist(for: [track.id]) }
        case .goToAlbum: if let track = player.current { if now.albumIsHere { open(.album(track.albumID)) } else if now.hasAlbumPage { apple.openAlbum(of: track) } }
        case .goToArtist: if let track = player.current { if now.artistIsHere { open(.artist(track.shownAlbumArtist)) } else if now.hasArtistPage { apple.openArtist(of: track) } }
        case .miniPlayer: if isMini { closeMini?() } else { openWindow?(.mini) }
        case .help: openWindow?(.help)
        case .errorLog: UserDefaults.standard.set(HelpWindow.errorLog, forKey: "helpTopic"); openWindow?(.help)
        case .allShortcuts: if panel == .shortcuts { closePanel() } else { show(.shortcuts) }
        }
    }

    /// With nothing in the queue, play starts the library in a mix, so the key always does something.
    func playPause() {
        if player.queue.isEmpty, player.queue.current == nil {
            // Songs without a file are only in playlists. Apple Music is for a library that has nothing else.
            let all = index.all.values.filter { $0.canPlay && !$0.isStream }, own = all.filter { $0.access == .open }
            if !all.isEmpty { shuffle(own.isEmpty ? all : own, from: QueueSource(kind: .songs, name: "Songs")) }
        } else { player.togglePlay() }
    }

    /// The last song is over and nothing else has been started or queued.
    var hasEnded: Bool { player.hasReachedEnd && player.current == nil && player.queue.upNext.isEmpty && player.queue.rest.isEmpty }
    /// The same songs from the top. Songs that were only added one by one have no top, so then the last one comes back.
    func playAgain() {
        player.play()
        if player.queue.current == nil, let last = player.queue.history.last { player.edit(playing: true) { _ = $0.goBack(to: last.id, position: $1) } }
    }

    func cycleShuffle() { change { $0.setShuffle($0.shuffle == .off ? .songs : .off, position: $1) } }
    func cycleRepeat() {
        player.edit { queue, _ in queue.repeatMode = switch queue.repeatMode { case .off: .all; case .all: .one; case .one: .off } }
    }

    // MARK: Where the music stops

    private var stopsAfterThisSong: Bool { player.queue.current.map { player.queue.stopPoint == .song($0.id) } ?? false }
    private var stopsAfterThisAlbum: Bool { player.queue.current.map { player.queue.stopPoint == .album($0.album) } ?? false }
    /// Such as "This song" or "After Low Lamp", for the key in the strip. Nil if it plays on.
    var stopText: String? {
        let queue = player.queue
        if queue.stopPoint == .never { return nil }
        if stopsAfterThisSong { return "This song" }
        if stopsAfterThisAlbum { return "This album" }
        let track = queue.stopItem.flatMap { id in (queue.upNext + queue.rest).first { $0.id == id } }.flatMap { index[$0.track] }
        return if case .album = queue.stopPoint { "After \(track?.album ?? "an album")" } else { "After \(track?.title ?? "a later song")" }
    }
    func clearStop() { player.edit { queue, _ in queue.stopAfterSong(false) } }
    /// The same again takes the mark away.
    func toggleStop(after item: QueueItem) {
        let isOn = player.queue.stopPoint == .song(item.id), title = index[item.track]?.title ?? "this song"
        player.edit { queue, _ in if isOn { queue.stopAfterSong(false) } else { queue.stop(after: item.id) } }
        say(isOn ? "Plays on after \(title)" : "Stops after \(title)")
    }

    // MARK: The main window

    var mainWindow: NSWindow? { NSApp?.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }
    /// Opens the main window if it is closed or in the Dock, or brings it to the front.
    /// - Returns: whether it was out of sight.
    @discardableResult func showMain() -> Bool {
        guard let openWindow else { return false }
        let window = mainWindow, wasAway = window.map { !$0.isVisible } ?? !isVisible
        if window?.isKeyWindow == true { return false }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        openWindow(.main)
        return wasAway
    }
    /// For commands that show and hide the same thing.
    private func isShown(_ command: AppCommand) -> Bool {
        switch command {
        case .toggleQueue: queueIsShown
        case .toggleAppearance: panel == .appearance
        case .commandSearch: panel == .search
        case .allShortcuts: panel == .shortcuts
        case .fullScreenVisualizer: showsOnlyVisualizer
        default: false
        }
    }

    /// Where "Playing from" leads, or nil if there is no such place, as for an album that isn't in the library.
    var playingFrom: Place? {
        guard let source = player.queue.source else { return nil }
        if let place = AppleMusic.place(source) { return .apple(place) }
        switch source.kind {
        case .album:
            guard let track = player.current, track.albumID.value == source.key || source.key.isEmpty else { return nil }
            return now.albumIsHere ? .album(track.albumID) : nil
        case .artist: return .artist(source.name)
        case .genre: return .genre(source.name)
        case .composer: return .composer(source.name)
        case .playlist: return browser.playlists.first { $0.id.value.uuidString == source.key }.map { .playlist($0.id) }
        // A list such as Favorites goes by the name of its section.
        case .search, .songs: return .section(LibrarySection.allCases.first { $0.title == source.name } ?? .songs)
        }
    }

    /// All in one change. A second one that isn't animated would make SwiftUI build the whole page twice before the first picture.
    private func show(_ new: Page) { withAnimation(DS.Motion.calm()) { browser.move { page = new; visualizerIsFull = false; enter(new) } } }
    /// The library comes into view, so that the choice can be seen.
    private func show(only origin: TrackOrigin) {
        settings.choices.origin = origin
        if page != .library { show(.library) }
    }
    /// Playlists show all of them, and the library leaves the playlists.
    func enter(_ new: Page) {
        if new == .playlists, !browser.place.isList { browser.open(.playlists) }
        if new == .library, browser.place.isList { browser.open(.section(.albums)) }
    }
    private func use(_ layout: CardLayout) { withAnimation(DS.Motion.calm()) { settings.choices.layout = layout; page = .nowPlaying } }
    func dock(_ edge: Edge) { withAnimation(DS.Motion.calm()) { if isFullScreen { settings.choices.fullScreenEdge = edge } else { settings.choices.edge = edge } } }

    func anotherPairing() {
        guard let track = now.track else { return }
        let all = Pairing.allCases, at = all.firstIndex(of: now.scheme.pairing) ?? 0
        settings.choices.albumPairings[track.albumID.value] = all[(at + 1) % all.count]
    }

    /// Undo belongs to a text field while somebody types in it.
    private func textEditing(_ action: Selector) -> Bool {
        guard NSApp.keyWindow?.firstResponder is NSTextView else { return false }
        return NSApp.sendAction(action, to: nil, from: nil)
    }

    // MARK: Typed commands

    func perform(_ command: TypedCommand) {
        switch command {
        case .app(let command): perform(command)
        case .voice(let percent):
            if songView != .karaoke { perform(.karaoke) }
            stage.jumpAmount(to: Double(percent) / 100)
        case .volume(let percent): turnVolume { $0.set(Double(percent) / 100); $0.isMuted = percent == 0 && $0.isMuted }
        case .sleep(let minutes): sleep(minutes)
        case .skip(let seconds): player.seek(to: seconds)
        case .play(let text): find(text) { self.play($0, from: $1) }
        case .playNext(let text): find(text) { songs, _ in self.playNext(songs) }
        case .queue(let text): find(text) { songs, _ in self.playLast(songs) }
        case .shuffle(let text): find(text) { self.shuffle($0, from: $1) }
        case .goTo(let text): Task { if let place = await place(text) { open(place) } else { say("Nothing found for “\(text)”") } }
        case .output(let name):
            guard let device = devices.all.first(where: { $0.name.localizedStandardContains(name) }) else { return say("No speaker called “\(name)”. Check that it is connected.") }
            player.output = device.id
            say("Playing through \(device.name)")
        case .search: break
        }
    }

    private func find(_ text: String, then use: @escaping ([Track], QueueSource) -> Void) {
        Task {
            guard let (songs, source) = await songs(for: text), !songs.isEmpty else { return say("Nothing found for “\(text)”") }
            use(songs, source)
        }
    }

    private func place(_ text: String) async -> Place? {
        guard let found = try? await library.search(text, limit: 8) else { return nil }
        let wanted = text.folded
        func isSame(_ name: String) -> Bool { name.folded == wanted }
        if let p = found.playlists.first(where: { isSame($0.name) }) { return .playlist(p.id) }
        if let a = found.artists.first(where: { isSame($0.name) }) { return .artist(a.name) }
        if let a = found.albums.first(where: { isSame($0.title) }) { return .album(a.id) }
        if let g = found.genres.first(where: { isSame($0.name) }) { return .genre(g.name) }
        return found.playlists.first.map { .playlist($0.id) } ?? found.albums.first.map { .album($0.id) } ?? found.artists.first.map { .artist($0.name) }
            ?? found.genres.first.map { .genre($0.name) } ?? found.composers.first.map { .composer($0.name) }
    }

    /// The songs that somebody means: a whole artist, album, genre or playlist of that name, or else the best song.
    private func songs(for text: String) async -> ([Track], QueueSource)? {
        guard let found = try? await library.search(text, limit: 12) else { return nil }
        let wanted = text.folded
        if let song = found.tracks.first(where: { $0.title.folded == wanted }) { return await withAlbum(song) }
        guard let place = await place(text) else {
            guard let song = found.tracks.first else { return nil }
            return await withAlbum(song)
        }
        return await songs(in: place)
    }
    private func withAlbum(_ song: Track) async -> ([Track], QueueSource) { ([song], QueueSource(kind: .search, name: song.title)) }

    /// Everything there, or only what the library shows at the moment.
    func songs(in place: Place, origin: TrackOrigin = .all) async -> ([Track], QueueSource)? {
        func list(_ filter: TrackFilter, _ sort: TrackSort) async -> [Track]? { try? await Browser.shownSongs(filter, sort, library, origin).1 }
        switch place {
        case .album(let id):
            guard let songs = await list(TrackFilter(album: id), .album), let first = songs.first else { return nil }
            return (songs, QueueSource(kind: .album, name: first.album, key: id.value))
        case .artist(let name): return await list(TrackFilter(artist: name), .album).map { ($0, QueueSource(kind: .artist, name: name)) }
        case .genre(let name): return await list(TrackFilter(genre: name), .artist).map { ($0, QueueSource(kind: .genre, name: name)) }
        case .composer(let name): return await list(TrackFilter(composer: name), .album).map { ($0, QueueSource(kind: .composer, name: name)) }
        case .playlist(let id):
            guard let entries = try? await library.entries(of: id), let list = (try? await library.playlist(id)) ?? nil else { return nil }
            return (entries.map(\.track), QueueSource(kind: .playlist, name: list.name, key: id.value.uuidString))
        case .section, .apple, .playlists: return nil
        }
    }

    /// A tap on a song found by search: its album follows.
    func playInAlbum(_ song: Track) {
        Task {
            guard !song.album.isEmpty, let (songs, source) = await songs(in: .album(song.albumID)), let at = songs.firstIndex(where: { $0.id == song.id })
            else { return play([song], from: QueueSource(kind: .search, name: song.title)) }
            play(songs, from: source, at: at)
        }
    }
}

enum Windows: String { case main, settings, help, mini }
