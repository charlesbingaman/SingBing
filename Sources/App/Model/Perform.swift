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
        c.hasAlbum = player.current?.album.isEmpty == false
        if case .notChosen = folderStatus { c.hasFolder = false }
        c.upNextCount = queue.upNext.count
        (c.canUndo, c.canRedo) = (canUndo, canRedo)
        func on(_ command: AppCommand) { c.active.insert(command) }
        let c1: AppCommand = switch page { case .library: .showLibrary; case .playlists: .showPlaylists; case .nowPlaying: .showNowPlaying }
        on(c1)
        let c2: AppCommand = switch choices.layout { case .reading: .layoutReading; case .stage: .layoutStage; case .party: .layoutParty }
        on(c2)
        let c3: AppCommand = switch choices.visualizer { case nil: .visualizerOff; case .halftone: .visualizerHalftone; case .ribbons: .visualizerRibbons; case .contour: .visualizerContour; case .strings: .visualizerStrings }
        on(c3)
        if let preset = choices.preset {
            let c4: AppCommand = switch preset { case .calm: .presetCalm; case .standard: .presetStandard; case .vivid: .presetVivid; case .still: .presetStill }
            on(c4)
        }
        let c5: AppCommand = switch edge { case .bottom: .stripBottom; case .top: .stripTop; case .left: .stripLeft; case .right: .stripRight }
        on(c5)
        let c6: AppCommand = switch queue.shuffle { case .off: .shuffleOff; case .songs: .shuffleSongs; case .albums: .shuffleAlbums; case .spaced: .shuffleSpaced }
        on(c6)
        let c7: AppCommand = switch queue.repeatMode { case .off: .repeatOff; case .all: .repeatAll; case .one: .repeatOne }
        on(c7)
        switch queue.stopPoint { case .never: break; case .song: c.active.insert(.stopAfterSong); case .album: c.active.insert(.stopAfterAlbum) }
        let c8: AppCommand = switch choices.origin { case .all: .showAllMusic; case .local: .showLocalOnly; case .appleMusic: .showAppleMusicOnly }
        on(c8)
        if queueIsShown { c.active.insert(.toggleQueue) }
        if panel == .appearance { c.active.insert(.toggleAppearance) }
        if volume.isMuted { c.active.insert(.mute) }
        if now.isFavorite { c.active.insert(.favorite) }
        if player.sleepsAt != nil { c.active.insert(.sleep30) }
        if visualizerIsFull { c.active.insert(.fullScreenVisualizer) }
        if isFullScreen { c.active.insert(.fullScreen) }
        if isMini { c.active.insert(.miniPlayer) }
        return c
    }

    func key(of command: AppCommand) -> KeyPress? {
        settings.choices.key(for: command)
    }

    func perform(_ command: AppCommand) {
        switch command {
        case .settings: openWindow?(.settings)
        case .chooseFolder: chooseFolder()
        case .rescan: Task { await openFolder(); say("The library is up to date.") }
        case .newPlaylist: panel = .newPlaylist([])
        case .importPlaylists: withAnimation(DS.Motion.move) { panel = .importPlaylists }
        case .showAllMusic: show(only: .all)
        case .showLocalOnly: show(only: .local)
        case .showAppleMusicOnly: show(only: .appleMusic)
        case .commandSearch: panel = panel == .search ? nil : .search
        case .undoQueue: if !textEditing(Selector(("undo:"))) { undo() }
        case .redoQueue: if !textEditing(Selector(("redo:"))) { redo() }
        case .clearUpNext: change { $0.clear(.upNext, position: $1) }
        case .showLibrary: show(.library)
        case .showPlaylists: show(.playlists)
        case .showNowPlaying: show(.nowPlaying)
        case .toggleQueue:
            withAnimation(DS.Motion.move) {
                // There isn't room for both. Asking for the queue closes the menu.
                if queueIsFolded { panel = nil; settings.choices.queueShown[page] = true } else { settings.choices.queueShown[page] = !queueIsShown }
            }
        case .toggleAppearance: withAnimation(DS.Motion.move) { panel = panel == .appearance ? nil : .appearance }
        case .layoutReading: use(.reading)
        case .layoutStage: use(.stage)
        case .layoutParty: use(.party)
        case .visualizerOff: settings.choices.visualizer = nil; visualizerIsFull = false
        case .visualizerHalftone: settings.choices.visualizer = .halftone
        case .visualizerRibbons: settings.choices.visualizer = .ribbons
        case .visualizerContour: settings.choices.visualizer = .contour
        case .visualizerStrings: settings.choices.visualizer = .strings
        case .fullScreenVisualizer:
            if settings.choices.visualizer == nil { settings.choices.visualizer = .halftone }
            withAnimation(DS.Motion.move) { visualizerIsFull.toggle() }
        case .fullScreen: NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.toggleFullScreen(nil)
        case .presetCalm: settings.choices.use(.calm)
        case .presetStandard: settings.choices.use(.standard)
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
        case .playAlbumAgain: if let track = player.current { play(now.album, from: QueueSource(kind: .album, name: track.album, key: track.albumID.value), at: 0) }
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
        case .stopAfterSong: player.edit { queue, _ in if case .song = queue.stopPoint { queue.stopAfterSong(false) } else { queue.stopAfterSong() } }
        case .stopAfterAlbum: player.edit { queue, _ in if case .album = queue.stopPoint { queue.stopAfterAlbum(false) } else { queue.stopAfterAlbum() } }
        case .sleep15: sleep(15)
        case .sleep30: sleep(30)
        case .sleep60: sleep(60)
        case .sleepOff: player.sleep(at: nil); say("Sleep timer off")
        case .favorite: now.toggleFavorite()
        case .addToPlaylist: if let track = player.current { pickPlaylist(for: [track.id]) }
        case .goToAlbum: if let track = player.current { open(.album(track.albumID)) }
        case .goToArtist: if let track = player.current { open(.artist(track.shownAlbumArtist)) }
        case .miniPlayer: if isMini { closeMini?() } else { openWindow?(.mini) }
        case .help: openWindow?(.help)
        case .allShortcuts: withAnimation(DS.Motion.move) { panel = panel == .shortcuts ? nil : .shortcuts }
        }
    }

    /// With nothing in the queue, play starts the library in a mix, so the key always does something.
    func playPause() {
        if player.queue.isEmpty, player.queue.current == nil {
            let all = Array(index.all.values).filter { $0.access == .open }
            if !all.isEmpty { shuffle(all, from: QueueSource(kind: .songs, name: "Songs")) }
        } else { player.togglePlay() }
    }

    func cycleShuffle() { change { $0.setShuffle($0.shuffle == .off ? .songs : .off, position: $1) } }
    func cycleRepeat() {
        player.edit { queue, _ in queue.repeatMode = switch queue.repeatMode { case .off: .all; case .all: .one; case .one: .off } }
    }

    private func show(_ new: Page) { withAnimation(DS.Motion.move) { page = new; visualizerIsFull = false }; enter(new) }
    /// The library comes into view, so that the choice can be seen.
    private func show(only origin: TrackOrigin) {
        settings.choices.origin = origin
        if page != .library { show(.library) }
    }
    /// Playlists show the first list, and the library leaves a playlist that is open.
    func enter(_ new: Page) {
        let isList = if case .playlist = browser.place { true } else { false }
        if new == .playlists, !isList, let first = browser.playlists.first { browser.open(.playlist(first.id)) }
        if new == .library, isList { browser.open(.section(.albums)) }
    }
    private func use(_ layout: CardLayout) { withAnimation(DS.Motion.move) { settings.choices.layout = layout; page = .nowPlaying } }
    func dock(_ edge: Edge) { withAnimation(DS.Motion.move) { if isFullScreen { settings.choices.fullScreenEdge = edge } else { settings.choices.edge = edge } } }

    func sleep(_ minutes: Int) {
        let date = Date(timeIntervalSinceNow: Double(minutes) * 60)
        player.sleep(at: date)
        say("The music stops at \(date.formatted(date: .omitted, time: .shortened))")
    }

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
        case .volume(let percent): turnVolume { $0.set(Double(percent) / 100) }
        case .sleep(let minutes): sleep(minutes)
        case .skip(let seconds): player.seek(to: seconds)
        case .play(let text): find(text) { self.play($0, from: $1) }
        case .playNext(let text): find(text) { songs, _ in self.playNext(songs) }
        case .queue(let text): find(text) { songs, _ in self.playLast(songs) }
        case .shuffle(let text): find(text) { self.shuffle($0, from: $1) }
        case .goTo(let text): Task { if let place = await place(text) { open(place) } else { say("Nothing found for “\(text)”") } }
        case .output(let name):
            guard let device = devices.all.first(where: { $0.name.localizedStandardContains(name) }) else { return say("No speaker called “\(name)”") }
            player.output = device.id
            say("Playing on \(device.name)")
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
        case .section: return nil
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

enum Windows: String { case settings, help, mini }
